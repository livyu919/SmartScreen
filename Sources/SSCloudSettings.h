#pragma once
#import "SSCloudTranslate.h"

static inline BOOL SSCloudFromSettings(UIViewController *host, NSString *selection, NSString *engine) {
    SSCloudEngine provider;
    if ([engine isEqual:@"baidu"]) provider = SSCloudBaidu;
    else if ([engine isEqual:@"youdao"]) provider = SSCloudYoudao;
    else if ([engine isEqual:@"deepl"]) provider = SSCloudDeepL;
    else return NO;
    return SSShowCloudTranslation(host, selection, provider);
}
