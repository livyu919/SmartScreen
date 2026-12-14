#pragma once
#import "Panel.h"
#import "SSAppleTranslate.h"
#import "SSCloudSettings.h"

static inline void SSTTranslateSelection(UIViewController *host, NSString *text, void (^failure)(NSString *)) {
    if (!SSTRouteActive(host.viewIfLoaded.window) || host.presentedViewController || host.isBeingDismissed) return;
    NSString *engine = SSOptions()[@"translationProvider"];
    if ([engine isEqual:@"apple"]) {
        SSAppleTranslate(text, host, failure);
    } else if (![SSOptions()[@"onlineTranslation"] boolValue]) {
        if (failure) failure(@"第三方翻译已关闭，请在智慧识屏设置中允许或改选 Apple 翻译。");
    } else if (!SSCloudFromSettings(host, text, engine) && failure) {
        failure(@"无法打开翻译面板，请检查选文和翻译引擎。");
    }
}
