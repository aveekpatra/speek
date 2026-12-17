import AppKit
import NaturalLanguage

/// Fast, rule-based cleanup that runs on every dictation, before and independent of the
/// language model: filler sounds, stutters, spacing, and punctuation slips. It never
/// rewords, so it is safe for any language and any app.
enum TextCleanup {
    /// Hesitation sounds only. Words with meaning ("like", "so", "actually") are left to
    /// the refiner, which can tell filler use from real use.
    static let fillers: [String] = [
        "um", "umm", "ummm", "uh", "uhh", "uhhh", "uhm", "uhmm", "erm", "errm",
        "hmm", "hmmm", "hm", "mm", "mmm", "mhm", "ah", "ahh", "eh", "ehh", "ehm", "eee", "eeh", "öhm", "äh", "ähm"
    ]

    /// Words that people repeat on purpose ("that that", "had had", "no no").
    static let intentionalRepeats: Set<String> = [
        "that", "had", "very", "really", "so", "no", "yes", "yeah", "bye", "ha", "haha", "la",
        "now", "many", "much", "far", "long", "is", "do", "go", "come", "more", "ano", "ne", "jo", "tak"
    ]

    static func clean(_ text: String) -> String {
        var output = text
        output = removeBracketed(output)
        output = removeFillers(output)
        output = collapseStutters(output)
        output = fixNegations(output)
        output = tidyPunctuation(output)
        // Only fillers were spoken: nothing to type.
        return output.contains(where: { $0.isLetter || $0.isNumber }) ? output : ""
    }

    /// Negations without their apostrophe, as speech recognition often writes them.
    static let contractions: [String: String] = [
        "cant": "can't", "dont": "don't", "doesnt": "doesn't", "didnt": "didn't", "isnt": "isn't",
        "arent": "aren't", "wasnt": "wasn't", "werent": "weren't", "wont": "won't", "wouldnt": "wouldn't",
        "couldnt": "couldn't", "shouldnt": "shouldn't", "havent": "haven't", "hasnt": "hasn't",
        "hadnt": "hadn't", "mustnt": "mustn't", "neednt": "needn't"
    ]

    /// Words that usually follow "isn't": a state, a place, "yet".
    static let afterIsnt: Set<String> = [
        "ready", "working", "done", "finished", "fixed", "broken", "here", "there", "available", "open",
        "closed", "yet", "right", "true", "going", "coming", "enough", "set", "live", "up", "out", "on",
        "off", "too", "very", "really", "quite", "possible", "clear", "sure", "loading", "responding", "running"
    ]

    /// Speech recognition often loses the "n't" of a negation, which flips the meaning.
    /// Missing apostrophes come back ("cant" to "can't"). Two sound-alikes that cannot be
    /// right where they stand are fixed from the words around them: "ice" between a noun or
    /// pronoun and a state ("the design ice ready") is "isn't", and "doe" before a verb
    /// ("doe merge that") is "don't". Real uses ("ice cream", "the doe ran") are left alone.
    static func fixNegations(_ text: String) -> String {
        var output = text
        for (bare, fixed) in contractions {
            guard output.range(of: bare, options: .caseInsensitive) != nil,
                  let regex = try? NSRegularExpression(pattern: "\\b" + bare + "\\b", options: [.caseInsensitive]) else { continue }
            for match in regex.matches(in: output, range: NSRange(output.startIndex..., in: output)).reversed() {
                guard let range = Range(match.range, in: output) else { continue }
                output.replaceSubrange(range, with: keepingCase(of: output[range], fixed))
            }
        }
        let lower = output.lowercased()
        guard lower.contains("ice") || lower.contains("doe") else { return output }

        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = output
        var tokens: [(range: Range<String.Index>, tag: NLTag?)] = []
        tagger.enumerateTags(in: output.startIndex..<output.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitWhitespace]) { tag, range in
            tokens.append((range, tag))
            return true
        }
        var replacements: [(Range<String.Index>, String)] = []
        for (i, token) in tokens.enumerated() {
            let word = output[token.range].lowercased()
            guard word == "ice" || word == "doe" else { continue }
            let previous = i > 0 ? tokens[i - 1] : nil
            guard i + 1 < tokens.count else { continue }
            let next = tokens[i + 1]
            let nextWord = output[next.range].lowercased()
            if word == "ice" {
                guard let previous, previous.tag == .noun || previous.tag == .pronoun else { continue }
                let state = next.tag == .adjective || next.tag == .adverb
                    || (next.tag == .verb && nextWord.hasSuffix("ing")) || afterIsnt.contains(nextWord)
                guard state else { continue }
                replacements.append((token.range, keepingCase(of: output[token.range], "isn't")))
            } else {
                guard next.tag == .verb, previous?.tag != .determiner, previous?.tag != .adjective else { continue }
                replacements.append((token.range, keepingCase(of: output[token.range], "don't")))
            }
        }
        for (range, word) in replacements.reversed() { output.replaceSubrange(range, with: word) }
        return output
    }

    private static func keepingCase(of original: Substring, _ word: String) -> String {
        original.first?.isUppercase == true ? word.prefix(1).uppercased() + word.dropFirst() : word
    }

    /// Sound tags some models emit: "[laughs]", "(coughs)".
    static func removeBracketed(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s*[\[\(\{][^\]\)\}]{0,40}[\]\)\}]\s*"#, with: " ", options: .regularExpression)
    }

    static func removeFillers(_ text: String) -> String {
        let alternatives = fillers.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        // The filler with the comma or ellipsis that usually trails it.
        let pattern = "(?<![\\p{L}\\p{N}'’-])(?:" + alternatives + ")(?![\\p{L}\\p{N}'’-])(?:\\s*[,…]|\\.{3})?"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    /// "I I think" and "the the" become one word; "we should, we should meet" becomes one
    /// phrase (up to three words repeated right away).
    static func collapseStutters(_ text: String) -> String {
        var output = text
        for length in stride(from: 3, through: 1, by: -1) {
            let word = "[\\p{L}\\p{N}'’]+"
            let phrase = Array(repeating: word, count: length).joined(separator: "\\s+")
            let pattern = "(?<![\\p{L}\\p{N}'’])(" + phrase + ")(?:[\\s,\\-–]+\\1)+(?![\\p{L}\\p{N}'’])"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let ns = output as NSString
            let result = NSMutableString(string: output)
            for match in regex.matches(in: output, range: NSRange(location: 0, length: ns.length)).reversed() {
                let repeated = ns.substring(with: match.range(at: 1))
                if length == 1, intentionalRepeats.contains(repeated.lowercased()) { continue }
                if repeated.allSatisfy(\.isNumber) { continue }
                result.replaceCharacters(in: match.range, with: repeated)
            }
            output = result as String
        }
        return output
    }

    static func tidyPunctuation(_ text: String) -> String {
        var output = text
        let rules: [(String, String)] = [
            (#"[ \t]{2,}"#, " "),
            (#"[ \t]+([,.;:!?…])"#, "$1"),        // no space before punctuation
            (#",\s*([.!?])"#, "$1"),               // ",." left by a removed filler
            (#"([,;:])\s*,"#, "$1"),               // doubled commas
            (#"(^|[.!?]\s+),\s*"#, "$1"),          // a comma that now starts a sentence
            (#"([.!?])\1+"#, "$1"),
            (#"\s+\n"#, "\n"),
            (#"\n[ \t]+"#, "\n")
        ]
        for (pattern, template) in rules {
            output = output.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        output = output.trimmingCharacters(in: .whitespacesAndNewlines)
        output = output.trimmingCharacters(in: CharacterSet(charactersIn: ",;"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return capitalizeSentenceStarts(output)
    }

    /// Capital letter at the start and after sentence ends, when removing a filler left a
    /// lowercase word there.
    static func capitalizeSentenceStarts(_ text: String) -> String {
        let characters = Array(text)
        var result = ""
        result.reserveCapacity(text.count)
        var capitalizeNext = true
        for (index, character) in characters.enumerated() {
            if capitalizeNext, character.isLetter {
                result += String(character).uppercased()
                capitalizeNext = false
                continue
            }
            if ".!?".contains(character) {
                // Only a real sentence end: "example.com" and "3.5" keep going.
                let next = index + 1 < characters.count ? characters[index + 1] : " "
                capitalizeNext = next.isWhitespace
            } else if character == "\n" {
                capitalizeNext = true
            } else if !character.isWhitespace && !"\"'“‘(".contains(character) {
                capitalizeNext = false
            }
            result.append(character)
        }
        return result
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }
}

/// Snaps misheard names to the spelling on screen or in your vocabulary when they sound
/// the same ("Avik" to "Aveek", "fluid audio" to "FluidAudio"). Only words the dictionary
/// does not know are touched, so ordinary words never turn into names.
enum TermSnapper {
    @MainActor
    static func snap(_ text: String, terms: [String]) -> String {
        let candidates = terms.filter { $0.count >= 4 && $0.count <= 30 && !$0.contains(" ") && $0.contains(where: \.isLetter) }
        guard !candidates.isEmpty else { return text }
        let keyed = candidates.map { (term: $0, key: phoneticKey($0), plain: $0.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let ns = text as NSString
        guard let regex = try? NSRegularExpression(pattern: "[\\p{L}\\p{N}'’]+") else { return text }
        let words = regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { (range: $0.range, word: ns.substring(with: $0.range)) }
        let result = NSMutableString(string: text)
        var index = words.count - 1
        while index >= 0 {
            // Two spoken words for one written term: "fluid audio".
            if index > 0 {
                let pair = (words[index - 1].word + words[index].word).lowercased()
                let between = ns.substring(with: NSRange(location: NSMaxRange(words[index - 1].range),
                                                         length: words[index].range.location - NSMaxRange(words[index - 1].range)))
                if between.allSatisfy(\.isWhitespace), let match = keyed.first(where: { $0.plain == pair }) {
                    let range = NSRange(location: words[index - 1].range.location, length: NSMaxRange(words[index].range) - words[index - 1].range.location)
                    result.replaceCharacters(in: range, with: match.term)
                    index -= 2
                    continue
                }
            }
            let word = words[index].word
            if let term = match(word, in: keyed) { result.replaceCharacters(in: words[index].range, with: term) }
            index -= 1
        }
        return result as String
    }

    @MainActor
    private static func match(_ word: String, in keyed: [(term: String, key: String, plain: String)]) -> String? {
        guard word.count >= 3, word.contains(where: \.isLetter) else { return nil }
        let lower = word.lowercased()
        if let exact = keyed.first(where: { $0.plain == lower }) { return exact.term == word ? nil : exact.term }
        guard NSSpellChecker.shared.checkSpelling(of: lower, startingAt: 0).location != NSNotFound else { return nil }
        let key = phoneticKey(word)
        guard key.count >= 2 else { return nil }
        let hits = keyed.filter { candidate in
            candidate.key == key && candidate.plain.first == lower.first && abs(candidate.plain.count - lower.count) <= 2
                && distance(candidate.plain, lower) * 2 <= max(candidate.plain.count, lower.count)
        }
        return hits.count == 1 ? hits[0].term : nil
    }

    /// A rough sound skeleton: the first letter, then consonants with voiced and unvoiced
    /// pairs merged and repeats collapsed. "Aveek", "Avik", and "Avig" all become "afk".
    static func phoneticKey(_ word: String) -> String {
        var s = word.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter(\.isLetter)
        for (from, to) in [("ph", "f"), ("ck", "k"), ("qu", "kw"), ("x", "ks"), ("sch", "sk"), ("th", "t")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        guard let first = s.first else { return "" }
        let merge: [Character: Character] = ["b": "p", "d": "t", "g": "k", "c": "k", "q": "k", "v": "f", "z": "s", "j": "k"]
        var key = String(merge[first] ?? first)
        for character in s.dropFirst() where !"aeiouyhw".contains(character) {
            let mapped = merge[character] ?? character
            if key.last != mapped { key.append(mapped) }
        }
        return key
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var previous = row[0]; row[0] = i
            for j in 1...b.count {
                let current = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                previous = current
            }
        }
        return row[b.count]
    }
}
