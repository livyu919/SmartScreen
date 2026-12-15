#import "SSFullOCR.h"
#import <CommonCrypto/CommonDigest.h>
#import <CommonCrypto/CommonHMAC.h>

static NSString *Str(id x) { return [x isKindOfClass:NSString.class] ? x : nil; }
static NSDictionary *Dict(id x) { return [x isKindOfClass:NSDictionary.class] ? x : nil; }
static NSArray *Rows(id x) { return [x isKindOfClass:NSArray.class] ? x : nil; }
static NSData *UTF8(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }
static NSString *Key(id value) {
    NSString *s = [Str(value) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!s.length || s.length > 4096) return nil;
    for (NSUInteger i=0; i<s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c<33 || c>126) return nil;
    }
    return s;
}
static NSString *Hex(NSData *d) {
    const unsigned char *p = d.bytes;
    NSMutableString *s = [NSMutableString string];
    for (NSUInteger i=0; i<d.length; ++i) [s appendFormat:@"%02x", p[i]];
    return s;
}
static NSString *SHA(NSData *d) {
    unsigned char buf[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, buf);
    return Hex([NSData dataWithBytes:buf length:sizeof buf]);
}
static NSData *MAC(NSData *key, NSString *s) {
    NSData *d = UTF8(s);
    unsigned char buf[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, key.bytes, key.length, d.bytes, d.length, buf);
    return [NSData dataWithBytes:buf length:sizeof buf];
}
static NSString *Esc(NSString *s) {
    return [s stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"]];
}
static NSMutableURLRequest *Post(NSString *url, NSDictionary *form) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    r.HTTPMethod = @"POST";
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSString *k in form) [pairs addObject:[NSString stringWithFormat:@"%@=%@", k, Esc(form[k])]];
    r.HTTPBody = UTF8([pairs componentsJoinedByString:@"&"]);
    [r setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    return r;
}
static NSURLRequest *Youdao(NSString *img, NSString *app, NSString *secret) {
    NSString *salt = NSUUID.UUID.UUIDString;
    NSString *ts = [NSString stringWithFormat:@"%lld", (long long)NSDate.date.timeIntervalSince1970];
    NSString *input = img.length <= 20 ? img : [NSString stringWithFormat:@"%@%lu%@", [img substringToIndex:10], (unsigned long)img.length, [img substringFromIndex:img.length-10]];
    NSString *sign = SHA(UTF8([NSString stringWithFormat:@"%@%@%@%@%@", app,input,salt,ts,secret]));
    return Post(@"https://openapi.youdao.com/ocrapi", @{@"img":img, @"appKey":app, @"salt":salt, @"curtime":ts, @"signType":@"v3", @"sign":sign, @"langType":@"auto", @"detectType":@"10012", @"imageType":@"1", @"docType":@"json"});
}
static NSURLRequest *Tencent(NSString *img, NSString *app, NSString *secret) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://ocr.tencentcloudapi.com/"]];
    r.HTTPMethod = @"POST";
    r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"ImageBase64":img} options:0 error:nil];
    NSString *type = @"application/json; charset=utf-8";
    NSDate *now = NSDate.date;
    NSString *ts = [NSString stringWithFormat:@"%lld", (long long)now.timeIntervalSince1970];
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    f.dateFormat = @"yyyy-MM-dd";
    NSString *date = [f stringFromDate:now];
    NSString *scope = [date stringByAppendingString:@"/ocr/tc3_request"];
    NSString *canonical = [NSString stringWithFormat:@"POST\n/\n\ncontent-type:%@\nhost:%@\n\ncontent-type;host\n%@", type, r.URL.host, SHA(r.HTTPBody)];
    NSString *raw = [NSString stringWithFormat:@"TC3-HMAC-SHA256\n%@\n%@\n%@", ts, scope, SHA(UTF8(canonical))];
    NSData *key = MAC(MAC(MAC(UTF8([@"TC3" stringByAppendingString:secret]),date),@"ocr"),@"tc3_request");
    NSString *auth = [NSString stringWithFormat:@"TC3-HMAC-SHA256 Credential=%@/%@, SignedHeaders=content-type;host, Signature=%@", app,scope,Hex(MAC(key,raw))];
    r.allHTTPHeaderFields = @{@"Content-Type":type, @"Authorization":auth, @"X-TC-Action":@"GeneralBasicOCR", @"X-TC-Version":@"2018-11-19", @"X-TC-Timestamp":ts, @"X-TC-Region":@"ap-guangzhou"};
    return r;
}

static NSString *const Failed = @"识别服务返回错误，请检查密钥、服务权限与额度。";
static void AddLine(NSMutableArray *lines, id value) {
    if ([Str(value) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length)
        [lines addObject:value];
}
static NSString *Parse(NSString *engine, NSDictionary *j) {
    NSMutableArray *lines = [NSMutableArray array];
    if ([engine isEqual:@"baidu"]) {
        NSArray *rows = Rows(j[@"words_result"]);
        if (j[@"error_code"] || !rows) return nil;
        for (id item in rows) AddLine(lines, Dict(item)[@"words"]);
    } else if ([engine isEqual:@"youdao"]) {
        NSArray *regions = Rows(Dict(j[@"Result"])[@"regions"]);
        if (![[j[@"errorCode"] description] isEqual:@"0"] || !regions) return nil;
        for (id region in regions)
            for (id line in Rows(Dict(region)[@"lines"])) AddLine(lines, Dict(line)[@"text"]);
    } else {
        NSDictionary *resp = Dict(j[@"Response"]);
        NSArray *rows = Rows(resp[@"TextDetections"]);
        if (resp[@"Error"] || !rows) return nil;
        for (id item in rows) AddLine(lines, Dict(item)[@"DetectedText"]);
    }
    return [lines componentsJoinedByString:@"\n"];
}

@interface SSFullOCRTransport : NSObject <NSURLSessionTaskDelegate>
@end
@implementation SSFullOCRTransport
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {
    completion(nil);
}
@end

static NSDictionary *PaddleLines(NSData *data) {
    NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSMutableArray *lines = [NSMutableArray array];
    BOOL valid = NO;
    for (NSString *line in [s componentsSeparatedByString:@"\n"]) {
        if (![line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) continue;
        NSDictionary *j = Dict([NSJSONSerialization JSONObjectWithData:UTF8(line) options:0 error:NULL]);
        NSDictionary *result = Dict(j[@"result"]);
        if (!result || j[@"error"] || (j[@"errorCode"] && ![[j[@"errorCode"] description] isEqual:@"0"])) return nil;
        NSArray *pages = Rows(result[@"ocrResults"]) ?: @[result];
        for (id page in pages) {
            NSDictionary *p = Dict(Dict(page)[@"prunedResult"]) ?: Dict(page);
            NSArray *texts = Rows(p[@"rec_texts"]);
            if (!texts) return nil;
            valid = YES;
            for (id item in texts) AddLine(lines,item);
        }
    }
    return valid ? @{@"text":[lines componentsJoinedByString:@"\n"]} : nil;
}

static void Send(NSURLSession *session, NSProgress *task, NSURLRequest *r, void (^reply)(NSDictionary *,NSString *)) {
    if (task.cancelled) { reply(nil,@"已取消识别。"); return; }
    if (![r.URL.scheme isEqual:@"https"] || (![r.HTTPMethod isEqual:@"GET"] && !r.HTTPBody.length)) { reply(nil,@"识别请求无效。"); return; }
    NSURLSessionDataTask *job = [session dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        if (task.cancelled) reply(nil,@"已取消识别。");
        else if (error || ![response.URL isEqual:r.URL]) reply(nil,@"识别请求失败，请检查网络后重试。");
        else if (status == 401 || status == 403 || status == 429) reply(nil,Failed);
        else if (status < 200 || status >= 300) reply(nil,[NSString stringWithFormat:@"识别请求失败（HTTP %ld）。",(long)status]);
        else {
            NSDictionary *json = nil;
            if (d.length && [r.URL.host hasSuffix:@".bcebos.com"]) json = PaddleLines(d);
            else if (d.length) json = Dict([NSJSONSerialization JSONObjectWithData:d options:0 error:NULL]);
            reply(json,json ? nil : @"无法解析识别服务响应。");
        }
    }];
    __weak NSURLSessionDataTask *active = job;
    task.cancellationHandler = ^{ [active cancel]; };
    if (task.cancelled) [job cancel];
    else [job resume];
}

static NSString *const Jobs = @"https://paddleocr.aistudio-app.com/api/v2/ocr/jobs";
static void Paddle(NSURLSession *session, NSProgress *task, NSString *secret, NSData *jpg, NSString *jobID,
                   NSTimeInterval deadline, void (^finish)(NSString *,NSString *)) {
    if (task.cancelled || NSProcessInfo.processInfo.systemUptime >= deadline) { finish(nil,@"识别已超时。"); return; }
    NSString *url = jobID ? [Jobs stringByAppendingFormat:@"/%@", jobID] : Jobs;
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    [r setValue:[@"Bearer " stringByAppendingString:secret] forHTTPHeaderField:@"Authorization"];
    if (jpg) {
        NSString *b = NSUUID.UUID.UUIDString;
        r.HTTPMethod = @"POST";
        [r setValue:[@"multipart/form-data; boundary=" stringByAppendingString:b] forHTTPHeaderField:@"Content-Type"];
        NSMutableData *body = [NSMutableData data];
        for (NSArray *pair in @[@[@"model",@"PP-OCRv5"], @[@"optionalPayload",@"{}"]])
            [body appendData:UTF8([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"%@\"\r\n\r\n%@\r\n", b,pair[0],pair[1]])];
        [body appendData:UTF8([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"file\"; filename=\"image.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n", b])];
        [body appendData:jpg];
        [body appendData:UTF8([NSString stringWithFormat:@"\r\n--%@--\r\n", b])];
        r.HTTPBody = body;
    }
    Send(session,task,r,^(NSDictionary *j, NSString *error) {
        NSDictionary *data = Dict(j[@"data"]);
        NSString *ident = Str(data[@"jobId"]) ?: jobID;
        NSString *state = Str(data[@"state"]);
        if (error || j[@"error"] || !ident.length || ident.length > 128 || (jobID && ![jobID isEqual:ident]) ||
            [ident rangeOfString:@"[^a-zA-Z0-9_-]" options:NSRegularExpressionSearch].location != NSNotFound) {
            finish(nil,error ?: Failed); return;
        }
        if ([state isEqual:@"done"]) {
            // 仅从百度对象存储获取签名结果，不向其转发 AI Studio 令牌。
            NSURL *result = [NSURL URLWithString:Str(Dict(data[@"resultUrl"])[@"jsonUrl"]) ?: @""];
            if (![result.scheme isEqual:@"https"] || ![result.host hasSuffix:@".bcebos.com"] || result.user || result.password || result.port) {
                finish(nil,@"识别结果地址不受信任。"); return;
            }
            Send(session,task,[NSURLRequest requestWithURL:result],^(NSDictionary *out, NSString *issue) {
                NSString *text = Str(out[@"text"]);
                if (text.length) finish(text,nil);
                else finish(nil,issue ?: @"未识别到文字。");
            });
        } else if ((!state && !jobID) || [state isEqual:@"pending"] || [state isEqual:@"running"]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
                Paddle(session,task,secret,nil,ident,deadline,finish);
            });
        } else finish(nil,Failed);
    });
}

// 重新绘制以去掉原图元数据、应用方向并限制上传体积。
static NSData *Encode(UIImage *image, NSProgress *task) {
    CGSize size = image.size;
    if (!(size.width>0 && size.height>0 && isfinite(size.width) && isfinite(size.height))) return nil;
    CGFloat scale = MIN(image.scale, 3000.0/MAX(size.width,size.height));
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1;
    format.opaque = YES;
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    CGRect frame = CGRectMake(0,0,ceil(size.width*scale),ceil(size.height*scale));
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:frame.size format:format];
    UIImage *clean = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [UIColor.whiteColor setFill];
        UIRectFill(frame);
        [image drawInRect:frame];
    }];
    for (CGFloat q=0.94; q>0.49 && !task.cancelled; q-=0.14) {
        NSData *d = UIImageJPEGRepresentation(clean,q);
        if (d.length && d.length<=2400000) return d;
    }
    return nil;
}

void SSFullOCR(UIImage *image, NSString *engine, NSDictionary *credentials, NSProgress *task,
               void (^done)(NSString *, NSString *)) {
    if (!done) return;
    NSString *provider = [Str(engine) copy];
    NSString *app = [Key(Dict(credentials)[@"id"]) copy];
    NSString *secret = [Key(Dict(credentials)[@"secret"]) copy];
    NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.URLCache = nil;
    cfg.URLCredentialStorage = nil;
    cfg.HTTPCookieStorage = nil;
    cfg.HTTPShouldSetCookies = NO;
    cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    cfg.timeoutIntervalForRequest = 20;
    cfg.timeoutIntervalForResource = 40;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg delegate:[SSFullOCRTransport new] delegateQueue:nil];
    task.cancellable = YES;
    void (^finish)(NSString *, NSString *) = ^(NSString *text, NSString *error) {
        [session finishTasksAndInvalidate];
        dispatch_async(dispatch_get_main_queue(), ^{
            task.cancellationHandler = nil;
            if (task.cancelled) done(nil,@"已取消识别。");
            else done(text,error);
        });
    };
    void (^parse)(NSDictionary *,NSString *) = ^(NSDictionary *j,NSString *error) {
        NSString *text = error ? nil : Parse(provider,j);
        if (text.length) finish(text,nil);
        else finish(nil,error ?: (text ? @"未识别到文字。" : Failed));
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        @autoreleasepool {
            if (task.cancelled) { finish(nil,@"已取消识别。"); return; }
            BOOL paddle = [provider isEqual:@"paddle"];
            if (!provider || ![@[@"baidu", @"youdao", @"tencent", @"paddle"] containsObject:provider]) {
                finish(nil,@"暂不支持此云端识别引擎。"); return;
            }
            if ((!paddle && !app) || !secret) { finish(nil,@"请在设置中检查云端识别凭据。"); return; }
            NSData *jpeg = [image isKindOfClass:UIImage.class] ? Encode(image,task) : nil;
            if (!jpeg || task.cancelled) { finish(nil,@"图片过大或无法编码，请缩小识别范围。"); return; }
            if (paddle) {
                Paddle(session,task,secret,jpeg,nil,NSProcessInfo.processInfo.systemUptime+90,finish);
                return;
            }
            NSString *img = [jpeg base64EncodedStringWithOptions:0];
            if ([provider isEqual:@"baidu"]) {
                NSURLRequest *auth = Post(@"https://aip.baidubce.com/oauth/2.0/token", @{@"grant_type":@"client_credentials", @"client_id":app, @"client_secret":secret});
                Send(session,task,auth,^(NSDictionary *j, NSString *error) {
                    NSString *token = Key(j[@"access_token"]);
                    if (!token || j[@"error"] || error || task.cancelled) { finish(nil,error ?: Failed); return; }
                    NSString *url = [@"https://aip.baidubce.com/rest/2.0/ocr/v1/general_basic?access_token=" stringByAppendingString:Esc(token)];
                    Send(session,task,Post(url,@{@"image":img, @"language_type":@"CHN_ENG"}),parse);
                });
            } else {
                NSURLRequest *r = [provider isEqual:@"youdao"] ? Youdao(img,app,secret) : Tencent(img,app,secret);
                Send(session,task,r,parse);
            }
        }
    });
}
