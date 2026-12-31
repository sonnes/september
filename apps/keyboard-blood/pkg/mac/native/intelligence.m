// Sentence predictions from the on-device model of Apple Intelligence. The
// model has only a Swift interface, so `swift/Intelligence.swift` calls it.
#import "bridge.h"

extern int32_t mac_swift_availability(void);
extern void mac_swift_predict(
    uint64_t number, const char *instructions, const char *prompt, int32_t count,
    void (*done)(uint64_t number, const char *json));
extern void mac_swift_cancel(uint64_t number);

/// The answers that the app has not taken. Main thread only.
static NSMutableDictionary<NSNumber *, NSData *> *answers;
static NSMutableSet<NSNumber *> *waiting;

/// The model calls this on a thread of its own. `json` is null when the model
/// gave no answer.
static void answered(uint64_t number, const char *json) {
    NSData *answer = json ? [NSData dataWithBytes:json length:strlen(json)] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![waiting containsObject:@(number)]) return;
        [waiting removeObject:@(number)];
        if (answer) answers[@(number)] = answer;
        mac_emit(@"predictions", @{@"id": @(number)}, NO);
    });
}

/// 0 ready, 1 off, 2 the model is not ready, 3 no support.
int32_t mac_intelligence_availability(void) {
    return mac_swift_availability();
}

uint64_t mac_intelligence_predict(
    const uint8_t *instructions, uint64_t instructions_length, const uint8_t *prompt, uint64_t prompt_length,
    int32_t count
) {
    @autoreleasepool {
        if (!answers) {
            answers = [NSMutableDictionary dictionary];
            waiting = [NSMutableSet set];
        }
        uint64_t number = mac_next_id();
        [waiting addObject:@(number)];
        mac_swift_predict(
            number, mac_text(instructions, instructions_length).UTF8String,
            mac_text(prompt, prompt_length).UTF8String, count, answered);
        return number;
    }
}

uint64_t mac_intelligence_take(uint64_t number) {
    @autoreleasepool {
        NSData *answer = answers[@(number)];
        [answers removeObjectForKey:@(number)];
        return mac_give_data(answer);
    }
}

void mac_intelligence_cancel(uint64_t number) {
    @autoreleasepool {
        [waiting removeObject:@(number)];
        [answers removeObjectForKey:@(number)];
        mac_swift_cancel(number);
    }
}
