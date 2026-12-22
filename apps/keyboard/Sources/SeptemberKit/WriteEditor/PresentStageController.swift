import AppKit
import Combine

/// A command of the Audience Slide Window, from a key, a button of its bar,
/// or a button of the Present panel of the keyboard.
public enum PresentStageCommand: Equatable, Sendable {
    case togglePlay
    case nextBeat
    case previousBeat
    case nextSlide
    case previousSlide
    case firstSlide
    case lastSlide
    case replay
    case toggleSubtitles
    case togglePace
    case prepareAll
    case toggleFullScreen
    case close

    /// The command of a key press, or nil. The plain keys are for a hardware
    /// keyboard. The Command and Control keys are the buttons of
    /// `write-present.json`, which never repeat a key of the keyboard.
    public static func command(keyCode: UInt16, characters: String, flags: NSEvent.ModifierFlags) -> PresentStageCommand? {
        let modifiers = flags.intersection([.command, .shift, .control, .option])
        let key = VirtualKey(rawValue: keyCode)
        let letter = characters.lowercased()
        let command: NSEvent.ModifierFlags = .command
        let shiftCommand: NSEvent.ModifierFlags = [.command, .shift]
        func on(_ wanted: NSEvent.ModifierFlags, _ virtual: VirtualKey? = nil, _ character: String? = nil) -> Bool {
            guard modifiers == wanted else { return false }
            if let virtual { return key == virtual }
            return letter == character
        }
        if on(shiftCommand, .return) || on(shiftCommand, nil, "\r") || on([], .escape) || on(command, nil, "w")
            || on(command, nil, ".") {
            return .close
        }
        if on([], .space) || on(command, .return) || on(command, nil, "\r") { return .togglePlay }
        if on([], .right) || on(.control, .right) || on(command, nil, "]") { return .nextBeat }
        if on([], .left) || on(.control, .left) || on(command, nil, "[") { return .previousBeat }
        if on([], .down) || on(command, .down) { return .nextSlide }
        if on([], .up) || on(command, .up) { return .previousSlide }
        if on([], .home) { return .firstSlide }
        if on([], .end) { return .lastSlide }
        if on([], nil, "r") || on(command, nil, "r") { return .replay }
        if on([], nil, "s") || on(shiftCommand, nil, "s") { return .toggleSubtitles }
        if on([], nil, "p") || on(shiftCommand, nil, "p") { return .togglePace }
        if on(shiftCommand, nil, "a") { return .prepareAll }
        if on([.control, .command], nil, "f") { return .toggleFullScreen }
        return nil
    }
}

/// Present: one clean borderless Audience Slide Window above the floating
/// keyboard, with no teleprompter window. The user can share the window in
/// a call, or drag it to a projector and make it full screen.
///
/// The window has two parts: the 16:9 slide on top, and below it a bar of
/// controls that always shows. The bar never covers the slide. Present
/// opens paused, and nothing speaks until Play. The keyboard mirrors the
/// spoken line in its input bar, and its Present panel presses the keys of
/// the window.
@MainActor
public final class PresentStageController: NSObject, NSWindowDelegate {
    typealias P = Metrics.Present

    public let window: PresentStageWindow
    public let deck: PresentDeck
    public let slideView = PresentSlideView()
    public let bar = PresentStageBar()
    /// The edges and corners that resize the window. It covers the window,
    /// and takes only a click on its rim.
    public let rim = WritePaperResizeView()
    /// The window closed: Esc, Command-W, Command-., Shift-Command-Return, or Close.
    public var onClose: (() -> Void)?
    /// The slide, the beat, or the spoken word changed.
    public var onChange: (() -> Void)?
    private weak var host: (any WriteHost)?
    private var watch: AnyCancellable?

    public init(deck: PresentDeck, host: (any WriteHost)?) {
        self.deck = deck
        self.host = host
        window = PresentStageWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        super.init()

        window.isReleasedWhenClosed = false
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.collectionBehavior.formUnion([.participatesInCycle, .fullScreenPrimary])
        window.isOpaque = false
        window.backgroundColor = .clear
        window.delegate = self
        window.onCommand = { [weak self] command in self?.perform(command) }

        let root = PresentStageRootView()
        root.addSubview(slideView)
        root.addSubview(bar)
        rim.autoresizingMask = [.width, .height]
        rim.onResize = { [weak self] frame, _, _ in self?.window.setFrame(frame, display: true) }
        root.addSubview(rim)
        root.onLayout = { [weak self] in self?.layout() }
        window.contentView = root
        bar.onCommand = { [weak self] command in self?.perform(command) }

        watch = deck.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    /// The window: a 16:9 slide with the bar below it, as large as `fill`
    /// of `area` allows, in the middle of `area`. The slide is never smaller
    /// than `minimumSize`.
    public static func frame(in area: CGRect) -> CGRect {
        var width = min(area.width * P.fill, (area.height * P.fill - P.barDockHeight) * P.aspect)
        // Even sides keep the window in the middle of `area` on whole points.
        width = (max(width, P.minimumSize.width) / 2).rounded(.down) * 2
        let height = (width / P.aspect / 2).rounded() * 2 + P.barDockHeight
        return CGRect(x: (area.midX - width / 2).rounded(), y: (area.midY - height / 2).rounded(), width: width, height: height)
    }

    /// Opens the window in the middle of `area` with the focus.
    public func show(in area: CGRect) {
        window.setFrame(Self.frame(in: area), display: true)
        layout()
        host?.bringToFront(window)
    }

    public var isOpen: Bool { window.isVisible }

    /// Stops the speech at once and takes the window away.
    public func close() {
        deck.stop()
        window.orderOut(nil)
        onClose?()
    }

    public func perform(_ command: PresentStageCommand) {
        switch command {
        case .togglePlay: deck.togglePlay()
        case .nextBeat: deck.nextBeat()
        case .previousBeat: deck.previousBeat()
        case .nextSlide: deck.nextSlide()
        case .previousSlide: deck.previousSlide()
        case .firstSlide: deck.firstSlide()
        case .lastSlide: deck.lastSlide()
        case .replay: deck.replayBeat()
        case .toggleSubtitles: deck.toggleSubtitles()
        case .togglePace: deck.togglePace()
        case .prepareAll: deck.prepareAll()
        case .toggleFullScreen: window.toggleFullScreen(nil)
        case .close: return close()
        }
        refresh()
    }

    private func refresh() {
        slideView.state = PresentSlideState(deck: deck)
        bar.update(deck)
        layout()
        onChange?()
    }

    /// The bar takes the bottom of the window, and the slide the rest.
    private func layout() {
        guard let root = window.contentView else { return }
        let (dock, slide) = root.bounds.divided(atDistance: min(P.barDockHeight, root.bounds.height), from: .minYEdge)
        bar.frame = dock
        bar.layoutSubtreeIfNeeded()
        slideView.frame = slide
        rim.frame = root.bounds
    }

    // MARK: - Snapshot

    /// Draws the window at slide `slideIndex` of `markdown`, the slide and
    /// the bar below it, with no window on the screen, with `activeWord` as
    /// the index of the spoken word of the beat.
    public static func renderSnapshot(
        _ markdown: String, slideIndex: Int = 0, subtitles: Bool = false, activeWord: Int? = nil,
        size: CGSize = CGSize(width: 960, height: 540 + Metrics.Present.barDockHeight), appearance: NSAppearance? = nil
    ) -> NSBitmapImageRep? {
        let deck = PresentDeck(content: PresentDeckParser.parse(markdown), voice: SilentPresentVoice())
        for _ in 0..<min(max(slideIndex, 0), deck.slides.count - 1) { deck.nextSlide() }
        deck.showsSubtitles = subtitles
        var state = PresentSlideState(deck: deck)
        if let activeWord {
            let words = WordTimes.wordRanges(in: state.spokenText)
            state.activeWord = words.indices.contains(activeWord) ? words[activeWord] : nil
        }
        // The window is never on the screen. It gives the drawing a backing scale.
        let stage = PresentStageController(deck: deck, host: nil)
        stage.window.setFrame(CGRect(origin: .zero, size: size), display: false)
        guard let root = stage.window.contentView else { return nil }
        root.appearance = appearance
        stage.layout()
        stage.slideView.state = state
        root.layoutSubtreeIfNeeded()
        guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return nil }
        root.cacheDisplay(in: root.bounds, to: rep)
        return rep
    }

    // MARK: - NSWindowDelegate

    public func windowDidBecomeKey(_ notification: Notification) {
        host?.writeKeyChanged(true)
    }

    public func windowDidResignKey(_ notification: Notification) {
        host?.writeKeyChanged(false)
    }
}

/// The window of the slide. It has no frame, so it says that it can become
/// the key window, and it answers the keys of Present itself.
public final class PresentStageWindow: NSWindow {
    public var onCommand: ((PresentStageCommand) -> Void)?

    override public var canBecomeKey: Bool { true }
    override public var canBecomeMain: Bool { true }

    override public func keyDown(with event: NSEvent) {
        if handle(event) { return }
        super.keyDown(with: event)
    }

    override public func performKeyEquivalent(with event: NSEvent) -> Bool {
        handle(event) || super.performKeyEquivalent(with: event)
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let onCommand,
            let command = PresentStageCommand.command(
                keyCode: event.keyCode, characters: event.charactersIgnoringModifiers ?? "", flags: event.modifierFlags)
        else { return false }
        onCommand(command)
        return true
    }
}

/// The content of the slide window: round corners over the slide and the bar.
private final class PresentStageRootView: NSView {
    var onLayout: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Metrics.Present.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        onLayout?()
    }
}

// MARK: - The bar of controls

/// The bar below the slide. It always shows. On the left, the place and the
/// audio that is ready (a press prepares every beat). In the middle,
/// Previous, Play or Pause, Next, and Replay. On the right, Subtitles, the
/// pace, and Close. A drag on its empty space moves the window.
public final class PresentStageBar: NSView {
    typealias P = Metrics.Present

    public private(set) var buttons: [PresentStageButton] = []
    var onCommand: ((PresentStageCommand) -> Void)?
    private let place = PresentStageLabel()
    private let status = PresentStageButton(command: .prepareAll, title: "")
    private let play = PresentStageButton(command: .togglePlay, symbol: "play.fill", title: "Play", prominent: true)
    private let pace = PresentStageButton(command: .togglePace, title: "")
    private var leading: [PresentStageButton] { [status] }
    private var middle: [PresentStageButton] { Array(buttons[1...4]) }
    private var trailing: [PresentStageButton] { Array(buttons[5...]) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        buttons = [
            status,
            PresentStageButton(command: .previousBeat, symbol: "backward.frame.fill", label: "Previous"),
            play,
            PresentStageButton(command: .nextBeat, symbol: "forward.frame.fill", title: "Next", trailingSymbol: true),
            PresentStageButton(command: .replay, symbol: "arrow.counterclockwise", label: "Replay"),
            PresentStageButton(command: .toggleSubtitles, symbol: "captions.bubble", label: "Subtitles"),
            pace,
            PresentStageButton(command: .close, symbol: "xmark", label: "Close"),
        ]
        addSubview(place)
        for button in buttons {
            button.onPress = { [weak self, weak button] in
                guard let button else { return }
                self?.onCommand?(button.command)
            }
            addSubview(button)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel("Present controls")
    }

    convenience init() { self.init(frame: .zero) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// The button of `command`.
    public func button(_ command: PresentStageCommand) -> PresentStageButton {
        buttons.first { $0.command == command }!
    }

    func update(_ deck: PresentDeck) {
        place.stringValue = "\(deck.slideIndex + 1) / \(deck.slides.count)"
        place.setAccessibilityLabel("Slide \(deck.slideIndex + 1) of \(deck.slides.count)")
        let audio = deck.isPreparing ? "Preparing…" : "\(deck.cachedBeats)/\(deck.totalBeats) Cached"
        status.setTitle(audio, label: "Prepare Audio. \(audio)")
        let playing = deck.isPlaying
        play.setSymbol(playing ? "pause.fill" : "play.fill", title: playing ? "Pause" : "Play")
        let paceName = deck.pace == .auto ? "Auto" : "Step"
        pace.setTitle(paceName, label: "Pace: \(paceName)")
        button(.toggleSubtitles).isOn = deck.showsSubtitles
        needsLayout = true
    }

    /// The width of a group of buttons in a row.
    private func width(_ group: [PresentStageButton]) -> CGFloat {
        group.map(\.width).reduce(0, +) + P.barSpacing * CGFloat(max(group.count - 1, 0))
    }

    /// Places `group` in a row from `x`.
    private func place(_ group: [PresentStageButton], from x: CGFloat) {
        var x = x
        for button in group {
            let height = button.isPill ? P.barPillHeight : P.barButtonSize
            button.frame = CGRect(x: x, y: ((bounds.height - height) / 2).rounded(), width: button.width, height: height)
            x += button.width + P.barSpacing
        }
    }

    override public var fittingSize: NSSize {
        let place = ceil(place.intrinsicContentSize.width) + P.barSpacing
        let width = place + width(leading) + width(middle) + width(trailing) + 2 * P.barGroupGap + 2 * P.barPadding
        return NSSize(width: width, height: P.barDockHeight)
    }

    override public func layout() {
        super.layout()
        let placeSize = place.intrinsicContentSize
        place.frame = CGRect(
            x: P.barPadding, y: ((bounds.height - placeSize.height) / 2).rounded(),
            width: ceil(placeSize.width), height: ceil(placeSize.height))
        let leadingEnd = place.frame.maxX + P.barSpacing
        place(leading, from: leadingEnd)
        let trailingStart = bounds.width - P.barPadding - width(trailing)
        place(trailing, from: trailingStart)
        // The playback sits in the middle, and moves aside in a narrow window.
        let middleWidth = width(middle)
        let lowest = leadingEnd + width(leading) + P.barGroupGap
        let highest = trailingStart - P.barGroupGap - middleWidth
        place(middle, from: max(lowest, min((bounds.width - middleWidth) / 2, highest)).rounded())
    }

    override public var mouseDownCanMoveWindow: Bool { true }
    override public var isOpaque: Bool { true }

    override public func draw(_ dirtyRect: NSRect) {
        NSColor(Tokens.presentBar).setFill()
        bounds.fill()
        NSColor(Tokens.presentBarRule).setFill()
        CGRect(x: bounds.minX, y: bounds.maxY - P.barRule, width: bounds.width, height: P.barRule).fill()
    }
}

/// The place in the deck on the bar. A click goes through it to the bar,
/// so a drag on it moves the window.
final class PresentStageLabel: NSTextField {
    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        usesSingleLineMode = true
        cell?.wraps = false
        cell?.lineBreakMode = .byClipping
        font = Typography.presentBarLabel
        textColor = NSColor(Tokens.presentMuted)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A button of the bar: a symbol, a short text on a pill, or both. It acts
/// when the pointer goes up on it, and on `AXPress`.
public final class PresentStageButton: NSView {
    typealias P = Metrics.Present

    public let command: PresentStageCommand
    var onPress: (() -> Void)?
    private let image = NSImageView()
    private let text = NSTextField(labelWithString: "")
    let isPill: Bool
    private let hasSymbol: Bool
    private let trailingSymbol: Bool
    private let prominent: Bool
    private var hovered = false {
        didSet { needsDisplay = true }
    }
    var isOn = false {
        didSet { image.contentTintColor = NSColor(isOn ? Tokens.presentAccent : Tokens.presentInk) }
    }

    /// A round button with only a symbol.
    init(command: PresentStageCommand, symbol: String, label: String) {
        self.command = command
        isPill = false
        hasSymbol = true
        trailingSymbol = false
        prominent = false
        super.init(frame: .zero)
        setUp()
        setSymbol(symbol, label: label)
    }

    /// A pill with a text, and a symbol before or after it.
    init(command: PresentStageCommand, symbol: String? = nil, title: String, trailingSymbol: Bool = false, prominent: Bool = false) {
        self.command = command
        isPill = true
        hasSymbol = symbol != nil
        self.trailingSymbol = trailingSymbol
        self.prominent = prominent
        super.init(frame: .zero)
        setUp()
        if let symbol { setSymbol(symbol, title: title) } else { setTitle(title, label: title) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func setUp() {
        image.symbolConfiguration = .init(pointSize: P.barSymbolSize, weight: .semibold)
        image.contentTintColor = NSColor(Tokens.presentInk)
        text.font = Typography.presentBarLabel
        text.textColor = NSColor(Tokens.presentInk)
        text.alignment = .center
        if hasSymbol { addSubview(image) }
        if isPill { addSubview(text) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    func setSymbol(_ symbol: String, label: String) {
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        setAccessibilityLabel(label)
        toolTip = label
    }

    /// A symbol and a text that says the same, as on Play and Next.
    func setSymbol(_ symbol: String, title: String) {
        text.stringValue = title
        setSymbol(symbol, label: title)
        needsLayout = true
    }

    func setTitle(_ title: String, label: String) {
        text.stringValue = title
        setAccessibilityLabel(label)
        toolTip = label
        needsLayout = true
    }

    private var symbolWidth: CGFloat { hasSymbol ? P.barSymbolSize + 2 : 0 }

    var width: CGFloat {
        guard isPill else { return P.barButtonSize }
        let gap = hasSymbol ? symbolWidth + P.barPillGap : 0
        return ceil(text.intrinsicContentSize.width) + gap + 2 * P.barPillPadding
    }

    override public func layout() {
        super.layout()
        guard isPill else {
            image.frame = bounds
            return
        }
        let height = text.intrinsicContentSize.height
        let textWidth = ceil(text.intrinsicContentSize.width)
        guard hasSymbol else {
            text.frame = CGRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
            return
        }
        var x = P.barPillPadding
        let symbol = CGRect(x: 0, y: 0, width: symbolWidth, height: bounds.height)
        let label = CGRect(x: 0, y: ((bounds.height - height) / 2).rounded(), width: textWidth, height: height)
        if trailingSymbol {
            text.frame = label.offsetBy(dx: x, dy: 0)
            x += textWidth + P.barPillGap
            image.frame = symbol.offsetBy(dx: x, dy: 0)
        } else {
            image.frame = symbol.offsetBy(dx: x, dy: 0)
            x += symbolWidth + P.barPillGap
            text.frame = label.offsetBy(dx: x, dy: 0)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let shape = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        if prominent {
            NSColor(Tokens.presentBarPrimary).setFill()
            shape.fill()
        }
        if hovered {
            NSColor(Tokens.presentBarHover).setFill()
            shape.fill()
        }
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override public func mouseEntered(with event: NSEvent) { hovered = true }
    override public func mouseExited(with event: NSEvent) { hovered = false }
    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override public var mouseDownCanMoveWindow: Bool { false }
    override public func mouseDown(with event: NSEvent) {}

    override public func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPress?()
    }

    override public func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }
}
