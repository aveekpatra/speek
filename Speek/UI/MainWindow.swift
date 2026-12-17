import SwiftUI
import AppKit

@MainActor
final class SpeekMainWindow: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = SpeekMainWindow()
    @Published var section: ShellSection = .history
    private var window: NSWindow?

    func showSettings() {
        section = .settings
        show()
    }

    func show(_ target: ShellSection? = nil) {
        if let target { section = target }
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SpeekMainShell()))
            window.title = "Speek"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            let toolbar = NSToolbar(identifier: "SpeekWindowToolbar")
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
            window.toolbar = toolbar
            window.toolbarStyle = .unifiedCompact
            window.isOpaque = false
            window.backgroundColor = .clear
            window.appearance = NSAppearance(named: .darkAqua)
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 760, height: 520)
            window.setContentSize(NSSize(width: 980, height: 700))
            window.center()
            window.delegate = self
            self.window = window
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // Opening the window should not drop the cursor into a search field.
        DispatchQueue.main.async { [weak window] in
            if window?.firstResponder is NSTextView { window?.makeFirstResponder(nil) }
        }
    }

    var isOpen: Bool { window?.isVisible ?? false }

    /// With the window closed Speek keeps only the icons you chose (Settings > Show Speek in).
    func windowWillClose(_ notification: Notification) {
        if !AppPresence.selected.showsDock { NSApp.setActivationPolicy(.accessory) }
    }
}

enum ShellSection: String, CaseIterable {
    case history = "History", models = "Models", vocabulary = "Vocabulary", settings = "Settings"
    var icon: String {
        switch self {
        case .history: return "tray"
        case .models: return "cpu"
        case .vocabulary: return "character.book.closed"
        case .settings: return "gearshape"
        }
    }
    var filledIcon: String { icon + ".fill" }
}

struct SpeekMainShell: View {
    @ObservedObject private var navigation = SpeekMainWindow.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var railActivations: [String: Int] = [:]

    var body: some View {
        HStack(spacing: 0) {
            iconRail
            Group {
                switch navigation.section {
                case .history: DictationHistoryView()
                case .models: ModelsView()
                case .vocabulary: VocabularyView()
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .padding(.trailing, 6).padding(.bottom, 6)
        .background(ShellFrostedMaterial().ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private var iconRail: some View {
        VStack(spacing: 10) {
            railButton(.history)
            railButton(.models)
            railButton(.vocabulary)
            Spacer()
            railButton(.settings)
        }
        .padding(.top, 12).padding(.bottom, 3).frame(width: 56)
    }

    private func railButton(_ item: ShellSection) -> some View {
        Button {
            navigation.section = item
            railActivations[item.rawValue, default: 0] += 1
        } label: {
            Image(systemName: navigation.section == item ? item.filledIcon : item.icon)
                .font(.system(size: 18, weight: .regular))
                .id(reduceMotion ? 0 : railActivations[item.rawValue, default: 0])
                .transition(AsymmetricTransition(insertion: .symbolEffect(.drawOn.byLayer), removal: .identity))
                .animation(reduceMotion ? nil : .default, value: railActivations[item.rawValue, default: 0])
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(navigation.section == item ? Color.white.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 11))
                .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(ShellHoverButton())
        .help(item.rawValue)
        .accessibilityLabel(item.rawValue)
    }
}

private struct ShellHoverButton: ButtonStyle {
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.white.opacity(configuration.isPressed ? 0.08 : hovered ? 0.035 : 0), in: RoundedRectangle(cornerRadius: 8))
            .onHover { hovered = $0 }
    }
}

/// One native material spans the title area, rail, and outer window frame.
private struct ShellFrostedMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
