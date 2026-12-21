import AppKit
import SeptemberKit

@MainActor
func writeShareTests() {
    func directory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("september-share-\(UUID().uuidString)", isDirectory: true)
    }
    func pixels(of data: Data) -> CGSize? {
        guard let rep = NSBitmapImageRep(data: data) else { return nil }
        return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }
    let longText = (1...14).map { "Paragraph \($0). " + String(repeating: "The paper keeps the words of the day. ", count: 5) }
        .joined(separator: "\n\n")
        + "\n\n" + (1...12).map { "> Quote line \($0) that goes on for a while to wrap" }.joined(separator: "\n")
        + "\n\n```\n" + (1...30).map { "let line\($0) = \($0)" }.joined(separator: "\n") + "\n```\n"

    // MARK: The 4:5 images

    test("a short document exports one 4:5 PNG of 1080 by 1350 pixels named for its title") {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cards = try WriteShareImages.export("# Garden\n\nTulips.", title: "Garden", to: folder)
        expectEqual(cards.count, 1)
        let card = try expectValue(cards.first)
        expectEqual(card.pixelSize, CGSize(width: 1080, height: 1350))
        expectEqual(pixels(of: card.pngData), CGSize(width: 1080, height: 1350))
        expectEqual(card.url.lastPathComponent, "Garden.png")
        expectEqual(pixels(of: try Data(contentsOf: card.url)), CGSize(width: 1080, height: 1350))
        expectEqual(WriteShareImages.footer(index: 0, count: 1), nil, "one card has no page number")
    }

    test("a long document exports one 4:5 PNG for each page, with its page number") {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cards = try WriteShareImages.export("# Long\n\n" + longText, title: "Long", to: folder)
        expect(cards.count > 1, "\(cards.count) pages")
        for (index, card) in cards.enumerated() {
            expectEqual(pixels(of: card.pngData), CGSize(width: 1080, height: 1350))
            expectEqual(card.url.lastPathComponent, "Long \(index + 1).png")
            expectEqual(WriteShareImages.footer(index: index, count: cards.count), "\(index + 1) / \(cards.count)")
        }
    }

    test("the pages of a long document hold each line once, and no page cuts a line") {
        let markdown = "# Long\n\n" + longText
        let pages = WriteShareImages.pages(of: markdown)
        expect(pages.count > 1)
        var next = 0
        for page in pages {
            expectEqual(page.characters.location, next, "the pages follow each other")
            next = page.characters.upperBound
            for line in page.lines {
                expect(line.minY >= 0 && line.maxY <= WriteShareImages.containerSize.height + 0.5, "line \(line) fits")
            }
        }
        expectEqual(next, (markdown as NSString).length, "the pages hold the whole text")
    }

    test("an empty or new document exports one valid 4:5 PNG") {
        for markdown in ["", "# "] {
            let folder = directory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let cards = try WriteShareImages.export(markdown, title: "Untitled", to: folder)
            expectEqual(cards.count, 1, "\"\(markdown)\"")
            expectEqual(pixels(of: try expectValue(cards.first).pngData), CGSize(width: 1080, height: 1350))
            expectEqual(cards.first?.url.lastPathComponent, "Note.png")
        }
    }

    test("the file name of a card has no slash or colon, and an empty title is Note") {
        expectEqual(WriteShareImages.fileName("Plans/2026: Q1", page: nil), "Plans-2026- Q1.png")
        expectEqual(WriteShareImages.fileName("  ", page: nil), "Note.png")
        expectEqual(WriteShareImages.fileName("Untitled", page: 2), "Note 2.png")
    }

    test("a card has the paper colour of the light or the dark appearance") {
        for (name, isDark) in [(NSAppearance.Name.aqua, false), (.darkAqua, true)] {
            let folder = directory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let cards = try WriteShareImages.export(
                "# Colour", title: "Colour", to: folder, appearance: NSAppearance(named: name))
            let rep = try expectValue(NSBitmapImageRep(data: try expectValue(cards.first).pngData))
            expectEqual(rep.colorSpace, NSColorSpace.sRGB)
            // The card is in sRGB, so its own components are the sRGB values.
            let corner = try expectValue(rep.colorAt(x: 4, y: 4))
            let paper = Tokens.key.resolved(dark: isDark)
            expect(abs(corner.redComponent - paper.red) < 0.02, "\(name) red \(corner.redComponent)")
            expect(abs(corner.greenComponent - paper.green) < 0.02, "\(name) green")
            expect(abs(corner.blueComponent - paper.blue) < 0.02, "\(name) blue")
        }
    }

    // MARK: The destinations

    test("the share panel lists the installed chat apps, the services, and the actions") {
        let world = FakeShareWorld(installed: ["net.whatsapp.WhatsApp"])
        let destinations = WriteShareDestination.available(in: world.environment, urls: [world.sample])
        expectEqual(destinations, [.whatsApp, .messages, .mail, .airDrop, .copyImage, .showInFinder, .more])
        let all = FakeShareWorld(installed: ["net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.whispersystems.signal-desktop"])
        expectEqual(
            Array(WriteShareDestination.available(in: all.environment, urls: [all.sample]).prefix(3)),
            [.whatsApp, .telegram, .signal])
        let none = FakeShareWorld(installed: [], services: false)
        expectEqual(
            WriteShareDestination.available(in: none.environment, urls: [none.sample]), [.copyImage, .showInFinder, .more])
        expectEqual(WriteShareDestination.copyImage.title(count: 1), "Copy Image")
        expectEqual(WriteShareDestination.copyImage.title(count: 3), "Copy 3 Images")
    }

    // MARK: Share on the paper

    func shareWrite(
        _ world: FakeShareWorld, files: [String: String] = ["Notes.md": "# Notes"]
    ) throws -> (WriteController, URL, URL) {
        let url = directory()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (name, text) in files { try Data(text.utf8).write(to: url.appendingPathComponent(name)) }
        let out = directory()
        let write = WriteController(
            host: ShareHost(), library: DocumentLibrary(folder: url), shareEnvironment: world.environment,
            shareDirectory: out)
        write.start()
        return (write, url, out)
    }
    func type(_ editor: WriteEditor, _ text: String) {
        let end = (editor.textView.string as NSString).length
        editor.textView.setSelectedRange(NSRange(location: end, length: 0))
        editor.textView.insertText(text, replacementRange: NSRange(location: end, length: 0))
    }

    test("Share saves the edits, exports 4:5 PNGs, and opens the share panel with the destinations") {
        let world = FakeShareWorld(installed: ["net.whatsapp.WhatsApp"])
        let (write, url, out) = try shareWrite(world)
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: out) }
        type(write.paper.editor, " Today")
        write.paper.press(.share)
        expectEqual(
            try String(contentsOf: url.appendingPathComponent("Notes Today.md"), encoding: .utf8), "# Notes Today")
        let share = write.paper.sharePanel
        expect(share.isOpen)
        expectEqual(share.cards.count, 1)
        expectEqual(share.cards.first?.url.lastPathComponent, "Notes Today.png")
        expectEqual(pixels(of: try Data(contentsOf: try expectValue(share.cards.first).url)), CGSize(width: 1080, height: 1350))
        expectEqual(share.destinations.first, .whatsApp)
        expectEqual(share.rows.map { $0.accessibilityLabel() ?? "" }, share.destinations.map { $0.title(count: 1) })
        expectEqual(share.previewLabel, "4:5 Image · 1080 × 1350")
    }

    test("Copy Image puts PNG and file items on the clipboard with no text, and the history keeps nothing") {
        let world = FakeShareWorld(installed: [])
        let (write, url, out) = try shareWrite(world)
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: out) }
        let watched = PasteboardAccess(world.pasteboard)
        let history = ClipboardHistory(database: memoryDatabase(), defaults: freshDefaults())
        let watcher = ClipboardWatcher(pasteboard: watched, history: history)
        write.paper.press(.share)
        let share = write.paper.sharePanel
        let copy = try expectValue(share.destinations.firstIndex(of: .copyImage))
        expect(share.rows[copy].accessibilityPerformPress())
        expect(!share.isOpen, "a pick closes the panel")
        let items = world.pasteboard.pasteboardItems ?? []
        expectEqual(items.count, 1)
        expect(items.first?.data(forType: .png) != nil, "a PNG")
        expectEqual(items.first?.data(forType: .fileURL), share.cards.first?.url.dataRepresentation)
        expect(world.pasteboard.string(forType: .string) == nil, "no plain text")
        watcher.poll()
        expect(history.items.isEmpty, "the clipboard history keeps no image")
    }

    test("WhatsApp copies the cards and opens their PNG files with WhatsApp") {
        let world = FakeShareWorld(installed: ["net.whatsapp.WhatsApp"])
        let (write, url, out) = try shareWrite(world)
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: out) }
        write.paper.press(.share)
        let urls = write.paper.sharePanel.cards.map(\.url)
        write.paper.sharePanel.pick(.whatsApp)
        expectEqual(world.opened.count, 1)
        expectEqual(world.opened.first?.0, urls)
        expectEqual(world.opened.first?.1, world.installed["net.whatsapp.WhatsApp"])
        expectEqual(world.pasteboard.pasteboardItems?.count, urls.count)
    }

    test("Show in Finder reveals the PNG files, and Messages and More use the services of macOS") {
        let world = FakeShareWorld(installed: [])
        let (write, url, out) = try shareWrite(world)
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: out) }
        write.paper.press(.share)
        let urls = write.paper.sharePanel.cards.map(\.url)
        write.paper.sharePanel.pick(.showInFinder)
        expectEqual(world.revealed, [urls])
        write.paper.press(.share)
        let again = write.paper.sharePanel.cards.map(\.url)
        write.paper.sharePanel.pick(.messages)
        expectEqual(world.services.first?.0, .composeMessage)
        expectEqual(world.services.first?.1, again)
        write.paper.press(.share)
        write.paper.sharePanel.pick(.more)
        expectEqual(world.pickers.count, 1)
    }

    test("Up, Down, and Return pick a destination on the paper, and Esc closes the share panel") {
        let world = FakeShareWorld(installed: [], services: false)
        let (write, url, out) = try shareWrite(world)
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: out) }
        let editor = write.paper.editor
        let text = editor.text
        write.paper.press(.share)
        let share = write.paper.sharePanel
        expectEqual(share.highlighted, 0)
        editor.textView.moveDown(nil)
        editor.textView.moveDown(nil)
        expectEqual(share.highlighted, 2)
        editor.textView.moveUp(nil)
        expectEqual(share.highlighted, 1)
        expectEqual(share.destinations[1], .showInFinder)
        editor.textView.insertNewline(nil)
        expect(!share.isOpen)
        expectEqual(world.revealed.count, 1, "Return picks the highlighted destination")
        expectEqual(editor.text, text, "the keys do not edit the text")

        write.paper.press(.share)
        editor.textView.cancelOperation(nil)
        expect(!share.isOpen, "Esc closes the panel")
        expectEqual(world.revealed.count, 1)
    }

    test("a second press of Share closes the share panel") {
        let world = FakeShareWorld(installed: [])
        let (write, url, out) = try shareWrite(world)
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: out) }
        write.paper.press(.share)
        expect(write.paper.sharePanel.isOpen)
        write.paper.press(.share)
        expect(!write.paper.sharePanel.isOpen, "Share toggles the panel closed")
        write.paper.press(.share)
        expect(write.paper.sharePanel.isOpen, "a third press opens it again")
    }

    test("typing on the paper closes the share panel of the old text") {
        let world = FakeShareWorld(installed: [])
        let (write, url, out) = try shareWrite(world)
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: out) }
        write.paper.press(.share)
        type(write.paper.editor, " more")
        expect(!write.paper.sharePanel.isOpen, "the cards of the old text close")
    }

    test("the share panel closes for Find, for another paper, and for the desk") {
        let world = FakeShareWorld(installed: [])
        let (write, url, out) = try shareWrite(world, files: ["Notes.md": "# Notes", "Plans.md": "# Plans"])
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: out) }
        let first = write.paper
        first.press(.share)
        first.editor.showFind()
        expect(!first.sharePanel.isOpen, "Find closes it")
        first.editor.closeFind()

        first.press(.share)
        first.editor.onOpenLink?(.wiki(target: first.editor.text == "# Notes" ? "Plans" : "Notes"))
        expect(!first.sharePanel.isOpen, "another paper closes it")

        write.paper.press(.share)
        let second = write.paper
        write.showDesk()
        expect(!second.sharePanel.isOpen, "the desk closes it")
    }
}

/// The apps, services, and clipboard of a share, recorded.
@MainActor
private final class FakeShareWorld {
    let installed: [String: URL]
    let hasServices: Bool
    var opened: [([URL], URL)] = []
    var revealed: [[URL]] = []
    var services: [(NSSharingService.Name, [URL])] = []
    var pickers: [[URL]] = []
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("september-share-\(UUID().uuidString)"))
    let sample = URL(fileURLWithPath: "/tmp/sample.png")

    init(installed: [String], services: Bool = true) {
        self.installed = Dictionary(
            uniqueKeysWithValues: installed.map { ($0, URL(fileURLWithPath: "/Applications/\($0).app")) })
        hasServices = services
    }

    var environment: WriteShareEnvironment {
        WriteShareEnvironment(
            applicationURL: { [unowned self] in installed[$0] },
            icon: { _ in nil },
            openApp: { [unowned self] urls, app in opened.append((urls, app)) },
            canPerformService: { [unowned self] _, _ in hasServices },
            performService: { [unowned self] name, urls in services.append((name, urls)) },
            reveal: { [unowned self] in revealed.append($0) },
            showPicker: { [unowned self] urls, _ in pickers.append(urls) },
            pasteboard: pasteboard)
    }
}

/// A named clipboard as the clipboard watcher reads it.
@MainActor
private final class PasteboardAccess: ClipboardAccess {
    private let pasteboard: NSPasteboard
    init(_ pasteboard: NSPasteboard) { self.pasteboard = pasteboard }
    var changeCount: Int { pasteboard.changeCount }
    var types: [String] { pasteboard.types?.map(\.rawValue) ?? [] }
    func string() -> String? { pasteboard.string(forType: .string) }
    func write(_ text: String) {}
}

@MainActor
private final class ShareHost: WriteHost {
    func bringToFront(_ window: NSWindow) {}
    func orderFront(_ window: NSWindow) {}
    func windowClosed(_ window: NSWindow) {}
    func writeKeyChanged(_ isKey: Bool) {}
    func writePanelChanged(_ panel: WritePanel) {}
    func writeCaretMoved(_ caret: EditorCaret) {}
}
