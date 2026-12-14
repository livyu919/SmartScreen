#pragma once
#import <UIKit/UIKit.h>
#import <dlfcn.h>

@protocol SS17NativePanel <NSObject>
+ (BOOL)isAvailable;
- (void)setText:(NSAttributedString *)text;
@end

static inline BOOL SS17RequestDeviceOnly(id object) {
    for (NSString *key in @[@"isOnDeviceOnly", @"onDeviceOnly"]) {
        @try {
            if (![object respondsToSelector:NSSelectorFromString(key)]) continue;
            [object setValue:@YES forKey:key];
            if ([[object valueForKey:key] isEqual:@YES]) return YES;
        } @catch (__unused NSException *exception) {}
    }
    return NO;
}

static inline void SSAppleTranslate(NSString *text, UIViewController *presenter, void (^failure)(NSString *)) {
    NSCAssert(NSThread.isMainThread, @"Present on main thread");
    void (^fail)(NSString *) = ^(NSString *message){ if (failure) failure(message); };
    if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) return fail(@"请先选择文字");
    UIViewController *host = presenter;
    while (host.presentedViewController) host = host.presentedViewController;
    if (!host.viewIfLoaded.window.isKeyWindow || host.view.window.windowScene.activationState != UISceneActivationStateForegroundActive || host.view.window.windowScene.screen.isCaptured || !UIApplication.sharedApplication.protectedDataAvailable || host.isBeingPresented || host.isBeingDismissed) return fail(@"当前页面尚未就绪");
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dlopen("/System/Library/PrivateFrameworks/TranslationUIServices.framework/TranslationUIServices", RTLD_LAZY | RTLD_LOCAL); });
    @try {
        Class cls = NSClassFromString(@"LTUITranslationViewController");
        if (![cls isSubclassOfClass:UIViewController.class] || ![cls respondsToSelector:@selector(isAvailable)] || ![(Class<SS17NativePanel>)cls isAvailable]) return fail(@"当前系统或应用无法使用 Apple 原生翻译");
        if ([host isKindOfClass:cls]) return fail(@"翻译面板已打开");
        UIViewController<SS17NativePanel> *panel = [[cls alloc] init];
        BOOL requested = SS17RequestDeviceOnly(panel);
        if (!requested) {
            id meta = [NSClassFromString(@"LTUISourceMeta") new];
            if (SS17RequestDeviceOnly(meta)) {
                [panel setValue:meta forKey:@"sourceMeta"];
                requested = SS17RequestDeviceOnly([panel valueForKey:@"sourceMeta"]);
            }
        }
        if (!requested) return fail(@"此系统无法设置仅设备端翻译，未提交选文。");
        if (![panel respondsToSelector:@selector(setText:)]) return fail(@"此系统无法接收翻译选文");
        [panel setText:[[NSAttributedString alloc] initWithString:text]];
        panel.modalPresentationStyle = UIModalPresentationPageSheet;
        panel.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
        panel.sheetPresentationController.prefersGrabberVisible = YES;
        [host presentViewController:panel animated:YES completion:nil];
    } @catch (__unused NSException *exception) { fail(@"系统翻译接口不可用"); }
}
