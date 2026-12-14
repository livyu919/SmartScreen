#import "SSTranslateSettings.h"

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
@end

@implementation SSTranslateSettingsController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"翻译引擎";
    if (self.navigationController.viewControllers.firstObject == self && self.navigationController.presentingViewController)
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closePanel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refreshSettings)];
    [self refreshSettings];
}
- (void)closePanel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)refreshSettings {
    OSStatus status;
    NSDictionary *p = SSTRead(&status);
    self.activeEngine = p ? [SSTIDs() indexOfObject:p[@"TranslateEngine"]] : NSNotFound;
    self.selectedEngine = self.activeEngine == NSNotFound ? 0 : self.activeEngine;
    self.notice = status ? [NSString stringWithFormat:@"无法读取钥匙串（%d），请检查访问组并刷新。", (int)status] : nil;
    NSMutableSet *keys = [NSMutableSet set];
    for (NSString *key in p) if ([p[key] isKindOfClass:NSString.class] && [p[key] length]) [keys addObject:key];
    self.configured = keys;
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.selectedEngine ? 2 : 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section ? SSTFields(self.selectedEngine).count+3 : 4; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section ? [SSTNames()[self.selectedEngine] stringByAppendingString:@" · API"] : @"当前使用的引擎带有勾选标记";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (!section) return self.notice ?: @"Apple 原生翻译无需密钥。选择第三方引擎后，点击下方按钮保存并启用。";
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
            c.textLabel.text = @[@"填写凭据并启用",@"打开官方 API 页面",@"清除此引擎凭据"][ip.row-n];
            c.textLabel.textColor = ip.row == n+2 ? UIColor.systemRedColor : self.view.tintColor;
        }
    }
    return c;
}
- (void)commitEngine:(NSInteger)i values:(NSArray *)values remove:(BOOL)remove {
    OSStatus status;
    NSMutableDictionary *p = [SSTRead(&status) mutableCopy];
    if (p) {
        NSArray *keys = SSTFields(i);
        if (remove) {
            [p removeObjectsForKeys:keys];
            if ([p[@"TranslateEngine"] isEqual:SSTIDs()[i]]) p[@"TranslateEngine"] = @"apple";
        } else {
            for (NSUInteger j=0; j<keys.count; j++) {
                if ([values[j] length]) p[keys[j]] = values[j];
                if (![p[keys[j]] isKindOfClass:NSString.class] || ![p[keys[j]] length]) {
                    self.notice = [@"请填写 " stringByAppendingString:SSTLabels(i)[j]];
                    [self.tableView reloadData]; return;
                }
            }
            p[@"TranslateEngine"] = SSTIDs()[i];
        }
        status = SSTSave(p);
    }
    if (status) {
        self.notice = [NSString stringWithFormat:@"钥匙串操作失败（%d），请检查访问组。", (int)status];
        [self.tableView reloadData];
    } else [self refreshSettings];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tableView deselectRowAtIndexPath:ip animated:YES];
    if (!ip.section) {
        if (ip.row == 0) { [self commitEngine:0 values:@[] remove:NO]; return; }
        self.selectedEngine = ip.row;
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
    [alert addAction:[UIAlertAction actionWithTitle:remove ? @"清除" : @"保存并启用" style:remove ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSMutableArray *values = [NSMutableArray array];
        for (UITextField *field in weakAlert.textFields) [values addObject:[field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @""];
        if (remove || values.count == (NSUInteger)n) [self commitEngine:i values:values remove:remove];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end