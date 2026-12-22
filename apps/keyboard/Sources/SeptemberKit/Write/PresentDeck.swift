import Combine
import Foundation

/// How a playing deck moves on after a beat.
public enum PresentPace: Equatable, Sendable {
    /// Each beat, then each slide, until the end of the deck.
    case auto
    /// The beats of one slide, then a wait for Next.
    case step
}

/// The state of a presentation: the current slide and beat, the playback,
/// and the audio that is ready.
@MainActor
public final class PresentDeck: ObservableObject {
    /// The seconds that Auto shows a slide with no beat.
    public static let defaultSilentSlideDuration = 2.2
    /// The beats that the voice fetches ahead of the current beat.
    static let lookahead = 2

    @Published public private(set) var content: PresentDeckContent
    @Published public private(set) var slideIndex = 0
    @Published public private(set) var beatIndex = 0
    @Published public private(set) var isPlaying = false
    @Published public var pace: PresentPace = .auto
    @Published public var showsSubtitles = false
    /// The word that the voice says, in `currentBeat.cleanText`, or in the
    /// fallback text of a slide with no beat.
    @Published public private(set) var activeWordRange: NSRange?
    @Published public private(set) var cachedBeats = 0
    @Published public private(set) var totalBeats = 0
    @Published public private(set) var isPreparing = false
    @Published public private(set) var error: SpeechError?

    public let silentSlideDuration: Double
    private let voice: any PresentVoicePlaying
    private let sleeper: PresentVoiceover.Sleeper
    private var playback: Task<Void, Never>?
    private var preparation: Task<Void, Never>?
    /// Each playback has a new number, so a playback that ends late does
    /// not move the deck.
    private var generation = 0

    public init(
        content: PresentDeckContent,
        voice: any PresentVoicePlaying,
        silentSlideDuration: Double = PresentDeck.defaultSilentSlideDuration,
        sleeper: @escaping PresentVoiceover.Sleeper = PresentVoiceover.defaultSleeper
    ) {
        self.content = content
        self.voice = voice
        self.silentSlideDuration = silentSlideDuration
        self.sleeper = sleeper
        refreshCacheStatus()
    }

    public var slides: [PresentSlide] { content.slides }
    public var currentSlide: PresentSlide { slides[slideIndex] }

    public var currentBeat: PresentBeat? {
        let beats = currentSlide.beats
        return beats.indices.contains(beatIndex) ? beats[beatIndex] : nil
    }

    /// The words that the voice says now: the current beat, or the text of
    /// a slide with no beat.
    public var spokenText: String {
        currentBeat?.cleanText ?? currentSlide.fallbackSpeechText
    }

    // MARK: - Playback

    public func togglePlay() {
        if isPlaying {
            cancelPlayback()
            isPlaying = false
        } else {
            isPlaying = true
            startPlayback()
        }
    }

    /// Stops the speech and the preparation at once.
    public func stop() {
        cancelPlayback()
        isPlaying = false
        preparation?.cancel()
        preparation = nil
        isPreparing = false
    }

    public func nextBeat() {
        move {
            if beatIndex + 1 < currentSlide.beats.count {
                beatIndex += 1
            } else if slideIndex + 1 < slides.count {
                slideIndex += 1
                beatIndex = 0
            }
        }
    }

    public func previousBeat() {
        move {
            if beatIndex > 0 {
                beatIndex -= 1
            } else if slideIndex > 0 {
                slideIndex -= 1
                beatIndex = max(currentSlide.beats.count - 1, 0)
            }
        }
    }

    public func nextSlide() { show(slide: min(slideIndex + 1, slides.count - 1)) }
    public func previousSlide() { show(slide: max(slideIndex - 1, 0)) }
    public func firstSlide() { show(slide: 0) }
    public func lastSlide() { show(slide: slides.count - 1) }
    public func replayBeat() { move {} }

    public func toggleSubtitles() { showsSubtitles.toggle() }
    public func togglePace() { pace = pace == .auto ? .step : .auto }

    /// Returns when the current playback ends, for the tests and the snapshots.
    public func waitForPlayback() async { await playback?.value }

    // MARK: - Audio

    /// Fetches each beat that is not ready, in order.
    public func prepareAll() {
        guard preparation == nil else { return }
        isPreparing = true
        let beats = slides.flatMap(\.beats)
        preparation = Task { [weak self] in
            for beat in beats {
                guard let self, !Task.isCancelled else { break }
                if !self.voice.isBeatCached(beat) {
                    await self.voice.prefetch(beat)
                    self.refreshCacheStatus()
                }
            }
            self?.isPreparing = false
            self?.preparation = nil
        }
    }

    public func waitForPreparation() async { await preparation?.value }

    public func refreshCacheStatus() {
        let beats = slides.flatMap(\.beats)
        totalBeats = beats.count
        cachedBeats = beats.filter { voice.isBeatCached($0) }.count
    }

    // MARK: - Private

    private func show(slide index: Int) {
        move {
            slideIndex = index
            beatIndex = 0
        }
    }

    /// Stops the speech, moves, and plays on from there if the deck played.
    private func move(_ change: () -> Void) {
        let playing = isPlaying
        cancelPlayback()
        change()
        if playing { startPlayback() }
    }

    private func cancelPlayback() {
        generation += 1
        playback?.cancel()
        playback = nil
        voice.stop()
        activeWordRange = nil
    }

    private func startPlayback() {
        let number = generation
        playback = Task { [weak self] in
            await self?.play(generation: number)
        }
    }

    private func play(generation number: Int) async {
        // The first slide is the one the user chose, so a slide with no beat
        // speaks its text. A later slide with no beat only shows for a while.
        var chosen = true
        while generation == number, !Task.isCancelled {
            do {
                if let beat = currentBeat {
                    prefetchAhead()
                    try await voice.speak(beat, onWord: word(for: number))
                } else if chosen, !currentSlide.fallbackSpeechText.isEmpty {
                    try await voice.speakFallback(currentSlide.fallbackSpeechText, onWord: word(for: number))
                } else {
                    try await sleeper(silentSlideDuration)
                }
            } catch {
                guard generation == number, !Task.isCancelled, !(error is CancellationError) else { return }
                self.error = SpeechError(message: "\(error)")
                isPlaying = false
                return
            }
            guard generation == number, !Task.isCancelled else { return }
            if let failure = voice.lastError { error = failure }
            activeWordRange = nil
            chosen = false
            guard advance() else { return }
        }
    }

    /// Moves to the next beat after a beat ends. Returns false when the
    /// playback stops here.
    private func advance() -> Bool {
        if beatIndex + 1 < currentSlide.beats.count {
            beatIndex += 1
            return true
        }
        guard slideIndex + 1 < slides.count else {
            isPlaying = false
            return false
        }
        // Step waits at the end of the slide, still playing, for Next.
        guard pace == .auto else { return false }
        slideIndex += 1
        beatIndex = 0
        return true
    }

    private func word(for number: Int) -> @MainActor (NSRange) -> Void {
        { [weak self] range in
            guard let self, self.generation == number else { return }
            self.activeWordRange = range
        }
    }

    /// Fetches the next beats of the deck while the current beat plays.
    private func prefetchAhead() {
        var ahead: [PresentBeat] = []
        var slide = slideIndex, beat = beatIndex + 1
        while ahead.count < Self.lookahead, slide < slides.count {
            if beat < slides[slide].beats.count {
                ahead.append(slides[slide].beats[beat])
                beat += 1
            } else {
                slide += 1
                beat = 0
            }
        }
        guard !ahead.isEmpty else { return }
        Task { [weak self] in
            for beat in ahead {
                guard let self else { return }
                if !self.voice.isBeatCached(beat) { await self.voice.prefetch(beat) }
            }
            self?.refreshCacheStatus()
        }
    }
}
