#import <UIKit/UIKit.h>

@interface MGMainTabController : UIViewController

@property (nonatomic, assign, readonly) NSInteger selectedIndex;

- (void)selectTab:(NSInteger)index;
- (void)openChatsSearch;
- (void)setFloatingTabBarHidden:(BOOL)hidden animated:(BOOL)animated;
- (UINavigationController *)selectedNavigationController;

@end
