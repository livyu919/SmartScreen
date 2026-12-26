#pragma once
#import <Foundation/Foundation.h>
#import <notify.h>
// Snapper4-compatible shared plugin preferences domain.
static NSString *const SSAIGroupID = @"com.user.smartscreen.prefs";
static inline NSString *SSAIGroupIssue(void) { return @"SmartScreen 偏好读取失败，请在插件设置重新保存 API 地址、模型和密钥。"; }
static inline NSDictionary *SSAIGroupRead(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)SSAIGroupID);
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    for (NSString *key in @[@"AIBaseURL",@"AIAPIKey",@"AIModel",@"AIConfigs"]) {
        id value=CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,(__bridge CFStringRef)SSAIGroupID));
        if (value) result[key]=value;
    }
    return result;
}
static inline BOOL SSAIGroupWrite(NSDictionary *changes) {
    for (NSString *key in changes) {
        id value=changes[key];
        CFPreferencesSetAppValue((__bridge CFStringRef)key,value==NSNull.null?NULL:(__bridge CFPropertyListRef)value,(__bridge CFStringRef)SSAIGroupID);
    }
    if (!CFPreferencesAppSynchronize((__bridge CFStringRef)SSAIGroupID)) return NO;
    NSDictionary *saved=SSAIGroupRead();
    for (NSString *key in changes) {
        id value=changes[key]; id actual=saved[key];
        if (value==NSNull.null ? actual!=nil : ![actual isEqual:value]) return NO;
    }
    notify_post("com.user.smartscreen.ai.changed");
    return YES;
}
