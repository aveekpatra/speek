import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Your dictations, newest first, grouped by day. Quiet by default: the text leads, the
/// time and app sit beside it, and actions appear only on the row you point at.
struct DictationHistoryView: View {
    @ObservedObject private var history = DictationHistory.shared
    @AppStorage(DictationHistory.saveKey) private var saveHistory = true
    @State private var query = ""
    @State private var confirmingClear = false
    @State private var exportError: String?

    private var days: [(day: Date, entries: [DictationHistoryEntry])] {
        let calendar = Calendar.current
        let matches = history.entries
            .filter { query.isEmpty || ($0.text + " " + $0.appName).localizedCaseInsensitiveContains(query) }
            .sorted { $0.date > $1.date }
        var groups: [(day: Date, entries: [DictationHistoryEntry])] = []
        for entry in matches {
            let day = calendar.startOfDay(for: entry.date)
            if groups.last?.day == day { groups[groups.count - 1].entries.append(entry) }
            else { groups.append((day, [entry])) }
        }
        return groups
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                header.padding(.bottom, 22)
                if !saveHistory { HistoryPausedNotice().padding(.bottom, 18) }
                if let error = exportError ?? history.error {
                    Label(error, systemImage: "exclamationmark.circle.fill")
                        .font(.system(size: 12)).foregroundStyle(.red).padding(.bottom, 18)
                }
                let days = days
                if days.isEmpty {
                    emptyState
                } else {
                    ForEach(days, id: \.day) { group in
                        Section {
                            ForEach(group.entries) { entry in
                                HistoryRow(entry: entry).padding(.bottom, 2)
                            }
                            Color.clear.frame(height: 18)
                        } header: {
                            Text(Self.title(for: group.day))
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 12).padding(.vertical, 8)
                                .background(Color(nsColor: .windowBackgroundColor))
                        }
                    }
                }
            }
            .frame(maxWidth: PageLayout.maxWidth, alignment: .leading).frame(maxWidth: .infinity)
            .padding(.horizontal, PageLayout.horizontalPadding).padding(.top, PageLayout.topPadding).padding(.bottom, 24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .confirmationDialog("Delete all saved dictations?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Delete All Dictations", role: .destructive) { history.clear() }
        } message: { Text("This removes saved dictations from this Mac. Your vocabulary is kept.") }
    }

    private var header: some View {
        PageHeader(title: "History", summary: summary) {
            SpeekSearchField(prompt: "Search", text: $query)
            HeaderMenu {
                Button("Export…") { export() }
                Divider()
                Button("Clear History…", role: .destructive) { confirmingClear = true }
            }
            .disabled(history.entries.isEmpty)
        }
    }

    private var summary: String {
        let insights = history.insights
        guard insights.sessions > 0 else { return "Everything you dictate, kept on this Mac." }
        let words = insights.words.formatted(.number)
        return "\(insights.sessions.formatted(.number)) dictations · \(words) words · \(Self.duration(insights.estimatedSecondsSaved)) saved"
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform").font(.system(size: 22, weight: .light)).foregroundStyle(.secondary)
                .padding(.bottom, 4)
            Text(query.isEmpty ? "Nothing dictated yet" : "No matches").font(.system(size: 14, weight: .semibold))
            Text(query.isEmpty ? "Hold the shortcut and speak in any app." : "Try another word or app name.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.top, 80)
    }

    static func title(for day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        if let days = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: Date())).day, days < 7 {
            return day.formatted(.dateTime.weekday(.wide))
        }
        if calendar.isDate(day, equalTo: Date(), toGranularity: .year) {
            return day.formatted(.dateTime.day().month(.wide))
        }
        return day.formatted(.dateTime.day().month(.wide).year())
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 1 { return "under a minute" }
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Speek dictation history.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try history.export(to: url); exportError = nil }
        catch { exportError = "Could not export dictation history. " + error.localizedDescription }
    }
}

/// One dictation: the time, the text, and the app it went to. Click to see it whole.
private struct HistoryRow: View {
    let entry: DictationHistoryEntry
    @State private var hovered = false
    @State private var expanded = false
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(entry.date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 12)).foregroundStyle(.tertiary).monospacedDigit()
                .frame(width: 58, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.text)
                    .font(.system(size: 13)).foregroundStyle(.primary.opacity(0.92))
                    .lineLimit(expanded ? nil : 2).lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                HStack(spacing: 6) {
                    AppIcon(bundleID: entry.bundleID, name: entry.appName)
                    Text(entry.appName.isEmpty ? "Dictation" : entry.appName)
                    Text("·").foregroundStyle(.quaternary)
                    Text("\(entry.wordCount) words").foregroundStyle(.tertiary)
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
                if expanded, let context = entry.context, !context.isEmpty {
                    Text("Read on screen: " + context.joined(separator: ", "))
                        .font(.system(size: 11)).foregroundStyle(.tertiary)
                        .transition(.opacity)
                }
            }
            actions
        }
        .padding(.horizontal, 12).padding(.vertical, 12)
        .background(.white.opacity(hovered ? 0.035 : 0), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) { hovered = inside }
            if !inside { copied = false }
        }
        .onTapGesture {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) { expanded.toggle() }
        }
        .contextMenu {
            Button("Copy") { copy() }
            Button("Delete", role: .destructive) { DictationHistory.shared.remove(entry.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Copy") { copy() }
    }

    private var actions: some View {
        HStack(spacing: 2) {
            Button(action: copy) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .help("Copy").accessibilityLabel(copied ? "Copied" : "Copy")
            Button { DictationHistory.shared.remove(entry.id) } label: {
                Image(systemName: "trash").frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .help("Delete").accessibilityLabel("Delete")
        }
        .buttonStyle(PressableStyle())
        .font(.system(size: 12)).foregroundStyle(.secondary)
        .opacity(hovered || copied ? 1 : 0)
        .allowsHitTesting(hovered)
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(entry.text, forType: .string) else { return }
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
    }
}

/// The destination app's icon, small, so rows are easy to scan.
private struct AppIcon: View {
    let bundleID: String?
    let name: String
    private static var cache: [String: NSImage] = [:]

    var body: some View {
        if let image = icon {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: 14, height: 14)
        }
    }

    private var icon: NSImage? {
        let key = bundleID ?? name
        guard !key.isEmpty else { return nil }
        if let cached = Self.cache[key] { return cached }
        let workspace = NSWorkspace.shared
        let url = bundleID.flatMap { workspace.urlForApplication(withBundleIdentifier: $0) }
            ?? workspace.runningApplications.first { $0.localizedName == name }?.bundleURL
        guard let url else { return nil }
        let image = workspace.icon(forFile: url.path)
        Self.cache[key] = image
        return image
    }
}

/// Shown where saved history appears while saving is off. The switch itself lives in Settings.
struct HistoryPausedNotice: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "pause.circle.fill").font(.system(size: 15)).foregroundStyle(.secondary)
            Text("History saving is off. New dictations are not saved.").font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("Open Settings") { SpeekMainWindow.shared.showSettings() }
                .buttonStyle(SpeekActionButtonStyle()).fixedSize()
        }.padding(12).settingsSurface()
    }
}

/// The last few dictations, one click to copy. Covers "the paste failed, give me what I said".
struct RecentDictationsMenu: View {
    @ObservedObject private var history = DictationHistory.shared
    @ObservedObject private var learner = CorrectionLearner.shared

    var body: some View {
        if let learned = learner.lastLearned {
            Button("Undo Learned \"" + learned.term + "\"") { learner.undoLast() }
        }
        Menu("Recent Dictations") {
            let recent = history.entries.sorted { $0.date > $1.date }.prefix(5)
            if recent.isEmpty { Text("No saved dictations") }
            ForEach(Array(recent)) { entry in
                Button(label(entry)) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.text, forType: .string)
                }
            }
        }
    }

    private func label(_ entry: DictationHistoryEntry) -> String {
        let text = entry.text.replacingOccurrences(of: "\n", with: " ")
        return (text.count > 48 ? String(text.prefix(48)) + "..." : text) + (entry.appName.isEmpty ? "" : "  (" + entry.appName + ")")
    }
}
