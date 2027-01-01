#import <UIKit/UIKit.h>

@interface MGCallsViewController : UIViewController

@property (nonatomic, assign, readonly) BOOL tabMode;

- (id)init;
- (id)initWithTabMode:(BOOL)tabMode;

@end
