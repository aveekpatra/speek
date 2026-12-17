import SwiftUI
import AppKit

// Shared building blocks for every page, so History, Models, Vocabulary, and Settings read
// as one app: the same header, the same section titles, the same quiet rows.

enum PageLayout {
    static let maxWidth: CGFloat = 720
    static let horizontalPadding: CGFloat = 24
    static let topPadding: CGFloat = 36
}

/// Page title with one line of live summary underneath, and controls on the right.
struct PageHeader<Trailing: View>: View {
    let title: String
    let summary: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 25, weight: .semibold))
                Text(summary).font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 16)
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, summary: String) {
        self.init(title: title, summary: summary) { EmptyView() }
    }
}

/// The scrolling page every screen sits on.
struct PageScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: PageLayout.maxWidth, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, PageLayout.horizontalPadding)
                .padding(.top, PageLayout.topPadding).padding(.bottom, 32)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// A small titled group of rows. The title matches History's day headers.
struct SettingsSection<Content: View>: View {
    let title: String
    var footer: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.leading, 12)
            VStack(spacing: 0) { content }.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).settingsSurface()
            if let footer {
                Text(footer).font(.system(size: 11)).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12).padding(.top, 2)
            }
        }
    }
}

/// A form row: title and a short line of detail on the left, the control on the right.
/// No icons and no info buttons: the detail says what the setting does, once.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    /// Detail that needs attention (a missing permission, an unavailable model).
    var warning: Bool = false
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13))
                if let detail, !detail.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if warning { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
                        Text(detail).foregroundStyle(warning ? Color.primary.opacity(0.75) : Color.secondary)
                    }
                    .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            control.fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(minHeight: 44)
    }
}

struct SettingsRowDivider: View {
    var body: some View { Divider().padding(.leading, 14).opacity(0.6) }
}

extension View {
    /// The shared rounded surface behind grouped rows.
    func settingsSurface() -> some View {
        background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.045)))
    }
}

/// A 30-point square icon button for page headers ("+", "...").
struct HeaderIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(PressableStyle())
        .help(help).accessibilityLabel(help)
    }
}

/// The header's "..." menu, styled like `HeaderIconButton`.
struct HeaderMenu<Items: View>: View {
    @ViewBuilder var items: Items

    var body: some View {
        Menu { items } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .menuStyle(.button).buttonStyle(PressableStyle()).menuIndicator(.hidden).fixedSize()
        .help("More")
    }
}

/// Buttons answer the press: a slight shrink, released quickly.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Flat text button used in rows ("Download", "Allow").
struct SpeekActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ActionBody(configuration: configuration)
    }

    private struct ActionBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(isEnabled ? 1 : 0.35))
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(.white.opacity(isEnabled ? (configuration.isPressed ? 0.16 : hovered ? 0.12 : 0.08) : 0.035), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(RoundedRectangle(cornerRadius: 7))
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovered = inside } }
        }
    }
}

/// A list row that highlights under the pointer, like History's rows.
struct HoverRow<Content: View>: View {
    @ViewBuilder var content: (Bool) -> Content
    @State private var hovered = false

    var body: some View {
        content(hovered)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(.white.opacity(hovered ? 0.035 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovered = inside } }
    }
}
