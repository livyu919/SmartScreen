#pragma once
#import <Foundation/Foundation.h>
#import <Security/Security.h>

static NSDictionary *SSError(NSString *message) { return @{@"error":message}; }

static NSDictionary *SSFields(void) {
    return @{@"apple":@[], @"baidu":@[@"TranslateBaiduAppID", @"TranslateBaiduSecret"],
             @"youdao":@[@"TranslateYoudaoAppKey", @"TranslateYoudaoAppSecret"],
             @"deepl":@[@"TranslateDeepLAuthKey"]};
}

static BOOL SSStringFits(id value, NSUInteger maximum) {
    if (![value isKindOfClass:NSString.class] || [value length] > maximum) return NO;
    NSData *bytes = [value dataUsingEncoding:NSUTF8StringEncoding];
    return bytes && bytes.length <= maximum;
}

static NSMutableDictionary *SSVaultQuery(void) {
    return [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrAccessGroup:@"com.user.smartscreen.translation",
              (__bridge id)kSecAttrService:@"com.user.smartscreen.translate",
              (__bridge id)kSecAttrAccount:@"configuration.v1"} mutableCopy];
}

static NSDictionary *SSReadConfig(void) {
    NSMutableDictionary *q = SSVaultQuery();
    q[(__bridge id)kSecReturnData] = @YES;
    CFTypeRef output = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)q, &output);
    id blob = CFBridgingRelease(output);
    if (status == errSecItemNotFound) return @{@"TranslateEngine":@"apple"};
    if (status != errSecSuccess || ![blob isKindOfClass:NSData.class]) return nil;
    id config = [NSPropertyListSerialization propertyListWithData:blob options:0 format:NULL error:NULL];
    if (![config isKindOfClass:NSDictionary.class] || ![SSFields().allKeys containsObject:config[@"TranslateEngine"] ?: NSNull.null]) return nil;
    NSMutableSet *allowed = [NSMutableSet setWithObject:@"TranslateEngine"];
    for (NSArray *fields in SSFields().allValues) [allowed addObjectsFromArray:fields];
    for (id key in config) if (![allowed containsObject:key] || !SSStringFits(config[key],4096)) return nil;
    return config;
}

static NSDictionary *SSStatus(NSDictionary *config) {
    NSMutableDictionary *result = [@{@"TranslateEngine":config[@"TranslateEngine"]} mutableCopy];
    for (NSArray *fields in SSFields().allValues) for (NSString *key in fields)
        if ([config[key] length]) result[key] = @"已保存";
    return result;
}

// All readers and writers run on the broker's serial queue. One item update
// commits the selection and every affected field together, including removals.
static NSDictionary *SSSave(NSDictionary *request, NSDictionary *current) {
    NSString *engine = request[@"engine"];
    NSDictionary *values = request[@"values"];
    id remove = request[@"remove"];
    NSArray *fields = [engine isKindOfClass:NSString.class] ? SSFields()[engine] : nil;
    if (!fields || ![values isKindOfClass:NSDictionary.class] || !remove ||
        CFGetTypeID((__bridge CFTypeRef)remove) != CFBooleanGetTypeID()) return SSError(@"保存参数无效");
    NSMutableDictionary *next = [current mutableCopy];
    for (NSString *key in values) {
        if (![fields containsObject:key] || !SSStringFits(values[key],4096) || [remove boolValue]) return SSError(@"凭据字段无效");
        if ([values[key] length]) next[key] = values[key];
    }
    if ([remove boolValue]) {
        [next removeObjectsForKeys:fields];
        if ([next[@"TranslateEngine"] isEqual:engine]) next[@"TranslateEngine"] = @"apple";
    } else {
        for (NSString *key in fields) if (![next[key] length]) return SSError(@"请填写完整的翻译凭据");
        next[@"TranslateEngine"] = engine;
    }
    NSData *blob = [NSPropertyListSerialization dataWithPropertyList:next format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (!blob) return SSError(@"配置编码失败");
    NSMutableDictionary *q = SSVaultQuery();
    NSDictionary *attrs = @{(__bridge id)kSecValueData:blob, (__bridge id)kSecAttrAccessible:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly};
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)q, (__bridge CFDictionaryRef)attrs);
    if (status == errSecItemNotFound) {
        [q addEntriesFromDictionary:attrs];
        status = SecItemAdd((__bridge CFDictionaryRef)q,NULL);
    }
    return status == errSecSuccess ? SSStatus(next) : SSError(@"无法保存到钥匙串");
}
