#import "MGCallsViewController.h"
#import "MGAnimation.h"
#import "MGAvatarView.h"
#import "MGBubbleCache.h"
#import "MGChatViewController.h"
#import "MGContactsViewController.h"
#import "MGIconCatalog.h"
#import "MGLiquidGlassView.h"
#import "MGPlatform.h"
#import "MGProfileViewController.h"
#import "MGSession.h"
#import "MGTheme.h"
#import <QuartzCore/QuartzCore.h>
#include <objc/message.h>
#include <time.h>

/* ========================================================================== */
/* Helpers (Colors, Localization, Fonts, Vector Icons, 9-Slice Cards)          */
/* ========================================================================== */

static inline BOOL MGCIsRU(void) {
    return [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
}

static inline NSString *MGCLoc(NSString *en, NSString *ru) {
    return MGCIsRU() ? ru : en;
}

static UIColor *MGCColorRGB(uint32_t rgb, CGFloat alpha) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0f
                           green:((rgb >> 8) & 0xff) / 255.0f
                            blue:(rgb & 0xff) / 255.0f
                           alpha:alpha];
}

static UIColor *MGCMissedRedColor(void) {
    return [MGTheme current].destructiveColor;
}

static UIColor *MGCSwipeDeleteColor(void) {
    return [MGTheme current].swipeDestructiveColor;
}

static UIColor *MGCOutgoingIconColor(BOOL dark) {
    return dark ? [UIColor colorWithWhite:1.0f alpha:0.28f] : MGCColorRGB(0xBAB9BE, 1.0f);
}

static UIColor *MGCSecondaryTextColor(void) {
    return [MGTheme current].secondaryTextColor;
}

static UIColor *MGCSectionHeaderColor(void) {
    return [MGTheme current].sectionHeaderTextColor;
}

static UIColor *MGCGroupedBgColor(void) {
    return [MGTheme current].groupedBackgroundColor;
}

static UIColor *MGCPlainBgColor(void) {
    return [MGTheme current].backgroundColor;
}

static UIColor *MGCCardFillColor(void) {
    return [MGTheme current].surfaceColor;
}

static UIFont *MGCFontMedium(CGFloat size) {
    enum { SLOTS = 16 };
    static struct { BOOL valid; int quant; UIFont *font; } sCache[SLOTS];
    int quant = (int)(size * 10.0f + 0.5f);
    for (int i = 0; i < SLOTS; i++) {
        if (sCache[i].valid && sCache[i].quant == quant) return sCache[i].font;
    }
    UIFont *font = nil;
    SEL wsel = NSSelectorFromString(@"systemFontOfSize:weight:");
    if ([UIFont respondsToSelector:wsel]) {
        typedef UIFont *(*WeightFn)(id, SEL, CGFloat, CGFloat);
        font = ((WeightFn)objc_msgSend)([UIFont class], wsel, size, (CGFloat)0.23);
    }
    if (!font) {
        font = [MGPlatform systemFontOfSize:size semibold:YES];
    }
    if (font) {
        unsigned idx = (unsigned)quant % SLOTS;
        [sCache[idx].font release];
        sCache[idx].valid = YES;
        sCache[idx].quant = quant;
        sCache[idx].font = [font retain];
    }
    return font;
}

static UIImage *MGCStretchImage(UIImage *img, UIEdgeInsets insets) {
    if ([img respondsToSelector:@selector(resizableImageWithCapInsets:resizingMode:)]) {
        return [img resizableImageWithCapInsets:insets resizingMode:UIImageResizingModeStretch];
    }
    if ([img respondsToSelector:@selector(resizableImageWithCapInsets:)]) {
        return [img resizableImageWithCapInsets:insets];
    }
    return [img stretchableImageWithLeftCapWidth:(NSInteger)insets.left topCapHeight:(NSInteger)insets.top];
}

/* 9-slice rounded card background with exact 26pt corner radius (zero offscreen layer masks) */
static UIImage *MGCCardBackgroundImage(BOOL isFirst, BOOL isLast, BOOL dark) {
    UIImage *cached = [MGBubbleCache settingsCardImageFirst:isFirst last:isLast];
    if (cached) return cached;
    static UIImage *sCache[2][4];
    int d = dark ? 1 : 0;
    int k = (isFirst ? 2 : 0) | (isLast ? 1 : 0);
    if (sCache[d][k]) return sCache[d][k];

    CGFloat r = 26.0f;
    CGFloat w = r * 2.0f + 4.0f;
    CGFloat h = r * 2.0f + 4.0f;
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(w, h), NO, scale);
    UIRectCorner corners = 0;
    if (isFirst) corners |= (UIRectCornerTopLeft | UIRectCornerTopRight);
    if (isLast) corners |= (UIRectCornerBottomLeft | UIRectCornerBottomRight);

    UIBezierPath *path;
    if (corners != 0) {
        path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.0f, 0.0f, w, h)
                                     byRoundingCorners:corners
                                           cornerRadii:CGSizeMake(r, r)];
    } else {
        path = [UIBezierPath bezierPathWithRect:CGRectMake(0.0f, 0.0f, w, h)];
    }
    [MGCCardFillColor() setFill];
    [path fill];

    UIImage *raw = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    UIImage *out = nil;
    if (raw) {
        UIEdgeInsets cap = UIEdgeInsetsMake(isFirst ? r : 1.0f, r, isLast ? r : 1.0f, r);
        out = [MGCStretchImage(raw, cap) retain];
        sCache[d][k] = out;
    }
    return out;
}

/* Crisp Retina vector (i) info button image (cached by color) */
static UIImage *MGCInfoCircleImage(UIColor *color) {
    if (!color) color = [MGTheme current].accentColor;
    static UIImage *sCachedImg = nil;
    static UIColor *sCachedColor = nil;
    if (sCachedImg && sCachedColor && [sCachedColor isEqual:color]) {
        return sCachedImg;
    }

    CGFloat sz = 22.0f;
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(sz, sz), NO, scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [color setStroke];
    [color setFill];
    CGContextSetLineWidth(ctx, 1.5f);
    CGContextStrokeEllipseInRect(ctx, CGRectMake(1.0f, 1.0f, sz - 2.0f, sz - 2.0f));

    /* Dot of 'i' */
    CGContextFillEllipseInRect(ctx, CGRectMake((sz - 2.3f) * 0.5f, 5.4f, 2.3f, 2.3f));

    /* Stem of 'i' */
    UIBezierPath *stem = [UIBezierPath bezierPathWithRoundedRect:CGRectMake((sz - 2.0f) * 0.5f, 9.4f, 2.0f, 7.2f)
                                                    cornerRadius:1.0f];
    [stem fill];

    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (img) {
        [sCachedImg release];
        [sCachedColor release];
        sCachedImg = [img retain];
        sCachedColor = [color retain];
    }
    return img;
}

/* Crisp 148x148 vector empty-state call emblem (zero blurry upscaling) */
static UIImage *MGCEmptyCallsEmblem(UIColor *color) {
    if (!color) color = [UIColor grayColor];
    CGFloat sz = 148.0f;
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(sz, sz), NO, scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();

    /* Soft circular halo */
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if ([color respondsToSelector:@selector(getRed:green:blue:alpha:)]) {
        [color getRed:&r green:&g blue:&b alpha:&a];
    } else {
        const CGFloat *comps = CGColorGetComponents(color.CGColor);
        size_t n = CGColorGetNumberOfComponents(color.CGColor);
        if (n >= 4) { r = comps[0]; g = comps[1]; b = comps[2]; a = comps[3]; }
        else if (n == 2) { r = g = b = comps[0]; a = comps[1]; }
    }
    [[UIColor colorWithRed:r green:g blue:b alpha:0.10f] setFill];
    CGContextFillEllipseInRect(ctx, CGRectMake(12.0f, 12.0f, 124.0f, 124.0f));

    [[UIColor colorWithRed:r green:g blue:b alpha:0.16f] setStroke];
    CGContextSetLineWidth(ctx, 2.0f);
    CGContextStrokeEllipseInRect(ctx, CGRectMake(13.0f, 13.0f, 122.0f, 122.0f));

    /* Subtle wave arcs upper-right */
    CGContextSetLineCap(ctx, kCGLineCapRound);
    [[UIColor colorWithRed:r green:g blue:b alpha:0.45f] setStroke];
    CGContextSetLineWidth(ctx, 4.0f);
    CGContextAddArc(ctx, 84.0f, 64.0f, 14.0f, (CGFloat)(-M_PI * 0.45), (CGFloat)(0.05), 0);
    CGContextStrokePath(ctx);

    [[UIColor colorWithRed:r green:g blue:b alpha:0.28f] setStroke];
    CGContextSetLineWidth(ctx, 3.8f);
    CGContextAddArc(ctx, 84.0f, 64.0f, 25.0f, (CGFloat)(-M_PI * 0.45), (CGFloat)(0.08), 0);
    CGContextStrokePath(ctx);

    /* Classic handset silhouette centered inside the halo */
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, 74.0f, 75.0f);
    CGContextRotateCTM(ctx, (CGFloat)(-0.05));

    UIBezierPath *handset = [UIBezierPath bezierPath];
    [handset moveToPoint:CGPointMake(-22.0f, -26.0f)];
    [handset addCurveToPoint:CGPointMake(-9.0f, -25.0f)
               controlPoint1:CGPointMake(-18.0f, -30.0f)
               controlPoint2:CGPointMake(-12.0f, -29.0f)];
    [handset addLineToPoint:CGPointMake(-3.0f, -15.0f)];
    [handset addCurveToPoint:CGPointMake(-6.0f, -6.0f)
               controlPoint1:CGPointMake(-1.0f, -11.5f)
               controlPoint2:CGPointMake(-3.0f, -8.0f)];
    [handset addLineToPoint:CGPointMake(-10.0f, -3.0f)];
    [handset addCurveToPoint:CGPointMake(3.0f, 10.0f)
               controlPoint1:CGPointMake(-7.0f, 3.0f)
               controlPoint2:CGPointMake(-3.0f, 7.0f)];
    [handset addLineToPoint:CGPointMake(6.0f, 6.0f)];
    [handset addCurveToPoint:CGPointMake(15.0f, 3.0f)
               controlPoint1:CGPointMake(8.0f, 3.0f)
               controlPoint2:CGPointMake(11.5f, 1.0f)];
    [handset addLineToPoint:CGPointMake(25.0f, 9.0f)];
    [handset addCurveToPoint:CGPointMake(26.0f, 22.0f)
               controlPoint1:CGPointMake(29.0f, 12.0f)
               controlPoint2:CGPointMake(30.0f, 18.0f)];
    [handset addCurveToPoint:CGPointMake(10.0f, 30.0f)
               controlPoint1:CGPointMake(21.0f, 28.0f)
               controlPoint2:CGPointMake(16.0f, 32.0f)];
    [handset addCurveToPoint:CGPointMake(-30.0f, -10.0f)
               controlPoint1:CGPointMake(-8.0f, 24.0f)
               controlPoint2:CGPointMake(-24.0f, 8.0f)];
    [handset addCurveToPoint:CGPointMake(-22.0f, -26.0f)
               controlPoint1:CGPointMake(-32.0f, -16.0f)
               controlPoint2:CGPointMake(-28.0f, -21.0f)];
    [handset closePath];

    [[UIColor colorWithRed:r green:g blue:b alpha:0.65f] setFill];
    [handset fill];
    CGContextRestoreGState(ctx);

    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

/* Relative timestamp formatter matching Telegram CallListCallItem */
static NSString *MGCFormatCallDate(int32_t ts) {
    if (ts <= 0) return @"";
    time_t now = time(NULL);
    time_t t = (time_t)ts;
    struct tm nowTm, callTm;
    localtime_r(&now, &nowTm);
    localtime_r(&t, &callTm);

    if (nowTm.tm_year == callTm.tm_year && nowTm.tm_yday == callTm.tm_yday) {
        return [NSString stringWithFormat:@"%02d:%02d", callTm.tm_hour, callTm.tm_min];
    }

    NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)ts];
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    NSString *localeId = MGCIsRU() ? @"ru_RU" : @"en_US_POSIX";
    NSLocale *loc = [[NSLocale alloc] initWithLocaleIdentifier:localeId];
    [df setLocale:loc];
    [loc release];

    double diff = (double)now - (double)t;
    if (diff >= 0.0 && diff < 7.0 * 86400.0) {
        [df setDateFormat:@"EEE"];
    } else if (nowTm.tm_year == callTm.tm_year) {
        [df setDateFormat:@"dd MMM"];
    } else {
        [df setDateFormat:@"dd.MM.yy"];
    }
    NSString *str = [df stringFromDate:date];
    [df release];
    return str ? str : @"";
}

static NSInteger MGCLocalDayKey(int32_t ts) {
    time_t t = (time_t)ts;
    struct tm callTm;
    localtime_r(&t, &callTm);
    return (NSInteger)(callTm.tm_year + 1900) * 10000 + (NSInteger)(callTm.tm_mon + 1) * 100 + (NSInteger)callTm.tm_mday;
}

/* ========================================================================== */
/* Dynamic Bridge Helpers for Task H (MGCallLogItem / MGSession)               */
/* ========================================================================== */

static int64_t MGCSafeGetI64(id obj, SEL sel) {
    if (!obj || ![obj respondsToSelector:sel]) return 0;
    typedef int64_t (*Fn)(id, SEL);
    return ((Fn)objc_msgSend)(obj, sel);
}

static int32_t MGCSafeGetI32(id obj, SEL sel) {
    if (!obj || ![obj respondsToSelector:sel]) return 0;
    typedef int32_t (*Fn)(id, SEL);
    return ((Fn)objc_msgSend)(obj, sel);
}

static uint8_t MGCSafeGetU8(id obj, SEL sel) {
    if (!obj || ![obj respondsToSelector:sel]) return 0;
    typedef uint8_t (*Fn)(id, SEL);
    return ((Fn)objc_msgSend)(obj, sel);
}

static BOOL MGCSafeGetBool(id obj, SEL sel) {
    if (!obj || ![obj respondsToSelector:sel]) return NO;
    typedef BOOL (*Fn)(id, SEL);
    return ((Fn)objc_msgSend)(obj, sel);
}

static id MGCSafeGetObj(id obj, SEL sel) {
    if (!obj || ![obj respondsToSelector:sel]) return nil;
    typedef id (*Fn)(id, SEL);
    return ((Fn)objc_msgSend)(obj, sel);
}

/* ========================================================================== */
/* Internal Models                                                             */
/* ========================================================================== */

@interface MGCallRecord : NSObject
@property (nonatomic, assign) int64_t peerId;
@property (nonatomic, assign) uint8_t peerType;
@property (nonatomic, assign) int64_t accessHash;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) int32_t date;
@property (nonatomic, assign) int32_t duration;
@property (nonatomic, assign) BOOL outgoing;
@property (nonatomic, assign) BOOL video;
@property (nonatomic, assign) BOOL missed;
@property (nonatomic, retain) NSArray *messageIds;
+ (MGCallRecord *)fromBackendItem:(id)item;
@end

@implementation MGCallRecord
@synthesize peerId = _peerId;
@synthesize peerType = _peerType;
@synthesize accessHash = _accessHash;
@synthesize title = _title;
@synthesize date = _date;
@synthesize duration = _duration;
@synthesize outgoing = _outgoing;
@synthesize video = _video;
@synthesize missed = _missed;
@synthesize messageIds = _messageIds;

- (void)dealloc {
    [_title release];
    [_messageIds release];
    [super dealloc];
}

+ (MGCallRecord *)fromBackendItem:(id)item {
    if (!item) return nil;
    MGCallRecord *r = [[[MGCallRecord alloc] init] autorelease];
    r.peerId = MGCSafeGetI64(item, @selector(peerId));
    r.peerType = MGCSafeGetU8(item, @selector(peerType));
    r.accessHash = MGCSafeGetI64(item, @selector(accessHash));
    id t = MGCSafeGetObj(item, @selector(title));
    if ([t isKindOfClass:[NSString class]]) r.title = (NSString *)t;
    if (!r.title.length) {
        MGDialogItem *dlg = [[MGSession shared] memDialogForPeer:r.peerId];
        if (dlg && dlg.title.length) r.title = dlg.title;
        else r.title = MGCLoc(@"User", @"Пользователь");
    }
    r.date = MGCSafeGetI32(item, @selector(date));
    r.duration = MGCSafeGetI32(item, @selector(duration));
    r.outgoing = MGCSafeGetBool(item, @selector(outgoing));
    r.video = MGCSafeGetBool(item, @selector(video));
    r.missed = MGCSafeGetBool(item, @selector(missed));
    id mids = MGCSafeGetObj(item, @selector(messageIds));
    if ([mids isKindOfClass:[NSArray class]]) {
        r.messageIds = (NSArray *)mids;
    } else {
        r.messageIds = [NSArray array];
    }
    return r;
}

@end

@interface MGCallGroupEntry : NSObject
@property (nonatomic, assign) int64_t peerId;
@property (nonatomic, assign) uint8_t peerType;
@property (nonatomic, assign) int64_t accessHash;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) int32_t latestDate;
@property (nonatomic, assign) int32_t totalDuration;
@property (nonatomic, assign) NSInteger dayKey;
@property (nonatomic, assign) BOOL video;
@property (nonatomic, assign) BOOL missed;
@property (nonatomic, assign) BOOL hasIncoming;
@property (nonatomic, assign) BOOL hasOutgoing;
@property (nonatomic, assign) NSInteger count;
@property (nonatomic, retain) NSMutableArray *messageIds;
@property (nonatomic, copy) NSString *displayTitle;
@property (nonatomic, copy) NSString *displaySubtitle;
@property (nonatomic, copy) NSString *displayDate;
- (void)refreshDisplayStrings;
- (MGDialogItem *)resolveDialog;
@end

@implementation MGCallGroupEntry
@synthesize peerId = _peerId;
@synthesize peerType = _peerType;
@synthesize accessHash = _accessHash;
@synthesize title = _title;
@synthesize latestDate = _latestDate;
@synthesize totalDuration = _totalDuration;
@synthesize dayKey = _dayKey;
@synthesize video = _video;
@synthesize missed = _missed;
@synthesize hasIncoming = _hasIncoming;
@synthesize hasOutgoing = _hasOutgoing;
@synthesize count = _count;
@synthesize messageIds = _messageIds;
@synthesize displayTitle = _displayTitle;
@synthesize displaySubtitle = _displaySubtitle;
@synthesize displayDate = _displayDate;

- (id)init {
    self = [super init];
    if (self) {
        _messageIds = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc {
    [_title release];
    [_messageIds release];
    [_displayTitle release];
    [_displaySubtitle release];
    [_displayDate release];
    [super dealloc];
}

- (void)refreshDisplayStrings {
    NSString *base = self.title.length ? self.title : MGCLoc(@"User", @"Пользователь");
    if (self.count > 1) {
        self.displayTitle = [NSString stringWithFormat:@"%@ (%ld)", base, (long)self.count];
    } else {
        self.displayTitle = base;
    }

    if (self.missed) {
        self.displaySubtitle = MGCLoc(@"Missed", @"Пропущенный");
    } else if (self.hasIncoming && self.hasOutgoing) {
        self.displaySubtitle = MGCLoc(@"Outgoing, Incoming", @"Исходящий, Входящий");
    } else {
        NSString *dir = self.hasOutgoing
            ? MGCLoc(@"Outgoing", @"Исходящий")
            : MGCLoc(@"Incoming", @"Входящий");
        if (self.count == 1 && self.totalDuration > 0) {
            if (self.totalDuration < 60) {
                NSString *unit = MGCIsRU() ? @"с" : @"s";
                self.displaySubtitle = [NSString stringWithFormat:@"%@ (%d%@)", dir, (int)self.totalDuration, unit];
            } else {
                int mins = (int)(self.totalDuration / 60);
                NSString *unit = MGCIsRU() ? @"м" : @"m";
                self.displaySubtitle = [NSString stringWithFormat:@"%@ (%d%@)", dir, mins, unit];
            }
        } else {
            self.displaySubtitle = dir;
        }
    }

    self.displayDate = MGCFormatCallDate(self.latestDate);
}

- (MGDialogItem *)resolveDialog {
    MGDialogItem *dlg = [[MGSession shared] peerDialogForId:self.peerId
                                                   peerType:self.peerType
                                              fallbackTitle:self.title];
    if (!dlg) {
        dlg = [[[MGDialogItem alloc] init] autorelease];
        dlg.peerId = self.peerId;
        dlg.peerType = self.peerType;
        dlg.accessHash = self.accessHash;
        dlg.title = self.title.length ? self.title : MGCLoc(@"User", @"Пользователь");
    } else if (dlg.accessHash == 0 && self.accessHash != 0) {
        dlg.accessHash = self.accessHash;
    }
    return dlg;
}

@end

/* ========================================================================== */
/* Call Row Cell (Exact Telegram-iOS-master CallListCallItem geometry)         */
/* ========================================================================== */

@class MGCallListCell;

@protocol MGCallListCellDelegate <NSObject>
- (void)callListCellDidTapInfo:(MGCallListCell *)cell;
@end

@interface MGCallListCell : UITableViewCell {
    UIImageView *_cardBg;
    UIImageView *_outgoingIcon;
    MGAvatarView *_avatarView;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    UILabel *_dateLabel;
    UIButton *_infoButton;
    UIView *_sepView;
    BOOL _groupedMode;
    BOOL _isFirst;
    BOOL _isLast;
    BOOL _lastOutgoing;
    BOOL _lastVideo;
    BOOL _lastDark;
    BOOL _lastInfoDark;
    UIColor *_lastAccentColor;
    CGFloat _dateWidth;
    id<MGCallListCellDelegate> _delegate;
}
@property (nonatomic, assign) id<MGCallListCellDelegate> delegate;
- (void)configureWithEntry:(MGCallGroupEntry *)entry
               groupedMode:(BOOL)groupedMode
                   isFirst:(BOOL)isFirst
                    isLast:(BOOL)isLast;
+ (CGFloat)rowHeight;
@end

@implementation MGCallListCell
@synthesize delegate = _delegate;

+ (CGFloat)rowHeight {
    CGFloat verticalInset = 8.0f;
    UIFont *titleFont = MGCFontMedium(17.0f);
    UIFont *subFont = [MGPlatform systemFontOfSize:14.0f bold:NO];
    CGFloat textH = ceilf(titleFont.lineHeight) - 1.0f + ceilf(subFont.lineHeight);
    CGFloat contentH = MAX(40.0f, textH);
    return verticalInset * 2.0f + contentH;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleDefault;

        _cardBg = [[UIImageView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_cardBg];

        _outgoingIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
        _outgoingIcon.contentMode = UIViewContentModeCenter;
        [self.contentView addSubview:_outgoingIcon];

        _avatarView = [[MGAvatarView alloc] initWithFrame:CGRectZero];
        _avatarView.userInteractionEnabled = NO;
        [self.contentView addSubview:_avatarView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = MGCFontMedium(17.0f);
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_titleLabel];

        _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _subtitleLabel.font = [MGPlatform systemFontOfSize:14.0f bold:NO];
        _subtitleLabel.backgroundColor = [UIColor clearColor];
        _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_subtitleLabel];

        _dateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _dateLabel.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
        _dateLabel.textAlignment = NSTextAlignmentRight;
        _dateLabel.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_dateLabel];

        _infoButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _infoButton.adjustsImageWhenHighlighted = YES;
        [_infoButton addTarget:self action:@selector(onInfoTap) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_infoButton];

        _sepView = [[UIView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_sepView];

        UIView *selBg = [[UIView alloc] initWithFrame:CGRectZero];
        self.selectedBackgroundView = selBg;
        [selBg release];
    }
    return self;
}

- (void)dealloc {
    [_cardBg release];
    [_outgoingIcon release];
    [_avatarView release];
    [_titleLabel release];
    [_subtitleLabel release];
    [_dateLabel release];
    [_infoButton release];
    [_sepView release];
    [_lastAccentColor release];
    [super dealloc];
}

- (void)onInfoTap {
    if (_delegate && [_delegate respondsToSelector:@selector(callListCellDidTapInfo:)]) {
        [_delegate callListCellDidTapInfo:self];
    }
}

- (void)configureWithEntry:(MGCallGroupEntry *)entry
               groupedMode:(BOOL)groupedMode
                   isFirst:(BOOL)isFirst
                    isLast:(BOOL)isLast {
    _groupedMode = groupedMode;
    _isFirst = isFirst;
    _isLast = isLast;

    MGTheme *th = [MGTheme current];
    BOOL dark = th.isDark;

    if (groupedMode) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _cardBg.hidden = NO;
        _cardBg.image = MGCCardBackgroundImage(isFirst, isLast, dark);
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
    } else {
        self.selectionStyle = UITableViewCellSelectionStyleDefault;
        _cardBg.hidden = YES;
        _cardBg.image = nil;
        UIColor *bg = th.backgroundColor;
        self.backgroundColor = bg;
        self.contentView.backgroundColor = bg;
        self.selectedBackgroundView.backgroundColor = th.highlightedBackgroundColor;
    }

    /* Outgoing icon ONLY when outgoing == YES (cached across cell reuse) */
    BOOL showOut = entry.hasOutgoing;
    _outgoingIcon.hidden = !showOut;
    if (showOut) {
        if (!_outgoingIcon.image || _lastVideo != entry.video || _lastDark != dark) {
            MGIconKind kind = entry.video ? MGIconVideoCall : MGIconPhone;
            [MGIconCatalog applyIcon:kind size:14.0f color:MGCOutgoingIconColor(dark) toImageView:_outgoingIcon];
            _lastVideo = entry.video;
            _lastDark = dark;
        }
    }
    _lastOutgoing = showOut;

    /* Avatar */
    [_avatarView configureWithPeerId:entry.peerId title:entry.title online:NO hasStory:NO];

    /* Title: destructive red when missed == YES */
    _titleLabel.text = entry.displayTitle ? entry.displayTitle : @"";
    _titleLabel.textColor = entry.missed ? MGCMissedRedColor() : th.primaryTextColor;

    /* Subtitle */
    _subtitleLabel.text = entry.displaySubtitle ? entry.displaySubtitle : @"";
    _subtitleLabel.textColor = MGCSecondaryTextColor();

    /* Date */
    NSString *dText = entry.displayDate ? entry.displayDate : @"";
    _dateLabel.text = dText;
    _dateLabel.textColor = MGCSecondaryTextColor();
    CGSize dsz = [dText sizeWithFont:_dateLabel.font];
    _dateWidth = ceilf(dsz.width);

    /* Info (i) button (cached across cell reuse) */
    UIColor *accent = th.accentColor;
    if (![_infoButton imageForState:UIControlStateNormal] || _lastInfoDark != dark || !_lastAccentColor || ![_lastAccentColor isEqual:accent]) {
        UIImage *infoImg = MGCInfoCircleImage(accent);
        [_infoButton setImage:infoImg forState:UIControlStateNormal];
        [_lastAccentColor release];
        _lastAccentColor = [accent retain];
        _lastInfoDark = dark;
    }
    _infoButton.alpha = self.editing ? 0.0f : 1.0f;
    _infoButton.userInteractionEnabled = !self.editing;

    /* Separator */
    _sepView.hidden = (groupedMode && isLast);
    _sepView.backgroundColor = th.separatorColor;

    [self setNeedsLayout];
}

- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
    [super setEditing:editing animated:animated];
    void (^changes)(void) = ^{
        _infoButton.alpha = editing ? 0.0f : 1.0f;
        _infoButton.userInteractionEnabled = !editing;
        [self layoutSubviews];
    };
    if (animated) {
        [UIView animateWithDuration:0.25
                              delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:changes
                         completion:nil];
    } else {
        changes();
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    BOOL narrow = (self.bounds.size.width <= 320.0f);

    CGFloat cardX = _groupedMode ? (narrow ? 12.0f : 16.0f) : 0.0f;
    CGFloat cardW = w - cardX * 2.0f;
    CGFloat cardRight = cardX + cardW;
    _cardBg.frame = CGRectMake(cardX, 0.0f, cardW, h);

    /* Telegram CallListCallItem leftInset = 86pt (72pt on 320pt) */
    CGFloat leftInset = narrow ? 72.0f : 86.0f;

    /* Outgoing icon: x = 6pt on 320pt, 7pt on larger */
    CGFloat iconSz = 14.0f;
    CGFloat iconX = narrow ? 6.0f : (leftInset - 79.0f);
    _outgoingIcon.frame = CGRectMake(cardX + iconX, floorf((h - iconSz) * 0.5f), iconSz, iconSz);

    /* Avatar: 36x36pt at x = 28pt on 320pt, 40x40pt at x = 34pt on larger */
    CGFloat avSz = narrow ? 36.0f : 40.0f;
    CGFloat avX = narrow ? 28.0f : (leftInset - 52.0f);
    _avatarView.frame = CGRectMake(cardX + avX, floorf((h - avSz) * 0.5f), avSz, avSz);

    /* Info (i) button: trailing inset 10pt/12pt (expanded 40x40 tap area around 22x22 glyph) */
    CGFloat infoVisual = 22.0f;
    CGFloat infoTouch = 40.0f;
    CGFloat infoVisualX = cardRight - (narrow ? 10.0f : 12.0f) - infoVisual;
    _infoButton.frame = CGRectMake(infoVisualX - (infoTouch - infoVisual) * 0.5f,
                                   floorf((h - infoTouch) * 0.5f),
                                   infoTouch,
                                   infoTouch);

    /* Date: right inset 40/46pt from edge (+4/5pt editing) */
    CGFloat dateRightInset = narrow ? (self.editing ? 44.0f : 40.0f) : (self.editing ? 51.0f : 46.0f);
    CGFloat dateW = MAX(28.0f, _dateWidth + 2.0f);
    CGFloat dateX = cardRight - dateRightInset - dateW;
    CGFloat dateH = ceilf(_dateLabel.font.lineHeight);
    _dateLabel.frame = CGRectMake(dateX, floorf((h - dateH) * 0.5f), dateW, dateH);

    /* Title & Subtitle with verticalInset = 8pt, titleSpacing = -1pt */
    CGFloat textX = cardX + leftInset;
    CGFloat maxTextW = MAX(40.0f, dateX - textX - 8.0f);
    CGFloat titleH = ceilf(_titleLabel.font.lineHeight);
    CGFloat subH = ceilf(_subtitleLabel.font.lineHeight);
    CGFloat totalTextH = titleH - 1.0f + subH;
    CGFloat textTop = floorf((h - totalTextH) * 0.5f);

    _titleLabel.frame = CGRectMake(textX, textTop, maxTextW, titleH);
    _subtitleLabel.frame = CGRectMake(textX, textTop + titleH - 1.0f, maxTextW, subH);

    /* Separator: 1/scale px, full width to right edge */
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    CGFloat px = 1.0f / scale;
    _sepView.frame = CGRectMake(textX, h - px, MAX(0.0f, cardRight - textX), px);
}

@end

/* ========================================================================== */
/* MGCallsViewController                                                       */
/* ========================================================================== */

static const NSInteger kMGCActionSheetDeleteRow = 7401;
static const NSInteger kMGCActionSheetDeleteAll = 7402;

@interface MGCallsViewController () <UITableViewDataSource, UITableViewDelegate, UIActionSheetDelegate, MGCallListCellDelegate> {
    BOOL _tabMode;
    NSInteger _selectedSegment; /* 0 = All, 1 = Missed */
    BOOL _isEditingList;

    NSMutableArray *_rawCalls;
    NSMutableArray *_groups;
    MGCallGroupEntry *_pendingDeleteEntry;

    /* Navigation bar */
    MGLiquidGlassView *_leftPill;
    UIButton *_leftButton;
    MGLiquidGlassView *_rightPill;
    UIButton *_rightButton;
    MGLiquidGlassView *_segmentedPill;
    UIView *_segmentLens;
    UIButton *_allSegButton;
    UIButton *_missedSegButton;

    /* Table */
    UITableView *_tableView;

    /* Empty state */
    UIView *_emptyContainer;
    UIImageView *_emptyIcon;
    UILabel *_emptyLabel;
    UIButton *_startCallButton;
}
@end

@implementation MGCallsViewController
@synthesize tabMode = _tabMode;

- (id)init {
    return [self initWithTabMode:NO];
}

- (id)initWithTabMode:(BOOL)tabMode {
    self = [super init];
    if (self) {
        _tabMode = tabMode;
        _selectedSegment = 0;
        _rawCalls = [[NSMutableArray alloc] init];
        _groups = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_rawCalls release];
    [_groups release];
    [_pendingDeleteEntry release];
    [_leftPill release];
    [_leftButton release];
    [_rightPill release];
    [_rightButton release];
    [_segmentedPill release];
    [_segmentLens release];
    [_allSegButton release];
    [_missedSegButton release];
    [_tableView release];
    [_emptyContainer release];
    [_emptyIcon release];
    [_emptyLabel release];
    [_startCallButton release];
    [super dealloc];
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return [MGPlatform isPad] ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskPortrait;
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)toInterfaceOrientation {
    if ([MGPlatform isPad]) return YES;
    return toInterfaceOrientation == UIInterfaceOrientationPortrait;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [MGPlatform enableFullScreenLayoutForViewController:self];
    [MGPlatform disableAutomaticInsetsForScrollView:nil inViewController:self];

    /* Table view */
    _tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.backgroundColor = [UIColor clearColor];
    _tableView.allowsSelectionDuringEditing = NO;
    _tableView.rowHeight = [MGCallListCell rowHeight];
    [MGPlatform disableAutomaticInsetsForScrollView:_tableView inViewController:self];
    [self.view addSubview:_tableView];

    /* Empty state container */
    _emptyContainer = [[UIView alloc] initWithFrame:CGRectZero];
    _emptyContainer.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_emptyContainer];

    _emptyIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
    _emptyIcon.contentMode = UIViewContentModeScaleAspectFit;
    [_emptyContainer addSubview:_emptyIcon];

    _emptyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _emptyLabel.font = [MGPlatform systemFontOfSize:16.0f bold:NO];
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.numberOfLines = 0;
    _emptyLabel.backgroundColor = [UIColor clearColor];
    [_emptyContainer addSubview:_emptyLabel];

    _startCallButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _startCallButton.titleLabel.font = [MGPlatform systemFontOfSize:16.5f semibold:YES];
    _startCallButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _startCallButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _startCallButton.imageView.contentMode = UIViewContentModeCenter;
    [_startCallButton setTitleEdgeInsets:UIEdgeInsetsMake(0.0f, 6.0f, 0.0f, -6.0f)];
    [_startCallButton setImageEdgeInsets:UIEdgeInsetsMake(0.0f, -6.0f, 0.0f, 6.0f)];
    _startCallButton.layer.masksToBounds = YES;
    [_startCallButton addTarget:self action:@selector(onStartNewCall) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_startCallButton targetView:_startCallButton];
    [_emptyContainer addSubview:_startCallButton];

    /* Navigation bar: Left pill */
    _leftPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _leftPill.pillShape = YES;
    [self.view addSubview:_leftPill];

    _leftButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _leftButton.titleLabel.font = MGCFontMedium(15.0f);
    [_leftButton addTarget:self action:@selector(onLeftBarButton) forControlEvents:UIControlEventTouchUpInside];
    [_leftPill.contentView addSubview:_leftButton];
    [MGAnimation attachPressBounceToButton:_leftButton targetView:_leftPill];

    /* Navigation bar: Right pill */
    _rightPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _rightPill.pillShape = YES;
    [self.view addSubview:_rightPill];

    _rightButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _rightButton.titleLabel.font = MGCFontMedium(15.0f);
    [_rightButton addTarget:self action:@selector(onRightBarButton) forControlEvents:UIControlEventTouchUpInside];
    [_rightPill.contentView addSubview:_rightButton];
    [MGAnimation attachPressBounceToButton:_rightButton targetView:_rightPill];

    /* Navigation bar: Centered Segmented Glass Title Pill (All | Missed) */
    _segmentedPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _segmentedPill.pillShape = YES;
    [self.view addSubview:_segmentedPill];

    _segmentLens = [[UIView alloc] initWithFrame:CGRectZero];
    _segmentLens.userInteractionEnabled = NO;
    [_segmentedPill.contentView addSubview:_segmentLens];

    _allSegButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _allSegButton.titleLabel.font = MGCFontMedium(15.0f);
    _allSegButton.tag = 0;
    [_allSegButton addTarget:self action:@selector(onSegmentTap:) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_allSegButton targetView:_allSegButton];
    [_segmentedPill.contentView addSubview:_allSegButton];

    _missedSegButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _missedSegButton.titleLabel.font = MGCFontMedium(15.0f);
    _missedSegButton.tag = 1;
    [_missedSegButton addTarget:self action:@selector(onSegmentTap:) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_missedSegButton targetView:_missedSegButton];
    [_segmentedPill.contentView addSubview:_missedSegButton];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applyTheme)
                                                 name:MGThemeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onLanguageChanged)
                                                 name:MGLanguageDidChangeNotification
                                               object:nil];

    [self applyTheme];
    [self loadCachedCalls];
    [self syncCallsFromServer];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self loadCachedCalls];
    [self syncCallsFromServer];
}

/* ========================================================================== */
/* Backend Loading & Grouping                                                  */
/* ========================================================================== */

- (void)replaceRawCallsWithItems:(NSArray *)items {
    [_rawCalls removeAllObjects];
    if ([items isKindOfClass:[NSArray class]]) {
        for (id item in items) {
            MGCallRecord *rec = [MGCallRecord fromBackendItem:item];
            if (rec) [_rawCalls addObject:rec];
        }
    }
    [self rebuildGroups];
}

- (void)loadCachedCalls {
    MGSession *session = [MGSession shared];
    SEL sel = NSSelectorFromString(@"cachedCallLog");
    if ([session respondsToSelector:sel]) {
        typedef NSArray *(*CachedFn)(id, SEL);
        NSArray *cached = ((CachedFn)objc_msgSend)(session, sel);
        [self replaceRawCallsWithItems:cached];
    } else {
        [self rebuildGroups];
    }
}

- (void)syncCallsFromServer {
    MGSession *session = [MGSession shared];
    SEL sel = NSSelectorFromString(@"syncCallLogWithCompletion:");
    if (![session respondsToSelector:sel]) return;

    __block MGCallsViewController *retainedSelf = [self retain];
    void (^completion)(NSArray *, NSString *) = ^(NSArray *calls, NSString *error) {
        (void)error;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (calls && [calls isKindOfClass:[NSArray class]]) {
                [retainedSelf replaceRawCallsWithItems:calls];
            } else {
                [retainedSelf loadCachedCalls];
            }
            [retainedSelf release];
        });
    };
    typedef void (*SyncFn)(id, SEL, void (^)(NSArray *, NSString *));
    ((SyncFn)objc_msgSend)(session, sel, completion);
}

- (void)rebuildGroups {
    [_groups removeAllObjects];

    NSMutableArray *filtered = [NSMutableArray array];
    for (MGCallRecord *rec in _rawCalls) {
        if (_selectedSegment == 1 && !rec.missed) continue;
        [filtered addObject:rec];
    }

    /* Sort newest first */
    [filtered sortUsingComparator:^NSComparisonResult(MGCallRecord *a, MGCallRecord *b) {
        if (a.date > b.date) return NSOrderedAscending;
        if (a.date < b.date) return NSOrderedDescending;
        return NSOrderedSame;
    }];

    /* Group consecutive calls by same local day, peerId, video, missed */
    MGCallGroupEntry *current = nil;
    for (MGCallRecord *rec in filtered) {
        NSInteger dayKey = MGCLocalDayKey(rec.date);
        BOOL canMerge = (current != nil &&
                         current.dayKey == dayKey &&
                         current.peerId == rec.peerId &&
                         current.video == rec.video &&
                         current.missed == rec.missed);
        if (canMerge) {
            current.count += 1;
            current.hasIncoming = current.hasIncoming || !rec.outgoing;
            current.hasOutgoing = current.hasOutgoing || rec.outgoing;
            current.totalDuration += rec.duration;
            if (rec.date > current.latestDate) current.latestDate = rec.date;
            if (rec.messageIds.count > 0) {
                [current.messageIds addObjectsFromArray:rec.messageIds];
            }
        } else {
            current = [[MGCallGroupEntry alloc] init];
            current.peerId = rec.peerId;
            current.peerType = rec.peerType;
            current.accessHash = rec.accessHash;
            current.title = rec.title;
            current.latestDate = rec.date;
            current.totalDuration = rec.duration;
            current.dayKey = dayKey;
            current.video = rec.video;
            current.missed = rec.missed;
            current.hasIncoming = !rec.outgoing;
            current.hasOutgoing = rec.outgoing;
            current.count = 1;
            if (rec.messageIds.count > 0) {
                [current.messageIds addObjectsFromArray:rec.messageIds];
            }
            [_groups addObject:current];
            [current release];
        }
    }

    for (MGCallGroupEntry *g in _groups) {
        [g refreshDisplayStrings];
    }

    if (_groups.count == 0 && _isEditingList) {
        _isEditingList = NO;
        [_tableView setEditing:NO animated:NO];
    }

    [self updateEmptyState];
    [self updateNavButtons];
    [_tableView reloadData];
    if (self.isViewLoaded) {
        [self.view setNeedsLayout];
    }
}

/* ========================================================================== */
/* Theme, Localization & Chrome Updates                                        */
/* ========================================================================== */

- (void)onLanguageChanged {
    for (MGCallGroupEntry *g in _groups) {
        [g refreshDisplayStrings];
    }
    [self applyTheme];
    [_tableView reloadData];
}

- (void)applyTheme {
    MGTheme *th = [MGTheme current];
    BOOL dark = th.isDark;

    self.view.backgroundColor = _tabMode ? MGCPlainBgColor() : MGCGroupedBgColor();

    [_leftPill applyTheme];
    [_rightPill applyTheme];
    [_segmentedPill applyTheme];

    /* Segment lens style: subtle v13.5 glass capsule highlight (zero offscreen shadow) */
    _segmentLens.backgroundColor = dark
        ? [UIColor colorWithWhite:1.0f alpha:0.14f]
        : [UIColor colorWithWhite:0.0f alpha:0.07f];
    _segmentLens.layer.shadowOpacity = 0.0f;
    _segmentLens.layer.shadowRadius = 0.0f;

    [_allSegButton setTitle:MGCLoc(@"All", @"Все") forState:UIControlStateNormal];
    [_missedSegButton setTitle:MGCLoc(@"Missed", @"Пропущ.") forState:UIControlStateNormal];
    [self updateSegmentTextColors];

    /* Empty state */
    UIColor *secColor = MGCSectionHeaderColor();
    _emptyIcon.image = MGCEmptyCallsEmblem(secColor);
    _emptyLabel.textColor = secColor;
    [self updateEmptyState];

    UIImage *callBtnImg = [MGIconCatalog coloredIcon:MGIconProfileCall size:18.0f color:th.accentColor];
    if (!callBtnImg) callBtnImg = [MGIconCatalog coloredIcon:MGIconPhone size:18.0f color:th.accentColor];
    [_startCallButton setImage:callBtnImg forState:UIControlStateNormal];
    [_startCallButton setTitle:MGCLoc(@"Start a New Call", @"Начать звонок") forState:UIControlStateNormal];
    [_startCallButton setTitleColor:th.accentColor forState:UIControlStateNormal];
    [_startCallButton setTitleColor:[th.accentColor colorWithAlphaComponent:0.55f] forState:UIControlStateHighlighted];
    _startCallButton.backgroundColor = [th.accentColor colorWithAlphaComponent:(dark ? 0.18f : 0.12f)];
    _startCallButton.layer.borderWidth = 1.0f / MAX(1.0f, [UIScreen mainScreen].scale);
    _startCallButton.layer.borderColor = [th.accentColor colorWithAlphaComponent:(dark ? 0.35f : 0.22f)].CGColor;

    [self updateNavButtons];
    [_tableView reloadData];
}

- (void)updateSegmentTextColors {
    MGTheme *th = [MGTheme current];
    UIColor *active = th.primaryTextColor;
    UIColor *inactive = MGCSecondaryTextColor();
    [_allSegButton setTitleColor:(_selectedSegment == 0 ? active : inactive) forState:UIControlStateNormal];
    [_missedSegButton setTitleColor:(_selectedSegment == 1 ? active : inactive) forState:UIControlStateNormal];
}

- (void)updateEmptyState {
    BOOL empty = (_groups.count == 0);
    _emptyContainer.hidden = !empty;
    _tableView.hidden = empty;
    if (_selectedSegment == 1) {
        _emptyLabel.text = MGCLoc(@"No missed calls.", @"Пропущенных звонков нет.");
    } else {
        _emptyLabel.text = MGCLoc(@"No voice or video calls yet.\nStart a call with your contacts.",
                                  @"Голосовых и видеозвонков пока нет.\nНачните звонок с контактами.");
    }
}

- (void)updateNavButtons {
    MGTheme *th = [MGTheme current];
    BOOL empty = (_groups.count == 0);
    UIColor *destructive = MGCMissedRedColor();

    /* Reset button image/title cleanly */
    [_leftButton setImage:nil forState:UIControlStateNormal];
    [_leftButton setTitle:nil forState:UIControlStateNormal];
    [_rightButton setImage:nil forState:UIControlStateNormal];
    [_rightButton setTitle:nil forState:UIControlStateNormal];

    if (_tabMode) {
        if (empty) {
            _leftPill.hidden = YES;
            _rightPill.hidden = YES;
        } else if (_isEditingList) {
            _leftPill.hidden = NO;
            _rightPill.hidden = NO;
            _leftButton.titleLabel.font = [MGPlatform systemFontOfSize:15.0f semibold:YES];
            [_leftButton setTitle:MGCLoc(@"Done", @"Готово") forState:UIControlStateNormal];
            [_leftButton setTitleColor:th.accentColor forState:UIControlStateNormal];

            _rightButton.titleLabel.font = MGCFontMedium(15.0f);
            [_rightButton setTitle:MGCLoc(@"Delete All", @"Очистить") forState:UIControlStateNormal];
            [_rightButton setTitleColor:destructive forState:UIControlStateNormal];
        } else {
            _leftPill.hidden = NO;
            _rightPill.hidden = NO;
            _leftButton.titleLabel.font = MGCFontMedium(15.0f);
            [_leftButton setTitle:MGCLoc(@"Edit", @"Изменить") forState:UIControlStateNormal];
            [_leftButton setTitleColor:th.accentColor forState:UIControlStateNormal];

            UIImage *newCallImg = [MGIconCatalog coloredIcon:MGIconProfileCall size:20.0f color:th.accentColor];
            if (!newCallImg) newCallImg = [MGIconCatalog coloredIcon:MGIconPhone size:20.0f color:th.accentColor];
            [_rightButton setImage:newCallImg forState:UIControlStateNormal];
        }
    } else {
        if (_isEditingList && !empty) {
            _leftPill.hidden = NO;
            _rightPill.hidden = NO;
            _leftButton.titleLabel.font = MGCFontMedium(15.0f);
            [_leftButton setTitle:MGCLoc(@"Delete All", @"Очистить") forState:UIControlStateNormal];
            [_leftButton setTitleColor:destructive forState:UIControlStateNormal];

            _rightButton.titleLabel.font = [MGPlatform systemFontOfSize:15.0f semibold:YES];
            [_rightButton setTitle:MGCLoc(@"Done", @"Готово") forState:UIControlStateNormal];
            [_rightButton setTitleColor:th.accentColor forState:UIControlStateNormal];
        } else {
            _leftPill.hidden = NO;
            [MGIconCatalog applyIcon:MGIconBack size:20.0f color:th.accentColor toButton:_leftButton];

            if (empty) {
                _rightPill.hidden = YES;
            } else {
                _rightPill.hidden = NO;
                _rightButton.titleLabel.font = MGCFontMedium(15.0f);
                [_rightButton setTitle:MGCLoc(@"Edit", @"Изменить") forState:UIControlStateNormal];
                [_rightButton setTitleColor:th.accentColor forState:UIControlStateNormal];
            }
        }
    }

    if (self.isViewLoaded) {
        [self.view setNeedsLayout];
    }
}

/* ========================================================================== */
/* Layout                                                                      */
/* ========================================================================== */

- (void)layoutSegmentLens {
    CGRect sb = _segmentedPill.bounds;
    CGFloat lensInset = 3.0f;
    CGFloat segW = floorf((sb.size.width - lensInset * 2.0f) * 0.5f);
    CGFloat segH = MAX(0.0f, sb.size.height - lensInset * 2.0f);
    CGFloat lensX = (_selectedSegment == 0) ? lensInset : (sb.size.width - lensInset - segW);
    _segmentLens.frame = CGRectMake(lensX, lensInset, segW, segH);
    _segmentLens.layer.cornerRadius = segH * 0.5f;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self.view];
    mg_ui_metrics m = [MGPlatform metricsForWidth:b.size.width];
    CGFloat topY = [MGPlatform topBarOriginYForView:self.view];
    CGFloat w = b.size.width;
    BOOL narrow = (w <= 320.0f);
    CGFloat barH = 44.0f;
    CGFloat side = narrow ? 12.0f : 16.0f;

    /* Floating glass pill button widths (44pt height capsules) */
    CGFloat leftW = barH;
    NSString *leftTitle = [_leftButton titleForState:UIControlStateNormal];
    if (leftTitle.length > 0) {
        CGSize tsz = [leftTitle sizeWithFont:_leftButton.titleLabel.font];
        leftW = MAX(barH + 14.0f, ceilf(tsz.width) + 28.0f);
    }

    CGFloat rightW = barH;
    NSString *rightTitle = [_rightButton titleForState:UIControlStateNormal];
    if (rightTitle.length > 0) {
        CGSize tsz = [rightTitle sizeWithFont:_rightButton.titleLabel.font];
        rightW = MAX(barH + 14.0f, ceilf(tsz.width) + 28.0f);
    }

    _leftPill.pillShape = YES;
    _leftPill.frame = CGRectMake(side, topY, leftW, barH);
    _leftButton.frame = _leftPill.bounds;

    _rightPill.pillShape = YES;
    _rightPill.frame = CGRectMake(w - side - rightW, topY, rightW, barH);
    _rightButton.frame = _rightPill.bounds;

    /* Telegram v13.5 floating MGLiquidGlassView segmented capsule (h = 44pt, r = 22pt) */
    CGFloat segH = barH;
    CGFloat maxSegW = w - (MAX(leftW, rightW) + side + 10.0f) * 2.0f;
    CGFloat segW = MIN(196.0f, MAX(124.0f, maxSegW));
    CGFloat segX = floorf((w - segW) * 0.5f);
    _segmentedPill.frame = CGRectMake(segX, topY, segW, segH);
    _segmentedPill.cornerRadius = 22.0f;
    _segmentedPill.pillShape = YES;
    _segmentedPill.backgroundColor = [UIColor clearColor];
    _allSegButton.frame = CGRectMake(3.0f, 0.0f, floorf((segW - 6.0f) * 0.5f), segH);
    _missedSegButton.frame = CGRectMake(floorf(segW * 0.5f), 0.0f, floorf((segW - 6.0f) * 0.5f), segH);
    [self layoutSegmentLens];

    [self.view bringSubviewToFront:_leftPill];
    [self.view bringSubviewToFront:_rightPill];
    [self.view bringSubviewToFront:_segmentedPill];

    /* Table view full-bleed under floating glass capsules */
    _tableView.frame = b;
    CGFloat bottomInset = safe.bottom + (_tabMode ? m.tab_bar_height : 0.0f);
    UIEdgeInsets inset = UIEdgeInsetsMake(topY + 52.0f, 0.0f, bottomInset, 0.0f);
    _tableView.contentInset = inset;
    _tableView.scrollIndicatorInsets = inset;

    /* Empty state (Telegram CallListControllerNode, compact 108pt emblem on 320x568) */
    CGFloat visibleTop = topY + 52.0f;
    CGFloat visibleH = MAX(200.0f, b.size.height - visibleTop - bottomInset);
    _emptyContainer.frame = CGRectMake(0.0f, visibleTop, b.size.width, visibleH);

    BOOL compactEmpty = (narrow || b.size.height <= 568.0f);
    CGFloat iconSz = compactEmpty ? 108.0f : 148.0f;
    CGFloat labelMaxW = MAX(180.0f, b.size.width - 64.0f);
    CGSize labelSz = [_emptyLabel.text sizeWithFont:_emptyLabel.font
                                  constrainedToSize:CGSizeMake(labelMaxW, 120.0f)
                                      lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat labelH = MAX(24.0f, ceilf(labelSz.height));
    CGFloat btnH = 44.0f;
    CGFloat btnW = MIN(b.size.width - 64.0f, compactEmpty ? 224.0f : 260.0f);
    CGFloat totalH = iconSz + (compactEmpty ? 10.0f : 13.0f) + labelH + (compactEmpty ? 18.0f : 23.0f) + btnH;
    CGFloat startY = floorf((visibleH - totalH) * 0.5f);
    if (startY < 12.0f) startY = 12.0f;

    _emptyIcon.frame = CGRectMake(floorf((b.size.width - iconSz) * 0.5f), startY, iconSz, iconSz);
    _emptyLabel.frame = CGRectMake(32.0f, startY + iconSz + (compactEmpty ? 10.0f : 13.0f), b.size.width - 64.0f, labelH);
    _startCallButton.frame = CGRectMake(floorf((b.size.width - btnW) * 0.5f),
                                        startY + iconSz + (compactEmpty ? 10.0f : 13.0f) + labelH + (compactEmpty ? 18.0f : 23.0f),
                                        btnW, btnH);
    _startCallButton.layer.cornerRadius = btnH * 0.5f;
}

/* ========================================================================== */
/* Actions                                                                     */
/* ========================================================================== */

- (void)onSegmentTap:(UIButton *)sender {
    NSInteger idx = sender.tag;
    if (idx == _selectedSegment) return;
    [MGPlatform triggerSelectionHaptic];
    _selectedSegment = idx;
    [self updateSegmentTextColors];

    [MGAnimation springDuration:0.4 damping:0.82f velocity:0.4f animations:^{
        [self layoutSegmentLens];
    } completion:nil];

    [self rebuildGroups];
}

- (void)setListEditing:(BOOL)editing {
    _isEditingList = editing;
    [_tableView setEditing:editing animated:YES];
    [self updateNavButtons];
}

- (void)onLeftBarButton {
    [MGPlatform triggerSelectionHaptic];
    if (_tabMode) {
        [self setListEditing:!_isEditingList];
    } else {
        if (_isEditingList) {
            [self showDeleteAllActionSheet];
        } else {
            [self.navigationController popViewControllerAnimated:YES];
        }
    }
}

- (void)onRightBarButton {
    [MGPlatform triggerSelectionHaptic];
    if (_tabMode) {
        if (_isEditingList) {
            [self showDeleteAllActionSheet];
        } else {
            [self onStartNewCall];
        }
    } else {
        [self setListEditing:!_isEditingList];
    }
}

- (void)onStartNewCall {
    [MGPlatform triggerSelectionHaptic];
    MGContactsViewController *vc = [[MGContactsViewController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}

- (void)showDeleteRowActionSheetForEntry:(MGCallGroupEntry *)entry {
    if (!entry) return;
    [_pendingDeleteEntry release];
    _pendingDeleteEntry = [entry retain];

    NSString *name = entry.title.length ? entry.title : MGCLoc(@"User", @"Пользователь");
    NSString *revokeTitle = MGCIsRU()
        ? [NSString stringWithFormat:@"Удалить для %@", name]
        : [NSString stringWithFormat:@"Delete for %@", name];
    NSString *meTitle = MGCLoc(@"Delete for Me", @"Удалить у меня");
    NSString *cancelTitle = MGCLoc(@"Cancel", @"Отмена");

    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil
                                                       delegate:self
                                              cancelButtonTitle:cancelTitle
                                         destructiveButtonTitle:revokeTitle
                                              otherButtonTitles:meTitle, nil];
    sheet.tag = kMGCActionSheetDeleteRow;
    if ([MGPlatform isPad]) {
        [sheet showFromRect:CGRectMake(self.view.bounds.size.width * 0.5f, self.view.bounds.size.height * 0.5f, 1.0f, 1.0f)
                     inView:self.view
                   animated:YES];
    } else {
        [sheet showInView:self.view];
    }
    [sheet release];
}

- (void)showDeleteAllActionSheet {
    if (_groups.count == 0) return;
    NSString *allTitle = MGCLoc(@"Delete for Everyone", @"Удалить для всех");
    NSString *meTitle = MGCLoc(@"Delete for Me", @"Удалить у меня");
    NSString *cancelTitle = MGCLoc(@"Cancel", @"Отмена");

    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:MGCLoc(@"Delete all recent calls?", @"Удалить все недавние звонки?")
                                                       delegate:self
                                              cancelButtonTitle:cancelTitle
                                         destructiveButtonTitle:allTitle
                                              otherButtonTitles:meTitle, nil];
    sheet.tag = kMGCActionSheetDeleteAll;
    if ([MGPlatform isPad]) {
        [sheet showFromRect:_rightPill.frame inView:self.view animated:YES];
    } else {
        [sheet showInView:self.view];
    }
    [sheet release];
}

- (void)performDeleteEntry:(MGCallGroupEntry *)entry revoke:(BOOL)revoke {
    if (!entry) return;
    MGSession *session = [MGSession shared];
    SEL sel = NSSelectorFromString(@"deleteCallMessages:inDialog:revoke:completion:");
    if ([session respondsToSelector:sel] && entry.messageIds.count > 0) {
        MGDialogItem *dlg = [entry resolveDialog];
        NSArray *msgIds = [NSArray arrayWithArray:entry.messageIds];
        __block MGCallsViewController *retainedSelf = [self retain];
        void (^completion)(NSString *) = ^(NSString *error) {
            (void)error;
            dispatch_async(dispatch_get_main_queue(), ^{
                [retainedSelf loadCachedCalls];
                [retainedSelf release];
            });
        };
        typedef void (*DelFn)(id, SEL, NSArray *, MGDialogItem *, BOOL, void (^)(NSString *));
        ((DelFn)objc_msgSend)(session, sel, msgIds, dlg, revoke, completion);
    }

    /* Optimistically remove matching entries locally for snappy UX */
    NSSet *dropSet = [NSSet setWithArray:entry.messageIds];
    if (dropSet.count > 0) {
        NSMutableArray *keep = [NSMutableArray array];
        for (MGCallRecord *r in _rawCalls) {
            BOOL matches = NO;
            for (NSNumber *mid in r.messageIds) {
                if ([dropSet containsObject:mid]) { matches = YES; break; }
            }
            if (!matches) [keep addObject:r];
        }
        [_rawCalls setArray:keep];
    }
    [_groups removeObject:entry];
    [self updateEmptyState];
    [self updateNavButtons];
    [_tableView reloadData];
}

- (void)performDeleteAllRevoke:(BOOL)revoke {
    MGSession *session = [MGSession shared];
    SEL sel = NSSelectorFromString(@"deleteAllCallHistoryRevoke:completion:");
    if ([session respondsToSelector:sel]) {
        __block MGCallsViewController *retainedSelf = [self retain];
        void (^completion)(NSString *) = ^(NSString *error) {
            (void)error;
            dispatch_async(dispatch_get_main_queue(), ^{
                [retainedSelf loadCachedCalls];
                [retainedSelf release];
            });
        };
        typedef void (*DelAllFn)(id, SEL, BOOL, void (^)(NSString *));
        ((DelAllFn)objc_msgSend)(session, sel, revoke, completion);
    }

    [_rawCalls removeAllObjects];
    [_groups removeAllObjects];
    _isEditingList = NO;
    [_tableView setEditing:NO animated:YES];
    [self updateEmptyState];
    [self updateNavButtons];
    [_tableView reloadData];
}

- (void)actionSheet:(UIActionSheet *)actionSheet clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (actionSheet.tag == kMGCActionSheetDeleteRow) {
        MGCallGroupEntry *entry = [[_pendingDeleteEntry retain] autorelease];
        [_pendingDeleteEntry release];
        _pendingDeleteEntry = nil;
        if (buttonIndex == actionSheet.cancelButtonIndex || !entry) return;
        BOOL revoke = (buttonIndex == actionSheet.destructiveButtonIndex);
        [self performDeleteEntry:entry revoke:revoke];
    } else if (actionSheet.tag == kMGCActionSheetDeleteAll) {
        if (buttonIndex == actionSheet.cancelButtonIndex) return;
        BOOL revoke = (buttonIndex == actionSheet.destructiveButtonIndex);
        [self performDeleteAllRevoke:revoke];
    }
}

/* ========================================================================== */
/* MGCallListCellDelegate                                                      */
/* ========================================================================== */

- (void)callListCellDidTapInfo:(MGCallListCell *)cell {
    NSIndexPath *ip = [_tableView indexPathForCell:cell];
    if (!ip || ip.row < 0 || ip.row >= (NSInteger)_groups.count) return;
    MGCallGroupEntry *entry = [_groups objectAtIndex:(NSUInteger)ip.row];
    [MGPlatform triggerSelectionHaptic];
    MGDialogItem *dlg = [entry resolveDialog];
    MGProfileViewController *vc = [[MGProfileViewController alloc] initWithDialog:dlg];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}

/* ========================================================================== */
/* UITableViewDataSource / UITableViewDelegate                                 */
/* ========================================================================== */

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return (NSInteger)_groups.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    (void)tableView; (void)section;
    if (_groups.count == 0) return 0.0f;
    if (_tabMode && _selectedSegment == 0) return 28.0f;
    if (!_tabMode) return 10.0f;
    return 0.0f;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    (void)tableView; (void)section;
    if (_groups.count == 0) return nil;
    if (_tabMode && _selectedSegment == 0) {
        UIView *hdr = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, tableView.bounds.size.width, 28.0f)] autorelease];
        hdr.backgroundColor = [UIColor clearColor];

        UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(16.0f, 6.0f, tableView.bounds.size.width - 32.0f, 18.0f)];
        lbl.text = MGCLoc(@"RECENT CALLS", @"ПОСЛЕДНИЕ ЗВОНКИ");
        lbl.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
        lbl.textColor = MGCSectionHeaderColor();
        lbl.backgroundColor = [UIColor clearColor];
        lbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [hdr addSubview:lbl];
        [lbl release];
        return hdr;
    }
    UIView *spacer = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    spacer.backgroundColor = [UIColor clearColor];
    return spacer;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)indexPath;
    return [MGCallListCell rowHeight];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"MGCallListCell";
    MGCallListCell *cell = (MGCallListCell *)[tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[[MGCallListCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
        cell.delegate = self;
    }
    if (indexPath.row >= 0 && indexPath.row < (NSInteger)_groups.count) {
        MGCallGroupEntry *entry = [_groups objectAtIndex:(NSUInteger)indexPath.row];
        BOOL isFirst = (indexPath.row == 0);
        BOOL isLast = (indexPath.row == (NSInteger)_groups.count - 1);
        [cell configureWithEntry:entry groupedMode:(!_tabMode) isFirst:isFirst isLast:isLast];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)_groups.count) return;
    MGCallGroupEntry *entry = [_groups objectAtIndex:(NSUInteger)indexPath.row];
    [MGPlatform triggerSelectionHaptic];
    MGDialogItem *dlg = [entry resolveDialog];
    MGChatViewController *vc = [[MGChatViewController alloc] initWithDialog:dlg];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)indexPath;
    return YES;
}

- (NSString *)tableView:(UITableView *)tableView titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)indexPath;
    return MGCLoc(@"Delete", @"Удалить");
}

- (NSArray *)tableView:(UITableView *)tableView editActionsForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    Class actionCls = NSClassFromString(@"UITableViewRowAction");
    if (!actionCls) return nil;

    __block MGCallsViewController *retainedSelf = self;
    NSString *delTitle = MGCLoc(@"Delete", @"Удалить");
    UITableViewRowAction *del = [actionCls rowActionWithStyle:UITableViewRowActionStyleDestructive
                                                        title:delTitle
                                                      handler:^(UITableViewRowAction *action, NSIndexPath *ip) {
        (void)action;
        if (ip.row >= 0 && ip.row < (NSInteger)retainedSelf->_groups.count) {
            MGCallGroupEntry *entry = [retainedSelf->_groups objectAtIndex:(NSUInteger)ip.row];
            [retainedSelf showDeleteRowActionSheetForEntry:entry];
        }
        [retainedSelf->_tableView setEditing:NO animated:YES];
    }];
    del.backgroundColor = MGCSwipeDeleteColor();
    return [NSArray arrayWithObject:del];
}

- (void)tableView:(UITableView *)tableView
commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    if (editingStyle == UITableViewCellEditingStyleDelete) {
        if (indexPath.row >= 0 && indexPath.row < (NSInteger)_groups.count) {
            MGCallGroupEntry *entry = [_groups objectAtIndex:(NSUInteger)indexPath.row];
            [self showDeleteRowActionSheetForEntry:entry];
        }
    }
}

@end
