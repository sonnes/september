import AppKit

/// The list of documents for a `[[` link, or of audio tags for a `[`,
/// near the bracket in the text. It
/// never takes the focus: the text keeps it, so the user goes on typing.
/// Up and Down move the selection, Return or Tab completes the link, and a
/// click or `AXPress` on a row completes it with that title.
@MainActor
final class WriteCompletionList: NSView {
    typealias M = Metrics.WriteEditor

    private let stack = NSStackView()
    private(set) var rows: [WriteCompletionRow] = []
    var onPick: ((Int) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = M.completionCornerRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(
            top: M.completionPadding, left: M.completionPadding, bottom: M.completionPadding, right: M.completionPadding)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel("Documents")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor(Tokens.panelBackground).cgColor
        layer?.borderColor = NSColor(Tokens.panelStroke).cgColor
    }

    /// The height of a list of `count` titles.
    static func height(for count: Int) -> CGFloat {
        CGFloat(count) * M.completionRowHeight + 2 * M.completionPadding
    }

    /// A row: a title, and the hint at its right, such as `Kind tone`.
    struct Item: Equatable {
        let title: String
        let hint: String?
    }

    func show(_ items: [Item], selected: Int, mode: WriteCompletionMode) {
        setAccessibilityLabel(mode == .audioTag ? "Audio tags" : "Documents")
        for row in rows { row.removeFromSuperview() }
        rows = items.enumerated().map { index, item in
            let row = WriteCompletionRow(title: item.title, hint: item.hint) { [weak self] in self?.onPick?(index) }
            row.isSelected = index == selected
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalToConstant: M.completionWidth - 2 * M.completionPadding).isActive = true
            return row
        }
    }
}

/// One title of the list. It acts on a click and on `AXPress`.
@MainActor
final class WriteCompletionRow: NSView {
    typealias M = Metrics.WriteEditor

    private let label: NSTextField
    private let hint: NSTextField?
    private let action: () -> Void
    var isSelected = false {
        didSet { needsDisplay = true }
    }

    init(title: String, hint: String? = nil, action: @escaping () -> Void) {
        label = NSTextField(labelWithString: title)
        self.hint = hint.map(NSTextField.init(labelWithString:))
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = M.completionPadding
        label.font = Typography.writeCompletion
        label.textColor = NSColor(Tokens.keyText)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: M.completionRowHeight),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: M.completionPadding * 2),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -M.completionPadding * 2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        if let hint = self.hint {
            hint.font = Typography.writeCompletionHint
            hint.textColor = NSColor(Tokens.labelSecondary)
            hint.translatesAutoresizingMaskIntoConstraints = false
            addSubview(hint)
            NSLayoutConstraint.activate([
                hint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -M.completionPadding * 2),
                hint.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        setAccessibilityHelp(hint)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = isSelected ? NSColor(Tokens.selection).cgColor : NSColor.clear.cgColor
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        action()
    }

    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
}
