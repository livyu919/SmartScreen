#pragma once
#import <Foundation/Foundation.h>
#import <notify.h>

// Same preferences domain for Preferences and every injected host, following Snapper4.
static NSString *const SSAIGroupID = @"com.user.smartscreen.prefs";
static inline NSString *SSAIGroupIssue(void) {
    return @"SmartScreen 偏好读取失败，请在设置中重新保存 API 地址、模型和密钥。";
}
static inline NSDictionary *SSAIGroupRead(void) {
    CFPreferencesSynchronize((__bridge CFStringRef)SSAIGroupID,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    for (NSString *key in @[@"AIBaseURL",@"AIAPIKey",@"AIModel",@"AIConfigs"]) {
        CFPropertyListRef raw=CFPreferencesCopyValue((__bridge CFStringRef)key,(__bridge CFStringRef)SSAIGroupID,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
        if (!raw) continue;
        id value=CFBridgingRelease(raw);
        if ([key isEqual:@"AIConfigs"]) {
            if ([value isKindOfClass:NSArray.class]) result[key]=value;
        } else if ([value isKindOfClass:NSString.class]) {
            result[key]=value;
        }
    }
    return result;
}
static inline BOOL SSAIGroupWrite(NSDictionary *changes) {
    for (NSString *key in changes) {
        id value=changes[key];
        CFPreferencesSetValue((__bridge CFStringRef)key,value==NSNull.null?NULL:(__bridge CFPropertyListRef)value,(__bridge CFStringRef)SSAIGroupID,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
    }
    CFPreferencesSynchronize((__bridge CFStringRef)SSAIGroupID,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
    NSDictionary *saved=SSAIGroupRead();
    for (NSString *key in changes) {
        id expected=changes[key],actual=saved[key];
        if (expected==NSNull.null ? actual!=nil : ![actual isEqual:expected]) return NO;
    }
    notify_post("com.user.smartscreen.ai.changed");
    return YES;
}
