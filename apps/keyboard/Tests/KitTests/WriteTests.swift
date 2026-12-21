import Foundation
import SeptemberKit

/// A new empty folder in the temporary directory. The tests never touch
/// `~/Documents`.
private func makeFolder() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("september-write-tests-\(UUID().uuidString)", isDirectory: true)
}

private func write(_ text: String, to folder: URL, name: String, modified: Date) throws -> URL {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(name)
    try Data(text.utf8).write(to: url)
    try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    return url
}

private func names(_ documents: [WriteDocument]) -> [String] {
    documents.map(\.url.lastPathComponent)
}

@MainActor
private func makeModel(_ folder: URL, clock: FakeClock = FakeClock()) -> (WriteModel, FakeEditor) {
    let editor = FakeEditor()
    return (WriteModel(library: DocumentLibrary(folder: folder), scheduler: clock), editor)
}

@MainActor
func writeTests() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: DocumentLibrary

    test("the library lists the Markdown files, newest first") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try write("a", to: folder, name: "Garden Plans.md", modified: now - 86_400)
        _ = try write("b", to: folder, name: "Questions.md", modified: now)
        _ = try write("c", to: folder, name: "Recipes.md", modified: now - 900_000)
        _ = try write("d", to: folder, name: "photo.png", modified: now)

        let documents = try DocumentLibrary(folder: folder).documents()
        expectEqual(names(documents), ["Questions.md", "Garden Plans.md", "Recipes.md"])
        expectEqual(documents.first?.title, "Questions")
    }

    test("a missing folder lists no documents") {
        let folder = makeFolder()
        expectEqual(try DocumentLibrary(folder: folder).documents().count, 0)
    }

    test("a new document is an empty Untitled file, with a number when the name is taken") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = DocumentLibrary(folder: folder)

        let first = try library.create()
        let second = try library.create()
        expectEqual(first.url.lastPathComponent, "Untitled.md")
        expectEqual(second.url.lastPathComponent, "Untitled 2.md")
        expectEqual(try library.read(first), "")
    }

    test("the title is the first heading") {
        expectEqual(DocumentLibrary.title(of: "# Questions for the Clinic\n\nAsk."), "Questions for the Clinic")
        expectEqual(DocumentLibrary.title(of: "Intro line\n\n## Garden Plans  \n"), "Garden Plans")
        expectEqual(DocumentLibrary.title(of: "#hashtag\n- a list"), nil)
        expectEqual(DocumentLibrary.title(of: "# \n"), nil)
        expectEqual(DocumentLibrary.title(of: "#   Letter: to the / Council ##"), "Letter- to the - Council")
    }

    test("a save writes the text and names the file after its first heading") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = DocumentLibrary(folder: folder)
        let document = try library.create()

        let saved = try library.save("# Garden Plans\n\nTulips.", to: document.url)
        expectEqual(saved.lastPathComponent, "Garden Plans.md")
        expectEqual(try String(contentsOf: saved, encoding: .utf8), "# Garden Plans\n\nTulips.")
        expect(!FileManager.default.fileExists(atPath: document.url.path), "the old name is gone")
    }

    test("a save keeps the name when the text has no heading or the same heading") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = DocumentLibrary(folder: folder)
        let document = try library.create()

        expectEqual(try library.save("no heading", to: document.url).lastPathComponent, "Untitled.md")
        let named = try library.save("# Plans", to: document.url)
        expectEqual(try library.save("# Plans\n\nmore", to: named).lastPathComponent, "Plans.md")
    }

    test("a save of the same text leaves the file and its date alone") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try write("# Plans\n", to: folder, name: "Plans.md", modified: now)
        let library = DocumentLibrary(folder: folder)

        expectEqual(try library.save("# Plans\n", to: url), url)
        expectEqual(try library.documents().first?.modified, now)
    }

    test("a save never takes the name of another file") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = DocumentLibrary(folder: folder)
        _ = try write("# Plans", to: folder, name: "Plans.md", modified: now)
        let document = try library.create()

        let saved = try library.save("# Plans\n\nanother", to: document.url)
        expectEqual(saved.lastPathComponent, "Plans 2.md")
        expectEqual(try String(contentsOf: folder.appendingPathComponent("Plans.md"), encoding: .utf8), "# Plans")
        // The numbered name stays while the heading stays the same.
        expectEqual(try library.save("# Plans\n\nedit", to: saved).lastPathComponent, "Plans 2.md")
    }

    // MARK: Dates in the list

    test("the list shows Now, the time, Yesterday, or the day and month") {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_GB")
        let reference = Date(timeIntervalSince1970: 1_762_430_400)  // 6 Nov 2025, 12:00 UTC
        func label(_ offset: TimeInterval) -> String {
            WriteDocument.dateLabel(reference + offset, now: reference, calendar: calendar, locale: locale)
        }
        expectEqual(label(-20), "Now")
        expectEqual(label(-3 * 3_600), "09:00")
        expectEqual(label(-86_400), "Yesterday")
        expectEqual(label(-3 * 86_400), "3 Nov")
    }

    // MARK: Plain text

    test("a heading loses its marks and becomes a sentence") {
        expectEqual(MarkdownText.plainText("# Garden plans"), "Garden plans.")
        expectEqual(MarkdownText.plainText("### Is it warm? ###"), "Is it warm?")
        expectEqual(MarkdownText.plainText("#hashtag"), "#hashtag", "a word after # is no heading")
    }

    test("list items and quotes lose their marks, and numbers stay") {
        expectEqual(MarkdownText.plainText("- Roses\n* Tulips\n  + Lilies"), "Roses\nTulips\nLilies")
        expectEqual(MarkdownText.plainText("1. Water\n2) Feed"), "1. Water\n2) Feed")
        expectEqual(MarkdownText.plainText("> Said the gardener"), "Said the gardener")
    }

    test("to-dos lose their boxes") {
        expectEqual(MarkdownText.plainText("- [ ] Buy seeds\n- [x] Dig the bed"), "Buy seeds\nDig the bed")
    }

    test("bold, italic, struck, and marked words lose their marks") {
        expectEqual(MarkdownText.plainText("A **big** and __bold__ plan"), "A big and bold plan")
        expectEqual(MarkdownText.plainText("An *odd* and _new_ idea"), "An odd and new idea")
        expectEqual(MarkdownText.plainText("***Both*** ~~gone~~ ==marked=="), "Both gone marked")
        expectEqual(MarkdownText.plainText("snake_case_name and 2 * 3 * 4"), "snake_case_name and 2 * 3 * 4")
    }

    test("links, images, and document links become their text") {
        expectEqual(MarkdownText.plainText("See [the plan](https://example.com) now"), "See the plan now")
        expectEqual(MarkdownText.plainText("![A red rose](rose.png)"), "A red rose")
        expectEqual(MarkdownText.plainText("Read [[Garden Plans]] and [[Recipes|the recipes]]"),
            "Read Garden Plans and the recipes")
        expectEqual(MarkdownText.plainText("Mail <https://example.com>"), "Mail https://example.com")
        expectEqual(MarkdownText.plainText("A note[^1] here"), "A note here")
    }

    test("code loses its marks") {
        expectEqual(MarkdownText.plainText("Run `make test` first"), "Run make test first")
        expectEqual(MarkdownText.plainText("```swift\nlet a = 1\n```"), "let a = 1")
        expectEqual(MarkdownText.plainText("~~~\n# not a heading\n~~~"), "# not a heading")
    }

    test("rules and table lines go away, and escaped marks stay") {
        expectEqual(MarkdownText.plainText("Above\n\n---\n\nBelow"), "Above\n\nBelow")
        expectEqual(MarkdownText.plainText("| Day | Plant |\n| --- | :---: |\n| Mon | Roses |"),
            "Day, Plant\nMon, Roses")
        expectEqual(MarkdownText.plainText(#"Price \*not\* bold"#), "Price *not* bold")
    }

    // MARK: WriteModel

    test("start shows the newest document in the editor") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try write("# Old", to: folder, name: "Old.md", modified: now - 100)
        _ = try write("# New", to: folder, name: "New.md", modified: now)
        let (model, editor) = makeModel(folder)

        model.start(in: editor)
        expectEqual(model.current?.title, "New")
        expectEqual(model.documents.count, 2)
        expectEqual(editor.shown, ["# New"])
    }

    test("start in an empty folder makes a new document") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (model, editor) = makeModel(folder)

        model.start(in: editor)
        expectEqual(model.current?.url.lastPathComponent, "Untitled.md")
        expectEqual(editor.shown, [""])
    }

    test("a save writes the editor text and renames the file from its heading") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (model, editor) = makeModel(folder)
        model.start(in: editor)

        editor.text = "# Questions for the Clinic\n\nAsk."
        model.edited(editor)
        model.save()
        expectEqual(model.current?.title, "Questions for the Clinic")
        expectEqual(names(model.documents), ["Questions for the Clinic.md"])

        editor.text = "# Questions for the Clinic\n\nAsk on Friday."
        model.edited(editor)
        model.save()
        let saved = folder.appendingPathComponent("Questions for the Clinic.md")
        expectEqual(try String(contentsOf: saved, encoding: .utf8), "# Questions for the Clinic\n\nAsk on Friday.")
    }

    test("a new document saves the open document first") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try write("# First", to: folder, name: "First.md", modified: now)
        let (model, editor) = makeModel(folder)
        model.start(in: editor)

        editor.text = "# First\n\nlast words"
        model.edited(editor)
        let other = FakeEditor()
        model.newDocument(in: other)
        expectEqual(try String(contentsOf: first, encoding: .utf8), "# First\n\nlast words")
        expectEqual(model.current?.url.lastPathComponent, "Untitled.md")
        expectEqual(other.shown.last, "")
    }

    test("a save before start writes nothing") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (model, editor) = makeModel(folder)
        editor.text = "# Lost"
        model.edited(editor)
        model.save()
        expectEqual(try DocumentLibrary(folder: folder).documents().count, 0)
    }

    test("a save that fails keeps the error for the paper, and the next save clears it") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (model, editor) = makeModel(folder)
        model.start(in: editor)
        try FileManager.default.removeItem(at: folder)
        try Data().write(to: folder)

        editor.text = "# Gone"
        model.edited(editor)
        model.save()
        expect(model.failure != nil, "the failure is kept")

        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        model.save()
        expectEqual(model.failure, nil)
    }

    test("a card that cannot be read keeps its error until a document opens") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try write("# Notes", to: folder, name: "Notes.md", modified: now)
        let locked = try write("# Locked", to: folder, name: "Locked.md", modified: now - 60)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
        let (model, editor) = makeModel(folder)
        model.start(in: editor)
        let card = try expectValue(model.documents.first { $0.url.lastPathComponent == "Locked.md" })

        expectEqual(model.preview(card, lines: 2), [])
        expect(model.failure != nil, "the read error is kept")
        model.newDocument(in: FakeEditor())
        expectEqual(model.failure, nil)
    }

    test("an edit saves after the save delay, not before") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = try write("# Notes", to: folder, name: "Notes.md", modified: now)
        let clock = FakeClock()
        let (model, editor) = makeModel(folder, clock: clock)
        model.start(in: editor)

        editor.text = "# Notes\n\nBuy milk."
        model.edited(editor)
        clock.advance(to: WriteModel.saveDelay / 2)
        expectEqual(try String(contentsOf: notes, encoding: .utf8), "# Notes")
        clock.advance(to: WriteModel.saveDelay)
        expectEqual(try String(contentsOf: notes, encoding: .utf8), "# Notes\n\nBuy milk.")
    }

    test("another document in the same editor saves the edit of the old document once") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plans = try write("# Plans", to: folder, name: "Plans.md", modified: now - 100)
        let notes = try write("# Notes", to: folder, name: "Notes.md", modified: now)
        let clock = FakeClock()
        let (model, editor) = makeModel(folder, clock: clock)
        model.start(in: editor)

        editor.text = "# Notes\n\nBuy milk."
        model.edited(editor)
        model.open(plans, in: editor)
        clock.advance(to: WriteModel.saveDelay * 2)
        expectEqual(editor.reads, 1)
        expectEqual(try String(contentsOf: notes, encoding: .utf8), "# Notes\n\nBuy milk.")
        expectEqual(try String(contentsOf: plans, encoding: .utf8), "# Plans")
        expectEqual(model.openDocuments.map(\.title), ["Plans"])
    }

    test("open shows a document once, and a wiki link finds it by title in any case") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plans = try write("# Plans", to: folder, name: "Plans.md", modified: now - 100)
        _ = try write("# Notes", to: folder, name: "Notes.md", modified: now)
        let (model, editor) = makeModel(folder)
        model.start(in: editor)

        model.open(plans, in: editor)
        model.open(plans, in: editor)
        expectEqual(model.current?.title, "Plans")
        expectEqual(editor.shown, ["# Notes", "# Plans"])

        expectEqual(model.document(titled: "notes")?.title, "Notes")
        expectEqual(model.document(titled: "Missing"), nil)
    }

    // MARK: WriteModel with more than one open document

    test("each open document has its own editor, and the active one is current") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plans = try write("# Plans", to: folder, name: "Plans.md", modified: now - 100)
        let notes = try write("# Notes", to: folder, name: "Notes.md", modified: now)
        let (model, first) = makeModel(folder)
        let second = FakeEditor()
        model.list()

        model.open(notes, in: first)
        model.open(plans, in: second)
        expectEqual(model.openDocuments.map(\.title), ["Notes", "Plans"])
        expectEqual(model.current?.title, "Plans", "the last open document is active")
        expectEqual(model.url(of: first), notes)
        expect(model.editor(of: plans) === second, "the editor of Plans")

        model.activate(first)
        expectEqual(model.current?.title, "Notes")
    }

    test("two open documents save on their own delays with no cross-talk") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plans = try write("# Plans", to: folder, name: "Plans.md", modified: now - 100)
        let notes = try write("# Notes", to: folder, name: "Notes.md", modified: now)
        let clock = FakeClock()
        let (model, first) = makeModel(folder, clock: clock)
        let second = FakeEditor()
        model.list()
        model.open(notes, in: first)
        model.open(plans, in: second)

        first.text = "# Notes\n\nBuy milk."
        model.edited(first)
        clock.advance(to: WriteModel.saveDelay / 2)
        second.text = "# Plans\n\nGo to the park."
        model.edited(second)
        clock.advance(to: WriteModel.saveDelay)
        expectEqual(try String(contentsOf: notes, encoding: .utf8), "# Notes\n\nBuy milk.")
        expectEqual(try String(contentsOf: plans, encoding: .utf8), "# Plans", "Plans waits for its own delay")
        clock.advance(to: WriteModel.saveDelay * 2)
        expectEqual(try String(contentsOf: plans, encoding: .utf8), "# Plans\n\nGo to the park.")
    }

    test("a heading renames one open document and leaves the edit of the other alone") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plans = try write("# Plans", to: folder, name: "Plans.md", modified: now)
        let clock = FakeClock()
        let (model, first) = makeModel(folder, clock: clock)
        let second = FakeEditor()
        model.list()
        model.newDocument(in: first)
        model.open(plans, in: second)
        model.activate(first)

        second.text = "# Plans\n\nUnsaved."
        model.edited(second)
        first.text = "# Morning"
        model.edited(first)
        clock.advance(to: WriteModel.saveDelay * 0.99)
        expectEqual(model.current?.url.lastPathComponent, "Untitled.md")
        model.save(first)
        expectEqual(model.current?.url.lastPathComponent, "Morning.md")
        expectEqual(model.url(of: first)?.lastPathComponent, "Morning.md")
        expectEqual(model.url(of: second), plans)
        expectEqual(try String(contentsOf: plans, encoding: .utf8), "# Plans", "Plans keeps its pending edit")

        model.save()
        expectEqual(try String(contentsOf: plans, encoding: .utf8), "# Plans\n\nUnsaved.")
        expectEqual(names(model.documents).sorted(), ["Morning.md", "Plans.md"])
    }

    test("close saves its document and makes the last other document current") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plans = try write("# Plans", to: folder, name: "Plans.md", modified: now - 100)
        let notes = try write("# Notes", to: folder, name: "Notes.md", modified: now)
        let (model, first) = makeModel(folder)
        let second = FakeEditor()
        model.list()
        model.open(notes, in: first)
        model.open(plans, in: second)

        second.text = "# Plans\n\nLast words."
        model.edited(second)
        model.close(second)
        expectEqual(try String(contentsOf: plans, encoding: .utf8), "# Plans\n\nLast words.")
        expectEqual(model.openDocuments.map(\.title), ["Notes"])
        expectEqual(model.current?.title, "Notes")
        model.close(first)
        expectEqual(model.current, nil)
    }

    test("Move to Trash saves the other documents and closes the document that goes") {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let trash = folder.appendingPathComponent(".Trash", isDirectory: true)
        let plans = try write("# Plans", to: folder, name: "Plans.md", modified: now - 100)
        let notes = try write("# Notes", to: folder, name: "Notes.md", modified: now)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let clock = FakeClock()
        let first = FakeEditor()
        let second = FakeEditor()
        let model = WriteModel(library: DocumentLibrary(folder: folder, trash: .folder(trash)), scheduler: clock)
        model.list()
        model.open(notes, in: first)
        model.open(plans, in: second)

        first.text = "# Notes\n\nKeep."
        model.edited(first)
        second.text = "# Plans\n\nGone."
        model.edited(second)
        model.moveToTrash(plans)
        clock.advance(to: WriteModel.saveDelay * 2)
        expectEqual(try String(contentsOf: notes, encoding: .utf8), "# Notes\n\nKeep.")
        expectEqual(model.openDocuments.map(\.title), ["Notes"])
        expectEqual(model.current?.title, "Notes")
        expectEqual(model.url(of: second), nil)
        expectEqual(names(model.documents), ["Notes.md"])
    }
}
