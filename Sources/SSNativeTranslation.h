#pragma once
#import "SSOnlineTranslation.h"

static inline BOOL SSOpenNativeTranslation(UITextView *source) {
    if (!SSOnlineWindow(source.window) || source.secureTextEntry || !source.text.length) return NO;
    if (![source becomeFirstResponder]) return NO;
    source.selectedRange = NSMakeRange(0, source.text.length);
    for (NSString *name in @[@"_translate:", @"translate:"]) {
        SEL action = NSSelectorFromString(name);
        if ([source respondsToSelector:action] && [source canPerformAction:action withSender:source] &&
            [UIApplication.sharedApplication sendAction:action to:source from:source forEvent:nil]) return YES;
    }
    return NO;
}
