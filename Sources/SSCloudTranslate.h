#pragma once
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, SSCloudEngine) {
    SSCloudBaidu, SSCloudYoudao, SSCloudDeepL
};
// Main thread. Present a review sheet; sending requires a separate confirmation.
FOUNDATION_EXPORT BOOL SSShowCloudTranslation(UIViewController *presenter, NSString *text, SSCloudEngine engine);
