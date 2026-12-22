import AppKit

/// What a slide shows at one moment.
public struct PresentSlideState: Equatable {
    public var slide: PresentSlide
    public var index: Int
    public var count: Int
    /// The words that the voice says now, with no tags.
    public var spokenText: String
    /// The word that the voice says, in `spokenText`.
    public var activeWord: NSRange?
    public var showsSubtitles: Bool

    public init(
        slide: PresentSlide, index: Int = 0, count: Int = 1, spokenText: String = "", activeWord: NSRange? = nil,
        showsSubtitles: Bool = false
    ) {
        self.slide = slide
        self.index = index
        self.count = count
        self.spokenText = spokenText
        self.activeWord = activeWord
        self.showsSubtitles = showsSubtitles
    }

    @MainActor
    public init(deck: PresentDeck) {
        self.init(
            slide: deck.currentSlide, index: deck.slideIndex, count: deck.slides.count,
            spokenText: deck.currentBeat?.cleanText ?? "", activeWord: deck.currentBeat == nil ? nil : deck.activeWordRange,
            showsSubtitles: deck.showsSubtitles)
    }

    /// The subtitles show the spoken words, except on a statement, which
    /// already shows them.
    public var showsSubtitleBand: Bool {
        showsSubtitles && slide.layout != .statement && !spokenText.isEmpty
    }
}

/// The slide of the Audience Slide Window: pure type on paper, in the
/// manner of iA Presenter. Each size is a point of a 960 by 540 slide and
/// scales with the view, so a slide reads the same in a small window above
/// the keyboard and full screen on a projector. The colours resolve against
/// the appearance that AppKit draws in, so they follow light and dark.
public final class PresentSlideView: NSView {
    typealias P = Metrics.Present

    public var state: PresentSlideState? {
        didSet { if state != oldValue { needsDisplay = true } }
    }

    override public var isFlipped: Bool { true }
    override public var isOpaque: Bool { false }

    override public init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override public func accessibilityLabel() -> String? {
        guard let state else { return "Slide" }
        let words = state.slide.layout == .statement ? state.spokenText : state.slide.fallbackSpeechText
        return "Slide \(state.index + 1) of \(state.count). \(words)"
    }

    override public func draw(_ dirtyRect: NSRect) {
        NSColor(Tokens.presentSlide).setFill()
        bounds.fill()
        guard let state else { return }
        let scale = min(bounds.width / P.canvas.width, bounds.height / P.canvas.height)
        var content = bounds.insetBy(dx: P.padding.width * scale, dy: P.padding.height * scale)
        if state.showsSubtitleBand {
            let band = subtitleBand(state, scale: scale)
            content.size.height = max(0, band.minY - content.minY - P.blockGap * scale)
            drawSubtitles(state, in: band, scale: scale)
        }
        switch state.slide.layout {
        case .hero: drawHero(state.slide, in: content, scale: scale)
        case .titleAndBlocks: drawTitled(state.slide, in: content, scale: scale)
        case .split: drawSplit(state.slide, in: content, scale: scale)
        case .quote: drawQuote(state.slide, in: content, scale: scale)
        case .statement: drawStatement(state.spokenText, in: content, scale: scale)
        }
        if state.count > 1 { drawNumber(state, scale: scale) }
    }

    // MARK: - Layouts

    private func drawHero(_ slide: PresentSlide, in content: CGRect, scale: CGFloat) {
        let headings = slide.blocks.compactMap { block -> String? in
            if case .heading(_, let text) = block { return text }
            return nil
        }
        guard let title = headings.first else { return }
        fitted(in: content, scale: scale) { k in
            var parts = [self.text(title, Typography.presentTitle(P.heroTitle * k), Tokens.presentInk, .center)]
            if headings.count > 1 {
                parts.append(self.text(headings[1], Typography.presentHeading(P.heroSubtitle * k), Tokens.presentMuted, .center))
            }
            return parts.map { self.element($0, width: content.width) }
        } draw: { elements, k in
            self.stack(elements, gap: P.heroGap * k, in: content, centered: true)
        }
    }

    private func drawTitled(_ slide: PresentSlide, in content: CGRect, scale: CGFloat) {
        let (title, rest) = split(title: slide.blocks)
        fitted(in: content, scale: scale) { k in
            var elements: [Element] = []
            if let title { elements.append(self.titleElement(title, width: content.width, k: k)) }
            elements += self.elements(rest, width: content.width, k: k)
            return elements
        } draw: { elements, k in
            self.stack(elements, gap: P.blockGap * k, titleGap: title == nil ? nil : P.titleGap * k, in: content, centered: title == nil)
        }
    }

    private func drawSplit(_ slide: PresentSlide, in content: CGRect, scale: CGFloat) {
        let (title, rest) = split(title: slide.blocks)
        let media = rest.filter(\.isMedia)
        let side = rest.filter { !$0.isMedia }
        guard !side.isEmpty else { return drawTitled(slide, in: content, scale: scale) }
        let gap = P.splitGap * scale
        let leftWidth = (content.width - gap) * P.splitLeft
        let rightWidth = content.width - gap - leftWidth
        fitted(in: content, scale: scale) { k in
            let head = title.map { [self.titleElement($0, width: content.width, k: k)] } ?? []
            let left = self.elements(side, width: leftWidth, k: k)
            let right = self.elements(media, width: rightWidth, k: k)
            let columns = Element(height: max(self.height(left, gap: P.blockGap * k), self.height(right, gap: P.blockGap * k))) { origin in
                self.drawColumn(left, at: origin, gap: P.blockGap * k)
                self.drawColumn(right, at: CGPoint(x: origin.x + leftWidth + gap, y: origin.y), gap: P.blockGap * k)
            }
            return head + [columns]
        } draw: { elements, k in
            self.stack(elements, gap: P.blockGap * k, titleGap: title == nil ? nil : P.titleGap * k, in: content, centered: title == nil)
        }
    }

    private func drawQuote(_ slide: PresentSlide, in content: CGRect, scale: CGFloat) {
        var quote = ""
        var attribution: String?
        for block in slide.blocks {
            switch block {
            case .quote(let text): quote = text
            case .heading(_, let text): attribution = text
            default: break
            }
        }
        let width = content.width * P.measure
        let frame = CGRect(x: content.midX - width / 2, y: content.minY, width: width, height: content.height)
        fitted(in: frame, scale: scale) { k in
            let indent = P.quoteIndent * k
            let body = self.text(quote, Typography.presentSerif(P.quote * k), Tokens.presentInk)
            let bodyHeight = self.measure(body, width: width - indent)
            var elements = [
                Element(height: bodyHeight) { origin in
                    NSColor(Tokens.presentAccent).setFill()
                    let bar = CGRect(x: origin.x, y: origin.y, width: P.quoteBar * k, height: bodyHeight)
                    NSBezierPath(roundedRect: bar, xRadius: bar.width / 2, yRadius: bar.width / 2).fill()
                    self.draw(body, at: CGPoint(x: origin.x + indent, y: origin.y), width: width - indent)
                }
            ]
            if let attribution {
                let line = self.text("— \(attribution)", Typography.presentHeading(P.attribution * k), Tokens.presentMuted)
                elements.append(self.element(line, width: width - indent, indent: indent))
            }
            return elements
        } draw: { elements, k in
            self.stack(elements, gap: P.titleGap * k, in: frame, centered: true)
        }
    }

    private func drawStatement(_ spoken: String, in content: CGRect, scale: CGFloat) {
        guard !spoken.isEmpty else { return }
        let width = content.width * P.measure
        let frame = CGRect(x: content.midX - width / 2, y: content.minY, width: width, height: content.height)
        fitted(in: frame, scale: scale) { k in
            [self.element(self.text(spoken, Typography.presentSerif(P.statement * k), Tokens.presentInk, .center), width: width)]
        } draw: { elements, _ in
            self.stack(elements, gap: 0, in: frame, centered: true)
        }
    }

    private func drawNumber(_ state: PresentSlideState, scale: CGFloat) {
        let number = text("\(state.index + 1) / \(state.count)", Typography.presentCaption(P.slideNumber * scale), Tokens.presentMuted)
        let size = number.size()
        let inset = P.slideNumberInset * scale
        number.draw(at: CGPoint(x: bounds.maxX - inset - size.width, y: bounds.maxY - inset - size.height))
    }

    // MARK: - Subtitles

    private func subtitleFont(_ scale: CGFloat) -> NSFont { Typography.presentSubtitles(P.subtitles * scale) }

    private func subtitleBand(_ state: PresentSlideState, scale: CGFloat) -> CGRect {
        let padding = CGSize(width: P.subtitlePadding.width * scale, height: P.subtitlePadding.height * scale)
        let widest = bounds.width - 2 * P.padding.width * scale
        let line = text(state.spokenText, subtitleFont(scale), Tokens.presentSubtitleText, .center)
        let textWidth = min(line.size().width, widest - 2 * padding.width)
        let height = measure(line, width: textWidth) + 2 * padding.height
        let width = textWidth + 2 * padding.width
        return CGRect(
            x: bounds.midX - width / 2, y: bounds.maxY - P.subtitleInset * scale - height, width: width, height: height)
    }

    private func drawSubtitles(_ state: PresentSlideState, in band: CGRect, scale: CGFloat) {
        NSColor(Tokens.presentSubtitleBand).setFill()
        let radius = P.subtitleCornerRadius * scale
        NSBezierPath(roundedRect: band, xRadius: radius, yRadius: radius).fill()
        let inner = band.insetBy(dx: P.subtitlePadding.width * scale, dy: P.subtitlePadding.height * scale)
        let line = text(state.spokenText, subtitleFont(scale), Tokens.presentSubtitleText, .center)
        if let word = state.activeWord, NSMaxRange(word) <= line.length {
            // The spoken word sits on a pill, laid out as the line draws.
            let storage = NSTextStorage(attributedString: line)
            let manager = NSLayoutManager()
            let container = NSTextContainer(size: CGSize(width: inner.width, height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            let glyphs = manager.glyphRange(forCharacterRange: word, actualCharacterRange: nil)
            let pad = P.subtitleWordPadding
            let pill = manager.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: inner.minX, dy: inner.minY).insetBy(dx: -pad.width * scale, dy: -pad.height * scale)
            NSColor(Tokens.presentSubtitleWord).setFill()
            let corner = P.subtitleWordCornerRadius * scale
            NSBezierPath(roundedRect: pill, xRadius: corner, yRadius: corner).fill()
        }
        draw(line, at: inner.origin, width: inner.width)
    }

    // MARK: - Blocks

    /// A part of a slide that knows its height and draws from its top left.
    struct Element {
        let height: CGFloat
        let draw: (CGPoint) -> Void
    }

    private func split(title blocks: [PresentSlideBlock]) -> (String?, [PresentSlideBlock]) {
        guard case .heading(_, let title)? = blocks.first else { return (nil, blocks) }
        return (title, Array(blocks.dropFirst()))
    }

    private func titleElement(_ title: String, width: CGFloat, k: CGFloat) -> Element {
        element(text(title, Typography.presentTitle(P.title * k), Tokens.presentInk), width: width)
    }

    private func elements(_ blocks: [PresentSlideBlock], width: CGFloat, k: CGFloat) -> [Element] {
        blocks.map { block in
            switch block {
            case .heading(_, let heading):
                return element(text(heading, Typography.presentHeading(P.subheading * k), Tokens.presentInk), width: width)
            case .listItem(let style, let depth, let item):
                return listItem(style, depth: depth, text: item, width: width, k: k)
            case .quote(let quote):
                let indent = P.quoteIndent * k
                let body = text(quote, Typography.presentSerif(P.body * k), Tokens.presentInk)
                let height = measure(body, width: width - indent)
                return Element(height: height) { origin in
                    NSColor(Tokens.presentAccent).setFill()
                    let bar = CGRect(x: origin.x, y: origin.y, width: P.quoteBar * k, height: height)
                    NSBezierPath(roundedRect: bar, xRadius: bar.width / 2, yRadius: bar.width / 2).fill()
                    self.draw(body, at: CGPoint(x: origin.x + indent, y: origin.y), width: width - indent)
                }
            case .code(let code, let language):
                return codeCard(code, language: language, width: width, k: k)
            case .table(let header, let rows):
                return table(header: header, rows: rows, width: width, k: k)
            }
        }
    }

    private func listItem(_ style: PresentListStyle, depth: Int, text item: String, width: CGFloat, k: CGFloat) -> Element {
        let indent = CGFloat(depth) * P.listIndent * k
        let marker: NSAttributedString
        let font = Typography.presentBody(P.body * k)
        switch style {
        case .bullet: marker = text("•", font, Tokens.presentAccent)
        case .ordered(let number): marker = text("\(number).", font, Tokens.presentMuted)
        case .task(let checked): marker = text(checked ? "☑" : "☐", font, checked ? Tokens.presentAccent : Tokens.presentMuted)
        }
        let markerWidth = P.markerWidth * k
        let body = text(item, font, Tokens.presentInk)
        let textWidth = max(0, width - indent - markerWidth)
        let height = measure(body, width: textWidth)
        return Element(height: height) { origin in
            self.draw(marker, at: CGPoint(x: origin.x + indent, y: origin.y), width: markerWidth)
            self.draw(body, at: CGPoint(x: origin.x + indent + markerWidth, y: origin.y), width: textWidth)
        }
    }

    private func codeCard(_ code: String, language: String?, width: CGFloat, k: CGFloat) -> Element {
        let padding = P.codePadding * k
        let body = text(code, Typography.presentCode(P.code * k), Tokens.presentInk)
        let height = measure(body, width: width - 2 * padding) + 2 * padding
        let label = language.map { text($0, Typography.presentCaption(P.codeLabel * k), Tokens.presentMuted) }
        return Element(height: height) { origin in
            let card = CGRect(x: origin.x, y: origin.y, width: width, height: height)
            NSColor(Tokens.presentCard).setFill()
            let radius = P.codeCornerRadius * k
            NSBezierPath(roundedRect: card, xRadius: radius, yRadius: radius).fill()
            self.draw(body, at: CGPoint(x: card.minX + padding, y: card.minY + padding), width: width - 2 * padding)
            if let label {
                let size = label.size()
                label.draw(at: CGPoint(x: card.maxX - padding / 2 - size.width, y: card.minY + padding / 3))
            }
        }
    }

    private func table(header: [String], rows: [[String]], width: CGFloat, k: CGFloat) -> Element {
        let columns = max(header.count, rows.map(\.count).max() ?? 0, 1)
        let column = width / CGFloat(columns)
        let padding = P.tableRowPadding * k
        let cellWidth = column - padding
        func line(_ cells: [String], bold: Bool) -> [NSAttributedString] {
            let font = bold ? Typography.presentHeading(P.table * k) : Typography.presentBody(P.table * k)
            return (0..<columns).map { index in
                text(index < cells.count ? cells[index] : "", font, bold ? Tokens.presentInk : Tokens.presentInk)
            }
        }
        let lines = [line(header, bold: true)] + rows.map { line($0, bold: false) }
        let heights = lines.map { cells in (cells.map { measure($0, width: cellWidth) }.max() ?? 0) + 2 * padding }
        return Element(height: heights.reduce(0, +)) { origin in
            var y = origin.y
            for (index, cells) in lines.enumerated() {
                for (offset, cell) in cells.enumerated() {
                    self.draw(cell, at: CGPoint(x: origin.x + CGFloat(offset) * column, y: y + padding), width: cellWidth)
                }
                y += heights[index]
                NSColor(index == 0 ? Tokens.presentInk : Tokens.presentRule).setFill()
                CGRect(x: origin.x, y: y - P.tableRule * k, width: width, height: P.tableRule * k).fill()
            }
        }
    }

    // MARK: - Text

    private func text(
        _ string: String, _ font: NSFont, _ color: ThemeColor, _ alignment: NSTextAlignment = .natural
    ) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineHeightMultiple = P.lineHeight
        return NSAttributedString(
            string: string, attributes: [.font: font, .foregroundColor: NSColor(color), .paragraphStyle: style])
    }

    private func measure(_ string: NSAttributedString, width: CGFloat) -> CGFloat {
        string.boundingRect(
            with: CGSize(width: max(width, 1), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height.rounded(.up)
    }

    private func draw(_ string: NSAttributedString, at origin: CGPoint, width: CGFloat) {
        string.draw(
            with: CGRect(x: origin.x, y: origin.y, width: max(width, 1), height: measure(string, width: width)),
            options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    private func element(_ string: NSAttributedString, width: CGFloat, indent: CGFloat = 0) -> Element {
        Element(height: measure(string, width: width)) { origin in
            self.draw(string, at: CGPoint(x: origin.x + indent, y: origin.y), width: width)
        }
    }

    private func height(_ elements: [Element], gap: CGFloat) -> CGFloat {
        elements.map(\.height).reduce(0, +) + gap * CGFloat(max(elements.count - 1, 0))
    }

    private func drawColumn(_ elements: [Element], at origin: CGPoint, gap: CGFloat) {
        var y = origin.y
        for element in elements {
            element.draw(CGPoint(x: origin.x, y: y))
            y += element.height + gap
        }
    }

    /// Draws `elements` down `frame`, with `titleGap` after the first, at
    /// the top or in the middle of the frame.
    private func stack(_ elements: [Element], gap: CGFloat, titleGap: CGFloat? = nil, in frame: CGRect, centered: Bool) {
        let total = height(elements, gap: gap) + (titleGap.map { elements.count > 1 ? $0 - gap : 0 } ?? 0)
        var y = centered ? frame.midY - total / 2 : frame.minY
        for (index, element) in elements.enumerated() {
            element.draw(CGPoint(x: frame.minX, y: y))
            y += element.height + (index == 0 ? titleGap ?? gap : gap)
        }
    }

    /// Lays out the slide at `scale`, and once more at a smaller scale when
    /// it does not fit `frame`, down to `smallestFit`.
    private func fitted(
        in frame: CGRect, scale: CGFloat, build: (CGFloat) -> [Element], draw: ([Element], CGFloat) -> Void
    ) {
        var k = scale
        var elements = build(k)
        let total = height(elements, gap: P.blockGap * k) + P.titleGap * k
        if total > frame.height, total > 0 {
            k = max(scale * P.smallestFit, k * frame.height / total)
            elements = build(k)
        }
        draw(elements, k)
    }
}

extension PresentSlideBlock {
    /// Code and tables stand in the right column of a split slide.
    fileprivate var isMedia: Bool {
        switch self {
        case .code, .table: true
        default: false
        }
    }
}
