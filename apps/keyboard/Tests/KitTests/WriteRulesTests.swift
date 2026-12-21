import Foundation
import SeptemberKit

func writeRulesTests() {
    /// Applies an edit to `text`, and gives the new text with `|` at the
    /// caret, or `[` and `]` around the selection.
    func apply(_ edit: WriteEdit?, to text: String) -> String? {
        guard let edit else { return nil }
        let result = NSString(string: (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement))
        let selection = edit.selection
        if selection.length == 0 { return result.replacingCharacters(in: selection, with: "|") }
        let closed = NSString(string: result.replacingCharacters(in: NSRange(location: selection.upperBound, length: 0), with: "]"))
        return closed.replacingCharacters(in: NSRange(location: selection.location, length: 0), with: "[")
    }
    /// `text` with `|` at the caret: the text and the caret.
    func at(_ marked: String) -> (String, NSRange) {
        let ns = marked as NSString
        let caret = ns.range(of: "|")
        if caret.location != NSNotFound { return (ns.replacingCharacters(in: caret, with: ""), NSRange(location: caret.location, length: 0)) }
        let open = ns.range(of: "[[sel:")
        let close = ns.range(of: ":sel]]")
        let inner = NSRange(location: open.upperBound, length: close.location - open.upperBound)
        let text = ns.substring(to: open.location) + ns.substring(with: inner) + ns.substring(from: close.upperBound)
        return (text, NSRange(location: open.location, length: inner.length))
    }

    test("Return continues a list, an ordered list, a task, and a quote, with the indent") {
        for (before, after) in [
            ("- one|", "- one\n- |"),
            ("  * two|", "  * two\n  * |"),
            ("3. three|", "3. three\n4. |"),
            ("- [x] done|", "- [x] done\n- [ ] |"),
            ("> said|", "> said\n> |"),
            ("- one|two", "- one\n- |two"),
        ] {
            let (text, selection) = at(before)
            expectEqual(apply(WriteRules.newline(in: text, selection: selection), to: text), after, before)
        }
    }

    test("Return on an empty marker clears it, and Return elsewhere is a plain new line") {
        for before in ["- |", "1. |", "- [ ] |", "> |", "  - |"] {
            let (text, selection) = at(before)
            expectEqual(apply(WriteRules.newline(in: text, selection: selection), to: text), "|", before)
        }
        let (text, selection) = at("Plain|")
        expectEqual(WriteRules.newline(in: text, selection: selection), nil)
    }

    test("typing [ ] at the start of a line makes a task") {
        expectEqual(apply(WriteRules.afterTyping(in: "[ ] ", caret: 4), to: "[ ] "), "- [ ] |")
        expectEqual(apply(WriteRules.afterTyping(in: "a\n  [ ] ", caret: 8), to: "a\n  [ ] "), "a\n  - [ ] |")
        expectEqual(WriteRules.afterTyping(in: "- [ ] ", caret: 6), nil)
        expectEqual(WriteRules.afterTyping(in: "x [ ] ", caret: 6), nil)
    }

    test("Tab and Shift-Tab indent and outdent list lines, and code") {
        let (text, selection) = at("- one\n- tw|o")
        expectEqual(apply(WriteRules.indent(in: text, selection: selection, outdent: false), to: text), "- one\n  - tw|o")
        let (nested, inner) = at("  - tw|o")
        expectEqual(apply(WriteRules.indent(in: nested, selection: inner, outdent: true), to: nested), "- tw|o")
        let (code, caret) = at("```\nlet| x\n```")
        expectEqual(apply(WriteRules.indent(in: code, selection: caret, outdent: false), to: code), "```\nlet  | x\n```")
        let (plain, plainCaret) = at("Plain|")
        expectEqual(WriteRules.indent(in: plain, selection: plainCaret, outdent: false), nil)
    }

    test("Bold, Italic, Code, and Strikethrough wrap and unwrap the selection") {
        let (text, selection) = at("say [[sel:hi:sel]] now")
        expectEqual(apply(WriteRules.wrap(in: text, selection: selection, marker: "**"), to: text), "say **[hi]** now")
        let (bold, inner) = at("say **[[sel:hi:sel]]** now")
        expectEqual(apply(WriteRules.wrap(in: bold, selection: inner, marker: "**"), to: bold), "say [hi] now")
        let (whole, all) = at("say [[sel:**hi**:sel]] now")
        expectEqual(apply(WriteRules.wrap(in: whole, selection: all, marker: "**"), to: whole), "say [hi] now")
        let (code, codeSelection) = at("[[sel:x:sel]]")
        expectEqual(apply(WriteRules.wrap(in: code, selection: codeSelection, marker: "`"), to: code), "`[x]`")
    }

    test("a mark on an empty selection puts the caret inside, and steps out before its end") {
        let (text, caret) = at("say |")
        expectEqual(apply(WriteRules.wrap(in: text, selection: caret, marker: "*"), to: text), "say *|*")
        let (inside, before) = at("say *hi|*")
        expectEqual(apply(WriteRules.wrap(in: inside, selection: before, marker: "*"), to: inside), "say *hi*|")
    }

    test("Command-K links the selection, with a URL from the clipboard") {
        let (text, selection) = at("see [[sel:docs:sel]]")
        expectEqual(apply(WriteRules.link(in: text, selection: selection, url: "https://a.com"), to: text), "see [docs](https://a.com)|")
        expectEqual(apply(WriteRules.link(in: text, selection: selection, url: nil), to: text), "see [docs](|)")
    }

    test("Command-Option-1 to 6 set and clear the heading of the line") {
        let (text, caret) = at("Plans|")
        expectEqual(apply(WriteRules.heading(level: 2, in: text, selection: caret), to: text), "## Plans|")
        let (heading, inside) = at("## Pl|ans")
        expectEqual(apply(WriteRules.heading(level: 2, in: heading, selection: inside), to: heading), "Pl|ans")
        expectEqual(apply(WriteRules.heading(level: 1, in: heading, selection: inside), to: heading), "# Pl|ans")
        let (list, item) = at("- it|em")
        expectEqual(apply(WriteRules.heading(level: 1, in: list, selection: item), to: list), "# it|em")
    }

    test("a click on a checkbox toggles the task") {
        expectEqual(WriteRules.toggleTask(in: "- [ ] call" as NSString, line: 0), WriteEdit(range: NSRange(location: 3, length: 1), replacement: "x", selection: NSRange(location: 4, length: 0)))
        expectEqual(WriteRules.toggleTask(in: "a\n  - [x] call" as NSString, line: 2)?.replacement, " ")
        expectEqual(WriteRules.toggleTask(in: "- call" as NSString, line: 0), nil)
    }

    test("the caret of the input bar leaves out the structural prefix of its line") {
        expectEqual(WriteRules.caret(in: "# ", selection: NSRange(location: 2, length: 0)), EditorCaret(text: "", caret: 0, length: 0))
        expectEqual(WriteRules.caret(in: "# Hi\n- [ ] call", selection: NSRange(location: 15, length: 0)), EditorCaret(text: "call", caret: 4, length: 0))
        expectEqual(WriteRules.caret(in: "  - item", selection: NSRange(location: 5, length: 2)), EditorCaret(text: "item", caret: 1, length: 2))
        expectEqual(WriteRules.caret(in: "> quote", selection: NSRange(location: 1, length: 0)), EditorCaret(text: "> quote", caret: 1, length: 0))
        expectEqual(WriteRules.caret(in: "one\ntwo", selection: NSRange(location: 1, length: 5)), EditorCaret(text: "one", caret: 1, length: 5), "a selection over two lines keeps its length")
    }

    test("[[ before the caret gives the query, and the titles that match it") {
        expectEqual(WriteCompletion.token(in: "see [[Gar" as NSString, caret: 9), WriteCompletion.Token(range: NSRange(location: 4, length: 5), query: "Gar"))
        expectEqual(WriteCompletion.token(in: "see [[Gar]] x" as NSString, caret: 13), nil)
        expectEqual(WriteCompletion.token(in: "[[" as NSString, caret: 2)?.query, "")
        let titles = ["Garden Plans", "Old Garden", "Notes", "garlic", "a", "b", "c", "d", "e"]
        expectEqual(WriteCompletion.matches(titles, query: "gar"), ["Garden Plans", "garlic", "Old Garden"])
        expectEqual(WriteCompletion.matches(titles, query: "").count, 6)
    }

    test("a completion writes the title and closes the link once") {
        let token = WriteCompletion.Token(range: NSRange(location: 4, length: 5), query: "Gar")
        expectEqual(apply(WriteCompletion.complete(token, title: "Garden", in: "see [[Gar" as NSString), to: "see [[Gar"), "see [[Garden]]|")
        expectEqual(apply(WriteCompletion.complete(token, title: "Garden", in: "see [[Gar]]" as NSString), to: "see [[Gar]]"), "see [[Garden]]|")
    }

    test("Find gives each match, with no regard to case") {
        expectEqual(WriteFind.matches(of: "ab", in: "Ab xab AB" as NSString), [
            NSRange(location: 0, length: 2), NSRange(location: 4, length: 2), NSRange(location: 7, length: 2),
        ])
        expectEqual(WriteFind.matches(of: "", in: "abc" as NSString), [])
        expectEqual(WriteFind.count(current: 1, total: 3), "2 of 3")
        expectEqual(WriteFind.count(current: nil, total: 0), "No matches")
    }
}
