// Word candidates and sentences. The Swift references are CandidateCompleter
// and SentenceHistory.
#import "bridge.h"
#import <AppKit/AppKit.h>
#import <NaturalLanguage/NaturalLanguage.h>

static NSInteger document(void) {
    static NSInteger tag;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ tag = [NSSpellChecker uniqueSpellDocumentTag]; });
    return tag;
}

/// The answers that the app has not taken. Main thread only.
static NSMutableDictionary<NSNumber *, NSArray *> *answers;

/// Asks for the words that the QuickType bar shows at `caret`, a UTF-16
/// offset. With an empty language, macOS finds the language.
uint64_t mac_language_candidates(
    const uint8_t *text, uint64_t length, uint64_t caret, const uint8_t *language, uint64_t language_length
) {
    @autoreleasepool {
        uint64_t number = mac_next_id();
        NSString *line = mac_text(text, length);
        NSString *code = mac_text(language, language_length);
        NSSpellChecker *checker = NSSpellChecker.sharedSpellChecker;
        checker.automaticallyIdentifiesLanguages = code.length == 0;
        if (code.length > 0) [checker setLanguage:code];
        [checker requestCandidatesForSelectedRange:NSMakeRange(MIN(caret, line.length), 0)
                                          inString:line
                                             types:NSTextCheckingAllTypes
                                           options:@{@"NSTextCheckingSuppressKeyEventDataKey": @YES}
                            inSpellDocumentWithTag:document()
                                 completionHandler:^(NSInteger sequence, NSArray<NSTextCheckingResult *> *results) {
            NSMutableArray *found = [NSMutableArray array];
            for (NSTextCheckingResult *result in results) {
                if (!result.replacementString) continue;
                BOOL ranged = result.range.location != NSNotFound && result.range.length != NSNotFound;
                [found addObject:@{
                    @"text": mac_valid(result.replacementString),
                    @"type": @((uint64_t)result.resultType),
                    @"range": ranged
                        ? @{@"start": @(result.range.location), @"len": @(result.range.length)} : NSNull.null,
                }];
            }
            // macOS calls this on a queue of its own.
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!answers) answers = [NSMutableDictionary dictionary];
                answers[@(number)] = found;
                mac_emit(@"candidates", @{@"id": @(number)}, NO);
            });
        }];
        return number;
    }
}

uint64_t mac_language_take(uint64_t number) {
    @autoreleasepool {
        NSArray *found = answers[@(number)];
        [answers removeObjectForKey:@(number)];
        return mac_give_json(found);
    }
}

/// Tells macOS what the user did with a candidate, so that it learns.
void mac_language_record(
    const uint8_t *word, uint64_t word_length, const uint8_t *typed, uint64_t typed_length, bool accepted
) {
    @autoreleasepool {
        [NSSpellChecker.sharedSpellChecker
            recordResponse:accepted ? NSCorrectionResponseAccepted : NSCorrectionResponseEdited
              toCorrection:mac_text(word, word_length)
                   forWord:mac_text(typed, typed_length)
                  language:nil
    inSpellDocumentWithTag:document()];
    }
}

uint64_t mac_language_sentences(const uint8_t *text, uint64_t length) {
    @autoreleasepool {
        NSString *whole = mac_text(text, length);
        NLTokenizer *tokenizer = [[NLTokenizer alloc] initWithUnit:NLTokenUnitSentence];
        tokenizer.string = whole;
        NSMutableArray *sentences = [NSMutableArray array];
        for (NSValue *range in [tokenizer tokensForRange:NSMakeRange(0, whole.length)]) {
            [sentences addObject:mac_valid([whole substringWithRange:range.rangeValue])];
        }
        return mac_give_json(sentences);
    }
}
