import AppKit

/// One 4:5 image of a shared paper.
public struct WriteShareCard {
    /// The PNG file of the card.
    public let url: URL
    public let pngData: Data
    public let image: NSImage
    /// 1080 by 1350.
    public let pixelSize: CGSize
}

/// Draws the Markdown of a paper as 4:5 portrait cards of 1080 by 1350
/// pixels, the shape that chat apps and feeds show in full.
///
/// A card has the paper colour, the margins of the paper, and the same
/// styles: `WriteStyler` styles the text and `WriteLayoutManager` draws it.
/// A long document goes on more than one card, with one text container for
/// each page, so a page never cuts a line. Each card of a long document
/// has its page number at the bottom.
@MainActor
public enum WriteShareImages {
    typealias M = Metrics.WriteShare

    /// The text container of one page: the prose width of the paper with the
    /// gutter for the marks at its left.
    public static var containerSize: CGSize {
        CGSize(
            width: M.cardSize.width - 2 * M.sideMargin + Metrics.WriteEditor.gutterWidth,
            height: M.cardSize.height - M.topMargin - M.bottomMargin)
    }

    /// The top left of the text container on the card, with y down.
    static var textOrigin: CGPoint {
        CGPoint(x: M.sideMargin - Metrics.WriteEditor.gutterWidth, y: M.topMargin)
    }

    /// The text of one card.
    public struct Page {
        /// The characters of the Markdown on the page.
        public let characters: NSRange
        /// The used rect of each line, in the text container of the page.
        public let lines: [CGRect]
    }

    /// The pages of `markdown`. A document always has one page, even with
    /// no text.
    public static func pages(of markdown: String) -> [Page] {
        let layout = Layout(markdown)
        return layout.containers.map { container in
            let glyphs = layout.manager.glyphRange(for: container)
            var lines: [CGRect] = []
            if glyphs.length > 0 {
                layout.manager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in lines.append(used) }
            }
            return Page(
                characters: layout.manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil), lines: lines)
        }
    }

    /// The page number at the bottom of card `index`, from 0, of `count`
    /// cards. One card has none.
    public static func footer(index: Int, count: Int) -> String? {
        count > 1 ? "\(index + 1) / \(count)" : nil
    }

    /// The name of the PNG file of a card: the title with no slash or
    /// colon, and the page number when the document has more than one card.
    /// A new document is a Note.
    public static func fileName(_ title: String, page: Int?) -> String {
        var name = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == "Untitled" { name = "Note" }
        return (page.map { "\(name) \($0)" } ?? name) + ".png"
    }

    /// Draws the cards of `markdown`. With no `appearance`, the cards take
    /// the appearance of the app.
    public static func render(_ markdown: String, appearance: NSAppearance? = nil) -> [NSBitmapImageRep] {
        let layout = Layout(markdown)
        let appearance = appearance ?? NSApplication.shared.effectiveAppearance
        let count = layout.containers.count
        return layout.containers.enumerated().compactMap { index, container in
            draw(layout, container: container, footer: footer(index: index, count: count), appearance: appearance)
        }
    }

    /// Draws the cards of `markdown`, and writes each card to a PNG file in
    /// `directory`. With no `directory`, the files go in a new folder in the
    /// temporary folder.
    public static func export(
        _ markdown: String, title: String, to directory: URL? = nil, appearance: NSAppearance? = nil
    ) throws -> [WriteShareCard] {
        let folder = directory
            ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("SeptemberShare", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let reps = render(markdown, appearance: appearance)
        return try reps.enumerated().map { index, rep in
            guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            let url = folder.appendingPathComponent(fileName(title, page: reps.count > 1 ? index + 1 : nil))
            try data.write(to: url, options: .atomic)
            let image = NSImage(size: M.cardSize)
            image.addRepresentation(rep)
            return WriteShareCard(
                url: url, pngData: data, image: image, pixelSize: CGSize(width: rep.pixelsWide, height: rep.pixelsHigh))
        }
    }

    private static func draw(
        _ layout: Layout, container: NSTextContainer, footer: String?, appearance: NSAppearance
    ) -> NSBitmapImageRep? {
        let size = M.cardSize
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: Int(size.width * M.scale), height: Int(size.height * M.scale), bitsPerComponent: 8,
                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // The text draws with y down, as in a text view.
        context.scaleBy(x: M.scale, y: M.scale)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        appearance.performAsCurrentDrawingAppearance {
            NSColor(Tokens.key).setFill()
            CGRect(origin: .zero, size: size).fill()
            let glyphs = layout.manager.glyphRange(for: container)
            if glyphs.length > 0 {
                layout.manager.drawBackground(forGlyphRange: glyphs, at: textOrigin)
                layout.manager.drawGlyphs(forGlyphRange: glyphs, at: textOrigin)
            }
            if let footer {
                let text = NSAttributedString(
                    string: footer,
                    attributes: [.font: Typography.writeFindMatches, .foregroundColor: NSColor(Tokens.labelSecondary)])
                let textSize = text.size()
                text.draw(
                    at: CGPoint(
                        x: (size.width - textSize.width) / 2, y: size.height - M.footerOffset - textSize.height / 2))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = size
        return rep
    }

    /// The styled text of a share, laid out in one container for each page.
    /// It keeps the text storage, which owns the layout manager.
    @MainActor
    private final class Layout {
        let storage: NSTextStorage
        let manager = WriteLayoutManager()
        private(set) var containers: [NSTextContainer] = []

        init(_ markdown: String) {
            storage = NSTextStorage(string: markdown)
            storage.addLayoutManager(manager)
            WriteStyler.restyle(storage, around: NSRange(location: 0, length: storage.length))
            var laid = 0
            repeat {
                let container = NSTextContainer(size: WriteShareImages.containerSize)
                container.lineFragmentPadding = 0
                manager.addTextContainer(container)
                let glyphs = manager.glyphRange(for: container)
                // A page that takes no text would take none on the next page
                // either, so the layout stops.
                if glyphs.length == 0, !containers.isEmpty {
                    manager.removeTextContainer(at: manager.textContainers.count - 1)
                    break
                }
                containers.append(container)
                laid = glyphs.upperBound
            } while laid < manager.numberOfGlyphs && containers.count < M.maxPages
        }
    }
}
