#import <UIKit/UIKit.h>
#import "../Shared/SSBroker.h"
#import "SSAIService.h"

@interface SSAIConfigController : UITableViewController
@end
@implementation SSAIConfigController {
    NSUserDefaults *_prefs;
    dispatch_block_t _task;
    NSUInteger _generation;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"AI 设置";
    _prefs = [[NSUserDefaults alloc] initWithSuiteName:@"com.user.smartscreen.ai"];
    [_prefs registerDefaults:@{@"SSAIEndpoint":@"https://api.openai.com/v1",@"SSAIModel":@"",@"SSAIPrompt":@""}];
}
- (void)cancel { ++_generation; [_task cancel]; _task=nil; self.navigationItem.rightBarButtonItem=nil; self.title=@"AI 设置"; }
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; [self cancel]; }
- (NSString *)base { return SSAIBase([_prefs stringForKey:@"SSAIEndpoint"]); }
- (NSInteger)tableView:(__unused UITableView *)tv numberOfRowsInSection:(__unused NSInteger)s { return 9; }
- (NSString *)tableView:(__unused UITableView *)tv titleForFooterInSection:(__unused NSInteger)s {
    return @"支持 OpenAI 兼容接口。API 地址、模型与提示词保存在智慧识屏插件设置中；API Key 由插件写入本机专用钥匙串组，SpringBoard 桌宠宿主读取同一凭据并使用 NSURLSession 请求。更换地址会清除旧密钥和模型。测试连接及获取模型列表也由 SpringBoard 发起 HTTPS 请求。\n\n识屏时，选中词块或打开单图后长按拖动，松手确认发送。发送前显示内容与费用提示。AI 请求可能产生费用。";
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell=[tv dequeueReusableCellWithIdentifier:@"ai"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ai"];
    cell.textLabel.text = @[@"API 地址",@"API Key",@"清除密钥",@"手动填写模型",@"获取并选择模型",@"测试连接",@"自定义提示词",@"粘贴选文并处理",@"已缓存模型"][path.row];
    cell.detailTextLabel.text=nil; cell.detailTextLabel.numberOfLines=2;
    cell.textLabel.textColor=path.row==2 ? UIColor.systemRedColor : UIColor.labelColor;
    switch (path.row) {
        case 0: cell.detailTextLabel.text=self.base; break;
        case 1: {
            NSString *base=self.base;
            SSCallBroker(@{@"op":@"aiKeyStatus",@"base":base,@"model":@""},^(NSDictionary *response){
                UITableViewCell *current=[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:0]];
                if (current) current.detailTextLabel.text=[response[@"configured"] boolValue] ? @"已保存 · 点击替换" : @"未配置";
            });
            cell.detailTextLabel.text=@"检查中…";
            break;
        }
        case 3: cell.detailTextLabel.text=[_prefs stringForKey:@"SSAIModel"]; break;
        case 6: cell.detailTextLabel.text=[_prefs stringForKey:@"SSAIPrompt"]; break;
        case 7: cell.detailTextLabel.text=@"翻译、总结、润色、解释、自定义"; break;
    }
    return cell;
}
- (void)alert:(NSString *)title message:(NSString *)message copyable:(BOOL)copyable {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    if (copyable) [a addAction:[UIAlertAction actionWithTitle:@"复制结果" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){
        [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":message}] options:@{UIPasteboardOptionLocalOnly:@YES}];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)configureModel:(NSString *)model {
    SSCallBroker(@{@"op":@"aiConfigure",@"base":self.base,@"model":model ?: @""},^(__unused NSDictionary *response){});
}
- (void)pick:(NSArray *)models {
    if (!models.count) { [self alert:@"暂无模型" message:@"请获取模型或手动填写。" copyable:NO]; return; }
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"选择模型" message:nil preferredStyle:UIAlertControllerStyleAlert];
    for (NSString *m in models) [a addAction:[UIAlertAction actionWithTitle:m style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){
        [self->_prefs setObject:m forKey:@"SSAIModel"]; [self configureModel:m]; [self.tableView reloadData];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)run:(NSString *)text prompt:(NSString *)prompt test:(BOOL)test {
    if (_task || !self.base) return;
    NSUInteger ticket=++_generation;
    self.title=@"请求中…";
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    __weak typeof(self) weak=self;
    NSDictionary *request=@{@"op":@"aiRequest",@"mode":test ? @"test" : (text ? @"chat" : @"models"),@"base":self.base,@"model":[_prefs stringForKey:@"SSAIModel"] ?: @"",@"prompt":prompt ?: @"",@"text":text ?: @""};
    _task=SSCallBroker(request,^(NSDictionary *response){
        SSAIConfigController *page=weak;
        if (!page || page->_generation!=ticket) return;
        [page cancel];
        id result=response[@"result"];
        NSString *issue=response[@"error"];
        if (issue) [page alert:@"请求失败" message:issue copyable:NO];
        else if (text) [page alert:@"AI 结果" message:result copyable:YES];
        else if (test) [page alert:@"模型接口连接成功" message:@"已通过本机服务验证模型对话请求。" copyable:NO];
        else { [page->_prefs setObject:result forKey:@"SSAIFetchedModels"]; [page pick:result]; }
    });
}
- (void)chooseTask:(NSString *)text {
    NSString *model=[_prefs stringForKey:@"SSAIModel"];
    if (!text.length || !model.length) { [self alert:@"缺少选文或模型" message:@"请先配置模型并粘贴文字。" copyable:NO]; return; }
    NSString *note=[NSString stringWithFormat:@"%@\n模型：%@\n点击任务即发送下方文字，可能产生费用。\n\n%@",self.base,model,text];
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"确认发送" message:note preferredStyle:UIAlertControllerStyleAlert];
    NSArray *prompts=@[@"把选文翻译为简体中文，只输出译文。",@"把选文翻译为英语，只输出译文。",@"用中文简明总结选文。",@"润色选文，保持原意和语言。",@"用中文解释选文。",[_prefs stringForKey:@"SSAIPrompt"]];
    [@[@"译成中文",@"译成英语",@"总结",@"润色",@"解释",@"自定义"] enumerateObjectsUsingBlock:^(NSString *name,NSUInteger i,__unused BOOL *stop){
        if (![prompts[i] length]) return;
        [a addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){ [self run:text prompt:prompts[i] test:NO]; }]];
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)saveKey:(NSString *)key removing:(BOOL)remove {
    NSString *value=remove ? @"" : key;
    if (!remove && (!value.length || [value rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound)) { [self alert:@"密钥不能为空或包含空白" message:nil copyable:NO]; return; }
    NSDictionary *request=@{@"op":@"aiSave",@"base":self.base,@"model":@"",@"key":value};
    SSCallBroker(request,^(NSDictionary *response){
        if (!response[@"ok"]) [self alert:remove ? @"清除密钥失败" : @"保存密钥失败" message:response[@"error"] ?: @"请检查本机服务和钥匙串" copyable:NO];
        else { [self.tableView reloadData]; [self alert:remove ? @"密钥已清除" : @"密钥已由本机服务保存" message:nil copyable:NO]; }
    });
}
- (void)save:(NSString *)value row:(NSInteger)i {
    if (i==7) { [self chooseTask:value]; return; }
    NSString *v=[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (i==0) {
        NSString *base=SSAIBase(v);
        if (!base) { [self alert:@"请输入有效的 HTTPS 地址" message:nil copyable:NO]; return; }
        if ([base isEqual:self.base]) return;
        NSDictionary *clear=@{@"op":@"aiSave",@"base":self.base,@"model":@"",@"key":@""};
        SSCallBroker(clear,^(NSDictionary *response){
            if (!response[@"ok"]) { [self alert:@"无法清除原密钥" message:response[@"error"] ?: @"请检查本机服务" copyable:NO]; return; }
            SSCallBroker(@{@"op":@"aiConfigure",@"base":self.base,@"model":@""},^(__unused NSDictionary *cleared){
                [self->_prefs removeObjectForKey:@"SSAIModel"]; [self->_prefs removeObjectForKey:@"SSAIFetchedModels"];
                [self->_prefs setObject:base forKey:@"SSAIEndpoint"];
                [self configureModel:@""];
                [self.tableView reloadData];
            });
        });
        return;
    } else if (i==1) {
        [self saveKey:v removing:NO];
        return;
    } else if (i==2) {
        [self saveKey:@"" removing:YES];
        return;
    } else {
        NSString *model=i==3 ? v : [_prefs stringForKey:@"SSAIModel"] ?: @"";
        [_prefs setObject:v forKey:i==3 ? @"SSAIModel" : @"SSAIPrompt"];
        if (i==3) [self configureModel:model];
    }
    [self.tableView reloadData];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tv deselectRowAtIndexPath:path animated:YES]; if (_task) return;
    NSInteger i=path.row;
    if (i==4 || i==5) { [self run:nil prompt:nil test:i==5]; return; }
    if (i==8) { [self pick:[_prefs arrayForKey:@"SSAIFetchedModels"]]; return; }
    UIAlertController *a=[UIAlertController alertControllerWithTitle:[tv cellForRowAtIndexPath:path].textLabel.text message:i==0 ? @"更改接口会清除旧密钥和模型" : (i==1 ? self.base : nil) preferredStyle:UIAlertControllerStyleAlert];
    if (i!=2) [a addTextFieldWithConfigurationHandler:^(UITextField *f){
        f.secureTextEntry=i==1; f.autocorrectionType=UITextAutocorrectionTypeNo; f.autocapitalizationType=UITextAutocapitalizationTypeNone;
        if (i==0) f.text=self.base;
        if (i==3 || i==6) f.text=[self->_prefs stringForKey:i==3 ? @"SSAIModel" : @"SSAIPrompt"];
        if (i==7) f.placeholder=@"长按此处粘贴选文";
    }];
    __weak UIAlertController *weak=a;
    [a addAction:[UIAlertAction actionWithTitle:i==2 ? @"清除" : (i==7 ? @"下一步" : @"保存") style:i==2 ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){
        [self save:weak.textFields.firstObject.text ?: @"" row:i];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
