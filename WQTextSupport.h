//
//  WQTextSupport.h
//  WQ Files
//
//  Pure text helpers (no UIKit), so they can be tested.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// The length of `data` without a UTF-8 character cut off at its end: a
// preview cut at a fixed byte count can end inside a multi-byte character,
// and the whole prefix then fails to decode. Only an incomplete sequence at
// the very end is dropped; invalid bytes anywhere else still fail decoding.
static inline NSUInteger WQUTF8CompletePrefixLength(NSData *data)
{
    const uint8_t *bytes = data.bytes;
    NSUInteger length = data.length, trailing = 0;
    while (trailing < 3 && trailing < length && (bytes[length - 1 - trailing] & 0xC0) == 0x80) trailing++;
    if (trailing == length) return length;   // only continuation bytes: not ours to judge
    uint8_t lead = bytes[length - 1 - trailing];
    NSUInteger needed = (lead & 0x80) == 0x00 ? 1 : (lead & 0xE0) == 0xC0 ? 2 : (lead & 0xF0) == 0xE0 ? 3 : (lead & 0xF8) == 0xF0 ? 4 : 0;
    if (needed == 0 || trailing + 1 >= needed) return length;   // invalid lead (the decoder says so) or complete
    return length - 1 - trailing;
}

// `data` cut to at most `limit` bytes, never inside a UTF-8 character.
static inline NSData *WQUTF8Prefix(NSData *data, NSUInteger limit)
{
    if (data.length <= limit) return data;
    NSData *cut = [data subdataWithRange:NSMakeRange(0, limit)];
    return [cut subdataWithRange:NSMakeRange(0, WQUTF8CompletePrefixLength(cut))];
}

// Where each line of `text` starts: uint32_t UTF-16 offsets in ascending order,
// always at least one (0). A line ends at \n, \r\n or a lone \r, as in code
// editors; a text ending in a line break has an empty last line.
static inline NSData *WQLineStarts(NSString *text)
{
    uint32_t zero = 0;
    NSMutableData *starts = [NSMutableData dataWithBytes:&zero length:sizeof zero];
    unichar buffer[4096];
    NSUInteger length = MIN(text.length, (NSUInteger)UINT32_MAX);
    BOOL afterReturn = NO;
    for (NSUInteger at = 0; at < length;) {
        NSUInteger count = MIN(length - at, sizeof buffer / sizeof *buffer);
        [text getCharacters:buffer range:NSMakeRange(at, count)];
        for (NSUInteger i = 0; i < count; i++) {
            unichar c = buffer[i];
            uint32_t next = (uint32_t)(at + i + 1);
            if (c == '\n' && afterReturn) ((uint32_t *)starts.mutableBytes)[starts.length / sizeof next - 1] = next;
            else if (c == '\n' || c == '\r') [starts appendBytes:&next length:sizeof next];
            afterReturn = c == '\r';
        }
        at += count;
    }
    return starts;
}

// The index (from 0) of the line that contains `offset`.
static inline NSUInteger WQLineIndexAt(NSData *starts, NSUInteger offset)
{
    const uint32_t *start = starts.bytes;
    NSUInteger low = 0, high = starts.length / sizeof *start;
    while (high - low > 1) {
        NSUInteger middle = low + (high - low) / 2;
        if (start[middle] <= offset) low = middle; else high = middle;
    }
    return low;
}

NS_ASSUME_NONNULL_END
