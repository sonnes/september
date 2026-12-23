import AppKit
import CoreGraphics
import Foundation
import SeptemberKit

/// The wiring between the tracks: the session that joins the controller, the
/// predictions, the voice, the Write panel, and My Panel, and the small types
/// that the app shell uses.
@MainActor
func integrationTests() async {
    wiringTests()
    placementTests()
    inputBarTests()
    await sessionTests()
    await shortcutTests()
    await clipboardSessionTests()
    activationTests()
}

// MARK: - The input bar

private func focus(_ role: String, editable: Bool = false, secure: Bool = false, caret: Bool = false) -> FocusedField {
    FocusedField(
        appName: "App", role: role, isEditable: editable, isSecure: secure, text: nil,
        selection: caret ? NSRange(location: 0, length: 0) : nil)
}

@MainActor
private func inputBarTests() {
    test("a text field, a password field, a terminal, and an editable web page are text input") {
        expect(focus("AXTextField", editable: true).isTextInput)
        expect(focus("AXTextField", secure: true).isTextInput)
        expect(focus("AXTextArea").isTextInput, "Terminal exposes a text area with no settable value")
        expect(focus("AXWebArea", editable: true, caret: true).isTextInput)
        expect(!focus("AXButton").isTextInput)
        expect(!focus("AXList").isTextInput)
    }

    test("a selection in text that the user only reads is not text input") {
        expect(!focus("AXWebArea", caret: true).isTextInput, "a web page that the user reads")
        expect(!focus("AXStaticText", caret: true).isTextInput)
    }

    test("the Finder desktop is not text input, though it reports a caret") {
        var desktop = focus("AXGroup", caret: true)
        desktop.subrole = "AXDesktop"
        expect(!desktop.isTextInput)
    }

    test("in Type mode the bar shows only for text input or an echo") {
        func wants(_ field: FocusedField?, echo: String = "", input: InputMirror? = nil) -> Bool {
            InputBarVisibility.wantsBar(
                mode: .type, focusedField: field, input: input ?? .local(text: echo), isWriteInFront: false)
        }
        expect(!wants(nil))
        expect(!wants(focus("AXButton")))
        expect(wants(focus("AXTextField", editable: true)))
        expect(wants(focus("AXTextField", secure: true)), "a password field shows its notice")
        expect(wants(nil, input: .secure), "a field with private text shows its notice")
        expect(wants(nil, echo: "hi"), "an app with no readable field shows the echo")
        expect(!wants(focus("AXList"), echo: "hi"), "the echo hides when the focus is on a list")
    }

    test("Talk mode and the Write window always show the bar") {
        expect(
            InputBarVisibility.wantsBar(
                mode: .talk, focusedField: nil, input: .local(text: ""), isWriteInFront: false))
        expect(
            InputBarVisibility.wantsBar(
                mode: .type, focusedField: nil, input: .local(text: ""), isWriteInFront: true))
    }

    test("the bar hides after the delay and shows at once") {
        let clock = FakeClock()
        let bar = InputBarVisibility(scheduler: clock, hideDelay: 0.25)
        bar.update(true)
        expect(bar.isVisible)
        bar.update(false)
        clock.advance(to: 0.125)
        expect(bar.isVisible, "a short focus gap does not hide the bar")
        clock.advance(to: 0.25)
        expect(!bar.isVisible)
        bar.update(true)
        expect(bar.isVisible, "the bar shows at once")
    }

    test("focus that comes back before the delay keeps the bar") {
        let clock = FakeClock()
        let bar = InputBarVisibility(scheduler: clock, hideDelay: 0.25)
        bar.update(true)
        bar.update(false)
        clock.advance(to: 0.125)
        bar.update(true)
        clock.advance(to: 1)
        expect(bar.isVisible)
    }
}

// MARK: - Small wiring

@MainActor
private func wiringTests() {
    test("a prediction in Talk mode joins the bar with no extra space") {
        let talk = TalkSession(said: SaidList(database: memoryDatabase()))
        var modifiers = ModifierState()
        for character in ["c", "u"] {
            talk.press(
                KeyDefinition(id: character, kind: .standard, label: character, action: .character(character)),
                modifiers: &modifiers)
        }
        talk.type("p of tea, ")
        expectEqual(talk.text, "cup of tea, ")
    }

    test("the tree hides the value of the focused field") {
        let tree = AXTree(
            appName: "Messages",
            root: AXNode(
                id: 0, role: "AXWindow", value: "title",
                children: [AXNode(id: 1, role: "AXTextArea", value: "secret", isFocused: true)]))
        let hidden = tree.hidingFocusedValue()
        expectEqual(hidden.root?.children.first?.value, nil)
        expectEqual(hidden.root?.value, "title")
        expectEqual(hidden.root?.children.first?.role, "AXTextArea")
    }

    test("the Tree tab hides the value of the focused field while the field text is hidden") {
        let tree = AXTree(
            appName: "Messages",
            root: AXNode(
                id: 0, role: "AXWindow", value: "title",
                children: [AXNode(id: 1, role: "AXTextArea", value: "secret", isFocused: true)]))
        let model = AXTreeModel()
        model.show(tree, hidingFocusedValue: true)
        expectEqual(model.tree.root?.children.first?.value, nil)
        model.show(tree, hidingFocusedValue: false)
        expectEqual(model.tree.root?.children.first?.value, "secret")
    }

    test("the Write window counts as the app in front while it is key") {
        var tracker = FrontAppTracker(ownPID: 1)
        let messages = FrontApp(pid: 2, name: "Messages", bundleID: "com.apple.MobileSMS")
        expectEqual(tracker.appActivated(messages), .app(messages))
        expectEqual(tracker.appActivated(FrontApp(pid: 1, name: "Keyboard", bundleID: nil)), nil)
        expectEqual(tracker.writeKeyChanged(true, panel: .paper, front: nil), .write(.paper))
        expectEqual(tracker.writeKeyChanged(false, panel: .paper, front: messages), .app(messages))
        expectEqual(tracker.appActivated(messages), nil)
    }

    test("the Write window comes to the front with its panel") {
        var tracker = FrontAppTracker(ownPID: 1)
        expectEqual(tracker.writeKeyChanged(true, panel: .desk, front: nil), .write(.desk))
        expectEqual(tracker.writeKeyChanged(true, panel: .paper, front: nil), nil)
    }

    test("the app in front after the Write window matches on the process") {
        var tracker = FrontAppTracker(ownPID: 1)
        let first = FrontApp(pid: 2, name: "Terminal", bundleID: "com.apple.Terminal")
        let second = FrontApp(pid: 3, name: "Terminal", bundleID: "com.apple.Terminal")
        _ = tracker.appActivated(first)
        _ = tracker.writeKeyChanged(true, panel: .paper, front: nil)
        expectEqual(tracker.appActivated(second), .app(second))
        expectEqual(tracker.writeKeyChanged(false, panel: .paper, front: second), nil)
    }

    test("Settings in front keeps the panel of the last app") {
        var tracker = FrontAppTracker(ownPID: 1)
        let mail = FrontApp(pid: 4, name: "Mail", bundleID: "com.apple.mail")
        _ = tracker.appActivated(mail)
        _ = tracker.writeKeyChanged(true, panel: .paper, front: nil)
        expectEqual(
            tracker.writeKeyChanged(false, panel: .paper, front: FrontApp(pid: 1, name: nil, bundleID: nil)), nil)
    }
}

private func keyDefinition(_ id: String) -> KeyDefinition {
    for row in KeyboardLayout.rows {
        if let match = row.keys.first(where: { $0.id == id }) { return match }
    }
    fatalError("no key \(id)")
}

// MARK: - Panel placement

@MainActor
private func placementTests() {
    let screen = CGRect(x: 0, y: 0, width: 3000, height: 1600)
    let keys = CGRect(x: 1000, y: 24, width: 1000, height: 400)
    let panel = CGSize(width: 174, height: 340)

    test("Text sits at the right of the keys, and System and My Panel at the left") {
        let frames = PanelPlacement.defaultFrames(
            keys: keys, sizes: [.text: panel, .system: panel, .mine: panel])
        let text = try expectValue(frames[.text])
        let system = try expectValue(frames[.system])
        let mine = try expectValue(frames[.mine])
        expect(text.minX > keys.maxX)
        expect(system.maxX < keys.minX)
        expect(mine.maxX < system.minX)
        for frame in [text, system, mine] { expectEqual(frame.maxY, keys.maxY, "the tops line up with the keys") }
    }

    test("Type mode shows each shortcut panel, Phrases among them") {
        expectEqual(Set(DetachedPanel.allCases), [.text, .system, .mine, .phrases])
        expect(DetachedPanel.isShown(in: .type))
    }

    test("arranging puts Phrases at the far left, past System and My Panel") {
        let sizes: [DetachedPanel: CGSize] = [.text: panel, .system: panel, .mine: panel, .phrases: panel]
        let frames = PanelPlacement.arrangedFrames(keys: keys, sizes: sizes, screen: screen)
        let phrases = try expectValue(frames[.phrases])
        let system = try expectValue(frames[.system])
        let mine = try expectValue(frames[.mine])
        expectEqual(system.maxX, keys.minX - Metrics.Detached.gap)
        expect(phrases.maxX < mine.minX, "Phrases goes out past My Panel")
        expect(phrases.maxX < system.minX, "Phrases goes out past System")
        expectEqual(phrases.maxY, keys.maxY)
    }

    test("the shortcut panels show in Type mode and hide in Talk mode") {
        expect(DetachedPanel.isShown(in: .type))
        expect(!DetachedPanel.isShown(in: .talk))
    }

    test("arranging puts the panels around the keys where the keyboard is now") {
        let moved = keys.offsetBy(dx: -400, dy: 300)
        let sizes: [DetachedPanel: CGSize] = [.text: panel, .system: panel, .mine: panel]
        let frames = PanelPlacement.arrangedFrames(keys: moved, sizes: sizes, screen: screen)
        expectEqual(frames, PanelPlacement.defaultFrames(keys: moved, sizes: sizes))
    }

    test("arranging keeps every panel on the screen") {
        let sizes: [DetachedPanel: CGSize] = [.text: panel, .system: panel, .mine: panel]
        let atRight = CGRect(x: 1900, y: 1300, width: 1000, height: 400)
        let right = PanelPlacement.arrangedFrames(keys: atRight, sizes: sizes, screen: screen)
        for frame in right.values { expect(screen.contains(frame), "\(frame) is off the screen") }
        let atLeft = CGRect(x: 50, y: 24, width: 1000, height: 400)
        let left = PanelPlacement.arrangedFrames(keys: atLeft, sizes: sizes, screen: screen)
        for frame in left.values { expect(screen.contains(frame), "\(frame) is off the screen") }
    }

    test("the group of keys and panels is centred on the screen") {
        let sizes: [DetachedPanel: CGSize] = [.text: panel, .system: panel, .mine: panel]
        let origin = PanelPlacement.keysOrigin(
            keysSize: keys.size, panels: sizes, in: screen, rightInset: 0, margin: 24)
        let placed = CGRect(origin: origin, size: keys.size)
        let group = PanelPlacement.defaultFrames(keys: placed, sizes: sizes).values.reduce(placed) { $0.union($1) }
        expect(abs(group.midX - screen.midX) < 1, "the group is centred: \(group)")
        expectEqual(origin.y, 24)
    }

    test("a saved frame on no screen gives way to the default") {
        let saved = CGRect(x: 9000, y: 9000, width: 174, height: 340)
        expect(!PanelPlacement.isVisible(saved, on: [screen]))
        expect(PanelPlacement.isVisible(CGRect(x: 100, y: 100, width: 174, height: 340), on: [screen]))
    }

    test("the keyboard window keeps the place where the user put it") {
        let defaults = freshDefaults()
        let position = KeyboardPosition(defaults: defaults)
        expectEqual(position.saved, nil)
        position.saved = CGPoint(x: 300, y: 200)
        expectEqual(KeyboardPosition(defaults: defaults).saved, CGPoint(x: 300, y: 200))
    }

    test("a saved place on no screen gives way to the default place") {
        let size = CGSize(width: 1300, height: 600)
        let fallback = CGPoint(x: 10, y: 24)
        expectEqual(
            KeyboardPosition.origin(saved: CGPoint(x: 300, y: 200), size: size, screens: [screen], fallback: fallback),
            CGPoint(x: 300, y: 200))
        expectEqual(
            KeyboardPosition.origin(saved: CGPoint(x: 9000, y: 200), size: size, screens: [screen], fallback: fallback),
            fallback)
        expectEqual(KeyboardPosition.origin(saved: nil, size: size, screens: [screen], fallback: fallback), fallback)
    }

    test("a change of mode keeps the keys in place") {
        let window = CGPoint(x: 100, y: 50)
        for (from, to) in [(KeyboardMode.type, KeyboardMode.talk), (.talk, .type)] {
            let saved = KeyboardPosition.typeOrigin(of: window, in: from)
            let moved = KeyboardPosition.windowOrigin(saved, in: to)
            expectEqual(
                KeyboardPosition.keysOrigin(ofWindow: moved, in: to),
                KeyboardPosition.keysOrigin(ofWindow: window, in: from), "\(from) to \(to)")
        }
    }

    test("a keyboard window that grows past the screen moves back onto it") {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let grown = CGSize(width: 1400, height: 500)
        let origin = KeyboardPosition.onScreen(CGPoint(x: 215, y: 24), size: grown, in: screen)
        expect(screen.contains(CGRect(origin: origin, size: grown)), "the window is on the screen")
        let fits = CGPoint(x: 20, y: 24)
        expectEqual(KeyboardPosition.onScreen(fits, size: grown, in: screen), fits, "a window that fits stays")
    }

    test("the first window of the keyboard puts the keys at the place of the keys") {
        let keys = CGPoint(x: 400, y: 24)
        let window = KeyboardPosition.typeWindowOrigin(forKeys: keys)
        expectEqual(KeyboardPosition.keysOrigin(ofWindow: window, in: .type), keys)
    }

    test("in a scaled keyboard window the keys sit at the scaled inset, and a change of mode keeps them in place") {
        let window = CGPoint(x: 100, y: 50)
        let scale: CGFloat = 88.0 / 48
        expectEqual(
            KeyboardPosition.keysOrigin(ofWindow: window, in: .type, scale: scale).x,
            window.x + KeyboardPosition.cardInset(.type) * scale)
        let keys = CGPoint(x: 400, y: 24)
        expectEqual(
            KeyboardPosition.keysOrigin(
                ofWindow: KeyboardPosition.typeWindowOrigin(forKeys: keys, scale: scale), in: .type, scale: scale),
            keys)
        let talk = KeyboardPosition.windowOrigin(window, in: .talk, scale: scale)
        expectEqual(
            KeyboardPosition.keysOrigin(ofWindow: talk, in: .talk, scale: scale),
            KeyboardPosition.keysOrigin(ofWindow: window, in: .type, scale: scale))
        expectEqual(KeyboardPosition.typeOrigin(of: talk, in: .talk, scale: scale), window)
    }
}

// MARK: - The session

@MainActor
private struct SessionParts {
    let session: KeyboardSession
    let controller: KeyboardController
    let sink: RecordingSink
    let voice: FakeEngine
    let userPanel: UserPanelStore?
    let clock: FakeClock
    let reader: FakeFrontAppReader
    let write: FakeWrite
    let completer: FakeCompleter
    let pasteboard: MemoryPasteboard
    let clipboard: ClipboardHistory
    let history: SentenceHistory
    let database: KeyboardDatabase
    let privateTexts: MemoryPrivateTexts
}

@MainActor
private func makeSession(
    userPanel: Result<UserPanelStore, any Error>? = nil,
    voiceHolds: Bool = false,
    predictor: any SentencePredicting = FakePredictor(),
    pasteboard: MemoryPasteboard = MemoryPasteboard(),
    privateTexts: MemoryPrivateTexts = MemoryPrivateTexts()
) throws -> SessionParts {
    let (controller, sink) = try makeController(privateTexts: privateTexts)
    let defaults = freshDefaults()
    let voice = FakeEngine()
    voice.holds = voiceHolds
    let speaker = Speaker(
        settings: VoiceSettingsStore(defaults: defaults), system: voice, elevenLabs: FakeEngine())
    let completer = FakeCompleter()
    let database = try KeyboardDatabase(path: ":memory:")
    let history = SentenceHistory(database: database, defaults: defaults)
    let engine = PredictionEngine(
        predictor: predictor, completer: completer, delay: .zero,
        defaults: defaults, history: history)
    let store =
        userPanel
        ?? Result {
            try UserPanelStore(database: database, defaults: defaults, privateTexts: privateTexts)
        }
    let clock = FakeClock()
    let clipboard = ClipboardHistory(database: database, defaults: defaults)
    let reader = FakeFrontAppReader()
    let write = FakeWrite()
    let session = KeyboardSession(
        controller: controller, predictions: engine, speaker: speaker, userPanel: store,
        userPanelUsage: UsageStore(database: database),
        shortcutUsage: UsageStore(database: database, table: .shortcuts), reader: reader, write: write,
        inputBar: InputBarVisibility(scheduler: clock, hideDelay: 0.25),
        clipboard: clipboard, pasteboard: pasteboard, scheduler: clock)
    return SessionParts(
        session: session, controller: controller, sink: sink, voice: voice,
        userPanel: try? store.get(), clock: clock, reader: reader, write: write, completer: completer,
        pasteboard: pasteboard, clipboard: clipboard, history: history,
        database: database, privateTexts: privateTexts)
}

@MainActor
private final class FakeFrontAppReader: FrontAppReading {
    var menu: [AppShortcut] = []
    var screens: [pid_t: ScreenContext] = [:]
    private(set) var menuReads: [pid_t] = []
    private(set) var screenReads: [pid_t] = []

    func menuShortcuts(pid: pid_t) -> [AppShortcut] {
        menuReads.append(pid)
        return menu
    }

    func screenContext(app: FrontApp) async -> ScreenContext? {
        screenReads.append(app.pid)
        return screens[app.pid]
    }
}

@MainActor
private final class FakeWrite: WriteReading, TextInserting {
    var caret = EditorCaret(text: "", caret: 0, length: 0)
    private(set) var replaced: [(typed: String, text: String)] = []

    func replace(_ typed: String, beforeCaretWith text: String) -> Bool {
        replaced.append((typed, text))
        return true
    }
}

@MainActor
private func passScreenDelay(_ parts: SessionParts) async {
    parts.clock.advance(to: parts.clock.now + KeyboardSession.screenReadDelay)
    await parts.session.settle()
}

@MainActor
private func userTypes(_ text: String, in parts: SessionParts) async throws {
    parts.controller.focusChanged(to: field("", caret: 0))
    await parts.session.settle()
    parts.controller.focusChanged(to: field(text, caret: text.utf16.count))
    await parts.session.settle()
}

@MainActor
private func shortcutTests() async {
    let copy = AppShortcut(name: "Show Notes", shortcut: Shortcut(modifiers: .command, key: .character("1")))
    let lock = AppShortcut(
        name: "Lock Notes", shortcut: Shortcut(modifiers: [.control, .option], key: .character("l")))
    let commandKey = KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "command-left" }!

    func makeParts() throws -> SessionParts {
        let parts = try makeSession()
        parts.reader.menu = [copy, lock]
        parts.session.appActivated(notes)
        return parts
    }

    await asyncTest("with no text field in focus, the place of the bar shows the shortcuts of the menu") {
        let parts = try makeParts()
        parts.controller.focusChanged(to: focus("AXButton"))
        await parts.session.settle()
        expectEqual(parts.session.shortcuts, [copy, lock])
    }

    await asyncTest("clicking Shift, Control, or Option with no text field focused filters the ShortcutBar") {
        let parts = try makeSession()
        let plainCmd = AppShortcut(name: "Show Notes", shortcut: Shortcut(modifiers: .command, key: .character("1")))
        let shiftCmd = AppShortcut(name: "New Folder", shortcut: Shortcut(modifiers: [.shift, .command], key: .character("n")))
        let optCmd = AppShortcut(name: "Inspector", shortcut: Shortcut(modifiers: [.option, .command], key: .character("i")))
        let ctrlOpt = AppShortcut(name: "Lock Notes", shortcut: Shortcut(modifiers: [.control, .option], key: .character("l")))
        parts.reader.menu = [plainCmd, shiftCmd, optCmd, ctrlOpt]
        parts.session.appActivated(notes)
        parts.controller.focusChanged(to: focus("AXButton"))
        await parts.session.settle()
        expectEqual(parts.session.shortcuts, [plainCmd, shiftCmd, optCmd, ctrlOpt])

        let shiftKey = KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "shift-left" }!
        let optionKey = KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "option-left" }!
        let controlKey = KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "control-left" }!

        // Shift filters to Shift shortcuts.
        parts.controller.press(shiftKey)
        await parts.session.settle()
        expectEqual(parts.session.shortcuts, [shiftCmd])
        // Unlock Shift (second tap locks, third clears).
        parts.controller.press(shiftKey)
        parts.controller.press(shiftKey)

        // Option filters to Option shortcuts.
        parts.controller.press(optionKey)
        await parts.session.settle()
        expectEqual(parts.session.shortcuts, [optCmd, ctrlOpt])

        // Adding Control narrows to Control+Option shortcuts.
        parts.controller.press(controlKey)
        await parts.session.settle()
        expectEqual(parts.session.shortcuts, [ctrlOpt])
    }

    await asyncTest("the place of the bar leaves out the shortcuts of the keypads and the clipboard buttons") {
        let parts = try makeSession()
        let undo = AppShortcut(name: "Undo", shortcut: Shortcut(modifiers: .command, key: .character("z")))
        let paste = AppShortcut(name: "Paste", shortcut: ClipboardShortcut.paste)
        let lineEnd = AppShortcut(name: "End of Line", shortcut: Shortcut(modifiers: .command, key: .virtual(.right)))
        parts.reader.menu = [undo, copy, paste, lineEnd, lock]
        parts.session.appActivated(notes)
        parts.controller.focusChanged(to: focus("AXButton"))
        await parts.session.settle()
        expectEqual(parts.session.shortcuts, [copy, lock])
    }

    await asyncTest("a press puts the shortcuts that the user presses most first at once") {
        let parts = try makeParts()
        parts.controller.focusChanged(to: focus("AXButton"))
        await parts.session.settle()
        parts.session.pressShortcut(lock)
        await parts.session.settle()
        expectEqual(parts.session.shortcuts, [lock, copy])

        parts.session.appActivated(FrontApp(pid: 4, name: "Mail", bundleID: "com.apple.mail"))
        parts.session.appActivated(notes)
        parts.controller.focusChanged(to: focus("AXButton"))
        await parts.session.settle()
        expectEqual(parts.session.shortcuts, [lock, copy])
    }

    await asyncTest("the presses in one app do not order the shortcuts of another app") {
        let parts = try makeParts()
        parts.session.pressShortcut(lock)
        parts.session.appActivated(FrontApp(pid: 4, name: "Mail", bundleID: "com.apple.mail"))
        parts.controller.focusChanged(to: focus("AXButton"))
        await parts.session.settle()
        expectEqual(parts.session.shortcuts, [copy, lock])
    }

    await asyncTest("a text field shows the predictions, not the shortcuts") {
        let parts = try makeParts()
        parts.controller.focusChanged(to: field("Hi", caret: 2))
        await parts.session.settle()
        expect(parts.session.shortcuts.isEmpty)
    }

    await asyncTest("a latched Command shows the Command shortcuts, and a press presses the chord and ends the latch") {
        let parts = try makeParts()
        parts.controller.focusChanged(to: field("Hi", caret: 2))
        parts.controller.press(commandKey)
        await parts.session.settle()
        let shortcuts = parts.session.shortcuts
        expect(!shortcuts.isEmpty)
        expect(shortcuts.allSatisfy { $0.shortcut.modifiers.contains(.command) })
        expect(!shortcuts.contains(lock))

        let posted = parts.sink.posted.count
        parts.session.pressShortcut(copy)
        await parts.session.settle()
        expect(parts.sink.posted.count > posted, "the chord goes to the app")
        expect(parts.controller.modifiers.active.isEmpty)
        expect(parts.session.shortcuts.isEmpty)
    }

    await asyncTest("Talk mode shows no shortcuts") {
        let parts = try makeParts()
        parts.controller.mode = .talk
        parts.controller.press(commandKey)
        await parts.session.settle()
        expect(parts.session.shortcuts.isEmpty)
    }

    await asyncTest("a held Command on the hardware keyboard shows the shortcuts after the hold delay") {
        let parts = try makeParts()
        parts.controller.focusChanged(to: field("Hi", caret: 2))
        parts.controller.macModifiersChanged(.command)
        await parts.session.settle()
        expect(parts.session.shortcuts.isEmpty, "a quick chord does not make the stack blink")
        parts.clock.advance(to: KeyboardSession.modifierHoldDelay)
        await parts.session.settle()
        expect(parts.session.shortcuts.contains(copy))
        parts.controller.macModifiersChanged([])
        await parts.session.settle()
        expect(parts.session.shortcuts.isEmpty, "the release hides the shortcuts at once")
    }

    await asyncTest("a quick hardware chord shows no shortcuts") {
        let parts = try makeParts()
        parts.controller.focusChanged(to: field("Hi", caret: 2))
        parts.controller.macModifiersChanged(.command)
        parts.controller.macModifiersChanged([])
        parts.clock.advance(to: 1)
        await parts.session.settle()
        expect(parts.session.shortcuts.isEmpty)
    }

    await asyncTest("the keyboard reads the menu bar one time for each app") {
        let parts = try makeSession()
        parts.reader.menu = [copy]
        parts.session.appActivated(notes)
        parts.controller.focusChanged(to: focus("AXButton"))
        await parts.session.settle()
        parts.controller.focusChanged(to: focus("AXGroup"))
        await parts.session.settle()
        expectEqual(parts.reader.menuReads, [notes.pid])
        parts.session.appActivated(messages)
        await parts.session.settle()
        expectEqual(parts.reader.menuReads, [notes.pid, messages.pid])
    }
}

@MainActor
private func sessionTests() async {
    await asyncTest("the session shows the bar for a text field and hides it after the delay") {
        let parts = try makeSession()
        let bar = parts.session.inputBar
        expect(!bar.isVisible, "nothing has focus at launch")
        parts.controller.focusChanged(to: field("", caret: 0))
        expect(bar.isVisible)
        parts.controller.focusChanged(to: focus("AXButton"))
        expect(bar.isVisible)
        parts.clock.advance(to: 0.25)
        expect(!bar.isVisible)
    }

    await asyncTest("the session shows the echo and hides it when Return empties it") {
        let parts = try makeSession()
        let bar = parts.session.inputBar
        parts.controller.press(KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "key-a" }!)
        expect(bar.isVisible)
        parts.controller.press(KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "return" }!)
        parts.clock.advance(to: 0.25)
        expect(!bar.isVisible)
    }

    await asyncTest("the session shows the bar in Talk mode and in the Write window") {
        let parts = try makeSession()
        let bar = parts.session.inputBar
        parts.controller.mode = .talk
        expect(bar.isVisible)
        parts.controller.mode = .type
        parts.clock.advance(to: 0.25)
        expect(!bar.isVisible)
        parts.session.writeKeyChanged(true, panel: .paper, front: nil)
        expect(bar.isVisible)
        parts.session.appActivated(FrontApp(pid: 14, name: "Finder", bundleID: "com.apple.finder"))
        parts.clock.advance(to: 0.5)
        expect(!bar.isVisible)
    }

    await asyncTest("the input of the controller feeds the word row") {
        let parts = try makeSession()
        parts.controller.focusChanged(to: field("I would like a cu", caret: 17))
        await parts.session.settle()
        expectEqual(parts.session.predictions.words.map(\.word), ["cup"])
    }

    await asyncTest("a picked correction deletes the typed word, then types the new word") {
        let parts = try makeSession()
        parts.controller.focusChanged(to: field("I recieve", caret: 9))
        await parts.session.settle()
        parts.session.pickWord(parts.session.predictions.words[0])
        let deletes = parts.sink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(deletes.count, 7)
        expectEqual(parts.sink.typed, ["receive "])
    }

    await asyncTest("in Talk mode, a picked correction replaces the typed word in the bar") {
        let parts = try makeSession()
        parts.controller.mode = .talk
        parts.controller.talk.type("I recieve")
        await parts.session.settle()
        guard let fix = parts.session.predictions.words.first else { return expect(false, "no word") }
        parts.session.pickWord(fix)
        expectEqual(parts.controller.talk.text, "I receive ")
        expect(parts.sink.posted.isEmpty, "Talk mode sends no key")
    }

    await asyncTest("with an input client, a picked correction replaces the word in one edit and sends no key") {
        let parts = try makeSession()
        let client = MemoryInputClient("I recieve")
        parts.session.inserter = InputClientInserter(client: { client })
        parts.controller.focusChanged(to: field("I recieve", caret: 9))
        await parts.session.settle()
        parts.session.pickWord(parts.session.predictions.words[0])
        expectEqual(client.text, "I receive ")
        expect(parts.sink.posted.isEmpty, "no key")
        expect(parts.sink.typed.isEmpty, "no typed text")
    }

    await asyncTest("with an input client, a picked completion puts in the whole word") {
        let parts = try makeSession()
        let client = MemoryInputClient("I would like a cu")
        parts.session.inserter = InputClientInserter(client: { client })
        parts.controller.focusChanged(to: field("I would like a cu", caret: 17))
        await parts.session.settle()
        parts.session.pickWord(parts.session.predictions.words[0])
        expectEqual(client.text, "I would like a cup ")
    }

    await asyncTest("when the input client does not hold the typed word, the pick falls back to keys") {
        let parts = try makeSession()
        let client = MemoryInputClient("something else")
        parts.session.inserter = InputClientInserter(client: { client })
        parts.controller.focusChanged(to: field("I would like a cu", caret: 17))
        await parts.session.settle()
        parts.session.pickWord(parts.session.predictions.words[0])
        expectEqual(client.text, "something else")
        expectEqual(parts.sink.typed, ["p "])
    }

    await asyncTest("while Write is in front, a picked word goes into Write in one edit and sends no key") {
        let parts = try makeSession()
        let client = MemoryInputClient("other app")
        parts.session.inserter = InputClientInserter(client: { client })
        parts.write.caret = EditorCaret(text: "I would like a cu", caret: 17, length: 0)
        parts.session.writeKeyChanged(true, panel: .paper, front: nil)
        await parts.session.settle()
        parts.session.pickWord(parts.session.predictions.words[0])
        expectEqual(parts.write.replaced.map(\.typed), ["cu"])
        expectEqual(client.text, "other app", "the app behind gets nothing")
        expect(parts.sink.posted.isEmpty, "no key")
        expect(parts.sink.typed.isEmpty, "no typed text")
    }

    await asyncTest("a comma after a picked word replaces the space of the word") {
        let parts = try makeSession()
        parts.controller.typingAids = TypingAids()
        parts.controller.focusChanged(to: field("I would like a cu", caret: 17))
        await parts.session.settle()
        parts.session.pickWord(parts.session.predictions.words[0])
        parts.controller.focusChanged(to: field("I would like a cup ", caret: 19))
        parts.sink.reset()
        parts.controller.press(KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "key-," }!)
        let deletes = parts.sink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(deletes.count, 1)
        expectEqual(parts.sink.typed, [",", " "])
    }

    await asyncTest("Wait 5 completes to Wait 5pm without doubling 5, and keeps suggestion spaces before digits") {
        let defaults = freshDefaults()
        let database = try KeyboardDatabase(path: ":memory:")
        let (controller, sink) = try makeController()
        controller.typingAids = TypingAids()
        let session = KeyboardSession(
            controller: controller,
            predictions: PredictionEngine(
                predictor: FakePredictor(),
                completer: CandidateCompleter(language: { "en" }),
                delay: .zero,
                defaults: defaults),
            speaker: Speaker(settings: VoiceSettingsStore(defaults: defaults), system: FakeEngine(), elevenLabs: FakeEngine()),
            userPanel: Result { try UserPanelStore(database: database, defaults: defaults, privateTexts: MemoryPrivateTexts()) },
            userPanelUsage: UsageStore(database: database),
            shortcutUsage: UsageStore(database: database, table: .shortcuts),
            reader: FakeFrontAppReader(),
            write: FakeWrite(),
            clipboard: ClipboardHistory(database: database, defaults: defaults),
            pasteboard: MemoryPasteboard())

        // 1. InputClientInserter path: "Wait 5" -> "Wait 5pm " (never "Wait 55pm "), and optimistic state syncs before AX refresh.
        let client = MemoryInputClient("Wait 5")
        session.inserter = InputClientInserter(client: { client })
        controller.focusChanged(to: field("Wait 5", caret: 6))
        await session.settle()
        let pm = try expectValue(
            session.predictions.words.first { $0.word == "5pm" } ?? session.predictions.words.first)
        session.pickWord(pm)
        expectEqual(client.text, "Wait \(pm.word) ")
        // Immediately pressing "," before focusChanged deletes the suggestion space.
        sink.reset()
        controller.press(KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "key-," }!)
        let commaDeletes = sink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(commaDeletes.count, 1, "optimistic suggestion space removed before AX refresh")

        // 2. Keystroke fallback path: "Wait 5" -> types only the suffix ("pm "), never "5pm " after "5".
        session.inserter = nil
        session.focusMoved()
        controller.focusChanged(to: field("Wait 5", caret: 6))
        await session.settle()
        let fallbackPM = try expectValue(
            session.predictions.words.first { $0.word == "5pm" } ?? session.predictions.words.first)
        sink.reset()
        session.pickWord(fallbackPM)
        expectEqual(sink.typed, [String(fallbackPM.word.dropFirst()) + " "])

        // 3. Picking a word ("Wait") and then typing a digit ("1") keeps the suggestion space ("Wait 1").
        session.focusMoved()
        let waitClient = MemoryInputClient("Wai")
        session.inserter = InputClientInserter(client: { waitClient })
        controller.focusChanged(to: field("Wai", caret: 3))
        await session.settle()
        let waitWord = try expectValue(
            session.predictions.words.first { $0.word.lowercased() == "wait" } ?? session.predictions.words.first)
        session.pickWord(waitWord)
        expectEqual(waitClient.text, "\(waitWord.word) ")
        sink.reset()
        controller.press(KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "key-1" }!)
        let digitDeletes = sink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(digitDeletes.count, 0, "digit after picked word keeps suggestion space")
    }

    await asyncTest("VS Code, search fields, combo boxes, and autoCapital off suppress first-word candidate capitalization") {
        let defaults = freshDefaults()
        let database = try KeyboardDatabase(path: ":memory:")
        let (controller, _) = try makeController()
        controller.typingAids = TypingAids()
        let session = KeyboardSession(
            controller: controller,
            predictions: PredictionEngine(
                predictor: FakePredictor(),
                completer: CandidateCompleter(language: { "en" }),
                delay: .zero,
                defaults: defaults),
            speaker: Speaker(settings: VoiceSettingsStore(defaults: defaults), system: FakeEngine(), elevenLabs: FakeEngine()),
            userPanel: Result { try UserPanelStore(database: database, defaults: defaults, privateTexts: MemoryPrivateTexts()) },
            userPanelUsage: UsageStore(database: database),
            shortcutUsage: UsageStore(database: database, table: .shortcuts),
            reader: FakeFrontAppReader(),
            write: FakeWrite(),
            clipboard: ClipboardHistory(database: database, defaults: defaults),
            pasteboard: MemoryPasteboard())

        // Normal AXTextArea capitalizes first word.
        controller.focusChanged(to: field("hel", caret: 3))
        await session.settle()
        expect(session.predictions.words.contains { $0.word == "Hello" }, "normal field capitalizes")

        let suppressedFields = [
            FocusedField(
                appName: "Code", bundleIdentifier: "com.microsoft.VSCode", role: "AXTextArea",
                isEditable: true, isSecure: false, text: "hel", selection: NSRange(location: 3, length: 0)),
            FocusedField(
                appName: "Safari", role: "AXSearchField",
                isEditable: true, isSecure: false, text: "hel", selection: NSRange(location: 3, length: 0)),
            FocusedField(
                appName: "Safari", role: "AXComboBox",
                isEditable: true, isSecure: false, text: "hel", selection: NSRange(location: 3, length: 0)),
        ]
        for target in suppressedFields {
            session.focusMoved()
            controller.focusChanged(to: target)
            await session.settle()
            expect(session.predictions.words.contains { $0.word == "hello" }, "\(target.role) \(target.bundleIdentifier ?? "")")
            expect(!session.predictions.words.contains { $0.word == "Hello" }, "\(target.role) suppresses Hello")
        }

        session.focusMoved()
        controller.focusChanged(to: field("hel", caret: 3))
        controller.typingAids.autoCapital = false
        await session.settle()
        expect(session.predictions.words.contains { $0.word == "hello" }, "autoCapital false suppresses Hello")
    }

    await asyncTest("Shift, auto-Shift, Caps Lock, and all-caps partial words update the word row casing") {
        let parts = try makeSession()
        parts.controller.typingAids = TypingAids()
        let shift = KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "shift-left" }!
        let caps = KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "capslock" }!
        let period = KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "key-." }!

        parts.controller.focusChanged(to: field("I would like a cu", caret: 17))
        await parts.session.settle()
        expectEqual(parts.session.predictions.words.map(\.word), ["cup"])

        // Latched Shift capitalizes candidates.
        parts.controller.press(shift)
        await parts.session.settle()
        expectEqual(parts.session.predictions.words.map(\.word), ["Cup"])

        // Caps Lock uppercases candidates, and turning Caps Lock off restores lowercase.
        parts.controller.press(caps)
        await parts.session.settle()
        expectEqual(parts.session.predictions.words.map(\.word), ["CUP"])
        parts.controller.press(caps)
        // Clear the manual Shift latch that remained under Caps Lock: tap Shift twice (lock then unlock).
        parts.controller.press(shift)
        parts.controller.press(shift)
        await parts.session.settle()
        expectEqual(parts.session.predictions.words.map(\.word), ["cup"])

        // >=2-letter all-caps partial word uppercases candidates even without Caps Lock.
        parts.controller.focusChanged(to: field("I would like a CU", caret: 17))
        await parts.session.settle()
        expectEqual(parts.session.predictions.words.map(\.word), ["CUP"])

        // Auto-Shift after typing "." capitalizes candidates.
        parts.session.focusMoved()
        parts.controller.focusChanged(to: field("Hi", caret: 2))
        parts.controller.press(period)
        expect(parts.controller.modifiers.isAutoShifted)
        parts.controller.focusChanged(to: field("Hi. cu", caret: 6))
        await parts.session.settle()
        expectEqual(parts.session.predictions.words.map(\.word), ["Cup"])
    }

    await asyncTest("Return on the keys records the picked word") {
        let parts = try makeSession()
        parts.controller.focusChanged(to: field("I would like a cu", caret: 17))
        await parts.session.settle()
        parts.session.pickWord(parts.session.predictions.words[0])
        expectEqual(parts.sink.typed, ["p "])
        parts.controller.focusChanged(to: field("I would like a cup ", caret: 19))
        await parts.session.settle()
        parts.controller.press(KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "return" }!)
        expectEqual(parts.completer.responses, ["accepted cup"])
    }

    await asyncTest("Return on the keys keeps the sentences of the field, and the Write window keeps none") {
        let parts = try makeSession()
        let returnKey = KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "return" }!
        try await userTypes("See you soon.", in: parts)
        parts.controller.press(returnKey)
        expectEqual(parts.history.matches(for: "See"), ["See you soon."])

        parts.session.writeKeyChanged(true, panel: .paper, front: nil)
        try await userTypes("My diary.", in: parts)
        parts.controller.press(returnKey)
        expectEqual(parts.history.count, 1)
    }

    await asyncTest("the history rows of a typed field reach the stack") {
        let parts = try makeSession()
        parts.history.record("See you soon.")
        try await userTypes("See y", in: parts)
        expectEqual(parts.session.predictions.historyRows.map(\.?.prediction), ["See you soon."])
    }

    await asyncTest("a press on a phrase in Type mode speaks it, and the text of the field does not change") {
        let parts = try makeSession()
        try await userTypes("I am on my way", in: parts)
        let input = parts.controller.input
        let thanks = try Phrases.bundled().buttons.first { $0.action == .text("Thanks") }
        parts.session.speakPhrase(try expectValue(thanks).action)
        await parts.session.settle()
        expectEqual(parts.voice.spoken, ["Thanks"])
        expectEqual(parts.sink.typed, [])
        expectEqual(parts.controller.input, input)
        expectEqual(parts.controller.mode, .type)
    }

    await asyncTest("Speak in Talk mode records the picked word") {
        let parts = try makeSession()
        parts.controller.mode = .talk
        parts.controller.talk.type("a cu")
        await parts.session.settle()
        parts.session.pickWord(parts.session.predictions.words[0])
        await parts.session.settle()
        parts.session.speakPressed()
        expectEqual(parts.completer.responses, ["accepted cup"])
    }

    await asyncTest("Speak in Talk mode keeps each sentence of the line in the sentence table") {
        let parts = try makeSession()
        parts.controller.mode = .talk
        parts.controller.talk.type("I am thirsty. Can I have some water?")
        await parts.session.settle()
        parts.session.speakPressed()
        let rows = try parts.database.query("SELECT text, uses FROM sentence ORDER BY id")
        expectEqual(rows.map { $0[0].text }, ["I am thirsty.", "Can I have some water?"])
        expectEqual(rows.map { $0[1].int }, [1, 1])
        expectEqual(parts.history.count, 2)
    }

    await asyncTest("a new field forgets the picked words") {
        let parts = try makeSession()
        parts.controller.focusChanged(to: field("I would like a cu", caret: 17))
        await parts.session.settle()
        parts.session.pickWord(parts.session.predictions.words[0])
        parts.session.focusMoved()
        parts.controller.press(KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "return" }!)
        expectEqual(parts.completer.responses, [])
    }

    await asyncTest("the text on screen reaches the predictions in Type mode with the switch on") {
        let predictor = FakePredictor()
        let parts = try makeSession(predictor: predictor)
        let screen = ScreenContext(
            bundleID: "net.whatsapp.WhatsApp", appName: "WhatsApp", title: nil, field: nil, lines: ["Lunch?"])
        parts.reader.screens[whatsApp.pid] = screen
        parts.session.appActivated(whatsApp)
        try await userTypes("Yes ", in: parts)
        await passScreenDelay(parts)
        var last = await predictor.requests.last
        expect(last != nil && last?.screen == nil, "the switch is off")
        expectEqual(parts.reader.screenReads, [])

        parts.session.predictions.screenEnabled = true
        await passScreenDelay(parts)
        last = await predictor.requests.last
        expectEqual(last?.screen, screen)

        parts.controller.mode = .talk
        await parts.session.settle()
        parts.controller.talk.type("Hi ")
        await parts.session.settle()
        last = await predictor.requests.last
        expect(last?.screen == nil, "Talk mode sends no text from the screen")
    }

    await asyncTest("Type mode sends no Talk history, and Talk mode sends the last hour") {
        let predictor = FakePredictor()
        let parts = try makeSession(predictor: predictor)
        let said = parts.controller.talk.said
        said.add("Yesterday", at: Date().addingTimeInterval(-24 * 3600))
        said.add("Good morning", at: Date())
        try await userTypes("Hi ", in: parts)
        var last = await predictor.requests.last
        expectEqual(last?.said, [])

        parts.controller.mode = .talk
        await parts.session.settle()
        parts.controller.talk.type("Hi ")
        await parts.session.settle()
        last = await predictor.requests.last
        expectEqual(last?.said, ["Good morning"])
    }

    await asyncTest("a read from another app is dropped, and a new app clears the screen") {
        let predictor = FakePredictor()
        let parts = try makeSession(predictor: predictor)
        parts.session.predictions.screenEnabled = true
        parts.reader.screens[whatsApp.pid] = ScreenContext(
            bundleID: "net.whatsapp.WhatsApp", appName: "WhatsApp", title: nil, field: nil, lines: ["Lunch?"])
        parts.session.appActivated(whatsApp)
        try await userTypes("Yes ", in: parts)
        await passScreenDelay(parts)
        var last = await predictor.requests.last
        expect(last?.screen != nil, "the read of WhatsApp lands")

        parts.session.appActivated(notes)
        try await userTypes("Ye ", in: parts)
        await passScreenDelay(parts)
        last = await predictor.requests.last
        expect(last != nil && last?.screen == nil, "a new app clears the screen")

        parts.session.appActivated(whatsApp)
        parts.clock.advance(to: parts.clock.now + KeyboardSession.screenReadDelay)
        parts.session.appActivated(notes)
        try await userTypes("Y ", in: parts)
        last = await predictor.requests.last
        expect(last != nil && last?.screen == nil, "the read of an app that left the front is dropped")
    }

    await asyncTest("the keyboard reads the screen one time for each app switch") {
        let parts = try makeSession()
        parts.session.predictions.screenEnabled = true
        parts.session.appActivated(whatsApp)
        parts.session.focusMoved()
        await passScreenDelay(parts)
        expectEqual(parts.reader.screenReads, [whatsApp.pid])
    }

    await asyncTest("a focus move and a field that empties read the screen again") {
        let parts = try makeSession()
        parts.session.predictions.screenEnabled = true
        parts.session.appActivated(whatsApp)
        await passScreenDelay(parts)
        parts.session.focusChanged(to: field("Hi", caret: 2))
        await passScreenDelay(parts)
        expectEqual(parts.reader.screenReads.count, 1, "new text in the field reads nothing")
        parts.session.focusChanged(to: field("", caret: 0))
        await passScreenDelay(parts)
        expectEqual(parts.reader.screenReads.count, 2, "the field was sent")
        parts.session.focusMoved()
        await passScreenDelay(parts)
        expectEqual(parts.reader.screenReads.count, 3)
    }

    await asyncTest("the keyboard does not read the screen in Talk mode, in Write, for private text, or with the switch off") {
        let parts = try makeSession()
        parts.session.appActivated(whatsApp)
        await passScreenDelay(parts)
        expectEqual(parts.reader.screenReads, [], "the switch is off")

        parts.session.predictions.screenEnabled = true
        parts.controller.mode = .talk
        parts.session.appActivated(notes)
        await passScreenDelay(parts)
        expectEqual(parts.reader.screenReads, [], "Talk mode")

        parts.controller.mode = .type
        parts.session.writeKeyChanged(true, panel: .paper, front: nil)
        parts.session.focusMoved()
        await passScreenDelay(parts)
        expectEqual(parts.reader.screenReads, [], "Write")

        parts.session.predictions.screenEnabled = false
        parts.session.appActivated(whatsApp)
        await passScreenDelay(parts)
        parts.privateTexts.texts["home"] = "1 Main Street"
        parts.controller.perform(.privateText("home"))
        parts.session.predictions.screenEnabled = true
        await passScreenDelay(parts)
        expectEqual(parts.reader.screenReads, [], "private text")
    }

    await asyncTest("a password field and private text hide the text of the field") {
        let parts = try makeSession()
        parts.controller.focusChanged(to: field("Hello", caret: 5))
        expect(!parts.controller.hidesFieldText)
        parts.controller.focusChanged(to: focus("AXTextField", editable: true, secure: true))
        expect(parts.controller.hidesFieldText, "a password field")
        parts.controller.focusChanged(to: field("Hello", caret: 5))
        parts.privateTexts.texts["home"] = "1 Main Street"
        parts.controller.perform(.privateText("home"))
        expect(parts.controller.hidesFieldText, "private text")
    }

    await asyncTest("the keyboard does not read the screen for a password field") {
        let parts = try makeSession()
        parts.session.predictions.screenEnabled = true
        parts.session.appActivated(whatsApp)
        parts.session.focusChanged(to: focus("AXTextField", editable: true, secure: true))
        await passScreenDelay(parts)
        expectEqual(parts.reader.screenReads, [])
    }

    await asyncTest("a read that the password field refused leaves no text on screen for the next field") {
        let predictor = FakePredictor()
        let parts = try makeSession(predictor: predictor)
        parts.session.predictions.screenEnabled = true
        parts.reader.screens[whatsApp.pid] = ScreenContext(
            bundleID: "net.whatsapp.WhatsApp", appName: "WhatsApp", title: nil, field: nil, lines: ["Lunch?"])
        parts.session.appActivated(whatsApp)
        try await userTypes("Yes ", in: parts)
        await passScreenDelay(parts)
        var last = await predictor.requests.last
        expect(last?.screen != nil, "the read of WhatsApp lands")

        parts.session.focusChanged(to: focus("AXTextField", editable: true, secure: true))
        parts.session.focusMoved()
        await passScreenDelay(parts)
        try await userTypes("Sure ", in: parts)
        last = await predictor.requests.last
        expect(last != nil && last?.screen == nil, "the text on screen of the last field is gone")
    }

    await asyncTest("turning off the switch stops a read that waits") {
        let parts = try makeSession()
        parts.session.predictions.screenEnabled = true
        parts.session.appActivated(whatsApp)
        parts.session.predictions.screenEnabled = false
        await passScreenDelay(parts)
        expectEqual(parts.reader.screenReads, [])
    }

    await asyncTest("Talk mode feeds the predictions with the bar") {
        let parts = try makeSession()
        parts.controller.mode = .talk
        parts.controller.talk.type("a cu")
        await parts.session.settle()
        expectEqual(parts.session.predictions.words.map(\.word), ["cup"])
    }

    await asyncTest("private text turns off the predictions") {
        let parts = try makeSession()
        parts.controller.focusChanged(to: field("Hello", caret: 5))
        await parts.session.settle()
        parts.privateTexts.texts["home"] = "1 Main Street"
        parts.controller.perform(.privateText("home"))
        await parts.session.settle()
        expectEqual(parts.session.predictions.notice, .privateText)
    }

    await asyncTest("a prediction types into the app in Type mode") {
        let parts = try makeSession()
        parts.session.type("p of tea, ")
        expectEqual(parts.sink.typed, ["p of tea, "])
    }

    await asyncTest("a prediction types into the Talk bar in Talk mode") {
        let parts = try makeSession()
        parts.controller.mode = .talk
        parts.session.type("Hello")
        expectEqual(parts.controller.talk.text, "Hello")
        expect(parts.sink.typed.isEmpty)
    }

    await asyncTest("a focus update from another app is ignored while Write is in front") {
        let parts = try makeSession()
        parts.write.caret = EditorCaret(text: "Draft", caret: 5, length: 0)
        parts.session.writeKeyChanged(true, panel: .paper, front: nil)
        await parts.session.settle()
        parts.session.focusChanged(to: nil)
        expectEqual(parts.controller.input, .mirrored(text: "Draft", caret: 5, selectionLength: 0))
    }

    await asyncTest("Speak in Talk mode speaks the bar, and the bar empties when the speech ends") {
        let parts = try makeSession(voiceHolds: true)
        parts.controller.mode = .talk
        parts.controller.talk.type("Can we go")
        await parts.session.settle()
        parts.session.speakPressed()
        await parts.session.settle()
        expectEqual(parts.voice.spoken, ["Can we go"])
        expectEqual(parts.controller.talk.said.lines.map(\.text), ["Can we go"])
        parts.voice.finish()
        await parts.session.settle()
        expectEqual(parts.controller.talk.text, "")
        expectEqual(parts.session.speakMode, .off)
    }

    await asyncTest("Stop in Talk mode keeps the text in the bar") {
        let parts = try makeSession(voiceHolds: true)
        parts.controller.mode = .talk
        parts.controller.talk.type("Wait")
        await parts.session.settle()
        parts.session.speakPressed()
        await parts.session.settle()
        parts.session.speakPressed()
        await parts.session.settle()
        expectEqual(parts.controller.talk.text, "Wait")
        expectEqual(parts.session.speakMode, .speak)
    }

    await asyncTest("the Write window gets the Write panel, and another app gets none") {
        let parts = try makeSession()
        parts.session.writeKeyChanged(true, panel: .paper, front: nil)
        expectEqual(parts.session.writePanel, parts.controller.panels.write)
        expectEqual(parts.controller.frontmostAppName, "Write")
        parts.session.appActivated(notes)
        expectEqual(parts.session.writePanel, nil)
    }

    await asyncTest("the desk of Write gets the Documents panel and the caret") {
        let parts = try makeSession()
        parts.write.caret = EditorCaret(text: "gar", caret: 3, length: 0)
        parts.session.writeKeyChanged(true, panel: .desk, front: nil)
        expectEqual(parts.session.writePanel, parts.controller.panels.writeDocuments)
        await parts.session.settle()
        expectEqual(parts.controller.input, .mirrored(text: "gar", caret: 3, selectionLength: 0))
    }

    await asyncTest("the paragraph at the caret of Write becomes the focused field of the input bar") {
        let parts = try makeSession()
        parts.session.writeKeyChanged(true, panel: .paper, front: nil)
        parts.session.writeCaretMoved(EditorCaret(text: "Who checks it at ni", caret: 19, length: 0))
        let field = parts.controller.focusedField
        expect(field?.isEditable == true && field?.isSecure == false, "an editable text field")
        expectEqual(field?.appName, "Write")
        expectEqual(parts.controller.input, .mirrored(text: "Who checks it at ni", caret: 19, selectionLength: 0))
    }

    await asyncTest("a switch between the paper and the desk changes only the panel and the caret") {
        let parts = try makeSession()
        parts.session.writeKeyChanged(true, panel: .paper, front: nil)
        parts.session.writeCaretMoved(EditorCaret(text: "Dear", caret: 4, length: 0))
        parts.session.toggleHistory()
        parts.write.caret = EditorCaret(text: "gar", caret: 3, length: 0)
        parts.session.writePanelChanged(.desk)
        expect(parts.session.isHistoryOpen, "the history stays open")
        expectEqual(parts.session.writePanel, parts.controller.panels.writeDocuments)
        expectEqual(parts.controller.input, .mirrored(text: "gar", caret: 3, selectionLength: 0))
    }

    await asyncTest("the Write panel and the caret of Write change nothing while another app is in front") {
        let parts = try makeSession()
        parts.session.appActivated(notes)
        parts.controller.focusChanged(to: field("Hi", caret: 2))
        parts.session.writePanelChanged(.desk)
        parts.session.writeCaretMoved(EditorCaret(text: "gar", caret: 3, length: 0))
        expectEqual(parts.session.writePanel, nil)
        expectEqual(parts.controller.input, .mirrored(text: "Hi", caret: 2, selectionLength: 0))
    }

    test("the keyboard takes the key size of the settings") {
        let defaults = freshDefaults()
        let assembly = try KeyboardAssembly(
            sink: RecordingSink(), database: try KeyboardDatabase(path: ":memory:"),
            pasteboard: MemoryPasteboard(), reader: FakeFrontAppReader(),
            speaker: Speaker(settings: VoiceSettingsStore(defaults: defaults), system: FakeEngine(), elevenLabs: FakeEngine()),
            write: FakeWrite(), predictions: PredictionEngine(predictor: FakePredictor(), defaults: defaults),
            defaults: defaults, privateTexts: MemoryPrivateTexts())
        expectEqual(assembly.session.controller.keySize, .regular)
        assembly.settings.keySize = .large
        expectEqual(assembly.session.controller.keySize, .large)
    }

    await asyncTest("the assembly joins the keyboard to its sink, its database, its pasteboard, and Write") {
        let defaults = freshDefaults()
        let database = try KeyboardDatabase(path: ":memory:")
        let sink = RecordingSink()
        let pasteboard = MemoryPasteboard()
        pasteboard.copy("Hi")
        let write = FakeWrite()
        write.caret = EditorCaret(text: "the roses", caret: 9, length: 0)
        let voice = FakeEngine()
        let assembly = try KeyboardAssembly(
            sink: sink, database: database, pasteboard: pasteboard, reader: FakeFrontAppReader(),
            speaker: Speaker(settings: VoiceSettingsStore(defaults: defaults), system: voice, elevenLabs: FakeEngine()),
            write: write, predictions: PredictionEngine(predictor: FakePredictor(), defaults: defaults),
            defaults: defaults, privateTexts: MemoryPrivateTexts())
        let session = assembly.session
        expect(session.canPaste, "the session reads the pasteboard")
        expect(session.userPanel != nil, "My Panel reads the database")
        expectEqual(assembly.phrases, try Phrases.bundled())
        session.type("Hello")
        expectEqual(sink.typed, ["Hello"])
        session.writeKeyChanged(true, panel: .paper, front: nil)
        expectEqual(session.controller.input, .mirrored(text: "the roses", caret: 9, selectionLength: 0))
    }

    test("a private text that My Panel of the assembly saves types from the keyboard") {
        let defaults = freshDefaults()
        let sink = RecordingSink()
        let assembly = try KeyboardAssembly(
            sink: sink, database: try KeyboardDatabase(path: ":memory:"), pasteboard: MemoryPasteboard(),
            reader: FakeFrontAppReader(),
            speaker: Speaker(settings: VoiceSettingsStore(defaults: defaults), system: FakeEngine(), elevenLabs: FakeEngine()),
            write: FakeWrite(), predictions: PredictionEngine(predictor: FakePredictor(), defaults: defaults),
            defaults: defaults, privateTexts: MemoryPrivateTexts())
        let userPanel = try expectValue(assembly.session.userPanel)
        let id = try userPanel.add(NewButton(name: "Home", action: .text("1 Main Street")))
        expectEqual(userPanel.buttons.first?.action, .privateText(id))

        assembly.session.controller.perform(.privateText(id))
        expectEqual(sink.typed, ["1 Main Street"])
    }

    await asyncTest("the assembly keeps the style and the Return key of Talk mode in step with the settings") {
        let defaults = freshDefaults()
        let database = try KeyboardDatabase(path: ":memory:")
        let assembly = try KeyboardAssembly(
            sink: RecordingSink(), database: database, pasteboard: MemoryPasteboard(), reader: FakeFrontAppReader(),
            speaker: Speaker(settings: VoiceSettingsStore(defaults: defaults), system: FakeEngine(), elevenLabs: FakeEngine()),
            write: FakeWrite(), predictions: PredictionEngine(predictor: FakePredictor(), defaults: defaults),
            defaults: defaults, privateTexts: MemoryPrivateTexts())
        let controller = assembly.session.controller
        expectEqual(controller.style, .rainbow)
        expect(controller.talk.returnSpeaks)
        assembly.settings.style = .mono
        assembly.settings.returnSpeaksInTalk = false
        expectEqual(controller.style, .mono)
        expect(!controller.talk.returnSpeaks)
    }

    await asyncTest("the assembly keeps the typing aids in step with the settings") {
        let defaults = freshDefaults()
        let assembly = try KeyboardAssembly(
            sink: RecordingSink(), database: try KeyboardDatabase(path: ":memory:"), pasteboard: MemoryPasteboard(),
            reader: FakeFrontAppReader(),
            speaker: Speaker(settings: VoiceSettingsStore(defaults: defaults), system: FakeEngine(), elevenLabs: FakeEngine()),
            write: FakeWrite(),
            predictions: PredictionEngine(
                predictor: FakePredictor(), completer: CandidateCompleter(language: { "en" }), delay: .zero,
                defaults: defaults),
            defaults: defaults, privateTexts: MemoryPrivateTexts())
        let controller = assembly.session.controller
        expectEqual(controller.typingAids, TypingAids())
        assembly.session.focusChanged(to: field("hel", caret: 3))
        await assembly.session.settle()
        expect(assembly.session.predictions.words.contains { $0.word == "Hello" })

        assembly.settings.autoCapital = false
        assembly.settings.autoSpace = false
        assembly.settings.smartQuotes = false
        expectEqual(controller.typingAids, .off)
        await assembly.session.settle()
        expect(assembly.session.predictions.words.contains { $0.word == "hello" })
    }

    await asyncTest("Mine ranks its buttons again only when an app comes to the front") {
        let parts = try makeSession()
        let store = try expectValue(parts.userPanel)
        let save = Shortcut(modifiers: .command, key: .character("s"))
        let undo = Shortcut(modifiers: .command, key: .character("z"))
        try store.add(NewButton(name: "Save", action: .shortcut(save)))
        let undoID = try store.add(NewButton(name: "Undo", action: .shortcut(undo)))
        await parts.session.settle()
        expectEqual(parts.session.mineButtons.map(\.name), ["Save", "Undo"])

        let undoButton = store.buttons.first { $0.id == undoID }!
        parts.session.pressMine(undoButton)
        expect(!parts.sink.posted.isEmpty)
        expectEqual(parts.session.mineButtons.map(\.name), ["Save", "Undo"])

        parts.session.appActivated(notes)
        expectEqual(parts.session.mineButtons.map(\.name), ["Undo", "Save"])
    }

    await asyncTest("a broken row of My Panel shows an error that quotes no text of the user") {
        let database = memoryDatabase()
        try database.execute(
            "INSERT INTO user_button (id, position, name, action) VALUES ('a', 0, 'Home', ?)",
            [.text(#"{"type": "Secret plan"}"#)])
        let parts = try makeSession(
            userPanel: Result {
                try UserPanelStore(
                    database: database, defaults: freshDefaults(),
                    privateTexts: MemoryPrivateTexts())
            })
        let error = parts.session.userPanelError ?? ""
        expect(!error.isEmpty)
        expect(!error.contains("Secret"), "the error quotes a stored row")
        expect(parts.session.mineButtons.isEmpty)
    }

    await asyncTest("each stored row shape of My Panel loads, presses, and is written the same way") {
        let rows: [(id: String, name: String, json: String)] = [
            ("a", "Paste", #"{"key":"v","modifiers":["shift","command"],"type":"shortcut"}"#),
            ("b", "Exit", #"{"keys":[{"key":"c","modifiers":["control"]},{"key":"c","modifiers":["control"]}],"type":"sequence"}"#),
            ("c", "Greeting", #"{"text":"Hello there","type":"text"}"#),
            ("d", "Home", #"{"type":"privateText"}"#),
            ("e", "Upper", #"{"key":"V","modifiers":["command"],"type":"shortcut"}"#),
            ("f", "Help", #"{"key":"f12","modifiers":[],"type":"shortcut"}"#),
        ]
        let database = memoryDatabase()
        for (position, row) in rows.enumerated() {
            try database.execute(
                "INSERT INTO user_button (id, position, name, action) VALUES (?, ?, ?, ?)",
                [.text(row.id), .int(Int64(position)), .text(row.name), .text(row.json)])
        }
        let texts = MemoryPrivateTexts()
        texts.texts["d"] = "1 Main Street"
        let defaults = freshDefaults()
        let store = try UserPanelStore(database: database, defaults: defaults, privateTexts: texts)
        let parts = try makeSession(userPanel: .success(store), privateTexts: texts)

        let pastePlain = Shortcut(modifiers: [.shift, .command], key: .character("v"))
        let interrupt = Shortcut(modifiers: .control, key: .character("c"))
        let upper = Shortcut(modifiers: .command, key: .character("V"))
        let help = Shortcut(modifiers: [], key: .virtual(.f12))
        expectEqual(store.buttons.map(\.id), rows.map(\.id))
        expectEqual(
            store.buttons.filter { $0.id != "d" }.map(\.action),
            [.shortcut(pastePlain), .sequence([interrupt, interrupt]), .text("Hello there"), .shortcut(upper),
             .shortcut(help)])

        let home = try expectValue(store.buttons.first { $0.id == "d" })
        parts.session.pressMine(home)
        expectEqual(parts.sink.typed, ["1 Main Street"])

        store.makeNewTextPrivate = false
        try store.add(NewButton(name: "Paste", action: .shortcut(pastePlain)))
        try store.add(NewButton(name: "Exit", action: .sequence([interrupt, interrupt])))
        try store.add(NewButton(name: "Greeting", action: .text("Hello there")))
        try store.add(NewButton(name: "Upper", action: .shortcut(upper)))
        try store.add(NewButton(name: "Help", action: .shortcut(help)))
        let written = try database.query("SELECT action FROM user_button WHERE position >= ? ORDER BY position", [
            .int(Int64(rows.count))
        ]).compactMap { $0[0].text }
        expectEqual(written, rows.filter { $0.id != "d" }.map(\.json))

        try store.setPrivate(false, for: "d")
        try store.setPrivate(true, for: "d")
        let privateRow = try database.query("SELECT action FROM user_button WHERE id = 'd'").first?[0].text
        expectEqual(privateRow, #"{"type":"privateText"}"#)
    }

    await asyncTest("a focus move ends the private state of the bar") {
        let parts = try makeSession()
        parts.privateTexts.texts["home"] = "1 Main Street"
        parts.controller.perform(.privateText("home"))
        expect(parts.controller.isFieldPrivate)
        parts.session.focusMoved()
        expect(!parts.controller.isFieldPrivate)
    }
}

struct MissingValue: Error {}

func expectValue<T>(_ value: T?) throws -> T {
    guard let value else { throw MissingValue() }
    return value
}

private func field(_ text: String, caret: Int, selection: Int = 0) -> FocusedField {
    FocusedField(
        appName: "Messages", role: "AXTextArea", isEditable: true, isSecure: false, text: text,
        selection: NSRange(location: caret, length: selection))
}

// MARK: - Bringing a window to the front

@MainActor
private final class FakeApp: ActivatingApp {
    var isActive = false
    /// True when macOS grants the activation at once.
    var grants = false
    var requests = 0

    func activate() {
        requests += 1
        if grants { isActive = true }
    }
}

@MainActor
private final class FakeWindow: FocusWindow {
    var events: [String] = []

    func orderFrontRegardless() { events.append("front") }
    func makeKeyAndOrderFront(_ sender: Any?) { events.append("key") }
}

@MainActor
private func activationTests() {
    test("an active app gives the window the focus at once") {
        let app = FakeApp()
        app.grants = true
        let window = FakeWindow()
        WindowActivation(app: app).bringToFront(window)
        expectEqual(app.requests, 1)
        expectEqual(window.events, ["key"])
    }

    test("a refused activation shows the window on top, and the focus follows the activation") {
        let app = FakeApp()
        let activation = WindowActivation(app: app)
        let window = FakeWindow()
        activation.bringToFront(window)
        expectEqual(app.requests, 1)
        expectEqual(window.events, ["front"])
        activation.appBecameActive(keyWindow: nil)
        expectEqual(window.events, ["front", "key"])
        activation.appBecameActive(keyWindow: nil)
        expectEqual(window.events, ["front", "key"], "the focus goes to the window once")
    }

    test("a window that the user chose keeps the focus") {
        let activation = WindowActivation(app: FakeApp())
        let write = FakeWindow()
        let settings = FakeWindow()
        activation.bringToFront(write)
        activation.appBecameActive(keyWindow: settings)
        expectEqual(write.events, ["front"])
    }

    test("a closed window does not take the focus") {
        let activation = WindowActivation(app: FakeApp())
        let window = FakeWindow()
        activation.bringToFront(window)
        activation.windowClosed(window)
        activation.appBecameActive(keyWindow: nil)
        expectEqual(window.events, ["front"])
    }
}

// MARK: - The clipboard

@MainActor
private func clipboardSessionTests() async {
    await asyncTest("the clipboard history keeps no copy while the field text is hidden") {
        let pasteboard = MemoryPasteboard()
        let parts = try makeSession(pasteboard: pasteboard)
        parts.controller.focusChanged(to: field("Hello", caret: 5))
        pasteboard.copy("Lunch at noon")
        parts.session.pollClipboard()
        expectEqual(parts.clipboard.items.map(\.text), ["Lunch at noon"])
        expect(parts.session.canPaste)

        parts.controller.focusChanged(to: focus("AXTextField", editable: true, secure: true))
        pasteboard.copy("hunter2")
        parts.session.pollClipboard()
        expectEqual(parts.clipboard.items.map(\.text), ["Lunch at noon"], "a password field")

        parts.controller.focusChanged(to: field("Hello", caret: 5))
        parts.privateTexts.texts["home"] = "1 Main Street"
        parts.controller.perform(.privateText("home"))
        pasteboard.copy("1 Main Street")
        parts.session.pollClipboard()
        expectEqual(parts.clipboard.items.map(\.text), ["Lunch at noon"], "private text")
    }

    let command = Modifiers.command
    let commandKey: UInt16 = 55
    func chordKeys(_ sink: RecordingSink) -> [UInt16] {
        sink.downs.map(\.key).filter { $0 != commandKey }
    }

    await asyncTest("History opens in the place of the predictions and a second press closes it") {
        let parts = try makeSession()
        expect(!parts.session.isHistoryOpen)
        parts.session.toggleHistory()
        expect(parts.session.isHistoryOpen)
        parts.session.toggleHistory()
        expect(!parts.session.isHistoryOpen)
    }

    await asyncTest("a copied text in Type mode goes on the clipboard and is pasted with Command-V") {
        let parts = try makeSession()
        parts.clipboard.add("Ward 7, bed 12")
        parts.clipboard.add("14 Elm Road")
        parts.session.toggleHistory()
        parts.sink.reset()
        let ward = try expectValue(parts.clipboard.items.last)
        parts.session.pasteClip(ward)
        expectEqual(parts.pasteboard.string(), "Ward 7, bed 12")
        expectEqual(chordKeys(parts.sink), [9])
        expectEqual(parts.sink.downs.last?.flags, command)
        expectEqual(parts.clipboard.items.map(\.text), ["Ward 7, bed 12", "14 Elm Road"])
        expect(!parts.session.isHistoryOpen, "a paste closes the history")
    }

    await asyncTest("a copied text in Talk mode goes into the Talk bar") {
        let parts = try makeSession()
        parts.controller.mode = .talk
        parts.controller.talk.type("The address is ")
        parts.clipboard.add("14 Elm Road")
        parts.session.toggleHistory()
        parts.sink.reset()
        parts.session.pasteClip(try expectValue(parts.clipboard.items.first))
        expectEqual(parts.controller.talk.text, "The address is 14 Elm Road")
        expect(parts.sink.posted.isEmpty, "Talk mode sends no events to the app in front")
        expect(!parts.session.isHistoryOpen)
    }

    await asyncTest("Cut, Copy, and Paste press Command-X, Command-C, and Command-V in Type mode") {
        let parts = try makeSession()
        parts.session.cut()
        parts.session.copy()
        parts.session.paste()
        expectEqual(chordKeys(parts.sink), [7, 8, 9])
        expect(parts.sink.downs.filter { $0.key != commandKey }.allSatisfy { $0.flags == command })
    }

    await asyncTest("in Talk mode Copy copies the Talk text, Cut also clears it, and Paste types the clipboard") {
        let parts = try makeSession()
        parts.controller.mode = .talk
        parts.controller.talk.type("Good morning")
        parts.session.copy()
        expectEqual(parts.pasteboard.string(), "Good morning")
        expectEqual(parts.controller.talk.text, "Good morning")
        parts.controller.talk.type(", nurse")
        parts.session.cut()
        expectEqual(parts.pasteboard.string(), "Good morning, nurse")
        expectEqual(parts.controller.talk.text, "")
        parts.session.paste()
        parts.session.paste()
        expectEqual(parts.controller.talk.text, "Good morning, nurseGood morning, nurse")
        expect(parts.sink.posted.isEmpty)
    }

    await asyncTest("Cut and Copy are on only for a selection, an echo, or Talk text") {
        let parts = try makeSession()
        let session = parts.session
        parts.controller.focusChanged(to: field("I am on the train", caret: 8))
        await session.settle()
        expect(!session.canCutOrCopy, "a caret with no selection")
        parts.controller.focusChanged(to: field("I am on the train", caret: 8, selection: 9))
        await session.settle()
        expect(session.canCutOrCopy, "a selection")
        parts.controller.focusChanged(to: nil)
        await session.settle()
        expect(session.canCutOrCopy, "the app shows no field, so the keyboard cannot tell")
        parts.controller.focusChanged(
            to: FocusedField(
                appName: "Safari", role: "AXTextField", isEditable: true, isSecure: true, text: nil,
                selection: nil))
        await session.settle()
        expect(!session.canCutOrCopy, "a password field")
        parts.controller.mode = .talk
        await session.settle()
        expect(!session.canCutOrCopy, "an empty Talk bar")
        parts.controller.talk.type("Hello")
        await session.settle()
        expect(session.canCutOrCopy)
    }

    await asyncTest("Paste is on only when the clipboard holds text") {
        let pasteboard = MemoryPasteboard()
        let parts = try makeSession(pasteboard: pasteboard)
        expect(!parts.session.canPaste)
        pasteboard.copy("Hello")
        parts.session.pasteboardChanged()
        expect(parts.session.canPaste)
        pasteboard.copy(nil, types: ["public.png"])
        parts.session.pasteboardChanged()
        expect(!parts.session.canPaste)
    }

    await asyncTest("an app change and a mode change close the history") {
        let parts = try makeSession()
        parts.session.toggleHistory()
        parts.session.appActivated(FrontApp(pid: 13, name: "Mail", bundleID: "com.apple.mail"))
        expect(!parts.session.isHistoryOpen)
        parts.session.toggleHistory()
        parts.controller.mode = .talk
        await parts.session.settle()
        expect(!parts.session.isHistoryOpen)
    }

    await asyncTest("the history turns its pages and starts on the newest page when it opens") {
        let parts = try makeSession()
        for index in 0..<13 { parts.clipboard.add("Text \(index)") }
        parts.session.toggleHistory()
        expectEqual(parts.session.historyPage, 0)
        parts.session.newerPage()
        expectEqual(parts.session.historyPage, 0)
        parts.session.olderPage()
        parts.session.olderPage()
        parts.session.olderPage()
        expectEqual(parts.session.historyPage, 2)
        parts.session.toggleHistory()
        parts.session.toggleHistory()
        expectEqual(parts.session.historyPage, 0)
    }
}

private let notes = FrontApp(pid: 10, name: "Notes", bundleID: "com.apple.Notes")
private let whatsApp = FrontApp(pid: 11, name: "WhatsApp", bundleID: "net.whatsapp.WhatsApp")
private let messages = FrontApp(pid: 12, name: "Messages", bundleID: "com.apple.MobileSMS")
