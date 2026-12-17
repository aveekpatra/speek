import Foundation
import Testing
@testable import Speek

/// Mirrors the app: prewarm Apple Intelligence when recording starts, then transcribe with
/// name biasing right after release. Reports each step's time.
@MainActor
struct LatencyE2ETests {
    static let folder = ProcessInfo.processInfo.environment["SPEEK_E2E_AUDIO"]

    @Test(.enabled(if: folder != nil), .timeLimit(.minutes(10)))
    func appSequence() async throws {
        let folder = URL(fileURLWithPath: Self.folder!)
        let clip = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "wav" }.sorted { $0.lastPathComponent < $1.lastPathComponent }[0]
        let engine = ParakeetEngine.shared
        engine.prepare()
        #expect(await engine.waitUntilReady(timeout: .seconds(600)))
        for _ in 0..<200 where !engine.boostingReady { try await Task.sleep(for: .milliseconds(100)) }
        let terms = ["codex", "LexyOS", "agent", "acmail", "adruino", "aturno", "eppinger", "Artuno"]
        var report = "boosting ready: \(engine.boostingReady)\n"
        for round in 1...3 {
            Refiner.shared.prewarm(context: DictationContext(appName: "Claude"))
            try await Task.sleep(for: .milliseconds(1200))
            let start = Date()
            _ = try await engine.transcribe(url: clip, language: nil, terms: terms)
            let asr = Date().timeIntervalSince(start)
            let noBoostStart = Date()
            _ = try await engine.transcribe(url: clip, language: nil, terms: [])
            report += "round \(round): with terms \(String(format: "%.2f", asr)) s, without \(String(format: "%.2f", Date().timeIntervalSince(noBoostStart))) s\n"
        }
        try report.write(to: folder.appendingPathComponent("latency.txt"), atomically: true, encoding: .utf8)
    }
}
