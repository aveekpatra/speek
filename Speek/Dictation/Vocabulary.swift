import Foundation
import Combine

/// A word or name Speek should spell your way. `heardAs`, when set, is what the speech
/// model tends to write instead; it is replaced on every dictation. A term without
/// `heardAs` is a hint: it biases recognition and the refiner's spelling.
struct VocabularyEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var term: String
    var heardAs: String
    /// Saved automatically from a correction you made after dictating.
    var learned: Bool? = nil
}

@MainActor
final class Vocabulary: ObservableObject {
    static let shared = Vocabulary()
    /// Same storage as earlier Speek versions, so saved words carry over.
    nonisolated static let storageKey = "speek.memory.vocabularyDrafts"

    @Published private(set) var entries: [VocabularyEntry] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = Self.load(defaults)
    }

    nonisolated static func load(_ defaults: UserDefaults = .standard) -> [VocabularyEntry] {
        guard let data = defaults.data(forKey: storageKey) else { return [] }
        return (try? JSONDecoder().decode([VocabularyEntry].self, from: data)) ?? []
    }

    var terms: [String] { entries.map(\.term) }

    func add(term: String, heardAs: String = "", learned: Bool = false) {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let heard = heardAs.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        var next = entries
        next.removeAll { $0.term == term && $0.heardAs.caseInsensitiveCompare(heard) == .orderedSame }
        next.append(VocabularyEntry(term: term, heardAs: heard, learned: learned ? true : nil))
        save(next)
    }

    func update(_ entry: VocabularyEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        var next = entries
        next[index] = entry
        save(next)
    }

    func remove(_ id: UUID) { save(entries.filter { $0.id != id }) }

    func replaceAll(_ next: [VocabularyEntry]) { save(next) }

    private func save(_ next: [VocabularyEntry]) {
        entries = next
        defaults.set(try? JSONEncoder().encode(next), forKey: Self.storageKey)
    }

    /// Replaces whole words or phrases the model mishears. Longer phrases win, and a
    /// replacement is never processed again.
    nonisolated static func apply(_ text: String, entries: [VocabularyEntry]) -> String {
        let rules = entries.filter { !$0.heardAs.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.term.isEmpty }
            .sorted { $0.heardAs.count > $1.heardAs.count }
        guard !rules.isEmpty else { return text }
        let pattern = "(?<![\\p{L}\\p{N}_])(?:" + rules.map { NSRegularExpression.escapedPattern(for: $0.heardAs) }.joined(separator: "|") + ")(?![\\p{L}\\p{N}_])"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let original = text as NSString
        let result = NSMutableString(string: text)
        for match in regex.matches(in: text, range: NSRange(location: 0, length: original.length)).reversed() {
            let heard = original.substring(with: match.range)
            if let rule = rules.first(where: { $0.heardAs.caseInsensitiveCompare(heard) == .orderedSame }) {
                result.replaceCharacters(in: match.range, with: rule.term)
            }
        }
        return result as String
    }
}
