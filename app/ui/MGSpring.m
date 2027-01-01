#import "MGSpring.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <objc/message.h>

BOOL MGIsReduceMotionEnabled(void) {
    static BOOL sChecked = NO;
    static BOOL (*sFn)(void) = NULL;
    if (!sChecked) {
        sChecked = YES;
        /* UIAccessibilityIsReduceMotionEnabled arrived in iOS 8 */
        if (&UIAccessibilityIsReduceMotionEnabled != NULL) {
            sFn = UIAccessibilityIsReduceMotionEnabled;
        }
    }
    return sFn ? sFn() : NO;
}

void MGSpringAdvance(MGSpringSpec spec, CGFloat value, CGFloat velocity,
                     CGFloat target, CGFloat dt,
                     CGFloat *outValue, CGFloat *outVelocity) {
    if (dt <= 0.0f) {
        if (outValue) *outValue = value;
        if (outVelocity) *outVelocity = velocity;
        return;
    }
    CGFloat response = (spec.response > 0.001f) ? spec.response : 0.30f;
    CGFloat omega = (CGFloat)(2.0 * M_PI) / response;
    CGFloat x0 = value - target;
    if (spec.dampingRatio < 1.0f) {
        CGFloat zeta = MAX(0.05f, spec.dampingRatio);
        CGFloat omegaD = omega * sqrtf((float)(1.0f - zeta * zeta));
        CGFloat decay = expf((float)(-zeta * omega * dt));
        CGFloat a = x0;
        CGFloat b = (velocity + zeta * omega * x0) / omegaD;
        CGFloat c = cosf((float)(omegaD * dt));
        CGFloat s = sinf((float)(omegaD * dt));
        CGFloat x = decay * (a * c + b * s);
        CGFloat v = decay * ((b * omegaD - zeta * omega * a) * c - (a * omegaD + zeta * omega * b) * s);
        if (outValue) *outValue = target + x;
        if (outVelocity) *outVelocity = v;
    } else {
        CGFloat decay = expf((float)(-omega * dt));
        CGFloat a = x0;
        CGFloat b = velocity + omega * x0;
        if (outValue) *outValue = target + (a + b * dt) * decay;
        if (outVelocity) *outVelocity = (b - omega * (a + b * dt)) * decay;
    }
}

@interface MGSpringDriver () {
    CGFloat _value;
    CGFloat _velocity;
    CGFloat _target;
    MGSpringSpec _spec;
    CADisplayLink *_link;
    CFTimeInterval _lastTime;
    void (^_update)(CGFloat value);
    void (^_completion)(void);
}
@end

@implementation MGSpringDriver

@synthesize value = _value;
@synthesize velocity = _velocity;
@synthesize target = _target;

- (id)initWithValue:(CGFloat)initialValue update:(void (^)(CGFloat value))update {
    self = [super init];
    if (self) {
        _value = initialValue;
        _target = initialValue;
        _velocity = 0.0f;
        _spec = MGSpringNoninteractive();
        _update = [update copy];
    }
    return self;
}

- (void)dealloc {
    [self stop];
    [_update release];
    [_completion release];
    [super dealloc];
}

- (void)stop {
    if (_link) {
        [_link invalidate];
        [_link release];
        _link = nil;
    }
    _lastTime = 0.0;
}

- (void)snapTo:(CGFloat)value {
    [self stop];
    _value = value;
    _target = value;
    _velocity = 0.0f;
    if (_update) _update(value);
    void (^done)(void) = [[_completion copy] autorelease];
    [_completion release];
    _completion = nil;
    if (done) done();
}

- (void)animateTo:(CGFloat)target
             spec:(MGSpringSpec)spec
         velocity:(CGFloat)velocity
      setVelocity:(BOOL)setVelocity
       completion:(void (^)(void))completion {
    [_completion release];
    _completion = [completion copy];
    _target = target;
    _spec = spec;
    if (setVelocity) _velocity = velocity;

    if (MGIsReduceMotionEnabled()) {
        [self snapTo:target];
        return;
    }

    if (!_link) {
        _lastTime = 0.0;
        _link = [[CADisplayLink displayLinkWithTarget:self selector:@selector(onTick:)] retain];
        [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
}

- (void)onTick:(CADisplayLink *)sender {
    CFTimeInterval now = sender.timestamp;
    if (_lastTime <= 0.0) {
        _lastTime = now;
        if (_update) _update(_value);
        return;
    }
    CGFloat dt = (CGFloat)(now - _lastTime);
    _lastTime = now;
    if (dt > 0.05f) dt = 0.05f;

    CGFloat nv = 0.0f, nvel = 0.0f;
    MGSpringAdvance(_spec, _value, _velocity, _target, dt, &nv, &nvel);
    _value = nv;
    _velocity = nvel;

    if (fabsf((float)(_value - _target)) < 0.001f && fabsf((float)_velocity) < 0.01f) {
        [self snapTo:_target];
        return;
    }
    if (_update) _update(_value);
}

@end
