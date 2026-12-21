import AppKit

/// The Find bar of the Write paper: one row at the top right of the sheet,
/// with the query, the count of matches, Previous, Next, and Close. It is in
/// the paper window, so the paper stays the key window while it is open.
@MainActor
final class WriteFindBar: NSView, NSTextFieldDelegate {
    typealias M = Metrics.WriteEditor

    let field = WriteFindField()
    let count = NSTextField(labelWithString: "")
    private(set) var buttons: [NSButton] = []

    var onQueryChange: ((String) -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onClose: (() -> Void)?
    /// The field took the focus.
    var onFocus: (() -> Void)?
    /// The field ended its editing.
    var onEndEditing: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = M.findCornerRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1

        field.placeholderString = "Find"
        field.font = Typography.writeFindField
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel("Find in Document")
        field.onFocus = { [weak self] in self?.onFocus?() }
        field.widthAnchor.constraint(equalToConstant: M.findFieldWidth).isActive = true

        count.font = Typography.writeFindMatches
        count.textColor = NSColor(Tokens.labelSecondary)
        count.alignment = .right

        buttons = [
            button("chevron.up", label: "Previous Match", action: #selector(previous)),
            button("chevron.down", label: "Next Match", action: #selector(next)),
            button("xmark", label: "Close Find", action: #selector(close)),
        ]
        let stack = NSStackView(views: [field, count] + buttons)
        stack.orientation = .horizontal
        stack.spacing = M.findSpacing
        stack.edgeInsets = NSEdgeInsets(top: 0, left: M.findPadding, bottom: 0, right: M.findPadding)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: M.findHeight),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Find")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func button(_ symbol: String, label: String, action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage()
        let button = NSButton(image: image, target: self, action: action)
        button.isBordered = false
        button.contentTintColor = NSColor(Tokens.labelSecondary)
        button.setAccessibilityLabel(label)
        button.toolTip = label
        return button
    }

    override var wantsUpdateLayer: Bool { true }

    /// AppKit calls this again when the appearance changes.
    override func updateLayer() {
        layer?.backgroundColor = NSColor(Tokens.panelBackground).cgColor
        layer?.borderColor = NSColor(Tokens.panelStroke).cgColor
    }

    @objc private func previous() { onPrevious?() }
    @objc private func next() { onNext?() }
    @objc private func close() { onClose?() }

    func controlTextDidEndEditing(_ notification: Notification) {
        onEndEditing?()
    }

    func controlTextDidChange(_ notification: Notification) {
        onQueryChange?(field.stringValue)
    }

    /// Return goes to the next match, Shift-Return to the one before, and
    /// Esc closes Find.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { onPrevious?() } else { onNext?() }
            return true
        case #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            onPrevious?()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?()
            return true
        default:
            return false
        }
    }

    /// Keyboard has no Edit menu, so the bar answers the text commands of
    /// its field, and Command-F selects the query again.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), let editor = field.currentEditor(), window?.firstResponder === editor,
            let key = event.charactersIgnoringModifiers?.lowercased()
        else { return super.performKeyEquivalent(with: event) }
        let commands: [String: Selector] = [
            "x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)), "v": #selector(NSText.paste(_:)),
            "a": #selector(NSText.selectAll(_:)), "f": #selector(NSText.selectAll(_:)),
        ]
        if key == "z" {
            if flags.contains(.shift) { editor.undoManager?.redo() } else { editor.undoManager?.undo() }
            return true
        }
        guard let command = commands[key] else { return super.performKeyEquivalent(with: event) }
        return NSApp.sendAction(command, to: editor, from: self)
    }
}

/// The query field of Find. It tells the bar when it takes the focus.
final class WriteFindField: NSTextField {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus?() }
        return became
    }
}
