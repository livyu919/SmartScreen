#import "../Shared/SSAIWire.h"
// AI HTTPS transport runs in SpringBoard, while the front-app UI stays in its host process.
#import <Foundation/Foundation.h>
#import <notify.h>
#import <os/log.h>
#import "../Shared/SSSpringBoardMailbox.h"
#import "../Shared/SSBroker.h"
#import "SSSpringBoardCredentials.h"

@interface SSSpringBoardAITransport : NSObject <NSURLSessionTaskDelegate>
@end
@implementation SSSpringBoardAITransport
- (void)URLSession:(__unused NSURLSession *)session task:(__unused NSURLSessionTask *)task willPerformHTTPRedirection:(__unused NSHTTPURLResponse *)response newRequest:(__unused NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion { completion(nil); }
@end
static NSMutableSet<NSString *> *SSSBActiveIDs;
static NSMutableDictionary<NSString *,NSURLSessionDataTask *> *SSSBTasks;
static BOOL SSSBText(id value,NSUInteger limit,BOOL emptyOK) { return [value isKindOfClass:NSString.class] && [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=limit && (emptyOK || [value length]>0); }
static NSURLSessionDataTask *SSSBStartAnswer(NSDictionary *payload, void (^completion)(NSDictionary *)) {
    NSString *mode=payload[@"mode"] ?: @"chat";
    BOOL modelList=[mode isEqual:@"models"],testOnly=[mode isEqual:@"test"];
    NSString *base=payload[@"base"],*model=payload[@"model"],*prompt=payload[@"prompt"],*text=payload[@"text"];
    NSString *key=nil;OSStatus credentialStatus=SSSBReadPluginAPIKey(base,&key);
    if(credentialStatus||!key.length){completion(@{@"error":@"SpringBoard 无法读取插件 API Key（钥匙串组或凭据未配置）"});return nil;}
    NSData *jpeg=payload[@"jpeg"]; NSArray *history=payload[@"history"] ?: @[];
    NSURLComponents *components=[NSURLComponents componentsWithString:base];
    if(!key.length){completion(@{@"error":@"SpringBoard 尚未取得本次 AI 密钥"});return nil;}
    if(![@[@"models",@"test",@"chat"] containsObject:mode]||![components.scheme.lowercaseString isEqual:@"https"]||!components.host.length||components.user||components.password||components.query||components.fragment||!components.URL||(!modelList&&!SSSBText(model,200,NO))||!SSSBText(key,4096,NO)||!SSSBText(prompt ?: @"",4000,YES)||!SSSBText(text ?: @"",12000,YES)||![history isKindOfClass:NSArray.class]||history.count>8||(jpeg&&(![jpeg isKindOfClass:NSData.class]||!jpeg.length||jpeg.length>1000000))||(testOnly&&(history.count||jpeg.length))) {completion(@{@"error":@"SpringBoard 请求参数无效"});return nil;}
    NSString *problem=nil;
    for (id t in history) if(![t isKindOfClass:NSDictionary.class] || !SSSBText(t[@"text"],12000,YES) || !SSSBText(t[@"answer"],60000,NO) || (t[@"jpeg"] && (![t[@"jpeg"] isKindOfClass:NSData.class] || [t[@"jpeg"] length]>1000000))) { completion(@{@"error":@"对话上下文无效"});return nil; }
    NSString *question=testOnly ? ([SSWireKind(base) isEqual:@"search"] ? @"腾讯云" : @"请回复连接成功") : text;
    NSURLRequest *request=SSWireRequest(base,key,model,modelList,prompt,question,jpeg,history,&problem);
    if(!request){completion(@{@"error":problem ?: @"请求无效"});return nil;}
    NSURLSessionConfiguration *configuration=NSURLSessionConfiguration.ephemeralSessionConfiguration;configuration.timeoutIntervalForRequest=60;configuration.timeoutIntervalForResource=60;configuration.URLCache=nil;configuration.HTTPCookieStorage=nil;configuration.URLCredentialStorage=nil;
    NSURLSession *session=[NSURLSession sessionWithConfiguration:configuration delegate:[SSSpringBoardAITransport new] delegateQueue:nil];
    NSURLSessionDataTask *task=[session dataTaskWithRequest:request completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){
        NSInteger status=[(NSHTTPURLResponse *)response statusCode];NSDictionary *answer=nil;
        if(error)answer=@{@"error":@"AI 网络请求失败或超时"};else if(status<200||status>=300)answer=@{@"error":[NSString stringWithFormat:@"AI 接口 HTTP %ld",(long)status]};else if(!data.length||data.length>4194304)answer=@{@"error":@"AI 响应为空或过大"};
        else { NSString *issue=nil;id result=SSWireResult(data,base,modelList,&issue);answer=result?@{@"result":result}:@{@"error":issue ?: @"无结果"}; }
        [session finishTasksAndInvalidate];if(completion)completion(answer);
    }];[task resume];return task;
}
static void SSSBReport(NSString *identifier,NSDictionary *result) {
    NSMutableDictionary *body=[@{@"op":@"aiSpringBoardResult",@"id":identifier} mutableCopy];
    id value=result[@"result"];
    if([value isKindOfClass:NSString.class] && SSSBText(value,60000,NO)) body[@"result"]=value;
    else if([value isKindOfClass:NSArray.class] && [value count]<=2048){NSUInteger total=0;BOOL valid=YES;for(id item in value){if(!SSSBText(item,200,NO)){valid=NO;break;}total+=[item lengthOfBytesUsingEncoding:NSUTF8StringEncoding];if(total>200000){valid=NO;break;}}if(valid)body[@"result"]=value;else body[@"error"]=@"模型列表格式或大小无效";}
    else body[@"error"]=SSSBText(result[@"error"],1024,NO)?result[@"error"]:@"SpringBoard AI 请求失败";
    SSCallBroker(body,^(__unused NSDictionary *reply){});
}
static void SSSBDrainCancels(void) {
    NSString *directory=SSSBMailboxPath();NSArray *files=[[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory error:NULL];NSUInteger count=0;
    for(NSString *file in files){if(++count>128)break;if(![file hasSuffix:@".cancel"]||file.length!=43)continue;NSString *identifier=[file substringToIndex:36];if(!SSSBValidID(identifier))continue;NSDictionary *cancel=SSSBRead(identifier,@"cancel");if(![cancel[@"id"] isEqual:identifier])continue;SSSBDelete(identifier,@"cancel");SSSBDelete(identifier,@"req");SSSBDelete(identifier,@"res");NSURLSessionDataTask *task=SSSBTasks[identifier];[task cancel];[SSSBTasks removeObjectForKey:identifier];[SSSBActiveIDs removeObject:identifier];}
}
static void SSSBDrainRequests(void) {
    if(!SSSBActiveIDs)SSSBActiveIDs=[NSMutableSet set];if(!SSSBTasks)SSSBTasks=[NSMutableDictionary dictionary];
    NSString *directory=SSSBMailboxPath();if(!directory)return;SSSBDrainCancels();
    NSArray<NSString *> *files=[[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory error:NULL];NSUInteger count=0;
    for(NSString *file in files){
        if(++count>128)break;if(![file hasSuffix:@".req"]||file.length!=40)continue;
        NSString *identifier=[file substringToIndex:36];if(!SSSBValidID(identifier)||[SSSBActiveIDs containsObject:identifier])continue;
        NSDictionary *envelope=SSSBRead(identifier,@"req");SSSBDelete(identifier,@"req");
        if(![envelope[@"id"] isEqual:identifier]||![envelope[@"payload"] isKindOfClass:NSDictionary.class])continue;
        NSTimeInterval created=[envelope[@"created"] doubleValue];
        if(created<=0||NSDate.date.timeIntervalSince1970-created>70){SSSBReport(identifier,@{@"error":@"SpringBoard 请求已过期"});continue;}
        [SSSBActiveIDs addObject:identifier];
        NSMutableDictionary *payload=[envelope[@"payload"] mutableCopy];
        NSURLSessionDataTask *task=SSSBStartAnswer(payload,^(NSDictionary *result){
            dispatch_async(dispatch_get_main_queue(),^{
                if(![SSSBActiveIDs containsObject:identifier])return;
                [SSSBActiveIDs removeObject:identifier];[SSSBTasks removeObjectForKey:identifier];
                SSSBReport(identifier,result);
            });
        });
        if(task)SSSBTasks[identifier]=task;
    }
}
__attribute__((constructor)) static void SSSpringBoardAIStart(void) {
    @autoreleasepool {
        if(![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"])return;
        dispatch_async(dispatch_get_main_queue(),^{static int requestToken=NOTIFY_TOKEN_INVALID,cancelToken=NOTIFY_TOKEN_INVALID;notify_register_dispatch(SSSBRequestNotification,&requestToken,dispatch_get_main_queue(),^(__unused int e){SSSBDrainRequests();});notify_register_dispatch("com.user.smartscreen.ai.sb.cancel",&cancelToken,dispatch_get_main_queue(),^(__unused int e){SSSBDrainRequests();});SSSBDrainRequests();});
    }
}
