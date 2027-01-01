#import <UIKit/UIKit.h>

@interface MGLiquidGlassView : UIView

@property (nonatomic, assign) CGFloat cornerRadius;
@property (nonatomic, assign) BOOL pillShape;
@property (nonatomic, assign) BOOL showsShadow;
@property (nonatomic, assign) BOOL highContrastTint;
@property (nonatomic, assign) BOOL darkMediaStyle;
@property (nonatomic, assign) BOOL frostedBackdrop;
@property (nonatomic, retain, readonly) UIView *contentView;

- (id)initWithFrame:(CGRect)frame;
- (void)applyTheme;

/* Static frosted backdrop for modal dialogs: capture the view behind the dialog
   before presenting it, then apply the snapshot so the glass card shows a
   heavily blurred, non-transparent background instead of live content bleeding through. */
+ (UIImage *)captureFrostedBackdropFromView:(UIView *)view;
- (void)applyFrostedBackdropSnapshot:(UIImage *)snapshot fromView:(UIView *)hostView;

@end
