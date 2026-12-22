import Foundation

/// A direction to the voice in square brackets, such as `[laughs]` or
/// `[pause 1s]`, at its place in a text.
public struct AudioTag: Equatable, Sendable {
    /// The tag with its brackets, in UTF-16 units of the text.
    public let range: NSRange
    /// The words inside the brackets.
    public let label: String
    /// The seconds of a pause tag, or `nil` for a direction to the voice.
    public let pause: Double?

    public var isPause: Bool { pause != nil }
}

/// A part of a spoken beat: words to speak, or a silent wait.
public enum AudioBeatSegment: Equatable, Sendable {
    /// `raw` keeps its performance tags. `clean` has no tag.
    case speech(raw: String, clean: String)
    case pause(seconds: Double)
}

/// Audio tags, the rules of `packages/core/rules/audio-tags.ts`.
///
/// Eleven v3 reads a tag as a direction and does not say it. Every other
/// voice says the words inside the brackets, so a tag reaches only Eleven v3.
/// A pause tag never reaches a voice: the keyboard waits instead, at no cost.
public enum AudioTags {
    /// The model that reads audio tags.
    public static let tagModelID = "eleven_v3"
    /// The seconds of a `[pause]` with no length.
    public static let defaultPause = 0.6
    public static let pauseRange: ClosedRange<Double> = 0.1...10

    /// The audio tags of `text`, in order. A task box, a `[[` link, a
    /// Markdown link, a reference link, and code are not tags.
    public static func tags(in text: String) -> [AudioTag] {
        tags(in: text as NSString)
    }

    public static func tags(in text: NSString) -> [AudioTag] {
        let whole = NSRange(location: 0, length: text.length)
        let code = Pattern.code.matches(in: text as String, range: whole).map(\.range)
        return Pattern.tag.matches(in: text as String, range: whole).compactMap { match in
            let range = match.range
            let inside = text.substring(with: match.range(at: 1))
            if ["x", "X"].contains(inside) || inside.allSatisfy(\.isWhitespace) { return nil }
            if range.location > 0, [UInt16(0x5B), 0x5D].contains(text.character(at: range.location - 1)) { return nil }
            if range.upperBound < text.length, [UInt16(0x5D), 0x28, 0x5B].contains(text.character(at: range.upperBound)) {
                return nil
            }
            if code.contains(where: { NSIntersectionRange($0, range).length > 0 }) { return nil }
            let label = inside.trimmingCharacters(in: .whitespaces)
            return AudioTag(range: range, label: label, pause: pauseSeconds(label))
        }
    }

    /// True when `text` holds a direction for the voice, not only pauses.
    public static func containsPerformanceTag(_ text: String) -> Bool {
        tags(in: text).contains { !$0.isPause }
    }

    /// The text without its tags, and without the spaces that the tags leave.
    public static func strip(_ text: String) -> String {
        removing(tags(in: text), from: text)
    }

    /// True when the voice reads tags: Eleven v3 on ElevenLabs.
    public static func tagsSpoken(for voice: VoiceSettings) -> Bool {
        voice.provider == .elevenLabs && voice.modelID == tagModelID
    }

    /// The voice for `text`. A text with a direction for an ElevenLabs voice
    /// speaks with Eleven v3, so that the voice performs the direction and
    /// does not say the words in the brackets.
    public static func effectiveVoice(for text: String, settings: VoiceSettings) -> VoiceSettings {
        guard settings.provider == .elevenLabs, settings.elevenLabsVoiceID != nil,
            settings.modelID != tagModelID, containsPerformanceTag(text)
        else { return settings }
        var upgraded = settings
        upgraded.modelID = tagModelID
        return upgraded
    }

    /// The text that this voice receives: never a pause tag, and the other
    /// tags only for a voice that reads them.
    public static func speakableText(_ text: String, for voice: VoiceSettings) -> String {
        guard tagsSpoken(for: voice) else { return strip(text) }
        return removing(tags(in: text).filter(\.isPause), from: text)
    }

    /// The beat cut at its pause tags, in order. A part with no words is left out.
    public static func segments(of text: String) -> [AudioBeatSegment] {
        let source = text as NSString
        var segments: [AudioBeatSegment] = []
        var start = 0
        func speech(upTo end: Int) {
            let raw = source.substring(with: NSRange(location: start, length: end - start))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let clean = strip(raw)
            if !clean.isEmpty { segments.append(.speech(raw: raw, clean: clean)) }
        }
        for tag in tags(in: source) {
            guard let seconds = tag.pause else { continue }
            speech(upTo: tag.range.location)
            segments.append(.pause(seconds: seconds))
            start = tag.range.upperBound
        }
        speech(upTo: source.length)
        return segments
    }

    /// The tag that ends at `caret`, across at most one space, or `nil`.
    /// Backspace there removes the whole tag, because a half tag is neither a
    /// word nor a direction.
    public static func tagBeforeCaret(in text: NSString, at caret: Int) -> NSRange? {
        guard caret > 0, caret <= text.length else { return nil }
        let before = text.substring(to: caret)
        guard let found = Pattern.tagAtCaret.firstMatch(
            in: before, range: NSRange(location: 0, length: (before as NSString).length))
        else { return nil }
        let tag = found.range(at: 1)
        guard tags(in: text).contains(where: { $0.range == tag }) else { return nil }
        return NSRange(location: tag.location, length: caret - tag.location)
    }

    /// The seconds of `[pause]`, `[pause 1.5s]`, or `[pause 300ms]`.
    static func pauseSeconds(_ label: String) -> Double? {
        let lower = label.lowercased()
        if lower == "pause" { return defaultPause }
        guard let match = lower.wholeMatch(of: /pause\s+([0-9]*\.?[0-9]+)\s*(ms|s)/),
            let value = Double(match.1)
        else { return nil }
        let seconds = match.2 == "ms" ? value / 1000 : value
        return min(max(seconds, pauseRange.lowerBound), pauseRange.upperBound)
    }

    /// Takes `tags` out of `text`, then the spaces that they leave.
    private static func removing(_ tags: [AudioTag], from text: String) -> String {
        guard !tags.isEmpty else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let result = NSMutableString(string: text)
        for tag in tags.reversed() { result.replaceCharacters(in: tag.range, with: " ") }
        return (result as String)
            .replacing(/[ \t]+([,.!?;:])/) { String($0.1) }
            .replacing(/[ \t]{2,}/, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum Pattern {
        static let tag = regex(#"\[([^\[\]\n]{1,40})\]"#)
        static let tagAtCaret = regex(#"(\[[^\[\]\n]{1,40}\]) ?$"#)
        static let code = regex(#"`[^`\n]+`"#)
    }
}

/// A tag that the Write paper offers after `[`.
public struct AudioTagPreset: Equatable, Sendable {
    /// The words inside the brackets.
    public let tag: String
    /// Two words that say what the tag does.
    public let hint: String
}

/// The tags that the Write paper offers. The user can type any other direction.
public enum AudioTagCatalog {
    public static let presets: [AudioTagPreset] = [
        AudioTagPreset(tag: "warmly", hint: "Kind tone"),
        AudioTagPreset(tag: "chuckles", hint: "Soft laugh"),
        AudioTagPreset(tag: "laughs", hint: "Full laugh"),
        AudioTagPreset(tag: "sighs", hint: "Tired breath"),
        AudioTagPreset(tag: "whispers", hint: "Hushed voice"),
        AudioTagPreset(tag: "excited", hint: "Bright energy"),
        AudioTagPreset(tag: "curious", hint: "Asking tone"),
        AudioTagPreset(tag: "firmly", hint: "Strong stress"),
        AudioTagPreset(tag: "softly", hint: "Gentle voice"),
        AudioTagPreset(tag: "clears throat", hint: "Small reset"),
        AudioTagPreset(tag: "pause 1s", hint: "Short silence"),
        AudioTagPreset(tag: "pause 2s", hint: "Long silence"),
    ]

    /// The presets that start with `prefix`, in any case.
    public static func matches(prefix: String) -> [AudioTagPreset] {
        let lower = prefix.lowercased()
        return presets.filter { $0.tag.hasPrefix(lower) }
    }
}

/// The patterns are constants, so they always compile.
private func regex(_ pattern: String) -> NSRegularExpression {
    try! NSRegularExpression(pattern: pattern)
}
