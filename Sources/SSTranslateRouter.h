#pragma once
#import "../Shared/SSBroker.h"
#import "SSAppleTranslate.h"
#import "SSCloudSettings.h"

static inline void SSTTranslateSelection(UIViewController *host, NSString *text, void (^failure)(NSString *)) {
    UIWindow *window = host.viewIfLoaded.window;
    if (!SSTRouteActive(window) || host.presentedViewController) return;
    NSString *selection = [text copy];
    // No selection goes to the broker until a cloud sheet is confirmed.
    SSCallBroker(@{@"op":@"status"}, ^(NSDictionary *response) {
        if (host.viewIfLoaded.window != window || !SSTRouteActive(window) || host.presentedViewController || host.isBeingDismissed) return;
        id engine = response[@"TranslateEngine"];
        if (response[@"error"] || ![engine isKindOfClass:NSString.class] || [engine isEqual:@"apple"]) {
            SSAppleTranslate(selection, host, response[@"error"] != nil || ![engine isEqual:@"apple"], failure);
        } else if (!SSCloudFromSettings(host, selection, engine) && failure) {
            failure(@"无法打开翻译面板，请检查选文、当前页面和引擎设置。");
        }
    });
}
