// The requests to ElevenLabs. The Swift reference is ElevenLabsClient. The
// key and the text go only to this host, and never to a log.
#import "bridge.h"

static NSString *const HOST = @"https://api.elevenlabs.io/";
/// Eleven v3 starts to speak late, so the wait is long.
static const NSTimeInterval TIMEOUT = 20;

/// The requests in progress and the replies that the app has not taken. Main
/// thread only.
static NSMutableDictionary<NSNumber *, NSURLSessionTask *> *tasks;
static NSMutableDictionary<NSNumber *, NSDictionary *> *replies;

/// Sends a GET, or a POST when there is a body. The path has no first slash.
uint64_t mac_elevenlabs_send(
    const uint8_t *path, uint64_t path_length, const uint8_t *key, uint64_t key_length,
    const uint8_t *body, uint64_t body_length
) {
    @autoreleasepool {
        if (!tasks) {
            tasks = [NSMutableDictionary dictionary];
            replies = [NSMutableDictionary dictionary];
        }
        NSNumber *number = @(mac_next_id());
        void (^finish)(NSInteger, NSData *) = ^(NSInteger status, NSData *data) {
            replies[number] = @{@"status": @(status), @"body": data ?: NSData.data};
            mac_emit(@"reply", @{@"id": number}, NO);
        };
        NSURL *url = [NSURL URLWithString:[HOST stringByAppendingString:mac_text(path, path_length)]];
        if (!url) {
            finish(0, nil);
            return number.unsignedLongLongValue;
        }
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
            cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:TIMEOUT];
        [request setValue:mac_text(key, key_length) forHTTPHeaderField:@"xi-api-key"];
        if (body_length > 0) {
            request.HTTPMethod = @"POST";
            [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
            request.HTTPBody = [NSData dataWithBytes:body length:body_length];
        }
        // An ephemeral session keeps no reply on the disk.
        static NSURLSession *session;
        if (!session) {
            session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
        }
        NSURLSessionTask *task = [session dataTaskWithRequest:request
            completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSInteger status = error ? 0 : ((NSHTTPURLResponse *)response).statusCode;
            dispatch_async(dispatch_get_main_queue(), ^{
                // A cancelled request has no task here, and gives no reply.
                if (!tasks[number]) return;
                [tasks removeObjectForKey:number];
                finish(status, error ? nil : data);
            });
        }];
        tasks[number] = task;
        [task resume];
        return number.unsignedLongLongValue;
    }
}

/// The reply of a request. Status 0 says that ElevenLabs did not answer.
uint64_t mac_elevenlabs_take(uint64_t number, int32_t *status) {
    @autoreleasepool {
        NSDictionary *reply = replies[@(number)];
        [replies removeObjectForKey:@(number)];
        *status = [reply[@"status"] intValue];
        return mac_give_data(reply[@"body"]);
    }
}

void mac_elevenlabs_cancel(uint64_t number) {
    @autoreleasepool {
        [tasks[@(number)] cancel];
        [tasks removeObjectForKey:@(number)];
        [replies removeObjectForKey:@(number)];
    }
}
