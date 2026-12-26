#import <Foundation/Foundation.h>
#import "WQTextSupport.h"

static int failures;

#define WQCheck(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "FAIL %s:%d: %s\n", __func__, __LINE__, #condition); \
        failures++; \
    } \
} while (0)

static NSData *utf8(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }

static NSString *decoded(NSData *data) { return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]; }

int main(void)
{
    @autoreleasepool {
        // "a中😀": 1 + 3 + 4 bytes. Every cut decodes to the complete characters before it.
        NSData *text = utf8(@"a中😀");
        WQCheck(text.length == 8);
        NSArray<NSString *> *expected = @[@"", @"a", @"a", @"a", @"a中", @"a中", @"a中", @"a中", @"a中😀"];
        for (NSUInteger cut = 0; cut <= text.length; cut++) {
            NSData *prefix = WQUTF8Prefix(text, cut);
            WQCheck([decoded(prefix) isEqualToString:expected[cut]]);
        }
        // A plain cut inside 中 doesn't decode at all: what the viewer did before.
        WQCheck(decoded([text subdataWithRange:NSMakeRange(0, 3)]) == nil);
        // Invalid bytes before the end are kept, so the decoder still rejects them.
        const uint8_t bad[] = { 'a', 0xFF, 'b', 0xE4, 0xB8 };
        NSData *badData = [NSData dataWithBytes:bad length:sizeof bad];
        WQCheck(WQUTF8CompletePrefixLength(badData) == 3);
        WQCheck(decoded(WQUTF8Prefix(badData, 4)) == nil);
        const uint8_t stray[] = { 0x80, 0x80 };
        WQCheck(WQUTF8CompletePrefixLength([NSData dataWithBytes:stray length:2]) == 2);
        WQCheck(WQUTF8CompletePrefixLength([NSData data]) == 0);
        WQCheck(WQUTF8Prefix(text, 100) == text);
        // Line numbers (#148).
        NSArray<NSNumber *> *(^starts)(NSString *) = ^(NSString *s) {
            NSData *data = WQLineStarts(s);
            NSMutableArray *all = [NSMutableArray new];
            for (NSUInteger i = 0; i < data.length / sizeof(uint32_t); i++) [all addObject:@(((const uint32_t *)data.bytes)[i])];
            return all;
        };
        WQCheck([starts(@"") isEqual:@[@0]]);
        WQCheck([starts(@"one") isEqual:@[@0]]);
        WQCheck([starts(@"a\nb\n") isEqual:(@[@0, @2, @4])]);
        WQCheck([starts(@"a\r\nb\rc\n\nd") isEqual:(@[@0, @3, @5, @7, @8])]);
        WQCheck([starts(@"\r\r\n\n") isEqual:(@[@0, @1, @3, @4])]);
        WQCheck([starts(@"中😀\nx") isEqual:(@[@0, @4])]);
        // \r\n split between two chunks is still one line break.
        NSString *filler = [@"" stringByPaddingToLength:4095 withString:@"x" startingAtIndex:0];
        WQCheck([starts([filler stringByAppendingString:@"\r\ny"]) isEqual:(@[@0, @4097])]);
        NSData *lines = WQLineStarts(@"a\nbb\n\nc");   // 0, 2, 5, 6
        NSUInteger line[] = {0, 0, 1, 1, 1, 2, 3, 3};
        for (NSUInteger at = 0; at < 8; at++) WQCheck(WQLineIndexAt(lines, at) == line[at]);
    }
    if (failures) return 1;
    printf("PASS: UTF-8 preview cut and line starts\n");
    return 0;
}
