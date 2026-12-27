#ifndef WQ_APPS_IMPORT_SUPPORT_H
#define WQ_APPS_IMPORT_SUPPORT_H
#import <Foundation/Foundation.h>
#include <errno.h>

// Apps' import reads the selected item in place under the system's access
// scope. A copied document may already be readable without a scope. The
// accessor must consume the URL synchronously and must not retain that access.
static inline BOOL WQAppsCoordinatePickedImport(NSURL *url, NSError **error,
                                                void (^accessor)(NSURL *))
{
    if (!url.isFileURL || !accessor) {
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:EINVAL userInfo:nil];
        return NO;
    }
    BOOL scoped = [url startAccessingSecurityScopedResource];
    __block BOOL accessed = NO;
    NSError *coordinationError = nil;
    @try {
        [[NSFileCoordinator new] coordinateReadingItemAtURL:url options:NSFileCoordinatorReadingWithoutChanges
                                                      error:&coordinationError byAccessor:^(NSURL *readURL) {
            accessed = YES;
            accessor(readURL);
        }];
    } @finally {
        if (scoped) [url stopAccessingSecurityScopedResource];
    }
    if (!accessed || coordinationError) {
        if (error) *error = coordinationError ?: [NSError errorWithDomain:NSPOSIXErrorDomain code:EIO userInfo:nil];
        return NO;
    }
    return YES;
}
#endif
