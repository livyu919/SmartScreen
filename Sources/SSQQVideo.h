#import <AVFoundation/AVFoundation.h>

static void SSQQFindPlayers(CALayer *layer, CALayer *root, CGRect clip, NSMutableArray *found, int depth, int *budget) {
    if (--*budget < 0 || depth > 72 || layer.hidden || layer.opacity < .05) return;
    CGRect visible = CGRectIntersection(clip,[layer convertRect:layer.bounds toLayer:root]);
    if (layer.masksToBounds && CGRectIsEmpty(visible)) return;
    if ([layer isKindOfClass:AVPlayerLayer.class] && !CGRectIsEmpty(visible) && visible.size.width >= 60 && visible.size.height >= 48) {
        AVPlayerLayer *player = (AVPlayerLayer *)layer;
        if (player.player.currentItem) [found addObject:player];
    }
    for (CALayer *child in layer.sublayers) {
        if (*budget <= 0) break;
        SSQQFindPlayers(child,root,layer.masksToBounds ? visible : clip,found,depth+1,budget);
    }
}
static NSArray<AVPlayerLayer *> *SSQQPlayers(UIWindow *window) {
    if (!window) return @[];
    NSMutableArray *found = [NSMutableArray array];
    int budget = 8000;
    SSQQFindPlayers(window.layer,window.layer,window.bounds,found,0,&budget);
    [found sortUsingComparator:^NSComparisonResult(AVPlayerLayer *a, AVPlayerLayer *b){
        CGRect x = [a convertRect:a.bounds toLayer:window.layer], y = [b convertRect:b.bounds toLayer:window.layer];
        return x.origin.y == y.origin.y ? [@(x.origin.x) compare:@(y.origin.x)] : [@(x.origin.y) compare:@(y.origin.y)];
    }];
    return found;
}
static NSURL *SSQQVideoFile(AVAsset *asset) {
    if (![asset isKindOfClass:AVURLAsset.class]) return nil;
    NSURL *url = ((AVURLAsset *)asset).URL;
    if (!url.isFileURL || ![@[@"mp4",@"mov",@"m4v"] containsObject:url.pathExtension.lowercaseString]) return nil;
    NSNumber *regular = nil;
    if (![url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil] || !regular.boolValue) return nil;
    return [NSFileManager.defaultManager isReadableFileAtPath:url.path] ? url : nil;
}
// Keep a temporary export alive through the entire Photos or activity callback.
@interface SS17Movie : NSObject
@property(nonatomic,strong) NSURL *url;
@property(nonatomic) BOOL temporary;
@end
@implementation SS17Movie
- (void)dealloc {
    if (_temporary && _url) [NSFileManager.defaultManager removeItemAtURL:_url error:nil];
}
@end
static void SSQQPrepare(AVAsset *asset, void (^done)(SS17Movie *,NSString *)) {
    void (^finish)(SS17Movie *,NSString *) = ^(SS17Movie *movie, NSString *error){
        dispatch_async(dispatch_get_main_queue(), ^{ done(movie,error); });
    };
    [asset loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray *tracks, NSError *error){
        if (error || !tracks.count || asset.hasProtectedContent || !asset.exportable) {
            finish(nil,@"该视频暂不可导出，请在 QQ 中打开原视频"); return;
        }
        SS17Movie *movie = [SS17Movie new];
        movie.url = SSQQVideoFile(asset);
        if (movie.url) { finish(movie,nil); return; }
        AVAssetExportSession *session = [[AVAssetExportSession alloc] initWithAsset:asset presetName:AVAssetExportPresetPassthrough];
        AVFileType type = [session.supportedFileTypes containsObject:AVFileTypeMPEG4] ? AVFileTypeMPEG4 : AVFileTypeQuickTimeMovie;
        if (![session.supportedFileTypes containsObject:type]) { finish(nil,@"当前视频格式无法导出"); return; }
        NSString *name = [NSUUID.UUID.UUIDString stringByAppendingPathExtension:[type isEqual:AVFileTypeMPEG4] ? @"mp4" : @"mov"];
        movie.url = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:name];
        movie.temporary = YES;
        session.outputURL = movie.url;
        session.outputFileType = type;
        [session exportAsynchronouslyWithCompletionHandler:^{
            if (session.status == AVAssetExportSessionStatusCompleted) finish(movie,nil);
            else finish(nil,@"视频导出失败，请等待加载完成后重试");
        }];
    }];
}
