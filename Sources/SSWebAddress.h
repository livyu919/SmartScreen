#import <Foundation/Foundation.h>

// Distinguish malformed links from ordinary selections for the share prompt.
static NSURL *SSWebAddress(NSString *text, BOOL *linkLike) {
    *linkLike = NO;
    NSString *s = [text stringByReplacingOccurrencesOfString:@"[\\u200B\\uFEFF\\u2060]" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0,text.length)];
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\r\n<>《》【】“”‘’（）\"，。！？；、"]];
    for (NSArray *pair in @[@[@"：",@":"],@[@"／",@"/"],@[@"．",@"."]]) s = [s stringByReplacingOccurrencesOfString:pair[0] withString:pair[1]];
    NSString *compact = [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
    NSString *lower = compact.lowercaseString;
    BOOL explicitWeb = [lower hasPrefix:@"https://"] || [lower hasPrefix:@"http://"];
    BOOL www = [lower hasPrefix:@"www."];
    *linkLike = explicitWeb || www || [lower containsString:@"://"];
    if (explicitWeb || www) {
        // Don't append adjacent prose or another domain to a host.
        NSString *joined = [s stringByReplacingOccurrencesOfString:@"\\s*([:/?.&=#])\\s*" withString:@"$1" options:NSRegularExpressionSearch range:NSMakeRange(0,s.length)];
        NSString *body = explicitWeb && [joined containsString:@"://"] ? [joined substringFromIndex:NSMaxRange([joined rangeOfString:@"://"])] : joined;
        NSString *authority = [body componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]].firstObject;
        if ([authority rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) return nil;
        if ([body rangeOfString:@"\\s+(?:www\\.|[a-z0-9-]+\\.[a-z]{2,}(?:/|$)|[^\\x00-\\x7F])" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound) return nil;
        // Reject multiple schemes and ellipsized previews.
        NSString *rest = explicitWeb ? [compact substringFromIndex:NSMaxRange([compact rangeOfString:@"://"])] : compact;
        if ([rest containsString:@"://"] || [rest containsString:@"…"] || [rest hasSuffix:@"..."] || [rest containsString:@"\\"]) return nil;
        s = www ? [@"https://" stringByAppendingString:compact] : compact;
    } else {
        NSDataDetector *detector = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:nil];
        NSRange range = NSMakeRange(0,s.length);
        NSTextCheckingResult *match = [detector firstMatchInString:s options:0 range:range];
        if (!match) return nil;
        *linkLike = YES;
        if (!NSEqualRanges(match.range,range) || ![@[@"http",@"https"] containsObject:match.URL.scheme.lowercaseString]) return nil;
        s = [@"https://" stringByAppendingString:s];
    }
    NSURLComponents *parts = [NSURLComponents componentsWithString:s];
    if (!parts.host.length || parts.user || parts.password || ![@[@"http",@"https"] containsObject:parts.scheme.lowercaseString]) return nil;
    // OCR can join the user ID and the artworks tab across a line break.
    if ([@[@"www.pixiv.net", @"pixiv.net"] containsObject:parts.host.lowercaseString]) {
        NSString *path = parts.percentEncodedPath;
        NSString *fixed = [path stringByReplacingOccurrencesOfString:@"^(/(?:[a-z]{2}/)?users/[0-9]+)(?:[lI]|%7[Cc])?(artworks)(?=/|$)" withString:@"$1/$2" options:NSRegularExpressionSearch range:NSMakeRange(0,path.length)];
        if (![fixed isEqual:path]) parts.percentEncodedPath = fixed;
    }
    return parts.URL;
}
