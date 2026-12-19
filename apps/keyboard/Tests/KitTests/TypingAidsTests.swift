import Foundation
import SeptemberKit

private func key(_ id: String) -> KeyDefinition {
    KeyboardLayout.rows.lazy.flatMap(\.keys).first { $0.id == id }!
}

private func mirrored(_ text: String) -> FocusedField {
    FocusedField(
        appName: "Messages", role: "AXTextArea", isEditable: true, isSecure: false, text: text,
        selection: NSRange(location: text.utf16.count, length: 0))
}

@MainActor
private func makeAidedController() throws -> (KeyboardController, RecordingSink) {
    let (controller, sink) = try makeController()
    controller.typingAids = TypingAids()
    return (controller, sink)
}

@MainActor
func typingAidsTests() {
    let aids = TypingAids()

    // MARK: The rules

    test("a mark that ends a clause gets a space after it") {
        for mark in [".", ",", ";", ":", "?", "!"] {
            let plan = aids.plan(typing: mark, before: "Hello", autoSpaceBefore: false)
            expectEqual(plan, TypingAids.Plan(deleteBefore: 0, text: mark + " ", addsSpace: true))
        }
    }

    test("a mark in a number, an email address, or a URL gets no space") {
        for before in ["3", "10", "ravi@x", "https://x", "www.x"] {
            let plan = aids.plan(typing: ".", before: before, autoSpaceBefore: false)
            expectEqual(plan.text, ".", before)
            expect(!plan.addsSpace, before)
        }
    }

    test("punctuation after a space that the keyboard added removes that space") {
        let plan = aids.plan(typing: ",", before: "thanks ", autoSpaceBefore: true)
        expectEqual(plan, TypingAids.Plan(deleteBefore: 1, text: ", ", addsSpace: true))
        let quote = aids.plan(typing: ")", before: "thanks ", autoSpaceBefore: true)
        expectEqual(quote.deleteBefore, 1)
    }

    test("a letter after a space that the keyboard added keeps the space") {
        let plan = aids.plan(typing: "w", before: "Hello, ", autoSpaceBefore: true)
        expectEqual(plan, TypingAids.Plan(deleteBefore: 0, text: "w", addsSpace: false))
    }

    test("a space that the user typed stays before punctuation") {
        let plan = aids.plan(typing: ",", before: "thanks ", autoSpaceBefore: false)
        expectEqual(plan.deleteBefore, 0)
    }

    test("straight quotes become smart quotes that open after a space and close after a word") {
        expectEqual(aids.plan(typing: "\"", before: "", autoSpaceBefore: false).text, "\u{201C}")
        expectEqual(aids.plan(typing: "\"", before: "say ", autoSpaceBefore: false).text, "\u{201C}")
        expectEqual(aids.plan(typing: "\"", before: "say \u{201C}hi", autoSpaceBefore: false).text, "\u{201D}")
        expectEqual(aids.plan(typing: "'", before: "it", autoSpaceBefore: false).text, "\u{2019}")
        expectEqual(aids.plan(typing: "'", before: "(", autoSpaceBefore: false).text, "\u{2018}")
    }

    test("each aid turns off on its own") {
        var off = TypingAids()
        off.autoSpace = false
        off.smartQuotes = false
        expectEqual(off.plan(typing: ".", before: "Hello", autoSpaceBefore: false).text, ".")
        expectEqual(off.plan(typing: "\"", before: "", autoSpaceBefore: false).text, "\"")
        expectEqual(off.plan(typing: ",", before: "thanks ", autoSpaceBefore: true).deleteBefore, 0)
    }

    test("a sentence starts in an empty field, after a line break, and after an end mark and a space") {
        for before in [
            "", "Hi.\n", "Hi.\n   ", "See you soon. ", "See you soon.\u{00A0}", "See you soon.\t",
            "Really? ", "Wow! ", "He said \"hi.\" ", "Done (really!) ",
            "नमस्ते। ", "こんにちは。 ", "What\u{203D} ", "すごい！ ",
        ] {
            expect(aids.startsSentence(before: before), before.debugDescription)
        }
        for before in ["Hi", "See you soon.", "e.g, ", "Hello "] {
            expect(!aids.startsSentence(before: before), before.debugDescription)
        }
    }

    // MARK: The keyboard

    test("a period on the keys types the period and a space") {
        let (controller, sink) = try makeAidedController()
        controller.focusChanged(to: mirrored("See you soon"))
        controller.press(key("key-."))
        expectEqual(sink.typed, [".", " "])
    }

    test("a comma right after a picked word replaces the space of the word") {
        let (controller, sink) = try makeAidedController()
        controller.focusChanged(to: mirrored("thanks "))
        controller.wordInserted()
        sink.reset()
        controller.press(key("key-,"))
        let deletes = sink.posted.filter { $0.virtualKey == VirtualKey.delete.rawValue && $0.isDown }
        expectEqual(deletes.count, 1)
        expectEqual(sink.typed, [",", " "])
    }

    test("auto-capitalization latches Shift at the start of a sentence and posts a real shifted key") {
        let (controller, sink) = try makeAidedController()
        controller.focusChanged(to: mirrored("See you soon. "))
        expect(controller.modifiers.latched.contains(.shift), "Shift latched")
        expect(controller.modifiers.isAutoShifted, "marked auto-shifted")
        controller.press(key("key-a"))
        expect(sink.posted.contains { $0.virtualKey == 56 && $0.isDown }, "Shift key down posted")
        expect(sink.downs.contains { $0.key == 0 && $0.flags.contains(.shift) }, "shifted a key posted")
        expect(sink.typed.isEmpty, "not sent as raw unicode")
        expect(!controller.modifiers.active.contains(.shift), "Shift consumed after press")
    }

    test("tapping Shift cancels auto-Shift instead of locking it and stays off on the same mirror") {
        let (controller, _) = try makeAidedController()
        controller.focusChanged(to: mirrored(""))
        expect(controller.modifiers.isAutoShifted)
        controller.press(key("shift-left"))
        expect(!controller.modifiers.active.contains(.shift), "Shift cleared")
        expect(!controller.modifiers.locked.contains(.shift), "Shift not locked")
        controller.focusChanged(to: mirrored(""))
        expect(!controller.modifiers.active.contains(.shift), "same mirror does not re-latch")
    }

    test("fast typing before the mirror updates does not double-capitalize") {
        let (controller, sink) = try makeAidedController()
        controller.focusChanged(to: mirrored(""))
        controller.press(key("key-a"))
        controller.press(key("key-s"))
        let aDown = sink.downs.first { $0.key == 0 }
        let sDown = sink.downs.first { $0.key == 1 }
        expectEqual(aDown?.flags.contains(.shift), true, "first letter shifted")
        expectEqual(sDown?.flags.contains(.shift), false, "second letter stays lowercase")
    }

    test("typing a period latches Shift immediately and a lagging mirror does not re-latch after the next key") {
        let (controller, _) = try makeAidedController()
        controller.focusChanged(to: mirrored("Hi"))
        expect(!controller.modifiers.active.contains(.shift))
        controller.press(key("key-."))
        expect(controller.modifiers.isAutoShifted, "Shift latched right after period and auto-space")
        controller.press(key("key-a"))
        expect(!controller.modifiers.active.contains(.shift), "Shift consumed")
        // Lagging snapshot from before "a" landed must not re-latch Shift.
        controller.focusChanged(to: mirrored("Hi. "))
        expect(!controller.modifiers.active.contains(.shift), "lagging mirror ignored")
        controller.focusChanged(to: mirrored("Hi. A"))
        expect(!controller.modifiers.active.contains(.shift))
    }

    test("deleting back to a sentence start does not re-latch Shift") {
        let (controller, _) = try makeAidedController()
        controller.focusChanged(to: mirrored(""))
        controller.press(key("key-a"))
        controller.press(key("delete"))
        expect(!controller.modifiers.active.contains(.shift))
        controller.focusChanged(to: mirrored(""))
        expect(!controller.modifiers.active.contains(.shift))
    }

    test("Caps Lock and Shift cancel cleanly without auto-Shift overriding lowercase") {
        let (controller, sink) = try makeAidedController()
        controller.focusChanged(to: mirrored(""))
        controller.press(key("capslock"))
        expect(!controller.modifiers.isAutoShifted, "Caps Lock clears auto-Shift")
        controller.press(key("shift-left"))
        sink.reset()
        controller.press(key("key-a"))
        expect(sink.downs.contains { $0.key == 0 && !$0.flags.contains(.shift) }, "lowercase a posted")
    }

    test("search fields, combo boxes, and local echo do not latch auto-Shift") {
        let (controller, _) = try makeAidedController()
        expect(!controller.modifiers.active.contains(.shift), "local echo")
        for role in ["AXSearchField", "AXComboBox"] {
            controller.focusMoved()
            controller.focusChanged(
                to: FocusedField(
                    appName: "Safari", role: role, isEditable: true, isSecure: false, text: "",
                    selection: NSRange(location: 0, length: 0)))
            expect(!controller.modifiers.active.contains(.shift), role)
        }
        controller.focusMoved()
        controller.focusChanged(to: nil)
        expect(!controller.modifiers.active.contains(.shift), "nil focus")
    }

    test("with the capital aid off, Shift stays off and a letter at the start of a sentence stays small") {
        let (controller, sink) = try makeAidedController()
        controller.focusChanged(to: mirrored(""))
        expect(controller.modifiers.isAutoShifted)
        controller.typingAids.autoCapital = false
        expect(!controller.modifiers.active.contains(.shift), "clearing aid drops auto-Shift")
        sink.reset()
        controller.press(key("key-a"))
        expectEqual(sink.downs.map(\.key), [0], "the key of a")
        expect(sink.typed.isEmpty)
    }

    test("auto-space pending clears on focus move, app change, and other input") {
        for clear in ["focus", "app", "other"] {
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

    test("a password field gets no typing aid") {
        let (controller, sink) = try makeAidedController()
        controller.focusChanged(
            to: FocusedField(
                appName: "Safari", role: "AXTextField", subrole: "AXSecureTextField", isEditable: true,
                isSecure: true, text: nil, selection: NSRange(location: 0, length: 0)))
        expect(!controller.modifiers.active.contains(.shift), "no auto-Shift")
        controller.press(key("key-a"))
        controller.press(key("key-."))
        expect(!sink.typed.contains(" "), "no space")
        expect(!sink.downs.contains { $0.key == 0 && $0.flags.contains(.shift) }, "no capital")
    }
}
