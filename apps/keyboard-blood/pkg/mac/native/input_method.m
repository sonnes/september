// The server of the input method and its active client. The Swift reference
// is InputMethod. Nothing here registers or selects an input source.
#import "input_method.h"
#import "bridge.h"
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <InputMethodKit/InputMethodKit.h>

/// An `IMKTextInput` client of another app.
@interface SeptemberInputClient : NSObject <FieldClient>
@property id<IMKTextInput, NSObject> client;
@end

@implementation SeptemberInputClient
- (NSRange)selection { return self.client.selectedRange; }
- (NSInteger)length { return self.client.length; }
- (NSString *)textIn:(NSRange)range actual:(NSRange *)actual {
    return [self.client stringFromRange:range actualRange:actual];
}
- (void)insert:(NSString *)text replacing:(NSRange)range {
    [self.client insertText:text replacementRange:range];
    // The Apple Accessibility Keyboard taps Control after an insert in these
    // apps, so that the inline prediction of macOS closes.
    NSSet *apps = [NSSet setWithArray:@[
        @"com.apple.MobileSMS", @"com.apple.mail", @"com.apple.Safari", @"com.apple.Notes",
        @"com.apple.Spotlight", @"com.apple.iCal", @"com.apple.Maps",
    ]];
    NSString *app = self.client.bundleIdentifier;
    if (!app || ![apps containsObject:app]) return;
    for (int down = 1; down >= 0; down--) {
        CGEventRef event = CGEventCreateKeyboardEvent(NULL, kVK_Control, down);
        if (!event) continue;
        CGEventPost(kCGSessionEventTap, event);
        CFRelease(event);
    }
}
@end

static SeptemberInputClient *active;
static __weak id active_controller;
static void (^on_change)(void);

static void set_active(SeptemberInputClient *client, id controller) {
    active = client;
    active_controller = controller;
    if (on_change) on_change();
}

/// InputMethodKit makes one controller for each client. The value of
/// `InputMethodServerControllerClass` in Info.plist must be this name.
@interface SeptemberBloodInputController : IMKInputController
@end

@implementation SeptemberBloodInputController
- (void)activateServer:(id)sender {
    if (![sender conformsToProtocol:@protocol(IMKTextInput)]) return;
    SeptemberInputClient *client = [SeptemberInputClient new];
    client.client = sender;
    set_active(client, self);
}
- (void)deactivateServer:(id)sender {
    // A late end of an earlier field must not clear the field after it.
    if (active_controller == self) set_active(nil, nil);
}
@end

id<FieldClient> input_client(NSString *bundle_id) {
    return bundle_id && [active.client.bundleIdentifier isEqual:bundle_id] ? active : nil;
}

void input_clients_changed(void (^block)(void)) {
    on_change = block;
}

/// Starts the server when this process is the installed copy of an app bundle
/// that names its connection. False in any other process.
bool mac_input_start(void) {
    @autoreleasepool {
        static IMKServer *server;
        if (server) return true;
        NSBundle *bundle = NSBundle.mainBundle;
        NSString *name = [bundle objectForInfoDictionaryKey:@"InputMethodConnectionName"];
        NSURL *folder = [NSFileManager.defaultManager.homeDirectoryForCurrentUser
            URLByAppendingPathComponent:@"Library/Input Methods" isDirectory:YES];
        BOOL installed = [bundle.bundleURL.URLByDeletingLastPathComponent.URLByStandardizingPath.path
            isEqual:folder.URLByStandardizingPath.path];
        if (!installed || !name || ![bundle.bundleURL.pathExtension isEqual:@"app"]) return false;
        server = [[IMKServer alloc] initWithName:name bundleIdentifier:bundle.bundleIdentifier];
        return server != nil;
    }
}

/// True when the user allowed the input source with this ID.
bool mac_input_enabled(const uint8_t *source, uint64_t length) {
    @autoreleasepool {
        NSDictionary *filter = @{(__bridge id)kTISPropertyInputSourceID: mac_text(source, length)};
        NSArray *sources = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)filter, true));
        if (sources.count == 0) return false;
        CFBooleanRef enabled = TISGetInputSourceProperty(
            (__bridge TISInputSourceRef)sources[0], kTISPropertyInputSourceIsEnabled);
        return enabled && CFBooleanGetValue(enabled);
    }
}

static id<FieldClient> front_client(void) {
    return input_client(NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier);
}

bool mac_input_active(void) {
    @autoreleasepool { return front_client() != nil; }
}

bool mac_input_replace(const uint8_t *typed, uint64_t typed_length, const uint8_t *text, uint64_t length) {
    @autoreleasepool {
        if (!field_replace(front_client(), mac_text(typed, typed_length), mac_text(text, length))) return false;
        mac_focus_refresh_soon();
        return true;
    }
}
