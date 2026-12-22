import AppKit
import SeptemberKit

private func decode(_ json: String) throws -> PanelDefinition {
    try JSONDecoder().decode(PanelDefinition.self, from: Data(json.utf8))
}

private func shortcut(_ modifiers: Modifiers, _ key: String) -> Shortcut {
    Shortcut(modifiers: modifiers, key: .character(key))
}

private func keyButton(_ id: String, _ modifiers: Modifiers = .command, _ key: String = "k")
    -> PanelButton
{
    PanelButton(id: id, label: id, symbol: nil, action: .shortcut(shortcut(modifiers, key)))
}

private func textButton(_ id: String) -> PanelButton {
    PanelButton(id: id, label: id, symbol: nil, action: .text(id))
}

@MainActor
func panelGridTests() {
    sequenceTests()
    panelFileTests()
    layoutTests()
}

// MARK: - Sequence

@MainActor
private func sequenceTests() {
    test("a sequence action decodes its keys in order") {
        let panel = try decode(
            """
            {"title": "X", "columns": 2, "buttons": [
              {"id": "rewind", "label": "Rewind", "action": {"type": "sequence", "keys": [
                {"modifiers": [], "key": "escape"}, {"modifiers": [], "key": "escape"}]}},
              {"id": "exit", "label": "Exit", "action": {"type": "sequence", "keys": [
                {"modifiers": ["control"], "key": "c"}, {"modifiers": ["control"], "key": "c"}]}}]}
            """)
        let escape = Shortcut(modifiers: [], key: .virtual(.escape))
        expectEqual(panel.buttons[0].action, .sequence([escape, escape]))
        expectEqual(
            panel.buttons[1].action,
            .sequence([shortcut(.control, "c"), shortcut(.control, "c")]))
    }

    test("an empty sequence is rejected") {
        let bad = """
            {"title": "X", "columns": 2, "buttons": [
              {"id": "b", "label": "B", "action": {"type": "sequence", "keys": []}}]}
            """
        expect((try? decode(bad)) == nil, "an empty sequence decoded anyway")
    }

    test("a sequence button speaks its name and each step") {
        let exit = PanelButton(
            id: "exit", label: "Exit", symbol: nil,
            action: .sequence([shortcut(.control, "c"), shortcut(.control, "c")]))
        expectEqual(exit.accessibilityLabel, "Exit, Control C, then Control C")
    }

    test("the controller presses each step of a sequence in order") {
        let (controller, sink) = try makeController()
        controller.perform(.sequence([shortcut(.command, "a"), shortcut(.command, "c")]))
        let downs = sink.downs.filter { $0.key != 55 }
        expectEqual(downs.map(\.key), [0, 8])
        expect(downs.allSatisfy { $0.flags == .command }, "a step lost its modifier")
    }
}

// MARK: - Bundled panels

@MainActor
private func panelFileTests() {
    test("each window button of the Text keypad has an icon") {
        for button in try expectValue(PanelStore.bundled().text.footer).buttons {
            expect(button.region != nil || button.symbol != nil, "\(button.id) has no icon")
        }
    }

    test("a text button of marks only is one key wide and shows its marks") {
        let heading = PanelButton(id: "h", label: "Heading", symbol: nil, action: .text("# "))
        let clear = PanelButton(id: "c", label: "Clear", symbol: nil, action: .text("/clear"))
        expect(PanelLayout.slots([heading.action]) == 1)
        expect(heading.action.hint == "#")
        expect(PanelLayout.slots([clear.action]) == 2)
        expect(clear.action.hint == nil)
    }

    test("a footer block decodes its columns and its buttons") {
        let json = Data(#"""
            {"title": "T", "columns": 2,
             "buttons": [{"id": "a", "label": "A", "action": {"type": "shortcut", "key": "a"}}],
             "footer": {"columns": 3,
                        "buttons": [{"id": "up", "label": "Up", "action": {"type": "shortcut", "key": "up"}}]}}
            """#.utf8)
        let footer = try expectValue(try JSONDecoder().decode(PanelDefinition.self, from: json).footer)
        expectEqual(footer.columns, 3)
        expectEqual(footer.buttons.map(\.action), [.shortcut(Shortcut(modifiers: [], key: .virtual(.up)))])
    }

    test("a footer block may not reuse the ID of a button") {
        let json = Data(#"""
            {"title": "T", "columns": 2,
             "buttons": [{"id": "up", "label": "Up", "action": {"type": "shortcut", "key": "up"}}],
             "footer": {"columns": 3,
                        "buttons": [{"id": "up", "label": "Up", "action": {"type": "shortcut", "key": "up"}}]}}
            """#.utf8)
        expect((try? JSONDecoder().decode(PanelDefinition.self, from: json)) == nil)
    }

    test("each keypad has six rows at most") {
        let store = try PanelStore.bundled()
        for keypad in [store.text, store.system] {
            func rows(_ count: Int, _ columns: Int) -> Int { (count + columns - 1) / columns }
            let footerRows = keypad.footer.map { rows($0.buttons.count, $0.columns) } ?? 0
            expect(
                rows(keypad.buttons.count, keypad.columns) + footerRows <= PanelLayout.slotCount / 2,
                "\(keypad.title) has too many rows")
        }
    }

    test("no keypad repeats a clipboard button") {
        let store = try PanelStore.bundled()
        let chords = (store.text.buttons + (store.text.footer?.buttons ?? []) + store.system.buttons)
            .compactMap { button -> Shortcut? in
                if case .shortcut(let shortcut) = button.action { return shortcut }
                return nil
            }
        expect(Set(chords).isDisjoint(with: ClipboardShortcut.all), "a keypad repeats a clipboard button")
    }

    test("no keypad and no Write panel repeats a key of the keyboard or a button of another panel") {
        let store = try PanelStore.bundled()
        func chords(_ panel: PanelDefinition) -> [Shortcut] {
            (panel.buttons + (panel.footer?.buttons ?? [])).compactMap { button -> Shortcut? in
                if case .shortcut(let shortcut) = button.action { return shortcut }
                return nil
            }
        }
        let keys: Set<Shortcut> = Set(
            KeyboardLayout.rows.flatMap(\.keys).compactMap { key -> Shortcut? in
                if case .virtual(let virtual) = key.action { return Shortcut(modifiers: [], key: .virtual(virtual)) }
                return nil
            }
        ).union([Shortcut(modifiers: [.shift, .command], key: .character("4"))])
        var seen = keys.union(ClipboardShortcut.all)
        for panel in [store.system, store.text] {
            for chord in chords(panel) {
                expect(!seen.contains(chord), "\(panel.title) repeats \(chord.spokenName)")
            }
            seen.formUnion(chords(panel))
        }
        // The paper, the desk, and Present never show at the same time.
        for panel in [store.write, store.writeDocuments, store.writePresent] {
            for chord in chords(panel) {
                expect(!seen.contains(chord), "\(panel.title) repeats \(chord.spokenName)")
            }
        }
    }

    test("the Write panel types a voice tag and a slide break, and presents with Command-Shift-Return") {
        let store = try PanelStore.bundled()
        let actions = Dictionary(uniqueKeysWithValues: store.write.buttons.map { ($0.id, $0.action) })
        expectEqual(actions["voice-tag"], .text("["))
        expectEqual(actions["slide-break"], .text("---"))
        expectEqual(actions["present"], .shortcut(Shortcut(modifiers: [.command, .shift], key: .virtual(.return))))
        expectEqual(PanelLayout.slots(store.write.buttons.map(\.action)), PanelLayout.slotCount)
    }

    test("the Present panel plays, moves, and goes back to the paper with shortcuts of the slide window") {
        let store = try PanelStore.bundled()
        expectEqual(store.writePanel(for: .present).title, store.writePresent.title)
        let shortcuts = store.writePresent.buttons.compactMap { button -> Shortcut? in
            if case .shortcut(let shortcut) = button.action { return shortcut }
            return nil
        }
        expectEqual(shortcuts.count, 10)
        expectEqual(Set(shortcuts).count, 10, "each button has its own shortcut")
        let commands = shortcuts.map { shortcut -> PresentStageCommand? in
            guard case .virtual(let key) = shortcut.key else {
                guard case .character(let character) = shortcut.key else { return nil }
                return PresentStageCommand.command(keyCode: 0, characters: character, flags: NSEvent.ModifierFlags(rawValue: UInt(shortcut.modifiers.eventFlags.rawValue)))
            }
            return PresentStageCommand.command(keyCode: UInt16(key.rawValue), characters: "", flags: NSEvent.ModifierFlags(rawValue: UInt(shortcut.modifiers.eventFlags.rawValue)))
        }
        expectEqual(commands, [
            .togglePlay, .replay, .previousBeat, .nextBeat, .previousSlide, .nextSlide, .toggleSubtitles, .togglePace,
            .prepareAll, .close,
        ])
        // Control-Left and Control-Right move between the spaces of macOS, so
        // a press of the keyboard would never reach the slide window.
        let flags = NSEvent.ModifierFlags(rawValue: UInt(Modifiers.control.eventFlags.rawValue))
        expect(!shortcuts.contains { shortcut in
            guard case .virtual(let key) = shortcut.key, key == .left || key == .right else { return false }
            return NSEvent.ModifierFlags(rawValue: UInt(shortcut.modifiers.eventFlags.rawValue)).contains(flags)
        }, "no key of the panel switches the space")
    }

    test("the Write panels fit the two-column grid") {
        let store = try PanelStore.bundled()
        for panel in [store.write, store.writeDocuments, store.writePresent] {
            expect(
                PanelLayout.slots(panel.buttons.map(\.action)) <= PanelLayout.slotCount,
                "\(panel.title) overflows")
        }
    }
}

// MARK: - Layout

@MainActor
private func layoutTests() {
    test("a text button takes a whole row, and later keys fill the gap before it") {
        let buttons = [keyButton("a"), textButton("hello"), keyButton("b"), keyButton("c")]
        let rows = PanelLayout.grid(buttons) { $0.action }.map { row in
            switch row {
            case .wide(let button): button?.id ?? "-"
            case .cells(let cells): cells.map { $0?.id ?? "-" }.joined(separator: " ")
            }
        }
        expectEqual(rows, ["a b", "hello", "c -", "- -", "- -", "- -"])
    }

    test("a text button costs two slots") {
        expectEqual(PanelLayout.slots([keyButton("a").action, textButton("t").action]), 3)
    }

    test("only the buttons that fit in 12 slots stay") {
        let buttons = (1...11).map { keyButton("k\($0)") } + [textButton("t"), keyButton("last")]
        let kept = PanelLayout.fitting(buttons).map(\.id)
        expectEqual(kept.count, 12)
        expect(!kept.contains("t"), "a text button overflowed the grid")
        expectEqual(kept.last, "last")
    }
}
