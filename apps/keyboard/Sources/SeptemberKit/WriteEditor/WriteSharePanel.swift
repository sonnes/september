import AppKit

/// A place that the 4:5 cards of a paper go to from the share panel.
///
/// WhatsApp and Telegram for macOS have no Share extension, so the share
/// picker of macOS does not list them. The panel lists each chat app that
/// is installed, and opens the PNG files with it, as a drop of the files on
/// the app does. The cards also go on the clipboard, so the user can paste
/// them in the chat.
public enum WriteShareDestination: CaseIterable, Sendable {
    case whatsApp
    case telegram
    case signal
    case messages
    case mail
    case airDrop
    case copyImage
    case showInFinder
    case more

    /// The bundle identifiers of a chat app, the first that is installed wins.
    public var bundleIdentifiers: [String] {
        switch self {
        case .whatsApp: ["net.whatsapp.WhatsApp"]
        case .telegram: ["com.tdesktop.Telegram", "ru.keepcoder.Telegram"]
        case .signal: ["org.whispersystems.signal-desktop"]
        default: []
        }
    }

    /// The sharing service of macOS that sends the cards.
    public var service: NSSharingService.Name? {
        switch self {
        case .messages: .composeMessage
        case .mail: .composeEmail
        case .airDrop: .sendViaAirDrop
        default: nil
        }
    }

    /// True for Copy Image, Show in Finder, and More, below the divider.
    public var isAction: Bool { [.copyImage, .showInFinder, .more].contains(self) }

    /// The name of the row for `count` cards.
    public func title(count: Int) -> String {
        switch self {
        case .whatsApp: "WhatsApp"
        case .telegram: "Telegram"
        case .signal: "Signal"
        case .messages: "Messages"
        case .mail: "Mail"
        case .airDrop: "AirDrop"
        case .copyImage: count > 1 ? "Copy \(count) Images" : "Copy Image"
        case .showInFinder: "Show in Finder"
        case .more: "More…"
        }
    }

    /// The symbol of a row with no app icon.
    public var symbol: String {
        switch self {
        case .whatsApp, .telegram, .signal: "bubble.left"
        case .messages: "message"
        case .mail: "envelope"
        case .airDrop: "dot.radiowaves.left.and.right"
        case .copyImage: "doc.on.doc"
        case .showInFinder: "folder"
        case .more: "ellipsis.circle"
        }
    }

    /// The destinations for `urls` in `environment`: each installed chat
    /// app, each service that can send the files, then the actions.
    @MainActor
    public static func available(in environment: WriteShareEnvironment, urls: [URL]) -> [WriteShareDestination] {
        allCases.filter { destination in
            if destination.isAction { return true }
            if let service = destination.service { return environment.canPerformService(service, urls) }
            return environment.applicationURL(of: destination) != nil
        }
    }
}

/// The apps, the services, Finder, and the clipboard that Share uses. The
/// tests give stand-ins, so that no app opens.
@MainActor
public struct WriteShareEnvironment {
    /// The app with a bundle identifier, if it is installed.
    public var applicationURL: (String) -> URL?
    public var icon: (URL) -> NSImage?
    /// Opens files with an app.
    public var openApp: ([URL], URL) -> Void
    public var canPerformService: (NSSharingService.Name, [URL]) -> Bool
    public var performService: (NSSharingService.Name, [URL]) -> Void
    /// Shows files in Finder.
    public var reveal: ([URL]) -> Void
    /// Opens the share picker of macOS at a view, for Photos, Notes, and
    /// each Share extension.
    public var showPicker: ([URL], NSView) -> Void
    public var pasteboard: NSPasteboard

    public init(
        applicationURL: @escaping (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
        icon: @escaping (URL) -> NSImage? = { NSWorkspace.shared.icon(forFile: $0.path) },
        openApp: @escaping ([URL], URL) -> Void = { urls, app in
            NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        },
        canPerformService: @escaping (NSSharingService.Name, [URL]) -> Bool = { name, urls in
            NSSharingService(named: name)?.canPerform(withItems: urls) ?? false
        },
        performService: @escaping (NSSharingService.Name, [URL]) -> Void = { name, urls in
            NSSharingService(named: name)?.perform(withItems: urls)
        },
        reveal: @escaping ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) },
        showPicker: @escaping ([URL], NSView) -> Void = { urls, view in
            NSSharingServicePicker(items: urls).show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        },
        pasteboard: NSPasteboard = .general
    ) {
        self.applicationURL = applicationURL
        self.icon = icon
        self.openApp = openApp
        self.canPerformService = canPerformService
        self.performService = performService
        self.reveal = reveal
        self.showPicker = showPicker
        self.pasteboard = pasteboard
    }

    /// The apps and services of the Mac.
    public static var system: WriteShareEnvironment { WriteShareEnvironment() }

    /// The installed app of a chat destination.
    public func applicationURL(of destination: WriteShareDestination) -> URL? {
        destination.bundleIdentifiers.lazy.compactMap(applicationURL).first
    }

    /// Sends `cards` to `destination`. More opens the picker at `anchor`.
    public func share(_ cards: [WriteShareCard], to destination: WriteShareDestination, anchor: NSView) {
        let urls = cards.map(\.url)
        switch destination {
        case .whatsApp, .telegram, .signal:
            guard let app = applicationURL(of: destination) else { return }
            copy(cards)
            openApp(urls, app)
        case .messages, .mail, .airDrop:
            if let service = destination.service { performService(service, urls) }
        case .copyImage:
            copy(cards)
        case .showInFinder:
            reveal(urls)
        case .more:
            showPicker(urls, anchor)
        }
    }

    /// Puts each card on the clipboard as a PNG and as its file, with no
    /// text, so the clipboard history keeps nothing.
    public func copy(_ cards: [WriteShareCard]) {
        let items = cards.map { card in
            let item = NSPasteboardItem()
            item.setData(card.pngData, forType: .png)
            item.setData(card.url.dataRepresentation, forType: .fileURL)
            return item
        }
        pasteboard.clearContents()
        pasteboard.writeObjects(items)
    }
}

/// The share panel below Share in the header of the paper: a thumbnail of
/// the first card, then one row for each destination.
///
/// The panel never takes the focus, so the caret stays on the paper. While
/// it is open, Up and Down on the paper move the highlight, Return picks the
/// highlighted row, and Esc closes the panel. A click or `AXPress` on a row
/// picks it.
@MainActor
public final class WriteSharePanel {
    typealias M = Metrics.WriteShare

    let window: NSPanel
    private let list = WriteShareList()
    public private(set) var isOpen = false
    public private(set) var cards: [WriteShareCard] = []
    public private(set) var destinations: [WriteShareDestination] = []
    /// The highlighted row, which Return picks.
    public private(set) var highlighted = 0
    /// A row was picked. The panel is closed by then.
    var onPick: ((WriteShareDestination, [WriteShareCard]) -> Void)?

    public init() {
        window = WriteSharePanelWindow(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.becomesKeyOnlyIfNeeded = true
        window.contentView = list
        list.onPick = { [weak self] index in self?.pick(at: index) }
        list.onHover = { [weak self] index in self?.highlight(index) }
    }

    /// The rows of the destinations, in order.
    public var rows: [WriteShareRow] { list.rows }

    /// The text beside the thumbnail, such as `4:5 Image · 1080 × 1350`.
    public var previewLabel: String {
        let size = "\(Int(M.cardSize.width * M.scale)) × \(Int(M.cardSize.height * M.scale))"
        return cards.count > 1 ? "\(cards.count) × 4:5 Images · \(size)" : "4:5 Image · \(size)"
    }

    /// Opens the panel with `cards` below `anchor`, the Share button. The
    /// panel shows on the screen only while the paper is on the screen.
    func show(
        cards: [WriteShareCard], destinations: [WriteShareDestination],
        icon: (WriteShareDestination) -> NSImage?, anchor: NSView
    ) {
        self.cards = cards
        self.destinations = destinations
        highlighted = 0
        isOpen = true
        list.show(
            thumbnail: cards.first?.image, label: previewLabel,
            rows: destinations.map { ($0.title(count: cards.count), icon($0) ?? Self.symbol($0.symbol), $0.isAction) })
        list.highlight(highlighted)
        guard let paper = anchor.window, paper.isVisible else { return }
        let button = paper.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let screen = paper.screen?.visibleFrame ?? paper.frame
        window.setFrame(
            WritePaper.popoverFrame(anchor: button, size: list.fittingSize, gap: M.panelGap, screen: screen),
            display: true)
        if window.parent !== paper {
            window.parent?.removeChildWindow(window)
            paper.addChildWindow(window, ordered: .above)
        }
        window.orderFront(nil)
    }

    /// Closes the panel with no pick.
    public func dismiss() {
        isOpen = false
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
    }

    /// Sends the cards to `destination`, as a click on its row does.
    public func pick(_ destination: WriteShareDestination) {
        guard isOpen, destinations.contains(destination) else { return }
        let cards = cards
        dismiss()
        onPick?(destination, cards)
    }

    private func pick(at index: Int) {
        guard destinations.indices.contains(index) else { return }
        pick(destinations[index])
    }

    private func highlight(_ index: Int) {
        guard destinations.indices.contains(index) else { return }
        highlighted = index
        list.highlight(index)
    }

    /// A key on the paper while the panel is open. It gives true when the
    /// panel used the key.
    func handle(_ key: WriteOverlayKey) -> Bool {
        guard isOpen, !destinations.isEmpty else { return false }
        switch key {
        case .up: highlight((highlighted + destinations.count - 1) % destinations.count)
        case .down: highlight((highlighted + 1) % destinations.count)
        case .enter: pick(at: highlighted)
        case .escape: dismiss()
        }
        return true
    }

    private static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: M.symbolSize, weight: .regular))
    }

    /// Draws an app icon into a small bitmap, so the row shows one sharp
    /// size of it.
    static func smallIcon(_ icon: NSImage) -> NSImage {
        let side = M.iconSize
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            icon.draw(in: rect)
            return true
        }
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(side * M.scale), pixelsHigh: Int(side * M.scale), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0)
        else { return image }
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        let small = NSImage(size: image.size)
        small.addRepresentation(rep)
        return small
    }
}

/// The panel of the share panel. It never takes the focus from the paper.
private final class WriteSharePanelWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The content of the share panel: the preview row, the destination rows,
/// and a divider above the actions.
@MainActor
final class WriteShareList: NSView {
    typealias M = Metrics.WriteShare

    private(set) var rows: [WriteShareRow] = []
    private var parts: [NSView] = []
    var onPick: ((Int) -> Void)?
    var onHover: ((Int) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = M.panelCornerRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel("Share")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor(Tokens.panelBackground).cgColor
        layer?.borderColor = NSColor(Tokens.panelStroke).cgColor
    }

    override var fittingSize: NSSize {
        NSSize(width: M.panelWidth, height: (parts.map(\.frame.maxY).max() ?? 0) + M.panelPadding)
    }

    func show(thumbnail: NSImage?, label: String, rows items: [(title: String, icon: NSImage?, isAction: Bool)]) {
        for part in parts { part.removeFromSuperview() }
        parts = []
        let width = M.panelWidth - 2 * M.panelPadding
        var y = M.panelPadding

        let preview = NSImageView(image: thumbnail ?? NSImage())
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.wantsLayer = true
        preview.layer?.cornerRadius = M.thumbnailCornerRadius
        preview.layer?.masksToBounds = true
        preview.layer?.borderWidth = 1
        preview.layer?.borderColor = NSColor(Tokens.panelStroke).cgColor
        preview.setAccessibilityElement(false)
        preview.frame = CGRect(
            x: M.panelPadding + M.previewPadding, y: y + M.previewPadding, width: M.thumbnailSize.width,
            height: M.thumbnailSize.height)
        let caption = NSTextField(labelWithString: label)
        caption.font = Typography.writeNotice
        caption.textColor = NSColor(Tokens.labelSecondary)
        caption.lineBreakMode = .byTruncatingTail
        let captionX = preview.frame.maxX + M.iconGap
        let captionHeight = caption.intrinsicContentSize.height
        caption.frame = CGRect(
            x: captionX, y: preview.frame.midY - captionHeight / 2, width: M.panelWidth - captionX - M.panelPadding,
            height: captionHeight)
        parts += [preview, caption]
        y = preview.frame.maxY + M.previewPadding

        rows = items.enumerated().map { index, item in
            if index == 0 || (item.isAction && !items[index - 1].isAction) {
                let divider = WriteShareDivider(
                    frame: CGRect(x: M.panelPadding + M.dividerInset, y: y + M.panelPadding / 2, width: width - 2 * M.dividerInset, height: 1))
                parts.append(divider)
                y += M.panelPadding + 1
            }
            let row = WriteShareRow(title: item.title, icon: item.icon)
            row.frame = CGRect(x: M.panelPadding, y: y, width: width, height: M.rowHeight)
            row.action = { [weak self] in self?.onPick?(index) }
            row.onHover = { [weak self] in self?.onHover?(index) }
            y = row.frame.maxY
            parts.append(row)
            return row
        }
        for part in parts { addSubview(part) }
        setFrameSize(fittingSize)
    }

    func highlight(_ index: Int) {
        for (offset, row) in rows.enumerated() { row.isHighlighted = offset == index }
    }
}

/// A thin line between the parts of the share panel.
private final class WriteShareDivider: NSView {
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor(Tokens.panelStroke).cgColor
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// One destination of the share panel: an icon and a name. It acts when
/// the button goes up, and on `AXPress`.
@MainActor
public final class WriteShareRow: NSView {
    typealias M = Metrics.WriteShare

    var action: (() -> Void)?
    var onHover: (() -> Void)?
    var isHighlighted = false {
        didSet { needsDisplay = true }
    }

    init(title: String, icon: NSImage?) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = M.rowCornerRadius
        let image = NSImageView(image: icon ?? NSImage())
        image.imageScaling = .scaleProportionallyDown
        image.contentTintColor = NSColor(Tokens.labelSecondary)
        image.setAccessibilityElement(false)
        image.frame = CGRect(x: M.rowPadding, y: (M.rowHeight - M.iconSize) / 2, width: M.iconSize, height: M.iconSize)
        addSubview(image)
        let label = NSTextField(labelWithString: title)
        label.font = Typography.writeCompletion
        label.textColor = NSColor(Tokens.keyText)
        label.lineBreakMode = .byTruncatingTail
        label.setAccessibilityElement(false)
        let height = label.intrinsicContentSize.height
        label.frame = CGRect(
            x: image.frame.maxX + M.iconGap, y: (M.rowHeight - height) / 2,
            width: M.panelWidth - image.frame.maxX - M.iconGap - 3 * M.rowPadding, height: height)
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override public var isFlipped: Bool { true }
    override public var wantsUpdateLayer: Bool { true }

    override public func updateLayer() {
        layer?.backgroundColor = isHighlighted ? NSColor(Tokens.selection).cgColor : NSColor.clear.cgColor
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override public func mouseEntered(with event: NSEvent) { onHover?() }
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
