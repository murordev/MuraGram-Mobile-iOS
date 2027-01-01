#import "MGAnimation.h"
#import "MGLiquidGlassView.h"
#import "MGPlatform.h"
#import "MGSpring.h"
#import <QuartzCore/QuartzCore.h>
#include <objc/message.h>
#include <objc/runtime.h>

static const char kMGPressTargetKey = 0;
static const char kMGGlowViewKey = 0;

@interface MGPressHelper : NSObject
+ (void)attachToButton:(UIButton *)btn targetView:(UIView *)target;
@end

@implementation MGPressHelper

+ (UIView *)glowViewForGlass:(MGLiquidGlassView *)glass createIfNeeded:(BOOL)create {
    if (!glass) return nil;
    UIView *glow = objc_getAssociatedObject(glass, &kMGGlowViewKey);
    if (!glow && create) {
        glow = [[UIView alloc] initWithFrame:glass.contentView.bounds];
        glow.userInteractionEnabled = NO;
        glow.backgroundColor = [UIColor whiteColor];
        glow.alpha = 0.0f;
        glow.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glow.layer.masksToBounds = YES;
        [glass.contentView insertSubview:glow atIndex:0];
        objc_setAssociatedObject(glass, &kMGGlowViewKey, glow, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [glow release];
    }
    if (glow) {
        CGRect b = glass.contentView.bounds;
        glow.frame = b;
        CGFloat r = glass.pillShape ? (MIN(b.size.width, b.size.height) * 0.5f) : glass.cornerRadius;
        glow.layer.cornerRadius = r;
    }
    return glow;
}

+ (void)onDown:(UIButton *)sender {
    UIView *v = objc_getAssociatedObject(sender, &kMGPressTargetKey);
    if (!v) v = sender;
    BOOL isGlass = [v isKindOfClass:[MGLiquidGlassView class]];
    if (MGIsReduceMotionEnabled()) {
        if (isGlass) {
            UIView *glow = [self glowViewForGlass:(MGLiquidGlassView *)v createIfNeeded:YES];
            glow.alpha = 0.12f;
        } else {
            v.alpha = 0.72f;
        }
        return;
    }
    if (isGlass) {
        UIView *glow = [self glowViewForGlass:(MGLiquidGlassView *)v createIfNeeded:YES];
        [MGAnimation easeOutDuration:0.10 animations:^{
            v.transform = CGAffineTransformMakeScale(1.04f, 1.04f);
            glow.alpha = 0.12f;
        } completion:nil];
    } else {
        [MGAnimation easeOutDuration:0.10 animations:^{
            v.transform = CGAffineTransformMakeScale(0.96f, 0.96f);
            v.alpha = 0.88f;
        } completion:nil];
    }
}

+ (void)onUp:(UIButton *)sender {
    UIView *v = objc_getAssociatedObject(sender, &kMGPressTargetKey);
    if (!v) v = sender;
    BOOL isGlass = [v isKindOfClass:[MGLiquidGlassView class]];
    if (MGIsReduceMotionEnabled()) {
        v.transform = CGAffineTransformIdentity;
        if (isGlass) {
            UIView *glow = [self glowViewForGlass:(MGLiquidGlassView *)v createIfNeeded:NO];
            glow.alpha = 0.0f;
        } else {
            v.alpha = 1.0f;
        }
        return;
    }
    if (isGlass) {
        UIView *glow = [self glowViewForGlass:(MGLiquidGlassView *)v createIfNeeded:NO];
        [MGAnimation springDuration:0.36 damping:0.52f velocity:0.25f animations:^{
            v.transform = CGAffineTransformIdentity;
        } completion:nil];
        if (glow) {
            [MGAnimation easeOutDuration:0.22 animations:^{
                glow.alpha = 0.0f;
            } completion:nil];
        }
    } else {
        [MGAnimation springDuration:0.36 damping:0.52f velocity:0.25f animations:^{
            v.transform = CGAffineTransformIdentity;
            v.alpha = 1.0f;
        } completion:nil];
    }
}

+ (void)attachToButton:(UIButton *)btn targetView:(UIView *)target {
    if (!btn) return;
    if (target) objc_setAssociatedObject(btn, &kMGPressTargetKey, target, OBJC_ASSOCIATION_ASSIGN);
    [btn removeTarget:self action:@selector(onDown:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [btn removeTarget:self action:@selector(onUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [btn addTarget:self action:@selector(onDown:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [btn addTarget:self action:@selector(onUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
}

@end

@interface MGHighlightHelper : NSObject
+ (void)attachToButton:(UIButton *)btn;
@end

@implementation MGHighlightHelper

+ (void)onDown:(UIButton *)sender {
    if (!sender) return;
    sender.alpha = 0.40f;
}

+ (void)onUp:(UIButton *)sender {
    if (!sender) return;
    if (MGIsReduceMotionEnabled()) {
        sender.alpha = 1.0f;
        return;
    }
    [MGAnimation easeOutDuration:0.20 animations:^{
        sender.alpha = 1.0f;
    } completion:nil];
}

+ (void)attachToButton:(UIButton *)btn {
    if (!btn) return;
    [btn removeTarget:self action:@selector(onDown:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [btn removeTarget:self action:@selector(onUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [btn addTarget:self action:@selector(onDown:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [btn addTarget:self action:@selector(onUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
}

@end

@implementation MGAnimation

+ (void)springDuration:(NSTimeInterval)duration
               damping:(CGFloat)damping
              velocity:(CGFloat)velocity
            animations:(void (^)(void))animations
            completion:(void (^)(BOOL finished))completion {
    if (!animations) return;
    if (MGIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.14
                              delay:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:animations
                         completion:completion];
        return;
    }
    if ([UIView respondsToSelector:@selector(animateWithDuration:delay:usingSpringWithDamping:initialSpringVelocity:options:animations:completion:)]) {
        [UIView animateWithDuration:duration
                              delay:0.0
             usingSpringWithDamping:damping
              initialSpringVelocity:velocity
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:animations
                         completion:completion];
        return;
    }
    [UIView animateWithDuration:duration * 0.8
                          delay:0.0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:animations
                     completion:completion];
}

+ (void)springUnclampedDuration:(NSTimeInterval)duration
                          delay:(NSTimeInterval)delay
                        damping:(CGFloat)damping
                       velocity:(CGFloat)velocity
                     animations:(void (^)(void))animations
                     completion:(void (^)(BOOL finished))completion {
    if (!animations) return;
    if ([UIView respondsToSelector:@selector(animateWithDuration:delay:usingSpringWithDamping:initialSpringVelocity:options:animations:completion:)]) {
        [UIView animateWithDuration:duration
                              delay:delay
             usingSpringWithDamping:damping
              initialSpringVelocity:velocity
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:animations
                         completion:completion];
        return;
    }
    [UIView animateWithDuration:duration * 0.8
                          delay:delay
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:animations
                     completion:completion];
}

+ (void)easeOutDuration:(NSTimeInterval)duration
             animations:(void (^)(void))animations
             completion:(void (^)(BOOL finished))completion {
    [self easeOutDuration:duration delay:0.0 animations:animations completion:completion];
}

+ (void)easeOutDuration:(NSTimeInterval)duration
                  delay:(NSTimeInterval)delay
             animations:(void (^)(void))animations
             completion:(void (^)(BOOL finished))completion {
    if (!animations) return;
    [UIView animateWithDuration:duration
                          delay:delay
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:animations
                     completion:completion];
}

+ (void)bounceView:(UIView *)view scale:(CGFloat)peakScale duration:(NSTimeInterval)duration {
    if (!view) return;
    CAKeyframeAnimation *anim = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    anim.values = [NSArray arrayWithObjects:
        [NSNumber numberWithDouble:0.86],
        [NSNumber numberWithDouble:(double)peakScale],
        [NSNumber numberWithDouble:0.97],
        [NSNumber numberWithDouble:1.0],
        nil];
    anim.keyTimes = [NSArray arrayWithObjects:
        [NSNumber numberWithDouble:0.0],
        [NSNumber numberWithDouble:0.42],
        [NSNumber numberWithDouble:0.75],
        [NSNumber numberWithDouble:1.0],
        nil];
    anim.duration = duration;
    anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [view.layer addAnimation:anim forKey:@"mg.bounce"];
}

+ (void)popInView:(UIView *)view delay:(NSTimeInterval)delay {
    if (!view) return;
    /* Use layer animation instead of mutating view.transform so viewDidLayoutSubviews frame math never breaks */
    CAKeyframeAnimation *scale = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    scale.values = [NSArray arrayWithObjects:
        [NSNumber numberWithDouble:0.86],
        [NSNumber numberWithDouble:1.03],
        [NSNumber numberWithDouble:1.0],
        nil];
    scale.keyTimes = [NSArray arrayWithObjects:
        [NSNumber numberWithDouble:0.0],
        [NSNumber numberWithDouble:0.65],
        [NSNumber numberWithDouble:1.0],
        nil];
    scale.duration = 0.28;
    scale.beginTime = CACurrentMediaTime() + delay;
    scale.fillMode = kCAFillModeBackwards;
    scale.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [view.layer addAnimation:scale forKey:@"mg.popIn"];
}

+ (void)attachPressBounceToButton:(UIButton *)button targetView:(UIView *)target {
    [MGPressHelper attachToButton:button targetView:target];
}

+ (void)attachHighlightAlphaToButton:(UIButton *)button {
    [MGHighlightHelper attachToButton:button];
}

@end
