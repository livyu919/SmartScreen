#import "SSAppPicker.h"

// These optional services are used only by the Settings bundle.
@protocol SS17AppWorkspace <NSObject>
+ (instancetype)defaultWorkspace;
- (NSArray *)allInstalledApplications;
- (NSArray *)allApplications;
@end

@protocol SS17AppProxy <NSObject>
- (NSString *)applicationIdentifier;
- (NSString *)bundleIdentifier;
- (NSString *)localizedName;
- (NSArray *)appTags;
- (NSURL *)bundleURL;
@end

@interface UIImage (SS17AppIcons)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)identifier format:(NSInteger)format scale:(CGFloat)scale;
@end

static NSArray<NSDictionary *> *SSInstalledApps(void) {
    NSArray *proxies = nil;
    @try {
        Class<SS17AppWorkspace> cls = (Class<SS17AppWorkspace>)NSClassFromString(@"LSApplicationWorkspace");
        if (![cls respondsToSelector:@selector(defaultWorkspace)]) return @[];
        id<SS17AppWorkspace> workspace = [cls defaultWorkspace];
        if ([workspace respondsToSelector:@selector(allInstalledApplications)]) proxies = [workspace allInstalledApplications];
        if (!proxies.count && [workspace respondsToSelector:@selector(allApplications)]) proxies = [workspace allApplications];
    } @catch (__unused NSException *error) { return @[]; }
    if (![proxies isKindOfClass:NSArray.class]) return @[];
    NSMutableDictionary *entries = [NSMutableDictionary dictionary];
    for (id<SS17AppProxy> app in proxies) {
        @try {
            NSString *bid = [app respondsToSelector:@selector(applicationIdentifier)] ? [app applicationIdentifier] : nil;
            if (!bid && [app respondsToSelector:@selector(bundleIdentifier)]) bid = [app bundleIdentifier];
            if (![bid isKindOfClass:NSString.class] || !bid.length) continue;
            if ([app respondsToSelector:@selector(appTags)] && [[app appTags] containsObject:@"hidden"]) continue;
            NSURL *url = [app respondsToSelector:@selector(bundleURL)] ? [app bundleURL] : nil;
            if (url && ![url.pathExtension.lowercaseString isEqualToString:@"app"]) continue;
            NSString *name = [app respondsToSelector:@selector(localizedName)] ? [app localizedName] : nil;
            if (![name isKindOfClass:NSString.class] || !name.length) name = bid;
            entries[bid.lowercaseString] = @{@"id":bid, @"name":name, @"bundle":url ?: NSNull.null};
        } @catch (__unused NSException *error) { continue; }
    }
    return [entries.allValues sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult order = [a[@"name"] localizedStandardCompare:b[@"name"]];
        return order == NSOrderedSame ? [a[@"id"] compare:b[@"id"]] : order;
    }];
}

static UIImage *SSAppIcon(NSDictionary *entry, CGFloat scale) {
    @try {
        if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
            UIImage *icon = [UIImage _applicationIconImageForBundleIdentifier:entry[@"id"] format:2 scale:scale];
            if (icon) return icon;
        }
        NSURL *url = entry[@"bundle"];
        if ([url isKindOfClass:NSURL.class] && url.isFileURL) {
            NSBundle *bundle = [NSBundle bundleWithURL:url];
            NSDictionary *info = bundle.infoDictionary;
            NSArray *files = info[@"CFBundleIcons"][@"CFBundlePrimaryIcon"][@"CFBundleIconFiles"] ?: info[@"CFBundleIconFiles"];
            NSString *filename = files.lastObject ?: info[@"CFBundleIconFile"];
            if (filename.length) return [UIImage imageNamed:filename inBundle:bundle compatibleWithTraitCollection:nil];
        }
    } @catch (__unused NSException *error) { return nil; }
    return nil;
}

@implementation SS17AppPicker {
    BOOL (^_save)(NSString *);
    BOOL (^_saveModes)(NSDictionary *);
    NSMutableDictionary<NSString *,NSString *> *_chosen;
    NSDictionary *_original;
    NSArray<NSDictionary *> *_all, *_rows;
    NSCache<NSString *,UIImage *> *_icons;
    UISegmentedControl *_scope;
    UISearchBar *_search;
    BOOL _loaded, _hasApps;
    NSCountedSet *_names;
}

- (instancetype)initWithBlocked:(NSString *)blocked save:(BOOL (^)(NSString *))save {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _save = [save copy];
        _chosen = [NSMutableDictionary dictionary];
        NSCharacterSet *delimiters = [NSCharacterSet characterSetWithCharactersInString:@",，;； \t\n\r"];
        for (NSString *bid in [blocked componentsSeparatedByCharactersInSet:delimiters]) {
            if (bid.length) _chosen[bid.lowercaseString] = bid;
        }
        _original = _chosen.copy;
        _icons = [NSCache new]; _icons.countLimit = 128;
    }
    return self;
}

- (instancetype)initWithModes:(NSDictionary *)modes save:(BOOL (^)(NSDictionary *))save {
    if ((self = [self initWithBlocked:@"" save:nil])) {
        _saveModes = [save copy];
        for (NSString *key in modes) {
            id mode = [modes[key] isEqual:@"press"] ? @"keys" : modes[key];
            if ([mode isEqual:@"ball"] || [mode isEqual:@"keys"]) _chosen[key.lowercaseString] = mode;
        }
        _original = _chosen.copy;
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = _saveModes ? @"按应用设置触发方式" : @"应用黑名单";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancelPicker)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(savePicker)];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 64;
    CGFloat width = self.tableView.bounds.size.width;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0,0,width,98)];
    _search = [[UISearchBar alloc] initWithFrame:CGRectMake(0,0,width,52)];
    _search.searchBarStyle = UISearchBarStyleMinimal;
    _search.placeholder = @"应用名称或 Bundle ID";
    _search.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _search.autocorrectionType = UITextAutocorrectionTypeNo;
    _search.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _search.delegate = self;
    [header addSubview:_search];
    _scope = [[UISegmentedControl alloc] initWithItems:@[@"全部",@"已选"]];
    _scope.frame = CGRectMake(16,56,MAX(0,width-32),32);
    _scope.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _scope.selectedSegmentIndex = 0;
    [_scope addTarget:self action:@selector(filterRows) forControlEvents:UIControlEventValueChanged];
    [header addSubview:_scope];
    self.tableView.tableHeaderView = header;
    [self filterRows];
    __weak typeof(self) weak = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{ @autoreleasepool {
        NSArray *installed = SSInstalledApps();
        dispatch_async(dispatch_get_main_queue(), ^{ [weak installRows:installed]; });
    }});
}

- (void)installRows:(NSArray<NSDictionary *> *)installed {
    NSMutableArray *rows = installed.mutableCopy;
    NSMutableDictionary *missing = _original.mutableCopy;
    for (NSDictionary *app in installed) [missing removeObjectForKey:[app[@"id"] lowercaseString]];
    NSArray *missingIDs = _saveModes ? missing.allKeys : missing.allValues;
    for (NSString *bid in [missingIDs sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)]) {
        [rows addObject:@{@"id":bid, @"name":@"未列出的应用"}];
    }
    _names = [[NSCountedSet alloc] initWithArray:[installed valueForKey:@"name"]];
    _all = rows.copy; _loaded = YES; _hasApps = installed.count > 0;
    [self filterRows];
}

- (void)filterRows {
    [_scope setTitle:[NSString stringWithFormat:@"已选 %lu",(unsigned long)_chosen.count] forSegmentAtIndex:1];
    NSString *query = [_search.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *entry in _all) {
        NSString *bid = entry[@"id"];
        if (_scope.selectedSegmentIndex == 1 && !_chosen[bid.lowercaseString]) continue;
        if (query.length && ![entry[@"name"] localizedCaseInsensitiveContainsString:query] && ![bid localizedCaseInsensitiveContainsString:query]) continue;
        [rows addObject:entry];
    }
    _rows = rows.copy;
    [_scope setTitle:[NSString stringWithFormat:@"全部 %lu", (unsigned long)_all.count] forSegmentAtIndex:0];
    self.navigationController.modalInPresentation = ![_original isEqualToDictionary:_chosen];
    self.navigationItem.rightBarButtonItem.enabled = _loaded && ![_original isEqualToDictionary:_chosen];
    [self.tableView reloadData];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (!_loaded) return @"正在读取应用…";
    if (!_hasApps) return @"未能读取应用列表，请关闭后重试。";
    if (!_rows.count) return _search.text.length ? @"没有匹配的应用，请尝试其他关键词。" : @"还没有选择应用，请在「全部」中勾选。";
    return nil;
}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text { [self filterRows]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar { [bar resignFirstResponder]; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _rows.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"SS17App"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"SS17App"];
    NSDictionary *entry = _rows[path.row];
    NSString *bid = entry[@"id"];
    UIImage *icon = [_icons objectForKey:bid];
    if (!icon) {
        icon = SSAppIcon(entry,tableView.traitCollection.displayScale) ?: [UIImage systemImageNamed:@"app.fill"];
        if (icon) [_icons setObject:icon forKey:bid];
    }
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    BOOL chosen = _chosen[bid.lowercaseString] != nil;
    content.text = entry[@"name"];
    BOOL showID = !entry[@"bundle"] || [_names countForObject:content.text] > 1 || _search.text.length;
    content.secondaryText = showID && ![content.text isEqualToString:bid] ? bid : nil;
    content.secondaryTextProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    content.secondaryTextProperties.color = UIColor.secondaryLabelColor;
    content.secondaryTextProperties.numberOfLines = 2;
    content.image = icon;
    content.imageProperties.maximumSize = CGSizeMake(38,38);
    content.imageProperties.reservedLayoutSize = CGSizeMake(38,38);
    content.imageProperties.cornerRadius = 8;
    cell.contentConfiguration = content;
    if (_saveModes) {
        NSString *mode = _chosen[bid.lowercaseString];
        UILabel *label = (UILabel *)cell.accessoryView ?: [UILabel new];
        label.text = [mode isEqual:@"keys"] ? @"实体按键" : (chosen ? @"悬浮球" : @"跟随默认");
        label.font = [UIFont systemFontOfSize:15];
        label.textColor = chosen ? UIColor.systemBlueColor : UIColor.secondaryLabelColor;
        [label sizeToFit];
        cell.accessoryView = label;
        cell.accessibilityValue = label.text;
        cell.accessibilityTraits = UIAccessibilityTraitButton;
        return cell;
    }
    UIImageView *mark = (UIImageView *)cell.accessoryView;
    if (!mark) {
        mark = [[UIImageView alloc] initWithFrame:CGRectMake(0,0,24,24)];
        mark.contentMode = UIViewContentModeScaleAspectFit;
        cell.accessoryView = mark;
    }
    mark.image = [UIImage systemImageNamed:chosen ? @"checkmark.circle.fill" : @"circle"];
    mark.tintColor = chosen ? UIColor.systemBlueColor : UIColor.tertiaryLabelColor;
    cell.accessibilityTraits = UIAccessibilityTraitButton | (chosen ? UIAccessibilityTraitSelected : 0);
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:NO];
    NSString *bid = _rows[path.row][@"id"];
    NSString *key = bid.lowercaseString;
    if (_saveModes) {
        [_search resignFirstResponder];
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:_rows[path.row][@"name"] message:@"选择触发方式，点列表右上角「完成」保存。" preferredStyle:UIAlertControllerStyleAlert];
        NSDictionary *titles = @{@"":@"跟随默认", @"keys":@"仅实体按键", @"ball":@"仅悬浮球"};
        for (NSString *mode in @[@"",@"keys",@"ball"]) {
            [sheet addAction:[UIAlertAction actionWithTitle:titles[mode] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
                if (mode.length) self->_chosen[key] = mode;
                else [self->_chosen removeObjectForKey:key];
                [self filterRows];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    if (_chosen[key]) [_chosen removeObjectForKey:key];
    else _chosen[key] = _original[key] ?: bid;
    [self filterRows];
}
- (void)cancelPicker { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)savePicker {
    NSArray *ids = [_chosen.allValues sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
    BOOL saved = _saveModes ? _saveModes(_chosen.copy) : _save([ids componentsJoinedByString:@","]);
    if (saved) { [self cancelPicker]; return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:(_saveModes ? @"触发方式保存失败" : @"黑名单保存失败") message:@"请重试。" preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
