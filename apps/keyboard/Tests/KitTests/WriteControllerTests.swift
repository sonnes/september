import AppKit
import SeptemberKit

@MainActor
func writeControllerTests() async {
    let now = Date()

    func folder(_ files: [String: String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("september-write-controller-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (offset, (name, text)) in files.sorted(by: { $0.key < $1.key }).enumerated() {
            let file = url.appendingPathComponent(name)
            try Data(text.utf8).write(to: file)
            try FileManager.default.setAttributes(
                [.modificationDate: now - TimeInterval(offset * 100)], ofItemAtPath: file.path)
        }
        return url
    }
    /// Types at the end of the document.
    func type(_ editor: WriteEditor, _ text: String) {
        let end = (editor.textView.string as NSString).length
        editor.textView.setSelectedRange(NSRange(location: end, length: 0))
        editor.textView.insertText(text, replacementRange: NSRange(location: end, length: 0))
    }

    test("Write shows the newest document on the paper, and saves the edits") {
        let url = try folder(["New.md": "# New", "Old.md": "# Old"])
        defer { try? FileManager.default.removeItem(at: url) }
        let host = RecordingWriteHost()
        let write = WriteController(host: host, library: DocumentLibrary(folder: url))

        write.start()
        expectEqual(write.paper.editor.text, "# New")
        type(write.paper.editor, " Plans")
        write.save()
        expectEqual(write.model.current?.title, "New Plans")
        let saved = url.appendingPathComponent("New Plans.md")
        expectEqual(try String(contentsOf: saved, encoding: .utf8), "# New Plans")
    }

    test("typing saves the document after the save delay") {
        let url = try folder(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = FakeClock()
        let write = WriteController(host: RecordingWriteHost(), library: DocumentLibrary(folder: url), scheduler: clock)
        write.start()

        type(write.paper.editor, " Plans")
        expectEqual(write.model.current?.title, "New")
        clock.advance(to: WriteModel.saveDelay)
        expectEqual(write.model.current?.title, "New Plans")
        let saved = url.appendingPathComponent("New Plans.md")
        expectEqual(try String(contentsOf: saved, encoding: .utf8), "# New Plans")
    }

    test("opening a document does not save it") {
        let url = try folder(["draft.md": "# Garden\n\nTulips."])
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = FakeClock()
        let write = WriteController(host: RecordingWriteHost(), library: DocumentLibrary(folder: url), scheduler: clock)

        write.start()
        clock.advance(to: WriteModel.saveDelay * 2)
        write.save()
        expectEqual(write.model.documents.map(\.url.lastPathComponent), ["draft.md"])
    }

    test("a document link opens that document, and a web link goes to the browser") {
        let url = try folder(["New.md": "# New", "Old.md": "# Old"])
        defer { try? FileManager.default.removeItem(at: url) }
        var opened: [URL] = []
        let host = RecordingWriteHost()
        let write = WriteController(
            host: host, library: DocumentLibrary(folder: url), openURL: { opened.append($0) })
        write.start()

        write.paper.editor.onOpenLink?(.wiki(target: "Old"))
        expectEqual(write.model.current?.title, "Old")
        expectEqual(write.paper.editor.text, "# Old")

        write.paper.editor.onOpenLink?(.url("https://example.com"))
        expectEqual(opened, [URL(string: "https://example.com")!])
        write.paper.editor.onOpenLink?(.url("file:///etc/hosts"))
        expectEqual(opened.count, 1, "only web and mail links open")
    }

    test("a new document starts with an empty heading") {
        let url = try folder(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        let host = RecordingWriteHost()
        let write = WriteController(host: host, library: DocumentLibrary(folder: url))
        write.start()

        write.newDocument()
        expectEqual(write.model.current?.url.lastPathComponent, "Untitled.md")
        type(write.paper.editor, "Garden")
        expectEqual(write.paper.editor.text, "# Garden")
    }

    test("Write reports the caret paragraph") {
        let url = try folder([:])
        defer { try? FileManager.default.removeItem(at: url) }
        let host = RecordingWriteHost()
        let write = WriteController(host: host, library: DocumentLibrary(folder: url))
        write.start()

        type(write.paper.editor, "Hi")
        expectEqual(host.carets.last, EditorCaret(text: "Hi", caret: 2, length: 0))
        expectEqual(write.caret, EditorCaret(text: "Hi", caret: 2, length: 0))
    }

    // MARK: The desk

    func deskWrite(
        _ files: [String: String], revealed: ((URL) -> Void)? = nil
    ) throws -> (WriteController, RecordingWriteHost, URL) {
        let url = try folder(files)
        let trash = url.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let host = RecordingWriteHost()
        let write = WriteController(
            host: host, library: DocumentLibrary(folder: url, trash: .folder(trash)), reveal: revealed ?? { _ in })
        write.start()
        return (write, host, url)
    }

    test("the desk opens on the open document, and the Write panel turns to Documents") {
        let (write, host, url) = try deskWrite(["New.md": "# New", "Old.md": "# Old"])
        defer { try? FileManager.default.removeItem(at: url) }
        expectEqual(write.panel, .paper)

        write.showDesk()
        expectEqual(write.panel, .desk, "the desk is open")
        expectEqual(write.desk.desk.selected, .document(write.model.documents[0]))
        expectEqual(write.panel, .desk)
        expectEqual(host.panels, [.desk])
        expectEqual(host.broughtToFront, [write.desk.window])
    }

    test("Write opens the desk of documents, and creates no document") {
        let url = try folder([:])
        defer { try? FileManager.default.removeItem(at: url) }
        let host = RecordingWriteHost()
        let write = WriteController(host: host, library: DocumentLibrary(folder: url))

        write.show(from: nil, floor: 0, screen: CGRect(x: 0, y: 0, width: 1200, height: 800), margin: 24)
        expectEqual(write.panel, .desk)
        expectEqual(host.panels, [.desk])
        expect(write.model.current == nil, "no document opens")
        let files = try FileManager.default.contentsOfDirectory(atPath: url.path)
        expectEqual(files, [], "no document is created")
    }

    test("Esc closes the desk that Write opened, and creates no document") {
        let url = try folder([:])
        defer { try? FileManager.default.removeItem(at: url) }
        let host = RecordingWriteHost()
        let write = WriteController(host: host, library: DocumentLibrary(folder: url))

        write.show(from: nil, floor: 0, screen: CGRect(x: 0, y: 0, width: 1200, height: 800), margin: 24)
        write.desk.onCommand?(.back)
        expect(!write.desk.isOpen, "the desk closes")
        expect(write.model.current == nil, "no document opens")
        expectEqual(try FileManager.default.contentsOfDirectory(atPath: url.path), [])
    }

    test("Write selects the newest card on the desk") {
        let url = try folder(["New.md": "# New", "Old.md": "# Old"])
        defer { try? FileManager.default.removeItem(at: url) }
        let write = WriteController(host: RecordingWriteHost(), library: DocumentLibrary(folder: url))

        write.show(from: nil, floor: 0, screen: CGRect(x: 0, y: 0, width: 1200, height: 800), margin: 24)
        expectEqual(write.desk.desk.selected, .document(write.model.documents[0]))
        write.desk.onCommand?(.open)
        expectEqual(write.paper.editor.text, "# New")
    }

    test("Return on a card opens its document on the paper") {
        let (write, host, url) = try deskWrite(["New.md": "# New", "Old.md": "# Old"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.showDesk()

        write.desk.move(by: 1)
        write.desk.onCommand?(.open)
        expectEqual(write.panel, .paper, "the desk closes")
        expectEqual(write.model.current?.title, "Old")
        expectEqual(write.paper.editor.text, "# Old")
        expectEqual(host.panels, [.desk, .paper])
    }

    test("the New Document card and Command-N on the desk start a new document") {
        let (write, _, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.showDesk()
        write.desk.onCommand?(.newDocument)
        expectEqual(write.model.current?.url.lastPathComponent, "Untitled.md")
        expectEqual(write.panel, .paper, "the desk closes")
    }

    test("the Find query goes to the input bar, and it picks the card") {
        let (write, host, url) = try deskWrite(["New.md": "# New", "Garden Plans.md": "# Garden Plans"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.showDesk()
        expectEqual(host.carets.last, EditorCaret(text: "", caret: 0, length: 0))

        write.desk.setQuery("gar")
        expectEqual(host.carets.last, EditorCaret(text: "gar", caret: 3, length: 0))
        expectEqual(write.caret, EditorCaret(text: "gar", caret: 3, length: 0))
        expectEqual(write.desk.desk.selected.url?.lastPathComponent, "Garden Plans.md")
    }

    test("Move to Trash takes the card away and offers Undo, and Undo brings it back") {
        let (write, _, url) = try deskWrite(["New.md": "# New", "Old.md": "# Old"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.showDesk()
        write.desk.move(by: 1)

        write.desk.onCommand?(.trash)
        expectEqual(write.desk.desk.documents.map(\.title), ["New"])
        expectEqual(write.desk.undoTitle, "Old")
        expectEqual(write.model.current?.title, "New")

        write.desk.onCommand?(.undo)
        expectEqual(write.desk.desk.documents.map(\.title), ["New", "Old"])
        expectEqual(write.desk.desk.selected.url?.lastPathComponent, "Old.md")
        expectEqual(write.desk.undoTitle, nil)
    }

    test("after the open document goes to the Trash, Esc opens the selected card") {
        let (write, _, url) = try deskWrite(["New.md": "# New", "Old.md": "# Old"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.showDesk()

        write.desk.onCommand?(.trash)
        expectEqual(write.model.current, nil)
        write.desk.onCommand?(.back)
        expectEqual(write.model.current?.title, "Old")
        expectEqual(write.paper.editor.text, "# Old")
    }

    test("Esc goes back to the open document") {
        let (write, _, url) = try deskWrite(["New.md": "# New", "Old.md": "# Old"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.showDesk()
        write.desk.move(by: 1)
        write.desk.onCommand?(.back)
        expectEqual(write.panel, .paper, "the desk closes")
        expectEqual(write.model.current?.title, "New")
    }

    test("Rename opens the document with its heading selected") {
        let (write, _, url) = try deskWrite(["New.md": "# New", "Old.md": "# Old"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.showDesk()
        write.desk.move(by: 1)
        write.desk.onCommand?(.rename)
        expectEqual(write.model.current?.title, "Old")
        expectEqual(write.paper.editor.textView.selectedRange(), NSRange(location: 2, length: 3), "the heading is selected")
    }

    test("Duplicate puts the copy first on the desk and selects it") {
        let (write, _, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.showDesk()
        write.desk.onCommand?(.duplicate)
        expectEqual(write.desk.desk.documents.map(\.title), ["New 2", "New"])
        expectEqual(write.desk.desk.selected.url?.lastPathComponent, "New 2.md")
    }

    test("Show in Finder shows the file of the selected card") {
        var revealed: [URL] = []
        let (write, _, url) = try deskWrite(["New.md": "# New"], revealed: { revealed.append($0) })
        defer { try? FileManager.default.removeItem(at: url) }
        write.showDesk()
        write.desk.onCommand?(.reveal)
        expectEqual(revealed.map(\.lastPathComponent), ["New.md"])
    }

    test("Command-W on the desk saves and closes Write") {
        let (write, host, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.showDesk()
        write.desk.onCommand?(.close)
        expectEqual(write.panel, .paper, "the desk closes")
        expectEqual(write.panel, .paper)
        expectEqual(host.closed, [write.desk.window])
    }

    test("an error of the folder shows on the desk") {
        let (write, _, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.showDesk()
        expectEqual(write.desk.failure, nil)

        try FileManager.default.removeItem(at: url)
        try Data().write(to: url)
        write.desk.onCommand?(.duplicate)
        expect(write.desk.failure != nil, "the desk shows the error")
        expectEqual(write.desk.failure, write.model.failure)
    }

    test("a card whose file cannot be read shows the error on the desk") {
        let (write, _, url) = try deskWrite(["New.md": "# New", "Locked.md": "# Locked"])
        defer { try? FileManager.default.removeItem(at: url) }
        let locked = url.appendingPathComponent("Locked.md")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }

        write.showDesk()
        expect(write.model.failure != nil, "the model keeps the error")
        expectEqual(write.desk.failure, write.model.failure)
    }

    // The editing shortcuts, such as Bold and Undo, go to the text view of
    // the paper. The paper window answers the shortcuts of the documents.
    test("New and Open of the System keypad reach the paper") {
        let (write, _, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        for button in try PanelStore.bundled().system.buttons where ["new", "open"].contains(button.id) {
            guard case .shortcut = button.action else { continue }
            write.paper.window.makeFirstResponder(write.paper.editor.textView)
            let event = try keyEvent(of: button.action)
            expect(write.paper.window.performKeyEquivalent(with: event), "\(button.id)")
        }
    }

    // A key with no Command goes through the key bindings of the Find field.
    // These need an active input context, which a window that is not key
    // does not have, so only the Command shortcuts are sent here.
    test("each Command shortcut of the Documents panel reaches the desk") {
        let (write, _, url) = try deskWrite(["New.md": "# New", "Old.md": "# Old"])
        defer { try? FileManager.default.removeItem(at: url) }
        for button in try PanelStore.bundled().writeDocuments.buttons {
            guard case .shortcut(let shortcut) = button.action, shortcut.modifiers.contains(.command) else { continue }
            write.showDesk()
            let event = try keyEvent(of: button.action)
            expect(write.desk.window.performKeyEquivalent(with: event), "\(button.id)")
        }
    }

    test("New, Close, Find, and Undo of the System keypad reach the desk") {
        let (write, _, url) = try deskWrite(["New.md": "# New", "Old.md": "# Old"])
        defer { try? FileManager.default.removeItem(at: url) }
        for button in try PanelStore.bundled().system.buttons where ["new", "close", "find", "undo"].contains(button.id) {
            write.showDesk()
            let event = try keyEvent(of: button.action)
            expect(write.desk.window.performKeyEquivalent(with: event), "\(button.id)")
        }
    }

    test("New Document saves the open document and starts an empty one") {
        let (write, _, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        type(write.paper.editor, " Plans")
        write.newDocument()
        expectEqual(write.model.current?.url.lastPathComponent, "Untitled.md")
        expectEqual(write.model.documents.map(\.title).sorted(), ["New Plans", "Untitled"])
    }

    test("the paper header has Present, New, Documents, Share, and Close, each a spoken button") {
        expectEqual(WriteTool.allCases, [.present, .newDocument, .documents, .share, .close])
        let (write, _, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        for tool in WriteTool.allCases {
            let button = write.paper.header.button(for: tool)
            expect(!tool.label.isEmpty, "\(tool) has a label")
            expectEqual(button.accessibilityLabel(), tool.label)
            expectEqual(button.accessibilityRole(), .button)
            expect(button.toolTip?.isEmpty == false, "\(tool) has a tool tip")
        }
    }

    test("AXPress on New in the paper header starts a new document") {
        let (write, _, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        expect(write.paper.header.button(for: .newDocument).accessibilityPerformPress())
        expectEqual(write.model.current?.url.lastPathComponent, "Untitled.md")
    }

    test("New in the paper header saves the open document and starts an empty one") {
        let (write, _, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        type(write.paper.editor, " Plans")
        write.paper.press(.newDocument)
        expectEqual(write.model.current?.url.lastPathComponent, "Untitled.md")
        expectEqual(write.model.documents.map(\.title).sorted(), ["New Plans", "Untitled"])
    }

    test("Documents in the paper header opens the desk") {
        let (write, host, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.paper.press(.documents)
        expectEqual(write.panel, .desk)
        expectEqual(host.panels, [.desk])
    }

    test("the editor is as tall as the paper, and lays out up to the full page") {
        let (write, _, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.paper.show(from: nil, floor: 0, screen: CGRect(x: 0, y: 0, width: 1400, height: 1000), margin: 24)
        let sheet = write.paper.window.contentView!.bounds
        let editor = write.paper.editor
        expectEqual(editor.view.frame.height, sheet.height)
        expectEqual(editor.scrollView.frame.height, sheet.height, "the scroll view shows only the paper")
        expect(editor.maxPageHeight > sheet.height, "the layout bound is the full page: \(editor.maxPageHeight)")
        write.paper.close()
    }

    test("a picked word replaces the typed word on the paper, and not on the desk") {
        let (write, _, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        type(write.paper.editor, " gar")
        expect(write.replace("gar", beforeCaretWith: "garden "))
        expectEqual(write.paper.editor.text, "# New garden ")
        write.showDesk()
        expect(!write.replace("den ", beforeCaretWith: "x"), "the desk takes no word")
    }

    test("the Write panel has To-Do as a task and Focus as Command-D") {
        let write = try PanelStore.bundled().write
        let todo = write.buttons.first { $0.id == "todo" }
        expectEqual(todo?.action, .text("- [ ] "))
        let focus = write.buttons.first { $0.id == "focus" }
        expectEqual(focus?.action, .shortcut(Shortcut(modifiers: .command, key: .character("d"))))
        expect(!write.buttons.contains { $0.id == "blocks" })
    }

    test("Close in the paper header closes the paper and saves the document") {
        let (write, host, url) = try deskWrite(["New.md": "# New"])
        defer { try? FileManager.default.removeItem(at: url) }
        let paper = write.paper
        type(paper.editor, " Plans")
        paper.press(.close)
        expectEqual(host.closed, [paper.window])
        let file = url.appendingPathComponent("New Plans.md")
        expectEqual(try String(contentsOf: file, encoding: .utf8), "# New Plans")
    }

    // MARK: More than one paper

    let screen = CGRect(x: 0, y: 0, width: 1800, height: 1100)
    /// Write with the place of the keyboard, and with the papers of `files`
    /// open, in this order, from the desk.
    func papersWrite(
        _ files: [String: String], open titles: [String], clock: FakeClock = FakeClock()
    ) throws -> (WriteController, RecordingWriteHost, URL) {
        let url = try folder(files)
        let trash = url.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let host = RecordingWriteHost()
        let write = WriteController(
            host: host, library: DocumentLibrary(folder: url, trash: .folder(trash)), scheduler: clock)
        write.show(from: CGRect(x: 600, y: 300, width: 600, height: 0), floor: 300, screen: screen, margin: 24)
        for title in titles {
            if !write.desk.isOpen { write.showDesk() }
            let document = try expectValue(write.model.documents.first { $0.title == title })
            write.desk.update(documents: write.model.documents, select: document.url)
            write.desk.onCommand?(.open)
        }
        return (write, host, url)
    }

    test("New Document opens a second paper and keeps the first paper open") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        let first = write.paper
        write.newDocument()
        expectEqual(write.papers.count, 2)
        expect(write.papers[0] === first, "the first paper stays")
        expect(write.paper !== first, "the new paper is active")
        expectEqual(first.editor.text, "# Notes")
        expectEqual(write.model.current?.url.lastPathComponent, "Untitled.md")
        expectEqual(write.model.openDocuments.map(\.title), ["Notes", "Untitled"])
        expect(!first.isActive && write.paper.isActive, "the new paper is active, the first rests")
    }

    test("a document link opens its own paper, and a link to an open document goes to its paper") {
        let (write, host, url) = try papersWrite(["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        let notes = write.paper
        notes.editor.onOpenLink?(.wiki(target: "plans"))
        expectEqual(write.papers.count, 2)
        expectEqual(write.paper.editor.text, "# Plans")
        expectEqual(notes.editor.text, "# Notes", "the source paper stays open")

        write.paper.editor.onOpenLink?(.wiki(target: "Notes"))
        expectEqual(write.papers.count, 2, "no second paper of Notes")
        expect(write.paper === notes, "the paper of Notes is active")
        expectEqual(host.broughtToFront.last, notes.window)
        expectEqual(write.model.current?.title, "Notes")
    }

    test("a card on the desk opens a new paper, and the card of an open paper goes to that paper") {
        let (write, host, url) = try papersWrite(
            ["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes", "Plans"])
        defer { try? FileManager.default.removeItem(at: url) }
        expectEqual(write.papers.map(\.editor.text), ["# Notes", "# Plans"])
        let notes = write.papers[0]

        write.showDesk()
        let document = try expectValue(write.model.documents.first { $0.title == "Notes" })
        write.desk.update(documents: write.model.documents, select: document.url)
        write.desk.onCommand?(.open)
        expectEqual(write.papers.count, 2, "no second paper of Notes")
        expect(write.paper === notes, "the paper of Notes is active")
        expectEqual(host.broughtToFront.last, notes.window)
        expectEqual(write.panel, .paper)

        write.showDesk()
        write.desk.update(documents: write.model.documents, select: document.url)
        write.desk.onCommand?(.rename)
        expectEqual(write.papers.count, 2)
        expectEqual(notes.editor.textView.selectedRange(), NSRange(location: 2, length: 5), "the heading is selected")
    }

    test("Esc on the desk brings back each open paper with the active paper in front") {
        let (write, host, url) = try papersWrite(
            ["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes", "Plans"])
        defer { try? FileManager.default.removeItem(at: url) }
        let plans = write.paper
        write.showDesk()
        write.desk.move(by: 1)
        write.desk.onCommand?(.back)
        expectEqual(write.papers.count, 2)
        expect(write.paper === plans)
        expectEqual(host.broughtToFront.last, plans.window)
        expectEqual(write.model.current?.title, "Plans")
    }

    test("the Write button brings the open papers to the front and does not open the desk") {
        let (write, host, url) = try papersWrite(
            ["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes", "Plans"])
        defer { try? FileManager.default.removeItem(at: url) }
        let plans = write.paper
        let panels = host.panels
        write.show(from: nil, floor: 300, screen: screen, margin: 24)
        expectEqual(write.panel, .paper)
        expectEqual(host.panels, panels, "the desk does not open")
        expectEqual(host.broughtToFront.last, plans.window)
    }

    test("two papers save on their own delays, and a heading renames only its own document") {
        let clock = FakeClock()
        let (write, _, url) = try papersWrite(["Plans.md": "# Plans"], open: ["Plans"], clock: clock)
        defer { try? FileManager.default.removeItem(at: url) }
        let plans = write.paper
        write.newDocument()
        let morning = write.paper

        type(plans.editor, "\n\nUnsaved")
        type(morning.editor, "Morning")
        clock.advance(to: WriteModel.saveDelay * 2)
        expectEqual(write.model.current?.url.lastPathComponent, "Morning.md")
        expectEqual(try String(contentsOf: url.appendingPathComponent("Morning.md"), encoding: .utf8), "# Morning")
        expectEqual(
            try String(contentsOf: url.appendingPathComponent("Plans.md"), encoding: .utf8), "# Plans\n\nUnsaved")
        expectEqual(write.model.openDocuments.map(\.title), ["Plans", "Morning"])
        expect(!FileManager.default.fileExists(atPath: url.appendingPathComponent("Untitled.md").path), "renamed")
    }

    test("each new paper takes the next free slot of the cascade, and a closed paper frees its slot") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        write.newDocument()
        write.newDocument()
        let origins = write.papers.map(\.page.origin)
        expectEqual(Set(origins.map(\.x)).count, 3, "three slots: \(origins)")
        let middle = write.papers[1].page

        write.papers[1].close()
        expectEqual(write.papers.count, 2)
        write.newDocument()
        expectEqual(write.papers.last?.page, middle, "the new paper takes the freed slot")
    }

    test("Next Paper cycles the active paper, the document, the header tools, and the caret") {
        let (write, host, url) = try papersWrite(
            ["Notes.md": "# Notes", "Plans.md": "# Plans", "Tasks.md": "# Tasks"], open: ["Notes", "Plans", "Tasks"])
        defer { try? FileManager.default.removeItem(at: url) }
        let papers = write.papers
        expect(write.paper === papers[2])

        write.cyclePapers()
        expect(write.paper === papers[0], "the next paper wraps to the first")
        expectEqual(write.model.current?.title, "Notes")
        expect(papers[0].isActive && !papers[2].isActive, "the tools follow the active paper")
        expect(!papers[0].header.button(for: .share).isHidden)
        expect(papers[2].header.button(for: .share).isHidden)
        expectEqual(host.carets.last, EditorCaret(text: "Notes", caret: 5, length: 0))
        expectEqual(host.broughtToFront.last, papers[0].window)

        write.cyclePapers(reverse: true)
        expect(write.paper === papers[2], "the previous paper wraps to the last")
        expectEqual(write.model.current?.title, "Tasks")
        write.cyclePapers(reverse: true)
        expect(write.paper === papers[1])
        expectEqual(host.carets.last, EditorCaret(text: "Plans", caret: 5, length: 0))
    }

    test("Command-` and Shift-Command-` on a paper go to the next and the previous paper") {
        let (write, _, url) = try papersWrite(
            ["Notes.md": "# Notes", "Plans.md": "# Plans", "Tasks.md": "# Tasks"], open: ["Notes", "Plans", "Tasks"])
        defer { try? FileManager.default.removeItem(at: url) }
        let papers = write.papers
        func key(_ characters: String, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try expectValue(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                    context: nil, characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: false, keyCode: 50))
        }
        expect(papers[2].window.performKeyEquivalent(with: try key("`", .command)))
        expect(write.paper === papers[0])
        expect(write.paper.window.performKeyEquivalent(with: try key("~", [.command, .shift])))
        expect(write.paper === papers[2])
    }

    test("a click on another paper makes it active and gives it the header tools") {
        let clock = FakeClock()
        let (write, host, url) = try papersWrite(
            ["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes", "Plans"], clock: clock)
        defer { try? FileManager.default.removeItem(at: url) }
        let (notes, plans) = (write.papers[0], write.papers[1])
        plans.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: plans.window))
        plans.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: plans.window))
        notes.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: notes.window))
        expect(write.paper === notes)
        expectEqual(write.model.current?.title, "Notes")
        expect(notes.isActive && !plans.isActive)
        expectEqual(host.carets.last, EditorCaret(text: "Notes", caret: 5, length: 0))
        clock.advance(to: clock.now)
        expectEqual(host.keyChanges, [true], "no false while the focus goes from paper to paper")

        notes.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: notes.window))
        expectEqual(host.keyChanges, [true], "false waits for the next turn")
        clock.advance(to: clock.now)
        expectEqual(host.keyChanges, [true, false], "false when no Write window is key")
    }

    test("Close saves the active paper and gives the focus to the last other paper") {
        let (write, host, url) = try papersWrite(
            ["Notes.md": "# Notes", "Plans.md": "# Plans", "Tasks.md": "# Tasks"], open: ["Notes", "Plans", "Tasks"])
        defer { try? FileManager.default.removeItem(at: url) }
        let (plans, tasks) = (write.papers[1], write.papers[2])
        type(tasks.editor, "\n\nLast")
        write.paper.press(.close)
        expectEqual(host.closed.last, tasks.window)
        expectEqual(try String(contentsOf: url.appendingPathComponent("Tasks.md"), encoding: .utf8), "# Tasks\n\nLast")
        expectEqual(write.papers.count, 2)
        expect(write.paper === plans, "the last other paper is active")
        expectEqual(write.model.current?.title, "Plans")
        expect(plans.isActive)
        expectEqual(host.carets.last, EditorCaret(text: "Plans", caret: 5, length: 0))
        expectEqual(host.broughtToFront.last, plans.window)
    }

    test("Move to Trash on the desk closes the paper of that document") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes", "Plans"])
        defer { try? FileManager.default.removeItem(at: url) }
        let notes = write.papers[0]
        write.showDesk()
        let plans = try expectValue(write.model.documents.first { $0.title == "Plans" })
        write.desk.update(documents: write.model.documents, select: plans.url)
        write.desk.onCommand?(.trash)
        expectEqual(write.papers.count, 1)
        expect(write.paper === notes)
        expectEqual(write.model.current?.title, "Notes")
        write.desk.onCommand?(.back)
        expect(write.paper === notes)
    }

    test("a paper that the user moved grows in its new place") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        let paper = write.paper
        let moved = CGRect(x: 200, y: 500, width: paper.page.width, height: paper.currentPaperFrame.height)
        paper.window.setFrame(moved, display: false)
        paper.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: paper.window))
        expectEqual(paper.currentPaperFrame.origin, moved.origin)

        let before = paper.currentPaperFrame.height
        type(paper.editor, "\n\nOne\n\nTwo\n\nThree")
        expectEqual(paper.currentPaperFrame.origin, moved.origin, "the paper does not go back to its slot")
        expect(paper.currentPaperFrame.height > before, "the paper grows up")
    }

    // MARK: Resize

    test("the resize rim is the top view of the sheet and takes only the edges of the paper") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        let paper = write.paper
        let sheet = try expectValue(paper.window.contentView)
        let rim = try expectValue(sheet.subviews.last as? WritePaperResizeView)
        expectEqual(rim.frame, sheet.bounds)
        expect(rim.autoresizingMask.contains([.width, .height]))
        let bounds = sheet.bounds
        expect(rim.hitTest(NSPoint(x: bounds.minX + 1, y: bounds.midY)) === rim, "the left edge resizes")
        expect(rim.hitTest(NSPoint(x: bounds.maxX - 1, y: bounds.maxY - 1)) === rim, "the top right corner resizes")
        expect(rim.hitTest(NSPoint(x: bounds.midX, y: bounds.midY)) == nil, "the text gets its own clicks")
        let close = paper.header.button(for: .close)
        let onClose = sheet.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), from: close)
        expect(rim.hitTest(onClose) == nil, "Close gets its own click")
        expect(rim.acceptsFirstMouse(for: nil), "a resting paper resizes on the first click")
    }

    test("a corner resize pins the height of the paper, and typing, switches, and the desk keep it") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes", "Plans"])
        defer { try? FileManager.default.removeItem(at: url) }
        let paper = write.paper
        expect(!paper.isHeightPinned)
        let start = paper.currentPaperFrame
        let frame = WritePaper.resizedFrame(
            from: start, edges: [.right, .top], delta: CGSize(width: 80, height: 300), screen: screen)
        paper.resize(to: frame, edges: [.right, .top], screen: screen)
        paper.endResize()
        expect(paper.isHeightPinned)
        expectEqual(paper.page, frame)
        expectEqual(paper.currentPaperFrame, frame)
        expectEqual(paper.editor.maxPageHeight, frame.height)
        let sheet = try expectValue(paper.window.contentView).bounds
        let view = paper.editor.view.frame
        expect(abs(view.width - sheet.width) <= 1 && abs(view.height - sheet.height) <= 1, "the editor fills the sheet")
        expectEqual(view.width, frame.width, "the text wraps to the new width")

        type(paper.editor, String(repeating: "\n\nA line of text", count: 40))
        expectEqual(paper.currentPaperFrame, frame, "a long text scrolls inside the pinned paper")
        let all = NSRange(location: 0, length: (paper.editor.textView.string as NSString).length)
        paper.editor.textView.insertText("# Short", replacementRange: all)
        expectEqual(paper.currentPaperFrame, frame, "a short text does not shrink the pinned paper")

        for _ in 0..<2 { write.cyclePapers() }
        expect(write.paper === paper)
        expectEqual(paper.currentPaperFrame, frame, "a switch keeps the size")
        write.showDesk()
        write.desk.onCommand?(.back)
        expectEqual(paper.currentPaperFrame, frame, "the desk keeps the size")
        expect(paper.isHeightPinned)
    }

    test("a bottom edge resize pins the height") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        let paper = write.paper
        let frame = WritePaper.resizedFrame(
            from: paper.currentPaperFrame, edges: .bottom, delta: CGSize(width: 0, height: -60), screen: screen)
        paper.resize(to: frame, edges: .bottom, screen: screen)
        paper.endResize()
        expect(paper.isHeightPinned)
        expectEqual(paper.currentPaperFrame, frame)
    }

    test("a side edge resize changes the width, and the paper still grows with its text") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        let paper = write.paper
        let start = paper.currentPaperFrame
        let frame = WritePaper.resizedFrame(from: start, edges: .left, delta: CGSize(width: 100, height: 0), screen: screen)
        paper.resize(to: frame, edges: .left, screen: screen)
        expect(abs(paper.window.frame.height - start.height) <= 1, "the height holds during the drag")
        paper.endResize()
        expect(!paper.isHeightPinned)
        expectEqual(paper.page.minX, frame.minX)
        expectEqual(paper.page.width, frame.width)
        expectEqual(paper.page.maxX, start.maxX, "the right edge stays")
        expectEqual(paper.editor.view.frame.width, frame.width, "the text wraps to the new width")

        let before = paper.currentPaperFrame.height
        type(paper.editor, "\n\nOne\n\nTwo\n\nThree")
        expect(paper.currentPaperFrame.height > before, "the paper grows up")
        expectEqual(paper.currentPaperFrame.minX, frame.minX)
        expectEqual(paper.currentPaperFrame.width, frame.width)
    }

    test("a window button that changes the height pins it, and a move keeps the paper growing") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        let paper = write.paper
        let moved = paper.currentPaperFrame.offsetBy(dx: -100, dy: 50)
        paper.window.setFrame(moved, display: false)
        paper.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: paper.window))
        expect(!paper.isHeightPinned, "a move does not pin")

        let half = CGRect(x: 300, y: 300, width: 600, height: 420)
        paper.window.setFrame(half, display: false)
        paper.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: paper.window))
        expect(paper.isHeightPinned, "Left Half pins")
        expectEqual(paper.currentPaperFrame, half)
        type(paper.editor, "\n\nOne")
        expectEqual(paper.currentPaperFrame, half)

        let again = half.offsetBy(dx: 100, dy: 0)
        paper.window.setFrame(again, display: false)
        paper.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: paper.window))
        expect(paper.isHeightPinned)
        expectEqual(paper.currentPaperFrame, again, "a pinned paper moves with its exact size")
    }

    test("a paper that opens again on a fresh page is not pinned") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        let paper = write.paper
        let frame = WritePaper.resizedFrame(
            from: paper.currentPaperFrame, edges: .top, delta: CGSize(width: 0, height: 200), screen: screen)
        paper.resize(to: frame, edges: .top, screen: screen)
        paper.endResize()
        expect(paper.isHeightPinned)
        paper.open(on: CGRect(x: 100, y: 400, width: 500, height: 650), margin: 24, from: nil)
        expect(!paper.isHeightPinned)
        expectEqual(paper.currentPaperFrame.minX, 100)
        paper.resize(to: frame, edges: .top, screen: screen)
        paper.endResize()
        paper.deal(on: CGRect(x: 100, y: 400, width: 500, height: 650), margin: 24, floor: 300)
        expect(!paper.isHeightPinned)
    }

    test("Next Paper of the Write panel reaches the paper and goes to the next paper") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes", "Plans"])
        defer { try? FileManager.default.removeItem(at: url) }
        let button = try expectValue(try PanelStore.bundled().write.buttons.first { $0.id == "next-paper" })
        let notes = write.papers[0]
        expect(write.paper.window.performKeyEquivalent(with: try keyEvent(of: button.action)))
        expect(write.paper === notes)
    }

    test("a paper takes part in the window cycle of macOS") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        expect(write.paper.window.collectionBehavior.contains(.participatesInCycle))
        write.newDocument()
        expect(write.paper.window.collectionBehavior.contains(.participatesInCycle))
    }

    test("the Write panel has Next Paper as Command-`") {
        let write = try PanelStore.bundled().write
        let next = write.buttons.first { $0.id == "next-paper" }
        expectEqual(next?.action, .shortcut(Shortcut(modifiers: .command, key: .character("`"))))
    }

    // MARK: Motion

    test("a dealt paper and a switched paper take their frames at once with no window on the screen") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        /// A window keeps its frame in whole points.
        @MainActor func placed(_ paper: WritePaperController) -> Bool {
            let (a, b) = (paper.window.frame, paper.currentPaperFrame)
            return [a.minX - b.minX, a.minY - b.minY, a.maxX - b.maxX, a.maxY - b.maxY].allSatisfy { abs($0) <= 1 }
        }
        let notes = write.paper
        notes.editor.onOpenLink?(.wiki(target: "Plans"))
        let plans = write.paper
        for paper in [notes, plans] {
            expect(!paper.isMoving, "no timer runs for a paper off the screen")
            expectEqual(paper.window.alphaValue, 1)
            expect(placed(paper), "\(paper.window.frame) is the paper frame")
        }
        let pages = write.papers.map(\.page)
        for _ in 0..<5 { write.cyclePapers() }
        expectEqual(write.papers.map(\.page), pages, "switches never move a page")
        expect(write.papers.allSatisfy(placed), "each paper is in its frame")
        expect(!notes.isMoving && !plans.isMoving)
    }

    test("Command-W closes the paper at once, saves it, and gives the focus to the last other paper") {
        let (write, host, url) = try papersWrite(["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes", "Plans"])
        defer { try? FileManager.default.removeItem(at: url) }
        let (notes, plans) = (write.papers[0], write.papers[1])
        type(plans.editor, "\n\nLast")
        let key = try expectValue(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
        expect(plans.window.performKeyEquivalent(with: key))
        expectEqual(host.closed, [plans.window])
        expectEqual(try String(contentsOf: url.appendingPathComponent("Plans.md"), encoding: .utf8), "# Plans\n\nLast")
        expect(write.paper === notes && notes.isActive)
        expectEqual(notes.header.pill.isHidden, true)
        expect(!plans.isMoving, "no timer lingers")
    }

    // MARK: The paper header

    test("a resting paper hides Present, New, Documents, and Share, keeps Close, and dims only its content") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes", "Plans"])
        defer { try? FileManager.default.removeItem(at: url) }
        let (notes, plans) = (write.papers[0], write.papers[1])
        for tool in WriteTool.allCases {
            expect(!plans.header.button(for: tool).isHidden, "the active paper shows \(tool)")
        }
        for tool in [WriteTool.present, .newDocument, .documents, .share] {
            expect(notes.header.button(for: tool).isHidden, "a resting paper hides \(tool)")
        }
        expect(!notes.header.button(for: .close).isHidden, "a resting paper keeps Close")
        expectEqual(notes.editor.view.alphaValue, Metrics.WriteEditor.restingOpacity)
        expectEqual(plans.editor.view.alphaValue, 1)
        expectEqual(notes.window.alphaValue, 1, "the sheet of a resting paper stays opaque")
        expectEqual(notes.header.alphaValue, 1, "the header band of a resting paper stays opaque")
        for control in notes.header.controls {
            expectEqual(control.alphaValue, Metrics.WriteEditor.restingOpacity, "a resting control dims")
        }
        for control in plans.header.controls { expectEqual(control.alphaValue, 1) }

        write.cyclePapers()
        expectEqual(notes.editor.view.alphaValue, 1)
        expectEqual(plans.editor.view.alphaValue, Metrics.WriteEditor.restingOpacity)
        expect(!notes.header.button(for: .share).isHidden)
    }

    test("the header covers the text of a scrolled paper with the paper colour") {
        let lines = (1...80).map { _ in "WWWW MMMM WWWW MMMM WWWW MMMM WWWW MMMM WWWW MMMM WWWW" }
        let (write, _, url) = try papersWrite(
            ["Long.md": "# Long\n\n" + lines.joined(separator: "\n\n")], open: ["Long"])
        defer { try? FileManager.default.removeItem(at: url) }
        let paper = write.paper
        paper.window.appearance = NSAppearance(named: .aqua)
        let sheet = try expectValue(paper.window.contentView)
        let clip = paper.editor.scrollView.contentView
        clip.scroll(to: NSPoint(x: 0, y: 400))
        paper.editor.scrollView.reflectScrolledClipView(clip)
        expect(clip.bounds.origin.y > 100, "the text scrolled: \(clip.bounds.origin.y)")
        sheet.layoutSubtreeIfNeeded()

        let rep = try expectValue(sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds))
        sheet.cacheDisplay(in: sheet.bounds, to: rep)
        let header = paper.header
        let scale = CGFloat(rep.pixelsWide) / sheet.bounds.width
        // The band between the controls, where the scrolled text would show.
        let left = header.convert(header.bounds, to: sheet).minX + Metrics.WriteEditor.headerInset
        let right = header.convert(header.button(for: .present).frame, to: sheet).minX - 1
        let paperColour = Tokens.key.resolved(dark: false)
        var off = 0
        for y in stride(from: 2, to: Int(Metrics.WriteEditor.headerHeight * scale) - 2, by: 2) {
            for x in stride(from: Int(left * scale), to: Int(right * scale), by: 3) {
                guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if abs(colour.redComponent - paperColour.red) > 0.05 || abs(colour.blueComponent - paperColour.blue) > 0.05 {
                    off += 1
                }
            }
        }
        expectEqual(off, 0, "no scrolled text shows in the header band")
        expect(header.frame.maxY == sheet.bounds.maxY && header.alphaValue == 1)
    }

    test("Close in the header of a resting paper closes that paper, and the active paper stays") {
        let (write, host, url) = try papersWrite(["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes", "Plans"])
        defer { try? FileManager.default.removeItem(at: url) }
        let (notes, plans) = (write.papers[0], write.papers[1])
        expect(notes.header.button(for: .close).accessibilityPerformPress())
        expectEqual(host.closed.last, notes.window)
        expect(write.papers.count == 1 && write.paper === plans)
    }

    test("the paper pill shows only with more than one paper, counts the papers, and goes to the next paper") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        let notes = write.paper
        expect(notes.header.pill.isHidden, "one paper has no pill")

        notes.editor.onOpenLink?(.wiki(target: "Plans"))
        let plans = write.paper
        expect(!notes.header.pill.isHidden && !plans.header.pill.isHidden)
        expectEqual(notes.header.pill.title, "1 / 2")
        expectEqual(plans.header.pill.title, "2 / 2")
        expectEqual(plans.header.pill.accessibilityLabel(), "Paper 2 of 2, Next Paper")
        expectEqual(plans.header.pill.accessibilityRole(), .button)

        expect(plans.header.pill.accessibilityPerformPress())
        expect(write.paper === notes, "the pill goes to the next paper")
        plans.close()
        expect(notes.header.pill.isHidden, "the pill goes when one paper is left")
    }

    test("the header yields to Find and comes back when Find closes") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        let paper = write.paper
        expect(!paper.header.isHidden)
        paper.editor.showFind()
        expect(paper.header.isHidden, "Find is unobstructed")
        paper.editor.closeFind()
        expect(!paper.header.isHidden)
    }

    test("empty space of the header drags the paper, and a header button does not") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes", "Plans.md": "# Plans"], open: ["Notes", "Plans"])
        defer { try? FileManager.default.removeItem(at: url) }
        let header = write.paper.header
        let share = header.button(for: .share)
        let onButton = share.convert(NSPoint(x: share.bounds.midX, y: share.bounds.midY), to: nil)
        expect(!header.dragsWindow(at: onButton), "a button gets its own click")
        let pill = header.pill
        expect(!header.dragsWindow(at: pill.convert(NSPoint(x: pill.bounds.midX, y: pill.bounds.midY), to: nil)))
        let gap = header.convert(NSPoint(x: header.bounds.midX, y: header.bounds.midY), to: nil)
        expect(header.dragsWindow(at: gap), "the empty middle of the header drags")
        expect(header.frame.maxY == write.paper.window.contentView?.bounds.maxY, "the header is at the top of the paper")
    }

    test("Command-Shift-Return on a paper asks to present") {
        let window = WritePaperWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        var presents = 0
        window.onPresent = { presents += 1 }
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0, windowNumber: 0,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        expect(window.performKeyEquivalent(with: event))
        expectEqual(presents, 1)
    }

    await asyncTest("a beat preview speaks the beat without tags, and a second press on it stops") {
        let url = try folder(["Talk.md": "# Talk\n\nHello [warmly] there."])
        defer { try? FileManager.default.removeItem(at: url) }
        let voice = FakeVoice()
        voice.holds = true
        let write = WriteController(host: RecordingWriteHost(), library: DocumentLibrary(folder: url), voice: voice)
        write.start()
        write.paper.editor.onPreviewBeat?("Hello [warmly]\nthere.")
        await voice.waitUntilSpoken(1)
        expectEqual(voice.spoken, ["Hello there."])
        write.paper.editor.onPreviewBeat?("Hello [warmly]\nthere.")
        await voice.waitUntilEnded(1)
        expect(voice.stops >= 1)
        expectEqual(voice.spoken.count, 1, "the second press stops, it does not speak again")
        write.paper.editor.onPreviewBeat?("Again.")
        await voice.waitUntilSpoken(2)
        expectEqual(voice.spoken.last, "Again.")
        voice.finish()
        await voice.waitUntilEnded(2)
    }

    test("a save error shows in the header between the pill and the tools") {
        let (write, _, url) = try papersWrite(["Notes.md": "# Notes"], open: ["Notes"])
        defer { try? FileManager.default.removeItem(at: url) }
        let paper = write.paper
        paper.showNotice("Could not save")
        expectEqual(paper.header.notice.stringValue, "Could not save")
        expect(!paper.header.notice.isHidden)
        paper.header.layoutSubtreeIfNeeded()
        expect(paper.header.notice.frame.maxX <= paper.header.button(for: .present).frame.minX, "no overlap")
        paper.showNotice(nil)
        expect(paper.header.notice.isHidden)
    }
}

@MainActor
private final class RecordingWriteHost: WriteHost {
    private(set) var broughtToFront: [NSWindow] = []
    private(set) var ordered: [NSWindow] = []
    private(set) var closed: [NSWindow] = []
    private(set) var keyChanges: [Bool] = []
    private(set) var panels: [WritePanel] = []
    private(set) var carets: [EditorCaret] = []

    func bringToFront(_ window: NSWindow) { broughtToFront.append(window) }
    func orderFront(_ window: NSWindow) { ordered.append(window) }
    func windowClosed(_ window: NSWindow) { closed.append(window) }
    func writeKeyChanged(_ isKey: Bool) { keyChanges.append(isKey) }
    func writePanelChanged(_ panel: WritePanel) { panels.append(panel) }
    func writeCaretMoved(_ caret: EditorCaret) { carets.append(caret) }
}

/// The key event of the main key that a press of `action` posts, as the app
/// in front gets it on the current keyboard layout.
@MainActor
private func keyEvent(of action: PanelAction) throws -> NSEvent {
    let sink = RecordingSink()
    let controller = KeyboardController(
        sink: sink, panels: try PanelStore.bundled(), accents: try AccentTable.bundled("en"),
        keyCodeMap: SystemKeyboardLayout.currentMap(), privateTexts: MemoryPrivateTexts(),
        talk: TalkSession(said: SaidList(database: memoryDatabase())))
    controller.perform(action)
    guard let key = sink.downs.last,
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key.key, keyDown: true)
    else { throw NoKeyEvent() }
    event.flags = key.flags.eventFlags
    guard let keyEvent = NSEvent(cgEvent: event) else { throw NoKeyEvent() }
    return keyEvent
}

private struct NoKeyEvent: Error {}
