#import <UIKit/UIKit.h>

// 调用前须取得上传同意。每次传入独立的 NSProgress；取消也在主线程回调一次。
// baidu: API Key / Secret Key；youdao: 应用 ID / 密钥；tencent: SecretId / SecretKey。
// paddle: 仅需 secret (AI Studio Access Token)。取消无法撤回已上传的图片或终止服务端处理。
FOUNDATION_EXPORT void SSFullOCR(UIImage *image, NSString *engine, NSDictionary *credentials,
                                 NSProgress *task, void (^done)(NSString *text, NSString *error));
