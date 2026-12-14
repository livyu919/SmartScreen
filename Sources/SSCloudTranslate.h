#pragma once
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, SSCloudEngine) {
    SSCloudBaidu, SSCloudYoudao, SSCloudDeepL
};
// Main thread. Pass a visible presenter. Returns NO for invalid input or a busy presenter.
// target uses the chosen provider's codes. nil defaults to simplified Chinese.
// Baidu: appID + secret. Youdao: appKey + secret. DeepL: nil + authKey.
FOUNDATION_EXPORT BOOL SSShowCloudTranslation(UIViewController *presenter, NSString *text,
    SSCloudEngine engine, NSString *target, NSString *appID, NSString *secret);
