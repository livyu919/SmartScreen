#pragma once
#import "SSProvider.h"
#import "../Sources/SSBallStyle.h"

static inline NSString *SSBallSnapshotPath(void) {
    return [SSProviderPath().stringByDeletingPathExtension stringByAppendingPathExtension:@"ball.plist"];
}
static inline NSDictionary *SSReadBallSnapshot(void) {
    NSString *path = SSBallSnapshotPath();
    if (!path) return nil;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data.length || data.length > 135168) return nil;
    id obj = [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil];
    if (![obj isKindOfClass:NSDictionary.class] || ![obj[@"ballStyle"] isKindOfClass:NSString.class] || ![obj[@"ballTransparent"] isKindOfClass:NSNumber.class]) return nil;
    return obj;
}
static inline BOOL SSWriteBallSnapshot(void) {
    NSString *path = SSBallSnapshotPath();
    if (!path) return NO;
    id (^read)(NSString *) = ^id(NSString *key){ return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, CFSTR(APELIN_PACKAGE_ID))); };
    id style = read(@"ballStyle");
    NSData *png = (!style || [style isEqual:@"image"]) ? read(@"ballImage") : nil;
    UIImage *photo = SSBallPhoto(png);
    if ([style isEqual:@"image"] && !photo) return NO;
    NSMutableDictionary *snapshot = [@{@"ballStyle":SSBallChoice(style,photo), @"ballEdgePercent":@(SSEdgePercent(read(@"ballEdgePercent"))), @"ballTransparent":@([read(@"ballTransparent") boolValue])} mutableCopy];
    if (photo) snapshot[@"ballImage"] = png;
    if ([snapshot isEqual:SSReadBallSnapshot()]) return YES;
    if (![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:snapshot format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    return [data writeToFile:path options:NSDataWritingAtomic error:nil];
}
