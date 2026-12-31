// The pure rules of a field read. Offsets are UTF-16 units.
#pragma once
#import <Foundation/Foundation.h>

/// Reading a whole document for each key is slow. A field longer than this
/// is read as a window around the caret.
static const NSUInteger FieldWindowThreshold = 400;
static const NSUInteger FieldWindowRadius = 200;

/// The part of a field of `count` units to read around `selection`.
NSRange field_window(NSUInteger count, NSRange selection, NSUInteger radius);
/// The text without its U+FEFF spacers: `{text, start, length}`.
NSDictionary *field_joined(NSString *before, NSString *selected, NSString *after);
/// The same for a whole text. NSNotFound puts the caret at the end.
NSDictionary *field_cleaned(NSString *text, NSRange selection);

/// The text of a field through an input method.
@protocol FieldClient <NSObject>
- (NSRange)selection;
- (NSInteger)length;
- (NSString *)textIn:(NSRange)range actual:(NSRange *)actual;
- (void)insert:(NSString *)text replacing:(NSRange)range;
@end

/// `{text, start, length}` of a client, or nil when it has no usable text.
NSDictionary *field_snapshot(id<FieldClient> client);
/// Replaces `typed`, right before the caret, with `text`. It changes nothing
/// and gives false when the field does not hold `typed` there.
bool field_replace(id<FieldClient> client, NSString *typed, NSString *text);
