// The keyboard layout of the user. The Swift reference is SystemKeyboardLayout.
#import "bridge.h"
#import <Carbon/Carbon.h>

static NSData *layout_data(TISInputSourceRef source) {
    if (!source) return nil;
    CFDataRef data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData);
    NSData *copy = data ? [(__bridge NSData *)data copy] : nil;
    CFRelease(source);
    return copy;
}

/// What the layout gives for a key, or an empty text. Control characters,
/// such as Return and Tab, are keys of their own, so they give no text.
static NSString *translate(NSData *layout, UInt16 code, UInt32 modifiers, UInt16 action, OptionBits options) {
    UInt32 dead = 0;
    UniCharCount length = 0;
    UniChar units[4];
    OSStatus status = UCKeyTranslate(
        layout.bytes, code, action, modifiers, LMGetKbdType(), options, &dead, 4, &length, units);
    if (status != noErr) return @"";
    for (UniCharCount i = 0; i < length; i++) {
        if (units[i] < 32) return @"";
    }
    return mac_valid([NSString stringWithCharacters:units length:length]);
}

/// The text of the key codes 0 to 127 in four layers: no modifier, Shift,
/// Option, and Option with Shift.
static NSArray<NSString *> *table(NSData *layout, UInt16 action, OptionBits options) {
    NSMutableArray *texts = [NSMutableArray arrayWithCapacity:512];
    if (!layout) return texts;
    UInt32 layers[4] = {0, shiftKey >> 8, optionKey >> 8, (optionKey | shiftKey) >> 8};
    for (int layer = 0; layer < 4; layer++) {
        for (UInt16 code = 0; code < 128; code++) {
            [texts addObject:translate(layout, code, layers[layer], action, options)];
        }
    }
    return texts;
}

uint64_t mac_layout_read(void) {
    @autoreleasepool {
        NSData *current = layout_data(TISCopyCurrentKeyboardLayoutInputSource());
        NSData *ascii = layout_data(TISCopyCurrentASCIICapableKeyboardLayoutInputSource());
        NSString *language = nil;
        TISInputSourceRef source = TISCopyCurrentKeyboardLayoutInputSource();
        if (source) {
            NSArray *languages = (__bridge NSArray *)TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages);
            language = [languages.firstObject copy];
            CFRelease(source);
        }
        return mac_give_json(@{
            @"language": mac_value(language),
            @"typed": table(current, kUCKeyActionDown, kUCKeyTranslateNoDeadKeysMask),
            @"shortcuts": table(ascii, kUCKeyActionDown, kUCKeyTranslateNoDeadKeysMask),
            @"shown": table(current, kUCKeyActionDisplay, 0),
        });
    }
}

void mac_layout_start(void) {
    static id observer;
    if (observer) return;
    observer = [NSDistributedNotificationCenter.defaultCenter
        addObserverForName:(__bridge NSString *)kTISNotifySelectedKeyboardInputSourceChanged
                    object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) { mac_emit(@"layout", nil, YES); }];
}
