#import <UIKit/UIKit.h>
#import "MGIconCatalog.h"
#import "MGPlatform.h"
#import "MGTheme.h"

@class MGLiquidGlassView;

/* Shared UIKit primitives for the Telegram-iOS-master (v13.5) Settings v2 suite.
   Inset rounded r=26 cards + floating MGLiquidGlassView capsule navigation bar.
   Strict MRC (-fno-objc-arc), iOS 5.1+ compatible. */

typedef enum MGSetRowKind {
    MGSetRowDisclosure = 0,
    MGSetRowSwitch     = 1,
    MGSetRowValue      = 2,
    MGSetRowAction     = 3,
    MGSetRowDestruct   = 4,
    MGSetRowCheck      = 5,
    MGSetRowCustom     = 6
} MGSetRowKind;

@interface MGSetRow : NSObject
@property (nonatomic, assign) MGSetRowKind kind;
@property (nonatomic, assign) NSInteger tag;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *detail;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, assign) BOOL hasIcon;
@property (nonatomic, assign) MGIconKind icon;
@property (nonatomic, retain) UIColor *iconColor;
@property (nonatomic, assign) BOOL switchOn;
@property (nonatomic, assign) BOOL checked;
@property (nonatomic, assign) BOOL disabled;
@property (nonatomic, copy) void (^onTap)(void);
@property (nonatomic, copy) void (^onSwitch)(BOOL on);

+ (instancetype)disclosure:(NSString *)title
                    detail:(NSString *)detail
                      icon:(MGIconKind)icon
                 iconColor:(UIColor *)iconColor
                     onTap:(void (^)(void))onTap;
+ (instancetype)disclosure:(NSString *)title
                    detail:(NSString *)detail
                     onTap:(void (^)(void))onTap;
+ (instancetype)toggle:(NSString *)title
                    on:(BOOL)on
              onSwitch:(void (^)(BOOL on))onSwitch;
+ (instancetype)action:(NSString *)title
           destructive:(BOOL)destructive
                 onTap:(void (^)(void))onTap;
+ (instancetype)check:(NSString *)title
              checked:(BOOL)checked
                onTap:(void (^)(void))onTap;
@end

@interface MGSetSection : NSObject
@property (nonatomic, copy) NSString *header;
@property (nonatomic, copy) NSString *footer;
@property (nonatomic, retain) NSMutableArray *rows;

+ (instancetype)sectionWithHeader:(NSString *)header footer:(NSString *)footer;
- (void)addRow:(MGSetRow *)row;
@end

/* Base view controller for every Telegram-iOS 13.5 Settings v2 screen.
   Guarantees:
   - Floating MGLiquidGlassView capsule nav bar (44pt height, r=22) above _tableView
   - Cards scroll cleanly beneath the floating glass pills
   - Inset rounded r=26 card sections with 30x30 r=8 gradient icon badges
   - Zero overlap on 320pt..440pt widths */
@interface MGSetBaseViewController : UIViewController <UITableViewDataSource, UITableViewDelegate> {
@protected
    MGLiquidGlassView *_leftPill;
    MGLiquidGlassView *_titlePill;
    MGLiquidGlassView *_rightPill;
    UIButton *_backButton;
    UILabel *_navTitleLabel;
    UIButton *_rightButton;
    UITableView *_tableView;
    NSMutableArray *_sections;
    BOOL _showBackButton;
    BOOL _firstLayoutDone;
}

@property (nonatomic, copy) NSString *navTitle;
@property (nonatomic, assign) BOOL showBackButton;

- (void)setLeftButtonIcon:(MGIconKind)icon target:(id)target action:(SEL)action;
- (void)clearLeftButton;
- (void)setRightButtonTitle:(NSString *)title target:(id)target action:(SEL)action;
- (void)setRightButtonIcon:(MGIconKind)icon target:(id)target action:(SEL)action;
- (void)clearRightButton;
- (void)rebuildSections;          /* Override in subclasses */
- (void)reloadList;
- (void)applyTheme;               /* Override and call super */
- (void)onLanguageChanged;        /* Override and call super */
- (void)onBackTap;
- (CGFloat)tableBottomInset;      /* Override e.g. for tab bar on root Settings */
- (UIView *)buildTableHeaderViewForWidth:(CGFloat)w; /* Optional header */
- (void)showOptionSheetTitle:(NSString *)title
                     options:(NSArray *)options
                   selected:(NSInteger)selected
                   onSelect:(void (^)(NSInteger index))onSelect;
- (void)showConfirmTitle:(NSString *)title
                 message:(NSString *)message
             cancelTitle:(NSString *)cancelTitle
             actionTitle:(NSString *)actionTitle
             destructive:(BOOL)destructive
                onAction:(void (^)(void))onAction;
- (void)showError:(NSString *)error title:(NSString *)title;
- (void)showInfo:(NSString *)message title:(NSString *)title;
- (void)showToast:(NSString *)text;
@end

static inline CGFloat MGSetCardSideInset(CGFloat width) {
    return (width <= 320.0f) ? 12.0f : 16.0f;
}

static inline BOOL MGSetIsRu(void) {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSString *code = nil;
    if ([ud stringForKey:@"mg.language_code"].length > 0) {
        code = [MGPlatform preferredLanguageCode];
    } else {
        code = [ud stringForKey:@"mg.language"];
        if (!code.length) code = [ud stringForKey:@"mg.lang.code"];
        if (!code.length) code = [MGPlatform preferredLanguageCode];
    }
    return [code hasPrefix:@"ru"];
}

static inline NSString *MGSetLoc(NSString *en, NSString *ru) {
    return MGSetIsRu() ? ru : en;
}

static inline UIColor *MGSetRGB(NSUInteger rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0f
                           green:((rgb >> 8) & 0xFF) / 255.0f
                            blue:(rgb & 0xFF) / 255.0f
                           alpha:1.0f];
}
