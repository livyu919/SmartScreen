#import "Panel.h"
#import <Vision/Vision.h>
#import <Photos/Photos.h>
#import <dlfcn.h>

@protocol SS17OfflineRequest <NSObject>
- (instancetype)initWithSourceLocale:(NSLocale *)source targetLocale:(NSLocale *)target;
@property(nonatomic) BOOL forcedOfflineTranslation;
@property(nonatomic,copy) NSAttributedString *text;
- (void)setTextHandler:(void (^)(id))handler;
- (void)setTextTranslationHandler:(void (^)(id))handler;
- (void)setCompletionHandler:(void (^)(id,NSError *))handler;
- (void)setIsFinal:(BOOL)value;
@end
@protocol SS17OfflineEngine <NSObject>
- (void)translate:(id)request;

@end

// The authorization prompt or share sheet can outlive the panel. Track saves per scene.
static NSCountedSet *SSPhotoExports;
BOOL SSPhotoExportActive(UIWindowScene *scene) {
    return scene && [SSPhotoExports containsObject:scene];
}
static void (^SSBeginPhotoExport(UIWindowScene *scene))(void) {
    if (!SSPhotoExports) SSPhotoExports = [NSCountedSet new];
    [SSPhotoExports addObject:scene];
    __block BOOL finished = NO;
    return ^{
        if (finished) return;
        finished = YES;
        [SSPhotoExports removeObject:scene];
        [NSNotificationCenter.defaultCenter postNotificationName:@"SS17RefreshButton" object:nil];
    };
}

static NSString *SSReadFullImage(UIImage *photo, NSProgress *task) {
    CGSize size = photo.size;
    CGFloat scale = MIN(photo.scale, 2400.0 / MAX(1,size.width));
    CGFloat height = size.height * scale;
    if (height <= 0 || height > 64000 || size.width <= 0) return nil;
    NSUInteger count = ceil(height / 2200.0);
    NSMutableArray *lines = [NSMutableArray array];
    UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.defaultFormat;
    format.scale = scale;
    for (NSUInteger i=0; i<count; i++) { @autoreleasepool {
        if (task.cancelled) return nil;
        CGFloat start = floor(height*i/count), end = floor(height*(i+1)/count);
        CGFloat top = MAX(0,start-160), bottom = MIN(height,end+160);
        CGSize tileSize = CGSizeMake(size.width,(bottom-top)/scale);
        UIImage *tile = [[[UIGraphicsImageRenderer alloc] initWithSize:tileSize format:format] imageWithActions:^(__unused UIGraphicsImageRendererContext *context){
            [photo drawAtPoint:CGPointMake(0,-top/scale)];
        }];
        if (!tile.CGImage) return nil;
        VNRecognizeTextRequest *request = [VNRecognizeTextRequest new];
        request.recognitionLanguages = @[@"zh-Hans",@"en-US"];
        request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:tile.CGImage options:@{}];
        if (![handler performRequests:@[request] error:nil]) return nil;
        for (VNRecognizedTextObservation *item in request.results) {
            // Overlap lets Vision see whole lines; each strip owns only its center region.
            CGFloat y = top + (1-CGRectGetMidY(item.boundingBox))*(bottom-top);
            if (y < start || (i+1<count && y >= end)) continue;
            NSString *line = [item topCandidates:1].firstObject.string;
            if (line.length) [lines addObject:line];
        }
    }}
    return [lines componentsJoinedByString:@"\n"];
}

@interface SS17Panel () <UIGestureRecognizerDelegate>
- (void)requestText:(NSString *)text chinese:(BOOL)chinese reply:(void (^)(NSString *, NSString *))reply;
- (void)showText:(NSString *)text codes:(NSArray<NSString *> *)codes isCode:(BOOL)isCode;
- (void)showPageText;
- (void)updateCropControls;
- (void)recognizeCrop:(UIImage *)crop;
@end

@implementation SS17Panel {
    UIStackView *_stack;
    UITextView *_words;
    NSMutableArray<NSValue *> *_ranges;
    NSMutableIndexSet *_picked;
    UILabel *_preview;
    NSString *_source, *_originalSource;
    UIButton *_actions, *_split, *_deleteSelection, *_copySelection;
    NSArray<NSValue *> *_originalRanges;
    NSIndexSet *_originalPicked;
    CGPoint _originalOffset, _dragPosition;
    NSUInteger _dragAnchor;
    BOOL _dragging;
    NSIndexSet *_beforeDrag;
    NSUInteger _dragEnd;
    CADisplayLink *_dragScroll;
    NSArray<UIImage *> *_pictures;
    NSArray<NSString *> *_captions, *_pageCodes;
    NSString *_pageText;
    NSUInteger _pictureIndex;
    NSProgress *_fullTask, *_cropTask;
    __weak UIButton *_cropWords, *_cropTranslate;
    BOOL _cropFailed;
    BOOL _hasFullImage;
    CGPoint _cropStart;
    UIView *_cropBox;
    UIImage *_manualCrop;
    NSArray<UIButton *> *_translationButtons;
    NSArray *_translationJob;
    UIView *_sheetView;
}

static UILabel *Label(NSString *title) {
    UILabel *v = [UILabel new]; v.text = title;
    v.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    v.numberOfLines = 0;
    return v;
}
static UIButton *Button(NSString *s, void (^block)(void)) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:s forState:UIControlStateNormal];
    [b addAction:[UIAction actionWithHandler:^(__unused __kindof UIAction *a){ block(); }] forControlEvents:UIControlEventTouchUpInside];
    [b.heightAnchor constraintGreaterThanOrEqualToConstant:40].active = YES;
    return b;
}
static UIStackView *Row(NSArray *items) {
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:items];
    row.alignment = UIStackViewAlignmentCenter; row.spacing = 10;
    return row;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:.28];
        self.accessibilityViewIsModal = YES;
        UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
        glass.clipsToBounds = YES; glass.layer.cornerRadius = 22;
        glass.translatesAutoresizingMaskIntoConstraints = NO; [self addSubview:glass];
        _stack = [UIStackView new]; _stack.axis = UILayoutConstraintAxisVertical; _stack.spacing = 10;
        _stack.translatesAutoresizingMaskIntoConstraints = NO; [glass.contentView addSubview:_stack];
        UILayoutGuide *g = self.safeAreaLayoutGuide;
        [NSLayoutConstraint activateConstraints:@[
            [glass.leftAnchor constraintEqualToAnchor:g.leftAnchor constant:14], [glass.rightAnchor constraintEqualToAnchor:g.rightAnchor constant:-14],
            [glass.topAnchor constraintEqualToAnchor:g.topAnchor constant:12], [glass.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-12],
            [_stack.topAnchor constraintEqualToAnchor:glass.contentView.topAnchor constant:12], [_stack.bottomAnchor constraintEqualToAnchor:glass.contentView.bottomAnchor constant:-14],
            [_stack.leftAnchor constraintEqualToAnchor:glass.contentView.leftAnchor constant:16], [_stack.rightAnchor constraintEqualToAnchor:glass.contentView.rightAnchor constant:-16]]];
    }
    return self;
}
- (void)header:(NSString *)title {
    [self stopTranslation];
    _beforeDrag = nil;
    _cropWords = nil; _cropTranslate = nil;
    [_dragScroll invalidate]; _dragScroll = nil; _dragging = NO;
    _originalSource = nil; _originalRanges = nil; _originalPicked = nil;
    for (UIView *v in _stack.arrangedSubviews) [v removeFromSuperview];
    UILabel *label = Label(title); label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    __weak typeof(self) weak = self;
    NSMutableArray *items = [NSMutableArray arrayWithObject:label];
    [_fullTask cancel]; _fullTask = nil;
    if (_source && _visiblePage) {
        self.pasteConfiguration = [[UIPasteConfiguration alloc] initWithTypeIdentifiersForAcceptingClass:UIImage.class];
        UIPasteControlConfiguration *config = [UIPasteControlConfiguration new];
        config.displayMode = UIPasteControlDisplayModeIconOnly;
        UIPasteControl *paste = [[UIPasteControl alloc] initWithConfiguration:config];
        paste.target = self; paste.accessibilityLabel = @"粘贴整图识别";
        UIStackView *group = Row(@[Label(@"整图"),paste]); group.spacing = 2;
        [items addObject:group];
    } else self.pasteConfiguration = nil;
    if (_source) [items addObject:Button(@"设置", ^{ [weak settings]; })];
    [items addObject:Button(@"关闭", ^{ [weak removeFromSuperview]; })];
    [_stack addArrangedSubview:Row(items)];
}
- (void)settings {
    _words = nil; _ranges = nil; _picked = nil; _source = nil; _preview = nil; _actions = nil;
    [self header:@"当前应用设置"];
    UIScrollView *scroll = [UIScrollView new]; [_stack addArrangedSubview:scroll];
    UIStackView *list = [UIStackView new]; list.axis = UILayoutConstraintAxisVertical; list.spacing = 20;
    list.translatesAutoresizingMaskIntoConstraints = NO; [scroll addSubview:list];
    UILayoutGuide *g = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[[list.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [list.topAnchor constraintEqualToAnchor:g.topAnchor], [list.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
        [list.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [list.trailingAnchor constraintEqualToAnchor:g.trailingAnchor]]];
    [list addArrangedSubview:Label(NSBundle.mainBundle.bundleIdentifier)];
    NSDictionary *prefs = SSOptions();
    for (NSString *key in @[@"translationButtons",@"silent",@"excluded"]) {
        NSString *title = @{@"translationButtons":@"显示翻译按钮",@"silent":@"触感反馈",@"excluded":@"排除此应用"}[key];
        BOOL silent = [key isEqual:@"silent"];
        UILabel *label = Label(title);
        UISwitch *control = [UISwitch new];
        control.on = silent != [prefs[key] boolValue];
        [control addAction:[UIAction actionWithHandler:^(UIAction *a){
            NSMutableDictionary *local = SSLocal().mutableCopy;
            local[key] = @(silent != [(UISwitch *)a.sender isOn]);
            [NSUserDefaults.standardUserDefaults setObject:local forKey:SSPrefKey];
        }] forControlEvents:UIControlEventValueChanged];
        [list addArrangedSubview:Row(@[label,control])];
    }
    __weak typeof(self) weak = self;
    [list addArrangedSubview:Button(@"恢复跟随全局参数", ^{
        NSMutableDictionary *local = SSLocal().mutableCopy;
        [local removeObjectsForKeys:@[@"silent",@"translationButtons"]];
        [NSUserDefaults.standardUserDefaults setObject:local forKey:SSPrefKey];
        [weak settings];
    })];
}
- (NSString *)selection {
    if (!_picked.count) return @"";
    if (_picked.count == _ranges.count && !_originalRanges) return _source.copy;
    NSMutableString *s = [NSMutableString string];
    NSUInteger previous = NSNotFound;
    for (NSUInteger i = _picked.firstIndex; i != NSNotFound; i = [_picked indexGreaterThanIndex:i]) {
        NSRange r = _ranges[i].rangeValue;
        if (_originalRanges && previous != NSNotFound && previous+1 < i) {
            NSUInteger start = NSMaxRange(_ranges[previous].rangeValue);
            NSRange gap = NSMakeRange(start, r.location-start);
            if ([_source rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet options:0 range:gap].location != NSNotFound) [s appendString:@"\n"];
            else if ([_source rangeOfCharacterFromSet:NSCharacterSet.whitespaceCharacterSet options:0 range:gap].location != NSNotFound) [s appendString:@" "];
        }
        if (previous != NSNotFound && previous+1 == i) {
            NSUInteger start = NSMaxRange(_ranges[previous].rangeValue);
            [s appendString:[_source substringWithRange:NSMakeRange(start,r.location-start)]];
        }
        [s appendString:[_source substringWithRange:r]]; previous = i;
    }
    return s;
}
- (UIAction *)external:(NSString *)title url:(NSURL *)url detail:(NSString *)detail {
    __weak typeof(self) weak = self;
    return [UIAction actionWithTitle:title image:nil identifier:nil handler:^(__unused UIAction *a){
        SS17Panel *panel = weak;
        UIViewController *vc = panel.window.rootViewController;
        while (vc.presentedViewController) vc = vc.presentedViewController;
        if (!vc || !url) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:detail preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"继续" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){
            if (!weak.window.isKeyWindow) return;
            [weak removeFromSuperview];
            [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
        }]];
        [vc presentViewController:alert animated:YES completion:nil];
    }];
}
static NSString *SSOfflineString(id value, unsigned depth) {
    if (!value || depth > 4) return nil;
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSAttributedString.class]) return [value string];
    if ([value isKindOfClass:NSArray.class]) return SSOfflineString([value firstObject],depth+1);
    for (NSString *key in @[@"translations",@"translatedText",@"translatedString",@"translation",@"attributedText",@"text"]) {
        if (![value respondsToSelector:NSSelectorFromString(key)]) continue;
        NSString *s=SSOfflineString([value valueForKey:key],depth+1);
        if (s.length) return s;
    }
    return nil;
}
#include "SSPanelTranslation.inc"
- (void)translateToChinese:(BOOL)chinese {
    [self translateOCR:[self ocrInput] chinese:chinese];
}
- (void)requestText:(NSString *)text chinese:(BOOL)chinese reply:(void (^)(NSString *, NSString *))reply {
    if (![self canUseOCR] || !text.length) return;
    NSString *unavailable = @"本机翻译不可用。请检查系统翻译服务和中英文离线语言包。";
    @try {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dlopen("/System/Library/PrivateFrameworks/Translation.framework/Translation", RTLD_LAZY | RTLD_LOCAL); });
    Class type = NSClassFromString(@"_LTTextTranslationRequest");
    id<SS17OfflineEngine> engine = [NSClassFromString(@"_LTTranslator") new];
    _translationJob = nil;
    if (![engine respondsToSelector:@selector(translate:)] || ![type instancesRespondToSelector:@selector(initWithSourceLocale:targetLocale:)]) { reply(nil,unavailable); return; }
    NSLocale *en = [NSLocale localeWithLocaleIdentifier:@"en_US"], *zh = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    id<SS17OfflineRequest> request = [(id<SS17OfflineRequest>)[type alloc] initWithSourceLocale:chinese ? en : zh targetLocale:chinese ? zh : en];
    if (![request respondsToSelector:@selector(setForcedOfflineTranslation:)] || ![request respondsToSelector:@selector(forcedOfflineTranslation)] || ![request respondsToSelector:@selector(setText:)]) { reply(nil,unavailable); return; }
    BOOL plain=[request respondsToSelector:@selector(setTextHandler:)];
    BOOL rich=[request respondsToSelector:@selector(setTextTranslationHandler:)];
    BOOL completion=[request respondsToSelector:@selector(setCompletionHandler:)];
    if (!plain && !rich && !completion) { reply(nil,unavailable); return; }
    request.forcedOfflineTranslation = YES;
    if (!request.forcedOfflineTranslation) { reply(nil,unavailable); return; }
    request.text = [[NSAttributedString alloc] initWithString:text];
    _translationJob = @[engine, request];
    __weak NSArray *job = _translationJob;
    __weak SS17Panel *weak = self;
    void (^finish)(NSString *) = ^(NSString *translated) {
        SS17Panel *panel = weak;
        if (!panel || !job || panel->_translationJob != job) return;
        panel->_translationJob = nil;
        if (![panel canUseOCR]) { [panel stopTranslation]; return; }
        if (translated.length) reply(translated,nil);
        else reply(nil,translated ? unavailable : @"本机翻译超时，请重试。");
    };
    void (^receive)(id,NSError *) = ^(id result,NSError *error) {
        NSString *value = nil;
        @try { value = SSOfflineString(result,0).copy; }
        @catch (__unused NSException *e) { value = @""; }
        dispatch_async(dispatch_get_main_queue(), ^{
            SS17Panel *panel=weak;
            if (!panel || !job || panel->_translationJob!=job) return;
            if (!value.length && !error) return;
            finish(value ?: @"");
        });
    };
    if ([request respondsToSelector:@selector(setIsFinal:)]) [request setIsFinal:YES];
    if (completion) [request setCompletionHandler:receive];
    void (^onText)(id)=^(id result){ if (result) receive(result,nil); };
    if (plain) [request setTextHandler:onText];
    if (rich) [request setTextTranslationHandler:onText];
    [engine translate:request];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20*NSEC_PER_SEC), dispatch_get_main_queue(), ^{ finish(nil); });
    } @catch (__unused NSException *e) {
        _translationJob = nil;
        reply(nil,unavailable);
    }
}
- (void)refresh {
    _translationJob = nil;
    NSMutableAttributedString *str = _words.attributedText.mutableCopy;
    [str removeAttribute:NSBackgroundColorAttributeName range:NSMakeRange(0,str.length)];
    [_picked enumerateIndexesUsingBlock:^(NSUInteger i, __unused BOOL *stop){
        [str addAttribute:NSBackgroundColorAttributeName value:[UIColor.systemTealColor colorWithAlphaComponent:.35] range:self->_ranges[i].rangeValue];
    }];
    CGPoint offset = _words.contentOffset; _words.attributedText = str; _words.contentOffset = offset;
    NSString *s = self.selection;
    _preview.text = s.length ? s : (_originalRanges ? @"未选择词语" : @"未选择文字");
    _split.enabled = _originalRanges != nil || [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
    BOOL canTranslate = [(s.length ? s : _source) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
    for (UIButton *button in _translationButtons) button.enabled = canTranslate;
    if (_translationButtons.count == 2) {
        [_translationButtons[0] setTitle:s.length ? @"选文译中" : @"全文译中" forState:UIControlStateNormal];
        [_translationButtons[1] setTitle:s.length ? @"选文译英" : @"全文译英" forState:UIControlStateNormal];
    }
    _copySelection.enabled = _deleteSelection.enabled = _picked.count > 0;
    __weak SS17Panel *targetPanel = self;
    UIAction *zh = [UIAction actionWithTitle:@"本机翻译 · 英译中" image:nil identifier:nil handler:^(__unused UIAction *action){ [targetPanel translateToChinese:YES]; }];
    UIAction *en = [UIAction actionWithTitle:@"本机翻译 · 中译英" image:nil identifier:nil handler:^(__unused UIAction *action){ [targetPanel translateToChinese:NO]; }];
    if (!canTranslate) zh.attributes = en.attributes = UIMenuElementAttributesDisabled;
    NSMutableArray *items = [@[zh, en] mutableCopy];
    [_actions removeActionForIdentifier:@"SS17ShareURL" forControlEvents:UIControlEventTouchUpInside];
    _actions.showsMenuAsPrimaryAction = YES;
    _actions.accessibilityHint = nil;
    if (s.length && s.length <= 1500) {
        NSString *query = [s stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
        [items addObject:[self external:@"百度搜索" url:[NSURL URLWithString:[@"https://www.baidu.com/s?wd=" stringByAppendingString:query]] detail:@"将所选文字发送至百度搜索？"]];
    }
    [_actions setTitle:@"更多" forState:UIControlStateNormal];
    _actions.menu = [UIMenu menuWithChildren:items];
    _actions.enabled = items.count > 0;
    if (!s.length) return;
    // Coalesce drag updates; never attach results from an older selection.
    UIMenu *initial = _actions.menu;
    __weak typeof(self) weak = self;
    NSString *text = s.copy;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        SS17Panel *owner = weak;
        if (!owner || owner->_actions.menu != initial || !owner->_words.superview) return;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
            NSMutableString *candidate = text.mutableCopy;
            // Repair OCR separators only in the detection copy.
            NSDictionary *repairs = @{@"：":@":", @"／":@"/", @"．":@".", @"\u200B":@"", @"\u00AD":@""};
            for (NSString *key in repairs) [candidate replaceOccurrencesOfString:key withString:repairs[key] options:0 range:NSMakeRange(0,candidate.length)];
            NSArray *rules = @[@[@"(?i)(https?)\\s{0,3}:\\s{0,3}/\\s{0,3}/\\s{0,3}(?=[a-z0-9])",@"$1://"], @[@"(?i)(?<=[a-z0-9])\\s{0,3}[.。]\\s{0,3}(?=[a-z0-9-]{1,63}\\.|(?:com|net|org|cn|io|dev|app|xyz|top|co|me|cc|info|shop|site)(?![a-z0-9]))",@"."], @[@"(?i)([a-z0-9]\\.[a-z]{2,20})[ \\t]*\\n?[ \\t]*(?=/[a-z0-9])",@"$1"], @[@"(?i)([/=?&])\\h*\\r?\\n\\h*(?!https?://)(?=[a-z0-9_%])",@"$1"]];
            for (NSArray *rule in rules) [candidate replaceOccurrencesOfString:rule[0] withString:rule[1] options:NSRegularExpressionSearch range:NSMakeRange(0,candidate.length)];
            NSString *text = candidate.copy;
            static NSDataDetector *detector;
            static dispatch_once_t once;
            dispatch_once(&once, ^{ detector = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink | NSTextCheckingTypePhoneNumber error:nil]; });
            NSMutableOrderedSet<NSURL *> *links = [NSMutableOrderedSet orderedSet];
            NSMutableOrderedSet<NSString *> *phones = [NSMutableOrderedSet orderedSet];
            // Detect domains without depending on the OS list of known suffixes.
            static NSRegularExpression *web;
            static dispatch_once_t webOnce;
            dispatch_once(&webOnce, ^{
                NSString *pattern = @"(?i)(?<![a-z0-9_@./-])(?:https?://)?(?:[a-z0-9\\p{Han}](?:[a-z0-9\\p{Han}-]{0,61}[a-z0-9\\p{Han}])?[.．])+(?:xn--[a-z0-9-]{2,59}|[a-z]{2,63}|[\\p{Han}]{2,12})(?![a-z0-9_-])(?::[0-9]{1,5})?(?:[/?#][^\\s<>。，“”！？；、（）【】]*)?";
                web = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
            });
            NSMutableIndexSet *covered = [NSMutableIndexSet indexSet];
            [web enumerateMatchesInString:text options:0 range:NSMakeRange(0,text.length) usingBlock:^(NSTextCheckingResult *match, __unused NSMatchingFlags flags, BOOL *stop){
                NSString *raw = [text substringWithRange:match.range];
                NSCharacterSet *tail = [NSCharacterSet characterSetWithCharactersInString:@".,;!\"'"];
                while (raw.length && [tail characterIsMember:[raw characterAtIndex:raw.length-1]]) raw = [raw substringToIndex:raw.length-1];
                if (![raw.lowercaseString hasPrefix:@"http://"] && ![raw.lowercaseString hasPrefix:@"https://"]) raw = [@"https://" stringByAppendingString:raw];
                NSURL *url = [NSURL URLWithString:raw encodingInvalidCharacters:YES];
                if (!url.host.length || url.user || url.password || url.port.integerValue > 65535) return;
                [covered addIndexesInRange:match.range];
                [links addObject:url];
                if (links.count >= 30) *stop = YES;
            }];
            [detector enumerateMatchesInString:text options:0 range:NSMakeRange(0,text.length) usingBlock:^(NSTextCheckingResult *m, __unused NSMatchingFlags flags, BOOL *stop){
                if (!m || [covered intersectsIndexesInRange:m.range]) return;
                if (m.resultType == NSTextCheckingTypeLink) {
                    NSURL *url = m.URL;
                    if (links.count < 30 && url.host.length && !url.user && !url.password && [@[@"http",@"https"] containsObject:url.scheme.lowercaseString]) [links addObject:url];
                } else if (m.resultType == NSTextCheckingTypePhoneNumber && text.length <= 1500 && phones.count < 8) {
                    NSString *number = [[m.phoneNumber componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
                    if (number.length >= 3 && number.length <= 15) [phones addObject:[m.phoneNumber hasPrefix:@"+"] ? [@"+" stringByAppendingString:number] : number];
                }
                if (links.count >= 30) *stop = YES;
            }];
            dispatch_async(dispatch_get_main_queue(), ^{
                SS17Panel *panel = weak;
                if (!panel || panel->_actions.menu != initial || !panel->_words.superview) return;
                NSMutableArray *menu = [NSMutableArray array];
                NSDictionary *drives = @{@"pan.baidu.com":@"百度网盘", @"yun.baidu.com":@"百度网盘", @"pan.quark.cn":@"夸克网盘", @"www.alipan.com":@"阿里云盘", @"alipan.com":@"阿里云盘", @"www.aliyundrive.com":@"阿里云盘", @"aliyundrive.com":@"阿里云盘", @"pan.xunlei.com":@"迅雷网盘", @"drive.uc.cn":@"UC 网盘", @"123pan.com":@"123 云盘", @"www.123pan.com":@"123 云盘", @"www.123684.com":@"123 云盘", @"www.123865.com":@"123 云盘"};
                for (NSURL *url in links) {
                    NSString *drive = drives[url.host.lowercaseString];
                    NSString *title = drive ? [@"打开" stringByAppendingString:drive] : @"在浏览器打开";
                    UIAction *open = [panel external:title url:url detail:url.absoluteString];
                    open.image = [UIImage systemImageNamed:drive ? @"cloud" : @"safari"];
                    UIAction *share = [UIAction actionWithTitle:@"分享网址到网盘或其他应用" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(__unused UIAction *action){
                        [weak shareLink:url];
                    }];
                    NSString *label = drive ? [NSString stringWithFormat:@"%@ · %@",drive,url.absoluteString] : url.absoluteString;
                    UIMenuOptions options = links.count == 1 ? UIMenuOptionsDisplayInline : 0;
                    [menu addObject:[UIMenu menuWithTitle:label image:nil identifier:nil options:options children:@[open,share]]];
                }
                [menu addObjectsFromArray:items];
                for (NSString *number in phones) {
                    [menu addObject:[panel external:[@"拨号 " stringByAppendingString:number] url:[NSURL URLWithString:[@"tel:" stringByAppendingString:number]] detail:@"继续将打开电话拨号。"]];
                }
                panel->_actions.menu = [UIMenu menuWithChildren:menu];
                panel->_actions.enabled = menu.count > 0;
                panel->_actions.showsMenuAsPrimaryAction = !links.count;
                if (links.count) {
                    [panel->_actions setTitle:@"网址" forState:UIControlStateNormal];
                    panel->_actions.accessibilityHint = @"轻点分享，长按查看更多操作";
                    panel->_actions.accessibilityValue = nil;
                    [panel->_actions removeActionForIdentifier:@"SS17ShareURL" forControlEvents:UIControlEventTouchUpInside];
                    NSArray<NSURL *> *urls = links.array;
                    UIMenu *current = panel->_actions.menu;
                    [panel->_actions addAction:[UIAction actionWithTitle:@"" image:nil identifier:@"SS17ShareURL" handler:^(__unused UIAction *a) {
                        SS17Panel *p = weak;
                        if (p && p->_actions.menu == current) [p shareSelectedLinks:urls];
                    }] forControlEvents:UIControlEventTouchUpInside];
                }
            });
        });
    });
}
- (void)shareSelectedLinks:(NSArray<NSURL *> *)urls {
    if (urls.count == 1) { [self shareLink:urls.firstObject]; return; }
    UIViewController *vc = self.window.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if (!vc.view.window || vc.isBeingDismissed || [vc isKindOfClass:UIAlertController.class]) return;
    UIAlertController *picker = [UIAlertController alertControllerWithTitle:@"选择要分享的网址" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak SS17Panel *weak = self;
    UIMenu *current = _actions.menu;
    for (NSURL *url in urls) {
        [picker addAction:[UIAlertAction actionWithTitle:url.absoluteString style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            void (^send)(void) = ^{
                SS17Panel *p = weak;
                if (p.window && p->_actions.menu == current) [p shareLink:url];
            };
            id<UIViewControllerTransitionCoordinator> transition = vc.transitionCoordinator;
            if (![transition animateAlongsideTransition:nil completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> ctx){ send(); }]) dispatch_async(dispatch_get_main_queue(),send);
        }]];
    }
    [picker addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    picker.popoverPresentationController.sourceView = _actions;
    picker.popoverPresentationController.sourceRect = _actions.bounds;
    [vc presentViewController:picker animated:YES completion:nil];
}
- (void)shareLink:(NSURL *)url {
    UIWindow *window = self.window;
    if (!window.isKeyWindow || window.windowScene.screen.isCaptured) return;
    UIViewController *vc = window.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if (vc.viewIfLoaded.window != window || vc.isBeingDismissed || vc.isBeingPresented) return;
    UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    sheet.popoverPresentationController.sourceView = vc.view;
    sheet.popoverPresentationController.sourceRect = [_actions convertRect:_actions.bounds toView:vc.view];
    [self removeFromSuperview];
    [vc presentViewController:sheet animated:YES completion:nil];
}
- (NSUInteger)wordAtPoint:(CGPoint)point {
    point.x -= _words.textContainerInset.left;
    point.y -= _words.textContainerInset.top;
    NSLayoutManager *lm = _words.layoutManager;
    if (!lm.numberOfGlyphs) return NSNotFound;
    CGRect used = [lm usedRectForTextContainer:_words.textContainer];
    point.x = MAX(CGRectGetMinX(used), MIN(point.x, CGRectGetMaxX(used)));
    point.y = MAX(CGRectGetMinY(used), MIN(point.y, CGRectGetMaxY(used)));
    NSUInteger glyph = [lm glyphIndexForPoint:point inTextContainer:_words.textContainer fractionOfDistanceThroughGlyph:NULL];
    if (glyph >= lm.numberOfGlyphs) glyph = lm.numberOfGlyphs - 1;
    NSUInteger index = [lm characterIndexForGlyphAtIndex:glyph];
    for (NSUInteger i = 0; i < _ranges.count; i++) if (NSLocationInRange(index, _ranges[i].rangeValue)) return i;
    NSUInteger nearest = NSNotFound;
    CGFloat distance = CGFLOAT_MAX;
    for (NSUInteger i = 0; i < _ranges.count; i++) {
        NSRange range = _ranges[i].rangeValue;
        NSRange glyphRange = [lm glyphRangeForCharacterRange:range actualCharacterRange:NULL];
        CGRect box = [lm boundingRectForGlyphRange:glyphRange inTextContainer:_words.textContainer];
        CGFloat dx = MAX(0, MAX(CGRectGetMinX(box) - point.x, point.x - CGRectGetMaxX(box)));
        CGFloat dy = MAX(0, MAX(CGRectGetMinY(box) - point.y, point.y - CGRectGetMaxY(box)));
        CGFloat value = dx * dx + dy * dy;
        if (value < distance) { distance = value; nearest = i; }
    }
    return nearest;
}
- (void)tapWord:(UITapGestureRecognizer *)tap {
    NSUInteger index = [self wordAtPoint:[tap locationInView:_words]];
    if (index == NSNotFound) return;
    if ([_picked containsIndex:index]) [_picked removeIndex:index]; else [_picked addIndex:index];
    [self refresh];
}
- (void)extendDragTo:(NSUInteger)index {
    if (!_dragging || index >= _ranges.count || index == _dragEnd) return;
    _dragEnd = index;
    NSUInteger first = MIN(_dragAnchor,index);
    _picked = _beforeDrag.mutableCopy;
    [_picked addIndexesInRange:NSMakeRange(first, MAX(_dragAnchor,index) - first + 1)];
    [self refresh];
}
- (void)dragScrollTick:(CADisplayLink *)link {
    if (!_dragging) { [link invalidate]; _dragScroll = nil; return; }
    CGPoint point = _dragPosition;
    CGFloat edge = 44, height = _words.bounds.size.height;
    CGFloat velocity = point.y < edge ? -8 : (point.y > height - edge ? 8 : 0);
    if (!velocity) return;
    CGPoint offset = _words.contentOffset;
    offset.y = MAX(0, MIN(MAX(0, _words.contentSize.height - _words.bounds.size.height), offset.y + velocity));
    if (CGPointEqualToPoint(offset,_words.contentOffset)) return;
    [_words setContentOffset:offset animated:NO];
    NSUInteger index = [self wordAtPoint:CGPointMake(point.x + offset.x,point.y + offset.y)];
    [self extendDragTo:index];
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (gesture.view == _words && [gesture isKindOfClass:UIPanGestureRecognizer.class] && gesture != _words.panGestureRecognizer) {
        CGPoint d = [(UIPanGestureRecognizer *)gesture translationInView:_words];
        return fabs(d.x) > fabs(d.y);
    }
    return [super gestureRecognizerShouldBegin:gesture];
}
- (void)dragWords:(UIPanGestureRecognizer *)pan {
    CGPoint point = [pan locationInView:_words];
    NSUInteger index = [self wordAtPoint:point];
    _dragPosition = CGPointMake(point.x - _words.bounds.origin.x, point.y - _words.bounds.origin.y);
    if (pan.state == UIGestureRecognizerStateBegan) {
        CGPoint delta = [pan translationInView:_words];
        _dragAnchor = [self wordAtPoint:CGPointMake(point.x-delta.x,point.y-delta.y)];
        if (_dragAnchor == NSNotFound) return;
        _beforeDrag = _picked.copy; _dragEnd = NSNotFound;
        _dragging = YES;
    }
    if (_dragging && index != NSNotFound && (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged)) {
        [self extendDragTo:index];
        CGFloat edge = 44;
        if ((_dragPosition.y < edge || _dragPosition.y > _words.bounds.size.height - edge) && !_dragScroll) {
            _dragScroll = [CADisplayLink displayLinkWithTarget:self selector:@selector(dragScrollTick:)];
            [_dragScroll addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        }
    }
    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed) {
        if (pan.state == UIGestureRecognizerStateEnded) [self extendDragTo:index];
        else if (_beforeDrag) { _picked = _beforeDrag.mutableCopy; [self refresh]; }
        _beforeDrag = nil;
        _dragging = NO;
        [_dragScroll invalidate]; _dragScroll = nil;
        _dragAnchor = NSNotFound;
    }
}
- (void)toggleAll {
    [_picked addIndexesInRange:NSMakeRange(0,_ranges.count)];
    [self refresh];
}
- (void)clearSelection {
    [_picked removeAllIndexes];
    [self refresh];
}
- (void)splitSelection {
    if (_dragging) return;
    CGPoint offset = CGPointZero;
    if (_originalRanges) {
        _source = _originalSource;
        _ranges = _originalRanges.mutableCopy;
        _picked = _originalPicked.mutableCopy;
        offset = _originalOffset;
        _originalRanges = nil; _originalPicked = nil; _originalSource = nil;
    } else {
        if (!_picked.count) return;
        NSString *selected = self.selection;
        _originalSource = _source; _originalRanges = _ranges; _originalPicked = _picked;
        _originalOffset = _words.contentOffset;
        _source = selected;
        _ranges = [NSMutableArray array];
        __block NSUInteger cursor = 0;
        void (^gap)(NSUInteger) = ^(NSUInteger end) {
            [self->_source enumerateSubstringsInRange:NSMakeRange(cursor,end-cursor) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *s, NSRange r, __unused NSRange outer, __unused BOOL *stop){
                if ([s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length)
                    [self->_ranges addObject:[NSValue valueWithRange:r]];
            }];
        };
        [_source enumerateSubstringsInRange:NSMakeRange(0,_source.length) options:NSStringEnumerationByWords|NSStringEnumerationLocalized usingBlock:^(__unused NSString *word, NSRange r, __unused NSRange outer, __unused BOOL *stop){
            gap(r.location); [self->_ranges addObject:[NSValue valueWithRange:r]]; cursor = NSMaxRange(r);
        }];
        gap(_source.length);
        _picked = [[NSMutableIndexSet alloc] initWithIndexesInRange:NSMakeRange(0,_ranges.count)];
    }
    [_split setTitle:_originalRanges ? @"返回" : @"分词" forState:UIControlStateNormal];
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new]; style.lineSpacing = 10;
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:_source attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:20], NSForegroundColorAttributeName:UIColor.labelColor, NSParagraphStyleAttributeName:style}];
    if (_originalRanges) for (NSValue *value in _ranges) {
        NSRange r = value.rangeValue;
        [text addAttribute:NSKernAttributeName value:@8 range:[_source rangeOfComposedCharacterSequenceAtIndex:NSMaxRange(r)-1]];
    }
    _words.attributedText = text;
    [_words layoutIfNeeded]; _words.contentOffset = offset;
    [self refresh];
}
- (void)offerPictures:(NSArray<UIImage *> *)pictures texts:(NSArray<NSString *> *)texts {
    if (!pictures.count || pictures.count != texts.count) return;
    _pictures = pictures.copy; _captions = texts.copy; _pictureIndex = 0;
    [self showPicture:0];
}
- (void)pasteItemProviders:(NSArray<NSItemProvider *> *)providers {
    NSItemProvider *provider = providers.firstObject;
    if (!_source || _sheetView || ![self canUseOCR] || ![provider canLoadObjectOfClass:UIImage.class]) return;
    [_fullTask cancel];
    NSProgress *task = [NSProgress progressWithTotalUnitCount:1]; _fullTask = task;
    UILabel *title = (UILabel *)[(UIStackView *)_stack.arrangedSubviews.firstObject arrangedSubviews].firstObject;
    title.text = @"识别中…";
    __weak typeof(self) weak = self;
    [provider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, __unused NSError *error){
        UIImage *photo = [(id)object isKindOfClass:UIImage.class] ? (UIImage *)object : nil;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
            NSString *text = photo && !photo.images.count ? SSReadFullImage(photo,task) : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                SS17Panel *panel = weak;
                if (!panel || panel->_fullTask != task || task.cancelled) return;
                panel->_fullTask = nil;
                if (![panel canUseOCR] || panel->_sheetView) { title.text = @"已取消识别"; return; }
                if (!text) { title.text = @"整图识别失败"; return; }
                NSMutableArray *images = panel->_pictures.mutableCopy ?: [NSMutableArray array];
                NSMutableArray *texts = panel->_captions.mutableCopy ?: [NSMutableArray array];
                if (panel->_hasFullImage) { [images removeObjectAtIndex:0]; [texts removeObjectAtIndex:0]; }
                [images insertObject:photo atIndex:0]; [texts insertObject:text atIndex:0];
                panel->_hasFullImage = YES;
                [panel offerPictures:images texts:texts];
            });
        });
    }];
}
- (void)sharePhoto:(UIImage *)photo {
    UIWindow *window = self.window;
    if (!window.isKeyWindow || !window.windowScene || window.windowScene.screen.isCaptured) return;
    UIViewController *vc = window.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if (vc.viewIfLoaded.window != window || vc.isBeingDismissed || vc.isBeingPresented) return;
    UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[photo] applicationActivities:nil];
    sheet.popoverPresentationController.sourceView = vc.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(vc.view.bounds),CGRectGetMidY(vc.view.bounds),1,1);
    void (^finishExport)(void) = SSBeginPhotoExport(window.windowScene);
    sheet.completionWithItemsHandler = ^(__unused UIActivityType type, __unused BOOL completed, __unused NSArray *items, __unused NSError *error) {
        dispatch_async(dispatch_get_main_queue(), finishExport);
    };
    [self removeFromSuperview];
    [vc presentViewController:sheet animated:YES completion:nil];
    // A refused presentation does not invoke the activity completion handler.
    dispatch_async(dispatch_get_main_queue(), ^{ if (!sheet.presentingViewController) finishExport(); });
}
- (void)savePhoto:(UIImage *)photo button:(UIButton *)button {
    if (!self.window.isKeyWindow || !self.window.windowScene || self.window.windowScene.screen.isCaptured || !button.enabled) return;
    NSString *purpose = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSPhotoLibraryAddUsageDescription"];
    if (![purpose isKindOfClass:NSString.class] || !purpose.length) { [self sharePhoto:photo]; return; }
    PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly];
    if (status == PHAuthorizationStatusDenied || status == PHAuthorizationStatusRestricted) { [self sharePhoto:photo]; return; }
    button.enabled = NO;
    [button setTitle:@"保存中" forState:UIControlStateNormal];
    void (^finishExport)(void) = SSBeginPhotoExport(self.window.windowScene);
    void (^write)(PHAuthorizationStatus) = ^(PHAuthorizationStatus permission) {
        if (permission != PHAuthorizationStatusAuthorized && permission != PHAuthorizationStatusLimited) {
            [button setTitle:@"未授权" forState:UIControlStateNormal];
            button.enabled = YES;
            finishExport();
            return;
        }
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromImage:photo];
        } completionHandler:^(BOOL saved, __unused NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [button setTitle:saved ? @"已保存" : @"重试" forState:UIControlStateNormal];
                button.enabled = !saved;
                finishExport();
            });
        }];
    };
    if (status == PHAuthorizationStatusNotDetermined) {
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus result) {
            dispatch_async(dispatch_get_main_queue(), ^{ write(result); });
        }];
    } else write(status);
}
- (void)showPicture:(NSUInteger)index {
    if (index >= _pictures.count) return;
    _pictureIndex = index;
    [self header:(_hasFullImage && index == 0) ? @"完整图片" : [NSString stringWithFormat:@"图片 %lu / %lu",(unsigned long)index+1,(unsigned long)_pictures.count]];
    __weak typeof(self) weak = self;
    UIImage *photo = _pictures[index];
    NSString *caption = _captions[index];
    UIImageView *preview = [[UIImageView alloc] initWithImage:photo];
    preview.contentMode = UIViewContentModeScaleAspectFit;
    preview.clipsToBounds = YES;
    [preview setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisVertical];
    [preview setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [preview setContentHuggingPriority:UILayoutPriorityDefaultLow-1 forAxis:UILayoutConstraintAxisVertical];
    [_stack addArrangedSubview:preview];
    if (_pictures.count > 1) {
        UIButton *prev = Button(@"上一张", ^{ [weak showPicture:index-1]; }); prev.enabled = index > 0;
        UIButton *next = Button(@"下一张", ^{ [weak showPicture:index+1]; }); next.enabled = index+1 < _pictures.count;
        UIStackView *nav = Row(@[prev,next]); nav.distribution = UIStackViewDistributionFillEqually;
        [_stack addArrangedSubview:nav];
    }
    UIButton *copy = Button(@"复制图片", ^{
        SS17Panel *panel = weak;
        if (!panel.window.isKeyWindow || panel.window.windowScene.screen.isCaptured) return;
        NSData *png = UIImagePNGRepresentation(photo);
        if (!png) return;
        [UIPasteboard.generalPasteboard setItems:@[@{@"public.png":png}] options:@{UIPasteboardOptionLocalOnly:@YES}];
        [panel removeFromSuperview];
    });
    UIButton *words = Button(caption.length ? @"图中文字" : @"无文字", ^{
        SS17Panel *panel = weak;
        if (!panel || ![panel canUseOCR] || panel->_pictureIndex != index || panel->_pictures[index] != photo) return;
        if (photo == panel->_manualCrop && panel->_cropFailed) { [panel recognizeCrop:photo]; return; }
        NSString *value = panel->_captions[index];
        if (value.length) [panel showText:value codes:@[] isCode:NO];
    });
    UIButton *translate = Button(@"图片翻译", ^{
        SS17Panel *panel = weak;
        if (!panel || ![panel canUseOCR] || panel->_pictureIndex != index || panel->_pictures[index] != photo) return;
        [panel chooseTranslation:panel->_captions[index]];
    });
    words.enabled = translate.enabled = caption.length > 0;
    if (photo == _manualCrop) {
        _cropWords = words; _cropTranslate = translate;
        [self updateCropControls];
    }
    UIButton *save = [UIButton buttonWithType:UIButtonTypeSystem];
    [save setTitle:@"保存" forState:UIControlStateNormal];
    [save addAction:[UIAction actionWithHandler:^(UIAction *action){ [weak savePhoto:photo button:action.sender]; }] forControlEvents:UIControlEventTouchUpInside];
    UIButton *share = Button(@"分享", ^{ [weak sharePhoto:photo]; });
    [save setImage:[UIImage systemImageNamed:@"square.and.arrow.down"] forState:UIControlStateNormal];
    [share setImage:[UIImage systemImageNamed:@"square.and.arrow.up"] forState:UIControlStateNormal];
    [copy setImage:[UIImage systemImageNamed:@"doc.on.doc"] forState:UIControlStateNormal];
    [copy setTitle:@"复制" forState:UIControlStateNormal];
    UIStackView *actions = Row(@[save,share,copy]);
    actions.distribution = UIStackViewDistributionFillEqually;
    [save.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [_stack addArrangedSubview:actions];
    UIStackView *bar = Row(@[words,translate,Button(@"整页文字", ^{ [weak showPageText]; })]);
    bar.distribution = UIStackViewDistributionFillEqually; bar.spacing = 4;
    [_stack addArrangedSubview:bar];
}
- (void)choosePicture {
    if (!_visiblePage || !self.window.isKeyWindow || self.window.windowScene.screen.isCaptured) return;
    [self header:@"框选图片"];
    UIImageView *canvas = [[UIImageView alloc] initWithImage:_visiblePage];
    canvas.contentMode = UIViewContentModeScaleAspectFit;
    canvas.userInteractionEnabled = YES;
    canvas.clipsToBounds = YES;
    [canvas setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisVertical];
    [canvas setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [canvas addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drawCrop:)]];
    _cropBox = [UIView new];
    _cropBox.layer.borderColor = UIColor.systemBlueColor.CGColor;
    _cropBox.layer.borderWidth = 2;
    _cropBox.backgroundColor = [UIColor.systemBlueColor colorWithAlphaComponent:.14];
    [canvas addSubview:_cropBox];
    [_stack addArrangedSubview:canvas];
    __weak typeof(self) weak = self;
    [_stack addArrangedSubview:Button(@"返回文字", ^{ [weak showPageText]; })];
}
- (void)drawCrop:(UIPanGestureRecognizer *)pan {
    UIView *canvas = pan.view;
    CGSize s = _visiblePage.size;
    if (s.width <= 0 || s.height <= 0) return;
    CGFloat k = MIN(canvas.bounds.size.width/s.width,canvas.bounds.size.height/s.height);
    if (k <= 0) return;
    CGRect fit = CGRectMake(CGRectGetMidX(canvas.bounds)-s.width*k/2,CGRectGetMidY(canvas.bounds)-s.height*k/2,s.width*k,s.height*k);
    CGPoint p = [pan locationInView:canvas];
    if (pan.state == UIGestureRecognizerStateBegan) {
        CGPoint d = [pan translationInView:canvas];
        _cropStart = CGPointMake(p.x-d.x,p.y-d.y);
    }
    CGRect r = CGRectIntersection(fit,CGRectStandardize(CGRectMake(_cropStart.x,_cropStart.y,p.x-_cropStart.x,p.y-_cropStart.y)));
    _cropBox.frame = CGRectIsEmpty(r) ? CGRectZero : r;
    if (pan.state != UIGestureRecognizerStateEnded || MIN(r.size.width,r.size.height)<12 || !self.window.isKeyWindow || self.window.windowScene.screen.isCaptured) return;
    CGFloat factor = _visiblePage.scale/k;
    CGRect px = CGRectApplyAffineTransform(CGRectOffset(r,-fit.origin.x,-fit.origin.y),CGAffineTransformMakeScale(factor,factor));
    CGImageRef part = CGImageCreateWithImageInRect(_visiblePage.CGImage,px);
    if (!part) return;
    UIImage *crop = [UIImage imageWithCGImage:part]; CGImageRelease(part);
    NSMutableArray *images = _pictures.mutableCopy ?: [NSMutableArray array];
    NSMutableArray *texts = _captions.mutableCopy ?: [NSMutableArray array];
    NSUInteger index = _hasFullImage ? 1 : 0;
    if (_manualCrop) { [images removeObjectAtIndex:index]; [texts removeObjectAtIndex:index]; }
    _manualCrop = crop;
    [images insertObject:crop atIndex:index]; [texts insertObject:@"" atIndex:index];
    _pictures = images.copy; _captions = texts.copy;
    [self recognizeCrop:crop];
    [self showPicture:index];
}
- (void)updateCropControls {
    if (!_cropWords || _pictureIndex >= _pictures.count || _pictures[_pictureIndex] != _manualCrop) return;
    BOOL hasText = _captions[_pictureIndex].length > 0;
    NSString *label = _cropTask ? @"识别中…" : (_cropFailed ? @"重试识别" : (hasText ? @"图中文字" : @"无文字"));
    [_cropWords setTitle:label forState:UIControlStateNormal];
    _cropWords.enabled = !_cropTask && (hasText || _cropFailed);
    _cropTranslate.enabled = !_cropTask && hasText;
}
- (void)recognizeCrop:(UIImage *)crop {
    [_cropTask cancel];
    NSProgress *task = [NSProgress progressWithTotalUnitCount:1];
    _cropTask = task; _cropFailed = NO;
    [self updateCropControls];
    __weak typeof(self) weak = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSString *caption = SSReadFullImage(crop,task);
        dispatch_async(dispatch_get_main_queue(), ^{
            SS17Panel *panel = weak;
            if (!panel || task.cancelled || panel->_cropTask != task || panel->_manualCrop != crop) return;
            panel->_cropTask = nil;
            if (![panel canUseOCR]) { panel->_cropFailed = YES; [panel updateCropControls]; return; }
            // A pasted image can change the index while Vision is working.
            NSUInteger slot = [panel->_pictures indexOfObjectIdenticalTo:crop];
            if (slot >= panel->_captions.count) return;
            NSMutableArray *current = panel->_captions.mutableCopy;
            current[slot] = caption ?: @"";
            panel->_captions = current.copy;
            panel->_cropFailed = !caption;
            [panel updateCropControls];
        });
    });
}
- (void)display:(NSString *)text codes:(NSArray<NSString *> *)codes {
    _pageText = text.copy; _pageCodes = codes.copy;
    [self showPageText];
}
- (void)showPageText {
    [self showText:_pageText codes:_pageCodes isCode:NO];
}
- (void)showText:(NSString *)text codes:(NSArray<NSString *> *)codes isCode:(BOOL)isCode {
    _source = text ?: @"";
    [self header:isCode ? @"二维码内容" : @"智慧识屏"];
    __weak typeof(self) weak = self;
    NSMutableArray *navigation = [NSMutableArray array];
    if (isCode) [navigation addObject:Button(@"返回整页", ^{ [weak showPageText]; })];
    if (_pictures.count) {
        NSUInteger index = _pictureIndex;
        [navigation addObject:Button(@"返回图片", ^{ [weak showPicture:index]; })];
    }
    if (_visiblePage && !isCode) [navigation addObject:Button(@"框选图片", ^{ [weak choosePicture]; })];
    if (codes.count) {
        UIButton *qr = Button(@"二维码", ^{}); qr.showsMenuAsPrimaryAction = YES;
        NSMutableArray *items = [NSMutableArray array];
        for (NSString *code in codes) {
            [items addObject:[UIAction actionWithTitle:code image:nil identifier:nil handler:^(__unused UIAction *a){
                [weak showText:code codes:@[] isCode:YES]; [weak toggleAll];
            }]];
        }
        qr.menu = [UIMenu menuWithChildren:items]; [navigation addObject:qr];
    }
    if (navigation.count) {
        UIStackView *nav = Row(navigation); nav.spacing = 4;
        nav.distribution = UIStackViewDistributionFillEqually;
        [_stack addArrangedSubview:nav];
    }
    _words = [UITextView new]; _words.editable = NO; _words.selectable = NO;
    _dragAnchor = NSNotFound;
    _words.backgroundColor = UIColor.clearColor;
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new]; style.lineSpacing = 10;
    _words.attributedText = [[NSAttributedString alloc] initWithString:text.length ? text : (text ? @"未识别到文字" : @"识别失败") attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:20],NSForegroundColorAttributeName:UIColor.labelColor,NSParagraphStyleAttributeName:style}];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapWord:)];
    [_words addGestureRecognizer:tap];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragWords:)];
    pan.maximumNumberOfTouches = 1;
    [tap requireGestureRecognizerToFail:pan];
    pan.delegate = self;
    [_words addGestureRecognizer:pan];
    [_words.panGestureRecognizer requireGestureRecognizerToFail:pan];
    _words.textContainerInset = UIEdgeInsetsMake(8,0,28,0);
    [_stack addArrangedSubview:_words];
    _ranges = [NSMutableArray array]; _picked = [NSMutableIndexSet indexSet];
    __block NSUInteger end = 0;
    void (^gap)(NSUInteger) = ^(NSUInteger limit){
        [self->_source enumerateSubstringsInRange:NSMakeRange(end,limit-end) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *s, NSRange r, __unused NSRange outer, __unused BOOL *stop){
            if ([s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) [self->_ranges addObject:[NSValue valueWithRange:r]];
        }];
    };
    [_source enumerateSubstringsInRange:NSMakeRange(0,_source.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(__unused NSString *s, NSRange r, __unused NSRange outer, __unused BOOL *stop){
        gap(r.location); [self->_ranges addObject:[NSValue valueWithRange:r]]; end = NSMaxRange(r);
    }];
    gap(_source.length);
    _preview = Label(@""); _preview.numberOfLines = 2; _preview.textColor = UIColor.secondaryLabelColor;
    [_stack addArrangedSubview:_preview];
    if ([SSOptions()[@"translationButtons"] boolValue]) {
        UIButton *toChinese = Button(@"本机英译中", ^{ [weak translateToChinese:YES]; });
        UIButton *toEnglish = Button(@"本机中译英", ^{ [weak translateToChinese:NO]; });
        _translationButtons = @[toChinese, toEnglish];
        UIStackView *translations = Row(_translationButtons);
        translations.distribution = UIStackViewDistributionFillEqually;
        [_stack addArrangedSubview:translations];
    } else {
        _translationButtons = nil;
    }
    _actions = Button(@"更多", ^{});
    _actions.showsMenuAsPrimaryAction = YES;
    UIButton *copy = Button(@"复制", ^{
        NSString *s = weak.selection;
        if (!s.length || ![weak canUseOCR]) return;
        [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":s}] options:@{UIPasteboardOptionLocalOnly:@YES}];
        [weak removeFromSuperview];
    });
    _copySelection = copy;
    _split = Button(@"分词", ^{ [weak splitSelection]; });
    _deleteSelection = Button(@"取消", ^{ [weak clearSelection]; });
    _deleteSelection.accessibilityLabel = @"取消选择";
    _deleteSelection.tintColor = UIColor.systemRedColor;
    UIStackView *bar = Row(@[Button(@"全选", ^{ [weak toggleAll]; }), _split, _deleteSelection, copy, _actions]);
    bar.spacing = 4;
    bar.distribution = UIStackViewDistributionFillEqually; [_stack addArrangedSubview:bar];
    [self refresh];
}
- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    if (!self.superview) {
        [self stopTranslation];
        [_cropTask cancel]; _cropTask = nil; _beforeDrag = nil;
        [_fullTask cancel]; _fullTask = nil;
        [_dragScroll invalidate]; _dragScroll = nil; _dragging = NO;
        [NSNotificationCenter.defaultCenter postNotificationName:@"SS17RefreshButton" object:nil];
    }
}
@end
