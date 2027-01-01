#import "MGBubbleCache.h"
#import "MGTheme.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

static UIImage *MGStretchImage(UIImage *img, UIEdgeInsets insets) {
    if ([img respondsToSelector:@selector(resizableImageWithCapInsets:resizingMode:)]) {
        return [img resizableImageWithCapInsets:insets resizingMode:UIImageResizingModeStretch];
    }
    if ([img respondsToSelector:@selector(resizableImageWithCapInsets:)]) {
        return [img resizableImageWithCapInsets:insets];
    }
    return [img stretchableImageWithLeftCapWidth:(NSInteger)insets.left topCapHeight:(NSInteger)insets.top];
}

static UIImage *MGLoadWallpaperPattern(NSString *name) {
    if (!name.length) return nil;
    UIImage *img = [UIImage imageNamed:name];
    if (img) return img;
    NSString *stem = [name stringByDeletingPathExtension];
    NSString *ext = [name pathExtension];
    if (!ext.length) ext = @"png";
    NSString *path = [[NSBundle mainBundle] pathForResource:stem ofType:ext inDirectory:@"Wallpapers"];
    if (path.length) {
        img = [UIImage imageWithContentsOfFile:path];
    }
    return img;
}

static NSString *MGColorKey(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (c && [c respondsToSelector:@selector(getRed:green:blue:alpha:)]) {
        [c getRed:&r green:&g blue:&b alpha:&a];
    } else if (c) {
        const CGFloat *comps = CGColorGetComponents(c.CGColor);
        size_t n = CGColorGetNumberOfComponents(c.CGColor);
        if (n >= 4) { r = comps[0]; g = comps[1]; b = comps[2]; a = comps[3]; }
        else if (n == 2) { r = g = b = comps[0]; a = comps[1]; }
    }
    return [NSString stringWithFormat:@"%02x%02x%02x%02x",
            (unsigned)(r * 255.0f), (unsigned)(g * 255.0f), (unsigned)(b * 255.0f), (unsigned)(a * 255.0f)];
}

@class MGTGVSVGParser;

@interface MGBubbleCache ()
+ (void)ensureInit;
@end

@implementation MGBubbleCache

static NSMutableDictionary *sCache = nil;
static NSUInteger sCacheGen = 0;

enum { MG_GLASS_SLOTS = 12 };
typedef struct {
    NSUInteger gen;
    int radius;
    BOOL isDark;
    BOOL shadow;
    BOOL tinted;
    BOOL darkMedia;
    UIImage *image;
} MGGlassSlot;
static MGGlassSlot sGlassSlots[MG_GLASS_SLOTS];
static NSUInteger sGlassNextVictim = 0;

enum { MG_ARCHIVE_SLOTS = 8 };
typedef struct {
    NSUInteger gen;
    int diameter;
    BOOL pinned;
    BOOL isDark;
    UIImage *image;
} MGArchiveSlot;
static MGArchiveSlot sArchiveSlots[MG_ARCHIVE_SLOTS];
static NSUInteger sArchiveNextVictim = 0;

enum { MG_CARD_SLOTS = 8 };
typedef struct {
    NSUInteger gen;
    BOOL isFirst;
    BOOL isLast;
    BOOL compact;
    UIImage *image;
} MGCardSlot;
static MGCardSlot sCardSlots[MG_CARD_SLOTS];

+ (void)ensureInit {
    if (!sCache) {
        sCache = [[NSMutableDictionary alloc] init];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(invalidate)
                                                     name:MGThemeDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(invalidate)
                                                     name:UIApplicationDidReceiveMemoryWarningNotification
                                                   object:nil];
    }
}

+ (void)invalidate {
    sCacheGen++;
    [sCache removeAllObjects];
    for (int i = 0; i < MG_GLASS_SLOTS; ++i) {
        [sGlassSlots[i].image release];
        sGlassSlots[i].image = nil;
        sGlassSlots[i].gen = 0;
    }
    for (int i = 0; i < MG_ARCHIVE_SLOTS; ++i) {
        [sArchiveSlots[i].image release];
        sArchiveSlots[i].image = nil;
        sArchiveSlots[i].gen = 0;
    }
    for (int i = 0; i < MG_CARD_SLOTS; ++i) {
        [sCardSlots[i].image release];
        sCardSlots[i].image = nil;
        sCardSlots[i].gen = 0;
    }
}

+ (UIImage *)bubbleImageOutgoing:(BOOL)outgoing hasTail:(BOOL)hasTail mergeTop:(BOOL)mergeTop mergeBottom:(BOOL)mergeBottom {
    [self ensureInit];
    MGTheme *th = [MGTheme current];
    CGFloat mainRadius = [MGTheme bubbleCornerRadius];
    if (mainRadius > 18.0f) mainRadius = 18.0f;
    if (mainRadius < 4.0f) mainRadius = 4.0f;
    CGFloat auxRadius = (mainRadius >= 10.0f) ? 8.0f : MAX(4.0f, floorf((float)(mainRadius * 0.5f)));

    static UIImage *sLastBubble[16] = { nil };
    static NSUInteger sLastGen[16] = { 0 };
    static CGFloat sLastRadius[16] = { -1.0f,-1.0f,-1.0f,-1.0f,-1.0f,-1.0f,-1.0f,-1.0f,-1.0f,-1.0f,-1.0f,-1.0f,-1.0f,-1.0f,-1.0f,-1.0f };
    static unsigned sLastAccent[16] = { 0 };
    static BOOL sLastDark[16] = { NO };
    static int sLastKind[16] = { -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1 };
    static NSString *sLastEmoticon[16] = { nil };

    unsigned accent = (unsigned)[MGTheme accentHex];
    NSString *emot = th.activeEmoticon;
    int slot = (outgoing ? 8 : 0) | (hasTail ? 4 : 0) | (mergeTop ? 2 : 0) | (mergeBottom ? 1 : 0);
    if (sLastBubble[slot] && sLastGen[slot] == sCacheGen &&
        sLastRadius[slot] == mainRadius &&
        sLastAccent[slot] == accent && sLastDark[slot] == (BOOL)th.isDark &&
        sLastKind[slot] == (int)th.kind &&
        (sLastEmoticon[slot] == emot || [sLastEmoticon[slot] isEqualToString:emot])) {
        return sLastBubble[slot];
    }

    NSString *key = [NSString stringWithFormat:@"mg_bub_%d_%d_%d_%d_%.1f_%06x_%d_%d_%@",
                     outgoing ? 1 : 0,
                     hasTail ? 1 : 0,
                     mergeTop ? 1 : 0,
                     mergeBottom ? 1 : 0,
                     (double)mainRadius,
                     accent,
                     (unsigned)th.isDark,
                     (int)th.kind,
                     emot ? emot : @""];
    UIImage *cached = [sCache objectForKey:key];
    if (cached) {
        [sLastBubble[slot] release];
        sLastBubble[slot] = [cached retain];
        sLastGen[slot] = sCacheGen;
        sLastRadius[slot] = mainRadius;
        sLastAccent[slot] = accent;
        sLastDark[slot] = (BOOL)th.isDark;
        sLastKind[slot] = (int)th.kind;
        [sLastEmoticon[slot] release];
        sLastEmoticon[slot] = [emot copy];
        return cached;
    }

    BOOL reserveTailLane = (hasTail || mergeTop || mergeBottom);
    CGFloat tailLane = reserveTailLane ? 6.0f : 0.0f;
    CGFloat capCorner = ceilf((float)mainRadius) + 1.0f;
    /* Match Telegram-iOS ChatMessageBubbleImages.swift: tail sweeps outward at
       bottom-outer corner using two ellipses (outer bottom bulge + concave top cutout). */
    CGFloat botCap = hasTail ? MAX(capCorner, 17.0f) : capCorner;
    CGFloat bodyW = MAX(36.0f, capCorner * 2.0f + 2.0f);
    CGFloat bodyH = MAX(36.0f, capCorner + botCap + 2.0f);
    CGFloat totalW = bodyW + tailLane;
    CGFloat totalH = bodyH;

    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    CGFloat strokeW = 1.0f / scale;
    CGFloat inset = strokeW * 0.5f;

    /* Outgoing-normalized radii: left is outer-non-tail side, right is sender/tail side. */
    CGFloat topOuterR = mainRadius;
    CGFloat botOuterR = mainRadius;
    CGFloat topInnerR = mergeTop ? auxRadius : mainRadius;
    CGFloat botInnerR = mergeBottom ? auxRadius : mainRadius;

    CGMutablePathRef rawPath = CGPathCreateMutable();
    CGFloat bx0 = inset;
    CGFloat bx1 = bodyW - inset;
    CGFloat by0 = inset;
    CGFloat by1 = bodyH - inset;

    CGPathMoveToPoint(rawPath, NULL, bx0, by0 + topOuterR);
    CGPathAddArcToPoint(rawPath, NULL, bx0, by0, bx0 + topOuterR, by0, topOuterR);
    CGPathAddLineToPoint(rawPath, NULL, bx1 - topInnerR, by0);
    CGPathAddArcToPoint(rawPath, NULL, bx1, by0, bx1, by0 + topInnerR, topInnerR);

    if (hasTail) {
        /* Exact Telegram-iOS 13.5 tail geometry: right bottom corner features
           a smooth outer bulge with a concave top ellipse cutout blending into bx1. */
        CGFloat tailJoinY = by1 - 17.0f;
        if (tailJoinY < by0 + topInnerR) tailJoinY = by0 + topInnerR;
        CGPathAddLineToPoint(rawPath, NULL, bx1, tailJoinY);
        CGPathAddQuadCurveToPoint(rawPath, NULL, bx1, by1, bx1 + 4.77f, by1);
        CGPathAddCurveToPoint(rawPath, NULL,
                              bx1 + tailLane - inset - 1.5f, by1,
                              bx1 + tailLane - inset, by1,
                              bx1 + tailLane - inset, by1);
        CGPathAddLineToPoint(rawPath, NULL, bx0 + botOuterR, by1);
    } else {
        CGPathAddLineToPoint(rawPath, NULL, bx1, by1 - botInnerR);
        CGPathAddArcToPoint(rawPath, NULL, bx1, by1, bx1 - botInnerR, by1, botInnerR);
        CGPathAddLineToPoint(rawPath, NULL, bx0 + botOuterR, by1);
    }
    CGPathAddArcToPoint(rawPath, NULL, bx0, by1, bx0, by1 - botOuterR, botOuterR);
    CGPathCloseSubpath(rawPath);

    CGPathRef drawPath = rawPath;
    CGPathRef mirroredPath = NULL;
    if (!outgoing) {
        CGAffineTransform xf = CGAffineTransformScale(CGAffineTransformMakeTranslation(totalW, 0.0f), -1.0f, 1.0f);
        mirroredPath = CGPathCreateCopyByTransformingPath(rawPath, &xf);
        if (mirroredPath) drawPath = mirroredPath;
    }

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(totalW, totalH), NO, scale);
    CGContextRef drawCtx = UIGraphicsGetCurrentContext();
    if (drawCtx) {
        CGContextSaveGState(drawCtx);
        CGContextAddPath(drawCtx, drawPath);
        CGContextClip(drawCtx);
        if (outgoing) {
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            NSArray *colors = [NSArray arrayWithObjects:
                (id)th.outgoingBubbleTopColor.CGColor,
                (id)th.outgoingBubbleBottomColor.CGColor,
                nil];
            CGFloat locs[2] = { 0.0f, 1.0f };
            CGGradientRef grad = CGGradientCreateWithColors(cs, (CFArrayRef)colors, locs);
            if (grad) {
                CGContextDrawLinearGradient(drawCtx, grad, CGPointMake(0.0f, 0.0f), CGPointMake(0.0f, totalH), 0);
                CGGradientRelease(grad);
            }
            CGColorSpaceRelease(cs);
        } else {
            [th.incomingBubbleColor setFill];
            CGContextFillRect(drawCtx, CGRectMake(0.0f, 0.0f, totalW, totalH));
        }
        CGContextRestoreGState(drawCtx);

        if (!th.isDark) {
            UIColor *strokeCol = [UIColor colorWithWhite:0.0f alpha:0.16f];
            CGContextSetStrokeColorWithColor(drawCtx, strokeCol.CGColor);
            CGContextSetLineWidth(drawCtx, strokeW);
            CGContextSetLineJoin(drawCtx, kCGLineJoinRound);
            CGContextAddPath(drawCtx, drawPath);
            CGContextStrokePath(drawCtx);
        }
    }

    UIImage *raw = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (mirroredPath) CGPathRelease(mirroredPath);
    CGPathRelease(rawPath);

    UIEdgeInsets capInsets = outgoing
        ? UIEdgeInsetsMake(capCorner, capCorner, botCap, tailLane + capCorner)
        : UIEdgeInsetsMake(capCorner, tailLane + capCorner, botCap, capCorner);
    UIImage *stretched = MGStretchImage(raw, capInsets);
    if (stretched) {
        [sCache setObject:stretched forKey:key];
        [sLastBubble[slot] release];
        sLastBubble[slot] = [stretched retain];
        sLastGen[slot] = sCacheGen;
        sLastRadius[slot] = mainRadius;
        sLastAccent[slot] = accent;
        sLastDark[slot] = (BOOL)th.isDark;
        sLastKind[slot] = (int)th.kind;
        [sLastEmoticon[slot] release];
        sLastEmoticon[slot] = [emot copy];
    }
    return stretched;
}

+ (UIImage *)bubbleImageOutgoing:(BOOL)outgoing hasTail:(BOOL)hasTail {
    return [self bubbleImageOutgoing:outgoing hasTail:hasTail mergeTop:NO mergeBottom:NO];
}

+ (UIImage *)bubbleImageOutgoing:(BOOL)outgoing {
    return [self bubbleImageOutgoing:outgoing hasTail:YES mergeTop:NO mergeBottom:NO];
}

+ (UIImage *)settingsCardImageFirst:(BOOL)isFirst last:(BOOL)isLast compact:(BOOL)compact {
    [self ensureInit];
    int slot = (isFirst ? 4 : 0) | (isLast ? 2 : 0) | (compact ? 1 : 0);
    if (sCardSlots[slot].image && sCardSlots[slot].gen == sCacheGen &&
        sCardSlots[slot].isFirst == (BOOL)isFirst &&
        sCardSlots[slot].isLast == (BOOL)isLast &&
        sCardSlots[slot].compact == (BOOL)compact) {
        return sCardSlots[slot].image;
    }

    NSString *key = [NSString stringWithFormat:@"card_%d_%d_%d", isFirst ? 1 : 0, isLast ? 1 : 0, compact ? 1 : 0];
    UIImage *cached = [sCache objectForKey:key];
    if (cached) {
        [sCardSlots[slot].image release];
        sCardSlots[slot].image = [cached retain];
        sCardSlots[slot].gen = sCacheGen;
        sCardSlots[slot].isFirst = (BOOL)isFirst;
        sCardSlots[slot].isLast = (BOOL)isLast;
        sCardSlots[slot].compact = (BOOL)compact;
        return cached;
    }

    MGTheme *th = [MGTheme current];
    /* Telegram-iOS-master v13.5 inset rounded card (PresentationResourcesItemList.swift:391):
       26pt corner radius on transparent background, clean surface fill, no outer stroke. */
    (void)compact;
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    CGFloat cornerRadius = 26.0f;
    CGFloat sz = 54.0f;
    CGRect bounds = CGRectMake(0.0f, 0.0f, sz, sz);
    UIGraphicsBeginImageContextWithOptions(bounds.size, NO, scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGContextClearRect(ctx, bounds);
        UIRectCorner corners = 0;
        if (isFirst) {
            corners |= (UIRectCornerTopLeft | UIRectCornerTopRight);
        }
        if (isLast) {
            corners |= (UIRectCornerBottomLeft | UIRectCornerBottomRight);
        }
        [th.surfaceColor setFill];
        if (corners != 0) {
            UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:bounds
                                                       byRoundingCorners:corners
                                                             cornerRadii:CGSizeMake(cornerRadius, cornerRadius)];
            CGContextAddPath(ctx, path.CGPath);
            CGContextFillPath(ctx);
        } else {
            CGContextFillRect(ctx, bounds);
        }
    }
    UIImage *raw = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    UIImage *stretched = raw ? MGStretchImage(raw, UIEdgeInsetsMake(26.0f, 26.0f, 26.0f, 26.0f)) : nil;
    if (stretched) {
        [sCache setObject:stretched forKey:key];
        [sCardSlots[slot].image release];
        sCardSlots[slot].image = [stretched retain];
        sCardSlots[slot].gen = sCacheGen;
        sCardSlots[slot].isFirst = (BOOL)isFirst;
        sCardSlots[slot].isLast = (BOOL)isLast;
        sCardSlots[slot].compact = (BOOL)compact;
    }
    return stretched;
}

+ (UIImage *)settingsCardImageFirst:(BOOL)isFirst last:(BOOL)isLast {
    return [self settingsCardImageFirst:isFirst last:isLast compact:([UIScreen mainScreen].bounds.size.width <= 320.0f)];
}

static UIColor *MGShiftBrightness(UIColor *color, CGFloat delta) {
    if (!color) return [UIColor grayColor];
    CGFloat r = 0.0f, g = 0.0f, b = 0.0f, a = 1.0f;
    if ([color respondsToSelector:@selector(getRed:green:blue:alpha:)] &&
        [color getRed:&r green:&g blue:&b alpha:&a]) {
        r = MAX(0.0f, MIN(1.0f, r + delta));
        g = MAX(0.0f, MIN(1.0f, g + delta));
        b = MAX(0.0f, MIN(1.0f, b + delta));
        return [UIColor colorWithRed:r green:g blue:b alpha:a];
    }
    const CGFloat *comps = CGColorGetComponents(color.CGColor);
    size_t n = CGColorGetNumberOfComponents(color.CGColor);
    if (n >= 4) {
        r = MAX(0.0f, MIN(1.0f, comps[0] + delta));
        g = MAX(0.0f, MIN(1.0f, comps[1] + delta));
        b = MAX(0.0f, MIN(1.0f, comps[2] + delta));
        return [UIColor colorWithRed:r green:g blue:b alpha:comps[3]];
    }
    if (n == 2) {
        CGFloat w = MAX(0.0f, MIN(1.0f, comps[0] + delta));
        return [UIColor colorWithWhite:w alpha:comps[1]];
    }
    return color;
}

+ (UIImage *)settingsBadgeIcon:(MGIconKind)kind gradientColors:(NSArray *)colors {
    [self ensureInit];
    NSMutableString *keyBuf = [NSMutableString stringWithFormat:@"sbadge_g_%d", (int)kind];
    for (NSUInteger i = 0; i < colors.count; ++i) {
        [keyBuf appendFormat:@"_%@", MGColorKey([colors objectAtIndex:i])];
    }
    UIImage *cached = [sCache objectForKey:keyBuf];
    if (cached) return cached;

    NSArray *drawColors = colors;
    if (drawColors.count == 0) {
        UIColor *def = [UIColor grayColor];
        drawColors = [NSArray arrayWithObjects:MGShiftBrightness(def, 0.08f), MGShiftBrightness(def, -0.06f), nil];
    } else if (drawColors.count == 1) {
        UIColor *base = [drawColors objectAtIndex:0];
        drawColors = [NSArray arrayWithObjects:MGShiftBrightness(base, 0.08f), MGShiftBrightness(base, -0.06f), nil];
    }

    CGFloat sz = 30.0f;
    CGFloat r = 8.0f;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(sz, sz), NO, [UIScreen mainScreen].scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGRect rect = CGRectMake(0.0f, 0.0f, sz, sz);
        UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:r];
        CGContextSaveGState(ctx);
        [bp addClip];

        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        NSMutableArray *cgColors = [NSMutableArray arrayWithCapacity:drawColors.count];
        for (NSUInteger i = 0; i < drawColors.count; ++i) {
            [cgColors addObject:(id)((UIColor *)[drawColors objectAtIndex:i]).CGColor];
        }
        CGFloat locs3[3] = { 0.0f, 0.5f, 1.0f };
        CGFloat locs2[2] = { 0.0f, 1.0f };
        CGGradientRef grad = NULL;
        if (cgColors.count == 2) {
            grad = CGGradientCreateWithColors(cs, (CFArrayRef)cgColors, locs2);
        } else if (cgColors.count == 3) {
            grad = CGGradientCreateWithColors(cs, (CFArrayRef)cgColors, locs3);
        } else {
            grad = CGGradientCreateWithColors(cs, (CFArrayRef)cgColors, NULL);
        }
        if (grad) {
            CGContextDrawLinearGradient(ctx, grad,
                                        CGPointMake(0.0f, 0.0f),
                                        CGPointMake(sz, sz),
                                        kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
            CGGradientRelease(grad);
        }

        /* Subtle diagonal top-to-bottom sheen matching PresentationResourcesSettings.swift */
        NSArray *sheenColors = [NSArray arrayWithObjects:
            (id)[UIColor colorWithWhite:1.0f alpha:0.20f].CGColor,
            (id)[UIColor colorWithWhite:1.0f alpha:0.00f].CGColor,
            (id)[UIColor colorWithWhite:0.0f alpha:0.08f].CGColor,
            nil];
        CGFloat sheenLocs[3] = { 0.0f, 0.48f, 1.0f };
        CGGradientRef sheenGrad = CGGradientCreateWithColors(cs, (CFArrayRef)sheenColors, sheenLocs);
        if (sheenGrad) {
            CGContextDrawLinearGradient(ctx, sheenGrad,
                                        CGPointMake(0.0f, 0.0f),
                                        CGPointMake(sz * 0.35f, sz),
                                        0);
            CGGradientRelease(sheenGrad);
        }
        CGColorSpaceRelease(cs);

        UIImage *fg = [MGIconCatalog coloredIcon:kind size:18.0f color:[UIColor whiteColor]];
        if (fg) {
            [fg drawInRect:CGRectMake((sz - 18.0f) * 0.5f, (sz - 18.0f) * 0.5f, 18.0f, 18.0f)];
        }
        CGContextRestoreGState(ctx);
    }

    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (out) [sCache setObject:out forKey:keyBuf];
    return out;
}

+ (UIImage *)settingsBadgeIcon:(MGIconKind)kind badgeColor:(UIColor *)badgeColor {
    [self ensureInit];
    UIColor *base = badgeColor ? badgeColor : [UIColor grayColor];
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if ([base respondsToSelector:@selector(getRed:green:blue:alpha:)] && [base getRed:&r green:&g blue:&b alpha:&a]) {
    } else {
        const CGFloat *c = CGColorGetComponents(base.CGColor);
        size_t n = CGColorGetNumberOfComponents(base.CGColor);
        if (n >= 4) { r = c[0]; g = c[1]; b = c[2]; a = c[3]; }
        else if (n == 2) { r = g = b = c[0]; a = c[1]; }
    }
    unsigned rgba = ((unsigned)lroundf((float)(r * 255.0f)) << 24) |
                    ((unsigned)lroundf((float)(g * 255.0f)) << 16) |
                    ((unsigned)lroundf((float)(b * 255.0f)) << 8) |
                    (unsigned)lroundf((float)(a * 255.0f));
    enum { MG_SBADGE_SLOTS = 32 };
    static struct {
        NSUInteger gen;
        int kind;
        unsigned rgba;
        UIImage *image;
    } sBadgeFast[MG_SBADGE_SLOTS];
    static unsigned sBadgeVictim = 0;

    for (int i = 0; i < MG_SBADGE_SLOTS; ++i) {
        if (sBadgeFast[i].image && sBadgeFast[i].gen == sCacheGen &&
            sBadgeFast[i].kind == (int)kind && sBadgeFast[i].rgba == rgba) {
            return sBadgeFast[i].image;
        }
    }
    UIImage *img = [self settingsBadgeIcon:kind
                            gradientColors:[NSArray arrayWithObjects:
                                            MGShiftBrightness(base, 0.08f),
                                            MGShiftBrightness(base, -0.06f),
                                            nil]];
    if (img) {
        int dst = -1;
        for (int i = 0; i < MG_SBADGE_SLOTS; ++i) {
            if (!sBadgeFast[i].image || sBadgeFast[i].gen != sCacheGen) { dst = i; break; }
        }
        if (dst < 0) dst = (int)(sBadgeVictim++ % MG_SBADGE_SLOTS);
        [sBadgeFast[dst].image release];
        sBadgeFast[dst].image = [img retain];
        sBadgeFast[dst].gen = sCacheGen;
        sBadgeFast[dst].kind = (int)kind;
        sBadgeFast[dst].rgba = rgba;
    }
    return img;
}

+ (UIImage *)archiveAvatarImagePinned:(BOOL)pinned diameter:(CGFloat)diameter {
    [self ensureInit];
    CGFloat d = diameter > 1.0f ? floorf(diameter) : 56.0f;
    int di = (int)d;
    MGTheme *th = [MGTheme current];
    BOOL dark = th.isDark ? YES : NO;
    BOOL pinB = pinned ? YES : NO;

    for (int i = 0; i < MG_ARCHIVE_SLOTS; ++i) {
        if (sArchiveSlots[i].image && sArchiveSlots[i].gen == sCacheGen &&
            sArchiveSlots[i].diameter == di &&
            sArchiveSlots[i].pinned == pinB &&
            sArchiveSlots[i].isDark == dark) {
            return sArchiveSlots[i].image;
        }
    }

    NSString *key = [NSString stringWithFormat:@"archive_av_%d_%d_%.0f", pinned ? 1 : 0, dark ? 1 : 0, (double)d];
    UIImage *cached = [sCache objectForKey:key];
    if (cached) {
        int dst = -1;
        for (int i = 0; i < MG_ARCHIVE_SLOTS; ++i) {
            if (!sArchiveSlots[i].image || sArchiveSlots[i].gen != sCacheGen) { dst = i; break; }
        }
        if (dst < 0) dst = (int)(sArchiveNextVictim++ % MG_ARCHIVE_SLOTS);
        [sArchiveSlots[dst].image release];
        sArchiveSlots[dst].image = [cached retain];
        sArchiveSlots[dst].gen = sCacheGen;
        sArchiveSlots[dst].diameter = di;
        sArchiveSlots[dst].pinned = pinB;
        sArchiveSlots[dst].isDark = dark;
        return cached;
    }

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(d, d), NO, [UIScreen mainScreen].scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGRect rect = CGRectMake(0.0f, 0.0f, d, d);
        CGContextSaveGState(ctx);
        [[UIBezierPath bezierPathWithOvalInRect:rect] addClip];

        if (pinned) {
            UIColor *top = [UIColor colorWithRed:0x72 / 255.0f green:0xD5 / 255.0f blue:0xFD / 255.0f alpha:1.0f];
            UIColor *bot = [UIColor colorWithRed:0x2A / 255.0f green:0x9E / 255.0f blue:0xF1 / 255.0f alpha:1.0f];
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            NSArray *cols = [NSArray arrayWithObjects:(id)top.CGColor, (id)bot.CGColor, nil];
            CGFloat locs[2] = { 0.0f, 1.0f };
            CGGradientRef grad = CGGradientCreateWithColors(cs, (CFArrayRef)cols, locs);
            if (grad) {
                CGContextDrawLinearGradient(ctx, grad, CGPointMake(0.0f, 0.0f), CGPointMake(0.0f, d), 0);
                CGGradientRelease(grad);
            }
            CGColorSpaceRelease(cs);
        } else if (dark) {
            UIColor *fill = [UIColor colorWithRed:0x66 / 255.0f green:0x66 / 255.0f blue:0x66 / 255.0f alpha:1.0f];
            [fill setFill];
            CGContextFillRect(ctx, rect);
        } else {
            UIColor *top = [UIColor colorWithRed:0xDE / 255.0f green:0xDE / 255.0f blue:0xE5 / 255.0f alpha:1.0f];
            UIColor *bot = [UIColor colorWithRed:0xC5 / 255.0f green:0xC6 / 255.0f blue:0xCC / 255.0f alpha:1.0f];
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            NSArray *cols = [NSArray arrayWithObjects:(id)top.CGColor, (id)bot.CGColor, nil];
            CGFloat locs[2] = { 0.0f, 1.0f };
            CGGradientRef grad = CGGradientCreateWithColors(cs, (CFArrayRef)cols, locs);
            if (grad) {
                CGContextDrawLinearGradient(ctx, grad, CGPointMake(0.0f, 0.0f), CGPointMake(0.0f, d), 0);
                CGGradientRelease(grad);
            }
            CGColorSpaceRelease(cs);
        }

        CGFloat iconSize = floorf(d * 0.44f);
        if (iconSize < 14.0f) iconSize = 14.0f;
        UIImage *fg = [MGIconCatalog coloredIcon:MGIconArchive size:iconSize color:[UIColor whiteColor]];
        if (fg) {
            [fg drawInRect:CGRectMake((d - iconSize) * 0.5f, (d - iconSize) * 0.5f, iconSize, iconSize)];
        }
        CGContextRestoreGState(ctx);
    }

    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (out) {
        [sCache setObject:out forKey:key];
        int dst = -1;
        for (int i = 0; i < MG_ARCHIVE_SLOTS; ++i) {
            if (!sArchiveSlots[i].image || sArchiveSlots[i].gen != sCacheGen) { dst = i; break; }
        }
        if (dst < 0) dst = (int)(sArchiveNextVictim++ % MG_ARCHIVE_SLOTS);
        [sArchiveSlots[dst].image release];
        sArchiveSlots[dst].image = [out retain];
        sArchiveSlots[dst].gen = sCacheGen;
        sArchiveSlots[dst].diameter = di;
        sArchiveSlots[dst].pinned = pinB;
        sArchiveSlots[dst].isDark = dark;
    }
    return out;
}

+ (UIImage *)glassCapsuleImageCornerRadius:(CGFloat)radius withShadow:(BOOL)withShadow {
    return [self glassCapsuleImageCornerRadius:radius withShadow:withShadow tinted:NO darkMedia:NO];
}

+ (UIImage *)glassCapsuleImageCornerRadius:(CGFloat)radius withShadow:(BOOL)withShadow tinted:(BOOL)tinted {
    return [self glassCapsuleImageCornerRadius:radius withShadow:withShadow tinted:tinted darkMedia:NO];
}

+ (UIImage *)glassCapsuleImageCornerRadius:(CGFloat)radius withShadow:(BOOL)withShadow tinted:(BOOL)tinted darkMedia:(BOOL)darkMedia {
    [self ensureInit];
    MGTheme *th = [MGTheme current];
    CGFloat r = MAX(0.0f, MIN(44.0f, floorf(radius)));
    int ri = (int)r;
    BOOL thDark = th.isDark ? YES : NO;
    BOOL shB = withShadow ? YES : NO;
    BOOL tiB = tinted ? YES : NO;
    BOOL dmB = darkMedia ? YES : NO;

    unsigned startSlot = ((unsigned)ri * 7u ^ ((unsigned)thDark << 3) ^ ((unsigned)shB << 2) ^ ((unsigned)tiB << 1) ^ (unsigned)dmB) % MG_GLASS_SLOTS;
    for (int k = 0; k < MG_GLASS_SLOTS; ++k) {
        int i = (int)((startSlot + (unsigned)k) % MG_GLASS_SLOTS);
        if (sGlassSlots[i].image && sGlassSlots[i].gen == sCacheGen &&
            sGlassSlots[i].radius == ri &&
            sGlassSlots[i].isDark == thDark &&
            sGlassSlots[i].shadow == shB &&
            sGlassSlots[i].tinted == tiB &&
            sGlassSlots[i].darkMedia == dmB) {
            return sGlassSlots[i].image;
        }
    }

    BOOL useDark = dmB || thDark;
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    CGFloat hair = 1.0f / scale;

    NSString *key = [NSString stringWithFormat:@"glass5_%.0f_%d_%d_%d_%d_%.0f",
                     (double)r, thDark ? 1 : 0, shB ? 1 : 0, tiB ? 1 : 0, dmB ? 1 : 0, (double)scale];
    UIImage *cached = [sCache objectForKey:key];
    if (cached) {
        int dst = -1;
        for (int k = 0; k < MG_GLASS_SLOTS; ++k) {
            int i = (int)((startSlot + (unsigned)k) % MG_GLASS_SLOTS);
            if (!sGlassSlots[i].image || sGlassSlots[i].gen != sCacheGen) { dst = i; break; }
        }
        if (dst < 0) dst = (int)(sGlassNextVictim++ % MG_GLASS_SLOTS);
        [sGlassSlots[dst].image release];
        sGlassSlots[dst].image = [cached retain];
        sGlassSlots[dst].gen = sCacheGen;
        sGlassSlots[dst].radius = ri;
        sGlassSlots[dst].isDark = thDark;
        sGlassSlots[dst].shadow = shB;
        sGlassSlots[dst].tinted = tiB;
        sGlassSlots[dst].darkMedia = dmB;
        return cached;
    }

    /* Baked 9-slice geometry:
       - 10pt transparent gutter holds the 5pt-blur / 2pt-offset drop shadow
       - pill box is 2r x 2r with only a 4pt stretchable center in both axes,
         so the rounded ends stay pixel-exact at 1x / 2x / 3x. */
    CGFloat pad = shB ? 10.0f : 0.0f;
    CGFloat minSpan = (r > 0.5f) ? (r * 2.0f + 4.0f) : 24.0f;
    CGFloat innerW = MAX(24.0f, minSpan);
    CGFloat innerH = MAX(24.0f, minSpan);
    CGFloat totalW = innerW + pad * 2.0f;
    CGFloat totalH = innerH + pad * 2.0f;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(totalW, totalH), NO, scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) {
        UIGraphicsEndImageContext();
        return nil;
    }
    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);

    CGRect box = CGRectMake(pad, pad, innerW, innerH);
    UIBezierPath *bp = (r > 0.5f)
        ? [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:r]
        : [UIBezierPath bezierPathWithRect:box];

    if (shB) {
        /* Cast the soft drop shadow ONLY outside the pill (even-odd clip excludes
           the interior), so the translucent glass is never muddied by a dark
           shadow caster sitting underneath it — clean frosted glass, zero halo. */
        CGContextSaveGState(ctx);
        CGContextAddRect(ctx, CGRectMake(-4.0f, -4.0f, totalW + 8.0f, totalH + 8.0f));
        CGContextAddPath(ctx, bp.CGPath);
        CGContextEOClip(ctx);
        UIColor *shadowCol = [UIColor colorWithWhite:0.0f alpha:(useDark ? 0.34f : 0.10f)];
        CGContextSetShadowWithColor(ctx, CGSizeMake(0.0f, 2.0f), 5.0f, shadowCol.CGColor);
        CGContextSetRGBFillColor(ctx, 0.0f, 0.0f, 0.0f, 1.0f);
        CGContextAddPath(ctx, bp.CGPath);
        CGContextFillPath(ctx);
        CGContextRestoreGState(ctx);
    }

    /* Glass palette:
       - Light: crisp translucent frosted white (never chalky / grey / muddy)
       - Dark: sleek translucent graphite #1F1F22 -> #161618
       - Dark media: deep smoke glass that stays readable over photos/video */
    UIColor *top, *mid, *bot, *borderCol, *specCol;
    if (dmB) {
        if (tiB) {
            top = [UIColor colorWithRed:0.15f green:0.15f blue:0.17f alpha:0.80f];
            mid = [UIColor colorWithRed:0.09f green:0.09f blue:0.11f alpha:0.74f];
            bot = [UIColor colorWithRed:0.06f green:0.06f blue:0.08f alpha:0.80f];
        } else {
            top = [UIColor colorWithRed:0.14f green:0.14f blue:0.16f alpha:0.66f];
            mid = [UIColor colorWithRed:0.09f green:0.09f blue:0.11f alpha:0.58f];
            bot = [UIColor colorWithRed:0.06f green:0.06f blue:0.08f alpha:0.66f];
        }
        borderCol = [UIColor colorWithWhite:1.0f alpha:0.20f];
        specCol = [UIColor colorWithWhite:1.0f alpha:0.24f];
    } else if (thDark) {
        if (tiB) {
            top = [UIColor colorWithRed:0x1F / 255.0f green:0x1F / 255.0f blue:0x22 / 255.0f alpha:0.94f];
            mid = [UIColor colorWithRed:0x1B / 255.0f green:0x1B / 255.0f blue:0x1E / 255.0f alpha:0.90f];
            bot = [UIColor colorWithRed:0x16 / 255.0f green:0x16 / 255.0f blue:0x18 / 255.0f alpha:0.90f];
        } else {
            top = [UIColor colorWithRed:0x1F / 255.0f green:0x1F / 255.0f blue:0x22 / 255.0f alpha:0.88f];
            mid = [UIColor colorWithRed:0x1B / 255.0f green:0x1B / 255.0f blue:0x1E / 255.0f alpha:0.84f];
            bot = [UIColor colorWithRed:0x16 / 255.0f green:0x16 / 255.0f blue:0x18 / 255.0f alpha:0.84f];
        }
        borderCol = [UIColor colorWithWhite:1.0f alpha:0.16f];
        specCol = [UIColor colorWithWhite:1.0f alpha:0.22f];
    } else {
        if (tiB) {
            top = [UIColor colorWithRed:1.00f green:1.00f blue:1.00f alpha:0.97f];
            mid = [UIColor colorWithRed:0.97f green:0.97f blue:0.99f alpha:0.93f];
            bot = [UIColor colorWithRed:0.96f green:0.96f blue:0.98f alpha:0.95f];
        } else {
            top = [UIColor colorWithRed:1.00f green:1.00f blue:1.00f alpha:0.92f];
            mid = [UIColor colorWithRed:0.965f green:0.965f blue:0.98f alpha:0.82f];
            bot = [UIColor colorWithRed:0.965f green:0.965f blue:0.98f alpha:0.86f];
        }
        borderCol = [UIColor colorWithWhite:0.0f alpha:0.10f];
        specCol = [UIColor colorWithWhite:1.0f alpha:0.90f];
    }

    /* Translucent glass base gradient */
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, bp.CGPath);
    CGContextClip(ctx);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    NSArray *cols = [NSArray arrayWithObjects:(id)top.CGColor, (id)mid.CGColor, (id)bot.CGColor, nil];
    CGFloat locs[3] = { 0.0f, 0.5f, 1.0f };
    CGGradientRef grad = CGGradientCreateWithColors(cs, (CFArrayRef)cols, locs);
    if (grad) {
        CGContextDrawLinearGradient(ctx, grad,
                                    CGPointMake(0.0f, box.origin.y),
                                    CGPointMake(0.0f, box.origin.y + box.size.height),
                                    0);
        CGGradientRelease(grad);
    }
    CGColorSpaceRelease(cs);
    CGContextRestoreGState(ctx);

    /* Soft inner top specular line: bright across the top rim and fading down
       the curved sides (Telegram Liquid Glass highlight, never a chalky fill). */
    CGFloat specW = MAX(hair, 1.0f);
    CGFloat specInset = specW * 0.5f + hair;
    CGRect specBox = CGRectInset(box, specInset, specInset);
    if (specBox.size.width > 0.0f && specBox.size.height > 0.0f) {
        CGFloat specR = MAX(0.0f, r - specInset);
        UIBezierPath *specPath = (r > 0.5f)
            ? [UIBezierPath bezierPathWithRoundedRect:specBox cornerRadius:specR]
            : [UIBezierPath bezierPathWithRect:specBox];
        CGContextSaveGState(ctx);
        CGContextAddPath(ctx, specPath.CGPath);
        CGContextSetLineWidth(ctx, specW);
        CGContextReplacePathWithStrokedPath(ctx);
        CGContextClip(ctx);
        CGFloat specEndY = box.origin.y + MIN(box.size.height * 0.5f, MAX(10.0f, r * 0.95f));
        UIColor *specClear = [specCol colorWithAlphaComponent:0.0f];
        CGColorSpaceRef scs = CGColorSpaceCreateDeviceRGB();
        NSArray *sCols = [NSArray arrayWithObjects:(id)specCol.CGColor, (id)specClear.CGColor, nil];
        CGFloat sLocs[2] = { 0.0f, 1.0f };
        CGGradientRef sGrad = CGGradientCreateWithColors(scs, (CFArrayRef)sCols, sLocs);
        if (sGrad) {
            CGContextDrawLinearGradient(ctx, sGrad,
                                        CGPointMake(0.0f, box.origin.y),
                                        CGPointMake(0.0f, specEndY),
                                        0);
            CGGradientRelease(sGrad);
        }
        CGColorSpaceRelease(scs);
        CGContextRestoreGState(ctx);
    }

    /* Crisp 1-pixel hairline border */
    CGFloat borderInset = hair * 0.5f;
    CGRect borderBox = CGRectInset(box, borderInset, borderInset);
    CGFloat borderR = MAX(0.0f, r - borderInset);
    UIBezierPath *borderPath = (r > 0.5f)
        ? [UIBezierPath bezierPathWithRoundedRect:borderBox cornerRadius:borderR]
        : [UIBezierPath bezierPathWithRect:borderBox];
    CGContextSaveGState(ctx);
    CGContextSetStrokeColorWithColor(ctx, borderCol.CGColor);
    CGContextSetLineWidth(ctx, hair);
    CGContextAddPath(ctx, borderPath.CGPath);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);

    UIImage *raw = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    CGFloat cap = pad + MAX(r, 1.0f);
    UIImage *stretched = MGStretchImage(raw, UIEdgeInsetsMake(cap, cap, cap, cap));
    if (stretched) {
        [sCache setObject:stretched forKey:key];
        int dst = -1;
        for (int k = 0; k < MG_GLASS_SLOTS; ++k) {
            int i = (int)((startSlot + (unsigned)k) % MG_GLASS_SLOTS);
            if (!sGlassSlots[i].image || sGlassSlots[i].gen != sCacheGen) { dst = i; break; }
        }
        if (dst < 0) dst = (int)(sGlassNextVictim++ % MG_GLASS_SLOTS);
        [sGlassSlots[dst].image release];
        sGlassSlots[dst].image = [stretched retain];
        sGlassSlots[dst].gen = sCacheGen;
        sGlassSlots[dst].radius = ri;
        sGlassSlots[dst].isDark = thDark;
        sGlassSlots[dst].shadow = shB;
        sGlassSlots[dst].tinted = tiB;
        sGlassSlots[dst].darkMedia = dmB;
    }
    return stretched;
}

+ (UIImage *)pillBadgeImageWithColor:(UIColor *)color height:(CGFloat)height {
    [self ensureInit];
    if (!color) color = [UIColor grayColor];
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;

    /* Snap the pill height to an even number of device pixels so the circular
       ends have an exact integer pixel radius on @1x/@2x/@3x. */
    int pxH = (int)lroundf((float)(MAX(4.0f, height) * scale));
    if (pxH < 4) pxH = 4;
    if (pxH & 1) pxH += 1;
    CGFloat h = (CGFloat)pxH / scale;
    CGFloat r = h * 0.5f;
    CGFloat midW = ((scale >= 3.0f) ? 6.0f : 4.0f) / scale;
    CGFloat w = h + midW;

    NSString *key = [NSString stringWithFormat:@"pill2_%@_%dpx_%d", MGColorKey(color), pxH, (int)lroundf((float)(scale * 100.0f))];
    UIImage *cached = [sCache objectForKey:key];
    if (cached) return cached;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(w, h), NO, scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) {
        UIGraphicsEndImageContext();
        return nil;
    }
    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);
    UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.0f, 0.0f, w, h) cornerRadius:r];
    [color setFill];
    [bp fill];
    UIImage *raw = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    /* Horizontal caps contain the exact semicircular ends (1:1), only the solid
       center and the straight edge stripes stretch. Vertical caps are 1px so a
       shorter/taller destination scales the ends smoothly without any waist. */
    UIEdgeInsets caps = UIEdgeInsetsMake(1.0f / scale, r, 1.0f / scale, r);
    UIImage *stretched = MGStretchImage(raw, caps);
    if (stretched) [sCache setObject:stretched forKey:key];
    return stretched;
}

+ (UIImage *)pillBadgeImageWithColor:(UIColor *)color {
    return [self pillBadgeImageWithColor:color height:22.0f];
}

/* Exact official Telegram SoftwareGradientBackground 4-color swirl mesh generator */
static UIImage *MGGenerateTelegramSwirlGradient(const uint32_t hexColors[4]) {
    enum { GW = 96, GH = 144 };
    static float *sSwirlX = NULL;
    static float *sSwirlY = NULL;
    if (!sSwirlX || !sSwirlY) {
        sSwirlX = (float *)malloc((size_t)(GW * GH) * sizeof(float));
        sSwirlY = (float *)malloc((size_t)(GW * GH) * sizeof(float));
        for (int y = 0; y < GH; ++y) {
            float dy = ((float)y / (float)GH) - 0.5f;
            float dy2 = dy * dy;
            for (int x = 0; x < GW; ++x) {
                float dx = ((float)x / (float)GW) - 0.5f;
                float dist = sqrtf(dx * dx + dy2);
                float sf = 0.35f * dist;
                float theta = sf * sf * 0.8f * 8.0f;
                float st = sinf(theta);
                float ct = cosf(theta);
                float sx = 0.5f + dx * ct - dy * st;
                float sy = 0.5f + dx * st + dy * ct;
                if (sx < 0.0f) sx = 0.0f; else if (sx > 1.0f) sx = 1.0f;
                if (sy < 0.0f) sy = 0.0f; else if (sy > 1.0f) sy = 1.0f;
                sSwirlX[y * GW + x] = sx;
                sSwirlY[y * GW + x] = sy;
            }
        }
    }

    static const float posX[4] = { 0.80f, 0.35f, 0.20f, 0.65f };
    static const float posY[4] = { 0.90f, 0.75f, 0.10f, 0.25f };
    float cr[4], cg[4], cb[4];
    for (int i = 0; i < 4; ++i) {
        cr[i] = (float)((hexColors[i] >> 16) & 0xff) / 255.0f;
        cg[i] = (float)((hexColors[i] >> 8) & 0xff) / 255.0f;
        cb[i] = (float)(hexColors[i] & 0xff) / 255.0f;
    }

    uint8_t *rgba = (uint8_t *)malloc((size_t)(GW * GH * 4));
    if (!rgba) return nil;
    for (int y = 0; y < GH; ++y) {
        for (int x = 0; x < GW; ++x) {
            float px = sSwirlX[y * GW + x];
            float py = sSwirlY[y * GW + x];
            float dsum = 0.0f, r = 0.0f, g = 0.0f, b = 0.0f;
            for (int i = 0; i < 4; ++i) {
                float dx = px - posX[i];
                float dy = py - posY[i];
                float d = 0.92f - sqrtf(dx * dx + dy * dy);
                if (d < 0.0f) d = 0.0f;
                d = d * d * d;
                dsum += d;
                r += d * cr[i];
                g += d * cg[i];
                b += d * cb[i];
            }
            if (dsum < 0.00001f) dsum = 0.00001f;
            float inv = 255.0f / dsum;
            float fr = r * inv; if (fr > 255.0f) fr = 255.0f;
            float fg = g * inv; if (fg > 255.0f) fg = 255.0f;
            float fb = b * inv; if (fb > 255.0f) fb = 255.0f;
            uint8_t *p = rgba + (y * GW + x) * 4;
            p[0] = (uint8_t)fr;
            p[1] = (uint8_t)fg;
            p[2] = (uint8_t)fb;
            p[3] = 255u;
        }
    }

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef bmp = CGBitmapContextCreate(rgba, GW, GH, 8, GW * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    CGImageRef outCg = bmp ? CGBitmapContextCreateImage(bmp) : NULL;
    if (bmp) CGContextRelease(bmp);
    free(rgba);
    if (!outCg) return nil;
    UIImage *img = [UIImage imageWithCGImage:outCg];
    CGImageRelease(outCg);
    return img;
}

@end

/* Compact gzip + SVG path/shape rasterizer for Telegram .tgv pattern documents */
static NSData *MGGunzipData(NSData *gzData) {
    if (!gzData.length) return nil;
    const uint8_t *b = (const uint8_t *)gzData.bytes;
    if (gzData.length >= 2 && b[0] != 0x1F && b[1] != 0x8B) {
        /* Already plain XML SVG */
        return gzData;
    }
    z_stream zs;
    memset(&zs, 0, sizeof(zs));
    zs.next_in = (Bytef *)gzData.bytes;
    zs.avail_in = (uInt)gzData.length;
    if (inflateInit2(&zs, 16 + MAX_WBITS) != Z_OK) return nil;

    NSMutableData *out = [NSMutableData dataWithCapacity:gzData.length * 4u];
    uint8_t buf[16384];
    int status = Z_OK;
    do {
        zs.next_out = buf;
        zs.avail_out = sizeof(buf);
        status = inflate(&zs, 0);
        size_t have = sizeof(buf) - zs.avail_out;
        if (have > 0) [out appendBytes:buf length:have];
    } while (status == Z_OK);
    inflateEnd(&zs);
    if (status != Z_STREAM_END && out.length == 0) return nil;
    return out;
}

static inline void MGSkipSVGWS(const char **p) {
    while (**p && (**p == ' ' || **p == '\t' || **p == '\r' || **p == '\n' || **p == ',')) (*p)++;
}

static inline int MGReadSVGFloat(const char **p, CGFloat *outV) {
    MGSkipSVGWS(p);
    if (!**p) return 0;
    char *end = NULL;
    double v = strtod(*p, &end);
    if (end == *p) return 0;
    *p = end;
    *outV = (CGFloat)v;
    return 1;
}

static inline int MGReadSVGFlag(const char **p, int *outF) {
    MGSkipSVGWS(p);
    if (**p == '0' || **p == '1') {
        *outF = (**p - '0');
        (*p)++;
        return 1;
    }
    return 0;
}

static CGPathRef MGCreateCGPathFromSVGD(const char *d) {
    if (!d || !*d) return NULL;
    CGMutablePathRef path = CGPathCreateMutable();
    const char *p = d;
    char cmd = 0;
    CGFloat cx = 0, cy = 0, sx = 0, sy = 0;
    CGFloat prevQx = 0, prevQy = 0, prevCx = 0, prevCy = 0;
    char prevCmd = 0;

    while (*p) {
        MGSkipSVGWS(&p);
        if (!*p) break;
        if ((*p >= 'A' && *p <= 'Z') || (*p >= 'a' && *p <= 'z')) {
            cmd = *p++;
        } else if (!cmd) {
            break;
        }
        BOOL rel = (cmd >= 'a' && cmd <= 'z');
        char ucmd = rel ? (char)(cmd - 'a' + 'A') : cmd;

        if (ucmd == 'Z') {
            CGPathCloseSubpath(path);
            cx = sx; cy = sy;
            prevCmd = ucmd;
            cmd = 0;
            continue;
        }
        if (ucmd == 'M') {
            CGFloat x, y;
            if (!MGReadSVGFloat(&p, &x) || !MGReadSVGFloat(&p, &y)) break;
            if (rel) { x += cx; y += cy; }
            CGPathMoveToPoint(path, NULL, x, y);
            cx = sx = x; cy = sy = y;
            prevCmd = ucmd;
            cmd = rel ? 'l' : 'L';
            continue;
        }
        if (ucmd == 'L') {
            CGFloat x, y;
            if (!MGReadSVGFloat(&p, &x) || !MGReadSVGFloat(&p, &y)) break;
            if (rel) { x += cx; y += cy; }
            CGPathAddLineToPoint(path, NULL, x, y);
            cx = x; cy = y;
            prevCmd = ucmd;
            continue;
        }
        if (ucmd == 'H') {
            CGFloat x;
            if (!MGReadSVGFloat(&p, &x)) break;
            if (rel) x += cx;
            CGPathAddLineToPoint(path, NULL, x, cy);
            cx = x;
            prevCmd = ucmd;
            continue;
        }
        if (ucmd == 'V') {
            CGFloat y;
            if (!MGReadSVGFloat(&p, &y)) break;
            if (rel) y += cy;
            CGPathAddLineToPoint(path, NULL, cx, y);
            cy = y;
            prevCmd = ucmd;
            continue;
        }
        if (ucmd == 'C') {
            CGFloat x1, y1, x2, y2, x, y;
            if (!MGReadSVGFloat(&p, &x1) || !MGReadSVGFloat(&p, &y1) ||
                !MGReadSVGFloat(&p, &x2) || !MGReadSVGFloat(&p, &y2) ||
                !MGReadSVGFloat(&p, &x) || !MGReadSVGFloat(&p, &y)) break;
            if (rel) { x1 += cx; y1 += cy; x2 += cx; y2 += cy; x += cx; y += cy; }
            CGPathAddCurveToPoint(path, NULL, x1, y1, x2, y2, x, y);
            prevCx = x2; prevCy = y2;
            cx = x; cy = y;
            prevCmd = ucmd;
            continue;
        }
        if (ucmd == 'S') {
            CGFloat x2, y2, x, y;
            if (!MGReadSVGFloat(&p, &x2) || !MGReadSVGFloat(&p, &y2) ||
                !MGReadSVGFloat(&p, &x) || !MGReadSVGFloat(&p, &y)) break;
            if (rel) { x2 += cx; y2 += cy; x += cx; y += cy; }
            CGFloat x1 = (prevCmd == 'C' || prevCmd == 'S') ? (2.0f * cx - prevCx) : cx;
            CGFloat y1 = (prevCmd == 'C' || prevCmd == 'S') ? (2.0f * cy - prevCy) : cy;
            CGPathAddCurveToPoint(path, NULL, x1, y1, x2, y2, x, y);
            prevCx = x2; prevCy = y2;
            cx = x; cy = y;
            prevCmd = ucmd;
            continue;
        }
        if (ucmd == 'Q') {
            CGFloat x1, y1, x, y;
            if (!MGReadSVGFloat(&p, &x1) || !MGReadSVGFloat(&p, &y1) ||
                !MGReadSVGFloat(&p, &x) || !MGReadSVGFloat(&p, &y)) break;
            if (rel) { x1 += cx; y1 += cy; x += cx; y += cy; }
            CGPathAddQuadCurveToPoint(path, NULL, x1, y1, x, y);
            prevQx = x1; prevQy = y1;
            cx = x; cy = y;
            prevCmd = ucmd;
            continue;
        }
        if (ucmd == 'T') {
            CGFloat x, y;
            if (!MGReadSVGFloat(&p, &x) || !MGReadSVGFloat(&p, &y)) break;
            if (rel) { x += cx; y += cy; }
            CGFloat x1 = (prevCmd == 'Q' || prevCmd == 'T') ? (2.0f * cx - prevQx) : cx;
            CGFloat y1 = (prevCmd == 'Q' || prevCmd == 'T') ? (2.0f * cy - prevQy) : cy;
            CGPathAddQuadCurveToPoint(path, NULL, x1, y1, x, y);
            prevQx = x1; prevQy = y1;
            cx = x; cy = y;
            prevCmd = ucmd;
            continue;
        }
        if (ucmd == 'A') {
            CGFloat rx, ry, rot, x, y;
            int la = 0, sw = 0;
            if (!MGReadSVGFloat(&p, &rx) || !MGReadSVGFloat(&p, &ry) || !MGReadSVGFloat(&p, &rot) ||
                !MGReadSVGFlag(&p, &la) || !MGReadSVGFlag(&p, &sw) ||
                !MGReadSVGFloat(&p, &x) || !MGReadSVGFloat(&p, &y)) break;
            (void)rx; (void)ry; (void)rot; (void)la; (void)sw;
            if (rel) { x += cx; y += cy; }
            CGPathAddLineToPoint(path, NULL, x, y);
            cx = x; cy = y;
            prevCmd = ucmd;
            continue;
        }
        break;
    }
    return path;
}

@interface MGTGVSVGParser : NSObject <NSXMLParserDelegate> {
    CGContextRef _ctx;
    CGSize _targetSize;
    BOOL _didSetScale;
    BOOL _inStyle;
    NSMutableString *_styleBuf;
    NSMutableDictionary *_classStyles;
}
- (id)initWithContext:(CGContextRef)ctx targetSize:(CGSize)size;
@end

@implementation MGTGVSVGParser

- (id)initWithContext:(CGContextRef)ctx targetSize:(CGSize)size {
    self = [super init];
    if (self) {
        _ctx = ctx;
        _targetSize = size;
        _styleBuf = [[NSMutableString alloc] init];
        _classStyles = [[NSMutableDictionary alloc] init];
    }
    return self;
}

- (void)dealloc {
    [_styleBuf release];
    [_classStyles release];
    [super dealloc];
}

- (void)parseCSS:(NSString *)css {
    NSScanner *sc = [NSScanner scannerWithString:css];
    while (![sc isAtEnd]) {
        [sc scanUpToString:@"." intoString:NULL];
        if ([sc isAtEnd]) break;
        [sc scanString:@"." intoString:NULL];
        NSString *clsName = nil;
        [sc scanUpToString:@"{" intoString:&clsName];
        if (![sc scanString:@"{" intoString:NULL]) break;
        NSString *body = nil;
        [sc scanUpToString:@"}" intoString:&body];
        [sc scanString:@"}" intoString:NULL];
        if (clsName.length && body.length) {
            NSString *trim = [clsName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            [_classStyles setObject:[body lowercaseString] forKey:trim];
        }
    }
}

- (void)styleForAttrs:(NSDictionary *)attrs fill:(BOOL *)outFill stroke:(BOOL *)outStroke strokeWidth:(CGFloat *)outSW {
    BOOL doFill = YES;
    BOOL doStroke = NO;
    CGFloat sw = 2.0f;

    NSString *cls = [attrs objectForKey:@"class"];
    NSString *css = cls.length ? [_classStyles objectForKey:cls] : nil;
    NSString *inlineSt = [[attrs objectForKey:@"style"] lowercaseString];
    NSString *combined = css ? (inlineSt ? [css stringByAppendingString:inlineSt] : css) : inlineSt;

    if (combined.length) {
        if ([combined rangeOfString:@"fill:none"].location != NSNotFound) doFill = NO;
        if ([combined rangeOfString:@"stroke:"].location != NSNotFound &&
            [combined rangeOfString:@"stroke:none"].location == NSNotFound) {
            doStroke = YES;
        }
        NSRange r = [combined rangeOfString:@"stroke-width:"];
        if (r.location != NSNotFound) {
            float v = strtof([[combined substringFromIndex:r.location + r.length] UTF8String], NULL);
            if (v > 0.0f) sw = (CGFloat)v;
        }
    }
    NSString *fAttr = [[attrs objectForKey:@"fill"] lowercaseString];
    if ([fAttr isEqualToString:@"none"]) doFill = NO;
    else if (fAttr.length) doFill = YES;

    NSString *sAttr = [[attrs objectForKey:@"stroke"] lowercaseString];
    if (sAttr.length && ![sAttr isEqualToString:@"none"]) doStroke = YES;

    NSString *swAttr = [attrs objectForKey:@"stroke-width"];
    if (swAttr.length && [swAttr floatValue] > 0.0f) sw = [swAttr floatValue];

    *outFill = doFill;
    *outStroke = doStroke;
    *outSW = sw;
}

- (void)drawCGPath:(CGPathRef)path attrs:(NSDictionary *)attrs {
    if (!path) return;
    BOOL doFill = YES, doStroke = NO;
    CGFloat sw = 2.0f;
    [self styleForAttrs:attrs fill:&doFill stroke:&doStroke strokeWidth:&sw];
    if (!doFill && !doStroke) return;

    CGContextBeginPath(_ctx);
    CGContextAddPath(_ctx, path);
    if (doFill && doStroke) {
        CGContextSetLineWidth(_ctx, sw);
        CGContextDrawPath(_ctx, kCGPathFillStroke);
    } else if (doFill) {
        CGContextFillPath(_ctx);
    } else {
        CGContextSetLineWidth(_ctx, sw);
        CGContextStrokePath(_ctx);
    }
}

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)el namespaceURI:(NSString *)ns qualifiedName:(NSString *)q attributes:(NSDictionary *)attrs {
    (void)parser; (void)ns; (void)q;
    if ([el isEqualToString:@"style"]) {
        _inStyle = YES;
        [_styleBuf setString:@""];
        return;
    }
    if ([el isEqualToString:@"svg"] && !_didSetScale) {
        _didSetScale = YES;
        CGFloat vx = 0, vy = 0, vw = 1440.0f, vh = 2960.0f;
        NSString *vb = [attrs objectForKey:@"viewBox"];
        if (vb.length) {
            const char *p = [vb UTF8String];
            MGReadSVGFloat(&p, &vx); MGReadSVGFloat(&p, &vy);
            MGReadSVGFloat(&p, &vw); MGReadSVGFloat(&p, &vh);
        }
        if (vw <= 1.0f) vw = 1440.0f;
        if (vh <= 1.0f) vh = 2960.0f;
        CGFloat sc = MAX(_targetSize.width / vw, _targetSize.height / vh);
        CGFloat ox = (_targetSize.width - vw * sc) * 0.5f - vx * sc;
        CGFloat oy = (_targetSize.height - vh * sc) * 0.5f - vy * sc;
        CGContextTranslateCTM(_ctx, ox, oy);
        CGContextScaleCTM(_ctx, sc, sc);
        CGContextSetFillColorWithColor(_ctx, [UIColor whiteColor].CGColor);
        CGContextSetStrokeColorWithColor(_ctx, [UIColor whiteColor].CGColor);
        CGContextSetLineCap(_ctx, kCGLineCapRound);
        CGContextSetLineJoin(_ctx, kCGLineJoinRound);
        return;
    }
    if ([el isEqualToString:@"path"]) {
        NSString *d = [attrs objectForKey:@"d"];
        if (d.length) {
            CGPathRef path = MGCreateCGPathFromSVGD([d UTF8String]);
            if (path) {
                [self drawCGPath:path attrs:attrs];
                CGPathRelease(path);
            }
        }
    } else if ([el isEqualToString:@"circle"]) {
        CGFloat cx = [[attrs objectForKey:@"cx"] floatValue];
        CGFloat cy = [[attrs objectForKey:@"cy"] floatValue];
        CGFloat r = [[attrs objectForKey:@"r"] floatValue];
        if (r > 0.0f) {
            CGMutablePathRef path = CGPathCreateMutable();
            CGPathAddEllipseInRect(path, NULL, CGRectMake(cx - r, cy - r, r * 2.0f, r * 2.0f));
            [self drawCGPath:path attrs:attrs];
            CGPathRelease(path);
        }
    } else if ([el isEqualToString:@"ellipse"]) {
        CGFloat cx = [[attrs objectForKey:@"cx"] floatValue];
        CGFloat cy = [[attrs objectForKey:@"cy"] floatValue];
        CGFloat rx = [[attrs objectForKey:@"rx"] floatValue];
        CGFloat ry = [[attrs objectForKey:@"ry"] floatValue];
        if (rx > 0.0f && ry > 0.0f) {
            CGMutablePathRef path = CGPathCreateMutable();
            CGPathAddEllipseInRect(path, NULL, CGRectMake(cx - rx, cy - ry, rx * 2.0f, ry * 2.0f));
            [self drawCGPath:path attrs:attrs];
            CGPathRelease(path);
        }
    } else if ([el isEqualToString:@"rect"]) {
        CGFloat x = [[attrs objectForKey:@"x"] floatValue];
        CGFloat y = [[attrs objectForKey:@"y"] floatValue];
        CGFloat w = [[attrs objectForKey:@"width"] floatValue];
        CGFloat h = [[attrs objectForKey:@"height"] floatValue];
        if (w > 0.0f && h > 0.0f) {
            CGMutablePathRef path = CGPathCreateMutable();
            CGPathAddRect(path, NULL, CGRectMake(x, y, w, h));
            [self drawCGPath:path attrs:attrs];
            CGPathRelease(path);
        }
    } else if ([el isEqualToString:@"line"]) {
        CGFloat x1 = [[attrs objectForKey:@"x1"] floatValue];
        CGFloat y1 = [[attrs objectForKey:@"y1"] floatValue];
        CGFloat x2 = [[attrs objectForKey:@"x2"] floatValue];
        CGFloat y2 = [[attrs objectForKey:@"y2"] floatValue];
        CGMutablePathRef path = CGPathCreateMutable();
        CGPathMoveToPoint(path, NULL, x1, y1);
        CGPathAddLineToPoint(path, NULL, x2, y2);
        [self drawCGPath:path attrs:attrs];
        CGPathRelease(path);
    } else if ([el isEqualToString:@"polygon"] || [el isEqualToString:@"polyline"]) {
        NSString *pts = [attrs objectForKey:@"points"];
        if (pts.length) {
            CGMutablePathRef path = CGPathCreateMutable();
            const char *p = [pts UTF8String];
            CGFloat x, y;
            BOOL first = YES;
            while (MGReadSVGFloat(&p, &x) && MGReadSVGFloat(&p, &y)) {
                if (first) { CGPathMoveToPoint(path, NULL, x, y); first = NO; }
                else CGPathAddLineToPoint(path, NULL, x, y);
            }
            if ([el isEqualToString:@"polygon"] && !first) CGPathCloseSubpath(path);
            [self drawCGPath:path attrs:attrs];
            CGPathRelease(path);
        }
    }
}

- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    (void)parser;
    if (_inStyle && string.length) [_styleBuf appendString:string];
}

- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)el namespaceURI:(NSString *)ns qualifiedName:(NSString *)q {
    (void)parser; (void)ns; (void)q;
    if ([el isEqualToString:@"style"]) {
        _inStyle = NO;
        [self parseCSS:_styleBuf];
    }
}

@end

static NSString *MGPatternCacheDir(void) {
    static NSString *dir = nil;
    if (!dir) {
        NSString *c = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) objectAtIndex:0];
        dir = [[c stringByAppendingPathComponent:@"MuraGram/themes"] retain];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    return dir;
}

@implementation MGBubbleCache (Wallpapers)

+ (UIImage *)patternImageForDocId:(int64_t)docId {
    if (docId == 0) return nil;
    [self ensureInit];
    NSString *key = [NSString stringWithFormat:@"tpat_%lld", (long long)docId];
    UIImage *cached = [sCache objectForKey:key];
    if (cached) return cached;
    NSString *png = [MGPatternCacheDir() stringByAppendingPathComponent:[NSString stringWithFormat:@"pat_%lld.png", (long long)docId]];
    if ([[NSFileManager defaultManager] fileExistsAtPath:png]) {
        UIImage *img = [UIImage imageWithContentsOfFile:png];
        if (img) {
            [sCache setObject:img forKey:key];
            return img;
        }
    }
    return nil;
}

+ (BOOL)rasterizeTGVFile:(NSString *)tgvPath toPatternDocId:(int64_t)docId {
    if (!tgvPath.length || docId == 0) return NO;
    NSData *gz = [NSData dataWithContentsOfFile:tgvPath];
    NSData *xmlData = MGGunzipData(gz);
    if (!xmlData.length) return NO;

    CGSize sz = CGSizeMake(540.0f, 1110.0f);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 1.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    MGTGVSVGParser *parser = [[MGTGVSVGParser alloc] initWithContext:ctx targetSize:sz];
    NSXMLParser *xml = [[NSXMLParser alloc] initWithData:xmlData];
    xml.delegate = parser;
    BOOL ok = [xml parse];
    [xml release];
    [parser release];

    UIImage *img = ok ? UIGraphicsGetImageFromCurrentImageContext() : nil;
    UIGraphicsEndImageContext();
    if (!img) return NO;

    NSData *pngData = UIImagePNGRepresentation(img);
    if (!pngData.length) return NO;
    NSString *dst = [MGPatternCacheDir() stringByAppendingPathComponent:[NSString stringWithFormat:@"pat_%lld.png", (long long)docId]];
    return [pngData writeToFile:dst atomically:YES];
}

+ (UIImage *)wallpaperImageForSize:(CGSize)size
                          colors:(NSArray *)hexColors
                    patternDocId:(int64_t)docId
                       intensity:(NSInteger)intensity
                            dark:(BOOL)dark {
    [self ensureInit];
    if (size.width <= 0 || size.height <= 0) return nil;
    uint32_t pal[4] = { 0x1e3557, 0x151a36, 0x1c4352, 0x2a4541 };
    if (hexColors.count > 0) {
        for (int i = 0; i < 4; ++i) {
            NSNumber *n = [hexColors objectAtIndex:(NSUInteger)(i % (int)hexColors.count)];
            pal[i] = (uint32_t)[n unsignedIntValue];
        }
    }
    BOOL wpBlur = [MGTheme wallpaperBlurEnabled];
    NSString *key = [NSString stringWithFormat:@"wpc_%.0fx%.0f_%06x_%06x_%06x_%06x_%lld_%ld_%d_%d",
                     (double)size.width, (double)size.height,
                     pal[0], pal[1], pal[2], pal[3],
                     (long long)docId, (long)intensity, dark ? 1 : 0, wpBlur ? 1 : 0];
    UIImage *cached = [sCache objectForKey:key];
    if (cached) return cached;

    UIImage *mesh = (hexColors.count >= 2) ? MGGenerateTelegramSwirlGradient(pal) : nil;
    CGFloat patAlpha = MAX(0.08f, MIN(0.26f, fabsf((float)intensity) / 100.0f * 0.30f));
    UIColor *tintColor = dark
        ? [UIColor colorWithWhite:1.0f alpha:patAlpha]
        : [UIColor colorWithRed:0.10f green:0.14f blue:0.12f alpha:patAlpha];

    UIGraphicsBeginImageContextWithOptions(size, YES, 1.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);

    if (mesh) {
        [mesh drawInRect:CGRectMake(0.0f, 0.0f, size.width, size.height)];
    } else {
        [[UIColor colorWithRed:((pal[0] >> 16) & 0xff) / 255.0f
                         green:((pal[0] >> 8) & 0xff) / 255.0f
                          blue:(pal[0] & 0xff) / 255.0f
                         alpha:1.0f] setFill];
        CGContextFillRect(ctx, CGRectMake(0.0f, 0.0f, size.width, size.height));
    }

    UIImage *pat = (docId != 0) ? [self patternImageForDocId:docId] : nil;
    if (!pat) pat = MGLoadWallpaperPattern(@"tg_wp_pattern1.png");
    if (pat && pat.size.width > 0 && pat.size.height > 0) {
        CGFloat ratio = MAX(size.width / pat.size.width, size.height / pat.size.height);
        CGFloat dw = pat.size.width * ratio;
        CGFloat dh = pat.size.height * ratio;
        CGRect drawRect = CGRectMake((size.width - dw) * 0.5f, (size.height - dh) * 0.5f, dw, dh);

        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, 0.0f, size.height);
        CGContextScaleCTM(ctx, 1.0f, -1.0f);
        CGRect flipRect = CGRectMake(drawRect.origin.x, size.height - drawRect.origin.y - drawRect.size.height, dw, dh);
        CGContextClipToMask(ctx, flipRect, pat.CGImage);
        [tintColor setFill];
        CGContextFillRect(ctx, CGRectMake(0.0f, 0.0f, size.width, size.height));
        CGContextRestoreGState(ctx);
    }

    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (img && wpBlur) {
        CGSize smallSz = CGSizeMake(MAX(16.0f, floorf((float)size.width * 0.14f)), MAX(16.0f, floorf((float)size.height * 0.14f)));
        UIGraphicsBeginImageContextWithOptions(smallSz, YES, 1.0f);
        CGContextRef sctx = UIGraphicsGetCurrentContext();
        CGContextSetInterpolationQuality(sctx, kCGInterpolationHigh);
        [img drawInRect:CGRectMake(0.0f, 0.0f, smallSz.width, smallSz.height)];
        UIImage *tiny = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (tiny) {
            UIGraphicsBeginImageContextWithOptions(size, YES, 1.0f);
            CGContextRef bctx = UIGraphicsGetCurrentContext();
            CGContextSetInterpolationQuality(bctx, kCGInterpolationHigh);
            [tiny drawInRect:CGRectMake(0.0f, 0.0f, size.width, size.height)];
            UIImage *blurred = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
            if (blurred) img = blurred;
        }
    }
    if (img) [sCache setObject:img forKey:key];
    return img;
}

+ (UIImage *)currentWallpaperImageForSize:(CGSize)size {
    MGTheme *th = [MGTheme current];
    if (th.activeWallpaperColors.count > 0 || th.activePatternDocId != 0) {
        return [self wallpaperImageForSize:size
                                    colors:th.activeWallpaperColors
                              patternDocId:th.activePatternDocId
                                 intensity:th.activePatternIntensity
                                      dark:th.isDark];
    }
    return [self wallpaperImageForSize:size kind:[MGTheme wallpaperKind] dark:th.isDark];
}

+ (UIImage *)wallpaperImageForSize:(CGSize)size kind:(MGWallpaperKind)kind dark:(BOOL)dark {
    [self ensureInit];
    if (size.width <= 0 || size.height <= 0) return nil;
    NSInteger k = (NSInteger)kind;
    if (k < 0 || k >= 10) k = 0;
    BOOL wpBlur = [MGTheme wallpaperBlurEnabled];
    NSString *key = [NSString stringWithFormat:@"wp2_%.0fx%.0f_%ld_%d_%d",
                     (double)size.width, (double)size.height, (long)k, dark ? 1 : 0, wpBlur ? 1 : 0];
    UIImage *cached = [sCache objectForKey:key];
    if (cached) return cached;

    /* Official Telegram iOS gradients from ThemeColorsGridController.swift & DefaultDayPresentationTheme.swift */
    static const uint32_t kLightPalettes[10][4] = {
        { 0xdbddbb, 0x6ba587, 0xd5d88d, 0x88b884 }, /* 0: Classic Green (Default) */
        { 0x8dc0eb, 0xb9d1ea, 0xc6b1ef, 0xebd7ef }, /* 1: Sky Violet */
        { 0x97beeb, 0xb1e9ea, 0xc6b1ef, 0xefb7dc }, /* 2: Aqua Rose */
        { 0x8adbf2, 0x888dec, 0xe39fea, 0x679ced }, /* 3: Electric Orchid */
        { 0xb0cdeb, 0x9fb0ea, 0xbbead5, 0xb2e3dd }, /* 4: Mint Mist */
        { 0xdaeac8, 0xa2b4ff, 0xeccbff, 0xb9e2ff }, /* 5: Lavender */
        { 0xdceb92, 0x8fe1d6, 0x67a3f2, 0x85d685 }, /* 6: Meadow Breeze */
        { 0xeaa36e, 0xf0e486, 0xf29ebf, 0xe8c06e }, /* 7: Sunset Gold */
        { 0xffc3b2, 0xe2c0ff, 0xffe7b2, 0xf8cece }, /* 8: Peach Blossom */
        { 0xd6e2ee, 0xc3d5e6, 0xe1eaf3, 0xb9cde0 }  /* 9: Ice Blue (Legacy) */
    };
    static const uint32_t kDarkPalettes[10][4] = {
        { 0x1e3557, 0x151a36, 0x1c4352, 0x2a4541 }, /* 0 */
        { 0x1d223f, 0x1d1832, 0x1b2943, 0x141631 }, /* 1 */
        { 0x203439, 0x102028, 0x1d3c3a, 0x172635 }, /* 2 */
        { 0x1c2731, 0x1a1c25, 0x27303b, 0x1b1b21 }, /* 3 */
        { 0x3a1c3a, 0x24193c, 0x392e3e, 0x1a1632 }, /* 4 */
        { 0x2c211b, 0x44332a, 0x22191f, 0x3b2d36 }, /* 5 */
        { 0x1e3557, 0x182036, 0x1c4352, 0x16263a }, /* 6 */
        { 0x111236, 0x14424f, 0x0b2334, 0x3b315d }, /* 7 */
        { 0x2d4836, 0x172b19, 0x364331, 0x103231 }, /* 8 */
        { 0x111b26, 0x1d2d3c, 0x0b141e, 0x172432 }  /* 9 */
    };

    const uint32_t *pal = dark ? kDarkPalettes[k] : kLightPalettes[k];
    UIImage *mesh = MGGenerateTelegramSwirlGradient(pal);
    NSString *patternName = (k == 9) ? @"tg_wp_pattern2.png" : @"tg_wp_pattern1.png";
    UIColor *tintColor = dark
        ? [UIColor colorWithWhite:1.0f alpha:0.09f]
        : [UIColor colorWithRed:0.12f green:0.16f blue:0.14f alpha:0.13f];

    UIGraphicsBeginImageContextWithOptions(size, YES, 1.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);

    if (mesh) {
        [mesh drawInRect:CGRectMake(0.0f, 0.0f, size.width, size.height)];
    } else {
        [[UIColor colorWithRed:((pal[0] >> 16) & 0xff) / 255.0f
                         green:((pal[0] >> 8) & 0xff) / 255.0f
                          blue:(pal[0] & 0xff) / 255.0f
                         alpha:1.0f] setFill];
        CGContextFillRect(ctx, CGRectMake(0.0f, 0.0f, size.width, size.height));
    }

    /* Overlay the real official Telegram SVG pattern rasterized from .tgv */
    UIImage *pat = MGLoadWallpaperPattern(patternName);
    if (!pat) pat = MGLoadWallpaperPattern(@"tg_wp_pattern1.png");
    if (pat && pat.size.width > 0 && pat.size.height > 0) {
        CGFloat ratio = MAX(size.width / pat.size.width, size.height / pat.size.height);
        CGFloat dw = pat.size.width * ratio;
        CGFloat dh = pat.size.height * ratio;
        CGRect drawRect = CGRectMake((size.width - dw) * 0.5f, (size.height - dh) * 0.5f, dw, dh);

        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, 0.0f, size.height);
        CGContextScaleCTM(ctx, 1.0f, -1.0f);
        CGRect flipRect = CGRectMake(drawRect.origin.x, size.height - drawRect.origin.y - drawRect.size.height, dw, dh);
        CGContextClipToMask(ctx, flipRect, pat.CGImage);
        [tintColor setFill];
        CGContextFillRect(ctx, CGRectMake(0.0f, 0.0f, size.width, size.height));
        CGContextRestoreGState(ctx);
    }

    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (img && wpBlur) {
        CGSize smallSz = CGSizeMake(MAX(16.0f, floorf((float)size.width * 0.14f)), MAX(16.0f, floorf((float)size.height * 0.14f)));
        UIGraphicsBeginImageContextWithOptions(smallSz, YES, 1.0f);
        CGContextRef sctx = UIGraphicsGetCurrentContext();
        CGContextSetInterpolationQuality(sctx, kCGInterpolationHigh);
        [img drawInRect:CGRectMake(0.0f, 0.0f, smallSz.width, smallSz.height)];
        UIImage *tiny = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (tiny) {
            UIGraphicsBeginImageContextWithOptions(size, YES, 1.0f);
            CGContextRef bctx = UIGraphicsGetCurrentContext();
            CGContextSetInterpolationQuality(bctx, kCGInterpolationHigh);
            [tiny drawInRect:CGRectMake(0.0f, 0.0f, size.width, size.height)];
            UIImage *blurred = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
            if (blurred) img = blurred;
        }
    }
    if (img) [sCache setObject:img forKey:key];
    return img;
}

@end
