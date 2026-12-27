#import <UIKit/UIKit.h>

@interface WQPatchesViewController : UITableViewController
// Entry point used by Apps → Import as Patch.
- (instancetype)initCreatingPatchForAppName:(NSString *)appName bundleID:(NSString *)bundleID;
@end
