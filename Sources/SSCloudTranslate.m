#import "SSCloudTranslate.h"
#import <CommonCrypto/CommonDigest.h>

static NSString *SSDigest(NSString *input, BOOL baidu) {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (baidu) CC_MD5(data.bytes, (CC_LONG)data.length, bytes); // 百度通用翻译协议
    else CC_SHA256(data.bytes, (CC_LONG)data.length, bytes);
#pragma clang diagnostic pop
    NSMutableString *hex = [NSMutableString string];
    for (int i=0; i<(baidu ? CC_MD5_DIGEST_LENGTH : CC_SHA256_DIGEST_LENGTH); i++)
        [hex appendFormat:@"%02x", bytes[i]];
    return hex;
}

static NSString *SSYoudaoInput(NSString *q) {
    // 按 Unicode 码点截取，避免把 emoji 的代理对拆开。
    NSData *d = [q dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
    NSUInteger count = d.length / 4;
    if (count <= 20) return q;
    NSString *first = [[NSString alloc] initWithBytes:d.bytes length:40 encoding:NSUTF32LittleEndianStringEncoding];
    NSString *last = [[NSString alloc] initWithBytes:(const char *)d.bytes+d.length-40 length:40 encoding:NSUTF32LittleEndianStringEncoding];
    return [NSString stringWithFormat:@"%@%lu%@", first, (unsigned long)count, last];
}

static NSMutableURLRequest *SSRequest(SSCloudEngine e, NSString *q, NSString *to, NSString *app, NSString *secret) {
    BOOL bd = e == SSCloudBaidu;
    NSString *url = bd ? @"https://fanyi-api.baidu.com/api/trans/vip/translate" : @"https://openapi.youdao.com/api";
    if (e == SSCloudDeepL) url = [secret hasSuffix:@":fx"] ? @"https://api-free.deepl.com/v2/translate" : @"https://api.deepl.com/v2/translate";
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    r.HTTPMethod = @"POST";
    if (e == SSCloudDeepL) {
        [r setValue:[@"DeepL-Auth-Key " stringByAppendingString:secret] forHTTPHeaderField:@"Authorization"];
        [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"text":@[q], @"target_lang":to} options:0 error:NULL];
        return r;
    }
    NSString *salt = [NSString stringWithFormat:@"%u", arc4random()];
    NSString *ts = bd ? @"" : [NSString stringWithFormat:@"%lld", (long long)NSDate.date.timeIntervalSince1970];
    NSString *raw = [NSString stringWithFormat:@"%@%@%@%@%@", app, bd ? q : SSYoudaoInput(q), salt, ts, secret];
    NSMutableDictionary *p = [@{@"q":q, @"from":@"auto", @"to":to, @"salt":salt, @"sign":SSDigest(raw,bd)} mutableCopy];
    if (bd) p[@"appid"] = app;
    else [p addEntriesFromDictionary:@{@"appKey":app, @"signType":@"v3", @"curtime":ts}];
    NSCharacterSet *safe = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *key in p) [parts addObject:[NSString stringWithFormat:@"%@=%@",key,[p[key] stringByAddingPercentEncodingWithAllowedCharacters:safe]]];
    [r setValue:@"application/x-www-form-urlencoded; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    r.HTTPBody = [[parts componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
    return r;
}

static NSString *SSParse(SSCloudEngine engine, NSData *data, NSString **error) {
    id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![json isKindOfClass:NSDictionary.class]) { *error = @"服务返回的格式无法解析"; return nil; }
    id code = json[@"error_code"] ?: json[@"errorCode"];
    if (code && ![[code description] isEqualToString:@"0"]) {
        *error = [NSString stringWithFormat:@"翻译服务返回错误 %@，请检查配置和额度。",code]; return nil;
    }
    NSArray *rows = json[@[@"trans_result",@"translation",@"translations"][engine]];
    NSMutableArray *lines = [NSMutableArray array];
    if ([rows isKindOfClass:NSArray.class]) for (id item in rows) {
        id value = item;
        if ([item isKindOfClass:NSDictionary.class]) value = item[engine == SSCloudBaidu ? @"dst" : @"text"];
        if ([value isKindOfClass:NSString.class] && [value length]) [lines addObject:value];
    }
    if (!lines.count) { *error = @"没有收到译文，请重试。"; return nil; }
    return [lines componentsJoinedByString:@"\n"];
}

static BOOL SSCloudActive(UIWindow *w) {
    UIApplication *app = UIApplication.sharedApplication;
    return w.isKeyWindow && !w.hidden && w.windowScene && w.windowScene.activationState == UISceneActivationStateForegroundActive &&
        !w.windowScene.screen.isCaptured && app.applicationState == UIApplicationStateActive && app.protectedDataAvailable;
}

@interface SSCloudTransport : NSObject <NSURLSessionTaskDelegate>
@end
@implementation SSCloudTransport
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {
    completion(nil);
}
@end

@interface SSCloudTranslationPanel : UIViewController
@property(nonatomic,weak) UIWindow *origin;
@property(nonatomic) BOOL closed;
@property(nonatomic) SSCloudEngine engine;
@property(nonatomic,copy) NSString *source, *target, *clientID, *secret, *result;
@property(nonatomic,strong) UITextView *output;
@property(nonatomic,strong) NSURLSessionDataTask *task;
@property(nonatomic,strong) NSURLSession *session;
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
    self.output.textColor = UIColor.secondaryLabelColor;
    self.output.text = [NSString stringWithFormat:@"将上方原文发送给%@。方向为自动识别 → %@。服务商可能扣减额度或收费。", self.title, self.target];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"确认发送" style:UIBarButtonItemStylePlain target:self action:@selector(translateNow)];
}
- (void)unsafe:(NSNotification *)note {
    [self discard];
    [self.navigationController dismissViewControllerAnimated:NO completion:nil];
}
- (void)discard {
    self.closed = YES;
    self.viewIfLoaded.hidden = YES;
    [self.task cancel];
    self.task = nil;
    [self.session invalidateAndCancel];
    self.session = nil;
    self.secret = nil;
    self.clientID = nil;
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [self discard];
}
- (void)closePanel {
    [self discard];
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}
- (void)dealloc { [_session invalidateAndCancel]; }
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
    if (self.task || ![self canAct]) return;
    self.navigationItem.rightBarButtonItem = nil;
    self.output.textColor = UIColor.secondaryLabelColor;
    self.output.text = @"正在翻译…";
    if (!self.secret.length || (self.engine != SSCloudDeepL && !self.clientID.length)) {
        self.output.text = @"请先在插件设置中填写该翻译服务的密钥。";
        return;
    }
    if ([self.secret rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        ![self.secret canBeConvertedToEncoding:NSASCIIStringEncoding]) {
        [self showError:@"密钥格式无效，请检查插件设置。"]; return;
    }
    if (!self.session) {
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.URLCache = nil;
        config.URLCredentialStorage = nil;
        config.HTTPCookieStorage = nil;
        config.HTTPShouldSetCookies = NO;
        self.session = [NSURLSession sessionWithConfiguration:config delegate:[SSCloudTransport new] delegateQueue:nil];
    }
    SSCloudEngine engine = self.engine;
    NSURLRequest *req = SSRequest(engine,self.source,self.target,self.clientID,self.secret);
    __weak SSCloudTranslationPanel *weakPanel = self;
    self.task = [self.session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *networkError) {
        NSString *problem = nil, *translated = nil;
        NSInteger status = [(NSHTTPURLResponse *)response statusCode];
        if (networkError) problem = networkError.localizedDescription;
        else if (status == 401 || status == 403) problem = @"授权失败，请检查密钥和服务权限。";
        else if (status == 429 || status == 456) problem = @"请求过于频繁或翻译额度不足。";
        else if (status < 200 || status >= 300) problem = [NSString stringWithFormat:@"翻译请求失败（HTTP %ld）",(long)status];
        else translated = SSParse(engine,data,&problem);
        dispatch_async(dispatch_get_main_queue(), ^{
            SSCloudTranslationPanel *panel = weakPanel;
            if (![panel canAct]) return;
            panel.task = nil;
            if (problem) { [panel showError:problem]; return; }
            panel.result = translated;
            panel.output.textColor = UIColor.labelColor;
            panel.output.text = translated;
            panel.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"复制" style:UIBarButtonItemStylePlain target:panel action:@selector(copyResult)];
        });
    }];
    [self.task resume];
}
@end

BOOL SSShowCloudTranslation(UIViewController *presenter, NSString *text, SSCloudEngine engine, NSString *target, NSString *appID, NSString *secret) {
    if (!NSThread.isMainThread || engine < SSCloudBaidu || engine > SSCloudDeepL) return NO;
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    if (![text isKindOfClass:NSString.class] || ![text stringByTrimmingCharactersInSet:spaces].length ||
        ![text canBeConvertedToEncoding:NSUTF8StringEncoding] || [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 5000 ||
        (target && ![target isKindOfClass:NSString.class]) || (appID && ![appID isKindOfClass:NSString.class]) ||
        (secret && ![secret isKindOfClass:NSString.class])) return NO;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    if (!SSCloudActive(presenter.viewIfLoaded.window) || presenter.isBeingPresented || presenter.isBeingDismissed || [presenter isKindOfClass:UIAlertController.class]) return NO;
    if ([presenter isKindOfClass:UINavigationController.class] && [((UINavigationController *)presenter).topViewController isKindOfClass:SSCloudTranslationPanel.class]) return NO;
    SSCloudTranslationPanel *panel = [SSCloudTranslationPanel new];
    panel.origin = presenter.viewIfLoaded.window;
    panel.source = text;
    panel.target = target.length ? target : @[@"zh", @"zh-CHS", @"ZH"][engine];
    panel.engine = engine;
    panel.clientID = [appID stringByTrimmingCharactersInSet:spaces];
    panel.secret = [secret stringByTrimmingCharactersInSet:spaces];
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