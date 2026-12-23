import AppKit

/// How active keyboard modifiers shape the case of word candidates
/// (`ACAPTextInputController._updateCandidateView`).
public enum CandidateCasing: Equatable, Sendable {
    case none
    case capitalized
    case uppercased

    public init(modifiers: ModifierState) {
        if modifiers.active.contains(.capsLock) {
            self = .uppercased
        } else if modifiers.active.contains(.shift) {
            self = .capitalized
        } else {
            self = .none
        }
    }
}

/// Gives completions for the word at the caret. The best match comes first.
@MainActor
public protocol WordCompleting {
    func completions(for context: PredictionContext) async -> [WordCompletion]
    func completions(
        for context: PredictionContext, autoCapital: Bool, casing: CandidateCasing
    ) async -> [WordCompletion]
    /// Tells the source what the user did with a completion that they picked.
    func record(_ response: WordResponse, to completion: WordCompletion)
}

extension WordCompleting {
    public func completions(
        for context: PredictionContext, autoCapital: Bool, casing: CandidateCasing
    ) async -> [WordCompletion] {
        let words = await completions(for: context)
        return CandidateCompleter.applyCasing(casing, to: words, in: context)
    }

    public func record(_ response: WordResponse, to completion: WordCompletion) {}
}

/// What the user did with a picked completion, at the end of the text.
public enum WordResponse: Sendable, CustomStringConvertible {
    /// The text still holds the word.
    case accepted
    /// The user changed the word after the pick.
    case edited

    public var description: String {
        switch self {
        case .accepted: "accepted"
        case .edited: "edited"
        }
    }
}

/// One completion of the word at the caret, or the next word when the caret
/// is between words.
public struct WordCompletion: Equatable, Hashable, Sendable {
    /// What a press on the completion does to the typed word.
    public enum Kind: Equatable, Hashable, Sendable {
        /// Types the rest of the word.
        case completion
        /// Replaces the typed word with another word, such as "recieve"
        /// with "receive".
        case correction
        /// Replaces the typed word with an emoji.
        case emoji
        /// Types the word that comes next.
        case next
    }

    /// The full word, with the letters that the user typed in the case that
    /// the user typed them unless modifier casing overrides it.
    public let word: String
    /// The characters that the field already holds. Empty for a next word.
    public let partial: String
    /// True when a space goes before the word, as after a mark with no
    /// space.
    public let spaceBefore: Bool
    public let kind: Kind

    /// A completion, or `nil` when the word does not continue the partial.
    public init?(word: String, partial: String, keepsWordCase: Bool = false) {
        guard
            !partial.isEmpty,
            word.count > partial.count,
            word.lowercased().hasPrefix(partial.lowercased())
        else { return nil }
        if keepsWordCase {
            self.word = word
        } else {
            let mergedPrefix = zip(partial, word).map { typed, suggested in
                typed.isUppercase ? typed : suggested
            }
            self.word = String(mergedPrefix) + word.dropFirst(partial.count)
        }
        self.partial = partial
        spaceBefore = false
        kind = .completion
    }

    /// A word or an emoji that replaces the whole typed word, or `nil` when
    /// it is identical to the typed word.
    public init?(replacing partial: String, with word: String, isEmoji: Bool) {
        guard !partial.isEmpty, !word.isEmpty, word != partial else { return nil }
        self.word = word
        self.partial = partial
        spaceBefore = false
        kind = isEmoji ? .emoji : .correction
    }

    /// The word that comes next, or `nil` when `word` has no letter.
    public init?(nextWord word: String, spaceBefore: Bool) {
        guard word.contains(where: \.isLetter) else { return nil }
        self.word = word
        partial = ""
        self.spaceBefore = spaceBefore
        kind = .next
    }

    /// The characters of the typed word that go before the text is typed:
    /// all of them for a correction, an emoji, or a completion whose casing
    /// differs from the typed prefix; none otherwise.
    public var deleteCount: Int {
        switch kind {
        case .correction, .emoji: partial.count
        case .completion: word.hasPrefix(partial) ? 0 : partial.count
        case .next: 0
        }
    }

    /// The typed text that a press replaces in one edit: the partial word,
    /// or nothing for a next word.
    public var replacedText: String {
        kind == .next ? "" : partial
    }

    /// The text that replaces `replacedText`: the whole word and a space.
    public var replacementText: String {
        (spaceBefore ? " " : "") + word + " "
    }

    /// The label that VoiceOver and Switch Control speak.
    public var spokenLabel: String {
        kind == .correction ? "Correct to \(word)" : word
    }

    /// The text to type after the deletes: the rest of the word, or the
    /// whole word when `deleteCount > 0`, and a space. A space comes first
    /// when `spaceBefore` is true.
    public var textToType: String {
        let rest = deleteCount > 0 ? word : String(word.dropFirst(partial.count))
        return (spaceBefore ? " " : "") + rest + " "
    }
}

/// One candidate of macOS: its text, replacement range in the context, and
/// whether it is an emoji or an explicit correction.
public struct WordCandidate: Equatable, Sendable {
    public var text: String
    public var isEmoji: Bool
    public var range: NSRange?
    public var isCorrection: Bool

    public init(
        _ text: String,
        isEmoji: Bool = false,
        range: NSRange? = nil,
        isCorrection: Bool = false
    ) {
        self.text = text
        self.isEmoji = isEmoji
        self.range = range
        self.isCorrection = isCorrection
    }
}

/// The text and the caret that go to the spell checker of macOS: the
/// paragraph of the caret, as the Apple Accessibility Keyboard sends it. The
/// words after the caret help the candidates.
public struct CandidateRequest: Equatable, Sendable {
    public var text: String
    public var caret: NSRange
    public let paragraphOffset: Int
    public let prependedZeroWidthSpace: Bool

    public init(context: PredictionContext, autoCapital: Bool = true) {
        let whole = context.text as NSString
        let caret = NSRange(location: context.caret, length: 0)
        let paragraph = whole.paragraphRange(for: caret)
        paragraphOffset = paragraph.location
        var line = whole.substring(with: paragraph)
        while line.hasSuffix("\n") || line.hasSuffix("\r") { line.removeLast() }
        if autoCapital {
            prependedZeroWidthSpace = false
            text = line
            self.caret = NSRange(location: context.caret - paragraph.location, length: 0)
        } else {
            // A leading zero-width space stops NSSpellChecker from capitalizing
            // the first word, matching the Apple Accessibility Keyboard.
            prependedZeroWidthSpace = true
            text = "\u{200B}" + line
            self.caret = NSRange(location: context.caret - paragraph.location + 1, length: 0)
        }
    }

    /// Maps a candidate replacement range in `text` back to UTF-16 offsets in
    /// `context.text`.
    public func contextRange(for range: NSRange) -> NSRange? {
        guard range.location != NSNotFound, range.length != NSNotFound,
            range.location >= 0, range.length >= 0
        else { return nil }
        var location = range.location
        if prependedZeroWidthSpace, location > 0 {
            location -= 1
        }
        return NSRange(location: location + paragraphOffset, length: range.length)
    }
}

/// Word completions from the candidates of macOS, the words and the emoji
/// that the QuickType bar shows. macOS learns from the responses that the
/// keyboard records.
@MainActor
public final class CandidateCompleter: WordCompleting {
    /// The most words that the word row asks for. The row shows the words
    /// that fit.
    public static let limit = 20
    /// The result type of an emoji candidate. It is not public in AppKit.
    nonisolated static let emojiResultType: UInt64 = 1 << 14
    /// Result types that Assistive Control marks as corrections:
    /// `NSTextCheckingTypeReplacement` (`0x100`), `NSTextCheckingTypeCorrection`
    /// (`0x200`), and `0x8000`.
    nonisolated static let correctionResultMask: UInt64 = 0x100 | 0x200 | 0x8000

    private let checker = NSSpellChecker.shared
    private let tag = NSSpellChecker.uniqueSpellDocumentTag()
    private let language: () -> String?
    private let autoCapital: () -> Bool
    private let casing: () -> CandidateCasing

    /// - Parameter language: the language of the input source, or `nil` to
    ///   let macOS find the language.
    /// - Parameter autoCapital: when false, suppresses automatic capitalization
    ///   of the first word in `NSSpellChecker`.
    /// - Parameter casing: candidate casing derived from active modifiers.
    public init(
        language: @escaping () -> String? = { nil },
        autoCapital: @escaping () -> Bool = { true },
        casing: @escaping () -> CandidateCasing = { .none }
    ) {
        self.language = language
        self.autoCapital = autoCapital
        self.casing = casing
    }

    public func completions(for context: PredictionContext) async -> [WordCompletion] {
        await runCompletions(for: context, autoCapital: autoCapital(), casing: casing())
    }

    public func completions(
        for context: PredictionContext, autoCapital: Bool, casing: CandidateCasing
    ) async -> [WordCompletion] {
        let effectiveAutoCapital = autoCapital && self.autoCapital()
        let effectiveCasing = casing != .none ? casing : self.casing()
        return await runCompletions(
            for: context, autoCapital: effectiveAutoCapital, casing: effectiveCasing)
    }

    private func runCompletions(
        for context: PredictionContext, autoCapital: Bool, casing: CandidateCasing
    ) async -> [WordCompletion] {
        guard !context.partialWord.isEmpty || context.isBetweenWords else { return [] }
        let request = CandidateRequest(context: context, autoCapital: autoCapital)
        if let language = language() {
            checker.automaticallyIdentifiesLanguages = false
            checker.setLanguage(language)
        } else {
            checker.automaticallyIdentifiesLanguages = true
        }
        let options: [NSSpellChecker.OptionKey: Any] = [
            NSSpellChecker.OptionKey(rawValue: "NSTextCheckingSuppressKeyEventDataKey"): true
        ]
        let candidates: [WordCandidate] = await withCheckedContinuation { continuation in
            _ = checker.requestCandidates(
                forSelectedRange: request.caret, in: request.text, types: NSTextCheckingAllTypes,
                options: options, inSpellDocumentWithTag: tag
            ) { @Sendable _, results in
                // macOS calls this on a queue of its own, not on the main
                // actor of the completer.
                continuation.resume(
                    returning: results.compactMap { result in
                        guard let replacement = result.replacementString else { return nil }
                        let rawType = result.resultType.rawValue
                        let isEmoji = rawType == Self.emojiResultType
                        let isCorrection = !isEmoji && (rawType & Self.correctionResultMask) != 0
                        return WordCandidate(
                            replacement,
                            isEmoji: isEmoji,
                            range: request.contextRange(for: result.range),
                            isCorrection: isCorrection
                        )
                    })
            }
        }
        return Self.completions(from: candidates, for: context, casing: casing)
    }

    public func record(_ response: WordResponse, to completion: WordCompletion) {
        let answer: NSSpellChecker.CorrectionResponse =
            switch response {
            case .accepted: .accepted
            case .edited: .edited
            }
        checker.record(
            answer, toCorrection: completion.word, forWord: completion.partial, language: nil,
            inSpellDocumentWithTag: tag)
    }

    /// The candidates for `context`, best first, with no repeats. When a
    /// candidate carries a valid replacement range up to `context.caret`, that
    /// substring is the replaced basis token; otherwise `context.partialWord`
    /// is used.
    public static func completions(
        from candidates: [WordCandidate],
        for context: PredictionContext,
        casing: CandidateCasing = .none
    ) -> [WordCompletion] {
        let fallbackPartial = context.partialWord
        var seen = Set<String>()
        return candidates
            .compactMap { candidate -> WordCompletion? in
                let rawWord = candidate.text.trimmingCharacters(in: .whitespaces)
                guard !rawWord.isEmpty else { return nil }
                let replaced: String
                if let range = candidate.range {
                    guard let slice = replacedSubstring(in: context, range: range) else { return nil }
                    replaced = slice
                } else {
                    replaced = fallbackPartial
                }

                if replaced.isEmpty {
                    let word = candidate.isEmoji ? rawWord : applyCasing(casing, to: rawWord)
                    return WordCompletion(nextWord: word, spaceBefore: candidate.text.first == " ")
                }

                if candidate.isEmoji {
                    return WordCompletion(replacing: replaced, with: rawWord, isEmoji: true)
                }

                if !candidate.isCorrection, rawWord.lowercased() == replaced.lowercased() {
                    return nil
                }

                let effectiveCasing: CandidateCasing = isAllCapsWord(replaced) ? .uppercased : casing
                let word = applyCasing(effectiveCasing, to: rawWord)
                guard word != replaced else { return nil }

                if candidate.isCorrection {
                    return WordCompletion(replacing: replaced, with: word, isEmoji: false)
                }
                if let completion = WordCompletion(
                    word: word,
                    partial: replaced,
                    keepsWordCase: effectiveCasing != .none
                ) {
                    return completion
                }
                return WordCompletion(replacing: replaced, with: word, isEmoji: false)
            }
            .filter { seen.insert($0.word.lowercased()).inserted }
            .prefix(limit)
            .map { $0 }
    }

    static func applyCasing(
        _ casing: CandidateCasing,
        to completions: [WordCompletion],
        in context: PredictionContext
    ) -> [WordCompletion] {
        completions.compactMap { item in
            switch item.kind {
            case .emoji:
                return item
            case .next:
                guard casing != .none else { return item }
                return WordCompletion(
                    nextWord: applyCasing(casing, to: item.word),
                    spaceBefore: item.spaceBefore
                )
            case .completion:
                let effective: CandidateCasing = isAllCapsWord(item.partial) ? .uppercased : casing
                guard effective != .none else { return item }
                return WordCompletion(
                    word: applyCasing(effective, to: item.word),
                    partial: item.partial,
                    keepsWordCase: true
                )
            case .correction:
                let effective: CandidateCasing = isAllCapsWord(item.partial) ? .uppercased : casing
                guard effective != .none else { return item }
                return WordCompletion(
                    replacing: item.partial,
                    with: applyCasing(effective, to: item.word),
                    isEmoji: false
                )
            }
        }
    }

    static func isAllCapsWord(_ text: String) -> Bool {
        let letters = text.filter(\.isLetter)
        guard letters.count >= 2, !letters.contains(where: \.isLowercase) else { return false }
        return text == text.localizedUppercase
    }

    static func applyCasing(_ casing: CandidateCasing, to word: String) -> String {
        switch casing {
        case .none: word
        case .capitalized:
            word.dropFirst().contains(where: \.isUppercase)
                ? capitalizeInitialPreservingRest(word)
                : word.localizedCapitalized
        case .uppercased: word.localizedUppercase
        }
    }

    static func capitalizeInitialPreservingRest(_ word: String) -> String {
        guard let first = word.first else { return word }
        return first.uppercased() + word.dropFirst()
    }

    private static func replacedSubstring(in context: PredictionContext, range: NSRange) -> String? {
        let utf16 = context.text.utf16
        guard range.location != NSNotFound, range.length != NSNotFound,
            range.location >= 0, range.length >= 0,
            range.location <= context.caret,
            range.location + range.length <= utf16.count,
            range.location + range.length >= context.caret
        else { return nil }
        let start = utf16.index(utf16.startIndex, offsetBy: range.location)
        let end = utf16.index(utf16.startIndex, offsetBy: context.caret)
        return String(utf16[start..<end])
    }
}

/// Merges `PersonalLanguageModel` next-word and context-conditioned prefix
/// completions with a base `WordCompleting` (such as `CandidateCompleter`),
/// preserving spell-checker typo corrections, emoji replacements, and ranged
/// digit completions.
@MainActor
public final class PersonalWordCompleter: WordCompleting {
    private let base: any WordCompleting
    private let model: PersonalLanguageModel
    private let appContext: () -> String

    public init(
        base: any WordCompleting = CandidateCompleter(),
        model: PersonalLanguageModel,
        appContext: @escaping () -> String = { "" }
    ) {
        self.base = base
        self.model = model
        self.appContext = appContext
    }

    public func completions(for context: PredictionContext) async -> [WordCompletion] {
        await completions(
            for: context, autoCapital: true, casing: .none, appContext: appContext())
    }

    public func completions(
        for context: PredictionContext, autoCapital: Bool, casing: CandidateCasing
    ) async -> [WordCompletion] {
        await completions(
            for: context, autoCapital: autoCapital, casing: casing, appContext: appContext())
    }

    public func completions(
        for context: PredictionContext,
        autoCapital: Bool,
        casing: CandidateCasing,
        appContext: String
    ) async -> [WordCompletion] {
        let baseWords = await base.completions(
            for: context, autoCapital: autoCapital, casing: casing)
        return Self.merge(
            base: baseWords,
            model: model,
            context: context,
            appContext: appContext,
            autoCapital: autoCapital,
            casing: casing
        )
    }

    public func record(_ response: WordResponse, to completion: WordCompletion) {
        base.record(response, to: completion)
    }

    /// Merges `PersonalLanguageModel` predictions with `base` completions for
    /// `context`.
    public static func merge(
        base: [WordCompletion],
        model: PersonalLanguageModel,
        context: PredictionContext,
        appContext: String = "",
        autoCapital: Bool = true,
        casing: CandidateCasing = .none
    ) -> [WordCompletion] {
        guard !context.partialWord.isEmpty || context.isBetweenWords else { return base }

        if context.partialWord.isEmpty {
            guard context.isBetweenWords,
                context.typed.contains(where: { $0.isLetter || $0.isNumber })
            else {
                return base
            }
            let spaceBefore: Bool
            if let last = context.typed.last, !last.isWhitespace {
                spaceBefore = !TypingAids.openers.contains(last) && last != "\"" && last != "'"
            } else {
                spaceBefore = false
            }
            let capitalizeStart = expectsSentenceCapital(before: context.typed, autoCapital: autoCapital)
            let ranked = model.nextWords(
                beforeCaret: context.typed,
                context: appContext,
                mode: context.mode,
                limit: CandidateCompleter.limit
            )

            var out: [WordCompletion] = []
            var seen = Set<String>()
            for item in ranked {
                let formatted = formatNextWord(
                    item.word, casing: casing, capitalizeSentenceStart: capitalizeStart)
                guard let completion = WordCompletion(nextWord: formatted, spaceBefore: spaceBefore) else {
                    continue
                }
                if seen.insert(completion.word.lowercased()).inserted {
                    out.append(completion)
                }
            }
            for item in base where seen.insert(item.word.lowercased()).inserted {
                out.append(item)
            }
            return Array(out.prefix(CandidateCompleter.limit))
        }

        let partial = context.partialWord
        // Pure digit tokens ("Wait 5" -> "5pm", "5th") keep ranged completions first.
        if !partial.contains(where: \.isLetter) {
            var out: [WordCompletion] = []
            var seen = Set<String>()
            for item in base where seen.insert(item.word.lowercased()).inserted {
                out.append(item)
            }
            let personalDigits = model.prefixCompletions(
                beforeCaret: context.typed,
                partialWord: partial,
                context: appContext,
                mode: context.mode,
                limit: CandidateCompleter.limit
            )
            for item in personalDigits where item.isPersonal {
                if let comp = formatPrefixWord(
                    item.word, partial: partial, casing: casing, capitalizeSentenceStart: false
                ), seen.insert(comp.word.lowercased()).inserted {
                    out.append(comp)
                }
            }
            return Array(out.prefix(CandidateCompleter.limit))
        }

        let beforePartial = String(context.typed.dropLast(partial.count))
        let capitalizeStart = expectsSentenceCapital(before: beforePartial, autoCapital: autoCapital)
        let effectiveCasing: CandidateCasing =
            CandidateCompleter.isAllCapsWord(partial) ? .uppercased : casing

        let ranked = model.prefixCompletions(
            beforeCaret: context.typed,
            partialWord: partial,
            context: appContext,
            mode: context.mode,
            limit: CandidateCompleter.limit
        )

        var hasPersonalHit = false
        var strongPersonal: [WordCompletion] = []
        var fallbackSeed: [WordCompletion] = []
        for item in ranked {
            guard let comp = formatPrefixWord(
                item.word,
                partial: partial,
                casing: effectiveCasing,
                capitalizeSentenceStart: capitalizeStart
            ) else { continue }
            if item.isPersonal || item.score >= 0.04 {
                if item.isPersonal { hasPersonalHit = true }
                strongPersonal.append(comp)
            } else {
                fallbackSeed.append(comp)
            }
        }

        var out: [WordCompletion] = []
        var seen = Set<String>()
        func appendUnique(_ list: some Sequence<WordCompletion>) {
            for item in list where seen.insert(item.word.lowercased()).inserted {
                out.append(item)
            }
        }

        if hasPersonalHit {
            appendUnique(strongPersonal)
            appendUnique(base)
            appendUnique(fallbackSeed)
        } else {
            let leadingCorrections = base.prefix { $0.kind == .correction }
            appendUnique(leadingCorrections)
            appendUnique(strongPersonal)
            appendUnique(base)
            appendUnique(fallbackSeed)
        }

        return Array(out.prefix(CandidateCompleter.limit))
    }

    private static func formatNextWord(
        _ rawWord: String,
        casing: CandidateCasing,
        capitalizeSentenceStart: Bool
    ) -> String {
        switch casing {
        case .uppercased:
            return rawWord.localizedUppercase
        case .capitalized:
            return CandidateCompleter.capitalizeInitialPreservingRest(rawWord)
        case .none:
            return capitalizeSentenceStart
                ? CandidateCompleter.capitalizeInitialPreservingRest(rawWord)
                : rawWord
        }
    }

    private static func formatPrefixWord(
        _ rawWord: String,
        partial: String,
        casing: CandidateCasing,
        capitalizeSentenceStart: Bool
    ) -> WordCompletion? {
        switch casing {
        case .uppercased:
            return WordCompletion(
                word: rawWord.localizedUppercase, partial: partial, keepsWordCase: true)
        case .capitalized:
            return WordCompletion(
                word: CandidateCompleter.capitalizeInitialPreservingRest(rawWord),
                partial: partial,
                keepsWordCase: true
            )
        case .none:
            let hasSpecialCase =
                rawWord.dropFirst().contains(where: \.isUppercase)
                || rawWord == "I"
                || rawWord.hasPrefix("I'")
                || rawWord.hasPrefix("I\u{2019}")
            let target =
                (!hasSpecialCase && capitalizeSentenceStart)
                ? CandidateCompleter.capitalizeInitialPreservingRest(rawWord)
                : rawWord
            return WordCompletion(word: target, partial: partial, keepsWordCase: false)
        }
    }

    private static let closingQuotes: Set<Character> = ["\"", "'", "\u{201D}", "\u{2019}"]

    private static func expectsSentenceCapital(before: String, autoCapital: Bool) -> Bool {
        guard autoCapital else { return false }
        if before.last?.isNewline == true { return true }
        var trimmed = Substring(before)
        while let last = trimmed.last, last.isWhitespace {
            trimmed = trimmed.dropLast()
        }
        while let last = trimmed.last, closingQuotes.contains(last) || TypingAids.openers.contains(last) {
            if TypingAids.openers.contains(last), trimmed.count == 1 { return true }
            if closingQuotes.contains(last) {
                trimmed = trimmed.dropLast()
            } else {
                break
            }
        }
        guard let last = trimmed.last else { return true }
        return TypingAids.sentenceEnders.contains(last)
    }
}
