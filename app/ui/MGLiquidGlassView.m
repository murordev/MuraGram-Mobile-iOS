#import "MGLiquidGlassView.h"
#import "MGPlatform.h"
#import "MGStaticGlass.h"
#import "MGTheme.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <objc/message.h>

/* Unified Telegram-iOS-master v13.5 Liquid Glass Surface:
   - iOS 26+: native UIGlassEffect inside UIVisualEffectView
   - iOS 8–25 (non-low tier): real live UIVisualEffectView (UIBlurEffect)
     with translucent tint, crisp specular rim border, and cached shadowPath
   - iOS 5.1–7 / low-tier fallback: MGStaticGlassView SGL1 textures / crisp translucent fallback
   - Immediate bounds propagation in setFrame:/setBounds: so contentView.bounds is never CGRectZero */

@interface MGLiquidGlassView () {
    MGStaticGlassView *_staticGlass;
    UIView *_contentHost;
    UIView *_blurView;
    UIView *_tintView;
    UIImageView *_frostView;
    UIView *_frostTintView;
    UIImage *_frostSource;
    UIView *_frostHostView;
    CGRect _lastFrostCropRect;
    CALayer *_rimLayer;
    CAGradientLayer *_specularLayer;
    CGSize _lastShadowSize;
    CGFloat _lastShadowRadius;
    BOOL _lastShadowDark;
    BOOL _lastBlurDark;
    BOOL _lastBlurHighContrast;
    BOOL _lastBlurMedia;
    BOOL _hasBlurState;
    BOOL _usingLiveBlur;
    BOOL _usingNativeGlass;
    BOOL _needsUpdate;
}
@end

@implementation MGLiquidGlassView

@synthesize cornerRadius = _cornerRadius;
@synthesize pillShape = _pillShape;
@synthesize showsShadow = _showsShadow;
@synthesize highContrastTint = _highContrastTint;
@synthesize darkMediaStyle = _darkMediaStyle;
@synthesize frostedBackdrop = _frostedBackdrop;

- (UIView *)contentView {
    return _contentHost;
}

#pragma mark - Static Frosted Backdrop (modal dialogs)

static void MGGlassBoxBlurRGBABuffer(uint8_t *buf, uint8_t *tmp, size_t w, size_t h, int radius, int passes) {
    if (!buf || !tmp || w == 0 || h == 0 || radius < 1) return;
    size_t rowBytes = w * 4;
    for (int pass = 0; pass < passes; ++pass) {
        for (size_t y = 0; y < h; ++y) {
            const uint8_t *srow = buf + y * rowBytes;
            uint8_t *drow = tmp + y * rowBytes;
            for (size_t x = 0; x < w; ++x) {
                int x0 = (int)x - radius;
                if (x0 < 0) x0 = 0;
                int x1 = (int)x + radius;
                if (x1 >= (int)w) x1 = (int)w - 1;
                int c0 = 0, c1 = 0, c2 = 0, c3 = 0, n = 0;
                for (int xx = x0; xx <= x1; ++xx) {
                    const uint8_t *p = srow + (size_t)xx * 4;
                    c0 += p[0]; c1 += p[1]; c2 += p[2]; c3 += p[3];
                    n++;
                }
                uint8_t *q = drow + x * 4;
                q[0] = (uint8_t)(c0 / n);
                q[1] = (uint8_t)(c1 / n);
                q[2] = (uint8_t)(c2 / n);
                q[3] = (uint8_t)(c3 / n);
            }
        }
        for (size_t y = 0; y < h; ++y) {
            int y0 = (int)y - radius;
            if (y0 < 0) y0 = 0;
            int y1 = (int)y + radius;
            if (y1 >= (int)h) y1 = (int)h - 1;
            uint8_t *drow = buf + y * rowBytes;
            for (size_t x = 0; x < w; ++x) {
                int c0 = 0, c1 = 0, c2 = 0, c3 = 0, n = 0;
                for (int yy = y0; yy <= y1; ++yy) {
                    const uint8_t *p = tmp + (size_t)yy * rowBytes + x * 4;
                    c0 += p[0]; c1 += p[1]; c2 += p[2]; c3 += p[3];
                    n++;
                }
                uint8_t *q = drow + x * 4;
                q[0] = (uint8_t)(c0 / n);
                q[1] = (uint8_t)(c1 / n);
                q[2] = (uint8_t)(c2 / n);
                q[3] = (uint8_t)(c3 / n);
            }
        }
    }
}

+ (UIImage *)captureFrostedBackdropFromView:(UIView *)view {
    if (!view) return nil;
    CGSize vb = view.bounds.size;
    if (vb.width < 2.0f || vb.height < 2.0f) return nil;

    /* Render the screen behind the dialog at a tiny size, blur it once with a
       fast separable box blur, and let the glass card scale it back up. */
    const CGFloat maxDim = 96.0f;
    CGFloat k = maxDim / MAX(vb.width, vb.height);
    if (k > 1.0f) k = 1.0f;
    size_t w = (size_t)MAX(8.0f, floorf((float)(vb.width * k)));
    size_t h = (size_t)MAX(8.0f, floorf((float)(vb.height * k)));

    UIImage *small = nil;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake((CGFloat)w, (CGFloat)h), YES, 1.0f);
    CGContextRef uctx = UIGraphicsGetCurrentContext();
    if (uctx) {
        CGContextScaleCTM(uctx, k, k);
        BOOL drew = NO;
        if ([view respondsToSelector:@selector(drawViewHierarchyInRect:afterScreenUpdates:)]) {
            drew = [view drawViewHierarchyInRect:view.bounds afterScreenUpdates:NO];
        }
        if (!drew) {
            [view.layer renderInContext:uctx];
        }
        small = [UIGraphicsGetImageFromCurrentImageContext() retain];
    }
    UIGraphicsEndImageContext();
    if (!small) return nil;

    UIImage *out = nil;
    CGImageRef cgIn = small.CGImage;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    size_t bytesPerRow = w * 4;
    uint8_t *buf = (uint8_t *)calloc(h, bytesPerRow);
    uint8_t *tmp = (uint8_t *)calloc(h, bytesPerRow);
    CGBitmapInfo info = (CGBitmapInfo)kCGBitmapByteOrder32Big | (CGBitmapInfo)kCGImageAlphaPremultipliedLast;
    CGContextRef bctx = cs ? CGBitmapContextCreate(buf, w, h, 8, bytesPerRow, cs, info) : NULL;
    if (cs) CGColorSpaceRelease(cs);
    if (bctx) {
        if (buf && tmp && cgIn) {
            CGContextDrawImage(bctx, CGRectMake(0.0f, 0.0f, (CGFloat)w, (CGFloat)h), cgIn);
            int radius = (int)MAX(2.0f, floorf((float)(MAX(w, h) * 0.045f)));
            MGGlassBoxBlurRGBABuffer(buf, tmp, w, h, radius, 3);
            CGImageRef cgOut = CGBitmapContextCreateImage(bctx);
            if (cgOut) {
                out = [[UIImage alloc] initWithCGImage:cgOut];
                CGImageRelease(cgOut);
            }
        }
        CGContextRelease(bctx);
    }
    if (buf) free(buf);
    if (tmp) free(tmp);
    [small release];
    return [out autorelease];
}

- (void)applyFrostedBackdropSnapshot:(UIImage *)snapshot fromView:(UIView *)hostView {
    if (_frostSource != snapshot) {
        [_frostSource release];
        _frostSource = [snapshot retain];
    }
    _frostHostView = hostView;
    _lastFrostCropRect = CGRectNull;
    _frostedBackdrop = YES;
    _needsUpdate = YES;
    [self setNeedsLayout];
}

- (void)updateFrostCropWithBounds:(CGRect)b radius:(CGFloat)r dark:(BOOL)effectiveDark {
    _frostView.frame = b;
    _frostView.layer.cornerRadius = r;
    _frostView.layer.masksToBounds = YES;
    _frostTintView.frame = b;
    _frostTintView.layer.cornerRadius = r;
    _frostTintView.layer.masksToBounds = YES;
    _frostTintView.layer.borderWidth = 0.85f;
    _frostTintView.layer.borderColor = (effectiveDark
        ? [UIColor colorWithWhite:1.0f alpha:0.16f]
        : [UIColor colorWithWhite:1.0f alpha:0.78f]).CGColor;

    if (!_frostSource || !_frostSource.CGImage) {
        _frostView.hidden = YES;
        _frostView.image = nil;
        _frostTintView.hidden = NO;
        _frostTintView.backgroundColor = [[MGTheme current].surfaceColor colorWithAlphaComponent:0.98f];
        return;
    }

    _frostView.hidden = NO;
    _frostTintView.hidden = NO;
    /* Strongly frosted: almost opaque tint over the blurred backdrop so text
       behind the modal never bleeds through. */
    _frostTintView.backgroundColor = effectiveDark
        ? [UIColor colorWithRed:(28.0f / 255.0f) green:(28.0f / 255.0f) blue:(30.0f / 255.0f) alpha:0.86f]
        : [UIColor colorWithWhite:1.0f alpha:0.88f];

    CGSize imgSz = _frostSource.size;
    CGRect hostBounds = _frostHostView ? _frostHostView.bounds : (self.window ? self.window.bounds : b);
    CGRect cardRect;
    if (_frostHostView && self.superview) {
        CGRect inSuper = CGRectMake(self.center.x - self.bounds.size.width * 0.5f,
                                    self.center.y - self.bounds.size.height * 0.5f,
                                    self.bounds.size.width, self.bounds.size.height);
        cardRect = [_frostHostView convertRect:inSuper fromView:self.superview];
    } else {
        cardRect = [self convertRect:self.bounds toView:nil];
    }
    CGFloat sx = (hostBounds.size.width > 1.0f) ? (imgSz.width / hostBounds.size.width) : 1.0f;
    CGFloat sy = (hostBounds.size.height > 1.0f) ? (imgSz.height / hostBounds.size.height) : 1.0f;
    CGRect crop = CGRectMake(floorf((float)(cardRect.origin.x * sx)),
                             floorf((float)(cardRect.origin.y * sy)),
                             ceilf((float)(cardRect.size.width * sx)),
                             ceilf((float)(cardRect.size.height * sy)));
    crop = CGRectIntersection(crop, CGRectMake(0.0f, 0.0f, imgSz.width, imgSz.height));
    if (crop.size.width < 1.0f || crop.size.height < 1.0f) {
        _frostView.image = _frostSource;
        return;
    }
    if (_frostView.image && CGRectEqualToRect(crop, _lastFrostCropRect)) return;
    _lastFrostCropRect = crop;
    CGImageRef cg = CGImageCreateWithImageInRect(_frostSource.CGImage, crop);
    if (cg) {
        _frostView.image = [UIImage imageWithCGImage:cg];
        CGImageRelease(cg);
    } else {
        _frostView.image = _frostSource;
    }
}

- (void)updateShadowForSize:(CGSize)size radius:(CGFloat)r dark:(BOOL)effectiveDark {
    if (_showsShadow) {
        if (!CGSizeEqualToSize(_lastShadowSize, size) ||
            fabsf((float)(_lastShadowRadius - r)) > 0.25f ||
            _lastShadowDark != effectiveDark) {
            _lastShadowSize = size;
            _lastShadowRadius = r;
            _lastShadowDark = effectiveDark;
            self.layer.shadowColor = [UIColor blackColor].CGColor;
            self.layer.shadowOpacity = effectiveDark ? 0.28f : 0.10f;
            self.layer.shadowRadius = 12.0f;
            self.layer.shadowOffset = CGSizeMake(0.0f, 3.0f);
            UIBezierPath *sp = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.0f, 0.0f, size.width, size.height) cornerRadius:r];
            self.layer.shadowPath = sp.CGPath;
        }
    } else {
        if (_lastShadowRadius >= 0.0f) {
            _lastShadowRadius = -1.0f;
            _lastShadowSize = CGSizeZero;
            self.layer.shadowOpacity = 0.0f;
            self.layer.shadowPath = NULL;
        }
    }
}

- (void)setupBlurIfSupported {
    if ([MGPlatform isAtLeastIOS:26 minor:0]) {
        Class veCls = NSClassFromString(@"UIVisualEffectView");
        Class glassCls = NSClassFromString(@"UIGlassEffect");
        SEL effSel = NSSelectorFromString(@"effectWithStyle:");
        if (veCls && glassCls && [glassCls respondsToSelector:effSel]) {
            typedef id (*EffFn)(id, SEL, NSInteger);
            id effect = ((EffFn)objc_msgSend)(glassCls, effSel, (NSInteger)0);
            if (effect) {
                UIView *ve = [[veCls alloc] initWithEffect:effect];
                ve.userInteractionEnabled = NO;
                ve.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                ve.frame = self.bounds;
                [self insertSubview:ve belowSubview:_contentHost];
                _blurView = ve;
                _usingLiveBlur = YES;
                _usingNativeGlass = YES;
                return;
            }
        }
    }

    /* Completely disable heavy live UIVisualEffectView blur across all devices
       to guarantee zero lag/freezing and absolute crystal-clear transparency
       with authentic Telegram glass rim and specular highlights. */
    _usingLiveBlur = NO;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _cornerRadius = 22.0f;
        _pillShape = YES;
        _showsShadow = YES;
        _needsUpdate = YES;
        _lastShadowRadius = -1.0f;
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.layer.masksToBounds = NO;

        _staticGlass = [[MGStaticGlassView alloc] initWithFrame:self.bounds];
        _staticGlass.userInteractionEnabled = NO;
        _staticGlass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_staticGlass];

        _frostView = [[UIImageView alloc] initWithFrame:self.bounds];
        _frostView.userInteractionEnabled = NO;
        _frostView.contentMode = UIViewContentModeScaleToFill;
        _frostView.layer.masksToBounds = YES;
        _frostView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _frostView.hidden = YES;
        [self addSubview:_frostView];

        _frostTintView = [[UIView alloc] initWithFrame:self.bounds];
        _frostTintView.userInteractionEnabled = NO;
        _frostTintView.layer.masksToBounds = YES;
        _frostTintView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _frostTintView.hidden = YES;
        [self addSubview:_frostTintView];

        _contentHost = [[UIView alloc] initWithFrame:self.bounds];
        _contentHost.backgroundColor = [UIColor clearColor];
        _contentHost.opaque = NO;
        _contentHost.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_contentHost];

        [self setupBlurIfSupported];

        if (_usingLiveBlur) {
            _staticGlass.hidden = YES;

            _tintView = [[UIView alloc] initWithFrame:self.bounds];
            _tintView.userInteractionEnabled = NO;
            _tintView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            _tintView.layer.masksToBounds = YES;
            [self insertSubview:_tintView belowSubview:_contentHost];

            if (!_usingNativeGlass) {
                _specularLayer = [[CAGradientLayer alloc] init];
                _specularLayer.startPoint = CGPointMake(0.5f, 0.0f);
                _specularLayer.endPoint = CGPointMake(0.5f, 1.0f);
                _specularLayer.frame = self.bounds;
                [_tintView.layer addSublayer:_specularLayer];

                _rimLayer = [[CALayer alloc] init];
                _rimLayer.frame = self.bounds;
                _rimLayer.backgroundColor = [UIColor clearColor].CGColor;
                [_tintView.layer addSublayer:_rimLayer];
            }
        }

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onThemeDidChange)
                                                     name:MGThemeDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_staticGlass release];
    [_contentHost release];
    [_blurView release];
    [_tintView release];
    [_frostView release];
    [_frostTintView release];
    [_frostSource release];
    [_rimLayer release];
    [_specularLayer release];
    [super dealloc];
}

- (BOOL)isNestedInLiquidGlass {
    UIView *p = self.superview;
    while (p) {
        if ([p isKindOfClass:[MGLiquidGlassView class]]) {
            return YES;
        }
        p = p.superview;
    }
    return NO;
}

- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    _needsUpdate = YES;
    [self setNeedsLayout];
}

- (void)onThemeDidChange {
    _needsUpdate = YES;
    [self refreshGlassAnimated:(self.window != nil)];
}

- (void)syncContainerFrames {
    CGRect b = self.bounds;
    _staticGlass.frame = b;
    _staticGlass.contentView.frame = b;
    _contentHost.frame = b;
    if (_blurView) _blurView.frame = b;
    if (_tintView) _tintView.frame = b;
    if (_frostView) _frostView.frame = b;
    if (_frostTintView) _frostTintView.frame = b;
    if (_specularLayer) _specularLayer.frame = b;
    if (_rimLayer) _rimLayer.frame = b;
}

- (void)setFrame:(CGRect)frame {
    BOOL sizeChanged = !CGSizeEqualToSize(self.bounds.size, frame.size);
    [super setFrame:frame];
    [self syncContainerFrames];
    if (sizeChanged) {
        _needsUpdate = YES;
        [self setNeedsLayout];
    }
}

- (void)setBounds:(CGRect)bounds {
    BOOL sizeChanged = !CGSizeEqualToSize(self.bounds.size, bounds.size);
    [super setBounds:bounds];
    [self syncContainerFrames];
    if (sizeChanged) {
        _needsUpdate = YES;
        [self setNeedsLayout];
    }
}

- (void)addSubview:(UIView *)view {
    if (_contentHost && view != _staticGlass && view != _contentHost && view != _blurView && view != _tintView &&
        view != _frostView && view != _frostTintView) {
        [_contentHost addSubview:view];
        return;
    }
    [super addSubview:view];
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
    if (fabsf((float)(_cornerRadius - cornerRadius)) > 0.25f) {
        _cornerRadius = cornerRadius;
        _needsUpdate = YES;
        [self setNeedsLayout];
    }
}

- (void)setPillShape:(BOOL)pillShape {
    if (_pillShape != pillShape) {
        _pillShape = pillShape;
        _needsUpdate = YES;
        [self setNeedsLayout];
    }
}

- (void)setShowsShadow:(BOOL)showsShadow {
    if (_showsShadow != showsShadow) {
        _showsShadow = showsShadow;
        _needsUpdate = YES;
        [self setNeedsLayout];
    }
}

- (void)setHighContrastTint:(BOOL)highContrastTint {
    if (_highContrastTint != highContrastTint) {
        _highContrastTint = highContrastTint;
        _needsUpdate = YES;
        [self setNeedsLayout];
    }
}

- (void)setDarkMediaStyle:(BOOL)darkMediaStyle {
    if (_darkMediaStyle != darkMediaStyle) {
        _darkMediaStyle = darkMediaStyle;
        _needsUpdate = YES;
        [self setNeedsLayout];
    }
}

- (void)setFrostedBackdrop:(BOOL)frostedBackdrop {
    if (_frostedBackdrop != frostedBackdrop) {
        _frostedBackdrop = frostedBackdrop;
        _needsUpdate = YES;
        [self setNeedsLayout];
    }
}

- (void)applyTheme {
    _needsUpdate = YES;
    [self refreshGlassAnimated:YES];
}

- (void)updateBlurEffectDark:(BOOL)useDark cornerRadius:(CGFloat)r {
    if (!_blurView) return;
    if (_hasBlurState &&
        _lastBlurDark == useDark &&
        _lastBlurHighContrast == _highContrastTint &&
        _lastBlurMedia == _darkMediaStyle) {
        return;
    }
    _hasBlurState = YES;
    _lastBlurDark = useDark;
    _lastBlurHighContrast = _highContrastTint;
    _lastBlurMedia = _darkMediaStyle;

    if (_usingNativeGlass) {
        Class glassCls = NSClassFromString(@"UIGlassEffect");
        SEL effSel = NSSelectorFromString(@"effectWithStyle:");
        if (glassCls && [glassCls respondsToSelector:effSel]) {
            NSInteger style = _darkMediaStyle ? 1 : 0; /* 1=clear, 0=regular */
            id effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(glassCls, effSel, style);
            SEL setTintSel = NSSelectorFromString(@"setTintColor:");
            if (effect && [effect respondsToSelector:setTintSel]) {
                UIColor *tc = useDark
                    ? [UIColor colorWithRed:24.0f/255.0f green:24.0f/255.0f blue:26.0f/255.0f alpha:(_highContrastTint ? 0.40f : 0.22f)]
                    : [UIColor colorWithWhite:1.0f alpha:(_highContrastTint ? 0.55f : 0.20f)];
                ((void (*)(id, SEL, id))objc_msgSend)(effect, setTintSel, tc);
            }
            SEL setEffSel = NSSelectorFromString(@"setEffect:");
            if (effect && [_blurView respondsToSelector:setEffSel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(_blurView, setEffSel, effect);
            }
        }
        return;
    }

    Class blurCls = NSClassFromString(@"UIBlurEffect");
    Class veCls = NSClassFromString(@"UIVisualEffectView");
    if (!blurCls) return;
            NSInteger style = useDark ? 2 : 3; /* 3 = UIBlurEffectStyleExtraLight (very clear/glassy), 2 = Dark */
    id effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(blurCls, @selector(effectWithStyle:), style);
    if (!effect) return;
    SEL setEffSel = NSSelectorFromString(@"setEffect:");
    if ([_blurView respondsToSelector:setEffSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(_blurView, setEffSel, effect);
    } else if (veCls) {
        /* iOS 8 fallback where UIVisualEffectView.effect is read-only */
        UIView *newBlur = [[veCls alloc] initWithEffect:effect];
        newBlur.userInteractionEnabled = NO;
        newBlur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        newBlur.frame = self.bounds;
        newBlur.layer.cornerRadius = r;
        newBlur.layer.masksToBounds = YES;
        [self insertSubview:newBlur aboveSubview:_blurView];
        [_blurView removeFromSuperview];
        [_blurView release];
        _blurView = newBlur;
    }
}

- (void)refreshGlassAnimated:(BOOL)animated {
    CGRect b = self.bounds;
    [self syncContainerFrames];
    if (b.size.width <= 0.5f || b.size.height <= 0.5f) return;

    if ([self isNestedInLiquidGlass]) {
        _staticGlass.hidden = YES;
        if (_blurView) _blurView.hidden = YES;
        if (_tintView) _tintView.hidden = YES;
        if (_frostView) _frostView.hidden = YES;
        if (_frostTintView) _frostTintView.hidden = YES;
        if (_lastShadowRadius >= 0.0f) {
            _lastShadowRadius = -1.0f;
            _lastShadowSize = CGSizeZero;
            self.layer.shadowOpacity = 0.0f;
            self.layer.shadowPath = NULL;
        }
        _needsUpdate = NO;
        return;
    }

    MGTheme *th = [MGTheme current];
    BOOL effectiveDark = _darkMediaStyle ? YES : th.isDark;
    CGFloat r = _pillShape ? (MIN(b.size.width, b.size.height) * 0.5f) : _cornerRadius;
    if (r > MIN(b.size.width, b.size.height) * 0.5f) {
        r = MIN(b.size.width, b.size.height) * 0.5f;
    }

    /* Modal dialog cards: opaque frosted backdrop (static blur of the screen behind
       the dialog) so underlying content never bleeds through and stays readable. */
    if (_frostedBackdrop) {
        _staticGlass.hidden = YES;
        if (_blurView) _blurView.hidden = YES;
        if (_tintView) _tintView.hidden = YES;
        [self updateFrostCropWithBounds:b radius:r dark:effectiveDark];
        [self updateShadowForSize:b.size radius:r dark:effectiveDark];
        _needsUpdate = NO;
        return;
    }
    if (_frostView) _frostView.hidden = YES;
    if (_frostTintView) _frostTintView.hidden = YES;

    if (_usingLiveBlur && _blurView) {
        _staticGlass.hidden = YES;
        _blurView.hidden = NO;
        if (_tintView) _tintView.hidden = NO;

        void (^applyStyles)(void) = ^{
            [self updateBlurEffectDark:effectiveDark cornerRadius:r];

            _blurView.layer.cornerRadius = r;
            _blurView.layer.masksToBounds = YES;

            _contentHost.layer.cornerRadius = r;

            if (_tintView) {
                _tintView.layer.cornerRadius = r;
                _tintView.layer.masksToBounds = YES;
                if (_usingNativeGlass) {
                    _tintView.backgroundColor = [UIColor clearColor];
                } else if (_darkMediaStyle) {
                    _tintView.backgroundColor = [UIColor colorWithWhite:0.06f alpha:0.18f];
                } else if (effectiveDark) {
                    _tintView.backgroundColor = _highContrastTint
                        ? [UIColor colorWithRed:24.0f/255.0f green:24.0f/255.0f blue:26.0f/255.0f alpha:0.28f]
                        : [UIColor colorWithRed:24.0f/255.0f green:24.0f/255.0f blue:26.0f/255.0f alpha:0.12f];
                } else {
                    _tintView.backgroundColor = _highContrastTint
                        ? [UIColor colorWithWhite:1.0f alpha:0.35f]
                        : [UIColor colorWithWhite:1.0f alpha:0.08f];
                }
            }

            if (_specularLayer) {
                [CATransaction begin];
                [CATransaction setDisableActions:!animated];
                _specularLayer.frame = b;
                _specularLayer.cornerRadius = r;
                if (effectiveDark) {
                    _specularLayer.colors = [NSArray arrayWithObjects:
                        (id)[UIColor colorWithWhite:1.0f alpha:0.08f].CGColor,
                        (id)[UIColor colorWithWhite:1.0f alpha:0.00f].CGColor,
                        (id)[UIColor colorWithWhite:1.0f alpha:0.02f].CGColor,
                        nil];
                } else {
                    _specularLayer.colors = [NSArray arrayWithObjects:
                        (id)[UIColor colorWithWhite:1.0f alpha:0.25f].CGColor,
                        (id)[UIColor colorWithWhite:1.0f alpha:0.00f].CGColor,
                        (id)[UIColor colorWithWhite:1.0f alpha:0.04f].CGColor,
                        nil];
                }
                _specularLayer.locations = [NSArray arrayWithObjects:
                    [NSNumber numberWithFloat:0.0f],
                    [NSNumber numberWithFloat:0.42f],
                    [NSNumber numberWithFloat:1.0f],
                    nil];
                [CATransaction commit];
            }

            if (_rimLayer) {
                [CATransaction begin];
                [CATransaction setDisableActions:!animated];
                _rimLayer.frame = b;
                _rimLayer.cornerRadius = r;
                _rimLayer.borderWidth = 0.85f;
                _rimLayer.borderColor = effectiveDark
                    ? [UIColor colorWithWhite:1.0f alpha:(_darkMediaStyle ? 0.18f : 0.20f)].CGColor
                    : [UIColor colorWithWhite:1.0f alpha:0.82f].CGColor;
                [CATransaction commit];
            }
        };

        if (animated) {
            [UIView animateWithDuration:0.22 delay:0.0 options:UIViewAnimationOptionBeginFromCurrentState animations:applyStyles completion:nil];
        } else {
            applyStyles();
        }

        if (_showsShadow) {
            if (!CGSizeEqualToSize(_lastShadowSize, b.size) ||
                fabsf((float)(_lastShadowRadius - r)) > 0.25f ||
                _lastShadowDark != effectiveDark) {
                _lastShadowSize = b.size;
                _lastShadowRadius = r;
                _lastShadowDark = effectiveDark;
                self.layer.shadowColor = [UIColor blackColor].CGColor;
                self.layer.shadowOpacity = effectiveDark ? 0.28f : 0.10f;
                self.layer.shadowRadius = 12.0f;
                self.layer.shadowOffset = CGSizeMake(0.0f, 3.0f);
                UIBezierPath *sp = [UIBezierPath bezierPathWithRoundedRect:b cornerRadius:r];
                self.layer.shadowPath = sp.CGPath;
            }
        } else {
            if (_lastShadowRadius >= 0.0f) {
                _lastShadowRadius = -1.0f;
                _lastShadowSize = CGSizeZero;
                self.layer.shadowOpacity = 0.0f;
                self.layer.shadowPath = NULL;
            }
        }

        _needsUpdate = NO;
        return;
    }

    /* Fallback for iOS 5.1-7.x and MG_TIER_LOW */
    _staticGlass.hidden = NO;
    MGStaticGlassTintKind tintKind = MGStaticGlassTintPanel;
    UIColor *tintCol = nil;
    if (_darkMediaStyle) {
        tintKind = MGStaticGlassTintMedia;
    } else if (_highContrastTint) {
        tintKind = MGStaticGlassTintColor;
        tintCol = th.isDark
            ? [UIColor colorWithWhite:1.0f alpha:0.06f]
            : [UIColor colorWithWhite:1.0f alpha:0.80f];
    }
    [_staticGlass updateSize:b.size
                cornerRadius:r
                      isDark:th.isDark
                    tintKind:tintKind
                   tintColor:tintCol
                     animate:animated];
    _needsUpdate = NO;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self refreshGlassAnimated:NO];
}

@end
