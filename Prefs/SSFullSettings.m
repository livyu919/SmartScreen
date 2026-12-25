#import "SSFullSettings.h"
#import "../Shared/SSFullConfig.h"
@implementation SSFullSettings
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"全屏翻译设置"; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    NSString *key = SSFTSelected(s==1);
    return SSFTIDs(s==1).count + (key && ![key isEqual:@"apple"] ? 2 : 0);
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s ? @"全屏文字识别（OCR）" : @"全屏翻译引擎"; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s ? @"Vision 在本机识别。云端 OCR 将接收整张截图，凭据独立保存。" : @"与选词翻译共用同一服务的凭据及语言偏好。第三方翻译会接收识别出的全文。";
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    BOOL ocr = ip.section==1;
    NSArray *ids = SSFTIDs(ocr);
    NSString *current = SSFTSelected(ocr);
    if ((NSUInteger)ip.row < ids.count) {
        c.textLabel.text = SSFTName(ids[ip.row],ocr);
        if ([ids[ip.row] isEqual:current]) c.accessoryType=UITableViewCellAccessoryCheckmark;
    } else if ((NSUInteger)ip.row==ids.count) {
        NSString *err=nil;
        c.textLabel.text=ocr ? @"OCR 凭据" : @"翻译凭据";
        c.detailTextLabel.text=SSDirectRead(SSFTKey(current,ocr),&err) ? @"已保存" : (err ? @"读取失败" : @"未填写");
        c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    } else { c.textLabel.text=@"清除凭据"; c.textLabel.textColor=UIColor.systemRedColor; }
    return c;
}
- (void)warn:(NSString *)message {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:message message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    BOOL ocr=ip.section==1;
    NSArray *ids=SSFTIDs(ocr);
    if ((NSUInteger)ip.row<ids.count) {
        NSString *path=SSFTPath(ocr);
        if (!path || ![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL] || ![ids[ip.row] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL]) [self warn:@"保存引擎失败"];
        [t reloadData]; return;
    }
    NSString *engine=SSFTSelected(ocr);
    if (!engine || [engine isEqual:@"apple"]) { [t reloadData]; return; }
    NSString *key=SSFTKey(engine,ocr);
    NSArray *keys=SSDirectKeys(key);
    BOOL remove=(NSUInteger)ip.row>ids.count;
    NSString *label = [SSFTName(engine,ocr) stringByAppendingString:ocr ? @" OCR" : @"翻译"];
    NSString *note=remove ? (ocr ? @"确认清除此 OCR 的凭据？" : @"选词翻译也使用此密钥，确认清除？") : @"留空保留原值。可读取共享配置的进程也能读取密钥。";
    UIAlertController *a=[UIAlertController alertControllerWithTitle:label message:note preferredStyle:UIAlertControllerStyleAlert];
    NSArray *labels=ocr ? @{@"baidu":@[@"API Key",@"Secret Key"],@"youdao":@[@"应用 ID",@"应用密钥"],@"tencent":@[@"SecretId",@"SecretKey"],@"paddle":@[@"AI Studio Access Token"]}[engine] : (keys.count==1 ? @[@"Auth Key"] : @[@"App ID / App Key",@"密钥"]);
    if (!remove) for (NSUInteger i=0;i<keys.count;i++) [a addTextFieldWithConfigurationHandler:^(UITextField *field){
        field.placeholder=labels[i]; field.secureTextEntry=i==keys.count-1;
        field.autocapitalizationType=UITextAutocapitalizationTypeNone; field.autocorrectionType=UITextAutocorrectionTypeNo; field.smartDashesType=UITextSmartDashesTypeNo;
    }];
    __weak UIAlertController *weak=a;
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:remove ? @"清除" : @"保存" style:remove ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSMutableDictionary *values=[NSMutableDictionary dictionary];
        NSArray<UITextField *> *fields=weak.textFields;
        for (NSUInteger i=0;i<fields.count;i++) {
            NSString *value=[fields[i].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (value.length) values[keys[i]]=value;
        }
        NSString *err=SSDirectSave(key,values,remove);
        [t reloadData];
        if (err) dispatch_async(dispatch_get_main_queue(),^{ [self warn:err]; });
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
