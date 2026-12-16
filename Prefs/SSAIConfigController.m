#import <UIKit/UIKit.h>
#import "SSAIService.h"
#import "../Shared/SSBroker.h"

@interface SSAIConfigController : UITableViewController
@end
@implementation SSAIConfigController {
    NSUserDefaults *_prefs;
    NSURLSessionDataTask *_task;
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
- (void)authorize:(BOOL)allow {
    NSString *key=@"", *model=[_prefs stringForKey:@"SSAIModel"];
    if (allow && (!model.length || SSAISecret(self.base,nil,&key))) { [self alert:@"请先保存密钥和模型" message:nil copyable:NO]; return; }
    NSDictionary *request=@{@"op":@"aiSave",@"key":key,@"model":allow ? model : @"",@"base":allow ? self.base : @"https://api.openai.com/v1"};
    SSCallBroker(request,^(NSDictionary *response){
        if (!response[@"ok"]) [self alert:allow ? @"拖动授权失败" : @"代理撤销失败" message:response[@"error"] ?: @"请检查本机服务" copyable:NO];
        else [self alert:allow ? @"已授权拖动调用" : @"已撤销拖动授权" message:nil copyable:NO];
    });
}
- (NSInteger)tableView:(__unused UITableView *)tv numberOfRowsInSection:(__unused NSInteger)s { return 11; }
- (NSString *)tableView:(__unused UITableView *)tv titleForFooterInSection:(__unused NSInteger)s {
    return @"支持 OpenAI 兼容接口。使用 KaikeyAI 时先填写其 HTTPS 地址，再保存对应密钥。更换地址会清除旧密钥和模型。测试连接只读取模型列表。\n\n授权后本机代理另存一份密钥，前台应用可通过代理调用模型，可能产生费用。更换配置请先撤销授权并重新授权。选中词块或打开单图后长按拖动，松手后确认发送。";
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell=[tv dequeueReusableCellWithIdentifier:@"ai"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ai"];
    cell.textLabel.text = @[@"API 地址",@"API Key",@"清除密钥",@"手动填写模型",@"获取并选择模型",@"测试连接",@"自定义提示词",@"粘贴选文并处理",@"已缓存模型",@"授权前台应用拖动调用 AI",@"撤销拖动授权"][path.row];
    cell.detailTextLabel.text=nil; cell.detailTextLabel.numberOfLines=2;
    cell.textLabel.textColor=path.row==2 ? UIColor.systemRedColor : UIColor.labelColor;
    switch (path.row) {
        case 0: cell.detailTextLabel.text=self.base; break;
        case 1: cell.detailTextLabel.text=SSAISecret(self.base,nil,NULL)==0 ? @"已保存 · 点击替换" : @"未配置或钥匙串不可用"; break;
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
- (void)pick:(NSArray *)models {
    if (!models.count) { [self alert:@"暂无模型" message:@"请获取模型或手动填写。" copyable:NO]; return; }
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"选择模型" message:nil preferredStyle:UIAlertControllerStyleAlert];
    for (NSString *m in models) [a addAction:[UIAlertAction actionWithTitle:m style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){
        [self->_prefs setObject:m forKey:@"SSAIModel"]; [self.tableView reloadData];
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
    _task=[SSAIService request:self.base model:[_prefs stringForKey:@"SSAIModel"] prompt:prompt text:text done:^(id result,NSString *issue){
        SSAIConfigController *page=weak;
        if (!page || page->_generation!=ticket) return;
        [page cancel];
        if (issue) [page alert:@"请求失败" message:issue copyable:NO];
        else if (text) [page alert:@"AI 结果" message:result copyable:YES];
        else if (test) [page alert:@"模型接口连接成功" message:@"未测试对话权限，未发送选文。" copyable:NO];
        else { [page->_prefs setObject:result forKey:@"SSAIFetchedModels"]; [page pick:result]; }
    }];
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
- (void)save:(NSString *)value row:(NSInteger)i {
    if (i==7) { [self chooseTask:value]; return; }
    NSString *v=[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (i==0) {
        NSString *base=SSAIBase(v);
        if (!base) { [self alert:@"请输入有效的 HTTPS 地址" message:nil copyable:NO]; return; }
        if ([base isEqual:self.base]) return;
        OSStatus s=SSAISecret(self.base,@"",NULL);
        if (s && s!=errSecItemNotFound) { [self alert:@"无法删除原密钥" message:nil copyable:NO]; return; }
        [_prefs removeObjectForKey:@"SSAIModel"]; [_prefs removeObjectForKey:@"SSAIFetchedModels"];
        [_prefs setObject:base forKey:@"SSAIEndpoint"];
    } else if (i==1 || i==2) {
        if (i==1 && (!v.length || [v rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound)) { [self alert:@"密钥不能为空或包含空白" message:nil copyable:NO]; return; }
        OSStatus status=SSAISecret(self.base,i==2 ? @"" : v,NULL);
        if (status && !(i==2 && status==errSecItemNotFound)) [self alert:@"钥匙串操作失败" message:[NSString stringWithFormat:@"错误 %d",(int)status] copyable:NO];
    } else [_prefs setObject:v forKey:i==3 ? @"SSAIModel" : @"SSAIPrompt"];
    if (i<=2) [self authorize:NO];
    [self.tableView reloadData];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tv deselectRowAtIndexPath:path animated:YES]; if (_task) return;
    NSInteger i=path.row;
    if (i==9 || i==10) { [self authorize:i==9]; return; }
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
