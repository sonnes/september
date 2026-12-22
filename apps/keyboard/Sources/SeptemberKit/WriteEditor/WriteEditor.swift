import AppKit

/// The Markdown editor of the Write paper: a native text view on TextKit 1,
/// in the manner of iA Writer.
///
/// The text of the view is the plain Markdown of the document, so a file
/// opens and saves byte for byte. `WriteStyler` styles each paragraph as the
/// user types, and `WriteLayoutManager` draws the code boxes, the quote
/// bars, the rules, and the checkboxes. Focus mode and the matches of Find
/// are temporary attributes of the layout manager, so they never change the
/// text or the undo history.
///
/// A load of a document is not an edit. The input bar reads the line at the
/// caret through `caret`, or the Find query while the Find field has the
/// focus.
@MainActor
public final class WriteEditor: NSObject, WriteEditing, TextInserting {
    typealias M = Metrics.WriteEditor

    /// The view that the paper shows: the text, the Find bar, and the list
    /// of a `[[` link.
    public let view: NSView
    public let textView: WriteTextView
    public let scrollView = NSScrollView()
    private let storage = NSTextStorage()
    private let layoutManager = WriteLayoutManager()
    private let container = NSTextContainer(size: NSSize(width: M.textWidth, height: CGFloat.greatestFiniteMagnitude))
    private let findBar = WriteFindBar()
    private let completionList = WriteCompletionList()
    /// The list of a `[[` link floats in a panel of its own above the
    /// paper, so a short paper does not clip it.
    private let completionPanel = WriteCompletionPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private var findSelection: NSObjectProtocol?
    private let undo = UndoManager()

    /// The user changed the text.
    public var onTextChange: (() -> Void)?
    /// The line at the caret changed, or the Find query.
    public var onCaretChange: ((EditorCaret) -> Void)?
    /// The user opened a link.
    public var onOpenLink: ((WriteLink) -> Void)?
    /// The height of the text changed.
    public var onLayoutChange: (() -> Void)?
    /// Find opened, with true, or closed, with false.
    public var onFindOpenChange: ((Bool) -> Void)?
    /// Up, Down, Return, or Esc on the text, for a panel of the paper such
    /// as the share panel. It gives true when the panel used the key.
    public var onOverlayKey: ((WriteOverlayKey) -> Bool)?
    /// The user clicked the text.
    public var onTextClick: (() -> Void)?
    /// The user asked to hear a spoken paragraph: a press on its voice mark,
    /// or Option-Return in it. The value is the Markdown of the paragraph.
    public var onPreviewBeat: ((String) -> Void)?
    /// The titles of the documents, for a `[[` link.
    public var documentTitles: () -> [String] = { [] }
    /// The clipboard of Paste and of Command-K.
    public var pasteboard: NSPasteboard = .general

    /// The height of the text with the margins of the paper.
    public private(set) var contentHeight: CGFloat = 2 * M.paperMargin
    /// The height of the full page. The editor lays out no more of the text
    /// than this to find its height. The paper sets it.
    public var maxPageHeight: CGFloat = .greatestFiniteMagnitude {
        didSet { measure() }
    }
    /// Command-D: the text outside the sentence at the caret is dim.
    public var isFocusModeEnabled = false {
        didSet { updateFocus() }
    }

    /// True while the paper shows the empty heading of a new document that
    /// the user has not changed.
    private var isNewDocument = false
    private var loading = false
    private var lastCaret: EditorCaret?
    /// True when the last edit left the note with voice marks.
    private var showedVoiceMarks = false
    /// The lines below an edit that the styler styled again for a fence.
    private var restyled: NSRange?

    public override init() {
        let editorView = WriteEditorView()
        view = editorView
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        layoutManager.allowsNonContiguousLayout = true
        container.widthTracksTextView = false
        container.lineFragmentPadding = 0
        textView = WriteTextView(frame: .zero, textContainer: container)
        super.init()

        textView.editor = self
        textView.delegate = self
        storage.delegate = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.insertionPointColor = .clear
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.typingAttributes = [.font: Typography.writeBody, .foregroundColor: NSColor(Tokens.keyText)]
        textView.setAccessibilityLabel("Document")

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = textView
        editorView.addSubview(scrollView)

        findBar.isHidden = true
        findBar.onQueryChange = { [weak self] _ in self?.findQueryChanged() }
        findBar.onNext = { [weak self] in self?.findNext() }
        findBar.onPrevious = { [weak self] in self?.findPrevious() }
        findBar.onClose = { [weak self] in self?.closeFind() }
        findBar.onFocus = { [weak self] in self?.findTookFocus() }
        findBar.onEndEditing = { [weak self] in self?.stopWatchingFindSelection() }
        editorView.addSubview(findBar)

        completionList.onPick = { [weak self] index in _ = self?.pressCompletion(index) }
        completionPanel.isReleasedWhenClosed = false
        completionPanel.isOpaque = false
        completionPanel.backgroundColor = .clear
        completionPanel.hasShadow = true
        completionPanel.becomesKeyOnlyIfNeeded = true
        completionPanel.contentView = completionList

        editorView.onLayout = { [weak self] in self?.layout() }
    }

    // MARK: - WriteEditing

    /// The Markdown of the document. A new document is empty until the user
    /// types, although the paper shows its empty heading.
    public var text: String { isNewDocument ? "" : storage.string }

    /// Shows the Markdown of a document with a new undo history. An empty
    /// text is a new document: the paper shows an empty heading with the
    /// caret after its `# `.
    public func show(_ text: String) {
        loading = true
        closeFind()
        hideCompletion()
        isNewDocument = text.isEmpty
        let shown = text.isEmpty ? "# " : text
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: shown)
        restyled = nil
        undo.removeAllActions()
        let length = (shown as NSString).length
        textView.setSelectedRange(NSRange(location: length, length: 0))
        textView.scrollRangeToVisible(textView.selectedRange())
        loading = false
        measure()
        updateFocus()
        reportCaret()
    }

    /// Selects the text of the first heading, so that typing renames the
    /// document. With no heading, the caret goes to the start.
    public func selectTitle() {
        let ns = storage.string as NSString
        var selection = NSRange(location: 0, length: 0)
        var location = 0
        var inFence = false
        while location < ns.length {
            let line = WriteRules.lineRange(in: ns, at: location)
            let parsed = WriteLine.parse(ns.substring(with: line) as NSString, inFence: inFence)
            if case .heading = parsed.kind {
                selection = NSRange(location: line.location + parsed.prefixLength, length: line.length - parsed.prefixLength)
                break
            }
            inFence = WriteLine.fenceState(after: parsed, inFence: inFence)
            location = (ns.paragraphRange(for: line)).upperBound
        }
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(selection)
    }

    // MARK: - The caret of the input bar

    /// The line at the caret without its marker, or the Find query while the
    /// Find field has the focus.
    public var caret: EditorCaret {
        if isFindOpen, findFocused { return findCaret }
        let selection = textView.selectedRange()
        let ns = storage.string as NSString
        let line = WriteRules.lineRange(in: ns, at: selection.location)
        let info = line.location < storage.length ? storage.attribute(.writeLine, at: line.location, effectiveRange: nil) as? WriteLineInfo : nil
        return WriteRules.caret(in: storage.string, selection: selection, inFence: info?.inFence ?? false)
    }

    private func reportCaret() {
        guard !loading else { return }
        let current = caret
        guard current != lastCaret else { return }
        lastCaret = current
        onCaretChange?(current)
    }

    // MARK: - TextInserting

    /// Replaces `typed`, right before the caret, with `text` in one edit:
    /// the word completions of the keyboard. In Find, it changes the query.
    public func replace(_ typed: String, beforeCaretWith text: String) -> Bool {
        if isFindOpen, findFocused { return replaceInFind(typed, with: text) }
        let selection = textView.selectedRange()
        let count = (typed as NSString).length
        guard selection.length == 0, selection.location >= count else { return false }
        let range = NSRange(location: selection.location - count, length: count)
        guard (storage.string as NSString).substring(with: range) == typed else { return false }
        textView.apply(WriteEdit(
            range: range, replacement: text, selection: NSRange(location: range.location + (text as NSString).length, length: 0)))
        return true
    }

    // MARK: - Layout

    private func layout() {
        let bounds = view.bounds
        scrollView.frame = bounds
        let column = max(0, min(M.textWidth, bounds.width - 2 * M.sideMargin))
        let left = (bounds.width - column) / 2
        let width = column + M.gutterWidth
        if container.size.width != width {
            container.size = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        }
        textView.textContainerInset = NSSize(width: max(0, left - M.gutterWidth), height: M.paperMargin)
        textView.frame.size.width = scrollView.contentSize.width
        placeFind()
        placeCompletion()
        measure()
    }

    /// Finds the height of the text. It lays out no more of the text than
    /// the height of the full page.
    private func measure() {
        let limit = maxPageHeight
        layoutManager.ensureLayout(forBoundingRect: CGRect(x: 0, y: 0, width: container.size.width, height: limit), in: container)
        var used = layoutManager.usedRect(for: container).height
        if !layoutManager.extraLineFragmentRect.isEmpty {
            used = max(used, layoutManager.extraLineFragmentRect.maxY)
        }
        var height = used + 2 * M.paperMargin
        if layoutManager.firstUnlaidCharacterIndex() < storage.length { height = max(height, limit) }
        guard height != contentHeight else { return }
        contentHeight = height
        onLayoutChange?()
    }

    // MARK: - Editing

    /// A Command shortcut of the text. It gives true when it used the key.
    func handleShortcut(key: String, flags: NSEvent.ModifierFlags) -> Bool {
        let shift = flags.contains(.shift)
        if flags.contains(.option) {
            guard let level = Int(key), (1...6).contains(level),
                let edit = WriteRules.heading(level: level, in: storage.string, selection: textView.selectedRange())
            else { return false }
            textView.apply(edit)
            return true
        }
        let selection = textView.selectedRange()
        switch key {
        case "\r":
            guard let link = link(at: selection.location) else { return false }
            onOpenLink?(link)
        case "z":
            if shift { textView.undoManager?.redo() } else { textView.undoManager?.undo() }
        case "x":
            if shift { wrap("~~") } else { textView.cut(nil) }
        case "c": textView.copy(nil)
        case "v": textView.paste(from: pasteboard)
        case "a": textView.selectAll(nil)
        case "b": wrap("**")
        case "i": wrap("*")
        case "e": wrap("`")
        case "k":
            let url = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
            textView.apply(WriteRules.link(in: storage.string, selection: selection, url: url.flatMap { Self.isWebAddress($0) ? $0 : nil }))
        case "d": isFocusModeEnabled.toggle()
        case "f": showFind()
        default: return false
        }
        return true
    }

    private func wrap(_ marker: String) {
        guard let edit = WriteRules.wrap(in: storage.string, selection: textView.selectedRange(), marker: marker) else { return }
        textView.apply(edit)
    }

    /// The link at `location`: a `[[` link, a Markdown link, or an address.
    func link(at location: Int) -> WriteLink? {
        let ns = storage.string as NSString
        let line = WriteRules.lineRange(in: ns, at: location)
        return WriteInline.link(in: ns.substring(with: line) as NSString, at: location - line.location)
    }

    /// True for a web address, which a paste or Command-K makes a link.
    static func isWebAddress(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text),
            ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil
        else { return false }
        return true
    }

    /// Gives a key to a panel of the paper first. It gives true when the
    /// panel used the key.
    func overlayKey(_ key: WriteOverlayKey) -> Bool {
        onOverlayKey?(key) ?? false
    }

    /// Esc: it closes a panel of the paper, hides the list of a `[[` link,
    /// or closes Find.
    func cancel() -> Bool {
        if overlayKey(.escape) { return true }
        if !completions.isEmpty {
            dismissedToken = token?.range.location
            hideCompletion()
            return true
        }
        if isFindOpen {
            closeFind()
            return true
        }
        return false
    }

    func textViewTookFocus() {
        findFocused = false
        reportCaret()
    }

    // MARK: - Focus mode

    private func updateFocus() {
        let whole = NSRange(location: 0, length: storage.length)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: whole)
        guard isFocusModeEnabled, storage.length > 0 else { return }
        let active = focusRange()
        let dim = NSColor(Tokens.writeFocusDim)
        if active.location > 0 {
            layoutManager.addTemporaryAttribute(.foregroundColor, value: dim, forCharacterRange: NSRange(location: 0, length: active.location))
        }
        if active.upperBound < storage.length {
            layoutManager.addTemporaryAttribute(
                .foregroundColor, value: dim,
                forCharacterRange: NSRange(location: active.upperBound, length: storage.length - active.upperBound))
        }
    }

    /// The sentence at the caret. In a list, code, a table, or a heading,
    /// the whole line.
    private func focusRange() -> NSRange {
        let ns = storage.string as NSString
        let location = textView.selectedRange().location
        let line = WriteRules.lineRange(in: ns, at: location)
        guard line.location < storage.length,
            let info = storage.attribute(.writeLine, at: line.location, effectiveRange: nil) as? WriteLineInfo
        else { return line }
        switch info.line.kind {
        case .body, .quote: break
        default: return line
        }
        var sentence = line
        ns.enumerateSubstrings(in: line, options: .bySentences) { _, _, enclosing, stop in
            if location >= enclosing.location, location <= enclosing.upperBound {
                sentence = enclosing
                stop.pointee = true
            }
        }
        return sentence
    }

    // MARK: - Find

    public private(set) var isFindOpen = false
    private var findFocused = false
    private var findMatches: [NSRange] = []
    private var findIndex: Int?

    public var findQuery: String { findBar.field.stringValue }
    /// The count of the bar: `2 of 3`, or `No matches`.
    public var findCount: String { WriteFind.count(current: findIndex, total: findMatches.count) }
    /// Previous, Next, and Close.
    public var findButtons: [NSButton] { findBar.buttons }

    /// Command-F: opens Find with the selection of one line as the query,
    /// and gives the focus to its field.
    public func showFind() {
        let selection = textView.selectedRange()
        let selected = (storage.string as NSString).substring(with: selection)
        if !selected.isEmpty, !selected.contains("\n") { findBar.field.stringValue = selected }
        let opened = !isFindOpen
        isFindOpen = true
        findBar.isHidden = false
        if opened { onFindOpenChange?(true) }
        placeFind()
        findFocused = true
        if let window = view.window { window.makeFirstResponder(findBar.field) }
        findBar.field.currentEditor()?.selectAll(nil)
        runFind(from: selection.location)
        reportCaret()
    }

    public func setFindQuery(_ query: String) {
        findBar.field.stringValue = query
        findQueryChanged()
    }

    public func findNext() { step(by: 1) }
    public func findPrevious() { step(by: -1) }

    /// Esc or Close: Find closes, its matches go, the current match is
    /// selected, and the text takes the focus back.
    public func closeFind() {
        guard isFindOpen else { return }
        isFindOpen = false
        findFocused = false
        stopWatchingFindSelection()
        findBar.isHidden = true
        onFindOpenChange?(false)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
        if let findIndex, findMatches.indices.contains(findIndex) { textView.setSelectedRange(findMatches[findIndex]) }
        findMatches = []
        findIndex = nil
        textView.window?.makeFirstResponder(textView)
        reportCaret()
    }

    private var findCaret: EditorCaret {
        let query = findQuery
        if let editor = findBar.field.currentEditor() {
            let selection = editor.selectedRange
            return EditorCaret(text: query, caret: selection.location, length: selection.length)
        }
        return EditorCaret(text: query, caret: (query as NSString).length, length: 0)
    }

    private func findQueryChanged() {
        runFind(from: textView.selectedRange().location)
        reportCaret()
    }

    private func runFind(from location: Int) {
        findMatches = WriteFind.matches(of: findQuery, in: storage.string as NSString)
        findIndex = findMatches.isEmpty ? nil : (findMatches.firstIndex { $0.location >= location } ?? 0)
        showMatches()
    }

    private func step(by offset: Int) {
        guard let current = findIndex, !findMatches.isEmpty else { return }
        findIndex = (current + offset + findMatches.count) % findMatches.count
        showMatches()
    }

    private func showMatches() {
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
        for (index, match) in findMatches.enumerated() {
            let color = index == findIndex ? Tokens.writeFindCurrent : Tokens.writeFindMatch
            layoutManager.addTemporaryAttribute(.backgroundColor, value: NSColor(color), forCharacterRange: match)
        }
        findBar.count.stringValue = findCount
        findBar.count.setAccessibilityLabel(findCount)
        if let findIndex { textView.scrollRangeToVisible(findMatches[findIndex]) }
    }

    private func replaceInFind(_ typed: String, with text: String) -> Bool {
        if let editor = findBar.field.currentEditor() as? NSTextView {
            let selection = editor.selectedRange()
            let count = (typed as NSString).length
            guard selection.length == 0, selection.location >= count else { return false }
            let range = NSRange(location: selection.location - count, length: count)
            guard (editor.string as NSString).substring(with: range) == typed else { return false }
            editor.insertText(text, replacementRange: range)
            findQueryChanged()
            return true
        }
        guard findQuery.hasSuffix(typed) else { return false }
        setFindQuery(String(findQuery.dropLast(typed.count)) + text)
        return true
    }

    private func placeFind() {
        guard !findBar.isHidden else { return }
        let size = findBar.fittingSize
        findBar.frame = CGRect(
            x: view.bounds.width - M.findInset - size.width, y: M.findInset, width: size.width, height: M.findHeight)
    }

    // MARK: - Beats

    /// Speaks the spoken paragraph at `location`. It gives false when the
    /// line is no spoken paragraph.
    func previewBeat(at location: Int) -> Bool {
        guard let paragraph = layoutManager.spokenParagraph(at: location) else { return false }
        previewBeat(paragraph)
        return true
    }

    func previewBeat(_ paragraph: NSRange) {
        onPreviewBeat?((storage.string as NSString).substring(with: paragraph))
    }

    // MARK: - [[ links and [ audio tags

    /// The titles of a `[[` link, or the tags of a `[`, that the list shows.
    public private(set) var completions: [String] = []
    /// The selected title of the list.
    public private(set) var selectedCompletion: Int?
    /// What the list completes, or nil while it is hidden.
    public private(set) var completionMode: WriteCompletionMode?
    private var token: WriteCompletion.Token?
    /// The `[[` where the user pressed Esc. The list stays hidden until the
    /// caret leaves it.
    private var dismissedToken: Int?

    /// Completes the link with the title at `index`, as a click or `AXPress`
    /// on a row does.
    public func pressCompletion(_ index: Int) -> Bool {
        guard completions.indices.contains(index) else { return false }
        selectedCompletion = index
        return commitCompletion()
    }

    func commitCompletion() -> Bool {
        guard let token, let index = selectedCompletion, completions.indices.contains(index) else { return false }
        let title = completions[index]
        let mode = completionMode
        hideCompletion()
        let text = storage.string as NSString
        textView.apply(
            mode == .audioTag
                ? WriteCompletion.completeAudioTag(token, tag: title, in: text)
                : WriteCompletion.complete(token, title: title, in: text))
        return true
    }

    func moveCompletion(by offset: Int) -> Bool {
        guard !completions.isEmpty else { return false }
        selectedCompletion = ((selectedCompletion ?? 0) + offset + completions.count) % completions.count
        showCompletionRows()
        return true
    }

    private func updateCompletion() {
        let selection = textView.selectedRange()
        let text = storage.string as NSString
        let wiki = selection.length == 0 ? WriteCompletion.token(in: text, caret: selection.location) : nil
        let tag = selection.length == 0 && wiki == nil ? WriteCompletion.audioTagToken(in: text, caret: selection.location) : nil
        guard let found = wiki ?? tag else {
            dismissedToken = nil
            hideCompletion()
            return
        }
        guard dismissedToken != found.range.location else {
            hideCompletion()
            return
        }
        let mode: WriteCompletionMode = wiki != nil ? .wiki : .audioTag
        let items =
            mode == .wiki
            ? WriteCompletion.matches(documentTitles(), query: found.query)
            : AudioTagCatalog.matches(prefix: found.query).map(\.tag)
        token = found
        guard !items.isEmpty else {
            hideCompletion()
            return
        }
        if items != completions || mode != completionMode { selectedCompletion = 0 }
        completions = items
        completionMode = mode
        showCompletionRows()
        isCompletionShown = true
        placeCompletion()
    }

    /// The rows of the list: a title, or a tag with the hint of its preset.
    private func showCompletionRows() {
        let rows: [WriteCompletionList.Item] = completions.map { item in
            guard completionMode == .audioTag else { return WriteCompletionList.Item(title: item, hint: nil) }
            return WriteCompletionList.Item(
                title: "[\(item)]", hint: AudioTagCatalog.presets.first { $0.tag == item }?.hint)
        }
        completionList.show(rows, selected: selectedCompletion ?? 0, mode: completionMode ?? .wiki)
    }

    private func hideCompletion() {
        completions = []
        selectedCompletion = nil
        completionMode = nil
        token = nil
        isCompletionShown = false
        completionPanel.parent?.removeChildWindow(completionPanel)
        completionPanel.orderOut(nil)
    }

    /// True while the list of a `[[` link has titles to show.
    private var isCompletionShown = false

    /// Hides the list of a `[[` link, as the paper closes or shrinks.
    public func dismissCompletion() {
        hideCompletion()
    }

    /// Puts the list below the `[[` on the screen, or above it when the
    /// screen ends. It shows only while the paper is on the screen.
    private func placeCompletion() {
        guard isCompletionShown, let token, let window = view.window, window.isVisible else { return }
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: token.range.location, length: 1), actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y)
        let anchor = window.convertToScreen(textView.convert(rect, to: nil))
        let screen = window.screen?.visibleFrame ?? window.frame
        let size = CGSize(width: M.completionWidth, height: WriteCompletionList.height(for: completions.count))
        completionPanel.setFrame(
            WritePaper.completionFrame(anchor: anchor, size: size, gap: M.completionGap, screen: screen), display: true)
        if completionPanel.parent !== window {
            completionPanel.parent?.removeChildWindow(completionPanel)
            window.addChildWindow(completionPanel, ordered: .above)
        }
        completionPanel.orderFront(nil)
    }

    // MARK: - Typewriter scroll

    /// Scrolls `range` into view as a typewriter feeds paper. On a full
    /// page, the line of the caret stays a margin above the bottom, and a
    /// line above the view comes to a margin below the top. A text that fits
    /// does not move. It gives false when it cannot place the range.
    func scrollToShow(_ range: NSRange) -> Bool {
        let location = range.length > 0 && range.location != textView.selectedRange().location ? range.location : range.upperBound
        guard let line = textView.lineFrame(at: location) else { return false }
        let clip = scrollView.contentView
        let visible = scrollView.contentSize.height
        let content = max(textView.frame.height, line.maxY + M.paperMargin)
        // The text view may not have grown to the new text yet, and the clip
        // view scrolls no further than its document.
        if textView.frame.height < content { textView.setFrameSize(NSSize(width: textView.frame.width, height: content)) }
        guard visible > 0, content > visible else {
            if clip.bounds.origin.y != 0 { scroll(to: 0) }
            return true
        }
        let origin = WritePaper.scrollOrigin(
            caretMaxY: line.maxY, current: clip.bounds.origin.y, visibleHeight: visible, contentHeight: content,
            margin: M.paperMargin, caretHeight: line.height)
        if origin != clip.bounds.origin.y { scroll(to: origin) }
        return true
    }

    private func scroll(to y: CGFloat) {
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    // MARK: - The selection of the Find field

    private func findTookFocus() {
        findFocused = true
        stopWatchingFindSelection()
        // The arrow keys move the caret of the field with no change of its
        // text, so the input bar follows the selection of its field editor.
        if let editor = findBar.field.currentEditor() {
            findSelection = NotificationCenter.default.addObserver(
                forName: NSTextView.didChangeSelectionNotification, object: editor, queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reportCaret() }
            }
        }
        reportCaret()
    }

    private func stopWatchingFindSelection() {
        if let findSelection { NotificationCenter.default.removeObserver(findSelection) }
        findSelection = nil
    }

    /// The field of Find.
    public var findField: NSTextField { findBar.field }
}

// MARK: - Delegates

// The text storage of the paper lives on the main thread, as its text view
// does. The delegate protocol has no actor, so the conformance checks the
// main actor when AppKit calls it.
extension WriteEditor: @preconcurrency NSTextStorageDelegate {
    public func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        let styled = WriteStyler.restyle(textStorage, around: editedRange)
        let length = textStorage.length
        let location = min(editedRange.location, length)
        let paragraphs = (textStorage.string as NSString).paragraphRange(
            for: NSRange(location: location, length: min(editedRange.length, length - location)))
        if styled.upperBound > paragraphs.upperBound {
            restyled = NSRange(location: paragraphs.upperBound, length: styled.upperBound - paragraphs.upperBound)
        }
    }
}

extension WriteEditor: NSTextViewDelegate {
    public func undoManager(for view: NSTextView) -> UndoManager? { undo }

    public func textDidChange(_ notification: Notification) {
        guard !loading else { return }
        if let restyled {
            self.restyled = nil
            let range = NSIntersectionRange(restyled, NSRange(location: 0, length: storage.length))
            layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            layoutManager.invalidateDisplay(forCharacterRange: range)
        }
        isNewDocument = false
        let marks = layoutManager.showsVoiceMarks
        if marks != showedVoiceMarks {
            showedVoiceMarks = marks
            layoutManager.invalidateDisplay(forCharacterRange: NSRange(location: 0, length: storage.length))
        }
        measure()
        if isFindOpen { runFind(from: textView.selectedRange().location) }
        onTextChange?()
        updateCompletion()
        updateFocus()
        textView.scrollRangeToVisible(textView.selectedRange())
        textView.caretOverlay.update()
        reportCaret()
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        guard !loading else { return }
        updateCompletion()
        updateFocus()
        if !isFindOpen { textView.scrollRangeToVisible(textView.selectedRange()) }
        textView.caretOverlay.update()
        reportCaret()
    }
}

/// What the list of the paper completes.
public enum WriteCompletionMode: Equatable, Sendable {
    /// The title of a document after `[[`.
    case wiki
    /// An audio tag after `[`.
    case audioTag
}

/// A key on the text that a panel of the paper can take.
public enum WriteOverlayKey: Sendable {
    case up
    case down
    case enter
    case escape
}

/// The view of the editor. Its y axis goes down, as the text does.
private final class WriteEditorView: NSView {
    var onLayout: (() -> Void)?

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        onLayout?()
    }
}

/// The panel of the list of a `[[` link. It never takes the focus, so the
/// text keeps the caret.
private final class WriteCompletionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
