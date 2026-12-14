#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>

// Only read object-valued getters on the current presentation path.
static id SSDYValue(id object, NSString *key) {
    if (!object) return nil;
    SEL sel = NSSelectorFromString(key);
    Method method = class_getInstanceMethod(object_getClass(object),sel);
    if (!method || method_getNumberOfArguments(method)!=2 || method_getTypeEncoding(method)[0]!='@') return nil;
    @try { return [object valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}
static NSURL *SSDYURL(id video) {
    for (NSString *key in @[@"playAddr",@"playURL",@"playURLModel"]) {
        id addr = SSDYValue(video,key);
        if (!addr) continue;
        id list = SSDYValue(addr,@"originURLList") ?: SSDYValue(addr,@"urlList") ?: addr;
        for (id value in ([list isKindOfClass:NSArray.class] ? list : @[list])) {
            NSURL *url = [value isKindOfClass:NSString.class] ? [NSURL URLWithString:value] : ([value isKindOfClass:NSURL.class] ? value : nil);
            if ([url.scheme.lowercaseString isEqual:@"https"] && url.host.length && !url.user && !url.password && ![url.path.lowercaseString containsString:@"playwm"]) return url;
        }
    }
    return nil;
}
static void SSDYFind(CALayer *layer, UIWindow *w, CGRect clip, NSMutableArray *models, NSMutableArray *items, int *budget, int depth) {
    if (--*budget < 0 || depth>72 || layer.hidden || layer.opacity<.05) return;
    CGRect visible = CGRectIntersection(clip,[layer convertRect:layer.bounds toLayer:w.layer]);
    if (layer.masksToBounds && CGRectIsEmpty(visible)) return;
    if (CGRectContainsPoint(visible,CGPointMake(CGRectGetMidX(w.bounds),CGRectGetMidY(w.bounds))) && visible.size.width > w.bounds.size.width*.65) {
        if ([layer isKindOfClass:AVPlayerLayer.class]) {
            AVPlayerItem *item = ((AVPlayerLayer *)layer).player.currentItem;
            if (item && ![items containsObject:item]) [items addObject:item];
        }
        UIView *view = [layer.delegate isKindOfClass:UIView.class] ? (UIView *)layer.delegate : nil;
        for (id host in (view ? @[view,view.nextResponder ?: view] : @[])) {
            NSString *name = NSStringFromClass([host class]).lowercaseString;
            if (![name containsString:@"aweme"] && ![name containsString:@"feed"] && ![name containsString:@"player"] && ![name containsString:@"awe"]) continue;
            id model = SSDYValue(host,@"aweme") ?: SSDYValue(host,@"awemeModel") ?: SSDYValue(host,@"currentAweme") ?: SSDYValue(host,@"model");
            if (!model || [models indexOfObjectIdenticalTo:model]!=NSNotFound) continue;
            id video = SSDYValue(model,@"video");
            if (video && SSDYURL(video)) [models addObject:model];
        }
    }
    for (CALayer *child in layer.sublayers.reverseObjectEnumerator) {
        if (*budget<=0) break;
        SSDYFind(child,w,layer.masksToBounds ? visible : clip,models,items,budget,depth+1);
    }
}
static id SSDYSource(UIWindow *window) {
    if (!window) return nil;
    NSMutableArray *models = [NSMutableArray array], *items = [NSMutableArray array];
    int budget = 8000;
    SSDYFind(window.layer,window,window.bounds,models,items,&budget,0);
    if (models.count==1) return models.firstObject;
    return items.count==1 ? items.firstObject : nil;
}
static AVAsset *SSDYAsset(id source) {
    if ([source isKindOfClass:AVPlayerItem.class]) return ((AVPlayerItem *)source).asset;
    NSURL *url = SSDYURL(SSDYValue(source,@"video"));
    return url ? [AVURLAsset URLAssetWithURL:url options:nil] : nil;
}
@interface SS17Movie : NSObject
@property(nonatomic,strong) NSURL *url;
@end
@implementation SS17Movie
- (void)dealloc { if (_url) [NSFileManager.defaultManager removeItemAtURL:_url error:nil]; }
@end
static void SSDYPrepare(AVAsset *asset, void (^done)(SS17Movie *,NSString *)) {
    void (^finish)(SS17Movie *,NSString *) = ^(SS17Movie *movie, NSString *error){
        dispatch_async(dispatch_get_main_queue(), ^{ done(movie,error); });
    };
    [asset loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray *tracks, NSError *error){
        if (error || !tracks.count || asset.hasProtectedContent || !asset.exportable) {
            finish(nil,@"当前作品没有可导出的播放源"); return;
        }
        AVAssetExportSession *session = [[AVAssetExportSession alloc] initWithAsset:asset presetName:AVAssetExportPresetPassthrough];
        AVFileType type = [session.supportedFileTypes containsObject:AVFileTypeMPEG4] ? AVFileTypeMPEG4 : AVFileTypeQuickTimeMovie;
        if (![session.supportedFileTypes containsObject:type]) { finish(nil,@"当前视频格式无法导出"); return; }
        SS17Movie *movie = [SS17Movie new];
        NSString *name = [NSUUID.UUID.UUIDString stringByAppendingPathExtension:[type isEqual:AVFileTypeMPEG4] ? @"mp4" : @"mov"];
        movie.url = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:name];
        session.outputURL = movie.url;
        session.outputFileType = type;
        [session exportAsynchronouslyWithCompletionHandler:^{
            if (session.status == AVAssetExportSessionStatusCompleted) finish(movie,nil);
            else finish(nil,@"视频导出失败，请等待加载完成后重试");
        }];
    }];
}
