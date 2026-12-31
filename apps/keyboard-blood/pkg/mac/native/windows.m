// The menu bar and the focused window of another app, and the screens. The
// Swift references are MenuBarReader and AXWindowMover.
#import "ax.h"
#import "bridge.h"
#import <AppKit/AppKit.h>

/// A menu bar holds hundreds of items, so read it only when a suggestion
/// needs it.
uint64_t mac_windows_menu(int32_t pid) {
    @autoreleasepool {
        NSMutableArray *items = [NSMutableArray array];
        ax_walk_menu_bar(pid, ^(AXUIElementRef element, NSUInteger depth, BOOL *stop) {
            NSString *character = ax_string(element, kAXMenuItemCmdCharAttribute);
            NSNumber *code = ax_number(element, kAXMenuItemCmdVirtualKeyAttribute);
            if (code && (code.integerValue < 0 || code.integerValue > UINT16_MAX)) code = nil;
            BOOL has_keys = character.length > 0 || code;
            // Only an item with keys can be a suggestion, so only its state
            // is read.
            NSNumber *enabled = has_keys ? ax_number(element, kAXEnabledAttribute) : nil;
            NSInteger modifiers = has_keys ? ax_number(element, kAXMenuItemCmdModifiersAttribute).integerValue : 0;
            [items addObject:@{
                @"depth": @(depth),
                @"title": mac_value(ax_string(element, kAXTitleAttribute)),
                @"character": mac_value(has_keys ? character : nil),
                @"key_code": code ?: NSNull.null,
                @"modifiers": @(MAX(0, modifiers)),
                @"enabled": @((BOOL)(!enabled || enabled.boolValue)),
            }];
        });
        return mac_give_json(items);
    }
}

static NSDictionary *rect_value(NSRect rect) {
    return @{@"x": @(rect.origin.x), @"y": @(rect.origin.y), @"w": @(rect.size.width), @"h": @(rect.size.height)};
}

/// The rect in the other of the two coordinate systems. AppKit counts from
/// the bottom of the main screen, and accessibility from its top.
static NSRect flipped(NSRect rect) {
    rect.origin.y = NSMaxY(NSScreen.screens.firstObject.frame) - NSMaxY(rect);
    return rect;
}

/// The focused window of the app in front, or nil for our own app.
static id focused_window(void) {
    NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (!app || app.processIdentifier == getpid()) return nil;
    id element = CFBridgingRelease(AXUIElementCreateApplication(app.processIdentifier));
    return ax_element((__bridge AXUIElementRef)element, kAXFocusedWindowAttribute);
}

static bool read_value(AXUIElementRef window, CFStringRef attribute, AXValueType type, void *into) {
    id value = ax_value(window, attribute);
    return value && CFGetTypeID((__bridge CFTypeRef)value) == AXValueGetTypeID()
        && AXValueGetValue((__bridge AXValueRef)value, type, into);
}

static void write_value(AXUIElementRef window, CFStringRef attribute, AXValueType type, const void *from) {
    AXValueRef value = AXValueCreate(type, from);
    if (!value) return;
    AXUIElementSetAttributeValue(window, attribute, value);
    CFRelease(value);
}

static uint64_t give_frame(AXUIElementRef window) {
    NSRect rect;
    if (!read_value(window, kAXPositionAttribute, kAXValueTypeCGPoint, &rect.origin)) return MAC_NONE;
    if (!read_value(window, kAXSizeAttribute, kAXValueTypeCGSize, &rect.size)) return MAC_NONE;
    return mac_give_json(rect_value(flipped(rect)));
}

uint64_t mac_windows_frame(void) {
    @autoreleasepool {
        id window = focused_window();
        return window ? give_frame((__bridge AXUIElementRef)window) : MAC_NONE;
    }
}

uint64_t mac_windows_set_frame(double x, double y, double w, double h) {
    @autoreleasepool {
        id window = focused_window();
        if (!window) return MAC_NONE;
        AXUIElementRef element = (__bridge AXUIElementRef)window;
        NSRect rect = flipped(NSMakeRect(x, y, w, h));
        // The size first, so that the window fits at its new place, then the
        // size again, as a screen can limit the size before the move.
        write_value(element, kAXSizeAttribute, kAXValueTypeCGSize, &rect.size);
        write_value(element, kAXPositionAttribute, kAXValueTypeCGPoint, &rect.origin);
        write_value(element, kAXSizeAttribute, kAXValueTypeCGSize, &rect.size);
        return give_frame(element);
    }
}

uint64_t mac_windows_screens(void) {
    @autoreleasepool {
        NSMutableArray *screens = [NSMutableArray array];
        for (NSScreen *screen in NSScreen.screens) {
            [screens addObject:@{
                @"frame": rect_value(screen.frame),
                @"visible": rect_value(screen.visibleFrame),
                @"has_pointer": @(NSPointInRect(NSEvent.mouseLocation, screen.frame)),
            }];
        }
        return mac_give_json(screens);
    }
}
