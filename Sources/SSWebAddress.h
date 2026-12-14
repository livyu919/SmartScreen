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

// Only promote a whole selection to a URL. Never resolve local file references.
static id SSShareValue(NSString *original) {
    NSString *s = [original stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!s.length || s.length > 8000) return original;
    NSRange full = NSMakeRange(0,s.length);
    if ([s rangeOfString:@"^[A-Za-z][A-Za-z0-9+.-]*:" options:NSRegularExpressionSearch].location == 0) {
        NSURLComponents *parts = [NSURLComponents componentsWithString:s];
        NSString *scheme = parts.scheme.lowercaseString;
        if (!scheme || parts.user || parts.password) return original;
        if (![@[@"http",@"https"] containsObject:scheme]) {
            if ([@[@"file",@"data",@"javascript",@"blob",@"about",@"vbscript"] containsObject:scheme] ||
                [s rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) return original;
            if (![s containsString:@"://"] && ![@[@"mailto",@"tel",@"sms",@"magnet",@"geo",@"facetime",@"facetime-audio"] containsObject:scheme]) return original;
            return parts.URL ?: (id)original;
        }
    }
    static NSDataDetector *detector;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ detector = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypePhoneNumber | NSTextCheckingTypeLink error:nil]; });
    NSTextCheckingResult *match = [detector firstMatchInString:s options:0 range:full];
    if (match && NSEqualRanges(match.range,full)) {
        if (match.resultType == NSTextCheckingTypeLink && [match.URL.scheme.lowercaseString isEqualToString:@"mailto"]) return match.URL;
        if (match.resultType == NSTextCheckingTypePhoneNumber && [s rangeOfString:@"^\\+?[0-9() -]+$" options:NSRegularExpressionSearch].location == 0) {
            NSString *number = [s stringByReplacingOccurrencesOfString:@"[() -]" withString:@"" options:NSRegularExpressionSearch range:full];
            return [NSURL URLWithString:[@"tel:" stringByAppendingString:number]] ?: (id)original;
        }
    }
    // Avoid merging adjacent words into a URL path. Allow wrapped OCR lines.
    if ([s rangeOfString:@"[^:/?.&=#\\s][ \\t]+[^:/?.&=#\\s]" options:NSRegularExpressionSearch].location != NSNotFound) return original;
    BOOL linkLike = NO;
    NSURL *web = SSWebAddress(s,&linkLike);
    return web && web.absoluteString.length <= 8000 ? (id)web : original;
}
