#pragma once
#import <Foundation/Foundation.h>
#import <notify.h>

static NSString *const SSAIGroupID = @"group.com.user.smartscreen.ai";

static inline NSString *SSAIGroupIssue(void) {
    NSURL *url = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:SSAIGroupID];
    return url ? @"共享配置为空或同步失败，请在 AI 设置中重新保存并检查。" : @"当前宿主无法访问 SmartScreen 的 App Group 容器。插件签名不能授予宿主组权限。";
}

static inline NSUserDefaults *SSAIGroupSuite(void) {
    return [[NSUserDefaults alloc] initWithSuiteName:SSAIGroupID];
}

static inline NSDictionary *SSAIGroupRead(void) {
    NSUserDefaults *suite = SSAIGroupSuite();
    [suite synchronize];
    // Only read the named domain, never registered defaults from the host.
    return [suite persistentDomainForName:SSAIGroupID] ?: @{};
}

static inline BOOL SSAIGroupWrite(NSDictionary *changes) {
    NSUserDefaults *suite = SSAIGroupSuite();
    if (!suite) return NO;
    for (NSString *key in changes) {
        id value = changes[key];
        if (value == NSNull.null) [suite removeObjectForKey:key];
        else [suite setObject:value forKey:key];
    }
    if (![suite synchronize]) return NO;
    NSDictionary *saved = SSAIGroupRead();
    for (NSString *key in changes) {
        if (![(saved[key] ?: NSNull.null) isEqual:changes[key]]) return NO;
    }
    notify_post("com.user.smartscreen.ai.changed");
    return YES;
}
