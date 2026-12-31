#pragma once
#import <AVFoundation/AVFoundation.h>
#import <CoreAudio/CoreAudio.h>

/// The connected sound output with this UID, or kAudioObjectUnknown.
AudioObjectID output_device(NSString *uid);
/// Points `engine` at `device`, and turns off its input, so that a broken
/// input never blocks the playback.
bool output_route(AVAudioEngine *engine, AudioObjectID device);
