static char SSChatKey;
static NSString *SSChatMemoryDefaultsKey(void) {
    NSString *bundle=NSBundle.mainBundle.bundleIdentifier ?: @"unknown";
    return [@"SSAIChatMemory." stringByAppendingString:bundle];
}
static NSString *SSChatMemory(void) {
    id value=[NSUserDefaults.standardUserDefaults objectForKey:SSChatMemoryDefaultsKey()];
    return [value isKindOfClass:NSString.class] ? value : @"";
}
static void SSChatSaveMemory(NSString *memory) {
    NSString *safe=[memory isKindOfClass:NSString.class] ? memory : @"";
    if(safe.length>2000) safe=[safe substringToIndex:2000];
    [NSUserDefaults.standardUserDefaults setObject:safe forKey:SSChatMemoryDefaultsKey()];
}
static NSString *SSChatHistoryDefaultsKey(void) {
    NSString *bundle=NSBundle.mainBundle.bundleIdentifier ?: @"unknown";
    return [@"SSAIChatHistory." stringByAppendingString:bundle];
}
static NSArray *SSChatSavedHistory(void) {
    id value=[NSUserDefaults.standardUserDefaults objectForKey:SSChatHistoryDefaultsKey()];
    return [value isKindOfClass:NSArray.class] ? value : @[];
}
static void SSChatSaveHistory(NSArray *history) {
    NSArray *safe=[history isKindOfClass:NSArray.class] ? history : @[];
    [NSUserDefaults.standardUserDefaults setObject:safe forKey:SSChatHistoryDefaultsKey()];
}
void SSAIForget(UIWindow *window) {
    if (window) objc_setAssociatedObject(window,&SSChatKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SSChatSaveHistory(@[]);
}
static NSData *SSChatJPEG(UIImage *photo) {
    CGSize size=photo.size;
    if (size.width<=0 || size.height<=0) return nil;
    CGFloat edge=MIN(4096,MAX(size.width,size.height));
    for (NSUInteger attempt=0; attempt<16; attempt++) {
        CGFloat scale=MIN(1,edge/MAX(size.width,size.height));
        CGSize small=CGSizeMake(MAX(1,round(size.width*scale)),MAX(1,round(size.height*scale)));
        UIGraphicsImageRendererFormat *fmt=UIGraphicsImageRendererFormat.defaultFormat; fmt.scale=1; fmt.opaque=YES;
        UIImage *clean=[[[UIGraphicsImageRenderer alloc] initWithSize:small format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *ctx){
            [[UIColor whiteColor] setFill]; [ctx fillRect:(CGRect){CGPointZero,small}];
            [photo drawInRect:(CGRect){CGPointZero,small}];
        }];
        for (NSNumber *qualityValue in @[@0.82,@0.68,@0.52,@0.38]) {
            NSData *jpeg=UIImageJPEGRepresentation(clean,qualityValue.doubleValue);
            if (jpeg.length && jpeg.length<=1000000) return jpeg;
        }
        if (edge<=128) break;
        edge=MAX(128,floor(edge*0.72));
    }
    return nil;
}
static void SSChatAppend(NSMutableAttributedString *doc, NSString *text, NSData *jpeg) {
    [doc appendAttributedString:[[NSAttributedString alloc] initWithString:[text stringByAppendingString:@"\n"] attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:16],NSForegroundColorAttributeName:UIColor.labelColor}]];
    if (jpeg.length) {
        NSTextAttachment *a=[NSTextAttachment new]; a.image=[UIImage imageWithData:jpeg];
        CGSize s=a.image.size; CGFloat k=MIN(180/MAX(1,s.width),112/MAX(1,s.height));
        a.bounds=CGRectMake(0,0,s.width*k,s.height*k);
        [doc appendAttributedString:[NSAttributedString attributedStringWithAttachment:a]];
        SSChatAppend(doc,@"",nil);
    }
}
- (void)aiPreparePhoto:(UIImage *)photo ready:(void (^)(NSData *))ready {
    if (!photo) { ready(nil); return; }
    __weak typeof(self) weak=self;
    __weak UIView *mask=[self aiPrompt:@"AI" detail:@"正在处理图片…" photo:nil button:nil run:nil];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{ @autoreleasepool {
        NSData *jpeg=SSChatJPEG(photo);
        dispatch_async(dispatch_get_main_queue(), ^{
            SS17Panel *p=weak;
            if (!p || !mask || p->_aiModal!=mask) return;
            [p aiClear];
            if (![p canUseOCR] || ![p isCurrentPhoto:photo]) return;
            if (!jpeg.length) { [p showNotice:@"图片压缩失败或过大" success:NO]; return; }
            ready(jpeg);
        });
    }});
}
- (void)chatCompose:(NSString *)text photo:(UIImage *)photo {
    __weak typeof(self) weak=self;
    [self aiPreparePhoto:photo ready:^(NSData *jpeg){
        [weak chatEditor:text photo:photo jpeg:jpeg draft:@"" error:nil];
    }];
}
- (void)chatEditor:(NSString *)text photo:(UIImage *)photo jpeg:(NSData *)jpeg draft:(NSString *)draft error:(NSString *)issue {
    if (![self canUseOCR] || (photo && ![self isCurrentPhoto:photo])) return;
    [self aiClear];
    NSArray *history=objc_getAssociatedObject(self.window,&SSChatKey);
    if (![history isKindOfClass:NSArray.class]) history=SSChatSavedHistory();
    NSArray *shownHistory=[history count]>8 ? [history subarrayWithRange:NSMakeRange(history.count-8,8)] : history;
    objc_setAssociatedObject(self.window,&SSChatKey,shownHistory,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    history=shownHistory;
    UIView *mask=[[UIView alloc] initWithFrame:self.bounds]; _aiModal=mask;
    mask.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    mask.backgroundColor=[UIColor.blackColor colorWithAlphaComponent:.38]; [self addSubview:mask];
    UIView *card=[UIView new]; card.translatesAutoresizingMaskIntoConstraints=NO; [mask addSubview:card]; SS17GlassBackdrop(card,22);
    UIStackView *list=[UIStackView new]; list.axis=UILayoutConstraintAxisVertical; list.spacing=8; list.translatesAutoresizingMaskIntoConstraints=NO; [card addSubview:list];
    UILabel *title=Label(issue ?: [NSString stringWithFormat:@"问 AI · %lu 轮记录 · 离开应用清除",(unsigned long)history.count]); title.numberOfLines=2; [list addArrangedSubview:title];
    NSMutableAttributedString *doc=[NSMutableAttributedString new];
    for (NSDictionary *turn in history) {
        SSChatAppend(doc,[@"我：" stringByAppendingString:turn[@"text"]],turn[@"jpeg"]);
        SSChatAppend(doc,[NSString stringWithFormat:@"AI：%@\n",turn[@"answer"]],nil);
    }
    if (jpeg || text.length) SSChatAppend(doc,text.length ? [@"本次选文：" stringByAppendingString:text] : @"本次图片",jpeg);
    UITextView *body=[UITextView new]; body.backgroundColor=UIColor.clearColor; body.editable=NO; body.attributedText=doc;
    [list addArrangedSubview:body];
    UITextView *input=[UITextView new]; input.backgroundColor=UIColor.tertiarySystemFillColor; input.layer.cornerRadius=12; input.font=[UIFont systemFontOfSize:17]; input.text=draft; input.accessibilityLabel=@"输入问题";
    [input.heightAnchor constraintEqualToConstant:72].active=YES; [list addArrangedSubview:input];
    __weak typeof(self) weak=self;
    UIButton *clear=Button(@"清空",^{ SS17Panel *p=weak; SSAIForget(p.window); [p chatEditor:text photo:photo jpeg:jpeg draft:input.text error:nil]; }); clear.enabled=history.count>0;
    UIButton *next=Button(@"发送",^{
        SS17Panel *p=weak; if (![p canUseOCR]) return;
        NSString *q=[input.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *question=q;
        if(text.length) question=q.length ? [NSString stringWithFormat:@"%@\n\n引用选文：\n%@",q,text] : [NSString stringWithFormat:@"请根据以下选文回答：\n%@",text];
        else if(!q.length && jpeg.length) question=@"请分析这张图片并提取其中的信息。";
        if(!question.length){title.text=@"请输入问题，或提供选文/图片"; [input becomeFirstResponder]; return;}
        if ([question lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>12000) { title.text=@"问题和选文过长，请缩短"; return; }
        [input resignFirstResponder];
        NSDictionary *info=[p aiDirectInfo];
        if (!info) return;
        NSString *detail=[NSString stringWithFormat:@"%@ · %@\n将发送以下问题%@，可能产生费用。\n\n%@",info[@"base"] ?: @"",info[@"model"] ?: @"",jpeg.length ? @"和图片" : @"",question];
        void (^submit)(void)=^{
            SS17Panel *owner=weak;
            if (![owner canUseOCR] || (photo && ![owner isCurrentPhoto:photo])) return;
            [owner chatReview:question photo:photo jpeg:jpeg history:history retry:^(NSString *error){ [weak chatEditor:text photo:photo jpeg:jpeg draft:q error:error]; }];
        };
        if ([NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqual:@"com.tencent.mqq"]) {
            [p aiPrompt:@"提交问题" detail:detail photo:nil button:@"确认发送" run:submit];
            return;
        }
        UIAlertController *confirm=[UIAlertController alertControllerWithTitle:@"提交问题" message:detail preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action){ [weak chatEditor:text photo:photo jpeg:jpeg draft:q error:nil]; }]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"确认发送" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){ submit(); }]];
        [p.window.rootViewController presentViewController:confirm animated:YES completion:nil];
    });
    UIButton *memoryButton=Button(SSChatMemory().length?@"记忆 ✓":@"记忆",^{
        SS17Panel *p=weak; if(!p || ![p canUseOCR]) return;
        UIAlertController *editor=[UIAlertController alertControllerWithTitle:@"AI 记忆" message:@"仅保存在本应用中；发送提问时会附带给当前模型。最多 2000 字，不会自动从聊天提取。" preferredStyle:UIAlertControllerStyleAlert];
        [editor addTextFieldWithConfigurationHandler:^(UITextField *field){field.text=SSChatMemory();field.placeholder=@"例如：回答用简体中文，偏好简洁说明";field.accessibilityLabel=@"AI 记忆内容";}];
        [editor addAction:[UIAlertAction actionWithTitle:@"清除" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a){ SSChatSaveMemory(@""); [p chatEditor:text photo:photo jpeg:jpeg draft:input.text error:nil]; }]];
        [editor addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a){ SSChatSaveMemory(editor.textFields.firstObject.text ?: @""); [p chatEditor:text photo:photo jpeg:jpeg draft:input.text error:nil]; }]];
        [editor addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [p.window.rootViewController presentViewController:editor animated:YES completion:nil];
    });
    UIStackView *row=Row(@[Button(@"收起",^{ [weak aiClear]; }),clear,memoryButton,next]); row.distribution=UIStackViewDistributionFillEqually; [list addArrangedSubview:row];
    [NSLayoutConstraint activateConstraints:@[[card.leadingAnchor constraintEqualToAnchor:mask.leadingAnchor constant:16],[card.trailingAnchor constraintEqualToAnchor:mask.trailingAnchor constant:-16],[card.topAnchor constraintEqualToAnchor:mask.safeAreaLayoutGuide.topAnchor constant:12],[card.bottomAnchor constraintEqualToAnchor:mask.keyboardLayoutGuide.topAnchor constant:-12],[list.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14],[list.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14],[list.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],[list.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10]]];
    [mask layoutIfNeeded]; if (doc.length) [body scrollRangeToVisible:NSMakeRange(doc.length-1,1)];
    if (text.length || jpeg) [input becomeFirstResponder];
}
- (void)chatReview:(NSString *)question photo:(UIImage *)photo jpeg:(NSData *)jpeg history:(NSArray *)history retry:(void (^)(NSString *))retry {
    NSUInteger bytes=jpeg.length;
    for (NSDictionary *turn in history) bytes+=[turn[@"jpeg"] length];
    if(bytes>2900000){retry(@"图片总量过大，请清空上文再试");return;}
    NSMutableDictionary *turn=[@{@"text":question ?: @""} mutableCopy]; if (jpeg) turn[@"jpeg"]=jpeg;
    __weak typeof(self) weak=self;
    [self aiClear];
    NSDictionary *info=[self aiDirectInfo];
    if (!info) return;
    NSString *memory=SSChatMemory();
    NSString *requestText=memory.length ? [NSString stringWithFormat:@"以下是用户主动保存的长期记忆，仅作为回答偏好和背景参考：\n%@\n\n当前问题：\n%@",memory,question] : question;
    if([requestText lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>12000){retry(@"问题加记忆后过长，请缩短记忆或问题");return;}
    {
            SS17Panel *owner=weak; if (![owner canUseOCR] || (photo && ![owner isCurrentPhoto:photo]) || (history.count && objc_getAssociatedObject(owner.window,&SSChatKey)!=history)) return;
            __weak UIView *loading=[owner aiPrompt:@"问 AI" detail:@"正在连接模型…" photo:nil button:nil run:nil];
            NSURLSessionDataTask *task=SSDirectAIRequest(info,@"问 AI",requestText,jpeg,history,^(NSString *snapshot){
                [weak aiStreamText:snapshot inMask:loading];
            },^(id result,NSString *issue){
                SS17Panel *current=weak; if (![current canUseOCR] || current->_aiModal!=loading) return;
                if (issue || ![result isKindOfClass:NSString.class] || ![result length]) { retry(issue ?: @"未收到回答"); return; }
                turn[@"answer"]=result;
                NSMutableArray *updated=[history mutableCopy]; [updated addObject:turn.copy];
                if (updated.count>8) [updated removeObjectAtIndex:0];
                objc_setAssociatedObject(current.window,&SSChatKey,updated.copy,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                SSChatSaveHistory(updated);
                [current chatEditor:nil photo:nil jpeg:nil draft:@"" error:@"可在下方追问 · 最近 8 轮已保存到本应用"];
            });
            owner->_aiCancel=^{[task cancel];};
    }
}
