import Foundation

/// The speech parts of the keyboard, made together so that they share one
/// settings store and one ElevenLabs account.
@MainActor
public final class SpeechServices {
    public let settings: VoiceSettingsStore
    public let account: ElevenLabsAccount
    public let voices: SystemVoiceCatalog
    public let outputs: AudioOutputCatalog
    public let preview: VoicePreview
    public let speaker: Speaker

    public init(
        defaults: UserDefaults = .standard,
        secrets: any SecretStore = KeychainStore(),
        client: ElevenLabsClient = ElevenLabsClient(),
        outputs: AudioOutputCatalog = AudioOutputCatalog()
    ) {
        settings = VoiceSettingsStore(defaults: defaults)
        account = ElevenLabsAccount(keychain: ElevenLabsKeychain(store: secrets), client: client)
        voices = SystemVoiceCatalog()
        self.outputs = outputs
        preview = VoicePreview()
        speaker = Speaker(settings: settings, system: SystemSpeech(), elevenLabs: ElevenLabsSpeech(account: account))
    }

    /// Lists the macOS voices and sound outputs, and reads the saved
    /// ElevenLabs key. It never asks for a permission.
    public func start() {
        voices.refresh()
        outputs.refresh()
        outputs.startMonitoring()
        Task { await account.load() }
    }
}
