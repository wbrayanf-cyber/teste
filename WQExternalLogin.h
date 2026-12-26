// GPL-3.0-or-later
#import <UIKit/UIKit.h>
@interface WQExternalLogin : UIViewController
@property (nonatomic, copy) void (^onAuthorized)(void);
@end
