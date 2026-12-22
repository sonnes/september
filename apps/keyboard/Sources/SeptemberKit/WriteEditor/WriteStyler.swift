import AppKit

extension NSAttributedString.Key {
    /// The `WriteLineInfo` of each line of the paper.
    static let writeLine = NSAttributedString.Key("september.writeLine")
    /// Inline code, which the layout manager draws on a pill.
    static let writeInlineCode = NSAttributedString.Key("september.writeInlineCode")
    /// The `[ ]` of a task, which the layout manager draws as a checkbox.
    static let writeTaskBox = NSAttributedString.Key("september.writeTaskBox")
    /// An audio tag, which the layout manager draws on a pill. The value is
    /// true for a pause tag.
    public static let writeAudioTag = NSAttributedString.Key("september.writeAudioTag")
}

/// What the styler knows about one line: its block, and whether it is
/// between two fences. The layout manager reads it to draw the code boxes,
/// the quote bars, the rules, and the checkboxes.
final class WriteLineInfo: NSObject {
    let line: WriteLine
    /// True when the line is between two fences, before the line itself.
    let inFence: Bool
    /// The left edge of the prose of the line, in the text container.
    let proseX: CGFloat
    /// A line that starts with `//`: Present neither shows nor says it.
    let isSilent: Bool
    /// A flush-left line of a paragraph, which Present speaks as a beat.
    let isSpoken: Bool

    init(line: WriteLine, inFence: Bool, proseX: CGFloat, isSilent: Bool = false, isSpoken: Bool = false) {
        self.line = line
        self.inFence = inFence
        self.proseX = proseX
        self.isSilent = isSilent
        self.isSpoken = isSpoken
    }

    var fenceAfter: Bool { WriteLine.fenceState(after: line, inFence: inFence) }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? WriteLineInfo else { return false }
        return line == other.line && inFence == other.inFence && proseX == other.proseX
            && isSilent == other.isSilent && isSpoken == other.isSpoken
    }

    override var hash: Int { line.prefixLength ^ (inFence ? 1 : 0) }
}

/// The live look of the Markdown on the paper. The text stays plain
/// Markdown: the styler sets only attributes, one paragraph at a time.
///
/// The structural prefix of a line, such as `# ` or `- [ ] `, hangs in the
/// gutter at the left of the prose, so the prose of every block starts on
/// one edge. The prefix stays in the text, in a muted colour.
@MainActor
enum WriteStyler {
    typealias M = Metrics.WriteEditor

    /// Styles the lines of `range`, and then each line below whose fence
    /// state changed. It gives the range that it styled.
    @discardableResult
    static func restyle(_ storage: NSTextStorage, around range: NSRange) -> NSRange {
        let text = storage.string as NSString
        guard text.length > 0 else { return NSRange(location: 0, length: 0) }
        var paragraphs = text.paragraphRange(for: NSRange(location: min(range.location, text.length), length: min(range.length, text.length - min(range.location, text.length))))
        var inFence = false
        if paragraphs.location > 0, let previous = storage.attribute(.writeLine, at: paragraphs.location - 1, effectiveRange: nil) as? WriteLineInfo {
            inFence = previous.fenceAfter
        } else if paragraphs.location > 0 {
            inFence = WriteRules.inFence(text, before: paragraphs.location)
        }
        var location = paragraphs.location
        var end = paragraphs.upperBound
        while location < text.length {
            let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
            if location >= end {
                // Below the edit, a line is styled again only when its fence
                // state is not the state that the lines above give it.
                let stored = storage.attribute(.writeLine, at: location, effectiveRange: nil) as? WriteLineInfo
                if let stored, stored.inFence == inFence { break }
            }
            inFence = style(storage, paragraph: paragraph, text: text, inFence: inFence, isFirst: location == 0)
            location = paragraph.upperBound
            end = max(end, location)
        }
        paragraphs.length = end - paragraphs.location
        return paragraphs
    }

    /// Styles one line. It gives the fence state after the line.
    private static func style(
        _ storage: NSTextStorage, paragraph: NSRange, text: NSString, inFence: Bool, isFirst: Bool
    ) -> Bool {
        var contentsEnd = 0
        text.getParagraphStart(nil, end: nil, contentsEnd: &contentsEnd, for: paragraph)
        let content = NSRange(location: paragraph.location, length: contentsEnd - paragraph.location)
        let lineText = text.substring(with: content) as NSString
        let line = WriteLine.parse(lineText, inFence: inFence)
        let font = font(of: line.kind)
        let prefixText = lineText.substring(to: line.prefixLength)
        // The marks of a rule hang in the gutter, and its line starts at the prose.
        let prefixWidth = line.kind == .rule
            ? (lineText as NSString).size(withAttributes: [.font: font]).width + M.ruleGap
            : (prefixText as NSString).size(withAttributes: [.font: font]).width
        let nested = line.kind.isListItem || line.kind == .quote ? CGFloat(line.depth) * M.listIndent : 0
        let proseX = M.gutterWidth + nested
        let body = line.kind == .body
        let isSilent = body && (lineText as String).trimmingCharacters(in: .whitespaces).hasPrefix("//")
        let isIndented = lineText.hasPrefix("\t") || lineText.hasPrefix("    ")
        let info = WriteLineInfo(
            line: line, inFence: inFence, proseX: proseX, isSilent: isSilent, isSpoken: body && !isSilent && !isIndented)

        let style = NSMutableParagraphStyle()
        let lineHeight = font.pointSize * (isHeading(line.kind) ? M.headingLineHeight : M.lineHeight)
        let blankHeight = M.blockGap * M.textSize
        style.minimumLineHeight = line.kind == .blank ? blankHeight : lineHeight
        style.maximumLineHeight = style.minimumLineHeight
        style.headIndent = proseX
        style.firstLineHeadIndent = max(0, proseX - prefixWidth)
        style.paragraphSpacing = spacing(after: line.kind)
        style.paragraphSpacingBefore = isHeading(line.kind) && !isFirst ? M.headingSpaceBefore * M.textSize : 0
        let natural = font.ascender - font.descender
        let baseline = max(0, (style.minimumLineHeight - natural) / 2)

        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(color(of: line.kind)),
            .paragraphStyle: style,
            .baselineOffset: baseline,
            .writeLine: info,
        ]
        if line.kind == .blank { attributes[.font] = Typography.writeBody }
        storage.setAttributes(attributes, range: paragraph)
        if line.prefixLength > 0 {
            storage.addAttribute(
                .foregroundColor, value: NSColor(Tokens.labelSecondary),
                range: NSRange(location: content.location, length: line.prefixLength))
        }
        if line.kind == .fence || line.kind == .rule {
            storage.addAttribute(.foregroundColor, value: NSColor(Tokens.labelSecondary), range: content)
        }
        if isSilent {
            storage.addAttributes(
                [.foregroundColor: NSColor(Tokens.labelSecondary), .font: Typography.write(font, bold: false, italic: true)],
                range: content)
            return info.fenceAfter
        }
        if case .task = line.kind {
            let box = lineText.range(of: "[")
            if box.location != NSNotFound {
                // The checkbox takes the place of the marker and its box.
                let hidden = NSRange(location: content.location, length: box.location + 3)
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: hidden)
                storage.addAttribute(.writeTaskBox, value: true, range: NSRange(location: content.location + box.location, length: 3))
            }
        }
        if !line.kind.isMonospaced, line.kind != .rule {
            styleInline(storage, line: lineText, offset: content.location, base: font)
        }
        return info.fenceAfter
    }

    private static func styleInline(_ storage: NSTextStorage, line: NSString, offset: Int, base: NSFont) {
        let muted = NSColor(Tokens.labelSecondary)
        for span in WriteInline.spans(in: line) {
            let range = NSRange(location: span.range.location + offset, length: span.range.length)
            let content = NSRange(location: span.content.location + offset, length: span.content.length)
            switch span.kind {
            case .bold, .italic:
                storage.enumerateAttribute(.font, in: content) { value, run, _ in
                    let font = value as? NSFont ?? base
                    storage.addAttribute(.font, value: Typography.write(font, bold: span.kind == .bold, italic: span.kind == .italic), range: run)
                }
            case .strike:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: content)
            case .code:
                storage.addAttributes([.font: Typography.writeCode, .writeInlineCode: true], range: range)
            case .link, .wiki:
                storage.addAttribute(.foregroundColor, value: NSColor(Tokens.accent), range: content)
            case .audioTag(_, let isPause):
                storage.addAttributes(
                    [
                        .font: Typography.writeAudioTag, .writeAudioTag: isPause,
                        .foregroundColor: NSColor(isPause ? Tokens.writePauseTagText : Tokens.writeAudioTagText),
                    ], range: range)
            }
            // The delimiters stay in the text, in the muted colour.
            for part in [
                NSRange(location: range.location, length: content.location - range.location),
                NSRange(location: content.upperBound, length: range.upperBound - content.upperBound),
            ] where part.length > 0 {
                storage.addAttribute(.foregroundColor, value: muted, range: part)
            }
        }
    }

    // MARK: - The look of a block

    nonisolated static func font(of kind: WriteLineKind) -> NSFont {
        switch kind {
        case .heading(let level): Typography.writeHeading(level: level)
        case .fence, .code, .table: Typography.writeCode
        default: Typography.writeBody
        }
    }

    private static func color(of kind: WriteLineKind) -> ThemeColor {
        switch kind {
        case .heading(let level) where level >= 4: Tokens.labelSecondary
        case .task(checked: true): Tokens.labelSecondary
        default: Tokens.keyText
        }
    }

    private static func isHeading(_ kind: WriteLineKind) -> Bool {
        if case .heading = kind { return true }
        return false
    }

    private static func spacing(after kind: WriteLineKind) -> CGFloat {
        switch kind {
        case .bullet, .ordered, .task: M.listGap * M.textSize
        case .code, .fence, .table, .blank, .quote: 0
        default: M.blockGap * M.textSize
        }
    }
}
