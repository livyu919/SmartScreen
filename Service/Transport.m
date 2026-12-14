#import <Foundation/Foundation.h>
typedef NS_ENUM(NSInteger, SSCloudEngine) { SSCloudBaidu, SSCloudYoudao, SSCloudDeepL };
#import <CommonCrypto/CommonDigest.h>

static NSString *SSDigest(NSString *input, BOOL baidu) {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (baidu) CC_MD5(data.bytes, (CC_LONG)data.length, bytes); // 百度通用翻译协议
    else CC_SHA256(data.bytes, (CC_LONG)data.length, bytes);
#pragma clang diagnostic pop
    NSMutableString *hex = [NSMutableString string];
    for (int i=0; i<(baidu ? CC_MD5_DIGEST_LENGTH : CC_SHA256_DIGEST_LENGTH); i++)
        [hex appendFormat:@"%02x", bytes[i]];
    return hex;
}

static NSString *SSYoudaoInput(NSString *q) {
    // 按 Unicode 码点截取，避免把 emoji 的代理对拆开。
    NSData *d = [q dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
    NSUInteger count = d.length / 4;
    if (count <= 20) return q;
    NSString *first = [[NSString alloc] initWithBytes:d.bytes length:40 encoding:NSUTF32LittleEndianStringEncoding];
    NSString *last = [[NSString alloc] initWithBytes:(const char *)d.bytes+d.length-40 length:40 encoding:NSUTF32LittleEndianStringEncoding];
    return [NSString stringWithFormat:@"%@%lu%@", first, (unsigned long)count, last];
}

static NSMutableURLRequest *SSRequest(SSCloudEngine e, NSString *q, NSString *to, NSString *app, NSString *secret) {
    BOOL bd = e == SSCloudBaidu;
    NSString *url = bd ? @"https://fanyi-api.baidu.com/api/trans/vip/translate" : @"https://openapi.youdao.com/api";
    if (e == SSCloudDeepL) url = [secret hasSuffix:@":fx"] ? @"https://api-free.deepl.com/v2/translate" : @"https://api.deepl.com/v2/translate";
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    r.HTTPMethod = @"POST";
    if (e == SSCloudDeepL) {
        [r setValue:[@"DeepL-Auth-Key " stringByAppendingString:secret] forHTTPHeaderField:@"Authorization"];
        [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"text":@[q], @"target_lang":to} options:0 error:NULL];
        return r;
    }
    NSString *salt = [NSString stringWithFormat:@"%u", arc4random()];
    NSString *ts = bd ? @"" : [NSString stringWithFormat:@"%lld", (long long)NSDate.date.timeIntervalSince1970];
    NSString *raw = [NSString stringWithFormat:@"%@%@%@%@%@", app, bd ? q : SSYoudaoInput(q), salt, ts, secret];
    NSMutableDictionary *p = [@{@"q":q, @"from":@"auto", @"to":to, @"salt":salt, @"sign":SSDigest(raw,bd)} mutableCopy];
    if (bd) p[@"appid"] = app;
    else [p addEntriesFromDictionary:@{@"appKey":app, @"signType":@"v3", @"curtime":ts}];
    NSCharacterSet *safe = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *key in p) [parts addObject:[NSString stringWithFormat:@"%@=%@",key,[p[key] stringByAddingPercentEncodingWithAllowedCharacters:safe]]];
    [r setValue:@"application/x-www-form-urlencoded; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    r.HTTPBody = [[parts componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
    return r;
}

static NSString *SSParse(SSCloudEngine engine, NSData *data, NSString **error) {
    id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![json isKindOfClass:NSDictionary.class]) { *error = @"服务返回的格式无法解析"; return nil; }
    id code = json[@"error_code"] ?: json[@"errorCode"];
    if (code && ![[code description] isEqualToString:@"0"]) {
        NSString *digits = [code isKindOfClass:NSNumber.class] ? [code stringValue] : code;
        NSCharacterSet *nonDigits = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
        if ([digits isKindOfClass:NSString.class] && digits.length && digits.length <= 8 && [digits rangeOfCharacterFromSet:nonDigits].location == NSNotFound)
            *error = [NSString stringWithFormat:@"翻译服务返回错误 %@，请检查配置和额度。", digits];
        else *error = @"翻译服务返回错误，请检查配置和额度。";
        return nil;
    }
    NSArray *rows = json[@[@"trans_result",@"translation",@"translations"][engine]];
    NSMutableArray *lines = [NSMutableArray array];
    if ([rows isKindOfClass:NSArray.class]) for (id item in rows) {
        id value = item;
        if ([item isKindOfClass:NSDictionary.class]) value = item[engine == SSCloudBaidu ? @"dst" : @"text"];
        if ([value isKindOfClass:NSString.class] && [value length]) [lines addObject:value];
    }
    if (!lines.count) { *error = @"没有收到译文，请重试。"; return nil; }
    return [lines componentsJoinedByString:@"\n"];
}

@interface SSCloudTransport : NSObject <NSURLSessionTaskDelegate>
@end
@implementation SSCloudTransport
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {
    completion(nil);
}
@end

static NSString *SSCredential(NSDictionary *config, NSString *key) {
    id value = config[key];
    return [value isKindOfClass:NSString.class] ? [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
}

NSURLSessionDataTask *SSServiceTranslate(NSString *engine, NSString *text, NSDictionary *config, void (^reply)(NSDictionary *)) {
    void (^finish)(NSDictionary *) = ^(NSDictionary *response) {
        dispatch_async(dispatch_get_main_queue(), ^{ reply(response); });
    };
    SSCloudEngine provider;
    if ([engine isEqual:@"baidu"]) provider = SSCloudBaidu;
    else if ([engine isEqual:@"youdao"]) provider = SSCloudYoudao;
    else if ([engine isEqual:@"deepl"]) provider = SSCloudDeepL;
    else { finish(@{@"error":@"云翻译引擎无效。"}); return nil; }
    if (![config isKindOfClass:NSDictionary.class] || ![engine isEqual:config[@"TranslateEngine"]]) {
        finish(@{@"error":@"翻译设置已变更，请重新选择。"}); return nil;
    }
    if (![text isKindOfClass:NSString.class] || ![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length ||
        ![text canBeConvertedToEncoding:NSUTF8StringEncoding] || [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 5000) {
        finish(@{@"error":@"选文为空、过长或无法编码。"}); return nil;
    }
    NSString *client = nil, *secret;
    if (provider == SSCloudBaidu) {
        client = SSCredential(config, @"TranslateBaiduAppID");
        secret = SSCredential(config, @"TranslateBaiduSecret");
    } else if (provider == SSCloudYoudao) {
        client = SSCredential(config, @"TranslateYoudaoAppKey");
        secret = SSCredential(config, @"TranslateYoudaoAppSecret");
    } else secret = SSCredential(config, @"TranslateDeepLAuthKey");
    if (!secret.length || (provider != SSCloudDeepL && !client.length)) {
        finish(@{@"error":@"请先在插件设置中填写该翻译服务的密钥。"}); return nil;
    }
    if ([secret rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound || ![secret canBeConvertedToEncoding:NSASCIIStringEncoding]) {
        finish(@{@"error":@"密钥格式无效，请检查插件设置。"}); return nil;
    }
    NSURLRequest *request = SSRequest(provider, text, @[@"zh", @"zh-CHS", @"ZH"][provider], client, secret);
    NSURLSessionConfiguration *sessionConfig = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    sessionConfig.URLCache = nil;
    sessionConfig.URLCredentialStorage = nil;
    sessionConfig.HTTPCookieStorage = nil;
    sessionConfig.HTTPShouldSetCookies = NO;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:sessionConfig delegate:[SSCloudTransport new] delegateQueue:nil];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSString *problem = nil, *translated = nil;
        NSInteger status = [(NSHTTPURLResponse *)response statusCode];
        if (error) problem = @"无法完成翻译请求，请检查网络后重试。";
        else if (status == 401 || status == 403) problem = @"授权失败，请检查密钥和服务权限。";
        else if (status == 429 || status == 456) problem = @"请求过于频繁或翻译额度不足。";
        else if (status < 200 || status >= 300) problem = [NSString stringWithFormat:@"翻译请求失败（HTTP %ld）", (long)status];
        else translated = SSParse(provider, data, &problem);
        finish(translated ? @{@"result":translated} : @{@"error":problem});
    }];
    [task resume];
    [session finishTasksAndInvalidate];
    return task;
}
