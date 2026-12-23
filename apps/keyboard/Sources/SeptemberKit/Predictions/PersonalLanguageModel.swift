import Foundation
import NaturalLanguage

/// In-memory personal next-word, prefix-completion, mid-sentence phrase, and
/// prompt-retrieval engine trained from `SentenceHistory` and updated online.
///
/// Uses order-5 interpolated Modified Kneser-Ney smoothing across separate
/// `seed`, `global`, `mode` (`"talk"` vs `"type"`), and per-app
/// (`bundleIdentifier`) distributions, paired with a 1..3-word mid-sentence
/// suffix posting index, a confidence-gated width-4 personal 5-gram beam
/// rollout, and BM25 inverse-document-frequency sentence retrieval.
///
/// Never logs or prints user text. `clear()` wipes every personal token,
/// n-gram, suffix posting, and BM25 document at once while keeping the static
/// spoken-English seed prior and non-private My Panel text phrases in memory.
@MainActor
public final class PersonalLanguageModel {
    public typealias TokenID = UInt32

    /// 30-day half-life for historic sentence observations.
    public nonisolated static let halfLife: TimeInterval = 30 * 86_400
    /// Minimum decayed multiplier before multiplying by `uses`.
    public nonisolated static let minDecayFactor: Double = 0.05
    /// Modified Kneser-Ney bigram discount (`order == 2`).
    public nonisolated static let d2: Double = 0.6
    /// Modified Kneser-Ney trigram through 5-gram discount (`order >= 3`).
    public nonisolated static let d3Plus: Double = 0.75
    /// Minimum step conditional probability to advance a multi-word beam.
    public nonisolated static let beamStepThreshold: Double = 0.24
    /// Token budget at which per-app context weight reaches full strength.
    public nonisolated static let appRampTokens: Double = 300.0

    fileprivate nonisolated static let bosID: TokenID = 0
    fileprivate nonisolated static let eosID: TokenID = 1
    fileprivate nonisolated static let unknownID: TokenID = UInt32.max

    private let includeSeed: Bool
    private let now: () -> Date

    private var vocab: Vocabulary
    private var seedTable: NgramTable
    private var globalTable = NgramTable()
    private var modeTables: [PredictionMode: NgramTable] = [:]
    private var appTables: [String: NgramTable] = [:]

    private var panelPhrases: [String] = []
    private var panelTokenIDs: Set<TokenID> = []

    private var personalSentences: [PersonalSentence] = []
    private var sentenceIndexByKey: [String: Int] = [:]
    private var suffixPostings: [ContextKey: [SuffixPosting]] = [:]
    private var documentFrequency: [TokenID: Int] = [:]
    private var totalDocumentTokens = 0

    private static var cachedStaticSeed: SeedSnapshot?

    public init(includeSeed: Bool = true, now: @escaping () -> Date = Date.init) {
        self.includeSeed = includeSeed
        self.now = now
        let base = includeSeed ? Self.staticSeedSnapshot() : Self.emptySeedSnapshot()
        self.vocab = base.vocab
        self.seedTable = base.table
    }

    // MARK: - Lifecycle & Training

    /// Replaces the in-memory My Panel seed phrases (never written to SQLite)
    /// without disturbing any live personal `TokenID`s or n-gram tables.
    public func setSeedPhrases(_ phrases: [String]) {
        guard phrases != panelPhrases else { return }
        panelPhrases = phrases
        refreshSeedTablePreservingVocab()
    }

    /// Wipes all personal history, n-grams, suffix postings, and BM25
    /// sentences immediately while preserving the static seed prior and My
    /// Panel phrases.
    public func clear() {
        globalTable = NgramTable()
        modeTables.removeAll()
        appTables.removeAll()
        personalSentences.removeAll()
        sentenceIndexByKey.removeAll()
        suffixPostings.removeAll()
        documentFrequency.removeAll()
        totalDocumentTokens = 0

        let base = includeSeed ? Self.staticSeedSnapshot() : Self.emptySeedSnapshot()
        vocab = base.vocab
        seedTable = base.table
        panelTokenIDs.removeAll()
        applyPanelPhrases()
    }

    /// Rebuilds the personal model from stored SQLite sentences (and optional
    /// spoken turns from `SaidList` for cross-sentence transitions).
    public func reload(
        from sentences: [SentenceHistory.StoredSentence],
        talkLines: [SaidLine] = []
    ) {
        clear()
        let currentNow = now().timeIntervalSince1970
        for stored in sentences {
            ingestStoredSentence(stored, now: currentNow)
        }
        observeTalkLines(talkLines)
    }

    /// Adds spoken turns from `SaidList` that are not already in
    /// `SentenceHistory`, preserving spoken context weights without clearing.
    public func observeTalkLines(_ talkLines: [SaidLine]) {
        guard !talkLines.isEmpty else { return }
        let currentNow = now().timeIntervalSince1970
        for line in talkLines {
            ingestTalkTurnCrossBoundaries(line, now: currentNow)
        }
    }

    /// Learns online from a non-private user submission with weight `1.0`.
    public func observe(_ text: String, context: String = "", at date: Date? = nil) {
        let mode: PredictionMode = context == "talk" ? .talk : .type
        let app = (context.isEmpty || context == "talk") ? "" : context
        for sentence in Self.splitSentences(text) {
            let extracted = Self.extractTokens(from: sentence)
            guard !extracted.isEmpty else { continue }
            observeTokens(
                extracted,
                rawSentence: Self.collapsedWhitespace(sentence),
                weight: 1.0,
                mode: mode,
                app: app
            )
        }
    }

    // MARK: - Next-Word & Context-Conditioned Prefix Completions

    /// Top predicted next words given the text immediately before the caret.
    public func nextWords(
        beforeCaret: String,
        context: String = "",
        mode: PredictionMode = .type,
        limit: Int = 6
    ) -> [(word: String, score: Double)] {
        guard limit > 0 else { return [] }
        let contextTokens = queryContextTokens(beforeCaret: beforeCaret)
        let app = (context.isEmpty || context == "talk") ? "" : context

        var candidates = Set<TokenID>()
        collectContextCandidates(
            for: contextTokens, app: app, mode: mode, includeSeed: includeSeed || !panelPhrases.isEmpty,
            into: &candidates)

        var scored: [(id: TokenID, word: String, score: Double, personalWeight: Double)] = []
        scored.reserveCapacity(candidates.count)
        for id in candidates {
            guard id != Self.bosID, id != Self.eosID else { continue }
            let idx = Int(id)
            guard vocab.hasLetter[idx] else { continue }
            let prob = blendedProbability(
                contextTokens: contextTokens, token: id, app: app, mode: mode, includeSeedLayer: true)
            guard prob > 0 else { continue }
            scored.append((id, vocab.preferredSurfaces[idx], prob, vocab.personalWeights[idx]))
        }

        scored.sort { lhs, rhs in
            if abs(lhs.score - rhs.score) > 1e-12 { return lhs.score > rhs.score }
            if lhs.personalWeight != rhs.personalWeight { return lhs.personalWeight > rhs.personalWeight }
            return vocab.norms[Int(lhs.id)] < vocab.norms[Int(rhs.id)]
        }

        return scored.prefix(limit).map { (word: $0.word, score: $0.score) }
    }

    /// Context-conditioned prefix completions for `partialWord`.
    public func prefixCompletions(
        beforeCaret: String,
        partialWord: String,
        context: String = "",
        mode: PredictionMode = .type,
        limit: Int = 6
    ) -> [(word: String, score: Double, isPersonal: Bool)] {
        guard limit > 0 else { return [] }
        let partialNorm = Self.normalizeToken(partialWord)
        guard !partialNorm.isEmpty else { return [] }

        let precedingText = Self.stripTrailingPartial(partialWord, from: beforeCaret)
        let contextTokens = queryContextTokens(beforeCaret: precedingText)
        let app = (context.isEmpty || context == "talk") ? "" : context

        var candidates: [TokenID] = []
        var seenIDs = Set<TokenID>()

        for id in vocab.candidates(forPrefix: partialNorm, limit: 256) {
            let norm = vocab.norms[Int(id)]
            if norm.hasPrefix(partialNorm), norm != partialNorm, seenIDs.insert(id).inserted {
                candidates.append(id)
            }
        }

        // Also include direct n-gram followers from the preceding context so a
        // contextual follower outside the top 256 unigrams is never missed.
        var directFollowers = Set<TokenID>()
        collectDirectFollowers(
            for: contextTokens, app: app, mode: mode,
            includeSeed: includeSeed || !panelPhrases.isEmpty, into: &directFollowers)
        for id in directFollowers where id != Self.bosID && id != Self.eosID {
            let norm = vocab.norms[Int(id)]
            if norm.hasPrefix(partialNorm), norm != partialNorm, seenIDs.insert(id).inserted {
                candidates.append(id)
            }
        }

        guard !candidates.isEmpty else { return [] }

        var scored: [(id: TokenID, word: String, score: Double, isPersonal: Bool)] = []
        scored.reserveCapacity(candidates.count)
        for id in candidates {
            let idx = Int(id)
            let pContext = blendedProbability(
                contextTokens: contextTokens, token: id, app: app, mode: mode, includeSeedLayer: true)
            let pWeight = vocab.personalWeights[idx]
            let isPersonal = pWeight > 0 || panelTokenIDs.contains(id)
            let personalPrior =
                pWeight > 0
                ? 0.015 * min(1.0, log2(1.0 + pWeight) / 4.0)
                : (panelTokenIDs.contains(id) ? 0.01 : 0.0)
            let totalScore = min(1.0, pContext + personalPrior)
            guard totalScore > 0 else { continue }
            scored.append((id, vocab.preferredSurfaces[idx], totalScore, isPersonal))
        }

        scored.sort { lhs, rhs in
            if abs(lhs.score - rhs.score) > 1e-12 { return lhs.score > rhs.score }
            if lhs.isPersonal != rhs.isPersonal { return lhs.isPersonal && !rhs.isPersonal }
            return vocab.norms[Int(lhs.id)] < vocab.norms[Int(rhs.id)]
        }

        return scored.prefix(limit).map { (word: $0.word, score: $0.score, isPersonal: $0.isPersonal) }
    }

    // MARK: - Mid-Sentence Suffix Postings & Confidence-Gated Beam Phrases

    /// Multi-word personal phrase continuations formatted to align with
    /// `PredictionStripe(prediction:typed:source:.history)`.
    public func phrasePredictions(
        for predictionContext: PredictionContext,
        appContext: String = "",
        limit: Int = 3
    ) -> [String] {
        guard limit > 0 else { return [] }
        guard !predictionContext.partialWord.isEmpty || predictionContext.isBetweenWords else { return [] }
        guard globalTable.contentTokenWeight > 0 else { return [] }

        let typed = predictionContext.typed
        guard let activeFragment = SentenceHistory.fragment(of: typed) else { return [] }

        let partialRaw = predictionContext.partialWord
        let partialNorm = Self.normalizeToken(partialRaw)
        let precedingFragment = Self.stripTrailingPartial(partialRaw, from: activeFragment)
        let prevTokens = lookupTokens(in: precedingFragment)
        let mode = predictionContext.mode
        let app = (appContext.isEmpty || appContext == "talk") ? "" : appContext

        var results: [String] = []
        var seenFirstToken = Set<TokenID>()
        var seenLowerPhrase = Set<String>()

        func appendCandidate(tokens: [TokenID]) {
            guard tokens.count >= 2, let firstID = tokens.first else { return }
            guard seenFirstToken.insert(firstID).inserted else { return }
            var words = tokens.map { vocab.preferredSurfaces[Int($0)] }
            if !partialRaw.isEmpty {
                words[0] = Self.mergeTypedPrefixCase(typedPartial: partialRaw, suggested: words[0])
            }
            let phraseKey = words.joined(separator: " ").lowercased()
            guard seenLowerPhrase.insert(phraseKey).inserted else { return }
            let formatted = Self.formatStripePrediction(
                activeFragment: activeFragment,
                typed: typed,
                partialRaw: partialRaw,
                continuationWords: words
            )
            results.append(formatted)
        }

        // 1. Mid-sentence suffix continuations: match trailing 3, 2, then 1 completed words.
        if !prevTokens.isEmpty {
            let maxTuple = min(3, prevTokens.count)
            for tupleLen in stride(from: maxTuple, through: 1, by: -1) {
                if results.count >= limit { break }
                let slice = prevTokens.suffix(tupleLen)
                if slice.contains(Self.unknownID) { continue }
                let key = ContextKey(slice)
                guard let postings = suffixPostings[key], !postings.isEmpty else { continue }

                var tierCandidates: [(tokens: [TokenID], score: Double)] = []
                for posting in postings {
                    let sentence = personalSentences[posting.sentenceIndex]
                    let start = posting.nextWordOffset
                    guard start < sentence.tokenIDs.count else { continue }
                    let firstID = sentence.tokenIDs[start]
                    if !partialNorm.isEmpty {
                        let firstNorm = vocab.norms[Int(firstID)]
                        guard firstNorm.hasPrefix(partialNorm), firstNorm != partialNorm else { continue }
                    }
                    let end = min(sentence.tokenIDs.count, start + PredictionStripe.maxTiles)
                    guard end - start >= 2 else { continue }

                    let appBoost: Double =
                        (!app.isEmpty && (sentence.appWeights[app] ?? 0) > 0)
                        ? 2.5
                        : ((sentence.modeWeights[mode] ?? 0) > 0 ? 1.25 : 0.75)
                    let baseWeight =
                        (!app.isEmpty ? (sentence.appWeights[app] ?? 0) : 0) * 1.5
                        + sentence.globalWeight
                    let score = baseWeight * appBoost * Double(tupleLen * tupleLen)
                    tierCandidates.append((Array(sentence.tokenIDs[start..<end]), score))
                }

                tierCandidates.sort { $0.score > $1.score }
                for candidate in tierCandidates {
                    appendCandidate(tokens: candidate.tokens)
                    if results.count >= limit { break }
                }
            }
        }

        // 2. Confidence-gated width-4 order-5 Kneser-Ney beam rollout over personal tables.
        if results.count < limit {
            let beams = rolloutPersonalBeams(
                prevTokens: prevTokens,
                partialNorm: partialNorm,
                app: app,
                mode: mode,
                beamWidth: 4,
                maxWords: PredictionStripe.maxTiles
            )
            for beam in beams {
                appendCandidate(tokens: beam)
                if results.count >= limit { break }
            }
        }

        return results
    }

    // MARK: - BM25 IDF + App-Scoped Sentence Retrieval

    /// Retrieves up to `limit` relevant personal sentences for Type-mode
    /// `SuggestionPrompt` personalization.
    public func relevantSentences(
        for typed: String,
        appContext: String,
        mode: PredictionMode = .type,
        limit: Int = 6
    ) -> [String] {
        guard limit > 0, !personalSentences.isEmpty else { return [] }
        let app = (appContext.isEmpty || appContext == "talk") ? "" : appContext

        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return recentAppSentences(app: app, limit: limit)
        }

        let endsWithSpace = typed.last?.isWhitespace == true
        let extracted = Self.extractTokens(from: typed)
        if extracted.isEmpty {
            return recentAppSentences(app: app, limit: limit)
        }

        let partialNorm: String? = (!endsWithSpace && !extracted.isEmpty) ? extracted.last?.norm : nil
        let completedNorms = partialNorm != nil ? extracted.dropLast().map(\.norm) : extracted.map(\.norm)

        let docCount = personalSentences.count
        let avgDocLen = max(1.0, Double(totalDocumentTokens) / Double(docCount))
        let k1 = 1.2
        let b = 0.75

        struct QueryTerm {
            let id: TokenID?
            let prefix: String?
            let idf: Double
            let isInformative: Bool
        }

        func isInformativeTerm(norm: String, df: Int, idf: Double) -> Bool {
            guard !Self.stopwords.contains(norm) else { return false }
            if idf >= 1.1 { return true }
            // Small-corpus bootstrap fallback: in a corpus of fewer than 10
            // sentences, `df == 2` cannot mathematically reach `idf >= 1.1`.
            if docCount <= 2 { return df > 0 }
            if docCount < 10 { return df * 2 <= docCount }
            return false
        }

        var queryTerms: [QueryTerm] = []
        var seenNorms = Set<String>()
        for norm in completedNorms where seenNorms.insert(norm).inserted {
            guard let id = vocab.idByNorm[norm], let df = documentFrequency[id], df > 0 else { continue }
            let idf = Self.bm25IDF(docCount: docCount, df: df)
            let informative = isInformativeTerm(norm: norm, df: df, idf: idf)
            queryTerms.append(QueryTerm(id: id, prefix: nil, idf: idf, isInformative: informative))
        }

        if let pNorm = partialNorm, pNorm.count >= 2, seenNorms.insert(pNorm).inserted {
            if let exactID = vocab.idByNorm[pNorm], let df = documentFrequency[exactID], df > 0 {
                let idf = Self.bm25IDF(docCount: docCount, df: df)
                let informative = isInformativeTerm(norm: pNorm, df: df, idf: idf)
                queryTerms.append(QueryTerm(id: exactID, prefix: pNorm, idf: idf, isInformative: informative))
            } else {
                // Prefix match against personal tokens in the corpus.
                let matchingIDs = vocab.candidates(forPrefix: pNorm, limit: 32).filter {
                    (documentFrequency[$0] ?? 0) > 0
                }
                if !matchingIDs.isEmpty {
                    let combinedDF = min(
                        docCount,
                        matchingIDs.reduce(0) { $0 + (documentFrequency[$1] ?? 0) })
                    let idf = Self.bm25IDF(docCount: docCount, df: max(1, combinedDF))
                    let informative = isInformativeTerm(norm: pNorm, df: max(1, combinedDF), idf: idf)
                    queryTerms.append(QueryTerm(id: nil, prefix: pNorm, idf: idf, isInformative: informative))
                }
            }
        }

        let informativeTerms = queryTerms.filter(\.isInformative)
        guard !informativeTerms.isEmpty else {
            return recentAppSentences(app: app, limit: limit)
        }

        let typedCollapsedKey = extracted.map(\.norm).joined(separator: " ")
        var scored: [(index: Int, score: Double)] = []

        for (index, sentence) in personalSentences.enumerated() {
            if sentence.normalizedKey == typedCollapsedKey, endsWithSpace { continue }

            var matchedInformative = false
            var bm25 = 0.0
            let docLen = Double(sentence.tokenIDs.count)

            for term in queryTerms {
                var tf = 0
                if let id = term.id, sentence.uniqueTokens.contains(id) {
                    tf = sentence.tokenCounts[id] ?? 0
                }
                if tf == 0, let prefix = term.prefix {
                    for tok in sentence.uniqueTokens where vocab.norms[Int(tok)].hasPrefix(prefix) {
                        tf += sentence.tokenCounts[tok] ?? 0
                    }
                }
                guard tf > 0 else { continue }
                if term.isInformative { matchedInformative = true }
                let tfDouble = Double(tf)
                let tfNorm = (tfDouble * (k1 + 1.0)) / (tfDouble + k1 * (1.0 - b + b * (docLen / avgDocLen)))
                bm25 += term.idf * tfNorm
            }

            guard matchedInformative, bm25 > 0 else { continue }

            let appMultiplier: Double
            if !app.isEmpty {
                appMultiplier = (sentence.appWeights[app] ?? 0) > 0 ? 2.5 : 1.0
            } else {
                appMultiplier = 1.0
            }
            let modeMultiplier: Double = (sentence.modeWeights[mode] ?? 0) > 0 ? 1.25 : 1.0
            let recencyMultiplier = 0.7 + 0.3 * min(2.0, sqrt(max(0.05, sentence.globalWeight)))
            let finalScore = bm25 * appMultiplier * modeMultiplier * recencyMultiplier
            scored.append((index, finalScore))
        }

        guard !scored.isEmpty else {
            return recentAppSentences(app: app, limit: limit)
        }

        scored.sort { lhs, rhs in
            if abs(lhs.score - rhs.score) > 1e-12 { return lhs.score > rhs.score }
            return personalSentences[lhs.index].globalWeight > personalSentences[rhs.index].globalWeight
        }
        return scored.prefix(limit).map { personalSentences[$0.index].text }
    }

    // MARK: - Private Helpers

    private func recentAppSentences(app: String, limit: Int) -> [String] {
        guard !app.isEmpty else { return [] }
        return personalSentences
            .compactMap { sentence -> (text: String, weight: Double)? in
                guard let weight = sentence.appWeights[app], weight > 0 else { return nil }
                return (sentence.text, weight)
            }
            .sorted { $0.weight > $1.weight }
            .prefix(limit)
            .map(\.text)
    }

    private func refreshSeedTablePreservingVocab() {
        let base = includeSeed ? Self.staticSeedSnapshot() : Self.emptySeedSnapshot()
        seedTable = base.table
        let staticCount = base.vocab.seedWeights.count
        for idx in 0..<vocab.seedWeights.count {
            vocab.seedWeights[idx] = idx < staticCount ? base.vocab.seedWeights[idx] : 0
        }
        panelTokenIDs.removeAll()
        applyPanelPhrases()
    }

    private func applyPanelPhrases() {
        for phrase in panelPhrases {
            for sentence in Self.splitSentences(phrase) {
                let extracted = Self.extractTokens(from: sentence)
                guard !extracted.isEmpty else { continue }
                var seq: [TokenID] = [Self.bosID]
                seq.reserveCapacity(extracted.count + 2)
                for token in extracted {
                    let id = vocab.intern(
                        norm: token.norm,
                        surface: token.surface,
                        personalWeight: 0,
                        seedWeight: 3.0,
                        tracksUserCasing: true
                    )
                    panelTokenIDs.insert(id)
                    seq.append(id)
                }
                seq.append(Self.eosID)
                seedTable.observe(sequence: seq, weight: 3.0)
            }
        }
    }

    private func ingestStoredSentence(_ stored: SentenceHistory.StoredSentence, now: Double) {
        let extracted = Self.extractTokens(from: stored.text)
        guard !extracted.isEmpty else { return }
        let rawText = Self.collapsedWhitespace(stored.text)
        let overallWeight = Self.decayedWeight(uses: stored.uses, lastAt: stored.lastAt, now: now)

        if stored.contexts.isEmpty {
            observeTokens(extracted, rawSentence: rawText, weight: overallWeight, mode: .type, app: "")
            return
        }

        var contextWeightSum = 0.0
        for ctxUse in stored.contexts {
            let w = Self.decayedWeight(uses: ctxUse.uses, lastAt: ctxUse.lastAt, now: now)
            contextWeightSum += w
            let mode: PredictionMode = ctxUse.context == "talk" ? .talk : .type
            let app = (ctxUse.context.isEmpty || ctxUse.context == "talk") ? "" : ctxUse.context
            observeTokens(extracted, rawSentence: rawText, weight: w, mode: mode, app: app)
        }

        // Preserve pre-migration uses when a sentence predates `sentence_context`.
        if overallWeight > contextWeightSum + 1e-6 {
            observeTokens(
                extracted, rawSentence: rawText, weight: overallWeight - contextWeightSum, mode: .type, app: "")
        }
    }

    private func ingestTalkTurnCrossBoundaries(_ line: SaidLine, now: Double) {
        let sentences = Self.splitSentences(line.text)
        guard sentences.count >= 2 else { return }
        let weight = Self.decayedWeight(uses: 1, lastAt: line.date.timeIntervalSince1970, now: now) * 0.5
        for sentence in sentences {
            let extracted = Self.extractTokens(from: sentence)
            guard !extracted.isEmpty else { continue }
            let rawText = Self.collapsedWhitespace(sentence)
            if sentenceIndexByKey[extracted.map(\.norm).joined(separator: " ")] == nil {
                observeTokens(extracted, rawSentence: rawText, weight: weight, mode: .talk, app: "")
            }
        }
    }

    private func observeTokens(
        _ extracted: [ExtractedToken],
        rawSentence: String,
        weight: Double,
        mode: PredictionMode,
        app: String
    ) {
        guard weight > 0, !extracted.isEmpty else { return }
        var seq: [TokenID] = [Self.bosID]
        seq.reserveCapacity(extracted.count + 2)
        var bodyIDs: [TokenID] = []
        bodyIDs.reserveCapacity(extracted.count)

        for token in extracted {
            let id = vocab.intern(
                norm: token.norm,
                surface: token.surface,
                personalWeight: weight,
                seedWeight: 0,
                tracksUserCasing: true
            )
            seq.append(id)
            bodyIDs.append(id)
        }
        seq.append(Self.eosID)

        globalTable.observe(sequence: seq, weight: weight)
        modeTables[mode, default: NgramTable()].observe(sequence: seq, weight: weight)
        if !app.isEmpty {
            appTables[app, default: NgramTable()].observe(sequence: seq, weight: weight)
        }

        let normalizedKey = extracted.map(\.norm).joined(separator: " ")
        if let existingIdx = sentenceIndexByKey[normalizedKey] {
            personalSentences[existingIdx].text = rawSentence
            personalSentences[existingIdx].globalWeight += weight
            personalSentences[existingIdx].modeWeights[mode, default: 0] += weight
            if !app.isEmpty {
                personalSentences[existingIdx].appWeights[app, default: 0] += weight
            }
        } else {
            let idx = personalSentences.count
            sentenceIndexByKey[normalizedKey] = idx
            var counts: [TokenID: Int] = [:]
            for id in bodyIDs { counts[id, default: 0] += 1 }
            let unique = Set(bodyIDs)
            for id in unique { documentFrequency[id, default: 0] += 1 }
            totalDocumentTokens += bodyIDs.count

            let entry = PersonalSentence(
                text: rawSentence,
                normalizedKey: normalizedKey,
                tokenIDs: bodyIDs,
                uniqueTokens: unique,
                tokenCounts: counts,
                globalWeight: weight,
                modeWeights: [mode: weight],
                appWeights: app.isEmpty ? [:] : [app: weight]
            )
            personalSentences.append(entry)

            let maxTuple = min(3, bodyIDs.count)
            if maxTuple >= 1 {
                for tupleLen in 1...maxTuple {
                    guard bodyIDs.count > tupleLen else { continue }
                    for pos in 0..<(bodyIDs.count - tupleLen) {
                        let key = ContextKey(bodyIDs[pos..<(pos + tupleLen)])
                        suffixPostings[key, default: []].append(
                            SuffixPosting(sentenceIndex: idx, nextWordOffset: pos + tupleLen))
                    }
                }
            }
        }
    }

    private func blendedProbability(
        contextTokens: [TokenID],
        token: TokenID,
        app: String,
        mode: PredictionMode,
        includeSeedLayer: Bool
    ) -> Double {
        let key = ContextKey(contextTokens.suffix(4))

        var weightedSum = 0.0
        var totalWeight = 0.0

        if includeSeedLayer, seedTable.totalUnigramWeight > 0 {
            weightedSum += 1.0 * seedTable.knProbability(context: key, token: token)
            totalWeight += 1.0
        }
        if globalTable.totalUnigramWeight > 0 {
            weightedSum += 2.5 * globalTable.knProbability(context: key, token: token)
            totalWeight += 2.5
        }
        if let mTable = modeTables[mode], mTable.totalUnigramWeight > 0 {
            weightedSum += 2.0 * mTable.knProbability(context: key, token: token)
            totalWeight += 2.0
        }
        if !app.isEmpty, let aTable = appTables[app], aTable.contentTokenWeight > 0 {
            let appWeight = 3.5 * min(1.0, aTable.contentTokenWeight / Self.appRampTokens)
            weightedSum += appWeight * aTable.knProbability(context: key, token: token)
            totalWeight += appWeight
        }

        guard totalWeight > 0 else { return 0 }
        return weightedSum / totalWeight
    }

    private func rolloutPersonalBeams(
        prevTokens: [TokenID],
        partialNorm: String,
        app: String,
        mode: PredictionMode,
        beamWidth: Int,
        maxWords: Int
    ) -> [[TokenID]] {
        let baseCtx = Array(([Self.bosID] + prevTokens).suffix(4))
        let lastPrev = prevTokens.last

        struct Beam {
            var tokens: [TokenID]
            var logScore: Double
        }

        var activeBeams: [Beam] = []
        var finishedBeams: [Beam] = []

        // Step 1: optionally constrained to `partialNorm`.
        if !partialNorm.isEmpty {
            let matching = vocab.candidates(forPrefix: partialNorm, limit: 128).filter { id in
                let idx = Int(id)
                guard vocab.personalWeights[idx] > 0 else { return false }
                let norm = vocab.norms[idx]
                return norm.hasPrefix(partialNorm) && norm != partialNorm && id != lastPrev
            }
            var rawProbs: [(id: TokenID, p: Double)] = []
            var sumP = 0.0
            for id in matching {
                let p = blendedProbability(
                    contextTokens: baseCtx, token: id, app: app, mode: mode, includeSeedLayer: false)
                if p > 0 {
                    rawProbs.append((id, p))
                    sumP += p
                }
            }
            if sumP > 0 {
                rawProbs.sort { $0.p > $1.p }
                for item in rawProbs.prefix(beamWidth) {
                    let condP = item.p / sumP
                    if condP >= Self.beamStepThreshold {
                        activeBeams.append(Beam(tokens: [item.id], logScore: log(condP)))
                    }
                }
            }
        } else {
            let eosP = blendedProbability(
                contextTokens: baseCtx, token: Self.eosID, app: app, mode: mode, includeSeedLayer: false)
            var cands = Set<TokenID>()
            collectDirectFollowers(
                for: baseCtx, app: app, mode: mode, includeSeed: false, into: &cands)
            var scored: [(id: TokenID, p: Double)] = []
            for id in cands where id != Self.bosID && id != Self.eosID && id != lastPrev {
                guard vocab.personalWeights[Int(id)] > 0 else { continue }
                let p = blendedProbability(
                    contextTokens: baseCtx, token: id, app: app, mode: mode, includeSeedLayer: false)
                if p >= Self.beamStepThreshold {
                    scored.append((id, p))
                }
            }
            scored.sort { $0.p > $1.p }
            if let best = scored.first, eosP <= best.p {
                for item in scored.prefix(beamWidth) {
                    activeBeams.append(Beam(tokens: [item.id], logScore: log(item.p)))
                }
            }
        }

        guard !activeBeams.isEmpty, maxWords >= 2 else { return [] }

        for _ in 2...maxWords {
            var nextPool: [Beam] = []
            for beam in activeBeams {
                let stepCtx = Array((baseCtx + beam.tokens).suffix(4))
                let eosP = blendedProbability(
                    contextTokens: stepCtx, token: Self.eosID, app: app, mode: mode, includeSeedLayer: false)

                var cands = Set<TokenID>()
                collectDirectFollowers(
                    for: stepCtx, app: app, mode: mode, includeSeed: false, into: &cands)

                var validNext: [(id: TokenID, p: Double)] = []
                for id in cands where id != Self.bosID && id != Self.eosID {
                    guard vocab.personalWeights[Int(id)] > 0 else { continue }
                    guard !beam.tokens.contains(id), id != lastPrev else { continue }
                    let p = blendedProbability(
                        contextTokens: stepCtx, token: id, app: app, mode: mode, includeSeedLayer: false)
                    if p >= Self.beamStepThreshold {
                        validNext.append((id, p))
                    }
                }
                validNext.sort { $0.p > $1.p }

                guard let top = validNext.first, eosP <= top.p else {
                    if beam.tokens.count >= 2 {
                        finishedBeams.append(beam)
                    }
                    continue
                }

                for item in validNext.prefix(beamWidth) {
                    nextPool.append(
                        Beam(tokens: beam.tokens + [item.id], logScore: beam.logScore + log(item.p)))
                }
            }

            if nextPool.isEmpty { break }
            nextPool.sort {
                ($0.logScore / Double($0.tokens.count)) > ($1.logScore / Double($1.tokens.count))
            }
            activeBeams = Array(nextPool.prefix(beamWidth))
        }

        for beam in activeBeams where beam.tokens.count >= 2 {
            finishedBeams.append(beam)
        }

        finishedBeams.sort { lhs, rhs in
            let lhsAvg = lhs.logScore / Double(lhs.tokens.count)
            let rhsAvg = rhs.logScore / Double(rhs.tokens.count)
            if abs(lhsAvg - rhsAvg) > 0.08 { return lhsAvg > rhsAvg }
            return lhs.tokens.count > rhs.tokens.count
        }
        return finishedBeams.map(\.tokens)
    }

    private func queryContextTokens(beforeCaret: String) -> [TokenID] {
        guard let fragment = SentenceHistory.fragment(of: beforeCaret) else {
            return [Self.bosID]
        }
        let ids = lookupTokens(in: fragment)
        return Array(([Self.bosID] + ids).suffix(4))
    }

    private func lookupTokens(in text: String) -> [TokenID] {
        Self.extractTokens(from: text).map { vocab.idByNorm[$0.norm] ?? Self.unknownID }
    }

    private func collectContextCandidates(
        for contextTokens: [TokenID],
        app: String,
        mode: PredictionMode,
        includeSeed: Bool,
        into out: inout Set<TokenID>
    ) {
        collectDirectFollowers(
            for: contextTokens, app: app, mode: mode, includeSeed: includeSeed, into: &out)

        if !app.isEmpty, var aTable = appTables[app] {
            for id in aTable.topContinuationTokens(limit: 32) { out.insert(id) }
            appTables[app] = aTable
        }
        if var mTable = modeTables[mode] {
            for id in mTable.topContinuationTokens(limit: 32) { out.insert(id) }
            modeTables[mode] = mTable
        }
        for id in globalTable.topContinuationTokens(limit: 48) { out.insert(id) }
        if includeSeed {
            for id in seedTable.topContinuationTokens(limit: 24) { out.insert(id) }
        }
    }

    private func collectDirectFollowers(
        for contextTokens: [TokenID],
        app: String,
        mode: PredictionMode,
        includeSeed: Bool,
        into out: inout Set<TokenID>
    ) {
        var key = ContextKey(contextTokens.suffix(4))
        while key.length > 0 {
            if !key.containsUnknown {
                if !app.isEmpty, let node = appTables[app]?.nodes[key] {
                    for id in node.next.keys { out.insert(id) }
                }
                if let node = modeTables[mode]?.nodes[key] {
                    for id in node.next.keys { out.insert(id) }
                }
                if let node = globalTable.nodes[key] {
                    for id in node.next.keys { out.insert(id) }
                }
                if includeSeed, let node = seedTable.nodes[key] {
                    for id in node.next.keys { out.insert(id) }
                }
            }
            key = key.droppingFirst
        }
    }

    // MARK: - Seed Builders

    private static func emptySeedSnapshot() -> SeedSnapshot {
        SeedSnapshot(vocab: Vocabulary(), table: NgramTable())
    }

    private static func staticSeedSnapshot() -> SeedSnapshot {
        if let cached = cachedStaticSeed { return cached }
        var vocab = Vocabulary()
        var table = NgramTable()

        for sentence in PersonalLanguageModelSeed.sentences {
            let extracted = extractTokens(from: sentence)
            guard !extracted.isEmpty else { continue }
            var seq: [TokenID] = [bosID]
            seq.reserveCapacity(extracted.count + 2)
            for token in extracted {
                let id = vocab.intern(
                    norm: token.norm,
                    surface: token.surface,
                    personalWeight: 0,
                    seedWeight: 1.0,
                    tracksUserCasing: false
                )
                seq.append(id)
            }
            seq.append(eosID)
            table.observe(sequence: seq, weight: 1.0)
        }

        let words = PersonalLanguageModelSeed.frequentWords.split(whereSeparator: \.isWhitespace)
        for (rank, rawWord) in words.enumerated() {
            let surface = String(rawWord)
            let norm = normalizeToken(surface)
            guard !norm.isEmpty, !truncatedContractions.contains(norm) else { continue }
            let weight = 8.0 / Double(rank + 12)
            let id = vocab.intern(
                norm: norm,
                surface: surface,
                personalWeight: 0,
                seedWeight: weight,
                tracksUserCasing: false
            )
            table.observeDictionaryWord(id, weight: weight)
        }

        _ = table.topContinuationTokens(limit: 48)
        vocab.sortAllDirtyBuckets()
        let snapshot = SeedSnapshot(vocab: vocab, table: table)
        cachedStaticSeed = snapshot
        return snapshot
    }

    // MARK: - Static Text & Math Helpers

    private static func decayedWeight(uses: Int, lastAt: Double, now: Double) -> Double {
        let age = max(now - lastAt, 0)
        let decay = max(minDecayFactor, pow(0.5, age / halfLife))
        return decay * Double(max(1, uses))
    }

    private static func bm25IDF(docCount: Int, df: Int) -> Double {
        log(1.0 + (Double(max(0, docCount - df)) + 0.5) / (Double(df) + 0.5))
    }

    private static func collapsedWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func splitSentences(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).flatMap { line -> [String] in
            let lineStr = String(line)
            let tokenizer = NLTokenizer(unit: .sentence)
            tokenizer.string = lineStr
            let parts = tokenizer.tokens(for: lineStr.startIndex..<lineStr.endIndex).map { String(lineStr[$0]) }
            return parts.isEmpty ? [lineStr] : parts
        }
    }

    struct ExtractedToken {
        let norm: String
        let surface: String
    }

    static func extractTokens(from text: String) -> [ExtractedToken] {
        var out: [ExtractedToken] = []
        var buffer = ""

        func flush() {
            guard !buffer.isEmpty else { return }
            defer { buffer.removeAll(keepingCapacity: true) }
            let hadLeadingApostrophe = buffer.first.map(isApostrophe) ?? false
            var slice = Substring(buffer).drop(while: isApostrophe)
            if hadLeadingApostrophe {
                while let last = slice.last, isApostrophe(last) {
                    slice = slice.dropLast()
                }
            }
            guard !slice.isEmpty, slice.contains(where: { $0.isLetter || $0.isNumber }) else { return }
            let surface = String(slice)
            let norm = normalizeToken(surface)
            if !norm.isEmpty {
                out.append(ExtractedToken(norm: norm, surface: surface))
            }
        }

        for ch in text {
            if isWordCharacter(ch) {
                buffer.append(ch)
            } else {
                flush()
            }
        }
        flush()
        return out
    }

    static func normalizeToken(_ raw: String) -> String {
        let hadLeadingApostrophe = raw.first.map(isApostrophe) ?? false
        var normalized = raw.precomposedStringWithCompatibilityMapping.lowercased()
        normalized = normalized.replacingOccurrences(of: "\u{2018}", with: "'")
        normalized = normalized.replacingOccurrences(of: "\u{2019}", with: "'")
        var slice = Substring(normalized).drop { $0 == "'" }
        if hadLeadingApostrophe {
            while slice.last == "'" { slice = slice.dropLast() }
        }
        guard slice.contains(where: { $0.isLetter || $0.isNumber }) else { return "" }
        return String(slice)
    }

    private static func isWordCharacter(_ ch: Character) -> Bool {
        ch.isLetter || ch.isNumber || isApostrophe(ch)
    }

    private static func isApostrophe(_ ch: Character) -> Bool {
        ch == "'" || ch == "\u{2019}" || ch == "\u{2018}"
    }

    private static func stripTrailingPartial(_ partial: String, from beforeCaret: String) -> String {
        guard !partial.isEmpty, beforeCaret.hasSuffix(partial) else { return beforeCaret }
        return String(beforeCaret.dropLast(partial.count))
    }

    private static func mergeTypedPrefixCase(typedPartial: String, suggested: String) -> String {
        guard !typedPartial.isEmpty, suggested.count >= typedPartial.count else { return suggested }
        let merged = zip(typedPartial, suggested).map { typed, cand in
            typed.isUppercase ? typed : cand
        }
        return String(merged) + suggested.dropFirst(typedPartial.count)
    }

    /// Formats a predicted continuation so `PredictionStripe(prediction:typed:)`
    /// aligns across spaces, partial words, and trailing punctuation.
    private static func formatStripePrediction(
        activeFragment: String,
        typed: String,
        partialRaw: String,
        continuationWords: [String]
    ) -> String {
        guard !continuationWords.isEmpty else { return "" }
        let endsWithWhitespace = typed.last?.isWhitespace == true
        let fragmentWords = activeFragment.split(whereSeparator: \.isWhitespace).map(String.init)

        if endsWithWhitespace {
            let prefix = fragmentWords.joined(separator: " ")
            return prefix.isEmpty
                ? continuationWords.joined(separator: " ")
                : prefix + " " + continuationWords.joined(separator: " ")
        }

        if !partialRaw.isEmpty, let lastToken = fragmentWords.last, lastToken.hasSuffix(partialRaw) {
            let leadPunctuation = String(lastToken.dropLast(partialRaw.count))
            var adjusted = continuationWords
            adjusted[0] = leadPunctuation + adjusted[0]
            let prior = fragmentWords.dropLast().joined(separator: " ")
            return prior.isEmpty
                ? adjusted.joined(separator: " ")
                : prior + " " + adjusted.joined(separator: " ")
        }

        // Caret follows punctuation with no space yet (e.g. "When ready,").
        let prefix = fragmentWords.joined(separator: " ")
        return prefix.isEmpty
            ? continuationWords.joined(separator: " ")
            : prefix + " " + continuationWords.joined(separator: " ")
    }

    fileprivate nonisolated static let englishCapitalI: [String: String] = [
        "i": "I",
        "i'm": "I'm",
        "i'll": "I'll",
        "i've": "I've",
        "i'd": "I'd",
    ]

    private static let truncatedContractions: Set<String> = [
        "don", "didn", "doesn", "isn", "aren", "wasn", "weren",
        "couldn", "wouldn", "shouldn", "haven", "hasn", "hadn",
        "ain", "ve", "ll", "re", "nt",
    ]

    private static let stopwords: Set<String> = [
        "a", "an", "and", "are", "as", "at", "be", "been", "being", "but", "by",
        "can", "could", "did", "do", "does", "for", "from", "get", "got", "had",
        "has", "have", "he", "her", "here", "him", "his", "how", "i", "i'd",
        "i'll", "i'm", "i've", "if", "in", "into", "is", "it", "it's", "its",
        "just", "let", "me", "my", "no", "not", "now", "of", "on", "one", "or",
        "our", "out", "please", "she", "so", "some", "than", "that", "that's",
        "the", "their", "them", "then", "there", "these", "they", "this", "to",
        "too", "up", "us", "very", "was", "we", "were", "what", "when", "where",
        "which", "while", "who", "why", "will", "with", "would", "you", "your",
    ]
}

// MARK: - Internal Data Structures

private struct SeedSnapshot {
    let vocab: Vocabulary
    let table: NgramTable
}

private struct PersonalSentence {
    var text: String
    let normalizedKey: String
    let tokenIDs: [PersonalLanguageModel.TokenID]
    let uniqueTokens: Set<PersonalLanguageModel.TokenID>
    let tokenCounts: [PersonalLanguageModel.TokenID: Int]
    var globalWeight: Double
    var modeWeights: [PredictionMode: Double]
    var appWeights: [String: Double]
}

private struct SuffixPosting {
    let sentenceIndex: Int
    let nextWordOffset: Int
}

/// Fixed-size packed n-gram context key (0..4 `TokenID`s, zero heap allocation).
struct ContextKey: Hashable, Sendable {
    let length: UInt8
    let t0: UInt32
    let t1: UInt32
    let t2: UInt32
    let t3: UInt32

    init(length: UInt8, t0: UInt32, t1: UInt32, t2: UInt32, t3: UInt32) {
        self.length = length
        self.t0 = t0
        self.t1 = t1
        self.t2 = t2
        self.t3 = t3
    }

    init(_ slice: ArraySlice<UInt32>) {
        let count = min(4, slice.count)
        let base = slice.endIndex - count
        self.length = UInt8(count)
        self.t0 = count > 0 ? slice[base] : 0
        self.t1 = count > 1 ? slice[base + 1] : 0
        self.t2 = count > 2 ? slice[base + 2] : 0
        self.t3 = count > 3 ? slice[base + 3] : 0
    }

    init(_ array: [UInt32]) {
        self.init(array[...])
    }

    var droppingFirst: ContextKey {
        switch length {
        case 4: ContextKey(length: 3, t0: t1, t1: t2, t2: t3, t3: 0)
        case 3: ContextKey(length: 2, t0: t1, t1: t2, t2: 0, t3: 0)
        case 2: ContextKey(length: 1, t0: t1, t1: 0, t2: 0, t3: 0)
        default: ContextKey(length: 0, t0: 0, t1: 0, t2: 0, t3: 0)
        }
    }

    var containsUnknown: Bool {
        let unk = PersonalLanguageModel.unknownID
        return (length > 0 && t0 == unk)
            || (length > 1 && t1 == unk)
            || (length > 2 && t2 == unk)
            || (length > 3 && t3 == unk)
    }
}

private struct Vocabulary {
    var norms: [String] = ["<s>", "</s>"]
    var preferredSurfaces: [String] = ["<s>", "</s>"]
    var hasLetter: [Bool] = [false, false]
    var personalWeights: [Double] = [0, 0]
    var seedWeights: [Double] = [0, 0]
    var surfaceWeights: [[String: Double]] = [[:], [:]]
    var idByNorm: [String: UInt32] = ["<s>": 0, "</s>": 1]

    private var prefix1: [String: [UInt32]] = [:]
    private var prefix2: [String: [UInt32]] = [:]
    private var dirty1: Set<String> = []
    private var dirty2: Set<String> = []

    mutating func intern(
        norm: String,
        surface: String,
        personalWeight: Double,
        seedWeight: Double,
        tracksUserCasing: Bool
    ) -> UInt32 {
        let id: UInt32
        let isNew: Bool
        if let existing = idByNorm[norm] {
            id = existing
            isNew = false
        } else {
            id = UInt32(norms.count)
            idByNorm[norm] = id
            norms.append(norm)
            let defaultSurface = PersonalLanguageModel.englishCapitalI[norm] ?? norm
            preferredSurfaces.append(defaultSurface)
            hasLetter.append(norm.contains(where: \.isLetter))
            personalWeights.append(0)
            seedWeights.append(0)
            surfaceWeights.append([:])
            isNew = true
        }

        let idx = Int(id)
        if personalWeight > 0 { personalWeights[idx] += personalWeight }
        if seedWeight > 0 { seedWeights[idx] += seedWeight }

        if tracksUserCasing {
            let obsWeight = max(personalWeight, seedWeight)
            if let pronoun = PersonalLanguageModel.englishCapitalI[norm] {
                preferredSurfaces[idx] = pronoun
            } else if obsWeight > 0 {
                let hasNonInitialUpper = surface.dropFirst().contains(where: \.isUppercase)
                let key = hasNonInitialUpper ? surface : norm
                surfaceWeights[idx][key, default: 0] += obsWeight
                if let best = surfaceWeights[idx].max(by: { lhs, rhs in
                    if abs(lhs.value - rhs.value) > 1e-12 { return lhs.value < rhs.value }
                    return lhs.key == norm && rhs.key != norm
                }) {
                    preferredSurfaces[idx] = best.key
                }
            }
        }

        let p1 = String(norm.prefix(1))
        if isNew {
            prefix1[p1, default: []].append(id)
        }
        dirty1.insert(p1)

        if norm.count >= 2 {
            let p2 = String(norm.prefix(2))
            if isNew {
                prefix2[p2, default: []].append(id)
            }
            dirty2.insert(p2)
        }

        return id
    }

    mutating func candidates(forPrefix prefix: String, limit: Int) -> [UInt32] {
        if prefix.count >= 2 {
            let key = String(prefix.prefix(2))
            guard var bucket = prefix2[key] else { return [] }
            if dirty2.remove(key) != nil {
                sortBucket(&bucket)
                prefix2[key] = bucket
            }
            return Array(bucket.prefix(limit))
        } else {
            let key = String(prefix.prefix(1))
            guard var bucket = prefix1[key] else { return [] }
            if dirty1.remove(key) != nil {
                sortBucket(&bucket)
                prefix1[key] = bucket
            }
            return Array(bucket.prefix(limit))
        }
    }

    mutating func sortAllDirtyBuckets() {
        for key in dirty1 {
            if var bucket = prefix1[key] {
                sortBucket(&bucket)
                prefix1[key] = bucket
            }
        }
        dirty1.removeAll()
        for key in dirty2 {
            if var bucket = prefix2[key] {
                sortBucket(&bucket)
                prefix2[key] = bucket
            }
        }
        dirty2.removeAll()
    }

    private func sortBucket(_ bucket: inout [UInt32]) {
        bucket.sort { lhs, rhs in
            let lw = personalWeights[Int(lhs)] * 2.5 + seedWeights[Int(lhs)]
            let rw = personalWeights[Int(rhs)] * 2.5 + seedWeights[Int(rhs)]
            if abs(lw - rw) > 1e-12 { return lw > rw }
            return norms[Int(lhs)] < norms[Int(rhs)]
        }
    }
}

private struct NgramContextNode {
    var totalWeight: Double = 0
    var subtractedMass: Double = 0
    var next: [UInt32: Double] = [:]
}

private struct NgramTable {
    var unigrams: [UInt32: Double] = [:]
    var totalUnigramWeight: Double = 0
    var contentTokenWeight: Double = 0
    var leftContexts: [UInt32: Set<UInt32>] = [:]
    var totalDistinctBigrams: Int = 0
    var nodes: [ContextKey: NgramContextNode] = [:]

    private var cachedTopTokens: [UInt32] = []
    private var topTokensDirty = false

    mutating func observeDictionaryWord(_ id: UInt32, weight: Double) {
        guard weight > 0 else { return }
        unigrams[id, default: 0] += weight
        totalUnigramWeight += weight
        contentTokenWeight += weight
        topTokensDirty = true
    }

    mutating func observe(sequence: [UInt32], weight: Double) {
        guard weight > 0, sequence.count >= 2 else { return }
        for tok in sequence.dropFirst() {
            unigrams[tok, default: 0] += weight
            totalUnigramWeight += weight
            if tok != PersonalLanguageModel.eosID {
                contentTokenWeight += weight
            }
        }

        for i in 1..<sequence.count {
            let prev = sequence[i - 1]
            let cur = sequence[i]
            if leftContexts[cur, default: []].insert(prev).inserted {
                totalDistinctBigrams += 1
            }
        }

        let maxContext = min(4, sequence.count - 1)
        if maxContext >= 1 {
            for contextLen in 1...maxContext {
                let discount = contextLen == 1 ? PersonalLanguageModel.d2 : PersonalLanguageModel.d3Plus
                for start in 0...(sequence.count - contextLen - 1) {
                    let key = ContextKey(sequence[start..<(start + contextLen)])
                    let nextTok = sequence[start + contextLen]
                    var node = nodes[key, default: NgramContextNode()]
                    let oldCount = node.next[nextTok] ?? 0
                    let newCount = oldCount + weight
                    node.next[nextTok] = newCount
                    node.totalWeight += weight
                    node.subtractedMass += min(discount, 0.5 * newCount) - min(discount, 0.5 * oldCount)
                    nodes[key] = node
                }
            }
        }
        topTokensDirty = true
    }

    func knProbability(context: ContextKey, token: UInt32) -> Double {
        if context.length == 0 {
            let pUni = totalUnigramWeight > 0 ? (unigrams[token] ?? 0) / totalUnigramWeight : 0
            guard totalDistinctBigrams > 0 else { return pUni }
            let lc = leftContexts[token]?.count ?? 0
            guard lc > 0 else { return 0.02 * pUni }
            let pCont = Double(lc) / Double(totalDistinctBigrams)
            return 0.98 * pCont + 0.02 * pUni
        }

        let lower = knProbability(context: context.droppingFirst, token: token)
        guard !context.containsUnknown, let node = nodes[context], node.totalWeight > 0 else {
            return lower
        }

        let discount = context.length == 1 ? PersonalLanguageModel.d2 : PersonalLanguageModel.d3Plus
        let count = node.next[token] ?? 0
        let first: Double
        if count > 0 {
            let d = min(discount, 0.5 * count)
            first = max(count - d, 0) / node.totalWeight
        } else {
            first = 0
        }
        let lambda = node.subtractedMass / node.totalWeight
        return first + lambda * lower
    }

    mutating func topContinuationTokens(limit: Int) -> [UInt32] {
        if topTokensDirty {
            var list = Array(unigrams.keys.filter {
                $0 != PersonalLanguageModel.bosID && $0 != PersonalLanguageModel.eosID
            })
            list.sort { lhs, rhs in
                let llc = leftContexts[lhs]?.count ?? 0
                let rlc = leftContexts[rhs]?.count ?? 0
                if llc != rlc { return llc > rlc }
                return (unigrams[lhs] ?? 0) > (unigrams[rhs] ?? 0)
            }
            cachedTopTokens = Array(list.prefix(96))
            topTokensDirty = false
        }
        return Array(cachedTopTokens.prefix(limit))
    }
}
