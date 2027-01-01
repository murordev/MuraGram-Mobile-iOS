#import <UIKit/UIKit.h>
#include "mg_layout_rules.h"

@class CALayer;

extern NSString *const MGLanguageDidChangeNotification;

@interface MGPlatform : NSObject

+ (int)iosMajorVersion;
+ (int)iosMinorVersion;
+ (BOOL)isAtLeastIOS:(int)major minor:(int)minor;
+ (mg_device_tier)deviceTier;
+ (mg_glass_mode)glassMode;
+ (mg_ui_metrics)metricsForWidth:(CGFloat)width;

+ (UIEdgeInsets)safeAreaInsetsForView:(UIView *)view;
+ (CGFloat)topBarOriginYForView:(UIView *)view;
+ (void)enableFullScreenLayoutForViewController:(UIViewController *)vc;
+ (void)disableAutomaticInsetsForScrollView:(UIScrollView *)scrollView inViewController:(UIViewController *)vc;
+ (UIFont *)systemFontOfSize:(CGFloat)size bold:(BOOL)bold;
+ (UIFont *)systemFontOfSize:(CGFloat)size semibold:(BOOL)semibold;
+ (UIFont *)systemFontOfSize:(CGFloat)size weight:(CGFloat)weight;
+ (UIFont *)roundedFontOfSize:(CGFloat)size bold:(BOOL)bold;

+ (CGFloat)hairlineWidth;
+ (void)setAllowsGroupOpacity:(BOOL)allows onLayer:(CALayer *)layer;
+ (void)animateWithSpringDamping:(CGFloat)damping duration:(NSTimeInterval)duration animations:(void (^)(void))animations completion:(void (^)(BOOL finished))completion;

+ (void)triggerSelectionHaptic;
+ (void)triggerImpactHaptic;
+ (void)applyDarkKeyboard:(BOOL)dark toTextField:(UITextField *)field;

+ (BOOL)isPad;
+ (BOOL)isCompactPhone;
+ (CGFloat)compactSideInsetForWidth:(CGFloat)w;

+ (NSString *)preferredLanguageCode;
+ (void)setLanguageCode:(NSString *)code;
+ (NSString *)localized:(NSString *)key;

+ (NSString *)documentsDirectory;
+ (NSString *)appSupportDirectory;
+ (NSString *)cachesDirectory;

@end

static inline NSString *MGLoc(NSString *key) {
    return [MGPlatform localized:key];
}
