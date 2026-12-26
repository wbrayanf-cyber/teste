// GPL-3.0-or-later
#import <Foundation/Foundation.h>
@protocol WQExternalOnlineProtocol <NSObject>
+ (id<WQExternalOnlineProtocol>)shared;
@property (nonatomic, readonly) BOOL authorized;
@property (nonatomic, readonly) BOOL busy;
@property (nonatomic, readonly) BOOL syncing;
@property (nonatomic, readonly) NSString *message;
@property (nonatomic, readonly) NSString *expiryText;
@property (nonatomic, readonly) NSString *activeUsersText;
@property (nonatomic, readonly) NSString *syncText;
@property (nonatomic, readonly) NSString *storedKey;
- (void)loginWithKey:(NSString *)key completion:(void (^)(BOOL, NSString *))completion;
- (void)logout;
- (void)refreshCatalog;
- (NSArray<NSDictionary<NSString *, id> *> *)entriesForCategory:(NSInteger)category;
- (void)togglePackage:(NSString *)identifier password:(NSString *)password completion:(void (^)(BOOL, NSString *))completion;
- (void)restoreLocalTransactions:(void (^)(BOOL, NSString *))completion;
- (NSString *)prepareWorkspace;
@end

static inline id<WQExternalOnlineProtocol> WQExternalOnlineService(void) {
    // Host-side WQ tests can still link without the Swift object.
    Class<WQExternalOnlineProtocol> cls = (Class<WQExternalOnlineProtocol>)NSClassFromString(@"WQExternalOnline");
    return [cls shared];
}
