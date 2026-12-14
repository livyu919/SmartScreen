#pragma once
#import <notify.h>
#define SSKeySignal APELIN_PACKAGE_ID "/hardwareScan"
static int SSKeyToken;
static uint64_t SSKeyClock(void) { return (uint64_t)(NSProcessInfo.processInfo.systemUptime * 1000); }
static void SSKeyFire(unsigned index) {
    static uint64_t last;
    uint64_t now = SSKeyClock();
    if (now-last < 500) return;
    last = now;
    if (!notify_set_state(SSKeyToken,(now << 3) | index)) notify_post(SSKeySignal);
}
static void SSVolumePhase(unsigned i, UIPressPhase phase) {
    static struct { uint64_t start, tap; BOOL consumed; } keys[2];
    uint64_t now = SSKeyClock();
    unsigned j = 1-i;
    if (phase == UIPressPhaseBegan) {
        if (keys[i].start && now-keys[i].start < 3000) return;
        keys[i].start = now;
        keys[i].consumed = NO;
        keys[j].tap = 0;
        if (keys[j].start && now-keys[j].start <= 240) {
            keys[i].consumed = keys[j].consumed = YES;
            keys[i].tap = 0;
            SSKeyFire(4);
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,650*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            if (keys[i].start != now || keys[i].consumed || SSKeyClock()-now > 1000) return;
            keys[i].consumed = YES;
            keys[i].tap = 0;
            SSKeyFire(i+2);
        });
    } else if (phase == UIPressPhaseEnded || phase == UIPressPhaseCancelled) {
        uint64_t start = keys[i].start;
        keys[i].start = 0;
        if (!start || keys[i].consumed || phase == UIPressPhaseCancelled || now-start > 400) { keys[i].tap = 0; return; }
        if (keys[i].tap && start-keys[i].tap <= 360) {
            keys[i].tap = 0;
            SSKeyFire(i);
        } else keys[i].tap = now;
    }
}
static void (*SSOriginalPhysical)(id, SEL, id);
static void SSPhysical(id target, SEL sel, UIPressesEvent *event) {
    if ([event respondsToSelector:@selector(allPresses)]) {
        for (UIPress *press in event.allPresses) {
            NSInteger type = press.type;
            if (type == 102 || type == 103) SSVolumePhase((unsigned)(type-102),press.phase);
            else if (type >= 104 && press.phase == UIPressPhaseBegan) {
                NSString *name = press.description.lowercaseString;
                if ([name containsString:@"ringer"] || [name containsString:@"actionbutton"] || [name containsString:@"action button"]) SSKeyFire(5);
                else os_log(TweakLog(),"SmartScreen %{public}s unmapped button %ld",APELIN_BUILD_ID,(long)type);
            }
        }
    }
    SSOriginalPhysical(target,sel,event);
}
static void SSInstallKeys(void) {
    if (notify_register_check(SSKeySignal,&SSKeyToken)) return;
    Class cls = objc_getClass("SpringBoard");
    SEL sel = NSSelectorFromString(@"_handlePhysicalButtonEvent:");
    Method method = class_getInstanceMethod(cls,sel);
    if (!method || method_getTypeEncoding(method)[0] != 'v') {
        sel = @selector(sendEvent:);
    }
    MSHookMessageEx(cls,sel,(IMP)SSPhysical,(IMP *)&SSOriginalPhysical);
}
static void SSListenForKeys(void) {
    static uint64_t activeSince;
    activeSince = SSKeyClock();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){ activeSince = SSKeyClock(); }];
    notify_register_dispatch(SSKeySignal,&SSKeyToken,dispatch_get_main_queue(),^(int token){
        uint64_t state = 0;
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive || notify_get_state(token,&state)) return;
        uint64_t stamp = state >> 3;
        unsigned index = state & 7;
        if (stamp <= activeSince || SSKeyClock()-stamp > 550 || index >= SSKeyNames().count) return;
        activeSince = stamp;
        NSDictionary *policy = SSBallPolicy(NO);
        if (![policy[@"hardware"] boolValue] || SSPolicyDisabled(policy) || ![policy[SSKeyNames()[index]] ?: @YES boolValue]) return;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (scene.activationState != UISceneActivationStateForegroundActive || ![scene isKindOfClass:UIWindowScene.class]) continue;
            UIWindow *w = ((UIWindowScene *)scene).keyWindow;
            if (!SSHostWindow(w) || !Active(w) || !SSPortraitWindow(w) || SSPhotoExportActive((UIWindowScene *)scene) || SSKeyboardOverlaps(w) || objc_getAssociatedObject(scene,&SSKeyboardKey)) continue;
            SSAttachWindow(w);
            SS17Edge *edge = objc_getAssociatedObject(w,&edgeKey);
            if (!edge || edge.view != w || edge.panel.superview || edge.requests || edge.imageScanActive || ![SSOptions()[@"hardware"] boolValue] || PageBlock(w,YES)) return;
            [edge.hint removeFromSuperview];
            edge.keyboardGeneration++;
            os_log(TweakLog(),"SmartScreen %{public}s key scan %u",APELIN_BUILD_ID,index);
            [edge scanWindow];
            return;
        }
    });
}
