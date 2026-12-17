import Foundation
import AppKit
import AVFoundation
import FluidAudio
import os

/// The speech recognition models Speek can use. All run on this Mac.
enum SpeechModel: String, CaseIterable, Identifiable {
    case parakeetV3 = "parakeet-tdt-0.6b-v3"
    case parakeetV2 = "parakeet-tdt-0.6b-v2"
    case apple = "apple-speech"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .parakeetV3: return "Parakeet v3"
        case .parakeetV2: return "Parakeet v2"
        case .apple: return "Apple Speech"
        }
    }
    var detail: String {
        switch self {
        case .parakeetV3: return "NVIDIA. English and 24 European languages, detected automatically. Fastest and most accurate."
        case .parakeetV2: return "NVIDIA. English only, slightly more accurate for English."
        case .apple: return "Built into macOS. One language at a time, managed by the system."
        }
    }
    var asrVersion: AsrModelVersion? {
        switch self {
        case .parakeetV3: return .v3
        case .parakeetV2: return .v2
        case .apple: return nil
        }
    }

    static let defaultsKey = "speek.speech.model"
    static var selected: SpeechModel {
        SpeechModel(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .parakeetV3
    }
}

/// NVIDIA Parakeet running on the Neural Engine through FluidAudio. The models are
/// downloaded once from Hugging Face.
@MainActor
final class ParakeetEngine: ObservableObject {
    static let shared = ParakeetEngine()

    enum State: Equatable {
        case notDownloaded
        case downloading(Double)
        case loading
        case ready
        case failed(String)
    }

    @Published private(set) var state: State = .notDownloaded
    /// Name biasing (CTC keyword spotting) is ready to use.
    @Published private(set) var boostingReady = false

    private let logger = Logger(subsystem: "com.aveekpatra.speek", category: "Parakeet")
    private var manager: AsrManager?
    private var loadedModel: SpeechModel?
    private var preparing: Task<Void, Never>?
    private var ctcModels: CtcModels?
    private var ctcTokenizer: CtcTokenizer?
    private var boostingTask: Task<Void, Never>?
    private var vad: VadManager?
    /// Building a biasing session costs about 0.3 s; dictations in the same window reuse it.
    private var boostSession: (signature: String, session: VocabularyBoostingSession)?
    private var idleUnload: Task<Void, Never>?

    private init() {
        state = isDownloaded(.selected) ? .loading : .notDownloaded
    }

    func isDownloaded(_ model: SpeechModel) -> Bool {
        guard let version = model.asrVersion else { return false }
        return AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: version), version: version)
    }

    /// Megabytes on disk, for the Models page.
    func diskSize(_ model: SpeechModel) -> Int? {
        guard let version = model.asrVersion, isDownloaded(model) else { return nil }
        let folder = AsrModels.defaultCacheDirectory(for: version)
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        var bytes = 0
        while let url = files?.nextObject() as? URL {
            bytes += (try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0
        }
        return bytes / 1_000_000
    }

    /// Removes a downloaded model that is not in use.
    func delete(_ model: SpeechModel) {
        guard let version = model.asrVersion, model != .selected || state != .ready else { return }
        try? FileManager.default.removeItem(at: AsrModels.defaultCacheDirectory(for: version))
        objectWillChange.send()
    }

    var isReady: Bool { state == .ready && loadedModel == .selected }

    /// Downloads (first time only) and loads the selected Parakeet model. Safe to call repeatedly.
    func prepare() {
        let model = SpeechModel.selected
        guard let version = model.asrVersion else { return }
        if isReady || preparing != nil { return }
        // Set before the task starts, so callers waiting on the state never see a stale one.
        state = isDownloaded(model) ? .loading : .downloading(0)
        preparing = Task { [weak self] in
            guard let self else { return }
            defer { self.preparing = nil }
            do {
                await self.manager?.cleanup()
                self.manager = nil
                self.loadedModel = nil
                let models = try await AsrModels.downloadAndLoad(version: version) { [weak self] progress in
                    let fraction = min(max(progress.fractionCompleted, 0), 1)
                    Task { @MainActor [weak self] in
                        guard let self, case .downloading = self.state else { return }
                        self.state = fraction >= 1 ? .loading : .downloading(fraction)
                    }
                }
                self.state = .loading
                let manager = AsrManager(config: .default)
                try await manager.loadModels(models)
                // A different model may have been chosen while this one loaded.
                guard SpeechModel.selected == model else {
                    await manager.cleanup()
                    self.preparing = nil
                    self.prepare()
                    return
                }
                self.manager = manager
                self.loadedModel = model
                self.state = .ready
                self.logger.notice("Parakeet ready: \(model.rawValue, privacy: .public)")
                self.prepareBoosting()
            } catch {
                self.logger.error("Parakeet failed to load: \(error, privacy: .public)")
                self.state = .failed("The speech model could not be loaded. " + error.localizedDescription)
            }
        }
    }

    /// Called when the model choice changes.
    func modelSelectionChanged() {
        preparing?.cancel()
        preparing = nil
        guard SpeechModel.selected.asrVersion != nil else { return }
        state = isDownloaded(.selected) ? .loading : .notDownloaded
        prepare()
    }

    /// The small CTC model used to bias recognition toward names on screen and in your
    /// vocabulary. Optional: dictation works without it.
    private func prepareBoosting() {
        guard ctcModels == nil, boostingTask == nil else { return }
        boostingTask = Task { [weak self] in
            do {
                let models = try await CtcModels.downloadAndLoad(variant: .ctc110m)
                let tokenizer = try await CtcTokenizer.load(from: CtcModels.defaultCacheDirectory(for: .ctc110m))
                self?.ctcModels = models
                self?.ctcTokenizer = tokenizer
                self?.boostingReady = true
            } catch {
                self?.logger.notice("Name biasing unavailable: \(error, privacy: .public)")
            }
            self?.boostingTask = nil
        }
    }

    /// Waits for a load already in progress (for example right after launch).
    func waitUntilReady(timeout: Duration = .seconds(120)) async -> Bool {
        if isReady { return true }
        prepare()
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if isReady { return true }
            if case .failed = state, preparing == nil { return false }
            if case .notDownloaded = state, preparing == nil { return false }
            try? await Task.sleep(for: .milliseconds(80))
        }
        return isReady
    }

    struct Result {
        var text: String
        var boostedTerms: [String]
    }

    /// Transcribes a 16 kHz mono 16-bit WAV. `terms` bias recognition toward those
    /// spellings when the audio supports them.
    func transcribe(url: URL, language: String?, terms: [String]) async throws -> Result {
        guard await waitUntilReady(), let manager else {
            if case .failed(let message) = state { throw DictationError.message(message) }
            throw DictationError.message("The speech model is still downloading.")
        }
        scheduleIdleUnload()
        var samples = try Self.readSamples(url)
        guard samples.count >= 16_000 / 4 else { throw DictationError.noSpeech }

        // Long recordings: drop the silences between phrases. Shorter ones are fast anyway.
        if samples.count >= 16_000 * 12 {
            samples = await removeSilence(samples)
        }
        // A second of silence lets the model close the last sentence with punctuation.
        if samples.count + 16_000 <= 240_000 {
            samples += [Float](repeating: 0, count: 16_000)
        }

        var hint: Language?
        if let language, SpeechModel.selected == .parakeetV3 { hint = Language(rawValue: language) }
        let asrStart = Date()
        var decoderState = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples, decoderState: &decoderState, language: hint)
        var text = result.text
        logger.notice("Parakeet: \(Double(samples.count) / 16_000, format: .fixed(precision: 1)) s of audio in \(Date().timeIntervalSince(asrStart), format: .fixed(precision: 2)) s")

        var boosted: [String] = []
        // The biasing pass costs about half a second, so it only runs when the transcript has
        // a word the dictionary does not know: the likely misheard name.
        if !terms.isEmpty, Self.hasUnknownWord(text, terms: terms),
           let ctcModels, let ctcTokenizer, let timings = result.tokenTimings, !timings.isEmpty {
            let vocabularyTerms = terms.compactMap { term -> CustomVocabularyTerm? in
                let ids = ctcTokenizer.encode(term)
                return ids.isEmpty ? nil : CustomVocabularyTerm(text: term, ctcTokenIds: ids)
            }
            if !vocabularyTerms.isEmpty {
                let boostStart = Date()
                defer { logger.notice("Name biasing: \(vocabularyTerms.count) terms in \(Date().timeIntervalSince(boostStart), format: .fixed(precision: 2)) s") }
                do {
                    // Strict: replace a word only when it sounds and spells close to a term.
                    // The default "rescue" pass rewrites unrelated words into terms.
                    let signature = vocabularyTerms.map(\.text).joined(separator: "\u{1F}")
                    let session: VocabularyBoostingSession
                    if let cached = boostSession, cached.signature == signature {
                        session = cached.session
                    } else {
                        session = try await VocabularyBoostingSession(
                            vocabulary: CustomVocabularyContext(terms: vocabularyTerms, minSimilarity: 0.68, minCombinedConfidence: 0.62),
                            ctcModels: ctcModels,
                            config: VocabularyRescorer.Config(spotterRescueEnabled: false))
                        boostSession = (signature, session)
                    }
                    if let output = await session.rescore(text: text, tokenTimings: timings, audioSamples: samples) {
                        text = output.text
                        boosted = output.replacements.filter(\.shouldReplace).compactMap(\.replacementWord)
                    }
                } catch {
                    logger.notice("Name biasing skipped: \(error, privacy: .public)")
                }
            }
        }
        return Result(text: text.trimmingCharacters(in: .whitespacesAndNewlines), boostedTerms: boosted)
    }

    static func hasUnknownWord(_ text: String, terms: [String]) -> Bool {
        let known = Set(terms.map { $0.lowercased() })
        let checker = NSSpellChecker.shared
        for word in text.split(whereSeparator: { !$0.isLetter && $0 != "'" }) where word.count >= 3 {
            let lower = word.lowercased()
            if known.contains(lower) { continue }
            if checker.checkSpelling(of: lower, startingAt: 0).location != NSNotFound { return true }
        }
        return false
    }

    private func removeSilence(_ samples: [Float]) async -> [Float] {
        do {
            if vad == nil { vad = try await VadManager(config: VadConfig(defaultThreshold: 0.6)) }
            guard let vad else { return samples }
            let segments = try await vad.segmentSpeechAudio(samples)
            guard !segments.isEmpty else { return samples }
            // A short pause between phrases keeps words from running together.
            let gap = [Float](repeating: 0, count: 16_000 / 5)
            var joined: [Float] = []
            for segment in segments { joined += segment; joined += gap }
            return joined
        } catch {
            logger.notice("Silence removal skipped: \(error, privacy: .public)")
            return samples
        }
    }

    /// Frees the models after 30 idle minutes; the next dictation reloads them from disk.
    private func scheduleIdleUnload() {
        idleUnload?.cancel()
        idleUnload = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30 * 60))
            guard let self, !Task.isCancelled else { return }
            await self.manager?.cleanup()
            self.manager = nil
            self.loadedModel = nil
            self.vad = nil
            self.state = .loading
            self.logger.notice("Parakeet unloaded after idle time")
        }
    }

    /// Reloads after an idle unload, ahead of the next dictation.
    func wake() {
        if SpeechModel.selected.asrVersion != nil, !isReady, isDownloaded(.selected) { prepare() }
    }

    nonisolated static func readSamples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw DictationError.message("The recording could not be read.")
        }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else { throw DictationError.message("The recording could not be read.") }
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        guard abs(format.sampleRate - 16_000) > 1 else { return samples }
        // Resample to 16 kHz when the recorder used another rate.
        let ratio = format.sampleRate / 16_000
        let count = Int(Double(samples.count) / ratio)
        return (0..<count).map { samples[min(samples.count - 1, Int(Double($0) * ratio))] }
    }
}

enum DictationError: LocalizedError, Equatable {
    case noSpeech
    case message(String)

    var errorDescription: String? {
        switch self {
        case .noSpeech: return "No speech heard."
        case .message(let text): return text
        }
    }
}
