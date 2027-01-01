#import "MGTelegramPlayerUI.h"
#import "MGIconCatalog.h"
#import "MGLottieView.h"
#import "MGPlatform.h"
#import "MGAnimation.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>

static UIFont *MGMonospacedDigitsFont(CGFloat size, BOOL semibold) {
    if ([UIFont respondsToSelector:@selector(monospacedDigitSystemFontOfSize:weight:)]) {
        return [UIFont monospacedDigitSystemFontOfSize:size weight:(semibold ? 0.23 : 0.0)];
    }
    return [MGPlatform systemFontOfSize:size semibold:semibold];
}

static UIView *MGMakeDarkBlurBackdrop(CGRect bounds) {
    if ([MGPlatform deviceTier] == MG_TIER_LOW) return nil;
    Class blurCls = NSClassFromString(@"UIVisualEffectView");
    Class effCls = NSClassFromString(@"UIBlurEffect");
    if (blurCls && effCls) {
        id blur = [effCls performSelector:@selector(effectWithStyle:) withObject:(id)(NSInteger)2]; /* UIBlurEffectStyleDark */
        if (blur) {
            UIView *bv = [(UIView *)[blurCls alloc] performSelector:@selector(initWithEffect:) withObject:blur];
            bv.frame = bounds;
            bv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            bv.userInteractionEnabled = NO;
            return [bv autorelease];
        }
    }
    return nil;
}

static UIView *MGMakeDarkGlassCard(CGRect frame, CGFloat radius) {
    UIView *card = [[UIView alloc] initWithFrame:frame];
    card.layer.cornerRadius = radius;
    card.layer.masksToBounds = YES;
    [MGPlatform setAllowsGroupOpacity:NO onLayer:card.layer];
    UIView *blur = MGMakeDarkBlurBackdrop(card.bounds);
    if (blur) {
        [card addSubview:blur];
        card.backgroundColor = [UIColor colorWithRed:0.11f green:0.11f blue:0.12f alpha:0.64f];
    } else {
        card.backgroundColor = [UIColor colorWithRed:0.12f green:0.12f blue:0.13f alpha:0.88f];
    }
    card.layer.borderWidth = 0.5f;
    card.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.16f].CGColor;
    return card;
}

UIImage *MGTelegramRateIconImage(NSString *rateText, BOOL large, UIColor *color) {
    CGSize sz = large ? CGSizeMake(30.0f, 30.0f) : CGSizeMake(24.0f, 24.0f);
    CGFloat scale = [UIScreen mainScreen].scale;
    UIGraphicsBeginImageContextWithOptions(sz, NO, scale);
    UIColor *c = color ? color : [UIColor whiteColor];
    UIImage *bg = [MGIconCatalog coloredIcon:(large ? MGIconPlayspeed30 : MGIconPlayspeed24) size:sz.width color:c];
    if (bg) [bg drawInRect:CGRectMake(0.0f, 0.0f, sz.width, sz.height)];

    NSString *txt = rateText.length ? rateText : @"1x";
    UIFont *f = [MGPlatform roundedFontOfSize:(large ? 10.5f : 9.0f) bold:YES];
    CGSize tsz = [txt sizeWithFont:f];
    [c setFill];
    CGFloat ox = (txt.length >= 3) ? -0.3f : 0.0f;
    [txt drawAtPoint:CGPointMake(floorf((sz.width - tsz.width) * 0.5f) + ox,
                                 floorf((sz.height - tsz.height) * 0.5f))
            withFont:f];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

UIImage *MGTelegramMoreCircleImage(void) {
    CGSize sz = CGSizeMake(44.0f, 44.0f);
    UIGraphicsBeginImageContextWithOptions(sz, NO, [UIScreen mainScreen].scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGFloat spacing = 3.66f;
    CGFloat w = 4.33f;
    CGFloat startX = floorf((sz.width - w * 3.0f - spacing * 2.0f) * 0.5f);
    CGFloat y = floorf((sz.height - w) * 0.5f);
    for (int i = 0; i < 3; ++i) {
        CGContextFillEllipseInRect(ctx, CGRectMake(startX + (CGFloat)i * (w + spacing), y, w, w));
    }
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

UIImage *MGTelegramCloseCrossImage(CGFloat size, UIColor *color) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, [UIScreen mainScreen].scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetStrokeColorWithColor(ctx, (color ? color : [UIColor whiteColor]).CGColor);
    CGContextSetLineWidth(ctx, MAX(1.8f, size * 0.11f));
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGFloat pad = size * 0.24f;
    CGContextMoveToPoint(ctx, pad, pad);
    CGContextAddLineToPoint(ctx, size - pad, size - pad);
    CGContextMoveToPoint(ctx, size - pad, pad);
    CGContextAddLineToPoint(ctx, pad, size - pad);
    CGContextStrokePath(ctx);
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

UIImage *MGTelegramSheetGrabberImage(UIColor *color) {
    CGSize sz = CGSizeMake(36.0f, 5.0f);
    UIGraphicsBeginImageContextWithOptions(sz, NO, [UIScreen mainScreen].scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(ctx, (color ? color : [UIColor colorWithWhite:1.0f alpha:0.35f]).CGColor);
    UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.0f, 0.0f, sz.width, sz.height) cornerRadius:2.5f];
    CGContextAddPath(ctx, p.CGPath);
    CGContextFillPath(ctx);
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

NSString *MGTelegramFormatDuration(NSTimeInterval sec, BOOL remaining, NSTimeInterval total) {
    if (isnan(sec) || isinf(sec) || sec < 0.0) sec = 0.0;
    if (remaining) {
        if (isnan(total) || isinf(total) || total <= 0.0) return @"-:--";
        NSTimeInterval rem = MAX(0.0, total - sec);
        NSInteger tot = (NSInteger)floor(rem + 0.2);
        NSInteger h = tot / 3600;
        NSInteger m = (tot % 3600) / 60;
        NSInteger s = tot % 60;
        if (h > 0) return [NSString stringWithFormat:@"-%ld:%02ld:%02ld", (long)h, (long)m, (long)s];
        return [NSString stringWithFormat:@"-%ld:%02ld", (long)m, (long)s];
    }
    NSInteger tot = (NSInteger)floor(sec + 0.2);
    NSInteger h = tot / 3600;
    NSInteger m = (tot % 3600) / 60;
    NSInteger s = tot % 60;
    if (h > 0) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)h, (long)m, (long)s];
    return [NSString stringWithFormat:@"%ld:%02ld", (long)m, (long)s];
}

NSString *MGTelegramFormatRateBadge(double rate) {
    if (fabs(rate - 1.0) <= 0.05) return nil;
    NSString *s = [NSString stringWithFormat:@"%.1fx", rate];
    if ([s hasSuffix:@".0x"]) {
        s = [s stringByReplacingOccurrencesOfString:@".0x" withString:@"x"];
    }
    return s;
}

#pragma mark - MGTelegramPlayPauseView (anim_playpause.tgs)

@interface MGTelegramPlayPauseView () {
    MGLottieView *_lottie;
    UIImageView *_fallbackView;
    BOOL _hasLottie;
    BOOL _isShowingPause;
}
@end

@implementation MGTelegramPlayPauseView
@synthesize tintColorOverride = _tintColorOverride, isShowingPause = _isShowingPause;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];

        _lottie = [[MGLottieView alloc] initWithFrame:self.bounds];
        _lottie.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _hasLottie = [_lottie loadBundledTGSNamed:@"anim_playpause"];
        if (_hasLottie) {
            [self addSubview:_lottie];
            [_lottie renderFrameAtIndex:0];
        } else {
            _fallbackView = [[UIImageView alloc] initWithFrame:self.bounds];
            _fallbackView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            _fallbackView.contentMode = UIViewContentModeCenter;
            [self addSubview:_fallbackView];
        }
    }
    return self;
}

- (void)dealloc {
    [_lottie release];
    [_fallbackView release];
    [_tintColorOverride release];
    [super dealloc];
}

- (void)setTintColorOverride:(UIColor *)tintColorOverride {
    if (_tintColorOverride == tintColorOverride) return;
    [_tintColorOverride release];
    _tintColorOverride = [tintColorOverride retain];
    _lottie.tintColorOverride = tintColorOverride;
    if (_fallbackView) {
        CGFloat iconSz = MAX(18.0f, MIN(self.bounds.size.width, self.bounds.size.height) * 0.55f);
        _fallbackView.image = [MGIconCatalog coloredIcon:(_isShowingPause ? MGIconMusicPause : MGIconMusicPlay)
                                                    size:iconSz
                                                   color:(tintColorOverride ? tintColorOverride : [UIColor whiteColor])];
    }
}

- (void)setShowingPause:(BOOL)pause animated:(BOOL)animated {
    if (_isShowingPause == pause && _hasLottie) return;
    _isShowingPause = pause;
    if (_hasLottie) {
        if (pause) {
            if (animated) {
                [_lottie playFromFrame:0 toFrame:41 duration:0.35];
            } else {
                [_lottie stop];
                [_lottie renderFrameAtIndex:41];
            }
        } else {
            if (animated) {
                [_lottie playFromFrame:41 toFrame:83 duration:0.35];
            } else {
                [_lottie stop];
                [_lottie renderFrameAtIndex:0];
            }
        }
    } else if (_fallbackView) {
        CGFloat iconSz = MAX(18.0f, MIN(self.bounds.size.width, self.bounds.size.height) * 0.55f);
        _fallbackView.image = [MGIconCatalog coloredIcon:(pause ? MGIconMusicPause : MGIconMusicPlay)
                                                    size:iconSz
                                                   color:(_tintColorOverride ? _tintColorOverride : [UIColor whiteColor])];
    }
}

@end

#pragma mark - MGTelegramScrubberView (MediaPlayerScrubbingNode)

@interface MGTelegramScrubberView () {
    UIView *_trackBgView;
    UIView *_bufferView;
    UIView *_trackFgView;
    UIView *_knobView;
    BOOL _showsKnob;
    BOOL _isScrubbing;
    CGPoint _scrubStartLoc;
    double _scrubStartTimestamp;
    double _scrubMultiplier;
    double _scrubLastTimestamp;
}
@end

@implementation MGTelegramScrubberView
@synthesize lineHeight = _lineHeight, roundCaps = _roundCaps, verticalPanEnabled = _verticalPanEnabled, showsKnob = _showsKnob;
@synthesize trackBackgroundColor = _trackBackgroundColor, trackForegroundColor = _trackForegroundColor, trackBufferingColor = _trackBufferingColor;
@synthesize duration = _duration, timestamp = _timestamp, bufferingProgress = _bufferingProgress, isScrubbing = _isScrubbing;
@synthesize onScrubStart = _onScrubStart, onScrubChanged = _onScrubChanged, onScrubEnd = _onScrubEnd;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _lineHeight = 8.0f;
        _roundCaps = YES;
        _verticalPanEnabled = YES;
        _showsKnob = NO;
        _scrubMultiplier = 1.0;

        _trackBgView = [[UIView alloc] initWithFrame:CGRectZero];
        _trackBgView.clipsToBounds = YES;
        _trackBgView.userInteractionEnabled = NO;
        [self addSubview:_trackBgView];

        _bufferView = [[UIView alloc] initWithFrame:CGRectZero];
        _bufferView.userInteractionEnabled = NO;
        [_trackBgView addSubview:_bufferView];

        _trackFgView = [[UIView alloc] initWithFrame:CGRectZero];
        _trackFgView.userInteractionEnabled = NO;
        [_trackBgView addSubview:_trackFgView];

        _knobView = [[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 8.0f, 8.0f)];
        _knobView.userInteractionEnabled = NO;
        _knobView.hidden = YES;
        _knobView.layer.cornerRadius = 4.0f;
        [self addSubview:_knobView];

        self.trackBackgroundColor = [UIColor colorWithWhite:1.0f alpha:0.28f];
        self.trackForegroundColor = [UIColor whiteColor];
        self.trackBufferingColor = [UIColor colorWithWhite:1.0f alpha:0.42f];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)];
        pan.delegate = self;
        [self addGestureRecognizer:pan];
        [pan release];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onTap:)];
        tap.delegate = self;
        [self addGestureRecognizer:tap];
        [tap release];
    }
    return self;
}

- (void)dealloc {
    [_trackBgView release];
    [_bufferView release];
    [_trackFgView release];
    [_knobView release];
    [_trackBackgroundColor release];
    [_trackForegroundColor release];
    [_trackBufferingColor release];
    [_onScrubStart release];
    [_onScrubChanged release];
    [_onScrubEnd release];
    [super dealloc];
}

- (void)setTrackBackgroundColor:(UIColor *)trackBackgroundColor {
    if (_trackBackgroundColor == trackBackgroundColor) return;
    [_trackBackgroundColor release];
    _trackBackgroundColor = [trackBackgroundColor retain];
    _trackBgView.backgroundColor = trackBackgroundColor;
}

- (void)setTrackForegroundColor:(UIColor *)trackForegroundColor {
    if (_trackForegroundColor == trackForegroundColor) return;
    [_trackForegroundColor release];
    _trackForegroundColor = [trackForegroundColor retain];
    _trackFgView.backgroundColor = trackForegroundColor;
    _knobView.backgroundColor = trackForegroundColor;
}

- (void)setTrackBufferingColor:(UIColor *)trackBufferingColor {
    if (_trackBufferingColor == trackBufferingColor) return;
    [_trackBufferingColor release];
    _trackBufferingColor = [trackBufferingColor retain];
    _bufferView.backgroundColor = trackBufferingColor;
}

- (void)setLineHeight:(CGFloat)lineHeight {
    _lineHeight = lineHeight;
    [self setNeedsLayout];
}

- (void)setRoundCaps:(BOOL)roundCaps {
    _roundCaps = roundCaps;
    [self setNeedsLayout];
}

- (void)setShowsKnob:(BOOL)showsKnob {
    if (_showsKnob == showsKnob) return;
    _showsKnob = showsKnob;
    _knobView.hidden = !showsKnob;
    [self updateTrackFrames];
}

- (void)setDuration:(double)duration {
    if (isnan(duration) || isinf(duration) || duration < 0.0) duration = 0.0;
    _duration = duration;
    [self updateTrackFrames];
}

- (void)setTimestamp:(double)timestamp {
    if (isnan(timestamp) || isinf(timestamp) || timestamp < 0.0) timestamp = 0.0;
    if (_isScrubbing) return;
    _timestamp = timestamp;
    [self updateTrackFrames];
}

- (void)setBufferingProgress:(float)bufferingProgress {
    if (bufferingProgress < 0.0f) bufferingProgress = 0.0f;
    if (bufferingProgress > 1.0f) bufferingProgress = 1.0f;
    _bufferingProgress = bufferingProgress;
    [self updateTrackFrames];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat lh = MAX(1.0f, _lineHeight);
    _trackBgView.frame = CGRectMake(0.0f, floorf((h - lh) * 0.5f), w, lh);
    CGFloat r = _roundCaps ? (lh * 0.5f) : 0.0f;
    _trackBgView.layer.cornerRadius = r;
    _bufferView.layer.cornerRadius = r;
    _trackFgView.layer.cornerRadius = r;
    [self updateTrackFrames];
}

- (void)updateTrackFrames {
    CGFloat w = _trackBgView.bounds.size.width;
    CGFloat lh = _trackBgView.bounds.size.height;
    if (w <= 0.0f || lh <= 0.0f) return;

    double shownTime = _isScrubbing ? _scrubLastTimestamp : _timestamp;
    CGFloat frac = (_duration > 0.05) ? (CGFloat)MIN(1.0, MAX(0.0, shownTime / _duration)) : 0.0f;
    CGFloat fgW = floorf(w * frac);
    if (_roundCaps && frac > 0.0f && fgW < lh) fgW = MIN(w, lh);

    if (_showsKnob) {
        CGFloat knobSz = _isScrubbing ? 11.0f : 8.0f;
        CGFloat knobR = knobSz * 0.5f;
        CGFloat knobCX = MAX(knobR, MIN(w - knobR, w * frac));
        CGFloat knobCY = _trackBgView.center.y;
        _knobView.bounds = CGRectMake(0.0f, 0.0f, knobSz, knobSz);
        _knobView.center = CGPointMake(knobCX, knobCY);
        _knobView.layer.cornerRadius = knobR;
        _knobView.hidden = NO;
        if (frac > 0.0f && fgW < knobCX) {
            fgW = MIN(w, knobCX);
        }
    } else {
        _knobView.hidden = YES;
    }

    _trackFgView.frame = CGRectMake(0.0f, 0.0f, fgW, lh);

    CGFloat bufW = (_bufferingProgress > 0.0f && _bufferingProgress < 0.999f) ? floorf(w * _bufferingProgress) : 0.0f;
    _bufferView.frame = CGRectMake(0.0f, 0.0f, bufW, lh);
    _bufferView.hidden = (bufW <= 0.5f);
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    return (_duration > 0.05);
}

- (void)onTap:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateEnded || _duration <= 0.05 || self.bounds.size.width <= 1.0f) return;
    CGPoint loc = [tap locationInView:self];
    CGFloat frac = MIN(1.0f, MAX(0.0f, loc.x / self.bounds.size.width));
    double target = (double)frac * _duration;
    _timestamp = target;
    [self updateTrackFrames];
    if (_onScrubEnd) _onScrubEnd(target, YES);
}

- (void)onPan:(UIPanGestureRecognizer *)pan {
    if (_duration <= 0.05 || self.bounds.size.width <= 1.0f) return;
    CGPoint loc = [pan locationInView:self];
    if (pan.state == UIGestureRecognizerStateBegan) {
        _isScrubbing = YES;
        _scrubMultiplier = 1.0;
        _scrubStartLoc = loc;
        CGFloat initialFrac = MIN(1.0f, MAX(0.0f, loc.x / self.bounds.size.width));
        _scrubStartTimestamp = (double)initialFrac * _duration;
        _scrubLastTimestamp = _scrubStartTimestamp;
        [self updateTrackFrames];
        if (_onScrubStart) _onScrubStart();
        if (_onScrubChanged) _onScrubChanged(_scrubLastTimestamp, 1.0);
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat delta = loc.x - _scrubStartLoc.x;
        double mult = 1.0;
        BOOL skipUpdate = NO;
        if (_verticalPanEnabled && loc.y < _scrubStartLoc.y) {
            CGFloat vDelta = fabsf((float)(_scrubStartLoc.y - loc.y));
            if (vDelta > 150.0f) mult = 0.01;
            else if (vDelta > 100.0f) mult = 0.25;
            else if (vDelta > 50.0f) mult = 0.5;
            if (fabs(mult - _scrubMultiplier) > 0.001) {
                skipUpdate = YES;
                _scrubMultiplier = mult;
                _scrubStartLoc = CGPointMake(loc.x, _scrubStartLoc.y);
                _scrubStartTimestamp = _scrubLastTimestamp;
                [MGPlatform triggerSelectionHaptic];
            }
        } else if (_verticalPanEnabled && loc.y > _scrubStartLoc.y) {
            CGFloat vDelta = fabsf((float)(loc.y - _scrubStartLoc.y));
            if (vDelta > 150.0f) mult = 0.01;
            else if (vDelta > 100.0f) mult = 0.25;
            else if (vDelta > 50.0f) mult = 0.5;
            if (fabs(mult - _scrubMultiplier) > 0.001) {
                skipUpdate = YES;
                _scrubMultiplier = mult;
                _scrubStartLoc = CGPointMake(loc.x, _scrubStartLoc.y);
                _scrubStartTimestamp = _scrubLastTimestamp;
                [MGPlatform triggerSelectionHaptic];
            }
        }
        if (!skipUpdate) {
            double deltaTime = ((double)delta / (double)self.bounds.size.width) * _duration * _scrubMultiplier;
            double nextTs = MAX(0.0, MIN(_duration, _scrubStartTimestamp + deltaTime));
            _scrubLastTimestamp = nextTs;
            [self updateTrackFrames];
            if (_onScrubChanged) _onScrubChanged(nextTs, _scrubMultiplier);
        }
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        BOOL committed = (pan.state == UIGestureRecognizerStateEnded);
        double finalTs = _scrubLastTimestamp;
        _isScrubbing = NO;
        _scrubMultiplier = 1.0;
        if (committed) _timestamp = finalTs;
        [self updateTrackFrames];
        if (_onScrubEnd) _onScrubEnd(finalTs, committed);
    }
}

@end

#pragma mark - MGTelegramSeekButton (PlaybackIconView ±15s)

@interface MGTelegramSeekButton () {
    UIImageView *_iconView;
    UILabel *_numLabel;
    BOOL _isForward;
}
@end

@implementation MGTelegramSeekButton

- (id)initWithForward:(BOOL)isForward {
    self = [super initWithFrame:CGRectMake(0.0f, 0.0f, 64.0f, 64.0f)];
    if (self) {
        _isForward = isForward;
        self.backgroundColor = [UIColor clearColor];

        _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.image = [MGIconCatalog coloredIcon:(isForward ? MGIconGalleryForward : MGIconGalleryBackward)
                                                size:32.0f
                                               color:[UIColor whiteColor]];
        _iconView.userInteractionEnabled = NO;
        [self addSubview:_iconView];

        _numLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _numLabel.text = @"15";
        _numLabel.font = [MGPlatform roundedFontOfSize:11.0f bold:YES];
        _numLabel.textColor = [UIColor whiteColor];
        _numLabel.textAlignment = NSTextAlignmentCenter;
        _numLabel.backgroundColor = [UIColor clearColor];
        _numLabel.userInteractionEnabled = NO;
        [self addSubview:_numLabel];
    }
    return self;
}

- (void)dealloc {
    [_iconView release];
    [_numLabel release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize sz = self.bounds.size;
    CGFloat iconSz = MAX(28.0f, floorf(sz.height * 0.50f));
    _iconView.frame = CGRectMake(floorf((sz.width - iconSz) * 0.5f),
                                 floorf((sz.height - iconSz) * 0.5f) - 1.0f,
                                 iconSz,
                                 iconSz);
    _numLabel.frame = CGRectMake(floorf((sz.width - 24.0f) * 0.5f),
                                 floorf((sz.height - 14.0f) * 0.5f) + 2.5f,
                                 24.0f,
                                 14.0f);
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.12 animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.88f, 0.88f) : CGAffineTransformIdentity;
        self.alpha = highlighted ? 0.65f : 1.0f;
    }];
}

@end

#pragma mark - MGTelegramVideoControlsView (VideoPlaybackControlsComponent)

@interface MGTelegramVideoControlsView () {
    UIView *_backGlass;
    MGTelegramSeekButton *_backwardButton;
    UIView *_centerGlass;
    UIControl *_playPauseButton;
    MGTelegramPlayPauseView *_playPauseIcon;
    UIView *_fwdGlass;
    MGTelegramSeekButton *_forwardButton;
    BOOL _displaySeekControls;
    BOOL _controlsVisible;
    BOOL _isPlaying;
}
@end

@implementation MGTelegramVideoControlsView
@synthesize backwardButton = _backwardButton, playPauseButton = _playPauseButton, playPauseIcon = _playPauseIcon, forwardButton = _forwardButton;
@synthesize displaySeekControls = _displaySeekControls, controlsVisible = _controlsVisible;

static UIView *MGMakeDarkGlassCircle(CGFloat diameter) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, diameter, diameter)];
    v.layer.cornerRadius = diameter * 0.5f;
    v.layer.masksToBounds = YES;
    [MGPlatform setAllowsGroupOpacity:NO onLayer:v.layer];
    UIView *bv = MGMakeDarkBlurBackdrop(v.bounds);
    if (bv) [v addSubview:bv];
    v.backgroundColor = [UIColor colorWithWhite:0.06f alpha:(bv ? 0.28f : 0.62f)];
    v.layer.borderWidth = 0.6f;
    v.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.16f].CGColor;
    return v;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _displaySeekControls = YES;
        _controlsVisible = YES;
        self.backgroundColor = [UIColor clearColor];
        [MGPlatform setAllowsGroupOpacity:NO onLayer:self.layer];

        _backGlass = MGMakeDarkGlassCircle(64.0f);
        [self addSubview:_backGlass];
        _backwardButton = [[MGTelegramSeekButton alloc] initWithForward:NO];
        _backwardButton.frame = _backGlass.bounds;
        [_backGlass addSubview:_backwardButton];

        _centerGlass = MGMakeDarkGlassCircle(92.0f);
        [self addSubview:_centerGlass];
        _playPauseButton = [[UIControl alloc] initWithFrame:_centerGlass.bounds];
        [MGAnimation attachPressBounceToButton:(UIButton *)_playPauseButton targetView:_centerGlass];
        [_centerGlass addSubview:_playPauseButton];
        _playPauseIcon = [[MGTelegramPlayPauseView alloc] initWithFrame:CGRectMake(5.0f, 5.0f, 82.0f, 82.0f)];
        _playPauseIcon.tintColorOverride = [UIColor whiteColor];
        [_playPauseIcon setShowingPause:NO animated:NO];
        [_playPauseButton addSubview:_playPauseIcon];

        _fwdGlass = MGMakeDarkGlassCircle(64.0f);
        [self addSubview:_fwdGlass];
        _forwardButton = [[MGTelegramSeekButton alloc] initWithForward:YES];
        _forwardButton.frame = _fwdGlass.bounds;
        [_fwdGlass addSubview:_forwardButton];
    }
    return self;
}

- (void)dealloc {
    [_backGlass release];
    [_backwardButton release];
    [_centerGlass release];
    [_playPauseButton release];
    [_playPauseIcon release];
    [_fwdGlass release];
    [_forwardButton release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize sz = self.bounds.size;
    BOOL compact = (sz.width <= 300.0f);
    CGFloat centerSz = compact ? 76.0f : 92.0f;
    CGFloat sideSz = compact ? 54.0f : 64.0f;
    CGFloat spacing = compact ? 18.0f : 30.0f;

    CGFloat totalW = _displaySeekControls ? (sideSz * 2.0f + centerSz + spacing * 2.0f) : centerSz;
    CGFloat startX = floorf((sz.width - totalW) * 0.5f);

    if (_displaySeekControls) {
        _backGlass.hidden = !_controlsVisible;
        _fwdGlass.hidden = !_controlsVisible;
        _backGlass.frame = CGRectMake(startX, floorf((sz.height - sideSz) * 0.5f), sideSz, sideSz);
        _backGlass.layer.cornerRadius = sideSz * 0.5f;
        _backwardButton.frame = _backGlass.bounds;

        _centerGlass.frame = CGRectMake(startX + sideSz + spacing, floorf((sz.height - centerSz) * 0.5f), centerSz, centerSz);
        _centerGlass.layer.cornerRadius = centerSz * 0.5f;
        _playPauseButton.frame = _centerGlass.bounds;

        _fwdGlass.frame = CGRectMake(startX + sideSz + spacing + centerSz + spacing, floorf((sz.height - sideSz) * 0.5f), sideSz, sideSz);
        _fwdGlass.layer.cornerRadius = sideSz * 0.5f;
        _forwardButton.frame = _fwdGlass.bounds;
    } else {
        _backGlass.hidden = YES;
        _fwdGlass.hidden = YES;
        _centerGlass.frame = CGRectMake(startX, floorf((sz.height - centerSz) * 0.5f), centerSz, centerSz);
        _centerGlass.layer.cornerRadius = centerSz * 0.5f;
        _playPauseButton.frame = _centerGlass.bounds;
    }

    CGFloat iconSide = floorf(centerSz * 0.88f);
    CGFloat playOffsetX = _isPlaying ? 0.0f : 3.5f;
    _playPauseIcon.frame = CGRectMake(floorf((centerSz - iconSide) * 0.5f) + playOffsetX,
                                      floorf((centerSz - iconSide) * 0.5f),
                                      iconSide,
                                      iconSide);
}

- (void)setDisplaySeekControls:(BOOL)displaySeekControls {
    if (_displaySeekControls == displaySeekControls) return;
    _displaySeekControls = displaySeekControls;
    [self setNeedsLayout];
}

- (void)setPlaying:(BOOL)playing animated:(BOOL)animated {
    _isPlaying = playing;
    [_playPauseIcon setShowingPause:playing animated:animated];
    [self setNeedsLayout];
}

- (void)setControlsVisible:(BOOL)visible animated:(BOOL)animated {
    _controlsVisible = visible;
    self.userInteractionEnabled = visible;
    if (visible) {
        self.hidden = NO;
        _centerGlass.hidden = NO;
        _backGlass.hidden = !_displaySeekControls;
        _fwdGlass.hidden = !_displaySeekControls;
    }
    void (^apply)(void) = ^{
        self.alpha = visible ? 1.0f : 0.0f;
        CGAffineTransform tf = visible ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.86f, 0.86f);
        _centerGlass.transform = tf;
        _backGlass.transform = tf;
        _fwdGlass.transform = tf;
    };
    if (animated) {
        [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:apply completion:^(BOOL fin) {
            (void)fin;
            if (!_controlsVisible) self.hidden = YES;
        }];
    } else {
        apply();
        if (!visible) self.hidden = YES;
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!_controlsVisible || self.alpha < 0.05f) return nil;
    UIView *r = [super hitTest:point withEvent:event];
    if (r == self) return nil;
    return r;
}

@end

#pragma mark - MGTelegramGalleryScrubberBar (ChatVideoGalleryItemScrubberView)

@interface MGTelegramGalleryScrubberBar () {
    UIView *_pillView;
    MGTelegramScrubberView *_scrubber;
    UILabel *_leftTimeLabel;
    UILabel *_rightTimeLabel;
    UILabel *_precisionPill;
}
@end

@implementation MGTelegramGalleryScrubberBar
@synthesize scrubber = _scrubber, leftTimeLabel = _leftTimeLabel, rightTimeLabel = _rightTimeLabel;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = NO;

        _pillView = [[UIView alloc] initWithFrame:CGRectZero];
        _pillView.layer.cornerRadius = 22.0f;
        _pillView.layer.masksToBounds = YES;
        [MGPlatform setAllowsGroupOpacity:NO onLayer:_pillView.layer];
        UIView *bv = MGMakeDarkBlurBackdrop(_pillView.bounds);
        if (bv) [_pillView addSubview:bv];
        _pillView.backgroundColor = [UIColor colorWithWhite:0.06f alpha:(bv ? 0.30f : 0.64f)];
        _pillView.layer.borderWidth = 0.6f;
        _pillView.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.16f].CGColor;
        [self addSubview:_pillView];

        _leftTimeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _leftTimeLabel.font = MGMonospacedDigitsFont(13.0f, YES);
        _leftTimeLabel.textColor = [UIColor whiteColor];
        _leftTimeLabel.backgroundColor = [UIColor clearColor];
        _leftTimeLabel.text = @"0:00";
        [_pillView addSubview:_leftTimeLabel];

        _rightTimeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _rightTimeLabel.font = MGMonospacedDigitsFont(13.0f, YES);
        _rightTimeLabel.textColor = [UIColor whiteColor];
        _rightTimeLabel.textAlignment = NSTextAlignmentRight;
        _rightTimeLabel.backgroundColor = [UIColor clearColor];
        _rightTimeLabel.text = @"-:--";
        [_pillView addSubview:_rightTimeLabel];

        _scrubber = [[MGTelegramScrubberView alloc] initWithFrame:CGRectZero];
        _scrubber.lineHeight = 8.0f;
        _scrubber.roundCaps = YES;
        _scrubber.verticalPanEnabled = YES;
        _scrubber.trackBackgroundColor = [UIColor colorWithWhite:1.0f alpha:0.42f];
        _scrubber.trackForegroundColor = [UIColor whiteColor];
        _scrubber.trackBufferingColor = [UIColor colorWithWhite:1.0f alpha:0.55f];
        [_pillView addSubview:_scrubber];

        _precisionPill = [[UILabel alloc] initWithFrame:CGRectZero];
        _precisionPill.font = MGMonospacedDigitsFont(12.0f, YES);
        _precisionPill.textColor = [UIColor whiteColor];
        _precisionPill.textAlignment = NSTextAlignmentCenter;
        _precisionPill.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.65f];
        _precisionPill.layer.cornerRadius = 11.0f;
        _precisionPill.layer.masksToBounds = YES;
        _precisionPill.alpha = 0.0f;
        _precisionPill.userInteractionEnabled = NO;
        [self addSubview:_precisionPill];
    }
    return self;
}

- (void)dealloc {
    [_pillView release];
    [_scrubber release];
    [_leftTimeLabel release];
    [_rightTimeLabel release];
    [_precisionPill release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _pillView.frame = b;
    _pillView.layer.cornerRadius = MIN(22.0f, b.size.height * 0.5f);

    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    CGFloat lw = [_leftTimeLabel.text sizeWithFont:_leftTimeLabel.font].width;
    CGFloat rw = [_rightTimeLabel.text sizeWithFont:_rightTimeLabel.font].width;
    CGFloat leftW = MAX(38.0f, ceilf(lw) + 2.0f);
    CGFloat rightW = MAX(42.0f, ceilf(rw) + 2.0f);
    _leftTimeLabel.frame = CGRectMake(16.0f, floorf((h - 18.0f) * 0.5f), leftW, 18.0f);
    _rightTimeLabel.frame = CGRectMake(w - 16.0f - rightW, floorf((h - 18.0f) * 0.5f), rightW, 18.0f);

    CGFloat scX = 16.0f + leftW + 8.0f;
    CGFloat scW = MAX(40.0f, w - scX - rightW - 24.0f);
    _scrubber.frame = CGRectMake(scX, 0.0f, scW, h);
}

- (void)updateWithTimestamp:(double)timestamp duration:(double)duration bufferingProgress:(float)buffering {
    NSUInteger prevL = _leftTimeLabel.text.length;
    NSUInteger prevR = _rightTimeLabel.text.length;
    _scrubber.duration = duration;
    if (!_scrubber.isScrubbing) {
        _scrubber.timestamp = timestamp;
        _leftTimeLabel.text = MGTelegramFormatDuration(timestamp, NO, duration);
        _rightTimeLabel.text = MGTelegramFormatDuration(timestamp, YES, duration);
    }
    _scrubber.bufferingProgress = buffering;
    if (_leftTimeLabel.text.length != prevL || _rightTimeLabel.text.length != prevR) {
        [self setNeedsLayout];
    }
}

- (void)setScrubPrecisionText:(NSString *)text visible:(BOOL)visible {
    if (visible && text.length) {
        if (![_precisionPill.text isEqualToString:text]) {
            _precisionPill.text = text;
            CGSize sz = [text sizeWithFont:_precisionPill.font];
            CGFloat pw = sz.width + 18.0f;
            _precisionPill.frame = CGRectMake(floorf((self.bounds.size.width - pw) * 0.5f), -30.0f, pw, 22.0f);
        }
        if (_precisionPill.alpha < 0.5f) {
            [UIView animateWithDuration:0.15 animations:^{ _precisionPill.alpha = 1.0f; }];
        }
    } else if (_precisionPill.alpha > 0.01f) {
        [UIView animateWithDuration:0.15 animations:^{ _precisionPill.alpha = 0.0f; }];
    }
}

@end

#pragma mark - MGTelegramRateToastView (GalleryRateToastComponent)

@interface MGTelegramRateToastView () {
    UILabel *_rateLabel;
    MGLottieView *_lottieArrows;
    UIImageView *_arrow1;
    UIImageView *_arrow2;
    BOOL _hasLottie;
}
@end

@implementation MGTelegramRateToastView

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:CGRectMake(0.0f, 0.0f, 84.0f, 32.0f)];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.55f];
        self.layer.cornerRadius = 16.0f;
        self.layer.masksToBounds = YES;
        self.userInteractionEnabled = NO;
        self.alpha = 0.0f;

        _rateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _rateLabel.font = [MGPlatform roundedFontOfSize:16.5f bold:YES];
        _rateLabel.textColor = [UIColor whiteColor];
        _rateLabel.backgroundColor = [UIColor clearColor];
        _rateLabel.text = @"2x";
        [self addSubview:_rateLabel];

        _lottieArrows = [[MGLottieView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 24.0f, 16.0f)];
        _hasLottie = [_lottieArrows loadBundledTGSNamed:@"video_toast_speedup"];
        if (_hasLottie) {
            _lottieArrows.tintColorOverride = [UIColor whiteColor];
            _lottieArrows.loopCount = 0;
            [self addSubview:_lottieArrows];
        } else {
            [_lottieArrows release];
            _lottieArrows = nil;
            UIImage *arrowImg = [MGIconCatalog coloredIcon:MGIconGalleryRateToast size:11.0f color:[UIColor whiteColor]];
            _arrow1 = [[UIImageView alloc] initWithImage:arrowImg];
            _arrow1.contentMode = UIViewContentModeCenter;
            [self addSubview:_arrow1];

            _arrow2 = [[UIImageView alloc] initWithImage:arrowImg];
            _arrow2.contentMode = UIViewContentModeCenter;
            [self addSubview:_arrow2];
        }
    }
    return self;
}

- (void)dealloc {
    [_rateLabel release];
    [_lottieArrows release];
    [_arrow1 release];
    [_arrow2 release];
    [super dealloc];
}

- (void)setRate:(double)rate {
    NSString *s = (fabs(rate - round(rate)) < 0.05)
        ? [NSString stringWithFormat:@"%ldx", (long)llround(rate)]
        : [NSString stringWithFormat:@"%.1fx", rate];
    _rateLabel.text = s;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize tsz = [_rateLabel.text sizeWithFont:_rateLabel.font];
    CGFloat arrowBlockW = _hasLottie ? 24.0f : 21.0f;
    CGFloat totalW = 12.0f + tsz.width + 5.0f + arrowBlockW + 12.0f;
    CGRect f = self.frame;
    if (fabsf((float)(f.size.width - totalW)) > 1.0f) {
        CGFloat cx = CGRectGetMidX(f);
        f.size.width = totalW;
        f.origin.x = floorf(cx - totalW * 0.5f);
        self.frame = f;
    }
    _rateLabel.frame = CGRectMake(12.0f, floorf((self.bounds.size.height - tsz.height) * 0.5f), tsz.width, tsz.height);
    CGFloat ax = 12.0f + tsz.width + 5.0f;
    if (_hasLottie && _lottieArrows) {
        _lottieArrows.frame = CGRectMake(ax, floorf((self.bounds.size.height - 16.0f) * 0.5f), 24.0f, 16.0f);
    } else {
        CGFloat ay = floorf((self.bounds.size.height - 12.0f) * 0.5f);
        _arrow1.frame = CGRectMake(ax, ay, 10.0f, 12.0f);
        _arrow2.frame = CGRectMake(ax + 9.0f, ay, 10.0f, 12.0f);
    }
}

- (void)showInView:(UIView *)host topY:(CGFloat)topY {
    if (!host) return;
    if (self.superview != host) {
        [host addSubview:self];
    }
    [self layoutSubviews];
    CGFloat w = self.bounds.size.width > 0 ? self.bounds.size.width : 84.0f;
    self.frame = CGRectMake(floorf((host.bounds.size.width - w) * 0.5f), topY, w, 32.0f);
    self.transform = CGAffineTransformMakeScale(0.85f, 0.85f);
    [UIView animateWithDuration:0.18 animations:^{
        self.alpha = 1.0f;
        self.transform = CGAffineTransformIdentity;
    }];

    if (_hasLottie && _lottieArrows) {
        [_lottieArrows play];
    } else {
        [_arrow1.layer removeAllAnimations];
        [_arrow2.layer removeAllAnimations];
        CABasicAnimation *p1 = [CABasicAnimation animationWithKeyPath:@"opacity"];
        p1.fromValue = [NSNumber numberWithFloat:0.4f];
        p1.toValue = [NSNumber numberWithFloat:1.0f];
        p1.duration = 0.45;
        p1.autoreverses = YES;
        p1.repeatCount = HUGE_VALF;
        [_arrow1.layer addAnimation:p1 forKey:@"pulse"];

        CABasicAnimation *p2 = [CABasicAnimation animationWithKeyPath:@"opacity"];
        p2.fromValue = [NSNumber numberWithFloat:0.4f];
        p2.toValue = [NSNumber numberWithFloat:1.0f];
        p2.duration = 0.45;
        p2.beginTime = CACurrentMediaTime() + 0.15;
        p2.autoreverses = YES;
        p2.repeatCount = HUGE_VALF;
        [_arrow2.layer addAnimation:p2 forKey:@"pulse"];
    }
}

- (void)hideAnimated {
    if (_hasLottie && _lottieArrows) {
        [_lottieArrows stop];
    } else {
        [_arrow1.layer removeAllAnimations];
        [_arrow2.layer removeAllAnimations];
    }
    [UIView animateWithDuration:0.18 animations:^{
        self.alpha = 0.0f;
        self.transform = CGAffineTransformMakeScale(0.85f, 0.85f);
    } completion:^(BOOL fin) {
        (void)fin;
        if (self.alpha < 0.05f) {
            [self removeFromSuperview];
        }
    }];
}

@end

#pragma mark - MGTelegramSettingsButton (SettingsNavigationIconComponent)

@interface MGTelegramSettingsButton () {
    UIImageView *_gearsView;
    UIView *_dotView;
    UILabel *_speedBadge;
    NSString *_speedText;
    BOOL _menuOpen;
}
@end

@implementation MGTelegramSettingsButton

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];

        _gearsView = [[UIImageView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 24.0f, 24.0f)];
        _gearsView.contentMode = UIViewContentModeScaleAspectFit;
        _gearsView.userInteractionEnabled = NO;
        _gearsView.image = [MGIconCatalog coloredIcon:MGIconGallerySettingsNoDot size:22.0f color:[UIColor whiteColor]];
        [self addSubview:_gearsView];

        _dotView = [[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 4.0f, 4.0f)];
        _dotView.backgroundColor = [UIColor whiteColor];
        _dotView.layer.cornerRadius = 2.0f;
        _dotView.userInteractionEnabled = NO;
        [self addSubview:_dotView];

        _speedBadge = [[UILabel alloc] initWithFrame:CGRectZero];
        _speedBadge.font = [MGPlatform roundedFontOfSize:8.5f bold:YES];
        _speedBadge.textColor = [UIColor blackColor];
        _speedBadge.backgroundColor = [UIColor whiteColor];
        _speedBadge.textAlignment = NSTextAlignmentCenter;
        _speedBadge.layer.cornerRadius = 3.5f;
        _speedBadge.layer.masksToBounds = YES;
        _speedBadge.userInteractionEnabled = NO;
        _speedBadge.alpha = 0.0f;
        [self addSubview:_speedBadge];
    }
    return self;
}

- (void)dealloc {
    [_gearsView release];
    [_dotView release];
    [_speedBadge release];
    [_speedText release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize sz = self.bounds.size;
    _gearsView.center = CGPointMake(floorf(sz.width * 0.5f), floorf(sz.height * 0.5f));
    _dotView.center = _gearsView.center;
    if (_speedText.length) {
        CGSize bsz = [_speedText sizeWithFont:_speedBadge.font];
        CGFloat bw = MAX(16.0f, ceilf(bsz.width) + 5.0f);
        CGFloat bh = ceilf(bsz.height) + 2.0f;
        _speedBadge.bounds = CGRectMake(0.0f, 0.0f, bw, bh);
        _speedBadge.center = CGPointMake(MAX(bw * 0.5f + 2.0f, _gearsView.center.x - 9.0f),
                                         MAX(bh * 0.5f + 3.0f, _gearsView.center.y - 8.0f));
    }
}

- (void)setSpeedText:(NSString *)speedText animated:(BOOL)animated {
    if ((_speedText == nil && speedText == nil) || [_speedText isEqualToString:speedText]) return;
    [_speedText release];
    _speedText = [speedText copy];
    if (_speedText.length) {
        _speedBadge.text = _speedText;
        [self setNeedsLayout];
        [self layoutIfNeeded];
        if (animated && _speedBadge.alpha < 0.1f) {
            _speedBadge.transform = CGAffineTransformMakeScale(0.1f, 0.1f);
            [MGAnimation springDuration:0.32 damping:0.75f velocity:0.5f animations:^{
                _speedBadge.alpha = 1.0f;
                _speedBadge.transform = CGAffineTransformIdentity;
            } completion:nil];
        } else {
            _speedBadge.alpha = 1.0f;
            _speedBadge.transform = CGAffineTransformIdentity;
        }
    } else {
        if (animated) {
            [UIView animateWithDuration:0.18 animations:^{
                _speedBadge.alpha = 0.0f;
                _speedBadge.transform = CGAffineTransformMakeScale(0.1f, 0.1f);
            }];
        } else {
            _speedBadge.alpha = 0.0f;
        }
    }
}

- (void)setMenuOpen:(BOOL)open animated:(BOOL)animated {
    if (_menuOpen == open) return;
    _menuOpen = open;
    CGAffineTransform rot = open ? CGAffineTransformMakeRotation((CGFloat)(M_PI / 3.0)) : CGAffineTransformIdentity;
    if (animated) {
        [MGAnimation springDuration:0.35 damping:0.75f velocity:0.5f animations:^{
            _gearsView.transform = rot;
        } completion:nil];
    } else {
        _gearsView.transform = rot;
    }
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.12 animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.86f, 0.86f) : CGAffineTransformIdentity;
        self.alpha = highlighted ? 0.65f : 1.0f;
    }];
}

@end

#pragma mark - MGTelegramSpeedSliderView (SliderContextItem)

@interface MGTelegramSpeedSliderView () {
    UILabel *_bgTitle;
    UILabel *_bgVal;
    UIView *_fgClip;
    UILabel *_fgTitle;
    UILabel *_fgVal;
    double _value;
    NSString *_titleText;
    CGPoint _panPrevLoc;
}
@end

@implementation MGTelegramSpeedSliderView
@synthesize value = _value, titleText = _titleText, onValueChanged = _onValueChanged;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _value = 1.0;
        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = YES;

        UIFont *font = MGMonospacedDigitsFont(17.0f, NO);
        UIColor *bgCol = [UIColor colorWithWhite:1.0f alpha:0.74f];

        _bgTitle = [[UILabel alloc] initWithFrame:CGRectZero];
        _bgTitle.font = font;
        _bgTitle.textColor = bgCol;
        _bgTitle.backgroundColor = [UIColor clearColor];
        [self addSubview:_bgTitle];

        _bgVal = [[UILabel alloc] initWithFrame:CGRectZero];
        _bgVal.font = font;
        _bgVal.textColor = bgCol;
        _bgVal.textAlignment = NSTextAlignmentRight;
        _bgVal.backgroundColor = [UIColor clearColor];
        [self addSubview:_bgVal];

        _fgClip = [[UIView alloc] initWithFrame:CGRectZero];
        _fgClip.backgroundColor = [UIColor whiteColor];
        _fgClip.clipsToBounds = YES;
        _fgClip.userInteractionEnabled = NO;
        [self addSubview:_fgClip];

        _fgTitle = [[UILabel alloc] initWithFrame:CGRectZero];
        _fgTitle.font = font;
        _fgTitle.textColor = [UIColor blackColor];
        _fgTitle.backgroundColor = [UIColor clearColor];
        [_fgClip addSubview:_fgTitle];

        _fgVal = [[UILabel alloc] initWithFrame:CGRectZero];
        _fgVal.font = font;
        _fgVal.textColor = [UIColor blackColor];
        _fgVal.textAlignment = NSTextAlignmentRight;
        _fgVal.backgroundColor = [UIColor clearColor];
        [_fgClip addSubview:_fgVal];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)];
        pan.delegate = self;
        [self addGestureRecognizer:pan];
        [pan release];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onTap:)];
        [self addGestureRecognizer:tap];
        [tap release];
    }
    return self;
}

- (void)dealloc {
    [_bgTitle release];
    [_bgVal release];
    [_fgClip release];
    [_fgTitle release];
    [_fgVal release];
    [_titleText release];
    [_onValueChanged release];
    [super dealloc];
}

- (void)setTitleText:(NSString *)titleText {
    [_titleText release];
    _titleText = [titleText copy];
    _bgTitle.text = titleText ? titleText : @"";
    _fgTitle.text = _bgTitle.text;
    [self setNeedsLayout];
}

- (void)setValue:(double)value {
    if (value < 0.2) value = 0.2;
    if (value > 2.5) value = 2.5;
    _value = value;
    NSString *s = [NSString stringWithFormat:@"%.1fx", value];
    _bgVal.text = s;
    _fgVal.text = s;
    [self updateFillAnimated:NO];
}

- (void)updateFillAnimated:(BOOL)animated {
    CGRect b = self.bounds;
    if (b.size.width < 20.0f) return;
    CGFloat sideInset = 6.0f;
    CGFloat usableW = b.size.width - sideInset * 2.0f;
    double frac = (_value - 0.2) / (2.5 - 0.2);
    if (frac < 0.0) frac = 0.0;
    if (frac > 1.0) frac = 1.0;

    CGFloat fillW = (CGFloat)(frac * usableW);
    CGRect fillFrame = CGRectMake(sideInset, 4.0f, MAX(22.0f, fillW), b.size.height - 8.0f);
    if (fillW < 22.0f) {
        CGFloat shrink = (22.0f - fillW) * 0.25f;
        fillFrame = CGRectInset(fillFrame, 0.0f, MIN(6.0f, shrink));
    }
    CGFloat cr = MIN(18.0f, MIN(fillFrame.size.width, fillFrame.size.height) * 0.5f);

    void (^apply)(void) = ^{
        _fgClip.frame = fillFrame;
        _fgClip.layer.cornerRadius = cr;
        _fgTitle.frame = CGRectOffset(_bgTitle.frame, -fillFrame.origin.x, -fillFrame.origin.y);
        _fgVal.frame = CGRectOffset(_bgVal.frame, -fillFrame.origin.x, -fillFrame.origin.y);
    };
    if (animated) {
        [MGAnimation springDuration:0.22 damping:0.82f velocity:0.5f animations:apply completion:nil];
    } else {
        apply();
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _bgTitle.frame = CGRectMake(16.0f, 0.0f, b.size.width - 90.0f, b.size.height);
    _bgVal.frame = CGRectMake(b.size.width - 78.0f, 0.0f, 62.0f, b.size.height);
    [self updateFillAnimated:NO];
}

- (double)snapAndNotifyFromPrev:(double)prev next:(double)raw ended:(BOOL)ended {
    double clamped = MAX(0.2, MIN(2.5, raw));
    double prevRounded = round(prev * 10.0) / 10.0;
    double rounded = round(clamped * 10.0) / 10.0;
    if ((fabs(rounded - 0.5) < 0.01 && fabs(prevRounded - 0.5) > 0.01) ||
        (fabs(rounded - 1.0) < 0.01 && fabs(prevRounded - 1.0) > 0.01) ||
        (fabs(rounded - 1.5) < 0.01 && fabs(prevRounded - 1.5) > 0.01) ||
        (fabs(rounded - 2.0) < 0.01 && fabs(prevRounded - 2.0) > 0.01) ||
        (fabs(rounded - 2.5) < 0.01 && fabs(prevRounded - 2.5) > 0.01)) {
        [MGPlatform triggerSelectionHaptic];
    }
    _value = ended ? rounded : clamped;
    BOOL labelChanged = (fabs(rounded - prevRounded) >= 0.05);
    if (labelChanged || ended) {
        NSString *s = [NSString stringWithFormat:@"%.1fx", rounded];
        _bgVal.text = s;
        _fgVal.text = s;
    }
    [self updateFillAnimated:ended];
    if ((labelChanged || ended) && _onValueChanged) {
        _onValueChanged(rounded, ended);
    }
    return _value;
}

- (void)onPan:(UIPanGestureRecognizer *)pan {
    CGFloat w = MAX(40.0f, self.bounds.size.width - 12.0f);
    if (pan.state == UIGestureRecognizerStateBegan) {
        _panPrevLoc = [pan locationInView:self];
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint loc = [pan locationInView:self];
        double delta = ((double)(loc.x - _panPrevLoc.x) / (double)w) * (2.5 - 0.2);
        _panPrevLoc = loc;
        [self snapAndNotifyFromPrev:_value next:(_value + delta) ended:NO];
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        [self snapAndNotifyFromPrev:_value next:_value ended:YES];
    }
}

- (void)onTap:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateEnded) return;
    CGFloat w = MAX(40.0f, self.bounds.size.width - 12.0f);
    CGPoint loc = [tap locationInView:self];
    double frac = MAX(0.0, MIN(1.0, (double)(loc.x - 6.0f) / (double)w));
    double target = 0.2 + frac * (2.5 - 0.2);
    [self snapAndNotifyFromPrev:_value next:target ended:YES];
}

@end

#pragma mark - MGTelegramContextMenuAction & MGTelegramVideoContextMenu

@implementation MGTelegramContextMenuAction
@synthesize actionId = _actionId, title = _title, iconKind = _iconKind;
@synthesize checked = _checked, destructive = _destructive, startsNewSection = _startsNewSection;
@synthesize presetRate = _presetRate, handler = _handler;

+ (id)actionWithId:(NSString *)aid
             title:(NSString *)title
          iconKind:(NSInteger)iconKind
           checked:(BOOL)checked
       destructive:(BOOL)destructive
  startsNewSection:(BOOL)newSection
           handler:(void (^)(void))handler {
    MGTelegramContextMenuAction *a = [[[MGTelegramContextMenuAction alloc] init] autorelease];
    a.actionId = aid;
    a.title = title;
    a.iconKind = iconKind;
    a.checked = checked;
    a.destructive = destructive;
    a.startsNewSection = newSection;
    a.handler = handler;
    return a;
}

- (void)dealloc {
    [_actionId release];
    [_title release];
    [_handler release];
    [super dealloc];
}

@end

@interface MGTelegramContextMenuRowButton : UIButton {
    UIView *_highlightBg;
    UIImageView *_iconView;
    MGTelegramContextMenuAction *_action;
}
@property (nonatomic, retain) MGTelegramContextMenuAction *action;
@property (nonatomic, retain, readonly) UIImageView *iconView;
@end

@implementation MGTelegramContextMenuRowButton
@synthesize action = _action, iconView = _iconView;

- (id)initWithFrame:(CGRect)frame action:(MGTelegramContextMenuAction *)act {
    self = [super initWithFrame:frame];
    if (self) {
        _action = [act retain];
        self.backgroundColor = [UIColor clearColor];

        _highlightBg = [[UIView alloc] initWithFrame:self.bounds];
        _highlightBg.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _highlightBg.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.12f];
        _highlightBg.alpha = 0.0f;
        _highlightBg.userInteractionEnabled = NO;
        [self addSubview:_highlightBg];

        UIColor *col = act.destructive
            ? [UIColor colorWithRed:1.0f green:(69.0f / 255.0f) blue:(58.0f / 255.0f) alpha:1.0f]
            : [UIColor whiteColor];

        UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(16.0f, 0.0f, frame.size.width - 58.0f, frame.size.height)];
        titleLbl.text = act.title;
        titleLbl.font = [MGPlatform systemFontOfSize:16.5f bold:NO];
        titleLbl.textColor = col;
        titleLbl.backgroundColor = [UIColor clearColor];
        titleLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        titleLbl.userInteractionEnabled = NO;
        [self addSubview:titleLbl];
        [titleLbl release];

        _iconView = [[UIImageView alloc] initWithFrame:CGRectMake(frame.size.width - 38.0f, floorf((frame.size.height - 22.0f) * 0.5f), 22.0f, 22.0f)];
        _iconView.contentMode = UIViewContentModeCenter;
        _iconView.userInteractionEnabled = NO;
        if (act.iconKind >= 0) {
            _iconView.image = [MGIconCatalog coloredIcon:(MGIconKind)act.iconKind size:20.0f color:col];
        }
        [self addSubview:_iconView];
    }
    return self;
}

- (void)dealloc {
    [_highlightBg release];
    [_iconView release];
    [_action release];
    [super dealloc];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:(highlighted ? 0.10 : 0.22)
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        _highlightBg.alpha = highlighted ? 1.0f : 0.0f;
        _iconView.transform = highlighted ? CGAffineTransformMakeScale(0.84f, 0.84f) : CGAffineTransformIdentity;
    } completion:nil];
}

@end

@interface MGTelegramVideoContextMenu () {
    UIButton *_dismissBtn;
    UIView *_blurView;
    UIView *_containerView;
    UIView *_sliderCard;
    MGTelegramSpeedSliderView *_sliderView;
    UIView *_menuCard;
    NSMutableArray *_rowButtons;
    BOOL _dismissing;
    CGPoint _anchorPointNorm;
    void (^_onRateChanged)(double rate, BOOL finished);
}
@property (nonatomic, copy) void (^onRateChanged)(double rate, BOOL finished);
@end

@implementation MGTelegramVideoContextMenu
@synthesize onDismiss = _onDismiss;
@synthesize onRateChanged = _onRateChanged;

+ (MGTelegramVideoContextMenu *)presentInView:(UIView *)host
                                   anchorRect:(CGRect)anchorRectInHost
                                  anchorOnTop:(BOOL)anchorOnTop
                                  showSlider:(BOOL)showSlider
                                  sliderTitle:(NSString *)sliderTitle
                                  initialRate:(double)initialRate
                                onRateChanged:(void (^)(double rate, BOOL finished))onRateChanged
                                 sectionTitle:(NSString *)sectionTitle
                                      actions:(NSArray *)actions
                                    onDismiss:(void (^)(void))onDismiss {
    if (!host) return nil;
    MGTelegramVideoContextMenu *menu = [[MGTelegramVideoContextMenu alloc] initWithFrame:host.bounds];
    menu.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    menu.onDismiss = onDismiss;
    [menu buildWithAnchorRect:anchorRectInHost
                  anchorOnTop:anchorOnTop
                   showSlider:showSlider
                  sliderTitle:sliderTitle
                  initialRate:initialRate
                onRateChanged:onRateChanged
                 sectionTitle:sectionTitle
                      actions:actions];
    [host addSubview:menu];
    [menu animatePresent];
    [menu release];
    return menu;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _rowButtons = [[NSMutableArray alloc] init];
        self.backgroundColor = [UIColor clearColor];

        _dismissBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _dismissBtn.frame = self.bounds;
        _dismissBtn.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [MGPlatform setAllowsGroupOpacity:NO onLayer:_dismissBtn.layer];
        UIView *blur = MGMakeDarkBlurBackdrop(self.bounds);
        if (blur) {
            _blurView = [blur retain];
            [_dismissBtn addSubview:_blurView];
            _dismissBtn.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.25f];
        } else {
            _dismissBtn.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.50f];
        }
        _dismissBtn.alpha = 0.0f;
        [_dismissBtn addTarget:self action:@selector(onTapOutside) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_dismissBtn];

        _containerView = [[UIView alloc] initWithFrame:CGRectZero];
        _containerView.backgroundColor = [UIColor clearColor];
        [MGPlatform setAllowsGroupOpacity:NO onLayer:_containerView.layer];
        [self addSubview:_containerView];
    }
    return self;
}

- (void)dealloc {
    [_dismissBtn release];
    [_blurView release];
    [_containerView release];
    [_sliderCard release];
    [_sliderView release];
    [_menuCard release];
    [_rowButtons release];
    [_onRateChanged release];
    [_onDismiss release];
    [super dealloc];
}

- (void)buildWithAnchorRect:(CGRect)anchorRect
                anchorOnTop:(BOOL)anchorOnTop
                 showSlider:(BOOL)showSlider
                sliderTitle:(NSString *)sliderTitle
                initialRate:(double)initialRate
              onRateChanged:(void (^)(double, BOOL))onRateChanged
               sectionTitle:(NSString *)sectionTitle
                    actions:(NSArray *)actions {
    CGSize b = self.bounds.size;
    BOOL compact = (b.height <= 500.0f);
    CGFloat menuW = MIN(252.0f, b.width - 24.0f);
    CGFloat rowH = compact ? 40.0f : 44.0f;
    CGFloat secH = compact ? 30.0f : 34.0f;
    CGFloat sepBandH = 8.0f;
    CGFloat sliderH = showSlider ? 45.0f : 0.0f;
    CGFloat sliderGap = showSlider ? 8.0f : 0.0f;

    CGFloat listH = 0.0f;
    if (sectionTitle.length) listH += secH;
    for (NSUInteger i = 0; i < actions.count; ++i) {
        MGTelegramContextMenuAction *act = [actions objectAtIndex:i];
        if (i > 0 && act.startsNewSection) listH += sepBandH;
        listH += rowH;
    }

    CGFloat totalH = sliderH + sliderGap + listH;
    CGFloat rightEdge = MIN(b.width - 12.0f, MAX(menuW + 12.0f, CGRectGetMaxX(anchorRect) + 6.0f));
    CGFloat menuX = MAX(12.0f, rightEdge - menuW);
    CGFloat menuY = 0.0f;
    if (anchorOnTop) {
        menuY = CGRectGetMaxY(anchorRect) + 8.0f;
        if (menuY + totalH > b.height - 20.0f) menuY = MAX(20.0f, b.height - 20.0f - totalH);
        _anchorPointNorm = CGPointMake(0.90f, 0.0f);
    } else {
        menuY = CGRectGetMinY(anchorRect) - 10.0f - totalH;
        if (menuY < 24.0f) menuY = 24.0f;
        _anchorPointNorm = CGPointMake(0.86f, 1.0f);
    }

    _containerView.frame = CGRectMake(menuX, menuY, menuW, totalH);
    CGFloat cy = 0.0f;

    if (showSlider) {
        self.onRateChanged = onRateChanged;
        _sliderCard = MGMakeDarkGlassCard(CGRectMake(0.0f, 0.0f, menuW, sliderH), 14.0f);
        [_containerView addSubview:_sliderCard];

        _sliderView = [[MGTelegramSpeedSliderView alloc] initWithFrame:_sliderCard.bounds];
        _sliderView.titleText = sliderTitle;
        _sliderView.value = initialRate;
        __block MGTelegramVideoContextMenu *weakMenu = self;
        _sliderView.onValueChanged = ^(double rate, BOOL finished) {
            [weakMenu updateRateCheckmarks:rate];
            if (weakMenu.onRateChanged) weakMenu.onRateChanged(rate, finished);
        };
        [_sliderCard addSubview:_sliderView];
        cy += sliderH + sliderGap;
    }

    _menuCard = MGMakeDarkGlassCard(CGRectMake(0.0f, cy, menuW, listH), 14.0f);
    [_containerView addSubview:_menuCard];

    CGFloat y = 0.0f;
    if (sectionTitle.length) {
        UILabel *secLbl = [[UILabel alloc] initWithFrame:CGRectMake(16.0f, y, menuW - 32.0f, secH)];
        secLbl.text = [sectionTitle uppercaseString];
        secLbl.font = [MGPlatform systemFontOfSize:12.0f semibold:YES];
        secLbl.textColor = [UIColor colorWithWhite:1.0f alpha:0.50f];
        secLbl.backgroundColor = [UIColor clearColor];
        [_menuCard addSubview:secLbl];
        [secLbl release];
        y += secH;

        UIView *hl = [[UIView alloc] initWithFrame:CGRectMake(0.0f, y - 0.5f, menuW, 0.5f)];
        hl.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.10f];
        [_menuCard addSubview:hl];
        [hl release];
    }

    for (NSUInteger i = 0; i < actions.count; ++i) {
        MGTelegramContextMenuAction *act = [actions objectAtIndex:i];
        if (i > 0 && act.startsNewSection) {
            UIView *band = [[UIView alloc] initWithFrame:CGRectMake(0.0f, y, menuW, sepBandH)];
            band.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.28f];
            [_menuCard addSubview:band];
            [band release];
            y += sepBandH;
        } else if (i > 0) {
            UIView *hl = [[UIView alloc] initWithFrame:CGRectMake(0.0f, y, menuW, 0.5f)];
            hl.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.10f];
            [_menuCard addSubview:hl];
            [hl release];
        }
        MGTelegramContextMenuRowButton *row = [[MGTelegramContextMenuRowButton alloc] initWithFrame:CGRectMake(0.0f, y, menuW, rowH) action:act];
        [row addTarget:self action:@selector(onRowTap:) forControlEvents:UIControlEventTouchUpInside];
        [_menuCard addSubview:row];
        [_rowButtons addObject:row];
        [row release];
        y += rowH;
    }
}

- (void)updateRateCheckmarks:(double)rate {
    for (MGTelegramContextMenuRowButton *row in _rowButtons) {
        if (row.action.presetRate > 0.0) {
            BOOL match = (fabs(row.action.presetRate - rate) < 0.02);
            row.iconView.image = match ? [MGIconCatalog coloredIcon:MGIconMenuCheck size:20.0f color:[UIColor whiteColor]] : nil;
        }
    }
}

- (void)animatePresent {
    CGRect f = _containerView.frame;
    _containerView.layer.anchorPoint = _anchorPointNorm;
    _containerView.frame = f;
    _containerView.transform = CGAffineTransformMakeScale(0.28f, 0.28f);
    _containerView.alpha = 0.0f;
    for (UIView *row in _rowButtons) {
        row.alpha = 0.0f;
        row.transform = CGAffineTransformMakeTranslation(0.0f, 6.0f);
    }

    [MGAnimation springDuration:0.36 damping:0.80f velocity:0.5f animations:^{
        _dismissBtn.alpha = 1.0f;
        _containerView.transform = CGAffineTransformIdentity;
        _containerView.alpha = 1.0f;
    } completion:nil];
    NSUInteger rowIdx = 0;
    for (UIView *row in _rowButtons) {
        [MGAnimation easeOutDuration:0.22 delay:(0.05 + 0.025 * (NSTimeInterval)rowIdx) animations:^{
            row.alpha = 1.0f;
            row.transform = CGAffineTransformIdentity;
        } completion:nil];
        rowIdx++;
    }
}

- (void)onTapOutside {
    [self dismissAnimated:YES];
}

- (void)onRowTap:(MGTelegramContextMenuRowButton *)btn {
    [MGPlatform triggerSelectionHaptic];
    MGTelegramContextMenuAction *act = [btn.action retain];
    [self dismissAnimated:YES];
    if (act.handler) act.handler();
    [act release];
}

- (void)dismissAnimated:(BOOL)animated {
    if (_dismissing) return;
    _dismissing = YES;
    void (^cb)(void) = [_onDismiss copy];
    if (animated) {
        [UIView animateWithDuration:0.20 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
            _dismissBtn.alpha = 0.0f;
            _containerView.transform = CGAffineTransformMakeScale(0.28f, 0.28f);
            _containerView.alpha = 0.0f;
        } completion:^(BOOL fin) {
            (void)fin;
            [self removeFromSuperview];
            if (cb) cb();
            [cb release];
        }];
    } else {
        [self removeFromSuperview];
        if (cb) cb();
        [cb release];
    }
}

@end
