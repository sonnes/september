// The sound outputs. The Swift reference is AudioOutputs.
#import "outputs.h"
#import "bridge.h"
#import <AudioToolbox/AudioToolbox.h>

static AudioObjectPropertyAddress global(AudioObjectPropertySelector selector) {
    return (AudioObjectPropertyAddress){selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
}

static NSString *device_text(AudioObjectID device, AudioObjectPropertySelector selector) {
    AudioObjectPropertyAddress address = global(selector);
    CFStringRef text = NULL;
    UInt32 size = sizeof text;
    if (AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &text) != noErr) return nil;
    return CFBridgingRelease(text);
}

/// Runs `visit` for each device with an output stream, until it gives true.
static void each_output(bool (^visit)(AudioObjectID device)) {
    AudioObjectPropertyAddress address = global(kAudioHardwarePropertyDevices);
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &address, 0, NULL, &size) != noErr) return;
    NSMutableData *ids = [NSMutableData dataWithLength:size];
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, ids.mutableBytes) != noErr) return;
    const AudioObjectID *devices = ids.bytes;
    for (UInt32 i = 0; i < size / sizeof(AudioObjectID); i++) {
        AudioObjectPropertyAddress streams = {
            kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain};
        UInt32 length = 0;
        if (AudioObjectGetPropertyDataSize(devices[i], &streams, 0, NULL, &length) != noErr || length == 0) continue;
        if (visit(devices[i])) return;
    }
}

AudioObjectID output_device(NSString *uid) {
    __block AudioObjectID found = kAudioObjectUnknown;
    if (uid.length == 0) return found;
    each_output(^bool(AudioObjectID device) {
        if (![device_text(device, kAudioDevicePropertyDeviceUID) isEqual:uid]) return false;
        found = device;
        return true;
    });
    return found;
}

bool output_route(AVAudioEngine *engine, AudioObjectID device) {
    AudioUnit unit = engine.outputNode.audioUnit;
    UInt32 off = 0, on = 1;
    return unit
        && AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &off, sizeof off) == noErr
        && AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &on, sizeof on) == noErr
        && AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, sizeof device) == noErr;
}

uint64_t mac_outputs_list(void) {
    @autoreleasepool {
        NSMutableArray *outputs = [NSMutableArray array];
        each_output(^bool(AudioObjectID device) {
            NSString *uid = device_text(device, kAudioDevicePropertyDeviceUID);
            NSString *name = device_text(device, kAudioObjectPropertyName);
            if (uid.length > 0 && name.length > 0) {
                [outputs addObject:@{@"uid": mac_valid(uid), @"name": mac_valid(name)}];
            }
            return false;
        });
        return mac_give_json(outputs);
    }
}

uint64_t mac_outputs_default(void) {
    @autoreleasepool {
        AudioObjectPropertyAddress address = global(kAudioHardwarePropertyDefaultOutputDevice);
        AudioObjectID device = kAudioObjectUnknown;
        UInt32 size = sizeof device;
        OSStatus status = AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, &device);
        if (status != noErr || device == kAudioObjectUnknown) return MAC_NONE;
        NSString *uid = device_text(device, kAudioDevicePropertyDeviceUID);
        return uid ? mac_give_text(uid) : MAC_NONE;
    }
}

void mac_outputs_start(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        AudioObjectPropertySelector selectors[2] = {
            kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice};
        for (int i = 0; i < 2; i++) {
            AudioObjectPropertyAddress address = global(selectors[i]);
            AudioObjectAddPropertyListenerBlock(
                kAudioObjectSystemObject, &address, dispatch_get_main_queue(),
                ^(UInt32 count, const AudioObjectPropertyAddress *addresses) { mac_emit(@"outputs", nil, YES); });
        }
    });
}
