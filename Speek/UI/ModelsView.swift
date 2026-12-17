import SwiftUI

/// The models that listen and write, and what Speek reads for context. All on this Mac.
struct ModelsView: View {
    @ObservedObject private var parakeet = ParakeetEngine.shared
    @ObservedObject private var apple = AppleSpeechEngine.shared
    @ObservedObject private var refiner = Refiner.shared
    @ObservedObject private var permissions = PermissionsCenter.shared
    @AppStorage(SpeechModel.defaultsKey) private var selected = SpeechModel.parakeetV3.rawValue
    @AppStorage(RefineLevel.defaultsKey) private var refine = RefineLevel.refined.rawValue
    @AppStorage(CorrectionLearner.enabledKey) private var learnCorrections = true
    @AppStorage(ContextReader.Source.field.rawValue) private var readField = true
    @AppStorage(ContextReader.Source.window.rawValue) private var readWindow = true
    @AppStorage(ContextReader.Source.clipboard.rawValue) private var readClipboard = true
    @AppStorage(ContextReader.Source.screenshot.rawValue) private var readScreenshot = true

    private var current: SpeechModel { SpeechModel(rawValue: selected) ?? .parakeetV3 }

    private var summary: String {
        let writer = refine == RefineLevel.refined.rawValue && refiner.isAvailable ? "Apple Intelligence" : "rules"
        return "\(current.title) listens · \(writer) cleans up · all on this Mac"
    }

    var body: some View {
        PageScroll {
            PageHeader(title: "Models", summary: summary).padding(.bottom, 28)
            VStack(alignment: .leading, spacing: 26) {
                speech
                writing
                context
            }
        }
        .task {
            await apple.refresh()
            refiner.refreshAvailability()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.refresh()
            refiner.refreshAvailability()
        }
    }

    // MARK: Speech

    private var speech: some View {
        SettingsSection(title: "Speech recognition",
                        footer: "Parakeet is downloaded once from Hugging Face. Apple Speech is part of macOS; with it, every model Speek uses is Apple's.") {
            ForEach(Array(SpeechModel.allCases.enumerated()), id: \.element) { index, model in
                if index > 0 { SettingsRowDivider() }
                ModelRow(model: model, selected: current == model, status: status(model)) {
                    trailing(model)
                } select: { select(model) }
            }
        }
    }

    @ViewBuilder private func trailing(_ model: SpeechModel) -> some View {
        if model == .apple {
            switch apple.state {
            case .downloading(let fraction): progress(fraction)
            case .notInstalled, .failed:
                if current == .apple { Button("Download") { apple.install() }.buttonStyle(SpeekActionButtonStyle()) }
            default: EmptyView()
            }
            if current == .apple {
                Picker("Language", selection: Binding(get: { apple.localeIdentifier }, set: { apple.localeIdentifier = $0 })) {
                    if !apple.languages.contains(where: { $0.identifier(.bcp47) == apple.localeIdentifier }) {
                        Text(Locale.current.localizedString(forIdentifier: apple.localeIdentifier) ?? apple.localeIdentifier).tag(apple.localeIdentifier)
                    }
                    ForEach(apple.languages, id: \.self) { Text(apple.name(for: $0)).tag($0.identifier(.bcp47)) }
                }.labelsHidden().frame(maxWidth: 170)
            }
        } else if current == model, case .downloading(let fraction) = parakeet.state {
            progress(fraction)
        } else if parakeet.isDownloaded(model) {
            if let size = parakeet.diskSize(model) {
                Text("\(size) MB").font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit()
            }
            if current != model {
                Menu {
                    Button("Delete Download", role: .destructive) { parakeet.delete(model) }
                } label: { Image(systemName: "ellipsis").frame(width: 22, height: 22) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More")
            }
        } else {
            Button("Download") { select(model) }.buttonStyle(SpeekActionButtonStyle())
        }
    }

    private func progress(_ fraction: Double) -> some View {
        HStack(spacing: 8) {
            ProgressView(value: fraction).frame(width: 80).controlSize(.small)
            Text("\(Int(fraction * 100))%").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 32, alignment: .trailing)
        }
    }

    private func status(_ model: SpeechModel) -> String {
        guard current == model else { return model.detail }
        if model == .apple {
            switch apple.state {
            case .ready, .checking: return model.detail
            case .notInstalled: return "Not downloaded for this language yet."
            case .downloading: return "Downloading through macOS."
            case .unsupported: return "Apple Speech does not support this language."
            case .failed(let message): return message
            }
        }
        switch parakeet.state {
        case .ready: return parakeet.boostingReady ? "In use, with name biasing." : "In use."
        case .loading: return "Loading."
        case .downloading: return "Downloading."
        case .notDownloaded: return "Not downloaded yet."
        case .failed(let message): return message
        }
    }

    private func select(_ model: SpeechModel) {
        guard selected != model.rawValue || !(model == .apple ? apple.isReady : parakeet.isReady) else { return }
        selected = model.rawValue
        if model == .apple {
            Task {
                await apple.refresh()
                if apple.state == .notInstalled { apple.install() }
            }
        } else {
            parakeet.modelSelectionChanged()
        }
    }

    // MARK: Writing

    private var writing: some View {
        let refined = refine == RefineLevel.refined.rawValue
        return SettingsSection(title: "Writing",
                               footer: "Refined uses the language model built into macOS. Speek never uses another model and downloads nothing for it.") {
            SettingsRow(title: "Cleanup",
                        detail: refined ? (refiner.availability ?? "Apple Intelligence also fixes grammar, drops false starts, and keeps only your correction when you change your mind.")
                                        : "Removes filler sounds, stutters, and stray spaces. Instant.",
                        warning: refined && !refiner.isAvailable) {
                Picker("Cleanup", selection: $refine) {
                    ForEach(RefineLevel.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            SettingsRowDivider()
            SettingsRow(title: "Learn from corrections", detail: "Fix a misheard word after dictating and Speek spells it right next time.") {
                Toggle("Learn from corrections", isOn: $learnCorrections).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }

    // MARK: Context

    private var context: some View {
        SettingsSection(title: "Context", footer: "Read when you start speaking, only to spell names and terms right. Never stored or sent.") {
            SettingsRow(title: "The field you type in", detail: "Names in your text, and the words before the cursor.") {
                Toggle("The field you type in", isOn: $readField).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            SettingsRowDivider()
            SettingsRow(title: "The window around it", detail: "The chat or email you are replying to, through Accessibility.") {
                Toggle("The window around it", isOn: $readWindow).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            SettingsRowDivider()
            SettingsRow(title: "What you just copied", detail: "Text copied within 3 seconds of speaking.") {
                Toggle("What you just copied", isOn: $readClipboard).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            SettingsRowDivider()
            SettingsRow(title: "A screenshot of the window",
                        detail: readScreenshot && !permissions.screenCaptureGranted
                            ? "Needs Screen Recording permission."
                            : "For apps that hide their text. Read on this Mac, then discarded.",
                        warning: readScreenshot && !permissions.screenCaptureGranted) {
                HStack(spacing: 10) {
                    if readScreenshot && !permissions.screenCaptureGranted {
                        Button("Allow") { permissions.allowScreenCapture() }.buttonStyle(SpeekActionButtonStyle())
                    }
                    Toggle("A screenshot of the window", isOn: $readScreenshot).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }
        }
    }
}

/// One speech model: a radio mark, its name and status, and its download state. The whole
/// row selects it.
private struct ModelRow<Trailing: View>: View {
    let model: SpeechModel
    let selected: Bool
    let status: String
    @ViewBuilder var trailing: Trailing
    let select: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().strokeBorder(.white.opacity(selected ? 0 : 0.28), lineWidth: 1.2)
                if selected {
                    Circle().fill(Color.accentColor)
                    Circle().fill(.white).frame(width: 6, height: 6)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .frame(width: 16, height: 16)
            .animation(.easeOut(duration: 0.15), value: selected)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.title).font(.system(size: 13))
                Text(status).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            HStack(spacing: 10) { trailing }.fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(minHeight: 44)
        .background(.white.opacity(hovered && !selected ? 0.025 : 0))
        .contentShape(Rectangle())
        .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovered = inside } }
        .onTapGesture(perform: select)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, select)
    }
}
