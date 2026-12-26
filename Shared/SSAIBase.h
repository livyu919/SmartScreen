#pragma once
#import <Foundation/Foundation.h>

static inline NSString *SSAIBase(NSString *input) {
    NSURLComponents *c = [NSURLComponents componentsWithString:[input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
    if (![c.scheme.lowercaseString isEqual:@"https"] || !c.host.length || c.user || c.password || c.query || c.fragment || !c.URL) return nil;
    NSString *p = c.path ?: @"";
    while ([p hasSuffix:@"/"]) p = [p substringToIndex:p.length-1];
    for (NSString *suffix in @[@"/chat/completions",@"/models"]) if ([p hasSuffix:suffix]) { p = [p substringToIndex:p.length-suffix.length]; break; }
    c.path = p.length ? p : @"/v1";
    NSString *normalized=c.URL.absoluteString;
    while ([normalized hasSuffix:@"/"]) normalized=[normalized substringToIndex:normalized.length-1];
    return normalized;
}
