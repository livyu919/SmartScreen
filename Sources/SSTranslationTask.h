#pragma once
#import "SSOnlineTranslation.h"

// One foreground owner per transaction, used by both the panel and the test screen.
@interface SS17TranslationTask : NSObject
- (instancetype)initWithWindow:(UIWindow *)window engine:(SSOnlineEngine)engine;
- (void)start:(NSString *)source chinese:(BOOL)chinese
     progress:(void (^)(NSUInteger current, NSUInteger total))progress
        reply:(SSOnlineReply)reply;
- (void)cancel;
@end

static inline BOOL SSInstantTranslation(void) {
    Boolean valid = 0;
    Boolean enabled = CFPreferencesGetAppBooleanValue(CFSTR("instantTranslation"),CFSTR(APELIN_PACKAGE_ID),&valid);
    return valid ? enabled : YES;
}

// Estimate direction on the device. The user can reverse it in the card.
static inline BOOL SSTargetIsChinese(NSString *value) {
    NSUInteger han = 0, latin = 0;
    for (NSUInteger i=0; i<MIN(value.length,(NSUInteger)4096); i++) {
        unichar c = [value characterAtIndex:i];
        if ((c>=0x3400 && c<=0x9fff) || (c>=0xf900 && c<=0xfaff)) han++;
        else if ((c>='a' && c<='z') || (c>='A' && c<='Z')) latin++;
    }
    return !han || latin > 3*han;
}
