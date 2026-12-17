import AppKit
import ApplicationServices
import NaturalLanguage
import os

/// What Speek reads to spell your words right, captured when you start speaking.
///
/// Like Wispr Flow and Superwhisper, it reads through Accessibility: the field you are
/// typing in, the text of the window around it (a chat, an email thread, a document),
/// the website, and anything you copied just before or while speaking. Many apps draw
/// text that Accessibility cannot see, so if you allow Screen Recording it also takes one
/// screenshot of the window as you start and reads it with on-device OCR (like VoiceInk
/// and Aqua), then discards the image. Nothing is stored or sent anywhere.
@MainActor
final class ContextReader {
    enum Source: String, CaseIterable {
        case field = "speek.context.field"
        case window = "speek.context.window"
        case clipboard = "speek.context.clipboard"
        case screenshot = "speek.context.screenshot"

        var isOn: Bool { UserDefaults.standard.object(forKey: rawValue) as? Bool ?? true }
    }

    private static let logger = Logger(subsystem: "com.aveekpatra.speek", category: "Context")
    private(set) var appName = ""
    private(set) var windowTitle = ""
    private(set) var domain = ""
    /// Window text near the cursor (the message you are replying to), for Polished.
    private(set) var screenText = ""
    private var fieldTerms: [String] = []
    private var windowTask: Task<WindowReading, Never>?
    private var screenTask: Task<ScreenReading, Never>?
    private var clipboardCount = 0
    private var clipboardWasRecent = false

    struct WindowReading: Sendable {
        var terms: [String] = []
        var domain = ""
        var characters = 0
        var excerpt = ""
    }

    struct ScreenReading: Sendable {
        var terms: [String] = []
        var excerpt = ""
    }

    /// The text nearest the cursor comes first in an Accessibility walk; a screenshot reads
    /// top to bottom, so its last lines are the newest messages. Capped at 600 characters.
    nonisolated static func excerpt(_ lines: [String], fromEnd: Bool) -> String {
        let picked = fromEnd ? Array(lines.suffix(15)) : Array(lines.prefix(15))
        let text = picked.joined(separator: "\n")
        return String(fromEnd ? text.suffix(600) : text.prefix(600))
    }

    /// Starts reading at the beginning of a dictation. The window walk runs in the background.
    func begin(appName: String, target: VoiceTarget?, pid: pid_t?) {
        cancel()
        self.appName = appName
        domain = ""
        screenText = ""
        fieldTerms = []
        windowTitle = pid.map(Self.windowTitle(pid:)) ?? ""
        clipboardCount = NSPasteboard.general.changeCount
        clipboardWasRecent = ClipboardWatch.shared.changedWithin(seconds: 3)

        if Source.field.isOn, let target, let value = Self.fieldValue(target) {
            fieldTerms = TermExtractor.terms(fromText: value, limit: 30)
        }
        guard Source.window.isOn || Source.screenshot.isOn, let pid, AXIsProcessTrusted() else { return }
        let readWindow = Source.window.isOn
        let screenshot = Source.screenshot.isOn && CGPreflightScreenCaptureAccess()
        // Both reads run while you speak. Accessibility gives exact text; the screenshot
        // catches apps that draw their text without exposing it (many Electron apps).
        if readWindow {
            windowTask = Task.detached(priority: .userInitiated) {
                var reading = WindowReading()
                let walk = AXWindowText.read(pid: pid, budget: 0.35)
                reading.domain = walk.domain
                reading.characters = walk.lines.reduce(0) { $0 + $1.count }
                reading.terms = await TermExtractor.terms(fromLines: walk.lines, limit: 40)
                reading.excerpt = ContextReader.excerpt(walk.lines, fromEnd: false)
                return reading
            }
        }
        if screenshot {
            screenTask = Task.detached(priority: .userInitiated) {
                guard let window = await ScreenCaptureService.shared.captureFocusedWindowText() else { return ScreenReading() }
                return ScreenReading(terms: await TermExtractor.terms(fromLines: window.lines, limit: 40),
                                     excerpt: ContextReader.excerpt(window.lines, fromEnd: true))
            }
        }
    }

    func cancel() {
        windowTask?.cancel()
        windowTask = nil
        screenTask?.cancel()
        screenTask = nil
    }

    /// Terms for this dictation, best first: the field, your vocabulary, the clipboard,
    /// then the window. Waits briefly for a window read that is still running.
    func terms(vocabulary: [String], wait: Duration = .milliseconds(250)) async -> [String] {
        // Both reads had the whole time you were speaking. Whatever is not ready within
        // a moment of release is skipped: context must never hold up your text.
        let windowTask = self.windowTask, screenTask = self.screenTask
        async let windowRead: WindowReading? = {
            guard let task = windowTask else { return nil }
            return await Deadline.value(within: wait) { await task.value }
        }()
        async let screenRead: ScreenReading? = {
            guard let task = screenTask else { return nil }
            return await Deadline.value(within: wait) { await task.value }
        }()
        let window = await windowRead ?? WindowReading()
        let screenReading = await screenRead ?? ScreenReading()
        let screen = screenReading.terms
        if screenTask != nil, screen.isEmpty { Self.logger.notice("Screenshot context not ready in time; skipped") }
        if !window.domain.isEmpty { domain = window.domain }
        // Accessibility text is exact; apps that hide theirs fall back to the screenshot.
        screenText = window.excerpt.count >= 80 ? window.excerpt : (screenReading.excerpt.isEmpty ? window.excerpt : screenReading.excerpt)
        var clipboard: [String] = []
        let copiedDuring = NSPasteboard.general.changeCount != clipboardCount
        if Source.clipboard.isOn, clipboardWasRecent || copiedDuring,
           let text = NSPasteboard.general.string(forType: .string), text.count <= 20_000 {
            clipboard = TermExtractor.terms(fromText: text, limit: 20)
        }
        var seen = Set<String>()
        var result: [String] = []
        for term in fieldTerms + vocabulary + clipboard + window.terms + screen where seen.insert(term.lowercased()).inserted {
            result.append(term)
        }
        return result
    }

    /// "Google Chrome, mail.google.com (Inbox)" for the refiner.
    var destination: String {
        var parts = appName
        if !domain.isEmpty { parts += ", " + domain }
        if !windowTitle.isEmpty, windowTitle != appName { parts += " (" + String(windowTitle.prefix(80)) + ")" }
        return parts
    }

    private static func fieldValue(_ target: VoiceTarget) -> String? {
        if let textView = target.localTextView { return textView.string }
        var value: CFTypeRef?
        AXUIElementSetMessagingTimeout(target.element, 0.15)
        guard AXUIElementCopyAttributeValue(target.element, kAXValueAttribute as CFString, &value) == .success,
              let text = value as? String, text.utf16.count <= 200_000 else { return nil }
        return String(text.suffix(20_000))
    }

    private static func windowTitle(pid: pid_t) -> String {
        guard AXIsProcessTrusted() else { return "" }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return "" }
        var title: CFTypeRef?
        AXUIElementCopyAttributeValue(unsafeBitCast(window, to: AXUIElement.self), kAXTitleAttribute as CFString, &title)
        return (title as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

/// Reads the text of the focused window through the Accessibility tree, nearest to the
/// cursor first, within a time budget. One IPC call per element.
enum AXWindowText {
    struct Result { var lines: [String] = []; var domain = "" }

    private static let textRoles: Set<String> = [
        "AXStaticText", "AXTextArea", "AXTextField", "AXHeading", "AXLink", "AXCell", "AXButton",
        "AXMenuButton", "AXRadioButton", "AXTab", "AXComboBox", "AXGroup", "AXRow"
    ]
    private static let skipRoles: Set<String> = ["AXSecureTextField", "AXMenuBar", "AXMenu", "AXScrollBar", "AXImage", "AXToolbar"]

    static func read(pid: pid_t, budget: TimeInterval) -> Result {
        let deadline = Date().addingTimeInterval(budget)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var result = Result()
        var seenText = Set<String>()
        var characters = 0

        var roots: [AXUIElement] = []
        // The region around the cursor (the message list, the email thread) comes first.
        if let focused = element(app, kAXFocusedUIElementAttribute) {
            var node = focused
            for _ in 0..<4 { if let parent = element(node, kAXParentAttribute) { node = parent } }
            roots.append(node)
        }
        if let window = element(app, kAXFocusedWindowAttribute) { roots.append(window) }

        let names = [kAXRoleAttribute, kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                     kAXChildrenAttribute, "AXVisibleChildren", "AXURL"] as CFArray
        var visited = 0
        for root in roots {
            var queue = [root]
            var index = 0
            while index < queue.count, Date() < deadline, visited < 6_000, characters < 30_000 {
                let node = queue[index]; index += 1; visited += 1
                AXUIElementSetMessagingTimeout(node, 0.05)
                var valuesRef: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(node, names, [], &valuesRef) == .success,
                      let values = valuesRef as? [Any], values.count == 7 else { continue }
                let role = values[0] as? String ?? ""
                if skipRoles.contains(role) { continue }
                if role == "AXWebArea", result.domain.isEmpty, let url = values[6] as? URL, let host = url.host() {
                    result.domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                }
                if textRoles.contains(role) {
                    for value in [values[1], values[2], values[3]] {
                        guard let text = value as? String else { continue }
                        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard clean.count >= 2, clean.count <= 5_000, seenText.insert(clean).inserted else { continue }
                        result.lines.append(clean)
                        characters += clean.count
                    }
                }
                // Lists and tables: only the rows on screen.
                let children = (values[5] as? [AXUIElement]).flatMap { $0.isEmpty ? nil : $0 } ?? (values[4] as? [AXUIElement]) ?? []
                queue.append(contentsOf: children.prefix(400))
            }
        }
        return result
    }

    private static func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }
}

/// Remembers when the clipboard last changed, so text copied just before dictating counts
/// as context. Checks a counter twice a second; reads nothing until a dictation starts.
@MainActor
final class ClipboardWatch {
    static let shared = ClipboardWatch()
    private var count = NSPasteboard.general.changeCount
    private var changedAt = Date.distantPast
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        timer?.tolerance = 0.25
    }

    private func check() {
        let current = NSPasteboard.general.changeCount
        if current != count { count = current; changedAt = Date() }
    }

    func changedWithin(seconds: TimeInterval) -> Bool {
        check()
        return Date().timeIntervalSince(changedAt) <= seconds
    }
}

/// Picks the words worth spelling right from on-screen text: people, companies, products,
/// code identifiers, acronyms. Ordinary words are skipped; they need no help.
enum TermExtractor {
    /// Menu and toolbar words that appear in every window.
    static let chrome: Set<String> = [
        "file", "edit", "view", "window", "help", "format", "insert", "tools", "go", "history", "bookmarks",
        "profiles", "tab", "new", "open", "save", "share", "search", "settings", "preferences", "today",
        "inbox", "sent", "drafts", "archive", "trash", "reply", "forward", "send", "cancel", "done", "ok"
    ]

    /// Splits running text into sentences so a capital at a sentence start is not taken for a name.
    @MainActor
    static func terms(fromText text: String, limit: Int) -> [String] {
        var lines: [String] = []
        for paragraph in text.split(whereSeparator: \.isNewline) {
            let line = String(paragraph)
            line.enumerateSubstrings(in: line.startIndex..., options: [.bySentences]) { sentence, _, _, _ in
                if let sentence { lines.append(sentence.trimmingCharacters(in: .whitespaces)) }
            }
        }
        return terms(fromLines: lines, limit: limit)
    }

    @MainActor
    static func terms(fromLines lines: [String], limit: Int) -> [String] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        func add(_ term: String) {
            let clean = term.trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!?()[]{}\"'“”‘’<>|*"))
            guard clean.count >= 3, clean.count <= 40, !chrome.contains(clean.lowercased()) else { return }
            if counts[clean] == nil { order.append(clean) }
            counts[clean, default: 0] += 1
        }
        let lines = lines.flatMap { line -> [String] in
            guard line.count > 200 else { return [line] }
            var sentences: [String] = []
            line.enumerateSubstrings(in: line.startIndex..., options: [.bySentences]) { sentence, _, _, _ in
                if let sentence { sentences.append(sentence.trimmingCharacters(in: .whitespaces)) }
            }
            return sentences
        }
        for line in lines.prefix(600) {
            for name in personAndOrganizationNames(in: line) { add(name) }
            let words = line.split(whereSeparator: { $0.isWhitespace })
            for (index, raw) in words.enumerated() {
                let word = String(raw)
                if isDistinctive(word, atLineStart: index == 0) { add(word) }
            }
        }
        // Frequent first, then in reading order.
        let ranked = order.enumerated().sorted { a, b in
            let ca = counts[a.element] ?? 0, cb = counts[b.element] ?? 0
            return ca != cb ? ca > cb : a.offset < b.offset
        }.map(\.element)
        return Array(ranked.prefix(limit))
    }

    @MainActor
    static func isDistinctive(_ raw: String, atLineStart: Bool) -> Bool {
        let word = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!?()[]{}\"'“”‘’<>|*"))
        guard word.count >= 3, word.count <= 40, word.contains(where: \.isLetter) else { return false }
        if word.contains("://") || word.hasPrefix("www.") { return false }
        let letters = word.filter(\.isLetter)
        let innerCapital = word.dropFirst().contains(where: \.isUppercase) && word.contains(where: \.isLowercase)
        let acronym = letters.count >= 2 && letters.count <= 6 && letters.allSatisfy(\.isUppercase) && word.count <= 8
        let mixed = word.contains(where: \.isNumber) && word.contains(where: \.isLetter) && !word.contains(":")
        let identifier = word.contains("_") || (word.hasPrefix("@") && word.count > 2) || (word.hasPrefix("#") && word.count > 2)
        if innerCapital || acronym || mixed || identifier { return true }
        // A capitalized word inside a line that the dictionary does not know is likely a name.
        guard !atLineStart, let first = word.first, first.isUppercase, word.dropFirst().allSatisfy({ $0.isLowercase || $0 == "-" || $0 == "'" }) else { return false }
        return NSSpellChecker.shared.checkSpelling(of: word.lowercased(), startingAt: 0).location != NSNotFound
    }

    /// Multi-word names ("Jan Novak", "Hacker News") found by the on-device tagger.
    static func personAndOrganizationNames(in text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var names: [String] = []
        let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: options) { tag, range in
            if let tag, [.personalName, .organizationName].contains(tag) {
                let name = String(text[range])
                if name.contains(" ") { names.append(name) }
            }
            return true
        }
        return names
    }
}
