#import "SSOnlineReview.h"
#import "../Sources/SSNativeTranslation.h"
#import "../Sources/SSOnlineTranslation.h"
#import "../Sources/SSTranslationTask.h"

@implementation SS17OnlineReviewController {
    SSOnlineEngine _engine;
    UISegmentedControl *_direction;
    UILabel *_note;
    UITextView *_source, *_result;
    UIButton *_send, *_copy;
    SS17TranslationTask *_task;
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
    [self directionChanged];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reviewBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reviewBackground:) name:UIScreenCapturedDidChangeNotification object:nil];
}
- (void)clearWork {
    [_task cancel]; _task = nil;
}
- (void)closeReview {
    [self clearWork];
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)reviewBackground:(__unused NSNotification *)note {
    [self clearWork];
    _source.text = @""; _result.text = @"";
    _note.text = @"测试已停止，切换语言方向可重新测试。";
    [self refreshActions];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated]; [self clearWork];
}
- (BOOL)available {
    return self.viewIfLoaded.window && SSOnlineWindow(self.view.window) && _engine != SSEngineNone && SSCurrentEngine() == _engine;
}
- (void)refreshActions {
    _direction.enabled = !_task;
    _copy.enabled = !_task && _result.text.length > 0;
    _send.enabled = _task || (_source.text.length > 0 && _engine != SSEngineNone);
    NSString *title = [NSString stringWithFormat:@"测试%@",SSEngineTitle(_engine)];
    [_send setTitle:_task ? @"取消请求" : title forState:UIControlStateNormal];
}
- (void)directionChanged {
    _source.text = _direction.selectedSegmentIndex == 0 ? @"Good morning." : @"今天天气很好。";
    _result.text = @"";
    if (_engine == SSEngineAppleOffline) _note.text = @"使用设备端翻译测试例句，请先下载中英文语言包。";
    else _note.text = SSIsAPI(_engine) ? @"仅发送上方测试例句，可能产生费用。识屏选文请在原应用内翻译。" : @"点击测试后，Apple 将在线处理例句。";
    [self refreshActions];
}
- (void)copyResult {
    if (_task || !_result.text.length || ![self available]) return;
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
- (void)submitOrCancel {
    if (_task) { [self complete:nil error:@"已取消，已发出的请求可能计费。"]; return; }
    if (![self available]) { _note.text = @"请核对当前引擎或窗口状态。"; return; }
    _result.text = @"";
    if (_engine == SSEngineApple) {
        if (!SSOpenNativeTranslation(_source)) _note.text = @"请长按例句，在系统选区菜单点「翻译」。";
        return;
    }
    _task = [[SS17TranslationTask alloc] initWithWindow:self.view.window engine:_engine];
    [self refreshActions];
    __weak typeof(self) weak = self;
    [_task start:_source.text chinese:_direction.selectedSegmentIndex==0 progress:^(__unused NSUInteger n,__unused NSUInteger total) {
        SS17OnlineReviewController *owner = weak;
        if (owner) owner->_note.text = @"正在测试…";
    } reply:^(NSString *result,NSString *error){ [weak complete:result error:error]; }];
}
@end
