import SwiftUI
import AppKit

/// Checks for a newer Speek at launch and every 6 hours, and installs it on a
/// click: downloads and checks it while Speek keeps running, starts
/// `Speek update --wait-pid` to swap the app once this one has quit, and quits.
/// A failed background check shows nothing. Nothing installs without a click.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum Phase: Equatable {
        case idle
        case checking
        case downloading
        case failed(String)
    }

    /// The newer version that is out, if any.
    @Published private(set) var available: String?
    @Published private(set) var phase: Phase = .idle
    /// True after a check you asked for found nothing newer.
    @Published private(set) var upToDate = false

    var current: String { SpeekUpdate.currentVersion }
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        SpeekUpdate.markStarted()
        Task {
            while true {
                _ = await check()
                try? await Task.sleep(for: SpeekUpdate.checkEvery)
            }
        }
    }

    @discardableResult
    private func check() async -> Result<SpeekUpdate.Manifest, SpeekUpdate.Failure> {
        let result = await Task.detached(priority: .utility) { () -> Result<SpeekUpdate.Manifest, SpeekUpdate.Failure> in
            do { return .success(try SpeekUpdate.latest()) }
            catch { return .failure(SpeekUpdate.Failure(error.localizedDescription)) }
        }.value
        if case .success(let manifest) = result {
            available = SpeekUpdate.isNewer(manifest.version, than: current) ? manifest.version : nil
        }
        return result
    }

    /// Settings > Check Now: says what it found in the row.
    func checkInline() {
        guard phase != .checking, phase != .downloading else { return }
        phase = .checking
        upToDate = false
        Task {
            switch await check() {
            case .success:
                phase = .idle
                upToDate = available == nil
            case .failure(let failure):
                phase = .failed(failure.text.isEmpty ? "Could not check. Check the network and try again." : failure.text)
            }
        }
    }

    /// The menu's Check for Updates...: says what it found in an alert.
    func checkWithAlert() {
        Task {
            let result = await check()
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            switch result {
            case .success(let manifest) where available != nil:
                alert.messageText = "Speek \(manifest.version) is out"
                alert.informativeText = "You have \(current). Speek closes and opens again. Your settings and history stay as they are."
                alert.addButton(withTitle: "Update")
                alert.addButton(withTitle: "Later")
                if alert.runModal() == .alertFirstButtonReturn { install() }
            case .success:
                alert.messageText = "Speek \(current) is the latest version"
                alert.runModal()
            case .failure(let failure):
                alert.messageText = "Could not check for updates"
                alert.informativeText = failure.text.isEmpty ? "Check the network and try again." : failure.text
                alert.alertStyle = .warning
                alert.runModal()
            }
        }
    }

    func install() {
        guard phase != .downloading else { return }
        let bundle: URL
        do { bundle = try SpeekUpdate.installed() } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        // Never quit in the middle of a dictation.
        DictationController.shared.cancel(silently: true)
        phase = .downloading
        Task {
            let staged = await Task.detached(priority: .userInitiated) { () -> SpeekUpdate.Failure? in
                do {
                    let manifest = try SpeekUpdate.latest()
                    guard SpeekUpdate.isNewer(manifest.version, than: SpeekUpdate.currentVersion) else {
                        return SpeekUpdate.Failure("Speek is already the latest version.")
                    }
                    try SpeekUpdate.stage(manifest)
                    return nil
                } catch {
                    return SpeekUpdate.Failure(error.localizedDescription)
                }
            }.value
            if let staged {
                phase = .failed(staged.text)
                return
            }
            let installer = Process()
            installer.executableURL = bundle.appending(path: "Contents/MacOS/Speek")
            installer.arguments = ["update", "--wait-pid", String(ProcessInfo.processInfo.processIdentifier)]
            installer.standardOutput = FileHandle.nullDevice
            installer.standardError = FileHandle.nullDevice
            do { try installer.run() } catch {
                phase = .failed(error.localizedDescription)
                return
            }
            NSApp.terminate(nil)
        }
    }
}

/// Menu bar items: `Update to 0.2.0` when one is out, then `Downloading`,
/// or `Update Failed, Try Again`.
struct UpdateMenuItem: View {
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        if let version = updater.available {
            switch updater.phase {
            case .downloading: Text("Downloading Speek \(version)...")
            case .failed: Button("Update Failed, Try Again") { updater.install() }
            default: Button("Update to Speek \(version)") { updater.install() }
            }
            Divider()
        }
    }
}

/// Settings > General > Updates.
struct UpdateRow: View {
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        SettingsRow(title: "Updates", detail: detail, warning: failure != nil) {
            switch updater.phase {
            case .checking, .downloading:
                ProgressView().controlSize(.small)
            default:
                if updater.available != nil {
                    Button(failure == nil ? "Update" : "Try Again") { updater.install() }.buttonStyle(SpeekActionButtonStyle())
                } else {
                    Button("Check Now") { updater.checkInline() }.buttonStyle(SpeekActionButtonStyle())
                }
            }
        }
    }

    private var failure: String? {
        if case .failed(let why) = updater.phase { return why }
        return nil
    }

    private var detail: String {
        if let failure { return failure }
        if let version = updater.available {
            return updater.phase == .downloading
                ? "Downloading Speek \(version). Speek closes and opens again."
                : "Speek \(version) is out. Speek closes and opens again; your settings stay."
        }
        if updater.phase == .checking { return "Checking..." }
        if updater.upToDate { return "Speek \(updater.current) is the latest version." }
        return "Checks GitHub for a signed new version at launch and every 6 hours."
    }
}
