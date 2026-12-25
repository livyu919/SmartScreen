// Optional Actra 2.0 provider. No hard link to libActra.
#import <Foundation/Foundation.h>
#import <notify.h>
#import <objc/runtime.h>
#import "../Shared/SSBallPolicy.h"
#define SS_ACTRA_EVENT APELIN_PACKAGE_ID "/actra.scan.v1"
@protocol SSActraManagerAPI <NSObject>
+ (id)sharedManager;
- (BOOL)registerProvider:(id)provider error:(NSError **)error;
@end
static BOOL SSActraEnabled(void) {
    NSDictionary *p = SSBallPolicy(NO);
    return [p[@"enabled"] boolValue] && [p[@"actra"] boolValue];
}
@interface SSActraProvider : NSObject
@end
@implementation SSActraProvider
- (NSDictionary *)providerDefinition {
    return @{@"sdkVersion":@1, @"id":@"com.user.smartscreen", @"title":@"智慧识屏",
        @"actions":@[@{@"id":@"scan", @"title":@"智慧识屏", @"symbolName":@"text.viewfinder", @"parameters":@[]}]};
}
- (BOOL)isActionAvailable:(NSString *)action {
    return [action isEqual:@"scan"] || [action isEqual:@"plugin:com.user.smartscreen:scan"];
}
- (BOOL)canPerformAction:(NSString *)action parameters:(id)parameters context:(id)context {
    return [self isActionAvailable:action] && SSActraEnabled();
}
- (BOOL)performAction:(NSString *)action parameters:(id)parameters context:(id)context completion:(void (^)(NSInteger, NSString *))completion {
    if (![self canPerformAction:action parameters:parameters context:context]) {
        if (completion) completion(1, @"请先在智慧识屏设置中开启 Actra 联动");
        return NO;
    }
    // A successful dispatch is not a guarantee that the app accepted OCR.
    if (notify_post(SS_ACTRA_EVENT) != NOTIFY_STATUS_OK) {
        if (completion) completion(1, @"无法发送识屏请求");
        return NO;
    }
    if (completion) completion(0, nil);
    return YES;
}
@end
static void SSActraRegister(void) {
    static SSActraProvider *provider;
    static __weak id registered;
    Class<SSActraManagerAPI> cls = (Class<SSActraManagerAPI>)NSClassFromString(@"ActraPluginManager");
    if (!cls || !class_getClassMethod(cls,@selector(sharedManager))) return;
    @try {
        id<SSActraManagerAPI> manager = [cls sharedManager];
        if (!manager || registered == manager || ![manager respondsToSelector:@selector(registerProvider:error:)]) return;
        if (!provider) provider = [SSActraProvider new];
        NSError *error = nil;
        if ([manager registerProvider:provider error:&error]) registered = manager;
        else NSLog(@"[SmartScreen] Actra registration failed: %@",error);
    } @catch (NSException *e) { NSLog(@"[SmartScreen] Actra unavailable: %@",e.name); }
}
__attribute__((constructor)) static void SSActraStart(void) {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            static int ready;
            notify_register_dispatch("com.mlgm.actra.plugins.ready",&ready,dispatch_get_main_queue(), ^(__unused int t){ SSActraRegister(); });
            SSActraRegister();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4*NSEC_PER_SEC),dispatch_get_main_queue(), ^{ SSActraRegister(); });
        });
    }
}
