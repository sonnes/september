import Foundation
import SeptemberKit

private func elevenLabs(model: String, voice: String? = "v-me") -> VoiceSettings {
    var settings = VoiceSettings()
    settings.provider = .elevenLabs
    settings.elevenLabsVoiceID = voice
    settings.modelID = model
    return settings
}

@MainActor
func audioTagsTests() {
    // Matching, from packages/core/rules/audio-tags.ts

    test("a tag in square brackets is an audio tag, with its label") {
        let tags = AudioTags.tags(in: "[warmly] Hello [clears throat] there")
        expectEqual(tags.map(\.label), ["warmly", "clears throat"])
        expectEqual(tags.first?.range, NSRange(location: 0, length: 8))
        expect(tags.allSatisfy { !$0.isPause })
    }

    test("a checkbox, a wiki link, and a Markdown link are not audio tags") {
        expectEqual(AudioTags.tags(in: "- [ ] buy milk").count, 0)
        expectEqual(AudioTags.tags(in: "- [x] done and [X] too").count, 0)
        expectEqual(AudioTags.tags(in: "See [[Plan]] and [[Plan|the plan]]").count, 0)
        expectEqual(AudioTags.tags(in: "Read [the docs](https://x.test) now").count, 0)
        expectEqual(AudioTags.tags(in: "Read [the docs][ref] now").count, 0)
        expectEqual(AudioTags.tags(in: "Run `a[0]` and `[warmly]`").count, 0)
    }

    test("a tag holds 1 to 40 characters with no bracket or line break") {
        expectEqual(AudioTags.tags(in: "[]").count, 0)
        expectEqual(AudioTags.tags(in: "[\(String(repeating: "a", count: 41))]").count, 0)
        expectEqual(AudioTags.tags(in: "[\(String(repeating: "a", count: 40))]").count, 1)
        expectEqual(AudioTags.tags(in: "[two\nlines]").count, 0)
    }

    test("a pause tag takes its seconds, clamped, and a bare pause is 0.6 seconds") {
        expectEqual(AudioTags.tags(in: "[pause]").first?.pause, 0.6)
        expectEqual(AudioTags.tags(in: "[pause 1.5s]").first?.pause, 1.5)
        expectEqual(AudioTags.tags(in: "[pause 250ms]").first?.pause, 0.25)
        expectEqual(AudioTags.tags(in: "[pause 30s]").first?.pause, 10)
        expectEqual(AudioTags.tags(in: "[pause 10ms]").first?.pause, 0.1)
        expectEqual(AudioTags.tags(in: "[warmly]").first?.pause, nil)
        expect(AudioTags.containsPerformanceTag("Hi [laughs]"))
        expect(!AudioTags.containsPerformanceTag("Hi [pause 1s] there"))
        expect(!AudioTags.containsPerformanceTag("- [ ] task"))
    }

    // Strip

    test("strip removes tags and the spaces that they leave") {
        expectEqual(AudioTags.strip("[warmly] Hello , [laughs] there [pause 1s]!"), "Hello, there!")
        expectEqual(AudioTags.strip("  Hi   [sighs]   you  "), "Hi you")
        expectEqual(AudioTags.strip("- [ ] keep [[Links]] and [a](b)"), "- [ ] keep [[Links]] and [a](b)")
    }

    // Voices

    test("only Eleven v3 on ElevenLabs speaks tags") {
        expect(AudioTags.tagsSpoken(for: elevenLabs(model: "eleven_v3")))
        expect(!AudioTags.tagsSpoken(for: elevenLabs(model: "eleven_flash_v2_5")))
        var system = elevenLabs(model: "eleven_v3")
        system.provider = .system
        expect(!AudioTags.tagsSpoken(for: system))
    }

    test("a tagged text on ElevenLabs speaks with Eleven v3 and its stability modes") {
        let flash = elevenLabs(model: "eleven_flash_v2_5")
        let upgraded = AudioTags.effectiveVoice(for: "[warmly] Hi", settings: flash)
        expectEqual(upgraded.modelID, "eleven_v3")
        expectEqual(upgraded.sound.stability, 0.5, "Natural is the middle v3 mode")
        expectEqual(upgraded.elevenLabsVoiceID, "v-me")

        expectEqual(AudioTags.effectiveVoice(for: "Hi [pause 1s] you", settings: flash), flash)
        expectEqual(AudioTags.effectiveVoice(for: "Hi", settings: flash), flash)
        expectEqual(AudioTags.effectiveVoice(for: "[warmly] Hi", settings: elevenLabs(model: "eleven_flash_v2_5", voice: nil)).modelID, "eleven_flash_v2_5")
        var system = flash
        system.provider = .system
        expectEqual(AudioTags.effectiveVoice(for: "[warmly] Hi", settings: system), system)
    }

    test("the speakable text keeps performance tags only for Eleven v3, and never pause tags") {
        let text = "[warmly] Hello [pause 1s] there"
        expectEqual(AudioTags.speakableText(text, for: elevenLabs(model: "eleven_v3")), "[warmly] Hello there")
        expectEqual(AudioTags.speakableText(text, for: elevenLabs(model: "eleven_flash_v2_5")), "Hello there")
    }

    // Segments

    test("a beat splits around its pause tags") {
        expectEqual(
            AudioTags.segments(of: "[warmly] Hello. [pause 0.8s] Welcome [laughs] back. [pause]"),
            [
                .speech(raw: "[warmly] Hello.", clean: "Hello."),
                .pause(seconds: 0.8),
                .speech(raw: "Welcome [laughs] back.", clean: "Welcome back."),
                .pause(seconds: 0.6),
            ])
        expectEqual(AudioTags.segments(of: "[sighs] [pause 1s]"), [.pause(seconds: 1)])
        expectEqual(AudioTags.segments(of: "Plain"), [.speech(raw: "Plain", clean: "Plain")])
    }

    // Backspace

    test("the tag before the caret is the whole tag, across at most one space") {
        let text = "Hi [warmly] there" as NSString
        expectEqual(AudioTags.tagBeforeCaret(in: text, at: 11), NSRange(location: 3, length: 8))
        expectEqual(AudioTags.tagBeforeCaret(in: text, at: 12), NSRange(location: 3, length: 9))
        expectEqual(AudioTags.tagBeforeCaret(in: text, at: 13), nil)
        expectEqual(AudioTags.tagBeforeCaret(in: "- [ ] " as NSString, at: 6), nil)
        expectEqual(AudioTags.tagBeforeCaret(in: "[[Plan]]" as NSString, at: 8), nil)
        expectEqual(AudioTags.tagBeforeCaret(in: "[docs](x)" as NSString, at: 6), nil)
        expectEqual(AudioTags.tagBeforeCaret(in: "" as NSString, at: 0), nil)
    }

    // Catalog

    test("the catalog offers twelve presets and filters them by prefix") {
        expectEqual(AudioTagCatalog.presets.count, 12)
        expect(AudioTagCatalog.presets.allSatisfy { !$0.hint.isEmpty })
        expectEqual(AudioTagCatalog.matches(prefix: "WH").map(\.tag), ["whispers"])
        expectEqual(AudioTagCatalog.matches(prefix: "pause").map(\.tag), ["pause 1s", "pause 2s"])
        expectEqual(AudioTagCatalog.matches(prefix: "").count, 12)
    }
}
