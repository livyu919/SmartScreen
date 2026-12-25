#pragma once
#import "SSDirectConfig.h"
static inline NSArray *SSFTIDs(BOOL ocr) {
    return ocr ? @[@"apple",@"baidu",@"youdao",@"tencent",@"paddle"] : @[@"apple",@"baidu",@"youdao",@"deepl"];
}
static inline NSString *SSFTName(NSString *key, BOOL ocr) {
    if ([key isEqual:@"apple"]) return ocr ? @"Apple Vision" : @"Apple 原生翻译";
    return @{@"baidu":@"百度",@"youdao":@"有道",@"deepl":@"DeepL",@"tencent":@"腾讯云",@"paddle":@"PaddleOCR"}[key ?: @""];
}
static inline NSString *SSFTPath(BOOL ocr) {
    return [SSProviderPath() stringByAppendingPathExtension:ocr ? @"FTOCREngine" : @"FTTranslateEngine"];
}
static inline NSString *SSFTSelected(BOOL ocr) {
    NSString *path=SSFTPath(ocr);
    NSError *error=nil;
    NSString *s=path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error] : nil;
    if (!s && [error.domain isEqual:NSCocoaErrorDomain] && error.code==NSFileReadNoSuchFileError) return @"apple";
    return [SSFTIDs(ocr) containsObject:s ?: @""] ? s : nil;
}
static inline NSString *SSFTKey(NSString *engine, BOOL ocr) {
    return ocr ? [@"ocr." stringByAppendingString:engine] : engine;
}
