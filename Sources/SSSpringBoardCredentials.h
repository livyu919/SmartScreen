#pragma once
#import <Foundation/Foundation.h>
#import <Security/Security.h>

static OSStatus SSSBReadPluginAPIKey(NSString *base,NSString **out) {
    NSDictionary *query=@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,(__bridge id)kSecAttrAccessGroup:@"com.user.smartscreen.translation",(__bridge id)kSecAttrService:@"com.user.smartscreen.ai",(__bridge id)kSecAttrAccount:@"APIKey",(__bridge id)kSecAttrSynchronizable:@NO,(__bridge id)kSecReturnData:@YES,(__bridge id)kSecMatchLimit:(__bridge id)kSecMatchLimitOne};
    CFTypeRef result=NULL;OSStatus status=SecItemCopyMatching((__bridge CFDictionaryRef)query,&result);if(status!=errSecSuccess)return status;
    id pair=[NSJSONSerialization JSONObjectWithData:CFBridgingRelease(result) options:0 error:NULL];
    if(![pair isKindOfClass:NSArray.class]||[pair count]!=2||![pair[0] isEqual:base]||![pair[1] isKindOfClass:NSString.class]||![pair[1] length])return errSecItemNotFound;
    if(out)*out=pair[1];return errSecSuccess;
}
