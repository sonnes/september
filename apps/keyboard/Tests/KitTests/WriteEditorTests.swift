import AppKit
import SeptemberKit

@MainActor
func writeEditorTests() {
    func editor(_ text: String = "", width: CGFloat = 595) -> WriteEditor {
        let editor = WriteEditor()
        editor.view.frame = NSRect(x: 0, y: 0, width: width, height: width * 297 / 210)
        editor.show(text)
        return editor
    }

    test("the top band of the paper drags the paper, at the top of the document and scrolled down") {
        // The window is never on the screen. It gives the views their coordinates.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless],
            backing: .buffered, defer: true)
        let sheet = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView = sheet
        let editor = WriteEditor()
        editor.view.frame = sheet.bounds
        sheet.addSubview(editor.view)
        editor.show((1...80).map { "Line \($0)" }.joined(separator: "\n\n"))
        sheet.layoutSubtreeIfNeeded()
        let band = Metrics.WriteEditor.dragBandHeight
        let top = NSPoint(x: 100, y: 300 - band / 2)
        let below = NSPoint(x: 100, y: 300 - band - 10)

        editor.textView.scroll(.zero)
        expect(editor.textView.isInTopDragBand(top), "the top band at scroll 0")
        expect(!editor.textView.isInTopDragBand(below), "the text below the band at scroll 0")

        editor.textView.scroll(NSPoint(x: 0, y: 600))
        let scrolled = editor.textView.convert(top, from: nil)
        expect(scrolled.y > 600, "the text view scrolled: \(scrolled.y)")
        expect(editor.textView.isInTopDragBand(top), "the top band of the sheet when scrolled down")
        expect(!editor.textView.isInTopDragBand(below), "the text below the band when scrolled down")
    }
    func caret(_ editor: WriteEditor, at location: Int, length: Int = 0) {
        editor.textView.setSelectedRange(NSRange(location: location, length: length))
    }
    func type(_ editor: WriteEditor, _ text: String) {
        editor.textView.insertText(text, replacementRange: editor.textView.selectedRange())
    }
    func key(_ characters: String, _ flags: NSEvent.ModifierFlags = .command) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0)!
    }
    func press(_ editor: WriteEditor, _ characters: String, _ flags: NSEvent.ModifierFlags = .command) -> Bool {
        editor.textView.performKeyEquivalent(with: key(characters, flags))
    }
    func pasteboard(html: String? = nil, rtf: NSAttributedString? = nil, plain: String? = nil) -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("september-paste-\(UUID().uuidString)"))
        board.clearContents()
        if let html { board.setString(html, forType: .html) }
        if let rtf {
            let data = try? rtf.data(
                from: NSRange(location: 0, length: rtf.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            board.setData(data, forType: .rtf)
        }
        if let plain { board.setString(plain, forType: .string) }
        return board
    }
    func attribute(_ editor: WriteEditor, _ key: NSAttributedString.Key, at location: Int) -> Any? {
        editor.textView.textStorage?.attribute(key, at: location, effectiveRange: nil)
    }
    func font(_ editor: WriteEditor, at location: Int) -> NSFont? {
        attribute(editor, .font, at: location) as? NSFont
    }
    /// The left edge of the glyph at `location`, in the text container.
    func glyphX(_ editor: WriteEditor, at location: Int) -> CGFloat {
        let manager = editor.textView.layoutManager!
        let glyph = manager.glyphIndexForCharacter(at: location)
        return manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minX + manager.location(forGlyphAt: glyph).x
    }

    // MARK: Open and save

    test("a new document shows an empty heading, and has no text until the user types") {
        let editor = editor()
        var edits = 0
        editor.onTextChange = { edits += 1 }
        editor.show("")
        expectEqual(editor.textView.string, "# ")
        expectEqual(editor.textView.selectedRange(), NSRange(location: 2, length: 0))
        expectEqual(editor.text, "")
        expectEqual(edits, 0, "a load is not an edit")
        type(editor, "Garden")
        expectEqual(editor.text, "# Garden")
        expectEqual(edits, 1)
    }

    test("a document opens byte for byte, with the caret at its end and no undo") {
        let markdown = "# Title\n\n<div>raw</div>\n\n| a | b |\n|---|---|\n\n- [x] done\n\t tabs  \n"
        let editor = editor()
        var edits = 0
        editor.onTextChange = { edits += 1 }
        editor.show(markdown)
        expectEqual(editor.text, markdown)
        expectEqual(editor.textView.selectedRange().location, (markdown as NSString).length)
        expectEqual(edits, 0)
        expect(editor.textView.undoManager?.canUndo == false, "the load is not in the undo history")
        type(editor, "x")
        editor.textView.undoManager?.undo()
        expectEqual(editor.text, markdown)
    }

    test("Rename selects the text of the first heading") {
        let editor = editor("Intro\n\n## Garden Plans\nBody")
        editor.selectTitle()
        expectEqual(editor.textView.selectedRange(), NSRange(location: 10, length: 12))
        let plain = WriteEditorTestsSupport.make("No heading")
        plain.selectTitle()
        expectEqual(plain.textView.selectedRange(), NSRange(location: 0, length: 0))
    }

    // MARK: Live styling

    test("headings use larger sans-serif type, body text the serif, and code the monospaced font") {
        let editor = editor("# Big\nBody `code` here\n```\nlet x\n```\n| a | b |")
        let heading = font(editor, at: 2)!
        let body = font(editor, at: 6)!
        expect(heading.pointSize > body.pointSize, "heading \(heading.pointSize), body \(body.pointSize)")
        expect(body.fontDescriptor.symbolicTraits.contains(.monoSpace) == false)
        expect(font(editor, at: 12)!.isFixedPitch, "inline code")
        expect(font(editor, at: 27)!.isFixedPitch, "a fenced code line")
        expect(font(editor, at: 36)!.isFixedPitch, "a table line")
        expectEqual(editor.text, "# Big\nBody `code` here\n```\nlet x\n```\n| a | b |", "styling does not change the text")
    }

    test("marks of bold and italic change the font, and their delimiters stay in the text") {
        let editor = editor("a **b** *c* ~~d~~")
        expect(font(editor, at: 4)!.fontDescriptor.symbolicTraits.contains(.bold), "bold")
        expect(font(editor, at: 9)!.fontDescriptor.symbolicTraits.contains(.italic), "italic")
        expect(attribute(editor, .strikethroughStyle, at: 14) != nil, "strikethrough")
        expectEqual(editor.text, "a **b** *c* ~~d~~")
    }

    test("the prose of headings, paragraphs, lists, tasks, and quotes starts on one edge") {
        let editor = editor("# Title\nBody\n- item\n- [ ] task\n> quote\n## Sub")
        let edges = [2, 8, 15, 26, 33, 42].map { glyphX(editor, at: $0) }
        for edge in edges { expect(abs(edge - edges[1]) < 0.5, "edges \(edges)") }
        expect(glyphX(editor, at: 0) < edges[1], "the # hangs in the gutter")
        expect(glyphX(editor, at: 13) < edges[1], "the - hangs in the gutter")
    }

    test("a nested list item and its wrapped lines start further in") {
        let long = String(repeating: "word ", count: 40)
        let editor = editor("- top\n  - \(long)")
        let top = glyphX(editor, at: 2)
        let nested = glyphX(editor, at: 10)
        expect(nested > top, "nested \(nested), top \(top)")
        let style = attribute(editor, .paragraphStyle, at: 10) as! NSParagraphStyle
        expect(abs(style.headIndent - nested) < 0.5, "wrapped lines align on the prose")
    }

    test("an edit restyles only its own paragraph") {
        let editor = editor("First line\n\nSecond line")
        let storage = editor.textView.textStorage!
        let marker = NSAttributedString.Key("test.marker")
        storage.addAttribute(marker, value: true, range: NSRange(location: 13, length: 4))
        caret(editor, at: 5)
        type(editor, "x")
        expect(storage.attribute(marker, at: 14, effectiveRange: nil) != nil, "the other paragraph keeps its attributes")
    }

    test("a new fence restyles the lines below it as code, and its removal restyles them back") {
        let editor = editor("Intro\n# Heading\nBody")
        caret(editor, at: 6)
        type(editor, "```\n")
        expect(font(editor, at: 12)!.isFixedPitch, "the heading line is code now")
        expect(font(editor, at: 20)!.isFixedPitch, "the body line is code now")
        editor.textView.undoManager?.undo()
        expectEqual(editor.text, "Intro\n# Heading\nBody")
        expect(!font(editor, at: 8)!.isFixedPitch, "the heading is a heading again")
    }

    // MARK: Tasks

    test("a click on a checkbox toggles the task in one undoable edit") {
        let editor = editor("- [ ] call\n- [x] done")
        var edits = 0
        editor.onTextChange = { edits += 1 }
        let box = editor.textView.taskBox(forLineAt: 0)!
        expect(editor.textView.handleClick(at: NSPoint(x: box.midX, y: box.midY), command: false), "the click hits the box")
        expectEqual(editor.text, "- [x] call\n- [x] done")
        expectEqual(edits, 1)
        editor.textView.undoManager?.undo()
        expectEqual(editor.text, "- [ ] call\n- [x] done")
        let second = editor.textView.taskBox(forLineAt: 11)!
        _ = editor.textView.handleClick(at: NSPoint(x: second.midX, y: second.midY), command: false)
        expectEqual(editor.text, "- [ ] call\n- [ ] done")
        expect(!editor.textView.handleClick(at: NSPoint(x: box.maxX + 200, y: box.midY), command: false), "a click on the text is not a toggle")
    }

    test("a checkbox keeps a gap before its task, and a rule starts after its marks") {
        let editor = editor("- [ ] call\n\n---\nText")
        let box = editor.textView.taskBox(forLineAt: 0)!
        let prose = glyphX(editor, at: 6) + editor.textView.textContainerOrigin.x
        expect(box.maxX + Metrics.WriteEditor.taskGap <= prose + 0.5, "box \(box.maxX), prose \(prose)")
        let lastDash = glyphX(editor, at: 14) + editor.textView.textContainerOrigin.x
        let text = glyphX(editor, at: 16) + editor.textView.textContainerOrigin.x
        expect(lastDash < text, "the --- hangs in the gutter, left of the prose: \(lastDash) < \(text)")
        let rule = editor.textView.ruleStart(forLineAt: 12)!
        expect(rule > lastDash, "the rule starts after the marks")
    }

    // MARK: Focus mode

    test("Command-D dims the text outside the sentence at the caret, and does not change the text") {
        let editor = editor("One. Two here. Three.")
        var edits = 0
        editor.onTextChange = { edits += 1 }
        caret(editor, at: 7)
        expect(press(editor, "d"), "Command-D")
        expect(editor.isFocusModeEnabled)
        let manager = editor.textView.layoutManager!
        expect(manager.temporaryAttribute(.foregroundColor, atCharacterIndex: 0, effectiveRange: nil) != nil, "the sentence before is dim")
        expect(manager.temporaryAttribute(.foregroundColor, atCharacterIndex: 7, effectiveRange: nil) == nil, "the sentence at the caret is not dim")
        expect(manager.temporaryAttribute(.foregroundColor, atCharacterIndex: 17, effectiveRange: nil) != nil, "the sentence after is dim")
        expectEqual(edits, 0)
        expect(editor.textView.undoManager?.canUndo == false, "focus mode is not an edit")
        _ = press(editor, "d")
        expect(manager.temporaryAttribute(.foregroundColor, atCharacterIndex: 0, effectiveRange: nil) == nil, "off again")
    }

    test("in a list, Focus mode keeps the whole line at the caret") {
        let editor = editor("Intro.\n- One. Two.\n- Three.")
        caret(editor, at: 15)
        editor.isFocusModeEnabled = true
        let manager = editor.textView.layoutManager!
        expect(manager.temporaryAttribute(.foregroundColor, atCharacterIndex: 9, effectiveRange: nil) == nil, "the line is lit")
        expect(manager.temporaryAttribute(.foregroundColor, atCharacterIndex: 0, effectiveRange: nil) != nil)
    }

    // MARK: Shortcuts

    test("Command-B, Command-I, Command-E, and Shift-Command-X wrap the selection") {
        let editor = editor("say hi")
        caret(editor, at: 4, length: 2)
        expect(press(editor, "b"))
        expectEqual(editor.text, "say **hi**")
        expect(press(editor, "b"))
        expectEqual(editor.text, "say hi")
        expect(press(editor, "i"))
        expectEqual(editor.text, "say *hi*")
        _ = press(editor, "i")
        expect(press(editor, "e"))
        expectEqual(editor.text, "say `hi`")
        _ = press(editor, "e")
        expect(press(editor, "X", [.command, .shift]))
        expectEqual(editor.text, "say ~~hi~~")
    }

    test("Command-K links the selection with a URL of the clipboard") {
        let editor = editor("see docs")
        editor.pasteboard = pasteboard(plain: "https://a.com")
        caret(editor, at: 4, length: 4)
        expect(press(editor, "k"))
        expectEqual(editor.text, "see [docs](https://a.com)")
    }

    test("Command-Z and Shift-Command-Z undo and redo") {
        let editor = editor("Hi")
        type(editor, "!")
        expect(press(editor, "z"))
        expectEqual(editor.text, "Hi")
        expect(press(editor, "Z", [.command, .shift]))
        expectEqual(editor.text, "Hi!")
    }

    test("Command-Option-1 to 6 set the heading of the line") {
        let editor = editor("Plans")
        expect(press(editor, "2", [.command, .option]))
        expectEqual(editor.text, "## Plans")
        expect(press(editor, "2", [.command, .option]))
        expectEqual(editor.text, "Plans")
    }

    test("Return continues a list, and Return on an empty item ends it") {
        let editor = editor("- one")
        editor.textView.insertNewline(nil)
        expectEqual(editor.text, "- one\n- ")
        editor.textView.insertNewline(nil)
        expectEqual(editor.text, "- one\n")
    }

    test("Tab and Shift-Tab move a list item in and out") {
        let editor = editor("- one\n- two")
        editor.textView.insertTab(nil)
        expectEqual(editor.text, "- one\n  - two")
        editor.textView.insertBacktab(nil)
        expectEqual(editor.text, "- one\n- two")
    }

    test("[ ] at the start of a line becomes a task") {
        let editor = editor("Intro\n")
        type(editor, "[")
        type(editor, " ")
        type(editor, "]")
        type(editor, " ")
        expectEqual(editor.text, "Intro\n- [ ] ")
    }

    test("on a full page, the caret line stays a margin above the bottom, and a move up brings it back in view") {
        let editor = WriteEditor()
        editor.maxPageHeight = 400
        editor.view.frame = NSRect(x: 0, y: 0, width: 595, height: 400)
        let long = (1...60).map { "Line \($0)" }.joined(separator: "\n")
        editor.show(long)
        let clip = editor.scrollView.contentView
        @MainActor func caretBottom() -> CGFloat { editor.textView.caretFrame()!.maxY - clip.bounds.origin.y }
        expect(editor.contentHeight > editor.scrollView.contentSize.height, "the text is longer than the page")
        expect(clip.bounds.origin.y > 0, "the text moved up")
        let visible = editor.scrollView.contentSize.height
        @MainActor func onTypingLine() -> Bool {
            // The caret is inside the last line, whose bottom is a margin above the bottom of the view.
            let bottom = visible - Metrics.WriteEditor.paperMargin
            let lineHeight = Metrics.WriteEditor.textSize * Metrics.WriteEditor.lineHeight
            return caretBottom() <= bottom + 0.5 && caretBottom() > bottom - lineHeight
        }
        expect(onTypingLine(), "caret bottom \(caretBottom()) of \(visible)")
        type(editor, "\nmore")
        expect(onTypingLine(), "after typing: \(caretBottom())")
        caret(editor, at: 0)
        expectEqual(clip.bounds.origin.y, 0, "the first line is in view")
    }

    test("Return grows the paper by a line") {
        let editor = editor("Hi")
        var layouts = 0
        editor.onLayoutChange = { layouts += 1 }
        let before = editor.contentHeight
        editor.textView.insertNewline(nil)
        expect(editor.contentHeight > before, "\(editor.contentHeight) > \(before)")
        expect(layouts > 0, "the paper hears of the new height")
    }

    // MARK: Paste

    test("HTML marks become Markdown marks and links") {
        let board = pasteboard(
            html: #"<p>Say <b>hello</b> and <i>bye</i> to <a href="https://a.com/x">Ann</a> and <s>no</s></p>"#,
            plain: "Say hello and bye to Ann and no")
        expectEqual(WritePaste.markdown(from: board), "Say **hello** and *bye* to [Ann](https://a.com/x) and ~~no~~")
    }

    test("HTML headings and lists become Markdown blocks") {
        let board = pasteboard(
            html: "<h1>Plans</h1><p>Body</p><ul><li>one</li><li>two</li></ul><ol><li>first</li><li>second</li></ol>",
            plain: "Plans\nBody\none\ntwo")
        expectEqual(WritePaste.markdown(from: board), "# Plans\n\nBody\n\n- one\n- two\n\n1. first\n2. second")
    }

    test("RTF marks become Markdown marks") {
        let body = NSFont(name: "Helvetica", size: 12)!
        let bold = NSFontManager.shared.convert(body, toHaveTrait: .boldFontMask)
        let rich = NSMutableAttributedString(string: "Buy ", attributes: [.font: body])
        rich.append(NSAttributedString(string: "milk", attributes: [.font: bold]))
        expectEqual(WritePaste.markdown(from: pasteboard(rtf: rich, plain: "Buy milk")), "Buy **milk**")
    }

    test("rich text that is all monospace pastes its plain text, as code editors copy Markdown source") {
        let board = pasteboard(
            html: #"<pre style="font-family: Menlo"><span style="color: red"># Title</span></pre>"#,
            plain: "# Title\n- one")
        expectEqual(WritePaste.markdown(from: board), "# Title\n- one")
    }

    test("a paste goes in as Markdown in one undoable edit") {
        let editor = editor("- Buy ")
        editor.textView.paste(from: pasteboard(html: "<b>milk</b>", plain: "milk"))
        expectEqual(editor.text, "- Buy **milk**")
        editor.textView.undoManager?.undo()
        expectEqual(editor.text, "- Buy ")
        editor.textView.pasteAsPlainText(from: pasteboard(html: "<b>milk</b>", plain: "# milk"))
        expectEqual(editor.text, "- Buy # milk")
    }

    test("a paste of a web address over a selection links the selection") {
        let editor = editor("see docs")
        caret(editor, at: 4, length: 4)
        editor.textView.paste(from: pasteboard(plain: "https://a.com"))
        expectEqual(editor.text, "see [docs](https://a.com)")
    }

    // MARK: [[ links

    test("[[ shows the titles of the documents, and Return completes the link") {
        let editor = editor("See ")
        editor.documentTitles = { ["Garden Plans", "Notes", "Old Garden"] }
        type(editor, "[[")
        expectEqual(editor.completions, ["Garden Plans", "Notes", "Old Garden"])
        type(editor, "gar")
        expectEqual(editor.completions, ["Garden Plans", "Old Garden"])
        editor.textView.moveDown(nil)
        expectEqual(editor.selectedCompletion, 1)
        editor.textView.moveDown(nil)
        expectEqual(editor.selectedCompletion, 0, "the list wraps")
        editor.textView.insertNewline(nil)
        expectEqual(editor.text, "See [[Garden Plans]]")
        expectEqual(editor.completions, [])
    }

    test("Esc hides the titles until the caret leaves the link, and a press on a title completes it") {
        let editor = editor("")
        editor.documentTitles = { ["Garden"] }
        caret(editor, at: 2)
        type(editor, "[[G")
        editor.textView.cancelOperation(nil)
        expectEqual(editor.completions, [])
        type(editor, "a")
        expectEqual(editor.completions, [], "still hidden in the same link")
        type(editor, " [[")
        expectEqual(editor.completions, ["Garden"])
        expect(editor.pressCompletion(0), "AXPress on a row")
        expectEqual(editor.text, "# [[Ga [[Garden]]")
    }

    test("Command-Return and Command-click open the link at the caret") {
        let editor = editor("Go [[Plans|my plans]] or https://a.com")
        var links: [WriteLink] = []
        editor.onOpenLink = { links.append($0) }
        caret(editor, at: 8)
        expect(press(editor, "\r"))
        caret(editor, at: 30)
        expect(press(editor, "\r"))
        expectEqual(links, [.wiki(target: "Plans"), .url("https://a.com")])
    }

    // MARK: Find

    test("Command-F opens Find with the selection, counts the matches, and moves through them") {
        let editor = editor("Tea and tea and TEA")
        caret(editor, at: 0, length: 3)
        expect(press(editor, "f"))
        expect(editor.isFindOpen)
        expectEqual(editor.findQuery, "Tea")
        expectEqual(editor.findCount, "1 of 3")
        let manager = editor.textView.layoutManager!
        expect(manager.temporaryAttribute(.backgroundColor, atCharacterIndex: 8, effectiveRange: nil) != nil, "each match is lit")
        editor.findNext()
        expectEqual(editor.findCount, "2 of 3")
        editor.findPrevious()
        editor.findPrevious()
        expectEqual(editor.findCount, "3 of 3", "the matches wrap")
        editor.setFindQuery("coffee")
        expectEqual(editor.findCount, "No matches")
        expectEqual(editor.text, "Tea and tea and TEA", "Find does not change the text")
    }

    test("the input bar mirrors the Find field, and Esc gives the document caret back") {
        let editor = editor("# Plans")
        var carets: [EditorCaret] = []
        editor.onCaretChange = { carets.append($0) }
        editor.showFind()
        editor.setFindQuery("pla")
        expectEqual(editor.caret, EditorCaret(text: "pla", caret: 3, length: 0))
        expectEqual(carets.last, EditorCaret(text: "pla", caret: 3, length: 0))
        expect(editor.replace("pla", beforeCaretWith: "plans"), "a word completion goes into Find")
        expectEqual(editor.findQuery, "plans")
        editor.closeFind()
        expect(!editor.isFindOpen)
        let manager = editor.textView.layoutManager!
        expect(manager.temporaryAttribute(.backgroundColor, atCharacterIndex: 2, effectiveRange: nil) == nil, "the highlights go")
        expectEqual(carets.last?.text, "Plans")
    }

    test("an arrow key in the Find field moves the caret of the input bar") {
        let editor = editor("# Plans")
        let window = NSWindow(contentRect: editor.view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = editor.view
        var carets: [EditorCaret] = []
        editor.onCaretChange = { carets.append($0) }
        editor.showFind()
        editor.setFindQuery("plan")
        let field = editor.findField.currentEditor() as? NSTextView
        expect(field != nil, "the Find field is editing")
        field?.setSelectedRange(NSRange(location: 1, length: 2))
        expectEqual(editor.caret, EditorCaret(text: "plan", caret: 1, length: 2))
        expectEqual(carets.last, EditorCaret(text: "plan", caret: 1, length: 2))
        editor.closeFind()
    }

    test("the Find buttons have spoken labels") {
        let editor = editor("x")
        editor.showFind()
        let labels = editor.findButtons.map { $0.accessibilityLabel() ?? "" }
        expectEqual(labels.count, 3)
        for label in labels { expect(!label.isEmpty) }
    }

    // MARK: The input bar

    test("the caret of the input bar leaves out the marker of its line") {
        let editor = editor("")
        expectEqual(editor.caret, EditorCaret(text: "", caret: 0, length: 0))
        type(editor, "Hi\n- [ ] call")
        expectEqual(editor.caret, EditorCaret(text: "call", caret: 4, length: 0))
    }

    test("a word completion replaces the typed word in one edit") {
        let editor = editor("I like gar")
        var edits = 0
        editor.onTextChange = { edits += 1 }
        expect(editor.replace("gar", beforeCaretWith: "garden "))
        expectEqual(editor.text, "I like garden ")
        expectEqual(edits, 1)
        expect(!editor.replace("xyz", beforeCaretWith: "abc"), "the typed word must be before the caret")
        editor.textView.undoManager?.undo()
        expectEqual(editor.text, "I like gar")
    }

    test("the text view is the Document for VoiceOver, and reads a task as a checkbox") {
        let editor = editor("- [x] done")
        expectEqual(editor.textView.accessibilityLabel(), "Document")
        let spoken = editor.textView.accessibilityAttributedString(for: NSRange(location: 0, length: 10))?.string
        expectEqual(spoken?.utf16.count, 10, "the offsets stay")
        expect(spoken?.contains("[x]") == false, "\(spoken ?? "")")
    }

    // MARK: Audio tags and beats

    test("an audio tag shows as a pill, a pause tag as a pause pill, and the text stays Markdown") {
        let paper = editor("Hi [warmly] there [pause 1s].")
        expectEqual(attribute(paper, .writeAudioTag, at: 4) as? Bool, false)
        expectEqual(attribute(paper, .writeAudioTag, at: 19) as? Bool, true)
        expect(attribute(paper, .writeAudioTag, at: 1) == nil, "plain words are no tag")
        expectEqual(font(paper, at: 5), Typography.writeAudioTag)
        expectEqual(paper.text, "Hi [warmly] there [pause 1s].")
        let box = editor("- [ ] task [[Plans]]")
        expect(attribute(box, .writeAudioTag, at: 3) == nil, "a task box is no tag")
        expect(attribute(box, .writeAudioTag, at: 13) == nil, "a document link is no tag")
    }

    test("a silent // line is italic") {
        let editor = editor("Words\n// a note to me")
        expect(font(editor, at: 9)?.fontDescriptor.symbolicTraits.contains(.italic) == true)
        expect(font(editor, at: 1)?.fontDescriptor.symbolicTraits.contains(.italic) == false)
    }

    test("Backspace after an audio tag deletes the whole tag in one undoable edit") {
        let paper = editor("Hi [warmly] ")
        caret(paper, at: 12)
        paper.textView.deleteBackward(nil)
        expectEqual(paper.text, "Hi ")
        paper.textView.undoManager?.undo()
        expectEqual(paper.text, "Hi [warmly] ")
        caret(paper, at: 11)
        paper.textView.deleteBackward(nil)
        expectEqual(paper.text, "Hi  ")
        let code = editor("Run `x [a]`")
        caret(code, at: 10)
        code.textView.deleteBackward(nil)
        expectEqual(code.text, "Run `x [a`", "a bracket in code deletes one character")
    }

    test("[ offers audio tags, Return writes the tag and a space, and a second [ turns to document links") {
        let editor = editor("Hi")
        editor.documentTitles = { ["Garden"] }
        caret(editor, at: 2)
        type(editor, " [")
        expectEqual(editor.completionMode, .audioTag)
        expectEqual(editor.completions, AudioTagCatalog.presets.map(\.tag))
        type(editor, "wh")
        expectEqual(editor.completions, ["whispers"])
        editor.textView.insertNewline(nil)
        expectEqual(editor.text, "Hi [whispers] ")
        expectEqual(editor.completions, [])
        type(editor, "[")
        expectEqual(editor.completionMode, .audioTag)
        type(editor, "[")
        expectEqual(editor.completionMode, .wiki)
        expectEqual(editor.completions, ["Garden"])
    }

    test("[ offers no audio tags in a task box, in code, or inside a word, and Esc hides them") {
        let task = editor("Note\n")
        caret(task, at: 5)
        type(task, "- [")
        expectEqual(task.completions, [])
        let code = editor("`a")
        caret(code, at: 2)
        type(code, " [")
        expectEqual(code.completions, [])
        let word = editor("word")
        caret(word, at: 4)
        type(word, "[")
        expectEqual(word.completions, [])

        let paper = editor("Hi")
        caret(paper, at: 2)
        type(paper, " [")
        paper.textView.cancelOperation(nil)
        expectEqual(paper.completions, [])
        type(paper, "w")
        expectEqual(paper.completions, [], "still hidden in the same tag")
        expect(paper.completionMode == nil)
        type(paper, " [l")
        expect(paper.pressCompletion(0), "AXPress on a row")
        expectEqual(paper.text, "Hi [w [laughs] ")
    }

    test("a voiceover paragraph of a deck has a voice mark in the gutter that previews its beat") {
        let editor = editor("# Deck\n\nHello [warmly] there.\n\n---\n\n// silent\n\n    code()")
        var previews: [String] = []
        editor.onPreviewBeat = { previews.append($0) }
        let mark = try expectValue(editor.textView.voiceMarkRect(forLineAt: 8))
        let point = NSPoint(x: mark.midX, y: mark.midY)
        expectEqual(editor.textView.voiceBeatParagraph(at: point), NSRange(location: 8, length: 21))
        expect(editor.textView.handleClick(at: point, command: false))
        expectEqual(previews, ["Hello [warmly] there."])
        let silent = (editor.text as NSString).range(of: "// silent").location
        expect(editor.textView.voiceMarkRect(forLineAt: silent) == nil, "a silent line has no mark")
        let code = (editor.text as NSString).range(of: "code()").location
        expect(editor.textView.voiceMarkRect(forLineAt: code) == nil, "indented code has no mark")
        expect(editor.textView.voiceMarkRect(forLineAt: 0) == nil, "a heading has no mark")
        let prose = NSPoint(x: glyphX(editor, at: 10) + editor.textView.textContainerOrigin.x, y: mark.midY)
        expectEqual(editor.textView.voiceBeatParagraph(at: prose), nil, "the prose is no mark")
    }

    test("a note with no rule and no tag has no voice marks, and Option-Return previews the paragraph") {
        let editor = editor("Plain words\non two lines.\n\nNext.")
        var previews: [String] = []
        editor.onPreviewBeat = { previews.append($0) }
        expect(editor.textView.voiceMarkRect(forLineAt: 0) == nil)
        caret(editor, at: 15)
        editor.textView.insertNewlineIgnoringFieldEditor(nil)
        expectEqual(previews, ["Plain words\non two lines."])
        expectEqual(editor.text, "Plain words\non two lines.\n\nNext.", "Option-Return adds no line")
    }

    // MARK: Snapshot

    test("the paper draws a sheet with no window, in light and dark") {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let rep = WritePaperController.renderSheet("# Hi\n\nBody", width: 400, appearance: NSAppearance(named: name))
            expect(rep != nil, "\(name)")
            expect((rep?.size.height ?? 0) > 0)
        }
    }
}

@MainActor
enum WriteEditorTestsSupport {
    static func make(_ text: String) -> WriteEditor {
        let editor = WriteEditor()
        editor.view.frame = NSRect(x: 0, y: 0, width: 595, height: 842)
        editor.show(text)
        return editor
    }
}
