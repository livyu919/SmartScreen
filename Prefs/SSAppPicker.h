#import <UIKit/UIKit.h>

@interface SS17AppPicker : UITableViewController <UISearchBarDelegate>
- (instancetype)initWithBlocked:(NSString *)blocked save:(BOOL (^)(NSString *updated))save;
@end
