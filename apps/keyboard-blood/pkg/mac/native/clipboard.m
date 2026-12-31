// The general clipboard. The Swift reference is SystemPasteboard.
#import "bridge.h"
#import <AppKit/AppKit.h>

int64_t mac_clipboard_changes(void) {
    @autoreleasepool { return NSPasteboard.generalPasteboard.changeCount; }
}

uint64_t mac_clipboard_types(void) {
    @autoreleasepool { return mac_give_json(NSPasteboard.generalPasteboard.types ?: @[]); }
}

uint64_t mac_clipboard_text(void) {
    @autoreleasepool {
        NSString *text = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
        return text ? mac_give_text(text) : MAC_NONE;
    }
}

void mac_clipboard_write(const uint8_t *text, uint64_t length) {
    @autoreleasepool {
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:mac_text(text, length) forType:NSPasteboardTypeString];
    }
}
