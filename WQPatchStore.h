#import <Foundation/Foundation.h>

// All operations must run on the same serial queue. The production caller
// constructs the store with NSHomeDirectory(); the alternate home is for tests.
@interface WQPatchStore : NSObject
- (instancetype)initWithHome:(NSString *)home;
- (NSArray<NSDictionary *> *)entries:(NSError **)error;
- (BOOL)importFile:(NSString *)source destination:(NSString *)destination error:(NSError **)error;
- (BOOL)importPackage:(NSString *)source error:(NSError **)error;
- (BOOL)createPackageFromFile:(NSString *)source destination:(NSString *)destination toPath:(NSString *)output error:(NSError **)error;
- (BOOL)toggle:(NSString *)identifier expectedState:(NSString *)expectedState error:(NSError **)error;
- (BOOL)remove:(NSString *)identifier error:(NSError **)error;
@end
