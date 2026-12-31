// Key events, media keys, and scroll. The Swift reference is CGEventSink.
#import "bridge.h"
#import "ax.h"
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>

static CGEventSourceRef event_source(void) {
    static CGEventSourceRef source;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        source = CGEventSourceCreate(kCGEventSourceStateCombinedSessionState);
        // "SEPT": marks each event that the keyboard posts.
        if (source) CGEventSourceSetUserData(source, 0x53455054);
    });
    return source;
}

static CGEventRef key_event(CGKeyCode code, bool down, CGEventFlags flags, bool repeat) {
    CGEventRef event = CGEventCreateKeyboardEvent(event_source(), code, down);
    if (!event) return NULL;
    CGEventSetFlags(event, flags);
    CGEventSetIntegerValueField(event, kCGKeyboardEventKeyboardType, LMGetKbdType());
    if (repeat) CGEventSetIntegerValueField(event, kCGKeyboardEventAutorepeat, 1);
    return event;
}

/// One key event packed in 64 bits: the key code in bits 0 to 15, down in
/// bit 16, repeat in bit 17, and the event flags in bits 32 to 63.
static CGEventRef unpacked(uint64_t packed) {
    return key_event(packed & 0xFFFF, packed >> 16 & 1, packed >> 32, packed >> 17 & 1);
}

void mac_keys_post(const uint64_t *events, uint64_t count) {
    for (uint64_t i = 0; i < count; i++) {
        CGEventRef event = unpacked(events[i]);
        if (!event) continue;
        CGEventPost(kCGSessionEventTap, event);
        CFRelease(event);
    }
    mac_focus_refresh_soon();
}

/// Builds the event of `packed` and reads it back. It posts nothing.
uint64_t mac_keys_echo(uint64_t packed) {
    CGEventRef event = unpacked(packed);
    if (!event) return 0;
    uint64_t code = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
    uint64_t down = CGEventGetType(event) == kCGEventKeyDown || (CGEventGetType(event) == kCGEventFlagsChanged && (packed >> 16 & 1));
    uint64_t repeat = CGEventGetIntegerValueField(event, kCGKeyboardEventAutorepeat) != 0;
    uint64_t flags = CGEventGetFlags(event) & 0xFFFFFFFF;
    bool marked = CGEventGetIntegerValueField(event, kCGEventSourceUserData) == 0x53455054;
    CFRelease(event);
    return marked ? code | down << 16 | repeat << 17 | flags << 32 : 0;
}

/// The characters of `text`, so that an emoji with a modifier stays whole.
static NSArray<NSString *> *characters(NSString *text) {
    NSMutableArray *found = [NSMutableArray array];
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                             options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *part, NSRange range, NSRange enclosing, BOOL *stop) {
        BOOL joins = [part isEqual:@"\n"] && [found.lastObject isEqual:@"\r"];
        if (joins) [found removeLastObject];
        [found addObject:joins ? @"\r\n" : part];
    }];
    return found;
}

uint64_t mac_keys_characters(const uint8_t *text, uint64_t length) {
    @autoreleasepool { return mac_give_json(characters(mac_text(text, length))); }
}

void mac_keys_type(const uint8_t *text, uint64_t length) {
    @autoreleasepool {
        NSArray<NSString *> *parts = characters(mac_text(text, length));
        if (parts.count == 0) return;
        for (NSString *part in parts) {
            NSMutableData *units = [NSMutableData dataWithLength:part.length * sizeof(unichar)];
            [part getCharacters:units.mutableBytes range:NSMakeRange(0, part.length)];
            for (int down = 1; down >= 0; down--) {
                // No flags, so that a held modifier does not change the text.
                CGEventRef event = key_event(0, down, 0, false);
                if (!event) continue;
                CGEventKeyboardSetUnicodeString(event, part.length, units.bytes);
                CGEventPost(kCGSessionEventTap, event);
                CFRelease(event);
            }
        }
        mac_focus_refresh_soon();
    }
}

void mac_keys_beep(void) {
    NSBeep();
}

/// A system-defined event of subtype 8, as a hardware keyboard sends it.
void mac_keys_system(int32_t type) {
    @autoreleasepool {
        for (int down = 1; down >= 0; down--) {
            NSInteger state = down ? 0xA : 0xB;
            NSEvent *event = [NSEvent otherEventWithType:NSEventTypeSystemDefined
                                                location:NSZeroPoint
                                           modifierFlags:(NSEventModifierFlags)(state << 8)
                                               timestamp:0
                                            windowNumber:0
                                                 context:nil
                                                 subtype:8
                                                   data1:(NSInteger)type << 16 | state << 8
                                                   data2:-1];
            if (event.CGEvent) CGEventPost(kCGHIDEventTap, event.CGEvent);
        }
    }
}

void mac_keys_open_app(const uint8_t *path, uint64_t length) {
    @autoreleasepool {
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:mac_text(path, length)]];
    }
}

/// The key code of the Spotlight shortcut in bits 0 to 15, and its event
/// flags in bits 32 to 63. `MAC_NONE` when the user turned it off.
/// The settings of macOS keep it as symbolic hot key 64.
uint64_t mac_keys_spotlight(void) {
    @autoreleasepool {
        uint64_t standard = 49 | (uint64_t)kCGEventFlagMaskCommand << 32;
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:@"com.apple.symbolichotkeys"];
        NSDictionary *entry = [defaults dictionaryForKey:@"AppleSymbolicHotKeys"][@"64"];
        if (![entry isKindOfClass:NSDictionary.class]) return standard;
        if (![entry[@"enabled"] respondsToSelector:@selector(boolValue)] || ![entry[@"enabled"] boolValue]) return MAC_NONE;
        NSDictionary *value = entry[@"value"];
        if (![value isKindOfClass:NSDictionary.class]) return standard;
        NSArray *parameters = value[@"parameters"];
        if (![parameters isKindOfClass:NSArray.class] || parameters.count != 3) return standard;
        NSInteger code = [parameters[1] integerValue];
        if (code < 0 || code > UINT16_MAX) return standard;
        return (uint64_t)code | ([parameters[2] unsignedLongLongValue] & 0xFFFFFFFF) << 32;
    }
}

/// Presses the Start Dictation item in the menu of the app in front.
bool mac_keys_dictation(void) {
    @autoreleasepool {
        NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
        if (!app) return false;
        __block id item = nil;
        ax_walk_menu_bar(app.processIdentifier, ^(AXUIElementRef element, NSUInteger depth, BOOL *stop) {
            if (![ax_string(element, kAXTitleAttribute) hasPrefix:@"Start Dictation"]) return;
            item = (__bridge id)element;
            *stop = YES;
        });
        return item && AXUIElementPerformAction((__bridge AXUIElementRef)item, kAXPressAction) == kAXErrorSuccess;
    }
}

/// Runs a Shortcut of the Shortcuts app. Beeps when it does not run, for
/// example when the user has no Shortcut with this name.
void mac_keys_run_shortcut(const uint8_t *name, uint64_t length) {
    @autoreleasepool {
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/shortcuts"];
        task.arguments = @[@"run", mac_text(name, length)];
        task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        task.standardError = NSFileHandle.fileHandleWithNullDevice;
        task.terminationHandler = ^(NSTask *ended) {
            if (ended.terminationStatus != 0) dispatch_async(dispatch_get_main_queue(), ^{ NSBeep(); });
        };
        if (![task launchAndReturnError:nil]) NSBeep();
    }
}

/// Finds the frontmost window of another app at `point`, from the top left of
/// the main screen.
static bool window_at(CGPoint point, CGWindowID *window, pid_t *pid) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    for (NSDictionary *info in windows) {
        CGRect bounds;
        pid_t owner = [info[(id)kCGWindowOwnerPID] intValue];
        if ([info[(id)kCGWindowLayer] intValue] != 0 || owner == getpid()) continue;
        if (!CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)info[(id)kCGWindowBounds], &bounds)) continue;
        if (!CGRectContainsPoint(bounds, point)) continue;
        *window = [info[(id)kCGWindowNumber] unsignedIntValue];
        *pid = owner;
        return true;
    }
    return false;
}

/// Scrolls the window of another app at the point by pixels. The pointer is
/// on the keyboard, so the event goes to that app, and not to the window
/// under the pointer. False when no window is there.
bool mac_keys_scroll(int32_t vertical, int32_t horizontal, double x, double y) {
    @autoreleasepool {
        CGPoint point = CGPointMake(x, y);
        CGWindowID window = 0;
        pid_t pid = 0;
        if (!window_at(point, &window, &pid)) return false;
        CGEventRef event = CGEventCreateScrollWheelEvent2(
            event_source(), kCGScrollEventUnitPixel, 2, vertical, horizontal, 0);
        if (!event) return false;
        CGEventSetLocation(event, point);
        // Without flags, the scroll takes the modifiers that are down at the
        // OS, and a latched Shift turns it sideways.
        CGEventSetFlags(event, 0);
        CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointer, window);
        CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, window);
        CGEventPostToPid(pid, event);
        CFRelease(event);
        return true;
    }
}

/// The key settings of macOS: key repeat, press and hold, and Slow Keys.
uint64_t mac_keys_timing(void) {
    @autoreleasepool {
        NSUserDefaults *global = NSUserDefaults.standardUserDefaults;
        NSUserDefaults *access = [[NSUserDefaults alloc] initWithSuiteName:@"com.apple.universalaccess"];
        id hold = [global objectForKey:@"ApplePressAndHoldEnabled"];
        return mac_give_json(@{
            @"repeat_delay": @(NSEvent.keyRepeatDelay),
            @"repeat_interval": @(NSEvent.keyRepeatInterval),
            @"press_and_hold": @((BOOL)(!hold || [hold boolValue])),
            @"slow_keys": @([access boolForKey:@"slowKey"]),
            @"slow_key_ms": @(MAX(0, [access integerForKey:@"slowKeyDelay"])),
        });
    }
}
