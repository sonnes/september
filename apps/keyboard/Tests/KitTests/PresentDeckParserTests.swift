import Foundation
import SeptemberKit

private func parse(_ markdown: String) -> [PresentSlide] {
    PresentDeckParser.parse(markdown).slides
}

@MainActor
func presentDeckParserTests() {
    // Slides

    test("a rule splits the slides") {
        let slides = parse("# One\n\n---\n\n## Two\n\n***\n\n### Three\n")
        expectEqual(slides.count, 3)
        expectEqual(slides.map(\.title), ["One", "Two", "Three"])
    }

    test("with no rule, each top or second heading starts a slide") {
        let slides = parse("Intro words.\n\n# One\n\nSpoken.\n\n### Deep\n\n## Two\n")
        expectEqual(slides.count, 3)
        expectEqual(slides[0].beats.map(\.cleanText), ["Intro words."])
        expectEqual(slides[1].blocks, [.heading(level: 1, text: "One"), .heading(level: 3, text: "Deep")])
        expectEqual(slides[2].title, "Two")
    }

    test("a rule or a heading inside code does not split the slides") {
        let slides = parse("# One\n\n```\n# not a heading\n---\n```\n")
        expectEqual(slides.count, 1)
        expectEqual(slides[0].blocks.count, 2)
    }

    test("a note with no rule and no heading is one slide, and an empty note is one empty slide") {
        let prose = parse("First thought.\n\nSecond thought.")
        expectEqual(prose.count, 1)
        expectEqual(prose[0].layout, .statement)
        expectEqual(prose[0].beats.count, 2)

        for empty in ["", "# ", "\n\n"] {
            let slides = parse(empty)
            expectEqual(slides.count, 1, "for \(empty.debugDescription)")
            expectEqual(slides.first?.layout, .hero)
            expectEqual(slides.first?.blocks, [])
        }
    }

    test("a slide with nothing to show or say goes away") {
        let slides = parse("# One\n\n---\n\n---\n\n// only a comment\n\n---\n\n# Two")
        expectEqual(slides.map(\.title), ["One", "Two"])
    }

    // Comments and beats

    test("a line that starts with two slashes is silent") {
        let slide = parse("# Title\n\n// a note to me\nSpoken line.\n  // indented note")[0]
        expectEqual(slide.beats.map(\.cleanText), ["Spoken line."])
        expectEqual(slide.blocks, [.heading(level: 1, text: "Title")])
    }

    test("a flush-left paragraph is a beat with its tags, its segments, and its place") {
        let markdown = "# Hi\n\n[warmly] Welcome **back**,\neveryone. [pause 0.8s] Let's go.\n\nSecond [laughs] beat."
        let slide = parse(markdown)[0]
        expectEqual(slide.beats.count, 2)
        let beat = slide.beats[0]
        expectEqual(beat.rawText, "[warmly] Welcome **back**, everyone. [pause 0.8s] Let's go.")
        expectEqual(beat.cleanText, "Welcome back, everyone. Let's go.")
        expectEqual(beat.tags, ["warmly", "pause 0.8s"])
        expectEqual(beat.segments, [
            .speech(raw: "[warmly] Welcome back, everyone.", clean: "Welcome back, everyone."),
            .pause(seconds: 0.8),
            .speech(raw: "Let's go.", clean: "Let's go."),
        ])
        let source = (markdown as NSString).substring(with: beat.sourceRange)
        expectEqual(source, "[warmly] Welcome **back**,\neveryone. [pause 0.8s] Let's go.")
        expectEqual(slide.beats[1].cleanText, "Second beat.")
    }

    test("a beat keeps the labels of its links") {
        let beat = parse("See [the docs](https://x.test) and [[Plan|the plan]].")[0].beats[0]
        expectEqual(beat.cleanText, "See the docs and the plan.")
    }

    // Blocks

    test("headings, lists, tasks, and quotes show on the slide in clean text") {
        let markdown = """
            ## A **bold** [[Plan|plan]]

            - one
              - nested `code`
            3. third
            - [x] done
            - [ ] open

            > To be
            > or not
            """
        let slide = parse(markdown)[0]
        expectEqual(slide.blocks, [
            .heading(level: 2, text: "A bold plan"),
            .listItem(style: .bullet, depth: 0, text: "one"),
            .listItem(style: .bullet, depth: 1, text: "nested code"),
            .listItem(style: .ordered(number: 3), depth: 0, text: "third"),
            .listItem(style: .task(checked: true), depth: 0, text: "done"),
            .listItem(style: .task(checked: false), depth: 0, text: "open"),
            .quote(text: "To be\nor not"),
        ])
        expectEqual(slide.beats, [])
    }

    test("fenced and indented code keep their exact text") {
        let slide = parse("# Code\n\n```swift\nlet a = [1]\n  // kept\n```\n\n    indented()\n\tTabbed()\n")[0]
        expectEqual(slide.blocks, [
            .heading(level: 1, text: "Code"),
            .code(text: "let a = [1]\n  // kept", language: "swift"),
            .code(text: "indented()\nTabbed()", language: nil),
        ])
    }

    test("a pipe table shows its header and rows without the separator") {
        let slide = parse("| Name | Age |\n|---|:-:|\n| Ann | **3** |\n| Bo | 4 |")[0]
        expectEqual(slide.blocks, [.table(header: ["Name", "Age"], rows: [["Ann", "3"], ["Bo", "4"]])])
    }

    // Layouts

    test("each slide picks its layout from its blocks") {
        let markdown = """
            # Hero
            ## Sub
            ---
            ## List
            - a
            ---
            ## Split
            - a
            ```
            code()
            ```
            ---
            > Quote
            ## Ann
            ---
            Only spoken.
            ---
            ```
            only code
            ```
            """
        expectEqual(parse(markdown).map(\.layout), [.hero, .titleAndBlocks, .split, .quote, .statement, .titleAndBlocks])
    }

    test("a slide with no beat has a fallback text to speak") {
        let slide = parse("# Plan\n\n- ship [excited] it\n- test\n\n> Done")[0]
        expectEqual(slide.fallbackSpeechText, "Plan\nship it\ntest\nDone")
        expectEqual(parse("Spoken.")[0].fallbackSpeechText, "")
    }
}
