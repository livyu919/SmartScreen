#pragma once
#import "../Prefs/SSTranslateSettings.h"
#import "SSAppleTranslate.h"
#import "SSCloudSettings.h"

// All UIKit actions enter here on the main thread with their own foreground host.
static inline void SSTTranslateSelection(UIViewController *host, NSString *text, void (^failure)(NSString *)) {
    UIWindow *window = host.viewIfLoaded.window;
    if (!window.isKeyWindow || window.windowScene.activationState != UISceneActivationStateForegroundActive || window.windowScene.screen.isCaptured || !UIApplication.sharedApplication.protectedDataAvailable) return;
    OSStatus status = errSecSuccess;
    NSDictionary *prefs = SSTRead(&status);
    if (!prefs) {
        if (failure) failure([NSString stringWithFormat:@"当前应用无法读取翻译设置（%d）", (int)status]);
    } else if ([prefs[@"TranslateEngine"] isEqual:@"apple"]) {
        SSAppleTranslate(text,host,failure);
    } else if (!SSCloudFromSettings(host,text,prefs) && failure) {
        failure(@"无法打开翻译面板，请检查选文、当前页面和引擎设置。");
    }
}
