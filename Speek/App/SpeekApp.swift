import SwiftUI
import AppKit

/// `Speek update` and the other commands run as a command line tool;
/// anything else starts the app.
@main
enum SpeekMain {
    @MainActor static func main() {
        if let code = SpeekCommand.run(CommandLine.arguments) { exit(code) }
        SpeekApp.main()
    }
}

struct SpeekApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        MenuBarExtra {
            StatusMenu()
        } label: {
            StatusItemIcon()
        }
        .menuBarExtraStyle(.menu)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("Check for Updates...") { Updater.shared.checkWithAlert() }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { SpeekMainWindow.shared.showSettings() }.keyboardShortcut(",")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["isPauseMediaEnabled": true])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests load the app as their host; they need none of this.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        MainActor.assumeIsolated {
            DictationController.shared.start()
            Updater.shared.start()
            // `-speekSection models` opens a page directly (screenshots, debugging).
            if let name = UserDefaults.standard.string(forKey: "speekSection"),
               let section = ShellSection.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() }) {
                SpeekMainWindow.shared.show(section)
                return
            }
            let permissions = PermissionsCenter.shared
            permissions.refresh()
            // First run, or a permission went missing: open where it can be fixed.
            if !permissions.allGranted {
                SpeekMainWindow.shared.showSettings()
            } else if !UserDefaults.standard.bool(forKey: "speek.launchedBefore") {
                SpeekMainWindow.shared.show()
            } else {
                NSApp.setActivationPolicy(.accessory)
            }
            UserDefaults.standard.set(true, forKey: "speek.launchedBefore")
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { SpeekMainWindow.shared.show() }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The menu bar icon: a waveform that fills while you speak.
struct StatusItemIcon: View {
    @ObservedObject private var controller = DictationController.shared

    var body: some View {
        Image(systemName: controller.phase == .listening ? "waveform.circle.fill" : "waveform")
            .accessibilityLabel(controller.phase == .listening ? "Speek, listening" : "Speek")
    }
}

struct StatusMenu: View {
    @ObservedObject private var controller = DictationController.shared
    @ObservedObject private var engine = ParakeetEngine.shared

    var body: some View {
        Button(controller.phase == .listening ? "Finish Dictation" : "Start Dictation") {
            controller.toggleFromMenu()
        }
        .disabled(controller.phase == .transcribing || controller.phase == .refining)
        if SpeechModel.selected != .apple, case .downloading(let fraction) = engine.state {
            Text("Downloading speech model, \(Int(fraction * 100))%")
        }
        Divider()
        RecentDictationsMenu()
        Divider()
        Button("Open Speek") { SpeekMainWindow.shared.show(.history) }
        Button("Models") { SpeekMainWindow.shared.show(.models) }
        Button("Vocabulary") { SpeekMainWindow.shared.show(.vocabulary) }
        Button("Settings…") { SpeekMainWindow.shared.showSettings() }.keyboardShortcut(",")
        Button("Check for Updates...") { Updater.shared.checkWithAlert() }
        Divider()
        UpdateMenuItem()
        Button("Quit Speek") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
