#import "MGContactsViewController.h"
#import "MGAlertSheet.h"
#import "MGAnimation.h"
#import "MGAvatarView.h"
#import "MGChatViewController.h"
#import "MGIconCatalog.h"
#import "MGLiquidGlassView.h"
#import "MGPlatform.h"
#import "MGProfileViewController.h"
#import "MGSession.h"
#import "MGTheme.h"
#import <QuartzCore/QuartzCore.h>
#include <objc/message.h>

static NSString *const kMGContactsSortOrderKey = @"mg.contacts.sortOrder";
static const CGFloat kMGSearchScrollHeight = 54.0f;
static const CGFloat kMGSearchPillHeight = 44.0f;
static const CGFloat kMGSearchPillPadX = 16.0f;
static const CGFloat kMGActionRowHeight = 50.0f;
static const CGFloat kMGContactRowHeightWithStatus = 52.0f;
static const CGFloat kMGContactRowHeightNoStatus = 50.0f;
static const CGFloat kMGSectionHeaderHeight = 29.0f;
static const CGFloat kMGIndexBarWidth = 20.0f;
static const CGFloat kMGMultiSelectInset = 38.0f;
static const CGFloat kMGDeleteToolbarHeight = 48.0f;

static const NSInteger kMGSheetTagSort = 9401;
static const NSInteger kMGSheetTagContactActions = 9402;
static const NSInteger kMGSheetTagConfirmBulkDelete = 9403;

typedef enum MGContactsSortOrder {
    MGContactsSortByLastSeen = 0,
    MGContactsSortByName = 1
} MGContactsSortOrder;

#pragma mark - Helpers

static BOOL MGContactsIsRu(void) {
    return [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
}

static NSString *MGContactsLoc(NSString *key, NSString *enFallback, NSString *ruFallback) {
    NSString *v = MGLoc(key);
    if (v && ![v isEqualToString:key] && v.length > 0) {
        return v;
    }
    return MGContactsIsRu() ? ruFallback : enFallback;
}

static UIColor *MGContactsRGB(NSUInteger rgb, CGFloat alpha) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0f
                           green:((rgb >> 8) & 0xFF) / 255.0f
                            blue:(rgb & 0xFF) / 255.0f
                           alpha:alpha];
}

static UIColor *MGContactsBackgroundColor(MGTheme *th) {
    return th.isDark ? [UIColor blackColor] : [UIColor whiteColor];
}

static UIColor *MGContactsSeparatorColor(MGTheme *th) {
    return th.isDark ? MGContactsRGB(0x545458, 0.55f) : MGContactsRGB(0xC8C7CC, 1.0f);
}

static UIColor *MGContactsSectionHeaderBgColor(MGTheme *th) {
    return th.isDark ? MGContactsRGB(0x1C1C1E, 1.0f) : MGContactsRGB(0xF7F7F7, 1.0f);
}

static UIColor *MGContactsSectionHeaderTextColor(MGTheme *th) {
    return th.isDark ? MGContactsRGB(0x8D8E93, 1.0f) : MGContactsRGB(0x6D6D72, 1.0f);
}

static UIColor *MGContactsStatusColor(MGTheme *th, BOOL online) {
    if (online) return th.accentColor;
    return th.isDark ? MGContactsRGB(0x98989E, 1.0f) : MGContactsRGB(0x8E8E93, 1.0f);
}

static UIColor *MGContactsSearchFillColor(MGTheme *th) {
    return th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.10f]
        : [UIColor colorWithWhite:0.0f alpha:0.06f];
}

static UIColor *MGContactsSelectionHighlightColor(MGTheme *th) {
    return th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.09f]
        : [UIColor colorWithWhite:0.0f alpha:0.05f];
}

static UIColor *MGContactsDestructiveColor(MGTheme *th) {
    return th.destructiveColor ? th.destructiveColor : MGContactsRGB(0xFF3B30, 1.0f);
}

static UIFont *MGContactsMediumFont(CGFloat size) {
    static struct { BOOL valid; CGFloat size; UIFont *font; } sCache[8];
    static int sNext = 0;
    for (int i = 0; i < 8; ++i) {
        if (sCache[i].valid && fabsf((float)(sCache[i].size - size)) < 0.01f) {
            return sCache[i].font;
        }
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
        [sCache[sNext].font release];
        sCache[sNext].valid = YES;
        sCache[sNext].size = size;
        sCache[sNext].font = [font retain];
        sNext = (sNext + 1) % 8;
    }
    return font;
}

static UIFont *MGContactsRegularFont(CGFloat size) {
    return [MGPlatform systemFontOfSize:size bold:NO];
}

static void MGContactsApplyContinuousCurve(CALayer *layer) {
    if (!layer) return;
    SEL sel = NSSelectorFromString(@"setCornerCurve:");
    if ([layer respondsToSelector:sel]) {
        typedef void (*SetCurveFn)(id, SEL, NSString *);
        ((SetCurveFn)objc_msgSend)(layer, sel, @"continuous");
    }
}

static UIImage *MGContactsSortLinesIcon(CGFloat size, UIColor *color) {
    CGFloat scale = [UIScreen mainScreen].scale;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [color setStroke];
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGFloat lw = MAX(1.5f, size * 0.09f);
    CGContextSetLineWidth(ctx, lw);

    CGFloat left = 2.0f;
    CGFloat cy = size * 0.5f;
    CGFloat gap = size * 0.26f;
    CGFloat w1 = size - 4.0f;
    CGFloat w2 = (size - 4.0f) * 0.68f;
    CGFloat w3 = (size - 4.0f) * 0.38f;

    CGContextMoveToPoint(ctx, left, cy - gap);
    CGContextAddLineToPoint(ctx, left + w1, cy - gap);

    CGContextMoveToPoint(ctx, left, cy);
    CGContextAddLineToPoint(ctx, left + w2, cy);

    CGContextMoveToPoint(ctx, left, cy + gap);
    CGContextAddLineToPoint(ctx, left + w3, cy + gap);

    CGContextStrokePath(ctx);
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

static NSString *MGContactsSectionKeyForTitle(NSString *title) {
    if (!title.length) return @"#";
    NSString *trimmed = [title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length) return @"#";
    NSRange firstRange = [trimmed rangeOfComposedCharacterSequenceAtIndex:0];
    if (firstRange.location == NSNotFound || firstRange.length == 0) return @"#";
    NSString *first = [[trimmed substringWithRange:firstRange] uppercaseString];
    if (!first.length) return @"#";
    unichar ch = [first characterAtIndex:0];
    if (ch >= 'A' && ch <= 'Z') {
        return first;
    }
    if (ch == 0x0401) { /* Ё -> Е */
        return @"\u0415";
    }
    if (ch >= 0x0410 && ch <= 0x042F) { /* А..Я */
        return first;
    }
    return @"#";
}

static NSInteger MGContactsSectionRank(NSString *key) {
    if (!key.length) return 1000;
    unichar ch = [key characterAtIndex:0];
    if (ch >= 'A' && ch <= 'Z') return (NSInteger)(ch - 'A');
    if (ch >= 0x0410 && ch <= 0x042F) return 100 + (NSInteger)(ch - 0x0410);
    return 1000;
}

static NSString *MGContactsStatusStringForDialog(MGDialogItem *item) {
    if (!item) return @"";
    if (item.statusText.length > 0) return item.statusText;
    if (item.online) return MGLoc(@"Status.Online");
    if (item.username.length > 0) return [@"@" stringByAppendingString:item.username];
    return @"";
}

static NSString *MGContactsNormalizeDigits(NSString *s) {
    if (!s.length) return @"";
    NSMutableString *out = [NSMutableString stringWithCapacity:s.length];
    for (NSUInteger i = 0; i < s.length; ++i) {
        unichar c = [s characterAtIndex:i];
        if (c >= '0' && c <= '9') {
            [out appendFormat:@"%C", c];
        }
    }
    return out;
}

static void MGContactsSetNameOnLabel(UILabel *label, NSString *title, UIColor *textColor) {
    NSString *safeTitle = title ? title : @"";
    UIFont *mediumFont = MGContactsMediumFont(17.0f);
    if (![label respondsToSelector:@selector(setAttributedText:)] || ![MGPlatform isAtLeastIOS:6 minor:0]) {
        label.font = mediumFont;
        label.textColor = textColor;
        label.text = safeTitle;
        return;
    }
    UIFont *regularFont = MGContactsRegularFont(17.0f);
    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:safeTitle];
    NSRange full = NSMakeRange(0, safeTitle.length);
    if (safeTitle.length > 0) {
        [attr addAttribute:NSForegroundColorAttributeName value:textColor range:full];
        NSRange spaceRange = [safeTitle rangeOfString:@" " options:NSBackwardsSearch];
        if (spaceRange.location != NSNotFound && spaceRange.location + 1 < safeTitle.length) {
            NSRange firstRange = NSMakeRange(0, spaceRange.location + 1);
            NSRange lastRange = NSMakeRange(spaceRange.location + 1, safeTitle.length - (spaceRange.location + 1));
            [attr addAttribute:NSFontAttributeName value:regularFont range:firstRange];
            [attr addAttribute:NSFontAttributeName value:mediumFont range:lastRange];
        } else {
            [attr addAttribute:NSFontAttributeName value:mediumFont range:full];
        }
    }
    label.attributedText = attr;
    [attr release];
}

#pragma mark - MGContactCheckView

static UIImage *MGContactCheckImage(BOOL checked, BOOL isDark, UIColor *accentColor, CGFloat size) {
    static struct {
        BOOL valid;
        BOOL checked;
        BOOL isDark;
        UIColor *accent;
        CGFloat size;
        UIImage *img;
    } sCheckCache[8];
    static int sNext = 0;

    for (int i = 0; i < 8; ++i) {
        if (sCheckCache[i].valid &&
            sCheckCache[i].checked == checked &&
            sCheckCache[i].isDark == isDark &&
            fabsf((float)(sCheckCache[i].size - size)) < 0.25f &&
            ((!checked) || (sCheckCache[i].accent && accentColor && [sCheckCache[i].accent isEqual:accentColor]))) {
            return sCheckCache[i].img;
        }
    }

    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGRect circle = CGRectInset(CGRectMake(0.0f, 0.0f, size, size), 1.5f, 1.5f);
        if (checked) {
            UIColor *fill = accentColor ? accentColor : MGContactsRGB(0x007AFF, 1.0f);
            [fill setFill];
            CGContextFillEllipseInRect(ctx, circle);

            [[UIColor whiteColor] setStroke];
            CGContextSetLineWidth(ctx, 2.0f);
            CGContextSetLineCap(ctx, kCGLineCapRound);
            CGContextSetLineJoin(ctx, kCGLineJoinRound);
            CGContextMoveToPoint(ctx, size * 0.28f, size * 0.51f);
            CGContextAddLineToPoint(ctx, size * 0.44f, size * 0.67f);
            CGContextAddLineToPoint(ctx, size * 0.74f, size * 0.35f);
            CGContextStrokePath(ctx);
        } else {
            UIColor *stroke = isDark ? [UIColor colorWithWhite:1.0f alpha:0.35f] : MGContactsRGB(0xC7C7CC, 1.0f);
            [stroke setStroke];
            CGContextSetLineWidth(ctx, 1.5f);
            CGContextStrokeEllipseInRect(ctx, circle);
        }
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    if (img) {
        [sCheckCache[sNext].accent release];
        [sCheckCache[sNext].img release];
        sCheckCache[sNext].valid = YES;
        sCheckCache[sNext].checked = checked;
        sCheckCache[sNext].isDark = isDark;
        sCheckCache[sNext].accent = checked ? [accentColor retain] : nil;
        sCheckCache[sNext].size = size;
        sCheckCache[sNext].img = [img retain];
        sNext = (sNext + 1) % 8;
    }
    return img;
}

@interface MGContactCheckView : UIImageView {
    BOOL _checked;
    BOOL _isDark;
    UIColor *_accentColor;
    BOOL _hasImage;
}
@property (nonatomic, assign) BOOL checked;
- (void)updateDark:(BOOL)isDark accentColor:(UIColor *)accent;
@end

@implementation MGContactCheckView

@synthesize checked = _checked;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.contentMode = UIViewContentModeScaleAspectFit;
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)dealloc {
    [_accentColor release];
    [super dealloc];
}

- (void)refreshCheckImage {
    UIColor *acc = _accentColor ? _accentColor : MGContactsRGB(0x007AFF, 1.0f);
    self.image = MGContactCheckImage(_checked, _isDark, acc, 22.0f);
    _hasImage = YES;
}

- (void)setChecked:(BOOL)checked {
    if (_checked != checked || !_hasImage) {
        _checked = checked;
        [self refreshCheckImage];
    }
}

- (void)updateDark:(BOOL)isDark accentColor:(UIColor *)accent {
    BOOL sameColor = (_accentColor == accent) || (_accentColor && accent && [_accentColor isEqual:accent]);
    if (_isDark != isDark || !sameColor || !_hasImage) {
        _isDark = isDark;
        [_accentColor release];
        _accentColor = [accent retain];
        [self refreshCheckImage];
    }
}

@end

#pragma mark - MGContactCell

@interface MGContactCell : UITableViewCell {
    MGContactCheckView *_checkView;
    UIImageView *_actionIcon;
    MGAvatarView *_avatarView;
    UILabel *_nameLbl;
    UILabel *_statusLbl;
    UIView *_sepView;
    UIView *_selBgView;
    BOOL _isActionRow;
    BOOL _hasStatus;
    BOOL _multiSelect;
    int64_t _peerId;
    NSString *_cachedTitle;
    BOOL _cachedTitleDark;
    UIColor *_cachedTitleColor;
}
@property (nonatomic, assign, readonly) int64_t peerId;
- (void)configureWithDialog:(MGDialogItem *)item
                     isLast:(BOOL)isLast
                multiSelect:(BOOL)multiSelect
                   selected:(BOOL)selected;
- (void)configureInviteRowWithTitle:(NSString *)title isLast:(BOOL)isLast;
- (void)refreshAvatarIfPeerId:(int64_t)peerId title:(NSString *)title online:(BOOL)online;
@end

@implementation MGContactCell

@synthesize peerId = _peerId;

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.opaque = YES;
        self.contentView.opaque = YES;
        self.selectionStyle = UITableViewCellSelectionStyleDefault;

        _selBgView = [[UIView alloc] initWithFrame:CGRectZero];
        self.selectedBackgroundView = _selBgView;

        _checkView = [[MGContactCheckView alloc] initWithFrame:CGRectZero];
        _checkView.hidden = YES;
        [self.contentView addSubview:_checkView];

        _actionIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
        _actionIcon.contentMode = UIViewContentModeScaleAspectFit;
        [self.contentView addSubview:_actionIcon];

        _avatarView = [[MGAvatarView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_avatarView];

        _nameLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        _nameLbl.opaque = YES;
        _nameLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        _nameLbl.font = MGContactsMediumFont(17.0f);
        [self.contentView addSubview:_nameLbl];

        _statusLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        _statusLbl.opaque = YES;
        _statusLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        _statusLbl.font = MGContactsRegularFont(13.0f);
        [self.contentView addSubview:_statusLbl];

        _sepView = [[UIView alloc] initWithFrame:CGRectZero];
        _sepView.opaque = YES;
        [self.contentView addSubview:_sepView];
    }
    return self;
}

- (void)dealloc {
    [_checkView release];
    [_actionIcon release];
    [_avatarView release];
    [_nameLbl release];
    [_statusLbl release];
    [_sepView release];
    [_selBgView release];
    [_cachedTitle release];
    [_cachedTitleColor release];
    [super dealloc];
}

- (void)configureWithDialog:(MGDialogItem *)item
                     isLast:(BOOL)isLast
                multiSelect:(BOOL)multiSelect
                   selected:(BOOL)selected {
    MGTheme *th = [MGTheme current];
    UIColor *bg = MGContactsBackgroundColor(th);
    _isActionRow = NO;
    _multiSelect = multiSelect;
    _peerId = item.peerId;

    self.backgroundColor = bg;
    self.contentView.backgroundColor = bg;
    _selBgView.backgroundColor = MGContactsSelectionHighlightColor(th);

    _checkView.hidden = !multiSelect;
    [_checkView updateDark:th.isDark accentColor:th.accentColor];
    _checkView.checked = selected;

    _actionIcon.hidden = YES;
    _avatarView.hidden = NO;
    [_avatarView configureWithPeerId:item.peerId title:item.title online:item.online hasStory:NO];

    _nameLbl.backgroundColor = bg;
    if (![_cachedTitle isEqualToString:(item.title ? item.title : @"")] ||
        _cachedTitleDark != th.isDark ||
        !_cachedTitleColor ||
        ![_cachedTitleColor isEqual:th.primaryTextColor]) {
        [_cachedTitle release];
        _cachedTitle = [(item.title ? item.title : @"") copy];
        _cachedTitleDark = th.isDark;
        [_cachedTitleColor release];
        _cachedTitleColor = [th.primaryTextColor retain];
        MGContactsSetNameOnLabel(_nameLbl, item.title, th.primaryTextColor);
    }

    NSString *st = MGContactsStatusStringForDialog(item);
    _hasStatus = (st.length > 0);
    _statusLbl.hidden = !_hasStatus;
    if (_hasStatus) {
        _statusLbl.text = st;
        _statusLbl.font = MGContactsRegularFont(13.0f);
        _statusLbl.textColor = MGContactsStatusColor(th, item.online);
        _statusLbl.backgroundColor = bg;
    }

    _sepView.hidden = isLast;
    _sepView.backgroundColor = MGContactsSeparatorColor(th);
    [self setNeedsLayout];
}

- (void)configureInviteRowWithTitle:(NSString *)title isLast:(BOOL)isLast {
    MGTheme *th = [MGTheme current];
    UIColor *bg = MGContactsBackgroundColor(th);
    _isActionRow = YES;
    _multiSelect = NO;
    _hasStatus = NO;
    _peerId = 0;

    self.backgroundColor = bg;
    self.contentView.backgroundColor = bg;
    _selBgView.backgroundColor = MGContactsSelectionHighlightColor(th);

    _checkView.hidden = YES;
    _avatarView.hidden = YES;
    _actionIcon.hidden = NO;
    [MGIconCatalog applyIcon:MGIconContacts size:24.0f color:th.accentColor toImageView:_actionIcon];

    [_cachedTitle release];
    _cachedTitle = nil;
    _nameLbl.backgroundColor = bg;
    _nameLbl.font = MGContactsMediumFont(17.0f);
    _nameLbl.textColor = th.accentColor;
    if ([_nameLbl respondsToSelector:@selector(setAttributedText:)]) {
        _nameLbl.attributedText = nil;
    }
    _nameLbl.text = title;

    _statusLbl.hidden = YES;
    _sepView.hidden = isLast;
    _sepView.backgroundColor = MGContactsSeparatorColor(th);
    [self setNeedsLayout];
}

- (void)refreshAvatarIfPeerId:(int64_t)peerId title:(NSString *)title online:(BOOL)online {
    if (!_isActionRow && _peerId == peerId && peerId != 0) {
        [_avatarView configureWithPeerId:peerId title:title online:online hasStory:NO];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    CGFloat px = 1.0f / [UIScreen mainScreen].scale;
    BOOL narrow = (self.bounds.size.width <= 320.0f);

    if (_isActionRow) {
        CGFloat iconSize = 24.0f;
        CGFloat iconX = narrow ? 14.0f : 16.0f;
        CGFloat textX = iconX + iconSize + (narrow ? 10.0f : 12.0f);
        CGFloat rightPad = 16.0f;
        _actionIcon.frame = CGRectMake(iconX, floorf((h - iconSize) * 0.5f), iconSize, iconSize);
        _nameLbl.font = MGContactsMediumFont(narrow ? 16.0f : 17.0f);
        _nameLbl.frame = CGRectMake(textX, floorf((h - 22.0f) * 0.5f), MAX(0.0f, w - textX - rightPad), 22.0f);
        _sepView.frame = CGRectMake(textX, h - px, MAX(0.0f, w - textX - rightPad), px);
    } else {
        CGFloat shift = _multiSelect ? kMGMultiSelectInset : 0.0f;
        CGFloat sidePad = narrow ? 12.0f : 15.0f;
        if (_multiSelect) {
            CGFloat cs = 22.0f;
            _checkView.frame = CGRectMake(sidePad, (h - cs) * 0.5f, cs, cs);
        }
        CGFloat av = narrow ? 38.0f : 40.0f;
        _avatarView.frame = CGRectMake(sidePad + shift, (h - av) * 0.5f, av, av);

        CGFloat leftInset = (narrow ? 60.0f : 65.0f) + shift;
        CGFloat rightInset = narrow ? 24.0f : 10.0f;
        CGFloat textW = MAX(0.0f, w - leftInset - rightInset);
        if (_hasStatus) {
            _nameLbl.frame = CGRectMake(leftInset, 7.0f, textW, 21.0f);
            _statusLbl.frame = CGRectMake(leftInset, 28.0f, textW, 17.0f);
        } else {
            _nameLbl.frame = CGRectMake(leftInset, (h - 22.0f) * 0.5f, textW, 22.0f);
        }
        _sepView.frame = CGRectMake(leftInset, h - px, MAX(0.0f, w - leftInset - (narrow ? 12.0f : 16.0f)), px);
    }
}

@end

#pragma mark - MGSectionIndexBar

@protocol MGSectionIndexBarDelegate <NSObject>
- (void)sectionIndexBarDidSelectIndex:(NSInteger)index;
@end

@interface MGSectionIndexBar : UIView {
    NSArray *_titles;
    NSMutableArray *_labels;
    UIColor *_textColor;
    NSInteger _lastIndex;
    id<MGSectionIndexBarDelegate> _delegate;
}
@property (nonatomic, assign) id<MGSectionIndexBarDelegate> delegate;
- (void)setTitles:(NSArray *)titles textColor:(UIColor *)color;
@end

@implementation MGSectionIndexBar

@synthesize delegate = _delegate;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        _labels = [[NSMutableArray alloc] init];
        _lastIndex = -1;

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)];
        [self addGestureRecognizer:pan];
        [pan release];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onTap:)];
        [self addGestureRecognizer:tap];
        [tap release];
    }
    return self;
}

- (void)dealloc {
    [_titles release];
    [_labels release];
    [_textColor release];
    [super dealloc];
}

- (void)setTitles:(NSArray *)titles textColor:(UIColor *)color {
    BOOL sameTitles = (_titles == titles || [_titles isEqualToArray:titles]);
    if (!sameTitles) {
        [_titles release];
        _titles = [titles copy];
        for (UILabel *l in _labels) {
            [l removeFromSuperview];
        }
        [_labels removeAllObjects];
        UIFont *font = [MGPlatform systemFontOfSize:11.0f bold:YES];
        for (NSString *t in _titles) {
            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectZero];
            lbl.text = t;
            lbl.font = font;
            lbl.textAlignment = NSTextAlignmentCenter;
            lbl.backgroundColor = [UIColor clearColor];
            lbl.textColor = color;
            [self addSubview:lbl];
            [_labels addObject:lbl];
            [lbl release];
        }
    }
    if (_textColor != color) {
        [_textColor release];
        _textColor = [color retain];
        for (UILabel *lbl in _labels) {
            lbl.textColor = color;
        }
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    NSInteger count = (NSInteger)_labels.count;
    if (count == 0) return;
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat itemH = MIN(15.0f, h / (CGFloat)count);
    CGFloat totalH = itemH * (CGFloat)count;
    CGFloat y = (h - totalH) * 0.5f;
    for (NSInteger i = 0; i < count; ++i) {
        UILabel *lbl = [_labels objectAtIndex:(NSUInteger)i];
        lbl.frame = CGRectMake(0.0f, y + itemH * (CGFloat)i, w, itemH);
    }
}

- (void)notifyForPoint:(CGPoint)pt force:(BOOL)force {
    NSInteger count = (NSInteger)_labels.count;
    if (count == 0) return;
    CGFloat h = self.bounds.size.height;
    CGFloat itemH = MIN(15.0f, h / (CGFloat)count);
    CGFloat totalH = itemH * (CGFloat)count;
    CGFloat startY = (h - totalH) * 0.5f;
    NSInteger idx = (NSInteger)((pt.y - startY) / itemH);
    if (idx < 0) idx = 0;
    if (idx >= count) idx = count - 1;
    if (force || idx != _lastIndex) {
        _lastIndex = idx;
        [MGPlatform triggerSelectionHaptic];
        [_delegate sectionIndexBarDidSelectIndex:idx];
    }
}

- (void)onTap:(UITapGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateEnded) {
        [self notifyForPoint:[gr locationInView:self] force:YES];
    }
}

- (void)onPan:(UIPanGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateBegan) {
        _lastIndex = -1;
        [self notifyForPoint:[gr locationInView:self] force:YES];
    } else if (gr.state == UIGestureRecognizerStateChanged) {
        [self notifyForPoint:[gr locationInView:self] force:NO];
    } else {
        _lastIndex = -1;
    }
}

@end

#pragma mark - MGAddContactSheetView

@interface MGAddContactSheetView : UIView <UITextFieldDelegate> {
    UIView *_dimView;
    MGLiquidGlassView *_card;
    UILabel *_titleLabel;
    UIView *_fieldsBox;
    UITextField *_firstField;
    UITextField *_lastField;
    UITextField *_targetField;
    UIView *_sep1;
    UIView *_sep2;
    UIButton *_cancelBtn;
    UIButton *_addBtn;
    CGFloat _keyboardHeight;
    void (^_completion)(NSString *firstName, NSString *lastName, NSString *phoneOrUsername);
}
- (void)presentInView:(UIView *)host;
@end

@implementation MGAddContactSheetView

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_dimView release];
    [_card release];
    [_titleLabel release];
    [_fieldsBox release];
    [_firstField release];
    [_lastField release];
    [_targetField release];
    [_sep1 release];
    [_sep2 release];
    [_cancelBtn release];
    [_addBtn release];
    [_completion release];
    [super dealloc];
}

- (UITextField *)makeFieldWithPlaceholder:(NSString *)placeholder theme:(MGTheme *)th returnKey:(UIReturnKeyType)retKey {
    UITextField *tf = [[UITextField alloc] initWithFrame:CGRectZero];
    tf.placeholder = placeholder;
    tf.font = MGContactsRegularFont(17.0f);
    tf.textColor = th.primaryTextColor;
    tf.backgroundColor = [UIColor clearColor];
    tf.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    tf.leftView = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 14.0f, 10.0f)] autorelease];
    tf.leftViewMode = UITextFieldViewModeAlways;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    tf.returnKeyType = retKey;
    tf.delegate = self;
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:tf];
    return tf;
}

- (id)initWithCompletion:(void (^)(NSString *firstName, NSString *lastName, NSString *phoneOrUsername))completion {
    self = [super initWithFrame:[UIScreen mainScreen].bounds];
    if (self) {
        _completion = [completion copy];
        MGTheme *th = [MGTheme current];

        _dimView = [[UIView alloc] initWithFrame:self.bounds];
        _dimView.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.42f];
        _dimView.alpha = 0.0f;
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onCancel)];
        [_dimView addGestureRecognizer:tap];
        [tap release];
        [self addSubview:_dimView];

        _card = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
        _card.pillShape = NO;
        _card.cornerRadius = 22.0f;
        _card.highContrastTint = YES;
        [self addSubview:_card];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.text = MGContactsLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт");
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.font = [MGPlatform systemFontOfSize:18.0f semibold:YES];
        _titleLabel.textColor = th.primaryTextColor;
        _titleLabel.backgroundColor = [UIColor clearColor];
        [_card.contentView addSubview:_titleLabel];

        /* Grouped 44pt rows with hairline separators */
        _fieldsBox = [[UIView alloc] initWithFrame:CGRectZero];
        _fieldsBox.backgroundColor = MGContactsSearchFillColor(th);
        _fieldsBox.layer.cornerRadius = 12.0f;
        MGContactsApplyContinuousCurve(_fieldsBox.layer);
        _fieldsBox.clipsToBounds = YES;
        [_card.contentView addSubview:_fieldsBox];

        _firstField = [self makeFieldWithPlaceholder:MGContactsLoc(@"Contacts.FirstName", @"First Name", @"Имя")
                                               theme:th
                                           returnKey:UIReturnKeyNext];
        _firstField.autocapitalizationType = UITextAutocapitalizationTypeWords;
        [_fieldsBox addSubview:_firstField];

        _lastField = [self makeFieldWithPlaceholder:MGContactsLoc(@"Contacts.LastName", @"Last Name", @"Фамилия")
                                              theme:th
                                          returnKey:UIReturnKeyNext];
        _lastField.autocapitalizationType = UITextAutocapitalizationTypeWords;
        [_fieldsBox addSubview:_lastField];

        _targetField = [self makeFieldWithPlaceholder:MGContactsLoc(@"Contacts.PhoneOrUsername", @"Phone or @username", @"Телефон или @username")
                                                theme:th
                                            returnKey:UIReturnKeyDone];
        _targetField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        _targetField.autocorrectionType = UITextAutocorrectionTypeNo;
        _targetField.keyboardType = UIKeyboardTypeDefault;
        [_targetField addTarget:self action:@selector(onFieldsChanged) forControlEvents:UIControlEventEditingChanged];
        [_fieldsBox addSubview:_targetField];

        UIColor *sepColor = [MGContactsSeparatorColor(th) colorWithAlphaComponent:0.55f];
        _sep1 = [[UIView alloc] initWithFrame:CGRectZero];
        _sep1.backgroundColor = sepColor;
        [_fieldsBox addSubview:_sep1];

        _sep2 = [[UIView alloc] initWithFrame:CGRectZero];
        _sep2.backgroundColor = sepColor;
        [_fieldsBox addSubview:_sep2];

        _cancelBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [_cancelBtn setTitle:MGLoc(@"Common.Cancel") forState:UIControlStateNormal];
        [_cancelBtn setTitleColor:th.secondaryTextColor forState:UIControlStateNormal];
        [_cancelBtn setTitleColor:[th.secondaryTextColor colorWithAlphaComponent:0.45f] forState:UIControlStateHighlighted];
        _cancelBtn.backgroundColor = MGContactsSearchFillColor(th);
        _cancelBtn.layer.cornerRadius = 12.0f;
        MGContactsApplyContinuousCurve(_cancelBtn.layer);
        _cancelBtn.titleLabel.font = MGContactsMediumFont(17.0f);
        [_cancelBtn addTarget:self action:@selector(onCancel) forControlEvents:UIControlEventTouchUpInside];
        [MGAnimation attachHighlightAlphaToButton:_cancelBtn];
        [_card.contentView addSubview:_cancelBtn];

        _addBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [_addBtn setTitle:MGContactsLoc(@"Contacts.Add", @"Add", @"Добавить") forState:UIControlStateNormal];
        [_addBtn setTitleColor:th.accentColor forState:UIControlStateNormal];
        [_addBtn setTitleColor:[th.accentColor colorWithAlphaComponent:0.45f] forState:UIControlStateHighlighted];
        _addBtn.backgroundColor = [th.accentColor colorWithAlphaComponent:(th.isDark ? 0.20f : 0.12f)];
        _addBtn.layer.cornerRadius = 12.0f;
        MGContactsApplyContinuousCurve(_addBtn.layer);
        _addBtn.titleLabel.font = MGContactsMediumFont(17.0f);
        [_addBtn addTarget:self action:@selector(onAdd) forControlEvents:UIControlEventTouchUpInside];
        [MGAnimation attachHighlightAlphaToButton:_addBtn];
        [_card.contentView addSubview:_addBtn];

        [self updateAddButtonState];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onKeyboardWillChangeFrame:)
                                                     name:UIKeyboardWillChangeFrameNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onKeyboardWillHide:)
                                                     name:UIKeyboardWillHideNotification
                                                   object:nil];
    }
    return self;
}

- (void)updateAddButtonState {
    MGTheme *th = [MGTheme current];
    NSString *tgt = [_targetField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    BOOL enabled = (tgt.length > 0);
    _addBtn.enabled = enabled;
    _addBtn.alpha = enabled ? 1.0f : 0.55f;
    [_addBtn setTitleColor:(enabled ? th.accentColor : th.secondaryTextColor) forState:UIControlStateNormal];
}

- (void)onFieldsChanged {
    [self updateAddButtonState];
}

- (void)animateLayoutForKeyboardNotification:(NSNotification *)note {
    NSTimeInterval duration = 0.25;
    if (note && note.userInfo) {
        NSNumber *durNum = [note.userInfo objectForKey:UIKeyboardAnimationDurationUserInfoKey];
        if (durNum) duration = [durNum doubleValue];
    }
    if (duration <= 0.0) duration = 0.25;
    [UIView animateWithDuration:duration
                          delay:0.0
                        options:(UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction)
                     animations:^{
        [self setNeedsLayout];
        [self layoutIfNeeded];
    } completion:nil];
}

- (void)onKeyboardWillChangeFrame:(NSNotification *)note {
    if (!self.window) return;
    CGFloat overlap = 0.0f;
    NSValue *val = [note.userInfo objectForKey:UIKeyboardFrameEndUserInfoKey];
    if (val) {
        CGRect kb = [self convertRect:[val CGRectValue] fromView:nil];
        CGRect b = self.bounds;
        if (kb.size.height > 0.0f && kb.origin.y < b.size.height) {
            overlap = MAX(0.0f, b.size.height - kb.origin.y);
        }
    }
    if (fabsf((float)(overlap - _keyboardHeight)) < 0.5f) return;
    _keyboardHeight = overlap;
    [self animateLayoutForKeyboardNotification:note];
}

- (void)onKeyboardWillHide:(NSNotification *)note {
    if (_keyboardHeight <= 0.0f) return;
    _keyboardHeight = 0.0f;
    [self animateLayoutForKeyboardNotification:note];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _dimView.frame = b;

    BOOL narrow = (b.size.width <= 320.0f);
    CGFloat cardW = MIN(b.size.width - (narrow ? 24.0f : 32.0f), 340.0f);
    CGFloat padX = 16.0f;
    CGFloat innerW = cardW - padX * 2.0f;
    CGFloat rowH = 44.0f;
    CGFloat y = 18.0f;

    _titleLabel.frame = CGRectMake(padX, y, innerW, 22.0f);
    y += 22.0f + 12.0f;

    _fieldsBox.frame = CGRectMake(padX, y, innerW, rowH * 3.0f);
    _firstField.frame = CGRectMake(0.0f, 0.0f, innerW, rowH);
    _lastField.frame = CGRectMake(0.0f, rowH, innerW, rowH);
    _targetField.frame = CGRectMake(0.0f, rowH * 2.0f, innerW, rowH);
    CGFloat px = 1.0f / MAX(1.0f, [UIScreen mainScreen].scale);
    _sep1.frame = CGRectMake(14.0f, rowH - px, innerW - 14.0f, px);
    _sep2.frame = CGRectMake(14.0f, rowH * 2.0f - px, innerW - 14.0f, px);
    y += rowH * 3.0f + 14.0f;

    CGFloat gap = 10.0f;
    CGFloat bw = floorf((innerW - gap) * 0.5f);
    _cancelBtn.frame = CGRectMake(padX, y, bw, rowH);
    _addBtn.frame = CGRectMake(padX + bw + gap, y, bw, rowH);
    y += rowH + 16.0f;

    /* Keyboard-aware placement: keep the whole card inside the visible band */
    CGFloat visibleH = MAX(120.0f, b.size.height - _keyboardHeight);
    CGFloat topPad = 10.0f;
    CGFloat originY = floorf((visibleH - y) * 0.5f);
    if (originY < topPad) originY = topPad;
    CGFloat maxY = visibleH - 8.0f - y;
    if (maxY >= topPad && originY > maxY) originY = maxY;
    _card.frame = CGRectMake(floorf((b.size.width - cardW) * 0.5f), originY, cardW, y);
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == _firstField) {
        [_lastField becomeFirstResponder];
    } else if (textField == _lastField) {
        [_targetField becomeFirstResponder];
    } else {
        [self onAdd];
    }
    return YES;
}

- (void)presentInView:(UIView *)host {
    UIView *target = host ? host : [[UIApplication sharedApplication] keyWindow];
    UIImage *backdrop = [MGLiquidGlassView captureFrostedBackdropFromView:target];
    self.frame = target.bounds;
    [target addSubview:self];
    [_card applyFrostedBackdropSnapshot:backdrop fromView:target];
    _keyboardHeight = 0.0f;
    [self setNeedsLayout];
    [self layoutIfNeeded];
    _card.alpha = 0.0f;
    _card.transform = CGAffineTransformMakeScale(0.90f, 0.90f);
    [MGAnimation springDuration:0.30 damping:0.78f velocity:0.4f animations:^{
        _dimView.alpha = 1.0f;
        _card.alpha = 1.0f;
        _card.transform = CGAffineTransformIdentity;
    } completion:nil];
    [_firstField becomeFirstResponder];
}

- (void)dismiss {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self endEditing:YES];
    [_completion release];
    _completion = nil;
    [UIView animateWithDuration:0.16f delay:0.0f
                        options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        _dimView.alpha = 0.0f;
        _card.alpha = 0.0f;
        _card.transform = CGAffineTransformMakeScale(0.92f, 0.92f);
    } completion:^(BOOL finished) {
        (void)finished;
        [self removeFromSuperview];
    }];
}

- (void)onCancel {
    [self dismiss];
}

- (void)onAdd {
    NSString *fn = [_firstField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *ln = [_lastField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *tgt = [_targetField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!tgt.length) {
        [_targetField becomeFirstResponder];
        return;
    }
    void (^cb)(NSString *, NSString *, NSString *) = [[_completion copy] autorelease];
    [self dismiss];
    if (cb) cb(fn, ln, tgt);
}

@end

#pragma mark - MGContactsViewController

@interface MGContactsViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UIActionSheetDelegate, MGSectionIndexBarDelegate> {
    UITableView *_tableView;

    UIView *_navBar;
    UIView *_navLine;
    MGLiquidGlassView *_leftPill;
    MGLiquidGlassView *_rightPill;
    MGLiquidGlassView *_rightSortPill;
    MGLiquidGlassView *_headerGlass;
    UILabel *_titleLabel;
    UIButton *_leftButton;
    UIButton *_rightButton;
    UIButton *_rightSortButton;

    UIView *_headerView;
    MGLiquidGlassView *_searchPill;
    UIImageView *_searchLoupe;
    UITextField *_searchField;
    UIButton *_searchCancelBtn;

    MGSectionIndexBar *_indexBar;

    UIView *_searchEmptyView;
    UIImageView *_searchEmptyIcon;
    UILabel *_searchEmptyTitle;
    UILabel *_searchEmptySub;

    UIView *_deleteToolbar;
    UIView *_deleteToolbarLine;
    UIButton *_deleteSelectedBtn;

    NSArray *_allContacts;
    NSArray *_filteredContacts;
    NSArray *_globalSearchPeers;
    NSArray *_sectionTitles;
    NSArray *_sectionRows;

    MGContactsSortOrder _sortOrder;
    BOOL _isSearching;
    BOOL _searchActive;
    BOOL _isPushed;
    BOOL _multiSelect;
    NSUInteger _searchSeq;

    NSMutableSet *_selectedPeerIds;
    MGDialogItem *_actionDialog;
}
@end

@implementation MGContactsViewController

- (id)init {
    self = [super init];
    if (self) {
        NSInteger saved = [[NSUserDefaults standardUserDefaults] integerForKey:kMGContactsSortOrderKey];
        _sortOrder = (saved == MGContactsSortByName) ? MGContactsSortByName : MGContactsSortByLastSeen;
        _selectedPeerIds = [[NSMutableSet alloc] init];
    }
    return self;
}

- (void)dealloc {
    _searchSeq++;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _tableView.dataSource = nil;
    _tableView.delegate = nil;
    _indexBar.delegate = nil;
    [_tableView release];
    [_navBar release];
    [_navLine release];
    [_leftPill release];
    [_rightPill release];
    [_rightSortPill release];
    [_headerGlass release];
    [_titleLabel release];
    [_leftButton release];
    [_rightButton release];
    [_rightSortButton release];
    [_headerView release];
    [_searchPill release];
    [_searchLoupe release];
    [_searchField release];
    [_searchCancelBtn release];
    [_indexBar release];
    [_searchEmptyView release];
    [_searchEmptyIcon release];
    [_searchEmptyTitle release];
    [_searchEmptySub release];
    [_deleteToolbar release];
    [_deleteToolbarLine release];
    [_deleteSelectedBtn release];
    [_allContacts release];
    [_filteredContacts release];
    [_globalSearchPeers release];
    [_sectionTitles release];
    [_sectionRows release];
    [_selectedPeerIds release];
    [_actionDialog release];
    [super dealloc];
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (NSUInteger)supportedInterfaceOrientations {
    return [MGPlatform isPad] ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskPortrait;
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)toInterfaceOrientation {
    if ([MGPlatform isPad]) return YES;
    return toInterfaceOrientation == UIInterfaceOrientationPortrait;
}

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    [MGPlatform enableFullScreenLayoutForViewController:self];
    MGTheme *th = [MGTheme current];
    UIColor *bg = MGContactsBackgroundColor(th);
    self.view.backgroundColor = bg;

    _tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.backgroundColor = bg;
    _tableView.opaque = YES;
    if ([_tableView respondsToSelector:@selector(setKeyboardDismissMode:)]) {
        typedef void (*SetIntFn)(id, SEL, NSInteger);
        ((SetIntFn)objc_msgSend)(_tableView, @selector(setKeyboardDismissMode:), (NSInteger)1);
    }
    [MGPlatform disableAutomaticInsetsForScrollView:_tableView inViewController:self];
    [self.view addSubview:_tableView];

    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onLongPress:)];
    lp.minimumPressDuration = 0.45;
    [_tableView addGestureRecognizer:lp];
    [lp release];

    /* Collapsible Glass Search Header (54pt height, 44pt pill, 22pt radius, 16pt side padding) */
    _headerView = [[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, self.view.bounds.size.width, kMGSearchScrollHeight)];
    _headerView.backgroundColor = [UIColor clearColor];

    _searchPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _searchPill.pillShape = YES;
    _searchPill.cornerRadius = 22.0f;
    _searchPill.showsShadow = NO;
    [_headerView addSubview:_searchPill];

    _searchLoupe = [[UIImageView alloc] initWithFrame:CGRectZero];
    _searchLoupe.contentMode = UIViewContentModeScaleAspectFit;
    [MGIconCatalog applyIcon:MGIconSearch size:18.0f color:th.secondaryTextColor toImageView:_searchLoupe];
    [_searchPill.contentView addSubview:_searchLoupe];

    _searchField = [[UITextField alloc] initWithFrame:CGRectZero];
    _searchField.placeholder = MGLoc(@"Contacts.SearchPlaceholder");
    _searchField.font = MGContactsRegularFont(17.0f);
    _searchField.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _searchField.textColor = th.primaryTextColor;
    _searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _searchField.autocorrectionType = UITextAutocorrectionTypeNo;
    _searchField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _searchField.returnKeyType = UIReturnKeySearch;
    _searchField.delegate = self;
    [_searchField addTarget:self action:@selector(onSearchEditingChanged) forControlEvents:UIControlEventEditingChanged];
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_searchField];
    [_searchPill.contentView addSubview:_searchField];

    _searchCancelBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_searchCancelBtn setTitle:MGLoc(@"Common.Cancel") forState:UIControlStateNormal];
    [_searchCancelBtn setTitleColor:th.accentColor forState:UIControlStateNormal];
    _searchCancelBtn.titleLabel.font = MGContactsRegularFont(17.0f);
    _searchCancelBtn.alpha = 0.0f;
    _searchCancelBtn.hidden = YES;
    [_searchCancelBtn addTarget:self action:@selector(onSearchCancel) forControlEvents:UIControlEventTouchUpInside];
    [_headerView addSubview:_searchCancelBtn];

    _tableView.tableHeaderView = _headerView;

    /* Right Alphabetical Index Bar (By Name mode only) */
    _indexBar = [[MGSectionIndexBar alloc] initWithFrame:CGRectZero];
    _indexBar.delegate = self;
    _indexBar.hidden = YES;
    [self.view addSubview:_indexBar];

    /* Search empty state (shown when a query matches no contacts or global peers) */
    _searchEmptyView = [[UIView alloc] initWithFrame:CGRectZero];
    _searchEmptyView.backgroundColor = [UIColor clearColor];
    _searchEmptyView.hidden = YES;
    _searchEmptyView.userInteractionEnabled = NO;
    [self.view addSubview:_searchEmptyView];

    _searchEmptyIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
    _searchEmptyIcon.contentMode = UIViewContentModeScaleAspectFit;
    [MGIconCatalog applyIcon:MGIconSearch size:44.0f color:th.secondaryTextColor toImageView:_searchEmptyIcon];
    [_searchEmptyView addSubview:_searchEmptyIcon];

    _searchEmptyTitle = [[UILabel alloc] initWithFrame:CGRectZero];
    _searchEmptyTitle.textAlignment = NSTextAlignmentCenter;
    _searchEmptyTitle.font = MGContactsMediumFont(17.0f);
    _searchEmptyTitle.textColor = th.primaryTextColor;
    _searchEmptyTitle.backgroundColor = [UIColor clearColor];
    [_searchEmptyView addSubview:_searchEmptyTitle];

    _searchEmptySub = [[UILabel alloc] initWithFrame:CGRectZero];
    _searchEmptySub.textAlignment = NSTextAlignmentCenter;
    _searchEmptySub.numberOfLines = 0;
    _searchEmptySub.font = MGContactsRegularFont(14.0f);
    _searchEmptySub.textColor = th.secondaryTextColor;
    _searchEmptySub.backgroundColor = [UIColor clearColor];
    [_searchEmptyView addSubview:_searchEmptySub];

    /* Transparent floating nav strip (zero solid bar backing; v13.5 glass pills float above table) */
    _navBar = [[UIView alloc] initWithFrame:CGRectZero];
    _navBar.opaque = NO;
    _navBar.backgroundColor = [UIColor clearColor];
    _navBar.userInteractionEnabled = NO;
    _navBar.hidden = YES;
    [self.view addSubview:_navBar];

    _navLine = [[UIView alloc] initWithFrame:CGRectZero];
    _navLine.backgroundColor = [UIColor clearColor];
    _navLine.hidden = YES;
    [_navBar addSubview:_navLine];

    /* Left glass pill (Sort / Back / Done) */
    _leftPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _leftPill.pillShape = YES;
    _leftPill.highContrastTint = NO;
    [self.view addSubview:_leftPill];

    _leftButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_leftButton addTarget:self action:@selector(onLeftNavTap) forControlEvents:UIControlEventTouchUpInside];
    [_leftPill.contentView addSubview:_leftButton];
    [MGAnimation attachPressBounceToButton:_leftButton targetView:_leftPill];

    /* Right glass pill (Add) */
    _rightPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _rightPill.pillShape = YES;
    _rightPill.highContrastTint = NO;
    [self.view addSubview:_rightPill];

    _rightButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_rightButton addTarget:self action:@selector(onAddTap) forControlEvents:UIControlEventTouchUpInside];
    [_rightPill.contentView addSubview:_rightButton];
    [MGAnimation attachPressBounceToButton:_rightButton targetView:_rightPill];

    /* Secondary right glass pill (Sort when pushed in navigation mode) */
    _rightSortPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _rightSortPill.pillShape = YES;
    _rightSortPill.highContrastTint = NO;
    [self.view addSubview:_rightSortPill];

    _rightSortButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_rightSortButton addTarget:self action:@selector(onSortTap) forControlEvents:UIControlEventTouchUpInside];
    [_rightSortPill.contentView addSubview:_rightSortButton];
    [MGAnimation attachPressBounceToButton:_rightSortButton targetView:_rightSortPill];

    /* Centered glass title pill */
    _headerGlass = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _headerGlass.pillShape = YES;
    _headerGlass.highContrastTint = NO;
    [self.view addSubview:_headerGlass];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.text = MGLoc(@"Tab.Contacts");
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
    _titleLabel.textColor = th.primaryTextColor;
    _titleLabel.backgroundColor = [UIColor clearColor];
    _titleLabel.adjustsFontSizeToFitWidth = YES;
    _titleLabel.minimumFontSize = 12.0f;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_headerGlass.contentView addSubview:_titleLabel];

    /* Multi-select Delete Toolbar (48pt) */
    _deleteToolbar = [[UIView alloc] initWithFrame:CGRectZero];
    _deleteToolbar.backgroundColor = bg;
    _deleteToolbar.hidden = YES;
    [self.view addSubview:_deleteToolbar];

    _deleteToolbarLine = [[UIView alloc] initWithFrame:CGRectZero];
    _deleteToolbarLine.backgroundColor = MGContactsSeparatorColor(th);
    [_deleteToolbar addSubview:_deleteToolbarLine];

    _deleteSelectedBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _deleteSelectedBtn.titleLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
    UIColor *destructive = MGContactsDestructiveColor(th);
    [_deleteSelectedBtn setTitleColor:destructive forState:UIControlStateNormal];
    [_deleteSelectedBtn setTitleColor:[destructive colorWithAlphaComponent:0.4f] forState:UIControlStateHighlighted];
    [_deleteSelectedBtn setTitleColor:[destructive colorWithAlphaComponent:0.35f] forState:UIControlStateDisabled];
    _deleteSelectedBtn.adjustsImageWhenHighlighted = NO;
    [_deleteSelectedBtn addTarget:self action:@selector(onDeleteSelectedTap) forControlEvents:UIControlEventTouchUpInside];
    [_deleteToolbar addSubview:_deleteSelectedBtn];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadData) name:MGSessionContactsDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadData) name:MGSessionDialogsDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onAvatarDownloaded:) name:MGSessionAvatarDidDownloadNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applyTheme) name:MGThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onLanguageChanged) name:MGLanguageDidChangeNotification object:nil];

    [self updateNavBarState];
    [self reloadData];
    [[MGSession shared] syncContactsWithCompletion:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    BOOL pushed = (self.navigationController && self.navigationController.viewControllers.count > 1);
    if (pushed != _isPushed) {
        _isPushed = pushed;
        [self updateNavBarState];
        [self.view setNeedsLayout];
    }
    [[MGSession shared] syncContactsWithCompletion:nil];
}

#pragma mark - Theme & Language

- (void)onLanguageChanged {
    _searchField.placeholder = MGLoc(@"Contacts.SearchPlaceholder");
    [_searchCancelBtn setTitle:MGLoc(@"Common.Cancel") forState:UIControlStateNormal];
    [self updateNavBarState];
    [self updateDeleteToolbarState];
    [self updateSearchEmptyState];
    [_tableView reloadData];
}

- (void)applyTheme {
    MGTheme *th = [MGTheme current];
    UIColor *bg = MGContactsBackgroundColor(th);
    UIColor *sep = MGContactsSeparatorColor(th);

    self.view.backgroundColor = bg;
    _tableView.backgroundColor = bg;
    _headerView.backgroundColor = [UIColor clearColor];
    _navBar.backgroundColor = [UIColor clearColor];
    _navBar.opaque = NO;
    _navBar.hidden = YES;
    _navLine.hidden = YES;
    _titleLabel.textColor = th.primaryTextColor;

    [_leftPill applyTheme];
    [_rightPill applyTheme];
    [_rightSortPill applyTheme];
    [_headerGlass applyTheme];

    [_searchPill applyTheme];
    [MGIconCatalog applyIcon:MGIconSearch size:18.0f color:th.secondaryTextColor toImageView:_searchLoupe];
    _searchField.textColor = th.primaryTextColor;
    [_searchCancelBtn setTitleColor:th.accentColor forState:UIControlStateNormal];
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_searchField];

    [MGIconCatalog applyIcon:MGIconSearch size:44.0f color:th.secondaryTextColor toImageView:_searchEmptyIcon];
    _searchEmptyTitle.textColor = th.primaryTextColor;
    _searchEmptySub.textColor = th.secondaryTextColor;

    _deleteToolbar.backgroundColor = bg;
    _deleteToolbarLine.backgroundColor = sep;
    UIColor *destructive = MGContactsDestructiveColor(th);
    [_deleteSelectedBtn setTitleColor:destructive forState:UIControlStateNormal];
    [_deleteSelectedBtn setTitleColor:[destructive colorWithAlphaComponent:0.4f] forState:UIControlStateHighlighted];
    [_deleteSelectedBtn setTitleColor:[destructive colorWithAlphaComponent:0.35f] forState:UIControlStateDisabled];

    [self updateNavBarState];
    [self updateIndexBar];
    [self updateSearchEmptyState];
    [_tableView reloadData];
}

- (void)onAvatarDownloaded:(NSNotification *)note {
    NSNumber *num = (NSNumber *)note.object;
    if (![num isKindOfClass:[NSNumber class]]) return;
    int64_t pid = [num longLongValue];
    NSArray *visible = [_tableView indexPathsForVisibleRows];
    for (NSIndexPath *ip in visible) {
        MGDialogItem *d = [self dialogForIndexPath:ip];
        if (d && d.peerId == pid) {
            MGContactCell *cell = (MGContactCell *)[_tableView cellForRowAtIndexPath:ip];
            [cell refreshAvatarIfPeerId:d.peerId title:d.title online:d.online];
        }
    }
}

#pragma mark - Nav Bar & Multi-Select State

- (void)updateNavBarState {
    MGTheme *th = [MGTheme current];
    BOOL hasContacts = (_allContacts.count > 0);
    BOOL narrow = (self.view.bounds.size.width > 0.0f && self.view.bounds.size.width <= 320.0f);

    [_leftButton setImage:nil forState:UIControlStateNormal];
    [_leftButton setTitle:nil forState:UIControlStateNormal];
    [_rightButton setImage:nil forState:UIControlStateNormal];
    [_rightButton setTitle:nil forState:UIControlStateNormal];
    [_rightSortButton setImage:nil forState:UIControlStateNormal];
    [_rightSortButton setTitle:nil forState:UIControlStateNormal];

    if (_multiSelect) {
        NSUInteger n = _selectedPeerIds.count;
        _titleLabel.text = MGContactsIsRu()
            ? [NSString stringWithFormat:@"Выбрано: %lu", (unsigned long)n]
            : [NSString stringWithFormat:@"%lu Selected", (unsigned long)n];
        [_leftButton setTitle:MGLoc(@"Common.Done") forState:UIControlStateNormal];
        [_leftButton setTitleColor:th.accentColor forState:UIControlStateNormal];
        [_leftButton setTitleColor:[th.accentColor colorWithAlphaComponent:0.45f] forState:UIControlStateHighlighted];
        _leftButton.titleLabel.font = [MGPlatform systemFontOfSize:(narrow ? 16.0f : 17.0f) bold:YES];
        _leftPill.hidden = NO;
        _rightPill.hidden = YES;
        _rightSortPill.hidden = YES;
    } else {
        _titleLabel.text = MGLoc(@"Tab.Contacts");
        if (_isPushed) {
            [MGIconCatalog applyIcon:MGIconBack size:20.0f color:th.accentColor toButton:_leftButton];
            _leftPill.hidden = NO;

            [_rightSortButton setImage:MGContactsSortLinesIcon(20.0f, th.accentColor) forState:UIControlStateNormal];
            _rightSortPill.hidden = !hasContacts;
        } else {
            [_leftButton setImage:MGContactsSortLinesIcon(20.0f, th.accentColor) forState:UIControlStateNormal];
            _leftPill.hidden = !hasContacts;
            _rightSortPill.hidden = YES;
        }
        [MGIconCatalog applyIcon:MGIconNavAdd size:20.0f color:th.accentColor toButton:_rightButton];
        _rightPill.hidden = NO;
    }
    [self.view setNeedsLayout];
}

- (void)updateDeleteToolbarState {
    _deleteToolbar.hidden = !_multiSelect;
    if (_multiSelect) {
        NSUInteger n = _selectedPeerIds.count;
        NSString *title = MGContactsIsRu()
            ? [NSString stringWithFormat:@"Удалить выбранные (%lu)", (unsigned long)n]
            : [NSString stringWithFormat:@"Delete Selected (%lu)", (unsigned long)n];
        [_deleteSelectedBtn setTitle:title forState:UIControlStateNormal];
        _deleteSelectedBtn.enabled = (n > 0);
        _deleteSelectedBtn.alpha = 1.0f;
    }
    [self.view setNeedsLayout];
}

- (void)setMultiSelectEnabled:(BOOL)enabled initialPeerId:(int64_t)peerId {
    _multiSelect = enabled;
    [_selectedPeerIds removeAllObjects];
    if (enabled) {
        if ([_searchField isFirstResponder]) {
            [_searchField resignFirstResponder];
        }
        if (_isSearching || _searchField.text.length > 0) {
            _searchField.text = @"";
            _isSearching = NO;
            _searchActive = NO;
            _searchSeq++;
            [_globalSearchPeers release];
            _globalSearchPeers = nil;
            [self updateSearchCancelAnimated:NO];
        }
        if (peerId != 0) {
            [_selectedPeerIds addObject:[NSNumber numberWithLongLong:peerId]];
        }
    }
    [self rebuildDisplayData];
    [self updateNavBarState];
    [self updateDeleteToolbarState];
    [self updateIndexBar];
    [self updateSearchEmptyState];
    [_tableView reloadData];
}

#pragma mark - Data Sorting & Grouping

- (void)reloadData {
    NSArray *cached = [[MGSession shared] cachedContacts];
    [_allContacts release];
    _allContacts = cached ? [cached copy] : [[NSArray alloc] init];
    [self rebuildDisplayData];
    [self updateNavBarState];
    [self updateIndexBar];
    [_tableView reloadData];
}

- (void)rebuildDisplayData {
    NSString *raw = [_searchField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    BOOL searching = (raw.length > 0);
    _isSearching = searching;

    NSArray *source = _allContacts ? _allContacts : [NSArray array];
    NSMutableArray *filtered = [NSMutableArray array];

    if (!searching) {
        [filtered addObjectsFromArray:source];
    } else {
        NSString *qNoAt = [raw hasPrefix:@"@"] ? [raw substringFromIndex:1] : raw;
        NSMutableArray *prefixMatches = [NSMutableArray array];
        NSMutableArray *otherMatches = [NSMutableArray array];
        for (MGDialogItem *d in source) {
            BOOL titleMatch = d.title.length && ([d.title rangeOfString:raw options:NSCaseInsensitiveSearch].location != NSNotFound);
            BOOL userMatch = d.username.length && qNoAt.length && ([d.username rangeOfString:qNoAt options:NSCaseInsensitiveSearch].location != NSNotFound);
            BOOL phoneMatch = d.phone.length && ([d.phone rangeOfString:raw options:NSCaseInsensitiveSearch].location != NSNotFound);
            if (!titleMatch && !userMatch && !phoneMatch) continue;

            BOOL isPrefix = (d.title.length && [d.title rangeOfString:raw options:(NSCaseInsensitiveSearch | NSAnchoredSearch)].location != NSNotFound) ||
                            (d.username.length && qNoAt.length && [d.username rangeOfString:qNoAt options:(NSCaseInsensitiveSearch | NSAnchoredSearch)].location != NSNotFound);
            if (isPrefix) [prefixMatches addObject:d];
            else [otherMatches addObject:d];
        }
        [filtered addObjectsFromArray:prefixMatches];
        [filtered addObjectsFromArray:otherMatches];
    }

    if (!searching) {
        if (_sortOrder == MGContactsSortByName) {
            [filtered sortUsingComparator:^NSComparisonResult(MGDialogItem *a, MGDialogItem *b) {
                NSString *ka = MGContactsSectionKeyForTitle(a.title);
                NSString *kb = MGContactsSectionKeyForTitle(b.title);
                NSInteger ra = MGContactsSectionRank(ka);
                NSInteger rb = MGContactsSectionRank(kb);
                if (ra != rb) return (ra < rb) ? NSOrderedAscending : NSOrderedDescending;
                NSComparisonResult c = [a.title localizedCaseInsensitiveCompare:b.title];
                if (c != NSOrderedSame) return c;
                if (a.peerId < b.peerId) return NSOrderedAscending;
                if (a.peerId > b.peerId) return NSOrderedDescending;
                return NSOrderedSame;
            }];
        } else {
            [filtered sortUsingComparator:^NSComparisonResult(MGDialogItem *a, MGDialogItem *b) {
                if (a.online != b.online) return a.online ? NSOrderedAscending : NSOrderedDescending;
                if (a.date != b.date) return (a.date > b.date) ? NSOrderedAscending : NSOrderedDescending;
                NSComparisonResult c = [a.title localizedCaseInsensitiveCompare:b.title];
                if (c != NSOrderedSame) return c;
                if (a.peerId < b.peerId) return NSOrderedAscending;
                if (a.peerId > b.peerId) return NSOrderedDescending;
                return NSOrderedSame;
            }];
        }
    }

    [_filteredContacts release];
    _filteredContacts = [filtered copy];

    /* Build sections for By Name mode (when not searching) */
    if (!searching && _sortOrder == MGContactsSortByName && filtered.count > 0) {
        NSMutableDictionary *buckets = [NSMutableDictionary dictionary];
        for (MGDialogItem *d in filtered) {
            NSString *key = MGContactsSectionKeyForTitle(d.title);
            NSMutableArray *list = [buckets objectForKey:key];
            if (!list) {
                list = [NSMutableArray array];
                [buckets setObject:list forKey:key];
            }
            [list addObject:d];
        }
        NSArray *keys = [[buckets allKeys] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            NSInteger ra = MGContactsSectionRank(a);
            NSInteger rb = MGContactsSectionRank(b);
            if (ra != rb) return (ra < rb) ? NSOrderedAscending : NSOrderedDescending;
            return [a compare:b];
        }];
        NSMutableArray *rows = [NSMutableArray arrayWithCapacity:keys.count];
        for (NSString *k in keys) {
            [rows addObject:[buckets objectForKey:k]];
        }
        [_sectionTitles release];
        _sectionTitles = [keys copy];
        [_sectionRows release];
        _sectionRows = [rows copy];
    } else {
        [_sectionTitles release];
        _sectionTitles = nil;
        [_sectionRows release];
        _sectionRows = nil;
    }
}

- (void)updateIndexBar {
    BOOL show = (!_isSearching && !_multiSelect && _sortOrder == MGContactsSortByName && _sectionTitles.count > 0);
    _indexBar.hidden = !show;
    if (show) {
        [_indexBar setTitles:_sectionTitles textColor:[MGTheme current].accentColor];
    }
}

#pragma mark - Search

- (void)updateSearchCancelAnimated:(BOOL)animated {
    BOOL show = _searchActive || _searchField.text.length > 0;
    if (show) {
        _searchCancelBtn.hidden = NO;
    }
    void (^changes)(void) = ^{
        _searchCancelBtn.alpha = show ? 1.0f : 0.0f;
        [self layoutSearchHeader];
    };
    void (^done)(BOOL) = ^(BOOL fin) {
        (void)fin;
        if (!show) _searchCancelBtn.hidden = YES;
    };
    if (animated) {
        [UIView animateWithDuration:0.22 animations:changes completion:done];
    } else {
        changes();
        done(YES);
    }
}

- (void)textFieldDidBeginEditing:(UITextField *)textField {
    (void)textField;
    _searchActive = YES;
    [self updateSearchCancelAnimated:YES];
}

- (void)textFieldDidEndEditing:(UITextField *)textField {
    (void)textField;
    if (!_searchField.text.length) {
        _searchActive = NO;
        [self updateSearchCancelAnimated:YES];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)onSearchCancel {
    _searchField.text = @"";
    _searchActive = NO;
    _isSearching = NO;
    _searchSeq++;
    [_globalSearchPeers release];
    _globalSearchPeers = nil;
    [_searchField resignFirstResponder];
    [self updateSearchCancelAnimated:YES];
    [self rebuildDisplayData];
    [self updateIndexBar];
    [self updateSearchEmptyState];
    [_tableView reloadData];
}

- (void)onSearchEditingChanged {
    NSString *raw = [_searchField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [self rebuildDisplayData];
    [self updateIndexBar];

    _searchSeq++;
    NSUInteger seq = _searchSeq;

    if (!raw.length) {
        [_globalSearchPeers release];
        _globalSearchPeers = nil;
        [self updateSearchEmptyState];
        [_tableView reloadData];
        return;
    }

    [self updateSearchEmptyState];
    [_tableView reloadData];

    NSString *qCopy = [[raw copy] autorelease];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (seq != _searchSeq || !_isSearching) return;
        [self runRemoteSearchForQuery:qCopy seq:seq];
    });
}

- (void)runRemoteSearchForQuery:(NSString *)query seq:(NSUInteger)seq {
    [[MGSession shared] searchGlobalWithQuery:query completion:^(MGGlobalSearchResult *result, NSString *error) {
        (void)error;
        if (seq != _searchSeq || !_isSearching) return;
        NSMutableSet *seen = [NSMutableSet set];
        for (MGDialogItem *d in _filteredContacts) {
            [seen addObject:[NSNumber numberWithLongLong:d.peerId]];
        }
        NSMutableArray *globalList = [NSMutableArray array];
        if (result) {
            for (MGDialogItem *d in result.localDialogs) {
                NSNumber *pk = [NSNumber numberWithLongLong:d.peerId];
                if (d.peerType == 1 && ![seen containsObject:pk]) {
                    [seen addObject:pk];
                    [globalList addObject:d];
                }
            }
            for (MGDialogItem *d in result.globalPeers) {
                NSNumber *pk = [NSNumber numberWithLongLong:d.peerId];
                if (d.peerType == 1 && ![seen containsObject:pk]) {
                    [seen addObject:pk];
                    [globalList addObject:d];
                }
            }
        }
        [_globalSearchPeers release];
        _globalSearchPeers = globalList.count ? [globalList copy] : nil;
        [self updateSearchEmptyState];
        [_tableView reloadData];
    }];
}

#pragma mark - Scroll Snap

- (void)snapSearchBarIfNeeded:(UIScrollView *)scrollView {
    if (_isSearching || [_searchField isFirstResponder] || _multiSelect) return;
    BOOL narrow = (self.view.bounds.size.width <= 320.0f);
    CGFloat scrollH = narrow ? 46.0f : kMGSearchScrollHeight;
    CGFloat snapThresh = scrollH * 0.5f;
    CGFloat topInset = scrollView.contentInset.top;
    CGFloat offset = scrollView.contentOffset.y + topInset;
    if (offset > 0.0f && offset < scrollH) {
        CGFloat target = (offset < snapThresh) ? -topInset : (-topInset + scrollH);
        [scrollView setContentOffset:CGPointMake(0.0f, target) animated:YES];
    }
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    (void)scrollView;
    if ([_searchField isFirstResponder]) {
        [_searchField resignFirstResponder];
    }
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (!decelerate) {
        [self snapSearchBarIfNeeded:scrollView];
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    [self snapSearchBarIfNeeded:scrollView];
}

#pragma mark - Actions

- (void)onLeftNavTap {
    [MGPlatform triggerSelectionHaptic];
    if (_multiSelect) {
        [self setMultiSelectEnabled:NO initialPeerId:0];
        return;
    }
    if (_isPushed) {
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }
    [self onSortTap];
}

- (void)onSortTap {
    [MGPlatform triggerSelectionHaptic];
    NSString *byLastSeen = [NSString stringWithFormat:@"%@%@",
                            (_sortOrder == MGContactsSortByLastSeen ? @"\u2713 " : @""),
                            MGContactsLoc(@"Contacts.SortByLastSeen", @"By Last Seen", @"По времени захода")];
    NSString *byName = [NSString stringWithFormat:@"%@%@",
                        (_sortOrder == MGContactsSortByName ? @"\u2713 " : @""),
                        MGContactsLoc(@"Contacts.SortByName", @"By Name", @"По имени")];
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:MGContactsLoc(@"Contacts.SortTitle", @"Sort Contacts", @"Сортировка")
                                                       delegate:self
                                              cancelButtonTitle:MGLoc(@"Common.Cancel")
                                         destructiveButtonTitle:nil
                                              otherButtonTitles:byLastSeen, byName, nil];
    sheet.tag = kMGSheetTagSort;
    if ([MGPlatform isPad]) {
        UIView *anchor = _isPushed ? _rightSortButton : _leftButton;
        [sheet showFromRect:anchor.bounds inView:anchor animated:YES];
    } else {
        [sheet showInView:self.view];
    }
    [sheet release];
}

- (void)onAddTap {
    [MGPlatform triggerSelectionHaptic];
    __block MGContactsViewController *vcRef = self;
    MGAddContactSheetView *sheet = [[MGAddContactSheetView alloc] initWithCompletion:^(NSString *firstName, NSString *lastName, NSString *phoneOrUsername) {
        [vcRef handleAddContactFirstName:firstName lastName:lastName target:phoneOrUsername];
    }];
    [sheet presentInView:self.view.window];
    [sheet release];
}

- (void)handleAddContactFirstName:(NSString *)firstName lastName:(NSString *)lastName target:(NSString *)target {
    NSString *cleanTarget = [target stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!cleanTarget.length) return;

    BOOL looksLikeUsername = [cleanTarget hasPrefix:@"@"] ||
                             [cleanTarget rangeOfString:@"t.me/" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                             [cleanTarget rangeOfCharacterFromSet:[NSCharacterSet letterCharacterSet]].location != NSNotFound;

    if (looksLikeUsername) {
        NSString *query = cleanTarget;
        if (![query hasPrefix:@"@"] && [query rangeOfString:@"/"].location == NSNotFound) {
            query = [@"@" stringByAppendingString:query];
        }
        [[MGSession shared] resolveTelegramLink:query completion:^(MGDialogItem *dialog, int32_t targetMsgId, NSString *error) {
            (void)targetMsgId;
            if (!dialog) {
                [MGAlertSheet showInfoTitle:MGContactsLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт")
                                    message:(error.length ? error : MGContactsLoc(@"Contacts.UserNotFound", @"User not found.", @"Пользователь не найден."))
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view.window];
                return;
            }
            [self commitAddContactForDialog:dialog firstName:firstName lastName:lastName];
        }];
        return;
    }

    /* Phone lookup across local cached contacts/dialogs first */
    NSString *digits = MGContactsNormalizeDigits(cleanTarget);
    MGDialogItem *matched = nil;
    if (digits.length >= 4) {
        for (MGDialogItem *d in _allContacts) {
            if ([MGContactsNormalizeDigits(d.phone) isEqualToString:digits]) {
                matched = d;
                break;
            }
        }
        if (!matched) {
            for (MGDialogItem *d in [[MGSession shared] cachedDialogs]) {
                if (d.peerType == 1 && [MGContactsNormalizeDigits(d.phone) isEqualToString:digits]) {
                    matched = d;
                    break;
                }
            }
        }
    }
    if (matched) {
        [self commitAddContactForDialog:matched firstName:firstName lastName:lastName];
        return;
    }

    NSString *importPhone = ([cleanTarget hasPrefix:@"+"] || digits.length >= 4) ? cleanTarget : nil;
    if (importPhone.length > 0) {
        NSDictionary *entry = [NSDictionary dictionaryWithObjectsAndKeys:
                               importPhone, @"phone",
                               (firstName.length ? firstName : importPhone), @"firstName",
                               (lastName ? lastName : @""), @"lastName",
                               nil];
        [[MGSession shared] importContacts:[NSArray arrayWithObject:entry] completion:^(NSArray *imported, NSString *error) {
            if (!error.length && imported.count > 0) {
                [self reloadData];
                [MGAlertSheet showInfoTitle:MGContactsLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт")
                                    message:MGContactsLoc(@"Contacts.Added", @"Contact added.", @"Контакт добавлен.")
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view.window];
                return;
            }
            [MGAlertSheet showInfoTitle:MGContactsLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт")
                                message:(error.length ? error : MGContactsLoc(@"Contacts.UserNotFound", @"User not found. Try @username.", @"Пользователь не найден. Попробуйте @username."))
                                okTitle:MGLoc(@"Common.OK")
                                 inView:self.view.window];
        }];
        return;
    }

    [[MGSession shared] searchGlobalWithQuery:cleanTarget completion:^(MGGlobalSearchResult *result, NSString *error) {
        (void)error;
        MGDialogItem *found = nil;
        if (result) {
            for (MGDialogItem *d in result.localDialogs) {
                if (d.peerType == 1) { found = d; break; }
            }
            if (!found) {
                for (MGDialogItem *d in result.globalPeers) {
                    if (d.peerType == 1) { found = d; break; }
                }
            }
        }
        if (found) {
            [self commitAddContactForDialog:found firstName:firstName lastName:lastName];
        } else {
            [MGAlertSheet showInfoTitle:MGContactsLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт")
                                message:MGContactsLoc(@"Contacts.UserNotFound", @"User not found. Try @username.", @"Пользователь не найден. Попробуйте @username.")
                                okTitle:MGLoc(@"Common.OK")
                                 inView:self.view.window];
        }
    }];
}

- (void)commitAddContactForDialog:(MGDialogItem *)dialog firstName:(NSString *)firstName lastName:(NSString *)lastName {
    void (^done)(NSString *) = ^(NSString *error) {
        if (error.length) {
            [MGAlertSheet showInfoTitle:MGContactsLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт")
                                message:error
                                okTitle:MGLoc(@"Common.OK")
                                 inView:self.view.window];
            return;
        }
        [[MGSession shared] syncContactsWithCompletion:nil];
        [MGAlertSheet showInfoTitle:MGContactsLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт")
                            message:MGContactsLoc(@"Contacts.Added", @"Contact added.", @"Контакт добавлен.")
                            okTitle:MGLoc(@"Common.OK")
                             inView:self.view.window];
    };
    if (firstName.length || lastName.length) {
        NSString *useFirst = firstName.length ? firstName : (dialog.title.length ? dialog.title : @"User");
        [[MGSession shared] updateContactForDialog:dialog firstName:useFirst lastName:(lastName ? lastName : @"") completion:done];
    } else {
        [[MGSession shared] addContactForDialog:dialog completion:done];
    }
}

- (void)presentInviteFriends {
    NSString *txt = MGContactsLoc(@"Contacts.InviteShareText",
                                  @"Join me on MuraGram Mobile! https://telegram.org/dl",
                                  @"Присоединяйтесь ко мне в MuraGram Mobile! https://telegram.org/dl");
    Class activityClass = NSClassFromString(@"UIActivityViewController");
    if (activityClass && [self respondsToSelector:@selector(presentViewController:animated:completion:)]) {
        UIActivityViewController *vc = [[activityClass alloc] initWithActivityItems:[NSArray arrayWithObject:txt] applicationActivities:nil];
        if ([vc respondsToSelector:@selector(popoverPresentationController)]) {
            id pop = [vc performSelector:@selector(popoverPresentationController)];
            if (pop) {
                [pop setValue:self.view forKey:@"sourceView"];
                [pop setValue:[NSValue valueWithCGRect:CGRectMake(self.view.bounds.size.width * 0.5f, 120.0f, 1.0f, 1.0f)] forKey:@"sourceRect"];
            }
        }
        [self presentViewController:vc animated:YES completion:nil];
        [vc release];
    } else {
        [[UIPasteboard generalPasteboard] setString:txt];
        [MGAlertSheet showInfoTitle:MGLoc(@"Contacts.InviteFriends")
                            message:MGLoc(@"Common.Copied")
                            okTitle:MGLoc(@"Common.OK")
                             inView:self.view.window];
    }
}

- (void)onLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan || _multiSelect) return;
    CGPoint pt = [gr locationInView:_tableView];
    NSIndexPath *ip = [_tableView indexPathForRowAtPoint:pt];
    if (!ip) return;
    MGDialogItem *d = [self dialogForIndexPath:ip];
    if (!d) return;

    [MGPlatform triggerImpactHaptic];
    [_actionDialog release];
    _actionDialog = [d retain];

    BOOL canDelete = [[MGSession shared] respondsToSelector:@selector(deleteContactForDialog:completion:)] && ![self isGlobalPeerIndexPath:ip];
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:d.title
                                                       delegate:self
                                              cancelButtonTitle:MGLoc(@"Common.Cancel")
                                         destructiveButtonTitle:(canDelete ? MGContactsLoc(@"Contacts.DeleteContact", @"Delete Contact", @"Удалить контакт") : nil)
                                              otherButtonTitles:
                                                MGContactsLoc(@"Contacts.OpenChat", @"Open Chat", @"Открыть чат"),
                                                MGContactsLoc(@"Contacts.ViewProfile", @"View Profile", @"Открыть профиль"),
                                                MGContactsLoc(@"Contacts.Select", @"Select", @"Выбрать"),
                                                nil];
    sheet.tag = kMGSheetTagContactActions;
    if ([MGPlatform isPad]) {
        CGRect rect = [_tableView rectForRowAtIndexPath:ip];
        [sheet showFromRect:rect inView:_tableView animated:YES];
    } else {
        [sheet showInView:self.view];
    }
    [sheet release];
}

- (void)onDeleteSelectedTap {
    NSUInteger n = _selectedPeerIds.count;
    if (n == 0) return;
    [MGPlatform triggerSelectionHaptic];
    NSString *title = MGContactsIsRu()
        ? [NSString stringWithFormat:@"Удалить %lu контактов?", (unsigned long)n]
        : [NSString stringWithFormat:@"Delete %lu Selected Contact(s)?", (unsigned long)n];
    NSString *btn = MGContactsIsRu()
        ? [NSString stringWithFormat:@"Удалить (%lu)", (unsigned long)n]
        : [NSString stringWithFormat:@"Delete (%lu)", (unsigned long)n];
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:title
                                                       delegate:self
                                              cancelButtonTitle:MGLoc(@"Common.Cancel")
                                         destructiveButtonTitle:btn
                                              otherButtonTitles:nil];
    sheet.tag = kMGSheetTagConfirmBulkDelete;
    if ([MGPlatform isPad]) {
        [sheet showFromRect:_deleteSelectedBtn.bounds inView:_deleteSelectedBtn animated:YES];
    } else {
        [sheet showInView:self.view];
    }
    [sheet release];
}

- (void)performBulkDelete {
    NSMutableArray *targets = [NSMutableArray array];
    for (MGDialogItem *d in _allContacts) {
        if ([_selectedPeerIds containsObject:[NSNumber numberWithLongLong:d.peerId]]) {
            [targets addObject:d];
        }
    }
    if (!targets.count) {
        [self setMultiSelectEnabled:NO initialPeerId:0];
        return;
    }
    __block NSInteger remaining = (NSInteger)targets.count;
    __block NSString *firstErr = nil;
    for (MGDialogItem *d in targets) {
        [[MGSession shared] deleteContactForDialog:d completion:^(NSString *error) {
            if (error.length && !firstErr) {
                firstErr = [error copy];
            }
            remaining--;
            if (remaining <= 0) {
                [[MGSession shared] syncContactsWithCompletion:nil];
                [self setMultiSelectEnabled:NO initialPeerId:0];
                if (firstErr) {
                    [MGAlertSheet showInfoTitle:MGLoc(@"Common.Delete")
                                        message:firstErr
                                        okTitle:MGLoc(@"Common.OK")
                                         inView:self.view.window];
                    [firstErr release];
                }
            }
        }];
    }
}

#pragma mark - UIActionSheetDelegate

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex == sheet.cancelButtonIndex) {
        if (sheet.tag == kMGSheetTagContactActions) {
            [_actionDialog release];
            _actionDialog = nil;
        }
        return;
    }

    if (sheet.tag == kMGSheetTagSort) {
        MGContactsSortOrder next = (buttonIndex == 1) ? MGContactsSortByName : MGContactsSortByLastSeen;
        if (next != _sortOrder) {
            _sortOrder = next;
            [[NSUserDefaults standardUserDefaults] setInteger:(NSInteger)_sortOrder forKey:kMGContactsSortOrderKey];
            [[NSUserDefaults standardUserDefaults] synchronize];
            [self rebuildDisplayData];
            [self updateIndexBar];
            [_tableView reloadData];
        }
        return;
    }

    if (sheet.tag == kMGSheetTagContactActions) {
        MGDialogItem *d = [[_actionDialog retain] autorelease];
        [_actionDialog release];
        _actionDialog = nil;
        if (!d) return;

        if (buttonIndex == sheet.destructiveButtonIndex) {
            [[MGSession shared] deleteContactForDialog:d completion:^(NSString *error) {
                if (error.length) {
                    [MGAlertSheet showInfoTitle:MGLoc(@"Common.Delete")
                                        message:error
                                        okTitle:MGLoc(@"Common.OK")
                                         inView:self.view.window];
                } else {
                    [[MGSession shared] syncContactsWithCompletion:nil];
                }
            }];
            return;
        }

        NSString *picked = [sheet buttonTitleAtIndex:buttonIndex];
        if ([picked isEqualToString:MGContactsLoc(@"Contacts.OpenChat", @"Open Chat", @"Открыть чат")]) {
            MGChatViewController *vc = [[MGChatViewController alloc] initWithDialog:d];
            [self.navigationController pushViewController:vc animated:YES];
            [vc release];
        } else if ([picked isEqualToString:MGContactsLoc(@"Contacts.ViewProfile", @"View Profile", @"Открыть профиль")]) {
            MGProfileViewController *vc = [[MGProfileViewController alloc] initWithDialog:d];
            [self.navigationController pushViewController:vc animated:YES];
            [vc release];
        } else if ([picked isEqualToString:MGContactsLoc(@"Contacts.Select", @"Select", @"Выбрать")]) {
            [self setMultiSelectEnabled:YES initialPeerId:d.peerId];
        }
        return;
    }

    if (sheet.tag == kMGSheetTagConfirmBulkDelete) {
        if (buttonIndex == sheet.destructiveButtonIndex) {
            [self performBulkDelete];
        }
    }
}

#pragma mark - Layout

- (void)layoutSearchHeader {
    CGFloat w = _headerView.bounds.size.width;
    if (w <= 0.0f) return;
    BOOL narrow = (w <= 320.0f);
    CGFloat scrollH = narrow ? 46.0f : kMGSearchScrollHeight;
    CGFloat pillH = kMGSearchPillHeight;
    CGFloat sidePad = narrow ? 12.0f : kMGSearchPillPadX;

    BOOL showCancel = _searchActive || _searchField.text.length > 0;
    CGFloat cancelW = 0.0f;
    if (showCancel) {
        CGSize sz = [_searchCancelBtn.titleLabel.text sizeWithFont:_searchCancelBtn.titleLabel.font];
        cancelW = ceilf(sz.width) + 12.0f;
    }
    CGFloat pillY = floorf((scrollH - pillH) * 0.5f);
    CGFloat pillW = MAX(80.0f, w - sidePad * 2.0f - (showCancel ? (cancelW + 8.0f) : 0.0f));
    _searchPill.frame = CGRectMake(sidePad, pillY, pillW, pillH);
    _searchPill.pillShape = YES;
    _searchPill.cornerRadius = 22.0f;
    _searchLoupe.frame = CGRectMake(14.0f, floorf((pillH - 18.0f) * 0.5f), 18.0f, 18.0f);
    _searchField.frame = CGRectMake(38.0f, 1.0f, MAX(20.0f, pillW - 50.0f), pillH - 2.0f);
    _searchCancelBtn.frame = CGRectMake(w - sidePad - cancelW, pillY, cancelW, pillH);
}

- (void)updateSearchEmptyState {
    NSString *raw = [_searchField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    BOOL show = (!_multiSelect && raw.length > 0 && _isSearching &&
                 _filteredContacts.count == 0 && _globalSearchPeers.count == 0);
    _searchEmptyView.hidden = !show;
    if (show) {
        _searchEmptyTitle.text = MGContactsLoc(@"Contacts.NoResultsTitle", @"No Results", @"Ничего не найдено");
        _searchEmptySub.text = MGContactsLoc(@"Contacts.NoResultsSub",
                                             @"There were no results for this query.\nTry a new search.",
                                             @"По этому запросу ничего не найдено.\nПопробуйте изменить запрос.");
    }
    if (self.isViewLoaded) {
        [self.view setNeedsLayout];
    }
}

- (void)updateFloatingTabBarVisibilityAnimated:(BOOL)animated {
    UIViewController *vc = self.parentViewController;
    SEL hideSel = @selector(setFloatingTabBarHidden:animated:);
    while (vc && ![vc respondsToSelector:hideSel]) {
        vc = vc.parentViewController;
    }
    if (!vc) return;
    BOOL hide = (_multiSelect && !_isPushed);
    typedef void (*HideFn)(id, SEL, BOOL, BOOL);
    ((HideFn)objc_msgSend)(vc, hideSel, hide, animated);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    if (b.size.width <= 0.0f || b.size.height <= 0.0f) return;

    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self.view];
    mg_ui_metrics m = [MGPlatform metricsForWidth:b.size.width];
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    CGFloat px = 1.0f / scale;
    CGFloat w = b.size.width;
    BOOL narrow = (w <= 320.0f);

    CGFloat topY = [MGPlatform topBarOriginYForView:self.view];
    CGFloat pillH = 44.0f;
    CGFloat side = narrow ? 12.0f : 16.0f;
    CGFloat gap = 8.0f;
    CGFloat searchScrollH = narrow ? 46.0f : kMGSearchScrollHeight;
    CGFloat navBottom = topY + 52.0f;

    _navBar.backgroundColor = [UIColor clearColor];
    _navBar.opaque = NO;
    _navBar.hidden = YES;
    _navLine.hidden = YES;
    _navBar.frame = CGRectZero;
    _navLine.frame = CGRectZero;

    /* Left: Done in multi-select, or back/sort glass circle (h=44pt, pillShape=YES) */
    CGFloat leftW = pillH;
    if (_multiSelect) {
        NSString *doneTxt = [_leftButton titleForState:UIControlStateNormal];
        UIFont *doneFont = [MGPlatform systemFontOfSize:16.0f semibold:YES];
        _leftButton.titleLabel.font = doneFont;
        if (doneTxt.length > 0) {
            CGSize dsz = [doneTxt sizeWithFont:doneFont];
            leftW = MAX(pillH + 14.0f, ceilf(dsz.width) + 28.0f);
        }
    }
    _leftPill.pillShape = YES;
    _leftPill.frame = CGRectMake(side, topY, leftW, pillH);
    _leftButton.frame = _leftPill.bounds;

    /* Right: Add + optional Sort floating glass circles (h=44pt) */
    CGFloat iconW = pillH;
    _rightPill.pillShape = YES;
    _rightPill.frame = CGRectMake(w - side - iconW, topY, iconW, pillH);
    _rightButton.frame = _rightPill.bounds;
    if (!_rightSortPill.hidden) {
        CGFloat sortX = CGRectGetMinX(_rightPill.frame) - iconW - gap;
        _rightSortPill.pillShape = YES;
        _rightSortPill.frame = CGRectMake(sortX, topY, iconW, pillH);
        _rightSortButton.frame = _rightSortPill.bounds;
    } else {
        _rightSortPill.frame = CGRectZero;
    }

    /* Centered floating glass title pill (h=44pt, pillShape=YES) */
    CGFloat headerX = _leftPill.hidden ? side : (CGRectGetMaxX(_leftPill.frame) + gap);
    CGFloat headerRight = (!_rightSortPill.hidden) ? CGRectGetMinX(_rightSortPill.frame) - gap : CGRectGetMinX(_rightPill.frame) - gap;
    CGFloat headerW = MAX(64.0f, headerRight - headerX);
    _headerGlass.pillShape = YES;
    _headerGlass.frame = CGRectMake(headerX, topY, headerW, pillH);
    _titleLabel.frame = CGRectMake(12.0f, 0.0f, MAX(0.0f, headerW - 24.0f), pillH);

    CGFloat bottomBarH = 0.0f;
    if (_multiSelect) {
        bottomBarH = kMGDeleteToolbarHeight + safe.bottom;
        _deleteToolbar.frame = CGRectMake(0.0f, b.size.height - bottomBarH, w, bottomBarH);
        _deleteToolbarLine.frame = CGRectMake(0.0f, 0.0f, w, px);
        _deleteSelectedBtn.frame = CGRectMake(side, 0.0f, MAX(0.0f, w - side * 2.0f), kMGDeleteToolbarHeight);
    } else if (!_isPushed) {
        bottomBarH = m.tab_bar_height + safe.bottom + 12.0f;
    } else {
        bottomBarH = safe.bottom;
    }

    _tableView.frame = b;
    UIEdgeInsets inset = UIEdgeInsetsMake(navBottom, 0.0f, bottomBarH, 0.0f);
    if (!UIEdgeInsetsEqualToEdgeInsets(_tableView.contentInset, inset)) {
        BOOL wasAtTop = (_tableView.contentOffset.y <= -_tableView.contentInset.top + 1.0f);
        _tableView.contentInset = inset;
        _tableView.scrollIndicatorInsets = inset;
        if (wasAtTop) {
            _tableView.contentOffset = CGPointMake(0.0f, -inset.top);
        }
    }

    if (fabsf((float)(_headerView.frame.size.height - searchScrollH)) > 0.5f ||
        fabsf((float)(_headerView.frame.size.width - w)) > 0.5f) {
        _headerView.frame = CGRectMake(0.0f, 0.0f, w, searchScrollH);
        _tableView.tableHeaderView = _headerView;
    }
    [self layoutSearchHeader];

    /* Search empty state centered below the search pill and above bottom chrome */
    CGFloat emptyTop = navBottom + searchScrollH;
    CGFloat emptyH = MAX(80.0f, b.size.height - emptyTop - bottomBarH);
    _searchEmptyView.frame = CGRectMake(0.0f, emptyTop, w, emptyH);
    if (!_searchEmptyView.hidden) {
        CGFloat iconS = narrow ? 40.0f : 44.0f;
        CGFloat titleH = ceilf(_searchEmptyTitle.font.lineHeight);
        CGFloat subW = MIN(MAX(120.0f, w - 48.0f), 300.0f);
        CGSize subSz = [_searchEmptySub.text sizeWithFont:_searchEmptySub.font
                                        constrainedToSize:CGSizeMake(subW, 120.0f)
                                            lineBreakMode:NSLineBreakByWordWrapping];
        CGFloat subH = ceilf(subSz.height);
        CGFloat totalH = iconS + 12.0f + titleH + 6.0f + subH;
        CGFloat startY = floorf((emptyH - totalH) * 0.5f) - 14.0f;
        if (startY < 10.0f) startY = 10.0f;
        _searchEmptyIcon.frame = CGRectMake(floorf((w - iconS) * 0.5f), startY, iconS, iconS);
        _searchEmptyTitle.frame = CGRectMake(24.0f, startY + iconS + 12.0f, w - 48.0f, titleH);
        _searchEmptySub.frame = CGRectMake(floorf((w - subW) * 0.5f), startY + iconS + 12.0f + titleH + 6.0f, subW, subH);
    }

    CGFloat idxTop = navBottom + 8.0f;
    CGFloat idxH = MAX(60.0f, b.size.height - idxTop - bottomBarH - 8.0f);
    _indexBar.frame = CGRectMake(w - kMGIndexBarWidth, idxTop, kMGIndexBarWidth, idxH);

    /* Keep floating glass pills, index bar, and bottom toolbar above the table and empty-state views */
    [self.view bringSubviewToFront:_searchEmptyView];
    if (!_indexBar.hidden) [self.view bringSubviewToFront:_indexBar];
    [self.view bringSubviewToFront:_leftPill];
    [self.view bringSubviewToFront:_rightPill];
    [self.view bringSubviewToFront:_rightSortPill];
    [self.view bringSubviewToFront:_headerGlass];
    [self.view bringSubviewToFront:_deleteToolbar];
}

#pragma mark - MGSectionIndexBarDelegate

- (void)sectionIndexBarDidSelectIndex:(NSInteger)index {
    if (_isSearching || _sortOrder != MGContactsSortByName) return;
    if (index < 0 || index >= (NSInteger)_sectionRows.count) return;
    NSArray *rows = [_sectionRows objectAtIndex:(NSUInteger)index];
    if (!rows.count) return;
    NSInteger tableSec = [self showInviteSection] ? (index + 1) : index;
    NSIndexPath *ip = [NSIndexPath indexPathForRow:0 inSection:tableSec];
    [_tableView scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionTop animated:NO];
}

#pragma mark - Table Structure Helpers

- (BOOL)showInviteSection {
    return (!_isSearching && !_multiSelect);
}

- (BOOL)isGlobalPeerIndexPath:(NSIndexPath *)indexPath {
    return (_isSearching && _globalSearchPeers.count > 0 && indexPath.section == 1);
}

- (MGDialogItem *)dialogForIndexPath:(NSIndexPath *)indexPath {
    if (!indexPath) return nil;
    if ([self showInviteSection] && indexPath.section == 0) {
        return nil;
    }
    if (_isSearching) {
        if (indexPath.section == 0) {
            if (indexPath.row < (NSInteger)_filteredContacts.count) {
                return [_filteredContacts objectAtIndex:(NSUInteger)indexPath.row];
            }
        } else if (indexPath.section == 1) {
            if (indexPath.row < (NSInteger)_globalSearchPeers.count) {
                return [_globalSearchPeers objectAtIndex:(NSUInteger)indexPath.row];
            }
        }
        return nil;
    }
    if (_sortOrder == MGContactsSortByName && _sectionRows.count > 0) {
        NSInteger secIdx = [self showInviteSection] ? (indexPath.section - 1) : indexPath.section;
        if (secIdx >= 0 && secIdx < (NSInteger)_sectionRows.count) {
            NSArray *rows = [_sectionRows objectAtIndex:(NSUInteger)secIdx];
            if (indexPath.row < (NSInteger)rows.count) {
                return [rows objectAtIndex:(NSUInteger)indexPath.row];
            }
        }
        return nil;
    }
    if (indexPath.row < (NSInteger)_filteredContacts.count) {
        return [_filteredContacts objectAtIndex:(NSUInteger)indexPath.row];
    }
    return nil;
}

#pragma mark - UITableViewDataSource & Delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    if (_isSearching) {
        return _globalSearchPeers.count > 0 ? 2 : 1;
    }
    NSInteger extra = [self showInviteSection] ? 1 : 0;
    if (_sortOrder == MGContactsSortByName && _sectionRows.count > 0) {
        return extra + (NSInteger)_sectionRows.count;
    }
    return extra + 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    if (_isSearching) {
        if (section == 0) return (NSInteger)_filteredContacts.count;
        return (NSInteger)_globalSearchPeers.count;
    }
    if ([self showInviteSection] && section == 0) {
        return 1;
    }
    if (_sortOrder == MGContactsSortByName && _sectionRows.count > 0) {
        NSInteger secIdx = [self showInviteSection] ? (section - 1) : section;
        if (secIdx >= 0 && secIdx < (NSInteger)_sectionRows.count) {
            NSArray *rows = [_sectionRows objectAtIndex:(NSUInteger)secIdx];
            return (NSInteger)rows.count;
        }
        return 0;
    }
    return (NSInteger)_filteredContacts.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    (void)tableView;
    if (_isSearching) {
        if (section == 1 && _globalSearchPeers.count > 0) {
            return kMGSectionHeaderHeight;
        }
        return 0.0f;
    }
    if ([self showInviteSection] && section == 0) {
        return 0.0f;
    }
    if (_sortOrder == MGContactsSortByName && _sectionTitles.count > 0) {
        return kMGSectionHeaderHeight;
    }
    /* By Last Seen mode: NO section header above contacts */
    return 0.0f;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSString *title = nil;
    if (_isSearching) {
        if (section == 1 && _globalSearchPeers.count > 0) {
            title = MGContactsLoc(@"Search.Global", @"Global Search", @"Глобальный поиск");
        }
    } else if (_sortOrder == MGContactsSortByName && _sectionTitles.count > 0) {
        NSInteger secIdx = [self showInviteSection] ? (section - 1) : section;
        if (secIdx >= 0 && secIdx < (NSInteger)_sectionTitles.count) {
            title = [_sectionTitles objectAtIndex:(NSUInteger)secIdx];
        }
    }
    if (!title.length) return nil;

    MGTheme *th = [MGTheme current];
    CGFloat w = tableView.bounds.size.width;
    UIView *v = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, kMGSectionHeaderHeight)] autorelease];
    v.backgroundColor = MGContactsSectionHeaderBgColor(th);
    v.opaque = YES;

    UILabel *lbl = [[[UILabel alloc] initWithFrame:CGRectMake(16.0f, 0.0f, w - 32.0f, kMGSectionHeaderHeight)] autorelease];
    lbl.text = title;
    lbl.font = MGContactsRegularFont(13.0f);
    lbl.textColor = MGContactsSectionHeaderTextColor(th);
    lbl.backgroundColor = [UIColor clearColor];
    [v addSubview:lbl];
    return v;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    if ([self showInviteSection] && indexPath.section == 0) {
        return kMGActionRowHeight;
    }
    MGDialogItem *d = [self dialogForIndexPath:indexPath];
    NSString *st = MGContactsStatusStringForDialog(d);
    return st.length > 0 ? kMGContactRowHeightWithStatus : kMGContactRowHeightNoStatus;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"MGContactCellFlat";
    MGContactCell *cell = (MGContactCell *)[tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[[MGContactCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
    }
    if ([self showInviteSection] && indexPath.section == 0) {
        [cell configureInviteRowWithTitle:MGLoc(@"Contacts.InviteFriends") isLast:(_filteredContacts.count == 0)];
        return cell;
    }
    MGDialogItem *d = [self dialogForIndexPath:indexPath];
    NSInteger rowsInSec = [self tableView:tableView numberOfRowsInSection:indexPath.section];
    BOOL isLast = (indexPath.row == rowsInSec - 1);
    BOOL isSelected = _multiSelect && d && [_selectedPeerIds containsObject:[NSNumber numberWithLongLong:d.peerId]];
    [cell configureWithDialog:d isLast:isLast multiSelect:_multiSelect selected:isSelected];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ([self showInviteSection] && indexPath.section == 0) {
        [MGPlatform triggerSelectionHaptic];
        [self presentInviteFriends];
        return;
    }
    MGDialogItem *d = [self dialogForIndexPath:indexPath];
    if (!d) return;

    if (_multiSelect) {
        [MGPlatform triggerSelectionHaptic];
        NSNumber *pk = [NSNumber numberWithLongLong:d.peerId];
        if ([_selectedPeerIds containsObject:pk]) {
            [_selectedPeerIds removeObject:pk];
        } else {
            [_selectedPeerIds addObject:pk];
        }
        [self updateNavBarState];
        [self updateDeleteToolbarState];
        [_tableView reloadRowsAtIndexPaths:[NSArray arrayWithObject:indexPath] withRowAnimation:UITableViewRowAnimationNone];
        return;
    }

    MGChatViewController *vc = [[MGChatViewController alloc] initWithDialog:d];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}

@end
