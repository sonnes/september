import AVFoundation
import CoreAudio
import Foundation

/// The macOS voices, which include Personal Voice. Nothing leaves the Mac.
@MainActor
public final class SystemSpeech: NSObject, SpeechEngine {
    private static let tick: Duration = .milliseconds(30)

    private let synthesizer = AVSpeechSynthesizer()
    private var current: ObjectIdentifier?
    private var continuation: CheckedContinuation<Void, any Error>?
    private var onWord: (@MainActor (NSRange) -> Void)?
    private var routed: RoutedPlayback?

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    public func canSpeak(_ voice: VoiceSettings) -> Bool { true }

    public func speak(
        _ text: String, voice: VoiceSettings, onWord: @escaping @MainActor (NSRange) -> Void
    ) async throws {
        stop()
        if let uid = voice.outputDeviceUID, let device = CoreAudioOutputs.deviceID(forUID: uid) {
            if let playback = RoutedPlayback(device: device) {
                try await speakRouted(text, voice: voice, playback: playback, onWord: onWord)
                return
            }
        }
        try await speakDefault(text, voice: voice, onWord: onWord)
    }

    public func stop() {
        current = nil
        tearDownRouted()
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        finish(throwing: CancellationError())
    }

    /// An utterance with the voice, the speed, and the volume of the settings.
    /// Speed 1 is the default rate of macOS.
    static func utterance(_ text: String, voice: VoiceSettings) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice.systemVoiceID.flatMap(AVSpeechSynthesisVoice.init(identifier:))
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(voice.speed)
        utterance.volume = Float(voice.volume)
        return utterance
    }

    private func speakDefault(
        _ text: String, voice: VoiceSettings, onWord: @escaping @MainActor (NSRange) -> Void
    ) async throws {
        let utterance = Self.utterance(text, voice: voice)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                self.onWord = onWord
                self.current = ObjectIdentifier(utterance)
                synthesizer.speak(utterance)
            }
        } onCancel: {
            Task { @MainActor in self.stop() }
        }
    }

    private func speakRouted(
        _ text: String,
        voice: VoiceSettings,
        playback: RoutedPlayback,
        onWord: @escaping @MainActor (NSRange) -> Void
    ) async throws {
        let utterance = Self.utterance(text, voice: voice)
        let id = ObjectIdentifier(utterance)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                self.onWord = onWord
                self.current = id
                self.routed = playback

                playback.watchConfigurationChange { [weak self] in
                    MainActor.assumeIsolated { self?.ended(id) }
                }
                playback.wordTask = Task { @MainActor [weak self] in
                    while !Task.isCancelled {
                        self?.emitCurrentWord(for: id)
                        try? await Task.sleep(for: Self.tick)
                    }
                }

                synthesizer.write(
                    utterance,
                    toBufferCallback: { [weak self] buffer in
                        guard let chunk = PCMChunk(buffer) else { return }
                        DispatchQueue.main.async {
                            MainActor.assumeIsolated { self?.receive(chunk, in: id) }
                        }
                    },
                    toMarkerCallback: { [weak self] markers in
                        let marks = markers.compactMap { marker -> WordMark? in
                            guard marker.mark == .word else { return nil }
                            return WordMark(range: marker.textRange, byteOffset: marker.byteSampleOffset)
                        }
                        guard !marks.isEmpty else { return }
                        DispatchQueue.main.async {
                            MainActor.assumeIsolated { self?.receive(marks, in: id) }
                        }
                    }
                )
            }
        } onCancel: {
            Task { @MainActor in self.stop() }
        }
    }

    private func receive(_ chunk: PCMChunk, in utterance: ObjectIdentifier) {
        guard utterance == current, let playback = routed else { return }
        guard let buffer = chunk.makeBuffer() else {
            playback.synthesisFinished = true
            if playback.pendingBuffers == 0 { ended(utterance) }
            return
        }

        if !playback.started {
            playback.bytesPerSecond = chunk.bytesPerSecond
            guard playback.start(format: buffer.format) else {
                ended(utterance)
                return
            }
            emitCurrentWord(for: utterance)
        }

        playback.pendingBuffers += 1
        playback.node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.playedBuffer(in: utterance) }
            }
        }
    }

    private func receive(_ marks: [WordMark], in utterance: ObjectIdentifier) {
        guard utterance == current, let playback = routed else { return }
        playback.marks.append(contentsOf: marks)
        if playback.started {
            emitCurrentWord(for: utterance)
        }
    }

    private func playedBuffer(in utterance: ObjectIdentifier) {
        guard utterance == current, let playback = routed else { return }
        playback.pendingBuffers -= 1
        emitCurrentWord(for: utterance)
        if playback.synthesisFinished, playback.pendingBuffers <= 0 {
            ended(utterance)
        }
    }

    private func emitCurrentWord(for utterance: ObjectIdentifier) {
        guard utterance == current, let playback = routed, playback.started else { return }
        let bytePosition = playback.currentBytePosition
        guard let range = playback.marks.last(where: { Double($0.byteOffset) <= bytePosition })?.range,
            range != playback.lastWord
        else { return }
        playback.lastWord = range
        onWord?(range)
    }

    private func tearDownRouted() {
        routed?.stop()
        routed = nil
    }

    private func finish(throwing error: (any Error)? = nil) {
        guard let continuation else { return }
        self.continuation = nil
        onWord = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }

    fileprivate func word(_ range: NSRange, in utterance: ObjectIdentifier) {
        guard utterance == current else { return }
        onWord?(range)
    }

    fileprivate func ended(_ utterance: ObjectIdentifier) {
        guard utterance == current else { return }
        current = nil
        tearDownRouted()
        finish()
    }
}

private struct WordMark: Sendable {
    let range: NSRange
    let byteOffset: Int
}

/// Copies synthesized samples into a `Sendable` value on the synthesis thread.
private struct PCMChunk: Sendable {
    let channels: [[Float]]
    let sampleRate: Double
    let bytesPerSecond: Double

    init?(_ buffer: AVAudioBuffer) {
        guard let pcm = buffer as? AVAudioPCMBuffer else { return nil }
        let frames = Int(pcm.frameLength)
        let format = pcm.format
        sampleRate = format.sampleRate
        bytesPerSecond = Double(format.streamDescription.pointee.mBytesPerFrame) * format.sampleRate
        guard frames > 0 else {
            channels = []
            return
        }
        let count = Int(format.channelCount)
        if let floatData = pcm.floatChannelData {
            channels = (0..<count).map { Array(UnsafeBufferPointer(start: floatData[$0], count: frames)) }
        } else if let int16Data = pcm.int16ChannelData {
            channels = (0..<count).map { index in
                UnsafeBufferPointer(start: int16Data[index], count: frames).map { Float($0) / 32_768 }
            }
        } else if let int32Data = pcm.int32ChannelData {
            channels = (0..<count).map { index in
                UnsafeBufferPointer(start: int32Data[index], count: frames).map { Float($0) / 2_147_483_648 }
            }
        } else {
            return nil
        }
    }

    /// `nil` marks the end-of-utterance buffer (`frameLength == 0`).
    func makeBuffer() -> AVAudioPCMBuffer? {
        guard let first = channels.first, !first.isEmpty,
            let format = AVAudioFormat(
                standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels.count)),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(first.count)),
            let destination = buffer.floatChannelData
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(first.count)
        for (index, samples) in channels.enumerated() {
            samples.withUnsafeBufferPointer { source in
                guard let base = source.baseAddress else { return }
                destination[index].update(from: base, count: samples.count)
            }
        }
        return buffer
    }
}

@MainActor
private final class RoutedPlayback {
    let engine = AVAudioEngine()
    let node = AVAudioPlayerNode()
    var started = false
    var synthesisFinished = false
    var pendingBuffers = 0
    var bytesPerSecond: Double = 0
    var marks: [WordMark] = []
    var lastWord: NSRange?
    var wordTask: Task<Void, Never>?
    private var observer: (any NSObjectProtocol)?

    init?(device: AudioObjectID) {
        guard CoreAudioOutputs.route(engine, to: device) else { return nil }
        engine.attach(node)
    }

    var currentBytePosition: Double {
        guard bytesPerSecond > 0,
            let nodeTime = node.lastRenderTime,
            let playerTime = node.playerTime(forNodeTime: nodeTime),
            playerTime.sampleRate > 0
        else { return 0 }
        let seconds = max(0, Double(playerTime.sampleTime) / playerTime.sampleRate)
        return seconds * bytesPerSecond
    }

    func start(format: AVAudioFormat) -> Bool {
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
        do {
            try engine.start()
            node.play()
            started = true
            return true
        } catch {
            return false
        }
    }

    func watchConfigurationChange(_ handler: @escaping @Sendable () -> Void) {
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { _ in
            handler()
        }
    }

    func stop() {
        wordTask?.cancel()
        wordTask = nil
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        node.stop()
        engine.stop()
    }
}

/// The synthesizer calls its delegate on a thread of its own. Each call moves
/// to the main queue, in order, before it touches the engine.
extension SystemSpeech: AVSpeechSynthesizerDelegate {
    public nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.word(characterRange, in: id) } }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.ended(id) } }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.ended(id) } }
    }
}
