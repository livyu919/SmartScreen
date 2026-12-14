#pragma once
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <string.h>

// The Settings preview and the injected button use the same palette and size.
static inline NSArray<NSString *> *SSBallStyles(void) {
    return @[@"default", @"red", @"yellow", @"black", @"green", @"blue", @"brown", @"image"];
}

static inline UIColor *SSBallFill(NSString *style) {
    if ([style isEqualToString:@"red"]) return UIColor.systemRedColor;
    if ([style isEqualToString:@"yellow"]) return UIColor.systemYellowColor;
    if ([style isEqualToString:@"black"]) return UIColor.blackColor;
    if ([style isEqualToString:@"green"]) return [UIColor colorWithRed:.06 green:.57 blue:.30 alpha:1];
    if ([style isEqualToString:@"blue"]) return UIColor.systemBlueColor;
    if ([style isEqualToString:@"brown"]) return [UIColor colorWithRed:.53 green:.34 blue:.21 alpha:1];
    return UIColor.systemIndigoColor;
}

static inline UIImage *SSBallPhoto(NSData *data) {
    static const unsigned char header[] = {137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82,0,0,0,138,0,0,0,138};
    if (![data isKindOfClass:NSData.class] || data.length < sizeof(header) || data.length > 131072 ||
        memcmp(data.bytes,header,sizeof(header))) return nil;
    UIImage *image = [UIImage imageWithData:data scale:3];
    return image.CGImage ? [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] : nil;
}

static inline NSString *SSBallChoice(id stored, UIImage *photo) {
    // Versions before 0.5.1 stored an image but no explicit style.
    if (!stored) return photo ? @"image" : @"default";
    if (![stored isKindOfClass:NSString.class] || ![SSBallStyles() containsObject:stored]) return @"default";
    return !photo && [stored isEqualToString:@"image"] ? @"default" : stored;
}

static inline NSInteger SSEdgePercent(id value) {
    if (![value isKindOfClass:NSNumber.class]) return 50;
    return MAX(0, MIN(50, [value integerValue]));
}

// Percent of the 46 pt diameter beyond the physical edge. Keep the old gap at zero.
static inline CGFloat SSEdgeInset(NSInteger percent) {
    return percent == 0 ? 31.0 : 23.0 - 46.0 * percent / 100.0;
}

static inline void SSStyleBall(UIButton *ball, NSString *style, UIImage *photo, BOOL translucent) {
    BOOL usePhoto = [style isEqualToString:@"image"] && photo != nil;
    UIImage *icon = usePhoto ? photo : [UIImage systemImageNamed:@"text.viewfinder"];
    ball.backgroundColor = usePhoto ? UIColor.clearColor : SSBallFill(style);
    ball.tintColor = [style isEqualToString:@"yellow"] ? UIColor.blackColor : UIColor.whiteColor;
    ball.layer.cornerRadius = 23;
    ball.layer.shadowOpacity = .22;
    ball.layer.shadowOffset = CGSizeMake(0,2);
    ball.layer.shadowRadius = 5;
    // Keep the photo on the button's full bounds, independent of imageView layout.
    [ball setImage:(usePhoto ? nil : icon) forState:UIControlStateNormal];
    ball.imageView.hidden = usePhoto;
    ball.tintColor = usePhoto ? UIColor.clearColor : ball.tintColor;
    [ball setBackgroundImage:usePhoto ? photo : nil forState:UIControlStateNormal];
    [ball setBackgroundImage:usePhoto ? photo : nil forState:UIControlStateHighlighted];
    [ball setNeedsLayout];
    ball.alpha = translucent ? .5 : 1;
}
