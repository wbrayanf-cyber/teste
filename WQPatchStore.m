#import "WQPatchStore.h"
#import "WQPatchTarget.h"
#import "WQPatchPackage.h"
#import "WQLocalization.h"
#import <errno.h>
#import <fcntl.h>
#import <stdlib.h>
#import <string.h>
#import <sys/stat.h>
#import <unistd.h>

static BOOL patchError(NSError **error, NSString *message)
{
    if (error) *error = [NSError errorWithDomain:@"WQLocalPatches" code:1
                                       userInfo:@{NSLocalizedDescriptionKey: WQLocalized(message)}];
    return NO;
}

static BOOL patchPOSIX(NSError **error, int code)
{
    if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:nil];
    return NO;
}

static NSData *patchDataLimit(NSString *file, size_t limit, NSError **error)
{
    // Read one checked descriptor; never reopen the name after checking it.
    // This applies equally to raw inputs, package inputs and private records.
    int fd = open(file.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) { patchPOSIX(error, errno); return nil; }
    struct stat st;
    if (fstat(fd, &st) < 0) {
        int code = errno; close(fd); patchPOSIX(error, code); return nil;
    }
    if (!S_ISREG(st.st_mode) || st.st_nlink != 1 || st.st_size < 0 ||
        (unsigned long long)st.st_size > limit) {
        close(fd);
        patchError(error, limit == WQ_PATCH_MAX_BYTES ? @"Only regular files up to 64 MiB are supported." : @"Invalid or oversized patch package.");
        return nil;
    }
    size_t length = (size_t)st.st_size;
    uint8_t *bytes = malloc(length ? length : 1);
    if (!bytes) { close(fd); patchPOSIX(error, ENOMEM); return nil; }
    size_t done = 0;
    while (done < length) {
        ssize_t n = read(fd, bytes + done, length - done);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) {
            int code = n < 0 ? errno : EIO;
            free(bytes); close(fd); patchPOSIX(error, code); return nil;
        }
        done += (size_t)n;
    }
    uint8_t extra;
    ssize_t n;
    do { n = read(fd, &extra, 1); } while (n < 0 && errno == EINTR);
    struct stat after;
    BOOL stable = n == 0 && fstat(fd, &after) == 0 && after.st_size == st.st_size &&
        after.st_nlink == 1 && after.st_mtime == st.st_mtime && after.st_ctime == st.st_ctime;
    close(fd);
    if (!stable) { free(bytes); patchPOSIX(error, EBUSY); return nil; }
    return [NSData dataWithBytesNoCopy:bytes length:length freeWhenDone:YES];
}

static NSData *patchData(NSString *file, NSError **error)
{
    return patchDataLimit(file, WQ_PATCH_MAX_BYTES, error);
}

static NSData *targetData(int parent, const char *name, BOOL *missing, mode_t *mode, NSError **error)
{
    void *bytes; size_t length;
    int status = WQPatchRead(parent, name, &bytes, &length, mode);
    *missing = status == 1;
    if (status < 0) { patchPOSIX(error, errno); return nil; }
    if (status == 1) return nil;
    return [NSData dataWithBytesNoCopy:bytes length:length freeWhenDone:YES];
}

static BOOL safeDestination(NSString *path)
{
    if (![path isKindOfClass:NSString.class]) return NO;
    const char *utf8 = path.UTF8String;
    // Reject embedded NUL (the C validator otherwise sees only the prefix).
    return utf8 && strlen(utf8) == [path lengthOfBytesUsingEncoding:NSUTF8StringEncoding] &&
        WQPatchRelativePath(utf8);
}

static NSString *foldPath(NSString *path)
{
    return [[path precomposedStringWithCanonicalMapping] lowercaseStringWithLocale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
}

@implementation WQPatchStore {
    NSString *_home;
    NSString *_store;
}

- (instancetype)initWithHome:(NSString *)home
{
    if ((self = [super init])) {
        _home = [home copy];
        _store = [_home stringByAppendingPathComponent:@"Library/Application Support/WQLocalPatches"];
    }
    return self;
}

- (BOOL)ensureStore:(NSError **)error
{
    NSString *path = _home;
    for (NSString *component in @[@"Library", @"Application Support", @"WQLocalPatches"]) {
        path = [path stringByAppendingPathComponent:component];
        struct stat st;
        if (lstat(path.fileSystemRepresentation, &st) != 0) {
            if (errno != ENOENT) return patchPOSIX(error, errno);
            if (![NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:NO
                                                         attributes:@{NSFilePosixPermissions: @0700} error:error]) return NO;
            if (lstat(path.fileSystemRepresentation, &st) != 0) return patchPOSIX(error, errno);
        }
        if (!S_ISDIR(st.st_mode)) return patchError(error, @"Patch storage is not a regular directory.");
    }
    return YES;
}

- (NSString *)folder:(NSString *)identifier
{
    if (![identifier isKindOfClass:NSString.class] || ![[NSUUID alloc] initWithUUIDString:identifier]) return nil;
    return [_store stringByAppendingPathComponent:identifier];
}

- (NSMutableDictionary *)record:(NSString *)identifier error:(NSError **)error
{
    NSString *folder = [self folder:identifier];
    struct stat st;
    if (!folder || lstat(folder.fileSystemRepresentation, &st) || !S_ISDIR(st.st_mode)) {
        patchError(error, @"Patch record is missing or invalid."); return nil;
    }
    NSData *data = patchData([folder stringByAppendingPathComponent:@"record.plist"], error);
    if (!data) return nil;
    id entry = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListMutableContainers
                                                          format:NULL error:error];
    if (![entry isKindOfClass:NSMutableDictionary.class] ||
        ![entry[@"name"] isKindOfClass:NSString.class] || !safeDestination(entry[@"destination"]) ||
        ![entry[@"id"] isEqual:identifier] ||
        ![entry[@"state"] isKindOfClass:NSString.class] ||
        ![@[@"inactive", @"activating", @"active", @"deactivating"] containsObject:entry[@"state"]] ||
        (![entry[@"state"] isEqual:@"inactive"] &&
         (![entry[@"originalExists"] isKindOfClass:NSNumber.class] || ![entry[@"originalMode"] isKindOfClass:NSNumber.class]))) {
        patchError(error, @"Patch record is missing or invalid."); return nil;
    }
    return entry;
}

- (BOOL)save:(NSDictionary *)record inFolder:(NSString *)folder error:(NSError **)error
{
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:record format:NSPropertyListBinaryFormat_v1_0
                                                              options:0 error:error];
    return data && [data writeToFile:[folder stringByAppendingPathComponent:@"record.plist"]
                             options:NSDataWritingAtomic error:error];
}

// Resolve only operations interrupted between the journal and the atomic
// write. Unexpected content is never overwritten, and the backup is retained.
- (BOOL)settle:(NSMutableDictionary *)record error:(NSError **)error
{
    NSString *state = record[@"state"];
    BOOL activating = [state isEqual:@"activating"];
    if (!activating && ![state isEqual:@"deactivating"]) return YES;
    NSString *folder = [self folder:record[@"id"]];
    NSData *payload = patchData([folder stringByAppendingPathComponent:@"payload"], error);
    if (!payload) return NO;
    BOOL hadOriginal = [record[@"originalExists"] boolValue];
    NSData *original = hadOriginal ? patchData([folder stringByAppendingPathComponent:@"original"], error) : nil;
    if (hadOriginal && !original) return NO;
    char name[WQ_PATCH_NAME_SIZE];
    int parent = WQPatchOpenParent(_home.fileSystemRepresentation, [record[@"destination"] UTF8String], false, name);
    BOOL missing = NO; mode_t mode = 0; NSData *current = nil;
    if (parent < 0) {
        if (errno != ENOENT) return patchPOSIX(error, errno);
        missing = YES;
    } else {
        current = targetData(parent, name, &missing, &mode, error);
        close(parent);
        if (!current && !missing) return NO;
    }
    BOOL wasOriginal = hadOriginal ? [current isEqualToData:original] : missing;
    BOOL wasPatch = [current isEqualToData:payload];
    if (!wasOriginal && !wasPatch) return patchError(error, @"Destination changed outside Patches. Original backup was retained.");
    record[@"state"] = activating ? (wasPatch ? @"active" : @"inactive") : (wasOriginal ? @"inactive" : @"active");
    if (![self save:record inFolder:folder error:error]) { record[@"state"] = state; return NO; }
    if ([record[@"state"] isEqual:@"inactive"]) {
        [NSFileManager.defaultManager removeItemAtPath:[folder stringByAppendingPathComponent:@"original"] error:NULL];
    }
    return YES;
}

- (NSArray<NSDictionary *> *)entries:(NSError **)error
{
    if (![self ensureStore:error]) return nil;
    // Create the visible local destination root on the first visit. No file is written.
    char name[WQ_PATCH_NAME_SIZE];
    int root = WQPatchOpenParent(_home.fileSystemRepresentation, "placeholder", true, name);
    if (root < 0) { patchPOSIX(error, errno); return nil; }
    close(root);
    NSArray *children = [NSFileManager.defaultManager contentsOfDirectoryAtPath:_store error:error];
    if (!children) return nil;
    NSMutableArray *items = [NSMutableArray new];
    for (NSString *identifier in children) {
        if (![self folder:identifier]) {
            // Interrupted imports never published a UUID record. Only clean
            // our own staging names, and never follow symbolic links.
            if ([identifier hasPrefix:@"stage-"] && [[NSUUID alloc] initWithUUIDString:[identifier substringFromIndex:6]]) {
                NSString *stage = [_store stringByAppendingPathComponent:identifier];
                struct stat st;
                if (lstat(stage.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode))
                    [NSFileManager.defaultManager removeItemAtPath:stage error:NULL];
            }
            continue;
        }
        NSMutableDictionary *record = [self record:identifier error:error];
        if (!record) return nil;
        // If automatic recovery cannot decide safely, leave the operation
        // pending and allow the user to retry, without sacrificing a backup.
        [self settle:record error:NULL];
        [items addObject:record];
    }
    [items sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"destination"] localizedStandardCompare:b[@"destination"]];
    }];
    return items;
}

- (BOOL)importPayload:(NSData *)payload name:(NSString *)name destination:(NSString *)destination error:(NSError **)error
{
    if (!safeDestination(destination)) return patchError(error, @"Enter a relative destination file path without links or parent components.");
    NSArray *entries = [self entries:error];
    if (!entries) return NO;
    NSString *candidate = foldPath(destination);
    for (NSDictionary *entry in entries) {
        NSString *existing = foldPath(entry[@"destination"]);
        if ([candidate isEqual:existing] || [candidate hasPrefix:[existing stringByAppendingString:@"/"]] ||
            [existing hasPrefix:[candidate stringByAppendingString:@"/"]])
            return patchError(error, @"A patch already uses this destination.");
    }
    if (!payload || payload.length > WQ_PATCH_MAX_BYTES || !name.length) return patchError(error, @"Invalid or oversized patch package.");
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSString *stage = [_store stringByAppendingPathComponent:[@"stage-" stringByAppendingString:identifier]];
    if (![NSFileManager.defaultManager createDirectoryAtPath:stage withIntermediateDirectories:NO
                                                 attributes:@{NSFilePosixPermissions: @0700} error:error]) return NO;
    NSDictionary *record = @{@"name": name, @"destination": destination,
                             @"id": identifier, @"state": @"inactive"};
    BOOL ok = [payload writeToFile:[stage stringByAppendingPathComponent:@"payload"] options:NSDataWritingAtomic error:error] &&
              [self save:record inFolder:stage error:error] &&
              [NSFileManager.defaultManager moveItemAtPath:stage toPath:[self folder:identifier] error:error];
    if (!ok) [NSFileManager.defaultManager removeItemAtPath:stage error:NULL];
    return ok;
}

- (BOOL)importFile:(NSString *)source destination:(NSString *)destination error:(NSError **)error
{
    if (!safeDestination(destination)) return patchError(error, @"Enter a relative destination file path without links or parent components.");
    NSData *payload = patchData(source, error);
    return payload && [self importPayload:payload name:source.lastPathComponent destination:destination error:error];
}

- (BOOL)importPackage:(NSString *)source error:(NSError **)error
{
    NSData *data = patchDataLimit(source, WQ_PATCH_PACKAGE_MAX_BYTES, error);
    if (!data) return NO;
    WQPatchPackageView view;
    if (!WQPatchPackageDecode(data.bytes, data.length, &view))
        return patchError(error, @"Invalid or oversized patch package.");
    NSString *name = [NSString stringWithUTF8String:view.name];
    NSString *destination = [NSString stringWithUTF8String:view.destination];
    if (!name.length || !safeDestination(destination)) return patchError(error, @"Invalid or oversized patch package.");
    // Copy only the verified payload from the package.
    NSData *payload = [data subdataWithRange:NSMakeRange((NSUInteger)(view.payload - (const uint8_t *)data.bytes), view.payloadSize)];
    return [self importPayload:payload name:name destination:destination error:error];
}

- (BOOL)createPackageFromFile:(NSString *)source destination:(NSString *)destination toPath:(NSString *)output error:(NSError **)error
{
    if (!safeDestination(destination)) return patchError(error, @"Enter a relative destination file path without links or parent components.");
    NSData *payload = patchData(source, error);
    if (!payload) return NO;
    uint8_t *bytes = NULL; size_t length = 0;
    if (!WQPatchPackageEncode(source.lastPathComponent.UTF8String, destination.UTF8String, payload.bytes,
                              payload.length, &bytes, &length))
        return patchError(error, @"Invalid or oversized patch package.");
    NSData *package = [NSData dataWithBytesNoCopy:bytes length:length freeWhenDone:YES];
    return [package writeToFile:output options:NSDataWritingAtomic error:error];
}

- (BOOL)toggle:(NSString *)identifier expectedState:(NSString *)expectedState error:(NSError **)error
{
    if (![self ensureStore:error]) return NO;
    NSMutableDictionary *record = [self record:identifier error:error];
    if (!record) return NO;
    NSString *state = record[@"state"];
    if (![state isEqual:expectedState]) return patchError(error, @"Patch status changed. Please try again.");
    if ([state isEqual:@"activating"] || [state isEqual:@"deactivating"])
        return [self settle:record error:error];
    BOOL activate = [state isEqual:@"inactive"];
    NSString *folder = [self folder:identifier];
    NSData *payload = patchData([folder stringByAppendingPathComponent:@"payload"], error);
    if (!payload) return NO;
    char name[WQ_PATCH_NAME_SIZE];
    int parent = WQPatchOpenParent(_home.fileSystemRepresentation, [record[@"destination"] UTF8String], activate, name);
    if (parent < 0) return patchPOSIX(error, errno);
    BOOL missing = NO; mode_t mode = 0;
    NSData *current = targetData(parent, name, &missing, &mode, error);
    if (!current && !missing) { close(parent); return NO; }
    NSString *backup = [folder stringByAppendingPathComponent:@"original"];
    NSData *original = nil;
    BOOL hadOriginal = NO;
    mode_t originalMode = 0600;
    if (activate) {
        hadOriginal = !missing;
        original = current;
        if (hadOriginal) {
            originalMode = mode;
            if (![original writeToFile:backup options:NSDataWritingAtomic error:error]) { close(parent); return NO; }
        }
        record[@"originalExists"] = @(hadOriginal);
        record[@"originalMode"] = @(originalMode);
    } else {
        if (missing || ![current isEqualToData:payload]) {
            close(parent);
            return patchError(error, @"Destination changed outside Patches. Original backup was retained.");
        }
        hadOriginal = [record[@"originalExists"] boolValue];
        originalMode = (mode_t)[record[@"originalMode"] unsignedIntValue];
        original = hadOriginal ? patchData(backup, error) : nil;
        if (hadOriginal && !original) { close(parent); return NO; }
    }
    record[@"state"] = activate ? @"activating" : @"deactivating";
    // Persist the original and intent before touching the destination.
    if (![self save:record inFolder:folder error:error]) { close(parent); return NO; }
    int result = WQPatchCommit(parent, name, missing, current.bytes, current.length,
                               !activate && !hadOriginal,
                               activate ? payload.bytes : original.bytes,
                               activate ? payload.length : original.length, originalMode);
    int code = errno;
    close(parent);
    if (result < 0) {
        [self settle:record error:NULL];
        return patchPOSIX(error, code);
    }
    record[@"state"] = activate ? @"active" : @"inactive";
    if (![self save:record inFolder:folder error:error]) return NO;
    if (!activate) [NSFileManager.defaultManager removeItemAtPath:backup error:NULL];
    return YES;
}

- (BOOL)remove:(NSString *)identifier error:(NSError **)error
{
    if (![self ensureStore:error]) return NO;
    NSMutableDictionary *record = [self record:identifier error:error];
    if (!record || ![self settle:record error:error]) return NO;
    if (![record[@"state"] isEqual:@"inactive"]) return patchError(error, @"Deactivate the patch before deleting it.");
    return [NSFileManager.defaultManager removeItemAtPath:[self folder:identifier] error:error];
}
@end
