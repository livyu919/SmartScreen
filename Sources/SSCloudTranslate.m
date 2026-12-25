#import "SSCloudTranslate.h"
#import "../Shared/SSFullConfig.h"
#import "../Shared/SSLanguages.h"
#import "../Shared/SSProvider.h"
#import "../Shared/SSDirectConfig.h"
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
        NSString *digits = [code isKindOfClass:NSNumber.class] ? [code stringValue] : code;
        NSCharacterSet *nonDigits = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
        if ([digits isKindOfClass:NSString.class] && digits.length && digits.length <= 8 && [digits rangeOfCharacterFromSet:nonDigits].location == NSNotFound)
            *error = [NSString stringWithFormat:@"翻译服务返回错误 %@，请检查配置和额度。", digits];
        else *error = @"翻译服务返回错误，请检查配置和额度。";
        return nil;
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

@interface SSCloudTransport : NSObject <NSURLSessionTaskDelegate>
@end
@implementation SSCloudTransport
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {
    completion(nil);
}
@end

static NSString *SSCredential(NSDictionary *config, NSString *key) {
    id value = config[key];
    return [value isKindOfClass:NSString.class] ? [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
}

static NSURLSessionDataTask *SSDirectTranslate(NSString *engine, NSString *text, NSDictionary *config, void (^reply)(NSDictionary *)) {
    void (^finish)(NSDictionary *) = ^(NSDictionary *response) {
        dispatch_async(dispatch_get_main_queue(), ^{ reply(response); });
    };
    SSCloudEngine provider;
    if ([engine isEqual:@"baidu"]) provider = SSCloudBaidu;
    else if ([engine isEqual:@"youdao"]) provider = SSCloudYoudao;
    else if ([engine isEqual:@"deepl"]) provider = SSCloudDeepL;
    else { finish(@{@"error":@"云翻译引擎无效。"}); return nil; }
    if (![config isKindOfClass:NSDictionary.class] || ![engine isEqual:config[@"TranslateEngine"]]) {
        finish(@{@"error":@"翻译设置已变更，请重新选择。"}); return nil;
    }
    if (![text isKindOfClass:NSString.class] || ![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length ||
        ![text canBeConvertedToEncoding:NSUTF8StringEncoding] || [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 5000) {
        finish(@{@"error":@"选文为空、过长或无法编码。"}); return nil;
    }
    NSString *client = nil, *secret;
    if (provider == SSCloudBaidu) {
        client = SSCredential(config, @"TranslateBaiduAppID");
        secret = SSCredential(config, @"TranslateBaiduSecret");
    } else if (provider == SSCloudYoudao) {
        client = SSCredential(config, @"TranslateYoudaoAppKey");
        secret = SSCredential(config, @"TranslateYoudaoAppSecret");
    } else secret = SSCredential(config, @"TranslateDeepLAuthKey");
    if (!secret.length || (provider != SSCloudDeepL && !client.length)) {
        finish(@{@"error":@"请在插件设置中 填写凭据。"}); return nil;
    }
    if ([secret rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound || ![secret canBeConvertedToEncoding:NSASCIIStringEncoding]) {
        finish(@{@"error":@"密钥格式无效，请在插件设置中 检查配置。"}); return nil;
    }
    NSArray *target = SSLanguageTarget(text, SSLanguagePrefs());
    NSURLRequest *request = SSRequest(provider, text, target[provider + 2], client, secret);
    NSURLSessionConfiguration *sessionConfig = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    sessionConfig.URLCache = nil;
    sessionConfig.URLCredentialStorage = nil;
    sessionConfig.HTTPCookieStorage = nil;
    sessionConfig.HTTPShouldSetCookies = NO;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:sessionConfig delegate:[SSCloudTransport new] delegateQueue:nil];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSString *problem = nil, *translated = nil;
        NSInteger status = [(NSHTTPURLResponse *)response statusCode];
        if (error) problem = @"无法完成翻译请求，请检查网络后重试。";
        else if (status == 401 || status == 403) problem = @"授权失败，请检查密钥和服务权限。";
        else if (status == 429 || status == 456) problem = @"请求过于频繁或翻译额度不足。";
        else if (status < 200 || status >= 300) problem = [NSString stringWithFormat:@"翻译请求失败（HTTP %ld）", (long)status];
        else translated = SSParse(provider, data, &problem);
        finish(translated ? @{@"result":translated} : @{@"error":problem});
    }];
    [task resume];
    [session finishTasksAndInvalidate];
    return task;
}



static BOOL SSCloudActive(UIWindow *w) {
    UIApplication *app = UIApplication.sharedApplication;
    return w.isKeyWindow && !w.hidden && w.windowScene && w.windowScene.activationState == UISceneActivationStateForegroundActive &&
        !w.windowScene.screen.isCaptured && app.applicationState == UIApplicationStateActive && app.protectedDataAvailable;
}

@interface SSCloudTranslationPanel : UIViewController
@property(nonatomic,weak) UIWindow *origin;
@property(nonatomic) BOOL closed;
@property(nonatomic) BOOL fullScreenSource;
@property(nonatomic) BOOL started;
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
    self.output.text = @"正在翻译…";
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
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.started || self.closed) return;
    self.started = YES;
    if ([self canAct]) [self translateNow];
    else [self showError:@"当前窗口未就绪，请重试。"];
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
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"重试" style:UIBarButtonItemStylePlain target:self action:@selector(translateNow)];
}
- (void)translateNow {
    if (self.cancelRequest || ![self canAct]) return;
    self.navigationItem.rightBarButtonItem = nil;
    self.output.textColor = UIColor.secondaryLabelColor;
    self.output.text = @"正在翻译…";
    NSString *engineString = @[@"baidu", @"youdao", @"deepl"][self.engine];
    id provider = self.fullScreenSource ? SSFTSelected(NO) : SSSharedProvider();
    if (![engineString isEqual:provider]) {
        [self showError:@"默认引擎已更改，请重新打开翻译。"]; return;
    }
    __weak SSCloudTranslationPanel *weakPanel = self;
    NSString *issue = nil;
    NSDictionary *config = SSDirectRead(engineString,&issue);
    if (!config) {
        [self showError:issue ?: @"请在「设置 → 智慧识屏 → 默认翻译引擎」中填写该服务的 API 凭据。"];
        return;
    }
    NSURLSessionDataTask *task = SSDirectTranslate(engineString, self.source, config, ^(NSDictionary *response) {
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
    self.cancelRequest = ^{ [task cancel]; };
}
@end

static BOOL SSShowTranslationPanel(UIViewController *presenter, NSString *text, SSCloudEngine engine, BOOL full) {
    if (!NSThread.isMainThread || engine < SSCloudBaidu || engine > SSCloudDeepL) return NO;
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    if (![text isKindOfClass:NSString.class] || ![text stringByTrimmingCharactersInSet:spaces].length ||
        ![text canBeConvertedToEncoding:NSUTF8StringEncoding] || [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 5000) return NO;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    if (!SSCloudActive(presenter.viewIfLoaded.window) || presenter.isBeingPresented || presenter.isBeingDismissed || [presenter isKindOfClass:UIAlertController.class]) return NO;
    if ([presenter isKindOfClass:UINavigationController.class] && [((UINavigationController *)presenter).topViewController isKindOfClass:SSCloudTranslationPanel.class]) return NO;
    SSCloudTranslationPanel *panel = [SSCloudTranslationPanel new];
    panel.origin = presenter.viewIfLoaded.window;
    panel.fullScreenSource = full;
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
BOOL SSShowFullTranslation(UIViewController *host, NSString *text, SSCloudEngine engine) {
    return SSShowTranslationPanel(host,text,engine,YES);
}
BOOL SSShowCloudTranslation(UIViewController *host, NSString *text, SSCloudEngine engine) {
    return SSShowTranslationPanel(host,text,engine,NO);
}
