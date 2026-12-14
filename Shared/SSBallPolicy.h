#pragma once
#import "SSProvider.h"

static inline NSString *SSPolicyPath(void) {
    return [SSProviderPath().stringByDeletingPathExtension stringByAppendingPathExtension:@"policy.plist"];
}
static inline NSDictionary *SSBallPolicy(BOOL fromSettings) {
    NSString *path = SSPolicyPath();
    if (!fromSettings && path) {
        NSDictionary *saved = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:path] error:nil];
        if ([saved[@"enabled"] isKindOfClass:NSNumber.class] && [saved[@"floating"] isKindOfClass:NSNumber.class]) return @{@"enabled":saved[@"enabled"], @"floating":saved[@"floating"], @"actra":@([saved[@"actra"] isKindOfClass:NSNumber.class] && [saved[@"actra"] boolValue])};
    }
    CFStringRef domain = CFSTR(APELIN_PACKAGE_ID);
    id enabled = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("enabled"),domain));
    id floating = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("floating"),domain));
    id actra = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("actra"),domain));
    return @{@"actra":actra ?: @NO, @"enabled":enabled ?: @YES, @"floating":floating ?: @YES};
}
static inline BOOL SSWriteBallPolicy(void) {
    NSString *path = SSPolicyPath();
    if (!path || ![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:SSBallPolicy(YES) format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    return [data writeToFile:path options:NSDataWritingAtomic error:nil];
}
