// The app itself: the accessibility permission, the menu bar item, the
// appearance, and what Blood UI does not do for a window.
#import "bridge.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

// MARK: - Changes

@interface AppearanceObserver : NSObject
@end
@implementation AppearanceObserver
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    mac_emit(@"appearance", nil, YES);
}
@end

/// SIGTERM and SIGINT skip the normal end of the app. The app must release
/// the modifiers first, so they arrive as an event.
static void quit_on(int number) {
    static NSMutableArray *sources;
    if (!sources) sources = [NSMutableArray array];
    signal(number, SIG_IGN);
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, number, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(source, ^{ mac_emit(@"quit", nil, YES); });
    dispatch_resume(source);
    [sources addObject:source];
}

static __weak NSWindow *waiting;

static void became_active(void) {
    NSWindow *window = waiting;
    waiting = nil;
    if (window && (!NSApp.keyWindow || NSApp.keyWindow == window)) [window makeKeyAndOrderFront:nil];
    mac_emit(@"active", nil, YES);
}

void mac_app_start(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSApplication sharedApplication];
        static AppearanceObserver *appearance;
        appearance = [AppearanceObserver new];
        [NSApp addObserver:appearance forKeyPath:@"effectiveAppearance" options:0 context:NULL];
        NSNotificationCenter *app = NSNotificationCenter.defaultCenter;
        NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
        [app addObserverForName:NSApplicationDidBecomeActiveNotification object:nil queue:nil
                     usingBlock:^(NSNotification *note) { became_active(); }];
        // A window that closes does not take the focus later.
        [app addObserverForName:NSWindowWillCloseNotification object:nil queue:nil
                     usingBlock:^(NSNotification *note) { if (note.object == waiting) waiting = nil; }];
        [app addObserverForName:NSApplicationDidChangeScreenParametersNotification object:nil queue:nil
                     usingBlock:^(NSNotification *note) { mac_emit(@"screens", nil, YES); }];
        [workspace addObserverForName:NSWorkspaceDidWakeNotification object:nil queue:NSOperationQueue.mainQueue
                           usingBlock:^(NSNotification *note) { mac_emit(@"wake", nil, YES); }];
        [workspace addObserverForName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil
                                queue:NSOperationQueue.mainQueue
                           usingBlock:^(NSNotification *note) { mac_emit(@"appearance", nil, YES); }];
        quit_on(SIGTERM);
        quit_on(SIGINT);
    });
}

// MARK: - The permission and the appearance

bool mac_app_trusted(void) {
    return AXIsProcessTrusted();
}

bool mac_app_open(const uint8_t *address, uint64_t length) {
    @autoreleasepool {
        NSURL *url = [NSURL URLWithString:mac_text(address, length)];
        return url && [NSWorkspace.sharedWorkspace openURL:url];
    }
}

/// Shows the system prompt, which macOS shows only once, then opens the
/// Accessibility pane of System Settings.
void mac_app_ask_trust(void) {
    @autoreleasepool {
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge id)kAXTrustedCheckOptionPrompt: @YES});
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
            @"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
    }
}

bool mac_app_is_dark(void) {
    @autoreleasepool {
        NSAppearanceName name = [NSApplication.sharedApplication.effectiveAppearance
            bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
        return [name isEqual:NSAppearanceNameDarkAqua];
    }
}

bool mac_app_reduces_motion(void) {
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

// MARK: - The menu bar item

@interface MenuTarget : NSObject
@end
@implementation MenuTarget
- (void)choose:(NSMenuItem *)item {
    mac_emit(@"menu", @{@"id": @(item.tag)}, NO);
}
@end

/// The menu of a list of items, parents first, with the depth of each item. An
/// item with no title is a separator.
static NSMenu *menu_of(NSArray<NSDictionary *> *entries, id target) {
    NSMenu *root = [NSMenu new];
    NSMutableArray<NSMenu *> *menus = [NSMutableArray arrayWithObject:root];
    for (NSDictionary *entry in entries) {
        NSUInteger depth = MIN([entry[@"depth"] unsignedIntegerValue], menus.count);
        while (menus.count > depth + 1) [menus removeLastObject];
        if (menus.count < depth + 1) {
            NSMenu *submenu = [NSMenu new];
            menus.lastObject.itemArray.lastObject.submenu = submenu;
            [menus addObject:submenu];
        }
        menus.lastObject.autoenablesItems = NO;
        NSString *title = entry[@"title"];
        if (title.length == 0) {
            [menus.lastObject addItem:NSMenuItem.separatorItem];
            continue;
        }
        NSMenuItem *item = [menus.lastObject addItemWithTitle:title action:@selector(choose:) keyEquivalent:entry[@"key"]];
        item.target = target;
        item.tag = [entry[@"id"] integerValue];
        item.enabled = [entry[@"enabled"] boolValue];
        item.state = [entry[@"checked"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    }
    return root;
}

/// Shows the menu bar item with this SF Symbol and menu. `items` is JSON.
void mac_app_set_menu(
    const uint8_t *symbol, uint64_t symbol_length, const uint8_t *label, uint64_t label_length,
    const uint8_t *items, uint64_t length
) {
    @autoreleasepool {
        static NSStatusItem *status;
        static MenuTarget *target;
        if (!status) {
            [NSApplication sharedApplication];
            status = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
            target = [MenuTarget new];
        }
        status.button.image = [NSImage imageWithSystemSymbolName:mac_text(symbol, symbol_length)
                                        accessibilityDescription:mac_text(label, label_length)];
        NSData *json = [NSData dataWithBytes:items length:length];
        status.menu = menu_of([NSJSONSerialization JSONObjectWithData:json options:0 error:nil], target);
    }
}

// MARK: - Windows. The app names a window by its title.

static NSWindow *window_named(const uint8_t *title, uint64_t length) {
    NSString *name = mac_text(title, length);
    for (NSWindow *window in NSApp.windows) if ([window.title isEqual:name]) return window;
    return nil;
}

bool mac_app_set_shadow(const uint8_t *title, uint64_t length, bool shadow) {
    @autoreleasepool {
        NSWindow *window = window_named(title, length);
        window.hasShadow = shadow;
        [window invalidateShadow];
        return window != nil;
    }
}

bool mac_app_set_level(const uint8_t *title, uint64_t length, int32_t level) {
    @autoreleasepool {
        NSWindow *window = window_named(title, length);
        window.level = level;
        return window != nil;
    }
}

uint64_t mac_app_frame(const uint8_t *title, uint64_t length) {
    @autoreleasepool {
        NSWindow *window = window_named(title, length);
        if (!window) return MAC_NONE;
        NSRect frame = window.frame;
        return mac_give_json(@{
            @"x": @(frame.origin.x), @"y": @(frame.origin.y), @"w": @(frame.size.width), @"h": @(frame.size.height)});
    }
}

bool mac_app_set_frame(const uint8_t *title, uint64_t length, double x, double y, double w, double h, bool animated) {
    @autoreleasepool {
        NSWindow *window = window_named(title, length);
        [window setFrame:NSMakeRect(x, y, w, h) display:YES animate:animated];
        return window != nil;
    }
}

/// Brings a window to the front with the focus. macOS can refuse to activate
/// the app, for example after a press through accessibility. Then the window
/// shows on top, and takes the focus when the app becomes active.
bool mac_app_bring_to_front(const uint8_t *title, uint64_t length) {
    @autoreleasepool {
        NSWindow *window = window_named(title, length);
        if (!window) return false;
        [NSApp activate];
        if (NSApp.isActive) {
            waiting = nil;
            [window makeKeyAndOrderFront:nil];
        } else {
            [window orderFrontRegardless];
            waiting = window;
        }
        return true;
    }
}

bool mac_app_activate(int32_t pid) {
    @autoreleasepool {
        return [[NSRunningApplication runningApplicationWithProcessIdentifier:pid] activateWithOptions:0];
    }
}

// MARK: - The sleep of the app

/// The event that ends `mac_app_wait` when a pipe has a byte.
static const short WAKE = 0x6D63;

static void pipe_ready(CFFileDescriptorRef file, CFOptionFlags types, void *info) {
    NSEvent *wake = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0
                                      timestamp:0 windowNumber:0 context:nil subtype:WAKE data1:0 data2:0];
    [NSApp postEvent:wake atStart:NO];
}

/// Ends the next `mac_app_wait` when `pipe` has a byte. A watch ends when it
/// fires, so call this before each wait.
void mac_app_watch(int32_t pipe) {
    @autoreleasepool {
        static NSMutableDictionary<NSNumber *, id> *watches;
        if (!watches) watches = [NSMutableDictionary dictionary];
        if (pipe < 0) return;
        id watch = watches[@(pipe)];
        if (!watch) {
            watch = CFBridgingRelease(CFFileDescriptorCreate(NULL, pipe, false, pipe_ready, NULL));
            if (!watch) return;
            CFRunLoopSourceRef source = CFFileDescriptorCreateRunLoopSource(NULL, (__bridge CFFileDescriptorRef)watch, 0);
            CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
            CFRelease(source);
            watches[@(pipe)] = watch;
        }
        CFFileDescriptorEnableCallBacks((__bridge CFFileDescriptorRef)watch, kCFFileDescriptorReadCallBack);
    }
}

/// Sleeps until an event waits for a window, a watched pipe has a byte, or
/// the time is over. It is true when the event queue holds an event.
bool mac_app_wait(double seconds) {
    @autoreleasepool {
        NSEvent *event = [NSApplication.sharedApplication nextEventMatchingMask:NSEventMaskAny
                                            untilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]
                                               inMode:NSDefaultRunLoopMode dequeue:NO];
        if (event.type != NSEventTypeApplicationDefined || event.subtype != WAKE) return event != nil;
        [NSApp nextEventMatchingMask:NSEventMaskApplicationDefined untilDate:NSDate.distantPast
                              inMode:NSDefaultRunLoopMode dequeue:YES];
        return false;
    }
}

/// Moves its window when the user drags it. The view moves the window itself,
/// so a panel that never becomes key moves too, and the app does not activate.
@interface GripView : NSView
@property NSPoint mouse;
@property NSPoint corner;
@property BOOL isDown;
@property BOOL moved;
@end

@implementation GripView

- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)isAccessibilityElement { return NO; }

- (void)mouseDown:(NSEvent *)event {
    self.mouse = [self.window convertPointToScreen:event.locationInWindow];
    self.corner = self.window.frame.origin;
    self.isDown = YES;
    self.moved = NO;
}

- (void)mouseDragged:(NSEvent *)event {
    if (!self.isDown) return;
    NSPoint mouse = [self.window convertPointToScreen:event.locationInWindow];
    self.moved = YES;
    [self.window setFrameOrigin:NSMakePoint(
        self.corner.x + mouse.x - self.mouse.x, self.corner.y + mouse.y - self.mouse.y)];
}

- (void)mouseUp:(NSEvent *)event {
    self.isDown = NO;
    if (self.moved) mac_emit(@"window_moved", @{@"title": mac_valid(self.window.title)}, NO);
}

@end

/// Lets the user drag the window by this part of its content. The rect counts
/// from the top left corner, as Blood UI does. A new grip replaces the old one.
bool mac_app_set_grip(const uint8_t *title, uint64_t length, double x, double y, double w, double h) {
    @autoreleasepool {
        NSView *content = window_named(title, length).contentView;
        if (!content) return false;
        GripView *grip = nil;
        for (NSView *view in content.subviews) if ([view isKindOfClass:GripView.class]) grip = (GripView *)view;
        if (!grip) {
            grip = [GripView new];
            [content addSubview:grip];
        }
        CGFloat height = content.bounds.size.height;
        grip.frame = NSMakeRect(x, content.isFlipped ? y : height - y - h, w, h);
        // The grip keeps its distance from the top when the panel grows.
        grip.autoresizingMask = content.isFlipped ? NSViewMaxYMargin : NSViewMinYMargin;
        return true;
    }
}
