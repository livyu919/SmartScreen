#import "SSOnlineTranslation.h"
#import <Network/Network.h>
#import <dlfcn.h>

@protocol SS17OnlineRequest <NSObject>
- (instancetype)initWithSourceLocale:(NSLocale *)source targetLocale:(NSLocale *)target;
- (void)set_forcedOnlineTranslation:(BOOL)value;
- (BOOL)_forcedOnlineTranslation;
- (void)setText:(NSAttributedString *)text;
- (void)setCompletionHandler:(void (^)(id,NSError *))handler;
- (void)setIsFinal:(BOOL)value;
@end
@protocol SS17OnlineTranslator <NSObject>
- (void)translate:(id)request;
@end

static NSString *SSAppleResult(id value, NSUInteger depth) {
    if (!value || depth > 4) return nil;
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSAttributedString.class]) return [value string];
    if ([value isKindOfClass:NSArray.class]) {
        for (id entry in value) {
            NSString *candidate = SSAppleResult(entry,depth+1);
            if (candidate.length) return candidate;
        }
        return nil;
    }
    for (NSString *key in @[@"translations",@"translatedText",@"translatedString",@"translation",@"attributedText",@"text",@"paragraphs"]) {
        if ([value isKindOfClass:NSDictionary.class]) {
            NSString *nested = SSAppleResult(value[key], depth+1);
            if (nested.length) return nested;
            continue;
        }
        if (![value respondsToSelector:NSSelectorFromString(key)]) continue;
        NSString *s = SSAppleResult([value valueForKey:key],depth+1);
        if (s.length) return s;
    }
    return nil;
}

@implementation SS17AppleOnline {
    nw_path_monitor_t _monitor;
    id<SS17OnlineRequest> _request;
    id<SS17OnlineTranslator> _engine;
    SSOnlineReply _reply;
    BOOL _started;
}
- (void)dealloc {
    if (_monitor) nw_path_monitor_cancel(_monitor);
}
- (void)cancel {
    _reply = nil;
    if (_monitor) { nw_path_monitor_cancel(_monitor); _monitor = nil; }
    _request = nil;
    _engine = nil;
}
- (void)finish:(NSString *)value error:(NSString *)message {
    SSOnlineReply callback = _reply;
    if (!callback) return;
    [self cancel];
    if (!SSTranslationEnabled()) { callback(nil,@"翻译引擎已更改，请重试。"); return; }
    callback(value,message);
}
- (void)sendText:(NSString *)text chinese:(BOOL)chinese {
    if (!_reply || _started) return;
    _started = YES;
    if (!SSTranslationEnabled() || UIApplication.sharedApplication.applicationState != UIApplicationStateActive || !UIApplication.sharedApplication.protectedDataAvailable) {
        [self finish:nil error:@"当前无法发送，请返回前台重试。"]; return;
    }
    NSString *unsupported = @"此系统无法确认 iOS 在线模式，请选择其他翻译引擎。";
    @try {
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            dlopen("/System/Library/PrivateFrameworks/Translation.framework/Translation",RTLD_LAZY | RTLD_LOCAL);
            if (!NSClassFromString(@"_LTTextTranslationRequest") || !NSClassFromString(@"_LTTranslator"))
                dlopen("/System/Library/Frameworks/Translation.framework/Translation",RTLD_LAZY | RTLD_LOCAL);
        });
        Class type = NSClassFromString(@"_LTTextTranslationRequest");
        _engine = [NSClassFromString(@"_LTTranslator") new];
        if (![_engine respondsToSelector:@selector(translate:)] || ![type instancesRespondToSelector:@selector(initWithSourceLocale:targetLocale:)]) {
            [self finish:nil error:unsupported]; return;
        }
        NSLocale *en = [NSLocale localeWithLocaleIdentifier:@"en_US"];
        NSLocale *zh = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
        _request = [(id<SS17OnlineRequest>)[type alloc] initWithSourceLocale:(chinese ? en : zh) targetLocale:(chinese ? zh : en)];
        if (![_request respondsToSelector:@selector(set_forcedOnlineTranslation:)] ||
            ![_request respondsToSelector:@selector(_forcedOnlineTranslation)] ||
            ![_request respondsToSelector:@selector(setText:)] || ![_request respondsToSelector:@selector(setCompletionHandler:)]) {
            [self finish:nil error:unsupported]; return;
        }
        [_request set_forcedOnlineTranslation:YES];
        if (![_request _forcedOnlineTranslation]) { [self finish:nil error:unsupported]; return; }
        [_request setText:[[NSAttributedString alloc] initWithString:text]];
        if ([_request respondsToSelector:@selector(setIsFinal:)]) [_request setIsFinal:YES];
        __weak typeof(self) weak = self;
        [_request setCompletionHandler:^(id result, NSError *error) {
            NSString *value = nil;
            @try { if (!error) value = SSAppleResult(result,0).copy; }
            @catch (__unused NSException *e) { value = nil; }
            dispatch_async(dispatch_get_main_queue(), ^{
                SS17AppleOnline *job = weak;
                if (!job || !job->_reply) return;
                if ([value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length)
                    [job finish:value error:nil];
                else [job finish:nil error:@"iOS 在线翻译失败，请检查网络或更换引擎。"];
            });
        }];
        if (![_request _forcedOnlineTranslation]) { [self finish:nil error:unsupported]; return; }
        [_engine translate:_request];
    } @catch (__unused NSException *e) {
        [self finish:nil error:unsupported];
    }
}
- (void)startText:(NSString *)text toChinese:(BOOL)chinese reply:(SSOnlineReply)reply {
    // One instance per operation. Cancellation and result delivery run on the main queue.
    if (!reply) return;
    if (_reply || _started || !text.length || !SSTranslationEnabled()) {
        reply(nil,@"请求已失效，请重新发起翻译。"); return;
    }
    _reply = [reply copy];
    _monitor = nw_path_monitor_create();
    if (!_monitor) { [self finish:nil error:@"无法检查网络状态。"]; return; }
    __weak typeof(self) weak = self;
    nw_path_monitor_set_queue(_monitor,dispatch_get_main_queue());
    nw_path_monitor_set_update_handler(_monitor, ^(nw_path_t path) {
        SS17AppleOnline *job = weak;
        if (!job || !job->_reply) return;
        if (nw_path_get_status(path) != nw_path_status_satisfied) {
            [job finish:nil error:@"当前没有可用网络，请联网后重试。"]; return;
        }
        [job sendText:text chinese:chinese];
    });
    nw_path_monitor_start(_monitor);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,20*NSEC_PER_SEC),dispatch_get_main_queue(), ^{
        [weak finish:nil error:@"iOS 在线翻译超时，请重试。"];
    });
}
@end
