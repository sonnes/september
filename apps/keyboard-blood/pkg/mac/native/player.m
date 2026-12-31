// Plays audio on the sound output of the voice, and marks each word from the
// times of the speech. The Swift references are ElevenLabsPlayer and
// VoicePreview.
#import "bridge.h"
#import "outputs.h"

static const double TICK = 0.03;

static AVAudioPlayer *player;
static AVPlayer *sample;
static NSTimer *ticks;

void mac_player_stop(void) {
    @autoreleasepool {
        [ticks invalidate];
        ticks = nil;
        [player stop];
        player = nil;
        [sample pause];
        sample = nil;
    }
}

/// Plays `audio`. The word `i` starts at `starts[i]` seconds, and its range
/// is `ranges[2 * i]` with the length `ranges[2 * i + 1]`. Gives 0 when the
/// audio does not play.
uint64_t mac_player_play(
    const uint8_t *audio, uint64_t length, const double *starts, uint64_t start_count,
    const uint64_t *ranges, uint64_t range_count, double volume, const uint8_t *output, uint64_t output_length
) {
    @autoreleasepool {
        mac_player_stop();
        AVAudioPlayer *next = [[AVAudioPlayer alloc] initWithData:[NSData dataWithBytes:audio length:length] error:nil];
        if (!next) return 0;
        next.volume = (float)volume;
        NSString *uid = mac_text(output, output_length);
        if (output_device(uid) != kAudioObjectUnknown) next.currentDevice = uid;
        if (![next play]) {
            // The chosen output can fail, so the default output plays.
            if (!next.currentDevice) return 0;
            next.currentDevice = nil;
            if (![next play]) return 0;
        }
        player = next;

        uint64_t number = mac_next_id();
        NSUInteger count = MIN(start_count, range_count / 2);
        NSData *times = [NSData dataWithBytes:starts length:count * sizeof(double)];
        NSData *words = [NSData dataWithBytes:ranges length:count * 2 * sizeof(uint64_t)];
        __block NSUInteger last = NSNotFound;
        void (^mark)(void) = ^{
            const double *time = times.bytes;
            const uint64_t *word = words.bytes;
            NSUInteger current = NSNotFound;
            for (NSUInteger i = 0; i < count && time[i] <= next.currentTime; i++) current = i;
            if (current == NSNotFound || current == last) return;
            last = current;
            mac_emit_word(number, NSMakeRange(word[2 * current], word[2 * current + 1]));
        };
        ticks = [NSTimer timerWithTimeInterval:TICK repeats:YES block:^(NSTimer *timer) {
            if (next.isPlaying) {
                mark();
                return;
            }
            mac_player_stop();
            mac_emit(@"spoken", @{@"id": @(number)}, NO);
        }];
        // The common modes keep the words on time while a menu is open.
        [NSRunLoop.mainRunLoop addTimer:ticks forMode:NSRunLoopCommonModes];
        mark();
        return number;
    }
}

/// Plays the sample of a voice from the web. False for a bad address.
bool mac_player_play_url(
    const uint8_t *address, uint64_t length, double volume, const uint8_t *output, uint64_t output_length
) {
    @autoreleasepool {
        mac_player_stop();
        NSURL *url = [NSURL URLWithString:mac_text(address, length)];
        if (![url.scheme isEqual:@"https"]) return false;
        sample = [AVPlayer playerWithURL:url];
        sample.volume = (float)volume;
        NSString *uid = mac_text(output, output_length);
        if (output_device(uid) != kAudioObjectUnknown) sample.audioOutputDeviceUniqueID = uid;
        [sample play];
        return true;
    }
}
