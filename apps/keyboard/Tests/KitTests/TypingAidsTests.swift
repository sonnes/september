import Foundation
import SeptemberKit

private func key(_ id: String) -> KeyDefinition {
    KeyboardLayout.rows.lazy.flatMap(\.keys).first { $0.id == id }!
}

private func mirrored(
    _ text: String,
    caret: Int? = nil,
    selectionLength: Int = 0,
    bundleIdentifier: String? = nil,
    role: String = "AXTextArea",
    subrole: String? = nil
) -> FocusedField {
    FocusedField(
        appName: "Messages",
        bundleIdentifier: bundleIdentifier,
        role: role,
        subrole: subrole,
        isEditable: true,
        isSecure: false,
        text: text,
        selection: NSRange(location: caret ?? text.utf16.count, length: selectionLength)
    )
}

@MainActor
private func makeAidedController(
    privateTexts: any PrivateTextStore = MemoryPrivateTexts()
) throws -> (KeyboardController, RecordingSink) {
    let (controller, sink) = try makeController(privateTexts: privateTexts)
    controller.typingAids = TypingAids()
    return (controller, sink)
}

@MainActor
func typingAidsTests() {
    let aids = TypingAids()
    let us = Locale(identifier: "en_US")
    let fr = Locale(identifier: "fr_FR")
    let de = Locale(identifier: "de_DE")

    // MARK: The rules

    test("sentence enders, clause marks, closing brackets, non-breaking space, and end quotes add a space") {
        for mark: Character in [
            ".", ",", ";", ":", "?", "!", ")", "]", "}", "\u{00A0}",
            "\u{0589}", "\u{06D4}", "\u{0964}", "\u{1362}", "\u{166E}",
            "\u{203C}", "\u{203D}", "\u{2048}", "\u{2049}", "\u{3002}",
            "\u{FF01}", "\u{FF0E}", "\u{FF1F}", "\u{FF61}",
        ] {
            let plan = aids.plan(typing: String(mark), before: "Hello", locale: us)
            expectEqual(
                plan,
                TypingAids.Plan(
                    deleteBefore: 0,
                    text: String(mark) + " ",
                    autoSpace: .punctuation(mark: mark, before: "o")
                ),
                String(mark).debugDescription
            )
        }
        let frenchQuote = aids.plan(typing: "»", before: "Bonjour", locale: fr)
        expectEqual(
            frenchQuote,
            TypingAids.Plan(
                deleteBefore: 0,
                text: "» ",
                autoSpace: .punctuation(mark: "»", before: "r")
            )
        )
    }

    test("empty before, whitespace after the caret, emails, and URLs suppress adding a space") {
        expectEqual(aids.plan(typing: ".", before: "", locale: us).text, ".")
        expect(!aids.plan(typing: ".", before: "", locale: us).addsSpace)

        for after in [" world", "\tworld", "\nworld", "\r\nworld"] {
            let plan = aids.plan(typing: ".", before: "Hello", after: after, locale: us)
            expectEqual(plan.text, ".", after.debugDescription)
            expect(!plan.addsSpace, after.debugDescription)
        }

        for before in ["ravi@x", "https://x", "www.x", "(www.x"] {
            let plan = aids.plan(typing: ".", before: before, locale: us)
            expectEqual(plan.text, ".", before)
            expect(!plan.addsSpace, before)
        }
        for scheme in ["http", "https", "mailto"] {
            let plan = aids.plan(typing: ":", before: scheme, locale: us)
            expectEqual(plan.text, ":", scheme)
            expect(!plan.addsSpace, scheme)
        }
    }

    test("decimal and grouping separators and colons after digits follow the locale while other marks add a space") {
        // US locale: "." and "," and ":" suppress adding a space after a digit.
        for mark in [".", ",", ":"] {
            let plan = aids.plan(typing: mark, before: "3", locale: us)
            expectEqual(plan, TypingAids.Plan(deleteBefore: 0, text: mark), "US \(mark)")
        }
        // US locale: "3" + "." -> "3.", then + "1" -> "3.1"; "3" + ":" -> "3:", then + "0" -> "3:0".
        expectEqual(
            aids.plan(typing: "1", before: "3.", locale: us),
            TypingAids.Plan(deleteBefore: 0, text: "1")
        )
        expectEqual(
            aids.plan(typing: "0", before: "3:", locale: us),
            TypingAids.Plan(deleteBefore: 0, text: "0")
        )
        // Other marks in the adding set after a digit still add a space.
        for mark: Character in ["!", "?", ";", ")", "]", "}"] {
            let plan = aids.plan(typing: String(mark), before: "3", locale: us)
            expectEqual(
                plan,
                TypingAids.Plan(
                    deleteBefore: 0,
                    text: String(mark) + " ",
                    autoSpace: .punctuation(mark: mark, before: "3")
                ),
                "US digit + \(mark)"
            )
        }

        // French locale (decimal ",", grouping "\u{202F}"): "," suppresses space, "." adds space.
        expectEqual(
            aids.plan(typing: ",", before: "3", locale: fr),
            TypingAids.Plan(deleteBefore: 0, text: ",")
        )
        expectEqual(
            aids.plan(typing: "1", before: "3,", locale: fr),
            TypingAids.Plan(deleteBefore: 0, text: "1")
        )
        expectEqual(
            aids.plan(typing: ".", before: "3", locale: fr),
            TypingAids.Plan(
                deleteBefore: 0,
                text: ". ",
                autoSpace: .punctuation(mark: ".", before: "3")
            )
        )
    }

    test("digits keep suggestion spaces and post-word punctuation spaces, and only delete post-digit separator spaces") {
        // Picked word "Wait" + "5" -> "Wait 5".
        expectEqual(
            aids.plan(typing: "5", before: "Wait ", autoSpace: .suggestion, locale: us),
            TypingAids.Plan(deleteBefore: 0, text: "5")
        )
        // "Step: " + "1" -> "Step: 1", "Done. " + "2" -> "Done. 2".
        expectEqual(
            aids.plan(
                typing: "1",
                before: "Step: ",
                autoSpace: .punctuation(mark: ":", before: "p"),
                locale: us
            ),
            TypingAids.Plan(deleteBefore: 0, text: "1")
        )
        expectEqual(
            aids.plan(
                typing: "2",
                before: "Done. ",
                autoSpace: .punctuation(mark: ".", before: "e"),
                locale: us
            ),
            TypingAids.Plan(deleteBefore: 0, text: "2")
        )
        // Post-digit non-separator marks keep their space before a digit ("3! " + "4" -> "3! 4", "3: " + "0" -> "3: 0").
        expectEqual(
            aids.plan(
                typing: "4",
                before: "3! ",
                autoSpace: .punctuation(mark: "!", before: "3"),
                locale: us
            ),
            TypingAids.Plan(deleteBefore: 0, text: "4")
        )
        expectEqual(
            aids.plan(
                typing: "0",
                before: "3: ",
                autoSpace: .punctuation(mark: ":", before: "3"),
                locale: us
            ),
            TypingAids.Plan(deleteBefore: 0, text: "0")
        )
        // Tracked punctuation space after a digit + decimal/grouping separator deletes before a digit.
        expectEqual(
            aids.plan(
                typing: "1",
                before: "3. ",
                autoSpace: .punctuation(mark: ".", before: "3"),
                locale: us
            ),
            TypingAids.Plan(deleteBefore: 1, text: "1")
        )
        expectEqual(
            aids.plan(
                typing: "0",
                before: "1, ",
                autoSpace: .punctuation(mark: ",", before: "1"),
                locale: us
            ),
            TypingAids.Plan(deleteBefore: 1, text: "0")
        )
        expectEqual(
            aids.plan(
                typing: "1",
                before: "3, ",
                autoSpace: .punctuation(mark: ",", before: "3"),
                locale: fr
            ),
            TypingAids.Plan(deleteBefore: 1, text: "1")
        )
        // In French locale, "." is neither decimal nor grouping separator, so "3. " + "1" keeps the space.
        expectEqual(
            aids.plan(
                typing: "1",
                before: "3. ",
                autoSpace: .punctuation(mark: ".", before: "3"),
                locale: fr
            ),
            TypingAids.Plan(deleteBefore: 0, text: "1")
        )
    }

    test("math expressions, consecutive punctuation, closing brackets, and hyphens after automatic spaces match Assistive Control") {
        // Math expression pairs in +-/()^*= suppress adding a space.
        expectEqual(aids.plan(typing: "+", before: "1", locale: us).text, "+")
        expectEqual(aids.plan(typing: "-", before: "+", locale: us).text, "-")
        expectEqual(
            aids.plan(typing: ")", before: "f(", locale: us),
            TypingAids.Plan(deleteBefore: 0, text: ")")
        )
        expectEqual(
            aids.plan(typing: ")", before: "1+", locale: us),
            TypingAids.Plan(deleteBefore: 0, text: ")")
        )
        expectEqual(
            aids.plan(typing: ")", before: "(x", locale: us),
            TypingAids.Plan(
                deleteBefore: 0,
                text: ") ",
                autoSpace: .punctuation(mark: ")", before: "x")
            )
        )

        // Consecutive punctuation: second mark deletes the automatic space and suppresses a new space.
        let bang2 = aids.plan(
            typing: "!",
            before: "Wow! ",
            autoSpace: .punctuation(mark: "!", before: "w"),
            locale: us
        )
        expectEqual(bang2, TypingAids.Plan(deleteBefore: 1, text: "!"))
        let dot2 = aids.plan(
            typing: ".",
            before: "Wait. ",
            autoSpace: .punctuation(mark: ".", before: "t"),
            locale: us
        )
        expectEqual(dot2, TypingAids.Plan(deleteBefore: 1, text: "."))
        let dot3 = aids.plan(typing: ".", before: "Wait..", locale: us)
        expectEqual(dot3, TypingAids.Plan(deleteBefore: 0, text: "."))

        // Punctuation after a closing quote still gets a space.
        let afterClosingQuote = aids.plan(
            typing: ".",
            before: "say \u{201C}hi\u{201D} ",
            autoSpace: .punctuation(mark: "\u{201D}", before: "i"),
            locale: us
        )
        expectEqual(
            afterClosingQuote,
            TypingAids.Plan(
                deleteBefore: 1,
                text: ". ",
                autoSpace: .punctuation(mark: ".", before: "\u{201D}")
            )
        )

        // Hyphens and dashes after an automatic space keep the space.
        for dash in ["-", "\u{2010}", "\u{2012}", "\u{2013}", "\u{2014}"] {
            let afterSuggestion = aids.plan(
                typing: dash,
                before: "thanks ",
                autoSpace: .suggestion,
                locale: us
            )
            expectEqual(afterSuggestion.deleteBefore, 0, "suggestion \(dash.debugDescription)")
            let afterPunct = aids.plan(
                typing: dash,
                before: "Hello, ",
                autoSpace: .punctuation(mark: ",", before: "o"),
                locale: us
            )
            expectEqual(afterPunct.deleteBefore, 0, "punct \(dash.debugDescription)")
        }
    }

    test("punctuation, space, and end-of-line newline after a tracked space remove it while letters and user spaces keep it") {
        let comma = aids.plan(typing: ",", before: "thanks ", autoSpace: .suggestion, locale: us)
        expectEqual(
            comma,
            TypingAids.Plan(
                deleteBefore: 1,
                text: ", ",
                autoSpace: .punctuation(mark: ",", before: "s")
            )
        )
        let closeParen = aids.plan(typing: ")", before: "(thanks ", autoSpace: .suggestion, locale: us)
        expectEqual(
            closeParen,
            TypingAids.Plan(
                deleteBefore: 1,
                text: ") ",
                autoSpace: .punctuation(mark: ")", before: "s")
            )
        )
        let letter = aids.plan(
            typing: "w",
            before: "Hello, ",
            autoSpace: .punctuation(mark: ",", before: "o"),
            locale: us
        )
        expectEqual(letter, TypingAids.Plan(deleteBefore: 0, text: "w"))

        let userSpace = aids.plan(typing: ",", before: "thanks ", autoSpace: nil, locale: us)
        expectEqual(userSpace.deleteBefore, 0)

        expectEqual(
            aids.plan(typing: " ", before: "Hi. ", autoSpace: .punctuation(mark: ".", before: "i"), locale: us),
            TypingAids.Plan(deleteBefore: 1, text: " ")
        )
        expectEqual(
            aids.plan(typing: "\n", before: "Hi. ", after: "", autoSpace: .punctuation(mark: ".", before: "i"), locale: us),
            TypingAids.Plan(deleteBefore: 1, text: "\n")
        )
        expectEqual(
            aids.plan(typing: "\n", before: "Hi. ", after: "\nnext", autoSpace: .punctuation(mark: ".", before: "i"), locale: us),
            TypingAids.Plan(deleteBefore: 1, text: "\n")
        )
        expectEqual(
            aids.plan(typing: "\n", before: "Hi. ", after: "next", autoSpace: .punctuation(mark: ".", before: "i"), locale: us),
            TypingAids.Plan(deleteBefore: 0, text: "\n")
        )
    }

    test("straight quotes become smart quotes, add a space on closing double quote, and remove a tracked space at end of word") {
        expectEqual(aids.plan(typing: "\"", before: "", locale: us).text, "\u{201C}")
        expectEqual(aids.plan(typing: "\"", before: "say ", locale: us).text, "\u{201C}")
        expectEqual(aids.plan(typing: "\"", before: "say ", locale: de).text, "\u{201C}")
        expectEqual(
            aids.plan(typing: "\"", before: "say \u{201C}hi", locale: us),
            TypingAids.Plan(
                deleteBefore: 0,
                text: "\u{201D} ",
                autoSpace: .punctuation(mark: "\u{201D}", before: "i")
            )
        )
        expectEqual(
            aids.plan(typing: "\"", before: "say \u{201C}hi", locale: fr),
            TypingAids.Plan(
                deleteBefore: 0,
                text: "\u{201D} ",
                autoSpace: .punctuation(mark: "\u{201D}", before: "i")
            )
        )
        expectEqual(
            aids.plan(typing: "\"", before: "say \u{201C}hi ", autoSpace: .suggestion, locale: us),
            TypingAids.Plan(
                deleteBefore: 1,
                text: "\u{201D} ",
                autoSpace: .punctuation(mark: "\u{201D}", before: "i")
            )
        )
        expectEqual(aids.plan(typing: "'", before: "it", locale: us).text, "\u{2019}")
        expectEqual(
            aids.plan(typing: "'", before: "it ", autoSpace: .suggestion, locale: us),
            TypingAids.Plan(deleteBefore: 1, text: "\u{2019}")
        )
        expectEqual(aids.plan(typing: "'", before: "(", locale: us).text, "\u{2018}")
    }

    test("each aid turns off on its own") {
        var off = TypingAids()
        off.autoSpace = false
        off.smartQuotes = false
        expectEqual(off.plan(typing: ".", before: "Hello", locale: us).text, ".")
        expectEqual(off.plan(typing: "\"", before: "", locale: us).text, "\"")
        expectEqual(off.plan(typing: ",", before: "thanks ", autoSpace: .suggestion, locale: us).deleteBefore, 0)
    }

    test("strict OS auto-Shift triggers only on whitespace right after a sentence ender or when plan adds space after a sentence ender") {
        for ender in [".", "!", "?", "।", "。", "\u{203D}", "！"] {
            let plan = aids.plan(typing: ender, before: "Hi", locale: us)
            expect(aids.shouldAutoShift(typing: ender, before: "Hi", plan: plan), "auto-space after \(ender)")
            expect(aids.shouldAutoShift(typing: " ", before: "Hi" + ender), "space after \(ender)")
            expect(aids.shouldAutoShift(typing: "\n", before: "Hi" + ender), "newline after \(ender)")
        }
        // Closing quotes or closing brackets after a sentence ender do NOT trigger auto-Shift.
        for before in [
            "", "Hi", "Hi,", "He said \"hi.\"", "He said \u{201C}hi.\u{201D}", "Done (really!)", "See you soon. ",
        ] {
            expect(!aids.shouldAutoShift(typing: " ", before: before), before.debugDescription)
            expect(!aids.shouldAutoShift(typing: "\n", before: before), before.debugDescription)
        }
        let commaPlan = aids.plan(typing: ",", before: "Hi", locale: us)
        expect(!aids.shouldAutoShift(typing: ",", before: "Hi", plan: commaPlan))
    }

    // MARK: The keyboard

    test("focus on an empty field, focus on an ended sentence, and bare Return leave auto-Shift off") {
        let (controller, _) = try makeAidedController()
        controller.focusChanged(to: mirrored(""))
        expect(!controller.modifiers.active.contains(.shift), "empty field leaves Shift off")
        expect(!controller.modifiers.isAutoShifted)

        controller.focusMoved()
        controller.focusChanged(to: mirrored("See you soon. "))
        expect(!controller.modifiers.active.contains(.shift), "existing sentence end leaves Shift off")
        expect(!controller.modifiers.isAutoShifted)

        controller.press(key("return"))
        expect(!controller.modifiers.active.contains(.shift), "Return after space leaves Shift off")

        controller.focusMoved()
        controller.focusChanged(to: mirrored(""))
        controller.press(key("return"))
        expect(!controller.modifiers.active.contains(.shift), "bare Return on empty field leaves Shift off")
    }

    test("typing a period after a word adds a space, latches Shift, and ignores lagging mirrors") {
        let (controller, sink) = try makeAidedController()
        controller.focusChanged(to: mirrored("Hi"))
        expect(!controller.modifiers.active.contains(.shift))

        controller.press(key("key-."))
        expectEqual(sink.typed, [".", " "])
        expect(controller.modifiers.latched.contains(.shift), "Shift latched")
        expect(controller.modifiers.isAutoShifted, "marked auto-shifted")

        controller.press(key("key-a"))
        expect(sink.posted.contains { $0.virtualKey == 56 && $0.isDown }, "Shift key down posted")
        expect(sink.downs.contains { $0.key == 0 && $0.flags.contains(.shift) }, "shifted a key posted")
        expect(!controller.modifiers.active.contains(.shift), "Shift consumed after press")

        // Lagging snapshot from before "a" landed must not re-latch Shift.
        controller.focusChanged(to: mirrored("Hi. "))
        expect(!controller.modifiers.active.contains(.shift), "lagging mirror ignored")
        controller.focusChanged(to: mirrored("Hi. A"))
        expect(!controller.modifiers.active.contains(.shift))
    }

    test("when auto-space is off, typing a period then Space or Return latches auto-Shift on the whitespace") {
        let (controller, _) = try makeAidedController()
        controller.typingAids.autoSpace = false

        controller.focusChanged(to: mirrored("Hi"))
        controller.press(key("key-."))
        expect(!controller.modifiers.isAutoShifted, "period alone without auto-space does not latch")
        controller.press(key("space"))
        expect(controller.modifiers.isAutoShifted, "Space after period latches Shift")

        controller.focusMoved()
        controller.focusChanged(to: mirrored("Hi"))
        controller.press(key("key-."))
        expect(!controller.modifiers.isAutoShifted)
        controller.press(key("return"))
        expect(controller.modifiers.isAutoShifted, "Return after period latches Shift")
    }

    test("typing He said \"hi.\" followed by Space leaves auto-Shift off") {
        let (controller, _) = try makeAidedController()
        controller.focusChanged(to: mirrored("He said \u{201C}hi"))
        controller.press(key("key-."))
        expect(controller.modifiers.isAutoShifted, "period inside quote latches until next key")
        // Auto-Shift applies only to letters, so tap Shift twice (clear auto-Shift, then latch manual Shift) to type `"`.
        controller.press(key("shift-left"))
        controller.press(key("shift-left"))
        controller.press(key("key-'"))
        expect(!controller.modifiers.isAutoShifted, "closing quote consumes Shift and does not re-latch")
        controller.press(key("space"))
        expect(!controller.modifiers.isAutoShifted, "Space after closing quote leaves Shift off")

        controller.typingAids.autoSpace = false
        controller.typingAids.smartQuotes = false
        controller.focusMoved()
        controller.focusChanged(to: mirrored("He said \"hi.\""))
        controller.press(key("space"))
        expect(!controller.modifiers.isAutoShifted, "straight closing quote before Space leaves Shift off")
    }

    test("tapping Shift or Caps Lock cancels auto-Shift without locking") {
        let (controller, sink) = try makeAidedController()
        controller.focusChanged(to: mirrored("Hi"))
        controller.press(key("key-."))
        expect(controller.modifiers.isAutoShifted)

        controller.press(key("shift-left"))
        expect(!controller.modifiers.active.contains(.shift), "Shift cleared")
        expect(!controller.modifiers.locked.contains(.shift), "Shift not locked")

        controller.press(key("key-."))
        // Consecutive period does not add space or latch Shift; type a fresh sentence end.
        controller.focusMoved()
        controller.focusChanged(to: mirrored("Hi"))
        controller.press(key("key-."))
        expect(controller.modifiers.isAutoShifted)
        controller.press(key("capslock"))
        expect(!controller.modifiers.isAutoShifted, "Caps Lock clears auto-Shift")
        controller.press(key("shift-left"))
        sink.reset()
        controller.press(key("key-a"))
        expect(sink.downs.contains { $0.key == 0 && !$0.flags.contains(.shift) }, "lowercase a posted")
    }

    test("navigation keys, Delete, Forward Delete, wordInserted, and context changes clear auto-Shift") {
        let disablingKeys = [
            "arrow-left", "arrow-right", "arrow-up", "arrow-down",
            "home", "end", "page-up", "page-down",
            "delete", "forward-delete",
        ]
        for id in disablingKeys {
            let (controller, sink) = try makeAidedController()
            controller.focusChanged(to: mirrored("Hi"))
            controller.press(key("key-."))
            expect(controller.modifiers.isAutoShifted, "precondition \(id)")
            sink.reset()
            controller.press(key(id))
            expect(!controller.modifiers.isAutoShifted, "\(id) clears auto-Shift")
            expect(!controller.modifiers.active.contains(.shift), "\(id) leaves Shift off")
            expect(sink.downs.allSatisfy { !$0.flags.contains(.shift) }, "\(id) posted unshifted")
        }

        for event in ["word", "focus", "app", "mode", "other", "macShift", "macCaps", "aidOff", "private"] {
            let store = MemoryPrivateTexts()
            store.texts["secret"] = "1 Main Street"
            let (controller, _) = try makeAidedController(privateTexts: store)
            controller.focusChanged(to: mirrored("Hi"))
            controller.press(key("key-."))
            expect(controller.modifiers.isAutoShifted, "precondition \(event)")
            switch event {
            case "word":
                controller.wordInserted()
            case "focus":
                controller.focusMoved()
            case "app":
                controller.appChanged(name: "Notes")
            case "mode":
                controller.mode = .talk
            case "other":
                controller.otherInputPressed()
            case "macShift":
                controller.macModifiersChanged(.shift)
            case "macCaps":
                controller.macModifiersChanged(.capsLock)
            case "aidOff":
                controller.typingAids.autoCapital = false
            default:
                controller.perform(.privateText("secret"))
            }
            expect(!controller.modifiers.isAutoShifted, "\(event) clears auto-Shift")
        }
    }

    test("VS Code, search fields, combo boxes, local echo, and password fields suppress auto-Shift") {
        let (controller, sink) = try makeAidedController()
        // Local echo: auto-space still acts, auto-Shift never latches.
        controller.press(key("key-a"))
        controller.press(key("key-."))
        expectEqual(sink.typed, [".", " "])
        expect(!controller.modifiers.isAutoShifted, "local echo suppresses auto-Shift")

        // VS Code bundleIdentifier suppresses auto-capitalization.
        controller.focusMoved()
        controller.focusChanged(to: mirrored("Hi", bundleIdentifier: "com.microsoft.VSCode"))
        expect(!controller.allowsAutoCapital, "VS Code disables allowsAutoCapital")
        controller.press(key("key-."))
        expect(!controller.modifiers.isAutoShifted, "VS Code suppresses auto-Shift")
        controller.mode = .talk
        expect(controller.allowsAutoCapital, "Talk mode ignores Type field bundle")
        controller.mode = .type

        for field in [
            mirrored("Hi", role: "AXSearchField"),
            mirrored("Hi", role: "AXComboBox"),
            mirrored("Hi", role: "AXTextField", subrole: "AXSearchField"),
        ] {
            controller.focusMoved()
            controller.focusChanged(to: field)
            expect(!controller.allowsAutoCapital, field.role)
            controller.press(key("key-."))
            expect(!controller.modifiers.isAutoShifted, field.role)
        }

        // Password field gets neither auto-space nor auto-Shift.
        controller.focusMoved()
        sink.reset()
        controller.focusChanged(
            to: FocusedField(
                appName: "Safari", role: "AXTextField", subrole: "AXSecureTextField", isEditable: true,
                isSecure: true, text: nil, selection: NSRange(location: 0, length: 0)))
        controller.press(key("key-a"))
        controller.press(key("key-."))
        expect(!sink.typed.contains(" "), "password field gets no auto-space")
        expect(!controller.modifiers.isAutoShifted, "password field gets no auto-Shift")
    }

    test("numbers after suggestion spaces and post-word punctuation keep the space on the keyboard") {
        let (controller, sink) = try makeAidedController()
        // Picked word "Wait " + "1" -> keeps space (no Delete posted).
        controller.focusChanged(to: mirrored("Wait "))
        controller.wordInserted()
        sink.reset()
        controller.press(key("key-1"))
        let wordDeletes = sink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(wordDeletes.count, 0, "Wait + 1 keeps suggestion space")

        // "Step" + ":" -> "Step: ", then + "1" -> keeps space.
        controller.focusMoved()
        controller.focusChanged(to: mirrored("Step"))
        controller.press(key("shift-left"))
        controller.press(key("key-;"))
        sink.reset()
        controller.press(key("key-1"))
        let colonDeletes = sink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(colonDeletes.count, 0, "Step: + 1 keeps punctuation space")

        // "Done" + "." -> "Done. ", then + "1" (with auto-Shift still active!) -> types "1" (not "!"), keeps space, and consumes auto-Shift.
        controller.focusMoved()
        controller.focusChanged(to: mirrored("Done"))
        sink.reset()
        controller.press(key("key-."))
        expect(controller.modifiers.isAutoShifted)
        expect(!sink.posted.contains { $0.virtualKey == 56 && $0.isDown }, "auto-Shift does not pre-hold OS Shift")
        sink.reset()
        controller.press(key("key-1"))
        let periodDeletes = sink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(periodDeletes.count, 0, "Done. + 1 keeps punctuation space")
        expectEqual(sink.downs.map(\.key), [18], "key-1 posted")
        expectEqual(sink.downs.first?.flags.contains(.shift), false, "auto-Shift does not shift digit key-1 to !")
        expect(!controller.modifiers.isAutoShifted, "pressing digit consumes auto-Shift")
    }

    test("Space and Return right after an automatic space avoid double or trailing spaces") {
        let (controller, sink) = try makeAidedController()
        var submitted = 0
        controller.onSubmit = { submitted += 1 }

        // "Hi" + "." -> ". ", then Space replaces the automatic space instead of doubling it, and keeps auto-Shift.
        controller.focusChanged(to: mirrored("Hi"))
        controller.press(key("key-."))
        sink.reset()
        controller.press(key("space"))
        let spaceDeletes = sink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(spaceDeletes.count, 1, "Space deletes pending automatic space")
        expect(controller.modifiers.isAutoShifted, "Space after period keeps auto-Shift")

        // A second Space does not delete and clears auto-Shift.
        sink.reset()
        controller.press(key("space"))
        let secondSpaceDeletes = sink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(secondSpaceDeletes.count, 0, "second Space keeps user space")
        expect(!controller.modifiers.isAutoShifted, "second Space clears auto-Shift")

        // "Hi" + "." -> ". ", then Return deletes the trailing automatic space, fires onSubmit, and posts plain Return.
        controller.focusMoved()
        controller.focusChanged(to: mirrored("Hi"))
        controller.press(key("key-."))
        sink.reset()
        controller.press(key("return"))
        let returnDeletes = sink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        let returnDowns = sink.downs.filter { $0.key == VirtualKey.return.rawValue }
        expectEqual(returnDeletes.count, 1, "Return deletes trailing automatic space")
        expectEqual(returnDowns.count, 1)
        expectEqual(returnDowns.first?.flags.contains(.shift), false, "plain Return posted")
        expectEqual(submitted, 1, "onSubmit fired despite auto-Shift")
        expect(controller.modifiers.isAutoShifted, "Return after period latches auto-Shift for new line")
    }

    test("a comma right after a picked word replaces the space, while lagging mirrors keep it and caret moves clear it") {
        let (pickedController, pickedSink) = try makeAidedController()
        pickedController.focusChanged(to: mirrored("thanks "))
        pickedController.wordInserted()
        pickedSink.reset()
        pickedController.press(key("key-,"))
        let pickedDeletes = pickedSink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(pickedDeletes.count, 1)
        expectEqual(pickedSink.typed, [",", " "])

        // Lagging intermediate mirror after typing punctuation keeps the tracked space.
        let (lagController, lagSink) = try makeAidedController()
        lagController.focusChanged(to: mirrored("thanks"))
        lagController.press(key("key-,"))
        // Target app reports intermediate "thanks," before the space lands.
        lagController.focusChanged(to: mirrored("thanks,"))
        lagSink.reset()
        lagController.press(key("key-."))
        let lagDeletes = lagSink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(lagDeletes.count, 1, "lagging snapshot preserved pending automatic space")
        expectEqual(lagSink.typed, ["."], "consecutive punctuation suppresses second space")

        // Caret moving away inside the same field clears the tracked automatic space.
        let (moveController, moveSink) = try makeAidedController()
        moveController.focusChanged(to: mirrored("Hello world. Hi"))
        moveController.press(key("key-."))
        moveController.focusChanged(to: mirrored("Hello world. Hi. "))
        // Caret moves to offset 6 (right after "Hello "), which also ends with a space!
        moveController.focusChanged(to: mirrored("Hello world. Hi. ", caret: 6))
        moveSink.reset()
        moveController.press(key("key-,"))
        let moveDeletes = moveSink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(moveDeletes.count, 0, "moving caret to another space clears tracked space")

        // Focus move, app change, mode change, and external input also clear tracked space.
        for clear in ["focus", "app", "mode", "other"] {
            let (controller, sink) = try makeAidedController()
            controller.focusChanged(to: mirrored("thanks "))
            controller.wordInserted()
            switch clear {
            case "focus":
                controller.focusMoved()
                controller.focusChanged(to: mirrored("other "))
            case "app":
                controller.appChanged(name: "Notes")
                controller.focusChanged(to: mirrored("other "))
            case "mode":
                controller.mode = .talk
                controller.mode = .type
                controller.focusChanged(to: mirrored("thanks "))
            default:
                controller.otherInputPressed()
            }
            sink.reset()
            controller.press(key("key-,"))
            let deletes = sink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
            expectEqual(deletes.count, 0, clear)
        }
    }

    test("CandidateRequest prepends a zero-width space when auto-capitalization is off") {
        let context = PredictionContext(text: "hello", caret: 5, mode: .type, said: [])
        let on = CandidateRequest(context: context, autoCapital: true)
        expectEqual(on.text, "hello")
        expectEqual(on.caret, NSRange(location: 5, length: 0))
        let off = CandidateRequest(context: context, autoCapital: false)
        expectEqual(off.text, "\u{200B}hello")
        expectEqual(off.caret, NSRange(location: 6, length: 0))
    }
}
