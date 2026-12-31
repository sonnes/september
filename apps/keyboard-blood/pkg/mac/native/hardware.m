// Keys and clicks that do not come from the keyboard app. The Swift reference
// is OtherInputMonitor. It reads no character of a key.
#import "bridge.h"
#import <AppKit/AppKit.h>

static NSMutableArray *monitors;

static bool is_own(NSEvent *event) {
    return event.CGEvent && CGEventGetIntegerValueField(event.CGEvent, kCGEventSourceUnixProcessID) == getpid();
}

static bool is_other_input(NSEvent *event) {
    return !is_own(event) && !(event.type == NSEventTypeKeyDown && event.isARepeat);
}

/// The modifiers that the hardware holds, from the device bits of the flags:
/// Shift 1, Control 2, Option 4, Command 8. The keyboard posts only the
/// other flags, so a modifier that it holds has no bit here.
uint8_t mac_hardware_modifiers(uint64_t flags) {
    uint8_t held = 0;
    if (flags & (NX_DEVICELSHIFTKEYMASK | NX_DEVICERSHIFTKEYMASK)) held |= 1;
    if (flags & (NX_DEVICELCTLKEYMASK | NX_DEVICERCTLKEYMASK)) held |= 2;
    if (flags & (NX_DEVICELALTKEYMASK | NX_DEVICERALTKEYMASK)) held |= 4;
    if (flags & (NX_DEVICELCMDKEYMASK | NX_DEVICERCMDKEYMASK)) held |= 8;
    return held;
}

static void modifiers_changed(NSEvent *event) {
    if (is_own(event)) return;
    uint64_t flags = event.CGEvent ? CGEventGetFlags(event.CGEvent) : 0;
    mac_emit(@"modifiers", @{@"id": @(mac_hardware_modifiers(flags))}, YES);
}

static void pointer(NSString *kind, NSEvent *event, BOOL replaces) {
    if (!event.CGEvent) return;
    CGPoint point = CGEventGetLocation(event.CGEvent);
    mac_emit(kind, @{@"x": @(point.x), @"y": @(point.y)}, replaces);
}

/// The global monitors get only the events of other apps, and the local ones
/// the keys of our windows that take focus. A click on a key of the keyboard
/// reaches none, so it never uses up a latch. A click acts on the button up,
/// so that a Shift-drag keeps the modifier.
void mac_hardware_start(void) {
    @autoreleasepool {
        if (monitors) return;
        monitors = [NSMutableArray array];
        void (^add)(id) = ^(id monitor) { if (monitor) [monitors addObject:monitor]; };
        NSEventMask input = NSEventMaskKeyDown | NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp | NSEventMaskOtherMouseUp;
        add([NSEvent addGlobalMonitorForEventsMatchingMask:input handler:^(NSEvent *event) {
            if (!is_other_input(event)) return;
            mac_emit(@"input", nil, YES);
            if (event.type == NSEventTypeLeftMouseUp) pointer(@"clicked", event, NO);
        }]);
        add([NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskMouseMoved handler:^(NSEvent *event) {
            pointer(@"moved", event, YES);
        }]);
        add([NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged handler:^(NSEvent *event) {
            modifiers_changed(event);
        }]);
        add([NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^(NSEvent *event) {
            if (is_other_input(event)) mac_emit(@"input", nil, YES);
            return event;
        }]);
        add([NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged handler:^(NSEvent *event) {
            modifiers_changed(event);
            return event;
        }]);
    }
}

void mac_hardware_stop(void) {
    @autoreleasepool {
        for (id monitor in monitors) [NSEvent removeMonitor:monitor];
        monitors = nil;
    }
}
