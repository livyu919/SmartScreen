#import <Foundation/Foundation.h>
NSDictionary *SSDirectAIInfo(NSString **issue);
NSURLSessionDataTask *SSDirectAIRequest(NSString *action, NSString *text, NSData *jpeg, NSArray *history, void (^done)(id,NSString *));
