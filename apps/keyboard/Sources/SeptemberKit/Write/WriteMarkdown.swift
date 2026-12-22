import Foundation

/// The block of one line of Markdown on the Write paper.
public enum WriteLineKind: Equatable, Hashable, Sendable {
    case body
    case blank
    case heading(level: Int)
    case bullet
    case ordered(number: Int)
    case task(checked: Bool)
    case quote
    /// A ```` ``` ```` or `~~~` line, which opens or closes code.
    case fence
    /// A line between two fences.
    case code
    /// `---`, `***`, or `___`.
    case rule
    /// A `| … |` line of a pipe table.
    case table

    /// Code, a fence, and a table line show in the monospaced font.
    public var isMonospaced: Bool {
        switch self {
        case .fence, .code, .table: true
        default: false
        }
    }

    /// A list item: a bullet, a number, or a task.
    public var isListItem: Bool {
        switch self {
        case .bullet, .ordered, .task: true
        default: false
        }
    }
}

/// One line of Markdown: its block, its indent, and its structural prefix.
///
/// The prefix is the indent and the marker, such as `  - [ ] `. The paper
/// hangs it in the left margin, so that the prose of every block starts on
/// one edge. The offsets are UTF-16 units.
public struct WriteLine: Equatable, Sendable {
    public let kind: WriteLineKind
    /// The spaces before the marker.
    public let indent: Int
    /// The indent and the marker, or 0 when the line has no marker.
    public let prefixLength: Int

    public init(kind: WriteLineKind, indent: Int, prefixLength: Int) {
        self.kind = kind
        self.indent = indent
        self.prefixLength = prefixLength
    }

    /// The nesting level of a list item: one level for each two spaces.
    public var depth: Int { indent / 2 }

    /// Reads `line`, with no line break. `inFence` is true when the line is
    /// between two fences.
    public static func parse(_ line: String, inFence: Bool) -> WriteLine {
        parse(line as NSString, inFence: inFence)
    }

    public static func parse(_ line: NSString, inFence: Bool) -> WriteLine {
        let text = line as String
        let indent = text.prefix { $0 == " " }.utf16.count
        let rest = text.dropFirst(indent)
        if rest.hasPrefix("```") || rest.hasPrefix("~~~") {
            return WriteLine(kind: .fence, indent: indent, prefixLength: 0)
        }
        if inFence { return WriteLine(kind: .code, indent: 0, prefixLength: 0) }
        if rest.trimmingCharacters(in: .whitespaces).isEmpty {
            return WriteLine(kind: .blank, indent: 0, prefixLength: 0)
        }
        if let match = firstMatch(Pattern.heading, in: text) {
            let level = match.range(at: 1).length
            return WriteLine(kind: .heading(level: level), indent: 0, prefixLength: match.range.length)
        }
        if firstMatch(Pattern.rule, in: text) != nil {
            return WriteLine(kind: .rule, indent: 0, prefixLength: 0)
        }
        if let match = firstMatch(Pattern.task, in: text) {
            let mark = (text as NSString).substring(with: match.range(at: 1))
            return WriteLine(kind: .task(checked: mark != " "), indent: indent, prefixLength: match.range.length)
        }
        if let match = firstMatch(Pattern.bullet, in: text) {
            return WriteLine(kind: .bullet, indent: indent, prefixLength: match.range.length)
        }
        if let match = firstMatch(Pattern.ordered, in: text) {
            let number = Int((text as NSString).substring(with: match.range(at: 1))) ?? 1
            return WriteLine(kind: .ordered(number: number), indent: indent, prefixLength: match.range.length)
        }
        if let match = firstMatch(Pattern.quote, in: text) {
            return WriteLine(kind: .quote, indent: indent, prefixLength: match.range.length)
        }
        if rest.hasPrefix("|") {
            return WriteLine(kind: .table, indent: 0, prefixLength: 0)
        }
        return WriteLine(kind: .body, indent: 0, prefixLength: 0)
    }

    /// True when the line after `line` is between two fences.
    public static func fenceState(after line: WriteLine, inFence: Bool) -> Bool {
        line.kind == .fence ? !inFence : inFence
    }

    private static func firstMatch(_ regex: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    private enum Pattern {
        static let heading = regex(#"^(#{1,6}) +"#)
        static let rule = regex(#"^ {0,3}(?:(?:-[ \t]*){3,}|(?:\*[ \t]*){3,}|(?:_[ \t]*){3,})$"#)
        static let task = regex(#"^ *[-*+] \[([ xX])\] "#)
        static let bullet = regex(#"^ *[-*+] "#)
        static let ordered = regex(#"^ *([0-9]{1,9})[.)] "#)
        static let quote = regex(#"^ *> ?"#)
    }
}

/// An inline mark of a line of Markdown.
public struct WriteSpan: Equatable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable {
        case bold
        case italic
        case strike
        case code
        case link(url: String)
        case wiki(target: String)
        /// A direction to the voice, such as `[warmly]`, or a pause tag.
        case audioTag(label: String, isPause: Bool)
    }

    public let kind: Kind
    /// The mark with its delimiters, in the line.
    public let range: NSRange
    /// The text inside the delimiters: the label of a link.
    public let content: NSRange

    public init(kind: Kind, range: NSRange, content: NSRange) {
        self.kind = kind
        self.range = range
        self.content = content
    }
}

/// The inline marks of one line: bold, italic, strikethrough, code, links,
/// `[[` links to documents, and audio tags.
public enum WriteInline {
    /// The marks of `line`, in the order of their start. Marks inside code
    /// are text.
    public static func spans(in line: NSString) -> [WriteSpan] {
        let whole = NSRange(location: 0, length: line.length)
        var spans: [WriteSpan] = []
        var taken: [NSRange] = []
        func free(_ range: NSRange) -> Bool {
            !taken.contains { NSIntersectionRange($0, range).length > 0 }
        }
        func add(_ regex: NSRegularExpression, contentGroup: Int, keepsTaken: Bool = true, kind: (NSTextCheckingResult) -> WriteSpan.Kind) {
            for match in regex.matches(in: line as String, range: whole) where free(match.range) {
                spans.append(WriteSpan(kind: kind(match), range: match.range, content: match.range(at: contentGroup)))
                if keepsTaken { taken.append(match.range) }
            }
        }
        add(Pattern.code, contentGroup: 1) { _ in .code }
        for match in Pattern.wiki.matches(in: line as String, range: whole) where free(match.range) {
            let alias = match.range(at: 3)
            let content = alias.location == NSNotFound ? match.range(at: 1) : alias
            spans.append(WriteSpan(kind: .wiki(target: line.substring(with: match.range(at: 1))), range: match.range, content: content))
            taken.append(match.range)
        }
        // The label of a link can hold other marks, so it keeps them.
        var links: [WriteSpan] = []
        for match in Pattern.link.matches(in: line as String, range: whole) where free(match.range) {
            links.append(WriteSpan(kind: .link(url: line.substring(with: match.range(at: 2))), range: match.range, content: match.range(at: 1)))
        }
        spans += links
        taken += links.map { NSRange(location: $0.content.upperBound, length: $0.range.upperBound - $0.content.upperBound) }
        taken += links.map { NSRange(location: $0.range.location, length: 1) }
        add(Pattern.boldStars, contentGroup: 1, keepsTaken: false) { _ in .bold }
        add(Pattern.boldUnderscores, contentGroup: 1, keepsTaken: false) { _ in .bold }
        let bold = spans.filter { $0.kind == .bold }
        add(Pattern.strike, contentGroup: 1, keepsTaken: false) { _ in .strike }
        // The stars of bold are not the stars of italic.
        taken += bold.flatMap { [NSRange(location: $0.range.location, length: 2), NSRange(location: $0.content.upperBound, length: 2)] }
        add(Pattern.italicStar, contentGroup: 1, keepsTaken: false) { _ in .italic }
        add(Pattern.italicUnderscore, contentGroup: 1, keepsTaken: false) { _ in .italic }
        // `AudioTags` leaves out task boxes, links, and code by itself.
        for tag in AudioTags.tags(in: line) where free(tag.range) {
            spans.append(WriteSpan(
                kind: .audioTag(label: tag.label, isPause: tag.isPause), range: tag.range,
                content: NSRange(location: tag.range.location + 1, length: tag.range.length - 2)))
        }
        return spans.sorted { $0.range.location < $1.range.location }
    }

    /// The link at `offset` of `line`: a `[[` link, a Markdown link, or a
    /// bare web or mail address.
    public static func link(in line: NSString, at offset: Int) -> WriteLink? {
        func holds(_ range: NSRange) -> Bool { offset >= range.location && offset <= range.upperBound }
        for span in spans(in: line) where holds(span.range) {
            switch span.kind {
            case .wiki(let target): return .wiki(target: target)
            case .link(let url): return .url(url)
            default: continue
            }
        }
        let whole = NSRange(location: 0, length: line.length)
        for match in Pattern.bare.matches(in: line as String, range: whole) where holds(match.range) {
            return .url(line.substring(with: match.range))
        }
        return nil
    }

    private enum Pattern {
        static let code = regex(#"`([^`\n]+)`"#)
        static let wiki = regex(#"\[\[([^\]|\n]+?)(\|([^\]\n]+))?\]\]"#)
        static let link = regex(#"(?<!\[)\[([^\]\n]+)\]\(([^)\s]+)\)"#)
        static let boldStars = regex(#"\*\*(?=\S)(.+?)(?<=\S)\*\*"#)
        static let boldUnderscores = regex(#"(?<![\w_])__(?=\S)(.+?)(?<=\S)__(?![\w_])"#)
        static let strike = regex(#"~~(?=\S)(.+?)(?<=\S)~~"#)
        static let italicStar = regex(#"(?<![*\w])\*(?=[^\s*])(.+?)(?<=[^\s*])\*(?![*\w])"#)
        static let italicUnderscore = regex(#"(?<![\w_])_(?=[^\s_])(.+?)(?<=[^\s_])_(?![\w_])"#)
        static let bare = regex(#"(?:https?://|mailto:)[^\s<>()\[\]]+[^\s<>()\[\].,;:!?'"]"#)
    }
}

/// The patterns are constants, so they always compile.
private func regex(_ pattern: String) -> NSRegularExpression {
    try! NSRegularExpression(pattern: pattern)
}
