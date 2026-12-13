#import <UIKit/UIKit.h>
#import <Preferences/PSListController.h>
#if __has_include(<Preferences/PSSpecifier.h>)
#import <Preferences/PSSpecifier.h>
#endif
#import <notify.h>
#import "SSKeys.h"
#import "SSAppPicker.h"

static BOOL SSStoreSetting(NSString *key, id value) {
    CFStringRef domain = CFSTR(APELIN_PACKAGE_ID);
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, domain);
    if (!CFPreferencesAppSynchronize(domain)) return NO;
    notify_post(APELIN_PACKAGE_ID "/changed");
    return YES;
}

@interface SS17RootController : PSListController
@end

@implementation SS17RootController
- (id)readPreferenceValue:(PSSpecifier *)row {
    NSString *key = [row propertyForKey:@"key"];
    id fallback = [row propertyForKey:@"default"];
    if (!key.length) return fallback;
    id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, CFSTR(APELIN_PACKAGE_ID)));
    if ([key isEqual:@"blocked"]) return [value isKindOfClass:NSString.class] ? value : fallback;
    if ([value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSString.class]) return @([value boolValue]);
    return fallback;
}
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)row {
    NSString *key = [row propertyForKey:@"key"];
    if ([key isEqual:@"blocked"]) {
        if (!value) value = @"";
        if (![value isKindOfClass:NSString.class]) return;
    } else {
        if (![@[@"enabled", @"floating", @"haptic", @"translationButtons"] containsObject:key]) return;
        if (![value isKindOfClass:NSNumber.class] && ![value isKindOfClass:NSString.class]) return;
        value = @([value boolValue]);
    }
    if (!SSStoreSetting(key,value)) [self apiNotice:@"设置同步失败，请稍后重试"];
}
- (void)chooseBlockedApps:(__unused PSSpecifier *)row {
    [self.view endEditing:YES];
    CFStringRef domain = CFSTR(APELIN_PACKAGE_ID);
    CFPreferencesAppSynchronize(domain);
    id value = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("blocked"), domain));
    NSString *blocked = [value isKindOfClass:NSString.class] ? value : @"";
    __weak typeof(self) weak = self;
    SS17AppPicker *picker = [[SS17AppPicker alloc] initWithBlocked:blocked save:^BOOL(NSString *updated) {
        if (!SSStoreSetting(@"blocked",updated)) return NO;
        [weak reloadSpecifiers];
        return YES;
    }];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)apiNotice:(NSString *)message {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:message message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)editAPI:(NSInteger)p {
    NSString *name = @[@"百度翻译", @"有道智云", @"DeepL"][p];
    BOOL saved = SSReadKeys(p) != nil;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:name message:saved ? @"已保存，重新填写可替换。" : @"尚未配置" preferredStyle:UIAlertControllerStyleAlert];
    NSArray *labels = p == 2 ? @[@"API Key（Free / Pro）"] : @[p == 0 ? @"App ID" : @"应用 ID（App Key）", @"密钥"];
    for (NSString *label in labels) {
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
            f.placeholder = label;
            f.secureTextEntry = YES;
            f.keyboardType = UIKeyboardTypeASCIICapable;
            f.autocorrectionType = UITextAutocorrectionTypeNo;
            f.autocapitalizationType = UITextAutocapitalizationTypeNone;
        }];
    }
    NSArray<UITextField *> *fields = a.textFields;
    [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSString *app = p == 2 ? @"" : [fields.firstObject.text stringByTrimmingCharactersInSet:spaces];
        NSString *key = [fields.lastObject.text stringByTrimmingCharactersInSet:spaces];
        if (!key.length || (p != 2 && !app.length)) { [self apiNotice:@"请填写完整，未保存"]; return; }
        BOOL ok = SSWriteKeys(p, @{@"id":app, @"key":key});
        [self apiNotice:ok ? @"已保存" : @"无法写入钥匙串"];
    }]];
    if (saved) [a addAction:[UIAlertAction actionWithTitle:@"删除凭据" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        UIAlertController *confirm = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"删除%@凭据？",name] message:nil preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *sender) {
            [self apiNotice:SSWriteKeys(p,nil) ? @"已删除" : @"删除失败"];
        }]];
        [self presentViewController:confirm animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)editBaidu:(PSSpecifier *)row { [self editAPI:0]; }
- (void)editYoudao:(PSSpecifier *)row { [self editAPI:1]; }
- (void)editDeepL:(PSSpecifier *)row { [self editAPI:2]; }
- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
        for (PSSpecifier *row in _specifiers) {
            if (![row propertyForKey:@"key"]) continue;
            [row setProperty:@APELIN_PACKAGE_ID forKey:@"defaults"];
        }
    }
    return _specifiers;
}
@end
