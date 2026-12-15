#pragma once
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, SSCloudEngine) {
    SSCloudBaidu, SSCloudYoudao, SSCloudDeepL
};
// Main thread. A user translation action opens the sheet and starts one request.
FOUNDATION_EXPORT BOOL SSShowCloudTranslation(UIViewController *presenter, NSString *text, SSCloudEngine engine);
FOUNDATION_EXPORT BOOL SSShowFullTranslation(UIViewController *presenter, NSString *text, SSCloudEngine engine);
