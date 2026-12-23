import Foundation

/// The typing aids of the Apple Accessibility Keyboard: a space after a
/// mark, the removal of that space before the next mark, smart quotes, and
/// automatic Shift after the end of a sentence (`ACAPAssistiveTypingController`).
///
/// The rules are pure. The keyboard gives the text around the caret and the
/// typed text, and gets a plan back.
public struct TypingAids: Equatable, Sendable {
    /// Shift latches for the next key after a sentence terminator and whitespace.
    public var autoCapital = true
    /// A space follows a mark, and goes away before the next mark.
    public var autoSpace = true
    /// Straight quotes become smart quotes.
    public var smartQuotes = true

    public init() {}

    /// All aids off.
    public static var off: TypingAids {
        var aids = TypingAids()
        aids.autoCapital = false
        aids.autoSpace = false
        aids.smartQuotes = false
        return aids
    }

    /// A space that the keyboard added automatically and still tracks.
    public enum AutoSpace: Equatable, Sendable {
        /// The space added after picking a word suggestion.
        case suggestion
        /// The space added after `mark`, where `before` was the character
        /// immediately before `mark`.
        case punctuation(mark: Character, before: Character?)
    }

    /// What the keyboard types for one typed character.
    public struct Plan: Equatable, Sendable {
        /// The characters before the caret that go first.
        public var deleteBefore: Int
        /// The text to type.
        public var text: String
        /// The automatic space that `text` ends with, when the keyboard added one.
        public var autoSpace: AutoSpace?
        /// True when `text` ends with a space that the keyboard added.
        public var addsSpace: Bool { autoSpace != nil }

        public init(deleteBefore: Int, text: String, autoSpace: AutoSpace? = nil) {
            self.deleteBefore = deleteBefore
            self.text = text
            self.autoSpace = autoSpace
        }
    }

    /// The sentence terminators of Apple's `_characterSetForAutomaticShift`.
    static let sentenceEnders: Set<Character> = [
        ".", "!", "?", "\u{0589}", "\u{06D4}", "\u{0964}", "\u{1362}", "\u{166E}",
        "\u{203C}", "\u{203D}", "\u{2048}", "\u{2049}", "\u{3002}", "\u{FF01}",
        "\u{FF0E}", "\u{FF1F}", "\u{FF61}",
    ]
    /// The locale-independent part of `_characterSetForAddingSpaces`.
    static let baseAddingSpaces: Set<Character> = sentenceEnders.union([
        "\u{00A0}", ",", ";", ":", ")", "]", "}",
    ])
    /// Hyphens and dashes excluded from `_characterSetForRemovingSpaces`.
    static let nonRemovingHyphens: Set<Character> = [
        "-", "\u{2010}", "\u{2012}", "\u{2013}", "\u{2014}",
    ]
    /// Characters of `_mathematicalExpressionCharacterSet`.
    static let mathCharacters: Set<Character> = ["+", "-", "/", "(", ")", "^", "*", "="]
    static let openers: Set<Character> = ["(", "[", "{", "\u{201C}", "\u{2018}", "-", "/"]
    private static let urlTokenPrefixTrimmers: Set<Character> = [
        "(", "[", "{", "<", "\"", "'", "\u{201C}", "\u{2018}",
    ]
    private static let commonSchemes: Set<String> = ["http", "https", "mailto", "ftp", "file"]

    /// The plan for `typed`, between `before` and `after` at the caret.
    /// `trackedSpace` records the automatic space immediately before the caret,
    /// when the keyboard added it.
    public func plan(
        typing typed: String,
        before: String,
        after: String = "",
        autoSpace trackedSpace: AutoSpace? = nil,
        locale: Locale = .current
    ) -> Plan {
        let hasTrackedSpace = autoSpace && trackedSpace != nil && before.last == " "
        let contextBefore = hasTrackedSpace ? String(before.dropLast()) : before

        var text = typed
        var isOpeningSmartQuote = false
        var isClosingSmartQuote = false
        if smartQuotes, typed == "\"" || typed == "'" {
            let opens = opensQuote(after: contextBefore.last)
            text = quote(typed == "\"", opens: opens)
            isOpeningSmartQuote = opens
            isClosingSmartQuote = !opens
        }

        var deleteBefore = 0
        var effectiveBefore = before
        if hasTrackedSpace, let trackedSpace, text.count == 1, let first = text.first {
            if shouldDeleteAutoSpace(
                trackedSpace,
                beforeTyping: first,
                isOpeningSmartQuote: isOpeningSmartQuote,
                isClosingSmartQuote: isClosingSmartQuote,
                after: after,
                locale: locale
            ) {
                deleteBefore = 1
                effectiveBefore = contextBefore
            } else if smartQuotes, typed == "\"" || typed == "'" {
                let opens = opensQuote(after: before.last)
                text = quote(typed == "\"", opens: opens)
                isOpeningSmartQuote = opens
                isClosingSmartQuote = !opens
            }
        }

        var addedSpace: AutoSpace?
        if autoSpace, !isOpeningSmartQuote, text.count == 1, let mark = text.first,
            shouldInsertAutoSpace(
                afterTyping: mark,
                isClosingSmartQuote: isClosingSmartQuote,
                before: effectiveBefore,
                after: after,
                locale: locale
            )
        {
            addedSpace = .punctuation(mark: mark, before: effectiveBefore.last)
            text += " "
        }

        return Plan(deleteBefore: deleteBefore, text: text, autoSpace: addedSpace)
    }

    /// True when typing `typed` after `before` latches automatic Shift,
    /// matching `_updateAutomaticShiftIfNeededWithInputText:keyCode:client:`.
    public func shouldAutoShift(typing typed: String, before: String, plan: Plan? = nil) -> Bool {
        guard autoCapital else { return false }
        if case .punctuation(let mark, _) = plan?.autoSpace, Self.sentenceEnders.contains(mark) {
            return true
        }
        guard Self.isSingleWhitespaceOrNewline(typed) else { return false }
        let deleted = max(0, plan?.deleteBefore ?? 0)
        guard let previous = before.dropLast(deleted).last else { return false }
        return Self.sentenceEnders.contains(previous)
    }

    private func shouldDeleteAutoSpace(
        _ tracked: AutoSpace,
        beforeTyping typed: Character,
        isOpeningSmartQuote: Bool,
        isClosingSmartQuote: Bool,
        after: String,
        locale: Locale
    ) -> Bool {
        if Self.isDecimalDigit(typed) {
            guard case .punctuation(let mark, let prev?) = tracked,
                Self.isDecimalDigit(prev),
                Self.isDecimalOrGroupingSeparator(mark, locale: locale)
            else { return false }
            return true
        }
        if isOpeningSmartQuote { return false }
        if isClosingSmartQuote { return true }
        if typed == " " { return true }
        if typed.isNewline {
            return after.isEmpty || after.first?.isNewline == true
        }
        if Self.nonRemovingHyphens.contains(typed) { return false }
        return isAddingSpaceCharacter(typed, isClosingSmartQuote: false, locale: locale)
    }

    private func shouldInsertAutoSpace(
        afterTyping mark: Character,
        isClosingSmartQuote: Bool,
        before: String,
        after: String,
        locale: Locale
    ) -> Bool {
        guard isAddingSpaceCharacter(mark, isClosingSmartQuote: isClosingSmartQuote, locale: locale) else {
            return false
        }
        guard let prev = before.last else { return false }
        if let next = after.first, next.isWhitespace || next.isNewline { return false }
        if isInEmailOrURL(before: before, after: after, typing: mark) { return false }
        if Self.mathCharacters.contains(prev), Self.mathCharacters.contains(mark) { return false }
        if isAddingSpaceCharacter(prev, isClosingSmartQuote: prev == "\u{201D}" && smartQuotes, locale: locale),
            !isClosingQuote(prev, locale: locale)
        {
            return false
        }
        if Self.isDecimalDigit(prev) {
            if mark == ":" || Self.isDecimalOrGroupingSeparator(mark, locale: locale) {
                return false
            }
        }
        return true
    }

    private func isAddingSpaceCharacter(
        _ character: Character,
        isClosingSmartQuote: Bool,
        locale: Locale
    ) -> Bool {
        if Self.baseAddingSpaces.contains(character) { return true }
        if isClosingSmartQuote, character == "\u{201D}" { return true }
        if let delimiter = locale.quotationEndDelimiter, delimiter.count == 1, delimiter.first == character {
            return true
        }
        return false
    }

    private func isClosingQuote(_ character: Character, locale: Locale) -> Bool {
        if character == "\u{201D}" || character == "\u{2019}" || character == "\"" || character == "'" {
            return true
        }
        let s = String(character)
        return s == locale.quotationEndDelimiter || s == locale.alternateQuotationEndDelimiter
    }

    private func opensQuote(after previous: Character?) -> Bool {
        guard let previous else { return true }
        return previous.isWhitespace || Self.openers.contains(previous)
    }

    private func quote(_ double: Bool, opens: Bool) -> String {
        switch (double, opens) {
        case (true, true): "\u{201C}"
        case (true, false): "\u{201D}"
        case (false, true): "\u{2018}"
        case (false, false): "\u{2019}"
        }
    }

    private func isInEmailOrURL(before: String, after: String, typing mark: Character) -> Bool {
        guard let last = before.last, !last.isWhitespace else { return false }
        let beforePart = before.split(whereSeparator: \.isWhitespace).last ?? ""
        let afterPart = after.prefix { !$0.isWhitespace }
        var token = Substring(String(beforePart))
        while let first = token.first, Self.urlTokenPrefixTrimmers.contains(first) {
            token = token.dropFirst()
        }
        let lowerBefore = token.lowercased()
        if mark == ":", Self.commonSchemes.contains(lowerBefore) { return true }
        let combined = String(token) + String(afterPart)
        let lowerCombined = combined.lowercased()
        return combined.contains("@")
            || combined.contains("://")
            || lowerCombined.hasPrefix("www.")
            || lowerCombined.hasPrefix("mailto:")
    }

    private static func isDecimalDigit(_ character: Character) -> Bool {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else {
            return false
        }
        return CharacterSet.decimalDigits.contains(scalar)
    }

    private static func isDecimalOrGroupingSeparator(_ character: Character, locale: Locale) -> Bool {
        let s = String(character)
        return s == locale.decimalSeparator || s == locale.groupingSeparator
    }

    private static func isSingleWhitespaceOrNewline(_ text: String) -> Bool {
        guard text.utf16.count == 1, let scalar = text.unicodeScalars.first else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
}
