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
    UIView *pending=[self aiPrompt:action detail:@"正在读取已授权的模型…" photo:nil button:nil run:nil];
    _aiCancel=SSCallBroker(@{@"op":@"aiInfo"},^(NSDictionary *info){
        SS17Panel *p=weak; if (![p canUseOCR] || p->_aiModal!=pending) return;
        [p aiClear];
        if (!info[@"base"] || !info[@"model"]) { [p showNotice:info[@"error"] ?: @"未配置模型" success:NO]; return; }
        NSString *note=[NSString stringWithFormat:@"%@ · %@\n将发送%@，可能产生费用。\n%@",info[@"base"],info[@"model"],photo ? @"上图" : @"以下文字",text ?: @"需要支持视觉输入的模型。"];
        [p aiPrompt:action detail:note photo:photo button:@"确认发送" run:^{
            SS17Panel *panel=weak; if (![panel canUseOCR] || (photo && ![panel isCurrentPhoto:photo])) return;
            NSMutableDictionary *request=[info mutableCopy]; request[@"op"]=@"ai"; request[@"action"]=action; request[@"text"]=text ?: action;
            if (photo) {
                NSData *jpeg=SSChatJPEG(photo);
                if (!jpeg.length || jpeg.length>1000000) { [panel showNotice:@"图片压缩失败或过大" success:NO]; return; }
                request[@"jpeg"]=jpeg;
            }
            UIView *loading=[panel aiPrompt:action detail:@"处理中…" photo:nil button:nil run:nil];
            panel->_aiCancel=SSCallBroker(request,^(NSDictionary *out){
                SS17Panel *owner=weak; if (![owner canUseOCR] || owner->_aiModal!=loading) return;
                [owner aiClear];
                if (out[@"error"]) [owner showNotice:out[@"error"] success:NO];
                else [owner aiResult:out[@"result"] original:text segment:[action isEqual:@"AI 分词"]];
            });
        }];
    });
}
