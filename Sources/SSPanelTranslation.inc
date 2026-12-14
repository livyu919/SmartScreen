- (BOOL)canUseOCR {
    UIWindow *window = self.window;
    return window.isKeyWindow && window.windowScene.activationState == UISceneActivationStateForegroundActive &&
        !window.windowScene.screen.isCaptured && UIApplication.sharedApplication.protectedDataAvailable;
}
- (NSString *)ocrInput {
    return _picked.count ? self.selection.copy : _source.copy;
}
- (void)stopTranslation {
    [_translationJob cancel]; _translationJob = nil;
    if (!_sheetView) return;
    [_sheetView removeFromSuperview]; _sheetView = nil;
    _stack.hidden = NO;
    if (_returnToScanSelection) {
        _returnToScanSelection = NO;
        _surface.hidden = YES;
        _inlineSelection.hidden = NO;
        _quickBar.hidden = _photoShortcut.hidden = NO;
        [self setSheetExpanded:NO animated:NO];
        return;
    }
    [self setSheetExpanded:_translationWasExpanded animated:self.superview != nil];
}
- (UIStackView *)translationPage:(NSString *)title {
    [_translationJob cancel]; _translationJob = nil;
    if (!_sheetView) {
        _returnToScanSelection = _surface.hidden && _inlineSelection && !_inlineSelection.hidden && !_photoLayer;
        if (_returnToScanSelection) {
            _inlineSelection.hidden = YES;
            _quickBar.hidden = _photoShortcut.hidden = YES;
            _surface.hidden = NO;
        }
        _translationWasExpanded = _expanded;
        [self setSheetExpanded:NO animated:YES];
    }
    [_sheetView removeFromSuperview]; _stack.hidden = YES;
    if (_fullTask) {
        [_fullTask cancel]; _fullTask = nil;
        UIStackView *header = (UIStackView *)_stack.arrangedSubviews.firstObject;
        ((UILabel *)header.arrangedSubviews.firstObject).text = @"已取消识别";
    }
    UIView *page = [UIView new]; _sheetView = page;
    page.backgroundColor = UIColor.systemBackgroundColor;
    page.translatesAutoresizingMaskIntoConstraints = NO;
    [_surface addSubview:page];
    __weak typeof(self) weak=self;
    UILabel *heading=Label(title); heading.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    UIStackView *bar = Row(@[heading,Button(@"返回", ^{ [weak stopTranslation]; })]);
    bar.translatesAutoresizingMaskIntoConstraints = NO; [page addSubview:bar];
    [self enableSheetPan:bar];
    UIScrollView *scroll = [UIScrollView new]; scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [page addSubview:scroll];
    UIStackView *list = [UIStackView new]; list.axis = UILayoutConstraintAxisVertical; list.spacing = 12;
    list.translatesAutoresizingMaskIntoConstraints = NO; [scroll addSubview:list];
    UILayoutGuide *g = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [page.topAnchor constraintEqualToAnchor:_handle.bottomAnchor],[page.bottomAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.bottomAnchor],
        [page.leftAnchor constraintEqualToAnchor:_surface.leftAnchor],[page.rightAnchor constraintEqualToAnchor:_surface.rightAnchor],
        [bar.topAnchor constraintEqualToAnchor:page.safeAreaLayoutGuide.topAnchor constant:8],
        [bar.leftAnchor constraintEqualToAnchor:page.leftAnchor constant:20],
        [bar.rightAnchor constraintEqualToAnchor:page.rightAnchor constant:-20],
        [scroll.topAnchor constraintEqualToAnchor:bar.bottomAnchor constant:8],
        [scroll.bottomAnchor constraintEqualToAnchor:page.bottomAnchor],
        [scroll.leftAnchor constraintEqualToAnchor:page.leftAnchor constant:20],[scroll.rightAnchor constraintEqualToAnchor:page.rightAnchor constant:-20],
        [list.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [list.topAnchor constraintEqualToAnchor:g.topAnchor],[list.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-16],
        [list.leftAnchor constraintEqualToAnchor:g.leftAnchor],[list.rightAnchor constraintEqualToAnchor:g.rightAnchor]]];
    return list;
}
- (void)chooseTranslation:(NSString *)text {
    if (![self canUseOCR] || !SSTranslationEnabled() || !text.length) return;
    UIStackView *list = [self translationPage:_surface.hidden ? @"选文翻译" : @"图片翻译"];
    __weak typeof(self) weak = self;
    UIStackView *row = Row(@[Button(@"英译中", ^{ [weak translateOCR:text chinese:YES]; }),
                             Button(@"中译英", ^{ [weak translateOCR:text chinese:NO]; })]);
    row.spacing = 4; row.distribution = UIStackViewDistributionFillEqually;
    [list addArrangedSubview:Label(SSEngineTitle(SSCurrentEngine()))];
    [list addArrangedSubview:row];
    [list addArrangedSubview:Label(text)];
}

- (void)stageAPIText:(NSString *)text engine:(SSOnlineEngine)engine chinese:(BOOL)chinese note:(UILabel *)note {
    if (![self canUseOCR] || !SSIsAPI(engine) || SSCurrentEngine() != engine || !_sheetView || ![note isDescendantOfView:_sheetView]) return;
    NSDictionary *item = @{@"provider":@(engine),@"toChinese":@(chinese),@"text":text,@"time":@(NSDate.date.timeIntervalSince1970)};
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:item format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!data.length || data.length > 131072) { note.text = @"内容过长，请分段选择。"; return; }
    NSDate *expires = [NSDate dateWithTimeIntervalSinceNow:SSOnlineLifetime];
    [UIPasteboard.generalPasteboard setItems:@[@{SSOnlineItemType:data}]
        options:@{UIPasteboardOptionLocalOnly:@YES,UIPasteboardOptionExpirationDate:expires}];
    note.text = @"请打开「设置 → 智慧识屏 → 在线翻译与测试」，点「载入选文」核对原文。此请求两分钟内有效。";
    NSURL *settings = [NSURL URLWithString:@"App-Prefs:root=SmartScreenPrefs"];
    [UIApplication.sharedApplication openURL:settings options:@{} completionHandler:nil];
}

- (void)translateOCR:(NSString *)source chinese:(BOOL)chinese {
    SSOnlineEngine engine = SSCurrentEngine();
    if (![self canUseOCR] || engine == SSEngineNone || !source.length) return;
    NSString *text = source.copy;
    NSString *direction = chinese ? @"英译中" : @"中译英";
    NSString *title = [NSString stringWithFormat:@"%@ · %@",SSEngineTitle(engine),direction];
    UIStackView *list = [self translationPage:title];
    UILabel *note = Label(@"");
    note.textColor = UIColor.secondaryLabelColor;
    [list addArrangedSubview:note];
    __weak typeof(self) weak = self;
    if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
        note.text = @"没有可翻译的文字。";
    } else if (engine == SSEngineApple) {
        note.text = @"将下方文字发送给 Apple 在线翻译，不发送截图。";
        [list addArrangedSubview:Button(@"发送给 Apple 翻译", ^{
            SS17Panel *panel = weak;
            if (![panel canUseOCR] || !panel->_sheetView || ![note isDescendantOfView:panel->_sheetView] || SSCurrentEngine() != SSEngineApple) return;
            UIStackView *progress = [panel translationPage:title];
            UILabel *status = Label(@"正在连接 iOS 在线翻译…");
            [progress addArrangedSubview:status];
            [progress addArrangedSubview:Label(text)];
            [panel processOCR:SSOnlineChunks(text) index:0 output:[NSMutableString string] chinese:chinese status:status];
        })];
    } else if ([text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > SSOnlineMaxBytes) {
        note.text = @"选文过长，请分段选择，每次最多 60000 字节。";
    } else {
        note.text = [NSString stringWithFormat:@"继续会覆盖本机剪贴板，选文保留两分钟。请在设置页核对后发送给%@，可能产生费用。只传文字。",SSEngineTitle(engine)];
        [list addArrangedSubview:Button(@"复制并前往设置确认", ^{
            [weak stageAPIText:text engine:engine chinese:chinese note:note];
        })];
    }
    [list addArrangedSubview:Label(text)];
}
- (void)processOCR:(NSArray<NSString *> *)parts index:(NSUInteger)i output:(NSMutableString *)output chinese:(BOOL)chinese status:(UILabel *)status {
    if (![self canUseOCR] || !_sheetView || ![status isDescendantOfView:_sheetView]) return;
    if (SSCurrentEngine() != SSEngineApple) { [self stopTranslation]; return; }
    NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    while (i < parts.count && ![parts[i] stringByTrimmingCharactersInSet:space].length) {
        [output appendString:parts[i]]; i++;
    }
    if (i == parts.count) {
        [self showOCRSource:[parts componentsJoinedByString:@""] result:output.copy error:nil chinese:chinese];
        return;
    }
    status.text = [NSString stringWithFormat:@"正在翻译 %lu / %lu…",(unsigned long)i+1,(unsigned long)parts.count];
    NSString *part = parts[i];
    NSRange body = [part rangeOfString:[part stringByTrimmingCharactersInSet:space] options:NSLiteralSearch];
    if (body.location == NSNotFound) { [self stopTranslation]; return; }
    __weak typeof(self) weak = self;
    __weak UILabel *progress = status;
    [self requestText:[part substringWithRange:body] chinese:chinese reply:^(NSString *value, NSString *error){
        SS17Panel *panel = weak;
        UILabel *label = progress;
        if (![panel canUseOCR] || !panel->_sheetView || ![label isDescendantOfView:panel->_sheetView]) return;
        if (error || !value.length) {
            [panel showOCRSource:[parts componentsJoinedByString:@""] result:nil error:error ?: @"没有取得译文" chinese:chinese];
            return;
        }
        [output appendString:[part substringToIndex:body.location]];
        [output appendString:value];
        [output appendString:[part substringFromIndex:NSMaxRange(body)]];
        [panel processOCR:parts index:i+1 output:output chinese:chinese status:label];
    }];
}
- (void)copyOCR:(NSString *)text feedback:(UILabel *)feedback {
    if (![self canUseOCR] || !_sheetView || ![feedback isDescendantOfView:_sheetView] || !text.length) return;
    [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":text}] options:@{UIPasteboardOptionLocalOnly:@YES}];
    feedback.text = @"已复制";
    feedback.textColor = UIColor.secondaryLabelColor;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,feedback.text);
}
- (UIStackView *)ocrParagraphs:(NSString *)text feedback:(UILabel *)feedback {
    UIStackView *rows = [UIStackView new];
    rows.axis = UILayoutConstraintAxisVertical; rows.spacing = 12;
    __weak typeof(self) weak = self;
    // Limit layout work on very long images without omitting any text.
    __block NSUInteger count = 0;
    [text enumerateSubstringsInRange:NSMakeRange(0,text.length) options:NSStringEnumerationByParagraphs usingBlock:^(NSString *value, NSRange r, __unused NSRange enclosing, BOOL *stop) {
        if (!value.length) return;
        if (++count == 80) { value = [text substringFromIndex:r.location]; *stop = YES; }
        UIButton *button = Button(@"", ^{ [weak copyOCR:value feedback:feedback]; });
        [button setImage:[UIImage systemImageNamed:@"doc.on.doc"] forState:UIControlStateNormal];
        button.accessibilityLabel = [NSString stringWithFormat:@"复制第 %lu 段",(unsigned long)count];
        [button.widthAnchor constraintEqualToConstant:44].active = YES;
        UIStackView *row = Row(@[Label(value),button]); row.alignment = UIStackViewAlignmentTop;
        [rows addArrangedSubview:row];
    }];
    return rows;
}
- (void)showOCRSource:(NSString *)source result:(NSString *)result error:(NSString *)error chinese:(BOOL)chinese {
    UIStackView *list = [self translationPage:result ? @"翻译结果" : @"未完成翻译"];
    __weak typeof(self) weak = self;
    if (error.length) {
        UILabel *failure = Label(error); failure.textColor = UIColor.systemRedColor;
        [list addArrangedSubview:failure];
    }
    UILabel *feedback = Label(@"");
    UIStackView *original = [self ocrParagraphs:source feedback:feedback];
    UIStackView *translated = result ? [self ocrParagraphs:result feedback:feedback] : nil;
    UIButton *copy = Button(result ? @"复制译文" : @"复制原文", ^{
        [weak copyOCR:original.hidden ? result : source feedback:feedback];
    });
    original.hidden = result != nil;
    if (translated) {
        UISegmentedControl *mode = [[UISegmentedControl alloc] initWithItems:@[@"译文",@"原文"]];
        mode.selectedSegmentIndex = 0;
        [mode addAction:[UIAction actionWithHandler:^(UIAction *action){
            BOOL show = [(UISegmentedControl *)action.sender selectedSegmentIndex] == 0;
            original.hidden = show; translated.hidden = !show;
            [copy setTitle:show ? @"复制译文" : @"复制原文" forState:UIControlStateNormal];
            feedback.text = @"";
        }] forControlEvents:UIControlEventValueChanged];
        [list addArrangedSubview:mode];
    }
    UIButton *retry = Button(error ? @"重试" : (chinese ? @"改译英文" : @"改译中文"), ^{
        [weak translateOCR:source chinese:error ? chinese : !chinese];
    });
    UIStackView *bar = Row(@[copy,retry]);
    bar.distribution = UIStackViewDistributionFillEqually; bar.spacing = 4;
    [list addArrangedSubview:bar];
    [list addArrangedSubview:feedback];
    [list addArrangedSubview:original];
    if (translated) [list addArrangedSubview:translated];
}
