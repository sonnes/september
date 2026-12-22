import Foundation

/// One change of the text of the Write paper: `replacement` takes the place
/// of `range`, and then `selection` is the selection, in the new text.
public struct WriteEdit: Equatable, Sendable {
    public let range: NSRange
    public let replacement: String
    public let selection: NSRange

    public init(range: NSRange, replacement: String, selection: NSRange) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
    }
}

/// The editing rules of the Write paper. Each rule reads the plain Markdown
/// and the selection, and gives one edit, or nil when it does not apply.
/// The offsets are UTF-16 units.
public enum WriteRules {
    // MARK: - Lines

    /// The line that holds `location`, with no line break.
    static func lineRange(in text: NSString, at location: Int) -> NSRange {
        var start = 0
        var end = 0
        var contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: min(location, text.length), length: 0))
        return NSRange(location: start, length: contentsEnd - start)
    }

    /// True when the line that starts at `location` is between two fences.
    static func inFence(_ text: NSString, before location: Int) -> Bool {
        var inFence = false
        var start = 0
        while start < location {
            var lineStart = 0
            var end = 0
            var contentsEnd = 0
            text.getLineStart(&lineStart, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: start, length: 0))
            guard end <= location, end > start else { break }
            let line = WriteLine.parse(text.substring(with: NSRange(location: lineStart, length: contentsEnd - lineStart)) as NSString, inFence: inFence)
            inFence = WriteLine.fenceState(after: line, inFence: inFence)
            start = end
        }
        return inFence
    }

    // MARK: - Return, Tab, and typing

    /// Return. On a list item, a task, or a quote, the next line gets the
    /// same marker, with the next number. On a marker with no text, Return
    /// clears the marker.
    public static func newline(in text: String, selection: NSRange) -> WriteEdit? {
        let ns = text as NSString
        let line = lineRange(in: ns, at: selection.location)
        guard selection.upperBound <= line.upperBound else { return nil }
        let parsed = WriteLine.parse(ns.substring(with: line) as NSString, inFence: inFence(ns, before: line.location))
        guard parsed.kind.isListItem || parsed.kind == .quote, parsed.prefixLength > 0 else { return nil }
        let body = ns.substring(with: NSRange(location: line.location + parsed.prefixLength, length: line.length - parsed.prefixLength))
        if body.trimmingCharacters(in: .whitespaces).isEmpty {
            return WriteEdit(range: line, replacement: "", selection: NSRange(location: line.location, length: 0))
        }
        let prefix = ns.substring(with: NSRange(location: line.location, length: parsed.prefixLength))
        let indent = String(repeating: " ", count: parsed.indent)
        let marker: String
        switch parsed.kind {
        case .ordered(let number):
            let delimiter = prefix.trimmingCharacters(in: .whitespaces).last.map(String.init) ?? "."
            marker = "\(indent)\(number + 1)\(delimiter) "
        case .task:
            marker = "\(indent)\(bullet(of: prefix)) [ ] "
        case .bullet:
            marker = "\(indent)\(bullet(of: prefix)) "
        default:
            marker = "\(indent)> "
        }
        let replacement = "\n" + marker
        return WriteEdit(
            range: selection, replacement: replacement,
            selection: NSRange(location: selection.location + (replacement as NSString).length, length: 0))
    }

    private static func bullet(of prefix: String) -> Character {
        prefix.first { "-*+".contains($0) } ?? "-"
    }

    /// After a key: `[ ] ` at the start of a line becomes a task, `- [ ] `.
    public static func afterTyping(in text: String, caret: Int) -> WriteEdit? {
        let ns = text as NSString
        let line = lineRange(in: ns, at: caret)
        let typed = ns.substring(with: NSRange(location: line.location, length: caret - line.location))
        let spaces = typed.prefix { $0 == " " }
        guard typed.dropFirst(spaces.count) == "[ ] " else { return nil }
        let replacement = "\(spaces)- [ ] "
        let range = NSRange(location: line.location, length: caret - line.location)
        return WriteEdit(
            range: range, replacement: replacement,
            selection: NSRange(location: line.location + (replacement as NSString).length, length: 0))
    }

    /// Tab and Shift-Tab: a list item moves in or out by one level. In code,
    /// Tab types two spaces, and Shift-Tab takes two spaces off the line.
    public static func indent(in text: String, selection: NSRange, outdent: Bool) -> WriteEdit? {
        let ns = text as NSString
        let first = lineRange(in: ns, at: selection.location)
        let fenced = inFence(ns, before: first.location)
        let firstLine = WriteLine.parse(ns.substring(with: first) as NSString, inFence: fenced)
        if firstLine.kind == .code, !outdent {
            let spaces = String(repeating: " ", count: Metrics.WriteEditor.indentSpaces)
            return WriteEdit(range: selection, replacement: spaces, selection: NSRange(location: selection.location + spaces.count, length: 0))
        }
        guard firstLine.kind.isListItem || firstLine.kind == .code else { return nil }
        let last = lineRange(in: ns, at: selection.upperBound)
        let block = NSRange(location: first.location, length: last.upperBound - first.location)
        var lines: [String] = []
        var deltas: [Int] = []
        ns.substring(with: block).enumerateLines { line, _ in lines.append(line) }
        if lines.isEmpty { lines = [""] }
        let unit = String(repeating: " ", count: Metrics.WriteEditor.indentSpaces)
        let changed = lines.map { line -> String in
            if outdent {
                let removed = min(line.prefix { $0 == " " }.count, unit.count)
                deltas.append(-removed)
                return String(line.dropFirst(removed))
            }
            deltas.append(unit.count)
            return unit + line
        }
        guard deltas.contains(where: { $0 != 0 }) else { return nil }
        let replacement = changed.joined(separator: "\n")
        let total = deltas.reduce(0, +)
        let location = max(first.location, selection.location + deltas[0])
        let length = selection.length == 0 ? 0 : max(0, selection.length + total - deltas[0])
        return WriteEdit(range: block, replacement: replacement, selection: NSRange(location: location, length: length))
    }

    // MARK: - Marks

    /// Bold (`**`), Italic (`*`), Code (`` ` ``), and Strikethrough (`~~`).
    /// A selection gets the mark, or loses it when it has it. With no
    /// selection, the caret goes between a new pair, or steps out of the
    /// mark when the end of the mark is after it.
    public static func wrap(in text: String, selection: NSRange, marker: String) -> WriteEdit? {
        let ns = text as NSString
        let width = (marker as NSString).length
        func has(_ location: Int) -> Bool {
            location >= 0 && location + width <= ns.length && ns.substring(with: NSRange(location: location, length: width)) == marker
        }
        if selection.length == 0 {
            if has(selection.location) {
                let after = NSRange(location: selection.location + width, length: 0)
                return WriteEdit(range: NSRange(location: selection.location, length: 0), replacement: "", selection: after)
            }
            return WriteEdit(
                range: selection, replacement: marker + marker,
                selection: NSRange(location: selection.location + width, length: 0))
        }
        if has(selection.location - width), has(selection.upperBound) {
            let outer = NSRange(location: selection.location - width, length: selection.length + 2 * width)
            return WriteEdit(
                range: outer, replacement: ns.substring(with: selection),
                selection: NSRange(location: outer.location, length: selection.length))
        }
        if selection.length >= 2 * width, has(selection.location), has(selection.upperBound - width) {
            let inner = NSRange(location: selection.location + width, length: selection.length - 2 * width)
            return WriteEdit(range: selection, replacement: ns.substring(with: inner), selection: NSRange(location: selection.location, length: inner.length))
        }
        return WriteEdit(
            range: selection, replacement: marker + ns.substring(with: selection) + marker,
            selection: NSRange(location: selection.location + width, length: selection.length))
    }

    /// Command-K: `[selection](url)`. With no URL, the caret goes between
    /// the parentheses.
    public static func link(in text: String, selection: NSRange, url: String?) -> WriteEdit {
        let label = (text as NSString).substring(with: selection)
        let replacement = "[\(label)](\(url ?? ""))"
        let length = (replacement as NSString).length
        let caret = url == nil ? selection.location + length - 1 : selection.location + length
        return WriteEdit(range: selection, replacement: replacement, selection: NSRange(location: caret, length: 0))
    }

    /// Command-Option-1 to 6: the line becomes a heading of `level`, in the
    /// place of its marker. A heading of the same level becomes body text.
    public static func heading(level: Int, in text: String, selection: NSRange) -> WriteEdit? {
        let ns = text as NSString
        let line = lineRange(in: ns, at: selection.location)
        let parsed = WriteLine.parse(ns.substring(with: line) as NSString, inFence: inFence(ns, before: line.location))
        guard parsed.kind != .code, parsed.kind != .fence else { return nil }
        let prefix = NSRange(location: line.location, length: parsed.prefixLength)
        let replacement = parsed.kind == .heading(level: level) ? "" : String(repeating: "#", count: level) + " "
        let delta = (replacement as NSString).length - prefix.length
        let location = max(line.location + (replacement as NSString).length, selection.location + delta)
        return WriteEdit(range: prefix, replacement: replacement, selection: NSRange(location: location, length: selection.length))
    }

    /// Checks or unchecks the task on the line that starts at `line`.
    public static func toggleTask(in text: NSString, line: Int) -> WriteEdit? {
        let range = lineRange(in: text, at: line)
        let parsed = WriteLine.parse(text.substring(with: range) as NSString, inFence: false)
        guard case .task(let checked) = parsed.kind else { return nil }
        let box = text.range(of: "[", range: range)
        guard box.location != NSNotFound else { return nil }
        let mark = NSRange(location: box.location + 1, length: 1)
        return WriteEdit(range: mark, replacement: checked ? " " : "x", selection: NSRange(location: mark.upperBound, length: 0))
    }

    // MARK: - The caret of the input bar

    /// The line at the caret for the input bar. When the caret is in the
    /// prose of a line, the line leaves out its structural prefix, such as
    /// `# ` or `- [ ] `, and the caret moves back by its length.
    public static func caret(in text: String, selection: NSRange, inFence: Bool = false) -> EditorCaret {
        let ns = text as NSString
        let line = lineRange(in: ns, at: selection.location)
        let lineText = ns.substring(with: line)
        let caret = selection.location - line.location
        let parsed = WriteLine.parse(lineText as NSString, inFence: inFence)
        guard parsed.prefixLength > 0, caret >= parsed.prefixLength else {
            return EditorCaret(text: lineText, caret: caret, length: selection.length)
        }
        return EditorCaret(
            text: (lineText as NSString).substring(from: parsed.prefixLength), caret: caret - parsed.prefixLength,
            length: selection.length)
    }
}

/// The completion of a `[[` link to another document.
public enum WriteCompletion {
    /// The most titles that the list shows.
    public static let limit = 6

    /// The `[[` and the typed part of a title before the caret.
    public struct Token: Equatable, Sendable {
        public let range: NSRange
        public let query: String

        public init(range: NSRange, query: String) {
            self.range = range
            self.query = query
        }
    }

    /// The open `[[` link that ends at `caret`, or nil.
    public static func token(in text: NSString, caret: Int) -> Token? {
        let line = WriteRules.lineRange(in: text, at: caret)
        let before = NSRange(location: line.location, length: caret - line.location)
        guard before.length >= 2, let match = pattern.firstMatch(in: text as String, range: before) else { return nil }
        return Token(range: match.range, query: text.substring(with: match.range(at: 1)))
    }

    /// The titles that start with `query`, then the titles that hold it,
    /// with no regard to case.
    public static func matches(_ titles: [String], query: String) -> [String] {
        guard !query.isEmpty else { return Array(titles.prefix(limit)) }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let starts = titles.filter { $0.range(of: query, options: options.union(.anchored)) != nil }
        let holds = titles.filter { !starts.contains($0) && $0.range(of: query, options: options) != nil }
        return Array((starts + holds).prefix(limit))
    }

    /// Writes `[[title]]` in the place of the token, and the `]]` after it
    /// that the user already typed.
    public static func complete(_ token: Token, title: String, in text: NSString) -> WriteEdit {
        var range = token.range
        if range.upperBound + 2 <= text.length, text.substring(with: NSRange(location: range.upperBound, length: 2)) == "]]" {
            range.length += 2
        }
        let replacement = "[[\(title)]]"
        return WriteEdit(
            range: range, replacement: replacement,
            selection: NSRange(location: range.location + (replacement as NSString).length, length: 0))
    }

    /// The open `[` of an audio tag that ends at `caret`, or nil. The `[`
    /// starts the line or follows a space, and is not the box of a task, in
    /// code, or the first half of a `[[` link.
    public static func audioTagToken(in text: NSString, caret: Int) -> Token? {
        let line = WriteRules.lineRange(in: text, at: caret)
        let before = NSRange(location: line.location, length: caret - line.location)
        guard before.length >= 1, let match = audioTagPattern.firstMatch(in: text as String, range: before) else { return nil }
        let prefix = text.substring(with: NSRange(location: line.location, length: match.range.location - line.location))
        if prefix.wholeMatch(of: #/\s*[-*+] /#) != nil { return nil }
        if prefix.filter({ $0 == "`" }).count % 2 == 1 { return nil }
        if WriteRules.inFence(text, before: line.location) { return nil }
        return Token(range: match.range, query: text.substring(with: match.range(at: 1)))
    }

    /// Writes `[tag]` in the place of the token, and one space after it
    /// unless a space follows. A `]` that the user typed after the caret
    /// becomes part of the tag.
    public static func completeAudioTag(_ token: Token, tag: String, in text: NSString) -> WriteEdit {
        var range = token.range
        if range.upperBound < text.length, text.character(at: range.upperBound) == 0x5D { range.length += 1 }
        let spaced = range.upperBound < text.length && text.character(at: range.upperBound) == 0x20
        let replacement = "[\(tag)]" + (spaced ? "" : " ")
        let end = range.location + (replacement as NSString).length + (spaced ? 1 : 0)
        return WriteEdit(range: range, replacement: replacement, selection: NSRange(location: end, length: 0))
    }

    private static let pattern = try! NSRegularExpression(pattern: #"\[\[([^\[\]\n]*)$"#)
    private static let audioTagPattern = try! NSRegularExpression(pattern: #"(?:^|(?<=[ \t]))\[([^\[\]\n]{0,40})$"#)
}

/// Find on the Write paper.
public enum WriteFind {
    /// Each place of `query` in `text`, with no regard to case or accents.
    public static func matches(of query: String, in text: NSString) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        var found: [NSRange] = []
        var search = NSRange(location: 0, length: text.length)
        while search.length > 0 {
            let match = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: search)
            guard match.location != NSNotFound, match.length > 0 else { break }
            found.append(match)
            search = NSRange(location: match.upperBound, length: text.length - match.upperBound)
        }
        return found
    }

    /// The count beside the Find field: `2 of 3`, or `No matches`.
    public static func count(current: Int?, total: Int) -> String {
        guard total > 0 else { return "No matches" }
        return "\((current ?? 0) + 1) of \(total)"
    }
}
