#import <UIKit/UIKit.h>

@interface MGAnimation : NSObject

+ (void)springDuration:(NSTimeInterval)duration
               damping:(CGFloat)damping
              velocity:(CGFloat)velocity
            animations:(void (^)(void))animations
            completion:(void (^)(BOOL finished))completion;

+ (void)springUnclampedDuration:(NSTimeInterval)duration
                          delay:(NSTimeInterval)delay
                        damping:(CGFloat)damping
                       velocity:(CGFloat)velocity
                     animations:(void (^)(void))animations
                     completion:(void (^)(BOOL finished))completion;

+ (void)easeOutDuration:(NSTimeInterval)duration
             animations:(void (^)(void))animations
             completion:(void (^)(BOOL finished))completion;

+ (void)easeOutDuration:(NSTimeInterval)duration
                  delay:(NSTimeInterval)delay
             animations:(void (^)(void))animations
             completion:(void (^)(BOOL finished))completion;

+ (void)bounceView:(UIView *)view scale:(CGFloat)peakScale duration:(NSTimeInterval)duration;
+ (void)popInView:(UIView *)view delay:(NSTimeInterval)delay;
+ (void)attachPressBounceToButton:(UIButton *)button targetView:(UIView *)target;
+ (void)attachHighlightAlphaToButton:(UIButton *)button;

@end
