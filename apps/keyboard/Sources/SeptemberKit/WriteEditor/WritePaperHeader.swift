import AppKit

/// The header at the top of a Write paper, inside its top margin.
///
/// At the left, a pill shows the place of the paper, such as `1 / 2`, when
/// more than one paper is open. A press on the pill goes to the next paper.
/// A save error shows after the pill. At the right, quiet tools in the ink
/// of the paper: New, Documents, Share, and Close. A paper that is not
/// active keeps only Close and the pill, so the user can close it or go to
/// it. Empty space of the header drags the paper, as a title bar does.
@MainActor
public final class WritePaperHeader: NSView {
    typealias M = Metrics.WriteEditor

    /// A tool button went up, or got `AXPress`.
    public var onTool: ((WriteTool) -> Void)?
    /// The pill went up, or got `AXPress`.
    public var onNextPaper: (() -> Void)?

    public let pill: WritePaperPill
    /// The save error.
    public let notice = NSTextField(labelWithString: "")
    /// New, Documents, Share, and Close, from left to right.
    public let buttons: [WritePaperHeaderButton]

    /// False on a paper that is not active: New, Documents, and Share hide.
    public var isActive = true {
        didSet {
            guard isActive != oldValue else { return }
            for button in buttons where button.tool != .close { button.isHidden = !isActive }
            layoutParts()
        }
    }

    public override init(frame: NSRect) {
        pill = WritePaperPill()
        buttons = WriteTool.allCases.map { WritePaperHeaderButton(tool: $0) }
        super.init(frame: frame)
        // The header is opaque paper, so the text that scrolls under it
        // never shows behind the pill and the tools.
        wantsLayer = true
        pill.isHidden = true
        pill.action = { [weak self] in self?.onNextPaper?() }
        addSubview(pill)

        notice.font = Typography.writeNotice
        notice.textColor = NSColor(Tokens.labelSecondary)
        notice.lineBreakMode = .byTruncatingTail
        notice.cell?.truncatesLastVisibleLine = true
        notice.isHidden = true
        addSubview(notice)

        for button in buttons {
            button.action = { [weak self, tool = button.tool] in self?.onTool?(tool) }
            addSubview(button)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel("Paper")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override public var isFlipped: Bool { true }
    override public var wantsUpdateLayer: Bool { true }

    /// AppKit calls this again when the appearance changes, so the colour
    /// follows light and dark.
    override public func updateLayer() {
        layer?.backgroundColor = NSColor(Tokens.key).cgColor
    }

    /// The pill, the save error, and the tools. A resting paper dims them,
    /// and its header band stays opaque.
    public var controls: [NSView] { [pill, notice] + buttons }

    public func button(for tool: WriteTool) -> WritePaperHeaderButton {
        buttons.first { $0.tool == tool }!
    }

    /// Shows the pill as paper `index` of `count`, from 1. One paper has
    /// no pill.
    public func setPlace(_ index: Int, of count: Int) {
        pill.isHidden = count < 2
        pill.setPlace(index, of: count)
        layoutParts()
    }

    /// Shows a short notice, such as a save error. Nil hides it.
    public func showNotice(_ text: String?) {
        notice.stringValue = text ?? ""
        notice.isHidden = text == nil
        layoutParts()
    }

    /// True when a press at `locationInWindow` falls on empty space of the
    /// header, which drags the paper. A pill or a tool gets its own press.
    public func dragsWindow(at locationInWindow: NSPoint) -> Bool {
        guard !isHidden else { return false }
        let point = convert(locationInWindow, from: nil)
        guard bounds.contains(point) else { return false }
        let controls: [NSView] = [pill] + buttons
        return !controls.contains { !$0.isHidden && $0.frame.contains(point) }
    }

    override public func mouseDown(with event: NSEvent) {
        if !event.modifierFlags.contains(.command), dragsWindow(at: event.locationInWindow) {
            window?.performDrag(with: event)
            return
        }
        super.mouseDown(with: event)
    }

    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Layout

    override public func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutParts()
    }

    override public func layout() {
        super.layout()
        layoutParts()
    }

    private func layoutParts() {
        let midY = bounds.midY
        var right = bounds.width - M.headerInset + (M.headerButtonSize - M.headerSymbolSize) / 2
        for button in buttons.reversed() where !button.isHidden {
            button.frame = CGRect(
                x: right - M.headerButtonSize, y: midY - M.headerButtonSize / 2, width: M.headerButtonSize,
                height: M.headerButtonSize)
            right = button.frame.minX - M.headerButtonSpacing
        }
        var left = M.headerInset
        if !pill.isHidden {
            let width = pill.fittingWidth
            pill.frame = CGRect(x: left, y: midY - M.pillHeight / 2, width: width, height: M.pillHeight)
            left = pill.frame.maxX + M.headerGap
        }
        let toolsLeft = right + M.headerButtonSpacing - M.headerGap
        let height = notice.intrinsicContentSize.height
        notice.frame = CGRect(x: left, y: midY - height / 2, width: max(0, toolsLeft - left), height: height)
    }
}

/// A tool of the paper header: a symbol in the ink of the paper, on a round
/// hit target that fills on hover. It acts when the button goes up, and on
/// `AXPress`.
@MainActor
public final class WritePaperHeaderButton: NSView {
    public let tool: WriteTool
    var action: (() -> Void)?
    private let image = NSImageView()
    private var hovered = false {
        didSet { needsDisplay = true }
    }
    private var pressed = false {
        didSet { needsDisplay = true }
    }

    init(tool: WriteTool) {
        self.tool = tool
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Metrics.WriteEditor.headerButtonSize / 2
        let configuration = NSImage.SymbolConfiguration(pointSize: Metrics.WriteEditor.headerSymbolSize, weight: .medium)
        image.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        image.imageScaling = .scaleNone
        image.setAccessibilityElement(false)
        image.autoresizingMask = [.width, .height]
        addSubview(image)
        toolTip = tool.title
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(tool.label)
        updateTint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override public func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        image.frame = bounds
    }

    override public var wantsUpdateLayer: Bool { true }

    override public func updateLayer() {
        layer?.backgroundColor = hovered || pressed ? NSColor(Tokens.writeHeaderHover).cgColor : NSColor.clear.cgColor
        updateTint()
    }

    private func updateTint() {
        image.contentTintColor = NSColor(hovered || pressed ? Tokens.keyText : Tokens.labelSecondary)
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(
            NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override public func mouseEntered(with event: NSEvent) { hovered = true }
    override public func mouseExited(with event: NSEvent) { hovered = false }
    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override public func mouseDown(with event: NSEvent) {
        pressed = true
    }

    override public func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { action?() }
    }

    override public func accessibilityPerformPress() -> Bool {
        action?()
        return true
    }
}

/// The pill with the place of the paper, such as `1 / 2`. A press goes to
/// the next paper.
@MainActor
public final class WritePaperPill: NSView {
    var action: (() -> Void)?
    private let label = NSTextField(labelWithString: "")
    private var hovered = false {
        didSet { needsDisplay = true }
    }

    /// The text of the pill, such as `1 / 2`.
    public var title: String { label.stringValue }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Metrics.WriteEditor.pillHeight / 2
        label.font = Typography.writePill
        label.alignment = .center
        label.setAccessibilityElement(false)
        addSubview(label)
        toolTip = "Next Paper (⌘`)"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setPlace(_ index: Int, of count: Int) {
        label.stringValue = "\(index) / \(count)"
        setAccessibilityLabel("Paper \(index) of \(count), Next Paper")
    }

    /// The width of the pill for its text.
    var fittingWidth: CGFloat { ceil(label.intrinsicContentSize.width) + 2 * Metrics.WriteEditor.pillPadding }

    override public func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let height = label.intrinsicContentSize.height
        label.frame = CGRect(x: 0, y: (newSize.height - height) / 2, width: newSize.width, height: height)
    }

    override public var wantsUpdateLayer: Bool { true }

    override public func updateLayer() {
        layer?.backgroundColor = NSColor(hovered ? Tokens.writePillHover : Tokens.writePill).cgColor
        label.textColor = NSColor(hovered ? Tokens.accent : Tokens.labelSecondary)
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(
            NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override public func mouseEntered(with event: NSEvent) { hovered = true }
    override public func mouseExited(with event: NSEvent) { hovered = false }
    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override public func mouseDown(with event: NSEvent) {}

    override public func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action?() }
    }

    override public func accessibilityPerformPress() -> Bool {
        action?()
        return true
    }
}
