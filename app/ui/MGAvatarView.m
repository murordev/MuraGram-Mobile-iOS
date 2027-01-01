#import "MGAvatarView.h"
#import "MGIconCatalog.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGTheme.h"
#import "MGEmojiLabel.h"

@interface MGAvatarView () {
    UIImageView *_imageView;
    BOOL _hasConfigured;
    BOOL _lastDark;
    NSString *_lastEmoticon;
    CGSize _lastSize;
    BOOL _ensureRequested;
}
@end

@implementation MGAvatarView

@synthesize peerId = _peerId, title = _title, online = _online, hasStory = _hasStory, isSavedMessages = _isSavedMessages;

+ (NSCache *)avatarCache {
    static NSCache *cache = nil;
    if (!cache) {
        cache = [[NSCache alloc] init];
        [cache setCountLimit:([MGPlatform deviceTier] == MG_TIER_LOW ? 220 : 320)];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidReceiveMemoryWarningNotification
                                                        object:nil
                                                         queue:nil
                                                    usingBlock:^(NSNotification *n) {
            (void)n;
            [cache removeAllObjects];
        }];
    }
    return cache;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        _imageView = [[UIImageView alloc] initWithFrame:self.bounds];
        _imageView.contentMode = UIViewContentModeScaleToFill;
        _imageView.opaque = NO;
        [self addSubview:_imageView];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onAvatarDownloaded:)
                                                     name:MGSessionAvatarDidDownloadNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_title release];
    [_lastEmoticon release];
    [_imageView release];
    [super dealloc];
}

- (void)onAvatarDownloaded:(NSNotification *)note {
    NSNumber *peer = [note object];
    if (![peer isKindOfClass:[NSNumber class]] || peer.longLongValue != self.peerId) return;
    _lastSize = CGSizeZero;
    [self setNeedsLayout];
}

+ (void)colorsForPeerId:(int64_t)peerId saved:(BOOL)saved top:(UIColor **)top bottom:(UIColor **)bottom {
    if (saved) {
        *top = [UIColor colorWithRed:0.27f green:0.74f blue:0.96f alpha:1.0f];
        *bottom = [UIColor colorWithRed:0.06f green:0.52f blue:0.92f alpha:1.0f];
        return;
    }
    static const NSUInteger palette[7][2] = {
        { 0xFF885E, 0xFF516A },
        { 0xFFCD6A, 0xFFA85C },
        { 0x82B1FF, 0x665FFF },
        { 0xA0DE7E, 0x54CB68 },
        { 0x53EDD6, 0x28C9B7 },
        { 0x72D5FD, 0x2A9EF1 },
        { 0xE0A2F3, 0xD669ED }
    };
    NSUInteger idx = (NSUInteger)((peerId < 0 ? -peerId : peerId) % 7);
    NSUInteger t = palette[idx][0];
    NSUInteger b = palette[idx][1];
    *top = [UIColor colorWithRed:((t >> 16) & 0xff) / 255.0f green:((t >> 8) & 0xff) / 255.0f blue:(t & 0xff) / 255.0f alpha:1.0f];
    *bottom = [UIColor colorWithRed:((b >> 16) & 0xff) / 255.0f green:((b >> 8) & 0xff) / 255.0f blue:(b & 0xff) / 255.0f alpha:1.0f];
}

+ (NSString *)initialsForTitle:(NSString *)title {
    if (!title.length) return @"M";
    static NSCache *sInitialsCache = nil;
    if (!sInitialsCache) {
        sInitialsCache = [[NSCache alloc] init];
        [sInitialsCache setCountLimit:256];
    }
    NSString *cached = [sInitialsCache objectForKey:title];
    if (cached) return cached;
    NSArray *words = [title componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableString *res = [NSMutableString string];
    for (NSString *w in words) {
        if (w.length > 0) {
            NSArray *emojiRuns = MGEmojiInlineRuns(w);
            if (emojiRuns.count > 0 &&
                [[[emojiRuns objectAtIndex:0] objectForKey:@"range"] rangeValue].location == 0 &&
                [[[emojiRuns objectAtIndex:0] objectForKey:@"range"] rangeValue].length == w.length) {
                [res appendString:w];
            } else {
                NSRange r = [w rangeOfComposedCharacterSequenceAtIndex:0];
                [res appendString:[[w substringWithRange:r] uppercaseString]];
            }
            if (res.length >= 2) break;
        }
    }
    NSString *result = res.length ? res : @"M";
    [sInitialsCache setObject:result forKey:title];
    return result;
}

- (UIImage *)renderAvatarForSize:(CGSize)sz {
    if (sz.width <= 0 || sz.height <= 0) return nil;
    MGTheme *th = [MGTheme current];
    NSCache *cache = [MGAvatarView avatarCache];

    UIImage *photo = self.isSavedMessages ? nil : [[MGSession shared] cachedAvatarImageForPeer:self.peerId size:sz];
    if (photo) {
        if (!self.online || sz.width >= 80.0f) return photo;
        NSString *pkey = [NSString stringWithFormat:@"op_%lld_%.0f_%d",
                          (long long)self.peerId, (double)sz.width, th.isDark ? 1 : 0];
        UIImage *pcached = [cache objectForKey:pkey];
        if (pcached) return pcached;
        UIGraphicsBeginImageContextWithOptions(sz, NO, [UIScreen mainScreen].scale);
        CGContextRef pctx = UIGraphicsGetCurrentContext();
        [photo drawInRect:CGRectMake(0.0f, 0.0f, sz.width, sz.height)];
        CGFloat dot = MIN(15.0f, MAX(10.0f, floorf(sz.width * 0.22f)));
        CGRect dr = CGRectMake(sz.width - dot - 1.0f, sz.height - dot - 1.0f, dot, dot);
        [th.backgroundColor setFill];
        CGContextFillEllipseInRect(pctx, dr);
        [th.onlineGreenColor setFill];
        CGContextFillEllipseInRect(pctx, CGRectInset(dr, 2.0f, 2.0f));
        UIImage *photoOut = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (photoOut) [cache setObject:photoOut forKey:pkey];
        return photoOut;
    }

    NSString *key = [NSString stringWithFormat:@"%lld_%lu_%d_%d_%d_%.0f_%d",
                     (long long)self.peerId, (unsigned long)[self.title hash],
                     self.isSavedMessages ? 1 : 0,
                     self.online ? 1 : 0,
                     self.hasStory ? 1 : 0,
                     (double)sz.width,
                     th.isDark ? 1 : 0];
    UIImage *cached = [cache objectForKey:key];
    if (cached) return cached;

    NSString *initials = [MGAvatarView initialsForTitle:self.title];

    UIGraphicsBeginImageContextWithOptions(sz, NO, [UIScreen mainScreen].scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();

    CGFloat inset = self.hasStory ? 3.0f : 0.0f;
    CGRect circle = CGRectInset(CGRectMake(0.0f, 0.0f, sz.width, sz.height), inset, inset);

    if (self.hasStory) {
        [th.accentColor setStroke];
        CGContextSetLineWidth(ctx, 2.0f);
        CGContextStrokeEllipseInRect(ctx, CGRectInset(CGRectMake(0.0f, 0.0f, sz.width, sz.height), 1.0f, 1.0f));
    }

    UIColor *top = nil, *bottom = nil;
    [MGAvatarView colorsForPeerId:self.peerId saved:self.isSavedMessages top:&top bottom:&bottom];

    CGContextSaveGState(ctx);
    CGContextAddEllipseInRect(ctx, circle);
    CGContextClip(ctx);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    NSArray *cols = [NSArray arrayWithObjects:(id)top.CGColor, (id)bottom.CGColor, nil];
    CGFloat locs[2] = { 0.0f, 1.0f };
    CGGradientRef grad = CGGradientCreateWithColors(cs, (CFArrayRef)cols, locs);
    CGContextDrawLinearGradient(ctx, grad,
                                CGPointMake(circle.origin.x + circle.size.width * 0.2f, circle.origin.y),
                                CGPointMake(circle.origin.x + circle.size.width * 0.8f, circle.origin.y + circle.size.height),
                                0);
    CGGradientRelease(grad);
    CGColorSpaceRelease(cs);
    CGContextRestoreGState(ctx);

    if (self.isSavedMessages) {
        CGFloat isz = circle.size.width * 0.52f;
        UIImage *icon = [MGIconCatalog coloredIcon:MGIconSavedMessages size:isz color:[UIColor whiteColor]];
        if (icon) {
            [icon drawInRect:CGRectMake(circle.origin.x + (circle.size.width - isz) * 0.5f,
                                        circle.origin.y + (circle.size.height - isz) * 0.5f,
                                        isz, isz)];
        }
    } else {
        UIFont *font = [MGPlatform roundedFontOfSize:MAX(13.0f, circle.size.width * 0.38f) bold:YES];
        NSArray *emojiRuns = MGEmojiInlineRuns(initials);
        if (emojiRuns.count == 0) {
            CGSize textSize = [initials sizeWithFont:font];
            [[UIColor whiteColor] setFill];
            [initials drawAtPoint:CGPointMake(circle.origin.x + (circle.size.width - textSize.width) * 0.5f,
                                               circle.origin.y + (circle.size.height - textSize.height) * 0.5f)
                         withFont:font];
        } else {
            NSMutableArray *parts = [NSMutableArray array];
            NSUInteger cursor = 0;
            CGFloat totalWidth = 0.0f;
            for (NSDictionary *run in emojiRuns) {
                NSRange range = [[run objectForKey:@"range"] rangeValue];
                if (range.location > cursor) {
                    NSString *text = [initials substringWithRange:NSMakeRange(cursor, range.location - cursor)];
                    CGFloat width = ceilf([text sizeWithFont:font].width);
                    [parts addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                      text, @"text", [NSNumber numberWithFloat:width], @"width", nil]];
                    totalWidth += width;
                }
                CGFloat side = MIN(font.pointSize, circle.size.width * 0.46f);
                [parts addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                  [run objectForKey:@"image"], @"image",
                                  [NSNumber numberWithFloat:side], @"width", nil]];
                totalWidth += side;
                cursor = NSMaxRange(range);
            }
            if (cursor < initials.length) {
                NSString *text = [initials substringFromIndex:cursor];
                CGFloat width = ceilf([text sizeWithFont:font].width);
                [parts addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                  text, @"text", [NSNumber numberWithFloat:width], @"width", nil]];
                totalWidth += width;
            }

            CGFloat x = circle.origin.x + (circle.size.width - totalWidth) * 0.5f;
            for (NSDictionary *part in parts) {
                CGFloat width = [[part objectForKey:@"width"] floatValue];
                NSString *text = [part objectForKey:@"text"];
                if (text) {
                    CGSize textSize = [text sizeWithFont:font];
                    [[UIColor whiteColor] setFill];
                    [text drawAtPoint:CGPointMake(x, circle.origin.y + (circle.size.height - textSize.height) * 0.5f)
                             withFont:font];
                } else {
                    UIImage *image = [part objectForKey:@"image"];
                    CGFloat side = width;
                    [image drawInRect:CGRectMake(x, circle.origin.y + (circle.size.height - side) * 0.5f,
                                                 side, side)];
                }
                x += width;
            }
        }
    }

    if (self.online && !self.isSavedMessages && sz.width < 80.0f) {
        CGFloat dot = MIN(15.0f, MAX(10.0f, floorf(sz.width * 0.22f)));
        CGRect dr = CGRectMake(sz.width - dot - 1.0f, sz.height - dot - 1.0f, dot, dot);
        [th.backgroundColor setFill];
        CGContextFillEllipseInRect(ctx, dr);
        [th.onlineGreenColor setFill];
        CGContextFillEllipseInRect(ctx, CGRectInset(dr, 2.0f, 2.0f));
    }

    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (out) [cache setObject:out forKey:key];
    return out;
}

- (UIImage *)cachedAvatarForSize:(CGSize)sz {
    if (sz.width <= 0.0f || sz.height <= 0.0f) return nil;
    MGTheme *th = [MGTheme current];
    NSCache *cache = [MGAvatarView avatarCache];

    UIImage *photo = self.isSavedMessages ? nil : [[MGSession shared] cachedAvatarImageForPeer:self.peerId size:sz];
    if (photo) {
        if (!self.online) return photo;
        NSString *pkey = [NSString stringWithFormat:@"op_%lld_%.0f_%d",
                          (long long)self.peerId, (double)sz.width, th.isDark ? 1 : 0];
        return [cache objectForKey:pkey];
    }

    NSString *key = [NSString stringWithFormat:@"%lld_%lu_%d_%d_%d_%.0f_%d",
                     (long long)self.peerId, (unsigned long)[self.title hash],
                     self.isSavedMessages ? 1 : 0,
                     self.online ? 1 : 0,
                     self.hasStory ? 1 : 0,
                     (double)sz.width,
                     th.isDark ? 1 : 0];
    return [cache objectForKey:key];
}

- (void)configureWithPeerId:(int64_t)peerId title:(NSString *)title online:(BOOL)online hasStory:(BOOL)hasStory {
    MGTheme *th = [MGTheme current];
    NSString *em = th.activeEmoticon ? th.activeEmoticon : @"";
    BOOL sameEm = (_lastEmoticon == em) || [_lastEmoticon isEqualToString:em];
    if (_hasConfigured &&
        self.peerId == peerId &&
        self.online == online &&
        self.hasStory == hasStory &&
        _lastDark == th.isDark && sameEm &&
        ((!self.title && !title) || [self.title isEqualToString:title])) {
        return;
    }
    _hasConfigured = YES;
    _lastDark = th.isDark;
    [_lastEmoticon release];
    _lastEmoticon = [em copy];
    self.peerId = peerId;
    self.title = title;
    self.online = online;
    self.hasStory = hasStory;
    self.isSavedMessages = ([title isEqualToString:@"Saved Messages"] || [title isEqualToString:@"Избранное"]);
    _ensureRequested = NO;

    CGSize sz = self.bounds.size;
    if (sz.width > 0.0f && sz.height > 0.0f) {
        UIImage *cached = [self cachedAvatarForSize:sz];
        if (cached) {
            _imageView.frame = self.bounds;
            _imageView.image = cached;
            _lastSize = sz;
            if (!self.isSavedMessages && self.peerId != 0) {
                _ensureRequested = YES;
                [[MGSession shared] ensureAvatarForPeer:self.peerId];
            }
            return;
        }
    }
    _lastSize = CGSizeZero;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize sz = self.bounds.size;
    _imageView.frame = self.bounds;
    if (sz.width > 0 && sz.height > 0 && !CGSizeEqualToSize(sz, _lastSize)) {
        _lastSize = sz;
        _imageView.image = [self renderAvatarForSize:sz];
    }
    if (!_ensureRequested && !self.isSavedMessages && self.peerId != 0) {
        _ensureRequested = YES;
        [[MGSession shared] ensureAvatarForPeer:self.peerId];
    }
}

@end
