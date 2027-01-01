#import "MGStaticGlass.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

/* Ported directly from Telegram-iOS-master v13.5:
   StaticGlassBackground.swift & StaticGlassBackgroundView.swift */

typedef enum MGGlassShape {
    MGGlassCapsuleR10 = 0,
    MGGlassCapsuleR15 = 1,
    MGGlassCapsuleR21 = 2,
    MGGlassCircleR15  = 3,
    MGGlassCircleR24  = 4,
    MGGlassVCapsule15 = 5,
    MGGlassRectR12    = 6
} MGGlassShape;

static NSString *MGShapeName(MGGlassShape s) {
    switch (s) {
        case MGGlassCapsuleR10: return @"capsule-r10";
        case MGGlassCapsuleR15: return @"capsule-r15";
        case MGGlassCapsuleR21: return @"capsule-r21";
        case MGGlassCircleR15:  return @"circle-r15";
        case MGGlassCircleR24:  return @"circle-r24";
        case MGGlassVCapsule15: return @"vcapsule-r15";
        case MGGlassRectR12:    return @"rect-r12";
    }
    return @"capsule-r21";
}

static CGFloat MGShapeHeight(MGGlassShape s) {
    switch (s) {
        case MGGlassCapsuleR10: return 20.0f;
        case MGGlassCapsuleR15:
        case MGGlassCircleR15:  return 30.0f;
        case MGGlassCapsuleR21: return 42.0f;
        case MGGlassCircleR24:  return 48.0f;
        case MGGlassVCapsule15: return 60.0f;
        case MGGlassRectR12:    return 80.0f;
    }
    return 42.0f;
}

static MGGlassShape MGChooseAsset(CGSize size, CGFloat cornerRadius, BOOL isMedia, CGFloat *outScale) {
    CGFloat minSide = MIN(size.width, size.height);
    BOOL isCircle = fabsf((float)(size.width - size.height)) <= 0.5f;
    if (cornerRadius < minSide * 0.5f - 0.5f) {
        *outScale = (cornerRadius > 0.5f ? cornerRadius : 1.0f) / 12.0f;
        return MGGlassRectR12;
    }
    if (isMedia) {
        if (isCircle) {
            *outScale = size.height / 48.0f;
            return MGGlassCircleR24;
        }
        *outScale = size.height / 20.0f;
        return MGGlassCapsuleR10;
    }
    if (size.height > size.width + 0.5f) {
        *outScale = size.width / 30.0f;
        return MGGlassVCapsule15;
    }
    if (isCircle) {
        if (size.height > 36.0f) {
            *outScale = size.height / 48.0f;
            return MGGlassCircleR24;
        }
        *outScale = size.height / 30.0f;
        return MGGlassCircleR15;
    }
    CGFloat d10 = fabsf((float)(size.height - 20.0f));
    CGFloat d15 = fabsf((float)(size.height - 30.0f));
    CGFloat d21 = fabsf((float)(size.height - 42.0f));
    MGGlassShape best = MGGlassCapsuleR10;
    CGFloat bestD = d10;
    if (d15 < bestD) { best = MGGlassCapsuleR15; bestD = d15; }
    if (d21 < bestD) { best = MGGlassCapsuleR21; }
    *outScale = size.height / MGShapeHeight(best);
    return best;
}

static const CGFloat kMGRimProfile[12] = {
    0.42f, 0.30f, 0.20f, 0.07f, 0.06f, 0.05f, 0.04f, 0.035f, 0.03f, 0.02f, 0.015f, 0.01f
};

static CGFloat MGTintRimGain(CGFloat dist) {
    if (dist < 0.0f) return kMGRimProfile[0];
    int idx = (int)dist;
    if (idx >= 11) return 0.0f;
    CGFloat frac = dist - (CGFloat)idx;
    return kMGRimProfile[idx] * (1.0f - frac) + kMGRimProfile[idx + 1] * frac;
}

static uint16_t MGU16LE(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static BOOL MGRawInflate(const uint8_t *src, size_t srcLen, uint8_t *dst, size_t dstLen) {
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    strm.next_in = (Bytef *)src;
    strm.avail_in = (uInt)srcLen;
    strm.next_out = dst;
    strm.avail_out = (uInt)dstLen;
    if (inflateInit2(&strm, -MAX_WBITS) != Z_OK) return NO;
    int ret = inflate(&strm, Z_FINISH);
    inflateEnd(&strm);
    return (ret == Z_STREAM_END && strm.total_out == dstLen);
}

@interface MGStaticGlassAsset : NSObject {
@public
    int width;
    int height;
    int scale;
    CGRect frame;
    UIEdgeInsets capInsets;
    uint8_t *pixels;
    size_t pixelBytes;
}
@end

@implementation MGStaticGlassAsset
- (void)dealloc {
    if (pixels) free(pixels);
    [super dealloc];
}
@end

@interface MGStaticGlassCachedEntry : NSObject
@property (nonatomic, retain) UIImage *image;
@property (nonatomic, assign) UIEdgeInsets margins;
@end

@implementation MGStaticGlassCachedEntry
@synthesize image = _image, margins = _margins;
- (void)dealloc {
    [_image release];
    [super dealloc];
}
@end

static NSString *MGCapturedTintName(UIColor *color, BOOL isDark) {
    if (!color) return nil;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![color respondsToSelector:@selector(getRed:green:blue:alpha:)] ||
        ![color getRed:&r green:&g blue:&b alpha:&a]) {
        return nil;
    }
    if (!isDark && fabsf((float)r) < 0.01f && fabsf((float)g) < 0.01f && fabsf((float)b) < 0.01f && fabsf((float)(a - 1.0f)) < 0.01f) {
        return @"tint-000000a100-light";
    }
    if (isDark && fabsf((float)(r - 1.0f)) < 0.01f && fabsf((float)(g - 1.0f)) < 0.01f && fabsf((float)(b - 1.0f)) < 0.01f && fabsf((float)(a - 1.0f)) < 0.01f) {
        return @"tint-FFFFFFa100-dark";
    }
    if (!isDark && fabsf((float)(r - 1.0f)) < 0.01f && fabsf((float)(g - 1.0f)) < 0.01f && fabsf((float)(b - 1.0f)) < 0.01f && fabsf((float)(a - 0.8f)) < 0.01f) {
        return @"tint-FFFFFFa80-light";
    }
    return nil;
}

@interface MGStaticGlassImageCache () {
    NSMutableDictionary *_assets;
    NSMutableSet *_missing;
    NSMutableDictionary *_images;
}
@end

@implementation MGStaticGlassImageCache

+ (instancetype)shared {
    static MGStaticGlassImageCache *sShared = nil;
    if (!sShared) {
        sShared = [[MGStaticGlassImageCache alloc] init];
    }
    return sShared;
}

- (id)init {
    self = [super init];
    if (self) {
        _assets = [[NSMutableDictionary alloc] init];
        _missing = [[NSMutableSet alloc] init];
        _images = [[NSMutableDictionary alloc] init];
    }
    return self;
}

- (void)dealloc {
    [_assets release];
    [_missing release];
    [_images release];
    [super dealloc];
}

- (void)clearCache {
    [_images removeAllObjects];
}

- (MGStaticGlassAsset *)assetNamed:(NSString *)name {
    MGStaticGlassAsset *cached = [_assets objectForKey:name];
    if (cached) return cached;
    if ([_missing containsObject:name]) return nil;

    NSBundle *bundle = [NSBundle mainBundle];
    NSString *path = [bundle pathForResource:name ofType:@"bin" inDirectory:@"StaticGlass"];
    if (!path) path = [bundle pathForResource:name ofType:@"bin"];
    if (!path) {
        [_missing addObject:name];
        return nil;
    }
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data || data.length <= 25) {
        [_missing addObject:name];
        return nil;
    }
    const uint8_t *bytes = (const uint8_t *)data.bytes;
    if (memcmp(bytes, "SGL1", 4) != 0) {
        [_missing addObject:name];
        return nil;
    }
    int w = (int)MGU16LE(bytes + 4);
    int h = (int)MGU16LE(bytes + 6);
    int sc = (int)bytes[8];
    if (w <= 0 || h <= 0 || sc <= 0) {
        [_missing addObject:name];
        return nil;
    }
    size_t rawLen = (size_t)w * (size_t)h * 4u;
    uint8_t *pix = (uint8_t *)malloc(rawLen);
    if (!pix) return nil;
    if (!MGRawInflate(bytes + 25, data.length - 25, pix, rawLen)) {
        free(pix);
        [_missing addObject:name];
        return nil;
    }

    MGStaticGlassAsset *asset = [[[MGStaticGlassAsset alloc] init] autorelease];
    asset->width = w;
    asset->height = h;
    asset->scale = sc;
    asset->frame = CGRectMake(MGU16LE(bytes + 9), MGU16LE(bytes + 11), MGU16LE(bytes + 13), MGU16LE(bytes + 15));
    asset->capInsets = UIEdgeInsetsMake(MGU16LE(bytes + 19), MGU16LE(bytes + 17), MGU16LE(bytes + 23), MGU16LE(bytes + 21));
    asset->pixels = pix;
    asset->pixelBytes = rawLen;
    [_assets setObject:asset forKey:name];
    return asset;
}

static uint8_t *MGCutPixels(const uint8_t *src, int w, int h, CGRect frame, BOOL vertical, int shapeLen,
                            int *outW, int *outH, CGRect *outFrame) {
    if (vertical) {
        int topRows = (int)frame.origin.y + shapeLen / 2;
        int bottomRows = shapeLen - shapeLen / 2 + (h - (int)CGRectGetMaxY(frame));
        int outHeight = topRows + bottomRows;
        size_t rowBytes = (size_t)w * 4u;
        uint8_t *dst = (uint8_t *)malloc((size_t)outHeight * rowBytes);
        if (!dst) return NULL;
        memcpy(dst, src, (size_t)topRows * rowBytes);
        memcpy(dst + (size_t)topRows * rowBytes, src + (size_t)(h - bottomRows) * rowBytes, (size_t)bottomRows * rowBytes);
        *outW = w;
        *outH = outHeight;
        *outFrame = CGRectMake(frame.origin.x, frame.origin.y, frame.size.width, (CGFloat)shapeLen);
        return dst;
    } else {
        int leftCols = (int)frame.origin.x + shapeLen / 2;
        int rightCols = shapeLen - shapeLen / 2 + (w - (int)CGRectGetMaxX(frame));
        int outWidth = leftCols + rightCols;
        uint8_t *dst = (uint8_t *)malloc((size_t)outWidth * (size_t)h * 4u);
        if (!dst) return NULL;
        for (int y = 0; y < h; ++y) {
            const uint8_t *srow = src + (size_t)y * (size_t)w * 4u;
            uint8_t *drow = dst + (size_t)y * (size_t)outWidth * 4u;
            memcpy(drow, srow, (size_t)leftCols * 4u);
            memcpy(drow + (size_t)leftCols * 4u, srow + (size_t)(w - rightCols) * 4u, (size_t)rightCols * 4u);
        }
        *outW = outWidth;
        *outH = h;
        *outFrame = CGRectMake(frame.origin.x, frame.origin.y, (CGFloat)shapeLen, frame.size.height);
        return dst;
    }
}

static void MGApplyLightGlassClarity(uint8_t *pix, int w, int h, CGRect frame, int scale) {
    /* On iOS 5-7 fallback where there is no live UIBlurEffect, lighten the
       captured light panel interior slightly (165/255 gray -> brighter airy
       frosted white) while preserving the crisp specular white rim and soft outer shadow. */
    CGFloat radius = MIN(frame.size.width, frame.size.height) * 0.5f;
    CGFloat rimInsetPx = 3.0f * (CGFloat)scale;
    for (int y = 0; y < h; ++y) {
        CGFloat py = (CGFloat)y + 0.5f;
        for (int x = 0; x < w; ++x) {
            CGFloat px = (CGFloat)x + 0.5f;
            CGFloat cx = MIN(MAX(px, frame.origin.x + radius), CGRectGetMaxX(frame) - radius);
            CGFloat cy = MIN(MAX(py, frame.origin.y + radius), CGRectGetMaxY(frame) - radius);
            CGFloat dx = px - cx;
            CGFloat dy = py - cy;
            CGFloat dist = radius - sqrtf((float)(dx * dx + dy * dy));
            if (dist <= rimInsetPx) continue;
            uint8_t *p = pix + ((size_t)y * (size_t)w + (size_t)x) * 4u;
            /* Unpremultiply-ish lift toward clean frosted white @ ~0.72 alpha */
            if (p[3] > 20 && p[3] < 245) {
                CGFloat factor = MIN(1.0f, (dist - rimInsetPx) / (2.0f * (CGFloat)scale));
                CGFloat targetA = 184.0f;
                CGFloat targetC = 178.0f; /* premultiplied ~245 * 0.72 */
                p[0] = (uint8_t)MAX(0, MIN(255, (int)lroundf((float)((CGFloat)p[0] * (1.0f - factor) + targetC * factor))));
                p[1] = (uint8_t)MAX(0, MIN(255, (int)lroundf((float)((CGFloat)p[1] * (1.0f - factor) + targetC * factor))));
                p[2] = (uint8_t)MAX(0, MIN(255, (int)lroundf((float)((CGFloat)p[2] * (1.0f - factor) + targetC * factor))));
                p[3] = (uint8_t)MAX(0, MIN(255, (int)lroundf((float)((CGFloat)p[3] * (1.0f - factor) + targetA * factor))));
            }
        }
    }
}

static void MGApplyTintToPixels(uint8_t *pix, int w, int h, CGRect frame, int scale, BOOL isDark,
                                CGFloat tr, CGFloat tg, CGFloat tb, CGFloat ta) {
    CGFloat outset = isDark ? 0.0f : (2.0f / 3.0f);
    CGFloat outsetPx = outset * (CGFloat)scale;
    CGRect outer = CGRectInset(frame, -outsetPx, -outsetPx);
    CGFloat radius = MIN(outer.size.width, outer.size.height) * 0.5f;
    CGFloat rimScale = 3.0f / (CGFloat)scale;
    for (int y = 0; y < h; ++y) {
        CGFloat py = (CGFloat)y + 0.5f;
        for (int x = 0; x < w; ++x) {
            CGFloat px = (CGFloat)x + 0.5f;
            CGFloat cx = MIN(MAX(px, outer.origin.x + radius), CGRectGetMaxX(outer) - radius);
            CGFloat cy = MIN(MAX(py, outer.origin.y + radius), CGRectGetMaxY(outer) - radius);
            CGFloat dx = px - cx;
            CGFloat dy = py - cy;
            CGFloat len = sqrtf((float)(dx * dx + dy * dy));
            CGFloat dist = radius - len;
            if (dist < -0.5f) continue;
            CGFloat cov = MIN(1.0f, MAX(0.0f, dist + 0.5f));
            CGFloat t = ta * cov;
            if (t <= 0.0f) continue;
            CGFloat normalY = (len > 0.0f) ? (fabsf((float)dy) / len) : 0.0f;
            CGFloat rim = MGTintRimGain(dist * rimScale) * (0.25f + 0.75f * normalY) * (isDark ? 0.45f : 1.0f);
            CGFloat rr = MIN(1.0f, tr + (1.0f - tr) * rim);
            CGFloat gg = MIN(1.0f, tg + (1.0f - tg) * rim);
            CGFloat bb = MIN(1.0f, tb + (1.0f - tb) * rim);
            uint8_t *p = pix + ((size_t)y * (size_t)w + (size_t)x) * 4u;
            p[0] = (uint8_t)MAX(0, MIN(255, (int)lroundf((float)((CGFloat)p[0] * (1.0f - t) + t * rr * 255.0f))));
            p[1] = (uint8_t)MAX(0, MIN(255, (int)lroundf((float)((CGFloat)p[1] * (1.0f - t) + t * gg * 255.0f))));
            p[2] = (uint8_t)MAX(0, MIN(255, (int)lroundf((float)((CGFloat)p[2] * (1.0f - t) + t * bb * 255.0f))));
            CGFloat na = 255.0f - (255.0f - (CGFloat)p[3]) * (1.0f - t);
            p[3] = (uint8_t)MAX(0, MIN(255, (int)lroundf((float)na)));
        }
    }
}

- (UIImage *)imageForSize:(CGSize)size
             cornerRadius:(CGFloat)cornerRadius
                   isDark:(BOOL)isDark
                 tintKind:(MGStaticGlassTintKind)tintKind
                tintColor:(UIColor *)tintColor
               outMargins:(UIEdgeInsets *)outMargins {
    if (size.width <= 0.5f || size.height <= 0.5f) return nil;
    BOOL isMedia = (tintKind == MGStaticGlassTintMedia);
    CGFloat choiceScale = 1.0f;
    MGGlassShape shape = MGChooseAsset(size, cornerRadius, isMedia, &choiceScale);
    if (choiceScale < 0.1f) choiceScale = 0.1f;

    NSString *shapeStr = MGShapeName(shape);
    NSString *name = [NSString stringWithFormat:@"static-glass-%@-%@",
                      shapeStr, isMedia ? @"media" : (isDark ? @"dark" : @"light")];

    BOOL applyColorTint = NO;
    CGFloat tr = 0, tg = 0, tb = 0, ta = 0;
    if (tintKind == MGStaticGlassTintColor && tintColor) {
        NSString *capTint = MGCapturedTintName(tintColor, isDark);
        if (capTint) {
            NSString *alt = [NSString stringWithFormat:@"static-glass-%@-%@", shapeStr, capTint];
            if ([self assetNamed:alt]) {
                name = alt;
            }
        }
        if (!capTint && [tintColor respondsToSelector:@selector(getRed:green:blue:alpha:)] &&
            [tintColor getRed:&tr green:&tg blue:&tb alpha:&ta] && ta > 0.01f) {
            applyColorTint = YES;
        }
    }

    MGStaticGlassAsset *asset = [self assetNamed:name];
    if (!asset) return nil;

    CGFloat imageScale = (CGFloat)asset->scale / choiceScale;
    BOOL stretchV = (asset->capInsets.top > 0.0f || asset->capInsets.bottom > 0.0f);
    BOOL stretchH = (asset->capInsets.left > 0.0f || asset->capInsets.right > 0.0f);

    int cutW = 0, cutH = 0;
    if (stretchH && (size.width * imageScale) < (asset->frame.size.width - (CGFloat)asset->scale) - 0.01f) {
        cutW = MAX(2, (int)lroundf((float)(size.width * imageScale)));
    }
    if (stretchV && (size.height * imageScale) < (asset->frame.size.height - (CGFloat)asset->scale) - 0.01f) {
        cutH = MAX(2, (int)lroundf((float)(size.height * imageScale)));
    }

    int tintKey = applyColorTint
        ? (((int)lroundf(tr * 255.0f) << 24) | ((int)lroundf(tg * 255.0f) << 16) |
           ((int)lroundf(tb * 255.0f) << 8) | (int)lroundf(ta * 255.0f))
        : 0;
    NSString *key = [NSString stringWithFormat:@"%@_%d_%d_%d_%d",
                     name, tintKey, (int)lroundf(choiceScale * 1000.0f), cutW, cutH];

    MGStaticGlassCachedEntry *hit = [_images objectForKey:key];
    if (hit) {
        if (outMargins) *outMargins = hit.margins;
        return hit.image;
    }

    int w = asset->width;
    int h = asset->height;
    CGRect frame = asset->frame;
    uint8_t *work = (uint8_t *)malloc(asset->pixelBytes);
    if (!work) return nil;
    memcpy(work, asset->pixels, asset->pixelBytes);

    if (cutW > 0) {
        int nw = 0, nh = 0; CGRect nf = CGRectZero;
        uint8_t *cut = MGCutPixels(work, w, h, frame, NO, cutW, &nw, &nh, &nf);
        free(work);
        if (!cut) return nil;
        work = cut; w = nw; h = nh; frame = nf;
    }
    if (cutH > 0) {
        int nw = 0, nh = 0; CGRect nf = CGRectZero;
        uint8_t *cut = MGCutPixels(work, w, h, frame, YES, cutH, &nw, &nh, &nf);
        free(work);
        if (!cut) return nil;
        work = cut; w = nw; h = nh; frame = nf;
    }
    if (applyColorTint) {
        MGApplyTintToPixels(work, w, h, frame, asset->scale, isDark, tr, tg, tb, ta);
    }

    size_t finalBytes = (size_t)w * (size_t)h * 4u;
    NSData *pixelData = [NSData dataWithBytesNoCopy:work length:finalBytes freeWhenDone:YES];
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((CFDataRef)pixelData);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGImageRef cgImg = CGImageCreate((size_t)w, (size_t)h, 8, 32, (size_t)w * 4u, cs,
                                     (CGBitmapInfo)kCGImageAlphaPremultipliedLast,
                                     provider, NULL, true, kCGRenderingIntentDefault);
    CGColorSpaceRelease(cs);
    CGDataProviderRelease(provider);
    if (!cgImg) return nil;

    UIImage *image = [UIImage imageWithCGImage:cgImg scale:imageScale orientation:UIImageOrientationUp];
    CGImageRelease(cgImg);

    UIEdgeInsets caps = asset->capInsets;
    if (cutW > 0) { caps.left = 0.0f; caps.right = 0.0f; }
    if (cutH > 0) { caps.top = 0.0f; caps.bottom = 0.0f; }
    if (caps.top > 0.0f || caps.left > 0.0f || caps.bottom > 0.0f || caps.right > 0.0f) {
        UIEdgeInsets ptCaps = UIEdgeInsetsMake(caps.top / imageScale, caps.left / imageScale,
                                               caps.bottom / imageScale, caps.right / imageScale);
        if ([image respondsToSelector:@selector(resizableImageWithCapInsets:resizingMode:)]) {
            image = [image resizableImageWithCapInsets:ptCaps resizingMode:UIImageResizingModeStretch];
        } else {
            image = [image resizableImageWithCapInsets:ptCaps];
        }
    }

    UIEdgeInsets margins = UIEdgeInsetsMake(frame.origin.y / imageScale,
                                            frame.origin.x / imageScale,
                                            ((CGFloat)h - CGRectGetMaxY(frame)) / imageScale,
                                            ((CGFloat)w - CGRectGetMaxX(frame)) / imageScale);
    MGStaticGlassCachedEntry *entry = [[[MGStaticGlassCachedEntry alloc] init] autorelease];
    entry.image = image;
    entry.margins = margins;
    [_images setObject:entry forKey:key];
    if (outMargins) *outMargins = margins;
    return image;
}

@end

@implementation MGStaticGlassView

@synthesize contentView = _contentView;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        _imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _imageView.userInteractionEnabled = NO;
        [self addSubview:_imageView];

        _contentView = [[UIView alloc] initWithFrame:self.bounds];
        _contentView.backgroundColor = [UIColor clearColor];
        _contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_contentView];
        _lastRadius = -1.0f;
    }
    return self;
}

- (void)dealloc {
    [_imageView release];
    [_contentView release];
    [_lastTintColor release];
    [super dealloc];
}

- (void)setFrame:(CGRect)frame {
    [super setFrame:frame];
    _contentView.frame = self.bounds;
}

- (void)setBounds:(CGRect)bounds {
    [super setBounds:bounds];
    _contentView.frame = self.bounds;
}

- (void)updateSize:(CGSize)size
      cornerRadius:(CGFloat)cornerRadius
            isDark:(BOOL)isDark
          tintKind:(MGStaticGlassTintKind)tintKind
         tintColor:(UIColor *)tintColor
           animate:(BOOL)animateImageChange {
    _contentView.frame = CGRectMake(0.0f, 0.0f, size.width, size.height);
    if (size.width <= 0.5f || size.height <= 0.5f) {
        _imageView.image = nil;
        return;
    }
    BOOL sameTint = (_lastTintKind == tintKind) &&
                    ((!_lastTintColor && !tintColor) || [_lastTintColor isEqual:tintColor]);
    if (_imageView.image &&
        fabsf((float)(size.width - _lastSize.width)) < 0.25f &&
        fabsf((float)(size.height - _lastSize.height)) < 0.25f &&
        fabsf((float)(cornerRadius - _lastRadius)) < 0.25f &&
        _lastDark == isDark && sameTint) {
        return;
    }
    _lastSize = size;
    _lastRadius = cornerRadius;
    _lastDark = isDark;
    _lastTintKind = tintKind;
    [_lastTintColor release];
    _lastTintColor = [tintColor retain];

    UIEdgeInsets margins = UIEdgeInsetsZero;
    UIImage *img = [[MGStaticGlassImageCache shared] imageForSize:size
                                                     cornerRadius:cornerRadius
                                                           isDark:isDark
                                                         tintKind:tintKind
                                                        tintColor:tintColor
                                                       outMargins:&margins];
    if (_imageView.image != img) {
        if (animateImageChange && _imageView.image != nil && img != nil) {
            CATransition *fade = [CATransition animation];
            fade.type = kCATransitionFade;
            fade.duration = 0.2;
            [_imageView.layer addAnimation:fade forKey:@"contents"];
        }
        _imageView.image = img;
    }
    _imageView.frame = CGRectMake(-margins.left, -margins.top,
                                  size.width + margins.left + margins.right,
                                  size.height + margins.top + margins.bottom);
}

@end
