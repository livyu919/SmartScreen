#import "SSCloud.h"
#import "../Sources/SSOnlineTranslation.h"
#import <CommonCrypto/CommonDigest.h>

@interface SS17CloudDelegate : NSObject <NSURLSessionTaskDelegate>
@end

@implementation SS17CloudDelegate
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
    newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {
    completion(nil);
}
@end

static NSString *SSDigest(NSString *source, BOOL baidu) {
    NSData *data = [source dataUsingEncoding:NSUTF8StringEncoding];
    if (!data || data.length > UINT32_MAX) return nil;
    unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
    if (baidu) {
        // 百度通用翻译协议指定 MD5。
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        CC_MD5(data.bytes, (CC_LONG)data.length, bytes);
#pragma clang diagnostic pop
    } else {
        CC_SHA256(data.bytes, (CC_LONG)data.length, bytes);
    }
    NSUInteger size = baidu ? CC_MD5_DIGEST_LENGTH : CC_SHA256_DIGEST_LENGTH;
    NSMutableString *hex = [NSMutableString stringWithCapacity:size * 2];
    for (NSUInteger i = 0; i < size; i++) [hex appendFormat:@"%02x", bytes[i]];
    return hex;
}

static NSString *SSYoudaoInput(NSString *text) {
    // 按 Unicode 码点截取，避免切断代理对。
    NSData *utf32 = [text dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
    NSUInteger count = utf32.length / 4;
    if (count <= 20) return text;
    const uint8_t *bytes = utf32.bytes;
    NSString *head = [[NSString alloc] initWithBytes:bytes length:40 encoding:NSUTF32LittleEndianStringEncoding];
    NSString *tail = [[NSString alloc] initWithBytes:bytes + utf32.length - 40 length:40 encoding:NSUTF32LittleEndianStringEncoding];
    return [NSString stringWithFormat:@"%@%lu%@", head, (unsigned long)count, tail];
}

static NSData *SSForm(NSDictionary<NSString *, NSString *> *fields) {
    NSCharacterSet *safe = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSString *key in fields) {
        NSString *value = [fields[key] stringByAddingPercentEncodingWithAllowedCharacters:safe];
        if (!value) return nil;
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", key, value]];
    }
    return [[pairs componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
}

static NSString *SSCloudResult(NSInteger provider, NSData *data) {
    if (!data.length || data.length > 1048576) return nil;
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![json isKindOfClass:NSDictionary.class]) return nil;
    if (provider == 0 && json[@"error_code"]) return nil;
    if (provider == 1 && ![json[@"errorCode"] isEqual:@"0"] && ![json[@"errorCode"] isEqual:@0]) return nil;
    if (provider == 2 && json[@"message"]) return nil;
    NSString *key = @[@"trans_result", @"translation", @"translations"][provider];
    NSArray *items = json[key];
    if (![items isKindOfClass:NSArray.class]) return nil;
    NSMutableArray *lines = [NSMutableArray array];
    for (id item in items) {
        id line = item;
        if (provider != 1) {
            if (![item isKindOfClass:NSDictionary.class]) return nil;
            line = item[provider == 0 ? @"dst" : @"text"];
        }
        if (![line isKindOfClass:NSString.class]) return nil;
        [lines addObject:line];
    }
    return [lines componentsJoinedByString:@"\n"];
}

NSURLSessionDataTask *SSCloudStart(NSInteger provider, NSString *text, BOOL chinese,
                                 NSString *appID, NSString *secret,
                                 void (^finish)(NSString *result, NSString *error)) {
    if (!finish) return nil;
    void (^done)(NSString *, NSString *) = ^(NSString *result, NSString *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ finish(result, error); });
    };
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    if (provider < 0 || provider > 2 || !SSTranslationEnabled()) {
        done(nil, @"不支持此翻译服务。");
        return nil;
    }
    if (![text isKindOfClass:NSString.class] || ![text stringByTrimmingCharactersInSet:spaces].length ||
        ![text canBeConvertedToEncoding:NSUTF8StringEncoding]) {
        done(nil, @"请输入有效的待翻译文本。");
        return nil;
    }
    secret = [secret isKindOfClass:NSString.class] ? [secret stringByTrimmingCharactersInSet:spaces] : nil;
    appID = [appID isKindOfClass:NSString.class] ? [appID stringByTrimmingCharactersInSet:spaces] : nil;
    if (!secret.length || (provider != 2 && !appID.length) ||
        [secret rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        [secret rangeOfCharacterFromSet:spaces].location != NSNotFound ||
        ![secret canBeConvertedToEncoding:NSASCIIStringEncoding]) {
        done(nil, @"请检查翻译服务的应用信息和密钥。");
        return nil;
    }
    if ([text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 5000) {
        done(nil, @"单次翻译内容过长。"); return nil;
    }
    if (provider != 2 && ([appID rangeOfCharacterFromSet:spaces].location != NSNotFound ||
        [appID rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound)) {
        done(nil, @"请检查应用 ID。"); return nil;
    }
    NSString *endpoint;
    NSData *body;
    if (provider == 2) {
        endpoint = [secret hasSuffix:@":fx"] ? @"https://api-free.deepl.com/v2/translate" : @"https://api.deepl.com/v2/translate";
        body = [NSJSONSerialization dataWithJSONObject:@{
            @"text": @[text], @"source_lang": chinese ? @"EN" : @"ZH",
            @"target_lang": chinese ? @"ZH-HANS" : @"EN-US"
        } options:0 error:nil];
    } else {
        BOOL baidu = provider == 0;
        endpoint = baidu ? @"https://fanyi-api.baidu.com/api/trans/vip/translate" : @"https://openapi.youdao.com/api";
        NSString *salt = baidu ? @(arc4random()).stringValue : NSUUID.UUID.UUIDString;
        NSString *time = baidu ? @"" : @((long long)NSDate.date.timeIntervalSince1970).stringValue;
        NSString *input = baidu ? text : SSYoudaoInput(text);
        NSString *sign = SSDigest([@[appID, input, salt, time, secret] componentsJoinedByString:@""], baidu);
        if (!sign) {
            done(nil, @"无法生成翻译签名，请检查参数。");
            return nil;
        }
        NSString *zh = baidu ? @"zh" : @"zh-CHS";
        NSMutableDictionary *fields = [@{@"q": text, @"from": chinese ? @"en" : zh,
            @"to": chinese ? zh : @"en", @"salt": salt, @"sign": sign} mutableCopy];
        fields[baidu ? @"appid" : @"appKey"] = appID;
        if (!baidu) {
            fields[@"signType"] = @"v3";
            fields[@"curtime"] = time;
        }
        body = SSForm(fields);
    }
    if (!body.length) {
        done(nil, @"无法编码翻译请求。");
        return nil;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:endpoint]
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    request.HTTPShouldHandleCookies = NO;
    [request setValue:@"no-store, no-cache" forHTTPHeaderField:@"Cache-Control"];
    [request setValue:(provider == 2 ? @"application/json" : @"application/x-www-form-urlencoded; charset=utf-8") forHTTPHeaderField:@"Content-Type"];
    if (provider == 2) [request setValue:[@"DeepL-Auth-Key " stringByAppendingString:secret] forHTTPHeaderField:@"Authorization"];

    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.URLCache = nil;
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.HTTPCookieStorage = nil;
    config.HTTPShouldSetCookies = NO;
    config.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    config.URLCredentialStorage = nil;
    config.timeoutIntervalForResource = 30;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config delegate:[SS17CloudDelegate new] delegateQueue:nil];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            if (error.code == NSURLErrorCancelled) done(nil, @"翻译已取消。");
            else if (error.code == NSURLErrorTimedOut) done(nil, @"翻译请求超时，请重试。");
            else done(nil, @"无法连接翻译服务，请检查网络。");
            return;
        }
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        if (status != 200) {
            if (status == 401 || status == 403) done(nil, @"翻译认证失败，请检查密钥和服务权限。");
            else if (status == 429 || status == 456) done(nil, @"请求过于频繁或翻译额度不足。");
            else done(nil, @"翻译服务请求失败，请稍后重试。");
            return;
        }
        NSString *result = SSCloudResult(provider, data);
        if (![result stringByTrimmingCharactersInSet:spaces].length || [result containsString:secret]) {
            done(nil, @"未获得有效译文，请检查服务配置和额度。");
            return;
        }
        done(result, nil);
    }];
    if (!SSTranslationEnabled() || UIApplication.sharedApplication.applicationState != UIApplicationStateActive || !UIApplication.sharedApplication.protectedDataAvailable) {
        [session invalidateAndCancel]; return task;
    }
    if (!task) { [session invalidateAndCancel]; done(nil,@"网络请求创建失败。"); return nil; }
    [task resume];
    [session finishTasksAndInvalidate];
    return task;
}
