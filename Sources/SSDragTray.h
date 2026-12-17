#pragma once
#import "Panel.h"
@interface SSDragTray : UIView
@property(nonatomic,copy) NSArray<NSString *> *names;
@property(nonatomic) CGPoint origin;
@property(nonatomic,strong) NSArray<UILabel *> *targets;
+ (instancetype)begin:(UIGestureRecognizer *)gesture image:(BOOL)image;
- (NSString *)move:(UIGestureRecognizer *)gesture;
@end
