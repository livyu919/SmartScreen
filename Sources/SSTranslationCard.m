#import "SSTranslationCard.h"
#import "SSNativeTranslation.h"
#import "SSTranslationTask.h"
#import "../Prefs/SSKeys.h"
#import <AVFoundation/AVFoundation.h>

// No configuration is copied from Settings or other applications. The enclosing
// app can access its own keychain, so the sheet always names that app before setup.
@implementation SS17TranslationCard {
    __weak UIStackView *_list;
    __weak UIScrollView *_scroll;
    SSOnlineEngine _engine, _configured;
    NSString *_original, *_translated;
    BOOL _chinese, _closed, _expandedText, _returningFromConfig;
    SS17TranslationTask *_job;
    AVSpeechSynthesizer *_speaker;
    UILabel *_result, *_message;
    UIButton *_copy, *_play, *_retry;
    UIStackView *_form;
    UITextField *_appID, *_key;
    NSUInteger _generation;
}
static UILabel *SSCardLabel(NSString *text, CGFloat size, UIColor *color) {
    UILabel *label = [UILabel new]; label.numberOfLines = 0; label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:UIFontWeightRegular]; label.textColor = color;
    [label setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    return label;
}
static UIStackView *SSCardStack(NSArray *items, BOOL vertical) {
    UIStackView *v = [[UIStackView alloc] initWithArrangedSubviews:items];
    v.axis = vertical ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    v.alignment = vertical ? UIStackViewAlignmentFill : UIStackViewAlignmentCenter;
    v.spacing = 8; return v;
}
static void SSCardGroup(UIStackView *group) {
    group.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    group.layoutMarginsRelativeArrangement = YES;
    group.layoutMargins = UIEdgeInsetsMake(12,14,12,14);
    group.layer.cornerRadius = 14;
}
static UIButton *SSCardButton(NSString *title, NSString *icon, void (^tap)(UIButton *)) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    if (icon.length) [b setImage:[UIImage systemImageNamed:icon] forState:UIControlStateNormal];
    [b.heightAnchor constraintGreaterThanOrEqualToConstant:40].active = YES;
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    [b addAction:[UIAction actionWithHandler:^(UIAction *a){ tap((UIButton *)a.sender); }] forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (instancetype)initWithHost:(UIStackView *)list source:(NSString *)source chinese:(BOOL)chinese {
    if ((self=[super init])) {
        _list = list; _scroll = (UIScrollView *)list.superview;
        _original = source.copy; _chinese = chinese;
        _configured = SSCurrentEngine(); _engine = _configured;
    }
    return self;
}
- (BOOL)valid {
    return !_closed && _engine != SSEngineNone && SSCurrentEngine() == _configured &&
        SSOnlineWindow(_list.window) && UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
}
- (void)invalidateRequest {
    ++_generation; [_job cancel]; _job = nil;
    [_speaker stopSpeakingAtBoundary:AVSpeechBoundaryImmediate]; _speaker = nil;
    _appID.text = nil; _key.text = nil;
    [_list endEditing:YES];
}
- (void)cancel { _closed = YES; [self invalidateRequest]; }
- (void)dealloc { [_job cancel]; [_speaker stopSpeakingAtBoundary:AVSpeechBoundaryImmediate]; }
- (NSString *)permissionKey {
    return [NSString stringWithFormat:@"com.user.smartscreen.autoConsent.v1.%@.%ld",NSBundle.mainBundle.bundleIdentifier,(long)_engine];
}
- (BOOL)approved { return [NSUserDefaults.standardUserDefaults boolForKey:self.permissionKey]; }
- (void)setApproved:(BOOL)approved {
    [NSUserDefaults.standardUserDefaults setBool:approved forKey:self.permissionKey];
}
- (void)chooseEngine:(SSOnlineEngine)next {
    if (![self valid] || next==_engine || (next!=SSEngineApple && next!=SSEngineAppleOffline && !SSIsAPI(next))) return;
    _engine = next;
    [self present];
}
- (void)speak:(UIButton *)sender {
    if (![self valid] || !_translated.length) return;
    if (_speaker.speaking) { [_speaker stopSpeakingAtBoundary:AVSpeechBoundaryImmediate]; return; }
    _speaker = [AVSpeechSynthesizer new];
    AVSpeechUtterance *utterance = [AVSpeechUtterance speechUtteranceWithString:_translated];
    utterance.voice = [AVSpeechSynthesisVoice voiceWithLanguage:_chinese ? @"zh-CN" : @"en-US"];
    [_speaker speakUtterance:utterance];
}
- (void)copyText:(NSString *)text {
    if (![self valid] || !text.length) return;
    [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":text}] options:@{UIPasteboardOptionLocalOnly:@YES}];
    _message.text = @"已拷贝"; _message.textColor = UIColor.secondaryLabelColor;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,_message.text);
}
- (void)beginTranslation {
    if (![self valid] || _job) return;
    _result.text = @"翻译中…"; _message.text = @"";
    _translated = nil; _copy.enabled = _play.enabled = NO;
    _retry.enabled = NO;
    _job = [[SS17TranslationTask alloc] initWithWindow:_list.window engine:_engine];
    NSUInteger ticket = ++_generation;
    __weak typeof(self) weak = self;
    [_job start:_original chinese:_chinese progress:^(NSUInteger i, NSUInteger total){
        SS17TranslationCard *card = weak;
        if (!card || ticket!=card->_generation) return;
        if (total>1) card->_result.text = [NSString stringWithFormat:@"正在翻译 %lu / %lu…",(unsigned long)i,(unsigned long)total];
    } reply:^(NSString *value,NSString *error){
        SS17TranslationCard *card = weak;
        if (!card || ticket!=card->_generation || ![card valid]) return;
        card->_job = nil; card->_retry.enabled = YES;
        card->_translated = error ? nil : value.copy;
        card->_result.text = value.length && !error ? value : @"翻译未完成";
        card->_message.text = error ?: @"";
        card->_message.textColor = error ? UIColor.systemRedColor : UIColor.secondaryLabelColor;
        card->_copy.enabled = card->_play.enabled = card->_translated.length > 0;
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,error ?: @"翻译完成");
    }];
}

- (void)configureProvider {
    if (![self valid] || !SSIsAPI(_engine)) return;
    [self invalidateRequest];
    _translated = nil;
    _returningFromConfig = YES;
    if (self.onConfigure) self.onConfigure();
    for (UIView *view in _list.arrangedSubviews) [view removeFromSuperview];
    [_scroll setContentOffset:CGPointZero animated:NO];
    NSString *host = NSBundle.mainBundle.bundleIdentifier ?: @"当前应用";
    NSString *name = SSEngineTitle(_engine);
    BOOL saved = SSReadKeys(_engine-1) != nil;
    NSString *warning = [NSString stringWithFormat:@"%@ · %@\n仅在信任的应用中配置。当前应用可访问这里填写的密钥，请使用单独的限额密钥。系统设置中的密钥不会被导入。",name,host];
    [_list addArrangedSubview:SSCardLabel(warning,14,UIColor.secondaryLabelColor)];
    _appID = [UITextField new]; _key = [UITextField new];
    _appID.placeholder = _engine==SSEngineBaidu ? @"App ID" : @"应用 ID / App Key";
    _key.placeholder = _engine==SSEngineDeepL ? @"DeepL API Key" : @"密钥";
    for (UITextField *field in @[_appID,_key]) {
        if (field == _appID && _engine==SSEngineDeepL) continue;
        field.secureTextEntry = YES; field.keyboardType = UIKeyboardTypeASCIICapable;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.borderStyle = UITextBorderStyleRoundedRect;
        [field.heightAnchor constraintGreaterThanOrEqualToConstant:42].active = YES;
        [_list addArrangedSubview:field];
    }
    _message = SSCardLabel(saved ? @"已配置，重新输入可替换。" : @"保存后仅供此应用使用。",14,UIColor.secondaryLabelColor);
    [_list addArrangedSubview:_message];
    __weak typeof(self) weak = self;
    UIButton *save = SSCardButton(@"保存到当前应用钥匙串",nil,^(__unused UIButton *button){
        SS17TranslationCard *card = weak;
        if (![card valid]) return;
        NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSString *identifier = card->_engine == SSEngineDeepL ? @"" : [card->_appID.text stringByTrimmingCharactersInSet:space];
        NSString *key = [card->_key.text stringByTrimmingCharactersInSet:space];
        if (!key.length || (card->_engine!=SSEngineDeepL && !identifier.length) ||
            [key rangeOfCharacterFromSet:space].location!=NSNotFound || [identifier rangeOfCharacterFromSet:space].location!=NSNotFound ||
            ![key canBeConvertedToEncoding:NSASCIIStringEncoding]) {
            card->_message.text = @"请检查应用信息与密钥，输入中不能包含空格。"; return;
        }
        if (!SSWriteKeys(card->_engine-1,@{@"id":identifier,@"key":key})) {
            card->_message.text = @"当前应用无法使用钥匙串，可切换至 iOS 翻译。"; return;
        }
        [card setApproved:NO];
        [card present];
    });
    [_list addArrangedSubview:save];
    [_list addArrangedSubview:SSCardButton(@"返回翻译",nil,^(__unused UIButton *button){ [weak present]; })];
    if (saved) {
        UIButton *remove = SSCardButton(@"移除此应用的密钥",nil,^(UIButton *button){
            SS17TranslationCard *card = weak;
            if (![card valid]) return;
            if (button.tag==0) { button.tag=1; [button setTitle:@"再次点击确认移除" forState:UIControlStateNormal]; return; }
            if (!SSWriteKeys(card->_engine-1,nil)) { card->_message.text = @"未能移除，请重试。"; return; }
            [card setApproved:NO]; [card present];
        });
        remove.tintColor = UIColor.systemRedColor; [_list addArrangedSubview:remove];
    }
}
- (void)present {
    if (![self valid]) return;
    [self invalidateRequest];
    _translated = nil;
    _appID = nil; _key = nil;
    for (UIView *view in _list.arrangedSubviews) [view removeFromSuperview];
    [_scroll setContentOffset:CGPointZero animated:NO];
    __weak typeof(self) weak = self;
    NSString *service = SSEngineTitle(_engine);
    UISegmentedControl *selector = [[UISegmentedControl alloc] initWithItems:@[@"系统半屏",@"百度",@"有道",@"DeepL",@"本机"]];
    selector.selectedSegmentIndex = _engine;
    selector.accessibilityLabel = @"本次翻译引擎";
    [selector addAction:[UIAction actionWithHandler:^(UIAction *a){
        NSInteger index = [(UISegmentedControl *)a.sender selectedSegmentIndex];
        [weak chooseEngine:(SSOnlineEngine)index];
    }] forControlEvents:UIControlEventValueChanged];
    [_list addArrangedSubview:selector];
    if (_engine == SSEngineApple) {
        UITextView *text = [UITextView new];
        text.editable = NO;
        text.selectable = YES;
        text.text = _original;
        text.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        [text.heightAnchor constraintEqualToConstant:90].active = YES;
        [_list addArrangedSubview:text];
        UILabel *note = SSCardLabel(@"仅将选文交给 Apple。语言方向可在系统面板中调整，可能使用网络。",14,UIColor.secondaryLabelColor);
        [_list addArrangedSubview:note];
        [_list addArrangedSubview:SSCardButton(@"打开 Apple 翻译半屏",nil,^(__unused UIButton *button){
            if ([weak valid] && !SSOpenNativeTranslation(text)) note.text = @"请长按上方原文，在系统选区菜单点「翻译」。";
        })];
        return;
    }
    UILabel *from = SSCardLabel(_chinese ? @"原文 · 英语" : @"原文 · 中文",13,UIColor.secondaryLabelColor);
    UIButton *swap = SSCardButton(@" 切换方向",@"arrow.left.arrow.right",^(__unused UIButton *button){
        SS17TranslationCard *card = weak;
        if (![card valid]) return;
        card->_chinese = !card->_chinese; [card present];
    });
    swap.titleLabel.font = [UIFont systemFontOfSize:14];
    UILabel *source = SSCardLabel(_original,17,UIColor.labelColor);
    source.numberOfLines = _expandedText ? 0 : 1;
    UIButton *expand = SSCardButton(_expandedText ? @"收起" : @"更多",nil,^(UIButton *button){
        SS17TranslationCard *card = weak;
        if (!card) return;
        card->_expandedText = !card->_expandedText;
        source.numberOfLines = card->_expandedText ? 0 : 1;
        [button setTitle:card->_expandedText ? @"收起" : @"更多" forState:UIControlStateNormal];
    });
    [expand.widthAnchor constraintEqualToConstant:44].active = YES;
    UIView *line = [UIView new]; line.backgroundColor = UIColor.separatorColor;
    [line.heightAnchor constraintEqualToConstant:.5].active = YES;
    UILabel *to = SSCardLabel(_chinese ? @"中文（简体）" : @"英语（美国）",13,UIColor.systemBlueColor);
    _result = SSCardLabel(@"",17,UIColor.systemBlueColor);
    _play = SSCardButton(@"",@"play.circle.fill",^(UIButton *button){ [weak speak:button]; });
    _play.accessibilityLabel = @"朗读或停止朗读译文";
    [_play.widthAnchor constraintEqualToConstant:40].active = YES;
    _play.enabled = NO;
    UIStackView *box = SSCardStack(@[SSCardStack(@[from,swap],NO),SSCardStack(@[source,expand],NO),line,to,SSCardStack(@[_result,_play],NO)],YES);
    SSCardGroup(box); box.spacing = 4; box.layoutMargins = UIEdgeInsetsMake(2,13,8,10);
    [_list addArrangedSubview:box];
    _message = SSCardLabel(@"",14,UIColor.secondaryLabelColor);
    _copy = SSCardButton(@" 拷贝译文",@"doc.on.doc",^(__unused UIButton *button){
        SS17TranslationCard *card = weak;
        if (card) [card copyText:card->_translated];
    });
    _copy.enabled = NO;
    _retry = SSCardButton(@" 重试",@"arrow.clockwise",^(__unused UIButton *button){ [weak beginTranslation]; });
    _retry.enabled = NO;
    UIButton *original = SSCardButton(@" 拷贝原文",@"doc",^(__unused UIButton *button){ [weak copyText:source.text]; });
    UIStackView *actions = SSCardStack(@[_copy,original,_retry],NO);
    actions.distribution = UIStackViewDistributionFillEqually;
    actions.layer.cornerRadius = 12; actions.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    BOOL returning = _returningFromConfig;
    _returningFromConfig = NO;
    BOOL api = SSIsAPI(_engine);
    BOOL configured = !api || SSReadKeys(_engine-1)!=nil;
    if (!configured) {
        _result.text = @"当前应用尚未配置此服务";
        _message.text = @"可在这里配置当前应用的专用密钥，或选择 iOS 翻译。";
        [_list addArrangedSubview:SSCardButton(@"配置当前应用",nil,^(__unused UIButton *button){ [weak configureProvider]; })];
        [_list addArrangedSubview:_message];
        [_list addArrangedSubview:original];
        return;
    }
    if (_engine == SSEngineAppleOffline) {
        [_list addArrangedSubview:actions];
        [_list addArrangedSubview:_message];
        [self beginTranslation];
        return;
    }
    if (![self approved]) {
        _result.text = [NSString stringWithFormat:@"仅将上方文字发送给%@。%@",service,api ? @"可能产生 API 费用。" : @"不发送图片。"];
        UIButton *once = SSCardButton(@"仅本次翻译",nil,^(__unused UIButton *button){
            SS17TranslationCard *card = weak;
            if (![card valid] || card->_job) return;
            [card->_form removeFromSuperview]; card->_form = nil;
            [card beginTranslation];
        });
        UIButton *allow = SSCardButton(@"允许自动翻译",nil,^(__unused UIButton *button){
            SS17TranslationCard *card = weak;
            if (![card valid] || card->_job) return;
            [card setApproved:YES]; [card present];
        });
        UIStackView *approval = SSCardStack(@[once,allow],NO);
        approval.distribution = UIStackViewDistributionFillEqually;
        UILabel *scope = SSCardLabel(@"允许后，此应用中后续选文可自动发送到该引擎。可在卡片底部撤销。",13,UIColor.secondaryLabelColor);
        _form = SSCardStack(@[approval,scope],YES);
        [_list addArrangedSubview:_form];
    } else {
        _form = nil;
    }
    [_list addArrangedSubview:actions];
    [_list addArrangedSubview:_message];
    if ([self approved]) {
        [_list addArrangedSubview:SSCardButton(@"撤销此引擎的自动翻译授权",nil,^(__unused UIButton *button){
            [weak setApproved:NO]; [weak present];
        })];
    }
    if (api) [_list addArrangedSubview:SSCardButton(@"管理此应用的 API 配置",nil,^(__unused UIButton *button){ [weak configureProvider]; })];
    if (returning && [self approved]) {
        _result.text = @"已返回，点「翻译」重新发送选文。";
        [_retry setTitle:@" 翻译" forState:UIControlStateNormal];
        _retry.enabled = YES;
    } else if ([self approved]) {
        [self beginTranslation];
    }
}
@end
