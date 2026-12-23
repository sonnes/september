import Foundation
import SeptemberKit

@MainActor
func personalLanguageModelTests() async {
    kneserNeyTests()
    decayAndContextTests()
    casingAndSeedTests()
    phrasePredictionTests()
    bm25RetrievalTests()
    await wordCompleterMergeTests()
    await engineIntegrationAndPrivacyTests()
    await sessionPersonalModelTests()
    prequentialKeystrokeSavingTests()
}

@MainActor
private func kneserNeyTests() {
    test("Modified Kneser-Ney continuation probability avoids the San Francisco unigram trap") {
        let model = PersonalLanguageModel(includeSeed: false)
        for _ in 0..<25 {
            model.observe("I flew to San Francisco", context: "in.littlework.app")
        }
        for sentence in [
            "check old plan",
            "review good plan",
            "share our plan",
            "start next idea",
        ] {
            model.observe(sentence, context: "in.littlework.app")
        }

        let next = model.nextWords(
            beforeCaret: "start new ", context: "in.littlework.app", mode: .type, limit: 6)
        expect(!next.isEmpty)
        let planRank = next.firstIndex { $0.word == "plan" } ?? Int.max
        let franciscoRank = next.firstIndex { $0.word == "francisco" } ?? Int.max
        expect(
            planRank < franciscoRank,
            "continuation diversity should rank plan ahead of francisco: \(next.map(\.word))")
        expect(next.allSatisfy { $0.score > 0 && $0.score <= 1.0 })
    }

    test("decayed observations below 1.0 stay strictly positive under clamped Kneser-Ney discounts") {
        let day = 86_400.0
        let now = Date(timeIntervalSince1970: 10_000_000)
        let model = PersonalLanguageModel(includeSeed: false, now: { now })
        model.reload(from: [
            SentenceHistory.StoredSentence(
                text: "deploy staging build",
                uses: 1,
                lastAt: now.timeIntervalSince1970 - 90 * day,
                contexts: [.init(context: "com.apple.Terminal", uses: 1, lastAt: now.timeIntervalSince1970 - 90 * day)])
        ])

        let next = model.nextWords(
            beforeCaret: "deploy ", context: "com.apple.Terminal", mode: .type, limit: 4)
        expectEqual(next.first?.word, "staging")
        expect((next.first?.score ?? 0) > 0 && (next.first?.score ?? 0) <= 1.0)
    }
}

@MainActor
private func decayAndContextTests() {
    test("30-day half-life recency decay favors recent habits over stale ones") {
        let day = 86_400.0
        let now = Date(timeIntervalSince1970: 10_000_000)
        let model = PersonalLanguageModel(includeSeed: false, now: { now })
        model.reload(from: [
            SentenceHistory.StoredSentence(
                text: "switch branch alpha",
                uses: 3,
                lastAt: now.timeIntervalSince1970 - 120 * day,
                contexts: [.init(context: "com.apple.Terminal", uses: 3, lastAt: now.timeIntervalSince1970 - 120 * day)]),
            SentenceHistory.StoredSentence(
                text: "switch branch beta",
                uses: 1,
                lastAt: now.timeIntervalSince1970 - 1 * day,
                contexts: [.init(context: "com.apple.Terminal", uses: 1, lastAt: now.timeIntervalSince1970 - 1 * day)]),
        ])

        let next = model.nextWords(
            beforeCaret: "switch branch ", context: "com.apple.Terminal", mode: .type, limit: 4)
        expectEqual(next.first?.word, "beta", "1 recent use beats 3 uses 4 half-lives ago: \(next.map(\.word))")
    }

    test("per-app and per-mode context blending separates Terminal, WhatsApp, and Talk predictions") {
        let model = PersonalLanguageModel(includeSeed: false)
        for _ in 0..<25 {
            model.observe("git status --short and run unit checks", context: "com.apple.Terminal")
            model.observe("run suite checks before pushing", context: "com.apple.Terminal")
        }
        for _ in 0..<30 {
            model.observe("run quick errands on the way home", context: "net.whatsapp.WhatsApp")
            model.observe("see you this evening for dinner", context: "net.whatsapp.WhatsApp")
        }
        for _ in 0..<15 {
            model.observe("Could I have a sip of water please", context: "talk")
            model.observe("Could I have your review on this diff", context: "in.littlework.app")
        }

        let terminalNext = model.nextWords(
            beforeCaret: "run ", context: "com.apple.Terminal", mode: .type, limit: 4)
        let whatsappNext = model.nextWords(
            beforeCaret: "run ", context: "net.whatsapp.WhatsApp", mode: .type, limit: 4)
        expectEqual(terminalNext.first?.word, "suite")
        expectEqual(whatsappNext.first?.word, "quick")

        let talkNext = model.nextWords(
            beforeCaret: "Could I have ", context: "talk", mode: .talk, limit: 4)
        let workNext = model.nextWords(
            beforeCaret: "Could I have ", context: "in.littlework.app", mode: .type, limit: 4)
        expectEqual(talkNext.first?.word, "a")
        expectEqual(workNext.first?.word, "your")
    }

    test("prefixCompletions ranks candidates by preceding context rather than flat unigram frequency") {
        let model = PersonalLanguageModel(includeSeed: false)
        for _ in 0..<8 {
            model.observe("eat spicy street food tonight", context: "net.whatsapp.WhatsApp")
        }
        for _ in 0..<4 {
            model.observe("git status before commit", context: "com.apple.Terminal")
        }

        let inGit = model.prefixCompletions(
            beforeCaret: "git st", partialWord: "st", context: "com.apple.Terminal", mode: .type, limit: 4)
        let inFood = model.prefixCompletions(
            beforeCaret: "eat spicy st", partialWord: "st", context: "net.whatsapp.WhatsApp", mode: .type, limit: 4)
        expectEqual(inGit.first?.word, "status")
        expectEqual(inGit.first?.isPersonal, true)
        expectEqual(inFood.first?.word, "street")
    }
}

@MainActor
private func casingAndSeedTests() {
    test("non-initial uppercase tokens keep user surface casing while sentence-initial capitals stay lowercase mid-sentence") {
        let model = PersonalLanguageModel(includeSeed: false)
        model.observe(
            "Please check LittleWork and SeptemberKit for ALS on iPhone.",
            context: "in.littlework.app")
        model.observe("Send it please.", context: "in.littlework.app")

        let lw = model.prefixCompletions(
            beforeCaret: "deploy li", partialWord: "li", context: "in.littlework.app", mode: .type, limit: 4)
        let sk = model.prefixCompletions(
            beforeCaret: "test sep", partialWord: "sep", context: "in.littlework.app", mode: .type, limit: 4)
        let als = model.prefixCompletions(
            beforeCaret: "for al", partialWord: "al", context: "in.littlework.app", mode: .type, limit: 4)
        let iphone = model.prefixCompletions(
            beforeCaret: "on ip", partialWord: "ip", context: "in.littlework.app", mode: .type, limit: 4)
        let please = model.prefixCompletions(
            beforeCaret: "help pl", partialWord: "pl", context: "in.littlework.app", mode: .type, limit: 4)

        expectEqual(lw.first?.word, "LittleWork")
        expectEqual(sk.first?.word, "SeptemberKit")
        expectEqual(als.first?.word, "ALS")
        expectEqual(iphone.first?.word, "iPhone")
        expectEqual(please.first?.word, "please")
    }

    test("built-in spoken-English seed prior and My Panel phrases stay in memory across clear") {
        let model = PersonalLanguageModel(includeSeed: true)
        let cold = model.nextWords(beforeCaret: "I would like ", context: "talk", mode: .talk, limit: 6)
        expect(!cold.isEmpty, "seed prior provides cold-start spoken English next words")

        let coldPrefix = model.prefixCompletions(
            beforeCaret: "thank yo", partialWord: "yo", context: "talk", mode: .talk, limit: 6)
        expect(coldPrefix.contains { $0.word == "you" && !$0.isPersonal })

        model.setSeedPhrases(["Could you adjust my headrest cushion"])
        model.observe("Temporary secret phrasing to wipe", context: "in.littlework.app")
        expect(
            model.prefixCompletions(
                beforeCaret: "Temporary sec", partialWord: "sec", context: "in.littlework.app", mode: .type, limit: 4
            ).contains { $0.word == "secret" })

        model.clear()

        let wiped = model.prefixCompletions(
            beforeCaret: "Temporary sec", partialWord: "sec", context: "in.littlework.app", mode: .type, limit: 10)
        expect(!wiped.contains { $0.word == "secret" && $0.isPersonal }, "personal vocabulary wiped on clear")

        let panelKept = model.nextWords(
            beforeCaret: "Could you adjust my ", context: "talk", mode: .talk, limit: 4)
        expectEqual(panelKept.first?.word, "headrest", "My Panel seed phrases survive clear")
    }
}

@MainActor
private func phrasePredictionTests() {
    test("mid-sentence suffix index and confidence-gated beam rollout align with PredictionStripe") {
        let model = PersonalLanguageModel(includeSeed: true)
        for _ in 0..<5 {
            model.observe("merge and clean up", context: "in.littlework.app")
            model.observe("deploy LittleWork to staging", context: "in.littlework.app")
            model.observe("to staging and verify logs", context: "in.littlework.app")
        }

        // Mid-sentence suffix match when word 1 ("When") was never seen at sentence start.
        let typedAfterMerge = "When ready, merge "
        let contextAfterMerge = PredictionContext(
            text: typedAfterMerge, caret: typedAfterMerge.utf16.count, mode: .type, said: [])
        let phrases = model.phrasePredictions(
            for: contextAfterMerge, appContext: "in.littlework.app", limit: 3)
        expect(!phrases.isEmpty)
        let stripe = PredictionStripe(prediction: phrases[0], typed: typedAfterMerge, source: .history)
        expect(stripe.matches)
        expectEqual(stripe.tiles, ["and", "clean", "up"])
        expectEqual(stripe.text(toTypeThrough: 2), "and clean up ")

        // Mid-word beam rollout from "When ready, mer" -> tiles ["merge", "and", "clean", "up"].
        let typedMidWord = "When ready, mer"
        let contextMidWord = PredictionContext(
            text: typedMidWord, caret: typedMidWord.utf16.count, mode: .type, said: [])
        let midWordPhrases = model.phrasePredictions(
            for: contextMidWord, appContext: "in.littlework.app", limit: 3)
        expect(!midWordPhrases.isEmpty)
        let midStripe = PredictionStripe(prediction: midWordPhrases[0], typed: typedMidWord, source: .history)
        expect(midStripe.matches)
        expectEqual(midStripe.tiles, ["merge", "and", "clean", "up"])
        expectEqual(midStripe.text(toTypeThrough: 3), "ge and clean up ")

        // Multi-gram stitched beam rollout across overlapping 5-grams.
        let typedDeploy = "Now deploy "
        let contextDeploy = PredictionContext(
            text: typedDeploy, caret: typedDeploy.utf16.count, mode: .type, said: [])
        let deployPhrases = model.phrasePredictions(
            for: contextDeploy, appContext: "in.littlework.app", limit: 3)
        let deployStripes = deployPhrases.map {
            PredictionStripe(prediction: $0, typed: typedDeploy, source: .history)
        }
        expect(
            deployStripes.contains { $0.matches && $0.tiles.prefix(3) == ["LittleWork", "to", "staging"] },
            "expected stitched beam with LittleWork casing: \(deployStripes.map(\.tiles))")
    }

    test("phrasePredictions never emits static seed phrases and deduplicates by first predicted word") {
        let coldModel = PersonalLanguageModel(includeSeed: true)
        let coldTyped = "I would like "
        let coldCtx = PredictionContext(text: coldTyped, caret: coldTyped.utf16.count, mode: .talk, said: [])
        expectEqual(
            coldModel.phrasePredictions(for: coldCtx, appContext: "talk", limit: 3), [],
            "seed prior must not appear as personal history stripes")

        for _ in 0..<4 {
            coldModel.observe("check status and commit", context: "in.littlework.app")
            coldModel.observe("check status and push", context: "in.littlework.app")
            coldModel.observe("check tests and build", context: "in.littlework.app")
        }
        let checkTyped = "Please check "
        let checkCtx = PredictionContext(
            text: checkTyped, caret: checkTyped.utf16.count, mode: .type, said: [])
        let predictions = coldModel.phrasePredictions(
            for: checkCtx, appContext: "in.littlework.app", limit: 3)
        let firstTiles = predictions.compactMap {
            PredictionStripe(prediction: $0, typed: checkTyped, source: .history).tiles.first?.lowercased()
        }
        expectEqual(firstTiles.count, Set(firstTiles).count, "first visible tiles must be distinct: \(firstTiles)")
    }
}

@MainActor
private func bm25RetrievalTests() {
    test("relevantSentences retrieves informative BM25 matches, boosts active app, and rejects cross-app stopwords") {
        let model = PersonalLanguageModel(includeSeed: false)
        model.observe("When are you reaching home for dinner", context: "net.whatsapp.WhatsApp")
        model.observe("The cab is waiting downstairs near the gate", context: "net.whatsapp.WhatsApp")
        model.observe("git status --short --branch", context: "com.apple.Terminal")
        model.observe("swift build --package-path apps/keyboard", context: "com.apple.Terminal")
        model.observe("check SeptemberKit migrations and tests", context: "in.littlework.app")
        model.observe("verify SeptemberKit snapshot tests", context: "com.apple.Terminal")

        // Stopwords "when" and "the" in Terminal must not pull WhatsApp chat sentences.
        let stopwordQuery = model.relevantSentences(
            for: "when the ", appContext: "com.apple.Terminal", mode: .type, limit: 6)
        expect(!stopwordQuery.contains { $0.contains("dinner") || $0.contains("cab") })
        expect(stopwordQuery.contains("git status --short --branch"))

        // Empty input falls back to recent active-app sentences only.
        let emptyTerminal = model.relevantSentences(
            for: "", appContext: "com.apple.Terminal", mode: .type, limit: 6)
        expect(!emptyTerminal.isEmpty)
        expect(!emptyTerminal.contains { $0.contains("dinner") || $0.contains("migrations") })

        let emptyUnknownApp = model.relevantSentences(
            for: "", appContext: "com.unknown.NewApp", mode: .type, limit: 6)
        expectEqual(emptyUnknownApp, [])

        // Informative token "SeptemberKit" retrieves matching sentences with active-app boost first.
        let informative = model.relevantSentences(
            for: "fix SeptemberKit ", appContext: "com.apple.Terminal", mode: .type, limit: 6)
        expectEqual(informative.first, "verify SeptemberKit snapshot tests")
        expect(informative.contains("check SeptemberKit migrations and tests"))
    }
}

@MainActor
private func wordCompleterMergeTests() async {
    test("PersonalWordCompleter merges next-word predictions with auto-capitalization and CandidateCasing") {
        let model = PersonalLanguageModel(includeSeed: false)
        for _ in 0..<4 {
            model.observe("deploy LittleWork now", context: "in.littlework.app")
            model.observe("run smoke checks", context: "in.littlework.app")
        }

        // Between words mid-sentence: normal word lowercase, non-initial uppercase kept.
        let afterDeploy = PredictionContext(
            text: "please deploy ", caret: 14, mode: .type, said: [])
        let mergedDeploy = PersonalWordCompleter.merge(
            base: [], model: model, context: afterDeploy, appContext: "in.littlework.app",
            autoCapital: true, casing: .none)
        expectEqual(mergedDeploy.first?.word, "LittleWork")
        expectEqual(mergedDeploy.first?.kind, .next)
        expectEqual(mergedDeploy.first?.deleteCount, 0)
        expectEqual(mergedDeploy.first?.textToType, "LittleWork ")

        let afterRun = PredictionContext(
            text: "please run ", caret: 11, mode: .type, said: [])
        let normalNext = PersonalWordCompleter.merge(
            base: [], model: model, context: afterRun, appContext: "in.littlework.app",
            autoCapital: true, casing: .none)
        expectEqual(normalNext.first?.word, "smoke")

        // Shift and Caps Lock casing on next words.
        let shiftedNext = PersonalWordCompleter.merge(
            base: [], model: model, context: afterRun, appContext: "in.littlework.app",
            autoCapital: true, casing: .capitalized)
        expectEqual(shiftedNext.first?.word, "Smoke")

        let capsNext = PersonalWordCompleter.merge(
            base: [], model: model, context: afterDeploy, appContext: "in.littlework.app",
            autoCapital: true, casing: .uppercased)
        expectEqual(capsNext.first?.word, "LITTLEWORK")

        // Sentence boundary after "Done. " capitalizes next word only when autoCapital is true.
        let afterSentence = PredictionContext(
            text: "Done. ", caret: 6, mode: .type, said: [])
        let autoCapOn = PersonalWordCompleter.merge(
            base: [], model: model, context: afterSentence, appContext: "in.littlework.app",
            autoCapital: true, casing: .none)
        let autoCapOff = PersonalWordCompleter.merge(
            base: [], model: model, context: afterSentence, appContext: "in.littlework.app",
            autoCapital: false, casing: .none)
        expect(autoCapOn.first?.word.first?.isUppercase == true)
        expect(autoCapOff.first?.word == "deploy" || autoCapOff.first?.word == "run")

        // After punctuation without space ("Hello,"), spaceBefore is true.
        let afterComma = PredictionContext(
            text: "deploy,", caret: 7, mode: .type, said: [])
        let commaWords = PersonalWordCompleter.merge(
            base: [], model: model, context: afterComma, appContext: "in.littlework.app",
            autoCapital: true, casing: .none)
        expectEqual(commaWords.first?.spaceBefore, true)
        expectEqual(commaWords.first?.textToType, " LittleWork ")
    }

    await asyncTest("PersonalWordCompleter preserves spell-checker corrections, emoji, and ranged digits while promoting personal prefixes") {
        let model = PersonalLanguageModel(includeSeed: true)
        for _ in 0..<5 {
            model.observe("check SeptemberKit tests", context: "in.littlework.app")
            model.observe("deploy LittleWork build", context: "in.littlework.app")
        }
        let completer = PersonalWordCompleter(base: CandidateCompleter(), model: model)

        // Personal term promoted ahead of generic dictionary completions.
        let sepCtx = PredictionContext(text: "check sep", caret: 9, mode: .type, said: [])
        let sepWords = await completer.completions(
            for: sepCtx, autoCapital: true, casing: .none, appContext: "in.littlework.app")
        expectEqual(sepWords.first?.word, "SeptemberKit")

        // Shift and Caps Lock formatting on personal prefix completions.
        let shiftLw = await completer.completions(
            for: PredictionContext(text: "deploy li", caret: 9, mode: .type, said: []),
            autoCapital: true, casing: .capitalized, appContext: "in.littlework.app")
        expectEqual(shiftLw.first?.word, "LittleWork")

        let capsLw = await completer.completions(
            for: PredictionContext(text: "deploy li", caret: 9, mode: .type, said: []),
            autoCapital: true, casing: .uppercased, appContext: "in.littlework.app")
        expectEqual(capsLw.first?.word, "LITTLEWORK")

        // Typo correction preserved.
        let typo = await completer.completions(
            for: PredictionContext(text: "I recieve", caret: 9, mode: .type, said: []),
            autoCapital: true, casing: .none, appContext: "in.littlework.app")
        expect(typo.contains { $0.word == "receive" && $0.kind == .correction })

        // Emoji preserved.
        let pizza = await completer.completions(
            for: PredictionContext(text: "I love pizza", caret: 12, mode: .type, said: []),
            autoCapital: true, casing: .none, appContext: "net.whatsapp.WhatsApp")
        expect(pizza.contains { $0.kind == .emoji })

        // Ranged digit completion preserved without doubling digit.
        let wait5 = await completer.completions(
            for: PredictionContext(text: "Wait 5", caret: 6, mode: .type, said: []),
            autoCapital: true, casing: .none, appContext: "net.whatsapp.WhatsApp")
        expect(!wait5.isEmpty)
        if let pm = wait5.first(where: { $0.word == "5pm" }) ?? wait5.first {
            expectEqual(pm.replacedText, "5")
            expect(pm.kind != .next)
        }
    }
}

@MainActor
private func engineIntegrationAndPrivacyTests() async {
    await asyncTest("PredictionEngine cascades mid-sentence suffix and beam phrases into historyRows and learns online on submit") {
        let database = memoryDatabase()
        let defaults = freshDefaults()
        let history = SentenceHistory(database: database, defaults: defaults)
        let model = PersonalLanguageModel(includeSeed: true)
        let predictor = FakePredictor(availability: .off, answer: { _ in [] })
        let engine = PredictionEngine(
            predictor: predictor, completer: FakeCompleter(), delay: .zero,
            defaults: defaults, history: history, personalModel: model)

        // Submit online in LittleWork context.
        let seedText = "merge and clean up"
        engine.update(
            input: .mirrored(text: seedText, caret: seedText.utf16.count, selectionLength: 0),
            mode: .type, said: [], appContext: "in.littlework.app")
        engine.submit()
        engine.focusMoved()

        //Verify context was saved in sentence_context.
        expectEqual(
            history.allSentences().first?.contexts.first?.context,
            "in.littlework.app")

        // Type a new opening sentence followed by "merge ": mid-sentence suffix cascade fills historyRows!
        engine.update(
            input: .mirrored(text: "", caret: 0, selectionLength: 0),
            mode: .type, said: [], appContext: "in.littlework.app")
        let typed = "When ready, merge "
        engine.update(
            input: .mirrored(text: typed, caret: typed.utf16.count, selectionLength: 0),
            mode: .type, said: [], appContext: "in.littlework.app")
        await engine.settle()

        expect(!engine.historyRows.isEmpty, "expected mid-sentence phrase stripe in historyRows")
        let firstStripe = engine.historyRows.first ?? nil
        expectEqual(firstStripe?.tiles, ["and", "clean", "up"])
        expectEqual(firstStripe?.text(toTypeThrough: 2), "and clean up ")
        expectEqual(engine.words.first?.word, "and", "word row gets next word after merge ")
    }

    await asyncTest("PredictionEngine populates Type-mode SuggestionPrompt with BM25-retrieved app history and enforces all privacy gates") {
        let database = memoryDatabase()
        let defaults = freshDefaults()
        let history = SentenceHistory(database: database, defaults: defaults)
        history.record("verify SeptemberKit migrations and tests", context: "in.littlework.app")
        history.record("When are you coming home tonight", context: "net.whatsapp.WhatsApp")

        let model = PersonalLanguageModel(includeSeed: false)
        let predictor = FakePredictor { _ in ["verify SeptemberKit migrations now."] }
        let engine = PredictionEngine(
            predictor: predictor, completer: FakeCompleter(), delay: .zero,
            defaults: defaults, history: history, personalModel: model)

        // Type mode with empty `said` retrieves relevant LittleWork sentence for SuggestionPrompt.
        engine.update(
            input: .mirrored(text: "", caret: 0, selectionLength: 0),
            mode: .type, said: [], appContext: "in.littlework.app")
        let typed = "check SeptemberKit "
        engine.update(
            input: .mirrored(text: typed, caret: typed.utf16.count, selectionLength: 0),
            mode: .type, said: [], appContext: "in.littlework.app")
        await engine.settle()

        let requests = await predictor.requests
        expectEqual(requests.last?.said, ["verify SeptemberKit migrations and tests"])

        // Privacy gates: private text, password field, and Write documents record and expose nothing.
        engine.focusMoved()
        engine.update(
            input: .mirrored(text: "TopSecretToken phrase", caret: 21, selectionLength: 0),
            mode: .type, said: [], isPrivate: true, appContext: "in.littlework.app")
        expect(engine.context == nil)
        expect(engine.words.isEmpty)
        expect(engine.historyRows.isEmpty)
        engine.submit()

        engine.focusMoved()
        engine.update(input: .secure, mode: .type, said: [], appContext: "in.littlework.app")
        expect(engine.words.isEmpty)
        engine.submit()

        engine.focusMoved()
        engine.update(
            input: .mirrored(text: "Drafting WriteEssayParagraph here", caret: 33, selectionLength: 0),
            mode: .type, said: [], appContext: "")
        engine.submit(keepsSentences: false)

        expect(
            model.prefixCompletions(
                beforeCaret: "TopSec", partialWord: "TopSec", context: "in.littlework.app", mode: .type, limit: 5
            ).isEmpty)
        expect(
            model.prefixCompletions(
                beforeCaret: "WriteEssay", partialWord: "WriteEssay", context: "", mode: .type, limit: 5
            ).isEmpty)

        // Clearing history wipes PersonalLanguageModel and historyRows immediately.
        history.clear()
        expect(engine.historyRows.isEmpty)
        expectEqual(
            model.relevantSentences(for: "SeptemberKit", appContext: "in.littlework.app", mode: .type),
            [])

        // Turning off history disables learning and prompt retrieval.
        history.isEnabled = false
        engine.focusMoved()
        engine.update(
            input: .mirrored(text: "DisabledHistoryWord check", caret: 25, selectionLength: 0),
            mode: .type, said: [], appContext: "in.littlework.app")
        engine.submit()
        expect(
            model.prefixCompletions(
                beforeCaret: "DisabledHis", partialWord: "DisabledHis",
                context: "in.littlework.app", mode: .type, limit: 5
            ).isEmpty)
    }
}

@MainActor
private func sessionPersonalModelTests() async {
    await asyncTest("KeyboardSession wires app bundle context, My Panel non-private seed buttons, and Write exclusion") {
        let defaults = freshDefaults()
        let database = memoryDatabase()
        let privateTexts = MemoryPrivateTexts()
        let history = SentenceHistory(database: database, defaults: defaults)
        history.record("git rebase origin main", context: "com.apple.Terminal")

        let userPanel = try UserPanelStore(
            database: database, defaults: defaults, privateTexts: privateTexts)
        userPanel.makeNewTextPrivate = false
        try userPanel.add(NewButton(name: "Pillow", action: .text("Please adjust my headrest pillow")))
        userPanel.makeNewTextPrivate = true
        try userPanel.add(NewButton(name: "PIN", action: .text("MyVaultPassphrase nine")))

        let model = PersonalLanguageModel(includeSeed: false)
        let predictor = FakePredictor()
        let engine = PredictionEngine(
            predictor: predictor, completer: FakeCompleter(), delay: .zero,
            defaults: defaults, history: history, personalModel: model)
        let assembly = try KeyboardAssembly(
            sink: RecordingSink(),
            database: database,
            pasteboard: MemoryPasteboard(),
            reader: StubSessionReader(),
            speaker: Speaker(
                settings: VoiceSettingsStore(defaults: defaults),
                system: FakeEngine(), elevenLabs: FakeEngine()),
            write: StubSessionWrite(),
            predictions: engine,
            defaults: defaults,
            privateTexts: privateTexts,
            scheduler: FakeClock())
        let session = assembly.session

        // Non-private My Panel text button seeded; private text button excluded.
        expect(
            model.prefixCompletions(
                beforeCaret: "Please adjust my headr", partialWord: "headr", context: "talk", mode: .talk, limit: 4
            ).contains { $0.word == "headrest" })
        expect(
            model.prefixCompletions(
                beforeCaret: "MyVault", partialWord: "MyVault", context: "talk", mode: .talk, limit: 4
            ).isEmpty)

        // App activation passes bundleIdentifier into PredictionEngine.
        let terminal = FrontApp(pid: 99, name: "Terminal", bundleID: "com.apple.Terminal")
        session.appActivated(terminal)
        session.focusChanged(
            to: FocusedField(
                appName: "Terminal", bundleIdentifier: "com.apple.Terminal",
                role: "AXTextArea", isEditable: true, isSecure: false,
                text: "", selection: NSRange(location: 0, length: 0)))
        await session.settle()
        session.focusChanged(
            to: FocusedField(
                appName: "Terminal", bundleIdentifier: "com.apple.Terminal",
                role: "AXTextArea", isEditable: true, isSecure: false,
                text: "git ", selection: NSRange(location: 4, length: 0)))
        await session.settle()

        expectEqual(session.predictions.words.first?.word, "rebase")
        let reqs = await predictor.requests
        expectEqual(reqs.last?.said, ["git rebase origin main"])

        // Adding a new non-private My Panel button live updates seed phrases without disturbing personal history.
        session.userPanel?.makeNewTextPrivate = false
        try session.userPanel?.add(NewButton(name: "Blanket", action: .text("Could you adjust my warm blanket")))
        await session.settle()
        expect(
            model.prefixCompletions(
                beforeCaret: "warm blan", partialWord: "blan", context: "talk", mode: .talk, limit: 4
            ).contains { $0.word == "blanket" })
        expectEqual(
            model.nextWords(beforeCaret: "git ", context: "com.apple.Terminal", mode: .type, limit: 4).first?.word,
            "rebase")

        // Write in front passes empty appContext and never records into SentenceHistory or PersonalLanguageModel.
        session.writeKeyChanged(true, panel: .paper, front: nil)
        session.writeCaretMoved(EditorCaret(text: "NovelWriteOnlyTerm chapter one", caret: 30, length: 0))
        await session.settle()
        let returnKey = KeyboardLayout.rows.flatMap(\.keys).first { $0.id == "return" }!
        session.controller.press(returnKey)
        await session.settle()
        expect(
            model.prefixCompletions(
                beforeCaret: "NovelWrite", partialWord: "NovelWrite", context: "", mode: .type, limit: 4
            ).isEmpty)
    }
}

@MainActor
private final class StubSessionReader: FrontAppReading {
    func menuShortcuts(pid: pid_t) -> [AppShortcut] { [] }
    func screenContext(app: FrontApp) async -> ScreenContext? { nil }
}

@MainActor
private final class StubSessionWrite: WriteReading {
    var caret = EditorCaret(text: "", caret: 0, length: 0)
}

@MainActor
private func prequentialKeystrokeSavingTests() {
    struct ReplayEvent {
        let text: String
        let context: String
        let mode: PredictionMode
    }

    // Realistic chronological 80-utterance multi-app & spoken user session corpus
    // with recurring workflows, mid-sentence clauses after fresh openings,
    // personal identifiers, and everyday conversation.
    let corpus: [ReplayEvent] = [
        // Day 1: LittleWork + Terminal + Talk + WhatsApp
        .init(text: "Could I have a sip of water please", context: "talk", mode: .talk),
        .init(text: "Please adjust the pillow behind my back", context: "talk", mode: .talk),
        .init(text: "git status --short --branch", context: "com.apple.Terminal", mode: .type),
        .init(text: "swift build --package-path apps/keyboard", context: "com.apple.Terminal", mode: .type),
        .init(text: "make -C apps/keyboard test", context: "com.apple.Terminal", mode: .type),
        .init(text: "check SeptemberKit tests and build the app bundle", context: "in.littlework.app", mode: .type),
        .init(text: "show me a prototype first before changing code", context: "in.littlework.app", mode: .type),
        .init(text: "merge and clean up the worktree", context: "in.littlework.app", mode: .type),
        .init(text: "can you send me the location when you reach", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "sounds good, see you this evening", context: "net.whatsapp.WhatsApp", mode: .type),

        // Turn 11..25: variations & mid-sentence reuse
        .init(text: "One second, I am still typing my reply", context: "talk", mode: .talk),
        .init(text: "My throat is dry, could I have a sip of water please", context: "talk", mode: .talk),
        .init(text: "Thank you so much for your help today", context: "talk", mode: .talk),
        .init(text: "git pull --rebase origin main", context: "com.apple.Terminal", mode: .type),
        .init(text: "run make -C apps/keyboard test", context: "com.apple.Terminal", mode: .type),
        .init(text: "now run swift build --package-path apps/keyboard", context: "com.apple.Terminal", mode: .type),
        .init(text: "When ready, merge and clean up the worktree", context: "in.littlework.app", mode: .type),
        .init(text: "Please check SeptemberKit tests and build the app bundle", context: "in.littlework.app", mode: .type),
        .init(text: "For this module, show me a prototype first before changing code", context: "in.littlework.app", mode: .type),
        .init(text: "deploy LittleWork to staging and verify the logs", context: "in.littlework.app", mode: .type),
        .init(text: "Hey, can you send me the location when you reach", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "I will check and let you know in ten minutes", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "That works, sounds good, see you this evening", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "Could you please move the screen a little closer", context: "talk", mode: .talk),
        .init(text: "Before bed, please adjust the pillow behind my back", context: "talk", mode: .talk),

        // Turn 26..45: deeper workflow turns
        .init(text: "git status --short --branch", context: "com.apple.Terminal", mode: .type),
        .init(text: "git merge --ff-only history-prediction-model", context: "com.apple.Terminal", mode: .type),
        .init(text: "first run make -C apps/keyboard test", context: "com.apple.Terminal", mode: .type),
        .init(text: "also run swift build --package-path apps/keyboard", context: "com.apple.Terminal", mode: .type),
        .init(text: "Once checks pass, merge and clean up the worktree", context: "in.littlework.app", mode: .type),
        .init(text: "Next, deploy LittleWork to staging and verify the logs", context: "in.littlework.app", mode: .type),
        .init(text: "Also check auto capitalization and caret logic in SeptemberKit", context: "in.littlework.app", mode: .type),
        .init(text: "Keep git history linear and make no merge commits", context: "in.littlework.app", mode: .type),
        .init(text: "Remember to show me a prototype first before changing code", context: "in.littlework.app", mode: .type),
        .init(text: "Sure, I will check and let you know in ten minutes", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "Are we still meeting for dinner this evening", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "Please send me the location when you reach", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "Hold on, one second, I am still typing my reply", context: "talk", mode: .talk),
        .init(text: "Whenever you are free, could I have a sip of water please", context: "talk", mode: .talk),
        .init(text: "Can you please move the screen a little closer", context: "talk", mode: .talk),
        .init(text: "I would like to sit up for a few minutes", context: "talk", mode: .talk),
        .init(text: "git pull --rebase origin main", context: "com.apple.Terminal", mode: .type),
        .init(text: "then git merge --ff-only history-prediction-model", context: "com.apple.Terminal", mode: .type),
        .init(text: "verify with make -C apps/keyboard test", context: "com.apple.Terminal", mode: .type),
        .init(text: "After review, deploy LittleWork to staging and verify the logs", context: "in.littlework.app", mode: .type),

        // Turn 46..65: continuing mixed domain + social conversation
        .init(text: "Always keep git history linear and make no merge commits", context: "in.littlework.app", mode: .type),
        .init(text: "Can you check auto capitalization and caret logic in SeptemberKit", context: "in.littlework.app", mode: .type),
        .init(text: "If all tests pass, merge and clean up the worktree", context: "in.littlework.app", mode: .type),
        .init(text: "Update the concept docs for keyboard storage and keyboard session", context: "in.littlework.app", mode: .type),
        .init(text: "Let me check and let you know in ten minutes", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "Great, sounds good, see you this evening", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "Did you have your lunch yet today", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "I am feeling a little tired and would like to rest", context: "talk", mode: .talk),
        .init(text: "Right now I would like to sit up for a few minutes", context: "talk", mode: .talk),
        .init(text: "Again, thank you so much for your help today", context: "talk", mode: .talk),
        .init(text: "Please turn down the volume a little", context: "talk", mode: .talk),
        .init(text: "check git status --short --branch", context: "com.apple.Terminal", mode: .type),
        .init(text: "and swift build --package-path apps/keyboard", context: "com.apple.Terminal", mode: .type),
        .init(text: "Also update the concept docs for keyboard storage and keyboard session", context: "in.littlework.app", mode: .type),
        .init(text: "First check SeptemberKit tests and build the app bundle", context: "in.littlework.app", mode: .type),
        .init(text: "As usual, show me a prototype first before changing code", context: "in.littlework.app", mode: .type),
        .init(text: "When you reach, send me the location when you reach", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "Could you turn down the volume a little", context: "talk", mode: .talk),
        .init(text: "Now please adjust the pillow behind my back", context: "talk", mode: .talk),
        .init(text: "Finally, merge and clean up the worktree", context: "in.littlework.app", mode: .type),

        // Turn 66..85: closing workflow turns interleaved with novel one-off utterances
        .init(text: "We noticed a regression in the accessibility focus watcher on external displays", context: "in.littlework.app", mode: .type),
        .init(text: "The electrician arrives tomorrow afternoon around three thirty", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "Ready to deploy LittleWork to staging and verify the logs", context: "in.littlework.app", mode: .type),
        .init(text: "Could we open the balcony window for ten minutes of fresh breeze", context: "talk", mode: .talk),
        .init(text: "Remember: keep git history linear and make no merge commits", context: "in.littlework.app", mode: .type),
        .init(text: "git log --oneline -n 5", context: "com.apple.Terminal", mode: .type),
        .init(text: "Please update the concept docs for keyboard storage and keyboard session", context: "in.littlework.app", mode: .type),
        .init(text: "make -C apps/keyboard test", context: "com.apple.Terminal", mode: .type),
        .init(text: "swift build --package-path apps/keyboard", context: "com.apple.Terminal", mode: .type),
        .init(text: "The pharmacy delivered the eye drops and vitamin tablets", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "Could I have a sip of water please", context: "talk", mode: .talk),
        .init(text: "No rush, one second, I am still typing my reply", context: "talk", mode: .talk),
        .init(text: "Before you go, could I have a sip of water please", context: "talk", mode: .talk),
        .init(text: "Did the courier drop off the parcel at reception", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "Okay, I will check and let you know in ten minutes", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "sounds good, see you this evening", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "Perfect, sounds good, see you this evening", context: "net.whatsapp.WhatsApp", mode: .type),
        .init(text: "The battery on the wireless trackpad is down to twelve percent", context: "talk", mode: .talk),
        .init(text: "merge and clean up the worktree", context: "in.littlework.app", mode: .type),
        .init(text: "All green, merge and clean up the worktree", context: "in.littlework.app", mode: .type),
    ]

    func boundaryAllowsTileInsertion(in target: String, endUTF16Offset: Int) -> (valid: Bool, consumesSpace: Bool) {
        let count = target.utf16.count
        if endUTF16Offset >= count { return (true, false) }
        let idx = String.Index(utf16Offset: endUTF16Offset, in: target)
        let nextChar = target[idx]
        if nextChar == " " { return (true, true) }
        if ",.!?;:)]}".contains(nextChar) { return (true, false) }
        return (false, false)
    }

    func replay(usePersonalModel: Bool, includePhrases: Bool) -> Double {
        let database = memoryDatabase()
        let defaults = freshDefaults()
        let history = SentenceHistory(database: database, defaults: defaults)
        let model = PersonalLanguageModel(includeSeed: true)

        var totalChars = 0
        var totalKeystrokes = 0

        for event in corpus {
            let target = event.text
            let targetChars = Array(target)
            totalChars += targetChars.count

            var pos = 0
            while pos < targetChars.count {
                let written = String(targetChars[0..<pos])
                let context = PredictionContext(
                    text: written, caret: written.utf16.count, mode: event.mode, said: [])
                var bestNextPos = pos

                // 1. Check up to 3 historyRows phrase stripes (up to 6 progressive word tiles each).
                var candidates = history.matches(for: written, limit: 6)
                if usePersonalModel, includePhrases {
                    candidates += model.phrasePredictions(
                        for: context, appContext: event.context, limit: 6)
                }
                var seenStripes = Set<String>()
                var stripes: [PredictionStripe] = []
                for cand in candidates where stripes.count < 3 {
                    let stripe = PredictionStripe(prediction: cand, typed: written, source: .history)
                    guard stripe.matches, !stripe.tiles.isEmpty else { continue }
                    let key = stripe.tiles.joined(separator: " ").lowercased()
                    if seenStripes.insert(key).inserted {
                        stripes.append(stripe)
                    }
                }

                for stripe in stripes {
                    for tileIdx in stripe.tiles.indices {
                        guard let toType = stripe.text(toTypeThrough: tileIdx) else { continue }
                        let core = toType.hasSuffix(" ") ? String(toType.dropLast()) : toType
                        guard !core.isEmpty else { continue }
                        let candidatePrefix = written + core
                        if target.lowercased().hasPrefix(candidatePrefix.lowercased()),
                            candidatePrefix.count <= target.count
                        {
                            let candidateCharCount = candidatePrefix.count
                            let boundary = boundaryAllowsTileInsertion(
                                in: target, endUTF16Offset: String(targetChars[0..<candidateCharCount]).utf16.count)
                            if boundary.valid {
                                let nextPos = candidateCharCount + (boundary.consumesSpace ? 1 : 0)
                                if nextPos - pos > 1, nextPos > bestNextPos {
                                    bestNextPos = nextPos
                                }
                            }
                        }
                    }
                }

                // 2. Check top 6 WordCompletionRow buttons when PersonalLanguageModel is active.
                if usePersonalModel {
                    let wordButtons = PersonalWordCompleter.merge(
                        base: [], model: model, context: context, appContext: event.context,
                        autoCapital: true, casing: .none
                    ).prefix(6)

                    for button in wordButtons {
                        let replacedLen = button.replacedText.count
                        guard replacedLen <= pos else { continue }
                        let prefixBeforeWord = String(targetChars[0..<(pos - replacedLen)])
                        let coreWord = (button.spaceBefore ? " " : "") + button.word
                        let candidatePrefix = prefixBeforeWord + coreWord
                        if target.lowercased().hasPrefix(candidatePrefix.lowercased()),
                            candidatePrefix.count <= target.count
                        {
                            let candidateCharCount = candidatePrefix.count
                            let boundary = boundaryAllowsTileInsertion(
                                in: target, endUTF16Offset: String(targetChars[0..<candidateCharCount]).utf16.count)
                            if boundary.valid {
                                let nextPos = candidateCharCount + (boundary.consumesSpace ? 1 : 0)
                                if nextPos - pos > 1, nextPos > bestNextPos {
                                    bestNextPos = nextPos
                                }
                            }
                        }
                    }
                }

                if bestNextPos > pos {
                    totalKeystrokes += 1
                    pos = bestNextPos
                } else {
                    totalKeystrokes += 1
                    pos += 1
                }
            }

            // Prequential online update after utterance `t` finishes.
            let storageCtx = event.mode == .talk ? "talk" : event.context
            history.record(target, context: storageCtx)
            if usePersonalModel {
                model.observe(target, context: storageCtx)
            }
        }

        return 1.0 - (Double(totalKeystrokes) / Double(max(1, totalChars)))
    }

    test("chronological prequential KSR exceeds 0.35 and beats whole-sentence prefix matching by at least 20 points") {
        let prefixOnlyKSR = replay(usePersonalModel: false, includePhrases: false)
        let wordsOnlyKSR = replay(usePersonalModel: true, includePhrases: false)
        let fullPersonalKSR = replay(usePersonalModel: true, includePhrases: true)

        let pct = { (v: Double) in String(format: "%.1f%%", v * 100) }
        print(
            "  [KSR Replay] prefix-only: \(pct(prefixOnlyKSR)), KN words: \(pct(wordsOnlyKSR)), KN words + phrases: \(pct(fullPersonalKSR)) (+\(pct(fullPersonalKSR - prefixOnlyKSR)))"
        )

        expect(
            fullPersonalKSR >= 0.35,
            "expected full KSR >= 0.35, got \(fullPersonalKSR)")
        expect(
            fullPersonalKSR - prefixOnlyKSR >= 0.20,
            "expected >= 0.20 gain over prefix-only (\(prefixOnlyKSR)), got \(fullPersonalKSR - prefixOnlyKSR)")
        expect(
            fullPersonalKSR > wordsOnlyKSR,
            "cascading mid-sentence phrases should improve over words alone (\(wordsOnlyKSR) -> \(fullPersonalKSR))")
    }
}
