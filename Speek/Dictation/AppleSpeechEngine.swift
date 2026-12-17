import Foundation
import AVFoundation
import Speech
import os

/// Apple's on-device speech model (SpeechAnalyzer and SpeechTranscriber, macOS 26).
/// macOS downloads and manages the model per language; Speek asks for it in Models.
@MainActor
final class AppleSpeechEngine: ObservableObject {
    static let shared = AppleSpeechEngine()

    enum State: Equatable {
        case checking
        case notInstalled
        case downloading(Double)
        case ready
        case unsupported
        case failed(String)
    }

    @Published private(set) var state: State = .checking
    @Published private(set) var languages: [Locale] = []

    static let localeKey = "speek.speech.appleLocale"
    private let logger = Logger(subsystem: "com.aveekpatra.speek", category: "AppleSpeech")
    private var download: Task<Void, Never>?

    /// The language to listen for; the Mac's language unless chosen in Models.
    var localeIdentifier: String {
        get { UserDefaults.standard.string(forKey: Self.localeKey) ?? Locale.current.identifier(.bcp47) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.localeKey)
            objectWillChange.send()
            Task { await refresh() }
        }
    }

    var isReady: Bool { state == .ready }

    func refresh() async {
        if languages.isEmpty {
            languages = await SpeechTranscriber.supportedLocales.sorted { name(for: $0) < name(for: $1) }
        }
        guard download == nil else { return }
        guard let transcriber = await transcriber() else { state = .unsupported; return }
        switch await AssetInventory.status(forModules: [transcriber]) {
        case .installed: state = .ready
        case .supported: state = .notInstalled
        case .downloading: state = .downloading(0)
        case .unsupported: state = .unsupported
        @unknown default: state = .notInstalled
        }
    }

    func name(for locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    /// Downloads the model for the chosen language through macOS.
    func install() {
        guard download == nil else { return }
        download = Task { [weak self] in
            guard let self else { return }
            defer { self.download = nil }
            do {
                guard let transcriber = await self.transcriber() else { self.state = .unsupported; return }
                guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
                    await self.reserve()
                    self.download = nil
                    await self.refresh()
                    return
                }
                self.state = .downloading(0)
                let progress = request.progress
                let watcher = Task { @MainActor [weak self] in
                    while !Task.isCancelled {
                        self?.state = .downloading(progress.fractionCompleted)
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                }
                defer { watcher.cancel() }
                try await request.downloadAndInstall()
                await self.reserve()
                self.download = nil
                await self.refresh()
            } catch {
                self.logger.error("Apple Speech download failed: \(error, privacy: .public)")
                self.state = .failed(Self.describe(error))
            }
        }
    }

    /// Keeps the language from being removed by macOS while Speek uses it.
    private func reserve() async {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeIdentifier)) else { return }
        let reserved = await AssetInventory.reservedLocales
        guard !reserved.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) else { return }
        do { _ = try await AssetInventory.reserve(locale: locale) }
        catch { logger.notice("Apple Speech could not reserve \(locale.identifier, privacy: .public): \(error, privacy: .public)") }
    }

    private func transcriber() async -> SpeechTranscriber? {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeIdentifier)) else { return nil }
        return SpeechTranscriber(locale: locale, preset: .transcription)
    }

    /// Transcribes a recording. `terms` are passed to the analyzer as contextual strings.
    func transcribe(url: URL, terms: [String]) async throws -> String {
        if state == .checking { await refresh() }
        guard state == .ready, let transcriber = await transcriber() else {
            throw DictationError.message("Download Apple Speech for this language in Models.")
        }
        let context = AnalysisContext()
        if !terms.isEmpty { context.contextualStrings[.general] = Array(terms.prefix(100)) }
        let file = try AVAudioFile(forReading: url)
        let collect = Task<String, Error> {
            var text = ""
            for try await result in transcriber.results { text += String(result.text.characters) }
            return text
        }
        let analyzer: SpeechAnalyzer
        do {
            analyzer = try await SpeechAnalyzer(inputAudioFile: file, modules: [transcriber],
                                                analysisContext: context, finishAfterFile: true)
        } catch {
            collect.cancel()
            throw DictationError.message("Apple Speech could not start. " + Self.describe(error))
        }
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        let text = try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await collect.value }
            group.addTask {
                try await Task.sleep(for: .seconds(max(20, seconds * 3 + 10)))
                throw DictationError.message("Apple Speech took too long.")
            }
            let first = try await group.next() ?? ""
            group.cancelAll()
            return first
        }
        withExtendedLifetime(analyzer) {}
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func describe(_ error: Error) -> String {
        let text = error.localizedDescription
        let lower = text.lowercased()
        if lower.contains("too many") && lower.contains("locale") {
            return "macOS allows only a few speech languages at once. Remove one in System Settings, then try again."
        }
        return text
    }
}
