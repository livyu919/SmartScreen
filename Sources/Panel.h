#import <UIKit/UIKit.h>

static NSString *const SSPrefKey = @"com.user.smartscreen.options";
NSDictionary *SSOptions(void);
BOOL SSPhotoExportActive(UIWindowScene *scene);

void SS17GlassBackdrop(UIView *host, CGFloat radius);
static inline NSDictionary *SSLocal(void) {
    return [NSUserDefaults.standardUserDefaults dictionaryForKey:SSPrefKey] ?: @{};
}

@class SS17ScanLine;
void SSAIForget(UIWindow *window);
@interface SS17Panel : UIView
@property(nonatomic,strong) UIImage *visiblePage;
@property(nonatomic,weak) UIImage *aiPhoto;
- (void)aiDrop:(NSString *)action text:(NSString *)text photo:(UIImage *)photo;
- (void)aiVideoQuestionPrompt;
@property(nonatomic) BOOL douyinPlayback;
@property(nonatomic) BOOL douyinStaticPhoto;
@property(nonatomic,copy) void (^webQR)(void);
- (void)receiveWebQR:(UIImage *)image error:(NSString *)error;
- (void)settings;
- (BOOL)suspendPhotoExport;
- (void)resumePhotoExportIfNeeded;
- (void)offerPictures:(NSArray<UIImage *> *)pictures texts:(NSArray<NSString *> *)texts;
- (void)display:(NSString *)text codes:(NSArray<NSString *> *)codes;
- (void)presentScan:(UIImage *)screen region:(CGRect)region text:(NSString *)text codes:(NSArray<NSString *> *)codes
              lines:(NSArray<SS17ScanLine *> *)lines pictures:(NSArray<UIImage *> *)pictures captions:(NSArray<NSString *> *)captions;
@end
