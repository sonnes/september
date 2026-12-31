// The Swift references are FocusedField and InputClient.
#import "field.h"
#import "bridge.h"

NSRange field_window(NSUInteger count, NSRange selection, NSUInteger radius) {
    NSUInteger start = selection.location > radius ? selection.location - radius : 0;
    if (start > count) start = count;
    return NSMakeRange(start, MIN(count - start, selection.length + 2 * radius));
}

static NSString *without_spacers(NSString *text) {
    return [text stringByReplacingOccurrencesOfString:@"\uFEFF" withString:@"" options:NSLiteralSearch
                                                range:NSMakeRange(0, text.length)];
}

NSDictionary *field_joined(NSString *before, NSString *selected, NSString *after) {
    before = without_spacers(before);
    selected = without_spacers(selected);
    NSString *text = [[before stringByAppendingString:selected] stringByAppendingString:without_spacers(after)];
    return @{@"text": mac_valid(text), @"start": @(before.length), @"length": @(selected.length)};
}

/// The offset, or the one before it when it is inside a surrogate pair.
static NSUInteger aligned(NSString *text, NSUInteger offset) {
    BOOL splits = offset > 0 && offset < text.length
        && CFStringIsSurrogateLowCharacter([text characterAtIndex:offset]);
    return splits ? offset - 1 : offset;
}

NSDictionary *field_cleaned(NSString *text, NSRange selection) {
    NSUInteger count = text.length, start = count, length = 0;
    if (selection.location != NSNotFound) {
        start = MIN(selection.location, count);
        length = selection.length == NSNotFound ? 0 : MIN(selection.length, count - start);
    }
    NSUInteger from = aligned(text, start), to = aligned(text, start + length);
    return field_joined([text substringToIndex:from], [text substringWithRange:NSMakeRange(from, to - from)],
                        [text substringFromIndex:to]);
}

NSDictionary *field_snapshot(id<FieldClient> client) {
    NSRange selection = client.selection;
    NSInteger length = client.length;
    // System Settings and some web views give INT32_MAX with no text.
    if (selection.location == NSNotFound || selection.length == NSNotFound || length < 0 || length >= INT32_MAX) {
        return nil;
    }
    NSRange range;
    if (length > (NSInteger)FieldWindowThreshold) {
        NSUInteger at = MIN(selection.location, (NSUInteger)length);
        range = field_window(length, NSMakeRange(at, MIN(selection.length, length - at)), FieldWindowRadius);
    } else if (length > 0) {
        range = NSMakeRange(0, length);
    } else {
        // With no length, 100 characters on each side of the caret.
        NSUInteger before = MIN(selection.location, 100u);
        range = NSMakeRange(selection.location - before, before + MIN(selection.length, 100u) + 100);
    }
    NSRange actual = NSMakeRange(NSNotFound, 0);
    NSString *text = [client textIn:range actual:&actual];
    if (!text) {
        return length == 0 && selection.location == 0
            ? @{@"text": @"", @"start": @0, @"length": @(selection.length)} : nil;
    }
    if (actual.location == NSNotFound || actual.location > selection.location) return nil;
    // The password dialog of macOS gives NUL characters.
    if ([text rangeOfString:@"\0" options:NSLiteralSearch].location != NSNotFound) return nil;
    return @{
        @"text": mac_valid(text),
        @"start": @(selection.location - actual.location),
        @"length": @(selection.length),
    };
}

bool field_replace(id<FieldClient> client, NSString *typed, NSString *text) {
    if (!client) return false;
    NSRange caret = client.selection;
    if (caret.location == NSNotFound || caret.length != 0 || caret.location < typed.length) return false;
    NSRange range = NSMakeRange(caret.location - typed.length, typed.length);
    if (typed.length > 0) {
        NSRange actual;
        if (![[client textIn:range actual:&actual] isEqual:typed]) return false;
    }
    [client insert:text replacing:range];
    return true;
}

// MARK: - Checks of the rules, with a client in memory

@interface MemoryFieldClient : NSObject <FieldClient>
@property NSMutableString *text;
@property NSRange selected;
@property NSInteger reported;
@property NSRange answered;
@end

@implementation MemoryFieldClient
- (NSRange)selection { return self.selected; }
- (NSInteger)length { return self.reported; }
- (NSString *)textIn:(NSRange)range actual:(NSRange *)actual {
    NSUInteger start = MIN(range.location, self.text.length);
    NSUInteger end = MIN(NSMaxRange(range), self.text.length);
    *actual = self.answered.location == 0 && self.answered.length == 0
        ? NSMakeRange(start, end - start) : self.answered;
    return [self.text substringWithRange:NSMakeRange(start, end - start)];
}
- (void)insert:(NSString *)text replacing:(NSRange)range {
    [self.text replaceCharactersInRange:range withString:text];
    self.selected = NSMakeRange(range.location + text.length, 0);
}
@end

static NSUInteger offset(int64_t value) {
    return value < 0 ? NSNotFound : (NSUInteger)value;
}

uint64_t mac_field_clean(const uint8_t *text, uint64_t size, int64_t start, uint64_t length) {
    @autoreleasepool {
        return mac_give_json(field_cleaned(mac_text(text, size), NSMakeRange(offset(start), length)));
    }
}

uint64_t mac_field_join(
    const uint8_t *before, uint64_t before_size, const uint8_t *selected, uint64_t selected_size,
    const uint8_t *after, uint64_t after_size
) {
    @autoreleasepool {
        return mac_give_json(field_joined(
            mac_text(before, before_size), mac_text(selected, selected_size), mac_text(after, after_size)));
    }
}

/// The window start in the high half and its length in the low half.
uint64_t mac_field_window(uint64_t count, uint64_t start, uint64_t length) {
    NSRange window = field_window(count, NSMakeRange(start, length), FieldWindowRadius);
    return (uint64_t)window.location << 32 | window.length;
}

/// The snapshot of a client in memory. A negative offset is NSNotFound.
/// `answered` is the start that the client says it read from, or 0.
uint64_t mac_field_snapshot(
    const uint8_t *text, uint64_t size, int64_t start, int64_t length, int64_t reported, int64_t answered
) {
    @autoreleasepool {
        MemoryFieldClient *client = [MemoryFieldClient new];
        client.text = [mac_text(text, size) mutableCopy];
        client.selected = NSMakeRange(offset(start), offset(length));
        client.reported = reported;
        client.answered = NSMakeRange(offset(answered), 0);
        return mac_give_json(field_snapshot(client));
    }
}

/// The text of a client in memory after a replace, or none when it refuses.
uint64_t mac_field_replace(
    const uint8_t *text, uint64_t size, const uint8_t *typed, uint64_t typed_size,
    const uint8_t *with, uint64_t with_size
) {
    @autoreleasepool {
        MemoryFieldClient *client = [MemoryFieldClient new];
        client.text = [mac_text(text, size) mutableCopy];
        client.selected = NSMakeRange(client.text.length, 0);
        if (!field_replace(client, mac_text(typed, typed_size), mac_text(with, with_size))) return MAC_NONE;
        return mac_give_text(client.text);
    }
}
