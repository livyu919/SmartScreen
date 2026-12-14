#import <UIKit/UIKit.h>
#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>
#import <math.h>
#import <Preferences/PSListController.h>
#if __has_include(<Preferences/PSSpecifier.h>)
#import <Preferences/PSSpecifier.h>
#endif
#import <notify.h>
#import "SSKeys.h"
#import "SSAppPicker.h"
#import "../Sources/SSBallStyle.h"
#import "../Sources/SSOnlineTranslation.h"
#import "SSOnlineReview.h"

static BOOL SSStoreSetting(NSString *key, id value) {
    CFStringRef domain = CFSTR(APELIN_PACKAGE_ID);
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, domain);
    if (!CFPreferencesAppSynchronize(domain)) return NO;
    notify_post(APELIN_PACKAGE_ID "/changed");
    return YES;
}

// Decode a bounded thumbnail from the picker file, never persist the original.
static NSData *SSBallThumbnail(NSURL *url) {
    if (!url.isFileURL) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
    if (!source) return nil;
    NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                              (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES,
                              (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@512};
    CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!thumb) return nil;
    UIImage *image = [UIImage imageWithCGImage:thumb];
    CGImageRelease(thumb);
    CGSize size = image.size;
    if (MIN(size.width,size.height) <= 0) return nil;
    CGFloat side = 138, zoom = side/MIN(size.width,size.height);
    CGRect target = CGRectMake((side-size.width*zoom)/2,(side-size.height*zoom)/2,size.width*zoom,size.height*zoom);
    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.defaultFormat;
    fmt.scale = 1; fmt.opaque = NO; fmt.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side,side) format:fmt];
    return [renderer PNGDataWithActions:^(__unused UIGraphicsImageRendererContext *context){
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0,0,side,side)] addClip];
        [image drawInRect:target];
    }];
}

@interface SS17BallStyleController : UITableViewController
@end

@implementation SS17BallStyleController {
    NSArray<NSString *> *_choices;
    NSDictionary<NSString *,NSString *> *_names;
    NSString *_choice;
    UIImage *_photo;
    UIButton *_sample;
    UISwitch *_half;
    UISlider *_edgeSlider;
    UILabel *_edgeValue;
    UIButton *_rightSample;
    NSLayoutConstraint *_sampleLeft, *_sampleRight;
}
- (void)updateSample {
    SSStyleBall(_sample,_choice,_photo,_half.on);
    SSStyleBall(_rightSample,_choice,_photo,_half.on);
    _sample.accessibilityValue = [NSString stringWithFormat:@"%@，%@",_names[_choice],_half.on ? @"半透明" : @"不透明"];
}
- (void)updateEdgePreview {
    NSInteger percent = SSEdgePercent(@(lroundf(_edgeSlider.value)));
    _edgeValue.text = [NSString stringWithFormat:@"%ld%%", (long)percent];
    _edgeSlider.accessibilityValue = _edgeValue.text;
    _sampleLeft.constant = SSEdgeInset(percent);
    _sampleRight.constant = -_sampleLeft.constant;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"悬浮球样式";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancelStyle)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(saveStyle)];
    CFStringRef domain = CFSTR(APELIN_PACKAGE_ID);
    CFPreferencesAppSynchronize(domain);
    _photo = SSBallPhoto(CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("ballImage"),domain)));
    _choice = SSBallChoice(CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("ballStyle"),domain)),_photo);
    NSMutableArray *choices = SSBallStyles().mutableCopy;
    if (!_photo) [choices removeObject:@"image"];
    _choices = choices.copy;
    _names = @{@"default":@"默认靛蓝",@"red":@"红色",@"yellow":@"黄色",@"black":@"黑色",
               @"green":@"绿色",@"blue":@"蓝色",@"brown":@"棕色",@"image":@"自定义图片"};
    _half = [UISwitch new];
    _half.on = CFPreferencesGetAppBooleanValue(CFSTR("ballTransparent"),domain,NULL);
    _half.accessibilityLabel = @"半透明，百分之五十";
    [_half addTarget:self action:@selector(updateSample) forControlEvents:UIControlEventValueChanged];
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,166)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIView *strip = [UIView new]; strip.clipsToBounds = YES;
    strip.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    strip.layer.cornerRadius = 8; strip.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:strip];
    _sample = [UIButton buttonWithType:UIButtonTypeCustom];
    _rightSample = [UIButton buttonWithType:UIButtonTypeCustom];
    for (UIButton *ball in @[_sample,_rightSample]) {
        ball.userInteractionEnabled = NO; ball.translatesAutoresizingMaskIntoConstraints = NO;
        [strip addSubview:ball];
        [NSLayoutConstraint activateConstraints:@[[ball.widthAnchor constraintEqualToConstant:46],
            [ball.heightAnchor constraintEqualToConstant:46],[ball.centerYAnchor constraintEqualToAnchor:strip.centerYAnchor]]];
    }
    _rightSample.isAccessibilityElement = NO;
    _sample.accessibilityLabel = @"悬浮球预览";
    _sample.accessibilityTraits = UIAccessibilityTraitImage;
    _sampleLeft = [_sample.centerXAnchor constraintEqualToAnchor:strip.leftAnchor];
    _sampleRight = [_rightSample.centerXAnchor constraintEqualToAnchor:strip.rightAnchor];
    UILabel *title = [UILabel new]; title.text = @"贴边隐藏比例";
    title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    _edgeValue = [UILabel new]; _edgeValue.textColor = UIColor.secondaryLabelColor;
    _edgeValue.font = [UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightRegular];
    _edgeSlider = [UISlider new]; _edgeSlider.minimumValue = 0; _edgeSlider.maximumValue = 50;
    _edgeSlider.value = SSEdgePercent(CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("ballEdgePercent"),domain)));
    _edgeSlider.accessibilityLabel = title.text;
    [_edgeSlider addTarget:self action:@selector(updateEdgePreview) forControlEvents:UIControlEventValueChanged];
    for (UIView *v in @[title,_edgeValue,_edgeSlider]) { v.translatesAutoresizingMaskIntoConstraints = NO; [header addSubview:v]; }
    [NSLayoutConstraint activateConstraints:@[_sampleLeft,_sampleRight,
        [strip.leftAnchor constraintEqualToAnchor:header.leftAnchor constant:20],
        [strip.rightAnchor constraintEqualToAnchor:header.rightAnchor constant:-20],
        [strip.topAnchor constraintEqualToAnchor:header.topAnchor constant:6],[strip.heightAnchor constraintEqualToConstant:66],
        [title.leadingAnchor constraintEqualToAnchor:strip.leadingAnchor],[title.topAnchor constraintEqualToAnchor:strip.bottomAnchor constant:14],
        [_edgeValue.trailingAnchor constraintEqualToAnchor:strip.trailingAnchor],[_edgeValue.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [_edgeSlider.leftAnchor constraintEqualToAnchor:strip.leftAnchor],[_edgeSlider.rightAnchor constraintEqualToAnchor:strip.rightAnchor],
        [_edgeSlider.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:2],[_edgeSlider.heightAnchor constraintEqualToConstant:44]]];
    [self updateEdgePreview];
    self.tableView.tableHeaderView = header;
    [self updateSample];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 1 : _choices.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UIListContentConfiguration *content = [UIListContentConfiguration cellConfiguration];
    if (path.section == 0) {
        content.text = @"半透明（50%）";
        cell.accessoryView = _half;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        NSString *style = _choices[path.row];
        content.text = _names[style];
        content.image = [style isEqualToString:@"image"] ? _photo : [UIImage systemImageNamed:@"circle.fill"];
        content.imageProperties.tintColor = SSBallFill(style);
        content.imageProperties.maximumSize = CGSizeMake(26,26);
        content.imageProperties.reservedLayoutSize = CGSizeMake(28,28);
        cell.accessoryType = [style isEqualToString:_choice] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    }
    cell.contentConfiguration = content;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:NO];
    if (!path.section) return;
    _choice = _choices[path.row];
    [self updateSample];
    [tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
}
- (void)cancelStyle { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)saveStyle {
    NSNumber *percent = @(SSEdgePercent(@(lroundf(_edgeSlider.value))));
    CFPreferencesSetAppValue(CFSTR("ballEdgePercent"),(__bridge CFNumberRef)percent,CFSTR(APELIN_PACKAGE_ID));
    CFPreferencesSetAppValue(CFSTR("ballStyle"),(__bridge CFStringRef)_choice,CFSTR(APELIN_PACKAGE_ID));
    if (SSStoreSetting(@"ballTransparent",@(_half.on))) { [self cancelStyle]; return; }
    UIAlertController *notice = [UIAlertController alertControllerWithTitle:@"样式未保存，请重试" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [notice addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:notice animated:YES completion:nil];
}
@end

@interface SS17RootController : PSListController <PHPickerViewControllerDelegate>
@property(nonatomic) NSUInteger ballRevision;
@end

@implementation SS17RootController
- (void)openOnlineReview:(__unused PSSpecifier *)row {
    if (self.presentedViewController || !SSOnlineWindow(self.viewIfLoaded.window)) return;
    if (!SSTranslationEnabled()) { [self apiNotice:@"请先启用在线翻译并选择引擎。"]; return; }
    SS17OnlineReviewController *review = [SS17OnlineReviewController new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:review];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)chooseBallStyle:(__unused PSSpecifier *)row {
    if (self.presentedViewController) return;
    self.ballRevision++;
    SS17BallStyleController *style = [[SS17BallStyleController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:style] animated:YES completion:nil];
}
- (void)storeBallImage:(NSData *)png {
    CFPreferencesSetAppValue(CFSTR("ballImage"), (__bridge CFDataRef)png, CFSTR(APELIN_PACKAGE_ID));
    if (!png) {
        CFPreferencesSetAppValue(CFSTR("ballTransparent"),kCFBooleanFalse,CFSTR(APELIN_PACKAGE_ID));
        CFPreferencesSetAppValue(CFSTR("ballEdgePercent"),NULL,CFSTR(APELIN_PACKAGE_ID));
    }
    BOOL ok = SSStoreSetting(@"ballStyle",png ? @"image" : @"default");
    [self reloadSpecifiers];
    if (self.viewIfLoaded.window && !self.presentedViewController) {
        [self apiNotice:ok ? (png ? @"已更换悬浮球图片" : @"已恢复默认悬浮球") : @"外观保存失败，请重试"];
    }
}
- (void)resetBallImage:(__unused PSSpecifier *)row {
    self.ballRevision++;
    [self storeBallImage:nil];
}
- (void)chooseBallImage:(__unused PSSpecifier *)row {
    if (self.presentedViewController) return;
    self.ballRevision++;
    PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
    config.filter = [PHPickerFilter imagesFilter];
    config.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    NSItemProvider *provider = results.firstObject.itemProvider;
    NSUInteger revision = self.ballRevision;
    __weak typeof(self) weak = self;
    [picker dismissViewControllerAnimated:YES completion:^{
        if (!provider || weak.ballRevision != revision) return;
        [provider loadFileRepresentationForTypeIdentifier:@"public.image" completionHandler:^(NSURL *url, NSError *error){
            // The picker only guarantees the file during this callback.
            NSData *png = error ? nil : SSBallThumbnail(url);
            dispatch_async(dispatch_get_main_queue(), ^{
                SS17RootController *owner = weak;
                if (!owner || owner.ballRevision != revision) return;
                if (!png.length || png.length > 131072) {
                    if (owner.viewIfLoaded.window && !owner.presentedViewController) [owner apiNotice:@"无法读取这张图片，已保留原设置"];
                    return;
                }
                [owner storeBallImage:png];
            });
        }];
    }];
}
- (id)readPreferenceValue:(PSSpecifier *)row {
    NSString *key = [row propertyForKey:@"key"];
    id fallback = [row propertyForKey:@"default"];
    if (!key.length) return fallback;
    if ([key isEqual:@"translationEngine"]) return @(SSConfiguredEngine());
    id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, CFSTR(APELIN_PACKAGE_ID)));
    if ([key isEqual:@"blocked"]) return [value isKindOfClass:NSString.class] ? value : fallback;
    if ([value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSString.class]) return @([value boolValue]);
    return fallback;
}
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)row {
    NSString *key = [row propertyForKey:@"key"];
    if ([key isEqual:@"translationEngine"]) {
        if (![@[@0,@1,@2,@3,@4] containsObject:value]) return;
    } else if ([key isEqual:@"blocked"]) {
        if (!value) value = @"";
        if (![value isKindOfClass:NSString.class]) return;
    } else {
        if (![@[@"enabled", @"floating", @"haptic", @"onlineTranslation", @"instantTranslation", @"translationButtons", @"dragHaptic", @"copyAfterDrag", @"autoSearch"] containsObject:key]) return;
        if (![value isKindOfClass:NSNumber.class] && ![value isKindOfClass:NSString.class]) return;
        value = @([value boolValue]);
    }
    if (!SSStoreSetting(key,value)) [self apiNotice:@"设置同步失败，请稍后重试"];
}
- (void)chooseBlockedApps:(__unused PSSpecifier *)row {
    [self.view endEditing:YES];
    CFStringRef domain = CFSTR(APELIN_PACKAGE_ID);
    CFPreferencesAppSynchronize(domain);
    id value = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("blocked"), domain));
    NSString *blocked = [value isKindOfClass:NSString.class] ? value : @"";
    __weak typeof(self) weak = self;
    SS17AppPicker *picker = [[SS17AppPicker alloc] initWithBlocked:blocked save:^BOOL(NSString *updated) {
        if (!SSStoreSetting(@"blocked",updated)) return NO;
        [weak reloadSpecifiers];
        return YES;
    }];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)apiNotice:(NSString *)message {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:message message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)editAPI:(NSInteger)p {
    NSString *name = SSEngineTitle((SSOnlineEngine)(p+1));
    BOOL saved = SSReadKeys(p) != nil;
    NSString *endpoint = @[@"fanyi-api.baidu.com/api/trans/vip/translate", @"openapi.youdao.com/api", @"api-free.deepl.com/v2/translate 或 api.deepl.com/v2/translate"][p];
    NSString *detail = [NSString stringWithFormat:@"%@\n%@",saved ? @"已保存，重新填写可替换。" : @"尚未配置",endpoint];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:name message:detail preferredStyle:UIAlertControllerStyleAlert];
    NSArray *labels = p == 2 ? @[@"API Key（Free / Pro）"] : @[p == 0 ? @"App ID" : @"应用 ID（App Key）", @"密钥"];
    for (NSString *label in labels) {
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
            f.placeholder = label;
            f.secureTextEntry = YES;
            f.keyboardType = UIKeyboardTypeASCIICapable;
            f.autocorrectionType = UITextAutocorrectionTypeNo;
            f.autocapitalizationType = UITextAutocapitalizationTypeNone;
        }];
    }
    NSArray<UITextField *> *fields = a.textFields;
    [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSString *app = p == 2 ? @"" : [fields.firstObject.text stringByTrimmingCharactersInSet:spaces];
        NSString *key = [fields.lastObject.text stringByTrimmingCharactersInSet:spaces];
        if (!key.length || (p != 2 && !app.length)) { [self apiNotice:@"请填写完整，未保存"]; return; }
        BOOL ok = SSWriteKeys(p, @{@"id":app, @"key":key});
        [self apiNotice:ok ? @"已保存" : @"无法写入钥匙串"];
    }]];
    if (saved) [a addAction:[UIAlertAction actionWithTitle:@"删除凭据" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        UIAlertController *confirm = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"删除%@凭据？",name] message:nil preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *sender) {
            [self apiNotice:SSWriteKeys(p,nil) ? @"已删除" : @"删除失败"];
        }]];
        [self presentViewController:confirm animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)editBaidu:(PSSpecifier *)row { [self editAPI:0]; }
- (void)editYoudao:(PSSpecifier *)row { [self editAPI:1]; }
- (void)editDeepL:(PSSpecifier *)row { [self editAPI:2]; }
- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
        for (PSSpecifier *row in _specifiers) {
            if (![row propertyForKey:@"key"]) continue;
            [row setProperty:@APELIN_PACKAGE_ID forKey:@"defaults"];
        }
    }
    return _specifiers;
}
@end
