#import <Foundation/Foundation.h>

// 0 百度，1 有道，2 DeepL（仅需 secret）。YES 英译简中，NO 中译英。
// 返回已启动的任务；参数错误返回 nil。主队列异步回调，结果和错误仅一个非空。
NSURLSessionDataTask *SSCloudStart(NSInteger provider, NSString *text, BOOL chinese,
                                 NSString *appID, NSString *secret,
                                 void (^finish)(NSString *result, NSString *error));
