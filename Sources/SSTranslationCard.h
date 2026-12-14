#pragma once
#import <UIKit/UIKit.h>
#import "SSOnlineTranslation.h"

@interface SS17TranslationCard : NSObject
@property(nonatomic,copy) void (^onConfigure)(void);
- (instancetype)initWithHost:(UIStackView *)list source:(NSString *)source chinese:(BOOL)chinese;
- (void)present;
- (void)cancel;
@end
