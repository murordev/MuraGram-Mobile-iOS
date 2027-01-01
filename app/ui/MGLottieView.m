#import "MGLottieView.h"
#import "MGPlatform.h"
#import "rlottie_capi.h"
#import <QuartzCore/QuartzCore.h>
#import <zlib.h>

@interface MGLottieView () {
    Lottie_Animation *_anim;
    size_t _totalFrames;
    double _frameRate;
    CADisplayLink *_displayLink;
    CFTimeInterval _startTime;
    NSUInteger _lastRenderedFrame;
    NSUInteger _completedLoops;
    uint32_t *_pixelBuf;
    size_t _pw;
    size_t _ph;
    CGContextRef _cgCtx;
    BOOL _playing;
    BOOL _wantsPlay;
    CFTimeInterval _suspendedElapsed;
    BOOL _rangeMode;
    NSUInteger _rangeStart;
    NSUInteger _rangeEnd;
    NSTimeInterval _rangeDuration;
    UIColor *_tintColorOverride;
}
- (void)mg_suspend;
- (void)mg_resumeIfNeeded;
@end

@implementation MGLottieView
@synthesize loopCount = _loopCount, tintColorOverride = _tintColorOverride, completion = _completion;

static BOOL sMGAnimationsSuspended = NO;
static CFMutableSetRef sMGLiveViews = NULL;

static void MGEnsureLiveViews(void) {
    if (!sMGLiveViews) {
        sMGLiveViews = CFSetCreateMutable(NULL, 0, NULL);
    }
}

static NSArray *MGSnapshotLiveViews(void) {
    MGEnsureLiveViews();
    CFIndex count = CFSetGetCount(sMGLiveViews);
    if (count <= 0) return nil;
    const void *stackBuf[64];
    const void **buf = (count <= 64) ? stackBuf : (const void **)malloc((size_t)count * sizeof(const void *));
    if (!buf) return nil;
    CFSetGetValues(sMGLiveViews, buf);
    NSMutableArray *views = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    for (CFIndex i = 0; i < count; i++) {
        MGLottieView *v = (MGLottieView *)buf[i];
        if (v) [views addObject:v];
    }
    if (buf != stackBuf) free(buf);
    return views;
}

+ (void)suspendAnimations {
    sMGAnimationsSuspended = YES;
    NSArray *views = MGSnapshotLiveViews();
    for (MGLottieView *v in views) {
        [v mg_suspend];
    }
}

+ (void)resumeAnimations {
    sMGAnimationsSuspended = NO;
    NSArray *views = MGSnapshotLiveViews();
    for (MGLottieView *v in views) {
        [v mg_resumeIfNeeded];
    }
}

- (void)mg_suspend {
    if (_playing) {
        _suspendedElapsed = CACurrentMediaTime() - _startTime;
        _playing = NO;
        if (_displayLink) {
            [_displayLink invalidate];
            [_displayLink release];
            _displayLink = nil;
        }
    }
}

- (void)mg_resumeIfNeeded {
    if (_playing || !_wantsPlay || sMGAnimationsSuspended) return;
    if (!_anim || _totalFrames == 0 || !self.window) return;
    if (_rangeMode) return;
    _playing = YES;
    _startTime = CACurrentMediaTime() - _suspendedElapsed;
    _displayLink = [[CADisplayLink displayLinkWithTarget:self selector:@selector(onDisplayTick:)] retain];
    _displayLink.frameInterval = 2;
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (BOOL)isPlaying {
    return _playing;
}

static NSData *MGGunzipData(NSData *src) {
    if (src.length < 2) return nil;
    const uint8_t *bytes = (const uint8_t *)src.bytes;
    if (!(bytes[0] == 0x1f && bytes[1] == 0x8b)) {
        return src; /* Already plain JSON */
    }
    z_stream zs;
    memset(&zs, 0, sizeof(zs));
    zs.next_in = (Bytef *)bytes;
    zs.avail_in = (uInt)src.length;
    if (inflateInit2(&zs, 16 + MAX_WBITS) != Z_OK) return nil;
    NSMutableData *out = [NSMutableData dataWithCapacity:src.length * 4];
    uint8_t buf[16384];
    int status = Z_OK;
    do {
        zs.next_out = buf;
        zs.avail_out = sizeof(buf);
        status = inflate(&zs, Z_NO_FLUSH);
        if (status == Z_STREAM_ERROR || status == Z_DATA_ERROR || status == Z_MEM_ERROR) {
            inflateEnd(&zs);
            return nil;
        }
        size_t have = sizeof(buf) - zs.avail_out;
        if (have > 0) [out appendBytes:buf length:have];
    } while (status != Z_STREAM_END);
    inflateEnd(&zs);
    return out;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        [MGPlatform setAllowsGroupOpacity:NO onLayer:self.layer];
        _lastRenderedFrame = NSUIntegerMax;
        MGEnsureLiveViews();
        CFSetAddValue(sMGLiveViews, self);
    }
    return self;
}

- (void)releaseBuffers {
    if (_cgCtx) { CGContextRelease(_cgCtx); _cgCtx = NULL; }
    if (_pixelBuf) { free(_pixelBuf); _pixelBuf = NULL; }
    _pw = 0;
    _ph = 0;
}

- (void)releaseAnimation {
    [self stop];
    if (_anim) {
        lottie_animation_destroy(_anim);
        _anim = NULL;
    }
    _totalFrames = 0;
    _frameRate = 60.0;
    _lastRenderedFrame = NSUIntegerMax;
}

- (void)dealloc {
    if (sMGLiveViews) CFSetRemoveValue(sMGLiveViews, self);
    [self releaseAnimation];
    [self releaseBuffers];
    [_tintColorOverride release];
    [_completion release];
    [super dealloc];
}

- (void)setTintColorOverride:(UIColor *)tintColorOverride {
    if (_tintColorOverride == tintColorOverride) return;
    [_tintColorOverride release];
    _tintColorOverride = [tintColorOverride retain];
    if (_anim && _lastRenderedFrame != NSUIntegerMax) {
        NSUInteger f = _lastRenderedFrame;
        _lastRenderedFrame = NSUIntegerMax;
        [self renderFrameAtIndex:f];
    }
}

- (BOOL)loadBundledTGSNamed:(NSString *)name {
    if (!name.length) return NO;
    NSString *p = [[NSBundle mainBundle] pathForResource:name ofType:@"tgs"];
    if (!p.length) p = [[NSBundle mainBundle] pathForResource:name ofType:nil];
    if (!p.length) return NO;
    NSData *d = [NSData dataWithContentsOfFile:p];
    if (!d.length) return NO;
    return [self loadTGSData:d cacheKey:name];
}

- (void)willMoveToWindow:(UIWindow *)newWindow {
    [super willMoveToWindow:newWindow];
    if (!newWindow) {
        [self stop];
    }
}

- (BOOL)loadTGSData:(NSData *)data cacheKey:(NSString *)cacheKey {
    [self releaseAnimation];
    if (!data.length) return NO;
    NSData *json = MGGunzipData(data);
    if (!json.length) return NO;
    NSMutableData *nulTerm = [NSMutableData dataWithCapacity:json.length + 1];
    [nulTerm appendData:json];
    uint8_t zero = 0;
    [nulTerm appendBytes:&zero length:1];

    const char *keyStr = cacheKey.length ? [cacheKey UTF8String] : "mg_lottie";
    _anim = lottie_animation_from_data((const char *)nulTerm.bytes, keyStr, "");
    if (!_anim) return NO;
    _totalFrames = lottie_animation_get_totalframe(_anim);
    _frameRate = lottie_animation_get_framerate(_anim);
    if (_frameRate <= 1.0) _frameRate = 60.0;
    if (_totalFrames == 0) {
        [self releaseAnimation];
        return NO;
    }
    _lastRenderedFrame = NSUIntegerMax;
    [self renderFrameAtIndex:0];
    return YES;
}

- (void)ensureBackingBuffer {
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    if (scale > 2.0f) scale = 2.0f;
    CGSize bsz = self.bounds.size;
    size_t nw = (size_t)MAX(16, (int)ceilf((float)(bsz.width * scale)));
    size_t nh = (size_t)MAX(16, (int)ceilf((float)(bsz.height * scale)));
    if (nw > 256) nw = 256;
    if (nh > 256) nh = 256;
    if (_pixelBuf && _pw == nw && _ph == nh && _cgCtx) return;

    [self releaseBuffers];
    _pw = nw;
    _ph = nh;
    _pixelBuf = (uint32_t *)calloc(_pw * _ph, sizeof(uint32_t));
    if (!_pixelBuf) return;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (cs) {
        _cgCtx = CGBitmapContextCreate(_pixelBuf, _pw, _ph, 8, _pw * 4, cs,
                                       kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
        CGColorSpaceRelease(cs);
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (_anim && !_playing && _lastRenderedFrame != NSUIntegerMax) {
        CGFloat scale = [UIScreen mainScreen].scale;
        if (scale < 1.0f) scale = 1.0f;
        if (scale > 2.0f) scale = 2.0f;
        size_t nw = (size_t)MAX(16, (int)ceilf((float)(self.bounds.size.width * scale)));
        size_t nh = (size_t)MAX(16, (int)ceilf((float)(self.bounds.size.height * scale)));
        if (nw > 256) nw = 256;
        if (nh > 256) nh = 256;
        if (nw != _pw || nh != _ph) {
            NSUInteger f = _lastRenderedFrame;
            _lastRenderedFrame = NSUIntegerMax;
            [self renderFrameAtIndex:f];
        }
    }
}

- (void)renderFrameAtIndex:(NSUInteger)index {
    if (!_anim || _totalFrames == 0) return;
    if (index >= _totalFrames) index = _totalFrames - 1;
    if (index == _lastRenderedFrame && self.layer.contents != nil) return;
    [self ensureBackingBuffer];
    if (!_pixelBuf || !_cgCtx) return;
    memset(_pixelBuf, 0, _pw * _ph * sizeof(uint32_t));
    lottie_animation_render(_anim, (size_t)index, _pixelBuf, _pw, _ph, _pw * 4);
    if (_tintColorOverride) {
        CGFloat tr = 1.0f, tg = 1.0f, tb = 1.0f, ta = 1.0f;
        if (![_tintColorOverride getRed:&tr green:&tg blue:&tb alpha:&ta]) {
            CGFloat w = 1.0f;
            [_tintColorOverride getWhite:&w alpha:&ta];
            tr = tg = tb = w;
        }
        uint32_t ta_i = (uint32_t)(ta * 256.0f + 0.5f);
        uint32_t tr_i = (uint32_t)(tr * 256.0f + 0.5f);
        uint32_t tg_i = (uint32_t)(tg * 256.0f + 0.5f);
        uint32_t tb_i = (uint32_t)(tb * 256.0f + 0.5f);
        uint32_t count = (uint32_t)(_pw * _ph);
        for (uint32_t i = 0; i < count; i++) {
            uint32_t px = _pixelBuf[i];
            uint32_t a = (px >> 24);
            if (a == 0) continue;
            uint32_t na = (a * ta_i) >> 8;
            if (na > 255) na = 255;
            uint32_t nr = (na * tr_i) >> 8;
            uint32_t ng = (na * tg_i) >> 8;
            uint32_t nb = (na * tb_i) >> 8;
            if (nr > 255) nr = 255;
            if (ng > 255) ng = 255;
            if (nb > 255) nb = 255;
            _pixelBuf[i] = (na << 24) | (nr << 16) | (ng << 8) | nb;
        }
    }
    CGImageRef cgImg = CGBitmapContextCreateImage(_cgCtx);
    if (cgImg) {
        self.layer.contents = (id)cgImg;
        self.layer.contentsGravity = kCAGravityResizeAspect;
        CGImageRelease(cgImg);
    }
    _lastRenderedFrame = index;
}

- (void)play {
    if (!_anim || _totalFrames == 0) return;
    _wantsPlay = YES;
    if (_playing && !_rangeMode) return;
    if (_displayLink) {
        [_displayLink invalidate];
        [_displayLink release];
        _displayLink = nil;
    }
    _playing = NO;
    _rangeMode = NO;
    if (sMGAnimationsSuspended) {
        _suspendedElapsed = 0.0;
        return;
    }
    _playing = YES;
    _completedLoops = 0;
    _startTime = CACurrentMediaTime();
    _suspendedElapsed = 0.0;
    _displayLink = [[CADisplayLink displayLinkWithTarget:self selector:@selector(onDisplayTick:)] retain];
    _displayLink.frameInterval = 2;
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)playFromFrame:(NSUInteger)startFrame toFrame:(NSUInteger)endFrame duration:(NSTimeInterval)duration {
    if (!_anim || _totalFrames == 0) return;
    if (startFrame >= _totalFrames) startFrame = _totalFrames - 1;
    if (endFrame >= _totalFrames) endFrame = _totalFrames - 1;
    [self stop];
    if (startFrame == endFrame || duration <= 0.015) {
        [self renderFrameAtIndex:endFrame];
        return;
    }
    _wantsPlay = NO;
    _rangeMode = YES;
    _rangeStart = startFrame;
    _rangeEnd = endFrame;
    _rangeDuration = duration;
    _playing = YES;
    _startTime = CACurrentMediaTime();
    [self renderFrameAtIndex:startFrame];
    _displayLink = [[CADisplayLink displayLinkWithTarget:self selector:@selector(onDisplayTick:)] retain];
    _displayLink.frameInterval = 1;
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)stop {
    _playing = NO;
    _wantsPlay = NO;
    _rangeMode = NO;
    if (_displayLink) {
        [_displayLink invalidate];
        [_displayLink release];
        _displayLink = nil;
    }
}

- (void)onDisplayTick:(CADisplayLink *)link {
    (void)link;
    if (!_playing || !_anim || _totalFrames == 0) return;
    double elapsed = CACurrentMediaTime() - _startTime;
    if (_rangeMode) {
        double p = (_rangeDuration > 0.0) ? (elapsed / _rangeDuration) : 1.0;
        if (p >= 1.0) {
            NSUInteger target = _rangeEnd;
            [self renderFrameAtIndex:target];
            [self stop];
            if (_completion) {
                void (^cb)(BOOL) = [_completion retain];
                cb(YES);
                [cb release];
            }
            return;
        }
        double f = (double)_rangeStart + ((double)_rangeEnd - (double)_rangeStart) * p;
        [self renderFrameAtIndex:(NSUInteger)llround(f)];
        return;
    }
    double totalFramesFloat = elapsed * _frameRate;
    NSUInteger rawFrame = (NSUInteger)floor(totalFramesFloat);
    if (_loopCount > 0 && rawFrame >= _totalFrames * _loopCount) {
        [self renderFrameAtIndex:_totalFrames - 1];
        [self stop];
        if (_completion) {
            void (^cb)(BOOL) = [_completion retain];
            cb(YES);
            [cb release];
        }
        return;
    }
    NSUInteger frame = rawFrame % _totalFrames;
    [self renderFrameAtIndex:frame];
}

+ (UIImage *)renderFirstFrameFromTGSData:(NSData *)data size:(CGFloat)size cacheKey:(NSString *)cacheKey {
    if (!data.length || size < 4.0f) return nil;
    NSData *json = MGGunzipData(data);
    if (!json.length) return nil;
    NSMutableData *nulTerm = [NSMutableData dataWithCapacity:json.length + 1];
    [nulTerm appendData:json];
    uint8_t zero = 0;
    [nulTerm appendBytes:&zero length:1];

    const char *keyStr = cacheKey.length ? [cacheKey UTF8String] : "mg_ce";
    Lottie_Animation *anim = lottie_animation_from_data((const char *)nulTerm.bytes, keyStr, "");
    if (!anim) return nil;

    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    if (scale > 3.0f) scale = 3.0f;
    size_t px = (size_t)MAX(16, (int)lroundf((float)(size * scale)));
    if (px > 128) px = 128;

    uint32_t *buf = (uint32_t *)calloc(px * px, sizeof(uint32_t));
    UIImage *outImg = nil;
    if (buf) {
        lottie_animation_render(anim, 0, buf, px, px, px * 4);
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGBitmapInfo bi = (CGBitmapInfo)kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaPremultipliedFirst;
        CGContextRef ctx = cs ? CGBitmapContextCreate(buf, px, px, 8, px * 4, cs, bi) : NULL;
        if (cs) CGColorSpaceRelease(cs);
        if (ctx) {
            CGImageRef cg = CGBitmapContextCreateImage(ctx);
            if (cg) {
                outImg = [UIImage imageWithCGImage:cg scale:scale orientation:UIImageOrientationUp];
                CGImageRelease(cg);
            }
            CGContextRelease(ctx);
        }
        free(buf);
    }
    lottie_animation_destroy(anim);
    return outImg;
}

@end
