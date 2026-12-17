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

/// Where Speek shows itself: the menu bar icon, a Dock icon, or both. With the window
/// open Speek is always in the Dock, like any app.
enum AppPresence: String, CaseIterable, Identifiable {
    case menuBar
    case dock
    case both

    static let key = "speek.app.presence"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .menuBar: return "Menu bar"
        case .dock: return "Dock"
        case .both: return "Both"
        }
    }
    var detail: String {
        switch self {
        case .menuBar: return "The waveform icon in the menu bar, and no Dock icon."
        case .dock: return "A Dock icon instead of the menu bar icon. Click it to open Speek; right-click it to dictate."
        case .both: return "The menu bar icon and a Dock icon."
        }
    }
    static var selected: AppPresence {
        UserDefaults.standard.string(forKey: key).flatMap(AppPresence.init(rawValue:)) ?? .menuBar
    }
    var showsMenuBar: Bool { self != .dock }
    var showsDock: Bool { self != .menuBar }

    /// Shows or hides the Dock icon to match the setting and the window.
    @MainActor static func apply() {
        NSApp.setActivationPolicy(selected.showsDock || SpeekMainWindow.shared.isOpen ? .regular : .accessory)
    }
}

struct SpeekApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @AppStorage(AppPresence.key) private var presence = AppPresence.menuBar

    var body: some Scene {
        // Removing the icon from the menu bar (Command-drag) leaves Speek in the Dock,
        // so it is never out of reach.
        MenuBarExtra(isInserted: Binding(get: { presence.showsMenuBar }, set: { inserted in
            if !inserted, presence.showsMenuBar {
                presence = .dock
                AppPresence.apply()
            }
        })) {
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
                AppPresence.apply()
            }
            UserDefaults.standard.set(true, forKey: "speek.launchedBefore")
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { SpeekMainWindow.shared.show() }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Right-click on the Dock icon.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        MainActor.assumeIsolated {
            let menu = NSMenu()
            let listening = DictationController.shared.phase == .listening
            menu.addItem(NSMenuItem(title: listening ? "Finish Dictation" : "Start Dictation",
                                    action: #selector(toggleDictation), keyEquivalent: ""))
            menu.addItem(NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ""))
            menu.items.forEach { $0.target = self }
            return menu
        }
    }

    @objc private func toggleDictation() {
        MainActor.assumeIsolated { DictationController.shared.toggleFromMenu() }
    }

    @objc private func openSettings() {
        MainActor.assumeIsolated { SpeekMainWindow.shared.showSettings() }
    }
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
