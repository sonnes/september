import Foundation
import SeptemberKit

@MainActor
func mirrorTests() {
    test("a long field is read in a window around the selection") {
        let middle = FocusedField.readWindow(
            count: 10_000, selection: NSRange(location: 5_000, length: 3), radius: 200)
        expectEqual(middle.window, NSRange(location: 4_800, length: 403))
        expectEqual(middle.selection, NSRange(location: 200, length: 3))

        let start = FocusedField.readWindow(
            count: 10_000, selection: NSRange(location: 50, length: 0), radius: 200)
        expectEqual(start.window, NSRange(location: 0, length: 400))
        expectEqual(start.selection, NSRange(location: 50, length: 0))

        let end = FocusedField.readWindow(
            count: 10_000, selection: NSRange(location: 9_990, length: 0), radius: 200)
        expectEqual(end.window, NSRange(location: 9_790, length: 210))
        expectEqual(end.selection, NSRange(location: 200, length: 0))
    }

    func field(
        text: String? = "hello",
        selection: NSRange? = NSRange(location: 5, length: 0),
        role: String = "AXTextArea",
        editable: Bool = true,
        secure: Bool = false
    ) -> FocusedField {
        FocusedField(
            appName: "TextEdit",
            role: role,
            isEditable: editable,
            isSecure: secure,
            text: text,
            selection: selection
        )
    }

    test("a readable field is mirrored with its caret") {
        expectEqual(field().display, .mirrored(text: "hello", caret: 5, selectionLength: 0))
    }

    test("a selection comes through as a length") {
        let selected = field(text: "hello", selection: NSRange(location: 1, length: 3))
        expectEqual(selected.display, .mirrored(text: "hello", caret: 1, selectionLength: 3))
    }

    test("the caret is clamped to the text") {
        let past = field(text: "hi", selection: NSRange(location: 99, length: 4))
        expectEqual(past.display, .mirrored(text: "hi", caret: 2, selectionLength: 0))
    }

    test("a field with no selection puts the caret at the end") {
        expectEqual(field(selection: nil).display, .mirrored(text: "hello", caret: 5, selectionLength: 0))
    }

    test("a secure field is never mirrored") {
        expectEqual(field(text: "", role: "AXTextField", secure: true).display, .secure)
    }

    test("a field the app exposes no text for is not mirrored") {
        expect(field(text: nil).display == nil)
    }

    test("a read-only field is not mirrored") {
        expect(field(editable: false).display == nil)
    }

    test("caret offsets are UTF-16, the same units the accessibility API uses") {
        let emoji = field(text: "🙂ok", selection: NSRange(location: 2, length: 0))
        expectEqual(emoji.display, .mirrored(text: "🙂ok", caret: 2, selectionLength: 0))
        expectEqual(InputMirror.split("🙂ok", caret: 2, selectionLength: 0).before, "🙂")
    }

    test("splitting a mirrored line gives the three runs the bar draws") {
        let parts = InputMirror.split("hello", caret: 1, selectionLength: 3)
        expectEqual(parts.before, "h")
        expectEqual(parts.selected, "ell")
        expectEqual(parts.after, "o")
    }

    test("the bar draws only the line that holds the caret") {
        let text = "# Title\n\nFirst line\nSecond line"
        let caret = (text as NSString).range(of: "line\nSecond").location
        let parts = InputMirror.caretLine(text, caret: caret, selectionLength: 0)
        expectEqual(parts.before, "First ")
        expectEqual(parts.selected, "")
        expectEqual(parts.after, "line")
    }

    test("the caret on an empty line or at the end of the text gives that line") {
        let text = "one\n\ntwo"
        expectEqual(InputMirror.caretLine(text, caret: 4, selectionLength: 0).before, "")
        expectEqual(InputMirror.caretLine(text, caret: 4, selectionLength: 0).after, "")
        expectEqual(InputMirror.caretLine(text, caret: 8, selectionLength: 0).before, "two")
        expectEqual(InputMirror.caretLine("end\n", caret: 4, selectionLength: 0).before, "")
    }

    test("a selection that crosses lines shows its first line up to the end of that line") {
        let parts = InputMirror.caretLine("ab\ncd\nef", caret: 1, selectionLength: 5)
        expectEqual(parts.before, "a")
        expectEqual(parts.selected, "b")
        expectEqual(parts.after, "")
    }

    test("split clamps an out-of-bounds caret safely") {
        let past = InputMirror.split("hi", caret: 99, selectionLength: 3)
        expectEqual(past.before, "hi")
        expectEqual(past.selected, "")
        expectEqual(past.after, "")
    }

    test("a caret line keeps an emoji whole") {
        let parts = InputMirror.caretLine("x\n🙂ok", caret: 4, selectionLength: 0)
        expectEqual(parts.before, "🙂")
        expectEqual(parts.after, "ok")
    }

    test("marker read assembly strips U+FEFF spacers across inline chips and keeps UTF-16 caret exact") {
        // Reproduces LittleWork's inline [september] void chip wrapped in U+FEFF spacers.
        let chipRead = FocusedField.cleanMarkerRead(
            before: "\u{FEFF}[september]\u{FEFF} check auto capitalization and caret logic when input is like thi",
            selected: "",
            after: "\u{FEFF}"
        )
        let expectedText = "[september] check auto capitalization and caret logic when input is like thi"
        expectEqual(chipRead.text, expectedText)
        expectEqual(chipRead.selection, NSRange(location: expectedText.utf16.count, length: 0))

        let chipField = FocusedField(
            appName: "LittleWork",
            bundleIdentifier: "app.littlework.desktop",
            role: "AXTextArea",
            isEditable: true,
            isSecure: false,
            text: chipRead.text,
            selection: chipRead.selection
        )
        let mirror = try expectValue(chipField.display)
        let context = try expectValue(PredictionContext(input: mirror, mode: .type, said: []))
        expectEqual(context.partialWord, "thi")
        expectEqual(context.following, "")

        // Non-empty selection with leading, middle, and trailing U+FEFF spacers and surrogate-pair emoji.
        let emojiRead = FocusedField.cleanMarkerRead(
            before: "\u{FEFF}🙂 hi \u{FEFF}",
            selected: "\u{FEFF}👩🏽‍💻!\u{FEFF}",
            after: "\u{FEFF} bye\u{FEFF}"
        )
        expectEqual(emojiRead.text, "🙂 hi 👩🏽‍💻! bye")
        expectEqual(
            emojiRead.selection,
            NSRange(location: ("🙂 hi " as NSString).length, length: ("👩🏽‍💻!" as NSString).length)
        )
        let split = InputMirror.split(
            emojiRead.text,
            caret: emojiRead.selection.location,
            selectionLength: emojiRead.selection.length
        )
        expectEqual(split.before, "🙂 hi ")
        expectEqual(split.selected, "👩🏽‍💻!")
        expectEqual(split.after, " bye")
    }

    test("fallback read cleaning strips U+FEFF before, inside, and after selection and clamps nil selection") {
        // "\u{FEFF}ab\u{FEFF} " (5 UTF-16) + "\u{FEFF}cd\u{FEFF}🙂" (6 UTF-16) + "\u{FEFF}ef" (3 UTF-16)
        let raw = "\u{FEFF}ab\u{FEFF} \u{FEFF}cd\u{FEFF}🙂\u{FEFF}ef"
        let cleaned = FocusedField.cleanFallbackRead(
            text: raw,
            selection: NSRange(location: 5, length: 6)
        )
        expectEqual(cleaned.text, "ab cd🙂ef")
        expectEqual(cleaned.selection, NSRange(location: 3, length: 4))
        let split = InputMirror.split(
            cleaned.text,
            caret: cleaned.selection.location,
            selectionLength: cleaned.selection.length
        )
        expectEqual(split.before, "ab ")
        expectEqual(split.selected, "cd🙂")
        expectEqual(split.after, "ef")

        let collapsed = FocusedField.cleanFallbackRead(
            text: "\u{FEFF}hello\u{FEFF}",
            selection: NSRange(location: 6, length: 0)
        )
        expectEqual(collapsed.text, "hello")
        expectEqual(collapsed.selection, NSRange(location: 5, length: 0))

        let nilSelection = FocusedField.cleanFallbackRead(
            text: "\u{FEFF}hello\u{FEFF}",
            selection: nil
        )
        expectEqual(nilSelection.text, "hello")
        expectEqual(nilSelection.selection, NSRange(location: 5, length: 0))
    }

    test("FocusedField propagates bundleIdentifier through snapshots and controller focus updates") {
        let snapshot = FieldSnapshot(
            text: "const x = 1",
            start: 0,
            selection: NSRange(location: 11, length: 0),
            length: 11
        )
        let vsCode = snapshot.focusedField(
            appName: "Code",
            bundleIdentifier: "com.microsoft.VSCode",
            role: "AXTextArea",
            subrole: nil
        )
        expectEqual(vsCode.bundleIdentifier, "com.microsoft.VSCode")

        let (controller, _) = try makeController()
        controller.focusChanged(to: vsCode)
        expectEqual(controller.focusedField?.bundleIdentifier, "com.microsoft.VSCode")
    }
}

@MainActor
func focusTests() {
    let editable = FocusedField(
        appName: "TextEdit",
        role: "AXTextArea",
        isEditable: true,
        isSecure: false,
        text: "hello",
        selection: NSRange(location: 5, length: 0)
    )

    test("with nothing focused the bar shows what we typed ourselves") {
        let (controller, _) = try makeController()
        controller.focusChanged(to: nil)
        controller.perform(.text("x"))
        expectEqual(controller.input, .local(text: "x"))
    }

    test("only the secure text field subrole marks a password field") {
        expect(FocusedField.isSecure(subrole: FocusedField.secureSubrole))
        expect(!FocusedField.isSecure(subrole: "AXSearchField"))
        expect(!FocusedField.isSecure(subrole: nil))
    }

    test("focusing a readable field mirrors it instead of our echo") {
        let (controller, _) = try makeController()
        controller.perform(.text("x"))
        controller.focusChanged(to: editable)
        expectEqual(controller.input, .mirrored(text: "hello", caret: 5, selectionLength: 0))
        controller.focusChanged(to: nil)
        expectEqual(controller.input, .local(text: ""), "the local buffer is dropped while mirroring")
    }

    test("the mirror follows the field as it changes") {
        let (controller, _) = try makeController()
        controller.focusChanged(to: editable)
        var typed = editable
        typed.text = "hello!"
        typed.selection = NSRange(location: 6, length: 0)
        controller.focusChanged(to: typed)
        expectEqual(controller.input, .mirrored(text: "hello!", caret: 6, selectionLength: 0))
    }

    test("leaving a mirrored field falls back to a fresh local echo") {
        let (controller, _) = try makeController()
        controller.focusChanged(to: editable)
        controller.focusChanged(to: nil)
        expectEqual(controller.input, .local(text: ""))
    }

    test("a secure field shows nothing and clears what we typed") {
        let (controller, _) = try makeController()
        controller.perform(.text("secr"))
        var secure = editable
        secure.isSecure = true
        secure.text = ""
        controller.focusChanged(to: secure)
        expectEqual(controller.input, .secure)
        controller.focusChanged(to: nil)
        expectEqual(controller.input, .local(text: ""), "a password must not sit in our buffer")
    }

    test("typing into a secure field never reaches the buffer") {
        let (controller, sink) = try makeController()
        var secure = editable
        secure.isSecure = true
        controller.focusChanged(to: secure)
        controller.perform(.text("pw"))
        controller.focusChanged(to: nil)
        expectEqual(controller.input, .local(text: ""))
        expectEqual(sink.typed, ["pw"], "the keystroke still goes through")
    }

    test("the app name comes from the focused field, not just the frontmost app") {
        let (controller, _) = try makeController()
        controller.focusChanged(to: editable)
        expectEqual(controller.frontmostAppName, "TextEdit")
    }

    test("a field with no app name keeps the name we have") {
        let (controller, _) = try makeController()
        controller.appChanged(name: "Safari")
        var unnamed = editable
        unnamed.appName = nil
        controller.focusChanged(to: unnamed)
        expectEqual(controller.frontmostAppName, "Safari")
    }

    test("switching apps drops what we typed into the last one") {
        let (controller, _) = try makeController()
        controller.perform(.text("draft"))
        controller.appChanged(name: "Safari")
        expectEqual(controller.input, .local(text: ""))
    }

    test("switching apps drops the field we were mirroring") {
        let (controller, _) = try makeController()
        controller.focusChanged(to: editable)
        controller.appChanged(name: "Safari")
        expectEqual(controller.input, .local(text: ""), "the old app's text is not ours to show")
        expect(controller.focusedField == nil)
    }

    test("the app name is unknown until an app reports one") {
        let (controller, _) = try makeController()
        expect(controller.frontmostAppName == nil)
        controller.appChanged(name: "Safari")
        controller.appChanged(name: nil)
        expect(controller.frontmostAppName == nil, "a nameless app keeps no stale name")
    }

    test("switching apps swaps the name") {
        let (controller, _) = try makeController()
        controller.appChanged(name: "Visual Studio Code")
        expectEqual(controller.frontmostAppName, "Visual Studio Code")
    }
}
