#import "SSTranslateSettings.h"
#import <notify.h>
#import "../Shared/SSLanguages.h"
static NSArray *SSModes(void) { return @[@"系统默认",@"离线优先",@"请求仅离线"]; }
#import "../Shared/SSProvider.h"
#import "../Shared/SSDirectConfig.h"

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
    id saved = SSSharedProvider() ?: @"apple";
    SSWriteProvider(saved);
    NSUInteger index = [SSTIDs() indexOfObject:saved ?: @"apple"];
    self.activeEngine = self.selectedEngine = index == NSNotFound ? 0 : index;
    self.title = @"默认翻译引擎";
    if (self.navigationController.viewControllers.firstObject == self && self.navigationController.presentingViewController)
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closePanel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refreshSettings)];
    if (self.activeEngine) [self refreshSettings];
}
- (void)setDefaultIndex:(NSInteger)index {
    if (!SSWriteProvider(SSTIDs()[index])) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"默认引擎保存失败，请重试。" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    CFPreferencesSetAppValue(CFSTR("translationProvider"), (__bridge CFStringRef)SSTIDs()[index], CFSTR(APELIN_PACKAGE_ID));
    CFPreferencesAppSynchronize(CFSTR(APELIN_PACKAGE_ID));
    self.activeEngine = self.selectedEngine = index;
    self.notice = nil;
    notify_post(APELIN_PACKAGE_ID "/changed");
}
- (void)closePanel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)refreshSettings {
    NSString *issue = nil;
    NSString *engine = SSTIDs()[self.selectedEngine];
    NSDictionary *cfg = self.selectedEngine ? SSDirectRead(engine,&issue) : nil;
    self.configured = [NSSet setWithArray:cfg.allKeys ?: @[]];
    self.notice = issue;
    [self.tableView reloadData];
}
- (void)languageMessage:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *a = [UIAlertController alertControllerWithTitle:text message:nil preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    });
}
- (void)saveLanguage:(id)value slot:(NSInteger)slot {
    NSMutableDictionary *prefs = [SSLanguagePrefs() mutableCopy];
    NSArray *keys = SSLangKeys();
    if (slot < 2 && [value[0] caseInsensitiveCompare:prefs[keys[1-slot]][0]] == NSOrderedSame) {
        prefs[keys[1-slot]] = prefs[keys[slot]];
    }
    prefs[keys[slot]] = value;
    NSString *path = [SSProviderPath() stringByAppendingString:@".languages.plist"];
    if (!path || ![prefs writeToFile:path atomically:YES]) { [self languageMessage:@"未能保存语言设置"]; return; }
    CFPreferencesSetAppValue(CFSTR("SSLanguageOptions"),(__bridge CFDictionaryRef)prefs,CFSTR(APELIN_PACKAGE_ID));
    CFPreferencesAppSynchronize(CFSTR(APELIN_PACKAGE_ID));
    notify_post(APELIN_PACKAGE_ID "/changed");
    [self.tableView reloadData];
}
- (void)customLanguage:(NSInteger)slot {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"自定义语言" message:@"填写语言标记，例如 sv。下方服务代码留空时，百度和有道沿用语言标记，DeepL 使用大写。请确认服务支持此语言。" preferredStyle:UIAlertControllerStyleAlert];
    for (NSString *label in @[@"语言标记（必填）",@"百度目标代码",@"有道目标代码",@"DeepL 目标代码"]) {
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
            f.placeholder = label; f.autocorrectionType = UITextAutocorrectionTypeNo;
            f.autocapitalizationType = UITextAutocapitalizationTypeNone; f.keyboardType = UIKeyboardTypeASCIICapable;
            f.smartDashesType = UITextSmartDashesTypeNo;
        }];
    }
    __weak UIAlertController *weak = a;
    [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSMutableArray<NSString *> *fields = [NSMutableArray array];
        for (UITextField *f in weak.textFields) {
            NSString *v = [f.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
            if (v.length && !SSCodeValid(v)) { [self languageMessage:@"请使用字母和短横线组成的语言代码"]; return; }
            [fields addObject:v];
        }
        if (fields.count != 4 || !fields[0].length) { [self languageMessage:@"请填写语言标记"]; return; }
        NSString *tag = fields[0];
        NSArray *base = @[tag,tag,tag,tag,tag.uppercaseString];
        for (NSArray *r in SSLangRows()) if ([tag caseInsensitiveCompare:r[0]]==NSOrderedSame) { base=r; break; }
        NSMutableArray *row = [base mutableCopy];
        for (NSInteger i=1;i<4;i++) if (fields[i].length) row[i+1]=fields[i];
        row[1] = [@"自定义 · " stringByAppendingString:row[0]];
        [self saveLanguage:row slot:slot];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)pickLanguage:(NSIndexPath *)ip {
    NSInteger slot = ip.row;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@[@"第一语言",@"第二语言",@"Apple 翻译偏好"][slot] message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    if (slot == 2) {
        for (NSInteger i=0;i<3;i++) [a addAction:[UIAlertAction actionWithTitle:SSModes()[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { [self saveLanguage:@(i) slot:slot]; }]];
    } else {
        [a addAction:[UIAlertAction actionWithTitle:@"自定义语言…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self customLanguage:slot]; });
        }]];
        for (NSArray *row in SSLangRows()) [a addAction:[UIAlertAction actionWithTitle:row[1] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { [self saveLanguage:row slot:slot]; }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.tableView;
    a.popoverPresentationController.sourceRect = [self.tableView rectForRowAtIndexPath:ip];
    [self presentViewController:a animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.selectedEngine ? 3 : 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { if (section==1) return 3; return section ? SSTFields(self.selectedEngine).count+3 : 4; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 1) return @"翻译语言与 Apple 偏好";
    return section ? [SSTNames()[self.selectedEngine] stringByAppendingString:@" · API"] : @"当前使用的引擎带有勾选标记";
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (!section) return @"点选即设为默认。使用第三方翻译时，点翻译即把选文发送给所选服务商，可能产生费用。";
    if (section==1) return @"选文为第一语言时译到第二语言，否则译到第一语言。选中另一栏的语言会自动互换。Apple 面板可能沿用系统语言；离线优先允许联网，请求仅离线需要下载语言包，实际行为由系统决定。";
    if (self.notice) return self.notice;
    return @[@"",@"请开通百度通用文本翻译服务。",@"请填写有道智云文本翻译应用的凭据。",@"支持 DeepL API Free 和 Pro。"] [self.selectedEngine];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    NSInteger i = self.selectedEngine;
    if (ip.section==1) {
        NSDictionary *prefs=SSLanguagePrefs();
        id value=prefs[SSLangKeys()[ip.row]];
        c.textLabel.text=@[@"第一语言",@"第二语言",@"Apple 翻译偏好"][ip.row];
        c.detailTextLabel.text=ip.row==2 ? SSModes()[[value integerValue]] : value[1];
        c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    } else if (!ip.section) {
        c.textLabel.text = SSTNames()[ip.row];
        if (ip.row == self.activeEngine) c.accessoryType = UITableViewCellAccessoryCheckmark;
        if (ip.row == i && i != self.activeEngine) c.detailTextLabel.text = @"配置中";
    } else {
        NSInteger n = SSTFields(i).count;
        if (ip.row < n) {
            c.textLabel.text = SSTLabels(i)[ip.row];
            c.detailTextLabel.text = [self.configured containsObject:SSTFields(i)[ip.row]] ? @"已保存" : @"未填写";
        } else {
            c.textLabel.text = @[@"填写或修改凭据",@"打开官方 API 页面",@"清除此引擎凭据"][ip.row-n];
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
    NSString *error = SSDirectSave(SSTIDs()[i],changes,remove);
    [self refreshSettings];
    self.notice = error ?: (remove ? @"凭据已清除。" : @"已保存。选词后点翻译即可。" );
    [self.tableView reloadData];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tableView deselectRowAtIndexPath:ip animated:YES];
    if (ip.section==1) { [self pickLanguage:ip]; return; }
    if (!ip.section) {
        [self setDefaultIndex:ip.row];
        [self refreshSettings];
        return;
    }
    NSInteger i = self.selectedEngine, n = SSTFields(i).count;
    if (ip.row == n+1) {
        NSString *url = @[@"", @"https://fanyi-api.baidu.com/product/11", @"https://ai.youdao.com/console/#/app-overview", @"https://www.deepl.com/pro-api"][i];
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:url] options:@{} completionHandler:nil];
        return;
    }
    BOOL remove = ip.row == n+2;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SSTNames()[i] message:remove ? @"默认引擎保持不变。再次使用该引擎前需要重新填写凭据。" : @"留空保留原值。凭据保存在设备共享配置文件，能读取该文件的应用也能读取密钥。点翻译即发送选文。" preferredStyle:UIAlertControllerStyleAlert];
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
    [alert addAction:[UIAlertAction actionWithTitle:remove ? @"清除" : @"保存凭据" style:remove ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSMutableArray *values = [NSMutableArray array];
        for (UITextField *field in weakAlert.textFields) [values addObject:[field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @""];
        if (remove || values.count == (NSUInteger)n) [self commitEngine:i values:values remove:remove];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end