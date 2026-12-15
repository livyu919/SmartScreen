- (void)startFullTranslation {
    if (![self canUseOCR] || !self.visiblePage || _quickBar.hidden || _sheetView || _photoLayer || _copyBar) return;
    if (_fullTask) {
        [_fullTask cancel]; _fullTask = nil;
        [self showNotice:@"已取消识别" success:NO]; return;
    }
    NSString *ocr=SSFTSelected(YES), *provider=SSFTSelected(NO);
    if (!ocr || !provider) { [self showNotice:@"请在全屏翻译设置中重新选择引擎" success:NO]; return; }
    NSString *issue=nil;
    BOOL local=[ocr isEqual:@"apple"];
    NSDictionary *keys=local ? nil : SSDirectRead(SSFTKey(ocr,YES),&issue);
    if (!local && !keys) { [self showNotice:issue ?: @"请先设置全屏 OCR 凭据" success:NO]; return; }
    if (![provider isEqual:@"apple"] && !SSDirectRead(provider,&issue)) {
        [self showNotice:issue ?: @"请先设置全屏翻译凭据" success:NO]; return;
    }
    UIImage *screen=self.visiblePage;
    UIViewController *host=self.window.rootViewController;
    if (!host || host.presentedViewController) return;
    __weak typeof(self) weak=self;
    void (^run)(void)=^{
        SS17Panel *panel=weak;
        if (!panel || panel->_fullTask || ![panel canUseOCR] || panel.visiblePage!=screen || panel->_quickBar.hidden) return;
        if (![ocr isEqual:SSFTSelected(YES)] || ![provider isEqual:SSFTSelected(NO)]) return;
        NSProgress *task=[NSProgress progressWithTotalUnitCount:1];
        panel->_fullTask=task;
        [panel showNotice:@"正在识别整屏，再点可取消" success:YES];
        void (^finish)(NSString *,NSString *)=^(NSString *text,NSString *problem){
            SS17Panel *p=weak;
            if (!p || p->_fullTask!=task) return;
            p->_fullTask=nil;
            if (task.cancelled || ![p canUseOCR] || p.visiblePage!=screen || p->_quickBar.hidden || p->_photoLayer || p->_sheetView) return;
            if (problem.length || !text.length) { [p showNotice:problem.length ? problem : @"未识别到文字" success:NO]; return; }
            if (![provider isEqual:SSFTSelected(NO)] || ![ocr isEqual:SSFTSelected(YES)]) { [p showNotice:@"引擎已更改，请重试" success:NO]; return; }
            UIViewController *root=p.window.rootViewController;
            if (!root || root.presentedViewController) { [p showNotice:@"当前窗口忙，请重试" success:NO]; return; }
            if ([provider isEqual:@"apple"]) {
                SSAppleTranslate(text,root,^(NSString *err){ [weak showNotice:err success:NO]; }); return;
            }
            if ([text lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>5000) { [p showNotice:@"全文超过 5000 字节，请分区翻译" success:NO]; return; }
            SSCloudEngine engine=[provider isEqual:@"baidu"] ? SSCloudBaidu : ([provider isEqual:@"youdao"] ? SSCloudYoudao : SSCloudDeepL);
            if (!SSShowFullTranslation(root,text,engine)) [p showNotice:@"全屏翻译面板暂时无法打开" success:NO];
        };
        if (local) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
            NSString *text=SSReadFullImage(screen,task);
            dispatch_async(dispatch_get_main_queue(),^{ finish(text,nil); });
        });
        else SSFullOCR(screen,ocr,keys,task,finish);
    };
    if (local) { run(); return; }
    NSString *msg=[NSString stringWithFormat:@"整张截图将上传至 %@ OCR，识别出的全文交给 %@ 翻译。服务商可能收费。",SSFTName(ocr,YES),SSFTName(provider,NO)];
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"全屏翻译" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"上传并翻译" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        dispatch_async(dispatch_get_main_queue(),run);
    }]];
    [host presentViewController:alert animated:YES completion:nil];
}
