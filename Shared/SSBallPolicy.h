#pragma once
#import "SSProvider.h"

static inline NSString *SSPolicyPath(void) {
    return [SSProviderPath().stringByDeletingPathExtension stringByAppendingPathExtension:@"policy.plist"];
}
static inline NSDictionary *SSBallPolicy(BOOL fromSettings) {
    NSString *path = SSPolicyPath();
    if (!fromSettings && path) {
        NSDictionary *saved = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:path] error:nil];
        if ([saved[@"enabled"] isKindOfClass:NSNumber.class] && [saved[@"floating"] isKindOfClass:NSNumber.class] && [saved[@"blocked"] isKindOfClass:NSString.class]) return saved;
    }
    CFStringRef domain = CFSTR(APELIN_PACKAGE_ID);
    id enabled = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("enabled"),domain));
    id floating = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("floating"),domain));
    id blocked = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("blocked"),domain));
    id press = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("longPress"),domain));
    return @{@"longPress":@([press boolValue]), @"enabled":@([enabled ?: @YES boolValue]), @"floating":@([floating ?: @YES boolValue]), @"blocked":[blocked isKindOfClass:NSString.class] ? blocked : @""};
}
static inline BOOL SSPolicyDisabled(NSDictionary *policy) {
    NSString *ids = policy[@"blocked"];
    NSCharacterSet *separator = [NSCharacterSet characterSetWithCharactersInString:@",，;； \t\n\r"];
    return ![policy[@"enabled"] boolValue] || [[ids.lowercaseString componentsSeparatedByCharactersInSet:separator] containsObject:NSBundle.mainBundle.bundleIdentifier.lowercaseString];
}
static inline BOOL SSWriteBallPolicy(void) {
    NSString *path = SSPolicyPath();
    if (!path || ![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:SSBallPolicy(YES) format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    return [data writeToFile:path options:NSDataWritingAtomic error:nil];
}
