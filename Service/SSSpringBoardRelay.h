#pragma once
#import "SSSpringBoardMailbox.h"

static inline NSString *SSSBPostRequest(NSDictionary *payload) {
    NSString *identifier=NSUUID.UUID.UUIDString.lowercaseString;
    NSDictionary *envelope=@{@"id":identifier,@"created":@([[NSDate date] timeIntervalSince1970]),@"payload":payload};
    if(!SSSBWrite(identifier,@"req",envelope))return nil;
    notify_post(SSSBRequestNotification);
    return identifier;
}
static inline void SSSBCancelRequest(NSString *identifier) {
    if(!SSSBValidID(identifier))return;
    SSSBDelete(identifier,@"req");
    if(SSSBWrite(identifier,@"cancel",@{@"id":identifier}))notify_post("com.user.smartscreen.ai.sb.cancel");
}
