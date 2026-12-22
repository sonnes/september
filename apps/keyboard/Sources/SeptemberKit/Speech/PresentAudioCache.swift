import CryptoKit
import Foundation

/// The ElevenLabs audio of the beats of a deck, on disk.
///
/// The name of each file is the SHA-256 of the text that the voice got and
/// of each voice field that changes the sound, so a beat that did not change
/// plays again with no request and no credits. `<hash>.mp3` holds the audio,
/// and `<hash>.json` holds the start time of each word.
@MainActor
public final class PresentAudioCache {
    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("app.september.keyboard/present-audio", isDirectory: true)
    }

    public let directory: URL
    /// The requests in progress, so that one key sends one request.
    private var inFlight: [String: Task<ElevenLabsSpeechAudio, any Error>] = [:]

    public init(directory: URL = PresentAudioCache.defaultDirectory) {
        self.directory = directory
    }

    /// The SHA-256 hex digest of the text and of the voice fields that
    /// ElevenLabs reads. The volume plays, so it is not part of the key.
    public static func key(speakable: String, voice: VoiceSettings) -> String {
        let sound = voice.sound
        let fields = [
            speakable, voice.elevenLabsVoiceID ?? "", voice.modelID,
            "\(sound.stability)", "\(sound.similarity)", "\(voice.speed)",
        ]
        let digest = SHA256.hash(data: Data(fields.joined(separator: "\u{1F}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func lookup(_ key: String) -> ElevenLabsSpeechAudio? {
        guard let audio = try? Data(contentsOf: file(key, "mp3")),
            let times = try? Data(contentsOf: file(key, "json")),
            let words = try? JSONDecoder().decode([TimedWord].self, from: times)
        else { return nil }
        return ElevenLabsSpeechAudio(audio: audio, words: WordTimes(words))
    }

    /// Writes the word times first and the audio last, each file whole, so
    /// that `lookup` never reads half a beat.
    public func store(_ speech: ElevenLabsSpeechAudio, for key: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(speech.words)).write(to: file(key, "json"), options: .atomic)
        try speech.audio.write(to: file(key, "mp3"), options: .atomic)
    }

    /// The audio of `key` from the disk, or from `fetch`, which it then
    /// keeps. Calls for one key while a fetch runs wait for that fetch.
    public func audio(
        for key: String, fetch: @escaping @MainActor () async throws -> ElevenLabsSpeechAudio
    ) async throws -> ElevenLabsSpeechAudio {
        if let cached = lookup(key) { return cached }
        if let running = inFlight[key] { return try await running.value }
        let task = Task { @MainActor in
            defer { self.inFlight[key] = nil }
            let speech = try await fetch()
            try? self.store(speech, for: key)
            return speech
        }
        inFlight[key] = task
        return try await task.value
    }

    public func isSegmentCached(_ speakableText: String, voice: VoiceSettings) -> Bool {
        FileManager.default.fileExists(atPath: file(Self.key(speakable: speakableText, voice: voice), "mp3").path)
    }

    /// True when each spoken part of `beat` is on disk for `settings`.
    public func isBeatCached(_ beat: PresentBeat, settings: VoiceSettings) -> Bool {
        beat.segments.allSatisfy { segment in
            guard case .speech(let raw, _) = segment else { return true }
            let voice = AudioTags.effectiveVoice(for: raw, settings: settings)
            return isSegmentCached(AudioTags.speakableText(raw, for: voice), voice: voice)
        }
    }

    /// How many beats of `slides` are on disk, of all the beats.
    public func beatCacheStatus(for slides: [PresentSlide], settings: VoiceSettings) -> (cached: Int, total: Int) {
        let beats = slides.flatMap(\.beats)
        return (beats.filter { isBeatCached($0, settings: settings) }.count, beats.count)
    }

    private func file(_ key: String, _ type: String) -> URL {
        directory.appendingPathComponent("\(key).\(type)")
    }
}

extension TimedWord: Codable {
    private enum CodingKeys: String, CodingKey {
        case location, length, start
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            range: NSRange(
                location: try values.decode(Int.self, forKey: .location),
                length: try values.decode(Int.self, forKey: .length)),
            start: try values.decode(Double.self, forKey: .start))
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(range.location, forKey: .location)
        try values.encode(range.length, forKey: .length)
        try values.encode(start, forKey: .start)
    }
}
