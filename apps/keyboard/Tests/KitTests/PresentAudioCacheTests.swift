import Foundation
import SeptemberKit

/// Answers the account requests, and each speech request with audio and one
/// time for each character of the text that it got.
private func speechRoutes(status: Int = 200) -> @Sendable (URLRequest, Data) -> StubURLProtocol.Reply {
    { request, body in
        guard request.url?.path.hasPrefix("/v1/text-to-speech/") == true else { return accountRoutes(request, body) }
        guard status == 200 else { return .init(status: status) }
        let sent = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
        let text = sent["text"] as? String ?? ""
        let characters = text.map(String.init)
        let starts = characters.indices.map { Double($0) / 100 }
        return .init(body: json([
            "audio_base64": Data("mp3:\(text)".utf8).base64EncodedString(),
            "alignment": [
                "characters": characters,
                "character_start_times_seconds": starts,
                "character_end_times_seconds": starts.map { $0 + 0.01 },
            ],
        ]))
    }
}

private func speechRequests() -> [(text: String, model: String)] {
    StubURLProtocol.requests.filter { $0.request.url?.path.hasPrefix("/v1/text-to-speech/") == true }.map {
        let sent = (try? JSONSerialization.jsonObject(with: $0.body) as? [String: Any]) ?? [:]
        return (sent["text"] as? String ?? "", sent["model_id"] as? String ?? "")
    }
}

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("present-audio-\(UUID().uuidString)", isDirectory: true)
}

private func beat(_ text: String) -> PresentBeat {
    PresentBeat(rawText: text, sourceRange: NSRange(location: 0, length: (text as NSString).length))
}

@MainActor
private struct Rig {
    let settings: VoiceSettingsStore
    let account: ElevenLabsAccount
    let cache: PresentAudioCache
    let system = FakeEngine()
    let player = FakePresentPlayer()
    let sleeper = FakeSleeper()
    let voiceover: PresentVoiceover
    let folder: URL

    init(provider: SpeechProvider = .elevenLabs, model: String = "eleven_flash_v2_5", status: Int = 200) async {
        StubURLProtocol.reset(speechRoutes(status: status))
        settings = VoiceSettingsStore(defaults: freshDefaults())
        settings.value.provider = provider
        settings.value.elevenLabsVoiceID = "v-me"
        settings.value.modelID = model
        account = ElevenLabsAccount(keychain: ElevenLabsKeychain(store: MemorySecretStore()), client: stubClient())
        await account.connect(key: "good")
        folder = temporaryFolder()
        cache = PresentAudioCache(directory: folder)
        voiceover = PresentVoiceover(
            settings: settings, account: account, cache: cache, system: system,
            player: player, sleeper: sleeper.sleep)
        StubURLProtocol.requests = []
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }
}

@MainActor
func presentAudioCacheTests() async {
    // The key

    test("the key is a SHA-256 of the text and each voice field that changes the sound") {
        var voice = VoiceSettings()
        voice.elevenLabsVoiceID = "v-me"
        let key = PresentAudioCache.key(speakable: "Hi", voice: voice)
        expectEqual(key.count, 64)
        expect(key.allSatisfy(\.isHexDigit))
        expectEqual(PresentAudioCache.key(speakable: "Hi", voice: voice), key)
        expect(PresentAudioCache.key(speakable: "Hi!", voice: voice) != key)
        var other = voice
        other.elevenLabsVoiceID = "v-dad"
        expect(PresentAudioCache.key(speakable: "Hi", voice: other) != key)
        other = voice
        other.modelID = "eleven_v3"
        expect(PresentAudioCache.key(speakable: "Hi", voice: other) != key)
        other = voice
        other.speed = 1.1
        expect(PresentAudioCache.key(speakable: "Hi", voice: other) != key)
        other = voice
        other.expression = .steady
        expect(PresentAudioCache.key(speakable: "Hi", voice: other) != key)
        other = voice
        other.volume = 0.2
        expectEqual(PresentAudioCache.key(speakable: "Hi", voice: other), key, "volume plays, it does not synthesize")
    }

    test("the cache keeps the audio and the word times on disk") {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = PresentAudioCache(directory: folder)
        let words = WordTimes([TimedWord(range: NSRange(location: 0, length: 2), start: 0.25)])
        let audio = ElevenLabsSpeechAudio(audio: Data("mp3".utf8), words: words)
        expect(cache.lookup("abc") == nil)
        try cache.store(audio, for: "abc")
        expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("abc.mp3").path))
        expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("abc.json").path))
        let reopened = PresentAudioCache(directory: folder).lookup("abc")
        expectEqual(reopened?.audio, Data("mp3".utf8))
        expectEqual(reopened?.words, words)
    }

    // The voiceover

    await asyncTest("a beat speaks once from ElevenLabs, then from the cache with no request") {
        let rig = await Rig()
        defer { rig.cleanUp() }
        let line = beat("Hello there.")
        expect(rig.voiceover.canCache(with: rig.settings.value))
        expect(!rig.voiceover.isBeatCached(line))
        try await rig.voiceover.speak(line) { _ in }
        try await rig.voiceover.speak(line) { _ in }
        expectEqual(speechRequests().count, 1)
        expectEqual(rig.player.played.count, 2)
        expect(rig.voiceover.isBeatCached(line))
        expectEqual(rig.system.spoken, [])
    }

    await asyncTest("a prefetch and a speech of the same beat send one request") {
        let rig = await Rig()
        defer { rig.cleanUp() }
        let line = beat("Same words.")
        async let first: Void = rig.voiceover.prefetch(line)
        async let second: Void = rig.voiceover.prefetch(line)
        try await rig.voiceover.speak(line) { _ in }
        _ = await (first, second)
        expectEqual(speechRequests().count, 1)
        expect(rig.voiceover.isBeatCached(line))
    }

    await asyncTest("a pause tag waits between the parts of a beat, and each word lands in the clean text") {
        let rig = await Rig()
        defer { rig.cleanUp() }
        let line = beat("Hello there. [pause 1s] Bye now.")
        var words: [NSRange] = []
        try await rig.voiceover.speak(line) { words.append($0) }
        expectEqual(rig.sleeper.waits, [1])
        expectEqual(speechRequests().map(\.text), ["Hello there.", "Bye now."])
        let clean = line.cleanText as NSString
        expectEqual(words.map { clean.substring(with: $0) }, ["Hello", "there.", "Bye", "now."])
    }

    await asyncTest("a tagged beat speaks with Eleven v3 and keeps its tags for the voice") {
        let rig = await Rig()
        defer { rig.cleanUp() }
        var words: [NSRange] = []
        let line = beat("[warmly] Welcome [chuckles] back.")
        try await rig.voiceover.speak(line) { words.append($0) }
        expectEqual(speechRequests().map(\.text), ["[warmly] Welcome [chuckles] back."])
        expectEqual(speechRequests().map(\.model), ["eleven_v3"])
        expectEqual(rig.player.played.first?.voice.modelID, "eleven_v3")
        expectEqual(words.map { (line.cleanText as NSString).substring(with: $0) }, ["Welcome", "back."])
    }

    await asyncTest("when ElevenLabs fails, the macOS voice speaks the clean beat and the error shows") {
        for status in [500, 429] {
            let rig = await Rig(status: status)
            defer { rig.cleanUp() }
            try await rig.voiceover.speak(beat("[sighs] Fine, [pause] fine.")) { _ in }
            expectEqual(rig.system.spoken, ["Fine,", "fine."], "for HTTP \(status)")
            expect(rig.voiceover.lastError != nil, "for HTTP \(status)")
            expectEqual(rig.player.played.count, 0)
        }
    }

    await asyncTest("with the macOS voice, a beat speaks without tags and sends no request") {
        let rig = await Rig(provider: .system)
        defer { rig.cleanUp() }
        expect(!rig.voiceover.canCache(with: rig.settings.value))
        try await rig.voiceover.speak(beat("[laughs] Hi there.")) { _ in }
        try await rig.voiceover.speakFallback("Plan\nship it") { _ in }
        expectEqual(rig.system.spoken, ["Hi there.", "Plan\nship it"])
        expectEqual(speechRequests().count, 0)
        expectEqual(rig.voiceover.lastError, nil)
    }

    await asyncTest("the cache counts the beats of a deck that are ready") {
        let rig = await Rig()
        defer { rig.cleanUp() }
        let slides = PresentDeckParser.parse("# A\n\nOne. [pause] Two.\n\nThree.\n\n---\n\nFour [laughs].").slides
        expect(rig.cache.beatCacheStatus(for: slides, settings: rig.settings.value) == (cached: 0, total: 3))
        await rig.voiceover.prefetch(slides[0].beats[0])
        await rig.voiceover.prefetch(slides[1].beats[0])
        expect(rig.cache.beatCacheStatus(for: slides, settings: rig.settings.value) == (cached: 2, total: 3))
        expect(rig.cache.isSegmentCached("Four [laughs].", voice: AudioTags.effectiveVoice(for: "Four [laughs].", settings: rig.settings.value)))
    }
}
