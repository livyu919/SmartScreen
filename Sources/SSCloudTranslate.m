#import "SSCloudTranslate.h"
#import "../Shared/SSProvider.h"
#import "../Shared/SSBroker.h"


static BOOL SSCloudActive(UIWindow *w) {
    UIApplication *app = UIApplication.sharedApplication;
    return w.isKeyWindow && !w.hidden && w.windowScene && w.windowScene.activationState == UISceneActivationStateForegroundActive &&
        !w.windowScene.screen.isCaptured && app.applicationState == UIApplicationStateActive && app.protectedDataAvailable;
}

@interface SSCloudTranslationPanel : UIViewController
@property(nonatomic,weak) UIWindow *origin;
@property(nonatomic) BOOL closed;
@property(nonatomic) uint64_t brokerFlags;
@property(nonatomic) SSCloudEngine engine;
@property(nonatomic,copy) NSString *source, *result;
@property(nonatomic,strong) UITextView *output;
@property(nonatomic,copy) dispatch_block_t cancelRequest;
@end

@implementation SSCloudTranslationPanel
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = @[@"百度翻译",@"有道翻译",@"DeepL"][self.engine];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(closePanel)];
    UITextView *original = [UITextView new];
    original.text = self.source;
    original.textColor = UIColor.secondaryLabelColor;
    original.backgroundColor = UIColor.secondarySystemBackgroundColor;
    original.layer.cornerRadius = 12;
    original.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    original.editable = NO;
    original.accessibilityLabel = @"原文";
    self.output = [UITextView new];
    self.output.editable = NO;
    self.output.accessibilityLabel = @"译文";
    self.output.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle3];
    for (UITextView *box in @[original,self.output]) {
        box.adjustsFontForContentSizeCategory = YES;
        box.textContainerInset = UIEdgeInsetsMake(10,8,10,8);
    }
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[original,self.output]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:g.topAnchor constant:8],
        [stack.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-8],
        [original.heightAnchor constraintEqualToAnchor:stack.heightAnchor multiplier:0.34]
    ]];
    [self review];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSString *name in @[UIApplicationWillResignActiveNotification, UIApplicationProtectedDataWillBecomeUnavailable])
        [center addObserver:self selector:@selector(unsafe:) name:name object:nil];
    [center addObserver:self selector:@selector(unsafe:) name:UISceneWillDeactivateNotification object:self.origin.windowScene];
    [center addObserver:self selector:@selector(unsafe:) name:UIWindowDidResignKeyNotification object:self.origin];
    [center addObserver:self selector:@selector(unsafe:) name:UIScreenCapturedDidChangeNotification object:self.origin.windowScene.screen];
}
- (BOOL)canAct {
    return !self.closed && SSCloudActive(self.origin) && self.viewIfLoaded.window == self.origin &&
        self.navigationController.visibleViewController == self && !self.navigationController.presentedViewController && !self.navigationController.isBeingDismissed;
}
- (void)review {
    if (self.closed || self.cancelRequest) return;
    self.navigationItem.rightBarButtonItem = nil;
    self.output.textColor = UIColor.secondaryLabelColor;
    self.output.text = @"正在检查本机翻译连接…";
    [self checkConnection:XPC_CONNECTION_MACH_SERVICE_PRIVILEGED previous:nil];
}
- (void)checkConnection:(uint64_t)flags previous:(NSString *)previous {
    __weak SSCloudTranslationPanel *weakPanel = self;
    self.cancelRequest = SSCallBrokerWithFlags(@{@"op":@"ping"}, flags, ^(NSDictionary *reply) {
        SSCloudTranslationPanel *panel = weakPanel;
        if (!panel || panel.closed) return;
        panel.cancelRequest = nil;
        if ([reply[@"pong"] isEqual:@YES]) {
            panel.brokerFlags = flags;
            [panel confirmProvider];
            return;
        }
        NSString *error = [reply[@"error"] isKindOfClass:NSString.class] ? reply[@"error"] : @"本机服务版本不匹配";
#if APELIN_BOOTSTRAP_ROOTHIDE
        if (flags) { [panel checkConnection:0 previous:error]; return; }
#endif
        [panel showError:[NSString stringWithFormat:@"未发送选文。%@%@", previous ? [previous stringByAppendingString:@"。\n"] : @"", error]];
    });
}
- (void)confirmProvider {
    self.output.textColor = UIColor.secondaryLabelColor;
    self.output.text = [NSString stringWithFormat:@"将上方原文发送给%@。方向为自动识别 → 简体中文。服务商可能扣减额度或收费。", self.title];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"确认发送" style:UIBarButtonItemStylePlain target:self action:@selector(translateNow)];
}
- (void)unsafe:(NSNotification *)note {
    [self discard];
    [self.navigationController dismissViewControllerAnimated:NO completion:nil];
}
- (void)discard {
    self.closed = YES;
    self.viewIfLoaded.hidden = YES;
    if (self.cancelRequest) self.cancelRequest();
    self.cancelRequest = nil;
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [self discard];
}
- (void)closePanel {
    [self discard];
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}
- (void)dealloc { if (_cancelRequest) _cancelRequest(); }
- (void)copyResult {
    if ([self canAct] && self.result.length) {
        [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":self.result}] options:@{UIPasteboardOptionLocalOnly:@YES}];
        self.navigationItem.rightBarButtonItem.title = @"已复制";
    }
}
- (void)showError:(NSString *)message {
    self.output.textColor = UIColor.systemRedColor;
    self.output.text = message;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"重试" style:UIBarButtonItemStylePlain target:self action:@selector(review)];
}
- (void)translateNow {
    if (self.cancelRequest || ![self canAct]) return;
    self.navigationItem.rightBarButtonItem = nil;
    self.output.textColor = UIColor.secondaryLabelColor;
    self.output.text = @"正在翻译…";
    NSString *engineString = @[@"baidu", @"youdao", @"deepl"][self.engine];
    id provider = SSSharedProvider();
    if (![engineString isEqual:provider]) {
        [self showError:@"默认引擎已更改，请重新打开翻译。"]; return;
    }
    __weak SSCloudTranslationPanel *weakPanel = self;
    self.cancelRequest = SSCallBrokerWithFlags(@{@"op":@"translate", @"engine":engineString, @"text":self.source}, self.brokerFlags, ^(NSDictionary *response) {
        SSCloudTranslationPanel *panel = weakPanel;
        panel.cancelRequest = nil;
        if (![panel canAct]) return;
        NSString *result = response[@"result"];
        id error = response[@"error"];
        if (error || ![result isKindOfClass:NSString.class] || !result.length) {
            [panel showError:[error isKindOfClass:NSString.class] ? error : @"没有收到译文，请重试。"];
            return;
        }
        panel.result = result;
        panel.output.textColor = UIColor.labelColor;
        panel.output.text = result;
        panel.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"复制" style:UIBarButtonItemStylePlain target:panel action:@selector(copyResult)];
    });
}
@end

BOOL SSShowCloudTranslation(UIViewController *presenter, NSString *text, SSCloudEngine engine) {
    if (!NSThread.isMainThread || engine < SSCloudBaidu || engine > SSCloudDeepL) return NO;
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    if (![text isKindOfClass:NSString.class] || ![text stringByTrimmingCharactersInSet:spaces].length ||
        ![text canBeConvertedToEncoding:NSUTF8StringEncoding] || [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 5000) return NO;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    if (!SSCloudActive(presenter.viewIfLoaded.window) || presenter.isBeingPresented || presenter.isBeingDismissed || [presenter isKindOfClass:UIAlertController.class]) return NO;
    if ([presenter isKindOfClass:UINavigationController.class] && [((UINavigationController *)presenter).topViewController isKindOfClass:SSCloudTranslationPanel.class]) return NO;
    SSCloudTranslationPanel *panel = [SSCloudTranslationPanel new];
    panel.origin = presenter.viewIfLoaded.window;
    panel.source = text;
    panel.engine = engine;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0,*)) {
        UISheetPresentationController *sheet = nav.sheetPresentationController;
        sheet.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
        sheet.prefersGrabberVisible = YES;
        sheet.prefersScrollingExpandsWhenScrolledToEdge = NO;
    }
    [presenter presentViewController:nav animated:YES completion:nil];
    return YES;
}