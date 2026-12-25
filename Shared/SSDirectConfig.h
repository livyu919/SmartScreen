#pragma once
#import "SSProvider.h"

static inline NSArray *SSDirectKeys(NSString *engine) {
    if ([@[@"ocr.baidu",@"ocr.youdao",@"ocr.tencent"] containsObject:engine ?: @""]) return @[@"id",@"secret"];
    if ([engine isEqual:@"ocr.paddle"]) return @[@"secret"];
    return @{@"baidu":@[@"TranslateBaiduAppID",@"TranslateBaiduSecret"], @"youdao":@[@"TranslateYoudaoAppKey",@"TranslateYoudaoAppSecret"], @"deepl":@[@"TranslateDeepLAuthKey"]}[engine ?: @""];
}
static inline NSString *SSDirectPath(NSString *engine) {
    if (!SSDirectKeys(engine)) return nil;
    return [SSProviderPath() stringByAppendingFormat:@".%@.plist",engine];
}
static inline NSDictionary *SSDirectRead(NSString *engine, NSString **problem) {
    NSString *path = SSDirectPath(engine);
    if (!path) { *problem = @"无法定位共享配置。"; return nil; }
    NSError *e = nil;
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&e];
    if (!data) {
        if (![e.domain isEqual:NSCocoaErrorDomain] || e.code != NSFileReadNoSuchFileError) *problem = @"无法读取共享配置，请检查设备解锁状态和应用访问权限。";
        return nil;
    }
    id p = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
    if ([p isKindOfClass:NSDictionary.class] && [engine isEqual:p[@"TranslateEngine"]]) {
        BOOL valid = YES;
        for (NSString *k in SSDirectKeys(engine)) if (![p[k] isKindOfClass:NSString.class] || ![p[k] length]) valid = NO;
        if (valid) return p;
    }
    *problem = @"凭据格式错误，请清除后重新填写。"; return nil;
}
static inline NSString *SSDirectSave(NSString *engine, NSDictionary *fields, BOOL remove) {
    NSString *path = SSDirectPath(engine);
    NSFileManager *fm = NSFileManager.defaultManager;
    if (!path) return @"无法定位配置目录。";
    NSError *err = nil;
    if (remove) {
        if ([fm removeItemAtPath:path error:&err] || ([err.domain isEqual:NSCocoaErrorDomain] && err.code == NSFileNoSuchFileError)) return nil;
        return @"清除失败，请检查配置目录权限。";
    }
    NSString *issue = nil;
    NSDictionary *old = SSDirectRead(engine,&issue);
    NSMutableDictionary *p = [@{@"TranslateEngine":engine} mutableCopy];
    for (NSString *k in SSDirectKeys(engine)) {
        NSString *v = fields[k] ?: old[k];
        if (!v.length) return issue ?: @"请填写完整的 API 凭据。";
        if (![v canBeConvertedToEncoding:NSASCIIStringEncoding] || v.length>4096 || [v rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound) return @"凭据格式无效。";
        p[k] = v;
    }
    NSData *bytes = [NSPropertyListSerialization dataWithPropertyList:p format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    NSString *tmp = [path stringByAppendingPathExtension:NSUUID.UUID.UUIDString];
    NSDictionary *attrs = @{NSFilePosixPermissions:@0600, NSFileProtectionKey:NSFileProtectionComplete};
    if (!bytes || ![fm createFileAtPath:tmp contents:nil attributes:attrs]) return @"无法创建受保护的配置文件。";
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:tmp];
    BOOL ok = handle && [handle writeData:bytes error:&err] && [handle closeAndReturnError:&err];
    if (ok && rename(tmp.fileSystemRepresentation,path.fileSystemRepresentation)==0) return nil;
    [fm removeItemAtPath:tmp error:NULL];
    return @"保存失败，原配置未更改。";
}
