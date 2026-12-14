- (BOOL)canUseOCR {
    UIWindow *window = self.window;
    return window.isKeyWindow && window.windowScene.activationState == UISceneActivationStateForegroundActive &&
        !window.windowScene.screen.isCaptured && UIApplication.sharedApplication.protectedDataAvailable;
}
- (NSString *)ocrInput {
    return _picked.count ? self.selection.copy : _source.copy;
}
- (void)stopTranslation {
    ++_selectionVersion;
    [_translationCard cancel]; _translationCard = nil;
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
    ++_selectionVersion;
    [_translationCard cancel]; _translationCard = nil;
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
    UIButton *close = SSHeaderButton(@"关闭",@"xmark.circle.fill",^{ [weak stopTranslation]; });
    UIStackView *bar = Row(@[balance,heading,close]);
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
    return list;
}
- (void)queueTranslation:(NSString *)text inlineSelection:(BOOL)inlineSelection {
    NSUInteger ticket = ++_selectionVersion;
    if (![self canUseOCR] || _sheetView || _photoLayer || _copyBar || !SSInstantTranslation() || !SSTranslationEnabled()) return;
    if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) return;
    NSString *snapshot = text.copy;
    SSOnlineEngine initial = SSCurrentEngine();
    __weak typeof(self) weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,480*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        SS17Panel *panel = weak;
        if (!panel || panel->_selectionVersion != ticket || ![panel canUseOCR] || panel->_dragging || panel->_resizing ||
            panel->_sheetView || panel->_photoLayer || panel->_copyBar || !SSInstantTranslation() || SSCurrentEngine()!=initial) return;
        if (inlineSelection) {
            if (!panel->_surface.hidden || panel->_inlineSelection.hidden || ![panel->_inlineSelection.selectedText isEqualToString:snapshot]) return;
        } else {
            UICollectionView *words = panel->_words;
            if (!words.superview || panel->_surface.hidden || words.dragging || words.decelerating || words.tracking ||
                ![panel.selection isEqualToString:snapshot]) return;
        }
        [panel chooseTranslation:snapshot];
    });
}
- (void)chooseTranslation:(NSString *)text {
    [self translateOCR:text chinese:SSTargetIsChinese(text)];
}
- (void)translateOCR:(NSString *)source chinese:(BOOL)chinese {
    if (![self canUseOCR] || !source.length || _copyBar || !SSTranslationEnabled()) return;
    UIStackView *list = [self translationPage:@"翻译"];
    _translationCard = [[SS17TranslationCard alloc] initWithHost:list source:source chinese:chinese];
    __weak typeof(self) weak = self;
    _translationCard.onConfigure = ^{ [weak setSheetExpanded:YES animated:YES]; };
    [_translationCard present];
}
