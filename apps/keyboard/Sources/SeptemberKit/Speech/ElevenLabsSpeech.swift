import AVFoundation
import Foundation

/// Speaks with an ElevenLabs voice, and marks each word from the times that
/// ElevenLabs sends with the audio.
@MainActor
public final class ElevenLabsSpeech: SpeechEngine {
    private let account: ElevenLabsAccount
    private let player = ElevenLabsPlayer()

    public init(account: ElevenLabsAccount) {
        self.account = account
    }

    public func canSpeak(_ voice: VoiceSettings) -> Bool {
        account.key != nil && voice.elevenLabsVoiceID != nil
    }

    public func speak(
        _ text: String, voice: VoiceSettings, onWord: @escaping @MainActor (NSRange) -> Void
    ) async throws {
        guard let key = account.key else { throw ElevenLabsError.notConnected }
        let speech = try await account.client.speech(text, settings: voice, key: key)
        try Task.checkCancellation()
        try await player.play(speech, voice: voice, onWord: onWord)
    }

    public func stop() {
        player.stop()
    }
}

/// Plays the audio of an ElevenLabs speech on the sound output of the
/// voice, and marks each word from the times of the speech.
@MainActor
public final class ElevenLabsPlayer: PresentAudioPlaying {
    /// How often the current word is checked during playback.
    static let tick: Duration = .milliseconds(30)

    private var player: AVAudioPlayer?

    public init() {}

    public func play(
        _ speech: ElevenLabsSpeechAudio, voice: VoiceSettings, onWord: @escaping @MainActor (NSRange) -> Void
    ) async throws {
        let player: AVAudioPlayer
        do {
            player = try AVAudioPlayer(data: speech.audio)
        } catch {
            throw ElevenLabsError.badResponse
        }
        player.volume = Float(voice.volume)
        if let uid = voice.outputDeviceUID, CoreAudioOutputs.deviceID(forUID: uid) != nil {
            player.currentDevice = uid
        }
        self.player = player
        defer {
            player.stop()
            if self.player === player { self.player = nil }
        }
        if !player.play() {
            guard player.currentDevice != nil else { throw ElevenLabsError.badResponse }
            player.currentDevice = nil
            guard player.play() else { throw ElevenLabsError.badResponse }
        }

        var last: NSRange?
        while player.isPlaying {
            if let word = speech.words.word(at: player.currentTime), word != last {
                last = word
                onWord(word)
            }
            try await Task.sleep(for: Self.tick)
        }
    }

    public func stop() {
        player?.stop()
        player = nil
    }
}
