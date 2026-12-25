#pragma once
#import <UIKit/UIKit.h>
#import <dlfcn.h>

#import "../Shared/SSLanguages.h"
#import <objc/message.h>

// Only invoke supported setters with compatible parameter types.
static inline BOOL SSAppleOption(id obj, NSString *name, id value) {
    if (!obj) return NO;
    @try {
        SEL sel = NSSelectorFromString(name);
        if (![obj respondsToSelector:sel]) return NO;
        NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
        if (sig.numberOfArguments != 3 || sig.methodReturnType[0] != 'v') return NO;
        char type = [sig getArgumentTypeAtIndex:2][0];
        if ([value isKindOfClass:NSNumber.class]) {
            if (type != 'B' && type != 'c') return NO;
            ((void (*)(id,SEL,BOOL))objc_msgSend)(obj,sel,[value boolValue]);
        } else {
            if (type != '@') return NO;
            ((void (*)(id,SEL,id))objc_msgSend)(obj,sel,value);
        }
        return YES;
    } @catch (__unused NSException *exception) { return NO; }
}
static inline BOOL SSApplePreferDevice(id obj, NSInteger mode) {
    if (!mode) return NO;
    SSAppleOption(obj,@"setPreferOnDevice:",@YES);
    if (mode != 2) return NO;
    SSAppleOption(obj,@"setUsesOnDeviceTranslation:",@YES);
    BOOL accepted = SSAppleOption(obj,@"setIsOnDeviceOnly:",@YES);
    return SSAppleOption(obj,@"setOnDeviceOnly:",@YES) || accepted;
}
static inline BOOL SSAppleConfigure(id panel, NSString *text) {
    NSDictionary *prefs = SSLanguagePrefs();
    NSInteger mode = [prefs[@"AppleOfflineMode"] integerValue];
    NSString *tag = SSLanguageTarget(text,prefs).firstObject;
    if (!SSAppleOption(panel,@"setTargetLocale:",[NSLocale localeWithLocaleIdentifier:tag]))
        SSAppleOption(panel,@"setTargetLanguageIdentifier:",tag);
    BOOL accepted = NO;
    if (mode && [panel respondsToSelector:NSSelectorFromString(@"setSourceMeta:")]) {
        @try {
            id meta = [[NSClassFromString(@"LTUISourceMeta") alloc] init];
            if (meta) {
                BOOL requested = SSApplePreferDevice(meta,mode);
                if (SSAppleOption(panel,@"setSourceMeta:",meta)) accepted = requested;
            }
        } @catch (__unused NSException *exception) {}
    }
    return SSApplePreferDevice(panel,mode) || accepted || mode != 2;
}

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

static inline void SSAppleTranslate(NSString *text, UIViewController *host, void (^failure)(NSString *)) {
    NSCAssert(NSThread.isMainThread, @"Present on main thread");
    void (^fail)(NSString *) = ^(NSString *message){ if (failure) failure(message); };
    if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) return fail(@"请先选择文字");
    UIWindow *window = host.viewIfLoaded.window;
    if (!SSTRouteActive(window) || host.presentedViewController || host.isBeingPresented || host.isBeingDismissed) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dlopen("/System/Library/PrivateFrameworks/TranslationUIServices.framework/TranslationUIServices", RTLD_LAZY | RTLD_LOCAL); });
    @try {
        Class cls = NSClassFromString(@"LTUITranslationViewController");
        if (![cls isSubclassOfClass:UIViewController.class] || ![cls respondsToSelector:@selector(isAvailable)] || ![(Class<SS17NativePanel>)cls isAvailable]) return fail(@"当前系统或应用无法使用 Apple 原生翻译");
        if ([host isKindOfClass:cls]) return fail(@"翻译面板已打开");
        UIViewController<SS17NativePanel> *panel = [[cls alloc] init];
        if (![panel respondsToSelector:@selector(setText:)]) return fail(@"此系统无法接收翻译选文");
        if (!SSAppleConfigure(panel,text)) return fail(@"系统不支持仅设备端请求，请在翻译设置中改为离线优先或系统默认。");
        [panel setText:[[NSAttributedString alloc] initWithString:text]];
        panel.modalPresentationStyle = UIModalPresentationPageSheet;
        panel.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
        panel.sheetPresentationController.prefersGrabberVisible = YES;
        [host presentViewController:panel animated:YES completion:nil];
    } @catch (__unused NSException *exception) { fail(@"系统翻译接口不可用"); }
}
