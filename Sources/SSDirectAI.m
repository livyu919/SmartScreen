// Legacy entry points retained for source compatibility. AI credentials are
// handled only by the local XPC service, never by the injected host process.
#import <Foundation/Foundation.h>
NSDictionary *SSDirectAIInfo(__unused NSString **issue) { return nil; }
NSURLSessionDataTask *SSDirectAIRequest(__unused NSString *action, __unused NSString *text, __unused NSData *jpeg, __unused NSArray *history, void (^done)(id,NSString *)) {
    if (done) done(nil,@"AI 请求必须通过本机代理服务");
    return nil;
}
