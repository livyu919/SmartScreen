#import <Foundation/Foundation.h>
#import <Security/Security.h>

static NSString *SSAIBase(NSString *input) {
    NSURLComponents *c = [NSURLComponents componentsWithString:[input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
    if (![c.scheme.lowercaseString isEqual:@"https"] || !c.host.length || c.user || c.password || c.query || c.fragment || !c.URL) return nil;
    NSString *p = c.path ?: @"";
    while ([p hasSuffix:@"/"]) p = [p substringToIndex:p.length-1];
    for (NSString *suffix in @[@"/chat/completions",@"/models"]) if ([p hasSuffix:suffix]) { p = [p substringToIndex:p.length-suffix.length]; break; }
    c.path = p.length ? p : @"/v1";
    NSString *normalized=c.URL.absoluteString;
    while ([normalized hasSuffix:@"/"]) normalized=[normalized substringToIndex:normalized.length-1];
    return normalized;
}
static NSMutableDictionary *SSAISecretQuery(NSString *base) {
    NSString *account=base.length ? base : @"APIKey";
    return [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,(__bridge id)kSecAttrAccessGroup:@"com.user.smartscreen.translation",(__bridge id)kSecAttrService:@"com.user.smartscreen.ai",(__bridge id)kSecAttrAccount:account,(__bridge id)kSecAttrSynchronizable:@NO} mutableCopy];
}
static OSStatus SSAISecret(NSString *base, NSString *update, NSString **out) {
    NSMutableDictionary *q=SSAISecretQuery(base);
    if (update) {
        if (!update.length) return SecItemDelete((__bridge CFDictionaryRef)q);
        NSData *d=[NSJSONSerialization dataWithJSONObject:@[base,update] options:0 error:nil];
        NSDictionary *v=@{(__bridge id)kSecValueData:d,(__bridge id)kSecAttrAccessible:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly};
        OSStatus s=SecItemUpdate((__bridge CFDictionaryRef)q,(__bridge CFDictionaryRef)v);
        if (s!=errSecItemNotFound) return s;
        [q addEntriesFromDictionary:v]; return SecItemAdd((__bridge CFDictionaryRef)q,NULL);
    }
    q[(__bridge id)kSecReturnData]=@YES;
    CFTypeRef value=NULL;
    OSStatus s=SecItemCopyMatching((__bridge CFDictionaryRef)q,&value);
    if (s==errSecItemNotFound && base.length) {
        NSMutableDictionary *legacy=SSAISecretQuery(nil); legacy[(__bridge id)kSecReturnData]=@YES;
        value=NULL; s=SecItemCopyMatching((__bridge CFDictionaryRef)legacy,&value);
    }
    if (s!=errSecSuccess) return s;
    id pair=[NSJSONSerialization JSONObjectWithData:CFBridgingRelease(value) options:0 error:nil];
    if (![pair isKindOfClass:NSArray.class] || [pair count]!=2 || ![pair[0] isEqual:base] || ![pair[1] isKindOfClass:NSString.class]) return errSecItemNotFound;
    if (out) *out=pair[1];
    return 0;
}
@interface SSAIService : NSObject <NSURLSessionTaskDelegate>
@end
@implementation SSAIService
- (void)URLSession:(__unused NSURLSession *)s task:(__unused NSURLSessionTask *)t willPerformHTTPRedirection:(__unused NSHTTPURLResponse *)r newRequest:(__unused NSURLRequest *)req completionHandler:(void (^)(NSURLRequest *))handler { handler(nil); }
+ (NSURLSessionDataTask *)request:(NSString *)base model:(NSString *)model prompt:(NSString *)prompt text:(NSString *)text done:(void (^)(id,NSString *))done {
    return [self request:base model:model prompt:prompt text:text jpeg:nil done:done];
}
+ (NSURLSessionDataTask *)request:(NSString *)base model:(NSString *)model prompt:(NSString *)prompt text:(NSString *)text jpeg:(NSData *)jpeg done:(void (^)(id,NSString *))done {
    return [self request:base model:model prompt:prompt text:text jpeg:jpeg history:@[] done:done];
}
+ (NSURLSessionDataTask *)request:(NSString *)base model:(NSString *)model prompt:(NSString *)prompt text:(NSString *)text jpeg:(NSData *)jpeg history:(NSArray *)history done:(void (^)(id,NSString *))done {
    NSString *key = nil;
    OSStatus status = SSAISecret(base,nil,&key);
    if (status || !key.length) { done(nil,status==errSecItemNotFound ? @"请为当前地址设置 API Key" : @"无法读取钥匙串"); return nil; }
    NSURL *url = [[NSURL URLWithString:base] URLByAppendingPathComponent:text ? @"chat/completions" : @"models"];
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url];
    [r setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    if (text) {
        r.HTTPMethod = @"POST";
        [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        NSMutableArray *messages=[NSMutableArray arrayWithObject:@{@"role":@"system",@"content":prompt}];
        void (^user)(NSString *,NSData *)=^(NSString *question,NSData *image){
            id content=question;
            if (image.length) content=@[@{@"type":@"text",@"text":question},@{@"type":@"image_url",@"image_url":@{@"url":[@"data:image/jpeg;base64," stringByAppendingString:[image base64EncodedStringWithOptions:0]]}}];
            [messages addObject:@{@"role":@"user",@"content":content}];
        };
        for (NSDictionary *turn in history) {
            user(turn[@"text"],turn[@"jpeg"]);
            [messages addObject:@{@"role":@"assistant",@"content":turn[@"answer"]}];
        }
        user(text,jpeg);
        r.HTTPBody=[NSJSONSerialization dataWithJSONObject:@{@"model":model,@"temperature":@0.2,@"max_tokens":@1500,@"messages":messages} options:0 error:nil];
        if (!r.HTTPBody) { done(nil,@"请求编码失败"); return nil; }
    }
    NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.timeoutIntervalForResource = 60; cfg.URLCache = nil; cfg.HTTPCookieStorage = nil; cfg.URLCredentialStorage = nil;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg delegate:[self new] delegateQueue:nil];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *resp, NSError *e){
        NSInteger code = [(NSHTTPURLResponse *)resp statusCode];
        NSString *issue = e ? @"网络请求失败或超时" : (code<200 || code>=300 ? [NSString stringWithFormat:@"HTTP %ld，请检查地址、密钥和额度",(long)code] : nil);
        id j = !issue && d.length && d.length<=4194304 ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        id a = [j isKindOfClass:NSDictionary.class] ? j[text ? @"choices" : @"data"] : nil;
        id result = nil;
        if ([a isKindOfClass:NSArray.class]) {
            if (text) {
                id first = [a firstObject]; id msg = [first isKindOfClass:NSDictionary.class] ? first[@"message"] : nil;
                id answer = [msg isKindOfClass:NSDictionary.class] ? msg[@"content"] : nil;
                if ([answer isKindOfClass:NSString.class] && [answer length]) result = answer;
            } else {
                NSMutableOrderedSet *ids = [NSMutableOrderedSet orderedSet];
                for (id item in a) if ([item isKindOfClass:NSDictionary.class] && [item[@"id"] isKindOfClass:NSString.class] && [item[@"id"] length]) [ids addObject:item[@"id"]];
                result = ids.array;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(result,issue ?: (result ? nil : @"接口响应格式不匹配")); });
    }];
    [task resume]; [session finishTasksAndInvalidate]; return task;
}
@end
