import Combine
import CryptoKit
import Foundation
import NaturalLanguage

/// The sentences that the user sent or spoke, in the `sentence` table of the
/// keyboard database.
///
/// Each sentence has one row. A new use of a sentence adds one use to its
/// row and keeps the last form that the user wrote. While the user types,
/// `matches(for:limit:)` gives the sentences that continue the sentence at
/// the caret, best first.
///
/// The sentences are private. Never log or print them. The history is on by
/// default. When the user turns it off, the history removes every sentence
/// and keeps no new ones.
@MainActor
public final class SentenceHistory: ObservableObject {
    /// The uses of one stored sentence in one app or mode context.
    public struct ContextUse: Equatable, Sendable {
        public let context: String
        public let uses: Int
        public let lastAt: Double

        public init(context: String, uses: Int, lastAt: Double) {
            self.context = context
            self.uses = uses
            self.lastAt = lastAt
        }
    }

    /// One stored sentence and its per-context counts, for building the
    /// personal language model in memory without N+1 queries.
    ///
    /// Its description hides the text so a log or a test failure never prints
    /// what the user wrote.
    public struct StoredSentence: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        public let text: String
        public let uses: Int
        public let lastAt: Double
        public let contexts: [ContextUse]

        public init(text: String, uses: Int, lastAt: Double, contexts: [ContextUse] = []) {
            self.text = text
            self.uses = uses
            self.lastAt = lastAt
            self.contexts = contexts
        }

        public var description: String { "StoredSentence(\(text.count) characters, uses: \(uses))" }
        public var debugDescription: String { description }
    }

    /// The most sentences that the history keeps.
    public static let rowLimit = 10_000
    /// A sentence longer than this is not kept. It is usually pasted text.
    public static let maxCharacters = 500
    /// A use loses half its weight in this time.
    public static let halfLife: TimeInterval = 14 * 24 * 3600
    /// The most rows that one search ranks.
    private static let candidateLimit = 200
    private static let enabledKey = "history.sentences"

    @Published public private(set) var count = 0
    @Published public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { clear() }
        }
    }

    private let database: KeyboardDatabase
    private let defaults: UserDefaults
    private let now: () -> Date
    private let limit: Int

    public init(
        database: KeyboardDatabase, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
        limit: Int = SentenceHistory.rowLimit
    ) {
        self.database = database
        self.defaults = defaults
        self.now = now
        self.limit = limit
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        refreshCount()
    }

    /// Splits a submitted text into lines, then each line into sentences,
    /// and keeps each sentence that holds a letter.
    public func record(_ text: String, context: String = "") {
        var counted: Set<SHA256.Digest> = []
        record(text, context: context, counted: &counted)
    }

    /// Keeps each sentence of `text` whose key has no hash in `counted`, and
    /// adds the hash of each kept key to `counted`. The set holds no text.
    public func record(_ text: String, context: String = "", counted: inout Set<SHA256.Digest>) {
        guard isEnabled else { return }
        let sentences = Self.keptSentences(in: text, counted: &counted)
        guard !sentences.isEmpty else { return }
        let at = now().timeIntervalSince1970
        try? database.transaction {
            for sentence in sentences {
                let key = Self.key(sentence)
                try database.execute(
                    """
                    INSERT INTO sentence (text, key, uses, first_at, last_at) VALUES (?, ?, 1, ?, ?)
                    ON CONFLICT (key) DO UPDATE SET text = excluded.text, uses = uses + 1, last_at = excluded.last_at
                    """,
                    [.text(sentence), .text(key), .double(at), .double(at)])
                try database.execute(
                    """
                    INSERT INTO sentence_context (sentence_id, context, uses, last_at)
                    SELECT id, ?, 1, ? FROM sentence WHERE key = ?
                    ON CONFLICT (sentence_id, context) DO UPDATE SET uses = uses + 1, last_at = excluded.last_at
                    """,
                    [.text(context), .double(at), .text(key)])
            }
            try database.execute(
                "DELETE FROM sentence WHERE id IN (SELECT id FROM sentence ORDER BY last_at DESC LIMIT -1 OFFSET ?)",
                [.int(Int64(limit))])
        }
        refreshCount()
    }

    /// All stored sentences with their per-context counts, oldest `last_at`
    /// first, read in two indexed queries.
    public func allSentences() -> [StoredSentence] {
        guard isEnabled else { return [] }
        let sentenceRows =
            (try? database.query(
                "SELECT id, text, uses, last_at FROM sentence ORDER BY last_at ASC, id ASC")) ?? []
        guard !sentenceRows.isEmpty else { return [] }
        let contextRows =
            (try? database.query(
                "SELECT sentence_id, context, uses, last_at FROM sentence_context ORDER BY last_at DESC, context ASC"))
            ?? []
        var contextsBySentence: [Int64: [ContextUse]] = [:]
        for row in contextRows {
            guard let id = row[0].int, let context = row[1].text, let uses = row[2].int,
                let lastAt = row[3].double
            else { continue }
            contextsBySentence[id, default: []].append(
                ContextUse(context: context, uses: Int(uses), lastAt: lastAt))
        }
        return sentenceRows.compactMap { row in
            guard let id = row[0].int, let text = row[1].text, let uses = row[2].int,
                let lastAt = row[3].double
            else { return nil }
            return StoredSentence(
                text: text, uses: Int(uses), lastAt: lastAt,
                contexts: contextsBySentence[id] ?? [])
        }
    }

    /// Filters `text` to the distinct sentences that `record` keeps and whose
    /// normalized keys are not yet in `counted`.
    static func keptSentences(in text: String, counted: inout Set<SHA256.Digest>) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .flatMap { Self.sentences(in: String($0)) }
            .map(Self.collapsed)
            .filter { $0.contains(where: \.isLetter) && $0.count <= Self.maxCharacters }
            .filter { counted.insert(SHA256.hash(data: Data(Self.key($0).utf8))).inserted }
    }

    /// The sentences that continue the sentence at the end of `typed`, best
    /// first. A sentence ranks by its uses, and each use loses half its
    /// weight in `halfLife`. A sentence that `typed` already holds in full is
    /// not a match.
    public func matches(for typed: String, limit: Int = 3) -> [String] {
        guard isEnabled, let fragment = Self.fragment(of: typed) else { return [] }
        let prefix = Self.key(fragment, trimsEnd: false)
        let rows =
            (try? database.query(
                """
                SELECT text, uses, last_at FROM sentence
                WHERE key >= ? AND key < ? AND key != ?
                ORDER BY last_at DESC LIMIT ?
                """,
                [
                    .text(prefix), .text(prefix + "\u{10FFFF}"), .text(Self.key(fragment)),
                    .int(Int64(Self.candidateLimit)),
                ])) ?? []
        let at = now().timeIntervalSince1970
        return rows
            .compactMap { row -> (text: String, score: Double)? in
                guard let text = row[0].text, let uses = row[1].double, let last = row[2].double else { return nil }
                return (text, uses * pow(0.5, max(at - last, 0) / Self.halfLife))
            }
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map(\.text)
    }

    public func clear() {
        try? database.execute("DELETE FROM sentence")
        refreshCount()
    }

    // MARK: - Text

    static func sentences(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).map { String(text[$0]) }
    }

    /// The sentence that the user types at the end of `typed`, or `nil` when
    /// it holds no letter or when `typed` ends a sentence.
    static func fragment(of typed: String) -> String? {
        // A sentence longer than `maxCharacters` is never a match, so the
        // tokenizer reads only the end of a long text.
        let tail = String(typed.suffix(maxCharacters + 1))
        guard let last = sentences(in: tail).last, last.contains(where: \.isLetter) else { return nil }
        let trimmed = last.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"')\u{201D}\u{2019}"))
        if let end = trimmed.last, ".!?\u{2026}".contains(end) { return nil }
        return last
    }

    /// The text with one space between words and no space at the ends.
    private static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The characters that the key removes at the start of a sentence, and
    /// at its end with the end marks.
    private static let enclosing = Set("'\"()[]{}")
    private static let endMarks = Set(".!?\u{2026}")

    /// The form of a sentence that the search compares: NFKC, lowercased,
    /// straight quotes, one ellipsis for three dots, and one space between
    /// words. The quotes and brackets at the start go. A sentence also loses
    /// its end marks and the quotes and brackets at its end. A fragment
    /// keeps its end and one space there, so that "I would " does not find
    /// "I wouldn't".
    private static func key(_ text: String, trimsEnd: Bool = true) -> String {
        var form = text.precomposedStringWithCompatibilityMapping.lowercased()
        for (curly, straight) in [("\u{2018}", "'"), ("\u{2019}", "'"), ("\u{201C}", "\""), ("\u{201D}", "\"")] {
            form = form.replacingOccurrences(of: curly, with: straight)
        }
        form = form.replacingOccurrences(of: #"\.{3,}"#, with: "\u{2026}", options: .regularExpression)
        var words = Substring(collapsed(form))
        words = words.drop { enclosing.contains($0) || $0 == " " }
        if trimsEnd {
            while let last = words.last, enclosing.contains(last) || endMarks.contains(last) || last == " " {
                words = words.dropLast()
            }
            return String(words)
        }
        let endsWithSpace = !words.isEmpty && text.last?.isWhitespace == true
        return endsWithSpace ? words + " " : String(words)
    }

    private func refreshCount() {
        let value = Int((try? database.query("SELECT count(*) FROM sentence"))?.first?.first?.int ?? 0)
        if value != count { count = value }
    }
}
