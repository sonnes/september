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
/// At rest the window shows only the slide. With the pointer on the window,
/// a quiet bar of controls fades in at the top. The bar is always in the
/// accessibility tree, so Switch Control and Voice Control reach it with no
/// pointer. The keyboard mirrors the spoken line in its input bar, and its
/// Present panel presses the keys of the window.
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
        root.onHover = { [weak self] inside in self?.setBarShown(inside) }
        slideView.autoresizingMask = [.width, .height]
        root.addSubview(slideView)
        root.addSubview(bar)
        rim.autoresizingMask = [.width, .height]
        rim.onResize = { [weak self] frame, _, _ in self?.window.setFrame(frame, display: true) }
        root.addSubview(rim)
        root.onLayout = { [weak self] in self?.layout() }
        window.contentView = root
        bar.alphaValue = 0
        bar.onCommand = { [weak self] command in self?.perform(command) }

        watch = deck.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    /// The window: 16:9, as large as `fill` of `area` allows, in the middle
    /// of `area`, and never smaller than `minimumSize`.
    public static func frame(in area: CGRect) -> CGRect {
        var width = min(area.width * P.fill, area.height * P.fill * P.aspect)
        width = max(width, P.minimumSize.width)
        let height = width / P.aspect
        return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height).integral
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

    private func layout() {
        guard let root = window.contentView else { return }
        slideView.frame = root.bounds
        rim.frame = root.bounds
        let size = bar.fittingSize
        bar.frame = CGRect(
            x: (root.bounds.width - size.width) / 2, y: root.bounds.height - P.barInset - size.height,
            width: size.width, height: size.height
        ).integral
    }

    private func setBarShown(_ shown: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : P.barFade
            bar.animator().alphaValue = shown ? 1 : 0
        }
    }

    // MARK: - Snapshot

    /// Draws slide `slideIndex` of `markdown` with no window on the screen,
    /// with `activeWord` as the index of the spoken word of the beat.
    public static func renderSnapshot(
        _ markdown: String, slideIndex: Int = 0, subtitles: Bool = false, activeWord: Int? = nil,
        size: CGSize = CGSize(width: 960, height: 540), appearance: NSAppearance? = nil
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
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        let view = PresentSlideView(frame: NSRect(origin: .zero, size: size))
        view.appearance = appearance
        window.contentView = view
        view.state = state
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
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

/// The content of the slide window: round corners, and the hover that
/// shows the bar of controls.
private final class PresentStageRootView: NSView {
    var onHover: ((Bool) -> Void)?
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

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

// MARK: - The bar of controls

/// The quiet bar at the top of the slide window: the place and the audio
/// that is ready, and the buttons of Present.
public final class PresentStageBar: NSView {
    typealias P = Metrics.Present

    public private(set) var buttons: [PresentStageButton] = []
    var onCommand: ((PresentStageCommand) -> Void)?
    private let status = PresentStageButton(command: .prepareAll, title: "")
    private let play = PresentStageButton(command: .togglePlay, symbol: "play.fill", label: "Speak")
    private let pace = PresentStageButton(command: .togglePace, title: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = P.barCornerRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        buttons = [
            status,
            PresentStageButton(command: .previousBeat, symbol: "backward.frame.fill", label: "Previous"),
            play,
            PresentStageButton(command: .replay, symbol: "arrow.counterclockwise", label: "Replay"),
            PresentStageButton(command: .nextBeat, symbol: "forward.frame.fill", label: "Next"),
            PresentStageButton(command: .toggleSubtitles, symbol: "captions.bubble", label: "Subtitles"),
            pace,
            PresentStageButton(command: .close, symbol: "xmark", label: "Close"),
        ]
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
        let place = "Slide \(deck.slideIndex + 1) / \(deck.slides.count)"
        let audio = deck.isPreparing ? "Preparing…" : "\(deck.cachedBeats)/\(deck.totalBeats) Cached"
        status.setTitle("\(place) · \(audio)", label: "Prepare Audio. \(place). \(audio)")
        play.setSymbol(deck.isPlaying ? "pause.fill" : "play.fill", label: deck.isPlaying ? "Pause" : "Speak")
        let paceName = deck.pace == .auto ? "Auto" : "Step"
        pace.setTitle(paceName, label: "Pace: \(paceName)")
        button(.toggleSubtitles).isOn = deck.showsSubtitles
        needsLayout = true
    }

    override public var fittingSize: NSSize {
        let widths = buttons.map(\.width)
        let width = widths.reduce(0, +) + P.barSpacing * CGFloat(max(buttons.count - 1, 0)) + 2 * P.barPadding
        return NSSize(width: width, height: P.barHeight)
    }

    override public func layout() {
        super.layout()
        var x = P.barPadding
        for button in buttons {
            let height = button.isPill ? P.barPillHeight : P.barButtonSize
            button.frame = CGRect(x: x, y: (bounds.height - height) / 2, width: button.width, height: height)
            x += button.width + P.barSpacing
        }
    }

    override public var wantsUpdateLayer: Bool { true }

    override public func updateLayer() {
        layer?.backgroundColor = NSColor(Tokens.presentBar).cgColor
        layer?.borderColor = NSColor(Tokens.presentBarStroke).cgColor
    }
}

/// A button of the bar: a symbol, or a short text on a pill. It acts when
/// the pointer goes up on it, and on `AXPress`.
public final class PresentStageButton: NSView {
    typealias P = Metrics.Present

    public let command: PresentStageCommand
    var onPress: (() -> Void)?
    private let image = NSImageView()
    private let text = NSTextField(labelWithString: "")
    let isPill: Bool
    private var hovered = false {
        didSet { needsDisplay = true }
    }
    var isOn = false {
        didSet { image.contentTintColor = NSColor(isOn ? Tokens.presentAccent : Tokens.presentInk) }
    }

    init(command: PresentStageCommand, symbol: String, label: String) {
        self.command = command
        isPill = false
        super.init(frame: .zero)
        image.symbolConfiguration = .init(pointSize: P.barSymbolSize, weight: .semibold)
        image.contentTintColor = NSColor(Tokens.presentInk)
        addSubview(image)
        setUp()
        setSymbol(symbol, label: label)
    }

    init(command: PresentStageCommand, title: String) {
        self.command = command
        isPill = true
        super.init(frame: .zero)
        text.font = Typography.presentBarLabel
        text.textColor = NSColor(Tokens.presentInk)
        text.alignment = .center
        addSubview(text)
        setUp()
        setTitle(title, label: title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func setUp() {
        wantsLayer = true
        layer?.cornerRadius = (isPill ? P.barPillHeight : P.barButtonSize) / 2
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    func setSymbol(_ symbol: String, label: String) {
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        setAccessibilityLabel(label)
        toolTip = label
    }

    func setTitle(_ title: String, label: String) {
        text.stringValue = title
        setAccessibilityLabel(label)
        toolTip = label
    }

    var width: CGFloat {
        isPill ? ceil(text.intrinsicContentSize.width) + 2 * P.barPillPadding : P.barButtonSize
    }

    override public func layout() {
        super.layout()
        image.frame = bounds
        let height = text.intrinsicContentSize.height
        text.frame = CGRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
    }

    override public var wantsUpdateLayer: Bool { true }

    override public func updateLayer() {
        layer?.backgroundColor = hovered ? NSColor(Tokens.presentBarHover).cgColor : NSColor.clear.cgColor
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
