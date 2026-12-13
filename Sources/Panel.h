#import <UIKit/UIKit.h>

static NSString *const SSPrefKey = @"com.user.smartscreen.options";
NSDictionary *SSOptions(void);
BOOL SSPhotoExportActive(UIWindowScene *scene);
static inline NSDictionary *SSLocal(void) {
    return [NSUserDefaults.standardUserDefaults dictionaryForKey:SSPrefKey] ?: @{};
}

@interface SS17Panel : UIView
@property(nonatomic,strong) UIImage *visiblePage;
- (void)settings;
- (void)offerPictures:(NSArray<UIImage *> *)pictures texts:(NSArray<NSString *> *)texts;
- (void)display:(NSString *)text codes:(NSArray<NSString *> *)codes;
@end
