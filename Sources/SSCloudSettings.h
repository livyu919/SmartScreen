#pragma once
#import "SSCloudTranslate.h"
// 示例约定 TranslateEngine 为 baidu / youdao / deepl 字符串。
// 如果项目用数字枚举，请先按项目自己的映射转换。未知值不发送文本。
static inline BOOL SSCloudFromSettings(UIViewController *host, NSString *selection, NSDictionary *settings) {
    id engine = settings[@"TranslateEngine"];
    if (![engine isKindOfClass:NSString.class]) return NO;
    NSString *name = [engine lowercaseString];
    SSCloudEngine e;
    NSString *identifier = nil, *secret = nil;
    if ([name isEqualToString:@"baidu"]) {
        e = SSCloudBaidu;
        identifier = settings[@"TranslateBaiduAppID"];
        secret = settings[@"TranslateBaiduSecret"];
    } else if ([name isEqualToString:@"youdao"]) {
        e = SSCloudYoudao;
        identifier = settings[@"TranslateYoudaoAppKey"];
        secret = settings[@"TranslateYoudaoAppSecret"];
    } else if ([name isEqualToString:@"deepl"]) {
        e = SSCloudDeepL;
        secret = settings[@"TranslateDeepLAuthKey"];
    } else return NO;
    if ((identifier && ![identifier isKindOfClass:NSString.class]) || (secret && ![secret isKindOfClass:NSString.class])) return NO;
    return SSShowCloudTranslation(host,selection,e,nil,identifier,secret);
}
