#import "../Shared/SSAIWire.h"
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
    [_prefs registerDefaults:@{@"SSAIEndpoint":@"https://api.openai.com/v1",@"SSAIModel":@""}];
}
- (void)cancel { ++_generation; if (_task) _task(); _task=nil; self.navigationItem.rightBarButtonItem=nil; self.title=@"AI 设置"; }
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; [self cancel]; }
- (NSString *)base { return SSAIBase([_prefs stringForKey:@"SSAIEndpoint"]); }
- (NSInteger)tableView:(__unused UITableView *)tv numberOfRowsInSection:(__unused NSInteger)section { return 10; }
- (NSString *)tableView:(__unused UITableView *)tv titleForHeaderInSection:(__unused NSInteger)section { return @"AI 服务"; }
- (NSString *)tableView:(__unused UITableView *)tv titleForFooterInSection:(__unused NSInteger)section {
    return @"支持 OpenAI 兼容、Anthropic、Gemini 和元宝。元宝两项仅接受文字。本机服务将 API Key 保存在钥匙串中，并使用当前接口地址对应的密钥获取模型列表和测试模型。AI 面板的直连配置独立于插件设置，需在受信任的应用内单独填写。图片任务使用默认模型；截图问答直接分析图片；回答完整生成后显示。";
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell=[tv dequeueReusableCellWithIdentifier:@"ai"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ai"];
    cell.textLabel.text = @[@"API 地址",@"API Key",@"清除密钥",@"手动填写模型",@"获取并选择模型",@"测试模型",@"粘贴选文并处理",@"已缓存模型",@"密钥获取历史",@"保存 API Key 历史"][path.row];
    cell.detailTextLabel.text=nil; cell.detailTextLabel.numberOfLines=2;
    cell.textLabel.textColor=path.row==2 ? UIColor.systemRedColor : UIColor.labelColor;
    switch (path.row) {
        case 0: cell.detailTextLabel.text=self.base; break;
        case 1: {
            NSString *base=self.base; if(!base){cell.detailTextLabel.text=@"请重新选择地址";break;}
            NSString *historyModel=[_prefs stringForKey:@"SSAIModel"] ?: @"";
            SSCallBroker(@{ @"op":@"aiKeyStatus", @"base":base, @"model":historyModel },^(NSDictionary *response){
                UITableViewCell *current=[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:0]];
                if (!current) return;
                if (response[@"error"]) current.detailTextLabel.text=response[@"error"];
                else {
                    BOOL configured=[response[@"configured"] boolValue];
                    current.detailTextLabel.text=configured ? @"已保存 · 点击替换" : @"未配置";
                }
            });
            cell.detailTextLabel.text=@"检查中…";
            break;
        }
        case 3: if([SSWireKind(self.base) isEqual:@"agent"])cell.textLabel.text=@"填写 Agent ID"; else if([SSWireKind(self.base) isEqual:@"search"])cell.textLabel.text=@"搜索服务（无需模型）"; cell.detailTextLabel.text=[_prefs stringForKey:@"SSAIModel"]; break;
        case 6: cell.detailTextLabel.text=@"翻译、总结、润色和解释"; break;
        case 9: cell.detailTextLabel.text=@"保存当前地址、模型和钥匙串状态"; break;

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
    SSCallBroker(@{@"op":@"aiConfigure",@"base":self.base,@"model":model ?: @""},^(NSDictionary *response){
        if (response[@"error"]) [self alert:@"保存模型失败" message:response[@"error"] copyable:NO];
    });
}
- (void)pickModels:(NSArray<NSString *> *)models offset:(NSUInteger)offset base:(NSString *)base {
    if (!models.count || offset>=models.count) { [self alert:@"暂无可用模型" message:@"请检查接口的模型列表响应。" copyable:NO]; return; }
    NSUInteger end=MIN(models.count,offset+20);
    UIAlertController *a=[UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"选择模型（%lu–%lu / %lu）",(unsigned long)offset+1,(unsigned long)end,(unsigned long)models.count] message:base preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weak=self;
    for(NSUInteger i=offset;i<end;i++) {
        NSString *model=models[i];
        [a addAction:[UIAlertAction actionWithTitle:model style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){
            SSAIConfigController *page=weak; if(!page)return;
            if (base.length) [page->_prefs setObject:base forKey:@"SSAIEndpoint"];
            [page->_prefs setObject:model forKey:@"SSAIModel"];
            [page configureModel:model];
            [page.tableView reloadData];
        }]];
    }
    if(end<models.count) [a addAction:[UIAlertAction actionWithTitle:@"下一页" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){ [weak pickModels:models offset:end base:base]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)pickModels:(NSArray<NSString *> *)models offset:(NSUInteger)offset { [self pickModels:models offset:offset base:self.base]; }
- (void)pick:(NSArray *)models base:(NSString *)base {
    if (![models isKindOfClass:NSArray.class] || !models.count) { [self alert:@"暂无模型" message:@"请获取模型或手动填写。" copyable:NO]; return; }
    NSMutableOrderedSet *valid=[NSMutableOrderedSet orderedSet];
    for(id model in models) if([model isKindOfClass:NSString.class] && [model lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=120 && [model length] && ![model containsString:@"\n"]) [valid addObject:model];
    if(!valid.count) { [self alert:@"模型列表无效" message:@"接口没有返回可用的模型 ID。" copyable:NO]; return; }
    [self pickModels:valid.array offset:0 base:base];
}
- (void)pick:(NSArray *)models { [self pick:models base:self.base]; }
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
        if (issue) [page alert:@"请求失败" message:(!text && !test ? [issue stringByAppendingString:@" 如不支持模型列表，请手动填写模型。"] : issue) copyable:NO];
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
    if ([SSWireKind(self.base) isEqual:@"search"] || [SSWireKind(self.base) isEqual:@"agent"]) {
        NSString *taskName=[SSWireKind(self.base) isEqual:@"agent"] ? @"元宝联网问答" : @"元宝搜索";
        [a addAction:[UIAlertAction actionWithTitle:taskName style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){[self run:text prompt:nil test:NO];}]];
        [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];return;
    }
    NSArray *prompts=@[@"把选文翻译为简体中文，只输出译文。",@"把选文翻译为英语，只输出译文。",@"用中文简明总结选文。",@"润色选文，保持原意和语言。",@"用中文解释选文。"];
    [@[@"译成中文",@"译成英语",@"总结",@"润色",@"解释"] enumerateObjectsUsingBlock:^(NSString *name,NSUInteger i,__unused BOOL *stop){
        if (![prompts[i] length]) return;
        [a addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){ [self run:text prompt:prompts[i] test:NO]; }]];
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (NSString *)providerNameForBase:(NSString *)base {
    for (NSArray *row in SSProviders()) if ([row[1] isEqual:base]) return row[0];
    return base ?: @"未知服务";
}
- (void)recordKeyHistoryForBase:(NSString *)base model:(NSString *)model success:(BOOL)success {
    if (!base.length) return;
    NSMutableArray *history=[[_prefs arrayForKey:@"SSAIKeyHistory"] mutableCopy] ?: [NSMutableArray array];
    NSDictionary *current=@{ @"time":@([[NSDate date] timeIntervalSince1970]), @"base":base, @"provider":[self providerNameForBase:base], @"model":model ?: @"", @"credentialService":@"com.user.smartscreen.ai", @"credentialAccount":base, @"success":@(success) };
    for (NSInteger i=history.count-1;i>=0;i--) {
        NSDictionary *old=history[i];
        if ([old[@"base"] isEqual:base] && [old[@"model"] isEqual:(model ?: @"")]) { [history removeObjectAtIndex:i]; break; }
    }
    [history addObject:current];
    if (history.count>50) [history removeObjectsInRange:NSMakeRange(0,history.count-50)];
    [_prefs setObject:history forKey:@"SSAIKeyHistory"];
}
- (void)saveCurrentKeyHistory {
    NSString *base=self.base;
    NSString *model=[_prefs stringForKey:@"SSAIModel"] ?: @"";
    if (!base.length) { [self alert:@"无法保存历史" message:@"请先设置 API 地址。" copyable:NO]; return; }
    SSCallBroker(@{ @"op":@"aiKeyStatus", @"base":base, @"model":model },^(NSDictionary *response){
        if (response[@"error"]) { [self alert:@"无法保存历史" message:response[@"error"] copyable:NO]; return; }
        BOOL configured=[response[@"configured"] boolValue];
        [self recordKeyHistoryForBase:base model:model success:configured];
        [self.tableView reloadData];
        [self alert:configured ? @"API Key 历史已保存" : @"API Key 历史已保存" message:configured ? @"已保存地址、模型、服务商、时间和成功状态。" : @"已记录当前凭据未配置状态。" copyable:NO];
    });
}
- (void)loadModelsForHistory:(NSDictionary *)entry {
    NSString *base=[entry[@"base"] isKindOfClass:NSString.class] ? entry[@"base"] : @"";
    NSString *model=[entry[@"model"] isKindOfClass:NSString.class] ? entry[@"model"] : @"";
    NSString *credentialService=[entry[@"credentialService"] isKindOfClass:NSString.class] ? entry[@"credentialService"] : @"com.user.smartscreen.ai";
    NSString *credentialAccount=[entry[@"credentialAccount"] isKindOfClass:NSString.class] ? entry[@"credentialAccount"] : base;
    if (!base.length || ![credentialService isEqual:@"com.user.smartscreen.ai"] || ![credentialAccount isEqual:base]) { [self alert:@"历史记录无效" message:@"缺少安全凭据标识或接口地址。" copyable:NO]; return; }
    UIAlertController *progress=[UIAlertController alertControllerWithTitle:@"正在获取模型" message:[NSString stringWithFormat:@"%@\n%@",entry[@"provider"] ?: @"未知服务",base] preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:progress animated:YES completion:nil];
    SSCallBroker(@{ @"op":@"aiRequest", @"mode":@"models", @"base":base, @"model":model, @"prompt":@"", @"text":@"" },^(NSDictionary *response){
        dispatch_async(dispatch_get_main_queue(), ^{
            if (progress.presentingViewController) [progress dismissViewControllerAnimated:YES completion:nil];
            id result=response[@"result"];
            NSString *issue=response[@"error"];
            if (issue || ![result isKindOfClass:NSArray.class]) { [self alert:@"获取模型失败" message:issue ?: @"接口返回格式不正确。" copyable:NO]; return; }
            [self pick:result base:base];
        });
    });
}
- (void)showKeyHistory {
    NSArray *history=[_prefs arrayForKey:@"SSAIKeyHistory"] ?: @[];
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"API Key 获取历史" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSMutableArray *lines=[NSMutableArray array]; NSDateFormatter *formatter=[NSDateFormatter new]; formatter.dateStyle=NSDateFormatterShortStyle; formatter.timeStyle=NSDateFormatterShortStyle;
    for (NSDictionary *entry in [history reverseObjectEnumerator]) {
        NSDate *date=[NSDate dateWithTimeIntervalSince1970:[entry[@"time"] doubleValue]];
        NSString *entryBase=[entry[@"base"] isKindOfClass:NSString.class] ? entry[@"base"] : @"未知地址";
        NSString *entryProvider=[entry[@"provider"] isKindOfClass:NSString.class] ? entry[@"provider"] : @"未知服务";
        NSString *entryModel=[entry[@"model"] isKindOfClass:NSString.class] ? entry[@"model"] : @"";
        NSString *title=[NSString stringWithFormat:@"获取模型：%@ · %@",entryProvider,entryModel.length ? entryModel : @"未填写模型"];
        [a addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){ [self loadModelsForHistory:entry]; }]];
        [lines addObject:[NSString stringWithFormat:@"%@\n地址：%@\n%@ · 模型：%@ · %@",[formatter stringFromDate:date],entryBase,entryProvider,entryModel.length ? entryModel : @"未填写模型",[entry[@"success"] boolValue] ? @"成功" : @"失败"]];
    }
    a.message=lines.count ? [lines componentsJoinedByString:@"\n\n"] : @"暂无 API Key 获取记录。";
    if (lines.count) [a addAction:[UIAlertAction actionWithTitle:@"清除历史" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x){ [self->_prefs removeObjectForKey:@"SSAIKeyHistory"]; [self.tableView reloadData]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView=self.tableView; a.popoverPresentationController.sourceRect=[self.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:8 inSection:0]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)saveKey:(NSString *)key removing:(BOOL)remove {
    NSString *value=remove ? @"" : key;
    if (!remove && (!value.length || [value rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound)) { [self alert:@"密钥不能为空或包含空白" message:nil copyable:NO]; return; }
    NSString *historyBase=self.base;
    NSString *historyModel=[_prefs stringForKey:@"SSAIModel"] ?: @"";
    NSDictionary *request=@{ @"op":@"aiSave", @"base":historyBase ?: @"", @"model":historyModel, @"key":value };
    SSCallBroker(request,^(NSDictionary *response){
        if (!response[@"ok"]) [self alert:remove ? @"清除密钥失败" : @"保存密钥失败" message:response[@"error"] ?: @"请检查本机服务和钥匙串" copyable:NO];
        else { [self.tableView reloadData]; [self alert:remove ? @"密钥已清除" : @"密钥已由本机服务保存" message:nil copyable:NO]; }
    });
}
- (void)setAPIBase:(NSString *)input {
    NSString *base=SSAIBase(input);
    if (!base) { [self alert:@"请输入有效的 HTTPS 兼容接口地址" message:@"地址可以是服务根路径、/v1、/models 或 /chat/completions；程序会规范到服务根路径。" copyable:NO]; return; }
    if ([base isEqual:self.base]) return;
    NSString *oldBase=self.base ?: @"https://api.openai.com/v1";
    NSDictionary *clear=@{@"op":@"aiSave",@"base":oldBase,@"model":@"",@"key":@""};
    SSCallBroker(clear,^(NSDictionary *response){
        if (!response[@"ok"]) { [self alert:@"无法清除原地址密钥" message:response[@"error"] ?: @"请检查钥匙串" copyable:NO]; return; }
        NSString *model=[SSWireKind(base) isEqual:@"search"] ? @"SearchPro" : @"";
        __weak typeof(self) weak=self;
        SSCallBroker(@{@"op":@"aiConfigure",@"base":base,@"model":model},^(NSDictionary *configured){
            SSAIConfigController *page=weak;
            if (!page) return;
            if (configured[@"error"]) { [page alert:@"接口地址保存失败" message:configured[@"error"] copyable:NO]; return; }
            [page->_prefs setObject:base forKey:@"SSAIEndpoint"];
            [page->_prefs setObject:model forKey:@"SSAIModel"];
            [page->_prefs removeObjectForKey:@"SSAIFetchedModels"];
            [page.tableView reloadData];
            [page alert:@"接口地址已更新" message:@"请为新接口重新设置 API Key。" copyable:NO];
        });
    });
}
- (void)chooseAPIProvider {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"AI 服务商" message:@"更换地址会清除旧密钥和模型。元宝搜索只返回网页；联网问答需 Agent ID。" preferredStyle:UIAlertControllerStyleActionSheet];
    for(NSArray *row in SSProviders()) [a addAction:[UIAlertAction actionWithTitle:row[0] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){
        UIAlertController *editor=[UIAlertController alertControllerWithTitle:row[0] message:@"确认切换后请填写新密钥。自定义 Anthropic 兼容端点请使用 /anthropic/v1 结尾。" preferredStyle:UIAlertControllerStyleAlert];
        [editor addTextFieldWithConfigurationHandler:^(UITextField *f){f.text=[row[1] length]?row[1]:self.base;f.keyboardType=UIKeyboardTypeURL;f.autocapitalizationType=UITextAutocapitalizationTypeNone;f.autocorrectionType=UITextAutocorrectionTypeNo;}];
        __weak UIAlertController *weak=editor;
        [editor addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *y){[self setAPIBase:weak.textFields.firstObject.text ?: @""];}]];
        [editor addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        dispatch_async(dispatch_get_main_queue(),^{ if(self.presentedViewController)[self dismissViewControllerAnimated:YES completion:^{[self presentViewController:editor animated:YES completion:nil];}];else [self presentViewController:editor animated:YES completion:nil]; });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView=self.tableView;
    a.popoverPresentationController.sourceRect=[self.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)save:(NSString *)value row:(NSInteger)i {
    if (i==6) { [self chooseTask:value]; return; }
    NSString *v=[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (i==0) { [self setAPIBase:v]; return; }
    if (i==1) { [self saveKey:v removing:NO]; return; }
    if (i==2) { [self saveKey:@"" removing:YES]; return; }
    [_prefs setObject:v forKey:@"SSAIModel"];
    [self configureModel:v];
    [self.tableView reloadData];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tv deselectRowAtIndexPath:path animated:YES]; if (_task) return;
    NSInteger i=path.row;
    if (i==0) { [self chooseAPIProvider]; return; }
    NSString *kind=SSWireKind(self.base);
    if ((i==4 || i==7 || i==3) && [kind isEqual:@"search"]) { [self alert:@"元宝搜索无需模型" message:@"填写 API Key 后可测试或粘贴检索词。" copyable:NO];return; }
    if ((i==4 || i==7) && [kind isEqual:@"agent"]) { [self alert:@"此接口不提供模型列表" message:@"请手动填写已创建的 Agent ID。" copyable:NO];return; }
    if (i==4 || i==5) { [self run:nil prompt:nil test:i==5]; return; }
    if (i==7) { [self pick:[_prefs arrayForKey:@"SSAIFetchedModels"]]; return; }
    if (i==8) { [self showKeyHistory]; return; }
    if (i==9) { [self saveCurrentKeyHistory]; return; }
    UIAlertController *a=[UIAlertController alertControllerWithTitle:[tv cellForRowAtIndexPath:path].textLabel.text message:i==0 ? @"更改接口会清除旧密钥和模型" : (i==1 ? self.base : nil) preferredStyle:UIAlertControllerStyleAlert];
    if (i!=2) [a addTextFieldWithConfigurationHandler:^(UITextField *f){
        f.secureTextEntry=i==1; f.autocorrectionType=UITextAutocorrectionTypeNo; f.autocapitalizationType=UITextAutocapitalizationTypeNone;
        if (i==0) f.text=self.base;
        if (i==3) f.text=[self->_prefs stringForKey:@"SSAIModel"];
        if (i==6) f.placeholder=@"长按此处粘贴选文";
    }];
    __weak UIAlertController *weak=a;
    [a addAction:[UIAlertAction actionWithTitle:i==2 ? @"清除" : (i==6 ? @"下一步" : @"保存") style:i==2 ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){
        [self save:weak.textFields.firstObject.text ?: @"" row:i];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
