import SwiftUI

/// Names and terms Speek should spell your way, in History's list style: words you added,
/// then words learned from your corrections.
struct VocabularyView: View {
    @ObservedObject private var vocabulary = Vocabulary.shared
    @State private var query = ""
    @State private var editing: VocabularyEntry?
    @State private var adding = false

    private var matches: [VocabularyEntry] {
        vocabulary.entries
            .filter { query.isEmpty || ($0.term + " " + $0.heardAs).localizedCaseInsensitiveContains(query) }
            .sorted { $0.term.localizedCaseInsensitiveCompare($1.term) == .orderedAscending }
    }

    private var summary: String {
        let total = vocabulary.entries.count
        guard total > 0 else { return "Names and terms Speek spells your way." }
        let learned = vocabulary.entries.filter { $0.learned == true }.count
        let words = total == 1 ? "1 word" : "\(total) words"
        return learned > 0 ? "\(words) · \(learned) learned from your corrections" : words
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                PageHeader(title: "Vocabulary", summary: summary) {
                    SpeekSearchField(prompt: "Search", text: $query)
                    HeaderIconButton(symbol: "plus", help: "Add Word") { adding = true }
                        .keyboardShortcut("n", modifiers: .command)
                }
                .padding(.bottom, 22)
                let matches = matches
                if matches.isEmpty {
                    emptyState
                } else {
                    group("Added by you", matches.filter { $0.learned != true })
                    group("Learned from your corrections", matches.filter { $0.learned == true })
                }
            }
            .frame(maxWidth: PageLayout.maxWidth, alignment: .leading).frame(maxWidth: .infinity)
            .padding(.horizontal, PageLayout.horizontalPadding)
            .padding(.top, PageLayout.topPadding).padding(.bottom, 24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $adding) { VocabularyEditor(entry: nil) }
        .sheet(item: $editing) { VocabularyEditor(entry: $0) }
    }

    @ViewBuilder private func group(_ title: String, _ entries: [VocabularyEntry]) -> some View {
        if !entries.isEmpty {
            Section {
                ForEach(entries) { entry in
                    VocabularyRow(entry: entry) { editing = entry }.padding(.bottom, 2)
                }
                Color.clear.frame(height: 18)
            } header: {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 12).padding(.vertical, 8)
                    .background(Color(nsColor: .windowBackgroundColor))
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "character.book.closed").font(.system(size: 22, weight: .light)).foregroundStyle(.secondary)
                .padding(.bottom, 4)
            Text(query.isEmpty ? "No words yet" : "No matches").font(.system(size: 14, weight: .semibold))
            Text(query.isEmpty ? "Add names and jargon, or fix a misheard word after dictating and Speek learns it."
                               : "Try another spelling.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            if query.isEmpty {
                Button("Add Word") { adding = true }.buttonStyle(SpeekActionButtonStyle()).padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity).padding(.top, 80)
    }
}

/// One word: its spelling, and what it replaces when Speek mishears it.
private struct VocabularyRow: View {
    let entry: VocabularyEntry
    let edit: () -> Void

    var body: some View {
        HoverRow { hovered in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(entry.term).font(.system(size: 13, weight: .medium)).lineLimit(1)
                if !entry.heardAs.isEmpty {
                    Text("replaces \u{201C}\(entry.heardAs)\u{201D}").font(.system(size: 12)).foregroundStyle(.tertiary).lineLimit(1)
                }
                Spacer(minLength: 12)
                HStack(spacing: 2) {
                    Button(action: edit) { Image(systemName: "pencil").frame(width: 26, height: 26).contentShape(Rectangle()) }
                        .help("Edit").accessibilityLabel("Edit \(entry.term)")
                    Button { Vocabulary.shared.remove(entry.id) } label: {
                        Image(systemName: "trash").frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .help("Delete").accessibilityLabel("Delete \(entry.term)")
                }
                .buttonStyle(PressableStyle())
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .opacity(hovered ? 1 : 0).allowsHitTesting(hovered)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
        }
        .onTapGesture(perform: edit)
        .contextMenu {
            Button("Edit", action: edit)
            Button("Delete", role: .destructive) { Vocabulary.shared.remove(entry.id) }
        }
    }
}

private struct VocabularyEditor: View {
    let entry: VocabularyEntry?
    @Environment(\.dismiss) private var dismiss
    @State private var term = ""
    @State private var heardAs = ""
    @FocusState private var focusTerm: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(entry == nil ? "Add Word" : "Edit Word").font(.system(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                Text("Spelling").font(.system(size: 12)).foregroundStyle(.secondary)
                TextField("Aveek, Lexyos, SwiftUI", text: $term).textFieldStyle(.roundedBorder).focused($focusTerm)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Replaces").font(.system(size: 12)).foregroundStyle(.secondary)
                TextField("Optional, such as \u{201C}a week\u{201D}", text: $heardAs).textFieldStyle(.roundedBorder)
                Text("What Speek writes instead. Leave empty to only teach the spelling.")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(entry == nil ? "Add" : "Save") { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22).frame(width: 380)
        .onAppear { term = entry?.term ?? ""; heardAs = entry?.heardAs ?? ""; focusTerm = true }
    }

    private func save() {
        let cleanTerm = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHeard = heardAs.trimmingCharacters(in: .whitespacesAndNewlines)
        if var entry {
            entry.term = cleanTerm
            entry.heardAs = cleanHeard
            entry.learned = nil
            Vocabulary.shared.update(entry)
        } else {
            Vocabulary.shared.add(term: cleanTerm, heardAs: cleanHeard)
        }
        dismiss()
    }
}
