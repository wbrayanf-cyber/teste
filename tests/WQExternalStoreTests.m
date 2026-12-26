// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
#import "WQExternalStore.h"
#include <stdlib.h>

static void check(BOOL condition, NSString *why) {
    if (!condition) { NSLog(@"FAIL: %@", why); exit(1); }
}
int main(void) {
    @autoreleasepool {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *base = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
        check([fm createDirectoryAtURL:base withIntermediateDirectories:YES attributes:nil error:NULL], @"fixture root");
        NSURL *source = [base URLByAppendingPathComponent:@"sample.bin"];
        NSData *bytes = [@"original file bytes" dataUsingEncoding:NSUTF8StringEncoding];
        check([bytes writeToURL:source atomically:YES], @"fixture data");
        NSURL *root = [base URLByAppendingPathComponent:@"WQ External" isDirectory:YES];
        WQExternalStore *store = [[WQExternalStore alloc] initWithRoot:root];
        NSError *error = nil;
        check(WQExternalStore.categories.count == 5, @"five categories");
        check([store entriesForCategory:0 error:&error].count == 0 && !error, @"empty catalog");
        check([store importFile:source category:0 error:&error], @"import");
        check([store entriesForCategory:1 error:NULL].count == 0, @"category isolation");
        check(![store importFile:source category:0 error:NULL], @"duplicate refused");
        check([store setActive:YES name:@"sample.bin" category:0 error:&error], @"activate");
        check(![store removeInactiveFile:@"sample.bin" category:0 error:NULL], @"active file not deletable");
        WQExternalStore *reopened = [[WQExternalStore alloc] initWithRoot:root];
        NSDictionary *active = [reopened entriesForCategory:0 error:NULL].firstObject;
        check([active[@"active"] boolValue], @"disk-derived active status");
        check([[NSData dataWithContentsOfURL:active[@"url"]] isEqualToData:bytes], @"bytes preserved");
        check([reopened setActive:NO name:@"sample.bin" category:0 error:&error], @"deactivate");
        check(![[reopened entriesForCategory:0 error:NULL].firstObject[@"active"] boolValue], @"inactive after move back");
        check(![reopened setActive:YES name:@"../sample.bin" category:0 error:NULL], @"path escaped rejected");
        check([reopened removeInactiveFile:@"sample.bin" category:0 error:&error], @"delete inactive");
        check([reopened entriesForCategory:0 error:NULL].count == 0, @"removed from listing");
        check([[NSData dataWithContentsOfURL:source] isEqualToData:bytes], @"original left intact");
        check(![reopened importFile:source category:5 error:NULL], @"bad category rejected");
        NSURL *link = [base URLByAppendingPathComponent:@"link.bin"];
        check([fm createSymbolicLinkAtURL:link withDestinationURL:source error:NULL], @"symlink fixture");
        check(![reopened importFile:link category:0 error:NULL], @"symlink rejected");
        check([fm removeItemAtURL:base error:NULL], @"clean fixture");
        NSLog(@"WQExternalStoreTests: PASS");
    }
    return 0;
}
