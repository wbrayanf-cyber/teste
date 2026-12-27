#import "WQPatchStore.h"
#import "WQAppsImportSupport.h"
#import "WQDurableIO.h"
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

// Staged payloads, the safety copy and the recovery journal use the same
// durable write/sync primitives as Apps. Read-back comparison is also done
// by WQPatchCommit; a failed backup must never start a destination mutation.
static BOOL patchWriteVerified(NSData *data, NSString *path, NSError **error)
{
    if (!data) return patchPOSIX(error, EINVAL);
    int parent = open(path.stringByDeletingLastPathComponent.fileSystemRepresentation,
                      O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (parent < 0) return patchPOSIX(error, errno);
    char name[WQ_PATCH_NAME_SIZE];
    if (![path.lastPathComponent getFileSystemRepresentation:name maxLength:sizeof(name)]) {
        close(parent); return patchPOSIX(error, ENAMETOOLONG);
    }
    BOOL missing = NO; mode_t mode = 0;
    NSData *prior = targetData(parent, name, &missing, &mode, error);
    if (!prior && !missing) { close(parent); return NO; }
    int result = WQPatchCommit(parent, name, missing, prior.bytes, prior.length,
                               false, data.bytes, data.length, 0600);
    if (result == 0) result = WQDurableSync(parent, 0);
    int code = errno;
    close(parent);
    return result == 0 || patchPOSIX(error, code ?: EIO);
}

static BOOL safeDestination(NSString *path)
{
    if (![path isKindOfClass:NSString.class]) return NO;
    const char *utf8 = path.UTF8String;
    // Reject embedded NUL (the C validator otherwise sees only the prefix).
    return utf8 && strlen(utf8) == [path lengthOfBytesUsingEncoding:NSUTF8StringEncoding] &&
        WQPatchRelativePath(utf8);
}

static NSString *resolvedDestination(NSString *path, BOOL legacy)
{
    if (!safeDestination(path)) return nil;
    char resolved[WQ_PATCH_RESOLVED_PATH_SIZE];
    if (!WQPatchResolvePath(path.UTF8String, legacy, resolved)) return nil;
    return [NSString stringWithUTF8String:resolved];
}

// Treat Apple's /var alias as the same path, but never rewrite other
// path components or use a bookmark's path to infer app identity.
static NSString *canonicalAppPath(NSString *path)
{
    return [path isEqual:@"/var"] || [path hasPrefix:@"/var/"] ? [@"/private" stringByAppendingString:path] : path;
}

static NSString *relativeForAppGrant(NSString *dataRoot, NSString *destination, NSString *grant)
{
    if (![dataRoot isKindOfClass:NSString.class] || ![grant isKindOfClass:NSString.class] ||
        !safeDestination(destination)) return nil;
    dataRoot = canonicalAppPath(dataRoot);
    grant = canonicalAppPath(grant);
    const char *rootBytes = dataRoot.UTF8String, *grantBytes = grant.UTF8String;
    if (!rootBytes || !grantBytes ||
        strlen(rootBytes) != [dataRoot lengthOfBytesUsingEncoding:NSUTF8StringEncoding] ||
        strlen(grantBytes) != [grant lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) return nil;
    char relative[WQ_PATCH_RESOLVED_PATH_SIZE];
    if (!WQPatchRelativeUnderRoot(rootBytes, destination.UTF8String, grantBytes, relative)) return nil;
    return [NSString stringWithUTF8String:relative];
}

static NSString *recordDestination(NSDictionary *record)
{
    // A journal with no pathVersion was written before explicit Documents
    // paths existed. Never redirect its original backup or recovery.
    id version = record[@"pathVersion"];
    if ([version isEqual:@3]) {
        NSString *root = record[@"rootPath"], *path = record[@"destination"];
        if (![root isKindOfClass:NSString.class] || !root.isAbsolutePath ||
            !safeDestination(path) || ![record[@"rootBookmark"] isKindOfClass:NSData.class] ||
            ![record[@"rootDevice"] isKindOfClass:NSNumber.class] || ![record[@"rootInode"] isKindOfClass:NSNumber.class] ||
            ![record[@"parentDevice"] isKindOfClass:NSNumber.class] || ![record[@"parentInode"] isKindOfClass:NSNumber.class] ||
            ![record[@"appName"] isKindOfClass:NSString.class] || ![record[@"appID"] isKindOfClass:NSString.class]) return nil;
        if (record[@"appDataRoot"] || record[@"appDestination"]) {
            NSString *relative = relativeForAppGrant(record[@"appDataRoot"], record[@"appDestination"], root);
            if (!relative || ![relative isEqual:path]) return nil;
        }
        return [root stringByAppendingPathComponent:path];
    }
    if (version && ![version isEqual:@2]) return nil;
    return resolvedDestination(record[@"destination"], version == nil);
}

static NSString *foldPath(NSString *path)
{
    return [[path precomposedStringWithCanonicalMapping] lowercaseStringWithLocale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
}

@interface WQPatchStore ()
- (BOOL)importFile:(NSURL *)source package:(BOOL)package appName:(NSString *)appName appID:(NSString *)appID
          dataRoot:(NSString *)dataRoot directory:(NSURL *)directory destination:(NSString *)destination error:(NSError **)error;
@end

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
        ![entry[@"name"] isKindOfClass:NSString.class] || !recordDestination(entry) ||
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
    return data && patchWriteVerified(data, [folder stringByAppendingPathComponent:@"record.plist"], error);
}

// Only a real folder grant from Files (new or saved) can establish a binding.
// Neither the selected app's label nor an imported package is a permission grant.
- (BOOL)allowedRoot:(NSString *)root error:(NSError **)error
{
    NSString *home = _home.stringByResolvingSymlinksInPath;
    if (!root.length || [root isEqual:@"/"] || [root isEqual:home] ||
        [root hasPrefix:[home stringByAppendingString:@"/"]] ||
        [home hasPrefix:[root stringByAppendingString:@"/"]])
        return patchError(error, @"Select an external folder authorized by Files, not WQ's private storage.");
    return YES;
}

// The scope stays open for the entire coordinated operation, including backup
// and commit. A missing/stale permission or changed directory fails closed.
- (BOOL)withAuthorizedRoot:(NSURL *)url record:(NSMutableDictionary *)record binding:(BOOL)binding
                   operation:(BOOL (^)(int, const char *, NSError **))operation error:(NSError **)error
{
    if (!url.isFileURL || ![url startAccessingSecurityScopedResource])
        return patchError(error, @"Folder access is unavailable. Select a folder with write permission in Files. The backup was not changed.");
    __block BOOL ok = NO;
    __block NSError *operationError = nil;
    @try {
        NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
        NSError *coordinationError = nil;
        [coordinator coordinateWritingItemAtURL:url options:NSFileCoordinatorWritingForMerging error:&coordinationError byAccessor:^(NSURL *coordinatedURL) {
            @autoreleasepool {
                NSString *root = coordinatedURL.path.stringByResolvingSymlinksInPath;
                NSError *localError = nil;
                if (record[@"appDataRoot"]) {
                    root = canonicalAppPath(root);
                    NSString *relative = relativeForAppGrant(record[@"appDataRoot"], record[@"appDestination"], root);
                    // Refuse an unrelated grant or a provider redirect. The
                    // file displayed under Apps must be the actual destination.
                    if (!relative || ![canonicalAppPath(url.path) isEqual:root] ||
                        (!binding && ![relative isEqual:record[@"destination"]])) {
                        patchError(&localError, @"The authorized folder does not contain the exact app data destination.");
                        operationError = localError; return;
                    }
                    if (binding) record[@"destination"] = relative;
                }
                if (![self allowedRoot:root error:&localError]) { operationError = localError; return; }
                if (!binding && ![root isEqual:record[@"rootPath"]]) {
                    patchError(&localError, @"The authorized destination folder changed. The backup was retained."); operationError = localError; return;
                }
                int fd = open(root.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
                if (fd < 0) { patchPOSIX(&localError, errno); operationError = localError; return; }
                struct stat rootStat, parentStat;
                char name[WQ_PATCH_NAME_SIZE];
                int parent = -1;
                if (fstat(fd, &rootStat) < 0 || (parent = WQPatchOpenAuthorizedParent(fd, [record[@"destination"] UTF8String], name)) < 0 || fstat(parent, &parentStat) < 0) {
                    int code = errno; if (parent >= 0) close(parent); close(fd);
                    patchPOSIX(&localError, code); operationError = localError; return;
                }
                close(fd);
                if (binding) {
                    record[@"rootPath"] = root;
                    record[@"rootDevice"] = @((unsigned long long)rootStat.st_dev);
                    record[@"rootInode"] = @((unsigned long long)rootStat.st_ino);
                    record[@"parentDevice"] = @((unsigned long long)parentStat.st_dev);
                    record[@"parentInode"] = @((unsigned long long)parentStat.st_ino);
                    NSData *bookmark = [url bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:&localError];
                    if (bookmark) record[@"rootBookmark"] = bookmark;
                    else { close(parent); operationError = localError; return; }
                } else if ([record[@"rootDevice"] unsignedLongLongValue] != (unsigned long long)rootStat.st_dev ||
                           [record[@"rootInode"] unsignedLongLongValue] != (unsigned long long)rootStat.st_ino ||
                           [record[@"parentDevice"] unsignedLongLongValue] != (unsigned long long)parentStat.st_dev ||
                           [record[@"parentInode"] unsignedLongLongValue] != (unsigned long long)parentStat.st_ino) {
                    close(parent);
                    patchError(&localError, @"The authorized destination folder changed. The backup was retained."); operationError = localError; return;
                }
                ok = operation(parent, name, &localError);
                close(parent);
                operationError = localError;
            }
        }];
        if (!ok && !operationError) operationError = coordinationError;
    } @finally { [url stopAccessingSecurityScopedResource]; }
    if (!ok && error) {
        if (operationError) *error = operationError;
        else patchError(error, @"Folder access is unavailable. Select a folder with write permission in Files. The backup was not changed.");
    }
    return ok;
}

- (BOOL)withRecordTarget:(NSMutableDictionary *)record create:(BOOL)create
               operation:(BOOL (^)(int, const char *, NSError **))operation error:(NSError **)error
{
    if ([record[@"pathVersion"] isEqual:@3]) {
        BOOL stale = NO;
        NSURL *url = [NSURL URLByResolvingBookmarkData:record[@"rootBookmark"] options:NSURLBookmarkResolutionWithoutUI
                                      relativeToURL:nil bookmarkDataIsStale:&stale error:error];
        if (!url || stale) return patchError(error, @"Folder access is unavailable. Select a folder with write permission in Files. The backup was not changed.");
        return [self withAuthorizedRoot:url record:record binding:NO operation:operation error:error];
    }
    // Old journals must be restored exactly where they originally applied.
    char name[WQ_PATCH_NAME_SIZE];
    int parent = WQPatchOpenResolvedParent(_home.fileSystemRepresentation, recordDestination(record).UTF8String, create, name);
    if (parent < 0) return patchPOSIX(error, errno);
    BOOL ok = operation(parent, name, error);
    close(parent);
    return ok;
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
    __block BOOL missing = NO;
    __block NSData *current = nil;
    NSError *readError = nil;
    BOOL read = [self withRecordTarget:record create:NO operation:^BOOL(int parent, const char *name, NSError **inner) {
        mode_t mode = 0;
        BOOL absent = NO;
        current = targetData(parent, name, &absent, &mode, inner);
        missing = absent;
        return current != nil || missing;
    } error:&readError];
    if (!read) {
        if (![record[@"pathVersion"] isEqual:@3] && [readError.domain isEqual:NSPOSIXErrorDomain] && readError.code == ENOENT) missing = YES;
        else { if (error) *error = readError; return NO; }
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
        NSMutableDictionary *display = [record mutableCopy];
        display[@"resolvedDestination"] = recordDestination(record);
        [items addObject:display];
    }
    [items sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"resolvedDestination"] localizedStandardCompare:b[@"resolvedDestination"]];
    }];
    return items;
}

- (NSString *)absoluteDestinationForRecord:(NSDictionary *)record
{
    NSString *path = recordDestination(record);
    if (![record[@"pathVersion"] isEqual:@3]) path = [_home stringByAppendingPathComponent:path];
    return path.stringByResolvingSymlinksInPath;
}

- (BOOL)savePayload:(NSData *)payload record:(NSMutableDictionary *)record error:(NSError **)error
{
    NSArray *entries = [self entries:error];
    if (!entries) return NO;
    NSString *candidate = foldPath([self absoluteDestinationForRecord:record]);
    for (NSDictionary *entry in entries) {
        NSString *existing = foldPath([self absoluteDestinationForRecord:entry]);
        if ([candidate isEqual:existing] || [candidate hasPrefix:[existing stringByAppendingString:@"/"]] ||
            [existing hasPrefix:[candidate stringByAppendingString:@"/"]])
            return patchError(error, @"A patch already uses this destination.");
    }
    if (!payload || payload.length > WQ_PATCH_MAX_BYTES || ![record[@"name"] length]) return patchError(error, @"Invalid or oversized patch package.");
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSString *stage = [_store stringByAppendingPathComponent:[@"stage-" stringByAppendingString:identifier]];
    if (![NSFileManager.defaultManager createDirectoryAtPath:stage withIntermediateDirectories:NO
                                                 attributes:@{NSFilePosixPermissions: @0700} error:error]) return NO;
    record[@"id"] = identifier;
    record[@"state"] = @"inactive";
    BOOL ok = patchWriteVerified(payload, [stage stringByAppendingPathComponent:@"payload"], error) &&
              [self save:record inFolder:stage error:error] &&
              [NSFileManager.defaultManager moveItemAtPath:stage toPath:[self folder:identifier] error:error];
    if (!ok) { [NSFileManager.defaultManager removeItemAtPath:stage error:NULL]; return NO; }
    // Like Apps' backup publication, sync the parent after the stage becomes
    // visible. If that sync fails, leave the published record intact rather
    // than silently deleting or claiming that it cannot be recovered.
    int parent = open(_store.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (parent < 0) return patchPOSIX(error, errno);
    int synced = WQDurableSync(parent, 0);
    int code = errno;
    close(parent);
    return synced == 0 || patchPOSIX(error, code ?: EIO);
}

#if defined(WQ_PATCH_TESTING)
- (BOOL)importPayload:(NSData *)payload name:(NSString *)name destination:(NSString *)destination error:(NSError **)error
{
    if (!resolvedDestination(destination, NO)) return patchError(error, @"Choose a valid file path in WQ's own Documents folder. Protected folders are not supported.");
    return [self savePayload:payload record:[@{ @"name": name, @"destination": destination, @"pathVersion": @2 } mutableCopy] error:error];
}

- (BOOL)importFile:(NSString *)source destination:(NSString *)destination error:(NSError **)error
{
    if (!resolvedDestination(destination, NO)) return patchError(error, @"Choose a valid file path in WQ's own Documents folder. Protected folders are not supported.");
    NSData *payload = patchData(source, error);
    return payload && [self importPayload:payload name:source.lastPathComponent destination:destination error:error];
}

#endif

- (NSDictionary *)packageInfo:(NSString *)source error:(NSError **)error
{
    NSData *data = patchDataLimit(source, WQ_PATCH_PACKAGE_MAX_BYTES, error);
    if (!data) return nil;
    WQPatchPackageView view;
    if (!WQPatchPackageDecode(data.bytes, data.length, &view)) { patchError(error, @"Invalid or oversized patch package."); return nil; }
    NSString *name = [NSString stringWithUTF8String:view.name];
    NSString *destination = [NSString stringWithUTF8String:view.destination];
    if (!name.length || !safeDestination(destination)) { patchError(error, @"Invalid or oversized patch package."); return nil; }
    return @{@"name": name, @"destination": destination};
}

- (NSURL *)savedAuthorizationForAppID:(NSString *)appID dataRoot:(NSString *)dataRoot destination:(NSString *)destination
{
    if (!appID.length || !dataRoot.length || !safeDestination(destination)) return nil;
    for (NSDictionary *entry in [self entries:NULL]) {
        if (![entry[@"pathVersion"] isEqual:@3] || ![entry[@"appID"] isEqual:appID] ||
            (entry[@"appDataRoot"] && ![entry[@"appDataRoot"] isEqual:canonicalAppPath(dataRoot)]) ||
            !relativeForAppGrant(dataRoot, destination, entry[@"rootPath"])) continue;
        BOOL stale = NO;
        NSURL *url = [NSURL URLByResolvingBookmarkData:entry[@"rootBookmark"] options:NSURLBookmarkResolutionWithoutUI
             relativeToURL:nil bookmarkDataIsStale:&stale error:NULL];
        if (!url || stale) continue;
        // Prove the saved grant is still live, and its original directory
        // identity is unchanged. Do not synthesize a URL from an app path.
        BOOL live = [self withAuthorizedRoot:url record:[entry mutableCopy] binding:NO
            operation:^BOOL(__unused int parent, __unused const char *name, __unused NSError **error) { return YES; }
            error:NULL];
        if (live) return url;
    }
    return nil;
}

- (BOOL)importAuthorizedFile:(NSURL *)source package:(BOOL)package
                    appName:(NSString *)appName appID:(NSString *)appID
                  directory:(NSURL *)directory destination:(NSString *)destination error:(NSError **)error
{
    return [self importFile:source package:package appName:appName appID:appID dataRoot:nil directory:directory destination:destination error:error];
}

- (BOOL)importAppFile:(NSURL *)source package:(BOOL)package appName:(NSString *)appName appID:(NSString *)appID
            dataRoot:(NSString *)dataRoot directory:(NSURL *)directory destination:(NSString *)destination error:(NSError **)error
{
    if (!appID.length || !relativeForAppGrant(dataRoot, destination, canonicalAppPath(directory.path)))
        return patchError(error, @"The authorized folder does not contain the exact app data destination.");
    return [self importFile:source package:package appName:appName appID:appID dataRoot:canonicalAppPath(dataRoot) directory:directory destination:destination error:error];
}

- (BOOL)importFile:(NSURL *)source package:(BOOL)package
          appName:(NSString *)appName appID:(NSString *)appID dataRoot:(NSString *)dataRoot
        directory:(NSURL *)directory destination:(NSString *)destination error:(NSError **)error
{
    if (!appName.length || !safeDestination(destination)) return patchError(error, @"Enter a valid relative file path.");
    __block NSData *payload = nil;
    __block NSString *name = source.lastPathComponent;
    __block NSError *readError = nil;
    NSError *coordinationError = nil;
    // The source is consumed using Apps' actual coordinated import function.
    // Release its scope before coordinating the destination, avoiding nested
    // file-provider coordination or accidental use of the source as a target.
    BOOL coordinated = WQAppsCoordinatePickedImport(source, &coordinationError, ^(NSURL *readURL) {
        NSError *localError = nil;
        if (!package) {
            payload = patchData(readURL.path, &localError);
        } else {
            NSData *data = patchDataLimit(readURL.path, WQ_PATCH_PACKAGE_MAX_BYTES, &localError);
            if (data) {
                WQPatchPackageView view;
                if (!WQPatchPackageDecode(data.bytes, data.length, &view)) {
                    patchError(&localError, @"Invalid or oversized patch package.");
                } else {
                    name = [NSString stringWithUTF8String:view.name];
                    if (!name.length || ![NSString stringWithUTF8String:view.destination])
                        patchError(&localError, @"Invalid or oversized patch package.");
                    else payload = [data subdataWithRange:NSMakeRange((NSUInteger)(view.payload - (const uint8_t *)data.bytes), view.payloadSize)];
                }
            }
        }
        readError = localError;
    });
    if (!coordinated || !payload) {
        if (error) *error = readError ?: coordinationError ?: [NSError errorWithDomain:NSPOSIXErrorDomain code:EIO userInfo:nil];
        return NO;
    }
    NSMutableDictionary *record = [@{@"name": name, @"destination": destination, @"pathVersion": @3,
        @"appName": appName, @"appID": appID ?: @""} mutableCopy];
    if (dataRoot) {
        record[@"appDataRoot"] = dataRoot;
        record[@"appDestination"] = destination;
    }
    BOOL checked = [self withAuthorizedRoot:directory record:record binding:YES operation:^BOOL(int parent, const char *filename, NSError **inner) {
        BOOL missing = NO; mode_t mode = 0;
        NSData *current = targetData(parent, filename, &missing, &mode, inner);
        if (!current && !missing) return NO;
        if (WQPatchCheckWritable(parent, filename, missing) < 0) return patchPOSIX(inner, errno);
        return YES;
    } error:error];
    return checked && [self savePayload:payload record:record error:error];
}

#if defined(WQ_PATCH_TESTING)
- (BOOL)importPackage:(NSString *)source error:(NSError **)error
{
    NSData *data = patchDataLimit(source, WQ_PATCH_PACKAGE_MAX_BYTES, error);
    if (!data) return NO;
    WQPatchPackageView view;
    if (!WQPatchPackageDecode(data.bytes, data.length, &view))
        return patchError(error, @"Invalid or oversized patch package.");
    NSString *name = [NSString stringWithUTF8String:view.name];
    NSString *destination = [NSString stringWithUTF8String:view.destination];
    if (!name.length || !resolvedDestination(destination, NO)) return patchError(error, @"Invalid or oversized patch package.");
    // Copy only the verified payload from the package.
    NSData *payload = [data subdataWithRange:NSMakeRange((NSUInteger)(view.payload - (const uint8_t *)data.bytes), view.payloadSize)];
    return [self importPayload:payload name:name destination:destination error:error];
}

#endif

- (BOOL)createPackageFromFile:(NSString *)source destination:(NSString *)destination toPath:(NSString *)output error:(NSError **)error
{
    if (!safeDestination(destination)) return patchError(error, @"Enter a valid relative file path.");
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
    __block BOOL journaled = NO;
    BOOL ok = [self withRecordTarget:record create:activate operation:^BOOL(int parent, const char *name, NSError **inner) {
        BOOL missing = NO; mode_t mode = 0;
        NSData *current = targetData(parent, name, &missing, &mode, inner);
        if (!current && !missing) return NO;
        if (WQPatchCheckWritable(parent, name, missing) < 0) return patchPOSIX(inner, errno);
        NSString *backup = [folder stringByAppendingPathComponent:@"original"];
        NSData *original = nil;
        BOOL hadOriginal = NO;
        mode_t originalMode = 0600;
        if (activate) {
            hadOriginal = !missing;
            original = current;
            if (hadOriginal) {
                originalMode = mode;
                if (!patchWriteVerified(original, backup, inner)) return NO;
            }
            record[@"originalExists"] = @(hadOriginal);
            record[@"originalMode"] = @(originalMode);
        } else {
            if (missing || ![current isEqualToData:payload])
                return patchError(inner, @"Destination changed outside Patches. Original backup was retained.");
            hadOriginal = [record[@"originalExists"] boolValue];
            originalMode = (mode_t)[record[@"originalMode"] unsignedIntValue];
            original = hadOriginal ? patchData(backup, inner) : nil;
            if (hadOriginal && !original) return NO;
        }
        record[@"state"] = activate ? @"activating" : @"deactivating";
        if (![self save:record inFolder:folder error:inner]) return NO;
        journaled = YES;
        if (WQPatchCommit(parent, name, missing, current.bytes, current.length,
                           !activate && !hadOriginal, activate ? payload.bytes : original.bytes,
                           activate ? payload.length : original.length, originalMode) < 0) return patchPOSIX(inner, errno);
        record[@"state"] = activate ? @"active" : @"inactive";
        if (![self save:record inFolder:folder error:inner]) {
            record[@"state"] = activate ? @"activating" : @"deactivating";
            return NO;
        }
        if (!activate) [NSFileManager.defaultManager removeItemAtPath:backup error:NULL];
        return YES;
    } error:error];
    if (!ok && journaled) [self settle:record error:NULL];
    return ok;
}

- (BOOL)reauthorize:(NSString *)identifier directory:(NSURL *)directory error:(NSError **)error
{
    if (![self ensureStore:error]) return NO;
    NSMutableDictionary *record = [self record:identifier error:error];
    if (!record) return NO;
    if (![record[@"pathVersion"] isEqual:@3]) return patchError(error, @"Patch record is missing or invalid.");
    // Renew only the same root and parent, never transfer an active backup
    // to another directory or replace a directory that was reinstalled.
    return [self withAuthorizedRoot:directory record:record binding:NO operation:^BOOL(int parent, const char *name, NSError **inner) {
        BOOL missing = NO; mode_t mode = 0;
        NSData *current = targetData(parent, name, &missing, &mode, inner);
        if (!current && !missing) return NO;
        if (WQPatchCheckWritable(parent, name, missing) < 0) return patchPOSIX(inner, errno);
        NSData *bookmark = [directory bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:inner];
        if (!bookmark) return NO;
        record[@"rootBookmark"] = bookmark;
        return [self save:record inFolder:[self folder:identifier] error:inner];
    } error:error];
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
