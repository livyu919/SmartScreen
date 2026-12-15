#pragma once
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

// Imported only by Panel.m. Draw the rim separately from the backdrop blur.
@interface SS17DockRim : UIView
@end

@implementation SS17DockRim
+ (Class)layerClass { return CAGradientLayer.class; }
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.opaque = NO;
        CAGradientLayer *light = (CAGradientLayer *)self.layer;
        light.startPoint = CGPointZero;
        light.endPoint = CGPointMake(1,1);
        light.colors = @[(id)[UIColor colorWithWhite:1 alpha:.90].CGColor,
                         (id)[UIColor colorWithWhite:1 alpha:.26].CGColor,
                         (id)[UIColor colorWithWhite:1 alpha:.07].CGColor,
                         (id)[UIColor colorWithWhite:1 alpha:.65].CGColor];
        light.locations = @[@0, @0.32, @0.62, @1];
        light.shadowColor = UIColor.whiteColor.CGColor;
        light.shadowOpacity = .38;
        light.shadowRadius = 1.6;
        light.shadowOffset = CGSizeZero;
        CALayer *edge = [CALayer layer];
        edge.cornerCurve = kCACornerCurveContinuous;
        edge.borderColor = UIColor.whiteColor.CGColor;
        light.mask = edge;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CALayer *edge = self.layer.mask;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    edge.frame = self.bounds;
    edge.cornerRadius = self.layer.cornerRadius;
    edge.maskedCorners = self.layer.maskedCorners;
    edge.borderWidth = 1.0 / MAX(1, self.traitCollection.displayScale);
    edge.contentsScale = MAX(1, self.traitCollection.displayScale);
    [CATransaction commit];
}
@end

// Interpolate only the material, leaving the rim and controls fully opaque.
@interface SS17GlassMaterial : UIVisualEffectView
@property(nonatomic,strong) UIViewPropertyAnimator *materialAnimator;
- (void)refreshMaterial;
@end

@implementation SS17GlassMaterial
- (void)refreshMaterial {
    [_materialAnimator stopAnimation:YES];
    _materialAnimator = nil;
    self.effect = nil;
    BOOL solid = UIAccessibilityIsReduceTransparencyEnabled() || self.traitCollection.accessibilityContrast == UIAccessibilityContrastHigh;
    self.contentView.backgroundColor = solid ? UIColor.secondarySystemBackgroundColor : UIColor.clearColor;
    if (solid || !self.window) return;
    __weak SS17GlassMaterial *weak = self;
    _materialAnimator = [[UIViewPropertyAnimator alloc] initWithDuration:1 curve:UIViewAnimationCurveLinear animations:^{
        weak.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
    }];
    _materialAnimator.scrubsLinearly = YES;
    _materialAnimator.fractionComplete = .62;
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self refreshMaterial];
}
- (void)dealloc { [_materialAnimator stopAnimation:YES]; }
@end

static inline UIVisualEffectView *SSInstallGlass(UIView *host, CGFloat radius) {
    if (!host) return nil;
    host.backgroundColor = UIColor.clearColor;
    // Inherit the scene's appearance for both material and labels.
    UIVisualEffectView *glass = nil;
    for (UIView *view in host.subviews) {
        if ([view isKindOfClass:UIVisualEffectView.class] && [view.accessibilityIdentifier isEqualToString:@"SSGlass.background.v1"]) {
            glass = (UIVisualEffectView *)view;
            break;
        }
    }
    if (!glass) {
        glass = [[SS17GlassMaterial alloc] initWithEffect:nil];
        glass.accessibilityIdentifier = @"SSGlass.background.v1";
        glass.userInteractionEnabled = NO;
        glass.accessibilityElementsHidden = YES;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glass.clipsToBounds = YES;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        [host insertSubview:glass atIndex:0];
    }
    glass.frame = host.bounds;
    glass.layer.maskedCorners = host.layer.maskedCorners;
    glass.layer.cornerRadius = MAX(0,radius);
    SS17DockRim *rim = nil;
    for (UIView *view in glass.contentView.subviews) {
        if ([view isKindOfClass:SS17DockRim.class]) { rim = (SS17DockRim *)view; break; }
    }
    if (!rim) {
        rim = [[SS17DockRim alloc] initWithFrame:glass.contentView.bounds];
        rim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [glass.contentView addSubview:rim];
    }
    rim.layer.cornerCurve = kCACornerCurveContinuous;
    rim.layer.cornerRadius = glass.layer.cornerRadius;
    rim.layer.maskedCorners = glass.layer.maskedCorners;
    [rim setNeedsLayout];
    return glass;
}
