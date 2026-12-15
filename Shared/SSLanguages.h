#pragma once
#import "SSProvider.h"
#import <NaturalLanguage/NaturalLanguage.h>

// 每行：语言标记、显示名、百度、有道、DeepL。空值表示需自定义代码。
static inline NSArray<NSArray<NSString *> *> *SSLangRows(void) {
    return @[
        @[@"zh-Hans",@"简体中文",@"zh",@"zh-CHS",@"ZH-HANS"],
        @[@"zh-Hant",@"繁体中文",@"cht",@"zh-CHT",@"ZH-HANT"],
        @[@"en",@"英语",@"en",@"en",@"EN-US"],
        @[@"ja",@"日语",@"jp",@"ja",@"JA"],
        @[@"ko",@"韩语",@"kor",@"ko",@"KO"],
        @[@"fr",@"法语",@"fra",@"fr",@"FR"],
        @[@"de",@"德语",@"de",@"de",@"DE"],
        @[@"es",@"西班牙语",@"spa",@"es",@"ES"],
        @[@"ru",@"俄语",@"ru",@"ru",@"RU"],
        @[@"it",@"意大利语",@"it",@"it",@"IT"],
        @[@"pt",@"葡萄牙语",@"pt",@"pt",@"PT-PT"],
        @[@"ar",@"阿拉伯语",@"ara",@"ar",@"AR"],
        @[@"nl",@"荷兰语",@"nl",@"nl",@"NL"],
        @[@"pl",@"波兰语",@"pl",@"pl",@"PL"],
        @[@"tr",@"土耳其语",@"tr",@"tr",@"TR"]
    ];
}
static inline NSArray *SSLangKeys(void) { return @[@"TranslatePrimaryLang",@"TranslateSecondaryLang",@"AppleOfflineMode"]; }
static inline BOOL SSCodeValid(id code) {
    return [code isKindOfClass:NSString.class] && [code length] <= 32 &&
        [code rangeOfString:@"^[A-Za-z]{2,4}(-[A-Za-z0-9]{2,8})*$" options:NSRegularExpressionSearch].location != NSNotFound;
}
static inline NSDictionary *SSLanguagePrefs(void) {
    NSString *path = [SSProviderPath() stringByAppendingString:@".languages.plist"];
    NSDictionary *raw = path ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
    if (!raw) {
        CFPreferencesAppSynchronize(CFSTR(APELIN_PACKAGE_ID));
        raw = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("SSLanguageOptions"),CFSTR(APELIN_PACKAGE_ID)));
    }
    if (![raw isKindOfClass:NSDictionary.class]) raw = nil;
    NSArray *keys = SSLangKeys();
    NSMutableDictionary *prefs = [@{keys[0]:SSLangRows()[0],keys[1]:SSLangRows()[2],keys[2]:@1} mutableCopy];
    for (NSUInteger i=0;i<2;i++) {
        NSArray *row = raw[keys[i]];
        if (![row isKindOfClass:NSArray.class] || row.count!=5 || !SSCodeValid(row[0]) || ![row[1] isKindOfClass:NSString.class]) continue;
        if (SSCodeValid(row[2]) && SSCodeValid(row[3]) && SSCodeValid(row[4])) prefs[keys[i]]=row;
    }
    if ([@[@0,@1,@2] containsObject:raw[keys[2]] ?: NSNull.null]) prefs[keys[2]]=raw[keys[2]];
    return prefs;
}
static inline NSString *SSLangFamily(NSString *tag) {
    return [[tag componentsSeparatedByString:@"-"] firstObject].lowercaseString;
}
static inline NSArray<NSString *> *SSLanguageTarget(NSString *text, NSDictionary *prefs) {
    NSArray *first = prefs[@"TranslatePrimaryLang"], *second = prefs[@"TranslateSecondaryLang"];
    NSString *detected = [NLLanguageRecognizer dominantLanguageForString:text];
    if (!detected || [detected isEqual:NLLanguageUndetermined]) return first;
    if ([SSLangFamily(first[0]) isEqual:SSLangFamily(second[0])])
        return [detected caseInsensitiveCompare:first[0]] == NSOrderedSame ? second : first;
    return [SSLangFamily(detected) isEqual:SSLangFamily(first[0])] ? second : first;
}
