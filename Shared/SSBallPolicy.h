#pragma once
#import "SSProvider.h"

static inline NSString *SSPolicyPath(void) {
    return [SSProviderPath().stringByDeletingPathExtension stringByAppendingPathExtension:@"policy.plist"];
}
static inline NSArray<NSString *> *SSKeyNames(void) {
    return @[@"doubleUp",@"doubleDown",@"holdUp",@"holdDown",@"bothVolume",@"actionButton"];
}
static inline NSDictionary *SSResolveTrigger(NSDictionary *policy) {
    NSDictionary *modes = policy[@"triggerModes"];
    NSString *bid = NSBundle.mainBundle.bundleIdentifier.lowercaseString;
    if (!bid || ![modes isKindOfClass:NSDictionary.class]) return policy;
    id mode = [modes[bid] isEqual:@"press"] ? @"keys" : modes[bid];
    if (![mode isEqual:@"ball"] && ![mode isEqual:@"keys"]) return policy;
    NSMutableDictionary *resolved = policy.mutableCopy;
    resolved[@"hardware"] = @([mode isEqual:@"keys"]);
    resolved[@"floating"] = @([mode isEqual:@"ball"]);
    return resolved.copy;
}
static inline NSDictionary *SSBallPolicy(BOOL fromSettings) {
    NSString *path = SSPolicyPath();
    if (!fromSettings && path) {
        NSDictionary *saved = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:path] error:nil];
        if ([saved[@"enabled"] isKindOfClass:NSNumber.class] && [saved[@"floating"] isKindOfClass:NSNumber.class] && [saved[@"blocked"] isKindOfClass:NSString.class]) return SSResolveTrigger(saved);
    }
    CFStringRef domain = CFSTR(APELIN_PACKAGE_ID);
    id enabled = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("enabled"),domain));
    id floating = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("floating"),domain));
    id blocked = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("blocked"),domain));
    id hardware = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("hardware"),domain));
    id modes = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("triggerModes"),domain));
    NSMutableDictionary *policy = [@{@"triggerModes":[modes isKindOfClass:NSDictionary.class] ? modes : @{}, @"hardware":@([hardware boolValue]), @"enabled":@([enabled ?: @YES boolValue]), @"floating":@([floating ?: @YES boolValue]), @"blocked":[blocked isKindOfClass:NSString.class] ? blocked : @""} mutableCopy];
    for (NSString *key in SSKeyNames()) {
        id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,domain));
        policy[key] = value ?: @YES;
    }
    return fromSettings ? policy : SSResolveTrigger(policy);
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
