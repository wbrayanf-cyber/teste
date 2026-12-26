// SPDX-License-Identifier: GPL-3.0-or-later
#import "WQExternalStore.h"

static BOOL externalFail(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"WQExternalStore" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}

static BOOL externalName(NSString *name) {
    return name.length > 0 && ![name hasPrefix:@"."] && ![name containsString:@"/"] &&
        ![name containsString:@"\\"] && [name isEqualToString:name.lastPathComponent] &&
        [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound;
}

@implementation WQExternalStore
+ (NSArray<NSString *> *)categories { return @[@"FF Normal", @"FF MAX", @"Texturas", @"Hologramas", @"Outros"]; }
+ (NSArray<NSString *> *)categoryTitles { return @[@"FF NORMAL", @"FF MAX", @"TEXTURAS", @"HOLOGRAMAS", @"OUTROS"]; }
+ (NSArray<NSString *> *)categorySymbols { return @[@"flame.fill", @"flame.fill", @"shippingbox.fill", @"wand.and.stars", @"folder.fill"]; }

- (instancetype)initWithRoot:(NSURL *)root {
    if ((self = [super init])) { _root = [root copy]; }
    return self;
}

// Only direct, non-symlink directories are accepted. Never resolve arbitrary target paths.
- (BOOL)ensureDirectory:(NSURL *)url error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *local = nil;
    NSDictionary *attributes = [fm attributesOfItemAtPath:url.path error:&local];
    if (attributes) {
        if ([attributes[NSFileType] isEqualToString:NSFileTypeDirectory]) return YES;
        return externalFail(error, @"Uma pasta da biblioteca não é válida.");
    }
    if (![local.domain isEqualToString:NSCocoaErrorDomain] || (local.code != NSFileReadNoSuchFileError && local.code != NSFileNoSuchFileError)) {
        if (error) *error = local;
        return NO;
    }
    if ([fm createDirectoryAtURL:url withIntermediateDirectories:NO attributes:nil error:&local]) return YES;
    // A second window may have created it first.
    attributes = [fm attributesOfItemAtPath:url.path error:NULL];
    if ([attributes[NSFileType] isEqualToString:NSFileTypeDirectory]) return YES;
    if (error) *error = local;
    return NO;
}

- (NSURL *)directory:(NSUInteger)category active:(BOOL)active error:(NSError **)error {
    if (category >= WQExternalStore.categories.count) {
        externalFail(error, @"Categoria inválida.");
        return nil;
    }
    NSURL *state = [self.root URLByAppendingPathComponent:active ? @"Ativos" : @"Disponiveis" isDirectory:YES];
    NSURL *folder = [state URLByAppendingPathComponent:WQExternalStore.categories[category] isDirectory:YES];
    if (![self ensureDirectory:self.root error:error] || ![self ensureDirectory:state error:error] ||
        ![self ensureDirectory:folder error:error]) return nil;
    return folder;
}

- (BOOL)isRegular:(NSURL *)url error:(NSError **)error {
    NSDictionary *a = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:error];
    if (!a) return NO;
    return [a[NSFileType] isEqualToString:NSFileTypeRegular] || externalFail(error, @"Somente arquivos comuns são aceitos.");
}

- (NSArray<NSDictionary<NSString *, id> *> *)entriesForCategory:(NSUInteger)category error:(NSError **)error {
    NSMutableArray *rows = [NSMutableArray array];
    for (NSNumber *state in @[@NO, @YES]) {
        NSURL *folder = [self directory:category active:state.boolValue error:error];
        if (!folder) return nil;
        NSArray<NSURL *> *urls = [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil
                options:NSDirectoryEnumerationSkipsHiddenFiles error:error];
        if (!urls) return nil;
        for (NSURL *url in urls) {
            if (!externalName(url.lastPathComponent) || ![self isRegular:url error:NULL]) continue;
            [rows addObject:@{@"name":url.lastPathComponent, @"active":state, @"url":url}];
        }
    }
    [rows sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult result = [a[@"name"] localizedStandardCompare:b[@"name"]];
        if (result == NSOrderedSame) return [a[@"active"] compare:b[@"active"]];
        return result;
    }];
    return rows;
}

- (BOOL)importFile:(NSURL *)source category:(NSUInteger)category error:(NSError **)error {
    NSString *name = source.lastPathComponent;
    if (!source.isFileURL || !externalName(name)) return externalFail(error, @"Nome de arquivo inválido.");
    NSURL *folder = [self directory:category active:NO error:error];
    if (!folder) return NO;
    NSURL *active = [self directory:category active:YES error:error];
    if (!active) return NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *destination = [folder URLByAppendingPathComponent:name];
    if ([fm attributesOfItemAtPath:destination.path error:NULL] ||
        [fm attributesOfItemAtPath:[active URLByAppendingPathComponent:name].path error:NULL])
        return externalFail(error, @"Já existe um arquivo com esse nome nesta aba.");
    if (![self isRegular:source error:error]) return NO;
    // Publish a complete copy only. Interrupted imports stay hidden and never appear as active.
    NSURL *temporary = [folder URLByAppendingPathComponent:[@".import-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    BOOL ok = [fm copyItemAtURL:source toURL:temporary error:error];
    if (ok) ok = [fm moveItemAtURL:temporary toURL:destination error:error];
    if (!ok) [fm removeItemAtURL:temporary error:NULL];
    return ok;
}

- (BOOL)setActive:(BOOL)active name:(NSString *)name category:(NSUInteger)category error:(NSError **)error {
    if (!externalName(name)) return externalFail(error, @"Nome de arquivo inválido.");
    NSURL *from = [self directory:category active:!active error:error];
    if (!from) return NO;
    NSURL *to = [self directory:category active:active error:error];
    if (!to) return NO;
    NSURL *source = [from URLByAppendingPathComponent:name];
    NSURL *destination = [to URLByAppendingPathComponent:name];
    if (![self isRegular:source error:error]) return NO;
    if ([NSFileManager.defaultManager attributesOfItemAtPath:destination.path error:NULL])
        return externalFail(error, @"Existe outro arquivo com o mesmo nome no destino.");
    // Same-volume move; original bytes are retained when toggled.
    return [NSFileManager.defaultManager moveItemAtURL:source toURL:destination error:error];
}

- (BOOL)removeInactiveFile:(NSString *)name category:(NSUInteger)category error:(NSError **)error {
    if (!externalName(name)) return externalFail(error, @"Nome de arquivo inválido.");
    NSURL *folder = [self directory:category active:NO error:error];
    if (!folder) return NO;
    NSURL *file = [folder URLByAppendingPathComponent:name];
    if (![self isRegular:file error:error]) return NO;
    return [NSFileManager.defaultManager removeItemAtURL:file error:error];
}
@end
