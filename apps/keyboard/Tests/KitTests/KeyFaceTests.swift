import SeptemberKit

private func key(_ id: String) -> KeyDefinition {
    for row in KeyboardLayout.rows {
        if let match = row.keys.first(where: { $0.id == id }) { return match }
    }
    fatalError("no key \(id)")
}

private func state(_ taps: Modifiers...) -> ModifierState {
    state(taps)
}

private func state(_ taps: [Modifiers]) -> ModifierState {
    var state = ModifierState()
    for modifier in taps { state.tap(modifier) }
    return state
}

@MainActor
func keyFaceTests() {
    test("an F-key shows its F name under shift, control, option, command, or fn") {
        for modifier in [Modifiers.shift, .control, .option, .command, .function] {
            let face = key("f8").face(under: state(modifier))
            expectEqual(face.glyph, .text("F8"), "under \(modifier)")
            expectEqual(face.accessibilityLabel, "F8")
        }
    }

    test("a modifier that macOS holds changes the labels as a tapped one does") {
        let (controller, _) = try makeController()
        controller.macModifiersChanged(.function)
        expectEqual(key("f8").face(under: controller.modifiers).glyph, .text("F8"))
        expectEqual(key("fn").face(under: controller.modifiers).look, .latched)
        controller.macModifiersChanged(.shift)
        expectEqual(key("key-a").face(under: controller.modifiers).glyph, .text("A"))
        expectEqual(key("shift-left").face(under: controller.modifiers).look, .latched)
    }

    test("the Spotlight shortcut comes from the settings of macOS") {
        let custom: [String: Any] = [
            "64": ["enabled": 1, "value": ["parameters": [65535, 3, 1_572_864]]]
        ]
        let hotKey = SpotlightHotKey(symbolicHotKeys: custom)
        expectEqual(hotKey?.virtualKey, 3)
        expectEqual(hotKey?.modifiers, [.command, .option])
        expect(SpotlightHotKey(symbolicHotKeys: ["64": ["enabled": 0]]) == nil, "the user turned it off")
        let standard = SpotlightHotKey(symbolicHotKeys: [:])
        expectEqual(standard?.virtualKey, 49)
        expectEqual(standard?.modifiers, .command)
    }

    test("the Dictation menu item is found by its title") {
        expect(DictationMenu.isStartItem("Start Dictation…"))
        expect(DictationMenu.isStartItem("Start Dictation..."))
        expect(!DictationMenu.isStartItem("Stop Dictation"))
        expect(!DictationMenu.isStartItem("Emoji & Symbols"))
    }

    test("caps lock does not change the F-row") {
        expectEqual(key("f8").face(under: state(.capsLock)), key("f8").face(under: ModifierState()))
    }

    test("a letter shows its case: lower, upper under shift or caps lock") {
        expectEqual(key("key-a").face(under: ModifierState()).glyph, .text("a"))
        expectEqual(key("key-a").face(under: ModifierState()).secondary, nil)
        expectEqual(key("key-a").face(under: state(.shift)).glyph, .text("A"))
        expectEqual(key("key-a").face(under: state(.shift)).secondary, nil)
        expectEqual(key("key-a").face(under: state(.capsLock)).glyph, .text("A"))
        expectEqual(key("key-a").face(under: state(.capsLock)).secondary, nil)
    }

    test("dual keys and letters follow Assistive Control faces across Shift, auto-Shift, Caps Lock, Option, Control, and Command") {
        let usProbe: (UInt16, Modifiers) -> String? = { code, mods in
            let shift = mods.contains(.shift)
            let opt = mods.contains(.option)
            switch (code, opt, shift) {
            case (0, false, false): return "a"
            case (0, false, true): return "A"
            case (0, true, false): return "å"
            case (0, true, true): return "Å"
            case (12, false, false): return "q"
            case (12, false, true): return "Q"
            case (12, true, false): return "œ"
            case (12, true, true): return "Œ"
            case (14, false, false): return "e"
            case (14, false, true): return "E"
            case (14, true, false): return nil  // dead key on kUCKeyActionDown without display probe
            case (14, true, true): return "´"
            case (18, false, false): return "1"
            case (18, false, true): return "!"
            case (18, true, false): return "¡"
            case (18, true, true): return "⁄"
            case (19, false, false): return "2"
            case (19, false, true): return "@"
            case (19, true, false): return "™"
            case (19, true, true): return "€"
            case (33, false, false): return "["
            case (33, false, true): return "{"
            case (33, true, false): return "“"
            case (33, true, true): return "”"
            case (41, false, false): return ";"
            case (41, false, true): return ":"
            case (41, true, false): return "…"
            case (41, true, true): return "Ú"
            case (43, false, false): return ","
            case (43, false, true): return "<"
            case (43, true, false): return "≤"
            case (43, true, true): return "¯"
            case (44, false, false): return "/"
            case (44, false, true): return "?"
            case (44, true, false): return "÷"
            case (44, true, true): return "¿"
            default: return nil
            }
        }
        let usDisplay: (UInt16, Modifiers) -> String? = { code, mods in
            if code == 14, mods == .option { return "´" }
            return usProbe(code, mods)
        }
        let layout = KeyCodeMap(probe: usProbe, displayProbe: usDisplay)

        // 1. Plain & Caps Lock: dual keys keep primary + secondary; Caps Lock shifts only letters.
        let plain1 = key("key-1").face(under: ModifierState(), layout: layout)
        expectEqual(plain1.glyph, .text("1"))
        expectEqual(plain1.secondary, "!")
        expect(!plain1.isShifted)
        expectEqual(plain1.accessibilityLabel, "1, shift for !")

        let caps1 = key("key-1").face(under: state(.capsLock), layout: layout)
        expectEqual(caps1.glyph, .text("1"))
        expectEqual(caps1.secondary, "!")
        expect(!caps1.isShifted)

        // 2. Manual Shift (and Caps Lock + manual Shift): single shifted symbol on dual keys, secondary = nil.
        for (id, expected) in [("key-1", "!"), ("key-2", "@"), ("key-[", "{"), ("key-;", ":"), ("key-,", "<"), ("key-/", "?")] {
            let shifted = key(id).face(under: state(.shift), layout: layout)
            expectEqual(shifted.glyph, .text(expected), id)
            expectEqual(shifted.secondary, nil, id)
            expect(shifted.isShifted, id)
            expectEqual(shifted.accessibilityLabel, expected, id)
        }
        expectEqual(key("key-1").face(under: state(.capsLock, .shift), layout: layout).glyph, .text("!"))
        expectEqual(key("key-a").face(under: state(.capsLock, .shift), layout: layout).glyph, .text("a"))

        // 3. Auto-Shift: letters uppercase with isShifted = true; non-letter dual keys show single unshifted glyph with isShifted = false.
        var autoShifted = ModifierState()
        autoShifted.latchAutoShift()
        let autoA = key("key-a").face(under: autoShifted, layout: layout)
        expectEqual(autoA.glyph, .text("A"))
        expectEqual(autoA.secondary, nil)
        expect(autoA.isShifted)
        for (id, expected) in [("key-1", "1"), ("key-[", "["), ("key-;", ";"), ("key-,", ","), ("key-/", "/")] {
            let face = key(id).face(under: autoShifted, layout: layout)
            expectEqual(face.glyph, .text(expected), "autoShift \(id)")
            expectEqual(face.secondary, nil, "autoShift \(id) secondary")
            expect(!face.isShifted, "autoShift \(id) isShifted")
            expectEqual(face.accessibilityLabel, expected, "autoShift \(id) label")
        }

        // 4. Option: shows Option primary, plus Shift-Option secondary only when non-empty, different, and not primary.uppercased().
        let opt1 = key("key-1").face(under: state(.option), layout: layout)
        expectEqual(opt1.glyph, .text("¡"))
        expectEqual(opt1.secondary, "⁄")
        expect(!opt1.isShifted)
        expectEqual(opt1.accessibilityLabel, "¡, shift for ⁄")

        let opt2 = key("key-2").face(under: state(.option), layout: layout)
        expectEqual(opt2.glyph, .text("™"))
        expectEqual(opt2.secondary, "€")

        let optBracket = key("key-[").face(under: state(.option), layout: layout)
        expectEqual(optBracket.glyph, .text("“"))
        expectEqual(optBracket.secondary, "”")

        let optSemi = key("key-;").face(under: state(.option), layout: layout)
        expectEqual(optSemi.glyph, .text("…"))
        expectEqual(optSemi.secondary, "Ú")

        let optQ = key("key-q").face(under: state(.option), layout: layout)
        expectEqual(optQ.glyph, .text("œ"))
        expectEqual(optQ.secondary, nil, "Œ is uppercase of œ, so no secondary")
        expectEqual(optQ.accessibilityLabel, "œ")

        let optE = key("key-e").face(under: state(.option), layout: layout)
        expectEqual(optE.glyph, .text("´"))
        expectEqual(optE.secondary, nil, "dead key shows single accent glyph")
        expectEqual(optE.accessibilityLabel, "´")

        // 5. Shift-Option: single Shift-Option glyph, secondary = nil, isShifted = true.
        for (id, expected) in [("key-1", "⁄"), ("key-2", "€"), ("key-[", "”"), ("key-;", "Ú"), ("key-q", "Œ"), ("key-e", "´")] {
            let face = key(id).face(under: state(.option, .shift), layout: layout)
            expectEqual(face.glyph, .text(expected), "shift+opt \(id)")
            expectEqual(face.secondary, nil, "shift+opt \(id)")
            expect(face.isShifted, "shift+opt \(id)")
            expectEqual(face.accessibilityLabel, expected, "shift+opt \(id)")
        }

        // 6. Control, Control-Shift, Control-Option, and Command: single base lowercase/unshifted label, secondary = nil, isShifted = false.
        let chordStates = [
            state(.control),
            state(.control, .shift),
            state(.control, .option),
            state(.command),
            state(.command, .shift),
        ]
        for chordState in chordStates {
            let faceA = key("key-a").face(under: chordState, layout: layout)
            expectEqual(faceA.glyph, .text("a"))
            expectEqual(faceA.secondary, nil)
            expect(!faceA.isShifted)

            for (id, expected) in [("key-1", "1"), ("key-[", "["), ("key-;", ";"), ("key-,", ","), ("key-/", "/")] {
                let face = key(id).face(under: chordState, layout: layout)
                expectEqual(face.glyph, .text(expected), "\(id) under \(chordState.active)")
                expectEqual(face.secondary, nil, "\(id) secondary under \(chordState.active)")
                expect(!face.isShifted, "\(id) isShifted under \(chordState.active)")
            }
        }
    }

    test("live SystemKeyboardLayout display translation exposes printable Option and Shift-Option glyphs including dead keys") {
        let live = SystemKeyboardLayout.currentMap()
        // On a US/ABC layout, check exact dead-key and symbol glyphs; on any layout, check printable scalars >= 32.
        if live.display(for: "e", modifiers: []) == "e",
            live.display(for: "1", modifiers: .shift) == "!"
        {
            expectEqual(live.display(for: "e", modifiers: .option), "´")
            expectEqual(live.display(for: "u", modifiers: .option), "¨")
            expectEqual(live.display(for: "i", modifiers: .option), "ˆ")
            expectEqual(live.display(for: "n", modifiers: .option), "˜")
            expectEqual(live.display(for: "`", modifiers: .option), "`")
            expectEqual(live.display(for: "1", modifiers: .option), "¡")
            expectEqual(live.display(for: "1", modifiers: [.option, .shift]), "⁄")
            expectEqual(live.display(for: "2", modifiers: [.option, .shift]), "€")
        }
        for base in ["a", "e", "1", "2"] {
            if let opt = live.display(for: base, modifiers: .option) {
                expect(!opt.isEmpty)
                expect(opt.unicodeScalars.allSatisfy { $0.value >= 32 })
            }
            if let shiftOpt = live.display(for: base, modifiers: [.option, .shift]) {
                expect(!shiftOpt.isEmpty)
                expect(shiftOpt.unicodeScalars.allSatisfy { $0.value >= 32 })
            }
        }
    }

    test("shift shows off, on for one key, and locked") {
        let shift = key("shift-left")
        let off = shift.face(under: ModifierState())
        let once = shift.face(under: state(.shift))
        let locked = shift.face(under: state(.shift, .shift))
        expectEqual(off.look, .off)
        expectEqual(once.look, .latched)
        expectEqual(locked.look, .locked)
        expect(off.glyph != once.glyph && once.glyph != locked.glyph && off.glyph != locked.glyph)
        expectEqual(locked.accessibilityLabel, "Shift, locked")
    }

    test("a second tap on control locks it, and a third tap clears it") {
        let control = key("control-left")
        expectEqual(control.face(under: state(.control)).look, .latched)
        expectEqual(control.face(under: state(.control, .control)).look, .locked)
        expectEqual(control.face(under: state(.control, .control)).accessibilityLabel, "Control, locked")
        expectEqual(control.face(under: state(.control, .control, .control)).look, .off)
        expectEqual(control.face(under: state(.control)).glyph, .text("⌃"))
    }

    test("caps lock shows its light when on") {
        let caps = key("capslock")
        expectEqual(caps.face(under: ModifierState()).look, .off)
        expectEqual(caps.face(under: state(.capsLock)).look, .locked)
        expect(caps.face(under: ModifierState()).glyph != caps.face(under: state(.capsLock)).glyph)
    }

    test("a modifier key on the right side follows the same state") {
        for taps in [[], [Modifiers.command], [.command, .command]] {
            let modifiers = state(taps)
            expectEqual(key("command-right").face(under: modifiers).look, key("command-left").face(under: modifiers).look)
        }
        expectEqual(key("command-right").face(under: state(.command, .command)).look, .locked)
    }

    test("each F-key shows the media key of an Apple keyboard") {
        let media: [MediaKey] = [
            .brightnessDown, .brightnessUp, .missionControl, .spotlight, .dictation, .doNotDisturb,
            .previous, .playPause, .next, .mute, .volumeDown, .volumeUp,
        ]
        for (index, expected) in media.enumerated() {
            let number = index + 1
            expectEqual(MediaKey.onFunctionKey(number), expected, "F\(number)")
            let face = key("f\(number)").face(under: ModifierState())
            expectEqual(face.glyph, .symbol(expected.symbolName), "F\(number)")
            expectEqual(face.accessibilityLabel, expected.spokenName, "F\(number)")
        }
        expectEqual(MediaKey.onFunctionKey(0), nil)
        expectEqual(MediaKey.onFunctionKey(13), nil)
    }
}
