import AppKit

/// The layout manager of the paper. Under the text, it draws the boxes of
/// code blocks, the pills of inline code, the bars of quotes, the rules, and
/// the checkboxes of tasks. The colours resolve against the appearance that
/// AppKit draws in, so they follow light and dark.
///
/// The paper has one text container. The 4:5 image cards of Share have one
/// container for each page, so each drawing reads the container of its own
/// glyphs, and draws only the part of a block that is on its page.
final class WriteLayoutManager: NSLayoutManager {
    typealias M = Metrics.WriteEditor

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, storage.length > 0, glyphsToShow.length > 0,
            let container = textContainer(forGlyphAt: glyphsToShow.location, effectiveRange: nil) ?? textContainers.first
        else { return }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        // A block that goes on to the next page draws its part on each page.
        // The paper has one container, which holds the whole text, so a
        // block never ends at the edge of a redraw.
        let page = textContainers.count > 1
            ? glyphRange(for: container) : NSRange(location: 0, length: numberOfGlyphs)
        let text = storage.string as NSString
        let right = container.size.width - container.lineFragmentPadding
        var drawnBlocks = Set<Int>()

        var location = text.paragraphRange(for: NSRange(location: characters.location, length: 0)).location
        while location < min(characters.upperBound + 1, storage.length) {
            let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
            defer { location = paragraph.upperBound }
            guard let info = storage.attribute(.writeLine, at: location, effectiveRange: nil) as? WriteLineInfo else { continue }
            switch info.line.kind {
            case .code, .fence:
                let block = blockRange(around: paragraph, in: storage) { $0.line.kind == .code || $0.line.kind == .fence }
                guard drawnBlocks.insert(block.location).inserted, let rect = rect(of: block, in: page) else { continue }
                let box = CGRect(
                    x: info.proseX - M.codePadding.width, y: rect.minY - M.codePadding.height,
                    width: right - info.proseX + M.codePadding.width, height: rect.height + 2 * M.codePadding.height
                ).offsetBy(dx: origin.x, dy: origin.y)
                NSColor(Tokens.writeCodeTint).setFill()
                NSBezierPath(roundedRect: box, xRadius: M.codeCornerRadius, yRadius: M.codeCornerRadius).fill()
            case .quote:
                let block = blockRange(around: paragraph, in: storage) { $0.line.kind == .quote }
                guard drawnBlocks.insert(block.location).inserted, let rect = rect(of: block, in: page) else { continue }
                let font = WriteStyler.font(of: .quote)
                let marker = ("> " as NSString).size(withAttributes: [.font: font]).width
                let bar = CGRect(
                    x: info.proseX - marker - M.quoteBarGap - M.quoteBarWidth, y: rect.minY,
                    width: M.quoteBarWidth, height: rect.height
                ).offsetBy(dx: origin.x, dy: origin.y)
                NSColor(Tokens.strokeStandard).setFill()
                NSBezierPath(roundedRect: bar, xRadius: M.quoteBarWidth / 2, yRadius: M.quoteBarWidth / 2).fill()
            case .rule:
                guard let rect = rect(of: paragraph, in: page), let start = ruleStart(forLineAt: paragraph.location) else { continue }
                let line = CGRect(
                    x: start, y: rect.midY - M.ruleThickness / 2, width: max(0, right - start), height: M.ruleThickness
                ).offsetBy(dx: origin.x, dy: origin.y)
                NSColor(Tokens.strokeStandard).setFill()
                line.fill()
            case .task(let checked):
                guard let box = taskBox(forLineAt: paragraph.location) else { continue }
                drawCheckbox(box.offsetBy(dx: origin.x, dy: origin.y), checked: checked)
            case .body:
                guard textContainers.count == 1, let mark = voiceMark(forLineAt: paragraph.location) else { continue }
                drawVoiceMark(mark.offsetBy(dx: origin.x, dy: origin.y))
            default:
                break
            }
        }

        storage.enumerateAttribute(.writeInlineCode, in: characters) { value, range, _ in
            guard value != nil else { return }
            let glyphs = NSIntersectionRange(glyphRange(forCharacterRange: range, actualCharacterRange: nil), page)
            guard glyphs.length > 0 else { return }
            // One pill on each line of a span that wraps.
            enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, lineGlyphs, _ in
                let part = NSIntersectionRange(glyphs, lineGlyphs)
                guard part.length > 0 else { return }
                let rect = self.boundingRect(forGlyphRange: part, in: container)
                let font = Typography.writeCode
                let height = font.ascender - font.descender + 2 * M.inlineCodePadding.height
                let pill = CGRect(
                    x: rect.minX - M.inlineCodePadding.width, y: rect.midY - height / 2,
                    width: rect.width + 2 * M.inlineCodePadding.width, height: height
                ).offsetBy(dx: origin.x, dy: origin.y)
                NSColor(Tokens.writeCodeTint).setFill()
                NSBezierPath(roundedRect: pill, xRadius: M.inlineCodeCornerRadius, yRadius: M.inlineCodeCornerRadius).fill()
            }
        }

        storage.enumerateAttribute(.writeAudioTag, in: characters) { value, range, _ in
            guard let isPause = value as? Bool else { return }
            let glyphs = NSIntersectionRange(glyphRange(forCharacterRange: range, actualCharacterRange: nil), page)
            guard glyphs.length > 0 else { return }
            enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, lineGlyphs, _ in
                let part = NSIntersectionRange(glyphs, lineGlyphs)
                guard part.length > 0 else { return }
                let rect = self.boundingRect(forGlyphRange: part, in: container)
                let font = Typography.writeAudioTag
                let height = font.ascender - font.descender + 2 * M.audioTagPadding.height
                let pill = CGRect(
                    x: rect.minX - M.audioTagPadding.width, y: rect.midY - height / 2,
                    width: rect.width + 2 * M.audioTagPadding.width, height: height
                ).offsetBy(dx: origin.x, dy: origin.y)
                NSColor(isPause ? Tokens.writePauseTagTint : Tokens.writeAudioTagTint).setFill()
                NSBezierPath(roundedRect: pill, xRadius: M.audioTagCornerRadius, yRadius: M.audioTagCornerRadius).fill()
            }
        }
    }

    // MARK: - Voice marks

    /// True when the text reads as a deck: it has a rule or an audio tag.
    /// Only then do the spoken paragraphs show their voice marks.
    var showsVoiceMarks: Bool {
        guard let storage = textStorage, storage.length > 0 else { return false }
        var found = false
        let whole = NSRange(location: 0, length: storage.length)
        storage.enumerateAttribute(.writeAudioTag, in: whole) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        guard !found else { return true }
        storage.enumerateAttribute(.writeLine, in: whole) { value, _, stop in
            if (value as? WriteLineInfo)?.line.kind == .rule {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    /// The spoken paragraph that holds `location`: its flush-left lines
    /// with no line break at the end, or nil for any other line.
    func spokenParagraph(at location: Int) -> NSRange? {
        guard let storage = textStorage, location <= storage.length, storage.length > 0 else { return nil }
        let text = storage.string as NSString
        func isSpoken(_ at: Int) -> Bool {
            (storage.attribute(.writeLine, at: at, effectiveRange: nil) as? WriteLineInfo)?.isSpoken == true
        }
        let start = text.paragraphRange(for: NSRange(location: min(location, storage.length - 1), length: 0))
        guard isSpoken(start.location) else { return nil }
        var first = start
        while first.location > 0 {
            let previous = text.paragraphRange(for: NSRange(location: first.location - 1, length: 0))
            guard isSpoken(previous.location) else { break }
            first = previous
        }
        var last = start
        while last.upperBound < text.length, isSpoken(last.upperBound) {
            last = text.paragraphRange(for: NSRange(location: last.upperBound, length: 0))
        }
        var end = last.upperBound
        while end > first.location, [10, 13].contains(text.character(at: end - 1)) { end -= 1 }
        return NSRange(location: first.location, length: end - first.location)
    }

    /// The voice mark in the gutter of the first line of the spoken
    /// paragraph at `location`, in the coordinates of the text container.
    /// Only a note that reads as a deck has voice marks.
    func voiceMark(forLineAt location: Int) -> CGRect? {
        guard let paragraph = spokenParagraph(at: location),
            (textStorage?.string as NSString?)?.paragraphRange(for: NSRange(location: location, length: 0)).location
                == paragraph.location,
            let info = textStorage?.attribute(.writeLine, at: paragraph.location, effectiveRange: nil) as? WriteLineInfo,
            showsVoiceMarks
        else { return nil }
        let glyph = glyphIndexForCharacter(at: paragraph.location)
        let line = lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        let size = M.textSize
        let heights = M.voiceMarkBars.map { $0 * size }
        let width = CGFloat(heights.count) * M.voiceMarkBarWidth + CGFloat(heights.count - 1) * M.voiceMarkBarGap
        let height = heights.max() ?? 0
        return CGRect(x: info.proseX - M.voiceMarkGap - width, y: line.midY - height / 2, width: width, height: height)
    }

    private func drawVoiceMark(_ mark: CGRect) {
        NSColor(Tokens.writeVoiceMark).setFill()
        for (index, bar) in M.voiceMarkBars.enumerated() {
            let height = bar * M.textSize
            let rect = CGRect(
                x: mark.minX + CGFloat(index) * (M.voiceMarkBarWidth + M.voiceMarkBarGap), y: mark.midY - height / 2,
                width: M.voiceMarkBarWidth, height: height)
            NSBezierPath(roundedRect: rect, xRadius: M.voiceMarkBarWidth / 2, yRadius: M.voiceMarkBarWidth / 2).fill()
        }
    }

    /// The checkbox of the task on the line that holds `location`, in the
    /// coordinates of the text container.
    func taskBox(forLineAt location: Int) -> CGRect? {
        guard let storage = textStorage, location < storage.length,
            let info = storage.attribute(.writeLine, at: location, effectiveRange: nil) as? WriteLineInfo,
            case .task = info.line.kind
        else { return nil }
        let paragraph = (storage.string as NSString).paragraphRange(for: NSRange(location: location, length: 0))
        var boxRange = NSRange(location: NSNotFound, length: 0)
        storage.enumerateAttribute(.writeTaskBox, in: paragraph) { value, range, stop in
            guard value != nil else { return }
            boxRange = range
            stop.pointee = true
        }
        guard boxRange.location != NSNotFound else { return nil }
        let glyphs = glyphRange(forCharacterRange: boxRange, actualCharacterRange: nil)
        let line = lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        let side = M.taskBox * WriteStyler.font(of: info.line.kind).pointSize
        return CGRect(x: info.proseX - side - M.taskGap, y: line.midY - side / 2, width: side, height: side).integral
    }

    /// The left end of the line of the rule on the line that holds
    /// `location`, in the container: the prose edge, or past the marks when
    /// they are wider than the gutter.
    func ruleStart(forLineAt location: Int) -> CGFloat? {
        guard let storage = textStorage, location < storage.length,
            let info = storage.attribute(.writeLine, at: location, effectiveRange: nil) as? WriteLineInfo,
            info.line.kind == .rule
        else { return nil }
        var contentsEnd = 0
        let text = storage.string as NSString
        text.getParagraphStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
        let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
        let content = NSRange(location: paragraph.location, length: contentsEnd - paragraph.location)
        let glyphs = glyphRange(forCharacterRange: content, actualCharacterRange: nil)
        guard glyphs.length > 0,
            let container = textContainer(forGlyphAt: glyphs.location, effectiveRange: nil) ?? textContainers.first
        else { return info.proseX }
        let marks = boundingRect(forGlyphRange: glyphs, in: container)
        return max(info.proseX, marks.maxX + M.ruleGap)
    }

    private func drawCheckbox(_ box: CGRect, checked: Bool) {
        let radius = M.taskBoxRadius * box.width
        let inset = box.insetBy(dx: M.taskBoxBorder / 2, dy: M.taskBoxBorder / 2)
        let path = NSBezierPath(roundedRect: inset, xRadius: radius, yRadius: radius)
        path.lineWidth = M.taskBoxBorder
        guard checked else {
            NSColor(Tokens.writeTaskBorder).setStroke()
            path.stroke()
            return
        }
        NSColor(Tokens.accent).setFill()
        path.fill()
        let mark = NSBezierPath()
        let points = M.taskMark.map { CGPoint(x: box.minX + box.width * $0.x, y: box.minY + box.height * $0.y) }
        mark.move(to: points[0])
        for point in points.dropFirst() { mark.line(to: point) }
        mark.lineWidth = M.taskMarkWidth
        mark.lineCapStyle = .round
        mark.lineJoinStyle = .round
        NSColor(Tokens.onAccent).setStroke()
        mark.stroke()
    }

    /// The lines around `paragraph` that `belongs` keeps together.
    private func blockRange(around paragraph: NSRange, in storage: NSTextStorage, belongs: (WriteLineInfo) -> Bool) -> NSRange {
        let text = storage.string as NSString
        var start = paragraph.location
        while start > 0 {
            let previous = text.paragraphRange(for: NSRange(location: start - 1, length: 0))
            guard let info = storage.attribute(.writeLine, at: previous.location, effectiveRange: nil) as? WriteLineInfo,
                belongs(info)
            else { break }
            start = previous.location
        }
        var end = paragraph.upperBound
        while end < text.length {
            let next = text.paragraphRange(for: NSRange(location: end, length: 0))
            guard let info = storage.attribute(.writeLine, at: next.location, effectiveRange: nil) as? WriteLineInfo,
                belongs(info)
            else { break }
            end = next.upperBound
        }
        return NSRange(location: start, length: end - start)
    }

    /// The union of the line fragments of `characters` that are in
    /// `shown`, the glyphs of one container, in that container.
    private func rect(of characters: NSRange, in shown: NSRange) -> CGRect? {
        let glyphs = NSIntersectionRange(glyphRange(forCharacterRange: characters, actualCharacterRange: nil), shown)
        guard glyphs.length > 0 else { return nil }
        var union = CGRect.null
        var index = glyphs.location
        while index < glyphs.upperBound {
            var effective = NSRange()
            let rect = lineFragmentRect(forGlyphAt: index, effectiveRange: &effective)
            // The space after a paragraph is not part of the block.
            let used = lineFragmentUsedRect(forGlyphAt: index, effectiveRange: nil)
            union = union.union(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: used.maxY - rect.minY))
            index = max(effective.upperBound, index + 1)
        }
        return union.isNull ? nil : union
    }
}
