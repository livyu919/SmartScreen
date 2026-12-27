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
    NSString *activeModel=[activeAI[@"model"] length]?activeAI[@"model"]:@"未选择模型";
    NSString *activeBase=activeAI[@"base"] ?: @"请打开直连配置";
    [list addArrangedSubview:Label([NSString stringWithFormat:@"AI 面板 · %@ · %@",activeModel,activeBase])];
    NSArray *rows = photo ? @[@[@"图片解析",@"图片翻译"],@[@"图片问答",@"图片 OCR"],@[@"问 AI",@"新对话"],@[@"百度识图",@"Lens"]] : @[@[@"问 AI",@"新对话"],@[@"AI 分词",@"总结"],@[@"润色",@"解释",@"翻译"]];
    rows = [rows arrayByAddingObject:@[@"视频解析"]];
    if (!photo && [NSBundle.mainBundle.bundleIdentifier.lowercaseString containsString:@"sileo"]) rows=[rows arrayByAddingObject:@[@"软件包翻译"]];
    __weak SS17Panel *weak = self;
    for (NSArray *names in rows) {
        UIStackView *row = Row(@[]);
        row.distribution = UIStackViewDistributionFillEqually;
        for (NSString *name in names) {
            [row addArrangedSubview:Button(name, ^{
                SS17Panel *panel = weak;
                [panel aiClear];
                if ([name isEqualToString:@"视频解析"]) {
                    [panel aiVideoQuestionPrompt];
                    return;
                }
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
- (void)aiImageQuestionPromptWithText:(NSString *)text photo:(UIImage *)photo info:(NSDictionary *)info {
    if (![self canUseOCR] || !photo || ![self isCurrentPhoto:photo]) return;
    [self aiClear];
    __weak typeof(self) weak=self;
    UIView *mask=[[UIView alloc] initWithFrame:self.bounds];
    mask.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    mask.backgroundColor=[UIColor.blackColor colorWithAlphaComponent:.38];
    mask.accessibilityViewIsModal=YES;
    self->_aiModal=mask;
    [self addSubview:mask];
    UIView *card=[UIView new]; card.translatesAutoresizingMaskIntoConstraints=NO; [mask addSubview:card]; SS17GlassBackdrop(card,22);
    UIStackView *list=[UIStackView new]; list.axis=UILayoutConstraintAxisVertical; list.spacing=12; list.translatesAutoresizingMaskIntoConstraints=NO; [card addSubview:list];
    NSDictionary *current=info ?: @{};
    UILabel *heading=Label([NSString stringWithFormat:@"%@ · %@ · %@",current[@"model"] ?: @"图片问答",current[@"base"] ?: @"",@"将发送图片及问题，可能产生费用"]); heading.numberOfLines=0; [list addArrangedSubview:heading];
    UITextView *body=[UITextView new]; body.backgroundColor=UIColor.clearColor; body.editable=NO; body.selectable=NO; body.font=[UIFont systemFontOfSize:15]; body.text=text.length ? [NSString stringWithFormat:@"图片识别内容：\n%@",text] : @"已附带当前图片"; [body.heightAnchor constraintEqualToConstant:110].active=YES; [list addArrangedSubview:body];
    UITextView *input=[UITextView new]; input.backgroundColor=UIColor.tertiarySystemFillColor; input.layer.cornerRadius=12; input.font=[UIFont systemFontOfSize:17]; input.accessibilityLabel=@"请输入你的问题"; input.text=@""; input.delegate=(id<UITextViewDelegate>)self; [input.heightAnchor constraintEqualToConstant:100].active=YES; [list addArrangedSubview:input];
    UILabel *placeholder=Label(@"请输入你的问题…"); placeholder.textColor=UIColor.placeholderTextColor; placeholder.userInteractionEnabled=NO; placeholder.translatesAutoresizingMaskIntoConstraints=NO; [input addSubview:placeholder]; objc_setAssociatedObject(input,@selector(aiImageQuestionPromptWithText:photo:info:),placeholder,OBJC_ASSOCIATION_RETAIN_NONATOMIC); [NSLayoutConstraint activateConstraints:@[[placeholder.leadingAnchor constraintEqualToAnchor:input.leadingAnchor constant:5],[placeholder.topAnchor constraintEqualToAnchor:input.topAnchor constant:8]]];
    [input setAccessibilityHint:@"请输入你的问题；确认发送会连同当前图片一起提交"];
    UIStackView *buttons=Row(@[Button(@"取消",^{ [weak aiClear]; }),Button(@"确认发送",^{
        SS17Panel *panel=weak; if (![panel canUseOCR] || ![panel isCurrentPhoto:photo]) return;
        NSString *question=[input.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!question.length) { [input becomeFirstResponder]; return; }
        NSData *utf8=[question dataUsingEncoding:NSUTF8StringEncoding];
        if (utf8.length>12000) { body.text=@"问题过长，请缩短后重试。"; return; }
        [input resignFirstResponder];
        NSDictionary *requestInfo=[panel aiDirectInfo]; if (!requestInfo) return;
        [panel aiPreparePhoto:photo ready:^(NSData *jpeg){
            SS17Panel *owner=weak; if (!owner || ![owner canUseOCR] || ![owner isCurrentPhoto:photo]) return;
            __weak UIView *loading=[owner aiPrompt:@"图片问答" detail:@"正在连接模型…" photo:nil button:nil run:nil];
            NSURLSessionDataTask *task=SSDirectAIRequest(requestInfo,@"图片问答",question,jpeg,@[],^(NSString *snapshot){ [weak aiStreamText:snapshot inMask:loading]; },^(id result,NSString *issue){
                SS17Panel *currentPanel=weak; if (![currentPanel canUseOCR] || currentPanel->_aiModal!=loading) return;
                [currentPanel aiClear];
                if (issue || ![result isKindOfClass:NSString.class] || ![result length]) [currentPanel showNotice:issue ?: @"未收到回答" success:NO];
                else [currentPanel aiResult:result original:question segment:NO];
                if (!issue && [result isKindOfClass:NSString.class]) SSDARecordPanelResult(@"图片问答",question,result,requestInfo[@"base"],requestInfo[@"model"]);
            });
            owner->_aiCancel=^{ [task cancel]; };
        }];
    })]); buttons.distribution=UIStackViewDistributionFillEqually; [list addArrangedSubview:buttons];
    [NSLayoutConstraint activateConstraints:@[[card.centerXAnchor constraintEqualToAnchor:mask.safeAreaLayoutGuide.centerXAnchor],[card.centerYAnchor constraintEqualToAnchor:mask.safeAreaLayoutGuide.centerYAnchor],[card.widthAnchor constraintEqualToAnchor:mask.safeAreaLayoutGuide.widthAnchor multiplier:.88],[list.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],[list.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],[list.topAnchor constraintEqualToAnchor:card.topAnchor constant:18],[list.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16]]];
}
- (void)textViewDidChange:(UITextView *)textView {
    UILabel *placeholder=objc_getAssociatedObject(textView,@selector(aiImageQuestionPromptWithText:photo:info:));
    placeholder.hidden=textView.text.length>0;
}
- (void)aiVideoQuestionPrompt {
    if (![self canUseOCR] || _aiModal) return;
    id source=SSDYSource(self.window);
    AVAsset *asset=SSDYAsset(source);
    if (!source || !asset) { [self showNotice:@"未找到当前播放源，请播放后重试" success:NO]; return; }
    __weak typeof(self) weak=self;
    BOOL (^current)(void)=^BOOL{ SS17Panel *p=weak; return p.window && [p canUseOCR] && SSDYSource(p.window)==source; };
    NSDictionary *info=[self aiDirectInfo]; if (!info) return;
    NSString *kind=SSWireKind(info[@"base"]);
    if ([@[@"search",@"agent"] containsObject:kind]) { [self showNotice:@"当前接口仅支持文字，请切换到视觉模型" success:NO]; return; }
    [self aiClear];
    UIView *mask=[[UIView alloc] initWithFrame:self.bounds]; mask.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight; mask.backgroundColor=[UIColor.blackColor colorWithAlphaComponent:.38]; mask.accessibilityViewIsModal=YES; self->_aiModal=mask; [self addSubview:mask];
    UIView *card=[UIView new]; card.translatesAutoresizingMaskIntoConstraints=NO; [mask addSubview:card]; SS17GlassBackdrop(card,22);
    UIStackView *list=[UIStackView new]; list.axis=UILayoutConstraintAxisVertical; list.spacing=12; list.translatesAutoresizingMaskIntoConstraints=NO; [card addSubview:list];
    NSString *mode=[kind isEqual:@"gemini"] ? @"完整音视频解析" : @"抽帧解析（不含音频）";
    NSString *host=[NSURL URLWithString:info[@"base"] ?: @""] .host ?: @"";
    UILabel *heading=Label([NSString stringWithFormat:@"视频解析 · %@ · %@\n%@\n将按约 20 秒分段分析，可能产生多次模型请求及费用。",info[@"model"] ?: @"",host,mode]); heading.numberOfLines=0; [list addArrangedSubview:heading];
    UITextView *input=[UITextView new]; input.backgroundColor=UIColor.tertiarySystemFillColor; input.layer.cornerRadius=12; input.font=[UIFont systemFontOfSize:17]; input.accessibilityLabel=@"请输入你的问题"; input.delegate=(id<UITextViewDelegate>)self; input.text=@""; [input.heightAnchor constraintEqualToConstant:110].active=YES; [list addArrangedSubview:input];
    UILabel *placeholder=Label(@"请输入你希望如何解析这段视频…"); placeholder.textColor=UIColor.placeholderTextColor; placeholder.userInteractionEnabled=NO; placeholder.translatesAutoresizingMaskIntoConstraints=NO; [input addSubview:placeholder]; objc_setAssociatedObject(input,@selector(aiImageQuestionPromptWithText:photo:info:),placeholder,OBJC_ASSOCIATION_RETAIN_NONATOMIC); [NSLayoutConstraint activateConstraints:@[[placeholder.leadingAnchor constraintEqualToAnchor:input.leadingAnchor constant:5],[placeholder.topAnchor constraintEqualToAnchor:input.topAnchor constant:8]]];
    input.accessibilityHint=@"输入问题后点击确认发送，问题会随视频分段提交";
    UIStackView *buttons=Row(@[Button(@"取消",^{ [weak aiClear]; }),Button(@"确认发送",^{
        SS17Panel *p=weak; if (!p || ![p canUseOCR] || !current()) return;
        NSString *question=[input.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!question.length) { [input becomeFirstResponder]; return; }
        if ([question lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>12000) { [p showNotice:@"问题过长，请缩短后重试" success:NO]; return; }
        [input resignFirstResponder];
        AVAsset *capturedAsset=asset; NSDictionary *capturedInfo=info; BOOL video=[kind isEqual:@"gemini"];
        UIView *loading=[p aiPrompt:@"视频解析" detail:@"正在读取视频时长…" photo:nil button:nil run:nil];
        [capturedAsset loadValuesAsynchronouslyForKeys:@[@"duration"] completionHandler:^{
            NSError *error=nil; BOOL loaded=[capturedAsset statusOfValueForKey:@"duration" error:&error]==AVKeyValueStatusLoaded; double duration=loaded ? CMTimeGetSeconds(capturedAsset.duration) : 0;
            dispatch_async(dispatch_get_main_queue(),^{
                SS17Panel *owner=weak; if (!owner || owner->_aiModal!=loading) return;
                if (!loaded || !isfinite(duration) || duration<=0 || duration>7200 || capturedAsset.hasProtectedContent) { [owner aiClear]; [owner showNotice:loaded ? @"仅支持时长明确、两小时以内的非受保护视频" : @"无法读取视频时长" success:NO]; return; }
                if (!current()) { [owner aiClear]; [owner showNotice:@"视频已切换，已取消解析" success:NO]; return; }
                NSUInteger count=(NSUInteger)ceil(duration/20.0);
                NSString *detail=[NSString stringWithFormat:@"问题：%@\n共 %lu 段。%@",question,(unsigned long)count,video ? @"将上传视频片段并结合原音轨。" : @"将抽取各段画面，不分析音频。"];
                UIView *confirmed=[owner aiPrompt:mode detail:detail photo:nil button:nil run:nil];
                [owner aiStreamText:@"正在准备视频片段…" inMask:confirmed];
                [owner dyAnalyze:capturedAsset info:capturedInfo video:video count:count notes:[NSMutableArray array] mask:confirmed current:current question:question];
            });
        }];
    })]); buttons.distribution=UIStackViewDistributionFillEqually; [list addArrangedSubview:buttons];
    [NSLayoutConstraint activateConstraints:@[[card.centerXAnchor constraintEqualToAnchor:mask.safeAreaLayoutGuide.centerXAnchor],[card.centerYAnchor constraintEqualToAnchor:mask.safeAreaLayoutGuide.centerYAnchor],[card.widthAnchor constraintEqualToAnchor:mask.safeAreaLayoutGuide.widthAnchor multiplier:.88],[list.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],[list.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],[list.topAnchor constraintEqualToAnchor:card.topAnchor constant:18],[list.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16]]];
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
    if ([action isEqual:@"图片问答"]) {
        [self aiImageQuestionPromptWithText:text photo:photo info:info];
        return;
    }
    if ([action isEqual:@"AI"] || [action isEqual:@"问 AI"]) {
        [self chatCompose:text photo:photo];
        return;
    }
    NSString *payload=text ?: action;
    void (^send)(void)=^{
        SS17Panel *p=panelWeak;
        if (![p canUseOCR] || (photo && ![p isCurrentPhoto:photo])) return;
        [p aiPreparePhoto:photo ready:^(NSData *jpeg){
            SS17Panel *owner=panelWeak;
            if (!owner) return;
            __weak UIView *loading=[owner aiPrompt:action detail:@"正在连接模型…" photo:nil button:nil run:nil];
            NSURLSessionDataTask *task=SSDirectAIRequest(info,action,payload,jpeg,@[],^(NSString *snapshot){
                [panelWeak aiStreamText:snapshot inMask:loading];
            },^(id result,NSString *issue){
                SS17Panel *current=panelWeak; if (![current canUseOCR] || current->_aiModal!=loading) return;
                [current aiClear];
                if (issue || ![result isKindOfClass:NSString.class] || ![result length]) [current showNotice:issue ?: @"未收到回答" success:NO];
                else [current aiResult:result original:text segment:[action isEqual:@"AI 分词"]];
                if (!issue && [result isKindOfClass:NSString.class]) SSDARecordPanelResult(action,payload,result,info[@"base"],info[@"model"]);
            });
            owner->_aiCancel=^{[task cancel];};
        }];
    };
    NSString *note=[NSString stringWithFormat:@"%@ · %@\n将发送%@，可能产生费用。\n%@",info[@"base"],info[@"model"],photo ? @"上图" : @"以下文字",text ?: @"需要支持视觉模型。"];
    [self aiPrompt:action detail:note photo:photo button:@"确认发送" run:send];
}
