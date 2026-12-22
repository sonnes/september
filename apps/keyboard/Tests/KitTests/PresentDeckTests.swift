import Foundation
import SeptemberKit

private let sample = """
    # One

    First.

    Second.

    ---

    ## Two

    Third.

    ---

    ## Three

    - only a list
    """

@MainActor
private func deck(_ markdown: String = sample, voice: FakeVoice = FakeVoice(), sleeper: FakeSleeper = FakeSleeper()) -> PresentDeck {
    PresentDeck(content: PresentDeckParser.parse(markdown), voice: voice, sleeper: sleeper.sleep)
}

@MainActor
func presentDeckTests() async {
    test("a deck starts on the first beat, paused, on Step with no subtitles") {
        let deck = deck()
        expectEqual(deck.slideIndex, 0)
        expectEqual(deck.beatIndex, 0)
        expect(!deck.isPlaying)
        expectEqual(deck.pace, .step)
        expect(!deck.showsSubtitles)
        expectEqual(deck.currentBeat?.cleanText, "First.")
        expectEqual(deck.totalBeats, 3)
        expectEqual(deck.cachedBeats, 0)
    }

    await asyncTest("Auto plays each beat in order, dwells on a silent slide, and stops at the end") {
        let voice = FakeVoice()
        let sleeper = FakeSleeper()
        let deck = deck(voice: voice, sleeper: sleeper)
        deck.pace = .auto
        deck.togglePlay()
        expect(deck.isPlaying)
        await deck.waitForPlayback()
        expectEqual(voice.spoken, ["First.", "Second.", "Third."])
        expectEqual(sleeper.waits, [PresentDeck.defaultSilentSlideDuration])
        expectEqual(deck.slideIndex, 2)
        expect(!deck.isPlaying)
    }

    await asyncTest("a beat that plays fetches no other beat") {
        let voice = FakeVoice()
        voice.holds = true
        let deck = deck(voice: voice)
        deck.pace = .auto
        deck.togglePlay()
        await voice.waitUntilSpoken(1)
        for _ in 0..<5 { await Task.yield() }
        expectEqual(voice.prefetched, [], "only Prepare Audio fetches ahead")
        voice.finish()
        await voice.waitUntilSpoken(2)
        for _ in 0..<5 { await Task.yield() }
        expectEqual(voice.prefetched, [])
        deck.stop()
        expect(!deck.isPlaying)
    }

    await asyncTest("Step plays the beats of one slide, then stops, and Next moves on with no sound") {
        let voice = FakeVoice()
        let deck = deck(voice: voice)
        deck.togglePlay()
        expect(deck.isPlaying)
        await deck.waitForPlayback()
        expectEqual(voice.spoken, ["First.", "Second."])
        expectEqual(deck.slideIndex, 0)
        expect(!deck.isPlaying, "Play shows again at the end of the slide")
        deck.nextBeat()
        await deck.waitForPlayback()
        expectEqual(deck.slideIndex, 1)
        expect(!deck.isPlaying)
        deck.nextSlide()
        await deck.waitForPlayback()
        expectEqual(deck.slideIndex, 2)
        expectEqual(voice.spoken, ["First.", "Second."], "Next makes no narration")
        expectEqual(voice.prefetched, [])
        deck.togglePlay()
        await deck.waitForPlayback()
        expectEqual(voice.spoken, ["First.", "Second.", "Three\nonly a list"])
        expect(!deck.isPlaying)
    }

    await asyncTest("Step: Next while a beat speaks stops the speech and moves with no sound") {
        let voice = FakeVoice()
        voice.holds = true
        let deck = deck(voice: voice)
        deck.togglePlay()
        await voice.waitUntilSpoken(1)
        deck.nextBeat()
        for _ in 0..<5 { await Task.yield() }
        expectEqual(deck.beatIndex, 1)
        expect(!deck.isPlaying, "Next pauses in Step")
        expect(voice.stops >= 1, "the speech stops at once")
        expectEqual(voice.spoken, ["First."])
        deck.togglePlay()
        await voice.waitUntilSpoken(2)
        deck.nextSlide()
        for _ in 0..<5 { await Task.yield() }
        expectEqual(deck.slideIndex, 1)
        expect(!deck.isPlaying)
        expectEqual(voice.spoken, ["First.", "Second."])
        expectEqual(voice.prefetched, [])
    }

    await asyncTest("Next while paused moves without a sound, and Auto Next while playing continues there") {
        let voice = FakeVoice()
        voice.holds = true
        let deck = deck(voice: voice)
        deck.nextBeat()
        expectEqual(deck.beatIndex, 1)
        deck.nextBeat()
        expectEqual(deck.slideIndex, 1)
        deck.previousBeat()
        expectEqual(deck.slideIndex, 0)
        expectEqual(deck.beatIndex, 1)
        deck.lastSlide()
        expectEqual(deck.slideIndex, 2)
        deck.firstSlide()
        expectEqual(voice.spoken, [])

        deck.pace = .auto
        deck.togglePlay()
        await voice.waitUntilSpoken(1)
        deck.nextSlide()
        await voice.waitUntilSpoken(2)
        expectEqual(voice.spoken, ["First.", "Third."])
        expect(voice.stops >= 1)
        deck.replayBeat()
        await voice.waitUntilSpoken(3)
        expectEqual(voice.spoken.last, "Third.")
        deck.togglePlay()
        expect(!deck.isPlaying)
    }

    await asyncTest("Replay speaks the beat again") {
        let voice = FakeVoice()
        voice.holds = true
        let deck = deck(voice: voice)
        deck.replayBeat()
        await voice.waitUntilSpoken(1)
        expect(deck.isPlaying, "Replay is a request to speak")
        deck.replayBeat()
        await voice.waitUntilSpoken(2)
        expectEqual(voice.spoken, ["First.", "First."])
        deck.stop()
    }

    await asyncTest("Speak on a slide with no beat reads the slide") {
        let voice = FakeVoice()
        let deck = deck(voice: voice)
        deck.lastSlide()
        deck.togglePlay()
        await deck.waitForPlayback()
        expectEqual(voice.spoken, ["Three\nonly a list"])
    }

    await asyncTest("the deck publishes the spoken word and the error of the voice") {
        let voice = FakeVoice()
        voice.holds = true
        voice.words = [NSRange(location: 0, length: 5)]
        voice.failure = SpeechError(message: "No credits")
        let deck = deck(voice: voice)
        deck.togglePlay()
        await voice.waitUntilSpoken(1)
        expectEqual(deck.activeWordRange, NSRange(location: 0, length: 5))
        voice.finish()
        await voice.waitUntilSpoken(2)
        expectEqual(deck.error, SpeechError(message: "No credits"))
        deck.stop()
    }

    await asyncTest("Prepare fetches each beat that is not ready, and counts them") {
        let voice = FakeVoice()
        voice.cached = ["Second."]
        let deck = deck(voice: voice)
        expectEqual(deck.cachedBeats, 1)
        deck.prepareAll()
        expect(deck.isPreparing)
        await deck.waitForPreparation()
        expectEqual(voice.prefetched, ["First.", "Third."])
        expectEqual(deck.cachedBeats, 3)
        expect(!deck.isPreparing)
    }

    test("Subtitles and pace toggle") {
        let deck = deck()
        deck.toggleSubtitles()
        expect(deck.showsSubtitles)
        deck.togglePace()
        expectEqual(deck.pace, .auto)
        deck.togglePace()
        expectEqual(deck.pace, .step)
    }
}
