#pragma once
#import <Vision/Vision.h>
#import <os/log.h>

static inline VNRecognizeTextRequest *SSMakeTextOCRRequest(void) {
    VNRecognizeTextRequest *request=[VNRecognizeTextRequest new];
    request.recognitionLevel=VNRequestTextRecognitionLevelAccurate;
    request.usesLanguageCorrection=YES;
    if(@available(iOS 16.0,*))request.automaticallyDetectsLanguage=YES;
    NSError *error=nil;
    NSArray<NSString *> *supported=[VNRecognizeTextRequest supportedRecognitionLanguagesForTextRecognitionLevel:VNRequestTextRecognitionLevelAccurate revision:request.revision error:&error];
    NSMutableArray<NSString *> *selected=[NSMutableArray array];
    for(NSString *preferred in @[@"zh-Hans",@"zh-Hant",@"en-US"])if([supported containsObject:preferred])[selected addObject:preferred];
    if(selected.count)request.recognitionLanguages=selected;
    if(error)os_log_error(OS_LOG_DEFAULT,"SmartScreen Vision language query failed: %{public}@",error.localizedDescription);
    return request;
}
static inline UIImage *SSStaticOCRFrame(UIImage *image) {
    if(!image)return nil;
    UIImage *frame=image;
    // UIImage's animated image view owns the playback clock; UIImage itself has
    // no stable public current-frame API, so use its first decoded frame.
    if(image.images.count)frame=image.images.firstObject;
    if(!frame)return nil;
    if(frame.imageOrientation==UIImageOrientationUp && frame.CGImage)return frame;
    CGSize size=frame.size;if(size.width<=0||size.height<=0)return nil;
    CGFloat scale=MIN(frame.scale,2400.0/MAX(size.width,size.height));
    CGSize pixels=CGSizeMake(MAX(1,round(size.width*scale)),MAX(1,round(size.height*scale)));
    UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat defaultFormat];format.scale=scale;format.opaque=YES;
    UIImage *normalized=[[[UIGraphicsImageRenderer alloc]initWithSize:size format:format]imageWithActions:^(UIGraphicsImageRendererContext *context){[[UIColor whiteColor]setFill];[context fillRect:(CGRect){CGPointZero,size}];[frame drawInRect:(CGRect){CGPointZero,size}];}];
    return normalized.CGImage?normalized:nil;
}
