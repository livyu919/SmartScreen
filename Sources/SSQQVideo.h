#import <AVFoundation/AVFoundation.h>

static void SSQQFindPlayers(CALayer *layer, CALayer *root, CGRect clip, NSMutableArray *found, int depth, int *budget) {
    if (--*budget < 0 || depth > 72 || layer.hidden || layer.opacity < .05) return;
    CGRect visible = CGRectIntersection(clip,[layer convertRect:layer.bounds toLayer:root]);
    if (layer.masksToBounds && CGRectIsEmpty(visible)) return;
    if ([layer isKindOfClass:AVPlayerLayer.class] && !CGRectIsEmpty(visible) && visible.size.width >= 60 && visible.size.height >= 48) {
        AVPlayerLayer *player = (AVPlayerLayer *)layer;
        if (player.player.currentItem && player.readyForDisplay) [found addObject:player];
    }
    for (CALayer *child in layer.sublayers) {
        if (*budget <= 0 || found.count > 1) break;
        SSQQFindPlayers(child,root,layer.masksToBounds ? visible : clip,found,depth+1,budget);
    }
}
static AVPlayerLayer *SSQQPlayer(UIWindow *window) {
    NSMutableArray *found = [NSMutableArray array];
    int budget = 6500;
    SSQQFindPlayers(window.layer,window.layer,window.bounds,found,0,&budget);
    return budget > 0 && found.count == 1 ? found.firstObject : nil;
}
static NSURL *SSQQVideoFile(AVPlayerItem *item) {
    if (item.status != AVPlayerItemStatusReadyToPlay || ![item.asset isKindOfClass:AVURLAsset.class]) return nil;
    NSURL *url = ((AVURLAsset *)item.asset).URL;
    if (!url.isFileURL || ![@[@"mp4",@"mov",@"m4v"] containsObject:url.pathExtension.lowercaseString]) return nil;
    NSNumber *regular = nil;
    if (![url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil] || !regular.boolValue) return nil;
    return [NSFileManager.defaultManager isReadableFileAtPath:url.path] ? url : nil;
}
