// What the files of the native layer share: text in and out, the result
// buffer, and the event queue with its pipe.
#pragma once
#import <Foundation/Foundation.h>
#include <stdint.h>

/// The length that says "no value", as opposed to an empty text.
#define MAC_NONE UINT64_MAX

/// The UTF-8 argument of a call as a string. Bad UTF-8 gives an empty string.
NSString *mac_text(const uint8_t *bytes, uint64_t length);
/// `text` with U+FFFD for each half of a broken surrogate pair, so that it
/// always encodes. The length in UTF-16 units stays.
NSString *mac_valid(NSString *text);
/// `mac_valid`, or NSNull for nil. For a value of a JSON object.
id mac_value(NSString *text);

/// Keeps the answer of a call until `mac_result` takes it, and gives its
/// length in bytes. Main thread only.
uint64_t mac_give_data(NSData *data);
uint64_t mac_give_text(NSString *text);
uint64_t mac_give_json(id object);

/// Queues an event and wakes the app. Any thread can call it. An event that
/// `replaces` takes the place of the last event when that has the same kind.
void mac_emit(NSString *kind, NSDictionary *fields, BOOL replaces);

/// Tells the app that a speech starts the word at `range`.
void mac_emit_word(uint64_t speech, NSRange range);

/// A new number for a speech or a request. Any thread can call it.
uint64_t mac_next_id(void);

/// Reads the focused field again a moment from now.
void mac_focus_refresh_soon(void);
