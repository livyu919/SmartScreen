- (BOOL)canUseOCR {
    UIWindow *window = self.window;
    return window.isKeyWindow && window.windowScene.activationState == UISceneActivationStateForegroundActive &&
        (!window.windowScene.screen.isCaptured ||
         [NSBundle.mainBundle.bundleIdentifier.lowercaseString isEqualToString:@"com.ss.iphone.ugc.aweme"]) &&
        UIApplication.sharedApplication.protectedDataAvailable;
}
- (NSString *)ocrInput {
    return _picked.count ? self.selection.copy : _source.copy;
}
- (void)closeSearchConfirmation {
    if (!_sheetView) return;
    _searchWeb.navigationDelegate = nil;
    [_searchWeb stopLoading]; _searchWeb = nil;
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
- (UIStackView *)searchConfirmationPage:(NSString *)title {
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
    page.backgroundColor = UIColor.systemGroupedBackgroundColor;
    page.translatesAutoresizingMaskIntoConstraints = NO;
    [_surface addSubview:page];
    __weak typeof(self) weak=self;
    UILabel *heading=Label(title); heading.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    heading.textAlignment = NSTextAlignmentCenter;
    UIView *balance = [UIView new]; [balance.widthAnchor constraintEqualToConstant:40].active = YES;
    UIButton *close = SSHeaderButton(@"关闭",@"xmark.circle.fill",^{ [weak closeSearchConfirmation]; });
    UIButton *back = SSHeaderButton(@"网页后退", @"chevron.left", ^{
        SS17Panel *owner = weak;
        if ([owner canUseOCR] && owner->_searchWeb.canGoBack) [owner->_searchWeb goBack];
    });
    UIStackView *bar = Row(@[_searchWeb ? back : balance,heading,close]);
    bar.translatesAutoresizingMaskIntoConstraints = NO; [page addSubview:bar];
    [self enableSheetPan:bar];
    UIScrollView *scroll = [UIScrollView new]; scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    NSLayoutConstraint *bottom = [scroll.bottomAnchor constraintEqualToAnchor:page.bottomAnchor];
    bottom.priority = UILayoutPriorityDefaultHigh;
    [page addSubview:scroll];
    UIStackView *list = [UIStackView new]; list.axis = UILayoutConstraintAxisVertical; list.spacing = 12;
    list.translatesAutoresizingMaskIntoConstraints = NO; [scroll addSubview:list];
    UILayoutGuide *g = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [page.topAnchor constraintEqualToAnchor:_handle.bottomAnchor],[page.bottomAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.bottomAnchor],
        [page.leftAnchor constraintEqualToAnchor:_surface.leftAnchor],[page.rightAnchor constraintEqualToAnchor:_surface.rightAnchor],
        [bar.topAnchor constraintEqualToAnchor:page.topAnchor],
        [bar.leftAnchor constraintEqualToAnchor:page.leftAnchor constant:20],
        [bar.rightAnchor constraintEqualToAnchor:page.rightAnchor constant:-20],
        [scroll.topAnchor constraintEqualToAnchor:bar.bottomAnchor constant:8],
        bottom, [scroll.bottomAnchor constraintLessThanOrEqualToAnchor:self.keyboardLayoutGuide.topAnchor],
        [scroll.leftAnchor constraintEqualToAnchor:page.leftAnchor constant:14],[scroll.rightAnchor constraintEqualToAnchor:page.rightAnchor constant:-14],
        [list.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [list.topAnchor constraintEqualToAnchor:g.topAnchor],[list.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-16],
        [list.leftAnchor constraintEqualToAnchor:g.leftAnchor],[list.rightAnchor constraintEqualToAnchor:g.rightAnchor]]];
    WKWebView *web = _searchWeb;
    if (web) {
        scroll.hidden = YES;
        [page addSubview:web];
        [NSLayoutConstraint activateConstraints:@[
            [web.topAnchor constraintEqualToAnchor:scroll.topAnchor],
            [web.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor],
            [web.leadingAnchor constraintEqualToAnchor:page.leadingAnchor],
            [web.trailingAnchor constraintEqualToAnchor:page.trailingAnchor]]];
    }
    return list;
}
- (void)chooseTranslation:(NSString *)text {
    if (![self canUseOCR] || !text.length || _copyBar || _sheetView) return;
    UIViewController *host = self.window.rootViewController;
    while (host.presentedViewController) host = host.presentedViewController;
    if (host.viewIfLoaded.window != self.window || host.isBeingDismissed || host.isBeingPresented) return;
    SSTTranslateSelection(host,text,^(NSString *message){ [self showNotice:message success:NO]; });
}
