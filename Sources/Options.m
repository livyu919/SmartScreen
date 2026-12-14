#import "Panel.h"
#import <notify.h>
#import "SSBallStyle.h"

static NSDictionary *global;
static void Reload(void) {
    CFStringRef domain = CFSTR(APELIN_PACKAGE_ID);
    CFPreferencesAppSynchronize(domain);
    id (^read)(NSString *) = ^id(NSString *key){
        return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,domain));
    };
    NSString *ids = read(@"blocked");
    NSCharacterSet *separator = [NSCharacterSet characterSetWithCharactersInString:@",，;； \t\n\r"];
    BOOL blocked = [ids isKindOfClass:NSString.class] && [[ids.lowercaseString componentsSeparatedByCharactersInSet:separator] containsObject:NSBundle.mainBundle.bundleIdentifier.lowercaseString];
    BOOL disabled = blocked || ![read(@"enabled") ?: @YES boolValue];
    BOOL floating = [read(@"floating") ?: @YES boolValue];
    BOOL translucent = CFPreferencesGetAppBooleanValue(CFSTR("ballTransparent"),domain,NULL);
    NSMutableDictionary *settings = [@{@"disabled":@(disabled),
               @"silent":@(![read(@"haptic") ?: @YES boolValue]),
               @"translationButtons":read(@"translationButtons") ?: @YES,
               @"onlineTranslation":read(@"onlineTranslation") ?: @YES,
               @"translationProvider":read(@"translationProvider") ?: @"apple",
               @"dragHaptic":@([read(@"dragHaptic") ?: @YES boolValue]),
               @"copyAfterDrag":@(CFPreferencesGetAppBooleanValue(CFSTR("copyAfterDrag"),domain,NULL)),
               @"autoSearch":@([read(@"autoSearch") ?: @NO boolValue]),
               @"ballEdgePercent":@(SSEdgePercent(read(@"ballEdgePercent"))),
               @"ballTransparent":@(translucent), @"floating":@(floating)} mutableCopy];
    if (floating && !disabled && ![SSLocal()[@"excluded"] boolValue]) {
        id style = read(@"ballStyle");
        UIImage *photo = (!style || [style isEqual:@"image"]) ? SSBallPhoto(read(@"ballImage")) : nil;
        settings[@"ballStyle"] = SSBallChoice(style,photo);
        if (photo) settings[@"ballImage"] = photo;
    }
    global = settings.copy;
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:@"SS17RefreshButton" object:nil];
    });
}

NSDictionary *SSOptions(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Reload();
        int token;
        notify_register_dispatch(APELIN_PACKAGE_ID "/changed", &token, dispatch_get_main_queue(), ^(__unused int t){ Reload(); });
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){ Reload(); }];
    });
    NSMutableDictionary *options = global.mutableCopy;
    NSDictionary *local = SSLocal();
    for (NSString *key in @[@"silent", @"excluded", @"translationButtons"]) {
        if (local[key]) options[key] = local[key];
    }
    return options;
}
