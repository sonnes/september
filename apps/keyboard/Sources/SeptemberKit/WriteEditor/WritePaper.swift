import CoreGraphics

/// The place of the Write paper, and the scroll of its text.
///
/// The page is the largest sheet with the shape of A4 paper in the space
/// above the keyboard window, centred on the input bar. The paper fills the
/// page from the bottom up, as tall as its text, as paper comes out of a
/// typewriter. At the top of the page, the paper stops, and the text moves up
/// so that the typing line stays at the bottom. Frames use the coordinates of
/// AppKit, with the origin at the bottom left.
public enum WritePaper {
    /// The height of A4 paper divided by its width.
    static let pageRatio: CGFloat = 297 / 210

    /// The frame of the full page.
    ///
    /// - Parameters:
    ///   - bar: the frame of the input bar on the screen.
    ///   - floor: the top of the keyboard window.
    ///   - screen: the visible frame of the screen.
    ///   - margin: the space between the page and the edges of the screen.
    ///     The same space is kept above `floor`.
    public static func page(bar: CGRect, floor: CGFloat, screen: CGRect, margin: CGFloat) -> CGRect {
        let bottom = floor + margin
        var height = screen.maxY - margin - bottom
        var width = height / pageRatio
        if width > screen.width - 2 * margin {
            width = screen.width - 2 * margin
            height = width * pageRatio
        }
        let x = min(max(bar.midX - width / 2, screen.minX + margin), screen.maxX - margin - width)
        return CGRect(x: x, y: max(bottom, screen.minY), width: width, height: height)
    }

    /// The number of places in the cascade of open papers before it starts
    /// again.
    public static let cascadeSteps = 6

    /// The page of the place `slot` in the cascade of open papers.
    ///
    /// Place 0 is `base`. Each next place moves by
    /// `Metrics.WriteEditor.cascadeOffset`: to the right, and up from the
    /// bottom of the base page, with the same top. When the last place does
    /// not fit at the right of the screen, the places step to the left.
    public static func page(slot: Int, base: CGRect, screen: CGRect, margin: CGFloat) -> CGRect {
        let step = CGFloat(slot % cascadeSteps)
        let offset = Metrics.WriteEditor.cascadeOffset
        let last = CGFloat(cascadeSteps - 1)
        let left = screen.minX + margin
        let right = screen.maxX - margin - base.width
        let direction: CGFloat = base.minX + last * offset.width > right ? -1 : 1
        let x = min(max(base.minX + direction * step * offset.width, left), max(left, right))
        let rise = min(step * offset.height, max(0, base.height - offset.height))
        return CGRect(x: x, y: base.minY + rise, width: base.width, height: base.height - rise)
    }

    /// The page of a new paper: the first place of the cascade where no
    /// page of `open` starts. When each place is taken, the place after the
    /// open papers.
    public static func nextPage(base: CGRect, screen: CGRect, margin: CGFloat, open: [CGRect]) -> CGRect {
        for slot in 0..<cascadeSteps {
            let page = page(slot: slot, base: base, screen: screen, margin: margin)
            if !open.contains(where: { $0.origin == page.origin }) { return page }
        }
        return page(slot: open.count, base: base, screen: screen, margin: margin)
    }

    /// The page of a paper that the user moved or resized to `frame`. The
    /// paper keeps its place and width, and it can grow up to the top of
    /// the screen, less `margin`. A frame off the screen comes back on it.
    public static func page(moved frame: CGRect, screen: CGRect, margin: CGFloat) -> CGRect {
        let width = min(frame.width, screen.width)
        let height = min(frame.height, screen.height)
        let x = min(max(frame.minX, screen.minX), screen.maxX - width)
        let y = min(max(frame.minY, screen.minY), screen.maxY - height)
        return CGRect(x: x, y: y, width: width, height: max(height, screen.maxY - margin - y))
    }

    /// The page of a paper that the user resized to `frame`. The paper
    /// keeps its exact size, so it does not grow with its text. A frame off
    /// the screen comes back on it.
    public static func page(resized frame: CGRect, screen: CGRect) -> CGRect {
        let width = min(frame.width, screen.width)
        let height = min(frame.height, screen.height)
        let x = min(max(frame.minX, screen.minX), screen.maxX - width)
        let y = min(max(frame.minY, screen.minY), screen.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    // MARK: - Resize

    /// The edges of the paper under `point`, or none. The rim of an edge
    /// lies `resizeEdge` points inside `bounds`. A corner takes
    /// `resizeCorner` points along each of its two edges, as an L.
    public static func resizeEdges(at point: CGPoint, in bounds: CGRect) -> WritePaperEdges {
        let edge = Metrics.WriteEditor.resizeEdge
        let corner = Metrics.WriteEditor.resizeCorner
        guard bounds.contains(point), !bounds.insetBy(dx: edge, dy: edge).contains(point) else { return [] }
        let nearX = point.x < bounds.minX + edge || point.x > bounds.maxX - edge
        let nearY = point.y < bounds.minY + edge || point.y > bounds.maxY - edge
        var edges: WritePaperEdges = []
        if point.x < bounds.minX + edge || (point.x < bounds.minX + corner && nearY) { edges.insert(.left) }
        if point.x > bounds.maxX - edge || (point.x > bounds.maxX - corner && nearY) { edges.insert(.right) }
        if point.y < bounds.minY + edge || (point.y < bounds.minY + corner && nearX) { edges.insert(.bottom) }
        if point.y > bounds.maxY - edge || (point.y > bounds.maxY - corner && nearX) { edges.insert(.top) }
        return edges
    }

    /// The frame of a paper after a drag of `edges` by `delta`. The edges
    /// that do not move stay. The paper keeps `minimum`, and the moved edges
    /// stay inside `screen`.
    public static func resizedFrame(
        from start: CGRect, edges: WritePaperEdges, delta: CGSize,
        minimum: CGSize = Metrics.WriteEditor.minimumPaperSize, screen: CGRect
    ) -> CGRect {
        var (minX, maxX, minY, maxY) = (start.minX, start.maxX, start.minY, start.maxY)
        if edges.contains(.left) { minX = min(max(start.minX + delta.width, screen.minX), maxX - minimum.width) }
        if edges.contains(.right) { maxX = max(min(start.maxX + delta.width, screen.maxX), minX + minimum.width) }
        if edges.contains(.bottom) { minY = min(max(start.minY + delta.height, screen.minY), maxY - minimum.height) }
        if edges.contains(.top) { maxY = max(min(start.maxY + delta.height, screen.maxY), minY + minimum.height) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The frame of the paper for a text of `height` points. The paper grows
    /// up from the bottom of the page and stops at the top of the page.
    public static func paper(height: CGFloat, on page: CGRect) -> CGRect {
        CGRect(x: page.minX, y: page.minY, width: page.width, height: min(height, page.height))
    }

    // MARK: - Motion

    /// The frame that a next paper rises from into `paper`: a short strip
    /// at its left, `dealRise` lower, and never below `floor`, the top of
    /// the keyboard.
    public static func dealStartFrame(for paper: CGRect, floor: CGFloat) -> CGRect {
        let y = max(paper.minY - Metrics.WriteEditor.dealRise, min(floor, paper.minY))
        return CGRect(
            x: paper.minX, y: y, width: paper.width, height: min(Metrics.WriteEditor.dealStartHeight, paper.height))
    }

    /// The frame that a paper settles up from into `frame` as it takes the
    /// focus.
    public static func switchStartFrame(for frame: CGRect) -> CGRect {
        frame.offsetBy(dx: 0, dy: -Metrics.WriteEditor.switchLift)
    }

    /// The frame that a closed paper drops to from `frame` as it fades.
    public static func closeEndFrame(for frame: CGRect) -> CGRect {
        frame.offsetBy(dx: 0, dy: -Metrics.WriteEditor.closeDrop)
    }

    /// The scroll origin that keeps the caret in view on a full page, in the
    /// flipped coordinates of the text, with y down.
    ///
    /// A caret below the view moves the text up so that the caret line sits
    /// `margin` above the bottom of the view, as a typewriter feeds paper. A
    /// caret above the view brings its line to `margin` below the top. A
    /// caret in view does not move the text.
    public static func scrollOrigin(
        caretMaxY: CGFloat, current: CGFloat, visibleHeight: CGFloat, contentHeight: CGFloat,
        margin: CGFloat, caretHeight: CGFloat = 0
    ) -> CGFloat {
        let highest = max(0, contentHeight - visibleHeight)
        var origin = current
        if caretMaxY > current + visibleHeight - margin {
            origin = caretMaxY - (visibleHeight - margin)
        } else if caretMaxY - caretHeight < current + margin {
            origin = caretMaxY - caretHeight - margin
        }
        return min(max(origin, 0), highest)
    }

    /// The frame of a panel that hangs from a button at the top right of
    /// the paper, such as the share panel: `gap` below `anchor`, with its
    /// right edge on the right edge of the button, or above it when the
    /// screen ends below. The panel stays inside `screen` from left to right.
    public static func popoverFrame(anchor: CGRect, size: CGSize, gap: CGFloat, screen: CGRect) -> CGRect {
        var y = anchor.minY - gap - size.height
        if y < screen.minY { y = anchor.maxY + gap }
        let x = max(screen.minX, min(anchor.maxX - size.width, screen.maxX - size.width))
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// The frame of the list of a `[[` link on the screen: `gap` below the
    /// `[[` at `anchor`, or above it when the screen ends below. The list
    /// stays inside `screen` from left to right.
    public static func completionFrame(anchor: CGRect, size: CGSize, gap: CGFloat, screen: CGRect) -> CGRect {
        var y = anchor.minY - gap - size.height
        if y < screen.minY { y = anchor.maxY + gap }
        let x = max(screen.minX, min(anchor.minX, screen.maxX - size.width))
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}

/// The edges of a paper that a resize drag moves.
public struct WritePaperEdges: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let left = WritePaperEdges(rawValue: 1 << 0)
    public static let right = WritePaperEdges(rawValue: 1 << 1)
    public static let bottom = WritePaperEdges(rawValue: 1 << 2)
    public static let top = WritePaperEdges(rawValue: 1 << 3)
}
