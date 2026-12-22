import AppKit

/// The text view of the Write paper. Its text is the plain Markdown of the
/// document. `WriteEditor` owns it, styles its text, and keeps its state.
///
/// Keyboard has no Edit menu, so the view answers the Command shortcuts
/// itself. It draws no system caret: `WriteCaretOverlay` draws a wider caret
/// that glides and blinks.
public final class WriteTextView: NSTextView {
    weak var editor: WriteEditor?
    /// True when the last input was a key, so that the caret glides. A
    /// click makes the caret jump.
    private(set) var lastInputWasKey = false
    lazy var caretOverlay = WriteCaretOverlay(textView: self)

    // MARK: - The caret

    override public func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {}

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hideSystemIndicator()
        caretOverlay.observe(window)
        caretOverlay.update()
    }

    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        caretOverlay.update()
    }

    override public func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        caretOverlay.update()
    }

    override public func updateInsertionPointStateAndRestartTimer(_ restartFlag: Bool) {
        super.updateInsertionPointStateAndRestartTimer(restartFlag)
        hideSystemIndicator()
    }

    /// macOS 14 draws the caret in an indicator view of its own.
    private func hideSystemIndicator() {
        for case let indicator as NSTextInsertionIndicator in subviews {
            indicator.displayMode = .hidden
        }
    }

    override public func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { editor?.textViewTookFocus() }
        caretOverlay.update()
        return became
    }

    override public func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        caretOverlay.update()
        return resigned
    }

    /// The frame of the caret at the selection, in the coordinates of the
    /// view, or nil when the selection is not empty.
    public func caretFrame() -> CGRect? {
        guard selectedRange().length == 0 else { return nil }
        return caretFrame(at: selectedRange().location)
    }

    /// The frame of a caret at `location`, in the coordinates of the view.
    func caretFrame(at location: Int) -> CGRect? {
        guard let layoutManager, let textContainer, let storage = textStorage else { return nil }
        let M = Metrics.WriteEditor.self
        var line: CGRect
        var x: CGFloat
        let font: NSFont
        if location >= storage.length, !layoutManager.extraLineFragmentRect.isEmpty || storage.length == 0 {
            layoutManager.ensureLayout(for: textContainer)
            line = layoutManager.extraLineFragmentRect
            let style = typingAttributes[.paragraphStyle] as? NSParagraphStyle
            x = line.minX + (style?.firstLineHeadIndent ?? M.gutterWidth) + textContainer.lineFragmentPadding
            font = typingAttributes[.font] as? NSFont ?? Typography.writeBody
            if line.isEmpty { line = CGRect(x: 0, y: 0, width: 0, height: font.pointSize * M.lineHeight) }
        } else {
            let index = min(location, max(storage.length - 1, 0))
            let glyph = layoutManager.glyphIndexForCharacter(at: index)
            line = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            x = fragment.minX + layoutManager.location(forGlyphAt: glyph).x
            if location > index {
                // The end of the text, after its last character.
                x += layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).width
            }
            font = storage.attribute(.font, at: max(0, index), effectiveRange: nil) as? NSFont ?? Typography.writeBody
        }
        let height = min(line.height, (font.ascender - font.descender) * M.caretHeightScale)
        let origin = textContainerOrigin
        return CGRect(
            x: origin.x + x - M.caretWidth / 2, y: origin.y + line.midY - height / 2, width: M.caretWidth, height: height)
    }

    /// The line fragment at `location`, in the coordinates of the view.
    func lineFrame(at location: Int) -> CGRect? {
        guard let layoutManager, let textContainer, let storage = textStorage else { return nil }
        var line: CGRect
        if location >= storage.length {
            layoutManager.ensureLayout(for: textContainer)
            line = layoutManager.extraLineFragmentRect
            if line.isEmpty, storage.length > 0 {
                let glyph = layoutManager.glyphIndexForCharacter(at: storage.length - 1)
                line = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            }
        } else {
            let glyph = layoutManager.glyphIndexForCharacter(at: location)
            line = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        }
        guard !line.isEmpty else { return nil }
        return line.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    /// The text moves as a typewriter feeds paper: see `WriteEditor`.
    override public func scrollRangeToVisible(_ range: NSRange) {
        if editor?.scrollToShow(range) == true { return }
        super.scrollRangeToVisible(range)
    }

    // MARK: - Keys

    override public func keyDown(with event: NSEvent) {
        lastInputWasKey = true
        super.keyDown(with: event)
    }

    override public func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window == nil || window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        guard flags.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }
        lastInputWasKey = true
        if editor?.handleShortcut(key: key, flags: flags) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override public func insertNewline(_ sender: Any?) {
        if editor?.overlayKey(.enter) == true { return }
        if editor?.commitCompletion() == true { return }
        if let edit = WriteRules.newline(in: string, selection: selectedRange()) {
            apply(edit)
        } else {
            super.insertNewline(sender)
        }
    }

    /// Option-Return speaks the spoken paragraph at the caret, as a press on
    /// its voice mark does.
    override public func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
        if editor?.previewBeat(at: selectedRange().location) == true { return }
        super.insertNewlineIgnoringFieldEditor(sender)
    }

    /// Backspace after an audio tag deletes the whole tag in one edit,
    /// because a half tag is neither a word nor a direction.
    override public func deleteBackward(_ sender: Any?) {
        let selection = selectedRange()
        if selection.length == 0, let storage = textStorage, selection.location > 0,
            (storage.attribute(.writeLine, at: selection.location - 1, effectiveRange: nil) as? WriteLineInfo)?
                .line.kind.isMonospaced != true,
            let tag = AudioTags.tagBeforeCaret(in: storage.string as NSString, at: selection.location)
        {
            apply(WriteEdit(range: tag, replacement: "", selection: NSRange(location: tag.location, length: 0)))
            return
        }
        super.deleteBackward(sender)
    }

    override public func insertTab(_ sender: Any?) {
        if editor?.commitCompletion() == true { return }
        if let edit = WriteRules.indent(in: string, selection: selectedRange(), outdent: false) {
            apply(edit)
        } else {
            super.insertTab(sender)
        }
    }

    override public func insertBacktab(_ sender: Any?) {
        if let edit = WriteRules.indent(in: string, selection: selectedRange(), outdent: true) {
            apply(edit)
        } else {
            super.insertBacktab(sender)
        }
    }

    override public func cancelOperation(_ sender: Any?) {
        if editor?.cancel() == true { return }
        super.cancelOperation(sender)
    }

    override public func moveUp(_ sender: Any?) {
        if editor?.overlayKey(.up) == true { return }
        if editor?.moveCompletion(by: -1) == true { return }
        super.moveUp(sender)
    }

    override public func moveDown(_ sender: Any?) {
        if editor?.overlayKey(.down) == true { return }
        if editor?.moveCompletion(by: 1) == true { return }
        super.moveDown(sender)
    }

    override public func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        let typed = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        if typed.hasSuffix(" "), let edit = WriteRules.afterTyping(in: self.string, caret: selectedRange().location) {
            apply(edit)
        }
    }

    /// Makes `edit` as one change of the text, which Undo takes back.
    func apply(_ edit: WriteEdit, keepsSelection: Bool = false) {
        let selection = selectedRange()
        guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
        didChangeText()
        breakUndoCoalescing()
        setSelectedRange(keepsSelection ? selection : edit.selection)
    }

    // MARK: - Clicks

    override public func mouseDown(with event: NSEvent) {
        lastInputWasKey = false
        editor?.onTextClick?()
        if !event.modifierFlags.contains(.command), isInTopDragBand(event.locationInWindow) {
            window?.performDrag(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if handleClick(at: point, command: event.modifierFlags.contains(.command)) { return }
        super.mouseDown(with: event)
    }

    /// True when `locationInWindow` is in the band at the top of the paper
    /// that drags the paper. The text view covers the whole paper, so the
    /// background of the window never gets the click. The band is the top
    /// of the editor view, not of the text, so it stays at the top of the
    /// paper while the text scrolls. The Find bar is above the text view,
    /// so it gets its own clicks.
    public func isInTopDragBand(_ locationInWindow: NSPoint) -> Bool {
        guard let view = editor?.view else { return false }
        let point = view.convert(locationInWindow, from: nil)
        return view.bounds.contains(point) && point.y < Metrics.WriteEditor.dragBandHeight
    }

    /// A click on a checkbox toggles its task. A Command-click on a link
    /// opens it. It gives true when it used the click.
    public func handleClick(at point: NSPoint, command: Bool) -> Bool {
        guard let layoutManager, let textContainer else { return false }
        let origin = textContainerOrigin
        let inContainer = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layoutManager.glyphIndex(for: inContainer, in: textContainer)
        let location = layoutManager.characterIndexForGlyph(at: glyph)
        guard location < (string as NSString).length || string.isEmpty == false else { return false }
        if let beat = voiceBeatParagraph(at: point) {
            editor?.previewBeat(beat)
            return true
        }
        let slop = Metrics.WriteEditor.taskHitSlop
        if let box = taskBox(forLineAt: min(location, max(0, (string as NSString).length - 1))),
            box.insetBy(dx: -slop, dy: -slop).contains(point),
            let edit = WriteRules.toggleTask(in: string as NSString, line: location)
        {
            apply(edit, keepsSelection: true)
            return true
        }
        if command, let link = editor?.link(at: location) {
            editor?.onOpenLink?(link)
            return true
        }
        return false
    }

    /// The checkbox of the task on the line that holds `location`, in the
    /// coordinates of the view.
    public func taskBox(forLineAt location: Int) -> CGRect? {
        guard let manager = layoutManager as? WriteLayoutManager, let box = manager.taskBox(forLineAt: location) else { return nil }
        let origin = textContainerOrigin
        return box.offsetBy(dx: origin.x, dy: origin.y)
    }

    /// The voice mark in the gutter of the spoken paragraph whose first line
    /// holds `location`, in the coordinates of the view, or nil.
    public func voiceMarkRect(forLineAt location: Int) -> CGRect? {
        guard let manager = layoutManager as? WriteLayoutManager, let mark = manager.voiceMark(forLineAt: location) else { return nil }
        let origin = textContainerOrigin
        return mark.offsetBy(dx: origin.x, dy: origin.y)
    }

    /// The spoken paragraph whose voice mark is at `point`, in the
    /// coordinates of the view, or nil.
    public func voiceBeatParagraph(at point: NSPoint) -> NSRange? {
        guard let manager = layoutManager as? WriteLayoutManager, let textContainer, !string.isEmpty else { return nil }
        let origin = textContainerOrigin
        let glyph = manager.glyphIndex(for: NSPoint(x: point.x - origin.x, y: point.y - origin.y), in: textContainer)
        let location = manager.characterIndexForGlyph(at: glyph)
        guard let paragraph = manager.spokenParagraph(at: location),
            let mark = voiceMarkRect(forLineAt: paragraph.location)
        else { return nil }
        let slop = Metrics.WriteEditor.voiceMarkHitSlop
        return mark.insetBy(dx: -slop, dy: -slop).contains(point) ? paragraph : nil
    }

    /// The left end of the line of the rule on the line that holds
    /// `location`, in the coordinates of the view.
    public func ruleStart(forLineAt location: Int) -> CGFloat? {
        guard let manager = layoutManager as? WriteLayoutManager, let x = manager.ruleStart(forLineAt: location) else { return nil }
        return x + textContainerOrigin.x
    }

    // MARK: - Paste

    override public func paste(_ sender: Any?) {
        paste(from: .general)
    }

    override public func pasteAsPlainText(_ sender: Any?) {
        pasteAsPlainText(from: .general)
    }

    /// Pastes the contents of `pasteboard` as Markdown. A web address over
    /// a selection links the selection.
    public func paste(from pasteboard: NSPasteboard) {
        let selection = selectedRange()
        if selection.length > 0, let url = WritePaste.plainText(from: pasteboard)?.trimmingCharacters(in: .whitespacesAndNewlines),
            WriteEditor.isWebAddress(url)
        {
            apply(WriteRules.link(in: string, selection: selection, url: url))
            return
        }
        guard let markdown = WritePaste.markdown(from: pasteboard) else { return }
        insert(markdown)
    }

    /// Pastes the plain text of `pasteboard` with no conversion.
    public func pasteAsPlainText(from pasteboard: NSPasteboard) {
        guard let text = WritePaste.plainText(from: pasteboard) else { return }
        insert(text)
    }

    private func insert(_ text: String) {
        let selection = selectedRange()
        apply(WriteEdit(
            range: selection, replacement: text,
            selection: NSRange(location: selection.location + (text as NSString).length, length: 0)))
    }

    // MARK: - Accessibility

    /// VoiceOver reads the box of a task as a checkbox, not as brackets.
    /// The text keeps its length, so the offsets stay the same.
    override public func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        let text = super.accessibilityAttributedString(for: range)
            ?? textStorage.flatMap { NSRange(location: 0, length: $0.length).contains(range.upperBound - 1) ? $0.attributedSubstring(from: range) : nil }
        guard let spoken = text?.mutableCopy() as? NSMutableAttributedString else { return nil }
        for (mark, symbol) in [("[ ]", "☐  "), ("[x]", "☑  "), ("[X]", "☑  ")] {
            var search = NSRange(location: 0, length: spoken.length)
            while true {
                let found = (spoken.string as NSString).range(of: mark, range: search)
                guard found.location != NSNotFound else { break }
                spoken.replaceCharacters(in: found, with: symbol)
                search = NSRange(location: found.upperBound, length: spoken.length - found.upperBound)
            }
        }
        return spoken
    }
}
