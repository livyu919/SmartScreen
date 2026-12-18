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
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:[components.URL URLByAppendingPathComponent:modelList?@"models":@"chat/completions"]];
    request.HTTPMethod=modelList?@"GET":@"POST";request.timeoutInterval=60;
    [request setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    if(!modelList){
        NSMutableArray *messages=[NSMutableArray arrayWithObject:@{@"role":@"system",@"content":prompt ?: @""}];
        void (^append)(NSString *,NSData *)=^(NSString *question,NSData *image){id content=question ?: @"";if(image.length)content=@[@{@"type":@"text",@"text":question ?: @""},@{@"type":@"image_url",@"image_url":@{@"url":[@"data:image/jpeg;base64," stringByAppendingString:[image base64EncodedStringWithOptions:0]]}}];[messages addObject:@{@"role":@"user",@"content":content}];};
        if(!testOnly)for(id turn in history){if(![turn isKindOfClass:NSDictionary.class]||!SSSBText(turn[@"text"],12000,YES)||!SSSBText(turn[@"answer"],60000,NO)||(turn[@"jpeg"]&&(![turn[@"jpeg"] isKindOfClass:NSData.class]||[turn[@"jpeg"] length]>1000000))){completion(@{@"error":@"对话上下文无效"});return nil;}append(turn[@"text"],turn[@"jpeg"]);[messages addObject:@{@"role":@"assistant",@"content":turn[@"answer"]}];}
        append(testOnly?@"请回复：连接成功":text,jpeg);
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        request.HTTPBody=[NSJSONSerialization dataWithJSONObject:@{@"model":model,@"messages":messages,@"temperature":@0.2,@"max_tokens":@1500} options:0 error:NULL];
        if(!request.HTTPBody||request.HTTPBody.length>8000000){completion(@{@"error":@"AI 请求内容过大"});return nil;}
    }
    NSURLSessionConfiguration *configuration=NSURLSessionConfiguration.ephemeralSessionConfiguration;configuration.timeoutIntervalForRequest=60;configuration.timeoutIntervalForResource=60;configuration.URLCache=nil;configuration.HTTPCookieStorage=nil;configuration.URLCredentialStorage=nil;
    NSURLSession *session=[NSURLSession sessionWithConfiguration:configuration delegate:[SSSpringBoardAITransport new] delegateQueue:nil];
    NSURLSessionDataTask *task=[session dataTaskWithRequest:request completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){
        NSInteger status=[(NSHTTPURLResponse *)response statusCode];NSDictionary *answer=nil;
        if(error)answer=@{@"error":@"AI 网络请求失败或超时"};else if(status<200||status>=300)answer=@{@"error":[NSString stringWithFormat:@"AI 接口 HTTP %ld",(long)status]};else if(!data.length||data.length>4194304)answer=@{@"error":@"AI 响应为空或过大"};
        else {id json=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];id rows=[json isKindOfClass:NSDictionary.class]?json[modelList?@"data":@"choices"]:nil;if(![rows isKindOfClass:NSArray.class])answer=@{@"error":@"AI 响应格式无效"};else if(modelList){NSMutableOrderedSet *ids=[NSMutableOrderedSet orderedSet];for(id row in rows)if([row isKindOfClass:NSDictionary.class]&&SSSBText(row[@"id"],200,NO))[ids addObject:row[@"id"]];answer=@{@"result":ids.array};}else{id first=[rows firstObject];id message=[first isKindOfClass:NSDictionary.class]?first[@"message"]:nil;id content=[message isKindOfClass:NSDictionary.class]?message[@"content"]:nil;answer=[content isKindOfClass:NSString.class]&&[content length]?@{@"result":content}:@{@"error":@"AI 响应格式无效"};}}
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
        if(task)SSSBTasks[identifier]=task;else [SSSBActiveIDs removeObject:identifier];
    }
}
__attribute__((constructor)) static void SSSpringBoardAIStart(void) {
    @autoreleasepool {
        if(![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"])return;
        dispatch_async(dispatch_get_main_queue(),^{static int requestToken=NOTIFY_TOKEN_INVALID,cancelToken=NOTIFY_TOKEN_INVALID;notify_register_dispatch(SSSBRequestNotification,&requestToken,dispatch_get_main_queue(),^(__unused int e){SSSBDrainRequests();});notify_register_dispatch("com.user.smartscreen.ai.sb.cancel",&cancelToken,dispatch_get_main_queue(),^(__unused int e){SSSBDrainRequests();});SSSBDrainRequests();});
    }
}
