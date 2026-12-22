import Foundation
import SeptemberKit

func writeMarkdownTests() {
    func kind(_ line: String, inFence: Bool = false) -> WriteLineKind {
        WriteLine.parse(line, inFence: inFence).kind
    }

    test("a line gives its block and the length of its structural prefix") {
        expectEqual(WriteLine.parse("# Title", inFence: false), WriteLine(kind: .heading(level: 1), indent: 0, prefixLength: 2))
        expectEqual(WriteLine.parse("###### Six", inFence: false).kind, .heading(level: 6))
        expectEqual(WriteLine.parse("####### Seven", inFence: false).kind, .body)
        expectEqual(WriteLine.parse("#Tag", inFence: false).kind, .body)
        expectEqual(WriteLine.parse("- one", inFence: false), WriteLine(kind: .bullet, indent: 0, prefixLength: 2))
        expectEqual(WriteLine.parse("  * two", inFence: false), WriteLine(kind: .bullet, indent: 2, prefixLength: 4))
        expectEqual(kind("+ three"), .bullet)
        expectEqual(WriteLine.parse("12. twelve", inFence: false), WriteLine(kind: .ordered(number: 12), indent: 0, prefixLength: 4))
        expectEqual(WriteLine.parse("- [ ] call", inFence: false), WriteLine(kind: .task(checked: false), indent: 0, prefixLength: 6))
        expectEqual(kind("- [x] done"), .task(checked: true))
        expectEqual(kind("- [X] done"), .task(checked: true))
        expectEqual(WriteLine.parse("> quote", inFence: false), WriteLine(kind: .quote, indent: 0, prefixLength: 2))
        expectEqual(kind("plain"), .body)
        expectEqual(kind(""), .blank)
        expectEqual(kind("   "), .blank)
    }

    test("fences, code, rules, and tables are lines of their own") {
        expectEqual(kind("```swift"), .fence)
        expectEqual(kind("~~~"), .fence)
        expectEqual(kind("let x = 1", inFence: true), .code)
        expectEqual(kind("# not a heading", inFence: true), .code)
        expectEqual(kind("```", inFence: true), .fence)
        expectEqual(kind("---"), .rule)
        expectEqual(kind("***"), .rule)
        expectEqual(kind("___"), .rule)
        expectEqual(kind("| a | b |"), .table)
        expectEqual(kind("|---|---|"), .table)
    }

    test("a fence line opens and closes the code below it") {
        expectEqual(WriteLine.fenceState(after: WriteLine.parse("```", inFence: false), inFence: false), true)
        expectEqual(WriteLine.fenceState(after: WriteLine.parse("code", inFence: true), inFence: true), true)
        expectEqual(WriteLine.fenceState(after: WriteLine.parse("```", inFence: true), inFence: true), false)
        expectEqual(WriteLine.fenceState(after: WriteLine.parse("text", inFence: false), inFence: false), false)
    }

    test("inline marks give their spans, with their content inside the delimiters") {
        let spans = WriteInline.spans(in: "a **b** *c* ~~d~~ `e` [f](https://g.com) [[H|I]]" as NSString)
        expectEqual(spans.map(\.kind), [.bold, .italic, .strike, .code, .link(url: "https://g.com"), .wiki(target: "H")])
        expectEqual(spans.map(\.range), [
            NSRange(location: 2, length: 5), NSRange(location: 8, length: 3), NSRange(location: 12, length: 5),
            NSRange(location: 18, length: 3), NSRange(location: 22, length: 18), NSRange(location: 41, length: 7),
        ])
        expectEqual(spans.map(\.content), [
            NSRange(location: 4, length: 1), NSRange(location: 9, length: 1), NSRange(location: 14, length: 1),
            NSRange(location: 19, length: 1), NSRange(location: 23, length: 1), NSRange(location: 45, length: 1),
        ])
    }

    test("underscores mark bold and italic only at word edges, and code hides marks") {
        expectEqual(WriteInline.spans(in: "__b__ _i_" as NSString).map(\.kind), [.bold, .italic])
        expectEqual(WriteInline.spans(in: "snake_case_name" as NSString).map(\.kind), [])
        expectEqual(WriteInline.spans(in: "`**not bold**`" as NSString).map(\.kind), [.code])
        expectEqual(WriteInline.spans(in: "2 * 3 * 4" as NSString).map(\.kind), [])
        expectEqual(WriteInline.spans(in: "[[Plans]]" as NSString).first?.kind, .wiki(target: "Plans"))
    }

    test("a link at an offset gives its target") {
        let line = "Go to [[Plans|my plans]] or [site](https://a.com) or https://b.com/x." as NSString
        expectEqual(WriteInline.link(in: line, at: 10), .wiki(target: "Plans"))
        expectEqual(WriteInline.link(in: line, at: 30), .url("https://a.com"))
        expectEqual(WriteInline.link(in: line, at: 58), .url("https://b.com/x"))
        expectEqual(WriteInline.link(in: line, at: 2), nil)
        expectEqual(WriteInline.link(in: "mail mailto:a@b.com" as NSString, at: 8), .url("mailto:a@b.com"))
    }

    test("an audio tag is an inline mark, outside code, links, and task boxes") {
        let spans = WriteInline.spans(in: "Hi [warmly] `[x]` [[A]] [a](b) [pause 1s]" as NSString)
        let tags = spans.filter {
            if case .audioTag = $0.kind { return true }
            return false
        }
        expectEqual(tags.map(\.kind), [.audioTag(label: "warmly", isPause: false), .audioTag(label: "pause 1s", isPause: true)])
        expectEqual(tags.first?.range, NSRange(location: 3, length: 8))
        expectEqual(tags.first?.content, NSRange(location: 4, length: 6))
        expect(!WriteInline.spans(in: "- [ ] task" as NSString).contains { $0.kind == .audioTag(label: " ", isPause: false) })
    }
}
