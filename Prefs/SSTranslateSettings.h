#pragma once
#import <UIKit/UIKit.h>
#import <Security/Security.h>
#ifndef SST_KEYCHAIN_GROUP
#define SST_KEYCHAIN_GROUP nil
#endif
static inline NSMutableDictionary *SSTQuery(void) {
    NSMutableDictionary *q = [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService:@"com.livyu919.smartscreen.translation.v1",
        (__bridge id)kSecAttrAccount:@"preferences"} mutableCopy];
    NSString *group = SST_KEYCHAIN_GROUP;
    if (group.length) q[(__bridge id)kSecAttrAccessGroup] = group;
    return q;
}
static inline NSDictionary *SSTRead(OSStatus *status) {
    NSMutableDictionary *q = SSTQuery();
    q[(__bridge id)kSecReturnData] = @YES;
    CFTypeRef raw = NULL;
    *status = SecItemCopyMatching((__bridge CFDictionaryRef)q, &raw);
    if (*status == errSecItemNotFound) { *status = errSecSuccess; return @{@"TranslateEngine":@"apple"}; }
    if (*status != errSecSuccess) return nil;
    NSData *data = CFBridgingRelease(raw);
    id p = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
    if (![p isKindOfClass:NSDictionary.class] || ![p[@"TranslateEngine"] isKindOfClass:NSString.class]) { *status = errSecDecode; return nil; }
    return p;
}
static inline OSStatus SSTSave(NSDictionary *p) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:p format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (!data) return errSecParam;
    NSMutableDictionary *q = SSTQuery();
    NSDictionary *values = @{(__bridge id)kSecValueData:data, (__bridge id)kSecAttrAccessible:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly};
    OSStatus s = SecItemUpdate((__bridge CFDictionaryRef)q, (__bridge CFDictionaryRef)values);
    if (s != errSecItemNotFound) return s;
    [q addEntriesFromDictionary:values];
    return SecItemAdd((__bridge CFDictionaryRef)q,NULL);
}
@interface SSTranslateSettingsController : UITableViewController
@end
