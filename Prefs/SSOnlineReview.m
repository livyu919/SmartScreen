#import "SSOnlineReview.h"
#import "../Sources/SSOnlineTranslation.h"
#import "SSCloud.h"
#import "SSKeys.h"

@implementation SS17OnlineReviewController {
    SSOnlineEngine _engine;
    UISegmentedControl *_direction;
    UILabel *_note;
    UITextView *_source, *_result;
    UIButton *_load, *_sample, *_send, *_copy;
    NSInteger _pasteRevision;
    NSTimeInterval _expires;
    BOOL _busy;
    NSUInteger _generation;
    NSURLSessionDataTask *_task;
    SS17AppleOnline *_apple;
}
static UIButton *SSReviewButton(NSString *name, id target, SEL action) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:name forState:UIControlStateNormal];
    [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    [b.heightAnchor constraintGreaterThanOrEqualToConstant:40].active = YES;
    return b;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    _engine = SSCurrentEngine();
    self.title = SSEngineTitle(_engine);
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(closeReview)];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    UIStackView *list = [UIStackView new]; list.axis = UILayoutConstraintAxisVertical; list.spacing = 9;
    list.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:list];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [list.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [list.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [list.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [list.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8]]];
    _direction = [[UISegmentedControl alloc] initWithItems:@[@"英译中",@"中译英"]];
    _direction.selectedSegmentIndex = 0;
    [_direction addTarget:self action:@selector(directionChanged) forControlEvents:UIControlEventValueChanged];
    [list addArrangedSubview:_direction];
    _sample = SSReviewButton(@"使用测试例句",self,@selector(useSample));
    _load = SSReviewButton(@"载入选文",self,@selector(loadSelection));
    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[_load,_sample]];
    actions.distribution = UIStackViewDistributionFillEqually;
    _load.hidden = !SSIsAPI(_engine);
    [list addArrangedSubview:actions];
    _source = [UITextView new]; _result = [UITextView new];
    for (UITextView *view in @[_source,_result]) {
        view.font = [UIFont systemFontOfSize:17]; view.editable = NO;
        view.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        view.layer.cornerRadius = 12; view.textContainerInset = UIEdgeInsetsMake(12,8,12,8);
    }
    _source.accessibilityLabel = @"待发送原文"; _result.accessibilityLabel = @"译文";
    [list addArrangedSubview:_source];
    _note = [UILabel new]; _note.font = [UIFont systemFontOfSize:14]; _note.numberOfLines = 0;
    _note.textColor = UIColor.secondaryLabelColor; [list addArrangedSubview:_note];
    _send = SSReviewButton(@"发送",self,@selector(submitOrCancel));
    _send.backgroundColor = UIColor.systemBlueColor; _send.tintColor = UIColor.whiteColor;
    _send.layer.cornerRadius = 11;
    [list addArrangedSubview:_send]; [list addArrangedSubview:_result];
    [_source.heightAnchor constraintEqualToAnchor:_result.heightAnchor].active = YES;
    _copy = SSReviewButton(@"复制译文",self,@selector(copyResult)); [list addArrangedSubview:_copy];
    [self useSample];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reviewBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reviewBackground:) name:UIScreenCapturedDidChangeNotification object:nil];
}
- (void)clearWork {
    _generation++;
    [_task cancel]; _task = nil;
    [_apple cancel]; _apple = nil;
    _busy = NO;
}
- (void)closeReview {
    [self clearWork];
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)reviewBackground:(__unused NSNotification *)note {
    [self clearWork];
    _source.text = @""; _result.text = @""; _expires = 0;
    _note.text = @"已清除本次内容，请重新选择。";
    [self refreshActions];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated]; [self clearWork];
}
- (BOOL)available {
    return self.viewIfLoaded.window && SSOnlineWindow(self.view.window) && _engine != SSEngineNone && SSCurrentEngine() == _engine;
}
- (void)refreshActions {
    _load.enabled = _sample.enabled = _direction.enabled = !_busy;
    _copy.enabled = !_busy && _result.text.length > 0;
    _send.enabled = _busy || (_source.text.length > 0 && _engine != SSEngineNone);
    NSString *title = [NSString stringWithFormat:@"发送给%@",SSEngineTitle(_engine)];
    [_send setTitle:_busy ? @"取消请求" : title forState:UIControlStateNormal];
}
- (void)useSample {
    _expires = 0;
    _source.text = _direction.selectedSegmentIndex == 0 ? @"Good morning." : @"今天天气很好。";
    [self directionChanged];
}
- (void)directionChanged {
    if (!_expires) _source.text = _direction.selectedSegmentIndex == 0 ? @"Good morning." : @"今天天气很好。";
    _result.text = @"";
    _note.text = SSIsAPI(_engine) ? (_expires ? @"请核对原文和方向。发送后可能产生 API 费用。" : @"当前为测试例句。可载入识屏选文，发送后可能产生 API 费用。") : @"点击发送后，Apple 将在线处理例句。";
    [self refreshActions];
}
- (void)loadSelection {
    if (_busy || ![self available] || !SSIsAPI(_engine)) return;
    _source.text = @""; _result.text = @""; _expires = 0;
    [self refreshActions];
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    NSInteger revision = pb.changeCount;
    NSData *data = [pb dataForPasteboardType:SSOnlineItemType];
    if (!data.length || data.length > 131072 || revision != pb.changeCount) {
        _note.text = @"未找到有效请求，请从识屏面板重新发起。"; return;
    }
    id item = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:nil];
    if (![item isKindOfClass:NSDictionary.class] || ![item[@"text"] isKindOfClass:NSString.class] ||
        ![item[@"provider"] isEqual:@(_engine)] || ![item[@"time"] isKindOfClass:NSNumber.class] ||
        ![item[@"toChinese"] isKindOfClass:NSNumber.class]) {
        _note.text = @"引擎与请求不匹配，请重新发起。"; return;
    }
    NSString *text = item[@"text"];
    NSTimeInterval timestamp = [item[@"time"] doubleValue], now = NSDate.date.timeIntervalSince1970;
    if (!(timestamp <= now && timestamp + SSOnlineLifetime > now) || !text.length ||
        [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > SSOnlineMaxBytes) {
        _note.text = @"请求已过期或文本过长。"; return;
    }
    _pasteRevision = revision; _expires = timestamp + SSOnlineLifetime;
    _direction.selectedSegmentIndex = [item[@"toChinese"] boolValue] ? 0 : 1;
    _source.text = text;
    [_source setContentOffset:CGPointZero animated:NO];
    [self directionChanged];
}
- (void)copyResult {
    if (_busy || !_result.text.length || ![self available]) return;
    [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":_result.text}] options:@{UIPasteboardOptionLocalOnly:@YES}];
    _note.text = @"已复制译文";
}
- (void)complete:(NSString *)output error:(NSString *)message {
    [self clearWork];
    _result.text = message ? @"" : output;
    [_result setContentOffset:CGPointZero animated:NO];
    _note.text = message ?: @"翻译完成";
    [self refreshActions];
}
- (void)process:(NSArray<NSString *> *)chunks at:(NSUInteger)index result:(NSMutableString *)output generation:(NSUInteger)ticket {
    if (!_busy || ticket != _generation) return;
    if (![self available]) { [self complete:nil error:@"窗口或引擎已更改，请重试。"]; return; }
    NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    while (index < chunks.count && ![chunks[index] stringByTrimmingCharactersInSet:space].length) {
        [output appendString:chunks[index++]];
    }
    if (index == chunks.count) { [self complete:output.copy error:nil]; return; }
    NSString *part = chunks[index];
    NSString *text = [part stringByTrimmingCharactersInSet:space];
    NSRange body = [part rangeOfString:text options:NSLiteralSearch];
    if (body.location == NSNotFound || [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 5000) {
        [self complete:nil error:@"请分段选择后重试。"]; return;
    }
    _note.text = [NSString stringWithFormat:@"正在翻译 %lu / %lu…",(unsigned long)index+1,(unsigned long)chunks.count];
    BOOL chinese = _direction.selectedSegmentIndex == 0;
    __weak typeof(self) weak = self;
    SSOnlineReply done = ^(NSString *value, NSString *error) {
        SS17OnlineReviewController *owner = weak;
        if (!owner || !owner->_busy || owner->_generation != ticket) return;
        if (![owner available]) { [owner complete:nil error:@"窗口或引擎已更改，请重试。"]; return; }
        if (!value.length || error) { [owner complete:nil error:error ?: @"未收到译文。"]; return; }
        [output appendString:[part substringToIndex:body.location]];
        [output appendString:value];
        [output appendString:[part substringFromIndex:NSMaxRange(body)]];
        int64_t wait = (owner->_engine == SSEngineBaidu && index+1 < chunks.count) ? 1100*NSEC_PER_MSEC : 0;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,wait),dispatch_get_main_queue(), ^{
            [weak process:chunks at:index+1 result:output generation:ticket];
        });
    };
    if (_engine == SSEngineApple) {
        _apple = [SS17AppleOnline new];
        [_apple startText:text toChinese:chinese reply:done];
    } else if (SSIsAPI(_engine)) {
        NSInteger provider = _engine - 1;
        NSDictionary *keys = SSReadKeys(provider);
        if (!keys) { [self complete:nil error:@"请先在智慧识屏设置中配置所选服务的 API 凭据。"]; return; }
        _task = SSCloudStart(provider,text,chinese,keys[@"id"],keys[@"key"],done);
    } else [self complete:nil error:@"请先选择翻译引擎。"];
}
- (void)submitOrCancel {
    if (_busy) { [self complete:nil error:@"已取消，已发出的请求可能计费。"]; return; }
    if (![self available]) { _note.text = @"请核对当前引擎或窗口状态。"; return; }
    if (_expires && (_expires <= NSDate.date.timeIntervalSince1970 || UIPasteboard.generalPasteboard.changeCount != _pasteRevision)) {
        _note.text = @"选文已更改或过期，请重新载入。"; return;
    }
    NSString *text = _source.text.copy;
    if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) return;
    _generation++; _busy = YES; _result.text = @"";
    [self refreshActions];
    [self process:SSOnlineChunks(text) at:0 result:[NSMutableString string] generation:_generation];
}
@end
