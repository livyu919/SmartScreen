// SPDX-License-Identifier: MIT
// Copyright (c) 2026 OwnGoal Studio
#import "Panel.h"
#import "SSScanSelection.h"
#import "SSBallStyle.h"
#import "SSMediaGeometry.h"
#import <UIKit/UIGestureRecognizerSubclass.h>
#import "../Shared/SSBallPolicy.h"
#import <notify.h>
#import <Vision/Vision.h>
#import <WebKit/WebKit.h>
#import <os/log.h>
#import <substrate.h>
#import <objc/runtime.h>

static os_log_t TweakLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create(APELIN_PACKAGE_ID, "tweak"); });
    return log;
}

static void ClockStage(__unused const char *stage) {
#if DEBUG
    if ([NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqualToString:@"com.apple.mobiletimer"])
        os_log(TweakLog(), "SmartScreen %{public}s stage=%{public}s", APELIN_BUILD_ID, stage);
#endif
}

static BOOL SSOwnsPanel(UIWindow *window);
static BOOL SSViewerName(NSString *name) {
    BOOL media = [name containsString:@"photo"] || [name containsString:@"image"] ||
        [name containsString:@"pic"] || [name containsString:@"media"] || [name containsString:@"asset"];
    BOOL viewer = [name containsString:@"browser"] || [name containsString:@"viewer"] ||
        [name containsString:@"preview"] || [name containsString:@"fullscreen"] ||
        [name containsString:@"gallery"] || [name containsString:@"bigpic"] || [name containsString:@"lightbox"];
    return (media && viewer) || [name containsString:@"galleryview"] || [name containsString:@"lightbox"];
}
static BOOL SSImageViewer(UIWindow *w) {
    if (!w.isKeyWindow || !w.windowScene || !w.rootViewController || w.hidden || w.windowLevel >= UIWindowLevelAlert) return NO;
    NSString *windowName = NSStringFromClass(w.class).lowercaseString;
    for (NSString *word in @[@"alert",@"keyboard",@"inputwindow",@"texteffects",@"remoteview",@"secure",@"password",@"payment",@"login"]) {
        if ([windowName containsString:word]) return NO;
    }
    CGRect scene = w.windowScene.coordinateSpace.bounds;
    if (w.bounds.size.width < scene.size.width*.95 || w.bounds.size.height < scene.size.height*.95) return NO;
    UIViewController *vc = w.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if ([vc isKindOfClass:UIAlertController.class]) return NO;
    UIView *hit = [w hitTest:CGPointMake(CGRectGetMidX(w.bounds),CGRectGetMidY(w.bounds)) withEvent:nil];
    if (!hit) return NO;
    BOOL largeBitmap = NO;
    NSUInteger remaining = 96;
    NSUInteger depth = 0;
    for (UIResponder *p = hit; p && depth++ < 100; p = p.nextResponder) {
        NSString *name = NSStringFromClass(p.class).lowercaseString;
        if ([p isKindOfClass:UITableView.class] || [name containsString:@"messagecell"] || [name containsString:@"aiochat"] || [name containsString:@"webview"]) return NO;
        // Non-interactive UIImageView can resolve the center hit to its parent.
        if (remaining && [p isKindOfClass:UIView.class] && p != w) {
            UIView *host = (UIView *)p;
            for (UIView *v in host.subviews.reverseObjectEnumerator) {
                if (!remaining) break;
                remaining--;
                if (![v isKindOfClass:UIImageView.class] || v.hidden || v.alpha < .95) continue;
                UIImageView *iv = (UIImageView *)v;
                if (!iv.image || iv.isAnimating || iv.image.images.count || iv.image.isSymbolImage) continue;
                if (hit != host && ![hit isDescendantOfView:iv]) continue;
                CGRect shown = CGRectIntersection(w.bounds,[v convertRect:v.bounds toView:w]);
                if (!CGRectIsEmpty(shown) && shown.size.width >= scene.size.width*.86 &&
                    shown.size.height >= scene.size.height*.65) largeBitmap = YES;
            }
        }
        if (SSViewerName(name)) {
            UIView *host = [p isKindOfClass:UIViewController.class] ? [(UIViewController *)p viewIfLoaded] : ([p isKindOfClass:UIView.class] ? (UIView *)p : nil);
            if (host.bounds.size.width >= scene.size.width*.9 && host.bounds.size.height >= scene.size.height*.8) return YES;
        }
        if ([p isKindOfClass:UIScrollView.class]) {
            UIScrollView *scroll = (UIScrollView *)p;
            if (scroll.maximumZoomScale > scroll.minimumZoomScale && scroll.bounds.size.height >= scene.size.height*.8 && scroll.bounds.size.width >= scene.size.width*.9) return YES;
        }
        if (p == w) break;
    }
    return largeBitmap;
}

static BOOL SSHostWindow(UIWindow *w) {
    if (!w.isKeyWindow || w.windowLevel >= UIWindowLevelAlert) return NO;
    if (w.windowLevel == UIWindowLevelNormal) return YES;
    return w.windowLevel > UIWindowLevelNormal && (SSOwnsPanel(w) || SSImageViewer(w));
}

static BOOL Active(UIWindow *w) {
    UIApplication *app = UIApplication.sharedApplication;
    return !w.hidden && w.alpha == 1 && SSHostWindow(w) &&
        w.rootViewController && w.windowScene && w.windowScene.activationState == UISceneActivationStateForegroundActive &&
        app.applicationState == UIApplicationStateActive && app.protectedDataAvailable;
}

static BOOL SSPortraitWindow(UIWindow *window) {
    CGSize size = window.bounds.size;
    return UIInterfaceOrientationIsPortrait(window.windowScene.interfaceOrientation) && size.height >= size.width;
}

static BOOL UnsafeName(id obj) {
    if (!obj) return NO;
    NSString *name = NSStringFromClass([obj class]).lowercaseString;
    for (NSString *word in @[@"secure", @"password", @"passcode", @"payment", @"login", @"protected", @"webview", @"wkcontent", @"remoteview", @"avplayer", @"samplebuffer", @"metalLayer".lowercaseString])
        if ([name containsString:word]) return YES;
    return NO;
}

// Reject opaque rendering surfaces instead of trying to reconstruct their pixels.
static NSString *SurfaceReason(id obj) {
    NSString *name = NSStringFromClass([obj class]).lowercaseString;
    if ([name containsString:@"webview"] || [name containsString:@"wkcontent"]) return @"页面含内嵌网页，暂不支持识屏";
    if ([name containsString:@"avplayer"] || [name containsString:@"samplebuffer"] || [name containsString:@"metallayer"]) return @"页面含视频或图形渲染层，暂不支持识屏";
    if ([name containsString:@"remoteview"]) return @"页面含外部视图，暂不支持识屏";
    return @"页面受保护，已停止识屏";
}

// 0: ordinary scan, 1: isolated subtree, 2: playback via UIKit only.
static const NSInteger SSPlayback = 2;
static BOOL SSSeparateSurface(id obj, NSInteger isolated) {
    if (!isolated) return NO;
    NSString *s = NSStringFromClass([obj class]).lowercaseString;
    for (NSString *key in @[@"secure",@"password",@"passcode",@"payment",@"login",@"protected",@"remoteview"])
        if ([s containsString:key]) return NO;
    if (isolated == SSPlayback) {
        if ([s containsString:@"webview"] || [s containsString:@"wkcontent"]) return NO;
        return [s containsString:@"avplayer"] || [s containsString:@"samplebuffer"] || [s containsString:@"metallayer"];
    }
    return YES;
}
static NSString *LayerBlock(CALayer *layer, int *budget, int depth, NSInteger isolated) {
    if (layer.hidden || layer.opacity == 0) return nil;
    if (--*budget < 0 || depth > 100) return @"页面层级过多，无法完成安全检查";
    if (UnsafeName(layer) && !SSSeparateSurface(layer,isolated)) return SurfaceReason(layer);
    id v = layer.delegate;
    if ([v isKindOfClass:UIView.class]) {
        if (UnsafeName(v) && !SSSeparateSurface(v,isolated)) return SurfaceReason(v);
        if ([v respondsToSelector:@selector(isSecureTextEntry)] && [(id<UITextInputTraits>)v isSecureTextEntry]) return @"页面含安全输入框，已停止识屏";
        if ([v respondsToSelector:@selector(textContentType)]) {
            NSString *type = [(id<UITextInputTraits>)v textContentType];
            if (type && [@[UITextContentTypePassword, UITextContentTypeNewPassword, UITextContentTypeOneTimeCode,
                           UITextContentTypeCreditCardNumber] containsObject:type]) return @"页面含敏感输入框，已停止识屏";
        }
        // WKContentView also takes focus while browsing. Only defer inside the selected web view.
        if ([v isFirstResponder] && !(isolated && [v isKindOfClass:NSClassFromString(@"WKContentView")]) && ([v conformsToProtocol:@protocol(UIKeyInput)] || [v respondsToSelector:@selector(insertText:)] || [v inputView])) return @"请先结束文字输入再识屏";
    }
    for (CALayer *child in layer.sublayers) {
        NSString *reason = LayerBlock(child, budget, depth+1, isolated);
        if (reason) return reason;
    }
    return nil;
}

// Only treat plain, non-drawing containers as empty. Unknown surfaces block.
static BOOL EmptyContainer(CALayer *layer, int depth, int *budget) {
    if (depth > 24 || --*budget < 0 || layer.animationKeys.count) return NO;
    if (layer.hidden || layer.opacity == 0) return YES;
    Class expected = depth == 0 ? UIWindow.layerClass : UIView.layerClass;
    if (layer.class != expected || layer.contents || layer.borderWidth || layer.shadowOpacity ||
        (layer.backgroundColor && CGColorGetAlpha(layer.backgroundColor) > 0) ||
        layer.filters.count || layer.backgroundFilters.count || layer.compositingFilter) return NO;
    id view = layer.delegate;
    if (view && (![view isKindOfClass:UIView.class] || UnsafeName(view) || [view isFirstResponder] ||
                 [view isKindOfClass:UIControl.class] || [view isKindOfClass:UIVisualEffectView.class] ||
                 [view methodForSelector:@selector(drawRect:)] != [UIView instanceMethodForSelector:@selector(drawRect:)])) return NO;
    for (CALayer *child in layer.sublayers)
        if (!EmptyContainer(child, depth+1, budget)) return NO;
    return YES;
}

// Transparent overlay containers may host a toolbar outside the rendered crop.
static BOOL SSClearCrop(CALayer *l, CGRect crop, int depth, int *budget) {
    if (depth > 24 || --*budget < 0 || l.animationKeys.count) return NO;
    if (l.hidden || l.opacity == 0) return YES;
    id v = l.delegate;
    if (UnsafeName(l) || UnsafeName(v) || l.shadowOpacity || l.filters.count || l.backgroundFilters.count || l.compositingFilter || l.mask || !CATransform3DIsIdentity(l.sublayerTransform)) return NO;
    if ([v isKindOfClass:UIView.class] && ([v isFirstResponder] || [v isKindOfClass:UITextField.class] || [v isKindOfClass:UITextView.class])) return NO;
    BOOL outside = !CGRectIntersectsRect(crop,l.bounds);
    if (outside && l.masksToBounds) return YES;
    if (!outside) {
        if (l.class != (depth ? UIView.layerClass : UIWindow.layerClass) || l.contents || l.borderWidth ||
            (l.backgroundColor && CGColorGetAlpha(l.backgroundColor)>0) ||
            (v && (![v isKindOfClass:UIView.class] || [v isKindOfClass:UIControl.class] || [v isKindOfClass:UIVisualEffectView.class] || [v methodForSelector:@selector(drawRect:)] != [UIView instanceMethodForSelector:@selector(drawRect:)]))) return NO;
    }
    for (CALayer *child in l.sublayers) {
        if (!CATransform3DIsAffine(child.transform)) return NO;
        CGRect local = [child convertRect:crop fromLayer:l];
        if (!isfinite(local.origin.x) || !isfinite(local.origin.y) || !isfinite(local.size.width) || !isfinite(local.size.height) || CGRectIsEmpty(local) || !SSClearCrop(child,local,depth+1,budget)) return NO;
    }
    return YES;
}
static BOOL SSOverlayCheck(UIWindow *w, CGRect crop, UIWindow **candidate, NSString **stage) {
    NSArray<UIWindow *> *ordered = nil;
    for (UIWindow *other in w.windowScene.windows) {
        if (other == w || other.windowLevel < w.windowLevel || other.hidden || other.alpha <= 0) continue;
        if (candidate) *candidate = other;
        if (stage) *stage = @"动画";
        if (other.layer.animationKeys.count) return YES;
        if (other.windowLevel == w.windowLevel && other.layer.zPosition <= w.layer.zPosition && !w.layer.animationKeys.count) {
            // UIApplication documents back-to-front ordering. Use it only to rank
            // this same-scene pair, never to select the window being scanned.
            if (!ordered) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                // A half-height preview may be the key window without qualifying
                // as a full image viewer. Its backing window is not an overlay.
                ordered = UIApplication.sharedApplication.windows;
#pragma clang diagnostic pop
            }
            NSUInteger current = [ordered indexOfObjectIdenticalTo:w];
            if (current != NSNotFound && [ordered indexOfObjectIdenticalTo:other] < current) continue;
        }
        CGRect rect = [w convertRect:other.bounds fromWindow:other];
        if (other.clipsToBounds && !CGRectIntersectsRect(rect, w.bounds)) continue;
        int budget = 128;
        if (stage) *stage = @"控制器";
        UIViewController *root = other.rootViewController;
        // YYTextEffectWindow can forward rootViewController to the app window.
        // That controller's presented photo belongs to w, not the effect plane.
        if (!CGRectIsNull(crop) && !other.isKeyWindow && other.windowLevel < UIWindowLevelAlert &&
            [NSStringFromClass(other.class) isEqual:@"YYTextEffectWindow"] &&
            ![root isKindOfClass:UIAlertController.class] && !UnsafeName(root)) {
            UIViewController *presented = root.presentedViewController;
            UIViewController *top = w.rootViewController;
            BOOL shared = NO;
            while (top) {
                if (top == root) shared = YES;
                if (!top.presentedViewController) break;
                top = top.presentedViewController;
            }
            if (stage) *stage = shared ? @"预览归属" : @"独立控制器";
            if (!presented || (shared && top.viewIfLoaded.window == w && ![top isKindOfClass:UIAlertController.class] && !UnsafeName(top))) {
                if (stage) *stage = @"文字特效层";
                int remaining = 384;
                CGRect area = [other convertRect:CGRectInset(crop,-2,-2) fromWindow:w];
                if (!CGRectIsEmpty(area) && SSClearCrop(other.layer,area,0,&remaining)) continue;
                return YES;
            }
        }
        if (root.presentedViewController || UnsafeName(root)) return YES;
        if (EmptyContainer(other.layer, 0, &budget)) continue;
        if (stage) *stage = CGRectIsNull(crop) ? @"整窗" : @"弹窗";
        if (CGRectIsNull(crop) || other.windowLevel >= UIWindowLevelAlert || [other.rootViewController isKindOfClass:UIAlertController.class]) return YES;
        NSString *name = NSStringFromClass(other.class).lowercaseString;
        for (NSString *word in @[@"alert",@"keyboard",@"inputwindow",@"dialog",@"sheet"]) if ([name containsString:word]) return YES;
        if (stage) *stage = @"图层";
        budget = 384;
        CGRect local = [other convertRect:CGRectInset(crop,-2,-2) fromWindow:w];
        if (CGRectIsEmpty(local) || !SSClearCrop(other.layer,local,0,&budget)) return YES;
    }
    return NO;
}

// Keyboard notifications may arrive before the new key window has an edge.
static char SSKeyboardKey, SSBallOwnerKey;
// Stable keyboard states, or a unique ticket during a pending transition.
static NSString *const SSDockedKeyboard = @"SS17.docked";
static NSString *const SSFloatingKeyboard = @"SS17.floating";
static BOOL SSKeyboardOverlaps(UIWindow *w) {
    return w.keyboardLayoutGuide.layoutFrame.size.height > w.safeAreaInsets.bottom + 1;
}

#import "VisibleText.h"
static BOOL SSOverlayInRect(UIWindow *w, CGRect crop) { return SSOverlayCheck(w,crop,NULL,NULL); }
static BOOL HasOverlay(UIWindow *w) { return SSOverlayInRect(w,CGRectNull); }
static NSString *SSPageInRect(UIWindow *w, NSInteger isolated, CGRect crop);
static NSString *PageBlock(UIWindow *w, NSInteger isolated) { return SSPageInRect(w,isolated,CGRectNull); }
static NSString *SSPageInRect(UIWindow *w, NSInteger isolated, CGRect crop) {
    NSDictionary *options = SSOptions();
    if (!Active(w) || !SSPortraitWindow(w) || w.windowScene.keyWindow != w) return @"窗口暂不可用";
    if ([options[@"disabled"] boolValue] || (![options[@"floating"] boolValue] && ![options[@"actra"] boolValue])) return @"识屏已停用";
    if (objc_getAssociatedObject(w.windowScene,&SSKeyboardKey) || SSKeyboardOverlaps(w)) return @"请先收起键盘";
    if (SSOverlayInRect(w,crop)) return @"当前页面有其他窗口遮挡，请关闭后重试";
    for (UIViewController *vc = w.rootViewController; vc; vc = vc.presentedViewController) {
        if (UnsafeName(vc) && !SSSeparateSurface(vc,isolated)) return SurfaceReason(vc);
        if ([vc isKindOfClass:UIAlertController.class]) return @"请关闭弹窗后重试";
    }
    int budget = 6000;
    return LayerBlock(w.layer, &budget, 0, isolated);
}
// Match a right-hand action rail, or its separately positioned buttons and counters.
static void SSCollectRail(UIView *v, UIWindow *w, NSMutableArray<UIView *> *items, int *budget, int depth) {
    if (--*budget < 0 || depth > 100 || v.hidden || v.layer.hidden || v.alpha < .01) return;
    CGRect r = [v convertRect:v.bounds toView:w];
    CGFloat width = w.bounds.size.width, height = w.bounds.size.height;
    CGFloat right = CGRectGetMaxX(w.bounds), y = CGRectGetMidY(r)-CGRectGetMinY(w.bounds);
    if (r.size.width >= 12 && r.size.width <= MIN(110,width*.29) && r.size.height >= 10 &&
        CGRectGetMidX(r) > right-76 && CGRectGetMidX(r) < right && y > height*.10 && y < height-65) {
        NSString *name = NSStringFromClass(v.class).lowercaseString;
        BOOL action = NO;
        for (NSString *key in @[@"avatar",@"digg",@"like",@"comment",@"collect",@"favorite",@"share",@"forward",@"mute",@"sound",@"interaction",@"rightside",@"actionbar"]) {
            if ([name containsString:key]) { action = YES; break; }
        }
        BOOL rail = r.size.height >= 180 && r.size.height < height*.84 && r.size.width >= 36 && v.subviews.count >= 3;
        BOOL button = r.size.height <= 115 && ([v isKindOfClass:UIControl.class] || [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UILabel.class] || (v.subviews.count && r.size.width >= 32));
        if (rail || button || (action && r.size.height < height*.9)) {
            [items addObject:v]; return;
        }
    }
    for (UIView *child in v.subviews) {
        if (*budget <= 0) break;
        SSCollectRail(child,w,items,budget,depth+1);
    }
}

static BOOL SSFindPhotoBadge(UIView *root, int *budget, int depth) {
    if (!root || !budget || --*budget < 0 || depth > 80 || root.hidden || root.alpha < .05) return NO;
    if ([root isKindOfClass:UILabel.class] && [[(UILabel *)root text] containsString:@"图文"]) return YES;
    for (UIView *child in root.subviews) if (SSFindPhotoBadge(child,budget,depth+1)) return YES;
    return NO;
}

static UIImage *SSDouyinNativePhoto(UIView *root, CGRect region, UIView *target, int *budget, int depth) {
    if (!root || !budget || --*budget < 0 || depth > 80 || root.hidden || root.alpha < .05) return nil;
    CGRect box = [root convertRect:root.bounds toView:target];
    CGRect shown = CGRectIntersection(box,region);
    if (CGRectIsEmpty(shown)) return nil;
    if ([root isKindOfClass:UIImageView.class]) {
        UIImage *photo = [(UIImageView *)root image];
        if (photo.CGImage && !photo.images.count && !photo.isSymbolImage && ![(UIImageView *)root isAnimating] &&
            photo.size.width >= 160 && photo.size.height >= 160 && shown.size.width >= 160 && shown.size.height >= 160) return photo;
    }
    for (UIView *child in root.subviews.reverseObjectEnumerator) {
        UIImage *photo = SSDouyinNativePhoto(child,region,target,budget,depth+1);
        if (photo) return photo;
    }
    return nil;
}

static BOOL SSValidTarget(UIWindow *w, UIView *target, BOOL playback) {
    if (PageBlock(w,playback ? SSPlayback : (target != w))) return NO;
    if (target == w) return YES;
    int budget = 6000;
    return target && target.window == w && SSFront(target,w) && !LayerBlock(target.layer,&budget,0,NO);
}

static void SSPictureRects(UIView *view, UIView *target, CGRect clip, NSMutableArray<NSValue *> *out, int *budget, int depth, BOOL viewingPhoto) {
    if (--*budget < 0 || depth > 100 || out.count >= 12 || view.hidden || view.alpha < .05) return;
    if ([view isKindOfClass:UIButton.class] || [view isKindOfClass:UITableView.class]) return;
    CGRect box = [view convertRect:view.bounds toView:target];
    if (view.clipsToBounds) clip = CGRectIntersection(clip,box);
    if (CGRectIsEmpty(clip)) return;
    for (UIView *child in view.subviews.reverseObjectEnumerator) {
        if (*budget <= 0 || out.count >= 12) break;
        SSPictureRects(child,target,clip,out,budget,depth+1,viewingPhoto);
    }
    if (out.count >= 12 || CGRectIsEmpty(box)) return;
    CGRect bounds = target.bounds;
    if (CGRectIsEmpty(CGRectIntersection(box,clip))) return;
    CGSize s = CGSizeZero;
    BOOL fit = view.contentMode == UIViewContentModeScaleAspectFit;
    UIImageView *native = [view isKindOfClass:UIImageView.class] ? (UIImageView *)view : nil;
    UIImage *photo = native.image;
    if (native.isAnimating || photo.isSymbolImage || photo.images.count) return;
    if (photo) {
        s = photo.size;
    } else {
        // Custom photo viewers may display a static bitmap directly on a view.
        // Use only layout hints; the crop still comes from the visible rendering.
        CGRect screen = target.bounds;
        CGRect shown = CGRectIntersection(box,clip);
        if (shown.size.width*shown.size.height < screen.size.width*screen.size.height*.14 ||
            view.layer.animationKeys.count || [view isKindOfClass:UILabel.class] ||
            [view isKindOfClass:UIScrollView.class] || [view isKindOfClass:UIControl.class]) return;
        BOOL imageTrait = (view.accessibilityTraits & UIAccessibilityTraitImage) != 0;
        if (!imageTrait && !(view.layer.contents && !view.subviews.count)) return;
    }
    if (fit && s.width > 0 && s.height > 0) {
        CGFloat k = MIN(box.size.width/s.width,box.size.height/s.height);
        box = CGRectInset(box,MAX(0,(box.size.width-k*s.width)/2),MAX(0,(box.size.height-k*s.height)/2));
    }
    CGRect r = CGRectIntersection(box,clip);
    if (CGRectIsEmpty(r) || r.size.width < 64 || r.size.height < 48) return;
    CGPoint center = CGPointMake(CGRectGetMidX(r),CGRectGetMidY(r));
    UIView *hit = [target hitTest:center withEvent:nil];
    if (!hit) return;
    BOOL direct = [hit isDescendantOfView:view] || [view isDescendantOfView:hit];
    BOOL viewer = viewingPhoto && (direct || [hit isDescendantOfView:view.superview]);
    NSUInteger hops = 0;
    for (UIResponder *p = view; p && p != target && hops++ < 100; p = p.nextResponder) {
        UIView *host = [p isKindOfClass:UIViewController.class] ? [(UIViewController *)p viewIfLoaded] : ([p isKindOfClass:UIView.class] ? (UIView *)p : nil);
        if (!host || host.window != target.window) continue;
        NSString *name = NSStringFromClass(p.class).lowercaseString;
        if ([name containsString:@"wallpaper"] || [name containsString:@"background"] || [name containsString:@"messagecell"] || [name containsString:@"commentcell"]) return;
        CGRect frame = CGRectIntersection(bounds,[host convertRect:host.bounds toView:target]);
        BOOL full = frame.size.width >= bounds.size.width*.9 && frame.size.height >= bounds.size.height*.8;
        if ([host isKindOfClass:UICollectionViewCell.class] && !full) return;
        if (!full || ![hit isDescendantOfView:host]) continue;
        if ([host isKindOfClass:UIScrollView.class]) {
            UIScrollView *scroll = (UIScrollView *)host;
            if (scroll.maximumZoomScale > scroll.minimumZoomScale && scroll.pinchGestureRecognizer.enabled) viewer = YES;
        }
        if (SSViewerName(name)) viewer = YES;
    }
    if (!SSPhotoCandidate(r.origin.x-bounds.origin.x,r.origin.y-bounds.origin.y,r.size.width,r.size.height,
                          bounds.size.width,bounds.size.height,viewer,direct && photo != nil)) return;
    CGFloat area = r.size.width*r.size.height;
    NSUInteger position = 0;
    for (NSValue *item in out) {
        CGRect other = item.CGRectValue;
        CGFloat otherArea = other.size.width*other.size.height;
        CGRect overlap = CGRectIntersection(other,r);
        if (!CGRectIsEmpty(overlap) && SSDuplicatePhoto(area,otherArea,overlap.size.width*overlap.size.height)) return;
        if (otherArea >= area) position++;
    }
    [out insertObject:[NSValue valueWithCGRect:r] atIndex:position];
}

static CGRect SSTencentPhoto(UIWindow *w) {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier.lowercaseString;
    if (!([bid isEqual:@"com.tencent.mqq"] || [bid isEqual:@"com.tencent.xin"]) || !SSImageViewer(w)) return CGRectNull;
    NSMutableArray<NSValue *> *photos = [NSMutableArray array];
    int budget = 6000;
    SSPictureRects(w,w,w.bounds,photos,&budget,0,YES);
    if (budget <= 0 || photos.count != 1) return CGRectNull;
    CGRect r = photos.firstObject.CGRectValue;
    // Tall screenshots also need the transparent effect-window check.
    if (!CGRectContainsRect(w.bounds,r) || r.size.width < w.bounds.size.width*.8 ||
        fabs(CGRectGetMidY(r)-CGRectGetMidY(w.bounds)) > w.bounds.size.height*.1) return CGRectNull;
    return r;
}
static BOOL SSScanStillValid(UIWindow *w, UIView *target, BOOL playback, CGRect crop) {
    if (CGRectIsNull(crop)) return SSValidTarget(w,target,playback);
    return w && target == w && !SSPageInRect(w,NO,crop) && CGRectEqualToRect(crop,SSTencentPhoto(w));
}

#import "SSAIDrag.h"
@interface SS17Edge : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic,weak) UIView *dragSource;
@property(nonatomic,strong) SSAIDrag *dragTray;
@property(nonatomic,weak) UIImage *dragPhoto;
@property(nonatomic,copy) NSString *dragText;
@property(nonatomic,weak) UIWindow *view;
@property(nonatomic) NSUInteger keyboardGeneration;
- (void)refreshButton;
@property(nonatomic,strong) UIButton *ball;
@property(nonatomic,weak) UILabel *hint;
@property(nonatomic,strong) NSLayoutConstraint *dockX, *dockY;
- (void)scanWindow;
@property(nonatomic,weak) SS17Panel *panel;
@property(nonatomic,strong) NSArray<VNRequest *> *requests;
@property(nonatomic) BOOL imageScanActive;
@property(nonatomic) BOOL dockedLeft;
@property(nonatomic) NSInteger edgePercent;
@property(nonatomic) CGFloat dragStartY;
@end

static BOOL SSQQOnDemand(void);
@implementation SS17Edge
- (void)buttonChanged:(__unused NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{ [self refreshButton]; });
}
- (void)hint:(NSString *)message {
    [_hint removeFromSuperview];
    UIWindow *w = self.view;
    if (!Active(w) || _panel.superview || !message) return;
    UILabel *label = [UILabel new];
    label.text = [NSString stringWithFormat:@"  %@  ", message];
    label.textColor = UIColor.whiteColor;
    label.backgroundColor = [UIColor colorWithWhite:0 alpha:.8];
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    label.textAlignment = NSTextAlignmentCenter;
    label.adjustsFontSizeToFitWidth = YES;
    label.layer.cornerRadius = 8;
    label.clipsToBounds = YES;
    CGRect r = w.safeAreaLayoutGuide.layoutFrame;
    BOOL diagnostic = [message hasPrefix:@APELIN_VERSION @" 遮挡"];
    if (diagnostic) label.numberOfLines = 3;
    CGFloat width = diagnostic ? MAX(0,r.size.width-24) : MIN(MAX(0,r.size.width-24),label.intrinsicContentSize.width+12);
    label.frame = CGRectMake(CGRectGetMidX(r)-width/2,CGRectGetMinY(r)+16,width,diagnostic ? 72 : 36);
    [w addSubview:label];
    _hint = label;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(diagnostic ? 6 : 2)*NSEC_PER_SEC),dispatch_get_main_queue(), ^{ [label removeFromSuperview]; });
}
static __weak SS17Edge *SSBallHost;
static UIButton *SSSharedBall;
static BOOL SSUsesContentHost(void) {
    static BOOL enabled;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
        enabled = [bundle isEqualToString:@"com.seastar.turrit"] || [bundle isEqualToString:@"ph.telegra.Telegraph"];
    });
    return enabled;
}

// Keep controls inside the host controller's touch hierarchy, below modal presentations.
static UIView *SSScanContainer(UIWindow *window) {
    if (!SSUsesContentHost()) return window;
    UIView *root = window.rootViewController.viewIfLoaded;
    return root.window == window && !root.hidden && root.userInteractionEnabled ? root : nil;
}

static SS17Panel *SSMountScanPanel(UIWindow *window) {
    UIView *container = SSScanContainer(window);
    if (!container) return nil;
    SS17Panel *panel = [[SS17Panel alloc] initWithFrame:container.bounds];
    [container addSubview:panel];
    return panel;
}

// Leave QQ's window-level menus and forwarding overlays above the ball.
static UIView *SSBallContainer(UIWindow *window) {
    if (SSUsesContentHost()) return SSScanContainer(window);
    if (![NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqual:@"com.tencent.mqq"]) return window;
    UIView *root = window.rootViewController.viewIfLoaded;
    return root.window == window && !root.hidden ? root : nil;
}
static UIPanGestureRecognizer *SSBallPan;
- (void)cancelScan {
    ++_keyboardGeneration;
    _imageScanActive = NO;
    NSArray<VNRequest *> *requests = _requests;
    _requests = nil;
    for (VNRequest *r in requests) [r cancel];
    [_hint removeFromSuperview];
}
- (void)detachBall {
    [self cancelScan];
    [self removeBallOnly];
}
- (void)removeBallOnly {
    if (!_ball) return;
    _ball.hidden = YES;
    [_ball.layer removeAllAnimations];
    [_ball removeFromSuperview];
    [_ball removeTarget:self action:@selector(scanTap) forControlEvents:UIControlEventTouchUpInside];
    if (SSBallPan) [_ball removeGestureRecognizer:SSBallPan];
    _ball = nil;
    if (SSBallHost == self) SSBallHost = nil;
#if DEBUG
    os_log(TweakLog(), "SmartScreen %{public}s ball detached", APELIN_BUILD_ID);
#endif
}
+ (void)trackKeyboard:(NSNotification *)note {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self trackKeyboard:note]; });
        return;
    }
    UIScreen *screen = [note.object isKindOfClass:UIScreen.class] ? note.object : nil;
    UIView *input = [note.object isKindOfClass:UIView.class] ? note.object : nil;
    BOOL background = [note.name isEqual:UISceneDidEnterBackgroundNotification];
    BOOL hide = [note.name isEqual:UIKeyboardWillHideNotification] || [note.name isEqual:UIKeyboardDidHideNotification];
    BOOL willChange = [note.name isEqual:UIKeyboardWillHideNotification] || [note.name isEqual:UIKeyboardWillChangeFrameNotification];
    BOOL show = [note.name isEqual:UIKeyboardWillShowNotification] || [note.name isEqual:UIKeyboardDidShowNotification];
    NSValue *frame = note.userInfo[UIKeyboardFrameEndUserInfoKey];
    if (!background && !input && !hide && !show && !frame) return;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (background) {
            if (note.object == ws) objc_setAssociatedObject(ws,&SSKeyboardKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            continue;
        }
        if ((screen && screen != ws.screen) || (input && input.window.windowScene != ws)) continue;
        if (scene.activationState == UISceneActivationStateBackground) continue;
        id current = objc_getAssociatedObject(ws,&SSKeyboardKey);
        if (input && (current == SSDockedKeyboard || current == SSFloatingKeyboard)) continue;
        BOOL visible = show, docked = YES;
        if (!input && !hide && frame) {
            CGRect rect = [ws.coordinateSpace convertRect:frame.CGRectValue fromCoordinateSpace:ws.screen.coordinateSpace];
            CGRect bounds = ws.coordinateSpace.bounds;
            CGRect covered = CGRectIntersection(bounds,rect);
            docked = !CGRectIsEmpty(covered) && CGRectGetMaxY(covered) >= CGRectGetMaxY(bounds)-1;
            CGFloat inset = docked ? ws.keyWindow.safeAreaInsets.bottom : 0;
            visible = !CGRectIsEmpty(covered) && CGRectGetHeight(covered) > inset+1;
        }
        if (!input && !visible && !current && !SSKeyboardOverlaps(ws.keyWindow)) continue;
        NSObject *ticket = visible ? (docked ? SSDockedKeyboard : SSFloatingKeyboard) : [NSObject new];
        objc_setAssociatedObject(ws,&SSKeyboardKey,ticket,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSHashTable *owners = objc_getAssociatedObject(ws,&SSBallOwnerKey);
        for (SS17Edge *edge in owners.allObjects) {
            [edge cancelScan];
            if (edge.view == ws.keyWindow) {
                dispatch_async(dispatch_get_main_queue(), ^{ [edge refreshButton]; });
            }
        }
        if (visible) {
            for (SS17Edge *edge in owners.allObjects) {
                [NSObject cancelPreviousPerformRequestsWithTarget:edge selector:@selector(recheckDockedKeyboard) object:nil];
                if (docked && edge.view == ws.keyWindow) {
                    NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
                    [edge performSelector:@selector(recheckDockedKeyboard) withObject:nil afterDelay:MAX(.65,duration+.25)];
                }
            }
            continue;
        }
        // A later show invalidates this ticket. DidHide supersedes the animation fallback.
        NSTimeInterval delay = input ? 0.28 : 0.04;
        if (willChange) delay += MIN(1.0,MAX(0.0,[note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue]));
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(), ^{
            if (objc_getAssociatedObject(ws,&SSKeyboardKey) != ticket) return;
            objc_setAssociatedObject(ws,&SSKeyboardKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            // The first edge may have attached while this ticket was pending.
            NSHashTable *current = objc_getAssociatedObject(ws,&SSBallOwnerKey);
            for (SS17Edge *edge in current.allObjects)
                if (edge.view && edge.view == ws.keyWindow) [edge refreshButton];
        });
    }
}
+ (void)initialize {
    if (self != SS17Edge.class) return;
    for (NSString *name in @[UITextFieldTextDidBeginEditingNotification, UITextViewTextDidBeginEditingNotification,
                             UIKeyboardWillShowNotification, UIKeyboardDidShowNotification, UIKeyboardWillChangeFrameNotification,
                             UIKeyboardDidChangeFrameNotification, UIKeyboardWillHideNotification, UIKeyboardDidHideNotification,
                             UISceneDidEnterBackgroundNotification])
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(trackKeyboard:) name:name object:nil];
}
- (void)recheckDockedKeyboard {
    UIWindow *w = self.view;
    UIWindowScene *scene = w.windowScene;
    if (!scene || scene.keyWindow != w || !Active(w) || SSKeyboardOverlaps(w) ||
        objc_getAssociatedObject(scene,&SSKeyboardKey) != SSDockedKeyboard) return;
    objc_setAssociatedObject(scene,&SSKeyboardKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self refreshButton];
}
- (void)refreshButton {
    if (!_ball && !_panel && !_requests && !_imageScanActive && SSQQOnDemand() &&
        [objc_getAssociatedObject(self.view.windowScene,&SSBallOwnerKey) containsObject:self]) return;
    UIWindow *w = self.view;
    UIWindowScene *scene = w.windowScene;
    if (!SSPortraitWindow(w) || !Active(w)) { [self detachBall]; return; }
    NSString *name = NSStringFromClass(w.class).lowercaseString;
    if (!scene || scene.keyWindow != w || [name containsString:@"keyboard"] || [name containsString:@"texteffects"] || [name containsString:@"inputwindow"]) {
        [self detachBall];
        return;
    }
    NSHashTable *owners = objc_getAssociatedObject(scene,&SSBallOwnerKey);
    if (!owners) {
        owners = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(scene,&SSBallOwnerKey,owners,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (SS17Edge *other in owners.allObjects) {
        if (other != self && other.ball) [other detachBall];
    }
    [owners addObject:self];
    NSDictionary *p = SSOptions();
    if (![p[@"disabled"] boolValue] && ![p[@"floating"] boolValue] && [p[@"actra"] boolValue]) {
        [self removeBallOnly];
        [_panel resumePhotoExportIfNeeded];
        return;
    }
    if ([p[@"disabled"] boolValue] || ![p[@"floating"] boolValue]) {
        [self detachBall];
        if ([p[@"disabled"] boolValue] || _panel.hidden) { [_panel removeFromSuperview]; _panel = nil; }
        return;
    }
    if (objc_getAssociatedObject(scene,&SSKeyboardKey) == SSDockedKeyboard && !SSKeyboardOverlaps(w)) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(recheckDockedKeyboard) object:nil];
        [self performSelector:@selector(recheckDockedKeyboard) withObject:nil afterDelay:.8];
    }
    if (!Active(w)) { [self detachBall]; return; }
    [_panel resumePhotoExportIfNeeded];
    if (_imageScanActive || _panel.superview || SSPhotoExportActive(scene)) {
        _ball.hidden = YES;
        return;
    }
    UIView *container = SSBallContainer(w);
    if (!container) { [self detachBall]; return; }
    if (!_ball) {
        [SSBallHost detachBall];
        if (!SSSharedBall) {
            SSSharedBall = [UIButton buttonWithType:UIButtonTypeCustom];
            [NSLayoutConstraint activateConstraints:@[[SSSharedBall.widthAnchor constraintEqualToConstant:46], [SSSharedBall.heightAnchor constraintEqualToConstant:46]]];
        }
        SSBallHost = self;
        _ball = SSSharedBall;
        _ball.hidden = YES;
#if DEBUG
        os_log(TweakLog(), "SmartScreen %{public}s ball attaching", APELIN_BUILD_ID);
#endif
        _ball.translatesAutoresizingMaskIntoConstraints = NO;
        _ball.accessibilityLabel = @"智慧识屏";
        [_ball addTarget:self action:@selector(scanTap) forControlEvents:UIControlEventTouchUpInside];
        if (SSBallPan.view) [SSBallPan.view removeGestureRecognizer:SSBallPan];
        SSBallPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moveBall:)];
        [_ball addGestureRecognizer:SSBallPan];
    }
    NSInteger percent = SSEdgePercent(p[@"ballEdgePercent"]);
    BOOL changed = percent != _edgePercent;
    _edgePercent = percent;
    if (_ball.superview != container) {
        CGFloat offset = _dockY.constant;
        [container addSubview:_ball];
        UILayoutGuide *safe = container.safeAreaLayoutGuide;
        _dockY = [_ball.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor];
        _dockY.priority = 750;
        _dockY.constant = offset;
        NSLayoutConstraint *aboveKeyboard = [_ball.bottomAnchor constraintLessThanOrEqualToAnchor:container.keyboardLayoutGuide.topAnchor constant:-6];
        aboveKeyboard.priority = 999;
        [NSLayoutConstraint activateConstraints:@[_dockY,aboveKeyboard,
            [_ball.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:6], [_ball.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-6]]];
        [self dockRight:!_dockedLeft];
    } else if (changed && SSBallPan.state != UIGestureRecognizerStateBegan && SSBallPan.state != UIGestureRecognizerStateChanged) {
        [self dockRight:!_dockedLeft];
    }
    [UIView performWithoutAnimation:^{
        SSStyleBall(self.ball,p[@"ballStyle"],p[@"ballImage"],[p[@"ballTransparent"] boolValue]);
        self.ball.hidden = NO;
        [self.ball layoutIfNeeded];
        if (container == w && w.subviews.lastObject != self.ball) [w bringSubviewToFront:self.ball];
    }];
}
- (void)dockRight:(BOOL)right {
    UIWindow *w = self.view;
    if (!w || _ball.window != w) return;
    // Both offsets are zero when half the ball is tucked away.
    _dockedLeft = !right;
    CGFloat inset = SSEdgeInset(_edgePercent);
    UIView *container = _ball.superview;
    NSLayoutXAxisAnchor *side = right ? container.rightAnchor : container.leftAnchor;
    _dockX.active = NO;
    _dockX = [_ball.centerXAnchor constraintEqualToAnchor:side constant:right ? -inset : inset];
    _dockX.active = YES;
}
- (void)moveBall:(UIPanGestureRecognizer *)pan {
    UIWindow *w = self.view;
    if (!w || !_ball || pan.view != _ball || _ball.window != w || SSBallHost != self) return;
    UIView *container = _ball.superview;
    CGRect r = container.safeAreaLayoutGuide.layoutFrame;
    CGPoint pt = [pan locationInView:container];
    if (pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed) {
        _dockY.constant = _dragStartY;
        [self dockRight:!_dockedLeft];
        return;
    }
    if (pan.state == UIGestureRecognizerStateBegan) {
        _dragStartY = _dockY.constant;
        _dockX.active = NO;
        _dockX = [_ball.centerXAnchor constraintEqualToAnchor:container.leftAnchor];
        _dockX.active = YES;
    }
    _dockX.constant = MAX(23, MIN(container.bounds.size.width-23, pt.x-CGRectGetMinX(container.bounds)));
    CGFloat limit = MAX(0,r.size.height/2-31);
    _dockY.constant = MAX(-limit,MIN(limit,pt.y-CGRectGetMidY(r)));
    if (pan.state == UIGestureRecognizerStateEnded) {
        [container layoutIfNeeded];
        [self dockRight:pt.x >= CGRectGetMidX(container.bounds)];
        if (!UIAccessibilityIsReduceMotionEnabled()) {
            [UIView animateWithDuration:.22 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut animations:^{
                [container layoutIfNeeded];
            } completion:nil];
        }
    }
}
- (BOOL)ownsVisibleBall {
    UIWindow *w = self.view;
    return _ball && SSBallHost == self && !_ball.hidden && _ball.window == w &&
        !_panel.superview && SSPortraitWindow(w) && Active(w) && w.windowScene.keyWindow == w;
}
- (void)resumeKeyboardScan:(NSUInteger)generation attempts:(NSUInteger)attempts {
    UIWindow *w = self.view;
    if (_keyboardGeneration != generation || _requests || ![self ownsVisibleBall]) return;
    if (attempts && (SSKeyboardOverlaps(w) || HasOverlay(w))) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self resumeKeyboardScan:generation attempts:attempts-1];
        });
        return;
    }
    [self scanWindow];
}
- (void)scanTap {
    if (![self ownsVisibleBall] || ![SSOptions()[@"floating"] boolValue]) return;
    if (_requests) { [self hint:@"正在识别，请稍候"]; return; }
    [_hint removeFromSuperview];
    UIWindow *w = self.view;
    NSUInteger generation = ++_keyboardGeneration;
    if (objc_getAssociatedObject(w.windowScene,&SSKeyboardKey) || SSKeyboardOverlaps(w)) { [self hint:@"请先收起键盘"]; return; }
    [self resumeKeyboardScan:generation attempts:15];
}
- (BOOL)gestureRecognizer:(__unused UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (_panel || _requests || _imageScanActive || !self.view.isKeyWindow) return NO;
    UIView *source=nil;
    for (UIView *v=touch.view; v && v!=self.view; v=v.superview) {
        if ([v isKindOfClass:UIControl.class] || [v isKindOfClass:SS17Panel.class] || [v isKindOfClass:WKWebView.class]) return NO;
        if ([v isKindOfClass:UITextView.class] && ([(UITextView *)v isEditable] || [(UITextView *)v isSecureTextEntry])) return NO;
        if (!source && ([v isKindOfClass:UILabel.class] || [v isKindOfClass:UITextView.class] || [v isKindOfClass:UIImageView.class])) source=v;
    }
    _dragSource=source ?: touch.view;
    return YES;
}
static UIView *SSDragFind(UIView *v, CGPoint point, BOOL photo, int depth, int *budget) {
    if (--*budget<0 || depth>32 || v.hidden || v.alpha<.9 || !CGRectContainsPoint(v.bounds,point) || [v isKindOfClass:UIControl.class] || [v isKindOfClass:WKWebView.class] || [v isKindOfClass:SS17Panel.class]) return nil;
    if (photo && [v isKindOfClass:UIImageView.class] && [(UIImageView *)v image].CGImage) return v;
    if (!photo && [v isKindOfClass:UILabel.class] && [(UILabel *)v text].length) return v;
    if ([v isKindOfClass:UITextView.class]) return !photo && ![(UITextView *)v isEditable] && ![(UITextView *)v isSecureTextEntry] ? v : nil;
    for (UIView *child in v.subviews.reverseObjectEnumerator) {
        UIView *hit=SSDragFind(child,[child convertPoint:point fromView:v],photo,depth+1,budget);
        if (hit || *budget<=0) return hit;
    }
    return nil;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    UIWindow *w=self.view;
    if (_panel || _requests || _imageScanActive || !_dragSource || PageBlock(w,NO)) return NO;
    BOOL photo=SSImageViewer(w); CGPoint p=[g locationInView:w]; int budget=6000;
    UIView *v=SSDragFind(_dragSource,[_dragSource convertPoint:p fromView:w],photo,0,&budget);
    if (!v || v.window!=w) return NO;
    _dragSource=v;
    if (photo) {
        NSMutableArray *regions=[NSMutableArray array]; budget=6000;
        SSPictureRects(w,w,w.bounds,regions,&budget,0,YES);
        if (budget<=0 || regions.count!=1 || !CGRectContainsPoint([regions.firstObject CGRectValue],p) || [v convertRect:v.bounds toView:w].size.width<w.bounds.size.width*.7) return NO;
        return YES;
    }
    return YES;
}
- (void)dragApplication:(UILongPressGestureRecognizer *)g {
    UIView *v=_dragSource; UIWindow *w=self.view;
    if (g.state==UIGestureRecognizerStateBegan) {
        _dragPhoto=[v isKindOfClass:UIImageView.class] ? [(UIImageView *)v image] : nil;
        _dragText=_dragPhoto ? nil : [(UILabel *)v text];
        if (!_dragText.length && !_dragPhoto) return;
        _dragTray=[SSAIDrag begin:g image:_dragPhoto!=nil];
    }
    NSString *action=[_dragTray move:g];
    if (g.state<UIGestureRecognizerStateEnded) return;
    UIImage *photo=_dragPhoto; NSString *text=_dragText;
    _dragTray=nil; _dragSource=nil; _dragPhoto=nil; _dragText=nil;
    if (!action || !v || v.window!=w || _panel || _requests || _imageScanActive || PageBlock(w,NO)) return;
    if (photo ? ([(UIImageView *)v image]!=photo || !SSImageViewer(w)) : (!text || ![text isEqual:[(UILabel *)v text]])) return;
    SS17Panel *panel = SSMountScanPanel(w);
    if (!panel) return;
    _panel = panel; _ball.hidden = YES;
    if (photo) { panel.aiPhoto=photo; [panel offerPictures:@[photo] texts:@[@""]]; }
    else [panel display:text codes:@[]];
    [panel layoutIfNeeded]; [panel aiDrop:action text:text photo:photo];
}
- (void)attach:(UIWindow *)window {
    self.view = window;
    [self refreshButton];
}
- (void)deactivate:(NSNotification *)note {
    // The global capture observer refreshes the button; keep an active Douyin scan intact.
    if ([note.name isEqual:UIScreenCapturedDidChangeNotification] &&
        [NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqualToString:@"com.ss.iphone.ugc.aweme"] &&
        Active(self.view)) return;
    if (([note.name isEqual:UIWindowDidResignKeyNotification] || [note.name isEqual:UIWindowDidBecomeHiddenNotification]) && note.object != self.view) return;
    if ([note.object isKindOfClass:UIScene.class] && note.object != self.view.windowScene) return;
    SSAIForget(self.view);
    [_dragTray removeFromSuperview]; _dragTray=nil; _dragText=nil; _dragPhoto=nil; _dragSource=nil;
    [self detachBall];
    BOOL transient = [note.name isEqual:UIApplicationWillResignActiveNotification] ||
        [note.name isEqual:UISceneWillDeactivateNotification] || [note.name isEqual:UIWindowDidResignKeyNotification];
    if (transient && [_panel suspendPhotoExport]) return;
    [_panel removeFromSuperview]; _panel = nil;
}

- (void)scanArticle:(WKWebView *)web {
    NSURL *url = web.URL;
    if (![@[@"http",@"https"] containsObject:url.scheme.lowercaseString]) { [self hint:@"仅支持普通 HTTP 或 HTTPS 网页"]; return; }
    CGRect viewport = web.scrollView.bounds;
    NSArray *job = [NSArray arrayWithObject:[VNRecognizeTextRequest new]];
    _requests = job;
    __weak typeof(self) weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC),dispatch_get_main_queue(), ^{
        if (weak.requests == job) { weak.requests = nil; [weak hint:@"网页识别超时"]; }
    });
    WKContentWorld *world = [(Class)NSClassFromString(@"WKContentWorld") worldWithName:@"com.user.smartscreen.visible"];
    CGRect clip = SSWebClip(web);
    CGFloat zoom = web.scrollView.zoomScale;
    NSDictionary *args = @{@"qrOnly":@NO,@"cx":@(clip.origin.x),@"cy":@(clip.origin.y),@"cw":@(clip.size.width),@"ch":@(clip.size.height)};
    [web callAsyncJavaScript:[@"return " stringByAppendingString:SSArticleScript()] arguments:args inFrame:nil inContentWorld:world completionHandler:^(id value, NSError *error) {
        SS17Edge *edge = weak;
        if (edge.requests != job) return;
        edge.requests = nil;
        [edge.hint removeFromSuperview];
        UIWindow *w = edge.view;
        NSString *blocked = PageBlock(w,YES);
        if (blocked) { [edge hint:blocked]; return; }
        if (web.scrollView.zoomScale != zoom || web.scrollView.zooming || web.window != w || SSMainWeb(w,edge.ball) != web || !CGRectEqualToRect(clip,SSWebClip(web)) || ![url isEqual:web.URL] || !CGRectEqualToRect(web.scrollView.bounds,viewport)) { [edge hint:@"页面已变化，请重试"]; return; }
        if (error) { [edge hint:@"网页脚本执行失败，请刷新页面后重试"]; return; }
        if ([value isKindOfClass:NSNumber.class]) { [edge hint:@"网页正文加载中，请稍后再点"]; return; }
        if (![value isKindOfClass:NSDictionary.class] && ![value isKindOfClass:NSString.class]) { [edge hint:@"网页处于输入状态或受保护"]; return; }
        NSDictionary *article = [value isKindOfClass:NSDictionary.class] ? value : @{};
        NSMutableArray *rows = [NSMutableArray array];
        for (NSArray *item in article[@"rows"]) {
            SS17ScanLine *line = [SS17ScanLine webLine:item];
            if (line) [rows addObject:line];
        }
        // A text-free page may still contain a photo. Only an explicit system
        // paste can supply one here; never snapshot a web view.
        edge.ball.hidden = YES;
        SS17Panel *panel = SSMountScanPanel(w);
        if (!panel) return;
        edge.panel = panel;
        NSString *text = article[@"text"] ?: @"";
        CGRect region = [web convertRect:UIEdgeInsetsInsetRect(web.bounds,web.scrollView.adjustedContentInset) toView:panel];
        __weak SS17Panel *wp = panel;
        __weak WKWebView *wv = web;
        __block NSUInteger serial = 0;
        BOOL (^current)(void) = ^BOOL{
            SS17Panel *p = wp; WKWebView *v = wv; UIWindow *win = p.window;
            if (!win || !v || v.window != win || PageBlock(win,YES) || ![v.URL isEqual:url] || !CGRectEqualToRect(viewport,v.scrollView.bounds) || v.scrollView.zoomScale != zoom || !CGRectEqualToRect(clip,SSWebClip(v))) return NO;
            BOOL enabled = p.userInteractionEnabled;
            @try { p.userInteractionEnabled = NO; return SSMainWeb(win,nil) == v; }
            @finally { p.userInteractionEnabled = enabled; }
        };
        panel.webQR = ^{
            NSUInteger ticket = ++serial;
            if (!current()) { [wp receiveWebQR:nil error:@"页面已变化，请重新识屏"]; return; }
            NSMutableDictionary *options = args.mutableCopy; options[@"qrOnly"] = @YES;
            [wv callAsyncJavaScript:[@"return " stringByAppendingString:SSArticleScript()] arguments:options inFrame:nil inContentWorld:world completionHandler:^(id result, NSError *failure) {
                if (ticket != serial || !wp.window) return;
                if (!current() || failure || ![result isKindOfClass:NSString.class]) { [wp receiveWebQR:nil error:@"网页不可读取，请重新识屏"]; return; }
                NSString *encoded = result;
                UIImage *image = encoded.length && encoded.length < 6000000 ? [UIImage imageWithData:[[NSData alloc] initWithBase64EncodedString:encoded options:0]] : nil;
                [wp receiveWebQR:image error:image ? nil : ([encoded isEqual:@"blocked"] ? @"网页限制读取，请打开原图识别" : @"未找到可识别的图片")];
            }];
        };
        if (!CGRectIsEmpty(region)) [panel presentScan:nil region:region text:text codes:@[] lines:rows pictures:@[] captions:@[]];
        else [panel display:text codes:@[]];
    }];
}

- (void)scanWindow {
    UIWindow *w = self.view;
    NSString *blockReason = PageBlock(w,YES);
    UIView *target = w;
    BOOL playback = NO;
    BOOL douyin = [NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqual:@"com.ss.iphone.ugc.aweme"];
    if (!blockReason) {
        int budget = 6000;
        UIView *list = douyin ? SSFind(w,w,YES,&budget,0) : nil;
        budget = 6000;
        WKWebView *web = list ? nil : SSMainWeb(w,_ball);
        if (web) { [self scanArticle:web]; return; }
        target = list ?: w;
        budget = 6000;
        blockReason = list ? LayerBlock(list.layer,&budget,0,NO) : PageBlock(w,NO);
        // Retry full-window OCR with playback layers allowed in every host.
        // PageBlock still checks sensitive content, web views and remote surfaces.
        if (!list && blockReason) {
            blockReason = PageBlock(w,SSPlayback);
            playback = !blockReason;
        }
    }
    CGRect crop = CGRectNull;
    if ([blockReason isEqual:@"当前页面有其他窗口遮挡，请关闭后重试"]) {
        crop = SSTencentPhoto(w);
        if (!CGRectIsNull(crop)) blockReason = SSPageInRect(w,NO,crop);
        NSString *bid = NSBundle.mainBundle.bundleIdentifier.lowercaseString;
        if ([blockReason isEqual:@"当前页面有其他窗口遮挡，请关闭后重试"] && ([bid isEqual:@"com.tencent.mqq"] || [bid isEqual:@"com.tencent.xin"])) {
            UIWindow *other = nil;
            NSString *stage = nil;
            BOOL found = SSOverlayCheck(w,crop,&other,&stage);
            BOOL viewer = SSImageViewer(w);
            NSMutableArray<NSValue *> *items = [NSMutableArray array];
            int budget = 6000;
            SSPictureRects(w,w,w.bounds,items,&budget,0,viewer);
            CGRect r = items.count ? items.firstObject.CGRectValue : CGRectZero;
            NSString *name = found ? NSStringFromClass(other.class) : @"已消失";
            blockReason = [NSString stringWithFormat:@APELIN_VERSION @" 遮挡·%@ V%d N%ld %.0f×%.0f\n%@ L%.0f/%.0f",stage ?: @"瞬时",viewer,(long)(budget<=0 ? -1 : (NSInteger)items.count),r.size.width,r.size.height,name,w.windowLevel,other.windowLevel];
        }
    }
    if (blockReason) {
        ClockStage("page-blocked");
        [self hint:blockReason];
        return;
    }
    CGRect bounds = target.bounds;
    CGRect visible = CGRectIsNull(crop) ? CGRectIntersection(bounds,[target convertRect:w.bounds fromView:w]) : crop;
    CGSize size = visible.size;
    if (CGRectIsNull(visible) || MIN(size.width,size.height) < 80) return;
    CGRect scanFrame = [target convertRect:visible toView:w];
    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.defaultFormat;
    fmt.scale = MIN(w.windowScene.screen.scale, 2600/MAX(size.width,size.height));
    __block BOOL ok = NO;
    // Include the visibility change in the frame used by OCR and every export.
    NSUInteger generation = _keyboardGeneration;
    _imageScanActive = YES;
    [_ball.layer removeAllAnimations];
    _ball.hidden = YES;
    NSMutableArray<UIView *> *rail = [NSMutableArray array];
    if (douyin && target == w) {
        int railBudget = 6000;
        SSCollectRail(w,w,rail,&railBudget,0);
        // A custom player may have no AVPlayerLayer. Require a vertical group in that case.
        if (!playback) {
            CGFloat top = CGRectGetMaxY(bounds), bottom = CGRectGetMinY(bounds);
            BOOL feed = NO;
            for (UIView *item in rail) {
                for (UIView *p = item; p && p != w; p = p.superview) {
                    NSString *name = NSStringFromClass(p.class).lowercaseString;
                    if ([name containsString:@"feed"] || [name containsString:@"player"] || [name containsString:@"video"] || [name containsString:@"interaction"]) { feed = YES; break; }
                }
                CGRect r = [item convertRect:item.bounds toView:w];
                top = MIN(top,CGRectGetMinY(r)); bottom = MAX(bottom,CGRectGetMaxY(r));
            }
            if (!feed || bottom-top < 180 || (rail.count < 3 && rail.firstObject.bounds.size.height < 180)) [rail removeAllObjects];
        }
    }
    BOOL douyinPhotoPost = NO;
    if (douyin) {
        int badgeBudget = 6000;
        douyinPhotoPost = SSFindPhotoBadge(w,&badgeBudget,0);
    }
    BOOL videoFrame = playback || (rail.count > 0 && !douyinPhotoPost);
    UIImage *image;
    @try {
        [UIView performWithoutAnimation:^{ for (UIView *item in rail) item.layer.hidden = YES; }];
        image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt] imageWithActions:^(__unused UIGraphicsImageRendererContext *c) {
            CGRect destination = CGRectOffset(bounds,-visible.origin.x,-visible.origin.y);
            ok = [target drawViewHierarchyInRect:destination afterScreenUpdates:YES];
        }];
    } @finally {
        [UIView performWithoutAnimation:^{ for (UIView *item in rail) item.layer.hidden = NO; }];
    }
    if (generation != _keyboardGeneration) return;
    if ((!ok && !playback) || !image.CGImage || !SSScanStillValid(w,target,playback,crop)) {
        _imageScanActive = NO;
        [self refreshButton];
        ClockStage("render-stopped"); [self hint:@"页面绘制未完成，请稍后重试"]; return;
    }
    NSMutableArray<NSValue *> *regions = [NSMutableArray array];
    int imageBudget = 6000;
    if (!videoFrame && target == w) SSPictureRects(target,target,visible,regions,&imageBudget,0,SSImageViewer(w));
    if (imageBudget <= 0) [regions removeAllObjects];
    if (regions.count > 3) [regions removeObjectsInRange:NSMakeRange(3,regions.count-3)];
    if (douyin && !videoFrame && target == w && regions.count) {
        visible = regions.firstObject.CGRectValue;
        size = visible.size;
        scanFrame = [target convertRect:visible toView:w];
    }
    BOOL singlePreview=target==w && !videoFrame && regions.count==1 && (SSImageViewer(w) || douyin);
    UIImage *douyinNative = nil;
    if (douyin && !videoFrame && target == w) {
        int nativeBudget = 6000;
        douyinNative = SSDouyinNativePhoto(target,visible,target,&nativeBudget,0);
    }
    ClockStage("ocr-start");
    if (![SSOptions()[@"silent"] boolValue]) [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    VNRecognizeTextRequest *ocr = [VNRecognizeTextRequest new];
    ocr.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    ocr.recognitionLanguages = @[@"zh-Hans", @"en-US"];
    VNDetectBarcodesRequest *qr = [VNDetectBarcodesRequest new];
    qr.symbologies = @[VNBarcodeSymbologyQR];
    NSArray *job = @[ocr,qr]; _requests = job;
    __weak typeof(self) weak = self;
    __weak NSArray *pending = job;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        SS17Edge *edge = weak;
        NSArray *current = pending;
        if (current && edge.requests == current) {
            [edge cancelScan];
            [edge refreshButton];
            [edge hint:@"识别超时，请重新点击悬浮球"];
        }
    });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{ @autoreleasepool {
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:image.CGImage options:@{}];
        BOOL completed = [handler performRequests:job error:nil];
        BOOL success = completed || ocr.results != nil;
        NSMutableArray *lines = [NSMutableArray array], *codes = [NSMutableArray array];
        NSMutableArray<SS17ScanLine *> *rows = [NSMutableArray array];
        for (VNRecognizedTextObservation *item in ocr.results) {
            VNRecognizedText *candidate = [item topCandidates:1].firstObject;
            if (!candidate.string.length) continue;
            [lines addObject:candidate.string];
            if (!success) continue;
            CGRect b = item.boundingBox;
            b.origin.y = 1.0 - CGRectGetMaxY(b);
            SS17ScanLine *row = [SS17ScanLine lineForCandidate:candidate box:b];
            if (row) [rows addObject:row];
        }
        for (VNBarcodeObservation *item in qr.results) {
            NSString *s = item.payloadStringValue;
            if (s.length && ![codes containsObject:s]) [codes addObject:s];
        }
        NSString *text = [lines componentsJoinedByString:@"\n"];
        NSMutableArray *pictures = [NSMutableArray array], *captions = [NSMutableArray array];
        for (NSValue *region in regions) {
            CGRect r = CGRectOffset(region.CGRectValue,-visible.origin.x,-visible.origin.y);
            CGRect extent = CGRectMake(0,0,CGImageGetWidth(image.CGImage),CGImageGetHeight(image.CGImage));
            CGRect px = CGRectIntegral(CGRectApplyAffineTransform(r,CGAffineTransformMakeScale(image.scale,image.scale)));
            px = CGRectIntersection(extent,px);
            if (!SSValidPixelCrop(px.origin.x,px.origin.y,px.size.width,px.size.height,extent.size.width,extent.size.height)) continue;
            // Full-page scans include the render in the panel. A bounded photo scan does not.
            if (CGRectEqualToRect(px,extent)) {
                if (singlePreview && !CGRectIsNull(crop) && CGRectEqualToRect(region.CGRectValue,visible)) {
                    [pictures addObject:image];
                    [captions addObject:text];
                }
                continue;
            }
            CGImageRef crop = CGImageCreateWithImageInRect(image.CGImage,px);
            if (!crop) continue;
            [pictures addObject:[UIImage imageWithCGImage:crop scale:image.scale orientation:UIImageOrientationUp]];
            CGImageRelease(crop);
            NSMutableArray *inside = [NSMutableArray array];
            for (VNRecognizedTextObservation *item in ocr.results) {
                CGRect b = item.boundingBox;
                CGPoint center = CGPointMake(CGRectGetMidX(b)*size.width,(1-CGRectGetMidY(b))*size.height);
                if (!CGRectContainsPoint(r,center)) continue;
                NSString *line = [item topCandidates:1].firstObject.string;
                if (line.length) [inside addObject:line];
            }
            [captions addObject:[inside componentsJoinedByString:@"\n"]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            SS17Edge *edge = weak;
            if (edge.requests != job) return;
            edge.requests = nil;
            UIWindow *window = (UIWindow *)edge.view;
            [edge.hint removeFromSuperview];
            if (!SSScanStillValid(window,target,playback,crop) || !CGRectEqualToRect(scanFrame,[target convertRect:visible toView:window]) || !CGRectEqualToRect(bounds,target.bounds) || (CGRectIsNull(crop) && !CGRectEqualToRect(visible,CGRectIntersection(bounds,[target convertRect:window.bounds fromView:window])))) {
                edge.imageScanActive = NO;
                [edge refreshButton];
                [edge hint:@"窗口状态已改变，请重新识屏"];
                return;
            }
        SS17Panel *panel = SSMountScanPanel(window);
        if (!panel) {
            edge.imageScanActive = NO;
            [edge refreshButton];
            return;
        }
        edge.ball.hidden = YES;
        edge.panel = panel;
        if (douyinNative && !pictures.count) {
            [pictures addObject:douyinNative];
            [captions addObject:@""];
        } else if (douyinNative && pictures.count) {
            pictures[0] = douyinNative;
            if (captions.count) captions[0] = @"";
        }
        edge.imageScanActive = NO;
            if (singlePreview) panel.aiPhoto=douyinNative ?: pictures.firstObject ?: (CGRectEqualToRect(visible,[regions.firstObject CGRectValue]) ? image : nil);
            panel.douyinPlayback = douyin && videoFrame && target == window;
            panel.douyinStaticPhoto = douyin && !videoFrame && target == window && (pictures.count > 0 || douyinNative != nil);
            // Only full-window scans have a matching, exportable background.
            if (target == window || rows.count || codes.count) {
                CGRect region = target == window && CGRectIsNull(crop) ? CGRectNull : [panel convertRect:scanFrame fromView:window];
                [panel presentScan:image region:region text:success ? text : nil codes:codes lines:rows
                          pictures:pictures captions:captions];
            } else {
                [panel display:success ? text : nil codes:codes];
            }
            ClockStage("panel-attached");
        });
    }});
}
@end

static char edgeKey;
static BOOL SSOwnsPanel(UIWindow *window) {
    SS17Edge *edge = objc_getAssociatedObject(window,&edgeKey);
    return edge && edge.panel.superview && edge.panel.window == window;
}
static void (*OriginalKey)(UIWindow *, SEL);
static void SSAttachWindow(UIWindow *w) {
    if (!SSHostWindow(w)) return;
    SS17Edge *edge = objc_getAssociatedObject(w,&edgeKey);
    if (edge) { [edge attach:w]; return; }
    edge = [SS17Edge new];
    objc_setAssociatedObject(w,&edgeKey,edge,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [edge attach:w];
    UILongPressGestureRecognizer *drag=[[UILongPressGestureRecognizer alloc] initWithTarget:edge action:@selector(dragApplication:)];
    drag.minimumPressDuration=.55; drag.delegate=edge; drag.cancelsTouchesInView=NO;
    [w addGestureRecognizer:drag];

    [NSNotificationCenter.defaultCenter addObserver:edge selector:@selector(buttonChanged:) name:@"SS17RefreshButton" object:nil];
    for (NSString *n in @[UIWindowDidResignKeyNotification, UIApplicationWillResignActiveNotification,
                          UIWindowDidBecomeHiddenNotification, UIApplicationDidEnterBackgroundNotification,
                          UISceneDidEnterBackgroundNotification, UISceneDidDisconnectNotification,
                          UISceneWillDeactivateNotification, UIApplicationProtectedDataWillBecomeUnavailable,
                          UIScreenCapturedDidChangeNotification])
        [NSNotificationCenter.defaultCenter addObserver:edge selector:@selector(deactivate:) name:n object:nil];
}

static void (*SSOriginalAdded)(UIWindow *, SEL, UIView *);
static char SSWindowContentRefreshKey;
static void SSWindowAdded(UIWindow *w, SEL sel, UIView *child) {
    SSOriginalAdded(w,sel,child);
    if (!w.isKeyWindow || w.hidden || !w.windowScene || w.windowLevel >= UIWindowLevelAlert) return;
    SS17Edge *edge = objc_getAssociatedObject(w,&edgeKey);
    if (child == edge.ball || child == edge.panel || child == edge.hint || edge.requests || edge.imageScanActive || edge.panel.superview) return;
    if (objc_getAssociatedObject(w,&SSWindowContentRefreshKey)) return;
    objc_setAssociatedObject(w,&SSWindowContentRefreshKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIWindow *weakWindow = w;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        UIWindow *window = weakWindow;
        if (!window) return;
        objc_setAssociatedObject(window,&SSWindowContentRefreshKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!window.isKeyWindow || window.windowScene.keyWindow != window || window.hidden) return;
        SS17Edge *current = objc_getAssociatedObject(window,&edgeKey);
        if (current.panel.superview || current.requests || current.imageScanActive || current.hint.superview) return;
        if (!current) SSAttachWindow(window);
        else if (!current.ball || current.ball.hidden || (current.ball.superview == window && window.subviews.lastObject != current.ball)) [current refreshButton];
    });
}

static char SSWindowLayoutStateKey;
static void (*SSOriginalLayout)(UIWindow *, SEL);
static void SSWindowLayout(UIWindow *w, SEL sel) {
    SSOriginalLayout(w, sel);
    SS17Edge *edge = objc_getAssociatedObject(w, &edgeKey);
    if (!edge) return;
    BOOL portrait = SSPortraitWindow(w);
    BOOL covered = SSKeyboardOverlaps(w);
    enum { Portrait = 1, Keyboard = 2 };
    NSUInteger state = (portrait ? Portrait : 0) | (covered ? Keyboard : 0);
    NSNumber *previous = objc_getAssociatedObject(w, &SSWindowLayoutStateKey);
    if (previous && previous.unsignedIntegerValue == state) {
        UIButton *ball = edge.ball;
        UIView *container = SSBallContainer(w);
        BOOL needsBall = [SSOptions()[@"floating"] boolValue] && container && (!ball || ball.hidden || ball.superview != container);
        if (needsBall && w.windowScene.keyWindow == w && !edge.imageScanActive && !edge.panel.superview &&
            !edge.requests && !SSPhotoExportActive(w.windowScene) && portrait && Active(w)) {
            [NSObject cancelPreviousPerformRequestsWithTarget:edge selector:@selector(refreshButton) object:nil];
            [edge performSelector:@selector(refreshButton) withObject:nil afterDelay:0];
        }
        return;
    }
    objc_setAssociatedObject(w, &SSWindowLayoutStateKey, @(state), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!portrait) { [edge detachBall]; return; }
    if (covered) [edge cancelScan];
    // The guide may settle after DidHide, or collapse without a hide notification.
    // Never clear a floating keyboard or a pending show/hide transition here.
    UIWindowScene *scene = w.windowScene;
    if (!covered && (previous.unsignedIntegerValue & Keyboard) && scene.keyWindow == w &&
        objc_getAssociatedObject(scene,&SSKeyboardKey) == SSDockedKeyboard) {
        objc_setAssociatedObject(scene,&SSKeyboardKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    dispatch_async(dispatch_get_main_queue(), ^{ [edge refreshButton]; });
}

static void HookKey(UIWindow *w, SEL sel) {
    OriginalKey(w,sel);
    dispatch_async(dispatch_get_main_queue(), ^{ SSAttachWindow(w); });
}

// Never probe QQ's temporary menu windows during passive refresh. Actra
// attaches directly on demand, not through this lifecycle callback.
static BOOL SSQQOnDemand(void) {
    if (![NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqual:@"com.tencent.mqq"]) return NO;
    NSDictionary *options = SSOptions();
    return [options[@"disabled"] boolValue] || ![options[@"floating"] boolValue];
}
static void CheckForegroundWindows(void) {
    if (SSQQOnDemand()) return;
    BOOL found = NO;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive || ![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindow *w = ((UIWindowScene *)scene).keyWindow;
        if (!SSHostWindow(w)) continue;
        SSAttachWindow(w);
        SS17Edge *edge = objc_getAssociatedObject(w,&edgeKey);
        if (edge.view == w) found = YES;
    }
    ClockStage(found ? "attached" : "no-foreground-window");
}

// Only listen while active: do not replay a press after switching apps.
static void SSActraListen(BOOL active) {
    static int token = -1;
    if (token != -1) { notify_cancel(token); token = -1; }
    if (!active || ![SSOptions()[@"actra"] boolValue]) return;
    int result = notify_register_dispatch(APELIN_PACKAGE_ID "/actra.scan.v1", &token, dispatch_get_main_queue(), ^(int t){
        if (t != token) return;
        UIApplication *app = UIApplication.sharedApplication;
        if (app.applicationState != UIApplicationStateActive || !app.protectedDataAvailable) return;
        NSDictionary *p = SSBallPolicy(NO);
        if (![p[@"enabled"] boolValue] || ![p[@"actra"] boolValue]) return;
        UIWindow *target = nil;
        for (UIScene *s in app.connectedScenes) {
            if (s.activationState != UISceneActivationStateForegroundActive || ![s isKindOfClass:UIWindowScene.class]) continue;
            UIWindow *w = ((UIWindowScene *)s).keyWindow;
            if (!w || !Active(w) || !SSPortraitWindow(w)) continue;
            if (target) return;
            target = w;
        }
        if (!target || SSPhotoExportActive(target.windowScene) || SSOwnsPanel(target)) return;
        static NSTimeInterval last;
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (last > 0 && now-last < 0.25) return;
        // Active() already validated the host. Avoid relaying out the ball before OCR.
        SS17Edge *edge = objc_getAssociatedObject(target,&edgeKey);
        if (!edge || edge.view != target) {
            SSAttachWindow(target);
            edge = objc_getAssociatedObject(target,&edgeKey);
        }
        if (!edge || edge.view != target || edge.requests || edge.imageScanActive || edge.panel.superview) return;
        last = now;
        [edge scanWindow]; // retains PageBlock checks and the original OCR flow
    });
    if (result != NOTIFY_STATUS_OK) token = -1;
}

__attribute__((constructor)) static void TweakInitialize(void) {
    os_log(TweakLog(), "ApelinLoaded %{public}s in %{public}s", APELIN_BUILD_ID, getprogname());
    @autoreleasepool {
        NSBundle *b = NSBundle.mainBundle;
        NSString *bid = b.bundleIdentifier.lowercaseString;
        if (!bid.length || ![b.bundlePath hasSuffix:@".app"] || objc_getClass("SpringBoard")) return;
        for (NSString *s in @[@"springboard", @"preferences", @"passbook", @"wallet", @"bank", @"password", @"authenticator", @"alipay", @"health", @"keychain", @"payment", @"wiki.qaq.apelin"])
            if ([bid containsString:s] && ![bid isEqualToString:@"com.apple.preferences"] &&
                ![bid isEqualToString:@"wiki.qaq.apelin"]) return;
        NSString *process = NSProcessInfo.processInfo.processName.lowercaseString;
        if (b.infoDictionary[@"NSExtension"]) return;
        if ([bid hasPrefix:@"com.apple."]) {
            for (NSString *host in @[@"widget", @"todayview", @"today-view", @"chronoservices", @"chronod", @"pegalus", @"druid"]) {
                if ([bid containsString:host] || [process containsString:host]) return;
            }
        }
        if ([bid hasPrefix:@"com.apple."] && ([bid containsString:@"keyboard"] || [bid containsString:@"textinput"] || [bid containsString:@"inputmethod"] || [process containsString:@"keyboard"] || [process containsString:@"textinput"])) return;
        NSDictionary *startup = SSBallPolicy(NO);
        if (![startup[@"enabled"] boolValue] || (![startup[@"floating"] boolValue] && ![startup[@"actra"] boolValue])) return;
        // QQ manages its own forwarding overlays. Observe scene/window events only.
        if (![bid isEqualToString:@"com.tencent.mqq"]) {
            MSHookMessageEx(UIWindow.class,@selector(layoutSubviews),(IMP)SSWindowLayout,(IMP *)&SSOriginalLayout);
            MSHookMessageEx(UIWindow.class,@selector(didAddSubview:),(IMP)SSWindowAdded,(IMP *)&SSOriginalAdded);
            MSHookMessageEx(UIWindow.class,@selector(becomeKeyWindow),(IMP)HookKey,(IMP *)&OriginalKey);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            for (NSString *name in @[UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification, UIWindowDidBecomeKeyNotification,
                                     UIWindowDidBecomeVisibleNotification, UIWindowDidBecomeHiddenNotification, UIKeyboardDidHideNotification,
                                     UIApplicationProtectedDataDidBecomeAvailable, UIScreenCapturedDidChangeNotification, @"SS17RefreshButton"]) {
                [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                    static NSUInteger generation;
                    NSUInteger ticket = ++generation;
                    if (SSQQOnDemand()) {
                        if ([note.name isEqual:UIApplicationDidBecomeActiveNotification] || [note.name isEqual:UIWindowDidBecomeKeyNotification]) {
                            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                                if (![scene isKindOfClass:UIWindowScene.class]) continue;
                                NSHashTable *owners = objc_getAssociatedObject(scene,&SSBallOwnerKey);
                                for (SS17Edge *edge in owners.allObjects)
                                    if (edge.panel && edge.view.isKeyWindow) [edge refreshButton];
                            }
                        }
                        return;
                    }
                    dispatch_async(dispatch_get_main_queue(), ^{ if (ticket == generation) CheckForegroundWindows(); });
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 450*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                        if (ticket == generation) CheckForegroundWindows();
                    });
                }];
            }
            for (NSString *event in @[UIApplicationWillResignActiveNotification, UIApplicationDidBecomeActiveNotification, @"SS17RefreshButton"]) {
                [NSNotificationCenter.defaultCenter addObserverForName:event object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
                    SSActraListen(![n.name isEqual:UIApplicationWillResignActiveNotification] && UIApplication.sharedApplication.applicationState == UIApplicationStateActive);
                }];
            }
            SSActraListen(UIApplication.sharedApplication.applicationState == UIApplicationStateActive);
            CheckForegroundWindows();
        });
    }
}
