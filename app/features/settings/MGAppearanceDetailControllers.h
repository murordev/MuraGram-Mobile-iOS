#import "MGSettingsKit.h"

@interface MGAppIconGridView : UIView

@property (nonatomic, copy) void (^onSelectIcon)(NSString *iconName);

+ (NSArray *)availableIconSpecs; /* Array of NSDictionary: name, titleEn, titleRu */
+ (NSString *)displayTitleForIconName:(NSString *)iconName;
+ (UIImage *)previewImageForIconName:(NSString *)iconName size:(CGFloat)size;
+ (CGFloat)preferredHeightForWidth:(CGFloat)width;
- (void)reloadSelection;

@end

@interface MGTextSizeViewController : MGSetBaseViewController
@end

@interface MGAutoNightViewController : MGSetBaseViewController
@end

@interface MGAnimationsSettingsViewController : MGSetBaseViewController
@end

@interface MGAppIconViewController : MGSetBaseViewController
+ (void)applyAppIconNamed:(NSString *)iconName fromController:(MGSetBaseViewController *)controller;
@end
