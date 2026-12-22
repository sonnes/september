import Foundation

/// How a slide places its blocks. The parser picks it from the blocks.
public enum PresentSlideLayout: Equatable, Sendable {
    /// One or two headings, large.
    case hero
    /// A title over lists and quotes.
    case titleAndBlocks
    /// A title and lists beside code or a table.
    case split
    /// One block quote, with at most one short heading.
    case quote
    /// No block: the current beat, centered.
    case statement
}

/// The marker of a list item on a slide.
public enum PresentListStyle: Equatable, Sendable {
    case bullet
    case ordered(number: Int)
    case task(checked: Bool)
}

/// A block that the audience sees. Text has no Markdown marks and no audio tags.
public enum PresentSlideBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case listItem(style: PresentListStyle, depth: Int, text: String)
    /// The lines of a quote, joined with line breaks.
    case quote(text: String)
    /// The exact text of the code.
    case code(text: String, language: String?)
    case table(header: [String], rows: [[String]])
}

/// A flush-left paragraph: the words that the voice says.
public struct PresentBeat: Equatable, Sendable {
    /// The lines of the paragraph joined with spaces, with their marks and tags.
    public let rawText: String
    /// The words without Markdown marks and without tags.
    public let cleanText: String
    /// The labels of the tags, in order.
    public let tags: [String]
    /// The speech and the pauses of the beat, without Markdown marks.
    public let segments: [AudioBeatSegment]
    /// The paragraph in the document, in UTF-16 units.
    public let sourceRange: NSRange

    public init(rawText: String, cleanText: String, tags: [String], segments: [AudioBeatSegment], sourceRange: NSRange) {
        self.rawText = rawText
        self.cleanText = cleanText
        self.tags = tags
        self.segments = segments
        self.sourceRange = sourceRange
    }

    /// The beat of a paragraph of `rawText` at `sourceRange`.
    public init(rawText: String, sourceRange: NSRange) {
        let marked = MarkdownText.inline(rawText)
        self.init(
            rawText: rawText,
            cleanText: AudioTags.strip(marked),
            tags: AudioTags.tags(in: rawText).map(\.label),
            segments: AudioTags.segments(of: marked),
            sourceRange: sourceRange)
    }
}

/// One slide: what the audience sees and what the voice says.
public struct PresentSlide: Equatable, Sendable {
    public let blocks: [PresentSlideBlock]
    public let beats: [PresentBeat]
    public let layout: PresentSlideLayout

    public init(blocks: [PresentSlideBlock], beats: [PresentBeat], layout: PresentSlideLayout) {
        self.blocks = blocks
        self.beats = beats
        self.layout = layout
    }

    /// The text of the first heading.
    public var title: String? {
        for case .heading(_, let text) in blocks { return text }
        return nil
    }

    /// The headings, list items, and quotes, one to a line, so that Speak
    /// reads a slide with no beat.
    public var fallbackSpeechText: String {
        blocks.compactMap { block -> String? in
            switch block {
            case .heading(_, let text), .listItem(_, _, let text), .quote(let text): text
            case .code, .table: nil
            }
        }
        .joined(separator: "\n")
    }
}

/// The slides of one Markdown note.
public struct PresentDeckContent: Equatable, Sendable {
    public let slides: [PresentSlide]

    public init(slides: [PresentSlide]) {
        self.slides = slides
    }

    /// The number of beats of all the slides.
    public var beatCount: Int { slides.reduce(0) { $0 + $1.beats.count } }
}

/// Reads a Markdown note as slides with the rules of iA Presenter.
///
/// - A rule (`---`) splits the slides. A note with no rule splits at each
///   `#` or `##` heading. A note with neither is one slide.
/// - Headings, lists, quotes, code, and tables show on the slide.
/// - A flush-left paragraph is a beat that the voice says.
/// - A line that starts with `//` is silent.
public enum PresentDeckParser {
    /// A short heading under a quote is its attribution.
    static let attributionLength = 60

    public static func parse(_ markdown: String) -> PresentDeckContent {
        let lines = classify(markdown)
        let slides = chunks(lines).map(slide).filter { !$0.blocks.isEmpty || !$0.beats.isEmpty }
        guard !slides.isEmpty else {
            return PresentDeckContent(slides: [PresentSlide(blocks: [], beats: [], layout: .hero)])
        }
        return PresentDeckContent(slides: slides)
    }

    // MARK: - Lines

    struct Line {
        let text: String
        let range: NSRange
        let line: WriteLine
        /// A `//` line outside code.
        let isComment: Bool

        var kind: WriteLineKind { line.kind }
        /// The text after the indent and the marker.
        var content: String { String((text as NSString).substring(from: line.prefixLength)) }
        /// A body line that starts with a Tab or four spaces is code.
        var isIndentedCode: Bool { kind == .body && (text.hasPrefix("\t") || text.hasPrefix("    ")) }
    }

    private static func classify(_ markdown: String) -> [Line] {
        let source = markdown as NSString
        var lines: [Line] = []
        var inFence = false
        var location = 0
        while location <= source.length {
            let end = source.range(of: "\n", range: NSRange(location: location, length: source.length - location))
            let stop = end.location == NSNotFound ? source.length : end.location
            var text = source.substring(with: NSRange(location: location, length: stop - location))
            if text.hasSuffix("\r") { text.removeLast() }
            let range = NSRange(location: location, length: (text as NSString).length)
            let line = WriteLine.parse(text, inFence: inFence)
            let code = inFence || line.kind == .fence
            let comment = !code && text.trimmingCharacters(in: .whitespaces).hasPrefix("//")
            lines.append(Line(text: text, range: range, line: line, isComment: comment))
            inFence = WriteLine.fenceState(after: line, inFence: inFence)
            if end.location == NSNotFound { break }
            location = stop + 1
        }
        return lines
    }

    /// The lines of each slide, before it drops empty slides.
    private static func chunks(_ lines: [Line]) -> [[Line]] {
        let splitsAtRules = lines.contains { $0.kind == .rule }
        var chunks: [[Line]] = [[]]
        for line in lines {
            if splitsAtRules {
                if line.kind == .rule {
                    chunks.append([])
                    continue
                }
            } else if case .heading(let level) = line.kind, level <= 2, !chunks[chunks.count - 1].isEmpty {
                chunks.append([])
            }
            chunks[chunks.count - 1].append(line)
        }
        return chunks
    }

    // MARK: - Slides

    private static func slide(_ lines: [Line]) -> PresentSlide {
        var blocks: [PresentSlideBlock] = []
        var beats: [PresentBeat] = []
        var index = 0
        func run(while matches: (Line) -> Bool) -> [Line] {
            var taken: [Line] = []
            while index < lines.count, matches(lines[index]) {
                taken.append(lines[index])
                index += 1
            }
            return taken
        }
        while index < lines.count {
            let line = lines[index]
            if line.isComment || line.kind == .blank || line.kind == .rule {
                index += 1
                continue
            }
            switch line.kind {
            case .fence:
                index += 1
                let language = line.text.trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "`~"))
                    .trimmingCharacters(in: .whitespaces)
                let code = run { $0.kind == .code }
                if index < lines.count, lines[index].kind == .fence { index += 1 }
                blocks.append(.code(text: code.map(\.text).joined(separator: "\n"), language: language.isEmpty ? nil : language))
            case .code:
                let code = run { $0.kind == .code }
                blocks.append(.code(text: code.map(\.text).joined(separator: "\n"), language: nil))
            case .heading(let level):
                index += 1
                let text = clean(line.content)
                if !text.isEmpty { blocks.append(.heading(level: level, text: text)) }
            case .bullet, .ordered, .task:
                index += 1
                blocks.append(.listItem(style: style(of: line.kind), depth: line.line.depth, text: clean(line.content)))
            case .quote:
                let quote = run { $0.kind == .quote && !$0.isComment }
                blocks.append(.quote(text: quote.map { clean($0.content) }.joined(separator: "\n")))
            case .table:
                let rows = run { $0.kind == .table && !$0.isComment }
                    .filter { !isSeparatorRow($0.text) }
                    .map { cells(of: $0.text) }
                if let header = rows.first { blocks.append(.table(header: header, rows: Array(rows.dropFirst()))) }
            case .body where line.isIndentedCode:
                let code = run { $0.isIndentedCode && !$0.isComment }
                blocks.append(.code(text: code.map { unindented($0.text) }.joined(separator: "\n"), language: nil))
            default:
                let paragraph = run { $0.kind == .body && !$0.isIndentedCode && !$0.isComment }
                let raw = paragraph.map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
                let first = paragraph[0].range, last = paragraph[paragraph.count - 1].range
                beats.append(
                    PresentBeat(
                        rawText: raw,
                        sourceRange: NSRange(location: first.location, length: last.upperBound - first.location)))
            }
        }
        return PresentSlide(blocks: blocks, beats: beats, layout: layout(blocks: blocks, beats: beats))
    }

    static func layout(blocks: [PresentSlideBlock], beats: [PresentBeat]) -> PresentSlideLayout {
        if blocks.isEmpty { return beats.isEmpty ? .hero : .statement }
        var headings: [String] = [], quotes = 0, lists = 0, media = 0
        for block in blocks {
            switch block {
            case .heading(_, let text): headings.append(text)
            case .quote: quotes += 1
            case .listItem: lists += 1
            case .code, .table: media += 1
            }
        }
        if quotes == 1, lists == 0, media == 0, headings.count <= 1,
            headings.allSatisfy({ $0.count <= attributionLength })
        {
            return .quote
        }
        if media > 0, !headings.isEmpty || lists > 0 { return .split }
        if quotes == 0, lists == 0, media == 0, headings.count <= 2 { return .hero }
        return .titleAndBlocks
    }

    // MARK: - Text

    /// The words of a line for the slide: no Markdown marks and no audio tags.
    static func clean(_ text: String) -> String {
        AudioTags.strip(MarkdownText.inline(text))
    }

    private static func style(of kind: WriteLineKind) -> PresentListStyle {
        switch kind {
        case .ordered(let number): .ordered(number: number)
        case .task(let checked): .task(checked: checked)
        default: .bullet
        }
    }

    /// The `|---|:-:|` row under the header of a table.
    private static func isSeparatorRow(_ row: String) -> Bool {
        row.wholeMatch(of: /\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*/) != nil
    }

    private static func cells(of row: String) -> [String] {
        var text = row.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|") { text.removeLast() }
        return text.split(separator: "|", omittingEmptySubsequences: false)
            .map { clean($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// A line of indented code without its first Tab or four spaces.
    private static func unindented(_ line: String) -> String {
        if line.hasPrefix("\t") { return String(line.dropFirst()) }
        return String(line.dropFirst(4))
    }
}
