import Foundation
import Testing
@testable import Speek

/// The real pipeline on recorded speech: Parakeet, cleanup, then Apple Intelligence at
/// Refined and at Polished. Downloads the speech model on first run.
/// Run with TEST_RUNNER_SPEEK_E2E_AUDIO=<folder of .wav clips>. A clip can have
/// `<name>.before.txt` (text already in the field) and `<name>.screen.txt` (the window).
@MainActor
struct PipelineE2ETests {
    static let folder = ProcessInfo.processInfo.environment["SPEEK_E2E_AUDIO"]
    static let terms = ["Aveek", "Lexyos", "FluidAudio"]

    @Test(.enabled(if: folder != nil), .timeLimit(.minutes(20)))
    func transcribesAndRefines() async throws {
        let folder = URL(fileURLWithPath: Self.folder!)
        // A case is a recording (`<name>.wav`) or a transcript to refine (`<name>.transcript.txt`).
        let clips = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "wav" || $0.lastPathComponent.hasSuffix(".transcript.txt") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        #expect(!clips.isEmpty)
        let engine = ParakeetEngine.shared
        engine.prepare()
        #expect(await engine.waitUntilReady(timeout: .seconds(1100)))
        var report = "Apple Intelligence: \(Refiner.shared.availability ?? "available")\n\n"
        for clip in clips {
            let base = clip.pathExtension == "wav" ? clip.deletingPathExtension()
                : clip.deletingPathExtension().deletingPathExtension()
            func sidecar(_ kind: String) -> String {
                let url = base.appendingPathExtension(kind).appendingPathExtension("txt")
                return (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            let context = DictationContext(appName: "Messages", before: sidecar("before"), screen: sidecar("screen"), terms: Self.terms)
            let started = Date()
            let heardText = clip.pathExtension == "wav"
                ? try await engine.transcribe(url: clip, language: nil, terms: Self.terms).text
                : sidecar("transcript")
            let asrTime = Date().timeIntervalSince(started)
            let cleaned = TextCleanup.clean(TermSnapper.snap(heardText, terms: Self.terms))
            report += "\(clip.lastPathComponent)\n"
            if !context.before.isEmpty { report += "  before:   \(context.before)\n" }
            if !context.screen.isEmpty { report += "  screen:   \(context.screen)\n" }
            report += "  heard    (\(String(format: "%.2f", asrTime)) s): \(heardText)\n  cleaned:  \(cleaned)\n"
            for level in [RefineLevel.refined, .polished] {
                // The app prewarms when you start speaking, so the model is loaded by release.
                Refiner.shared.prewarm(context: context, level: level)
                try await Task.sleep(for: .seconds(1.5))
                let refineStart = Date()
                let refined = await Refiner.shared.refine(cleaned, raw: heardText, context: context, level: level)
                let label = level.rawValue.lowercased().padding(toLength: 8, withPad: " ", startingAt: 0)
                report += "  \(label) (\(String(format: "%.2f", Date().timeIntervalSince(refineStart))) s, model \(refined.usedModel)): \(refined.text)\n"
                if !refined.usedModel, Refiner.needsModel(heardText, level: level), let why = Refiner.shared.lastRejection {
                    report += "           not used: \(why)\n"
                }
                #expect(!refined.text.isEmpty)
            }
            report += "\n"
        }
        // xcodebuild hides test output; the report goes next to the clips.
        try report.write(to: folder.appendingPathComponent("results.txt"), atomically: true, encoding: .utf8)
    }
}
