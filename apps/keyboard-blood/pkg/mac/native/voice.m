// The macOS voices, which include Personal Voice. Nothing leaves the Mac. The
// Swift references are SystemSpeech and SystemVoiceCatalog.
#import "bridge.h"
#import "outputs.h"

static const double TICK = 0.03;

@interface WordMark : NSObject
@property NSRange range;
@property NSUInteger byteOffset;
@end
@implementation WordMark
@end

/// A speech that plays on an output that the user chose. The synthesizer can
/// speak only on the default output, so the engine plays its samples.
@interface RoutedPlayback : NSObject
@property AVAudioEngine *engine;
@property AVAudioPlayerNode *node;
@property BOOL started;
@property BOOL synthesisFinished;
@property NSInteger pendingBuffers;
@property double bytesPerSecond;
@property NSMutableArray<WordMark *> *marks;
@property NSRange lastWord;
@property NSTimer *timer;
@property id observer;
@end

@implementation RoutedPlayback

- (instancetype)initWithDevice:(AudioObjectID)device {
    self = [super init];
    _engine = [AVAudioEngine new];
    _node = [AVAudioPlayerNode new];
    _marks = [NSMutableArray array];
    _lastWord = NSMakeRange(NSNotFound, 0);
    if (!output_route(_engine, device)) return nil;
    [_engine attachNode:_node];
    return self;
}

- (double)currentBytePosition {
    AVAudioTime *nodeTime = self.node.lastRenderTime;
    AVAudioTime *time = nodeTime ? [self.node playerTimeForNodeTime:nodeTime] : nil;
    if (self.bytesPerSecond <= 0 || time.sampleRate <= 0) return 0;
    return MAX(0, (double)time.sampleTime / time.sampleRate) * self.bytesPerSecond;
}

- (BOOL)startWithFormat:(AVAudioFormat *)format {
    @try {
        [self.engine connect:self.node to:self.engine.mainMixerNode format:format];
        [self.engine prepare];
        if (![self.engine startAndReturnError:nil]) return NO;
        [self.node play];
    } @catch (NSException *exception) {
        return NO;
    }
    return self.started = YES;
}

- (void)stop {
    [self.timer invalidate];
    if (self.observer) [NSNotificationCenter.defaultCenter removeObserver:self.observer];
    self.observer = nil;
    [self.node stop];
    [self.engine stop];
}

@end

/// A copy of the samples as floats, which the mixer accepts. Nil for the
/// buffer with no samples that ends a speech.
static AVAudioPCMBuffer *float_copy(AVAudioPCMBuffer *source) {
    AVAudioFrameCount frames = source.frameLength;
    if (frames == 0) return nil;
    AVAudioChannelCount channels = source.format.channelCount;
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:source.format.sampleRate channels:channels];
    AVAudioPCMBuffer *copy = format ? [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:frames] : nil;
    if (!copy) return nil;
    copy.frameLength = frames;
    NSUInteger stride = source.stride;
    for (AVAudioChannelCount channel = 0; channel < channels; channel++) {
        float *to = copy.floatChannelData[channel];
        for (AVAudioFrameCount i = 0; i < frames; i++) {
            if (source.floatChannelData) {
                to[i] = source.floatChannelData[channel][i * stride];
            } else if (source.int16ChannelData) {
                to[i] = source.int16ChannelData[channel][i * stride] / 32768.0f;
            } else if (source.int32ChannelData) {
                to[i] = source.int32ChannelData[channel][i * stride] / 2147483648.0f;
            } else {
                return nil;
            }
        }
    }
    return copy;
}

/// The synthesizer calls back on threads of its own. Each call moves to the
/// main queue, in order, before it touches the state.
@interface Voice : NSObject <AVSpeechSynthesizerDelegate>
@property AVSpeechSynthesizer *synthesizer;
/// The number of the speech in progress, or 0.
@property uint64_t current;
@property AVSpeechUtterance *utterance;
@property RoutedPlayback *routed;
@end

@implementation Voice

- (instancetype)init {
    self = [super init];
    _synthesizer = [AVSpeechSynthesizer new];
    _synthesizer.delegate = self;
    return self;
}

- (uint64_t)speak:(AVSpeechUtterance *)utterance device:(AudioObjectID)device {
    [self stop];
    uint64_t number = self.current = mac_next_id();
    self.utterance = utterance;
    RoutedPlayback *playback = device == kAudioObjectUnknown ? nil : [[RoutedPlayback alloc] initWithDevice:device];
    if (!playback) {
        [self.synthesizer speakUtterance:utterance];
        return number;
    }
    self.routed = playback;
    __weak Voice *weak = self;
    // Another output format or a lost device stops the engine.
    playback.observer = [NSNotificationCenter.defaultCenter
        addObserverForName:AVAudioEngineConfigurationChangeNotification object:playback.engine
                     queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { [weak ended:number]; }];
    playback.timer = [NSTimer timerWithTimeInterval:TICK repeats:YES block:^(NSTimer *timer) {
        [weak markWord:number];
    }];
    // The common modes keep the words on time while a menu is open.
    [NSRunLoop.mainRunLoop addTimer:playback.timer forMode:NSRunLoopCommonModes];
    [self.synthesizer writeUtterance:utterance toBufferCallback:^(AVAudioBuffer *buffer) {
        if (![buffer isKindOfClass:AVAudioPCMBuffer.class]) return;
        AVAudioPCMBuffer *pcm = (AVAudioPCMBuffer *)buffer;
        AVAudioPCMBuffer *copy = float_copy(pcm);
        double rate = pcm.format.streamDescription->mBytesPerFrame * pcm.format.sampleRate;
        dispatch_async(dispatch_get_main_queue(), ^{ [weak receive:copy bytesPerSecond:rate in:number]; });
    } toMarkerCallback:^(NSArray<AVSpeechSynthesisMarker *> *markers) {
        NSMutableArray<WordMark *> *words = [NSMutableArray array];
        for (AVSpeechSynthesisMarker *marker in markers) {
            if (marker.mark != AVSpeechSynthesisMarkerMarkWord) continue;
            WordMark *word = [WordMark new];
            word.range = marker.textRange;
            word.byteOffset = marker.byteSampleOffset;
            [words addObject:word];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (weak.current != number) return;
            [weak.routed.marks addObjectsFromArray:words];
            [weak markWord:number];
        });
    }];
    return number;
}

- (void)receive:(AVAudioPCMBuffer *)buffer bytesPerSecond:(double)rate in:(uint64_t)number {
    RoutedPlayback *playback = self.routed;
    if (number != self.current || !playback) return;
    if (!buffer) return [self synthesized:number];
    if (!playback.started) {
        playback.bytesPerSecond = rate;
        if (![playback startWithFormat:buffer.format]) {
            [self ended:number];
            return;
        }
        [self markWord:number];
    }
    playback.pendingBuffers++;
    __weak Voice *weak = self;
    [playback.node scheduleBuffer:buffer completionCallbackType:AVAudioPlayerNodeCompletionDataPlayedBack
                completionHandler:^(AVAudioPlayerNodeCompletionCallbackType type) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weak playedBuffer:number]; });
    }];
}

/// Every sample is in the queue of the engine. The speech ends when the last
/// one has played. macOS says it with an empty buffer, with the delegate, or
/// with both.
- (void)synthesized:(uint64_t)number {
    if (number != self.current) return;
    self.routed.synthesisFinished = YES;
    if (self.routed.pendingBuffers <= 0) [self ended:number];
}

- (void)playedBuffer:(uint64_t)number {
    RoutedPlayback *playback = self.routed;
    if (number != self.current || !playback) return;
    playback.pendingBuffers--;
    [self markWord:number];
    if (playback.synthesisFinished && playback.pendingBuffers <= 0) [self ended:number];
}

- (void)markWord:(uint64_t)number {
    RoutedPlayback *playback = self.routed;
    if (number != self.current || !playback.started) return;
    double position = playback.currentBytePosition;
    WordMark *last = nil;
    for (WordMark *mark in playback.marks) if (mark.byteOffset <= position) last = mark;
    if (!last || NSEqualRanges(last.range, playback.lastWord)) return;
    playback.lastWord = last.range;
    mac_emit_word(number, last.range);
}

- (void)forget {
    self.current = 0;
    self.utterance = nil;
    [self.routed stop];
    self.routed = nil;
}

- (void)stop {
    BOOL speaking = self.current != 0;
    [self forget];
    if (speaking || self.synthesizer.isSpeaking) [self.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
}

- (void)ended:(uint64_t)number {
    if (number == 0 || number != self.current) return;
    [self forget];
    mac_emit(@"spoken", @{@"id": @(number)}, NO);
}

- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer willSpeakRangeOfSpeechString:(NSRange)range utterance:(AVSpeechUtterance *)utterance {
    dispatch_async(dispatch_get_main_queue(), ^{
        // A routed speech marks its words from the played samples.
        if (utterance == self.utterance && !self.routed) mac_emit_word(self.current, range);
    });
}

- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer didFinishSpeechUtterance:(AVSpeechUtterance *)utterance {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (utterance != self.utterance) return;
        if (self.routed) [self synthesized:self.current];
        else [self ended:self.current];
    });
}

- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer didCancelSpeechUtterance:(AVSpeechUtterance *)utterance {
    [self speechSynthesizer:synthesizer didFinishSpeechUtterance:utterance];
}

@end

static Voice *voice(void) {
    static Voice *shared;
    if (!shared) shared = [Voice new];
    return shared;
}

/// Speaks `text`. A speech in progress stops first. Speed 1 is the default
/// rate of macOS. An empty voice or output is the default of the Mac.
uint64_t mac_voice_speak(
    const uint8_t *text, uint64_t length, const uint8_t *identifier, uint64_t identifier_length,
    double speed, double volume, const uint8_t *output, uint64_t output_length
) {
    @autoreleasepool {
        AVSpeechUtterance *utterance = [AVSpeechUtterance speechUtteranceWithString:mac_text(text, length)];
        if (identifier_length > 0) {
            utterance.voice = [AVSpeechSynthesisVoice voiceWithIdentifier:mac_text(identifier, identifier_length)];
        }
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * (float)speed;
        utterance.volume = (float)volume;
        return [voice() speak:utterance device:output_device(mac_text(output, output_length))];
    }
}

void mac_voice_stop(void) {
    @autoreleasepool { [voice() stop]; }
}

uint64_t mac_voice_list(void) {
    @autoreleasepool {
        NSMutableArray *voices = [NSMutableArray array];
        for (AVSpeechSynthesisVoice *each in AVSpeechSynthesisVoice.speechVoices) {
            [voices addObject:@{
                @"id": mac_valid(each.identifier),
                @"name": mac_valid(each.name),
                @"language": mac_valid(each.language),
                @"quality": @(each.quality == AVSpeechSynthesisVoiceQualityPremium ? 2
                    : each.quality == AVSpeechSynthesisVoiceQualityEnhanced ? 1 : 0),
                @"is_personal": @((BOOL)((each.voiceTraits & AVSpeechSynthesisVoiceTraitIsPersonalVoice) != 0)),
                @"is_novelty": @((BOOL)((each.voiceTraits & AVSpeechSynthesisVoiceTraitIsNoveltyVoice) != 0)),
            }];
        }
        return mac_give_json(voices);
    }
}

uint64_t mac_voice_default(void) {
    @autoreleasepool {
        NSString *language = [AVSpeechSynthesisVoice currentLanguageCode];
        NSString *identifier = [AVSpeechSynthesisVoice voiceWithLanguage:language].identifier;
        return identifier ? mac_give_text(identifier) : MAC_NONE;
    }
}

/// 0 not asked, 1 denied, 2 no support, 3 allowed.
int32_t mac_voice_personal_access(void) {
    switch (AVSpeechSynthesizer.personalVoiceAuthorizationStatus) {
        case AVSpeechSynthesisPersonalVoiceAuthorizationStatusDenied: return 1;
        case AVSpeechSynthesisPersonalVoiceAuthorizationStatusUnsupported: return 2;
        case AVSpeechSynthesisPersonalVoiceAuthorizationStatusAuthorized: return 3;
        default: return 0;
    }
}

void mac_voice_ask_personal(void) {
    [AVSpeechSynthesizer requestPersonalVoiceAuthorizationWithCompletionHandler:^(
        AVSpeechSynthesisPersonalVoiceAuthorizationStatus status) { mac_emit(@"personal_voice", nil, YES); }];
}
