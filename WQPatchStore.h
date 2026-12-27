#import <Foundation/Foundation.h>

// All operations must run on the same serial queue. The production caller
// constructs the store with NSHomeDirectory(); the alternate home is for tests.
@interface WQPatchStore : NSObject
- (instancetype)initWithHome:(NSString *)home;
- (NSArray<NSDictionary *> *)entries:(NSError **)error;
#if defined(WQ_PATCH_TESTING)
// Fixture-only creation of old records, to exercise upgrades and restoration.
- (BOOL)importFile:(NSString *)source destination:(NSString *)destination error:(NSError **)error;
- (BOOL)importPackage:(NSString *)source error:(NSError **)error;
#endif
// A new patch always binds a user-selected, security-scoped folder. A portable
// package contains a relative path only; it cannot grant access to any folder.
- (NSDictionary *)packageInfo:(NSString *)source error:(NSError **)error;
- (BOOL)importAuthorizedFile:(NSURL *)source package:(BOOL)package
                    appName:(NSString *)appName appID:(NSString *)appID
                  directory:(NSURL *)directory destination:(NSString *)destination error:(NSError **)error;
// Match a genuine saved folder grant to the exact app data destination.
- (NSURL *)savedAuthorizationForAppID:(NSString *)appID dataRoot:(NSString *)dataRoot destination:(NSString *)destination;
- (BOOL)importAppFile:(NSURL *)source package:(BOOL)package appName:(NSString *)appName appID:(NSString *)appID
            dataRoot:(NSString *)dataRoot directory:(NSURL *)directory destination:(NSString *)destination error:(NSError **)error;
- (BOOL)createPackageFromFile:(NSString *)source destination:(NSString *)destination toPath:(NSString *)output error:(NSError **)error;
- (BOOL)toggle:(NSString *)identifier expectedState:(NSString *)expectedState error:(NSError **)error;
- (BOOL)reauthorize:(NSString *)identifier directory:(NSURL *)directory error:(NSError **)error;
- (BOOL)remove:(NSString *)identifier error:(NSError **)error;
@end
