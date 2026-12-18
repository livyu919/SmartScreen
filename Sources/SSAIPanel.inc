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
    [list addArrangedSubview:Label(photo ? @"AI 面板 · 当前图片" : (selected ? @"AI 面板 · 已选文字" : @"AI 面板 · 全文"))];
    NSArray *rows = photo ? @[@[@"图片解析",@"图片翻译"],@[@"问 AI",@"新对话"],@[@"百度识图",@"Lens"]] : @[@[@"问 AI",@"新对话"],@[@"AI 分词",@"总结"],@[@"润色",@"解释",@"翻译"]];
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
    [list addArrangedSubview:Button(@"关闭", ^{ [weak aiClear]; })];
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
    if (!segment) { [self showText:result codes:@[] isCode:NO]; return; }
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
    if ([action isEqual:@"问 AI"] || [action isEqual:@"新对话"]) {
        if ([action isEqual:@"新对话"]) SSAIForget(self.window);
        [self chatCompose:text photo:photo]; return;
    }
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
    SSCallBroker(@{@"op":@"aiInfo"},^(NSDictionary *infoReply){
        SS17Panel *panel=panelWeak;
        if (![panel canUseOCR] || panel->_aiModal==nil) return;
        NSDictionary *info=infoReply[@"base"] && infoReply[@"model"] ? infoReply : nil;
        if (!info) { [panel showNotice:infoReply[@"error"] ?: @"请先在 AI 设置中配置模型和密钥" success:NO]; return; }
        NSString *note=[NSString stringWithFormat:@"%@ · %@\n将发送%@，可能产生费用。\n%@",info[@"base"],info[@"model"],photo ? @"上图" : @"以下文字",text ?: @"需要支持视觉模型。"];
        [panel aiPrompt:action detail:note photo:photo button:@"确认发送" run:^{
            SS17Panel *owner=panelWeak; if (![owner canUseOCR] || (photo && ![owner isCurrentPhoto:photo])) return;
            NSData *jpeg=photo ? SSChatJPEG(photo) : nil;
            if (photo && (!jpeg.length || jpeg.length>1000000)) { [owner showNotice:@"图片压缩失败或过大" success:NO]; return; }
            __weak UIView *loading=[owner aiPrompt:action detail:@"正在通过本机代理连接模型…" photo:nil button:nil run:nil];
            NSMutableDictionary *request=[@{@"op":@"aiSpringBoard",@"action":action,@"text":text ?: action,@"base":info[@"base"],@"model":info[@"model"],@"history":@[]} mutableCopy];
            if (jpeg.length) request[@"jpeg"]=jpeg;
            if ([action isEqual:@"自定义"]) request[@"prompt"]=[SSOptions()[@"SSAIPrompt"] isKindOfClass:NSString.class] ? SSOptions()[@"SSAIPrompt"] : @"";
            dispatch_block_t cancel=SSCallBroker(request,^(NSDictionary *reply){
                SS17Panel *current=panelWeak; if (![current canUseOCR] || current->_aiModal!=loading) return;
                id result=reply[@"result"]; NSString *issue=reply[@"error"];
                if (issue || ![result isKindOfClass:NSString.class] || ![result length]) [current showNotice:issue ?: @"未收到回答" success:NO];
                else [current aiResult:result original:text segment:[action isEqual:@"AI 分词"]];
            });
            owner->_aiCancel=cancel;
        }];
    });
}
