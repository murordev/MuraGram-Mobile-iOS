#import "MGEmojiPanelView.h"
#import "MGAnimation.h"
#import "MGEmojiLabel.h"
#import "MGIconCatalog.h"
#import "MGLottieView.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGTheme.h"
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>

typedef enum {
    MGEmojiTabEmoji = 0,
    MGEmojiTabStickers,
    MGEmojiTabGIFs
} MGEmojiTab;

static NSString *const kMGRecentEmojisKey = @"mg.recentEmojis.v1";

static BOOL MGEPVIsRu(void) {
    return [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
}

static BOOL MGEPVIsRenderable(NSString *emoji) {
    (void)emoji;
    return YES;
}

static NSArray *MGEPVFilterRenderable(NSString *spaceSeparated) {
    NSArray *raw = [spaceSeparated componentsSeparatedByString:@" "];
    NSMutableArray *kept = [NSMutableArray arrayWithCapacity:raw.count];
    for (NSString *e in raw) {
        if (!e.length) continue;
        if ([kept containsObject:e]) continue;
        if (!MGEPVIsRenderable(e)) continue;
        [kept addObject:e];
    }
    return kept;
}

static UIImage *MGEPVDrawIcon(NSString *kind, CGFloat size, UIColor *color) {
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [color setStroke];
    [color setFill];
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGFloat lw = MAX(1.5f, size * 0.08f);
    CGContextSetLineWidth(ctx, lw);

    if ([kind isEqualToString:@"backspace"]) {
        CGFloat x0 = size * 0.14f, x1 = size * 0.34f, x2 = size * 0.88f;
        CGFloat y0 = size * 0.24f, y1 = size * 0.76f, ym = size * 0.50f;
        CGContextMoveToPoint(ctx, x0, ym);
        CGContextAddLineToPoint(ctx, x1, y0);
        CGContextAddLineToPoint(ctx, x2, y0);
        CGContextAddLineToPoint(ctx, x2, y1);
        CGContextAddLineToPoint(ctx, x1, y1);
        CGContextClosePath(ctx);
        CGContextStrokePath(ctx);
        CGFloat cx = size * 0.58f, r = size * 0.11f;
        CGContextMoveToPoint(ctx, cx - r, ym - r);
        CGContextAddLineToPoint(ctx, cx + r, ym + r);
        CGContextMoveToPoint(ctx, cx + r, ym - r);
        CGContextAddLineToPoint(ctx, cx - r, ym + r);
        CGContextStrokePath(ctx);
    } else if ([kind isEqualToString:@"recent"]) {
        CGFloat r = size * 0.36f;
        CGContextStrokeEllipseInRect(ctx, CGRectMake(size * 0.5f - r, size * 0.5f - r, r * 2.0f, r * 2.0f));
        CGContextMoveToPoint(ctx, size * 0.5f, size * 0.28f);
        CGContextAddLineToPoint(ctx, size * 0.5f, size * 0.51f);
        CGContextAddLineToPoint(ctx, size * 0.65f, size * 0.60f);
        CGContextStrokePath(ctx);
    } else if ([kind isEqualToString:@"smile"]) {
        CGFloat r = size * 0.36f;
        CGContextStrokeEllipseInRect(ctx, CGRectMake(size * 0.5f - r, size * 0.5f - r, r * 2.0f, r * 2.0f));
        CGFloat ed = size * 0.085f;
        CGContextFillEllipseInRect(ctx, CGRectMake(size * 0.34f, size * 0.38f, ed, ed));
        CGContextFillEllipseInRect(ctx, CGRectMake(size * 0.575f, size * 0.38f, ed, ed));
        CGContextAddArc(ctx, size * 0.5f, size * 0.51f, size * 0.18f, (CGFloat)(0.18 * M_PI), (CGFloat)(0.82 * M_PI), 0);
        CGContextStrokePath(ctx);
    } else if ([kind isEqualToString:@"hand"]) {
        CGFloat r = size * 0.33f;
        CGContextStrokeEllipseInRect(ctx, CGRectMake(size * 0.5f - r, size * 0.5f - r, r * 2.0f, r * 2.0f));
        CGContextMoveToPoint(ctx, size * 0.5f, size * 0.32f);
        CGContextAddLineToPoint(ctx, size * 0.5f, size * 0.68f);
        CGContextMoveToPoint(ctx, size * 0.32f, size * 0.5f);
        CGContextAddLineToPoint(ctx, size * 0.68f, size * 0.5f);
        CGContextStrokePath(ctx);
    } else if ([kind isEqualToString:@"leaf"]) {
        CGContextMoveToPoint(ctx, size * 0.22f, size * 0.78f);
        CGContextAddQuadCurveToPoint(ctx, size * 0.22f, size * 0.24f, size * 0.78f, size * 0.22f);
        CGContextAddQuadCurveToPoint(ctx, size * 0.76f, size * 0.78f, size * 0.22f, size * 0.78f);
        CGContextStrokePath(ctx);
        CGContextMoveToPoint(ctx, size * 0.22f, size * 0.78f);
        CGContextAddLineToPoint(ctx, size * 0.60f, size * 0.40f);
        CGContextStrokePath(ctx);
    } else if ([kind isEqualToString:@"cup"]) {
        UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(size * 0.20f, size * 0.32f, size * 0.48f, size * 0.42f) cornerRadius:size * 0.12f];
        CGContextAddPath(ctx, body.CGPath);
        CGContextStrokePath(ctx);
        CGContextAddArc(ctx, size * 0.68f, size * 0.52f, size * 0.12f, (CGFloat)(-0.5 * M_PI), (CGFloat)(0.5 * M_PI), 0);
        CGContextStrokePath(ctx);
    } else if ([kind isEqualToString:@"ball"]) {
        CGFloat r = size * 0.36f;
        CGContextStrokeEllipseInRect(ctx, CGRectMake(size * 0.5f - r, size * 0.5f - r, r * 2.0f, r * 2.0f));
        CGContextMoveToPoint(ctx, size * 0.16f, size * 0.50f);
        CGContextAddLineToPoint(ctx, size * 0.84f, size * 0.50f);
        CGContextMoveToPoint(ctx, size * 0.50f, size * 0.16f);
        CGContextAddLineToPoint(ctx, size * 0.50f, size * 0.84f);
        CGContextStrokePath(ctx);
    } else if ([kind isEqualToString:@"plane"]) {
        CGContextMoveToPoint(ctx, size * 0.82f, size * 0.20f);
        CGContextAddLineToPoint(ctx, size * 0.18f, size * 0.48f);
        CGContextAddLineToPoint(ctx, size * 0.42f, size * 0.56f);
        CGContextAddLineToPoint(ctx, size * 0.52f, size * 0.82f);
        CGContextClosePath(ctx);
        CGContextStrokePath(ctx);
    } else if ([kind isEqualToString:@"bulb"]) {
        CGFloat r = size * 0.26f;
        CGContextAddArc(ctx, size * 0.5f, size * 0.40f, r, (CGFloat)(0.75 * M_PI), (CGFloat)(2.25 * M_PI), 0);
        CGContextAddLineToPoint(ctx, size * 0.60f, size * 0.68f);
        CGContextAddLineToPoint(ctx, size * 0.40f, size * 0.68f);
        CGContextClosePath(ctx);
        CGContextStrokePath(ctx);
        CGContextMoveToPoint(ctx, size * 0.42f, size * 0.78f);
        CGContextAddLineToPoint(ctx, size * 0.58f, size * 0.78f);
        CGContextStrokePath(ctx);
    } else if ([kind isEqualToString:@"heart"]) {
        CGContextMoveToPoint(ctx, size * 0.5f, size * 0.78f);
        CGContextAddCurveToPoint(ctx, size * 0.14f, size * 0.54f, size * 0.14f, size * 0.24f, size * 0.36f, size * 0.24f);
        CGContextAddCurveToPoint(ctx, size * 0.45f, size * 0.24f, size * 0.5f, size * 0.34f, size * 0.5f, size * 0.34f);
        CGContextAddCurveToPoint(ctx, size * 0.5f, size * 0.34f, size * 0.55f, size * 0.24f, size * 0.64f, size * 0.24f);
        CGContextAddCurveToPoint(ctx, size * 0.86f, size * 0.24f, size * 0.86f, size * 0.54f, size * 0.5f, size * 0.78f);
        CGContextStrokePath(ctx);
    } else if ([kind isEqualToString:@"gif"]) {
        UIBezierPath *box = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(size * 0.08f, size * 0.22f, size * 0.84f, size * 0.56f)
                                                        cornerRadius:size * 0.16f];
        CGContextAddPath(ctx, box.CGPath);
        CGContextStrokePath(ctx);
        UIFont *f = [MGPlatform systemFontOfSize:size * 0.34f bold:YES];
        NSString *t = @"GIF";
        CGSize ts = [t sizeWithFont:f];
        [t drawAtPoint:CGPointMake(floorf((size - ts.width) * 0.5f), floorf((size - ts.height) * 0.5f)) withFont:f];
    } else if ([kind isEqualToString:@"sticker"]) {
        CGFloat d = size * 0.74f;
        CGFloat x = (size - d) * 0.5f, y = (size - d) * 0.5f;
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y, d, d) cornerRadius:size * 0.22f];
        CGContextAddPath(ctx, p.CGPath);
        CGContextStrokePath(ctx);
        CGContextMoveToPoint(ctx, x + d * 0.56f, y + d);
        CGContextAddLineToPoint(ctx, x + d, y + d * 0.56f);
        CGContextStrokePath(ctx);
    }

    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

#pragma mark - Pack Group Model

@interface MGEPVStickerPack : NSObject
@property (nonatomic, retain) MGStickerSetItem *setInfo;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, retain) NSArray *items; /* MGMessageItem */
@property (nonatomic, assign) BOOL isRecent;
@property (nonatomic, assign) BOOL loaded;
@end

@implementation MGEPVStickerPack
@synthesize setInfo = _setInfo, title = _title, items = _items, isRecent = _isRecent, loaded = _loaded;
- (void)dealloc {
    [_setInfo release];
    [_title release];
    [_items release];
    [super dealloc];
}
@end

#pragma mark - Sticker Row Cell (5 per row)

@protocol MGEPVRowDelegate <NSObject>
- (void)epvRowDidTapSection:(NSInteger)section itemIndex:(NSInteger)itemIdx;
@end

#pragma mark - Emoji Row Cell (8 or 9 per row, virtualized PNG rendering)

@interface MGEPVEmojiRowCell : UITableViewCell {
    NSMutableArray *_btns;
    NSString *_emojis[9];
}
@property (nonatomic, retain) NSArray *buttons;
@property (nonatomic, assign) NSUInteger perRow;
@property (nonatomic, assign) id target;
@property (nonatomic, assign) SEL action;
- (void)setEmoji:(NSString *)emoji atSlot:(NSUInteger)slot imgSize:(CGFloat)imgSize;
@end

@implementation MGEPVEmojiRowCell
@synthesize buttons = _btns, perRow = _perRow, target = _target, action = _action;

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        _perRow = 8;
        _btns = [[NSMutableArray alloc] initWithCapacity:9];
        for (int i = 0; i < 9; ++i) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.backgroundColor = [UIColor clearColor];
            b.imageView.contentMode = UIViewContentModeScaleAspectFit;
            b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
            b.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
            b.tag = i;
            [b addTarget:self action:@selector(onTap:) forControlEvents:UIControlEventTouchUpInside];
            [self.contentView addSubview:b];
            [_btns addObject:b];
        }
    }
    return self;
}

- (void)dealloc {
    for (int i = 0; i < 9; ++i) {
        [_emojis[i] release];
        _emojis[i] = nil;
    }
    [_btns release];
    [super dealloc];
}

- (void)setEmoji:(NSString *)emoji atSlot:(NSUInteger)slot imgSize:(CGFloat)imgSize {
    if (slot >= 9) return;
    UIButton *btn = [_btns objectAtIndex:slot];
    if (!emoji.length) {
        btn.hidden = YES;
        [_emojis[slot] release];
        _emojis[slot] = nil;
        [btn setImage:nil forState:UIControlStateNormal];
        [btn setTitle:nil forState:UIControlStateNormal];
        return;
    }
    btn.hidden = NO;
    if (_emojis[slot] && [_emojis[slot] isEqualToString:emoji]) {
        return;
    }
    [_emojis[slot] release];
    _emojis[slot] = [emoji copy];
    UIImage *im = MGEmojiImageForSequence(emoji, imgSize);
    if (im) {
        [btn setImage:im forState:UIControlStateNormal];
        [btn setTitle:nil forState:UIControlStateNormal];
    } else {
        [btn setImage:nil forState:UIControlStateNormal];
        btn.titleLabel.font = [MGPlatform systemFontOfSize:imgSize bold:NO];
        [btn setTitle:emoji forState:UIControlStateNormal];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat padX = 6.0f;
    NSUInteger cols = (_perRow == 9) ? 9 : 8;
    CGFloat cellSz = floorf((b.size.width - padX * 2.0f) / (CGFloat)cols);
    CGFloat h = b.size.height;
    for (NSUInteger i = 0; i < 9; ++i) {
        UIButton *btn = [_btns objectAtIndex:i];
        if (i >= cols) {
            btn.hidden = YES;
            continue;
        }
        btn.frame = CGRectMake(padX + (CGFloat)i * cellSz, 0.0f, cellSz, h);
    }
}

- (void)onTap:(UIButton *)btn {
    if (btn.tag < 0 || btn.tag >= 9) return;
    NSString *e = _emojis[btn.tag];
    if (!e.length) return;
    if (_target && _action && [_target respondsToSelector:_action]) {
        [MGAnimation bounceView:btn scale:1.22f duration:0.16];
        [_target performSelector:_action withObject:e];
    }
}

@end

@interface MGEPVStickerRowCell : UITableViewCell {
    NSMutableArray *_btns;
    int64_t _docIds[5];
}
@property (nonatomic, retain) NSArray *buttons;
@property (nonatomic, assign) NSInteger sectionIndex;
@property (nonatomic, assign) NSInteger baseIndex;
@property (nonatomic, assign) id<MGEPVRowDelegate> delegate;
- (int64_t)docIdAtSlot:(int)slot;
- (void)setDocId:(int64_t)docId atSlot:(int)slot;
@end

@implementation MGEPVStickerRowCell
@synthesize buttons = _btns, sectionIndex = _sectionIndex, baseIndex = _baseIndex, delegate = _delegate;

- (int64_t)docIdAtSlot:(int)slot {
    if (slot < 0 || slot >= 5) return 0;
    return _docIds[slot];
}

- (void)setDocId:(int64_t)docId atSlot:(int)slot {
    if (slot < 0 || slot >= 5) return;
    _docIds[slot] = docId;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        _btns = [[NSMutableArray alloc] initWithCapacity:5];
        for (int i = 0; i < 5; ++i) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.backgroundColor = [UIColor clearColor];
            b.imageView.contentMode = UIViewContentModeScaleAspectFit;
            b.tag = i;
            [b addTarget:self action:@selector(onTap:) forControlEvents:UIControlEventTouchUpInside];
            [MGAnimation attachPressBounceToButton:b targetView:b];
            [self.contentView addSubview:b];
            [_btns addObject:b];
        }
    }
    return self;
}

- (void)dealloc {
    [_btns release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat pad = 8.0f;
    CGFloat gap = 6.0f;
    CGFloat cellW = floorf((b.size.width - pad * 2.0f - gap * 4.0f) / 5.0f);
    CGFloat h = MAX(20.0f, b.size.height - 6.0f);
    for (int i = 0; i < 5; ++i) {
        UIButton *btn = [_btns objectAtIndex:(NSUInteger)i];
        btn.frame = CGRectMake(pad + (CGFloat)i * (cellW + gap), 3.0f, cellW, h);
    }
}

- (void)onTap:(UIButton *)btn {
    if ([_delegate respondsToSelector:@selector(epvRowDidTapSection:itemIndex:)]) {
        [_delegate epvRowDidTapSection:_sectionIndex itemIndex:(_baseIndex + btn.tag)];
    }
}

@end

#pragma mark - GIF Row Cell (3 per row, crisp Telegram style)

@interface MGEPVGifRowCell : UITableViewCell {
    NSMutableArray *_btns;
    NSMutableArray *_badges;
    int64_t _docIds[3];
}
@property (nonatomic, retain) NSArray *buttons;
@property (nonatomic, assign) NSInteger baseIndex;
@property (nonatomic, assign) id<MGEPVRowDelegate> delegate;
- (int64_t)docIdAtSlot:(int)slot;
- (void)setDocId:(int64_t)docId atSlot:(int)slot;
@end

@implementation MGEPVGifRowCell
@synthesize buttons = _btns, baseIndex = _baseIndex, delegate = _delegate;

- (int64_t)docIdAtSlot:(int)slot {
    if (slot < 0 || slot >= 3) return 0;
    return _docIds[slot];
}

- (void)setDocId:(int64_t)docId atSlot:(int)slot {
    if (slot < 0 || slot >= 3) return;
    _docIds[slot] = docId;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        _btns = [[NSMutableArray alloc] initWithCapacity:3];
        _badges = [[NSMutableArray alloc] initWithCapacity:3];
        for (int i = 0; i < 3; ++i) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.backgroundColor = [UIColor colorWithWhite:0.5f alpha:0.15f];
            b.imageView.contentMode = UIViewContentModeScaleAspectFill;
            b.layer.cornerRadius = 8.0f;
            b.layer.masksToBounds = YES;
            b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentFill;
            b.contentVerticalAlignment = UIControlContentVerticalAlignmentFill;
            b.tag = i;
            [b addTarget:self action:@selector(onTap:) forControlEvents:UIControlEventTouchUpInside];
            [MGAnimation attachPressBounceToButton:b targetView:b];
            [self.contentView addSubview:b];
            [_btns addObject:b];

            UILabel *gb = [[UILabel alloc] initWithFrame:CGRectZero];
            gb.text = @"GIF";
            gb.font = [MGPlatform systemFontOfSize:9.0f bold:YES];
            gb.textColor = [UIColor whiteColor];
            gb.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.52f];
            gb.textAlignment = NSTextAlignmentCenter;
            gb.layer.cornerRadius = 4.0f;
            gb.layer.masksToBounds = YES;
            gb.userInteractionEnabled = NO;
            [b addSubview:gb];
            [_badges addObject:gb];
            [gb release];
        }
    }
    return self;
}

- (void)dealloc {
    [_btns release];
    [_badges release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat pad = 6.0f;
    CGFloat gap = 4.0f;
    CGFloat cellW = floorf((b.size.width - pad * 2.0f - gap * 2.0f) / 3.0f);
    CGFloat h = MAX(20.0f, b.size.height - gap);
    for (int i = 0; i < 3; ++i) {
        UIButton *btn = [_btns objectAtIndex:(NSUInteger)i];
        CGFloat x = pad + (CGFloat)i * (cellW + gap);
        CGFloat w = (i == 2) ? (b.size.width - pad - x) : cellW;
        btn.frame = CGRectMake(x, 0.0f, w, h);
        UILabel *gb = [_badges objectAtIndex:(NSUInteger)i];
        gb.frame = CGRectMake(5.0f, h - 18.0f, 24.0f, 13.0f);
    }
}

- (void)onTap:(UIButton *)btn {
    if ([_delegate respondsToSelector:@selector(epvRowDidTapSection:itemIndex:)]) {
        [_delegate epvRowDidTapSection:0 itemIndex:(_baseIndex + btn.tag)];
    }
}

@end

#pragma mark - MGEmojiPanelView

@interface MGEmojiPanelView () <UITableViewDataSource, UITableViewDelegate, UIScrollViewDelegate, MGEPVRowDelegate> {
    UIView *_topSep;

    /* Top strip (EntityKeyboardTopPanelComponent): Emoji categories OR Sticker pack thumbs */
    UIView *_topBarBg;
    UIScrollView *_topStrip;
    UIView *_topActivePill;
    UIView *_topSepBottom;
    NSMutableArray *_emojiCatBtns;
    NSMutableArray *_packStripBtns;
    NSInteger _activeEmojiCat;
    NSInteger _activePackIdx;

    /* Content pages */
    UITableView *_emojiTable;
    NSArray *_emojiCatsCache;
    UITableView *_stickersTable;
    UITableView *_gifsTable;
    UIActivityIndicatorView *_spinner;
    UILabel *_emptyLabel;

    /* Bottom floating pill bar with smooth gradient fade */
    UIView *_bottomFadeHost;
    CAGradientLayer *_bottomFadeGrad;
    UIView *_tabPill;
    UIView *_tabLens;
    UIButton *_tabEmojiBtn;
    UIButton *_tabStickersBtn;
    UIButton *_tabGifsBtn;
    MGLottieView *_stickerTabLottie;
    BOOL _hasStickerLottie;
    UIButton *_backspaceBtn;
    NSTimer *_backspaceTimer;

    MGEmojiTab _activeTab;
    NSArray *_baseCategories;
    NSMutableArray *_recentEmojis;
    NSUInteger _emojiPerRow;

    /* Sticker packs & GIFs */
    NSMutableArray *_packs; /* MGEPVStickerPack */
    NSMutableArray *_gifs;  /* MGMessageItem */
    NSCache *_fastThumbCache; /* @(docId) -> UIImage (real thumb only; blur never cached here) */
    NSMutableSet *_requestedDocIds;
    NSMutableSet *_pendingThumbDocIds;
    BOOL _loadingPacks;
    BOOL _packsRequested;
    BOOL _gifsRequested;
    BOOL _loadingNextPack;
    BOOL _isScrollingMedia;
    BOOL _needsDeferredPackReload;
    BOOL _thumbFlushScheduled;
    BOOL _packReloadScheduled;
    NSUInteger _nextPackToLoad;
    BOOL _ignoreScrollSpy;
}
@end

@implementation MGEmojiPanelView

@synthesize onPickEmoji = _onPickEmoji;
@synthesize onTapBackspace = _onTapBackspace;
@synthesize onPickSticker = _onPickSticker;
@synthesize onPickGIF = _onPickGIF;

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_backspaceTimer invalidate];
    [_backspaceTimer release];
    [_topSep release];
    [_topBarBg release];
    [_topStrip release];
    [_topActivePill release];
    [_topSepBottom release];
    [_emojiCatBtns release];
    [_packStripBtns release];
    [_emojiTable release];
    [_emojiCatsCache release];
    [_stickersTable release];
    [_gifsTable release];
    [_spinner release];
    [_emptyLabel release];
    [_bottomFadeHost release];
    [_bottomFadeGrad release];
    [_tabPill release];
    [_tabLens release];
    [_tabEmojiBtn release];
    [_tabStickersBtn release];
    [_tabGifsBtn release];
    [_stickerTabLottie release];
    [_backspaceBtn release];
    [_baseCategories release];
    [_recentEmojis release];
    [_packs release];
    [_gifs release];
    [_fastThumbCache release];
    [_requestedDocIds release];
    [_pendingThumbDocIds release];
    [_onPickEmoji release];
    [_onTapBackspace release];
    [_onPickSticker release];
    [_onPickGIF release];
    [super dealloc];
}

- (NSArray *)buildBaseCategories {
    BOOL ru = MGEPVIsRu();
    struct {
        NSString *titleRu;
        NSString *titleEn;
        NSString *iconKey;
        NSString *emojis;
    } defs[] = {
        { @"Смайлы и эмоции", @"Smileys & Emotion", @"smile",
          @"😀 😃 😄 😁 😆 😅 😂 🤣 😊 😇 🙂 🙃 😉 😌 😍 🥰 😘 😗 😙 😚 😋 😛 😝 😜 🤪 🤨 🧐 🤓 😎 🤩 🥳 😏 😒 😞 😔 😟 😕 🙁 😣 😖 😫 😩 🥺 😢 😭 😤 😠 😡 🤬 🤯 😳 🥵 🥶 😱 😨 😰 😥 😓 🤗 🤔 🤭 🤫 🤥 😶 😐 😑 😬 🙄 😯 😦 😧 😮 😲 🥱 😴 🤤 😪 😵 🤐 🥴 🤢 🤮 🤧 😷 🤒 🤕 🤑 🤠 😈 👿 👹 👺 🤡 💩 👻 💀 ☠️ 👽 👾 🤖 🎃 😺 😸 😹 😻 😼 😽 🙀 😿 😾" },
        { @"Жесты и люди", @"People & Body", @"hand",
          @"👐 🤲 🤝 🙏 ✌️ 🤞 🤟 🤘 👌 👍 👎 👊 ✊ 🤛 🤜 👏 🙌 🖐 ✋ 🤚 🖖 👋 🤙 💪 🦵 🦶 👂 👃 👁 👀 🧠 🦷 👅 👄 💋" },
        { @"Животные и природа", @"Animals & Nature", @"leaf",
          @"🐶 🐱 🐭 🐹 🐰 🦊 🐻 🐼 🐨 🐯 🦁 🐮 🐷 🐸 🐵 🙈 🙉 🙊 🐔 🐧 🐦 🦆 🦅 🦉 🦇 🐺 🐗 🐴 🦄 🐝 🐛 🦋 🐌 🐞 🐢 🐍 🦎 🦖 🦕 🐙 🦑 🦐 🦀 🐡 🐠 🐟 🐬 🐳 🐋 🦈 🐊 🐅 🐆 🦓 🦍 🐘 🦛 🦏 🐪 🐫 🦒 🦘 🌹 🌸 🌺 🌻 🌼 🌷 🌱 🌲 🌳 🌴 🌵 🍀 🍁 🍂 🍃 🌍 🌙 ⭐ 🌟 ✨ ⚡ 🔥 🌈 ☀️ ❄️" },
        { @"Еда и напитки", @"Food & Drink", @"cup",
          @"🍏 🍎 🍐 🍊 🍋 🍌 🍉 🍇 🍓 🍈 🍒 🍑 🥭 🍍 🥥 🥝 🍅 🍆 🥑 🥦 🥒 🌶 🌽 🥕 🥔 🥐 🍞 🥖 🥨 🧀 🥚 🍳 🥞 🥓 🥩 🍗 🍖 🌭 🍔 🍟 🍕 🥪 🌮 🌯 🍜 🍝 🍣 🍱 🍤 🍦 🍧 🍨 🍩 🍪 🎂 🍰 🧁 🍫 🍬 🍭 🍯 ☕ 🍵 🥤 🍺 🍻 🥂 🍷 🥃 🍸 🍹" },
        { @"Спорт и активности", @"Activities", @"ball",
          @"⚽ 🏀 🏈 ⚾ 🥎 🎾 🏐 🏉 🎱 🏓 🏸 🏒 🥊 🥋 ⛳ 🎯 🎣 🎮 🎲 🧩 ♟ 🎭 🎨 🎤 🎧 🎼 🎹 🎸 🎺 🎻 🎬 🏆 🥇 🥈 🥉 🏅" },
        { @"Путешествия и места", @"Travel & Places", @"plane",
          @"🚗 🚕 🚙 🚌 🚎 🏎 🚓 🚑 🚒 🚚 🚜 🚲 🛵 🏍 🚂 🚆 🚇 ✈️ 🚀 🛸 🚁 ⛵ 🚤 🚢 ⚓ 🏠 🏡 🏢 🏥 🏦 🏨 🏪 🏫 🏰 🗼 🗽 ⛽ 🏖 🏜 🏝 🏔 🌋" },
        { @"Предметы", @"Objects", @"bulb",
          @"⌚ 📱 💻 ⌨️ 🖥 🖨 🖱 📷 📸 📹 🎥 📞 ☎️ 📺 📻 ⏰ 💡 🔦 🕯 💸 💵 💶 💷 💰 💳 💎 🔧 🔨 ⚙️ 🔑 🗝 🔒 🔓 📦 📫 ✏️ ✒️ 📝 📁 📂 📅 📆 📈 📉 📋 📌 📍 📎 ✂️ 🗑" },
        { @"Символы", @"Symbols", @"heart",
          @"❤️ 🧡 💛 💚 💙 💜 🖤 🤍 💔 ❣️ 💕 💞 💓 💗 💖 💘 💝 💟 ☮️ ✝️ ☪️ ☯️ ♻️ ✅ ❌ ⭕ 🛑 ⛔ 📛 🚫 💯 💢 ❗️ ❓ ‼️ ⁉️ ⚠️ 🔱 ⚜️ 🔰 ✳️ ❇️ 🌐 💠 💤 🎵 🎶 🔔 🔕 ➕ ➖ ✖️ ➗" }
    };
    NSMutableArray *out = [NSMutableArray array];
    for (size_t i = 0; i < sizeof(defs) / sizeof(defs[0]); ++i) {
        NSArray *list = MGEPVFilterRenderable(defs[i].emojis);
        if (list.count == 0) continue;
        [out addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                        (ru ? defs[i].titleRu : defs[i].titleEn), @"title",
                        defs[i].iconKey, @"iconKey",
                        list, @"emojis",
                        nil]];
    }
    return out;
}

- (NSArray *)effectiveEmojiCategories {
    if (_emojiCatsCache) return _emojiCatsCache;
    NSMutableArray *all = [NSMutableArray array];
    if (_recentEmojis.count > 0) {
        [all addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                        (MGEPVIsRu() ? @"Недавние" : @"Frequently Used"), @"title",
                        @"recent", @"iconKey",
                        [NSArray arrayWithArray:_recentEmojis], @"emojis",
                        nil]];
    }
    [all addObjectsFromArray:_baseCategories];
    _emojiCatsCache = [all retain];
    return _emojiCatsCache;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _activeTab = MGEmojiTabEmoji;
        _emojiPerRow = 8;
        _baseCategories = [[self buildBaseCategories] retain];
        _recentEmojis = [[NSMutableArray alloc] init];
        NSArray *savedRecent = [[NSUserDefaults standardUserDefaults] arrayForKey:kMGRecentEmojisKey];
        if ([savedRecent isKindOfClass:[NSArray class]]) {
            for (id x in savedRecent) {
                if ([x isKindOfClass:[NSString class]] && [(NSString *)x length] > 0) {
                    [_recentEmojis addObject:x];
                }
            }
        }
        _emojiCatBtns = [[NSMutableArray alloc] init];
        _packStripBtns = [[NSMutableArray alloc] init];
        _packs = [[NSMutableArray alloc] init];
        _gifs = [[NSMutableArray alloc] init];
        _fastThumbCache = [[NSCache alloc] init];
        [_fastThumbCache setCountLimit:([MGPlatform deviceTier] == MG_TIER_LOW ? 40 : 80)];
        _requestedDocIds = [[NSMutableSet alloc] init];
        _pendingThumbDocIds = [[NSMutableSet alloc] init];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onMemoryWarning)
                                                     name:UIApplicationDidReceiveMemoryWarningNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onStickerSetsUpdated:)
                                                     name:MGSessionStickerSetsDidUpdateNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onSavedGifsUpdated:)
                                                     name:MGSessionSavedGifsDidUpdateNotification
                                                   object:nil];

        self.clipsToBounds = YES;

        _topSep = [[UIView alloc] initWithFrame:CGRectZero];
        [self addSubview:_topSep];

        _topBarBg = [[UIView alloc] initWithFrame:CGRectZero];
        [self addSubview:_topBarBg];

        _topStrip = [[UIScrollView alloc] initWithFrame:CGRectZero];
        _topStrip.showsHorizontalScrollIndicator = NO;
        _topStrip.showsVerticalScrollIndicator = NO;
        _topStrip.backgroundColor = [UIColor clearColor];
        [_topBarBg addSubview:_topStrip];

        _topActivePill = [[UIView alloc] initWithFrame:CGRectZero];
        _topActivePill.layer.cornerRadius = 15.0f;
        _topActivePill.layer.masksToBounds = YES;
        _topActivePill.userInteractionEnabled = NO;
        [_topStrip addSubview:_topActivePill];

        _topSepBottom = [[UIView alloc] initWithFrame:CGRectZero];
        [_topBarBg addSubview:_topSepBottom];

        /* Emoji virtualized table (zero clipping, instant open, minimal RAM) */
        _emojiTable = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
        _emojiTable.backgroundColor = [UIColor clearColor];
        _emojiTable.separatorStyle = UITableViewCellSeparatorStyleNone;
        _emojiTable.dataSource = self;
        _emojiTable.delegate = self;
        [self addSubview:_emojiTable];

        /* Stickers table (all packs grouped by section!) */
        _stickersTable = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
        _stickersTable.backgroundColor = [UIColor clearColor];
        _stickersTable.separatorStyle = UITableViewCellSeparatorStyleNone;
        _stickersTable.dataSource = self;
        _stickersTable.delegate = self;
        _stickersTable.hidden = YES;
        [self addSubview:_stickersTable];

        /* GIFs table */
        _gifsTable = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
        _gifsTable.backgroundColor = [UIColor clearColor];
        _gifsTable.separatorStyle = UITableViewCellSeparatorStyleNone;
        _gifsTable.dataSource = self;
        _gifsTable.delegate = self;
        _gifsTable.hidden = YES;
        [self addSubview:_gifsTable];

        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
        _spinner.hidesWhenStopped = YES;
        [self addSubview:_spinner];

        _emptyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _emptyLabel.backgroundColor = [UIColor clearColor];
        _emptyLabel.textAlignment = NSTextAlignmentCenter;
        _emptyLabel.numberOfLines = 0;
        _emptyLabel.font = [MGPlatform systemFontOfSize:14.0f bold:NO];
        _emptyLabel.hidden = YES;
        [self addSubview:_emptyLabel];

        /* Soft gradient fade behind floating bottom switcher (like EntityKeyboard) */
        _bottomFadeHost = [[UIView alloc] initWithFrame:CGRectZero];
        _bottomFadeHost.userInteractionEnabled = NO;
        _bottomFadeGrad = [[CAGradientLayer alloc] init];
        _bottomFadeGrad.startPoint = CGPointMake(0.5f, 0.0f);
        _bottomFadeGrad.endPoint = CGPointMake(0.5f, 1.0f);
        [_bottomFadeHost.layer addSublayer:_bottomFadeGrad];
        [self addSubview:_bottomFadeHost];

        _tabPill = [[UIView alloc] initWithFrame:CGRectZero];
        _tabPill.layer.borderWidth = 0.5f;
        _tabPill.layer.shadowColor = [UIColor blackColor].CGColor;
        _tabPill.layer.shadowOpacity = 0.16f;
        _tabPill.layer.shadowRadius = 10.0f;
        _tabPill.layer.shadowOffset = CGSizeMake(0.0f, 3.0f);
        [self addSubview:_tabPill];

        _tabLens = [[UIView alloc] initWithFrame:CGRectZero];
        _tabLens.userInteractionEnabled = NO;
        [_tabPill addSubview:_tabLens];

        _tabEmojiBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _tabEmojiBtn.tag = MGEmojiTabEmoji;
        [_tabEmojiBtn addTarget:self action:@selector(onTabTap:) forControlEvents:UIControlEventTouchUpInside];
        [_tabPill addSubview:_tabEmojiBtn];

        _tabStickersBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _tabStickersBtn.tag = MGEmojiTabStickers;
        [_tabStickersBtn addTarget:self action:@selector(onTabTap:) forControlEvents:UIControlEventTouchUpInside];
        [_tabPill addSubview:_tabStickersBtn];

        _stickerTabLottie = [[MGLottieView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 24.0f, 24.0f)];
        _stickerTabLottie.userInteractionEnabled = NO;
        _stickerTabLottie.loopCount = 1;
        _hasStickerLottie = [_stickerTabLottie loadBundledTGSNamed:@"TabSticker"];
        if (_hasStickerLottie) [_tabStickersBtn addSubview:_stickerTabLottie];

        _tabGifsBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _tabGifsBtn.tag = MGEmojiTabGIFs;
        [_tabGifsBtn addTarget:self action:@selector(onTabTap:) forControlEvents:UIControlEventTouchUpInside];
        [_tabPill addSubview:_tabGifsBtn];

        _backspaceBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _backspaceBtn.layer.borderWidth = 0.5f;
        _backspaceBtn.layer.shadowColor = [UIColor blackColor].CGColor;
        _backspaceBtn.layer.shadowOpacity = 0.16f;
        _backspaceBtn.layer.shadowRadius = 10.0f;
        _backspaceBtn.layer.shadowOffset = CGSizeMake(0.0f, 3.0f);
        [_backspaceBtn addTarget:self action:@selector(onBackspace) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onBackspaceLongPress:)];
        lp.minimumPressDuration = 0.35;
        [_backspaceBtn addGestureRecognizer:lp];
        [lp release];
        [MGAnimation attachPressBounceToButton:_backspaceBtn targetView:_backspaceBtn];
        [self addSubview:_backspaceBtn];

        [self applyTheme];
        [self rebuildTopStripAnimated:NO];
    }
    return self;
}

- (void)applyTheme {
    MGTheme *th = [MGTheme current];
    UIColor *bg = th.isDark
        ? [UIColor colorWithRed:0.09f green:0.09f blue:0.10f alpha:1.0f]
        : [UIColor colorWithRed:0.93f green:0.94f blue:0.96f alpha:1.0f];
    self.backgroundColor = bg;
    _topBarBg.backgroundColor = th.isDark
        ? [UIColor colorWithRed:0.11f green:0.11f blue:0.12f alpha:0.96f]
        : [UIColor colorWithRed:0.97f green:0.97f blue:0.98f alpha:0.96f];
    _topSep.backgroundColor = th.separatorColor;
    _topSepBottom.backgroundColor = th.separatorColor;
    _topActivePill.backgroundColor = th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.12f]
        : [UIColor colorWithWhite:0.0f alpha:0.07f];
    _emptyLabel.textColor = th.secondaryTextColor;
    _spinner.activityIndicatorViewStyle = th.isDark ? UIActivityIndicatorViewStyleWhite : UIActivityIndicatorViewStyleGray;

    _bottomFadeGrad.colors = [NSArray arrayWithObjects:
                              (id)[bg colorWithAlphaComponent:0.0f].CGColor,
                              (id)[bg colorWithAlphaComponent:0.90f].CGColor,
                              (id)[bg colorWithAlphaComponent:1.0f].CGColor,
                              nil];
    _bottomFadeGrad.locations = [NSArray arrayWithObjects:
                                 [NSNumber numberWithFloat:0.0f],
                                 [NSNumber numberWithFloat:0.55f],
                                 [NSNumber numberWithFloat:1.0f],
                                 nil];

    UIColor *pillBg = th.isDark
        ? [UIColor colorWithRed:0.17f green:0.17f blue:0.19f alpha:0.96f]
        : [UIColor colorWithWhite:1.0f alpha:0.97f];
    CGColorRef border = th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.15f].CGColor
        : [UIColor colorWithWhite:0.0f alpha:0.08f].CGColor;
    _tabPill.backgroundColor = pillBg;
    _tabPill.layer.borderColor = border;
    _backspaceBtn.backgroundColor = pillBg;
    _backspaceBtn.layer.borderColor = border;
    _tabLens.backgroundColor = th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.14f]
        : [UIColor colorWithWhite:0.0f alpha:0.075f];

    [self updateTabIcons];
    [self updateTopStripIcons];
    [_stickersTable reloadData];
    [_gifsTable reloadData];
}

- (void)updateTabIcons {
    MGTheme *th = [MGTheme current];
    UIColor *onCol = th.accentColor;
    UIColor *offCol = th.secondaryTextColor;
    [_tabEmojiBtn setImage:MGEPVDrawIcon(@"smile", 22.0f, (_activeTab == MGEmojiTabEmoji) ? onCol : offCol) forState:UIControlStateNormal];
    if (_hasStickerLottie) {
        _stickerTabLottie.tintColorOverride = (_activeTab == MGEmojiTabStickers) ? onCol : offCol;
    } else {
        [_tabStickersBtn setImage:MGEPVDrawIcon(@"sticker", 22.0f, (_activeTab == MGEmojiTabStickers) ? onCol : offCol) forState:UIControlStateNormal];
    }
    [_tabGifsBtn setImage:MGEPVDrawIcon(@"gif", 24.0f, (_activeTab == MGEmojiTabGIFs) ? onCol : offCol) forState:UIControlStateNormal];
    [_backspaceBtn setImage:MGEPVDrawIcon(@"backspace", 21.0f, th.primaryTextColor) forState:UIControlStateNormal];
}

#pragma mark - Top Strip (Categories OR ALL Sticker Packs)

- (void)rebuildTopStripAnimated:(BOOL)animated {
    (void)animated;
    for (UIButton *b in _emojiCatBtns) [b removeFromSuperview];
    [_emojiCatBtns removeAllObjects];
    for (UIButton *b in _packStripBtns) [b removeFromSuperview];
    [_packStripBtns removeAllObjects];

    MGTheme *th = [MGTheme current];
    if (_activeTab == MGEmojiTabEmoji) {
        NSArray *cats = [self effectiveEmojiCategories];
        for (NSUInteger i = 0; i < cats.count; ++i) {
            NSDictionary *c = [cats objectAtIndex:i];
            NSString *iconKey = [c objectForKey:@"iconKey"];
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.tag = (NSInteger)i;
            btn.backgroundColor = [UIColor clearColor];
            UIColor *col = ((NSInteger)i == _activeEmojiCat) ? th.accentColor : th.secondaryTextColor;
            [btn setImage:MGEPVDrawIcon(iconKey, 20.0f, col) forState:UIControlStateNormal];
            [btn addTarget:self action:@selector(onEmojiCategoryTap:) forControlEvents:UIControlEventTouchUpInside];
            [_topStrip addSubview:btn];
            [_emojiCatBtns addObject:btn];
        }
        _topActivePill.hidden = (_emojiCatBtns.count == 0);
    } else if (_activeTab == MGEmojiTabStickers) {
        for (NSUInteger i = 0; i < _packs.count; ++i) {
            MGEPVStickerPack *p = [_packs objectAtIndex:i];
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.tag = (NSInteger)i;
            btn.backgroundColor = [UIColor clearColor];
            btn.imageView.contentMode = UIViewContentModeScaleAspectFit;
            btn.imageEdgeInsets = UIEdgeInsetsMake(4.0f, 4.0f, 4.0f, 4.0f);
            if (p.isRecent) {
                UIColor *col = ((NSInteger)i == _activePackIdx) ? th.accentColor : th.secondaryTextColor;
                [btn setImage:MGEPVDrawIcon(@"recent", 20.0f, col) forState:UIControlStateNormal];
            } else if (p.items.count > 0) {
                MGMessageItem *first = [p.items objectAtIndex:0];
                UIImage *im = [self cachedFastThumbForItem:first];
                if (im) {
                    [btn setImage:im forState:UIControlStateNormal];
                } else {
                    [btn setTitle:(first.docStickerAlt.length ? first.docStickerAlt : @"•") forState:UIControlStateNormal];
                    [btn setTitleColor:th.secondaryTextColor forState:UIControlStateNormal];
                    btn.titleLabel.font = [MGPlatform systemFontOfSize:19.0f bold:NO];
                }
            } else {
                NSString *ltr = p.title.length ? [p.title substringToIndex:1] : @"•";
                [btn setTitle:ltr forState:UIControlStateNormal];
                [btn setTitleColor:th.secondaryTextColor forState:UIControlStateNormal];
                btn.titleLabel.font = [MGPlatform systemFontOfSize:13.0f semibold:YES];
            }
            [btn addTarget:self action:@selector(onPackStripTap:) forControlEvents:UIControlEventTouchUpInside];
            [_topStrip addSubview:btn];
            [_packStripBtns addObject:btn];
        }
        _topActivePill.hidden = (_packStripBtns.count == 0);
    } else {
        _topActivePill.hidden = YES;
    }
    [self setNeedsLayout];
}

- (void)updateTopStripIcons {
    MGTheme *th = [MGTheme current];
    if (_activeTab == MGEmojiTabEmoji) {
        NSArray *cats = [self effectiveEmojiCategories];
        for (NSUInteger i = 0; i < _emojiCatBtns.count && i < cats.count; ++i) {
            UIButton *btn = [_emojiCatBtns objectAtIndex:i];
            NSString *iconKey = [[cats objectAtIndex:i] objectForKey:@"iconKey"];
            UIColor *col = ((NSInteger)i == _activeEmojiCat) ? th.accentColor : th.secondaryTextColor;
            [btn setImage:MGEPVDrawIcon(iconKey, 20.0f, col) forState:UIControlStateNormal];
        }
    } else if (_activeTab == MGEmojiTabStickers) {
        for (NSUInteger i = 0; i < _packStripBtns.count && i < _packs.count; ++i) {
            UIButton *btn = [_packStripBtns objectAtIndex:i];
            MGEPVStickerPack *p = [_packs objectAtIndex:i];
            if (p.isRecent) {
                UIColor *col = ((NSInteger)i == _activePackIdx) ? th.accentColor : th.secondaryTextColor;
                [btn setImage:MGEPVDrawIcon(@"recent", 20.0f, col) forState:UIControlStateNormal];
            } else if (p.items.count > 0) {
                MGMessageItem *first = [p.items objectAtIndex:0];
                UIImage *im = [self cachedFastThumbForItem:first];
                if (im) {
                    [btn setImage:im forState:UIControlStateNormal];
                    [btn setTitle:nil forState:UIControlStateNormal];
                }
            }
        }
    }
}

- (void)moveActivePillToButtonIndex:(NSInteger)idx animated:(BOOL)animated {
    NSArray *arr = (_activeTab == MGEmojiTabEmoji) ? _emojiCatBtns : _packStripBtns;
    if (idx < 0 || idx >= (NSInteger)arr.count) return;
    UIButton *btn = [arr objectAtIndex:(NSUInteger)idx];
    CGRect target = CGRectInset(btn.frame, 1.0f, 4.0f);
    if (target.size.width < 10.0f) return;

    void (^apply)(void) = ^{
        _topActivePill.frame = target;
        _topActivePill.layer.cornerRadius = MIN(target.size.height, target.size.width) * 0.5f;
    };
    if (animated) {
        [MGAnimation springDuration:0.28 damping:0.80f velocity:0.35f animations:apply completion:nil];
    } else {
        apply();
    }

    /* Keep active button scrolled into view */
    CGFloat visLeft = _topStrip.contentOffset.x;
    CGFloat visRight = visLeft + _topStrip.bounds.size.width;
    if (btn.frame.origin.x < visLeft + 8.0f) {
        [_topStrip setContentOffset:CGPointMake(MAX(0.0f, btn.frame.origin.x - 12.0f), 0.0f) animated:animated];
    } else if (CGRectGetMaxX(btn.frame) > visRight - 8.0f) {
        CGFloat maxOff = MAX(0.0f, _topStrip.contentSize.width - _topStrip.bounds.size.width);
        [_topStrip setContentOffset:CGPointMake(MIN(maxOff, CGRectGetMaxX(btn.frame) - _topStrip.bounds.size.width + 12.0f), 0.0f) animated:animated];
    }
}

- (void)onMemoryWarning {
    [_fastThumbCache removeAllObjects];
    [_requestedDocIds removeAllObjects];
}

- (void)purgeMemoryCache {
    [_fastThumbCache removeAllObjects];
    [_requestedDocIds removeAllObjects];
    MGEmojiClearCache();
}

- (void)onStickerSetsUpdated:(NSNotification *)note {
    NSArray *sets = (NSArray *)note.object;
    if (![sets isKindOfClass:[NSArray class]] || sets.count == 0) return;
    NSMutableArray *updated = [NSMutableArray array];
    for (MGEPVStickerPack *ex in _packs) {
        if (ex.isRecent) { [updated addObject:ex]; break; }
    }
    for (MGStickerSetItem *st in sets) {
        MGEPVStickerPack *existing = nil;
        for (MGEPVStickerPack *ex in _packs) {
            if (ex.setInfo && ex.setInfo.setId == st.setId) { existing = ex; break; }
        }
        if (existing) {
            existing.setInfo = st;
            existing.title = st.title.length ? st.title : st.shortName;
            [updated addObject:existing];
        } else {
            MGEPVStickerPack *p = [[MGEPVStickerPack alloc] init];
            p.setInfo = st;
            p.title = st.title.length ? st.title : st.shortName;
            p.items = [NSArray array];
            p.isRecent = NO;
            p.loaded = NO;
            [updated addObject:p];
            [p release];
        }
    }
    [_packs removeAllObjects];
    [_packs addObjectsFromArray:updated];
    [self rebuildTopStripAnimated:NO];
    [_stickersTable reloadData];
    [self updateEmptyState];
    _nextPackToLoad = 0;
    [self loadNextUnloadedPack];
}

- (void)onSavedGifsUpdated:(NSNotification *)note {
    NSArray *gifs = (NSArray *)note.object;
    if (![gifs isKindOfClass:[NSArray class]]) return;
    [_gifs removeAllObjects];
    [_gifs addObjectsFromArray:gifs];
    [_gifsTable reloadData];
    [self updateEmptyState];
    if (_activeTab == MGEmojiTabGIFs) [self requestVisibleThumbnails];
}

- (UIImage *)cachedFastThumbForItem:(MGMessageItem *)m isBlur:(BOOL *)outIsBlur {
    if (outIsBlur) *outIsBlur = NO;
    if (!m || m.docId == 0) return nil;
    NSNumber *key = [NSNumber numberWithLongLong:m.docId];
    UIImage *hit = [_fastThumbCache objectForKey:key];
    if (hit) return hit;
    CGSize sz = (m.mediaType == 5 || m.docIsGif) ? CGSizeMake(100.0f, 80.0f) : CGSizeMake(58.0f, 58.0f);
    BOOL isBlur = NO;
    UIImage *im = [[MGSession shared] cachedPanelThumbForMessage:m size:sz isBlur:&isBlur];
    if (outIsBlur) *outIsBlur = isBlur;
    if (im && !isBlur) [_fastThumbCache setObject:im forKey:key];
    return im;
}

- (UIImage *)cachedFastThumbForItem:(MGMessageItem *)m {
    return [self cachedFastThumbForItem:m isBlur:NULL];
}

- (void)requestThumbIfNeededForItem:(MGMessageItem *)m {
    if (!m || m.docId == 0 || m.thumbFailed || _isScrollingMedia) return;
    NSNumber *key = [NSNumber numberWithLongLong:m.docId];
    if ([_fastThumbCache objectForKey:key]) return;
    if ([[MGSession shared] hasDiskThumbForMessage:m]) return;
    if ([_requestedDocIds containsObject:key]) return;
    [_requestedDocIds addObject:key];
    [[MGSession shared] downloadThumbForMessage:m completion:nil];
}

- (void)requestVisibleThumbnails {
    if (_isScrollingMedia) return;
    if (_activeTab == MGEmojiTabStickers) {
        for (UITableViewCell *c in [_stickersTable visibleCells]) {
            if (![c isKindOfClass:[MGEPVStickerRowCell class]]) continue;
            MGEPVStickerRowCell *sc = (MGEPVStickerRowCell *)c;
            if (sc.sectionIndex < 0 || sc.sectionIndex >= (NSInteger)_packs.count) continue;
            MGEPVStickerPack *p = [_packs objectAtIndex:(NSUInteger)sc.sectionIndex];
            for (int i = 0; i < 5; ++i) {
                NSInteger idx = sc.baseIndex + i;
                if (idx >= 0 && idx < (NSInteger)p.items.count) {
                    MGMessageItem *m = [p.items objectAtIndex:(NSUInteger)idx];
                    BOOL isBlur = NO;
                    UIImage *im = [self cachedFastThumbForItem:m isBlur:&isBlur];
                    if (im) {
                        UIButton *btn = [sc.buttons objectAtIndex:(NSUInteger)i];
                        if (![btn imageForState:UIControlStateNormal] || !isBlur) {
                            [btn setImage:im forState:UIControlStateNormal];
                            [btn setTitle:nil forState:UIControlStateNormal];
                        }
                    }
                    if (!im || isBlur || ![[MGSession shared] hasDiskThumbForMessage:m]) {
                        [self requestThumbIfNeededForItem:m];
                    }
                }
            }
        }
        /* Also warm only the visible top-strip pack icons */
        CGFloat minX = _topStrip.contentOffset.x - 40.0f;
        CGFloat maxX = _topStrip.contentOffset.x + _topStrip.bounds.size.width + 40.0f;
        for (NSUInteger i = 0; i < _packStripBtns.count && i < _packs.count; ++i) {
            UIButton *b = [_packStripBtns objectAtIndex:i];
            if (CGRectGetMaxX(b.frame) < minX || b.frame.origin.x > maxX) continue;
            MGEPVStickerPack *p = [_packs objectAtIndex:i];
            if (!p.isRecent && p.items.count > 0) {
                [self requestThumbIfNeededForItem:[p.items objectAtIndex:0]];
            }
        }
    } else if (_activeTab == MGEmojiTabGIFs) {
        for (UITableViewCell *c in [_gifsTable visibleCells]) {
            if (![c isKindOfClass:[MGEPVGifRowCell class]]) continue;
            MGEPVGifRowCell *gc = (MGEPVGifRowCell *)c;
            for (int i = 0; i < 3; ++i) {
                NSInteger idx = gc.baseIndex + i;
                if (idx >= 0 && idx < (NSInteger)_gifs.count) {
                    MGMessageItem *m = [_gifs objectAtIndex:(NSUInteger)idx];
                    BOOL isBlur = NO;
                    UIImage *im = [self cachedFastThumbForItem:m isBlur:&isBlur];
                    if (im) {
                        UIButton *btn = [gc.buttons objectAtIndex:(NSUInteger)i];
                        if (![btn imageForState:UIControlStateNormal] || !isBlur) {
                            [btn setImage:im forState:UIControlStateNormal];
                        }
                    }
                    if (!im || isBlur || ![[MGSession shared] hasDiskThumbForMessage:m]) {
                        [self requestThumbIfNeededForItem:m];
                    }
                }
            }
        }
    }
}

- (void)didUpdateThumbForDocId:(int64_t)docId {
    if (docId == 0) {
        /* Catalogue update notification */
        if (_activeTab == MGEmojiTabStickers) {
            [self schedulePackReload];
        }
        return;
    }
    if (_activeTab == MGEmojiTabEmoji) return;
    [_pendingThumbDocIds addObject:[NSNumber numberWithLongLong:docId]];
    if (!_thumbFlushScheduled) {
        _thumbFlushScheduled = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self flushPendingThumbUpdates];
        });
    }
}

- (void)flushPendingThumbUpdates {
    _thumbFlushScheduled = NO;
    if (_pendingThumbDocIds.count == 0) return;
    NSSet *ids = [[_pendingThumbDocIds copy] autorelease];
    [_pendingThumbDocIds removeAllObjects];

    if (_activeTab == MGEmojiTabStickers) {
        for (UITableViewCell *c in [_stickersTable visibleCells]) {
            if (![c isKindOfClass:[MGEPVStickerRowCell class]]) continue;
            MGEPVStickerRowCell *sc = (MGEPVStickerRowCell *)c;
            if (sc.sectionIndex < 0 || sc.sectionIndex >= (NSInteger)_packs.count) continue;
            MGEPVStickerPack *p = [_packs objectAtIndex:(NSUInteger)sc.sectionIndex];
            for (int i = 0; i < 5; ++i) {
                int64_t did = [sc docIdAtSlot:i];
                if (did == 0 || ![ids containsObject:[NSNumber numberWithLongLong:did]]) continue;
                NSInteger idx = sc.baseIndex + i;
                if (idx < 0 || idx >= (NSInteger)p.items.count) continue;
                MGMessageItem *m = [p.items objectAtIndex:(NSUInteger)idx];
                UIImage *im = [self cachedFastThumbForItem:m];
                if (im) {
                    UIButton *btn = [sc.buttons objectAtIndex:(NSUInteger)i];
                    [btn setImage:im forState:UIControlStateNormal];
                    [btn setTitle:nil forState:UIControlStateNormal];
                }
            }
        }
        /* Update matching top-strip pack icons in place */
        for (NSUInteger i = 0; i < _packStripBtns.count && i < _packs.count; ++i) {
            MGEPVStickerPack *p = [_packs objectAtIndex:i];
            if (p.isRecent || p.items.count == 0) continue;
            MGMessageItem *first = [p.items objectAtIndex:0];
            if (![ids containsObject:[NSNumber numberWithLongLong:first.docId]]) continue;
            UIImage *im = [self cachedFastThumbForItem:first];
            if (im) {
                UIButton *btn = [_packStripBtns objectAtIndex:i];
                [btn setImage:im forState:UIControlStateNormal];
                [btn setTitle:nil forState:UIControlStateNormal];
            }
        }
    } else if (_activeTab == MGEmojiTabGIFs) {
        for (UITableViewCell *c in [_gifsTable visibleCells]) {
            if (![c isKindOfClass:[MGEPVGifRowCell class]]) continue;
            MGEPVGifRowCell *gc = (MGEPVGifRowCell *)c;
            for (int i = 0; i < 3; ++i) {
                int64_t did = [gc docIdAtSlot:i];
                if (did == 0 || ![ids containsObject:[NSNumber numberWithLongLong:did]]) continue;
                NSInteger idx = gc.baseIndex + i;
                if (idx < 0 || idx >= (NSInteger)_gifs.count) continue;
                MGMessageItem *m = [_gifs objectAtIndex:(NSUInteger)idx];
                UIImage *im = [self cachedFastThumbForItem:m];
                if (im) {
                    UIButton *btn = [gc.buttons objectAtIndex:(NSUInteger)i];
                    [btn setImage:im forState:UIControlStateNormal];
                }
            }
        }
    }
}

- (void)schedulePackReload {
    if (_isScrollingMedia) {
        _needsDeferredPackReload = YES;
        return;
    }
    if (_packReloadScheduled) return;
    _packReloadScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.28 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        _packReloadScheduled = NO;
        if (_isScrollingMedia) {
            _needsDeferredPackReload = YES;
            return;
        }
        [self updateTopStripIcons];
        [_stickersTable reloadData];
        [self updateEmptyState];
        [self requestVisibleThumbnails];
    });
}

- (void)reloadMediaContent {
    if (_activeTab == MGEmojiTabStickers) {
        [self loadAllStickerPacksIfNeeded];
        [self requestVisibleThumbnails];
    } else if (_activeTab == MGEmojiTabGIFs) {
        [self loadSavedGifsIfNeeded];
        [self requestVisibleThumbnails];
    }
}

- (void)loadAllStickerPacksIfNeeded {
    if (_packsRequested) return;
    _packsRequested = YES;
    _loadingPacks = YES;
    [_spinner startAnimating];

    /* Show cached recent stickers immediately while fetching full list */
    BOOL first = (_packs.count == 0);
    NSArray *recent = [[MGSession shared] stickerPanelItems];
    NSMutableArray *recList = [NSMutableArray array];
    for (MGMessageItem *m in recent) {
        if (m.mediaType != 5 && !m.docIsGif && m.docId != 0) [recList addObject:m];
        if (recList.count >= 15) break;
    }
    if (recList.count > 0 && first) {
        MGEPVStickerPack *rp = [[MGEPVStickerPack alloc] init];
        rp.title = MGEPVIsRu() ? @"Недавние" : @"Recent";
        rp.items = recList;
        rp.isRecent = YES;
        rp.loaded = YES;
        [_packs addObject:rp];
        [rp release];
        [self rebuildTopStripAnimated:NO];
        [_stickersTable reloadData];
    }

    [[MGSession shared] loadStickerSetsWithCompletion:^(NSArray *sets, NSString *error) {
        (void)error;
        _loadingPacks = NO;
        [_spinner stopAnimating];
        if (sets.count > 0) {
            for (MGStickerSetItem *st in sets) {
                /* Avoid duplicates */
                BOOL exists = NO;
                for (MGEPVStickerPack *ex in _packs) {
                    if (ex.setInfo && ex.setInfo.setId == st.setId) { exists = YES; break; }
                }
                if (exists) continue;
                MGEPVStickerPack *p = [[MGEPVStickerPack alloc] init];
                p.setInfo = st;
                p.title = st.title.length ? st.title : st.shortName;
                p.items = [NSArray array];
                p.isRecent = NO;
                p.loaded = NO;
                [_packs addObject:p];
                [p release];
            }
            [self rebuildTopStripAnimated:NO];
            [_stickersTable reloadData];
            [self updateEmptyState];
            _nextPackToLoad = 0;
            [self loadNextUnloadedPack];
        } else {
            [self updateEmptyState];
        }
    }];
}

- (void)loadNextUnloadedPack {
    if (_loadingNextPack) return;
    while (_nextPackToLoad < _packs.count) {
        MGEPVStickerPack *p = [_packs objectAtIndex:_nextPackToLoad];
        if (!p.loaded && p.setInfo) break;
        _nextPackToLoad++;
    }
    if (_nextPackToLoad >= _packs.count) return;

    NSUInteger idx = _nextPackToLoad;
    _nextPackToLoad++;
    MGEPVStickerPack *pack = [_packs objectAtIndex:idx];
    if (!pack.setInfo) {
        [self loadNextUnloadedPack];
        return;
    }

    _loadingNextPack = YES;
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    [[MGSession shared] loadStickerDocsForSet:pack.setInfo completion:^(NSArray *docs, NSString *error) {
        _loadingNextPack = NO;
        pack.loaded = YES;
        if (docs.count > 0) {
            pack.items = docs;
            [self schedulePackReload];
        }
        /* Stop bursting on FLOOD_WAIT; load disk-cached packs immediately, pace network fetches gently. */
        if (error && [error rangeOfString:@"FLOOD_WAIT"].location != NSNotFound) {
            return;
        }
        CFAbsoluteTime dt = CFAbsoluteTimeGetCurrent() - t0;
        if (dt < 0.08 && !error) {
            [self loadNextUnloadedPack];
        } else {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self loadNextUnloadedPack];
            });
        }
    }];
}

- (void)loadSavedGifsIfNeeded {
    if (_gifsRequested) return;
    _gifsRequested = YES;
    [_spinner startAnimating];
    [[MGSession shared] loadSavedGifsWithCompletion:^(NSArray *gifs, NSString *error) {
        (void)error;
        [_spinner stopAnimating];
        [_gifs removeAllObjects];
        if (gifs.count > 0) {
            [_gifs addObjectsFromArray:gifs];
        }
        [_gifsTable reloadData];
        [self updateEmptyState];
        if (_activeTab == MGEmojiTabGIFs) [self requestVisibleThumbnails];
    }];
}

- (void)updateEmptyState {
    BOOL ru = MGEPVIsRu();
    if (_activeTab == MGEmojiTabStickers && _packs.count == 0 && !_loadingPacks) {
        _emptyLabel.hidden = NO;
        _emptyLabel.text = ru ? @"У вас пока нет стикерпаков" : @"No sticker packs yet";
    } else if (_activeTab == MGEmojiTabGIFs && _gifs.count == 0 && !_spinner.isAnimating) {
        _emptyLabel.hidden = NO;
        _emptyLabel.text = ru ? @"Сохранённых GIF пока нет" : @"No saved GIFs yet";
    } else {
        _emptyLabel.hidden = YES;
    }
}

#pragma mark - Emoji Grid (Virtualized Table)

- (void)rebuildEmojiGridForWidth:(CGFloat)w {
    if (w < 100.0f) return;
    NSUInteger nextPerRow = (w <= 320.0f) ? 8 : 9;
    if (_emojiPerRow != nextPerRow) {
        _emojiPerRow = nextPerRow;
        [_emojiTable reloadData];
    }
}

#pragma mark - Layout

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (b.size.width < 10.0f || b.size.height < 10.0f) return;

    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self];
    CGFloat bottomSafe = MAX(safe.bottom, 6.0f);
    _topSep.frame = CGRectMake(0.0f, 0.0f, b.size.width, 0.5f);

    BOOL showTopStrip = (_activeTab == MGEmojiTabEmoji || (_activeTab == MGEmojiTabStickers && _packs.count > 0));
    CGFloat topBarH = showTopStrip ? 40.0f : 0.0f;
    _topBarBg.hidden = !showTopStrip;
    if (showTopStrip) {
        _topBarBg.frame = CGRectMake(0.0f, 0.5f, b.size.width, topBarH);
        _topStrip.frame = CGRectMake(0.0f, 0.0f, b.size.width, topBarH - 0.5f);
        _topSepBottom.frame = CGRectMake(0.0f, topBarH - 0.5f, b.size.width, 0.5f);

        NSArray *arr = (_activeTab == MGEmojiTabEmoji) ? _emojiCatBtns : _packStripBtns;
        CGFloat x = 6.0f;
        CGFloat bw = (_activeTab == MGEmojiTabEmoji) ? 34.0f : 38.0f;
        CGFloat avail = b.size.width - 12.0f;
        if (_activeTab == MGEmojiTabEmoji && arr.count > 0 && arr.count * bw < avail) {
            bw = floorf(avail / (CGFloat)arr.count);
        }
        for (NSUInteger i = 0; i < arr.count; ++i) {
            UIButton *bt = [arr objectAtIndex:i];
            bt.frame = CGRectMake(x, 1.0f, bw, topBarH - 3.0f);
            x += bw + ((_activeTab == MGEmojiTabStickers) ? 2.0f : 0.0f);
        }
        _topStrip.contentSize = CGSizeMake(MAX(x + 6.0f, b.size.width), topBarH - 0.5f);
        NSInteger active = (_activeTab == MGEmojiTabEmoji) ? _activeEmojiCat : _activePackIdx;
        [self moveActivePillToButtonIndex:active animated:NO];
    }

    CGFloat barH = 38.0f;
    CGFloat fadeH = barH + bottomSafe + 18.0f;
    CGFloat contentTop = topBarH + 0.5f;
    CGRect body = CGRectMake(0.0f, contentTop, b.size.width, MAX(20.0f, b.size.height - contentTop));
    UIEdgeInsets inset = UIEdgeInsetsMake(0.0f, 0.0f, barH + bottomSafe + 12.0f, 0.0f);

    [self rebuildEmojiGridForWidth:b.size.width];
    _emojiTable.frame = body;
    _emojiTable.contentInset = inset;
    _emojiTable.scrollIndicatorInsets = inset;

    _stickersTable.frame = body;
    _stickersTable.contentInset = inset;
    _stickersTable.scrollIndicatorInsets = inset;

    _gifsTable.frame = body;
    _gifsTable.contentInset = inset;
    _gifsTable.scrollIndicatorInsets = inset;

    _spinner.center = CGPointMake(b.size.width * 0.5f, contentTop + (body.size.height - inset.bottom) * 0.5f);
    _emptyLabel.frame = CGRectMake(24.0f, contentTop + 20.0f, b.size.width - 48.0f, MAX(40.0f, body.size.height - inset.bottom - 40.0f));

    /* Bottom soft gradient fade + floating pill bar */
    _bottomFadeHost.frame = CGRectMake(0.0f, b.size.height - fadeH, b.size.width, fadeH);
    _bottomFadeGrad.frame = _bottomFadeHost.bounds;

    CGFloat pillY = b.size.height - bottomSafe - barH - 4.0f;
    CGFloat pillW = 160.0f;
    CGFloat pillX = floorf((b.size.width - pillW) * 0.5f);
    _tabPill.frame = CGRectMake(pillX, pillY, pillW, barH);
    _tabPill.layer.cornerRadius = barH * 0.5f;
    _tabPill.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_tabPill.bounds cornerRadius:barH * 0.5f].CGPath;

    CGFloat colW = floorf((pillW - 6.0f) / 3.0f);
    _tabEmojiBtn.frame = CGRectMake(3.0f, 0.0f, colW, barH);
    _tabStickersBtn.frame = CGRectMake(3.0f + colW, 0.0f, colW, barH);
    _tabGifsBtn.frame = CGRectMake(3.0f + colW * 2.0f, 0.0f, colW, barH);
    if (_hasStickerLottie) {
        _stickerTabLottie.frame = CGRectMake(floorf((colW - 24.0f) * 0.5f), floorf((barH - 24.0f) * 0.5f), 24.0f, 24.0f);
        if (_stickerTabLottie.layer.contents == nil) [_stickerTabLottie renderFrameAtIndex:0];
    }
    _tabLens.frame = CGRectMake(3.0f + (CGFloat)_activeTab * colW, 3.0f, colW, barH - 6.0f);
    _tabLens.layer.cornerRadius = (barH - 6.0f) * 0.5f;

    _backspaceBtn.frame = CGRectMake(b.size.width - barH - 12.0f, pillY, barH, barH);
    _backspaceBtn.layer.cornerRadius = barH * 0.5f;
    _backspaceBtn.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_backspaceBtn.bounds cornerRadius:barH * 0.5f].CGPath;

    [self bringSubviewToFront:_bottomFadeHost];
    [self bringSubviewToFront:_tabPill];
    [self bringSubviewToFront:_backspaceBtn];
}

#pragma mark - Actions

- (void)onEmojiCategoryTap:(UIButton *)btn {
    NSInteger idx = btn.tag;
    NSArray *cats = [self effectiveEmojiCategories];
    if (idx < 0 || idx >= (NSInteger)cats.count) return;
    [MGPlatform triggerSelectionHaptic];
    _activeEmojiCat = idx;
    [self updateTopStripIcons];
    [self moveActivePillToButtonIndex:idx animated:YES];
    _ignoreScrollSpy = YES;
    if ([_emojiTable numberOfRowsInSection:idx] > 0) {
        [_emojiTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:idx]
                           atScrollPosition:UITableViewScrollPositionTop
                                   animated:YES];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        _ignoreScrollSpy = NO;
    });
}

- (void)onPackStripTap:(UIButton *)btn {
    NSInteger sec = btn.tag;
    if (sec < 0 || sec >= (NSInteger)_packs.count) return;
    [MGPlatform triggerSelectionHaptic];
    _activePackIdx = sec;
    [self updateTopStripIcons];
    [self moveActivePillToButtonIndex:sec animated:YES];
    MGEPVStickerPack *p = [_packs objectAtIndex:(NSUInteger)sec];
    if (p.items.count > 0) {
        NSIndexPath *ip = [NSIndexPath indexPathForRow:0 inSection:sec];
        [_stickersTable scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionTop animated:YES];
    } else if (p.setInfo) {
        /* Jump load this pack right away */
        [[MGSession shared] loadStickerDocsForSet:p.setInfo completion:^(NSArray *docs, NSString *error) {
            (void)error;
            p.loaded = YES;
            if (docs.count > 0) {
                p.items = docs;
                [_stickersTable reloadData];
                [self updateTopStripIcons];
                if (sec < [_stickersTable numberOfSections] && [_stickersTable numberOfRowsInSection:sec] > 0) {
                    [_stickersTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:sec]
                                          atScrollPosition:UITableViewScrollPositionTop
                                                  animated:YES];
                }
            }
        }];
    }
}

- (void)onTabTap:(UIButton *)btn {
    MGEmojiTab next = (MGEmojiTab)btn.tag;
    if (_activeTab == next) return;
    [MGPlatform triggerSelectionHaptic];
    _activeTab = next;
    _emojiTable.hidden = (next != MGEmojiTabEmoji);
    _stickersTable.hidden = (next != MGEmojiTabStickers);
    _gifsTable.hidden = (next != MGEmojiTabGIFs);
    _backspaceBtn.hidden = (next != MGEmojiTabEmoji);

    [self updateTabIcons];
    [self rebuildTopStripAnimated:NO];
    [self reloadMediaContent];
    [self updateEmptyState];

    if (next == MGEmojiTabStickers && _hasStickerLottie) {
        [_stickerTabLottie stop];
        [_stickerTabLottie playFromFrame:0 toFrame:33 duration:0.48];
    }

    CGFloat colW = floorf((_tabPill.bounds.size.width - 6.0f) / 3.0f);
    CGRect target = CGRectMake(3.0f + (CGFloat)next * colW, 3.0f, colW, _tabPill.bounds.size.height - 6.0f);
    [MGAnimation springDuration:0.32 damping:0.78f velocity:0.35f animations:^{
        _tabLens.frame = target;
    } completion:nil];
    [self setNeedsLayout];
    [self layoutIfNeeded];
}

- (void)onPickEmojiString:(NSString *)e {
    if (!e.length) return;
    [MGPlatform triggerSelectionHaptic];

    /* Track recent emoji */
    BOOL hadRecent = (_recentEmojis.count > 0);
    [_recentEmojis removeObject:e];
    [_recentEmojis insertObject:e atIndex:0];
    if (_recentEmojis.count > 24) [_recentEmojis removeLastObject];
    [[NSUserDefaults standardUserDefaults] setObject:_recentEmojis forKey:kMGRecentEmojisKey];
    [_emojiCatsCache release];
    _emojiCatsCache = nil;
    if (!hadRecent) {
        [self rebuildTopStripAnimated:NO];
        [_emojiTable reloadData];
    } else if (_recentEmojis.count > 0) {
        [_emojiTable reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
    }

    if (_onPickEmoji) _onPickEmoji(e);
}

- (void)onBackspace {
    [MGPlatform triggerSelectionHaptic];
    if (_onTapBackspace) _onTapBackspace();
}

- (void)onBackspaceLongPress:(UILongPressGestureRecognizer *)lp {
    if (lp.state == UIGestureRecognizerStateBegan) {
        [_backspaceTimer invalidate];
        [_backspaceTimer release];
        _backspaceTimer = [[NSTimer scheduledTimerWithTimeInterval:0.09
                                                            target:self
                                                          selector:@selector(onBackspace)
                                                          userInfo:nil
                                                           repeats:YES] retain];
    } else if (lp.state == UIGestureRecognizerStateEnded ||
               lp.state == UIGestureRecognizerStateCancelled ||
               lp.state == UIGestureRecognizerStateFailed) {
        [_backspaceTimer invalidate];
        [_backspaceTimer release];
        _backspaceTimer = nil;
    }
}

- (void)epvRowDidTapSection:(NSInteger)section itemIndex:(NSInteger)itemIdx {
    if (_activeTab == MGEmojiTabGIFs) {
        if (itemIdx < 0 || itemIdx >= (NSInteger)_gifs.count) return;
        MGMessageItem *m = [_gifs objectAtIndex:(NSUInteger)itemIdx];
        [MGPlatform triggerImpactHaptic];
        if (_onPickGIF) _onPickGIF(m);
        return;
    }
    if (section < 0 || section >= (NSInteger)_packs.count) return;
    MGEPVStickerPack *p = [_packs objectAtIndex:(NSUInteger)section];
    if (itemIdx < 0 || itemIdx >= (NSInteger)p.items.count) return;
    MGMessageItem *m = [p.items objectAtIndex:(NSUInteger)itemIdx];
    [MGPlatform triggerImpactHaptic];
    if (_onPickSticker) _onPickSticker(m);
}

#pragma mark - Scroll Spy & Scroll-aware Decoding

- (void)scrollViewWillBeginDragging:(UIScrollView *)sv {
    if (sv == _stickersTable || sv == _gifsTable || sv == _topStrip) {
        _isScrollingMedia = YES;
        [[MGSession shared] setMediaDecodeSuspended:YES];
    }
}

- (void)scrollViewDidEndDragging:(UIScrollView *)sv willDecelerate:(BOOL)decelerate {
    if ((sv == _stickersTable || sv == _gifsTable || sv == _topStrip) && !decelerate) {
        _isScrollingMedia = NO;
        [[MGSession shared] setMediaDecodeSuspended:NO];
        if (_needsDeferredPackReload) {
            _needsDeferredPackReload = NO;
            [self updateTopStripIcons];
            [_stickersTable reloadData];
            [self updateEmptyState];
        }
        [self requestVisibleThumbnails];
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)sv {
    if (sv == _stickersTable || sv == _gifsTable || sv == _topStrip) {
        _isScrollingMedia = NO;
        [[MGSession shared] setMediaDecodeSuspended:NO];
        if (_needsDeferredPackReload) {
            _needsDeferredPackReload = NO;
            [self updateTopStripIcons];
            [_stickersTable reloadData];
            [self updateEmptyState];
        }
        [self requestVisibleThumbnails];
    }
}

- (void)scrollViewDidScroll:(UIScrollView *)sv {
    if (_ignoreScrollSpy) return;
    if (sv == _emojiTable) {
        NSArray *vis = [_emojiTable indexPathsForVisibleRows];
        if (vis.count > 0) {
            NSIndexPath *top = [vis objectAtIndex:0];
            if (top.section != _activeEmojiCat && top.section < (NSInteger)[self effectiveEmojiCategories].count) {
                _activeEmojiCat = top.section;
                [self updateTopStripIcons];
                [self moveActivePillToButtonIndex:top.section animated:YES];
            }
        }
    } else if (sv == _stickersTable) {
        NSArray *vis = [_stickersTable indexPathsForVisibleRows];
        if (vis.count > 0) {
            NSIndexPath *top = [vis objectAtIndex:0];
            if (top.section != _activePackIdx && top.section < (NSInteger)_packs.count) {
                _activePackIdx = top.section;
                [self updateTopStripIcons];
                [self moveActivePillToButtonIndex:top.section animated:YES];
            }
        }
    }
}

#pragma mark - UITableViewDataSource / Delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if (tableView == _emojiTable) return (NSInteger)[[self effectiveEmojiCategories] count];
    if (tableView == _stickersTable) return (NSInteger)_packs.count;
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (tableView == _emojiTable) {
        NSArray *cats = [self effectiveEmojiCategories];
        if (section < 0 || section >= (NSInteger)cats.count) return 0;
        NSArray *list = [[cats objectAtIndex:(NSUInteger)section] objectForKey:@"emojis"];
        NSUInteger perRow = (_emojiPerRow == 9) ? 9 : 8;
        return (NSInteger)((list.count + perRow - 1) / perRow);
    }
    if (tableView == _stickersTable) {
        if (section < 0 || section >= (NSInteger)_packs.count) return 0;
        MGEPVStickerPack *p = [_packs objectAtIndex:(NSUInteger)section];
        return (NSInteger)((p.items.count + 4) / 5);
    }
    return (NSInteger)((_gifs.count + 2) / 3);
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    if (tableView == _emojiTable) {
        NSArray *cats = [self effectiveEmojiCategories];
        return (section >= 0 && section < (NSInteger)cats.count) ? 24.0f : 0.0f;
    }
    if (tableView == _stickersTable) {
        if (section < 0 || section >= (NSInteger)_packs.count) return 0.0f;
        MGEPVStickerPack *p = [_packs objectAtIndex:(NSUInteger)section];
        return (p.items.count > 0) ? 26.0f : 0.0f;
    }
    return 0.0f;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    MGTheme *th = [MGTheme current];
    if (tableView == _emojiTable) {
        NSArray *cats = [self effectiveEmojiCategories];
        if (section < 0 || section >= (NSInteger)cats.count) return nil;
        NSDictionary *cat = [cats objectAtIndex:(NSUInteger)section];
        UIView *hdr = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, tableView.bounds.size.width, 24.0f)] autorelease];
        hdr.backgroundColor = [self.backgroundColor colorWithAlphaComponent:0.94f];
        UILabel *lbl = [[[UILabel alloc] initWithFrame:CGRectMake(12.0f, 4.0f, tableView.bounds.size.width - 24.0f, 16.0f)] autorelease];
        lbl.text = [[cat objectForKey:@"title"] uppercaseString];
        lbl.font = [MGPlatform systemFontOfSize:11.0f semibold:YES];
        lbl.textColor = th.secondaryTextColor;
        lbl.backgroundColor = [UIColor clearColor];
        [hdr addSubview:lbl];
        return hdr;
    }
    if (tableView != _stickersTable || section < 0 || section >= (NSInteger)_packs.count) return nil;
    MGEPVStickerPack *p = [_packs objectAtIndex:(NSUInteger)section];
    if (p.items.count == 0) return nil;
    UIView *hdr = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, tableView.bounds.size.width, 26.0f)] autorelease];
    hdr.backgroundColor = [self.backgroundColor colorWithAlphaComponent:0.94f];
    UILabel *lbl = [[[UILabel alloc] initWithFrame:CGRectMake(12.0f, 4.0f, tableView.bounds.size.width - 70.0f, 18.0f)] autorelease];
    lbl.text = p.title;
    lbl.font = [MGPlatform systemFontOfSize:13.0f semibold:YES];
    lbl.textColor = th.primaryTextColor;
    lbl.backgroundColor = [UIColor clearColor];
    [hdr addSubview:lbl];

    UILabel *cnt = [[[UILabel alloc] initWithFrame:CGRectMake(tableView.bounds.size.width - 54.0f, 4.0f, 42.0f, 18.0f)] autorelease];
    cnt.text = [NSString stringWithFormat:@"%lu", (unsigned long)p.items.count];
    cnt.font = [MGPlatform systemFontOfSize:11.5f semibold:YES];
    cnt.textColor = th.secondaryTextColor;
    cnt.textAlignment = NSTextAlignmentRight;
    cnt.backgroundColor = [UIColor clearColor];
    [hdr addSubview:cnt];
    return hdr;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)indexPath;
    CGFloat w = tableView.bounds.size.width;
    if (w < 100.0f) w = 320.0f;
    if (tableView == _emojiTable) {
        NSUInteger perRow = (_emojiPerRow == 9) ? 9 : 8;
        return floorf((w - 12.0f) / (CGFloat)perRow);
    }
    if (tableView == _stickersTable) {
        return floorf((w - 40.0f) / 5.0f) + 6.0f;
    }
    return floorf((w - 20.0f) / 3.0f * 0.80f) + 4.0f;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MGTheme *th = [MGTheme current];

    if (tableView == _emojiTable) {
        static NSString *eid = @"MGEPVEmojiRow";
        MGEPVEmojiRowCell *cell = [tableView dequeueReusableCellWithIdentifier:eid];
        if (!cell) {
            cell = [[[MGEPVEmojiRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:eid] autorelease];
        }
        NSUInteger perRow = (_emojiPerRow == 9) ? 9 : 8;
        cell.perRow = perRow;
        cell.target = self;
        cell.action = @selector(onPickEmojiString:);
        CGFloat w = tableView.bounds.size.width;
        if (w < 100.0f) w = 320.0f;
        CGFloat cellSz = floorf((w - 12.0f) / (CGFloat)perRow);
        CGFloat imgSz = floorf(cellSz * 0.72f);
        if (imgSz < 22.0f) imgSz = 22.0f;
        if (imgSz > 30.0f) imgSz = 30.0f;
        NSArray *cats = [self effectiveEmojiCategories];
        NSArray *list = (indexPath.section >= 0 && indexPath.section < (NSInteger)cats.count)
            ? [[cats objectAtIndex:(NSUInteger)indexPath.section] objectForKey:@"emojis"]
            : [NSArray array];
        NSUInteger base = (NSUInteger)indexPath.row * perRow;
        for (NSUInteger i = 0; i < 9; ++i) {
            NSString *e = (i < perRow && (base + i) < list.count) ? [list objectAtIndex:(base + i)] : nil;
            [cell setEmoji:e atSlot:i imgSize:imgSz];
        }
        return cell;
    }

    if (tableView == _stickersTable) {
        static NSString *sid = @"MGEPVStickerRow2";
        MGEPVStickerRowCell *cell = [tableView dequeueReusableCellWithIdentifier:sid];
        if (!cell) {
            cell = [[[MGEPVStickerRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:sid] autorelease];
        }
        cell.delegate = self;
        cell.sectionIndex = indexPath.section;
        cell.baseIndex = indexPath.row * 5;
        MGEPVStickerPack *p = [_packs objectAtIndex:(NSUInteger)indexPath.section];
        for (int i = 0; i < 5; ++i) {
            UIButton *btn = [cell.buttons objectAtIndex:(NSUInteger)i];
            NSUInteger idx = (NSUInteger)(cell.baseIndex + i);
            if (idx >= p.items.count) {
                btn.hidden = YES;
                [cell setDocId:0 atSlot:i];
                [btn setImage:nil forState:UIControlStateNormal];
                [btn setTitle:nil forState:UIControlStateNormal];
                continue;
            }
            btn.hidden = NO;
            MGMessageItem *m = [p.items objectAtIndex:idx];
            [cell setDocId:m.docId atSlot:i];
            UIImage *img = [self cachedFastThumbForItem:m];
            if (img) {
                [btn setImage:img forState:UIControlStateNormal];
                [btn setTitle:nil forState:UIControlStateNormal];
            } else {
                [btn setImage:nil forState:UIControlStateNormal];
                [btn setTitle:(m.docStickerAlt.length ? m.docStickerAlt : @"•") forState:UIControlStateNormal];
                [btn setTitleColor:th.secondaryTextColor forState:UIControlStateNormal];
                btn.titleLabel.font = [MGPlatform systemFontOfSize:26.0f bold:NO];
                [self requestThumbIfNeededForItem:m];
            }
        }
        return cell;
    }

    static NSString *gid = @"MGEPVGifRow2";
    MGEPVGifRowCell *cell = [tableView dequeueReusableCellWithIdentifier:gid];
    if (!cell) {
        cell = [[[MGEPVGifRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:gid] autorelease];
    }
    cell.delegate = self;
    cell.baseIndex = indexPath.row * 3;
    for (int i = 0; i < 3; ++i) {
        UIButton *btn = [cell.buttons objectAtIndex:(NSUInteger)i];
        NSUInteger idx = (NSUInteger)(cell.baseIndex + i);
        if (idx >= _gifs.count) {
            btn.hidden = YES;
            [cell setDocId:0 atSlot:i];
            [btn setImage:nil forState:UIControlStateNormal];
            continue;
        }
        btn.hidden = NO;
        MGMessageItem *m = [_gifs objectAtIndex:idx];
        [cell setDocId:m.docId atSlot:i];
        BOOL isBlur = NO;
        UIImage *img = [self cachedFastThumbForItem:m isBlur:&isBlur];
        if (img) {
            [btn setImage:img forState:UIControlStateNormal];
            [btn setTitle:nil forState:UIControlStateNormal];
        } else {
            [btn setImage:nil forState:UIControlStateNormal];
        }
        if (!img || isBlur) {
            [self requestThumbIfNeededForItem:m];
        }
    }
    return cell;
}

@end
