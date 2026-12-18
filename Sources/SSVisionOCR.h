#pragma once
#import <Vision/Vision.h>
#import <CoreGraphics/CoreGraphics.h>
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
// Decode supported ImageIO representations (including HEIC/HEIF, GIF, APNG,
// TIFF, BMP and WebP when the OS codec is present) to a bounded, upright bitmap.
// UIKit cannot expose a stable playback frame for UIImage animation, so choose a
// representative middle frame. Unsupported, corrupt or protected data returns nil.
static inline UIImage *SSStaticOCRFrame(UIImage *image) {
    if (!image) return nil;
    if (image.images.count) return SSStaticOCRFrame(image.images[image.images.count/2]);
    CGSize size=image.size;
    if(size.width<=0||size.height<=0||!isfinite(size.width)||!isfinite(size.height))return nil;
    CGFloat factor=MIN(1.0,2400.0/MAX(1,size.width));
    CGImageRef source=image.CGImage;
    BOOL ownsSource=NO;
    if(!source && image.CIImage){
        CIImage *ci=image.CIImage;
        CGRect extent=CGRectStandardize(ci.extent);
        if(!CGRectIsInfinite(extent)&&!CGRectIsNull(extent)&&extent.size.width>0&&extent.size.height>0){
            size_t width=MAX(1,(size_t)ceil(size.width*factor*image.scale)),height=MAX(1,(size_t)ceil(size.height*factor*image.scale));
            CGColorSpaceRef color=CGColorSpaceCreateDeviceRGB();
            CGContextRef bitmap=CGBitmapContextCreate(NULL,width,height,8,0,color,kCGImageAlphaPremultipliedFirst|kCGBitmapByteOrder32Little);
            if(bitmap){
                CIContext *context=[CIContext contextWithCGContext:bitmap options:nil];
                CGRect destination=CGRectMake(0,0,width,height);
                [context drawImage:ci inRect:destination fromRect:extent];
                source=CGBitmapContextCreateImage(bitmap);
                ownsSource=source!=NULL;
                CGContextRelease(bitmap);
            }
            CGColorSpaceRelease(color);
        }
    }
    if(!source)return nil;
    UIImage *raw=[UIImage imageWithCGImage:source scale:image.scale>0?image.scale:1 orientation:image.imageOrientation];
    UIImage *result=nil;
    CGSize rawSize=raw.size;
    if(rawSize.width>0&&rawSize.height>0&&isfinite(rawSize.width)&&isfinite(rawSize.height)){
        // Limit the width for OCR while preserving the full height of long screenshots.
        // Capping the longest edge would shrink a scrolling screenshot until its text is unreadable.
        CGFloat outputScale=MIN(raw.scale,2400.0/MAX(1,rawSize.width));
        UIGraphicsImageRendererFormat *format=UIGraphicsImageRendererFormat.defaultFormat;format.scale=outputScale;format.opaque=YES;
        result=[[[UIGraphicsImageRenderer alloc]initWithSize:rawSize format:format]imageWithActions:^(UIGraphicsImageRendererContext *context){[UIColor.whiteColor setFill];[context fillRect:(CGRect){CGPointZero,rawSize}];[raw drawInRect:(CGRect){CGPointZero,rawSize}];}];
    }
    if(ownsSource)CGImageRelease(source);
    return result.CGImage?result:nil;
}
