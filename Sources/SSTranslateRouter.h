#pragma once
#import "../Shared/SSBroker.h"
#import "SSAppleTranslate.h"
#import "SSCloudSettings.h"

static inline BOOL SSTRouteActive(UIWindow *window) {
    UIApplication *app = UIApplication.sharedApplication;
    return window.isKeyWindow && !window.hidden && window.windowScene &&
        window.windowScene.activationState == UISceneActivationStateForegroundActive &&
        !window.windowScene.screen.isCaptured && app.applicationState == UIApplicationStateActive && app.protectedDataAvailable;
}

// Main thread. The status request contains no selection; only a confirmed sheet sends text.
static inline void SSTTranslateSelection(UIViewController *host, NSString *text, void (^failure)(NSString *)) {
    UIWindow *window = host.viewIfLoaded.window;
    if (!SSTRouteActive(window)) return;
    NSString *selection = [text copy];
    SSCallBroker(@{@"op":@"status"}, ^(NSDictionary *response) {
        if (host.viewIfLoaded.window != window || !SSTRouteActive(window)) return;
        id error = response[@"error"], engine = response[@"TranslateEngine"];
        if (error) {
            if (failure) failure([error isKindOfClass:NSString.class] ? error : @"无法读取翻译设置。");
        } else if ([engine isEqual:@"apple"]) {
            SSAppleTranslate(selection, host, failure);
        } else if (!SSCloudFromSettings(host, selection, engine) && failure) {
            failure(@"无法打开翻译面板，请检查选文、当前页面和引擎设置。");
        }
    });
}
