#import "SSScanSelection.h"

// Snapshot only geometry and presentation hints, never message models.
static void SSCardBoxes(UIView *v, UIWindow *w, CGRect clip, BOOL chat, int depth, int *budget, NSMutableArray *boxes) {
    if (--*budget < 0 || depth > 70 || v.hidden || v.alpha < .05) return;
    CGRect r = [v convertRect:v.bounds toView:w];
    CGRect shown = CGRectIntersection(clip,r);
    if (v.clipsToBounds) { if (CGRectIsEmpty(shown)) return; clip = shown; }
    NSString *name = NSStringFromClass(v.class).lowercaseString;
    if ([v.nextResponder isKindOfClass:UIViewController.class]) name = [name stringByAppendingString:NSStringFromClass(v.nextResponder.class).lowercaseString];
    chat = chat || [name rangeOfString:@"chat|messagecell|messagenode|msgcell|aio|msgcontent" options:NSRegularExpressionSearch].location != NSNotFound;
    NSUInteger before = boxes.count;
    for (UIView *child in v.subviews) {
        if (*budget <= 0 || boxes.count >= 32) return;
        SSCardBoxes(child,w,clip,chat,depth+1,budget,boxes);
    }
    if (CGRectIsEmpty(shown) || before != boxes.count || shown.size.width < w.bounds.size.width*.36 || shown.size.height < 48 || shown.size.height > w.bounds.size.height*.62) return;
    BOOL cell = [v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UICollectionViewCell.class] || [name containsString:@"messagecell"];
    BOOL card = [name rangeOfString:@"appmsg|appmessage|miniapp|miniprogram|wxa|sharecard|linkcard|richlink|webpage|structmsg|arkapp|finderfeed|videocard|urlmessage" options:NSRegularExpressionSearch].location != NSNotFound;
    if (!chat || (!cell && !card)) return;
    CGRect local = CGRectOffset(shown,-w.bounds.origin.x,-w.bounds.origin.y);
    [boxes addObject:@[[NSValue valueWithCGRect:local],card ? name : @""]];
}
static NSArray *SSChatBoxes(UIWindow *w) {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier.lowercaseString;
    if (![@[@"com.tencent.mqq",@"com.tencent.xin"] containsObject:bid]) return @[];
    NSMutableArray *boxes = [NSMutableArray array];
    int budget = 5000;
    SSCardBoxes(w,w,w.bounds,NO,0,&budget,boxes);
    return boxes.copy;
}
static NSArray *SSChatCards(NSArray *boxes, NSArray<SS17ScanLine *> *rows, CGSize size) {
    NSMutableArray *cards = [NSMutableArray array];
    for (NSArray *entry in boxes) {
        CGRect rect = [entry.firstObject CGRectValue];
        NSString *hint = entry.lastObject;
        NSMutableArray *parts = [NSMutableArray array];
        for (SS17ScanLine *row in rows) {
            CGPoint p = CGPointMake(CGRectGetMidX(row.box)*size.width,CGRectGetMidY(row.box)*size.height);
            if (CGRectContainsPoint(rect,p) && row.text.length) [parts addObject:row.text];
        }
        if (!parts.count) continue;
        NSString *body = [parts componentsJoinedByString:@"\n"];
        NSString *key = [hint stringByAppendingFormat:@"\n%@",body.lowercaseString];
        NSString *type = nil;
        if ([key rangeOfString:@"小程序|小游戏|wxa|miniapp|miniprogram" options:NSRegularExpressionSearch].location != NSNotFound) type = @"小程序";
        else if ([key rangeOfString:@"视频号|腾讯视频|哔哩哔哩|抖音|快手|bilibili|b23[.]tv|finderfeed|videocard|(?m:^视频$)" options:NSRegularExpressionSearch].location != NSNotFound) type = @"视频";
        else if ([key rangeOfString:@"https?://|www[.]|网页|公众号|webpage|linkcard|richlink|urlmessage|[a-z0-9-]+[.](com|cn|net|org)(/|\\b)" options:NSRegularExpressionSearch].location != NSNotFound) type = @"网页";
        else if (hint.length) type = @"分享卡片";
        if (!type || (!hint.length && parts.count < 2)) continue;
        [cards addObject:@[type,body]];
    }
    return cards.copy;
}
