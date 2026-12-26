- (void)aiConfigureDirect {
    UIViewController *host=self.window.rootViewController;
    while (host.presentedViewController) host=host.presentedViewController;
    if ([self canUseOCR]) SSDirectAIConfigure(host,nil);
}
- (NSDictionary *)aiDirectInfo {
    NSString *issue=nil;
    NSDictionary *saved=SSDirectAIInfo(&issue);
    if (!saved) {
        if (issue) [self showNotice:issue success:NO];
        else [self aiConfigureDirect];
    }
    return saved;
}
- (void)aiStreamText:(NSString *)text inMask:(UIView *)view {
    if (!view || _aiModal!=view || ![self canUseOCR]) return;
    for (UIView *card in view.subviews) for (UIView *stack in card.subviews)
        if ([stack isKindOfClass:UIStackView.class]) for (UIView *entry in [(UIStackView *)stack arrangedSubviews])
            if ([entry isKindOfClass:UITextView.class]) { UITextView *output=(UITextView *)entry; output.text=text; if(text.length)[output scrollRangeToVisible:NSMakeRange(text.length-1,1)]; return; }
}
- (UIButton *)aiToolForPhoto:(UIImage *)photo {
    __weak SS17Panel *weak = self;
    return SSTool(@"AI 面板", @"sparkles", ^{ [weak openAIPanelForPhoto:photo]; });
}
- (void)openAIPanelForPhoto:(UIImage *)photo {
    [self openAIPanelWithText:photo ? nil : [self ocrInput] photo:photo selected:_picked.count > 0];
}
- (void)openAIPanelWithText:(NSString *)text photo:(UIImage *)photo selected:(BOOL)selected {
    if (_aiModal || ![self canUseOCR]) return;
    if (photo && ![self isCurrentPhoto:photo]) return;
    if (!photo && !text.length) { [self showNotice:@"暂无可用文字" success:NO]; return; }

    UIView *mask = [[UIView alloc] initWithFrame:self.bounds];
    mask.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    mask.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:.38];
    mask.accessibilityViewIsModal = YES;
    _aiModal = mask;
    [self addSubview:mask];
    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [mask addSubview:card];
    SS17GlassBackdrop(card,22);
    UIStackView *list = [UIStackView new];
    list.axis = UILayoutConstraintAxisVertical;
    list.spacing = 4;
    list.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:list];
    NSDictionary *activeAI=SSDirectAIInfo(NULL);
    NSString *activeModel=[activeAI[@"model"] isKindOfClass:NSString.class]?activeAI[@"model"]:@"未读取到共享模型";
    NSString *activeBase=[activeAI[@"base"] isKindOfClass:NSString.class]?activeAI[@"base"]:@"未读取到共享 API 地址";
    [list addArrangedSubview:Label([NSString stringWithFormat:@"AI 面板 · %@ · %@",activeModel,activeBase])];
    NSArray *rows = photo ? @[@[@"图片解析",@"图片翻译"],@[@"图片问答",@"图片 OCR"],@[@"问 AI",@"新对话"],@[@"百度识图",@"Lens"]] : @[@[@"问 AI",@"新对话"],@[@"AI 分词",@"总结"],@[@"润色",@"解释",@"翻译"]];
    if (!photo && [NSBundle.mainBundle.bundleIdentifier.lowercaseString containsString:@"sileo"]) rows=[rows arrayByAddingObject:@[@"软件包翻译"]];
    __weak SS17Panel *weak = self;
    for (NSArray *names in rows) {
        UIStackView *row = Row(@[]);
        row.distribution = UIStackViewDistributionFillEqually;
        for (NSString *name in names) {
            [row addArrangedSubview:Button(name, ^{
                SS17Panel *panel = weak;
                [panel aiClear];
                [panel aiDrop:name text:text photo:photo];
            })];
        }
        [list addArrangedSubview:row];
    }
    [list addArrangedSubview:Row(@[Button(@"直连配置", ^{ [weak aiClear]; [weak aiConfigureDirect]; }), Button(@"测试模型", ^{ [weak aiClear]; UIViewController *host=weak.window.rootViewController; while(host.presentedViewController)host=host.presentedViewController; SSDirectAITest(host); }), Button(@"历史保存", ^{ [weak aiClear]; UIViewController *host=weak.window.rootViewController; while(host.presentedViewController)host=host.presentedViewController; SSDirectAIHistory(host); })])];
    [list addArrangedSubview:Row(@[Button(@"已保存 API 密钥", ^{ [weak aiClear]; UIViewController *host=weak.window.rootViewController; while(host.presentedViewController)host=host.presentedViewController; SSDirectAISavedKeys(host); }), Button(@"关闭", ^{ [weak aiClear]; })])];
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:mask.safeAreaLayoutGuide.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:mask.safeAreaLayoutGuide.centerYAnchor],
        [card.widthAnchor constraintEqualToAnchor:mask.safeAreaLayoutGuide.widthAnchor multiplier:.88],
        [list.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [list.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [list.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [list.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12]
    ]];
}
- (void)aiDragPhoto:(UILongPressGestureRecognizer *)g {
    UIImage *photo=self.aiPhoto;
    if (g.state==UIGestureRecognizerStateBegan && photo && [self isCurrentPhoto:photo] && [self canUseOCR]) _aiDrag=[SSAIDrag begin:g image:YES];
    NSString *action=[_aiDrag move:g];
    if (g.state>=UIGestureRecognizerStateEnded) _aiDrag=nil;
    if (action && photo && [self isCurrentPhoto:photo]) [self aiDrop:action text:nil photo:photo];
}
- (void)aiClear {
    if (_aiCancel) _aiCancel(); _aiCancel=nil;
    [_aiModal removeFromSuperview]; _aiModal=nil;
}
- (void)willMoveToWindow:(UIWindow *)window {
    if (!window) { [self aiClear]; [_aiDrag removeFromSuperview]; _aiDrag=nil; }
    [super willMoveToWindow:window];
}
- (UIView *)aiPrompt:(NSString *)title detail:(NSString *)detail photo:(UIImage *)photo button:(NSString *)action run:(dispatch_block_t)run {
    [self aiClear];
    UIView *mask=[[UIView alloc] initWithFrame:self.bounds]; _aiModal=mask;
    mask.backgroundColor=[UIColor.blackColor colorWithAlphaComponent:.38]; mask.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    [self addSubview:mask];
    UIView *card=[UIView new]; card.translatesAutoresizingMaskIntoConstraints=NO; [mask addSubview:card]; SS17GlassBackdrop(card,22);
    UIStackView *list=[UIStackView new]; list.axis=UILayoutConstraintAxisVertical; list.spacing=12; list.translatesAutoresizingMaskIntoConstraints=NO; [card addSubview:list];
    UILabel *heading=Label(title); heading.numberOfLines=0; [list addArrangedSubview:heading];
    if (photo) {
        UIImageView *iv=[[UIImageView alloc] initWithImage:photo]; iv.contentMode=UIViewContentModeScaleAspectFit;
        [iv.heightAnchor constraintEqualToConstant:128].active=YES; [list addArrangedSubview:iv];
    }
    UITextView *body=[UITextView new]; body.backgroundColor=UIColor.clearColor; body.editable=NO; body.selectable=NO;
    body.textColor=UIColor.labelColor; body.font=[UIFont systemFontOfSize:15]; body.text=detail;
    [body.heightAnchor constraintEqualToConstant:photo ? 115 : 165].active=YES; [list addArrangedSubview:body];
    __weak typeof(self) weak=self;
    NSMutableArray *buttons=[NSMutableArray arrayWithObject:Button(@"取消",^{ [weak aiClear]; })];
    if (run) [buttons addObject:Button(action,^{
        SS17Panel *p=weak; if (![p canUseOCR]) return;
        [p aiClear]; run();
    })];
    [list addArrangedSubview:Row(buttons)];
    [NSLayoutConstraint activateConstraints:@[[card.centerXAnchor constraintEqualToAnchor:mask.centerXAnchor],[card.centerYAnchor constraintEqualToAnchor:mask.centerYAnchor],[card.widthAnchor constraintEqualToAnchor:mask.widthAnchor multiplier:.88],[list.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],[list.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],[list.topAnchor constraintEqualToAnchor:card.topAnchor constant:18],[list.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16]]];
    return mask;
}
- (void)aiResult:(NSString *)result original:(NSString *)text segment:(BOOL)segment {
    if (!segment) {
        NSMutableArray *history=[(objc_getAssociatedObject(self.window,&SSChatKey) ?: @[]) mutableCopy];
        [history addObject:@{@"text":text ?: @"",@"answer":result}];
        if (history.count>8) [history removeObjectAtIndex:0];
        objc_setAssociatedObject(self.window,&SSChatKey,history.copy,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self chatEditor:nil photo:nil jpeg:nil draft:@"" error:@"AI 回复 · 可在下方追问 · 仅保留最近 8 轮"];
        return;
    }
    id array=[NSJSONSerialization JSONObjectWithData:[result dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    NSMutableArray *ranges=[NSMutableArray array]; NSUInteger pos=0;
    if ([array isKindOfClass:NSArray.class]) for (NSString *word in array) {
        if (![word isKindOfClass:NSString.class] || !word.length || word.length>text.length-pos) { [ranges removeAllObjects]; break; }
        NSRange r=NSMakeRange(pos,word.length);
        if (![[text substringWithRange:r] isEqual:word] || !NSEqualRanges(r,[text rangeOfComposedCharacterSequencesForRange:r])) { [ranges removeAllObjects]; break; }
        if ([word stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) [ranges addObject:[NSValue valueWithRange:r]];
        pos=NSMaxRange(r);
    }
    if (!ranges.count || pos!=text.length) { [self showNotice:@"AI 分词与原文不符，已保留原文" success:NO]; return; }
    [self showText:text codes:@[] isCode:NO]; _ranges=ranges; [_picked removeAllIndexes]; [_words reloadData]; [self refresh];
}
- (void)aiDrop:(NSString *)action text:(NSString *)text photo:(UIImage *)photo {
    if (![self canUseOCR] || _aiModal || (!photo && !text.length) || (photo && ![self isCurrentPhoto:photo])) return;
    if (photo && [action isEqual:@"问 AI"]) action=@"图片问答";
    if ([action isEqual:@"新对话"]) { SSAIForget(self.window); [self chatCompose:text photo:photo]; return; }
    if ([action isEqual:@"复制"]) { [self copyRecognizedText:text]; return; }
    if ([action isEqual:@"分享"]) { [self shareItem:text fromButton:_shareSelection]; return; }
    if ([action isEqual:@"提取文字"]) { [self readPreview:photo]; return; }
    __weak typeof(self) weak=self;
    if ([action isEqual:@"搜索"]) {
        NSURL *url=SSBrowserSearchURL(text);
        if (!url) { [self showNotice:@"搜索词过长" success:NO]; return; }
        [self aiPrompt:@"百度搜索" detail:text photo:nil button:@"搜索" run:^{ [weak openSearchSheet:url title:@"百度搜索"]; }]; return;
    }
    if (photo && ![action hasPrefix:@"图片"]) {
        BOOL copy=[action isEqual:@"复制图片"];
        [self aiPrompt:action detail:copy ? @"仅复制到本机，3 分钟后过期。" : @"复制此图并打开识图网页。请在网页中手动粘贴或选择图片，不会自动上传。" photo:photo button:copy ? @"复制" : @"复制并打开" run:^{
            if (![weak isCurrentPhoto:photo]) return;
            [UIPasteboard.generalPasteboard setItems:@[@{@"public.jpeg":UIImageJPEGRepresentation(photo,.9) ?: NSData.data}] options:@{UIPasteboardOptionLocalOnly:@YES,UIPasteboardOptionExpirationDate:[NSDate dateWithTimeIntervalSinceNow:180]}];
            if (!copy) [UIApplication.sharedApplication openURL:[NSURL URLWithString:[action isEqual:@"Lens"] ? @"https://lens.google.com/" : @"https://graph.baidu.com/"] options:@{} completionHandler:nil];
        }]; return;
    }
    __weak typeof(self) panelWeak=self;
    NSDictionary *info=[self aiDirectInfo];
    if (!info) return;
    if ([action isEqual:@"问 AI"] || [action isEqual:@"图片问答"]) {
        NSData *jpeg=photo ? SSChatJPEG(photo) : nil;
        if (photo && (!jpeg.length || jpeg.length>1000000)) { [self showNotice:@"图片压缩失败或过大" success:NO]; return; }
        __weak SS17Panel *panel=self;
        __weak UIView *loading=[self aiPrompt:action detail:@"正在连接模型…" photo:nil button:nil run:nil];
        NSURLSessionDataTask *task=SSDirectAIRequest(info,action,text ?: @"",jpeg,@[],^(NSString *snapshot){ [panel aiStreamText:snapshot inMask:loading]; },^(id result,NSString *issue){
            SS17Panel *current=panel; if (![current canUseOCR] || current->_aiModal!=loading) return;
            [current aiClear];
            if (issue || ![result isKindOfClass:NSString.class] || ![result length]) [current showNotice:issue ?: @"未收到回答" success:NO];
            else [current aiResult:result original:text segment:NO];
        });
        self->_aiCancel=^{[task cancel];};
        return;
    }
    SS17Panel *panel=self;
        NSString *model=info[@"model"];
        NSString *note=[NSString stringWithFormat:@"%@ · %@\n将发送%@，可能产生费用。\n%@",info[@"base"],model,photo ? @"上图" : @"以下文字",text ?: @"需要支持视觉模型。"];
        [panel aiPrompt:action detail:note photo:photo button:@"确认发送" run:^{
            SS17Panel *owner=panelWeak; if (![owner canUseOCR] || (photo && ![owner isCurrentPhoto:photo])) return;
            NSData *jpeg=photo ? SSChatJPEG(photo) : nil;
            if (photo && (!jpeg.length || jpeg.length>1000000)) { [owner showNotice:@"图片压缩失败或过大" success:NO]; return; }
            __weak UIView *loading=[owner aiPrompt:action detail:@"正在连接模型…" photo:nil button:nil run:nil];
            NSURLSessionDataTask *task=SSDirectAIRequest(info,action,text ?: action,jpeg,@[],^(NSString *snapshot){
                [panelWeak aiStreamText:snapshot inMask:loading];
            },^(id result,NSString *issue){
                SS17Panel *current=panelWeak; if (![current canUseOCR] || current->_aiModal!=loading) return;
                [current aiClear];
                if (issue || ![result isKindOfClass:NSString.class] || ![result length]) [current showNotice:issue ?: @"未收到回答" success:NO];
                else [current aiResult:result original:text segment:[action isEqual:@"AI 分词"]];
            });
            owner->_aiCancel=^{[task cancel];};
        }];
}
