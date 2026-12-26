// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface WQExternalStore : NSObject
@property (nonatomic, readonly) NSURL *root;
+ (NSArray<NSString *> *)categories;
+ (NSArray<NSString *> *)categoryTitles;
+ (NSArray<NSString *> *)categorySymbols;
- (instancetype)initWithRoot:(NSURL *)root;
- (nullable NSArray<NSDictionary<NSString *, id> *> *)entriesForCategory:(NSUInteger)category error:(NSError * _Nullable * _Nullable)error;
- (BOOL)importFile:(NSURL *)source category:(NSUInteger)category error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setActive:(BOOL)active name:(NSString *)name category:(NSUInteger)category error:(NSError * _Nullable * _Nullable)error;
- (BOOL)removeInactiveFile:(NSString *)name category:(NSUInteger)category error:(NSError * _Nullable * _Nullable)error;
@end
NS_ASSUME_NONNULL_END
