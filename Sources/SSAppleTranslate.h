#pragma once
#import <UIKit/UIKit.h>
#import <dlfcn.h>

@protocol SS17NativePanel <NSObject>
+ (BOOL)isAvailable;
- (void)setText:(NSAttributedString *)text;
@end

static inline BOOL SSTRouteActive(UIWindow *window) {
    UIApplication *app = UIApplication.sharedApplication;
    return window.isKeyWindow && !window.hidden && window.windowScene &&
        window.windowScene.activationState == UISceneActivationStateForegroundActive &&
        !window.windowScene.screen.isCaptured && app.applicationState == UIApplicationStateActive && app.protectedDataAvailable;
}

static inline void SSAppleTranslate(NSString *text, UIViewController *host, BOOL fallback, void (^failure)(NSString *)) {
    NSCAssert(NSThread.isMainThread, @"Present on main thread");
    void (^fail)(NSString *) = ^(NSString *message){ if (failure) failure(message); };
    if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) return fail(@"请先选择文字");
    UIWindow *window = host.viewIfLoaded.window;
    if (!SSTRouteActive(window) || host.presentedViewController || host.isBeingPresented || host.isBeingDismissed) return;
    NSString *message = @"自动识别原文 → 系统所选语言。系统可能将文字发送给 Apple，并产生流量费用。";
    if (fallback) message = [@"无法读取默认引擎。本次可改用 Apple，不会修改设置。\n\n" stringByAppendingString:message];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"使用 Apple 翻译？" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"使用 Apple 翻译" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        void (^openPanel)(void) = ^{
            if (host.viewIfLoaded.window != window || !SSTRouteActive(window) || host.isBeingDismissed || host.presentedViewController) return;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ dlopen("/System/Library/PrivateFrameworks/TranslationUIServices.framework/TranslationUIServices", RTLD_LAZY | RTLD_LOCAL); });
            @try {
                Class cls = NSClassFromString(@"LTUITranslationViewController");
                if (![cls isSubclassOfClass:UIViewController.class] || ![cls respondsToSelector:@selector(isAvailable)] || ![(Class<SS17NativePanel>)cls isAvailable]) return fail(@"当前系统或应用无法使用 Apple 原生翻译");
                if ([host isKindOfClass:cls]) return fail(@"翻译面板已打开");
                UIViewController<SS17NativePanel> *panel = [[cls alloc] init];
                if (![panel respondsToSelector:@selector(setText:)]) return fail(@"此系统无法接收翻译选文");
                [panel setText:[[NSAttributedString alloc] initWithString:text]];
                panel.modalPresentationStyle = UIModalPresentationPageSheet;
                panel.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
                panel.sheetPresentationController.prefersGrabberVisible = YES;
                [host presentViewController:panel animated:YES completion:nil];
            } @catch (__unused NSException *exception) { fail(@"系统翻译接口不可用"); }
        };
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *current = host.presentedViewController;
            if ([current isKindOfClass:UIAlertController.class] && current.isBeingDismissed && [current.transitionCoordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context){ if (!context.isCancelled) openPanel(); }]) return;
            openPanel();
        });
    }]];
    [host presentViewController:alert animated:YES completion:nil];
}
