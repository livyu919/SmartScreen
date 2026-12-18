#import "Panel.h"
#import "SSDragTray.h"
#import <objc/runtime.h>
#import "../Shared/SSBroker.h"
#import "SSDouyinVideo.h"
#import "SSWebAddress.h"
#import <WebKit/WebKit.h>
#import "SSScanSelection.h"
#import <Vision/Vision.h>
#import "SSVisionOCR.h"
#import <Photos/Photos.h>
#import <QuartzCore/QuartzCore.h>
#import "SSTranslateRouter.h"
#import "SSFullOCR.h"
#import "../Shared/SSFullConfig.h"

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

static NSString *SSReadFullImage(UIImage *source, NSProgress *task) {
    UIImage *photo=SSStaticOCRFrame(source);
    if(!photo || task.cancelled)return nil;
    CGSize size=photo.size;
    if(size.width<=0||size.height<=0)return nil;
    // Keep text legible at 2400 px wide, lowering scale only for unusually
    // tall strips so OCR work stays bounded rather than refusing tall screenshots.
    CGFloat scale=MIN(photo.scale,2400.0/MAX(1,size.width));
    CGFloat planned=ceil(size.height*scale/2200.0);
    if(planned>128)scale=MIN(scale,128.0*2200.0/size.height);
    if(!isfinite(scale)||scale<=0)return nil;
    CGFloat pixelWidth=ceil(size.width*scale),pixelHeight=ceil(size.height*scale);
    if(!isfinite(pixelWidth)||!isfinite(pixelHeight)||pixelWidth<=0||pixelHeight<=0||pixelWidth*pixelHeight>320000000.0)return nil;
    NSUInteger count=(NSUInteger)ceil(pixelHeight/2200.0);
    if(count==0||count>128)return nil;
    NSMutableArray *lines=[NSMutableArray array];
    UIGraphicsImageRendererFormat *format=UIGraphicsImageRendererFormat.defaultFormat;format.scale=scale;format.opaque=YES;
    for(NSUInteger i=0;i<count;i++){@autoreleasepool{
        if(task.cancelled)return nil;
        CGFloat start=floor(pixelHeight*i/count),end=floor(pixelHeight*(i+1)/count);
        CGFloat top=MAX(0,start-160),bottom=MIN(pixelHeight,end+160);
        CGSize tileSize=CGSizeMake(pixelWidth/scale,(bottom-top)/scale);
        UIImage *tile=[[[UIGraphicsImageRenderer alloc]initWithSize:tileSize format:format]imageWithActions:^(__unused UIGraphicsImageRendererContext *context){
            // Scale the entire image into the strip renderer so orientation metadata is baked into pixels.
            [photo drawInRect:CGRectMake(0,-top/scale,size.width,size.height)];
        }];
        if(!tile.CGImage)return nil;
        VNRecognizeTextRequest *request=SSMakeTextOCRRequest();
        VNImageRequestHandler *handler=[[VNImageRequestHandler alloc]initWithCGImage:tile.CGImage options:@{}];
        NSError *error=nil;
        if(![handler performRequests:@[request] error:&error]){os_log_error(OS_LOG_DEFAULT,"SmartScreen image OCR failed: %{public}@",error.localizedDescription ?: @"Vision request failed");return nil;}
        for(VNRecognizedTextObservation *item in request.results){
            CGFloat y=top+(1-CGRectGetMidY(item.boundingBox))*(bottom-top);
            if(y<start||(i+1<count&&y>=end))continue;
            NSString *line=[item topCandidates:1].firstObject.string;if(line.length)[lines addObject:line];
        }
    }}
    return [lines componentsJoinedByString:@"\n"];
}

#import "SSGlass.h"

void SS17GlassBackdrop(UIView *host, CGFloat radius) {
    SSInstallGlass(host, radius);
}

static UIViewController *SSPhotoPresenter(UIWindow *window);

@interface SS17Panel () <WKNavigationDelegate, UIGestureRecognizerDelegate, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UIAdaptivePresentationControllerDelegate>
@property(nonatomic,strong) UIImage *aiPhoto;
- (void)chooseTranslation:(NSString *)text;
- (void)showText:(NSString *)text codes:(NSArray<NSString *> *)codes isCode:(BOOL)isCode;
- (void)showPageText;
- (void)updateCropControls;
- (void)paintCell:(UICollectionViewCell *)cell atIndex:(NSUInteger)index;
- (void)shareItem:(id)item fromButton:(UIButton *)button;
- (void)closeSearchConfirmation;
- (void)recognizeCrop:(UIImage *)crop;
- (void)readPreview:(UIImage *)photo;
- (void)aiDragPhoto:(UILongPressGestureRecognizer *)gesture;
- (void)showPicture:(NSUInteger)index;
- (void)showOverview;
- (void)updateHighlights;
- (void)previewCurrentPicture;
- (void)copyRecognizedText:(NSString *)text;
- (void)finishDragCopy:(NSString *)text;
- (void)runDragAction:(NSString *)action text:(NSString *)text photo:(UIImage *)photo;
- (void)presentCopyBar;
- (void)editImage:(UIImage *)image;
- (void)closePhoto;
- (void)showNotice:(NSString *)text success:(BOOL)success;
@end

@implementation SS17Panel {
    UIStackView *_stack;
    UICollectionView *_words;
    SSDragTray *_dragTray;
    UIFont *_wordFont;
    UIView *_surface;
    UIButton *_handle, *_selectAll;
    NSLayoutConstraint *_sheetHeight;
    UIViewPropertyAnimator *_snapAnimator;
    UIPanGestureRecognizer *_wordSheetPan;
    __weak UIGestureRecognizer *_selectionGesture;
    CGFloat _panStart;
    BOOL _expanded, _resizing, _translationWasExpanded;
    NSArray<UIMenuElement *> *_pageActions;
    NSMutableArray<NSValue *> *_ranges;
    NSMutableIndexSet *_picked;
    NSString *_source;
    UIButton *_actions, *_split, *_shareSelection, *_copySelection, *_translate;
    BOOL _characters;
    CGPoint _dragPosition;
    NSUInteger _dragAnchor;
    BOOL _dragging;
    NSIndexSet *_beforeDrag;
    UISelectionFeedbackGenerator *_dragFeedback;
    CFTimeInterval _lastDragFeedback;
    UIStackView *_copyBar;
    __weak WKWebView *_searchWeb;
    NSUInteger _dragEnd;
    CADisplayLink *_dragScroll;
    NSArray<UIImage *> *_pictures;
    NSArray<NSString *> *_captions, *_pageCodes;
    NSString *_pageText;
    BOOL _pageSheet, _pageExpanded;
    CGPoint _pageOffset;
    NSUInteger _pictureIndex;
    NSProgress *_fullTask, *_cropTask, *_previewTask;
    VNDetectBarcodesRequest *_qrTask;
    UIImage *_qrSource;
    __weak UIButton *_readPreview;
    UIControl *_overview, *_photoLayer;
    NSArray<SS17ScanLine *> *_scanLines;
    SS17ScanSelection *_inlineSelection;
    BOOL _returnToScanSelection;
    CAShapeLayer *_scanDim;
    UIView *_quickBar, *_notice;
    UIButton *_photoShortcut;
    __weak UIButton *_photoMore;
    BOOL _exportingPhoto, _resumeExport, _exportSucceeded;
    __weak UIActivityViewController *_photoShare;
    void (^_shareDismissed)(void);
    NSString *_exportNotice;
    NSHashTable<UIImage *> *_savedPhotos;
    BOOL _cropFailed;
    BOOL _hasFullImage;
    CGPoint _cropStart;
    UIView *_cropBox;
    UIImage *_manualCrop;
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
static UIButton *SSHeaderButton(NSString *name, NSString *icon, void (^action)(void)) {
    UIButton *button = Button(@"",action);
    [button setImage:[UIImage systemImageNamed:icon] forState:UIControlStateNormal];
    [button.widthAnchor constraintEqualToConstant:40].active = YES;
    button.tintColor = UIColor.secondaryLabelColor;
    button.accessibilityLabel = name;
    return button;
}
static UIButton *SSTool(NSString *name, NSString *icon, void (^action)(void)) {
    UIButton *button = Button(name,action);
    UIButtonConfiguration *style = [UIButtonConfiguration plainButtonConfiguration];
    style.title = name;
    style.image = [UIImage systemImageNamed:icon];
    style.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium];
    style.imagePlacement = NSDirectionalRectEdgeTop;
    style.imagePadding = 4;
    style.contentInsets = NSDirectionalEdgeInsetsMake(4,0,4,0);
    style.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *attrs) {
        NSMutableDictionary *out = attrs.mutableCopy;
        out[NSFontAttributeName] = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        return out;
    };
    button.configuration = style; button.tintColor = UIColor.labelColor;
    [button.heightAnchor constraintEqualToConstant:54].active = YES;
    return button;
}
- (CGFloat)maximumHeight {
    return MAX(0,CGRectGetHeight(self.bounds) - self.safeAreaInsets.top - 6);
}
- (CGFloat)minimumHeight {
    return MIN([self maximumHeight],MAX(CGRectGetHeight(self.bounds)*.5,278+self.safeAreaInsets.bottom));
}
- (CGFloat)restingHeight { return _expanded ? [self maximumHeight] : [self minimumHeight]; }
- (void)layoutSubviews {
    if (!_resizing && _sheetHeight && _sheetHeight.constant != [self restingHeight]) _sheetHeight.constant = [self restingHeight];
    [super layoutSubviews];
    [self updateHighlights];
}
- (void)interruptSnap {
    if (_snapAnimator.state == UIViewAnimatingStateActive) {
        [_snapAnimator stopAnimation:NO];
        [_snapAnimator finishAnimationAtPosition:UIViewAnimatingPositionCurrent];
    }
    _snapAnimator = nil;
}
- (void)setSheetExpanded:(BOOL)expanded animated:(BOOL)animated {
    [self interruptSnap];
    _resizing = NO; _expanded = expanded;
    _handle.accessibilityValue = expanded ? @"已展开" : @"半屏";
    _sheetHeight.constant = [self restingHeight];
    if (!animated || UIAccessibilityIsReduceMotionEnabled() || !self.window) { [self setNeedsLayout]; return; }
    __weak typeof(self) weak = self;
    _snapAnimator = [[UIViewPropertyAnimator alloc] initWithDuration:.26 curve:UIViewAnimationCurveEaseOut animations:^{
        [weak layoutIfNeeded];
    }];
    _snapAnimator.userInteractionEnabled = YES;
    [_snapAnimator startAnimation];
}
- (void)toggleHeight { [self setSheetExpanded:!_expanded animated:YES]; }
- (void)tapShade {
    if (_sheetView) [self closeSearchConfirmation];
    else if (_photoLayer) [self closePhoto];
    else if (_overview && !_surface.hidden) [self showOverview];
    else [self removeFromSuperview];
}
- (UIPanGestureRecognizer *)enableSheetPan:(UIView *)view {
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moveSheet:)];
    pan.maximumNumberOfTouches = 1; pan.delegate = self;
    [view addGestureRecognizer:pan];
    return pan;
}
- (void)moveSheet:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        CALayer *shown = _surface.layer.presentationLayer;
        _panStart = CGRectGetHeight(shown ? shown.bounds : _surface.bounds);
        _resizing = YES;
        [self interruptSnap];
    }
    if (!_resizing) return;
    CGFloat y = [pan translationInView:self].y;
    CGFloat low = [self minimumHeight], high = [self maximumHeight];
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        _sheetHeight.constant = MAX(low,MIN(high,_panStart-y));
        [self layoutIfNeeded];
    } else {
        BOOL expand = _expanded;
        if (pan.state == UIGestureRecognizerStateEnded) {
            CGFloat speed = [pan velocityInView:self].y;
            CGFloat projected = _panStart - y - .16*speed;
            expand = fabs(speed) > 480 ? speed < 0 : projected > (low+high)*.5;
        }
        [self setSheetExpanded:expand animated:YES];
    }
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:.22];
        self.accessibilityViewIsModal = YES;
        UIControl *shade = [[UIControl alloc] initWithFrame:self.bounds];
        shade.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [shade addTarget:self action:@selector(tapShade) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:shade];
        _surface = [UIView new];
        _surface.clipsToBounds = YES; _surface.layer.cornerRadius = 22;
        _surface.layer.cornerCurve = kCACornerCurveContinuous;
        _surface.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        SS17GlassBackdrop(_surface,22);
        _surface.translatesAutoresizingMaskIntoConstraints = NO; [self addSubview:_surface];
        _handle = [UIButton buttonWithType:UIButtonTypeCustom];
        _handle.accessibilityLabel = @"调整识屏面板高度";
        _handle.accessibilityValue = @"半屏";
        [_handle addTarget:self action:@selector(toggleHeight) forControlEvents:UIControlEventTouchUpInside];
        _handle.translatesAutoresizingMaskIntoConstraints = NO; [_surface addSubview:_handle];
        UIView *pill = [UIView new]; pill.backgroundColor = UIColor.systemGray3Color;
        pill.layer.cornerRadius = 2.5; pill.userInteractionEnabled = NO;
        pill.translatesAutoresizingMaskIntoConstraints = NO; [_handle addSubview:pill];
        [self enableSheetPan:_handle];
        _stack = [UIStackView new]; _stack.axis = UILayoutConstraintAxisVertical; _stack.spacing = 5;
        _stack.translatesAutoresizingMaskIntoConstraints = NO; [_surface addSubview:_stack];
        _sheetHeight = [_surface.heightAnchor constraintEqualToConstant:[self restingHeight]];
        [NSLayoutConstraint activateConstraints:@[
            [_surface.leftAnchor constraintEqualToAnchor:self.leftAnchor], [_surface.rightAnchor constraintEqualToAnchor:self.rightAnchor],
            [_surface.bottomAnchor constraintEqualToAnchor:self.bottomAnchor], _sheetHeight,
            [_handle.leftAnchor constraintEqualToAnchor:_surface.leftAnchor], [_handle.rightAnchor constraintEqualToAnchor:_surface.rightAnchor],
            [_handle.topAnchor constraintEqualToAnchor:_surface.topAnchor], [_handle.heightAnchor constraintEqualToConstant:24],
            [pill.centerXAnchor constraintEqualToAnchor:_handle.centerXAnchor], [pill.centerYAnchor constraintEqualToAnchor:_handle.centerYAnchor],
            [pill.widthAnchor constraintEqualToConstant:40], [pill.heightAnchor constraintEqualToConstant:5],
            [_stack.topAnchor constraintEqualToAnchor:_handle.bottomAnchor], [_stack.bottomAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.bottomAnchor constant:-6],
            [_stack.leftAnchor constraintEqualToAnchor:_surface.leftAnchor constant:16], [_stack.rightAnchor constraintEqualToAnchor:_surface.rightAnchor constant:-16]]];
    }
    return self;
}
- (void)header:(NSString *)title {
    [self closeSearchConfirmation];
    [_previewTask cancel]; _previewTask = nil; _readPreview = nil;
    _selectionGesture = nil;
    [_inlineSelection clearSelection]; _inlineSelection.hidden = YES;
    _pageSheet = NO;
    [_photoLayer removeFromSuperview]; _photoLayer = nil; _photoMore = nil;
    _quickBar.hidden = _photoShortcut.hidden = YES;
    _surface.hidden = NO;
    _beforeDrag = nil;
    _dragFeedback = nil;
    [_dragScroll invalidate]; _dragScroll = nil; _dragging = NO;
    _characters = NO;
    _words.dataSource = nil; _words.delegate = nil;
    for (UIView *v in _stack.arrangedSubviews) [v removeFromSuperview];
    _words = nil; _wordSheetPan = nil; _selectAll = nil; _pageActions = nil;
    UILabel *label = Label(title); label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    label.numberOfLines = 1; label.adjustsFontSizeToFitWidth = YES; label.minimumScaleFactor = .75;
    [label setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    __weak typeof(self) weak = self;
    NSMutableArray *items = [NSMutableArray arrayWithObject:label];
    [_fullTask cancel]; _fullTask = nil;
    if (_source) {
        self.pasteConfiguration = [[UIPasteConfiguration alloc] initWithTypeIdentifiersForAcceptingClass:UIImage.class];
    } else self.pasteConfiguration = nil;
    if (_source) [items addObject:SSHeaderButton(@"设置", @"gearshape", ^{ [weak settings]; })];
    [items addObject:SSHeaderButton(@"关闭", @"xmark.circle.fill", ^{ [weak removeFromSuperview]; })];
    UIStackView *header = Row(items); header.spacing = 4;
    [self enableSheetPan:header]; [_stack addArrangedSubview:header];
}
- (void)settings {
    _words = nil; _ranges = nil; _picked = nil; _source = nil; _actions = nil;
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
    for (NSString *key in @[@"translationButtons",@"silent"]) {
        NSString *title = @{@"translationButtons":@"显示翻译按钮",@"silent":@"触感反馈"}[key];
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
    // Copy contiguous runs verbatim, in source order, without invisible outer padding.
    NSMutableString *s = [NSMutableString string];
    __block NSUInteger end = NSNotFound;
    [_picked enumerateRangesUsingBlock:^(NSRange run, __unused BOOL *stop) {
        NSUInteger start = self->_ranges[run.location].rangeValue.location;
        NSUInteger limit = NSMaxRange(self->_ranges[NSMaxRange(run)-1].rangeValue);
        if (end != NSNotFound && start > end) {
            NSRange gap = NSMakeRange(end,start-end);
            NSCharacterSet *spaces = NSCharacterSet.whitespaceCharacterSet;
            if ([self->_source rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet options:0 range:gap].location != NSNotFound)
                [s appendString:@"\n"];
            else if ([spaces characterIsMember:[self->_source characterAtIndex:end]] ||
                     [spaces characterIsMember:[self->_source characterAtIndex:start-1]])
                [s appendString:@" "];
        }
        [s appendString:[self->_source substringWithRange:NSMakeRange(start,limit-start)]];
        end = limit;
    }];
    return s.copy;
}
static NSURL *SSBrowserSearchURL(NSString *text) {
    NSString *term = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!term.length || term.length > 1500) return nil;
    NSCharacterSet *safe = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    NSString *query = [term stringByAddingPercentEncodingWithAllowedCharacters:safe];
    if (!query.length || query.length > 8000) return nil;
    return [NSURL URLWithString:[@"https://www.baidu.com/s?wd=" stringByAppendingString:query]];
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
#include "SSPanelTranslation.inc"
#include "SSFullTranslation.inc"
- (void)translationPreferenceChanged:(__unused NSNotification *)note {
    _inlineSelection.allowsTranslation = YES;
    [self closeSearchConfirmation];
    _translate.hidden = NO;
    if (_words.superview && !_copyBar) [self refresh];
    if (_photoMore) [self updateCropControls];
}
- (void)refresh {
    if (_sheetView) return;
    for (UICollectionViewCell *cell in _words.visibleCells) {
        NSIndexPath *path = [_words indexPathForCell:cell];
        if (path && (NSUInteger)path.item < _ranges.count) [self paintCell:cell atIndex:path.item];
    }
    BOOL all = _ranges.count && _picked.count == _ranges.count;
    [_selectAll setTitle:all ? @"全不选" : @"全选" forState:UIControlStateNormal];
    _selectAll.enabled = _split.enabled = _ranges.count > 0;
    _copySelection.enabled = _shareSelection.enabled = _picked.count > 0;
    if (_dragging) return;
    NSString *s = self.selection;
    BOOL enabled = YES;
    BOOL canTranslate = enabled && _ranges.count > 0;
    _translate.hidden = !enabled;
    _translate.enabled = canTranslate;
    _translate.accessibilityLabel = s.length ? @"翻译选文" : @"翻译全文";
    __weak SS17Panel *targetPanel = self;
    _translate.menu = nil;
    NSMutableArray *items = [NSMutableArray arrayWithArray:_pageActions];
    if (s.length) [items insertObject:[UIAction actionWithTitle:@"复制选文" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(__unused UIAction *action){
        SS17Panel *p = targetPanel;
        if (!p.window || ![p canUseOCR]) return;
        [p copyRecognizedText:p.selection];
    }] atIndex:0];
    if (_picked.count) [items addObject:[UIAction actionWithTitle:@"取消选择" image:[UIImage systemImageNamed:@"xmark.circle"] identifier:nil handler:^(__unused UIAction *action){ [targetPanel clearSelection]; }]];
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
                if (links.count > 1) {
                    NSArray *urls = links.array;
                    [menu addObject:[UIAction actionWithTitle:@"选择网址分享" image:[UIImage systemImageNamed:@"link"] identifier:nil handler:^(__unused UIAction *a){
                        [weak shareSelectedLinks:urls];
                    }]];
                }
                panel->_actions.menu = [UIMenu menuWithChildren:menu];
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
- (void)saveDouyinSource:(id)source button:(UIButton *)button {
    if (!button.enabled || ![self canUseOCR]) return;
    AVAsset *asset = SSDYAsset(source);
    if (!asset) { [self showNotice:@"未找到当前播放源，请播放后重新识屏" success:NO]; return; }
    __weak typeof(self) weak = self;
    BOOL (^current)(void) = ^BOOL{
        SS17Panel *panel = weak;
        return panel.window && button.window == panel.window && [panel canUseOCR] && SSDYSource(panel.window) == source;
    };
    if (!current()) { [self showNotice:@"视频已切换，请重新识屏" success:NO]; return; }
    button.enabled = NO;
    UIButtonConfiguration *style = button.configuration;
    style.showsActivityIndicator = YES; button.configuration = style;
    void (^reset)(void) = ^{
        button.enabled = YES;
        UIButtonConfiguration *normal = button.configuration;
        normal.showsActivityIndicator = NO; button.configuration = normal;
    };
    SSDYPrepare(asset, ^(SS17Movie *movie, NSString *error){
        SS17Panel *panel = weak;
        if (!current() || !movie) {
            reset(); [panel showNotice:error ?: @"视频已切换，请重新识屏" success:NO]; return;
        }
        NSString *purpose = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSPhotoLibraryAddUsageDescription"];
        if (!purpose.length || !UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(movie.url.path)) {
            reset(); [panel shareItem:movie fromButton:button]; return;
        }
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus status){
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!current()) { reset(); [weak showNotice:@"请重新识屏后保存" success:NO]; return; }
                if (status != PHAuthorizationStatusAuthorized && status != PHAuthorizationStatusLimited) {
                    reset(); [weak showNotice:@"请允许抖音添加到相册" success:NO]; return;
                }
                [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                    [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:movie.url];
                } completionHandler:^(BOOL ok, __unused NSError *failure){
                    dispatch_async(dispatch_get_main_queue(), ^{
                        reset(); [weak showNotice:(ok && movie.url) ? @"视频已保存到相册" : SSDYFailure(@"写入相册失败",failure) success:ok];
                    });
                }];
            });
        }];
    });
}
- (void)shareLink:(NSURL *)url {
    [self shareItem:url fromButton:_actions];
}
- (void)shareItem:(id)item fromButton:(UIButton *)button {
    UIWindow *window = self.window;
    if (!item || ![self canUseOCR] || button.window != window) return;
    UIViewController *vc = window.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if (vc.viewIfLoaded.window != window || vc.isBeingDismissed || vc.isBeingPresented) return;
    SS17Movie *movie = [item isKindOfClass:SS17Movie.class] ? item : nil;
    UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[movie.url ?: item] applicationActivities:nil];
    if (movie) sheet.completionWithItemsHandler = ^(__unused UIActivityType type, __unused BOOL completed, __unused NSArray *items, __unused NSError *error) {
        // Retain the temporary file until the receiving extension finishes.
        (void)movie;
    };
    sheet.popoverPresentationController.sourceView = vc.view;
    sheet.popoverPresentationController.sourceRect = [button convertRect:button.bounds toView:vc.view];
    [self removeFromSuperview];
    [vc presentViewController:sheet animated:YES completion:nil];
}
- (NSInteger)collectionView:(UICollectionView *)view numberOfItemsInSection:(NSInteger)section {
    return view == _words ? _ranges.count : 0;
}
- (CGSize)collectionView:(UICollectionView *)view layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
    CGFloat available = MAX(1, floor(CGRectGetWidth(view.bounds)));
    NSString *word = [_source substringWithRange:_ranges[path.item].rangeValue];
    NSDictionary *attributes = @{NSFontAttributeName:_wordFont};
    CGFloat width = MAX(32,ceil([word sizeWithAttributes:attributes].width)+16);
    CGFloat height = ceil(_wordFont.lineHeight);
    if (width > available) {
        CGRect rect = [word boundingRectWithSize:CGSizeMake(MAX(1,available-16),CGFLOAT_MAX)
                                        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                     attributes:attributes context:nil];
        height = MAX(height,ceil(rect.size.height));
    }
    return CGSizeMake(MIN(available,width), MAX(35,height+12));
}
- (void)paintCell:(UICollectionViewCell *)cell atIndex:(NSUInteger)index {
    BOOL selected = [_picked containsIndex:index];
    UILabel *label = (UILabel *)[cell.contentView viewWithTag:710];
    label.textColor = selected ? UIColor.whiteColor : UIColor.labelColor;
    cell.contentView.backgroundColor = selected ? UIColor.systemBlueColor :
        [UIColor.secondarySystemBackgroundColor colorWithAlphaComponent:0.35];
    cell.accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)view cellForItemAtIndexPath:(NSIndexPath *)path {
    UICollectionViewCell *cell = [view dequeueReusableCellWithReuseIdentifier:@"term" forIndexPath:path];
    UILabel *label = (UILabel *)[cell.contentView viewWithTag:710];
    if (!label) {
        label = Label(nil); label.tag = 710;
        label.textAlignment = NSTextAlignmentCenter; label.numberOfLines = 0;
        label.lineBreakMode = NSLineBreakByCharWrapping;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        UIView *box = cell.contentView;
        box.layer.cornerRadius = 6; box.layer.cornerCurve = kCACornerCurveContinuous;
        [box addSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [label.leftAnchor constraintEqualToAnchor:box.leftAnchor constant:7],
            [label.rightAnchor constraintEqualToAnchor:box.rightAnchor constant:-7],
            [label.topAnchor constraintEqualToAnchor:box.topAnchor],
            [label.bottomAnchor constraintEqualToAnchor:box.bottomAnchor]]];
        cell.isAccessibilityElement = YES;
    }
    label.font = _wordFont;
    label.text = [_source substringWithRange:_ranges[path.item].rangeValue];
    cell.accessibilityLabel = label.text;
    [self paintCell:cell atIndex:path.item];
    return cell;
}
- (void)collectionView:(UICollectionView *)view willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)path {
    if (view == _words) [self paintCell:cell atIndex:path.item];
}
- (void)collectionView:(UICollectionView *)view didSelectItemAtIndexPath:(NSIndexPath *)path {
    [view deselectItemAtIndexPath:path animated:NO];
    if (view != _words || _dragging || _resizing || (NSUInteger)path.item >= _ranges.count) return;
    if ([_picked containsIndex:path.item]) [_picked removeIndex:path.item];
    else [_picked addIndex:path.item];
    [self refresh];
}
- (NSUInteger)wordAtPoint:(CGPoint)point {
    NSIndexPath *hit = [_words indexPathForItemAtPoint:point];
    if (hit) return hit.item;
    // Bridge the small spaces between chips while dragging, not the entire blank viewport.
    NSUInteger nearest = NSNotFound;
    CGFloat best = _dragging ? CGFLOAT_MAX : 100;
    for (UICollectionViewCell *cell in _words.visibleCells) {
        CGRect box = cell.frame;
        CGFloat dx = MAX(0,MAX(CGRectGetMinX(box)-point.x,point.x-CGRectGetMaxX(box)));
        CGFloat dy = MAX(0,MAX(CGRectGetMinY(box)-point.y,point.y-CGRectGetMaxY(box)));
        CGFloat delta = dx*dx + dy*dy;
        if (delta < best) {
            NSIndexPath *path = [_words indexPathForCell:cell];
            if (path) { best = delta; nearest = path.item; }
        }
    }
    return nearest;
}
- (void)extendDragTo:(NSUInteger)index {
    if (!_dragging || index >= _ranges.count || index == _dragEnd) return;
    _dragEnd = index;
    NSUInteger first = MIN(_dragAnchor,index);
    NSIndexSet *previous = _picked;
    _picked = _beforeDrag.mutableCopy;
    [_picked addIndexesInRange:NSMakeRange(first, MAX(_dragAnchor,index) - first + 1)];
    if ([_picked isEqualToIndexSet:previous]) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (_dragFeedback && now - _lastDragFeedback >= .045 && [self canUseOCR]) {
        _lastDragFeedback = now;
        [_dragFeedback selectionChanged];
        [_dragFeedback prepare];
    }
    [self refresh];
}
- (void)dragScrollTick:(CADisplayLink *)link {
    if (!_dragging) { [link invalidate]; _dragScroll = nil; return; }
    CGPoint point = _dragPosition;
    CGFloat height = _words.bounds.size.height, edge = MIN(44,height/3);
    CGFloat distance = MIN(point.y,height-point.y);
    if (edge <= 0 || distance >= edge) { [link invalidate]; _dragScroll = nil; return; }
    CFTimeInterval dt = MIN(1.0/30.0, MAX(0,link.targetTimestamp-link.timestamp));
    CGFloat speed = 120 + 360 * MIN(1,MAX(0,1-distance/edge));
    CGFloat velocity = (point.y < edge ? -1 : 1) * speed * dt;
    CGPoint offset = _words.contentOffset;
    offset.y = MAX(0, MIN(MAX(0, _words.contentSize.height - _words.bounds.size.height), offset.y + velocity));
    if (CGPointEqualToPoint(offset,_words.contentOffset)) { [link invalidate]; _dragScroll = nil; return; }
    [_words setContentOffset:offset animated:NO];
    NSUInteger index = [self wordAtPoint:CGPointMake(point.x + offset.x,point.y + offset.y)];
    [self extendDragTo:index];
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (gesture.view == _words && [gesture isKindOfClass:UIPanGestureRecognizer.class] && gesture != _words.panGestureRecognizer) {
        CGPoint d = [(UIPanGestureRecognizer *)gesture translationInView:self];
        if (CGPointEqualToPoint(d,CGPointZero)) d = [(UIPanGestureRecognizer *)gesture velocityInView:self];
        if (gesture == _wordSheetPan) {
            if (_dragging || _resizing || fabs(d.y) <= fabs(d.x)) return NO;
            if (!_expanded) return d.y < 0;
            return d.y > 0 && _words.contentOffset.y <= 0.5;
        }
        return !_resizing && fabs(d.x) > fabs(d.y);
    }
    if ([gesture isKindOfClass:UIPanGestureRecognizer.class]) {
        CGPoint d = [(UIPanGestureRecognizer *)gesture translationInView:self];
        if (CGPointEqualToPoint(d,CGPointZero)) d = [(UIPanGestureRecognizer *)gesture velocityInView:self];
        return !_dragging && !_resizing && fabs(d.y) > fabs(d.x);
    }
    if (gesture.view == _words && [gesture isKindOfClass:UILongPressGestureRecognizer.class]) {
        return !_dragging && !_resizing && !_words.decelerating && !_sheetView &&
            [self wordAtPoint:[gesture locationInView:_words]] != NSNotFound;
    }
    return [super gestureRecognizerShouldBegin:gesture];
}
- (void)dragWords:(UIGestureRecognizer *)pan {
    if (!_words || pan.view != _words || _sheetView || _copyBar) return;
    if ([pan isKindOfClass:UILongPressGestureRecognizer.class]) {
        if (pan.state == UIGestureRecognizerStateBegan && !_dragTray && [self canUseOCR]) {
            NSUInteger start = [self wordAtPoint:[pan locationInView:_words]];
            if (start < _ranges.count) {
                _dragTray = [SSDragTray begin:pan image:NO];
                if (_dragTray && ![_picked containsIndex:start]) {
                    _picked = [NSMutableIndexSet indexSetWithIndex:start];
                    [self refresh];
                }
            }
        }
        if (_dragTray) {
            NSString *choice=[_dragTray move:pan];
            if (pan.state>=UIGestureRecognizerStateEnded) _dragTray=nil;
            if (choice && self.selection.length) [self runDragAction:choice text:self.selection photo:nil];
            return;
        }
    }
    if (pan.state == UIGestureRecognizerStateBegan) {
        if (_selectionGesture || _dragging || _resizing) return;
    } else if (_selectionGesture != pan) return;
    CGPoint point = [pan locationInView:_words];
    NSUInteger index = [self wordAtPoint:point];
    _dragPosition = CGPointMake(point.x - _words.bounds.origin.x, point.y - _words.bounds.origin.y);
    if (pan.state == UIGestureRecognizerStateBegan) {
        CGPoint delta = [pan isKindOfClass:UIPanGestureRecognizer.class] ? [(UIPanGestureRecognizer *)pan translationInView:_words] : CGPointZero;
        _dragAnchor = [self wordAtPoint:CGPointMake(point.x-delta.x,point.y-delta.y)];
        if (_dragAnchor == NSNotFound) return;
        _selectionGesture = pan;
        _beforeDrag = _picked.copy; _dragEnd = NSNotFound;
        NSDictionary *options = SSOptions();
        _dragFeedback = (![options[@"silent"] boolValue] && [options[@"dragHaptic"] boolValue]) ? [UISelectionFeedbackGenerator new] : nil;
        [_dragFeedback prepare];
        _dragging = YES;
    }
    if (_dragging && index != NSNotFound && (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged)) {
        [self extendDragTo:index];
        CGFloat edge = MIN(44,_words.bounds.size.height/3);
        if ((_dragPosition.y < edge || _dragPosition.y > _words.bounds.size.height - edge) && !_dragScroll) {
            _dragScroll = [CADisplayLink displayLinkWithTarget:self selector:@selector(dragScrollTick:)];
            [_dragScroll addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        }
    }
    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed) {
        BOOL settled = _dragging && pan.state == UIGestureRecognizerStateEnded;
        if (settled) [self extendDragTo:index];
        else if (_beforeDrag) { _picked = _beforeDrag.mutableCopy; [self refresh]; }
        BOOL copyDrag = settled && _dragAnchor != _dragEnd && _dragEnd != NSNotFound &&
            [SSOptions()[@"copyAfterDrag"] boolValue];
        if (copyDrag) {
            // Keep the highlighted range identical to the new clipboard contents.
            NSUInteger first = MIN(_dragAnchor,_dragEnd);
            _picked = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(first,MAX(_dragAnchor,_dragEnd)-first+1)];
        }
        _beforeDrag = nil;
        _dragFeedback = nil;
        _dragging = NO;
        [_dragScroll invalidate]; _dragScroll = nil;
        _dragAnchor = NSNotFound;
        [self refresh];
        _selectionGesture = nil;
        if (copyDrag) [self finishDragCopy:self.selection];
    }
}
- (void)toggleAll {
    if (_dragging) return;
    if (_picked.count == _ranges.count) { [self clearSelection]; return; }
    [_picked addIndexesInRange:NSMakeRange(0,_ranges.count)];
    [self refresh];
}
- (void)clearSelection {
    [_picked removeAllIndexes];
    [self refresh];
}
- (void)rebuildWordRanges:(NSIndexSet *)selected {
    _picked = [NSMutableIndexSet indexSet];
    _ranges = [NSMutableArray array];
    NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    void (^add)(NSRange) = ^(NSRange r) {
        if (!r.length) return;
        if ([selected containsIndexesInRange:r]) [self->_picked addIndex:self->_ranges.count];
        [self->_ranges addObject:[NSValue valueWithRange:r]];
    };
    void (^characters)(NSRange) = ^(NSRange span) {
        if (!span.length) return;
        [self->_source enumerateSubstringsInRange:span options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *s, NSRange r, __unused NSRange outer, __unused BOOL *stop){
            if ([s stringByTrimmingCharactersInSet:space].length) add(r);
        }];
    };
    __block NSUInteger cursor = 0;
    if (!_characters) {
        [_source enumerateSubstringsInRange:NSMakeRange(0,_source.length) options:NSStringEnumerationByWords | NSStringEnumerationLocalized usingBlock:^(__unused NSString *word, NSRange r, __unused NSRange outer, __unused BOOL *stop){
            if (!r.length) return;
            r = [self->_source rangeOfComposedCharacterSequencesForRange:r];
            if (r.location < cursor) return;
            characters(NSMakeRange(cursor, r.location-cursor));
            // A partially selected word stays split so mode changes never expand the selection.
            if ([selected intersectsIndexesInRange:r] && ![selected containsIndexesInRange:r]) characters(r);
            else add(r);
            cursor = NSMaxRange(r);
        }];
    }
    characters(NSMakeRange(cursor,_source.length-cursor));
}
- (void)splitSelection {
    if (_dragging || _resizing || !_ranges.count) return;
    NSMutableIndexSet *selection = [NSMutableIndexSet indexSet];
    [_picked enumerateIndexesUsingBlock:^(NSUInteger i, __unused BOOL *stop) {
        [selection addIndexesInRange:self->_ranges[i].rangeValue];
    }];
    NSUInteger first = NSNotFound;
    for (NSIndexPath *path in _words.indexPathsForVisibleItems) first = MIN(first,(NSUInteger)path.item);
    NSUInteger anchor = first < _ranges.count ? _ranges[first].rangeValue.location : 0;
    _characters = !_characters;
    [self rebuildWordRanges:selection];
    UIButtonConfiguration *mode = _split.configuration;
    mode.title = _characters ? @"分词" : @"逐字";
    _split.configuration = mode;
    _split.accessibilityLabel = _characters ? @"按词选择" : @"逐字选择";
    [_words reloadData];
    [_words layoutIfNeeded];
    if (_ranges.count) {
        NSUInteger index = 0;
        while (index+1 < _ranges.count && NSMaxRange(_ranges[index].rangeValue) <= anchor) index++;
        [_words scrollToItemAtIndexPath:[NSIndexPath indexPathForItem:index inSection:0] atScrollPosition:UICollectionViewScrollPositionTop animated:NO];
    }
    [self refresh];
}
- (void)shareSelection {
    NSString *text = self.selection;
    if (!text.length || ![self canUseOCR]) return;
    [self shareItem:text fromButton:_shareSelection];
}
- (void)offerPictures:(NSArray<UIImage *> *)pictures texts:(NSArray<NSString *> *)texts {
    if (!pictures.count || pictures.count != texts.count) return;
    _pictures = pictures.copy; _captions = texts.copy; _pictureIndex = 0;
    [self showPicture:0];
}
- (void)pasteItemProviders:(NSArray<NSItemProvider *> *)providers {
    if (!_source || _sheetView || _copyBar || _photoLayer || _exportingPhoto || ![self canUseOCR]) return;
    NSItemProvider *provider = nil;
    for (NSItemProvider *item in providers) {
        if (![item canLoadObjectOfClass:UIImage.class]) continue;
        provider = item;
        break;
    }
    if (!provider) { [self showNotice:@"没有可用的图片" success:NO]; return; }
    [_fullTask cancel];
    NSProgress *task = [NSProgress progressWithTotalUnitCount:1]; _fullTask = task;
    UILabel *title = (UILabel *)[(UIStackView *)_stack.arrangedSubviews.firstObject arrangedSubviews].firstObject;
    title.text = @"识别中…";
    __weak typeof(self) weak = self;
    [provider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, __unused NSError *error){
        UIImage *photo = [(id)object isKindOfClass:UIImage.class] ? (UIImage *)object : nil;
        UIImage *ocrFrame = SSStaticOCRFrame(photo);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
            NSString *text = photo ? SSReadFullImage(ocrFrame ?: photo,task) : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                SS17Panel *panel = weak;
                if (!panel || panel->_fullTask != task || task.cancelled) return;
                panel->_fullTask = nil;
                if (![panel canUseOCR] || panel->_sheetView) { title.text = @"已取消识别"; return; }
                if (!photo || !ocrFrame || photo.size.width <= 0 || photo.size.height <= 0) {
                    title.text = @"无法读取图片或动画帧"; return;
                }
                NSMutableArray *images = panel->_pictures.mutableCopy ?: [NSMutableArray array];
                NSMutableArray *texts = panel->_captions.mutableCopy ?: [NSMutableArray array];
                if (panel->_hasFullImage) { [images removeObjectAtIndex:0]; [texts removeObjectAtIndex:0]; }
                [images insertObject:ocrFrame atIndex:0]; [texts insertObject:text ?: @"" atIndex:0];
                panel->_hasFullImage = YES;
                [panel offerPictures:images texts:texts];
                if (!text) [panel showNotice:@"识字失败，图片仍可保存或分享" success:NO];
            });
        });
    }];
}
- (void)scanQR:(NSString *)value {
    if (![self canUseOCR]) return;
    if (value.length) {
        [self showText:value codes:@[] isCode:YES];
        [self toggleAll];
        return;
    }
    if (_webQR && !_qrSource) { [_qrTask cancel]; _qrTask = nil; _webQR(); return; }
    [self detectQRInImage:_qrSource];
}
- (void)receiveWebQR:(UIImage *)image error:(NSString *)error {
    if (!self.window || ![self canUseOCR] || _photoLayer || _sheetView) return;
    if (error) [self showNotice:error success:NO];
    else [self detectQRInImage:image];
}
- (void)detectQRInImage:(UIImage *)image {
    UIImage *frame=SSStaticOCRFrame(image);
    if(!frame.CGImage){[self showNotice:@"请先粘贴或打开可解码的图片" success:NO];return;}
    if (![self canUseOCR]) return;
    [_qrTask cancel];
    VNDetectBarcodesRequest *task = [VNDetectBarcodesRequest new];
    task.symbologies = @[VNBarcodeSymbologyQR]; _qrTask = task;
    __weak typeof(self) weak = self;
    UIControl *layer = _photoLayer;
    BOOL inOverview = _surface.hidden;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{ @autoreleasepool {
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:frame.CGImage options:@{}];
        BOOL ok = [handler performRequests:@[task] error:NULL];
        NSMutableOrderedSet *found = [NSMutableOrderedSet orderedSet];
        for (VNBarcodeObservation *ob in task.results) if (ob.payloadStringValue.length) [found addObject:ob.payloadStringValue];
        dispatch_async(dispatch_get_main_queue(), ^{
            SS17Panel *p = weak;
            if (!p || p->_qrTask != task) return;
            p->_qrTask = nil;
            if (![p canUseOCR] || !p.window || layer != p->_photoLayer || inOverview != p->_surface.hidden || (layer && ![p isCurrentPhoto:image])) return;
            if (!found.count) { [p showNotice:ok ? @"未识别到二维码" : @"识别失败，请重试" success:NO]; return; }
            if (found.count == 1) { [p scanQR:found.firstObject]; return; }
            UIViewController *vc = SSPhotoPresenter(p.window);
            if (!vc) { [p showNotice:@"请关闭弹窗后重试" success:NO]; return; }
            UIAlertController *list = [UIAlertController alertControllerWithTitle:@"选择二维码" message:nil preferredStyle:UIAlertControllerStyleAlert];
            for (NSString *code in found) [list addAction:[UIAlertAction actionWithTitle:code style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a){ [weak scanQR:code]; }]];
            [list addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [vc presentViewController:list animated:YES completion:nil];
        });
    }});
}
- (void)presentScan:(UIImage *)screen region:(CGRect)region text:(NSString *)text codes:(NSArray<NSString *> *)codes
              lines:(NSArray<SS17ScanLine *> *)lines pictures:(NSArray<UIImage *> *)pictures captions:(NSArray<NSString *> *)captions {
    if ((!screen && (CGRectIsNull(region) || (!lines.count && !_webQR))) || ![self canUseOCR]) { [self removeFromSuperview]; return; }
    _pageText = text.copy; _pageCodes = codes.copy;
    BOOL partial = !CGRectIsNull(region);
    _qrSource = screen;
    self.visiblePage = partial ? nil : screen;
    NSMutableArray *images = [NSMutableArray array], *texts = [NSMutableArray array];
    if (pictures.count == captions.count) {
        [images addObjectsFromArray:pictures]; [texts addObjectsFromArray:captions];
    }
    if (!partial) { [images addObject:screen]; [texts addObject:text ?: @""]; }
    _pictures = images.copy; _captions = texts.copy; _pictureIndex = 0;
    self.aiPhoto = !partial && pictures.count == 1 && pictures.firstObject.size.width * pictures.firstObject.scale == screen.size.width * screen.scale && pictures.firstObject.size.height * pictures.firstObject.scale == screen.size.height * screen.scale ? pictures.firstObject : nil;

    _overview = [[UIControl alloc] initWithFrame:self.bounds];
    _overview.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_overview addTarget:self action:@selector(tapShade) forControlEvents:UIControlEventTouchUpInside];
    [self insertSubview:_overview belowSubview:_surface];
    UIImageView *frozen = [[UIImageView alloc] initWithImage:screen];
    frozen.frame = partial ? region : _overview.bounds;
    frozen.autoresizingMask = _overview.autoresizingMask;
    if (partial && screen) _overview.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:.28];
    [_overview addSubview:frozen];
    _scanLines = lines.copy;
    _scanDim = [CAShapeLayer layer];
    _scanDim.fillRule = kCAFillRuleEvenOdd;
    _scanDim.fillColor = [UIColor.blackColor colorWithAlphaComponent:.28].CGColor;
    [frozen.layer addSublayer:_scanDim];
    [self updateHighlights];

    __weak typeof(self) weak = self;
    if (_scanLines.count) {
        _inlineSelection = [[SS17ScanSelection alloc] initWithFrame:frozen.frame screenshot:screen rows:_scanLines];
        _inlineSelection.allowsTranslation = YES;
        _inlineSelection.onCommand = ^(SS17TextCommand command, NSString *text, UIButton *source) {
            [weak runInlineCommand:command text:text button:source];
        };
        _inlineSelection.dragCommitted = ^(NSString *value){ [weak finishDragCopy:value]; };
        [_overview addSubview:_inlineSelection];
    }
    UIButton *words = Button(@"分词文本", ^{
        SS17Panel *panel = weak;
        if (![panel canUseOCR]) return;
        NSString *selected = [panel->_inlineSelection selectedText];
        if (selected.length) {
            [panel showText:selected codes:@[] isCode:NO]; [panel toggleAll];
        } else [panel showPageText];
    });
    UIButton *photo = Button(@"图片", ^{ [weak previewCurrentPicture]; });
    UIButton *qrButton = Button(@"识别二维码", ^{ [weak scanQR:nil]; });
    for (UIButton *button in @[words,photo,qrButton]) {
        UIButtonConfiguration *cfg = [UIButtonConfiguration plainButtonConfiguration];
        cfg.title = button.currentTitle;
        cfg.image = [UIImage systemImageNamed:button == qrButton ? @"qrcode.viewfinder" : (button == words ? @"textformat" : @"photo.fill")];
        cfg.imagePadding = 6; cfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        cfg.baseForegroundColor = UIColor.labelColor;
        cfg.baseBackgroundColor = UIColor.clearColor;
        cfg.contentInsets = NSDirectionalEdgeInsetsMake(9,8,9,8);
        button.configuration = cfg;
        button.titleLabel.adjustsFontSizeToFitWidth = YES;
        button.titleLabel.minimumScaleFactor = .75;
    }
    NSArray *tools = partial ? (text.length ? @[words,qrButton] : @[qrButton]) : @[words,photo,qrButton];
    if (!partial && self.douyinPlayback && [NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqual:@"com.ss.iphone.ugc.aweme"]) {
        UIButton *video = [UIButton buttonWithType:UIButtonTypeSystem];
        video.configuration = words.configuration.copy;
        __weak UIButton *anchor = video;
        __weak id original = SSDYSource(self.window);
        [video addAction:[UIAction actionWithHandler:^(__unused UIAction *action){
            [weak saveDouyinSource:original button:anchor];
        }] forControlEvents:UIControlEventTouchUpInside];
        tools = @[words,video,photo,qrButton];
        NSArray *labels = @[@"分词",@"无水印保存",@"图片",@"扫码"];
        NSUInteger index = 0;
        for (UIButton *tool in tools) {
            UIButtonConfiguration *style = tool.configuration;
            style.image = nil; style.title = labels[index++];
            tool.configuration = style;
        }
    }
    if (!partial && [SSOptions()[@"translationButtons"] boolValue]) {
        UIButton *full = Button(@"全屏翻译", ^{ [weak startFullTranslation]; });
        full.configuration = [UIButtonConfiguration plainButtonConfiguration];
        tools = [tools arrayByAddingObject:full];
        for (UIButton *button in tools) {
            UIButtonConfiguration *cfg = button.configuration;
            cfg.image = nil;
            if (button==full) cfg.title=@"全屏翻译";
            if (button==qrButton) cfg.title=@"扫码";
            button.configuration = cfg;
        }
    }
    for (UIButton *tool in tools) {
        UIButtonConfiguration *style = tool.configuration;
        style.titleLineBreakMode = NSLineBreakByClipping;
        style.imagePadding = 4;
        style.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:16];
        style.contentInsets = NSDirectionalEdgeInsetsMake(0,5,0,5);
        style.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *attributes) {
            NSMutableDictionary *result = attributes.mutableCopy;
            result[NSFontAttributeName] = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
            return result;
        };
        tool.configuration = style;
        tool.titleLabel.numberOfLines = 1;
        tool.titleLabel.adjustsFontSizeToFitWidth = YES;
        tool.titleLabel.minimumScaleFactor = .72;
        [tool.widthAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    }
    UIStackView *capsule = Row(tools);
    capsule.spacing = 0;
    capsule.alignment = UIStackViewAlignmentFill;
    capsule.distribution = UIStackViewDistributionFillProportionally;
    capsule.layoutMarginsRelativeArrangement = YES;
    capsule.layoutMargins = UIEdgeInsetsMake(0,10,0,10);
    capsule.insetsLayoutMarginsFromSafeArea = NO;
    _quickBar = capsule; _quickBar.translatesAutoresizingMaskIntoConstraints = NO;
    SS17GlassBackdrop(_quickBar,24);
    [_overview addSubview:_quickBar];
    _photoShortcut = SSHeaderButton(@"预览图片",@"photo.on.rectangle",^{ [weak previewCurrentPicture]; });
    _photoShortcut.translatesAutoresizingMaskIntoConstraints = NO;
    _photoShortcut.tintColor = UIColor.whiteColor;
    _photoShortcut.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:.48];
    _photoShortcut.layer.cornerRadius = 20; [_overview addSubview:_photoShortcut];
    _inlineSelection.edgeAccessory = _photoShortcut;
    UILayoutGuide *safe = _overview.safeAreaLayoutGuide;
    NSLayoutConstraint *ideal = [_quickBar.widthAnchor constraintEqualToConstant:tools.count >= 3 ? 358 : (tools.count == 2 ? 264 : 154)];
    ideal.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        ideal,
        [_quickBar.heightAnchor constraintEqualToConstant:48],
        [_quickBar.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [_quickBar.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-36],
        [_quickBar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-10],
        [_photoShortcut.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-10],
        [_photoShortcut.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [_photoShortcut.heightAnchor constraintEqualToConstant:40]]];
    [self showOverview];
}
- (void)updateHighlights {
    CGRect bounds = _scanDim.superlayer.bounds;
    if (!_scanDim || CGRectIsEmpty(bounds) || CGRectEqualToRect(_scanDim.frame,bounds)) return;
    UIBezierPath *mask = [UIBezierPath bezierPathWithRect:bounds];
    for (SS17ScanLine *line in _scanLines) {
        CGRect r = CGRectApplyAffineTransform(line.box,CGAffineTransformMakeScale(bounds.size.width,bounds.size.height));
        r = CGRectIntersection(bounds,CGRectInset(r,-2,-1));
        if (!CGRectIsEmpty(r)) [mask appendPath:[UIBezierPath bezierPathWithRoundedRect:r cornerRadius:3]];
    }
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    _scanDim.frame = bounds; _scanDim.path = mask.CGPath;
    [CATransaction commit];
}
- (void)previewCurrentPicture { [self showPicture:_pictureIndex]; }
- (void)aiDragPhoto:(UILongPressGestureRecognizer *)gesture {
    UIImageView *view = (UIImageView *)gesture.view;
    if (![view isKindOfClass:UIImageView.class] || !self.aiPhoto || view.image != self.aiPhoto || ![self isCurrentPhoto:view.image]) return;
    if (gesture.state == UIGestureRecognizerStateBegan) _dragTray = [SSDragTray begin:gesture image:YES];
    NSString *action = [_dragTray move:gesture];
    if (gesture.state < UIGestureRecognizerStateEnded) return;
    _dragTray = nil;
    if (!action || ![self isCurrentPhoto:view.image]) return;
    [self runDragAction:action text:@"" photo:view.image];
}
- (void)showOverview {
    if (!_overview) { [self showPageText]; return; }
    [_previewTask cancel]; _previewTask = nil; _readPreview = nil;
    if (!_surface.hidden && _pageSheet && _words.superview) {
        _pageExpanded = _sheetView ? _translationWasExpanded : _expanded;
        _pageOffset = _words.contentOffset;
    }
    [self interruptSnap]; [self closeSearchConfirmation];
    [_fullTask cancel]; _fullTask = nil;
    [_dragScroll invalidate]; _dragScroll = nil; _dragging = NO; _resizing = NO;
    _dragFeedback = nil; _beforeDrag = nil;
    _selectionGesture = nil;
    [_photoLayer removeFromSuperview]; _photoLayer = nil; _photoMore = nil;
    [_inlineSelection clearSelection]; _inlineSelection.hidden = NO;
    _surface.hidden = YES; _quickBar.hidden = NO; _photoShortcut.hidden = !_pictures.count;
    self.pasteConfiguration = nil;
    [self setSheetExpanded:NO animated:NO];
}
- (void)closePhoto {
    if (!_exportingPhoto) [self showOverview];
}
- (void)showNotice:(NSString *)text success:(BOOL)success {
    if (![self canUseOCR]) return;
    [_notice removeFromSuperview];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:success ? @"checkmark.circle.fill" : @"exclamationmark.circle.fill"]];
    icon.tintColor = success ? UIColor.systemBlueColor : UIColor.systemOrangeColor;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    UILabel *message = Label(text); message.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    message.textAlignment = NSTextAlignmentCenter;
    UIStackView *card = Row(@[icon,message]); card.axis = UILayoutConstraintAxisVertical;
    card.layoutMarginsRelativeArrangement = YES; card.layoutMargins = UIEdgeInsetsMake(18,26,18,26);
    card.backgroundColor = UIColor.systemBackgroundColor; card.layer.cornerRadius = 14;
    card.userInteractionEnabled = NO; card.translatesAutoresizingMaskIntoConstraints = NO;
    _notice = card; [self addSubview:card];
    [NSLayoutConstraint activateConstraints:@[[icon.widthAnchor constraintEqualToConstant:34],[icon.heightAnchor constraintEqualToConstant:34],
        [card.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],[card.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [card.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-48]]];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,text);
    __weak typeof(self) weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1300*NSEC_PER_MSEC),dispatch_get_main_queue(), ^{
        SS17Panel *panel = weak;
        if (panel && panel->_notice == card) { [card removeFromSuperview]; panel->_notice = nil; }
    });
}

- (BOOL)suspendPhotoExport {
    if (!_exportingPhoto && !_resumeExport) return NO;
    self.hidden = YES;
    _resumeExport = YES;
    return YES;
}
- (void)resumePhotoExportIfNeeded {
    if (!_resumeExport || _exportingPhoto || ![self canUseOCR]) return;
    _resumeExport = NO;
    self.hidden = NO;
    if (_exportNotice.length) [self showNotice:_exportNotice success:_exportSucceeded];
    _exportNotice = nil;
}
- (void)finishPhoto:(UIImage *)photo saved:(BOOL)saved error:(NSString *)message {
    _exportingPhoto = NO;
    _photoLayer.userInteractionEnabled = YES;
    if (!self.superview) return;
    if (saved) {
        if (!_savedPhotos) _savedPhotos = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
        [_savedPhotos addObject:photo];
        [self showOverview];
    }
    // The permission alert may still own focus when Photos calls us back.
    _exportSucceeded = saved;
    _exportNotice = saved ? @"已保存到图库" : message;
    _resumeExport = YES;
    [self resumePhotoExportIfNeeded];
}
- (BOOL)isCurrentPhoto:(UIImage *)photo {
    return photo && [self canUseOCR] && !self.hidden && !_exportingPhoto && !_copyBar &&
        _photoLayer.superview == self && !_photoLayer.hidden && _pictureIndex < _pictures.count &&
        _pictures[_pictureIndex] == photo;
}
- (void)stopPreviewRead {
    if (!_previewTask) return;
    [_previewTask cancel]; _previewTask = nil;
    [self updateCropControls];
}
- (void)presentationControllerDidDismiss:(UIPresentationController *)controller {
    if (_photoShare && controller.presentedViewController == _photoShare && _shareDismissed) {
        // Prefer the activity result if UIKit also reports an interactive dismissal.
        dispatch_async(dispatch_get_main_queue(),_shareDismissed);
    }
}
static UIViewController *SSPhotoPresenter(UIWindow *window) {
    UIViewController *vc = window.rootViewController;
    for (NSUInteger i=0; vc && i<24; i++) {
        if (vc.isBeingDismissed || vc.isBeingPresented || [vc isKindOfClass:UIAlertController.class] ||
            [vc isKindOfClass:UIActivityViewController.class]) return nil;
        UIViewController *next = vc.presentedViewController;
        if (!next && [vc isKindOfClass:UINavigationController.class]) next = [(UINavigationController *)vc visibleViewController];
        if (!next && [vc isKindOfClass:UITabBarController.class]) next = [(UITabBarController *)vc selectedViewController];
        if (!next || next == vc) return vc.viewIfLoaded.window == window ? vc : nil;
        vc = next;
    }
    return nil;
}
- (void)sharePhoto:(UIImage *)photo {
    if (![self isCurrentPhoto:photo]) return;
    UIWindow *window = self.window;
    UIViewController *vc = SSPhotoPresenter(window);
    if (!vc) {
        [self showNotice:@"暂时无法打开分享" success:NO]; return;
    }
    [self stopPreviewRead];
    UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[photo] applicationActivities:nil];
    sheet.popoverPresentationController.sourceView = vc.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(vc.view.bounds),CGRectGetMidY(vc.view.bounds),1,1);
    void (^finishExport)(void) = SSBeginPhotoExport(window.windowScene);
    _exportingPhoto = YES;
    self.hidden = YES;
    __weak typeof(self) weak = self;
    __block BOOL ended = NO;
    void (^finish)(BOOL,NSString *) = ^(BOOL saved, NSString *message) {
        if (ended) return;
        ended = YES;
        finishExport();
        SS17Panel *panel = weak;
        if (!panel) return;
        panel->_shareDismissed = nil; panel->_photoShare = nil;
        if (!panel.superview) return;
        [panel finishPhoto:photo saved:saved error:message];
    };
    sheet.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, __unused NSArray *items, NSError *error) {
        BOOL saved = completed && !error && [type isEqualToString:UIActivityTypeSaveToCameraRoll];
        dispatch_async(dispatch_get_main_queue(), ^{ finish(saved,error ? @"操作失败，请重试" : nil); });
    };
    _photoShare = sheet;
    _shareDismissed = ^{ finish(NO,nil); };
    [vc presentViewController:sheet animated:YES completion:nil];
    if (!sheet.presentationController.delegate) sheet.presentationController.delegate = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,400*NSEC_PER_MSEC),dispatch_get_main_queue(), ^{
        if (!ended && !sheet.presentingViewController && !sheet.viewIfLoaded.window) finish(NO,@"暂时无法打开分享");
    });
}
- (void)savePhoto:(UIImage *)photo button:(UIButton *)button {
    if (![self isCurrentPhoto:photo] || !button.enabled || [_savedPhotos containsObject:photo] ||
        ![button isDescendantOfView:_photoLayer]) return;
    [self stopPreviewRead];
    NSString *purpose = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSPhotoLibraryAddUsageDescription"];
    if (![purpose isKindOfClass:NSString.class] || !purpose.length) { [self sharePhoto:photo]; return; }
    PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly];
    if (status == PHAuthorizationStatusDenied || status == PHAuthorizationStatusRestricted) { [self sharePhoto:photo]; return; }
    _exportingPhoto = YES; button.enabled = NO;
    _photoLayer.userInteractionEnabled = NO;
    UIButtonConfiguration *busy = button.configuration;
    busy.showsActivityIndicator = YES; busy.title = @"保存中"; button.configuration = busy;
    void (^finishExport)(void) = SSBeginPhotoExport(self.window.windowScene);
    __weak typeof(self) weak = self;
    void (^done)(BOOL,NSString *) = ^(BOOL saved, NSString *failure) {
        finishExport();
        if (!saved) {
            UIButtonConfiguration *normal = button.configuration;
            normal.showsActivityIndicator = NO; normal.title = @"重试"; button.configuration = normal;
            button.enabled = YES;
        }
        [weak finishPhoto:photo saved:saved error:failure];
    };
    void (^write)(PHAuthorizationStatus) = ^(PHAuthorizationStatus permission) {
        SS17Panel *owner = weak;
        if (!owner.window || owner->_pictureIndex >= owner->_pictures.count || owner->_pictures[owner->_pictureIndex] != photo) {
            done(NO,nil); return;
        }
        if (permission != PHAuthorizationStatusAuthorized && permission != PHAuthorizationStatusLimited) {
            done(NO,@"未授权，可通过分享保存"); return;
        }
        __block BOOL requested = NO;
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            requested = [PHAssetChangeRequest creationRequestForAssetFromImage:photo] != nil;
        } completionHandler:^(BOOL saved, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{ done(requested && saved && !error,@"保存失败，请重试"); });
        }];
    };
    if (status == PHAuthorizationStatusNotDetermined) {
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus result) {
            dispatch_async(dispatch_get_main_queue(), ^{ write(result); });
        }];
    } else write(status);
}

- (NSString *)photoName:(UIImage *)image {
    if (image == _visiblePage) return @"整页截图";
    if (image == _manualCrop) return @"框选图片";
    if (_hasFullImage && image == _pictures.firstObject) return @"粘贴整图";
    return @"识别图片";
}
- (void)swipePhoto:(UISwipeGestureRecognizer *)gesture {
    if (gesture.direction == UISwipeGestureRecognizerDirectionLeft) [self showPicture:_pictureIndex+1];
    else if (_pictureIndex) [self showPicture:_pictureIndex-1];
}
- (void)readPreview:(UIImage *)photo {
    if (_previewTask || _exportingPhoto || !_photoLayer || ![self canUseOCR] ||
        _pictureIndex >= _pictures.count || _pictures[_pictureIndex] != photo) return;
    if (photo == _manualCrop && _cropTask) return;
    NSUInteger index = _pictureIndex;
    NSProgress *work = [NSProgress progressWithTotalUnitCount:1];
    _previewTask = work;
    [self updateCropControls];
    __weak typeof(self) weak = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{ @autoreleasepool {
        NSString *value = SSReadFullImage(photo,work);
        dispatch_async(dispatch_get_main_queue(), ^{
            SS17Panel *panel = weak;
            if (!panel || work.cancelled || panel->_previewTask != work) return;
            panel->_previewTask = nil;
            if (!panel->_photoLayer || index >= panel->_pictures.count || panel->_pictureIndex != index || panel->_pictures[index] != photo) return;
            if (![panel canUseOCR] || panel->_exportingPhoto) { [panel updateCropControls]; return; }
            if (![value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
                [panel updateCropControls];
                [panel showNotice:value ? @"未识别到文字" : @"识别失败，可重试或框选" success:NO];
                return;
            }
            NSMutableArray *captions = panel->_captions.mutableCopy;
            captions[index] = value; panel->_captions = captions.copy;
            if (photo == panel->_manualCrop) panel->_cropFailed = NO;
            [panel showText:value codes:photo == panel.visiblePage ? panel->_pageCodes : @[] isCode:NO];
        });
    }});
}
- (void)showPicture:(NSUInteger)index {
    if (index >= _pictures.count || _exportingPhoto || ![self canUseOCR]) return;
    [self showOverview];
    self.pasteConfiguration = nil;
    _pictureIndex = index;
    _inlineSelection.hidden = YES;
    UIImage *photo = _pictures[index];
    _quickBar.hidden = _photoShortcut.hidden = YES;
    _photoLayer = [[UIControl alloc] initWithFrame:self.bounds];
    _photoLayer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _photoLayer.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:.25];
    [_photoLayer addTarget:self action:@selector(closePhoto) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_photoLayer];
    _photoLayer.accessibilityViewIsModal = YES;
    __weak typeof(self) weak = self;
    UIButton *exit = SSHeaderButton(@"关闭预览",@"xmark.circle.fill", ^{ [weak closePhoto]; });
    exit.tintColor = UIColor.whiteColor;
    UILabel *title = Label([NSString stringWithFormat:@"%@   %lu / %lu",[self photoName:photo],(unsigned long)index+1,(unsigned long)_pictures.count]);
    title.textColor = UIColor.whiteColor; title.numberOfLines = 1;
    title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    UIButton *scan = Button(@"识别二维码", ^{ if ([weak isCurrentPhoto:photo]) [weak detectQRInImage:photo]; });
    scan.configuration = [UIButtonConfiguration tintedButtonConfiguration];
    [scan setTitle:@"识别二维码" forState:UIControlStateNormal];
    scan.tintColor = UIColor.whiteColor;
    [title setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *header = Row(@[title,scan,exit]);
    header.translatesAutoresizingMaskIntoConstraints = NO; [_photoLayer addSubview:header];
    UIImageView *preview = [[UIImageView alloc] initWithImage:photo];
    preview.contentMode = UIViewContentModeScaleAspectFit; preview.clipsToBounds = YES;
    preview.layer.cornerRadius = 14; preview.layer.cornerCurve = kCACornerCurveContinuous;
    preview.userInteractionEnabled = YES; preview.isAccessibilityElement = YES;
    preview.accessibilityLabel = title.text;
    if (self.aiPhoto==photo) [preview addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(aiDragPhoto:)]];
    preview.translatesAutoresizingMaskIntoConstraints = NO; [_photoLayer addSubview:preview];
    if (_pictures.count > 1) {
        for (NSNumber *direction in @[@(UISwipeGestureRecognizerDirectionLeft),@(UISwipeGestureRecognizerDirectionRight)]) {
            UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipePhoto:)];
            swipe.direction = direction.unsignedIntegerValue;
            [_photoLayer addGestureRecognizer:swipe];
        }
    }
    UIButton *copy = SSTool(@"复制",@"doc.on.doc",^{
        SS17Panel *panel = weak;
        if (![panel isCurrentPhoto:photo]) return;
        NSData *png = UIImagePNGRepresentation(photo);
        if (!png) { [panel showNotice:@"复制失败" success:NO]; return; }
        [UIPasteboard.generalPasteboard setItems:@[@{@"public.png":png}] options:@{UIPasteboardOptionLocalOnly:@YES}];
        [panel showNotice:@"已复制图片" success:YES];
    });
    UIButton *edit = SSTool(@"编辑",@"crop",^{ if ([weak isCurrentPhoto:photo]) [weak editImage:photo]; });
    UIButton *read = SSTool(@"识字",@"text.viewfinder",^{
        SS17Panel *panel = weak;
        if (![panel canUseOCR] || !panel->_photoLayer || panel->_pictureIndex != index ||
            index >= panel->_pictures.count || panel->_pictures[index] != photo) return;
        NSString *text = panel->_captions[index];
        if (!text.length) { [panel readPreview:photo]; return; }
        [panel showText:text codes:photo == panel.visiblePage ? panel->_pageCodes : @[] isCode:NO];
    });
    _readPreview = read;
    BOOL saved = [_savedPhotos containsObject:photo];
    UIButton *save = SSTool(saved ? @"已保存" : @"保存",saved ? @"checkmark.circle" : @"square.and.arrow.down",^{});
    save.tintColor = UIColor.systemBlueColor; save.enabled = !saved;
    [save addAction:[UIAction actionWithHandler:^(UIAction *action){ [weak savePhoto:photo button:action.sender]; }] forControlEvents:UIControlEventTouchUpInside];
    UIButton *share = SSTool(@"分享",@"square.and.arrow.up",^{ [weak sharePhoto:photo]; });
    UIButton *more = SSTool(@"更多",@"ellipsis",^{}); more.showsMenuAsPrimaryAction = YES;
    NSMutableArray *photoTools = [@[read,copy,edit,save,share,more] mutableCopy];
    UIStackView *tools = Row(photoTools);
    tools.distribution = UIStackViewDistributionFillEqually; tools.spacing = 0;
    SS17GlassBackdrop(tools,14); tools.layer.cornerRadius = 14;
    tools.translatesAutoresizingMaskIntoConstraints = NO; [_photoLayer addSubview:tools];
    _photoMore = more; [self updateCropControls];
    UILayoutGuide *safe = _photoLayer.safeAreaLayoutGuide;
    UILayoutGuide *group = [UILayoutGuide new]; [_photoLayer addLayoutGuide:group];
    CGFloat ratio = photo.size.width / MAX(photo.size.height,1);
    NSLayoutConstraint *wide = [preview.widthAnchor constraintEqualToAnchor:safe.widthAnchor multiplier:.85];
    wide.priority = 800;
    NSLayoutConstraint *barWidth = [tools.widthAnchor constraintEqualToAnchor:safe.widthAnchor multiplier:.9];
    barWidth.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        [group.topAnchor constraintEqualToAnchor:header.topAnchor],[group.bottomAnchor constraintEqualToAnchor:tools.bottomAnchor],
        [group.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],[group.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [group.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],[group.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:8],
        [header.leadingAnchor constraintEqualToAnchor:tools.leadingAnchor constant:8],[header.trailingAnchor constraintEqualToAnchor:tools.trailingAnchor],
        [preview.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],[preview.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:6],
        [preview.widthAnchor constraintEqualToAnchor:preview.heightAnchor multiplier:ratio],wide,
        [preview.widthAnchor constraintLessThanOrEqualToAnchor:tools.widthAnchor],
        [tools.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],barWidth,[tools.widthAnchor constraintLessThanOrEqualToConstant:480],
        [tools.topAnchor constraintEqualToAnchor:preview.bottomAnchor constant:12]]];
}

- (void)updateCropControls {
    if (!_photoMore || _pictureIndex >= _pictures.count) return;
    NSUInteger index = _pictureIndex;
    UIImage *photo = _pictures[index];
    BOOL working = _previewTask != nil || (photo == _manualCrop && _cropTask != nil);
    _readPreview.enabled = !working;
    UIButtonConfiguration *readConfig = _readPreview.configuration;
    readConfig.showsActivityIndicator = working;
    _readPreview.configuration = readConfig;
    BOOL retry = photo == _manualCrop && _cropFailed;
    BOOL hasText = _captions[index].length > 0;
    __weak typeof(self) weak = self;
    NSMutableArray<UIMenuElement *> *menu = [NSMutableArray array];
    if (_pictures.count > 1) {
        NSMutableArray *choices = [NSMutableArray array];
        for (NSUInteger i=0; i<_pictures.count; i++) {
            UIAction *pick = [UIAction actionWithTitle:[self photoName:_pictures[i]] image:[UIImage systemImageNamed:@"photo"] identifier:nil handler:^(__unused UIAction *action) {
                [weak showPicture:i];
            }];
            pick.state = i == index ? UIMenuElementStateOn : UIMenuElementStateOff;
            [choices addObject:pick];
        }
        [menu addObject:[UIMenu menuWithTitle:@"切换图片" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:choices]];
    }
    NSString *name = working ? @"识别中…" : (retry ? @"重试识别" : (hasText ? @"重新识别图片" : @"识别图中文字"));
    UIAction *words = [UIAction actionWithTitle:name image:[UIImage systemImageNamed:@"text.viewfinder"] identifier:nil handler:^(__unused UIAction *action) {
        SS17Panel *panel = weak;
        if (![panel isCurrentPhoto:photo] || panel->_pictureIndex != index) return;
        [panel readPreview:photo];
    }];
    if (working) words.attributes = UIMenuElementAttributesDisabled;
    [menu addObject:words];
    NSString *photoTitle = @"图片翻译";
    UIAction *translate = [UIAction actionWithTitle:photoTitle image:[UIImage systemImageNamed:@"character.book.closed"] identifier:nil handler:^(__unused UIAction *action) {
        SS17Panel *panel = weak;
        if (![panel isCurrentPhoto:photo] || panel->_pictureIndex != index) return;
        NSString *value = panel->_captions[index];
        [panel showText:value codes:@[] isCode:NO];
        [panel chooseTranslation:value];
    }];
    if (!hasText || working) translate.attributes = UIMenuElementAttributesDisabled;
    [menu addObject:translate];
    [menu addObject:[UIAction actionWithTitle:@"整页文字" image:[UIImage systemImageNamed:@"doc.text"] identifier:nil handler:^(__unused UIAction *action){ [weak showPageText]; }]];
    _photoMore.menu = [UIMenu menuWithChildren:menu];
}
- (void)choosePicture { [self editImage:_visiblePage]; }
- (void)editImage:(UIImage *)image {
    if (!image || ![self canUseOCR] || _exportingPhoto) return;
    BOOL fromPreview = _photoLayer != nil;
    NSUInteger index = _pictureIndex;
    [self header:@"框选图片"];
    [self setSheetExpanded:YES animated:NO];
    UIImageView *canvas = [[UIImageView alloc] initWithImage:image];
    canvas.contentMode = UIViewContentModeScaleAspectFit;
    canvas.userInteractionEnabled = YES; canvas.clipsToBounds = YES;
    [canvas setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisVertical];
    [canvas setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIPanGestureRecognizer *crop = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drawCrop:)];
    crop.maximumNumberOfTouches = 1; [canvas addGestureRecognizer:crop];
    _cropBox = [UIView new]; _cropBox.userInteractionEnabled = NO;
    _cropBox.layer.borderColor = UIColor.systemBlueColor.CGColor;
    _cropBox.layer.borderWidth = 2;
    _cropBox.backgroundColor = [UIColor.systemBlueColor colorWithAlphaComponent:.14];
    [canvas addSubview:_cropBox];
    [_stack addArrangedSubview:canvas];
    __weak typeof(self) weak = self;
    [_stack addArrangedSubview:Button(fromPreview ? @"返回预览" : @"返回文字", ^{
        if (fromPreview) [weak showPicture:index]; else [weak showPageText];
    })];
}
- (void)drawCrop:(UIPanGestureRecognizer *)pan {
    UIImageView *canvas = (UIImageView *)pan.view;
    UIImage *original = canvas.image;
    CGSize size = original.size;
    if (!size.width || !size.height || _resizing) return;
    if (pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed) {
        _cropBox.frame = CGRectZero; return;
    }
    CGFloat k = MIN(canvas.bounds.size.width/size.width,canvas.bounds.size.height/size.height);
    if (k <= 0) return;
    CGRect fit = CGRectMake(CGRectGetMidX(canvas.bounds)-size.width*k/2,CGRectGetMidY(canvas.bounds)-size.height*k/2,size.width*k,size.height*k);
    CGPoint p = [pan locationInView:canvas];
    if (pan.state == UIGestureRecognizerStateBegan) {
        CGPoint d = [pan translationInView:canvas];
        _cropStart = CGPointMake(p.x-d.x,p.y-d.y);
    }
    CGRect r = CGRectIntersection(fit,CGRectStandardize(CGRectMake(_cropStart.x,_cropStart.y,p.x-_cropStart.x,p.y-_cropStart.y)));
    _cropBox.frame = CGRectIsEmpty(r) ? CGRectZero : r;
    if (pan.state != UIGestureRecognizerStateEnded || ![self canUseOCR]) return;
    if (CGRectIsEmpty(r) || MIN(r.size.width,r.size.height)<12) { _cropBox.frame = CGRectZero; return; }
    CGFloat factor = original.scale/k;
    CGRect px = CGRectIntegral(CGRectApplyAffineTransform(CGRectOffset(r,-fit.origin.x,-fit.origin.y),CGAffineTransformMakeScale(factor,factor)));
    px = CGRectIntersection(px,CGRectMake(0,0,size.width*original.scale,size.height*original.scale));
    if (CGRectIsEmpty(px)) return;
    UIImage *crop = nil;
    if (original.imageOrientation == UIImageOrientationUp && original.CGImage) {
        CGImageRef part = CGImageCreateWithImageInRect(original.CGImage,px);
        if (part) { crop = [UIImage imageWithCGImage:part]; CGImageRelease(part); }
    } else if (px.size.width*px.size.height <= 24000000) {
        UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.defaultFormat;
        fmt.scale = 1;
        crop = [[[UIGraphicsImageRenderer alloc] initWithSize:px.size format:fmt] imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) {
            [original drawInRect:CGRectMake(-px.origin.x,-px.origin.y,size.width*original.scale,size.height*original.scale)];
        }];
    }
    if (!crop) { [self showNotice:@"无法裁剪，请缩小范围" success:NO]; return; }
    NSMutableArray *images = _pictures.mutableCopy;
    NSMutableArray *texts = _captions.mutableCopy;
    NSUInteger index = _manualCrop ? [images indexOfObjectIdenticalTo:_manualCrop] : NSNotFound;
    if (index == NSNotFound) {
        index = _hasFullImage ? 1 : 0;
        [images insertObject:crop atIndex:index]; [texts insertObject:@"" atIndex:index];
    } else { images[index] = crop; texts[index] = @""; }
    _manualCrop = crop; _pictures = images.copy; _captions = texts.copy;
    [self recognizeCrop:crop];
    [self showPicture:index];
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
    [_inlineSelection clearSelection]; _inlineSelection.hidden = YES;
    if (_pageSheet && _words.superview && _surface.hidden && _overview && !_copyBar) {
        [_previewTask cancel]; _previewTask = nil; _readPreview = nil;
        [_photoLayer removeFromSuperview]; _photoLayer = nil; _photoMore = nil;
        _quickBar.hidden = _photoShortcut.hidden = YES;
        _surface.hidden = NO;
        self.pasteConfiguration = [[UIPasteConfiguration alloc] initWithTypeIdentifiersForAcceptingClass:UIImage.class];
        UIStackView *header = (UIStackView *)_stack.arrangedSubviews.firstObject;
        ((UILabel *)header.arrangedSubviews.firstObject).text = @"分词文本";
        [self setSheetExpanded:_pageExpanded animated:NO];
        [self layoutIfNeeded];
        CGFloat end = MAX(0,_words.contentSize.height-_words.bounds.size.height);
        [_words setContentOffset:CGPointMake(0,MAX(0,MIN(end,_pageOffset.y))) animated:NO];
        [self refresh];
        return;
    }
    [self showText:_pageText codes:_pageCodes isCode:NO];
    _pageSheet = YES;
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    // Once the result is copied, only the temporary search strip accepts touches.
    if (_copyBar) return CGRectContainsPoint(_copyBar.frame,point);
    return [super pointInside:point withEvent:event];
}
- (void)presentCopyBar {
    [_copyBar removeFromSuperview];
    __weak typeof(self) weak = self;
    NSString *message = @"已复制";
    UILabel *status = Label(message);
    status.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    NSMutableArray *items = [NSMutableArray arrayWithObject:status];
    [items addObject:SSHeaderButton(@"关闭提示",@"xmark.circle.fill",^{ [weak removeFromSuperview]; })];
    UIStackView *bar = Row(items); _copyBar = bar;
    bar.spacing = 8; bar.layoutMarginsRelativeArrangement = YES;
    bar.layoutMargins = UIEdgeInsetsMake(5,14,5,5);
    SS17GlassBackdrop(bar,14);
    bar.layer.cornerRadius = 14; bar.layer.shadowOpacity = .16; bar.layer.shadowRadius = 7;
    bar.translatesAutoresizingMaskIntoConstraints = NO; [self addSubview:bar];
    [NSLayoutConstraint activateConstraints:@[
        [bar.centerXAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.centerXAnchor],
        [bar.widthAnchor constraintLessThanOrEqualToAnchor:self.safeAreaLayoutGuide.widthAnchor constant:-24],
        [bar.bottomAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.bottomAnchor constant:-12]]];
    [self layoutIfNeeded];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,message);
    __weak UIStackView *ticket = bar;
    NSTimeInterval duration = UIAccessibilityIsVoiceOverRunning() ? 10 : 4;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(duration*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        SS17Panel *panel = weak;
        if (panel && ticket && panel->_copyBar == ticket) [panel removeFromSuperview];
    });
}
- (void)shareSelectedWeb:(NSString *)text fromButton:(UIButton *)button {
    NSString *term = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![self canUseOCR] || !term.length) return;
    [self shareItem:SSShareValue(text) fromButton:button];
}
- (void)openSearchSheet:(NSURL *)url title:(NSString *)title {
    if (![self canUseOCR] || !url || _sheetView) return;
    if (_copyBar) return;
    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    WKWebView *web = [[WKWebView alloc] initWithFrame:CGRectZero configuration:config];
    _searchWeb = web;
    web.navigationDelegate = self;
    web.allowsBackForwardNavigationGestures = YES;
    web.allowsLinkPreview = NO;
    web.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    web.translatesAutoresizingMaskIntoConstraints = NO;
    [self searchConfirmationPage:title];
    [web loadRequest:[NSURLRequest requestWithURL:url]];
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))reply {
    NSURL *url = action.request.URL;
    if (web != _searchWeb || ![self canUseOCR] || ![url.scheme.lowercaseString isEqualToString:@"https"]) {
        reply(WKNavigationActionPolicyCancel); return;
    }
    if (!action.targetFrame || (action.targetFrame.mainFrame && action.navigationType == WKNavigationTypeLinkActivated)) {
        reply(WKNavigationActionPolicyCancel);
        if (action.navigationType == WKNavigationTypeLinkActivated) [web loadRequest:action.request];
        return;
    }
    reply(WKNavigationActionPolicyAllow);
}
- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (web == _searchWeb && error.code != NSURLErrorCancelled)
        [self showNotice:@"网页加载失败，请检查网络后重试" success:NO];
}
- (void)webView:(WKWebView *)web didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self webView:web didFailProvisionalNavigation:navigation withError:error];
}
- (void)runDragAction:(NSString *)action text:(NSString *)text photo:(UIImage *)photo {
    if (![self canUseOCR]) return;
    if ([action isEqual:@"复制"]) { [self copyRecognizedText:text]; return; }
    if ([action isEqual:@"分享"]) { [self shareItem:photo ?: text fromButton:_shareSelection]; return; }
    if ([action isEqual:@"提取文字"]) { if (photo) [self readPreview:photo]; return; }
    if ([action isEqual:@"翻译"]) { if (text.length) [self chooseTranslation:text]; return; }
    if ([action isEqual:@"全选"]) { [_picked addIndexesInRange:NSMakeRange(0,_ranges.count)]; [self refresh]; return; }
    if ([action isEqual:@"百科"] || [action isEqual:@"搜索"]) {
        NSString *term=[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!term.length) return;
        NSString *query=[action isEqual:@"百科"] ? [@"site:baike.baidu.com " stringByAppendingString:term] : term;
        NSURL *url=SSBrowserSearchURL(query);
        if (url) [self openSearchSheet:url title:[action isEqual:@"百科"] ? @"百科" : @"百度搜索"];
        else [self showNotice:@"搜索词过长" success:NO];
        return;
    }
    if ([action isEqual:@"复制图片"]) {
        if (![self isCurrentPhoto:photo]) return;
        NSData *jpeg=UIImageJPEGRepresentation(photo,.9);
        if (!jpeg.length) return;
        [UIPasteboard.generalPasteboard setItems:@[@{@"public.jpeg":jpeg}] options:@{UIPasteboardOptionLocalOnly:@YES,UIPasteboardOptionExpirationDate:[NSDate dateWithTimeIntervalSinceNow:180]}];
        return;
    }
    if ([action isEqual:@"百度识图"] || [action isEqual:@"Lens"]) {
        if (![self isCurrentPhoto:photo]) return;
        NSURL *url=[NSURL URLWithString:[action isEqual:@"Lens"] ? @"https://lens.google.com/" : @"https://graph.baidu.com/"];
        [UIPasteboard.generalPasteboard setItems:@[@{@"public.jpeg":UIImageJPEGRepresentation(photo,.9) ?: NSData.data}] options:@{UIPasteboardOptionLocalOnly:@YES,UIPasteboardOptionExpirationDate:[NSDate dateWithTimeIntervalSinceNow:180]}];
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
    }
}

- (void)runInlineCommand:(SS17TextCommand)action text:(NSString *)text button:(UIButton *)button {
    if (![self canUseOCR] || !text.length || _copyBar || _photoLayer || _sheetView || !_surface.hidden ||
        _inlineSelection.hidden || ![button isDescendantOfView:_inlineSelection]) return;
    switch (action) {
        case SS17TextCopy: [self copyRecognizedText:text]; break;
        case SS17TextTranslate:
            [self chooseTranslation:text];
            break;
        case SS17TextEncyclopedia: {
            NSString *term = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!term.length) return;
            NSURL *url = SSBrowserSearchURL([@"site:baike.baidu.com " stringByAppendingString:term]);
            if (url) [self openSearchSheet:url title:@"百科"];
            else [self showNotice:@"选文过长，请缩小范围" success:NO];
            break;
        }
        case SS17TextWeb: [self shareSelectedWeb:text fromButton:button]; break;
        default: break;
    }
}
- (void)finishDragCopy:(NSString *)text {
    if (![self canUseOCR] || !text.length || _sheetView || _photoLayer || _copyBar || self.hidden) return;
    if (![SSOptions()[@"copyAfterDrag"] boolValue]) return;
    // Do not trigger the optional web search when simply adjusting a selection.
    [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":text.copy}]
                                     options:@{UIPasteboardOptionLocalOnly:@YES}];
    [self showNotice:@"已复制选文" success:YES];
}
- (void)copyRecognizedText:(NSString *)text {
    if (![self canUseOCR] || !text.length || _copyBar) return;
    [_inlineSelection clearSelection];
    [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":text}] options:@{UIPasteboardOptionLocalOnly:@YES}];
    // Prevent pending recognition from covering the copy notice.
    [_fullTask cancel]; _fullTask = nil;
    [_cropTask cancel]; _cropTask = nil;
    [_notice removeFromSuperview]; _notice = nil;
    [self interruptSnap];
    _surface.hidden = YES; _overview.hidden = YES;
    self.backgroundColor = UIColor.clearColor; self.accessibilityViewIsModal = NO;
    self.pasteConfiguration = nil;
    [self presentCopyBar];
}
- (void)buildToolbar {
    __weak typeof(self) weak = self;
    _copySelection = SSTool(@"复制", @"doc.on.doc", ^{
        SS17Panel *panel = weak;
        [panel copyRecognizedText:panel.selection];
    });
    _split = SSTool(@"逐字", @"textformat", ^{ [weak splitSelection]; });
    _shareSelection = SSTool(@"分享", @"square.and.arrow.up", ^{ [weak shareSelection]; });
    _actions = SSTool(@"分享打开", @"globe", ^{
        SS17Panel *panel = weak;
        if (!panel) return;
        NSString *selection = panel.selection;
        if (!selection.length) { [panel showNotice:@"请先选中内容" success:NO]; return; }
        [panel shareSelectedWeb:selection fromButton:panel->_actions];
    });
    _actions.showsMenuAsPrimaryAction = NO;
    _actions.accessibilityHint = @"轻点识别并分享选中内容，长按显示更多操作";
    NSMutableArray *tools = [NSMutableArray arrayWithObjects:_copySelection,_split,nil];
    _translate = nil;
    if ([SSOptions()[@"translationButtons"] boolValue]) {
        _translate = SSTool(@"翻译", @"character.book.closed", ^{ [weak chooseTranslation:[weak ocrInput]]; });
        [tools addObject:_translate];
    }
    [tools addObjectsFromArray:@[_shareSelection,_actions]];
    UIView *divider = [UIView new]; divider.backgroundColor = UIColor.separatorColor;
    [divider.heightAnchor constraintEqualToConstant:1.0/MAX(1,self.traitCollection.displayScale)].active = YES;
    [_stack addArrangedSubview:divider];
    UIStackView *bar = Row(tools); bar.spacing = 0;
    bar.distribution = UIStackViewDistributionFillEqually;
    [_stack addArrangedSubview:bar];
}
- (void)showText:(NSString *)text codes:(NSArray<NSString *> *)codes isCode:(BOOL)isCode {
    _source = text.copy ?: @"";
    [self header:isCode ? @"二维码内容" : @"分词文本"];
    __weak typeof(self) weak = self;
    UIStackView *header = (UIStackView *)_stack.arrangedSubviews.firstObject;
    _selectAll = Button(@"全选", ^{ [weak toggleAll]; });
    [_selectAll.widthAnchor constraintGreaterThanOrEqualToConstant:54].active = YES;
    [header addArrangedSubview:_selectAll];
    NSMutableArray *navigation = [NSMutableArray array];
    if (isCode) [navigation addObject:[UIAction actionWithTitle:@"返回整页" image:[UIImage systemImageNamed:@"doc.text"] identifier:nil handler:^(__unused UIAction *a){ [weak showPageText]; }]];
    if (_pictures.count) {
        [navigation addObject:[UIAction actionWithTitle:@"图片" image:[UIImage systemImageNamed:@"photo"] identifier:nil handler:^(__unused UIAction *a){ [weak previewCurrentPicture]; }]];
    }
    if (_visiblePage && !isCode) [navigation addObject:[UIAction actionWithTitle:@"框选图片" image:[UIImage systemImageNamed:@"crop"] identifier:nil handler:^(__unused UIAction *a){ [weak choosePicture]; }]];
    if (!isCode && (_qrSource || _webQR)) {
        [navigation addObject:[UIAction actionWithTitle:@"识别二维码" image:[UIImage systemImageNamed:@"qrcode.viewfinder"] identifier:nil handler:^(__unused UIAction *action){ [weak scanQR:nil]; }]];
    }
    if (codes.count) {
        NSMutableArray *items = [NSMutableArray array];
        for (NSString *code in codes) {
            [items addObject:[UIAction actionWithTitle:code image:nil identifier:nil handler:^(__unused UIAction *a){
                [weak scanQR:code];
            }]];
        }
        [navigation addObject:[UIMenu menuWithTitle:@"二维码" image:[UIImage systemImageNamed:@"qrcode"] identifier:nil options:0 children:items]];
    }
    _pageActions = navigation.copy;
    [self rebuildWordRanges:nil];
    _dragAnchor = NSNotFound;
    _wordFont = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:[UIFont systemFontOfSize:16] maximumPointSize:24];
    UICollectionViewFlowLayout *flow = [UICollectionViewFlowLayout new];
    flow.minimumInteritemSpacing = 6; flow.minimumLineSpacing = 8;
    flow.sectionInset = UIEdgeInsetsMake(5,0,12,0);
    _words = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:flow];
    [_words registerClass:UICollectionViewCell.class forCellWithReuseIdentifier:@"term"];
    _words.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    _words.backgroundColor = UIColor.clearColor; _words.alwaysBounceVertical = YES;
    _words.dataSource = self; _words.delegate = self;
    if (!_ranges.count) {
        UILabel *empty = Label(text ? @"未识别到文字" : @"识别失败");
        empty.textColor = UIColor.secondaryLabelColor; empty.textAlignment = NSTextAlignmentCenter;
        _words.backgroundView = empty;
    }
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragWords:)];
    pan.maximumNumberOfTouches = 1; pan.delegate = self;
    [_words addGestureRecognizer:pan];
    _wordSheetPan = [self enableSheetPan:_words];
    // Quick vertical swipes still scroll. Holding a chip first selects in either axis.
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(dragWords:)];
    hold.minimumPressDuration = .28; hold.allowableMovement = 8;
    hold.numberOfTouchesRequired = 1; hold.delegate = self;
    [_words addGestureRecognizer:hold];
    [_words.panGestureRecognizer requireGestureRecognizerToFail:hold];
    [_wordSheetPan requireGestureRecognizerToFail:hold];
    [pan requireGestureRecognizerToFail:hold];
    [_words.panGestureRecognizer requireGestureRecognizerToFail:pan];
    [_words.panGestureRecognizer requireGestureRecognizerToFail:_wordSheetPan];
    [_stack addArrangedSubview:_words];
    [self buildToolbar];
    [self refresh];
}
- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center removeObserver:self name:@"SS17RefreshButton" object:nil];
    if (self.superview) {
        [center addObserver:self selector:@selector(translationPreferenceChanged:) name:@"SS17RefreshButton" object:nil];
    }
    if (!self.superview) {
        [_dragTray removeFromSuperview]; _dragTray = nil;
        [_inlineSelection clearSelection]; _inlineSelection.onCommand = nil;
        _inlineSelection.dragCommitted = nil;
        if (_shareDismissed) {
            void (^dismissed)(void) = _shareDismissed;
            _shareDismissed = nil; dismissed();
        }
        [self interruptSnap];
        [self closeSearchConfirmation];
        [_cropTask cancel]; _cropTask = nil; _beforeDrag = nil;
        [_previewTask cancel]; _previewTask = nil;
        _dragFeedback = nil;
        [_fullTask cancel]; _fullTask = nil;
        [_dragScroll invalidate]; _dragScroll = nil; _dragging = NO;
        [NSNotificationCenter.defaultCenter postNotificationName:@"SS17RefreshButton" object:nil];
    }
}
@end
