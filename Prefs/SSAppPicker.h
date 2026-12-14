#import <UIKit/UIKit.h>

@interface SS17AppPicker : UITableViewController <UISearchBarDelegate>
- (instancetype)initWithBlocked:(NSString *)blocked save:(BOOL (^)(NSString *updated))save;
- (instancetype)initWithModes:(NSDictionary *)modes save:(BOOL (^)(NSDictionary *updated))save;
@end
