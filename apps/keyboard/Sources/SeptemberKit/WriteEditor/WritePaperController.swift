import AppKit

/// The Write paper: a sheet with the Markdown editor, round corners, and no
/// window frame.
///
/// The paper grows out of the input bar of the keyboard when it opens. Its
/// width is the width of the largest A4 page above the keyboard. Its height
/// is the height of its text, so the paper grows up a line at a time as the
/// user types, as paper comes out of a typewriter. At the top of the page,
/// the paper stops, and the editor scrolls its text. With Reduce Motion on,
/// the paper moves with no animation.
///
/// The editor is as wide as the full page and as tall as the paper, with its
/// top on the top of the paper, so the text does not wrap again while the
/// paper opens or grows, and its scroll view shows only the paper.
///
/// Write can have more than one paper open, each with its own page. The
/// user can drag a paper by its header, or place it with the window
/// buttons. Then its page moves with it, so the paper grows in its new place.
///
/// The header at the top of the paper holds the tools. A paper that is not
/// active rests: its text and header dim, and its sheet stays opaque, so
/// papers that overlap never show through each other.
@MainActor
public final class WritePaperController: NSObject, NSWindowDelegate {
    typealias Motion = Metrics.WriteMotion

    public let window: WritePaperWindow
    public let editor: WriteEditor
    /// The pill, the save error, and the tools at the top of the paper.
    public let header = WritePaperHeader()
    /// The destinations of the 4:5 cards, below Share in the header.
    public let sharePanel = WriteSharePanel()
    /// The frame of the full page. The paper grows up to it.
    public private(set) var page: CGRect = .zero
    /// The space between the page and the edges of the screen.
    private var margin: CGFloat = 0
    private let frameMotion = WriteMotionDriver()
    private var targetFrame: CGRect?
    /// True while the paper sets its own frame, so that a move of the
    /// window is not a move by the user.
    private var placing = false
    /// True from a close until the paper opens again, so that the close
    /// tells Write once.
    private var closed = false

    /// False when another paper is active. Then the paper rests: its text
    /// and header dim, and only Close and the pill stay in its header.
    public var isActive = true {
        didSet {
            guard isActive != oldValue else { return }
            applyActive()
        }
    }
    /// A tool of the header went up.
    public var onTool: ((WriteTool) -> Void)?
    public var onClose: (() -> Void)?
    /// The paper became the key window.
    public var onFocus: (() -> Void)?
    private weak var host: (any WriteHost)?

    private var pageView: NSView { editor.view }

    public init(host: any WriteHost) {
        self.host = host
        window = WritePaperWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        editor = WriteEditor()
        super.init()

        window.isReleasedWhenClosed = false
        window.hasShadow = true
        // The paper has no title bar, so the user drags it by its background.
        window.isMovableByWindowBackground = true
        // A borderless window is not in the Command-` cycle of macOS by default.
        window.collectionBehavior.insert(.participatesInCycle)
        // The window is clear, so that the sheet can have round corners.
        window.isOpaque = false
        window.backgroundColor = .clear
        window.delegate = self

        let sheet = PaperSheetView(header: header)
        pageView.autoresizingMask = [.height, .maxXMargin]
        sheet.addSubview(pageView)
        // The header is above the text, so it gets its own clicks.
        sheet.addSubview(header)
        window.contentView = sheet

        header.onTool = { [weak self] tool in self?.press(tool) }
        header.onNextPaper = { [weak self] in self?.window.onNextPaper?(false) }
        editor.onLayoutChange = { [weak self] in self?.fit() }
        // Find opens at the top right of the paper, where the tools are.
        editor.onFindOpenChange = { [weak self] open in
            guard let self else { return }
            header.isHidden = open
            if open { sharePanel.dismiss() }
        }
        editor.onOverlayKey = { [weak self] key in self?.sharePanel.handle(key) ?? false }
        window.onCloseRequest = { [weak self] in self?.close() }
        editor.onTextClick = { [weak self] in self?.sharePanel.dismiss() }
    }

    /// Opens the share panel below Share with the 4:5 cards of the paper.
    /// `onPick` sends the cards to the picked destination.
    public func showShare(
        _ cards: [WriteShareCard], destinations: [WriteShareDestination], icon: (WriteShareDestination) -> NSImage?,
        onPick: @escaping (WriteShareDestination, [WriteShareCard]) -> Void
    ) {
        editor.dismissCompletion()
        sharePanel.onPick = onPick
        sharePanel.show(cards: cards, destinations: destinations, icon: icon, anchor: header.button(for: .share))
    }

    /// Closes the panels of the paper: the share panel and the list of a
    /// `[[` link.
    func dismissPanels() {
        sharePanel.dismiss()
        editor.dismissCompletion()
    }

    /// Does the action of a tool of the header, as a press of its button does.
    public func press(_ tool: WriteTool) {
        onTool?(tool)
    }

    /// Shows the paper as paper `index` of `count` in the pill of its header.
    public func setPlace(_ index: Int, of count: Int) {
        header.setPlace(index, of: count)
    }

    /// Dims the text and the header of a resting paper, and hides the
    /// tools that act on the active paper. The window keeps an alpha of 1.
    private func applyActive() {
        if !isActive { dismissPanels() }
        header.isActive = isActive
        let opacity = isActive ? 1 : Metrics.WriteEditor.restingOpacity
        // The header band stays opaque, and only its controls dim.
        let views: [NSView] = [editor.view] + header.controls
        guard window.isVisible, !reduceMotion else {
            for view in views { view.alphaValue = opacity }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.paperSwitch
            context.timingFunction = Motion.snappyTiming
            for view in views { view.animator().alphaValue = opacity }
        }
    }

    public var isOpen: Bool { window.isVisible }

    /// True while the paper moves, such as while it opens or closes.
    public var isMoving: Bool { frameMotion.isRunning }

    /// Shows a short notice at the top of the paper, such as a save error.
    /// Nil hides it.
    public func showNotice(_ text: String?) {
        header.showNotice(text)
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Opens the paper, or brings it to the front.
    ///
    /// - Parameters:
    ///   - bar: the frame of the input bar on the screen. If it is nil, the
    ///     paper opens with no animation.
    ///   - floor: the top of the keyboard window. The paper opens above it.
    ///   - screen: the visible frame of the screen.
    ///   - margin: the space between the paper and the edges of the screen.
    public func show(from bar: CGRect?, floor: CGFloat, screen: CGRect, margin: CGFloat) {
        let page = WritePaper.page(
            bar: bar ?? CGRect(x: screen.midX, y: floor, width: 0, height: 0), floor: floor, screen: screen,
            margin: margin)
        open(on: page, margin: margin, from: bar)
    }

    /// Opens the paper on `page`, such as a place of the cascade of open
    /// papers. It grows out of `start`. If `start` is nil, the paper opens
    /// with no animation.
    ///
    /// - Parameter focus: false to put the paper on the screen behind the
    ///   key window, with no focus.
    public func open(on page: CGRect, margin: CGFloat, from start: CGRect?, focus: Bool = true) {
        self.page = page
        self.margin = margin
        editor.maxPageHeight = page.height
        present(from: start, focus: focus, duration: Motion.paperOpen)
    }

    /// Opens the paper on `page` next to the open papers: it rises a short
    /// way into its place of the cascade, out of a strip at its left, and
    /// never from below `floor`, the top of the keyboard.
    public func deal(on page: CGRect, margin: CGFloat, floor: CGFloat) {
        self.page = page
        self.margin = margin
        editor.maxPageHeight = page.height
        present(from: WritePaper.dealStartFrame(for: paperFrame, floor: floor), focus: true, duration: Motion.paperDeal)
    }

    /// The paper took the focus from another paper: it settles up into its
    /// frame. The page does not move, so the papers never drift.
    func settle() {
        guard window.isVisible, !reduceMotion, page != .zero, window.alphaValue >= 1 else { return }
        let target = paperFrame
        setFrame(WritePaper.switchStartFrame(for: target), display: true)
        move(to: target, duration: Motion.paperSwitch)
    }

    /// Opens the paper again on the same page. It grows out of `start`, such
    /// as the card of the document on the desk. If `start` is nil, the paper
    /// opens with no animation.
    public func reopen(from start: CGRect?, focus: Bool = true) {
        present(from: start, focus: focus, duration: Motion.deskCards)
    }

    /// The frame of the paper for its text, on its page.
    public var currentPaperFrame: CGRect { paperFrame }

    /// Shrinks the paper into `card` and fades it out, as the desk opens. If
    /// `card` is nil, the paper goes with no animation. The paper does not
    /// close, so the open document stays in the editor.
    public func shrink(into card: CGRect?) {
        dismissPanels()
        guard window.isVisible else { return }
        targetFrame = nil
        guard let card, !reduceMotion else {
            frameMotion.stop()
            window.orderOut(nil)
            return
        }
        let from = window.frame
        frameMotion.run(duration: Motion.deskCards, curve: .snappy) { [weak self] progress in
            guard let self else { return }
            setFrame(from.interpolated(to: card, progress), display: true)
            window.alphaValue = 1 - CGFloat(progress)
            if progress >= 1 {
                window.orderOut(nil)
                window.alphaValue = 1
            }
        }
    }

    private func present(from start: CGRect?, focus: Bool, duration: TimeInterval) {
        closed = false
        let frame = paperFrame
        let animates = start != nil && !reduceMotion && (!window.isVisible || window.alphaValue < 1)
        if let start, animates {
            window.alphaValue = 0
            setFrame(start, display: false)
        } else {
            window.alphaValue = 1
            setFrame(frame, display: false)
            window.invalidateShadow()
        }
        placePage()
        if focus {
            host?.bringToFront(window)
            window.makeFirstResponder(editor.textView)
        } else {
            host?.orderFront(window)
        }
        // The timer of the motion runs only for a paper on the screen. A
        // paper that the host did not put on the screen, as in the tests,
        // takes its frame at once.
        guard animates, window.isVisible else {
            frameMotion.stop()
            window.alphaValue = 1
            setFrame(frame, display: false)
            targetFrame = frame
            return
        }
        // The keyboard floats above the paper, so the paper comes out from
        // behind the bar.
        move(to: frame, duration: duration, fadeIn: true)
    }

    /// Puts the editor at the width of the full page and the height of the sheet.
    private func placePage() {
        guard let sheet = window.contentView else { return }
        pageView.frame = NSRect(x: 0, y: 0, width: page.width, height: sheet.bounds.height)
    }

    private func move(to frame: CGRect, duration: TimeInterval, fadeIn: Bool = false, curve: CubicCurve = .snappy) {
        targetFrame = frame
        let from = window.frame
        let alpha = window.alphaValue
        frameMotion.run(duration: duration, curve: curve) { [weak self] progress in
            guard let self else { return }
            setFrame(from.interpolated(to: frame, progress), display: true)
            if fadeIn { window.alphaValue = alpha + (1 - alpha) * CGFloat(progress) }
            // The shadow of a clear window follows its shape only after a redraw.
            if progress >= 1 { window.invalidateShadow() }
        }
    }

    /// Closes the paper. Write hears of the close at once, so the focus
    /// goes to the next paper with no wait. On the screen, the paper then
    /// drops a short way and fades before its window closes.
    public func close() {
        guard !closed else { return }
        guard window.isVisible, !reduceMotion else {
            window.close()
            return
        }
        didClose()
        let from = window.frame
        let to = WritePaper.closeEndFrame(for: from)
        // The motion keeps the paper until its window closes.
        frameMotion.run(duration: Motion.paperClose, curve: .snappy) { progress in
            self.setFrame(from.interpolated(to: to, progress), display: true)
            self.window.alphaValue = 1 - CGFloat(progress)
            if progress >= 1 {
                self.window.close()
                self.window.alphaValue = 1
            }
        }
    }

    /// Tells Write once that the paper closed: its panels close, the host
    /// forgets its window, and Write saves its document.
    private func didClose() {
        guard !closed else { return }
        closed = true
        targetFrame = nil
        dismissPanels()
        host?.windowClosed(window)
        onClose?()
    }

    /// Sets the frame of the window. A move of the window that the paper
    /// makes is not a move by the user.
    private func setFrame(_ frame: CGRect, display: Bool) {
        placing = true
        window.setFrame(frame, display: display)
        placing = false
    }

    /// The user moved or resized the paper, by its background or with a
    /// window button. The page moves with it, so the paper grows in place.
    private func windowMovedByUser() {
        guard !placing, page != .zero else { return }
        frameMotion.stop()
        let frame = window.frame
        let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? page.union(frame)
        page = WritePaper.page(moved: frame, screen: screen, margin: margin)
        targetFrame = frame
        editor.maxPageHeight = page.height
        placePage()
    }

    // MARK: - Size

    private var paperFrame: CGRect {
        WritePaper.paper(height: editor.contentHeight, on: page)
    }

    /// Grows or shrinks the open paper to its text.
    private func fit() {
        guard window.isVisible else { return }
        let frame = paperFrame
        guard targetFrame != frame else { return }
        if reduceMotion {
            targetFrame = frame
            setFrame(frame, display: true)
            window.invalidateShadow()
        } else {
            move(to: frame, duration: Motion.paperFeed, fadeIn: window.alphaValue < 1, curve: .easeOut)
        }
    }

    /// Draws the sheet of the paper with `markdown` in the editor and its
    /// header, at `width` and as tall as its text, with no window on the
    /// screen. The snapshots and Write Lab use it. With no `appearance`, the
    /// sheet takes the appearance of the app.
    ///
    /// - Parameters:
    ///   - place: the place of the paper and the count of open papers, for
    ///     the pill of the header. One paper has no pill.
    ///   - isActive: false draws a resting paper, with only Close in its
    ///     header, and its text and header dim.
    public static func renderSheet(
        _ markdown: String, width: CGFloat, appearance: NSAppearance? = nil, place: (index: Int, count: Int) = (1, 1),
        isActive: Bool = true
    ) -> NSBitmapImageRep? {
        let editor = WriteEditor()
        let pageHeight = width * WritePaper.pageRatio
        // The window is never on the screen. It gives the drawing a backing scale.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: pageHeight), styleMask: [.borderless],
            backing: .buffered, defer: true)
        // The window is clear, so the sheet takes the paper colour below.
        window.isOpaque = false
        window.backgroundColor = .clear
        let sheet = NSView(frame: NSRect(x: 0, y: 0, width: width, height: pageHeight))
        sheet.appearance = appearance
        window.contentView = sheet
        editor.view.frame = sheet.bounds
        editor.scrollView.hasVerticalScroller = false
        editor.maxPageHeight = pageHeight
        sheet.addSubview(editor.view)
        editor.show(markdown)
        sheet.layoutSubtreeIfNeeded()
        // The sheet shows the top of the document, as the paper opens.
        editor.textView.scroll(.zero)

        let height = min(editor.contentHeight, pageHeight)
        let rect = NSRect(x: 0, y: 0, width: width, height: height)
        // The sheet is not flipped: the top of the paper is at the top of
        // the sheet, and the header stands there.
        let header = WritePaperHeader()
        header.isActive = isActive
        header.setPlace(place.index, of: place.count)
        // A resting paper dims its text and the controls of its header, and
        // its header band stays opaque, as on the screen.
        let opacity = isActive ? 1 : Metrics.WriteEditor.restingOpacity
        editor.view.alphaValue = opacity
        for control in header.controls { control.alphaValue = opacity }
        let headerHeight = Metrics.WriteEditor.headerHeight
        header.frame = NSRect(x: 0, y: pageHeight - headerHeight, width: width, height: headerHeight)
        sheet.addSubview(header)
        let drawn = NSRect(x: 0, y: pageHeight - height, width: width, height: height)
        guard let content = sheet.bitmapImageRepForCachingDisplay(in: drawn) else { return nil }
        sheet.cacheDisplay(in: drawn, to: content)
        guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: content.pixelsWide, pixelsHigh: content.pixelsHigh, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = rect.size
        let draw = {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor(Tokens.key).setFill()
            rect.fill()
            content.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
        (appearance ?? NSApp.effectiveAppearance).performAsCurrentDrawingAppearance(draw)
        return rep
    }

    // MARK: - NSWindowDelegate

    public func windowDidBecomeKey(_ notification: Notification) {
        host?.writeKeyChanged(true)
        onFocus?()
    }

    public func windowDidResignKey(_ notification: Notification) {
        host?.writeKeyChanged(false)
    }

    public func windowDidMove(_ notification: Notification) {
        windowMovedByUser()
    }

    public func windowDidResize(_ notification: Notification) {
        windowMovedByUser()
    }

    public func windowWillClose(_ notification: Notification) {
        frameMotion.stop()
        didClose()
    }
}

/// The sheet of the paper: the paper colour with round corners, and the
/// header along its top.
private final class PaperSheetView: NSView {
    private let header: NSView

    init(header: NSView) {
        self.header = header
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Metrics.WriteEditor.paperCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var wantsUpdateLayer: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let height = Metrics.WriteEditor.headerHeight
        header.frame = NSRect(x: 0, y: newSize.height - height, width: newSize.width, height: height)
    }

    /// AppKit calls this again when the appearance changes, so the colour
    /// follows light and dark.
    override func updateLayer() {
        layer?.backgroundColor = NSColor(Tokens.key).cgColor
    }
}

/// The window of the paper. It has no frame, so it says that it can become
/// the key window. The app has no menu bar of its own, so the window answers
/// Command-N, Command-O, Command-W, and Command-` itself.
public final class WritePaperWindow: NSWindow {
    public var onNewDocument: (() -> Void)?
    /// Command-O: the desk of documents.
    public var onShowDocuments: (() -> Void)?
    /// Command-` goes to the next open paper, and Shift-Command-` to the
    /// previous one. The value is true for the previous paper.
    public var onNextPaper: ((Bool) -> Void)?
    /// Command-W: the paper closes, with its motion.
    public var onCloseRequest: (() -> Void)?

    override public var canBecomeKey: Bool { true }
    override public var canBecomeMain: Bool { true }

    override public func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.subtracting(.shift) == .command, let onNextPaper,
            ["`", "~"].contains(event.charactersIgnoringModifiers ?? "")
        {
            onNextPaper(flags.contains(.shift))
            return true
        }
        guard flags == .command else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "n":
            onNewDocument?()
            return true
        case "o":
            onShowDocuments?()
            return true
        case "w":
            if let onCloseRequest { onCloseRequest() } else { close() }
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }
}
