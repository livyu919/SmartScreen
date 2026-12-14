#import "SSTranslateSettings.h"
#import <notify.h>
#import "../Shared/SSBroker.h"

static NSArray *SSTNames(void) { return @[@"Apple 原生翻译", @"百度翻译", @"有道翻译", @"DeepL"]; }
static NSArray *SSTIDs(void) { return @[@"apple", @"baidu", @"youdao", @"deepl"]; }
static NSArray *SSTFields(NSInteger index) {
    return @[@[], @[@"TranslateBaiduAppID",@"TranslateBaiduSecret"],
        @[@"TranslateYoudaoAppKey", @"TranslateYoudaoAppSecret"], @[@"TranslateDeepLAuthKey"]][index];
}
static NSArray *SSTLabels(NSInteger index) {
    return @[@[],@[@"App ID",@"密钥"],@[@"App Key",@"App Secret"],@[@"Auth Key"]][index];
}
@interface SSTranslateSettingsController ()
@property(nonatomic) NSInteger selectedEngine;
@property(nonatomic) NSInteger activeEngine;
@property(nonatomic,copy) NSSet *configured;
@property(nonatomic,copy) NSString *notice;
@property(nonatomic,copy) dispatch_block_t cancelRequest;
@property(nonatomic) NSUInteger requestGeneration;
@end

@implementation SSTranslateSettingsController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    id saved = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("translationProvider"), CFSTR(APELIN_PACKAGE_ID)));
    NSUInteger index = [SSTIDs() indexOfObject:saved ?: @"apple"];
    self.activeEngine = self.selectedEngine = index == NSNotFound ? 0 : index;
    self.title = @"默认翻译引擎";
    if (self.navigationController.viewControllers.firstObject == self && self.navigationController.presentingViewController)
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closePanel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refreshSettings)];
    if (self.activeEngine) [self refreshSettings];
}
- (void)setDefaultIndex:(NSInteger)index {
    CFPreferencesSetAppValue(CFSTR("translationProvider"), (__bridge CFStringRef)SSTIDs()[index], CFSTR(APELIN_PACKAGE_ID));
    if (!CFPreferencesAppSynchronize(CFSTR(APELIN_PACKAGE_ID))) {
        self.notice = @"默认引擎保存失败，请重试。";
        return;
    }
    self.activeEngine = self.selectedEngine = index;
    self.notice = nil;
    notify_post(APELIN_PACKAGE_ID "/changed");
}
- (void)closePanel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)refreshSettings {
    [self sendRequest:@{@"op": @"status"}];
}
- (void)dealloc {
    if (_cancelRequest) _cancelRequest();
}
- (void)sendRequest:(NSDictionary *)request {
    NSUInteger generation = ++_requestGeneration;
    if (_cancelRequest) _cancelRequest();
    self.tableView.allowsSelection = NO;
    self.navigationItem.rightBarButtonItem.enabled = [request[@"op"] isEqual:@"status"];
    __weak typeof(self) weakSelf = self;
    self.cancelRequest = SSCallBroker(request, ^(NSDictionary *reply) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SSTranslateSettingsController *controller = weakSelf;
            if (!controller || generation != controller.requestGeneration) return;
            controller.cancelRequest = nil;
            controller.tableView.allowsSelection = YES;
            controller.navigationItem.rightBarButtonItem.enabled = YES;
            [controller applyReply:reply request:request];
        });
    });
}
- (void)applyReply:(NSDictionary *)reply request:(NSDictionary *)request {
    if (![reply isKindOfClass:NSDictionary.class]) reply = nil;
    NSString *error = reply[@"error"];
    NSString *engine = reply[@"TranslateEngine"];
    NSUInteger index = engine ? [SSTIDs() indexOfObject:engine] : NSNotFound;
    if (error || index == NSNotFound) {
        self.notice = [error isKindOfClass:NSString.class] && error.length
            ? [@"请求失败：" stringByAppendingString:error] : @"请求失败，请刷新重试。";
    } else {
        self.notice = nil;
        if ([request[@"op"] isEqual:@"save"]) {
            if ([request[@"remove"] boolValue]) {
                if ([request[@"engine"] isEqual:SSTIDs()[self.activeEngine]]) [self setDefaultIndex:0];
            } else if ([request[@"engine"] isEqual:engine]) {
                [self setDefaultIndex:index];
            } else self.notice = @"引擎未切换，请重试。";
        }
        NSMutableSet *configured = [NSMutableSet set];
        for (NSUInteger i = 1; i < SSTIDs().count; i++) {
            for (NSString *key in SSTFields(i)) {
                if ([reply[key] isEqual:@"已保存"]) [configured addObject:key];
            }
        }
        self.configured = configured;
    }
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.selectedEngine ? 2 : 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section ? SSTFields(self.selectedEngine).count+3 : 4; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section ? [SSTNames()[self.selectedEngine] stringByAppendingString:@" · API"] : @"当前使用的引擎带有勾选标记";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (!section) return self.notice ?: @"Apple Vision 在本机识字。Apple 翻译无需密钥。离线使用请在系统「设置 → 翻译」下载两种语言并开启设备端模式。第三方引擎需保存凭据后设为默认。";
    return @[@"",@"请开通百度通用文本翻译服务。",@"请填写有道智云文本翻译应用的凭据。",@"支持 DeepL API Free 和 Pro。"] [self.selectedEngine];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    NSInteger i = self.selectedEngine;
    if (!ip.section) {
        c.textLabel.text = SSTNames()[ip.row];
        if (ip.row == self.activeEngine) c.accessoryType = UITableViewCellAccessoryCheckmark;
        if (ip.row == i && i != self.activeEngine) c.detailTextLabel.text = @"配置中";
    } else {
        NSInteger n = SSTFields(i).count;
        if (ip.row < n) {
            c.textLabel.text = SSTLabels(i)[ip.row];
            c.detailTextLabel.text = [self.configured containsObject:SSTFields(i)[ip.row]] ? @"已保存" : @"未填写";
        } else {
            c.textLabel.text = @[@"配置并设为默认",@"打开官方 API 页面",@"清除此引擎凭据"][ip.row-n];
            c.textLabel.textColor = ip.row == n+2 ? UIColor.systemRedColor : self.view.tintColor;
        }
    }
    return c;
}
- (void)commitEngine:(NSInteger)i values:(NSArray *)values remove:(BOOL)remove {
    NSMutableDictionary *changes = [NSMutableDictionary dictionary];
    if (!remove) {
        NSArray *keys = SSTFields(i);
        for (NSUInteger j = 0; j < keys.count; j++) {
            if ([values[j] length]) changes[keys[j]] = values[j];
        }
    }
    [self sendRequest:@{@"op": @"save", @"engine": SSTIDs()[i],
                        @"values": [changes copy], @"remove": @(remove)}];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tableView deselectRowAtIndexPath:ip animated:YES];
    if (!ip.section) {
        if (ip.row == 0) {
            [self setDefaultIndex:0];
            [tableView reloadData];
            return;
        }
        self.selectedEngine = ip.row;
        if (!self.configured) [self refreshSettings];
        [tableView reloadData];
        [tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1] atScrollPosition:UITableViewScrollPositionNone animated:YES];
        return;
    }
    NSInteger i = self.selectedEngine, n = SSTFields(i).count;
    if (ip.row == n+1) {
        NSString *url = @[@"", @"https://fanyi-api.baidu.com/product/11", @"https://ai.youdao.com/console/#/app-overview", @"https://www.deepl.com/pro-api"][i];
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:url] options:@{} completionHandler:nil];
        return;
    }
    BOOL remove = ip.row == n+2;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SSTNames()[i] message:remove ? @"清除后，如该服务正在使用，将切换为 Apple 原生翻译。" : @"留空保留已保存的值。启用后，选中文字会发送给该服务。" preferredStyle:UIAlertControllerStyleAlert];
    if (!remove) for (NSInteger j=0; j<n; j++) {
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = SSTLabels(i)[j];
            field.secureTextEntry = (j==n-1);
            field.autocapitalizationType = UITextAutocapitalizationTypeNone;
            field.autocorrectionType = UITextAutocorrectionTypeNo;
            field.keyboardType = UIKeyboardTypeASCIICapable;
            field.smartQuotesType = UITextSmartQuotesTypeNo;
            field.smartDashesType = UITextSmartDashesTypeNo;
        }];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:remove ? @"清除" : @"保存并设为默认" style:remove ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSMutableArray *values = [NSMutableArray array];
        for (UITextField *field in weakAlert.textFields) [values addObject:[field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @""];
        if (remove || values.count == (NSUInteger)n) [self commitEngine:i values:values remove:remove];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end