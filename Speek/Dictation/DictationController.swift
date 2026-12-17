import AppKit
import AVFoundation
import Combine
import os

/// One dictation, start to finish: hold the shortcut, speak, release. Speek records,
/// transcribes on device with Parakeet, cleans the text up (Apple Intelligence when it
/// helps), and types it where your cursor is. Then it watches for your fixes and learns.
@MainActor
final class DictationController: ObservableObject {
    static let shared = DictationController()

    enum Phase: Equatable {
        case idle
        case listening
        case transcribing
        case refining
        /// A short message in the indicator. `copy` offers the text that could not be typed.
        case message(String, symbol: String, copy: Bool)
    }

    @Published private(set) var phase: Phase = .idle {
        // Esc belongs to Speek only while a dictation is in progress.
        didSet { if !isActive { escapeMonitor.stop() } }
    }
    /// Recording continues after the key is released (double-tap, or the menu).
    @Published private(set) var handsFree = false
    let recorder = Recorder()
    /// The last text that could not be typed, for the Copy button.
    private(set) var pendingText: String?

    private let logger = Logger(subsystem: "com.aveekpatra.speek", category: "Dictation")
    private let shortcuts = ShortcutMonitor()
    private let escapeMonitor = ShortcutMonitor()
    private let mouseTrigger = MouseTriggerMonitor()
    private var hold = HandsFreeShortcut()
    private var tapWindowTask: Task<Void, Never>?
    private let context = ContextReader()
    private var target: VoiceTarget?
    private var targetIsTextField = false
    private var surrounding: SurroundingText?
    /// The app you are dictating into, for the indicator.
    private(set) var appName = ""
    private var bundleID: String?
    private var audioURL: URL?
    private var startedAt = Date.distantPast
    private var peak = 0.0
    private var startTask: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var limitTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []

    static let doubleTapKey = "speek.dictation.doubleTapHandsFree"
    static let maxDuration: TimeInterval = 15 * 60

    var isActive: Bool { phase == .listening || phase == .transcribing || phase == .refining }

    // MARK: - Setup

    func start() {
        // Fn, like the system dictation key, unless the user picked something else.
        ShortcutStore.seedShortcut(.modifierOnly(keyCode: 63, modifierFlags: [.function]), for: .primaryRecording)
        VoiceFocus.shared.start()
        configureShortcuts()
        NotificationCenter.default.publisher(for: ShortcutStore.shortcutDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.configureShortcuts() }
            .store(in: &subscriptions)
        recorder.$audioMeter
            .sink { [weak self] meter in
                guard let self else { return }
                self.peak = max(self.peak, Double(meter.peakPower))
            }
            .store(in: &subscriptions)
        CorrectionLearner.shared.$notice
            .receive(on: RunLoop.main)
            .sink { _ in RecorderOSD.shared.update() }
            .store(in: &subscriptions)
        ClipboardWatch.shared.start()
        if ContextReader.Source.screenshot.isOn, CGPreflightScreenCaptureAccess() { ScreenCaptureService.warmUp() }
        ParakeetEngine.shared.prepare()
        Task { await AppleSpeechEngine.shared.refresh() }
    }

    func configureShortcuts() {
        var bindings: [ShortcutAction: Shortcut] = [:]
        if let key = ShortcutStore.shortcut(for: .primaryRecording) { bindings[.primaryRecording] = key }
        shortcuts.start(shortcuts: bindings, interruptibleActions: [.primaryRecording], onKeyDown: { [weak self] _, time in
            Task { @MainActor in self?.press(at: time) }
        }, onKeyUp: { [weak self] _, time in
            Task { @MainActor in self?.release(at: time) }
        }, onShortcutInterrupted: { [weak self] _, _ in
            // The key was part of another shortcut (Fn+Arrow, Option+letter): not a dictation.
            Task { @MainActor in
                guard let self, self.hold.isEngaged, !self.hold.isHandsFree else { return }
                self.cancel(silently: true)
            }
        })
        reloadMouseTrigger()
    }

    func reloadMouseTrigger() {
        mouseTrigger.start(button: MouseTriggerMonitor.selected, onPress: { [weak self] time in
            Task { @MainActor in self?.press(at: time) }
        }, onRelease: { [weak self] time in
            Task { @MainActor in self?.release(at: time) }
        })
    }

    private func press(at time: TimeInterval) {
        // Started from the menu: the shortcut finishes it.
        if phase == .listening, !hold.isEngaged { handsFree = false; finish(); return }
        guard hold.isEngaged || !isActive else { return }
        tapWindowTask?.cancel()
        let doubleTap = UserDefaults.standard.bool(forKey: Self.doubleTapKey)
        handle(hold.press(at: time, enabled: doubleTap))
    }

    private func release(at time: TimeInterval) {
        handle(hold.release(at: time))
    }

    private func handle(_ action: HandsFreeShortcut.Action) {
        handsFree = hold.isHandsFree
        RecorderOSD.shared.update()
        switch action {
        case .none: break
        case .startRecording: begin()
        case .finishRecording: finish()
        case .waitForSecondTap:
            tapWindowTask?.cancel()
            tapWindowTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(HandsFreeShortcut.secondTapWindow * 1000) + 10))
                guard let self, !Task.isCancelled else { return }
                self.handle(self.hold.expireTapWindow(at: ProcessInfo.processInfo.systemUptime))
            }
        }
    }

    /// Start or finish from the menu bar: hands-free until chosen again.
    func toggleFromMenu() {
        if phase == .listening { hold.cancel(); handsFree = false; finish(); return }
        guard !isActive else { return }
        handsFree = true
        begin(handsFreeFromMenu: true)
    }

    // MARK: - Recording

    private func begin(handsFreeFromMenu: Bool = false) {
        guard !isActive, work == nil, startTask == nil else { hold.cancel(); return }
        hideTask?.cancel()
        pendingText = nil
        let focus = VoiceFocus.shared
        focus.refresh()
        if focus.permissionMissing {
            hold.cancel()
            show("Allow Accessibility in Speek Settings so Speek can type for you.", symbol: "lock")
            return
        }
        if focus.secure {
            hold.cancel()
            show("Dictation is off in password fields.", symbol: "lock")
            return
        }
        guard speechModelIsReady() else { hold.cancel(); return }

        target = focus.target
        targetIsTextField = focus.detectedMode == .dictation
        appName = focus.appName
        let appPID = target?.pid ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        bundleID = appPID.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
        surrounding = target.flatMap { SurroundingText.capture($0) }
        CorrectionLearner.shared.stopWatching()
        CorrectionLearner.shared.dismissNotice()
        context.begin(appName: appName, target: target,
                      pid: target?.pid ?? NSWorkspace.shared.frontmostApplication?.processIdentifier)
        Refiner.shared.prewarm(context: DictationContext(appName: appName))

        phase = .listening
        peak = 0
        RecorderOSD.shared.update()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("speek-\(UUID().uuidString).wav")
        startTask = Task { [weak self] in
            guard let self else { return }
            defer { self.startTask = nil }
            let status = AVCaptureDevice.authorizationStatus(for: .audio)
            if status == .notDetermined {
                guard await AVCaptureDevice.requestAccess(for: .audio) else {
                    self.hold.cancel(); self.show("Allow the microphone in Speek Settings.", symbol: "mic.slash"); return
                }
            } else if status != .authorized {
                self.hold.cancel(); self.show("Allow the microphone in Speek Settings.", symbol: "mic.slash"); return
            }
            do {
                try await self.recorder.startRecording(toOutputFile: url)
                guard !Task.isCancelled, self.phase == .listening else {
                    await self.recorder.stopRecording()
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                self.audioURL = url
                self.startedAt = Date()
                SoundManager.shared.playStartSound()
                self.startEscapeMonitor()
                self.limitTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Self.maxDuration))
                    guard let self, !Task.isCancelled, self.phase == .listening else { return }
                    self.hold.cancel()
                    self.finish()
                }
                if !handsFreeFromMenu, self.hold.didStartRecording() == .finishRecording {
                    // Released before the microphone was ready.
                    self.finish()
                }
            } catch {
                self.hold.cancel()
                self.logger.error("Recording failed: \(error, privacy: .public)")
                self.show("The microphone could not start. Check your input device.", symbol: "mic.slash")
            }
        }
    }

    /// The selected speech model must be on this Mac before recording starts.
    private func speechModelIsReady() -> Bool {
        if SpeechModel.selected == .apple {
            let apple = AppleSpeechEngine.shared
            switch apple.state {
            case .ready, .checking: return true
            case .downloading(let fraction):
                show("Downloading Apple Speech, \(Int(fraction * 100))%.", symbol: "arrow.down.circle")
            case .notInstalled, .failed:
                apple.install()
                show("Downloading Apple Speech. Try again in a moment.", symbol: "arrow.down.circle")
            case .unsupported:
                show("Apple Speech does not support this language. Pick another in Models.", symbol: "exclamationmark.circle")
            }
            return false
        }
        let engine = ParakeetEngine.shared
        switch engine.state {
        case .loading, .ready:
            engine.wake()
            return true
        case .downloading(let fraction):
            show("Downloading the speech model, \(Int(fraction * 100))%.", symbol: "arrow.down.circle")
        case .notDownloaded, .failed:
            engine.prepare()
            show("Getting the speech model ready. Try again in a moment.", symbol: "arrow.down.circle")
        }
        return false
    }

    private func finish() {
        guard phase == .listening else { return }
        guard let url = audioURL else {
            // Still starting: HandsFreeShortcut finishes as soon as the microphone is ready.
            return
        }
        tapWindowTask?.cancel()
        limitTask?.cancel()
        handsFree = false
        let duration = Date().timeIntervalSince(startedAt)
        audioURL = nil
        phase = .transcribing
        RecorderOSD.shared.update()
        SoundManager.shared.playStopSound()
        let recordedPeak = peak
        work = Task { [weak self] in
            guard let self else { return }
            defer {
                try? FileManager.default.removeItem(at: url)
                self.work = nil
            }
            await self.recorder.stopRecording()
            do {
                guard duration >= 0.3 else { throw DictationError.noSpeech }
                guard recordedPeak > 0.0005 else {
                    throw DictationError.message("No sound from the microphone. Check the input device in Settings.")
                }
                try await self.process(url: url, duration: duration)
            } catch is CancellationError {
                self.phase = .idle
                RecorderOSD.shared.update()
            } catch {
                self.context.cancel()
                let copy = self.pendingText != nil
                self.show(error.localizedDescription, symbol: copy ? "doc.on.clipboard" : "exclamationmark.circle", copy: copy)
            }
        }
    }

    private func process(url: URL, duration: TimeInterval) async throws {
        let started = Date()
        let vocabulary = Vocabulary.shared.entries
        let terms = await context.terms(vocabulary: vocabulary.map(\.term))
        try Task.checkCancellation()
        logger.notice("Context: \(terms.count) terms in \(Date().timeIntervalSince(started), format: .fixed(precision: 2)) s")

        let transcript: String
        if SpeechModel.selected == .apple {
            transcript = try await AppleSpeechEngine.shared.transcribe(url: url, terms: terms)
        } else {
            transcript = try await ParakeetEngine.shared.transcribe(url: url, language: nil, terms: Array(terms.prefix(60))).text
        }
        try Task.checkCancellation()
        let heard = TermSnapper.snap(Vocabulary.apply(transcript, entries: vocabulary), terms: terms)
        let cleaned = TextCleanup.clean(heard)
        guard !cleaned.isEmpty else { throw DictationError.noSpeech }
        logger.notice("Transcribed \(duration, format: .fixed(precision: 1)) s of audio in \(Date().timeIntervalSince(started), format: .fixed(precision: 2)) s")

        if Refiner.needsModel(heard, level: RefineLevel.selected), Refiner.shared.isAvailable {
            phase = .refining
            RecorderOSD.shared.update()
        }
        let refined = await Refiner.shared.refine(cleaned, raw: heard, context: DictationContext(
            appName: context.destination, before: surrounding?.before ?? "", screen: context.screenText, terms: terms))
        try Task.checkCancellation()

        var output = Vocabulary.apply(refined.text, entries: vocabulary)
        if let surrounding {
            output = surrounding.joined(output, preferredTerms: Set(vocabulary.map(\.term) + terms))
        }
        pendingText = output
        try await insert(output)
        pendingText = nil
        logger.notice("Dictation done in \(Date().timeIntervalSince(started), format: .fixed(precision: 2)) s after release")

        DictationHistory.shared.record(text: output, duration: duration, appName: appName, bundleID: bundleID, context: Array(terms.prefix(12)))
        if let target { CorrectionLearner.shared.watch(target: target, inserted: output) }
        phase = .idle
        RecorderOSD.shared.update()
    }

    /// Types the text into the field that had focus when dictation started. If focus moved,
    /// nothing is typed anywhere else; the text waits behind the Copy button instead.
    private func insert(_ text: String) async throws {
        if let target, let textView = target.localTextView {
            guard target.isStillFocused() else { throw DictationError.message("Focus moved. Your text is ready to copy.") }
            textView.insertText(text, replacementRange: textView.selectedRange())
            return
        }
        if let target {
            guard target.isStillFocused() else { throw DictationError.message("Focus moved. Your text is ready to copy.") }
            let witness = targetIsTextField ? nil : CursorPaster.PasteWitness()
            defer { witness?.stop() }
            let result = await CursorPaster.pasteDictation(text, target: target)
            guard result.didPostPasteCommand else { throw DictationError.message("Focus moved. Your text is ready to copy.") }
            // Apps that hide their fields from accessibility: check that the text landed.
            if let witness, !(await CursorPaster.verifyPasteLanded(text, witness: witness)) {
                throw DictationError.message("No text field here. Your text is ready to copy.")
            }
            return
        }
        let witness = CursorPaster.PasteWitness()
        defer { witness.stop() }
        let result = await CursorPaster.startPasteAtCursor(text, targetConfirmed: false).value
        guard result.didPostPasteCommand, await CursorPaster.verifyPasteLanded(text, witness: witness) else {
            throw DictationError.message("No text field here. Your text is ready to copy.")
        }
    }

    // MARK: - Cancel and messages

    private func startEscapeMonitor() {
        escapeMonitor.start(shortcuts: [.cancelRecorder: .key(keyCode: 53, modifierFlags: [])], onKeyDown: { [weak self] _, _ in
            Task { @MainActor in self?.cancel() }
        }, onKeyUp: { _, _ in })
    }

    /// Esc while recording or processing: nothing is typed.
    func cancel(silently: Bool = false) {
        guard isActive else { return }
        hold.cancel()
        handsFree = false
        tapWindowTask?.cancel()
        limitTask?.cancel()
        escapeMonitor.stop()
        context.cancel()
        startTask?.cancel()
        startTask = nil
        work?.cancel()
        work = nil
        let url = audioURL
        audioURL = nil
        if !silently { SoundManager.shared.playEscSound() }
        phase = .idle
        RecorderOSD.shared.update()
        Task {
            await recorder.stopRecording()
            if let url { try? FileManager.default.removeItem(at: url) }
        }
    }

    private func show(_ message: String, symbol: String, copy: Bool = false) {
        phase = .message(message, symbol: symbol, copy: copy)
        RecorderOSD.shared.update()
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(copy ? 8 : 3.5))
            guard let self, !Task.isCancelled, case .message = self.phase else { return }
            self.phase = .idle
            RecorderOSD.shared.update()
        }
    }

    func copyPendingText() {
        guard let text = pendingText else { return }
        _ = ClipboardManager.copyToClipboard(text)
        pendingText = nil
        show("Copied. Paste it where you need it.", symbol: "checkmark")
    }

    func dismissMessage() {
        hideTask?.cancel()
        if case .message = phase { phase = .idle; RecorderOSD.shared.update() }
    }
}
