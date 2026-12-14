#import "SSTranslationTask.h"
#import "../Prefs/SSCloud.h"
#import "../Prefs/SSKeys.h"

@implementation SS17TranslationTask {
    __weak UIWindow *_window;
    SSOnlineEngine _engine, _preference;
    SS17AppleOnline *_apple;
    NSURLSessionDataTask *_cloud;
    SSOnlineReply _reply;
    void (^_progress)(NSUInteger,NSUInteger);
    NSArray<NSString *> *_parts;
    NSMutableString *_output;
    BOOL _chinese, _used;
    NSUInteger _position;
}
- (instancetype)initWithWindow:(UIWindow *)window engine:(SSOnlineEngine)engine {
    if ((self = [super init])) {
        _window = window;
        _engine = engine;
        _preference = SSCurrentEngine();
    }
    return self;
}
- (void)dealloc { [_apple cancel]; [_cloud cancel]; }
- (void)cancel {
    _reply = nil; _progress = nil;
    [_apple cancel]; _apple = nil;
    [_cloud cancel]; _cloud = nil;
    _parts = nil; _output = nil;
}
- (void)finish:(NSString *)value error:(NSString *)error {
    SSOnlineReply callback = _reply;
    [self cancel];
    if (callback) callback(value,error);
}
- (BOOL)validOwner {
    return SSOnlineWindow(_window) && _preference != SSEngineNone && _preference == SSCurrentEngine();
}
- (void)nextPart {
    if (!_reply) return;
    if (![self validOwner]) { [self finish:nil error:@"窗口或翻译设置已改变，请重试。"]; return; }
    NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    while (_position < _parts.count && ![_parts[_position] stringByTrimmingCharactersInSet:space].length) {
        [_output appendString:_parts[_position++]];
    }
    if (_position == _parts.count) { [self finish:_output.copy error:nil]; return; }
    NSUInteger index = _position;
    NSString *part = _parts[index];
    NSString *text = [part stringByTrimmingCharactersInSet:space];
    NSRange r = [part rangeOfString:text options:NSLiteralSearch];
    if (r.location == NSNotFound || [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>5000) {
        [self finish:nil error:@"请缩短选文后重试。"]; return;
    }
    if (_progress) _progress(index+1,_parts.count);
    if (!_reply) return;
    __weak typeof(self) weak = self;
    SSOnlineReply done = ^(NSString *value, NSString *error) {
        SS17TranslationTask *job = weak;
        if (!job || !job->_reply || index != job->_position) return;
        job->_apple = nil; job->_cloud = nil;
        if (![job validOwner]) { [job finish:nil error:@"窗口或翻译设置已改变，请重试。"]; return; }
        if (error || !value.length) { [job finish:nil error:error ?: @"没有取得译文，请重试。"]; return; }
        [job->_output appendString:[part substringToIndex:r.location]];
        [job->_output appendString:value];
        [job->_output appendString:[part substringFromIndex:NSMaxRange(r)]];
        job->_position++;
        if (job->_position == job->_parts.count) { [job finish:job->_output.copy error:nil]; return; }
        int64_t delay = job->_engine == SSEngineBaidu ? 1100*NSEC_PER_MSEC : 0;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,delay),dispatch_get_main_queue(), ^{ [weak nextPart]; });
    };
    if (_engine == SSEngineApple) {
        _apple = [SS17AppleOnline new];
        [_apple startText:text toChinese:_chinese reply:done];
    } else if (_engine == SSEngineAppleOffline) {
        _apple = (SS17AppleOnline *)[SS17AppleOffline new];
        [(SS17AppleOffline *)_apple startText:text toChinese:_chinese reply:done];
    } else if (SSIsAPI(_engine)) {
        NSInteger provider = _engine-1;
        NSDictionary *keys = SSReadKeys(provider);
        if (!keys) { [self finish:nil error:@"当前应用未配置此引擎，请检查 API 配置。"] ; return; }
        _cloud = SSCloudStart(provider,text,_chinese,keys[@"id"],keys[@"key"],done);
    } else { [self finish:nil error:@"翻译已关闭。"] ; }
}
- (void)start:(NSString *)source chinese:(BOOL)chinese progress:(void (^)(NSUInteger,NSUInteger))progress reply:(SSOnlineReply)reply {
    if (!reply) return;
    if (_used) { reply(nil,@"翻译任务已结束。"); return; }
    _used = YES;
    if (![source stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
        reply(nil,@"没有可翻译的文字。"); return;
    }
    if ([source lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > SSOnlineMaxBytes) {
        reply(nil,@"文字过长，请分段选择。"); return;
    }
    _chinese = chinese;
    _parts = SSOnlineChunks(source);
    _output = [NSMutableString string]; _reply = [reply copy]; _progress = [progress copy];
    [self nextPart];
}
@end
