import AppKit
import SeptemberKit

private let deckText = """
    # Hello

    [warmly] Welcome back. [pause 0.5s] Let's begin.

    ---

    ## Plan

    - Ship it
    - Test it

    ```swift
    present()
    ```

    [excited] Here is the plan.

    ---

    > Simple is hard.
    ## Ann

    ---

    [whispers] A quiet statement.
    """

@MainActor
private final class StageHost: WriteHost {
    private(set) var broughtToFront: [NSWindow] = []
    private(set) var closed: [NSWindow] = []
    private(set) var orderedFront: [NSWindow] = []
    private(set) var panels: [WritePanel] = []
    private(set) var carets: [EditorCaret] = []

    func bringToFront(_ window: NSWindow) { broughtToFront.append(window) }
    func orderFront(_ window: NSWindow) { orderedFront.append(window) }
    func windowClosed(_ window: NSWindow) { closed.append(window) }
    func writeKeyChanged(_ isKey: Bool) {}
    func writePanelChanged(_ panel: WritePanel) { panels.append(panel) }
    func writeCaretMoved(_ caret: EditorCaret) { carets.append(caret) }
}

private func folder(_ files: [String: String]) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("september-present-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    for (name, text) in files { try Data(text.utf8).write(to: url.appendingPathComponent(name)) }
    return url
}

private func key(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> PresentStageCommand? {
    PresentStageCommand.command(keyCode: code, characters: characters, flags: flags)
}

@MainActor
func presentStageTests() async {
    // Keys

    test("the keys of the slide window play, move, toggle, and close") {
        expectEqual(key(" ", code: 49), .togglePlay)
        expectEqual(key("\r", code: 36, .command), .togglePlay)
        expectEqual(key("", code: 124), .nextBeat)
        expectEqual(key("", code: 124, [.control, .function, .numericPad]), .nextBeat)
        expectEqual(key("", code: 123), .previousBeat)
        expectEqual(key("", code: 123, .control), .previousBeat)
        expectEqual(key("[", code: 33, .command), .previousBeat)
        expectEqual(key("]", code: 30, .command), .nextBeat)
        expectEqual(key("", code: 125), .nextSlide)
        expectEqual(key("", code: 125, .command), .nextSlide)
        expectEqual(key("", code: 126), .previousSlide)
        expectEqual(key("", code: 126, .command), .previousSlide)
        expectEqual(key("", code: 115), .firstSlide)
        expectEqual(key("", code: 119), .lastSlide)
        expectEqual(key("r", code: 15), .replay)
        expectEqual(key("r", code: 15, .command), .replay)
        expectEqual(key("s", code: 1), .toggleSubtitles)
        expectEqual(key("S", code: 1, [.command, .shift]), .toggleSubtitles)
        expectEqual(key("p", code: 35), .togglePace)
        expectEqual(key("P", code: 35, [.command, .shift]), .togglePace)
        expectEqual(key("A", code: 0, [.command, .shift]), .prepareAll)
        expectEqual(key("f", code: 3, [.control, .command]), .toggleFullScreen)
        expectEqual(key("", code: 53), .close)
        expectEqual(key("w", code: 13, .command), .close)
        expectEqual(key(".", code: 47, .command), .close)
        expectEqual(key("\r", code: 36, [.command, .shift]), .close)
        expectEqual(key("x", code: 7), nil)
        expectEqual(key("s", code: 1, .command), nil, "Command-S is not Subtitles")
    }

    test("the slide window is a 16:9 slide over the bar, in the middle of the space above the keyboard") {
        let area = CGRect(x: 0, y: 300, width: 1600, height: 700)
        let frame = PresentStageController.frame(in: area)
        expect(area.contains(frame))
        let slideHeight = frame.height - Metrics.Present.barDockHeight
        expectEqual((frame.width / slideHeight * 9).rounded(), 16)
        expectEqual(frame.midX, area.midX)
        expectEqual(frame.midY, area.midY)
        let small = PresentStageController.frame(in: CGRect(x: 0, y: 0, width: 300, height: 120))
        expect(small.width >= Metrics.Present.minimumSize.width, "a small space still gets the smallest window")
    }

    // The window

    await asyncTest("the controls always show below the slide, and each acts on AXPress") {
        let voice = FakeVoice()
        voice.holds = true
        let deck = PresentDeck(content: PresentDeckParser.parse(deckText), voice: voice)
        let stage = PresentStageController(deck: deck, host: nil)
        stage.show(in: CGRect(x: 0, y: 0, width: 1600, height: 900))
        expect(!stage.window.styleMask.contains(.titled), "the slide window has no title bar")
        expect(stage.window.collectionBehavior.contains(.participatesInCycle))
        expectEqual(stage.bar.alphaValue, 1, "the controls show at rest")
        expect(!stage.slideView.frame.intersects(stage.bar.frame), "the bar never covers the slide")
        expect(stage.bar.frame.maxY <= stage.slideView.frame.minY, "the bar is below the slide")
        expectEqual(stage.bar.frame.height, Metrics.Present.barDockHeight)
        expectEqual(stage.bar.frame.width, stage.window.contentView?.bounds.width)
        expectEqual((stage.slideView.frame.width / stage.slideView.frame.height * 9).rounded(), 16)
        expect(stage.bar.mouseDownCanMoveWindow, "a drag on the empty bar moves the window")
        expect(stage.bar.buttons.allSatisfy { !$0.mouseDownCanMoveWindow })
        expectEqual(stage.bar.button(.togglePlay).accessibilityLabel(), "Play")
        let labels = stage.bar.buttons.map { $0.accessibilityLabel() ?? "" }
        for label in ["Previous", "Play", "Replay", "Next", "Subtitles", "Pace", "Close"] {
            expect(labels.contains { $0.hasPrefix(label) }, "\(label) is a spoken button")
        }
        expect(stage.bar.buttons.allSatisfy { $0.accessibilityRole() == .button })
        expect(stage.bar.button(.nextBeat).accessibilityPerformPress())
        expectEqual(deck.slideIndex, 1)
        expectEqual(voice.spoken, [], "Next makes no narration")
        expect(stage.bar.button(.togglePlay).accessibilityPerformPress())
        await voice.waitUntilSpoken(1)
        expectEqual(voice.spoken, ["Here is the plan."])
        expectEqual(stage.bar.button(.togglePlay).accessibilityLabel(), "Pause")
        expect(stage.bar.button(.replay).accessibilityPerformPress())
        await voice.waitUntilSpoken(2)
        expect(stage.bar.button(.previousBeat).accessibilityPerformPress())
        expectEqual(deck.slideIndex, 0)
        expect(!deck.isPlaying, "Previous pauses in Step")
        expect(stage.bar.button(.togglePace).accessibilityPerformPress())
        expectEqual(deck.pace, .auto)
        expect(stage.bar.button(.toggleSubtitles).accessibilityPerformPress())
        expect(deck.showsSubtitles)
        var closes = 0
        stage.onClose = { closes += 1 }
        expect(stage.bar.button(.close).accessibilityPerformPress())
        expectEqual(closes, 1)
        expect(!deck.isPlaying, "Close stops the speech")
    }

    test("the resize rim covers the slide window, and only its edges take a click") {
        let deck = PresentDeck(content: PresentDeckParser.parse(deckText), voice: FakeVoice())
        let stage = PresentStageController(deck: deck, host: nil)
        stage.show(in: CGRect(x: 0, y: 0, width: 1600, height: 900))
        guard let bounds = stage.window.contentView?.bounds else { return expect(false, "no content view") }
        expect(bounds.width > 0)
        expectEqual(stage.rim.frame, bounds)
        expect(stage.rim.hitTest(CGPoint(x: bounds.minX + 1, y: bounds.midY)) === stage.rim, "left edge")
        expect(stage.rim.hitTest(CGPoint(x: bounds.maxX - 1, y: bounds.midY)) === stage.rim, "right edge")
        expect(stage.rim.hitTest(CGPoint(x: bounds.midX, y: bounds.maxY - 1)) === stage.rim, "top edge")
        expect(stage.rim.hitTest(CGPoint(x: bounds.minX + 1, y: bounds.minY + 1)) === stage.rim, "corner")
        expect(stage.rim.hitTest(CGPoint(x: bounds.midX, y: bounds.midY)) == nil, "the slide gets the middle")
        expect(stage.bar.frame.width > 0)
        for button in stage.bar.buttons {
            let point = stage.bar.convert(CGPoint(x: button.frame.midX, y: button.frame.midY), to: stage.window.contentView)
            expect(stage.rim.hitTest(point) == nil, "\(button.accessibilityLabel() ?? "") gets its click")
        }
    }

    test("each slide renders with its bar below it, with no window on the screen, in light and dark") {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            for slide in 0..<4 {
                let rep = PresentStageController.renderSnapshot(
                    deckText, slideIndex: slide, subtitles: slide == 1, activeWord: 0, appearance: NSAppearance(named: name))
                expectEqual(
                    rep?.size, CGSize(width: 960, height: 540 + Metrics.Present.barDockHeight), "slide \(slide) in \(name)")
            }
        }
    }

    // Write

    await asyncTest("Present hides the papers, opens the slide window on the first beat with no sound, and mirrors it in the bar") {
        let url = try folder(["Talk.md": deckText])
        defer { try? FileManager.default.removeItem(at: url) }
        let voice = FakeVoice()
        voice.holds = true
        voice.words = [NSRange(location: 0, length: 7)]
        let host = StageHost()
        let write = WriteController(host: host, library: DocumentLibrary(folder: url), voice: voice)
        write.start()
        write.paper.press(.present)
        for _ in 0..<5 { await Task.yield() }
        expect(write.isPresenting)
        expectEqual(write.panel, .present)
        expectEqual(host.panels.last, .present)
        let stage = try expectValue(write.stage)
        expect(host.broughtToFront.contains { $0 === stage.window })
        expect(!stage.deck.isPlaying, "Present opens paused")
        expectEqual(stage.deck.slideIndex, 0)
        expectEqual(stage.deck.beatIndex, 0)
        expectEqual(voice.spoken, [], "Present makes no narration until Play")
        expectEqual(voice.prefetched, [])
        expectEqual(write.caret, EditorCaret(text: "Welcome back. Let's begin.", caret: 0, length: 0))
        stage.perform(.togglePlay)
        await voice.waitUntilSpoken(1)
        expectEqual(voice.spoken, ["Welcome back. Let's begin."])
        expectEqual(write.caret, EditorCaret(text: "Welcome back. Let's begin.", caret: 0, length: 7))
        expect(!write.replace("We", beforeCaretWith: "Welcome"), "the bar types nothing into a slide")

        stage.perform(.close)
        expect(!write.isPresenting)
        expectEqual(write.panel, .paper)
        expectEqual(host.panels.last, .paper)
        expect(host.closed.contains { $0 === stage.window })
        expect(voice.stops >= 1, "the speech stops at once")
        expectEqual(write.caret.text, write.paper.editor.caret.text)
    }

    await asyncTest("Write in front while Present runs brings the slide window back, not the papers") {
        let url = try folder(["Talk.md": deckText])
        defer { try? FileManager.default.removeItem(at: url) }
        let voice = FakeVoice()
        voice.holds = true
        let host = StageHost()
        let write = WriteController(host: host, library: DocumentLibrary(folder: url), voice: voice)
        write.start()
        write.perform(.present)
        for _ in 0..<5 { await Task.yield() }
        let stage = try expectValue(write.stage)
        let papers = write.papers.map(\.window)
        let fronts = host.broughtToFront.count
        let ordered = host.orderedFront.count

        write.show(from: nil, floor: 0, screen: CGRect(x: 0, y: 0, width: 1600, height: 1000), margin: 24)
        expect(host.broughtToFront.dropFirst(fronts).contains { $0 === stage.window })
        expect(!host.broughtToFront.dropFirst(fronts).contains { window in papers.contains { $0 === window } })
        expect(!host.orderedFront.dropFirst(ordered).contains { window in papers.contains { $0 === window } })
        expect(write.isPresenting)
        expectEqual(write.panel, .present)
        expect(write.papers.allSatisfy { !$0.window.isVisible }, "the papers stay hidden")

        write.cyclePapers()
        expect(!host.broughtToFront.dropFirst(fronts).contains { window in papers.contains { $0 === window } })
        stage.perform(.close)
    }

    await asyncTest("on a slide with no beat, the bar shows the title of the slide") {
        let url = try folder(["Talk.md": "# Only a Title\n\n- and a list"])
        defer { try? FileManager.default.removeItem(at: url) }
        let voice = FakeVoice()
        voice.holds = true
        let write = WriteController(host: StageHost(), library: DocumentLibrary(folder: url), voice: voice)
        write.start()
        write.perform(.present)
        for _ in 0..<5 { await Task.yield() }
        expectEqual(voice.spoken, [])
        expectEqual(write.caret.text, "Only a Title")
        write.perform(.present)
        expect(!write.isPresenting, "Present again goes back to the paper")
    }
}
