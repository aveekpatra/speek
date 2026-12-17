import Foundation
import Testing
@testable import Speek

/// The real pipeline on recorded speech: Parakeet, cleanup, Apple Intelligence.
/// Downloads the speech model on first run. Run with TEST_RUNNER_SPEEK_E2E_AUDIO=<folder of .wav clips>.
@MainActor
struct PipelineE2ETests {
    static let folder = ProcessInfo.processInfo.environment["SPEEK_E2E_AUDIO"]

    @Test(.enabled(if: folder != nil), .timeLimit(.minutes(20)))
    func transcribesAndRefines() async throws {
        let folder = URL(fileURLWithPath: Self.folder!)
        let clips = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "wav" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        #expect(!clips.isEmpty)
        let engine = ParakeetEngine.shared
        engine.prepare()
        #expect(await engine.waitUntilReady(timeout: .seconds(1100)))
        var report = "Apple Intelligence: \(Refiner.shared.availability ?? "available")\n"
        let apple = AppleSpeechEngine.shared
        apple.localeIdentifier = "en-US"
        await apple.refresh()
        if apple.state == .notInstalled { apple.install() }
        for _ in 0..<600 where apple.state != .ready {
            if case .unsupported = apple.state { break }
            if case .failed = apple.state { break }
            try await Task.sleep(for: .milliseconds(500))
            if case .downloading = apple.state {} else { await apple.refresh() }
        }
        report += "Apple Speech: \(apple.state)\n\n"
        for clip in clips {
            let started = Date()
            let heard = try await engine.transcribe(url: clip, language: nil, terms: ["Aveek", "Lexyos", "FluidAudio"])
            let asrTime = Date().timeIntervalSince(started)
            let cleaned = TextCleanup.clean(TermSnapper.snap(heard.text, terms: ["Aveek", "Lexyos", "FluidAudio"]))
            let refineStart = Date()
            let refined = await Refiner.shared.refine(cleaned, raw: heard.text, context: DictationContext(appName: "Messages", terms: ["Aveek", "Lexyos", "FluidAudio"]))
            var appleText = "unavailable"
            var appleTime = 0.0
            if apple.isReady {
                let appleStart = Date()
                appleText = (try? await apple.transcribe(url: clip, terms: ["Aveek", "Lexyos", "FluidAudio"])) ?? "failed"
                appleTime = Date().timeIntervalSince(appleStart)
            }
            report += """
            \(clip.lastPathComponent)
              apple   (\(String(format: "%.2f", appleTime)) s): \(appleText)
              heard   (\(String(format: "%.2f", asrTime)) s): \(heard.text)
              cleaned: \(cleaned)
              refined (\(String(format: "%.2f", Date().timeIntervalSince(refineStart))) s, model \(refined.usedModel)): \(refined.text)

            """
            #expect(!refined.text.isEmpty)
        }
        // xcodebuild hides test output; the report goes next to the clips.
        try report.write(to: folder.appendingPathComponent("results.txt"), atomically: true, encoding: .utf8)
    }
}
