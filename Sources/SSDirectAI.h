#import <UIKit/UIKit.h>
void SSDirectAIConfigure(UIViewController *host, void (^ready)(NSDictionary *));
void SSDirectAITest(UIViewController *host);
void SSDirectAIHistory(UIViewController *host);
void SSDirectAISavedKeys(UIViewController *host);
NSDictionary *SSDirectAIInfo(NSString **issue);
NSURLSessionDataTask *SSDirectAIRequest(NSDictionary *info, NSString *action, NSString *text, NSData *jpeg, NSArray *history, void (^update)(NSString *), void (^done)(id,NSString *));
