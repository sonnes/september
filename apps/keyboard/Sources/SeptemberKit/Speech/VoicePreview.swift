import AVFoundation
import Foundation

/// Plays a voice from the Voice page: a sample sentence in a macOS voice, or
/// the sample file of an ElevenLabs voice, which costs no credits.
@MainActor
public final class VoicePreview {
    /// `VOICE_SAMPLE_TEXT` in `packages/core/rules/voice.ts`.
    public static let sampleText = "This is how I sound today."

    private let system = SystemSpeech()
    private var task: Task<Void, Never>?
    private var player: AVPlayer?

    public init() {}

    public func play(systemVoice id: String?, settings: VoiceSettings) {
        stop()
        var voice = settings
        voice.systemVoiceID = id
        task = Task { [weak self] in
            try? await self?.system.speak(Self.sampleText, voice: voice) { _ in }
        }
    }

    public func play(sample url: URL, settings: VoiceSettings) {
        stop()
        let player = AVPlayer(url: url)
        player.volume = Float(settings.volume)
        if let uid = settings.outputDeviceUID, CoreAudioOutputs.deviceID(forUID: uid) != nil {
            player.audioOutputDeviceUniqueID = uid
        }
        player.play()
        self.player = player
    }

    public func stop() {
        task?.cancel()
        task = nil
        system.stop()
        player?.pause()
        player = nil
    }
}
