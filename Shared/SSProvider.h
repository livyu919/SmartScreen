#pragma once
#import <Foundation/Foundation.h>
#import <dlfcn.h>

static inline NSString *SSProviderPath(void) {
#ifdef APELIN_BOOTSTRAP_ROOTHIDE
    static char anchor;
    Dl_info info;
    if (!dladdr(&anchor, &info) || !info.dli_fname) return nil;
    NSString *root = @(info.dli_fname);
    while (root.length > 1 && ![root.lastPathComponent hasPrefix:@".jbroot-"]) root = root.stringByDeletingLastPathComponent;
    if (root.length <= 1) return nil;
#else
    NSString *root = @"/var/jb";
#endif
    return [root stringByAppendingPathComponent:@"var/mobile/Library/Preferences/" APELIN_PACKAGE_ID ".provider"];
}
static inline NSString *SSSharedProvider(void) {
    NSString *path = SSProviderPath();
    NSString *value = path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : nil;
    if (!value) {
        CFPreferencesAppSynchronize(CFSTR(APELIN_PACKAGE_ID));
        value = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("translationProvider"), CFSTR(APELIN_PACKAGE_ID)));
    }
    return [@[@"apple",@"baidu",@"youdao",@"deepl"] containsObject:value ?: @""] ? value : nil;
}
static inline BOOL SSWriteProvider(NSString *engine) {
    NSString *path = SSProviderPath();
    if (!path || ![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
    return [engine writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
