#import <UIKit/UIKit.h>

/* Exact ObjC MRC port of Telegram-iOS-master v13.5 NavigationTransitionSpring.swift
   with Reduced Motion support (per 21ar/open-ui AI.md). */

typedef struct MGSpringSpec {
    CGFloat dampingRatio;
    CGFloat response;
} MGSpringSpec;

static inline MGSpringSpec MGSpringNoninteractive(void) {
    MGSpringSpec s = { 1.0f, 0.30f };
    return s;
}

static inline MGSpringSpec MGSpringInteractive(void) {
    MGSpringSpec s = { 0.85f, 0.30f };
    return s;
}

static inline MGSpringSpec MGSpringTracking(void) {
    MGSpringSpec s = { 0.85f, 0.08f };
    return s;
}

static inline MGSpringSpec MGSpringBounce(void) {
    MGSpringSpec s = { 0.72f, 0.36f };
    return s;
}

BOOL MGIsReduceMotionEnabled(void);

/* Exact damped-oscillator step independent of frame rate. */
void MGSpringAdvance(MGSpringSpec spec, CGFloat value, CGFloat velocity,
                     CGFloat target, CGFloat dt,
                     CGFloat *outValue, CGFloat *outVelocity);

/* Interruptible CADisplayLink driver that preserves velocity when re-aimed. */
@interface MGSpringDriver : NSObject

@property (nonatomic, assign, readonly) CGFloat value;
@property (nonatomic, assign, readonly) CGFloat velocity;
@property (nonatomic, assign, readonly) CGFloat target;

- (id)initWithValue:(CGFloat)initialValue update:(void (^)(CGFloat value))update;
- (void)animateTo:(CGFloat)target
             spec:(MGSpringSpec)spec
         velocity:(CGFloat)velocity
      setVelocity:(BOOL)setVelocity
       completion:(void (^)(void))completion;
- (void)snapTo:(CGFloat)value;
- (void)stop;

@end
