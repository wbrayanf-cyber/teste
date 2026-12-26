// SPDX-License-Identifier: GPL-3.0-or-later
#import <UIKit/UIKit.h>
@interface WQExternalDashboard : UIViewController
@property (nonatomic, copy) void (^openBrowser)(void);
@end
