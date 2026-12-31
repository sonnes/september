#import "bridge.h"
#include <fcntl.h>
#include <stdatomic.h>
#include <unistd.h>

NSString *mac_text(const uint8_t *bytes, uint64_t length) {
    if (!bytes || length == 0) return @"";
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding] ?: @"";
}

NSString *mac_valid(NSString *text) {
    if ([text canBeConvertedToEncoding:NSUTF8StringEncoding]) return text;
    NSUInteger length = text.length;
    NSMutableData *units = [NSMutableData dataWithLength:length * sizeof(unichar)];
    unichar *unit = units.mutableBytes;
    [text getCharacters:unit range:NSMakeRange(0, length)];
    for (NSUInteger i = 0; i < length; i++) {
        if (CFStringIsSurrogateHighCharacter(unit[i]) && i + 1 < length
            && CFStringIsSurrogateLowCharacter(unit[i + 1])) {
            i++;
        } else if (unit[i] >= 0xD800 && unit[i] <= 0xDFFF) {
            unit[i] = 0xFFFD;
        }
    }
    return [NSString stringWithCharacters:unit length:length];
}

id mac_value(NSString *text) {
    return text ? mac_valid(text) : NSNull.null;
}

// MARK: - The result of a call

static NSMutableData *result;

uint64_t mac_give_data(NSData *data) {
    if (!data) return MAC_NONE;
    result = [data mutableCopy];
    return result.length;
}

uint64_t mac_give_text(NSString *text) {
    return mac_give_data([mac_valid(text) dataUsingEncoding:NSUTF8StringEncoding]);
}

uint64_t mac_give_json(id object) {
    if (!object) return MAC_NONE;
    return mac_give_data([NSJSONSerialization dataWithJSONObject:object options:0 error:nil]);
}

/// Copies the last answer into `out` and forgets it. The bytes can hold a
/// secret or the text of a field, so they do not stay in memory.
uint64_t mac_result(uint8_t *out, uint64_t capacity) {
    uint64_t length = MIN(result.length, capacity);
    if (length > 0) memcpy(out, result.bytes, length);
    if (result.length > 0) memset_s(result.mutableBytes, result.length, 0, result.length);
    result = nil;
    return length;
}

// MARK: - Events

static NSMutableArray<NSDictionary *> *queue;
static int wake_pipe[2] = {-1, -1};

/// The lock of the queue, which also opens the pipe on the first use.
static NSObject *queue_lock(void) {
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lock = [NSObject new];
        queue = [NSMutableArray array];
        if (pipe(wake_pipe) != 0) return;
        for (int i = 0; i < 2; i++) {
            fcntl(wake_pipe[i], F_SETFL, O_NONBLOCK);
            fcntl(wake_pipe[i], F_SETFD, FD_CLOEXEC);
        }
    });
    return lock;
}

void mac_emit(NSString *kind, NSDictionary *fields, BOOL replaces) {
    NSMutableDictionary *event = [NSMutableDictionary dictionaryWithDictionary:fields ?: @{}];
    event[@"kind"] = kind;
    @synchronized(queue_lock()) {
        if (replaces && [queue.lastObject[@"kind"] isEqual:kind]) {
            queue[queue.count - 1] = event;
            return;
        }
        [queue addObject:event];
        // One byte is enough for any number of events that wait.
        if (queue.count == 1) (void)write(wake_pipe[1], "e", 1);
    }
}

void mac_emit_word(uint64_t speech, NSRange range) {
    if (range.location == NSNotFound) return;
    mac_emit(@"word", @{@"id": @(speech), @"start": @(range.location), @"len": @(range.length)}, NO);
}

int32_t mac_events_fd(void) {
    @synchronized(queue_lock()) { return wake_pipe[0]; }
}

uint64_t mac_events_take(void) {
    @autoreleasepool {
        @synchronized(queue_lock()) {
            uint8_t bytes[16];
            while (read(wake_pipe[0], bytes, sizeof bytes) > 0) {}
            NSArray *events = [queue copy];
            [queue removeAllObjects];
            return mac_give_json(events);
        }
    }
}

/// Sends an event of `kind` from another thread after a time, as macOS does. A
/// test uses it to wake a loop that sleeps.
void mac_events_send_later(const uint8_t *kind, uint64_t length, uint64_t milliseconds) {
    @autoreleasepool {
        NSString *name = mac_text(kind, length);
        dispatch_after(
            dispatch_time(DISPATCH_TIME_NOW, (int64_t)(milliseconds * NSEC_PER_MSEC)),
            dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ mac_emit(name, nil, NO); });
    }
}

/// Runs the main run loop for a time, for a program with no loop of its own.
void mac_run_loop(double seconds) {
    @autoreleasepool {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
    }
}

uint64_t mac_next_id(void) {
    static atomic_uint_fast64_t last;
    return atomic_fetch_add(&last, 1) + 1;
}
