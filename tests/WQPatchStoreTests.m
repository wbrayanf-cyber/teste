#import <Foundation/Foundation.h>
#import "WQPatchStore.h"
#import "WQAppsImportSupport.h"

static int failures;
#define Check(condition) do { if (!(condition)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #condition); failures++; } } while (0)
static NSData *bytes(NSString *string) { return [string dataUsingEncoding:NSUTF8StringEncoding]; }

int main(void)
{
    @autoreleasepool {
        NSString *home = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *targets = [home stringByAppendingPathComponent:@"Documents/PatchTargets"];
        Check([fm createDirectoryAtPath:targets withIntermediateDirectories:YES attributes:nil error:NULL]);
        NSString *original = [targets stringByAppendingPathComponent:@"file"];
        NSString *source = [home stringByAppendingPathComponent:@"import.bin"];
        Check([bytes(@"original") writeToFile:original atomically:YES]);
        Check([bytes(@"patch") writeToFile:source atomically:YES]);
        // Both Apps and Patches consume the same coordinated import helper.
        __block BOOL sourceRead = NO;
        NSError *sourceError = nil;
        Check(WQAppsCoordinatePickedImport([NSURL fileURLWithPath:source], &sourceError, ^(NSURL *readURL) {
            sourceRead = [[NSData dataWithContentsOfURL:readURL] isEqual:bytes(@"patch")];
        }));
        Check(sourceRead && !sourceError);
        Check(!WQAppsCoordinatePickedImport([NSURL URLWithString:@"https://example.invalid/"], &sourceError, ^(__unused NSURL *readURL) {}));
        Check(sourceError != nil);
        WQPatchStore *store = [[WQPatchStore alloc] initWithHome:home];
        Check(![store importFile:source destination:@"../escape" error:NULL]);
        Check([store importFile:source destination:@"file" error:NULL]);
        Check(![store importFile:source destination:@"FILE" error:NULL]);
        NSArray *entries = [store entries:NULL];
        Check(entries.count == 1);
        NSString *identifier = entries.firstObject[@"id"];
        Check([store toggle:identifier expectedState:@"inactive" error:NULL]);
        Check([[NSData dataWithContentsOfFile:original] isEqual:bytes(@"patch")]);
        Check(![store remove:identifier error:NULL]);
        // Relaunch: active state and backup are still present.
        store = [[WQPatchStore alloc] initWithHome:home];
        Check([[[store entries:NULL].firstObject objectForKey:@"state"] isEqual:@"active"]);
        Check(![store toggle:identifier expectedState:@"inactive" error:NULL]);
        Check([bytes(@"other edit") writeToFile:original atomically:YES]);
        Check(![store toggle:identifier expectedState:@"active" error:NULL]);
        Check([[NSData dataWithContentsOfFile:original] isEqual:bytes(@"other edit")]);
        Check([bytes(@"patch") writeToFile:original atomically:YES]);
        Check([store toggle:identifier expectedState:@"active" error:NULL]);
        Check([[NSData dataWithContentsOfFile:original] isEqual:bytes(@"original")]);
        Check([store remove:identifier error:NULL]);
        Check([store importFile:source destination:@"new/fresh" error:NULL]);
        identifier = [store entries:NULL].firstObject[@"id"];
        Check([store toggle:identifier expectedState:@"inactive" error:NULL]);
        NSString *fresh = [targets stringByAppendingPathComponent:@"new/fresh"];
        Check([[NSData dataWithContentsOfFile:fresh] isEqual:bytes(@"patch")]);
        // Mimic a process killed after an atomic activation but before saving active.
        NSString *manifest = [home stringByAppendingPathComponent:
            [NSString stringWithFormat:@"Library/Application Support/WQLocalPatches/%@/record.plist", identifier]];
        NSMutableDictionary *record = [NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:manifest]
            options:NSPropertyListMutableContainers format:NULL error:NULL];
        record[@"state"] = @"activating";
        NSData *journal = [NSPropertyListSerialization dataWithPropertyList:record format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
        Check([journal writeToFile:manifest atomically:YES]);
        store = [[WQPatchStore alloc] initWithHome:home];
        Check([[[store entries:NULL].firstObject objectForKey:@"state"] isEqual:@"active"]);
        Check([store toggle:identifier expectedState:@"active" error:NULL]);
        Check(![fm fileExistsAtPath:fresh]);
        Check([store remove:identifier error:NULL]);
        Check([store entries:NULL].count == 0);
        // A package/raw file cannot create a new record without an explicit folder grant.
        NSError *authorizationError = nil;
        Check(![store importAuthorizedFile:[NSURL fileURLWithPath:source] package:NO appName:@"Example" appID:@"com.example.app"
            directory:[NSURL URLWithString:@"https://example.invalid/"] destination:@"data/config.bin" error:&authorizationError]);
        Check(authorizationError != nil);
        Check([store entries:NULL].count == 0);
        Check(![store importAuthorizedFile:[NSURL fileURLWithPath:source] package:NO appName:@"Example" appID:@"com.example.app"
            directory:[NSURL fileURLWithPath:home] destination:@"../outside.bin" error:NULL]);
        Check([store entries:NULL].count == 0);
        // A displayed app path is not a grant. A different root, even
        // with the same relative filename, must fail before publication.
        NSString *appRoot = [home stringByAppendingPathComponent:@"fixture-app"];
        NSURL *different = [NSURL fileURLWithPath:[home stringByAppendingPathComponent:@"fixture-app-other"]];
        Check(![store importAppFile:[NSURL fileURLWithPath:source] package:NO appName:@"Example" appID:@"com.example.app"
            dataRoot:appRoot directory:different destination:@"Documents/config.bin" error:NULL]);
        Check(![store importAppFile:[NSURL fileURLWithPath:source] package:NO appName:@"Example" appID:@"com.example.app"
            dataRoot:appRoot directory:[NSURL fileURLWithPath:appRoot] destination:@"Documents/config.bin" error:NULL]);
        Check([store savedAuthorizationForAppID:@"com.example.app" dataRoot:appRoot destination:@"Documents/config.bin"] == nil);
        Check([store entries:NULL].count == 0);
        // A self-contained package carries its payload and destination.
        NSString *package = [home stringByAppendingPathComponent:@"test.wqpatch"];
        Check(![store createPackageFromFile:source destination:@"../outside" toPath:package error:NULL]);
        Check([store createPackageFromFile:source destination:@"packages/config.bin" toPath:package error:NULL]);
        Check([store entries:NULL].count == 0); // exporting does not install
        Check([store importPackage:package error:NULL]);
        Check(![store importPackage:package error:NULL]); // duplicate destination
        NSDictionary *imported = [store entries:NULL].firstObject;
        Check([imported[@"destination"] isEqual:@"packages/config.bin"]);
        Check([imported[@"name"] isEqual:source.lastPathComponent]);
        Check([imported[@"state"] isEqual:@"inactive"]);
        NSString *packageTarget = [targets stringByAppendingPathComponent:@"packages/config.bin"];
        Check(![fm fileExistsAtPath:packageTarget]);
        Check([store toggle:imported[@"id"] expectedState:@"inactive" error:NULL]);
        Check([[NSData dataWithContentsOfFile:packageTarget] isEqual:bytes(@"patch")]);
        Check([store toggle:imported[@"id"] expectedState:@"active" error:NULL]);
        Check(![fm fileExistsAtPath:packageTarget]);
        NSMutableData *damaged = [[NSData dataWithContentsOfFile:package] mutableCopy];
        ((uint8_t *)damaged.mutableBytes)[damaged.length - 1] ^= 1;
        Check([damaged writeToFile:package atomically:YES]);
        Check(![store importPackage:package error:NULL]);
        Check([store remove:imported[@"id"] error:NULL]);
        // Explicit Documents paths go directly to the local Documents folder.
        NSString *directPath = @"Documents/userdata/config.bin";
        NSString *directFile = [home stringByAppendingPathComponent:directPath];
        Check([fm createDirectoryAtPath:directFile.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL]);
        Check([bytes(@"direct original") writeToFile:directFile atomically:YES]);
        Check([store createPackageFromFile:source destination:directPath toPath:package error:NULL]);
        Check([store importPackage:package error:NULL]);
        NSDictionary *direct = [store entries:NULL].firstObject;
        Check([direct[@"resolvedDestination"] isEqual:directPath]);
        Check([store toggle:direct[@"id"] expectedState:@"inactive" error:NULL]);
        Check([[NSData dataWithContentsOfFile:directFile] isEqual:bytes(@"patch")]);
        NSString *oldFile = [targets stringByAppendingPathComponent:directPath];
        Check(![fm fileExistsAtPath:oldFile]);
        Check([store toggle:direct[@"id"] expectedState:@"active" error:NULL]);
        Check([[NSData dataWithContentsOfFile:directFile] isEqual:bytes(@"direct original")]);
        Check([store remove:direct[@"id"] error:NULL]);
        Check(![store importFile:source destination:@"Documents/Backups/file" error:NULL]);
        Check(![store importFile:source destination:@"Documents/Inspectors/file" error:NULL]);

        // The legacy record must continue to restore the exact old location,
        // including if the old user path already started with Documents/.
        Check([store importFile:source destination:directPath error:NULL]);
        NSDictionary *old = [store entries:NULL].firstObject;
        NSString *oldManifest = [home stringByAppendingPathComponent:
            [NSString stringWithFormat:@"Library/Application Support/WQLocalPatches/%@/record.plist", old[@"id"]]];
        NSMutableDictionary *oldRecord = [NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:oldManifest]
            options:NSPropertyListMutableContainers format:NULL error:NULL];
        [oldRecord removeObjectForKey:@"pathVersion"];
        NSData *oldJournal = [NSPropertyListSerialization dataWithPropertyList:oldRecord format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
        Check([oldJournal writeToFile:oldManifest atomically:YES]);
        Check([fm createDirectoryAtPath:oldFile.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL]);
        Check([bytes(@"legacy original") writeToFile:oldFile atomically:YES]);
        Check([store toggle:old[@"id"] expectedState:@"inactive" error:NULL]);
        Check([[NSData dataWithContentsOfFile:oldFile] isEqual:bytes(@"patch")]);
        Check([[NSData dataWithContentsOfFile:directFile] isEqual:bytes(@"direct original")]);
        store = [[WQPatchStore alloc] initWithHome:home];
        Check([[[store entries:NULL].firstObject objectForKey:@"resolvedDestination"] isEqual:@"Documents/PatchTargets/Documents/userdata/config.bin"]);
        Check([store toggle:old[@"id"] expectedState:@"active" error:NULL]);
        Check([[NSData dataWithContentsOfFile:oldFile] isEqual:bytes(@"legacy original")]);
        Check([store remove:old[@"id"] error:NULL]);
        Check([store importFile:source destination:@"short/config.bin" error:NULL]);
        Check(![store importFile:source destination:@"Documents/PatchTargets/short/config.bin" error:NULL]);
        [fm removeItemAtPath:home error:NULL];
        if (failures) return 1;
        puts("WQPatchStoreTests: passed");
    }
    return 0;
}
