#import <Security/Security.h>
static NSMutableDictionary *SSKeyQuery(NSInteger p) {
    return [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
      (__bridge id)kSecAttrService:@APELIN_PACKAGE_ID @".translation",
      (__bridge id)kSecAttrAccount:[NSString stringWithFormat:@"%@.%ld",NSBundle.mainBundle.bundleIdentifier,(long)p]} mutableCopy];
}
static NSDictionary *SSReadKeys(NSInteger p) {
    NSMutableDictionary *query = SSKeyQuery(p);
    query[(__bridge id)kSecReturnData] = @YES;
    CFTypeRef value = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query,&value)!=errSecSuccess) return nil;
    id keys = [NSJSONSerialization JSONObjectWithData:CFBridgingRelease(value) options:0 error:nil];
    if (![keys isKindOfClass:NSDictionary.class] || ![keys[@"id"] isKindOfClass:NSString.class] || ![keys[@"key"] isKindOfClass:NSString.class]) return nil;
    return keys;
}
static BOOL SSWriteKeys(NSInteger p, NSDictionary *keys) {
    NSMutableDictionary *query = SSKeyQuery(p);
    CFDictionaryRef q = (__bridge CFDictionaryRef)query;
    if (!keys) {
        OSStatus status = SecItemDelete(q);
        return status == errSecSuccess || status == errSecItemNotFound;
    }
    NSDictionary *fields = @{(__bridge id)kSecValueData:[NSJSONSerialization dataWithJSONObject:keys options:0 error:nil],
        (__bridge id)kSecAttrAccessible:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly};
    OSStatus status = SecItemUpdate(q,(__bridge CFDictionaryRef)fields);
    if (status != errSecItemNotFound) return status == errSecSuccess;
    [query addEntriesFromDictionary:fields];
    return SecItemAdd(q,NULL)==errSecSuccess;
}
