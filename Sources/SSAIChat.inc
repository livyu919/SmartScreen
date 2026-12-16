static char SSChatKey;
void SSAIForget(UIWindow *window) {
    if (window) objc_setAssociatedObject(window,&SSChatKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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
- (void)chatCompose:(NSString *)text photo:(UIImage *)photo {
    NSData *jpeg=SSChatJPEG(photo);
    if (photo && (!jpeg.length || jpeg.length>1000000)) { [self showNotice:@"图片压缩失败或过大" success:NO]; return; }
    [self chatEditor:text photo:photo jpeg:jpeg draft:@"" error:nil];
}
- (void)chatEditor:(NSString *)text photo:(UIImage *)photo jpeg:(NSData *)jpeg draft:(NSString *)draft error:(NSString *)issue {
    if (![self canUseOCR] || (photo && ![self isCurrentPhoto:photo])) return;
    [self aiClear];
    NSArray *history=objc_getAssociatedObject(self.window,&SSChatKey) ?: @[];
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
    UIButton *next=Button(@"预览发送",^{
        SS17Panel *p=weak; if (![p canUseOCR]) return;
        NSString *q=[input.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!q.length) { title.text=@"请先输入问题"; [input becomeFirstResponder]; return; }
        NSString *question=text.length ? [NSString stringWithFormat:@"%@\n\n引用选文：\n%@",q,text] : q;
        if ([question lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>12000) { title.text=@"问题和选文过长，请缩短"; return; }
        [input resignFirstResponder];
        [p chatReview:question photo:photo jpeg:jpeg history:history retry:^(NSString *error){ [weak chatEditor:text photo:photo jpeg:jpeg draft:q error:error]; }];
    });
    UIStackView *row=Row(@[Button(@"收起",^{ [weak aiClear]; }),clear,next]); row.distribution=UIStackViewDistributionFillEqually; [list addArrangedSubview:row];
    [NSLayoutConstraint activateConstraints:@[[card.leadingAnchor constraintEqualToAnchor:mask.leadingAnchor constant:16],[card.trailingAnchor constraintEqualToAnchor:mask.trailingAnchor constant:-16],[card.topAnchor constraintEqualToAnchor:mask.safeAreaLayoutGuide.topAnchor constant:12],[card.bottomAnchor constraintEqualToAnchor:mask.keyboardLayoutGuide.topAnchor constant:-12],[list.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14],[list.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14],[list.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],[list.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10]]];
    [mask layoutIfNeeded]; if (doc.length) [body scrollRangeToVisible:NSMakeRange(doc.length-1,1)];
    if (text.length || jpeg) [input becomeFirstResponder];
}
- (void)chatReview:(NSString *)question photo:(UIImage *)photo jpeg:(NSData *)jpeg history:(NSArray *)history retry:(void (^)(NSString *))retry {
    NSUInteger bytes=jpeg.length, images=jpeg ? 1 : 0;
    for (NSDictionary *turn in history) { bytes+=[turn[@"jpeg"] length]; if (turn[@"jpeg"]) images++; }
    if (bytes>2900000) { retry(@"图片总量过大，请清空上文再试"); return; }
    NSMutableDictionary *turn=[@{@"text":question} mutableCopy]; if (jpeg) turn[@"jpeg"]=jpeg;
    __weak typeof(self) weak=self;
    __block dispatch_block_t cancelInfo=nil;
    cancelInfo=SSCallBroker(@{@"op":@"aiInfo"},^(NSDictionary *infoReply){
        SS17Panel *panel=weak;
        if (![panel canUseOCR] || panel->_aiModal==nil) return;
        NSDictionary *info=infoReply[@"base"] && infoReply[@"model"] ? infoReply : nil;
        if (!info) { retry(infoReply[@"error"] ?: @"请先在 AI 设置中配置模型和密钥"); return; }
        NSString *summary=[NSString stringWithFormat:@"%@ · %@\n将发送上页全部 %lu 轮问答及本次问题，共 %lu 张图，可能收费。%@\n\n%@",info[@"base"],info[@"model"],(unsigned long)history.count,(unsigned long)images,images ? @"需视觉模型。" : @"",question];
        [panel aiPrompt:@"确认对话内容" detail:summary photo:photo button:@"确认发送" run:^{
            SS17Panel *owner=weak; if (![owner canUseOCR] || (photo && ![owner isCurrentPhoto:photo]) || (history.count && objc_getAssociatedObject(owner.window,&SSChatKey)!=history)) return;
            __weak UIView *loading=[owner aiPrompt:@"问 AI" detail:@"正在通过本机代理连接模型…" photo:nil button:nil run:nil];
            NSMutableDictionary *request=[@{@"op":@"aiSpringBoard",@"action":@"问 AI",@"text":question,@"history":history,@"base":info[@"base"],@"model":info[@"model"]} mutableCopy];
            if (jpeg.length) request[@"jpeg"]=jpeg;
            dispatch_block_t cancel=SSCallBroker(request,^(NSDictionary *reply){
                SS17Panel *current=weak; if (![current canUseOCR] || current->_aiModal!=loading) return;
                id result=reply[@"result"]; NSString *issue=reply[@"error"];
                if (issue || ![result isKindOfClass:NSString.class] || ![result length]) { retry(issue ?: @"未收到回答"); return; }
                turn[@"answer"]=result;
                NSMutableArray *updated=[history mutableCopy]; [updated addObject:turn.copy];
                if (updated.count>8) [updated removeObjectAtIndex:0];
                objc_setAssociatedObject(current.window,&SSChatKey,updated.copy,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [current chatEditor:nil photo:nil jpeg:nil draft:@"" error:@"可在下方追问 · 仅保留最近 8 轮"];
            });
            owner->_aiCancel=cancel;
        }];
    });
    self->_aiCancel=^{ if (cancelInfo) cancelInfo(); };
}
