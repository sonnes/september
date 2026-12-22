import Foundation

/// Plays the audio of one ElevenLabs speech.
@MainActor
public protocol PresentAudioPlaying: AnyObject {
    /// Plays `speech` on the sound output of `voice`, and returns when it
    /// ends. `onWord` gets each word range of the text that ElevenLabs read.
    func play(_ speech: ElevenLabsSpeechAudio, voice: VoiceSettings, onWord: @escaping @MainActor (NSRange) -> Void) async throws
    func stop()
}

/// The voice of a deck: it speaks one beat at a time.
@MainActor
public protocol PresentVoicePlaying: AnyObject {
    /// True when the voice of `settings` keeps its audio on disk.
    func canCache(with settings: VoiceSettings) -> Bool
    func isBeatCached(_ beat: PresentBeat) -> Bool
    /// Fetches the audio of `beat` and keeps it, with no sound.
    func prefetch(_ beat: PresentBeat) async
    /// Speaks `beat` and returns when it ends. `onWord` gets the UTF-16 range
    /// of each word in `beat.cleanText`. A cancelled task or `stop()` ends it.
    func speak(_ beat: PresentBeat, onWord: @escaping @MainActor (NSRange) -> Void) async throws
    /// Speaks a text that is not a beat, such as the text of a slide.
    func speakFallback(_ text: String, onWord: @escaping @MainActor (NSRange) -> Void) async throws
    func stop()
    /// Why ElevenLabs failed during the last speech, or `nil`.
    var lastError: SpeechError? { get }
}

/// Speaks the beats of a deck with the voice of the settings.
///
/// ElevenLabs audio comes from `PresentAudioCache`, so each beat costs
/// credits once. A beat with a direction speaks with Eleven v3. A pause tag
/// waits on a timer. When ElevenLabs fails, the macOS voice speaks the clean
/// words, so a presentation never stalls and never reads a tag aloud.
@MainActor
public final class PresentVoiceover: PresentVoicePlaying {
    public typealias Sleeper = @Sendable (Double) async throws -> Void

    public static let defaultSleeper: Sleeper = { seconds in
        try await Task.sleep(for: .seconds(seconds))
    }

    public private(set) var lastError: SpeechError?

    private let settings: VoiceSettingsStore
    private let account: ElevenLabsAccount
    private let cache: PresentAudioCache
    private let system: any SpeechEngine
    private let player: any PresentAudioPlaying
    private let sleeper: Sleeper

    public init(
        settings: VoiceSettingsStore,
        account: ElevenLabsAccount,
        cache: PresentAudioCache = PresentAudioCache(),
        system: any SpeechEngine = SystemSpeech(),
        player: any PresentAudioPlaying = ElevenLabsPlayer(),
        sleeper: @escaping Sleeper = PresentVoiceover.defaultSleeper
    ) {
        self.settings = settings
        self.account = account
        self.cache = cache
        self.system = system
        self.player = player
        self.sleeper = sleeper
    }

    public func canCache(with settings: VoiceSettings) -> Bool {
        settings.provider == .elevenLabs && account.key != nil && settings.elevenLabsVoiceID != nil
    }

    public func isBeatCached(_ beat: PresentBeat) -> Bool {
        canCache(with: settings.value) && cache.isBeatCached(beat, settings: settings.value)
    }

    public func prefetch(_ beat: PresentBeat) async {
        let voice = settings.value
        guard canCache(with: voice), let key = account.key else { return }
        for case .speech(let raw, _) in beat.segments {
            _ = try? await fetch(raw, voice: voice, key: key)
        }
    }

    public func speak(_ beat: PresentBeat, onWord: @escaping @MainActor (NSRange) -> Void) async throws {
        lastError = nil
        let clean = beat.cleanText as NSString
        var cursor = 0
        for segment in beat.segments {
            try Task.checkCancellation()
            switch segment {
            case .pause(let seconds):
                try await sleeper(seconds)
            case .speech(let raw, let words):
                let found = clean.range(of: words, range: NSRange(location: cursor, length: clean.length - cursor))
                let offset = found.location == NSNotFound ? cursor : found.location
                cursor = found.location == NSNotFound ? cursor : found.upperBound
                try await speakSegment(raw: raw, clean: words) { word in
                    onWord(NSRange(location: offset + word.location, length: word.length))
                }
            }
        }
    }

    public func speakFallback(_ text: String, onWord: @escaping @MainActor (NSRange) -> Void) async throws {
        try await speak(PresentBeat(rawText: text, sourceRange: NSRange(location: 0, length: 0)), onWord: onWord)
    }

    public func stop() {
        player.stop()
        system.stop()
    }

    // MARK: - Parts

    /// Speaks one part of a beat. `onWord` gets ranges in `clean`.
    private func speakSegment(raw: String, clean: String, onWord: @escaping @MainActor (NSRange) -> Void) async throws {
        let voice = settings.value
        if canCache(with: voice), let key = account.key {
            do {
                let (speech, effective, speakable) = try await fetch(raw, voice: voice, key: key)
                try Task.checkCancellation()
                try await player.play(speech, voice: effective) { word in
                    let mapped = speakable == clean ? word : WordTimes.mapWord(word, from: speakable, to: clean)
                    if let mapped { onWord(mapped) }
                }
                return
            } catch {
                if Task.isCancelled || error is CancellationError { throw error }
                lastError = SpeechError(message: (error as? ElevenLabsError)?.message ?? ElevenLabsError.unreachable.message)
            }
        }
        try await system.speak(clean, voice: voice, onWord: onWord)
    }

    /// The audio of one part from the cache, or from ElevenLabs.
    private func fetch(_ raw: String, voice: VoiceSettings, key: String) async throws -> (ElevenLabsSpeechAudio, VoiceSettings, String) {
        let effective = AudioTags.effectiveVoice(for: raw, settings: voice)
        let speakable = AudioTags.speakableText(raw, for: effective)
        let client = account.client
        let speech = try await cache.audio(for: PresentAudioCache.key(speakable: speakable, voice: effective)) {
            try await client.speech(speakable, settings: effective, key: key)
        }
        return (speech, effective, speakable)
    }
}

/// A voice that says nothing and ends each beat at once, for a Write with
/// no speech services, such as in the tests.
@MainActor
public final class SilentPresentVoice: PresentVoicePlaying {
    public let lastError: SpeechError? = nil

    public init() {}

    public func canCache(with settings: VoiceSettings) -> Bool { false }
    public func isBeatCached(_ beat: PresentBeat) -> Bool { false }
    public func prefetch(_ beat: PresentBeat) async {}
    public func speak(_ beat: PresentBeat, onWord: @escaping @MainActor (NSRange) -> Void) async throws {}
    public func speakFallback(_ text: String, onWord: @escaping @MainActor (NSRange) -> Void) async throws {}
    public func stop() {}
}
