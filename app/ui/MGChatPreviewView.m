#import "MGChatPreviewView.h"
#import "MGBubbleCache.h"
#import "MGIconCatalog.h"
#import "MGPlatform.h"

static inline UIColor *MGPreviewColor(NSUInteger rgb, CGFloat alpha) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0f
                           green:((rgb >> 8) & 0xff) / 255.0f
                            blue:(rgb & 0xff) / 255.0f
                           alpha:alpha];
}

static UIImage *MGSoftBlurWallpaperImage(UIImage *src, CGSize targetSize) {
    if (!src || targetSize.width <= 0.0f || targetSize.height <= 0.0f) return src;
    CGSize small = CGSizeMake(MAX(16.0f, floorf(targetSize.width * 0.10f)),
                              MAX(16.0f, floorf(targetSize.height * 0.10f)));
    UIGraphicsBeginImageContextWithOptions(small, YES, 1.0f);
    CGContextRef c1 = UIGraphicsGetCurrentContext();
    if (c1) {
        CGContextSetInterpolationQuality(c1, kCGInterpolationHigh);
        [src drawInRect:CGRectMake(0.0f, 0.0f, small.width, small.height)];
    }
    UIImage *down = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (!down) return src;

    UIGraphicsBeginImageContextWithOptions(targetSize, YES, 1.0f);
    CGContextRef c2 = UIGraphicsGetCurrentContext();
    if (c2) {
        CGContextSetInterpolationQuality(c2, kCGInterpolationHigh);
        [down drawInRect:CGRectMake(0.0f, 0.0f, targetSize.width, targetSize.height)];
    }
    UIImage *up = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return up ? up : src;
}

@interface MGChatPreviewView () {
    UIImageView *_wallpaperView;

    UIImageView *_inBubble;
    UILabel *_inText;
    UILabel *_inTime;

    UIImageView *_outBubble;
    UIView *_replyBar;
    UILabel *_replyAuthor;
    UILabel *_replyText;
    UILabel *_outText;
    UILabel *_outTime;
    UIImageView *_outCheck;

    UIView *_listContainer;
    NSMutableArray *_listRows;
    NSMutableArray *_listAvatars;
    NSMutableArray *_listTitles;
    NSMutableArray *_listSubtitles;
    NSMutableArray *_listTimes;
    NSMutableArray *_listSeparators;
    UILabel *_unreadBadge;

    CGSize _lastSize;
}
@end

@implementation MGChatPreviewView

@synthesize isListMode = _isListMode;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.clipsToBounds = YES;
        _wallpaperView = [[UIImageView alloc] initWithFrame:self.bounds];
        _wallpaperView.opaque = YES;
        _wallpaperView.contentMode = UIViewContentModeScaleToFill;
        [self addSubview:_wallpaperView];

        _inBubble = [[UIImageView alloc] initWithFrame:CGRectZero];
        [self addSubview:_inBubble];

        _inText = [[UILabel alloc] initWithFrame:CGRectZero];
        _inText.font = [MGPlatform systemFontOfSize:[MGTheme chatFontSize] bold:NO];
        _inText.numberOfLines = 0;
        [_inBubble addSubview:_inText];

        _inTime = [[UILabel alloc] initWithFrame:CGRectZero];
        _inTime.font = [MGPlatform systemFontOfSize:10.5f bold:NO];
        _inTime.textAlignment = NSTextAlignmentRight;
        _inTime.text = @"14:32";
        [_inBubble addSubview:_inTime];

        _outBubble = [[UIImageView alloc] initWithFrame:CGRectZero];
        [self addSubview:_outBubble];

        _replyBar = [[UIView alloc] initWithFrame:CGRectZero];
        [_outBubble addSubview:_replyBar];

        _replyAuthor = [[UILabel alloc] initWithFrame:CGRectZero];
        _replyAuthor.backgroundColor = [UIColor clearColor];
        _replyAuthor.font = [MGPlatform systemFontOfSize:12.0f semibold:YES];
        [_outBubble addSubview:_replyAuthor];

        _replyText = [[UILabel alloc] initWithFrame:CGRectZero];
        _replyText.backgroundColor = [UIColor clearColor];
        _replyText.font = [MGPlatform systemFontOfSize:12.0f bold:NO];
        [_outBubble addSubview:_replyText];

        _outText = [[UILabel alloc] initWithFrame:CGRectZero];
        _outText.backgroundColor = [UIColor clearColor];
        _outText.font = [MGPlatform systemFontOfSize:[MGTheme chatFontSize] bold:NO];
        _outText.numberOfLines = 0;
        [_outBubble addSubview:_outText];

        _outTime = [[UILabel alloc] initWithFrame:CGRectZero];
        _outTime.backgroundColor = [UIColor clearColor];
        _outTime.font = [MGPlatform systemFontOfSize:10.5f bold:NO];
        _outTime.textAlignment = NSTextAlignmentRight;
        _outTime.text = @"14:33";
        [_outBubble addSubview:_outTime];

        _outCheck = [[UIImageView alloc] initWithFrame:CGRectZero];
        [_outBubble addSubview:_outCheck];

        [self setupListPreviewSubviews];
        [self reloadPreview];
    }
    return self;
}

- (void)setupListPreviewSubviews {
    _listContainer = [[UIView alloc] initWithFrame:self.bounds];
    _listContainer.hidden = YES;
    [self addSubview:_listContainer];

    _listRows = [[NSMutableArray alloc] init];
    _listAvatars = [[NSMutableArray alloc] init];
    _listTitles = [[NSMutableArray alloc] init];
    _listSubtitles = [[NSMutableArray alloc] init];
    _listTimes = [[NSMutableArray alloc] init];
    _listSeparators = [[NSMutableArray alloc] init];

    NSArray *initials = [NSArray arrayWithObjects:@"MG", @"DS", @"AV", nil];
    NSArray *avColors = [NSArray arrayWithObjects:
                         MGPreviewColor(0x0088FF, 1.0f),
                         MGPreviewColor(0x34C759, 1.0f),
                         MGPreviewColor(0xAF52DE, 1.0f), nil];
    NSArray *times = [NSArray arrayWithObjects:@"14:33", @"14:12", @"12:40", nil];

    for (NSUInteger i = 0; i < 3; ++i) {
        UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
        [_listContainer addSubview:row];
        [_listRows addObject:row];
        [row release];

        UILabel *av = [[UILabel alloc] initWithFrame:CGRectZero];
        av.backgroundColor = [avColors objectAtIndex:i];
        av.textColor = [UIColor whiteColor];
        av.textAlignment = NSTextAlignmentCenter;
        av.font = [MGPlatform systemFontOfSize:15.0f semibold:YES];
        av.text = [initials objectAtIndex:i];
        av.layer.cornerRadius = 21.0f;
        av.layer.masksToBounds = YES;
        [row addSubview:av];
        [_listAvatars addObject:av];
        [av release];

        UILabel *tLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        tLbl.backgroundColor = [UIColor clearColor];
        tLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [row addSubview:tLbl];
        [_listTitles addObject:tLbl];
        [tLbl release];

        UILabel *sLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        sLbl.backgroundColor = [UIColor clearColor];
        sLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [row addSubview:sLbl];
        [_listSubtitles addObject:sLbl];
        [sLbl release];

        UILabel *tmLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        tmLbl.backgroundColor = [UIColor clearColor];
        tmLbl.textAlignment = NSTextAlignmentRight;
        tmLbl.text = [times objectAtIndex:i];
        tmLbl.font = [MGPlatform systemFontOfSize:12.0f bold:NO];
        [row addSubview:tmLbl];
        [_listTimes addObject:tmLbl];
        [tmLbl release];

        UIView *sep = [[UIView alloc] initWithFrame:CGRectZero];
        [row addSubview:sep];
        [_listSeparators addObject:sep];
        [sep release];
    }

    _unreadBadge = [[UILabel alloc] initWithFrame:CGRectZero];
    _unreadBadge.text = @"3";
    _unreadBadge.textAlignment = NSTextAlignmentCenter;
    _unreadBadge.font = [MGPlatform systemFontOfSize:12.0f semibold:YES];
    _unreadBadge.layer.cornerRadius = 10.0f;
    _unreadBadge.layer.masksToBounds = YES;
    [[_listRows objectAtIndex:0] addSubview:_unreadBadge];
}

- (void)dealloc {
    [_wallpaperView release];
    [_inBubble release];
    [_inText release];
    [_inTime release];
    [_outBubble release];
    [_replyBar release];
    [_replyAuthor release];
    [_replyText release];
    [_outText release];
    [_outTime release];
    [_outCheck release];
    [_listContainer release];
    [_listRows release];
    [_listAvatars release];
    [_listTitles release];
    [_listSubtitles release];
    [_listTimes release];
    [_listSeparators release];
    [_unreadBadge release];
    [super dealloc];
}

- (void)setIsListMode:(BOOL)isListMode {
    if (_isListMode != isListMode) {
        _isListMode = isListMode;
        [self reloadPreview];
    }
}

- (void)reloadPreview {
    _lastSize = CGSizeZero;
    MGTheme *th = [MGTheme current];

    BOOL listMode = _isListMode;
    _wallpaperView.hidden = listMode;
    _inBubble.hidden = listMode;
    _outBubble.hidden = listMode;
    _listContainer.hidden = !listMode;

    if (listMode) {
        _listContainer.backgroundColor = th.surfaceColor;
        CGFloat listFontSz = [MGTheme listFontSize];
        CGFloat subFontSz = MAX(11.5f, listFontSz - 2.0f);
        BOOL ru = [[MGPlatform preferredLanguageCode] hasPrefix:@"ru"];
        NSArray *titles = ru
            ? [NSArray arrayWithObjects:@"MuraGram", @"Дизайн интерфейса", @"Алексей Волков", nil]
            : [NSArray arrayWithObjects:@"MuraGram", @"Design Team", @"Alex Mercer", nil];
        NSArray *subs = ru
            ? [NSArray arrayWithObjects:@"Плавные 60 FPS даже на iPhone 5.", @"Посмотри, как выглядит размер текста!", @"Увидимся завтра на созвоне", nil]
            : [NSArray arrayWithObjects:@"Smooth 60 FPS even on iPhone 5.", @"Check out how crisp this text size looks!", @"See you at the call tomorrow", nil];

        for (NSUInteger i = 0; i < _listRows.count; ++i) {
            UILabel *tLbl = [_listTitles objectAtIndex:i];
            UILabel *sLbl = [_listSubtitles objectAtIndex:i];
            UILabel *tmLbl = [_listTimes objectAtIndex:i];
            UIView *sep = [_listSeparators objectAtIndex:i];
            tLbl.text = [titles objectAtIndex:i];
            tLbl.font = [MGPlatform systemFontOfSize:listFontSz semibold:YES];
            tLbl.textColor = th.primaryTextColor;

            sLbl.text = [subs objectAtIndex:i];
            sLbl.font = [MGPlatform systemFontOfSize:subFontSz bold:NO];
            sLbl.textColor = th.secondaryTextColor;

            tmLbl.textColor = th.secondaryTextColor;
            sep.backgroundColor = th.separatorColor;
            sep.hidden = (i == _listRows.count - 1);
        }
        _unreadBadge.backgroundColor = th.unreadBadgeColor;
        _unreadBadge.textColor = th.unreadBadgeTextColor;
        [self setNeedsLayout];
        return;
    }

    UIImage *wpImg = [MGBubbleCache currentWallpaperImageForSize:self.bounds.size];
    if (wpImg && [MGTheme wallpaperBlurEnabled]) {
        wpImg = MGSoftBlurWallpaperImage(wpImg, self.bounds.size);
    }
    _wallpaperView.image = wpImg;

    CGFloat chatSz = [MGTheme chatFontSize];
    CGFloat replySz = MAX(10.5f, MIN(14.5f, chatSz - 3.0f));
    BOOL merge = [MGTheme mergeBubbleCorners];

    _inBubble.image = [MGBubbleCache bubbleImageOutgoing:NO hasTail:NO mergeTop:NO mergeBottom:merge];
    _inText.font = [MGPlatform systemFontOfSize:chatSz bold:NO];
    _inText.text = MGLoc(@"Appearance.PreviewIncoming");
    _inText.textColor = th.primaryTextColor;
    _inText.backgroundColor = [UIColor clearColor];
    _inTime.textColor = th.secondaryTextColor;
    _inTime.backgroundColor = [UIColor clearColor];

    _outBubble.image = [MGBubbleCache bubbleImageOutgoing:YES hasTail:YES mergeTop:merge mergeBottom:NO];
    BOOL darkOutText = ![th.outgoingTextColor isEqual:[UIColor whiteColor]];
    CGFloat accR = 0.0f, accG = 0.0f, accB = 0.0f, accA = 1.0f;
    BOOL lightAcc = ([th.accentColor getRed:&accR green:&accG blue:&accB alpha:&accA] &&
                     (0.299f * accR + 0.587f * accG + 0.114f * accB) > 0.60f);
    UIColor *darkAccent = lightAcc ? [UIColor colorWithRed:0.48f green:0.28f blue:0.0f alpha:1.0f] : th.accentColor;
    _replyBar.backgroundColor = darkOutText ? darkAccent : [UIColor colorWithWhite:1.0f alpha:0.88f];
    _replyAuthor.font = [MGPlatform systemFontOfSize:replySz semibold:YES];
    _replyAuthor.text = MGLoc(@"Appearance.PreviewReplyAuthor");
    _replyAuthor.textColor = darkOutText ? darkAccent : [UIColor whiteColor];
    _replyText.font = [MGPlatform systemFontOfSize:replySz bold:NO];
    _replyText.text = MGLoc(@"Appearance.PreviewReplyText");
    _replyText.textColor = darkOutText ? [th.outgoingTextColor colorWithAlphaComponent:0.74f] : [UIColor colorWithWhite:1.0f alpha:0.88f];
    _outText.font = [MGPlatform systemFontOfSize:chatSz bold:NO];
    _outText.text = MGLoc(@"Appearance.PreviewOutgoing");
    _outText.textColor = th.outgoingTextColor;
    _outTime.textColor = [th.outgoingTextColor colorWithAlphaComponent:(darkOutText ? 0.58f : 0.80f)];
    _outCheck.image = [MGIconCatalog coloredIcon:MGIconCheckDouble
                                            size:13.0f
                                           color:(darkOutText ? darkAccent : [UIColor colorWithWhite:1.0f alpha:0.88f])];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (b.size.width <= 0 || b.size.height <= 0) return;

    if (_isListMode) {
        _listContainer.frame = b;
        CGFloat rowH = floorf(b.size.height / 3.0f);
        CGFloat px = [MGPlatform hairlineWidth];
        for (NSUInteger i = 0; i < _listRows.count; ++i) {
            UIView *row = [_listRows objectAtIndex:i];
            UILabel *av = [_listAvatars objectAtIndex:i];
            UILabel *tLbl = [_listTitles objectAtIndex:i];
            UILabel *sLbl = [_listSubtitles objectAtIndex:i];
            UILabel *tmLbl = [_listTimes objectAtIndex:i];
            UIView *sep = [_listSeparators objectAtIndex:i];

            row.frame = CGRectMake(0.0f, (CGFloat)i * rowH, b.size.width, rowH);
            CGFloat avSz = MIN(42.0f, MAX(32.0f, rowH - 14.0f));
            av.frame = CGRectMake(14.0f, floorf((rowH - avSz) * 0.5f), avSz, avSz);
            av.layer.cornerRadius = avSz * 0.5f;

            CGFloat textX = 14.0f + avSz + 12.0f;
            CGFloat timeW = 42.0f;
            tmLbl.frame = CGRectMake(b.size.width - 14.0f - timeW, 9.0f, timeW, 16.0f);

            CGFloat titleW = MAX(60.0f, b.size.width - textX - timeW - 20.0f);
            CGFloat titleH = ceilf(tLbl.font.lineHeight);
            CGFloat subH = ceilf(sLbl.font.lineHeight);
            CGFloat totalTextH = titleH + 2.0f + subH;
            CGFloat ty = MAX(6.0f, floorf((rowH - totalTextH) * 0.5f));
            tLbl.frame = CGRectMake(textX, ty, titleW, titleH);

            CGFloat badgeReserve = (i == 0) ? 28.0f : 0.0f;
            CGFloat subW = MAX(60.0f, b.size.width - textX - 14.0f - badgeReserve);
            sLbl.frame = CGRectMake(textX, ty + titleH + 2.0f, subW, subH);

            if (i == 0) {
                _unreadBadge.frame = CGRectMake(b.size.width - 34.0f, ty + titleH + 2.0f, 20.0f, 20.0f);
            }
            sep.frame = CGRectMake(textX, rowH - px, MAX(0.0f, b.size.width - textX), px);
        }
        return;
    }

    _wallpaperView.frame = b;
    if (!CGSizeEqualToSize(b.size, _lastSize)) {
        _lastSize = b.size;
        UIImage *wpImg = [MGBubbleCache currentWallpaperImageForSize:b.size];
        if (wpImg && [MGTheme wallpaperBlurEnabled]) {
            wpImg = MGSoftBlurWallpaperImage(wpImg, b.size);
        }
        _wallpaperView.image = wpImg;
    }

    CGFloat maxW = MIN(b.size.width * 0.80f, 290.0f);
    CGSize inSz = [_inText.text sizeWithFont:_inText.font
                           constrainedToSize:CGSizeMake(maxW - 24.0f, 120.0f)
                               lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat inW = MIN(maxW, MAX(96.0f, inSz.width + 24.0f));
    CGFloat inH = ceilf(inSz.height) + 26.0f;

    CGSize outSz = [_outText.text sizeWithFont:_outText.font
                             constrainedToSize:CGSizeMake(maxW - 28.0f, 120.0f)
                                 lineBreakMode:NSLineBreakByWordWrapping];
    CGSize repSz = [_replyText.text sizeWithFont:_replyText.font
                               constrainedToSize:CGSizeMake(maxW - 36.0f, 22.0f)
                                   lineBreakMode:NSLineBreakByTruncatingTail];
    CGFloat repTitleH = ceilf(_replyAuthor.font.lineHeight);
    CGFloat repBodyH = ceilf(_replyText.font.lineHeight);
    CGFloat repBlockH = repTitleH + repBodyH + 4.0f;
    CGFloat outW = MIN(maxW, MAX(104.0f, MAX(outSz.width + 28.0f, repSz.width + 38.0f)));
    CGFloat outH = repBlockH + ceilf(outSz.height) + 32.0f;

    CGFloat totalH = inH + 10.0f + outH;
    CGFloat topY = (totalH + 24.0f <= b.size.height) ? floorf((b.size.height - totalH) * 0.5f) : 10.0f;

    _inBubble.frame = CGRectMake(12.0f, topY, inW, inH);
    _inText.frame = CGRectMake(12.0f, 7.0f, inW - 24.0f, ceilf(inSz.height) + 2.0f);
    _inTime.frame = CGRectMake(inW - 48.0f, inH - 18.0f, 36.0f, 13.0f);

    CGFloat outY = topY + inH + 10.0f;
    _outBubble.frame = CGRectMake(b.size.width - 12.0f - outW, outY, outW, outH);
    _replyBar.frame = CGRectMake(12.0f, 8.0f, 2.5f, repTitleH + repBodyH);
    _replyAuthor.frame = CGRectMake(20.0f, 7.0f, outW - 34.0f, repTitleH);
    _replyText.frame = CGRectMake(20.0f, 7.0f + repTitleH, outW - 34.0f, repBodyH);
    _outText.frame = CGRectMake(12.0f, 10.0f + repBlockH, outW - 28.0f, ceilf(outSz.height) + 2.0f);
    _outCheck.frame = CGRectMake(outW - 24.0f, outH - 17.0f, 13.0f, 13.0f);
    _outTime.frame = CGRectMake(outW - 62.0f, outH - 18.0f, 34.0f, 13.0f);
}

+ (UIImage *)themeCardImageForEmoticon:(NSString *)emoticon
                                selected:(BOOL)selected
                                    size:(CGSize)size {
    static NSCache *sThemeCardCache = nil;
    if (!sThemeCardCache) {
        sThemeCardCache = [[NSCache alloc] init];
        [sThemeCardCache setCountLimit:48];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidReceiveMemoryWarningNotification
                                                        object:nil
                                                         queue:nil
                                                    usingBlock:^(NSNotification *n) {
            (void)n;
            [sThemeCardCache removeAllObjects];
        }];
    }
    BOOL isDark = [MGTheme isNightMode];
    NSString *ckey = [NSString stringWithFormat:@"%@_%d_%d_%.0f_%.0f",
                      emoticon ? emoticon : @"", isDark ? 1 : 0, selected ? 1 : 0,
                      (double)size.width, (double)size.height];
    UIImage *cached = [sThemeCardCache objectForKey:ckey];
    if (cached) return cached;

    NSDictionary *spec = [MGTheme previewSpecForEmoticon:emoticon dark:isDark];
    NSUInteger acc = [[spec objectForKey:@"accent"] unsignedIntValue];
    if (acc == 0) acc = 0xFF3B30;
    UIColor *accent = MGPreviewColor(acc, 1.0f);

    NSArray *bcols = [spec objectForKey:@"bubbles"];
    NSUInteger cTop = (bcols.count > 0) ? [[bcols objectAtIndex:0] unsignedIntValue] : acc;
    NSUInteger cBot = (bcols.count > 0) ? [[bcols lastObject] unsignedIntValue] : acc;
    UIColor *outBubbleTop = MGPreviewColor(cTop, 1.0f);
    UIColor *outBubbleBot = MGPreviewColor(cBot, 1.0f);

    NSArray *wpCols = [spec objectForKey:@"wp"];
    int64_t patDoc = [[spec objectForKey:@"patternDocId"] longLongValue];
    NSInteger inten = [spec objectForKey:@"intensity"] ? [[spec objectForKey:@"intensity"] integerValue] : (isDark ? -40 : 50);

    UIImage *bgImg = [MGBubbleCache wallpaperImageForSize:size
                                                   colors:wpCols
                                             patternDocId:patDoc
                                                intensity:inten
                                                     dark:isDark];
    UIColor *inBubble = isDark ? [UIColor colorWithWhite:0.20f alpha:0.92f] : [UIColor whiteColor];

    UIGraphicsBeginImageContextWithOptions(size, NO, [UIScreen mainScreen].scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGRect box = CGRectInset(CGRectMake(0.0f, 0.0f, size.width, size.height), 2.0f, 2.0f);
    UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:16.0f];

    CGContextSaveGState(ctx);
    [bp addClip];
    if (bgImg) {
        [bgImg drawInRect:box];
    } else {
        [[UIColor colorWithWhite:(isDark ? 0.08f : 0.92f) alpha:1.0f] setFill];
        CGContextFillRect(ctx, box);
    }

    /* Outgoing bubble (top) */
    CGRect outRect = CGRectMake(box.origin.x + 10.0f, box.origin.y + 12.0f, box.size.width - 20.0f, 22.0f);
    UIBezierPath *outBp = [UIBezierPath bezierPathWithRoundedRect:outRect cornerRadius:11.0f];
    CGContextSaveGState(ctx);
    [outBp addClip];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    NSArray *cols = [NSArray arrayWithObjects:(id)outBubbleTop.CGColor, (id)outBubbleBot.CGColor, nil];
    CGFloat locs[2] = { 0.0f, 1.0f };
    CGGradientRef grad = CGGradientCreateWithColors(cs, (CFArrayRef)cols, locs);
    CGContextDrawLinearGradient(ctx, grad, CGPointMake(0.0f, outRect.origin.y), CGPointMake(0.0f, CGRectGetMaxY(outRect)), 0);
    CGGradientRelease(grad);
    CGColorSpaceRelease(cs);
    CGContextRestoreGState(ctx);

    /* Incoming bubble (middle) */
    CGRect inRect = CGRectMake(box.origin.x + 10.0f, box.origin.y + 40.0f, box.size.width - 20.0f, 20.0f);
    UIBezierPath *inBp = [UIBezierPath bezierPathWithRoundedRect:inRect cornerRadius:10.0f];
    [inBubble setFill];
    [inBp fill];

    /* Emoticon badge on bottom */
    UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(box.origin.x, box.size.height - 38.0f, box.size.width, 32.0f)];
    badge.text = emoticon;
    badge.font = [MGPlatform systemFontOfSize:24.0f bold:NO];
    badge.textAlignment = NSTextAlignmentCenter;
    badge.backgroundColor = [UIColor clearColor];
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, badge.frame.origin.x, badge.frame.origin.y);
    [badge.layer renderInContext:ctx];
    CGContextRestoreGState(ctx);
    [badge release];

    CGContextRestoreGState(ctx);

    if (selected) {
        [accent setStroke];
        bp.lineWidth = 3.0f;
        [bp stroke];
    } else {
        [[UIColor colorWithWhite:(isDark ? 1.0f : 0.0f) alpha:0.18f] setStroke];
        bp.lineWidth = 1.0f;
        [bp stroke];
    }

    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (out) [sThemeCardCache setObject:out forKey:ckey];
    return out;
}

+ (UIImage *)themeCardImageForKind:(MGThemeKind)kind
                         accentHex:(NSUInteger)accentHex
                          selected:(BOOL)selected
                              size:(CGSize)size {
    NSUInteger cardAcc = selected ? accentHex : [MGTheme defaultAccentForTheme:kind];
    UIColor *accent = [UIColor colorWithRed:((cardAcc >> 16) & 0xff) / 255.0f
                                      green:((cardAcc >> 8) & 0xff) / 255.0f
                                       blue:(cardAcc & 0xff) / 255.0f
                                      alpha:1.0f];
    BOOL isDark = (kind == MGThemeNight || kind == MGThemeOLED || kind == MGThemeTinted || kind == MGThemeCrimsonNight);
    MGWallpaperKind wp = [MGTheme defaultWallpaperForTheme:kind];
    UIImage *bgImg = (kind == MGThemeOLED)
        ? nil
        : [MGBubbleCache wallpaperImageForSize:CGSizeMake(96.0f, 86.0f) kind:wp dark:isDark];

    UIColor *bgTop = [UIColor colorWithRed:0.06f green:0.06f blue:0.07f alpha:1.0f];
    UIColor *bgBot = [UIColor blackColor];
    UIColor *inBubble = [UIColor whiteColor];
    UIColor *outBubble = accent;
    if (kind == MGThemeDay) {
        inBubble = [UIColor whiteColor];
        outBubble = [UIColor colorWithRed:0.85f green:0.99f blue:0.73f alpha:1.0f];
    } else if (kind == MGThemeNight) {
        inBubble = [UIColor colorWithRed:0.18f green:0.18f blue:0.20f alpha:1.0f];
        outBubble = [UIColor colorWithRed:0.19f green:0.35f blue:0.55f alpha:1.0f];
    } else if (kind == MGThemeOLED) {
        inBubble = [UIColor colorWithRed:0.14f green:0.14f blue:0.15f alpha:1.0f];
        outBubble = accent;
    } else if (kind == MGThemeDayBlue) {
        inBubble = [UIColor whiteColor];
        outBubble = [UIColor colorWithRed:0.12f green:0.56f blue:1.00f alpha:1.0f];
    } else if (kind == MGThemeTinted) {
        inBubble = [UIColor colorWithRed:0.15f green:0.22f blue:0.29f alpha:1.0f];
        outBubble = [UIColor colorWithRed:0.20f green:0.42f blue:0.65f alpha:1.0f];
    } else if (kind == MGThemePinkBlue) {
        inBubble = [UIColor whiteColor];
        outBubble = [UIColor colorWithRed:0.82f green:0.97f blue:0.99f alpha:1.0f];
    } else if (kind == MGThemePinkGold) {
        inBubble = [UIColor whiteColor];
        outBubble = [UIColor colorWithRed:1.00f green:0.95f blue:0.80f alpha:1.0f];
    } else if (kind == MGThemeForest) {
        inBubble = [UIColor whiteColor];
        outBubble = [UIColor colorWithRed:0.99f green:0.96f blue:0.84f alpha:1.0f];
    } else if (kind == MGThemeLavender) {
        inBubble = [UIColor whiteColor];
        outBubble = [UIColor colorWithRed:0.95f green:0.87f blue:0.99f alpha:1.0f];
    } else if (kind == MGThemeCrimsonNight) {
        inBubble = [UIColor colorWithRed:0.20f green:0.14f blue:0.14f alpha:1.0f];
        outBubble = [UIColor colorWithRed:0.78f green:0.22f blue:0.14f alpha:1.0f];
    }

    UIGraphicsBeginImageContextWithOptions(size, NO, [UIScreen mainScreen].scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGRect box = CGRectInset(CGRectMake(0.0f, 0.0f, size.width, size.height), 2.0f, 2.0f);
    UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:12.0f];

    CGContextSaveGState(ctx);
    [bp addClip];
    if (bgImg) {
        [bgImg drawInRect:box];
    } else {
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        NSArray *cols = [NSArray arrayWithObjects:(id)bgTop.CGColor, (id)bgBot.CGColor, nil];
        CGFloat locs[2] = { 0.0f, 1.0f };
        CGGradientRef grad = CGGradientCreateWithColors(cs, (CFArrayRef)cols, locs);
        CGContextDrawLinearGradient(ctx, grad, CGPointMake(0.0f, 0.0f), CGPointMake(size.width, size.height), 0);
        CGGradientRelease(grad);
        CGColorSpaceRelease(cs);
    }

    /* Mini incoming & outgoing bubbles inside the card thumbnail */
    [inBubble setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(box.origin.x + 8.0f, box.origin.y + 14.0f, box.size.width * 0.62f, 18.0f)
                                cornerRadius:8.0f] fill];
    [outBubble setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(box.origin.x + box.size.width * 0.30f, box.origin.y + 38.0f, box.size.width * 0.60f, 20.0f)
                                cornerRadius:8.0f] fill];
    CGContextRestoreGState(ctx);

    if (selected) {
        [accent setStroke];
        bp.lineWidth = 2.5f;
        [bp stroke];
    } else {
        [[UIColor colorWithWhite:(isDark ? 1.0f : 0.0f) alpha:0.15f] setStroke];
        bp.lineWidth = 1.0f;
        [bp stroke];
    }

    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

+ (UIImage *)colorSwatchImageWithHex:(NSUInteger)rgbHex selected:(BOOL)selected size:(CGFloat)size {
    UIColor *col = [UIColor colorWithRed:((rgbHex >> 16) & 0xff) / 255.0f
                                   green:((rgbHex >> 8) & 0xff) / 255.0f
                                    blue:(rgbHex & 0xff) / 255.0f
                                   alpha:1.0f];
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, [UIScreen mainScreen].scale);
    CGRect outer = CGRectMake(1.5f, 1.5f, size - 3.0f, size - 3.0f);
    if (selected) {
        [col setStroke];
        UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:outer];
        ring.lineWidth = 2.2f;
        [ring stroke];
        [col setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectInset(outer, 3.5f, 3.5f)] fill];
        UIImage *chk = [MGIconCatalog coloredIcon:MGIconCheckmark size:size * 0.42f color:[UIColor whiteColor]];
        if (chk) [chk drawInRect:CGRectMake((size - size * 0.42f) * 0.5f, (size - size * 0.42f) * 0.5f, size * 0.42f, size * 0.42f)];
    } else {
        [col setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectInset(outer, 1.5f, 1.5f)] fill];
    }
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

@end
