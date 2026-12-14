#import "SSOnlineTranslation.h"
#import <dlfcn.h>

@interface SS17OfflineRequest : NSObject
- (instancetype)initWithSourceLocale:(NSLocale *)source targetLocale:(NSLocale *)target;
- (void)setText:(NSAttributedString *)text;
- (void)setCompletionHandler:(void (^)(id result, NSError *error))handler;
- (void)setIsFinal:(BOOL)value;
@property(nonatomic) BOOL forcedOfflineTranslation;
@end

@interface SS17OfflineTranslator : NSObject
- (void)translate:(id)request;
@end

static NSError *SS17OfflineError(NSInteger code) {
    NSString *message;
    switch (code) {
        case 1: message = @"本机翻译不可用，请先打开系统「翻译」App 并下载语言包"; break;
        case 3: message = @"本机翻译失败，请在系统「翻译」App 确认语言包已下载"; break;
        case 8: message = @"本机翻译超时，请确认已下载语言包"; break;
        case 9: message = @"本机翻译不能在主线程执行"; break;
        case 16: message = @"本机翻译异常"; break;
        default: message = @"翻译失败"; break;
    }
    return [NSError errorWithDomain:@"SSFT" code:code userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSString *SS17OfflineResult(id value, NSUInteger depth) {
    if (!value || depth > 4) return nil;
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSAttributedString.class]) return [value string];
    if ([value isKindOfClass:NSArray.class]) {
        for (id item in value) {
            NSString *result = SS17OfflineResult(item, depth + 1);
            if (result.length) return result;
        }
        return nil;
    }
    for (NSString *key in @[@"translations", @"translatedText", @"translatedString", @"translation", @"attributedText", @"text", @"paragraphs"]) {
        @try {
            id nested = [value isKindOfClass:NSDictionary.class] ? value[key] : ([value respondsToSelector:NSSelectorFromString(key)] ? [value valueForKey:key] : nil);
            NSString *result = SS17OfflineResult(nested, depth + 1);
            if (result.length) return result;
        } @catch (__unused NSException *exception) {}
    }
    return nil;
}

static void SS17ConfigureOfflineRequest(id request) {
    for (NSString *key in @[@"isOnDevice", @"useOnDeviceOnly", @"offline", @"isOfflineTranslation", @"onDeviceOnly", @"usesOnDeviceTranslation", @"preferOnDevice"]) {
        @try { [request setValue:@YES forKey:key]; } @catch (__unused NSException *exception) {}
    }
}

@implementation SS17AppleOffline {
    SS17OfflineRequest *_request;
    id _engine;
    SSOnlineReply _reply;
    BOOL _started, _cancelled;
    dispatch_queue_t _queue;
}
- (instancetype)init {
    if ((self = [super init])) _queue = dispatch_queue_create("com.user.smartscreen.offline", DISPATCH_QUEUE_SERIAL);
    return self;
}
- (void)cancel {
    dispatch_async(_queue, ^{ self->_cancelled = YES; self->_reply = nil; self->_request = nil; self->_engine = nil; });
}
- (void)finish:(NSString *)value error:(NSError *)error {
    SSOnlineReply reply = _reply;
    _reply = nil; _request = nil; _engine = nil;
    if (reply) dispatch_async(dispatch_get_main_queue(), ^{
        NSString *message = error ? [NSString stringWithFormat:@"%@（%@ %ld）", error.localizedDescription, error.domain, (long)error.code] : nil;
        reply(value, message);
    });
}
- (void)startText:(NSString *)text toChinese:(BOOL)chinese reply:(SSOnlineReply)reply {
    if (!reply) return;
    dispatch_async(_queue, ^{ if (!self->_cancelled) [self run:text chinese:chinese reply:reply]; });
}
- (void)run:(NSString *)text chinese:(BOOL)chinese reply:(SSOnlineReply)reply {
    if ([NSThread isMainThread]) { reply(nil, SS17OfflineError(9).localizedDescription); return; }
    if (_reply || _started || !text.length) { reply(nil, SS17OfflineError(16).localizedDescription); return; }
    _started = YES; _reply = [reply copy];
    @try {
        dlopen("/System/Library/PrivateFrameworks/Translation.framework/Translation", RTLD_LAZY | RTLD_LOCAL);
        Class requestClass = NSClassFromString(@"_LTTextTranslationRequest");
        Class translatorClass = NSClassFromString(@"_LTTranslator");
        if (!requestClass || !translatorClass) { [self finish:nil error:SS17OfflineError(1)]; return; }
        _engine = [translatorClass new];
        if (![_engine respondsToSelector:@selector(translate:)] || ![requestClass instancesRespondToSelector:@selector(initWithSourceLocale:targetLocale:)]) { [self finish:nil error:SS17OfflineError(1)]; return; }
        NSLocale *source = [NSLocale localeWithLocaleIdentifier:chinese ? @"en_US" : @"zh_CN"];
        NSLocale *target = [NSLocale localeWithLocaleIdentifier:chinese ? @"zh_CN" : @"en_US"];
        _request = [[requestClass alloc] initWithSourceLocale:source targetLocale:target];
        SS17ConfigureOfflineRequest(_request);
        if (![_request respondsToSelector:@selector(setForcedOfflineTranslation:)] || ![_request respondsToSelector:@selector(forcedOfflineTranslation)] || ![_request respondsToSelector:@selector(setCompletionHandler:)]) {
            [self finish:nil error:SS17OfflineError(1)]; return;
        }
        _request.forcedOfflineTranslation = YES;
        if (!_request.forcedOfflineTranslation) { [self finish:nil error:SS17OfflineError(1)]; return; }
        // iOS 17 has no verified offline-only contract for this private request.
        [self finish:nil error:[NSError errorWithDomain:@"com.user.smartscreen.translation" code:1 userInfo:@{NSLocalizedDescriptionKey:@"尚未验证系统可保证离线翻译，未提交选文。"}]];
        return;
        [_request setText:[[NSAttributedString alloc] initWithString:text]];
        if ([_request respondsToSelector:@selector(setIsFinal:)]) [_request setIsFinal:YES];
        __weak typeof(self) weak = self;
        dispatch_queue_t queue = _queue;
        [_request setCompletionHandler:^(id result, NSError *error) {
            dispatch_async(queue, ^{
                SS17AppleOffline *job = weak;
                if (!job || !job->_reply) return;
                if (error) { [job finish:nil error:error]; return; }
                NSString *value = nil;
                @try { value = SS17OfflineResult(result, 0); } @catch (__unused NSException *exception) {}
                if ([value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) [job finish:value error:nil];
                else [job finish:nil error:SS17OfflineError(3)];
            });
        }];
        [_engine translate:_request];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), queue, ^{
            SS17AppleOffline *job = weak;
            if (job && job->_reply) [job finish:nil error:SS17OfflineError(8)];
        });
    } @catch (__unused NSException *exception) { [self finish:nil error:SS17OfflineError(16)]; }
}
@end
