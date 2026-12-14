#pragma once
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, SSOnlineEngine) {
    SSEngineNone = -1,
    SSEngineApple = 0,
    SSEngineBaidu,
    SSEngineYoudao,
    SSEngineDeepL,
    SSEngineAppleOffline
};

static inline BOOL SSIsAPI(SSOnlineEngine engine) {
    return engine >= SSEngineBaidu && engine <= SSEngineDeepL;
}
static inline NSString *SSEngineTitle(SSOnlineEngine engine) {
    switch (engine) {
        case SSEngineApple: return @"Apple 原生翻译半屏";
        case SSEngineBaidu: return @"百度翻译";
        case SSEngineYoudao: return @"有道智云";
        case SSEngineDeepL: return @"DeepL";
        case SSEngineAppleOffline: return @"iOS 本机翻译";
        default: return @"翻译已关闭";
    }
}
static inline SSOnlineEngine SSConfiguredEngine(void) {
    id value = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("translationEngine"),CFSTR(APELIN_PACKAGE_ID)));
    if (!value) return SSEngineApple;
    if (![value isKindOfClass:NSNumber.class]) return SSEngineNone;
    NSInteger n = [value integerValue];
    return n >= 0 && n <= 4 && [value doubleValue] == n ? (SSOnlineEngine)n : SSEngineNone;
}
static inline SSOnlineEngine SSCurrentEngine(void) {
    Boolean valid = 0;
    Boolean enabled = CFPreferencesGetAppBooleanValue(CFSTR("onlineTranslation"),CFSTR(APELIN_PACKAGE_ID),&valid);
    return valid && !enabled ? SSEngineNone : SSConfiguredEngine();
}
static inline BOOL SSTranslationEnabled(void) { return SSCurrentEngine() != SSEngineNone; }
static inline BOOL SSOnlineWindow(UIWindow *window) {
    return window.isKeyWindow && window.windowScene.activationState == UISceneActivationStateForegroundActive &&
        !window.windowScene.screen.isCaptured && UIApplication.sharedApplication.protectedDataAvailable;
}

static const NSUInteger SSOnlineMaxBytes = 60000;

typedef void (^SSOnlineReply)(NSString *value, NSString *error);
@interface SS17AppleOnline : NSObject
- (void)startText:(NSString *)text toChinese:(BOOL)chinese reply:(SSOnlineReply)reply;
- (void)cancel;
@end
@interface SS17AppleOffline : NSObject
- (void)startText:(NSString *)text toChinese:(BOOL)chinese reply:(SSOnlineReply)reply;
- (void)cancel;
@end

// Keep composed characters intact. Both translation paths use these same boundaries.
static inline NSArray<NSString *> *SSOnlineChunks(NSString *text) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSUInteger start = 0; start < text.length;) {
        NSUInteger end = start + MIN((NSUInteger)1000,text.length-start);
        if (end < text.length) {
            NSRange tail = NSMakeRange(start+500,500);
            NSRange split = [text rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet options:NSBackwardsSearch range:tail];
            if (split.location == NSNotFound) split = [text rangeOfCharacterFromSet:NSCharacterSet.whitespaceCharacterSet options:NSBackwardsSearch range:tail];
            if (split.location != NSNotFound) end = NSMaxRange(split);
            NSRange cluster = [text rangeOfComposedCharacterSequenceAtIndex:end];
            if (cluster.location < end) end = cluster.location > start ? cluster.location : NSMaxRange(cluster);
        }
        [parts addObject:[text substringWithRange:NSMakeRange(start,end-start)]];
        start = end;
    }
    return parts.copy;
}
