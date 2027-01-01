#import "MGComposeViewController.h"
#import "MGAlertSheet.h"
#import "MGAnimation.h"
#import "MGAvatarView.h"
#import "MGChatViewController.h"
#import "MGIconCatalog.h"
#import "MGLiquidGlassView.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGTheme.h"
#import <QuartzCore/QuartzCore.h>
#include <objc/message.h>

static const CGFloat kMGComposeNavBarHeight = 44.0f;
static const CGFloat kMGComposeNavBarCompact = 40.0f;
static const CGFloat kMGComposeSearchScrollHeight = 54.0f;
static const CGFloat kMGComposeSearchScrollCompact = 46.0f;
static const CGFloat kMGComposeSearchPillHeight = 44.0f;
static const CGFloat kMGComposeSearchPillCompact = 38.0f;
static const CGFloat kMGComposeSearchPillPadX = 16.0f;
static const CGFloat kMGComposeSearchPillPadCompact = 10.0f;
static const CGFloat kMGComposeActionRowHeight = 50.0f;
static const CGFloat kMGComposeContactRowHeight = 52.0f;
static const CGFloat kMGComposeSectionHeaderHeight = 29.0f;
static const CGFloat kMGComposeIndexBarWidth = 20.0f;
static const CGFloat kMGComposeMultiSelectInset = 38.0f;
static const CGFloat kMGComposeMultiSelectCompact = 30.0f;
static const CGFloat kMGComposeIconX = 16.0f;
static const CGFloat kMGComposeIconCompactX = 10.0f;
static const CGFloat kMGComposeIconSize = 24.0f;
static const CGFloat kMGComposeAvatarX = 15.0f;
static const CGFloat kMGComposeAvatarCompactX = 10.0f;
static const CGFloat kMGComposeAvatarSize = 40.0f;
static const CGFloat kMGComposeTextLeftX = 65.0f;
static const CGFloat kMGComposeTextLeftCompactX = 60.0f;
static const CGFloat kMGComposeRightPad = 16.0f;
static const CGFloat kMGComposeGroupBarHeight = 44.0f;

static CGFloat MGComposeSideInset(CGFloat width) {
    return (width <= 320.0f) ? kMGComposeSearchPillPadCompact : kMGComposeSearchPillPadX;
}

static CGFloat MGComposeNavBarHeightForWidth(CGFloat width) {
    return (width <= 320.0f) ? kMGComposeNavBarCompact : kMGComposeNavBarHeight;
}

static CGFloat MGComposeSearchScrollHeightForWidth(CGFloat width) {
    return (width <= 320.0f) ? kMGComposeSearchScrollCompact : kMGComposeSearchScrollHeight;
}

static CGFloat MGComposeSearchPillHeightForWidth(CGFloat width) {
    return (width <= 320.0f) ? kMGComposeSearchPillCompact : kMGComposeSearchPillHeight;
}

typedef enum MGComposeActionKind {
    MGComposeActionNewGroup = 0,
    MGComposeActionNewContact = 1,
    MGComposeActionNewChannel = 2,
    MGComposeActionCount = 3
} MGComposeActionKind;

#pragma mark - Helpers

static BOOL MGComposeIsRu(void) {
    return [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
}

static NSString *MGComposeLoc(NSString *key, NSString *enFallback, NSString *ruFallback) {
    NSString *v = MGLoc(key);
    if (v && ![v isEqualToString:key] && v.length > 0) {
        return v;
    }
    return MGComposeIsRu() ? ruFallback : enFallback;
}

static UIColor *MGComposeRGB(NSUInteger rgb, CGFloat alpha) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0f
                           green:((rgb >> 8) & 0xFF) / 255.0f
                            blue:(rgb & 0xFF) / 255.0f
                           alpha:alpha];
}

static UIColor *MGComposeBackgroundColor(MGTheme *th) {
    return th.isDark ? [UIColor blackColor] : [UIColor whiteColor];
}

static UIColor *MGComposeSeparatorColor(MGTheme *th) {
    return th.isDark ? MGComposeRGB(0x545458, 0.55f) : MGComposeRGB(0xC8C7CC, 1.0f);
}

static UIColor *MGComposeSectionHeaderBgColor(MGTheme *th) {
    return th.isDark ? MGComposeRGB(0x1C1C1E, 1.0f) : MGComposeRGB(0xF7F7F7, 1.0f);
}

static UIColor *MGComposeSectionHeaderTextColor(MGTheme *th) {
    return th.isDark ? MGComposeRGB(0x8D8E93, 1.0f) : MGComposeRGB(0x6D6D72, 1.0f);
}

static UIColor *MGComposeStatusColor(MGTheme *th, BOOL online) {
    if (online) return th.accentColor;
    return th.isDark ? MGComposeRGB(0x98989E, 1.0f) : MGComposeRGB(0x8E8E93, 1.0f);
}

static UIColor *MGComposeFieldFillColor(MGTheme *th) {
    return th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.10f]
        : [UIColor colorWithWhite:0.0f alpha:0.06f];
}

static UIColor *MGComposeSelectionHighlightColor(MGTheme *th) {
    return th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.09f]
        : [UIColor colorWithWhite:0.0f alpha:0.05f];
}

static UIFont *MGComposeRegularFont(CGFloat size) {
    return [MGPlatform systemFontOfSize:size bold:NO];
}

static UIFont *MGComposeMediumFont(CGFloat size) {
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

static void MGComposeApplyContinuousCurve(CALayer *layer) {
    if (!layer) return;
    SEL sel = NSSelectorFromString(@"setCornerCurve:");
    if ([layer respondsToSelector:sel]) {
        typedef void (*SetCurveFn)(id, SEL, NSString *);
        ((SetCurveFn)objc_msgSend)(layer, sel, @"continuous");
    }
}

static NSString *MGComposeSectionKeyForTitle(NSString *title) {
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

static NSInteger MGComposeSectionRank(NSString *key) {
    if (!key.length) return 1000;
    unichar ch = [key characterAtIndex:0];
    if (ch >= 'A' && ch <= 'Z') return (NSInteger)(ch - 'A');
    if (ch >= 0x0410 && ch <= 0x042F) return 100 + (NSInteger)(ch - 0x0410);
    return 1000;
}

static NSString *MGComposeStatusStringForDialog(MGDialogItem *item) {
    if (!item) return @"";
    if (item.statusText.length > 0) return item.statusText;
    if (item.online) return MGLoc(@"Status.Online");
    if (item.username.length > 0) return [@"@" stringByAppendingString:item.username];
    return @"";
}

static NSString *MGComposeNormalizeDigits(NSString *s) {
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

static void MGComposeSetNameOnLabel(UILabel *label, NSString *title, UIColor *textColor) {
    NSString *safeTitle = title ? title : @"";
    UIFont *mediumFont = MGComposeMediumFont(17.0f);
    if (![label respondsToSelector:@selector(setAttributedText:)] || ![MGPlatform isAtLeastIOS:6 minor:0]) {
        label.font = mediumFont;
        label.textColor = textColor;
        label.text = safeTitle;
        return;
    }
    UIFont *regularFont = MGComposeRegularFont(17.0f);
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

static UITextField *MGComposeMakeSheetField(NSString *placeholder, MGTheme *th, UIReturnKeyType retKey, id<UITextFieldDelegate> delegate) {
    UITextField *tf = [[UITextField alloc] initWithFrame:CGRectZero];
    tf.placeholder = placeholder;
    tf.font = MGComposeRegularFont(15.5f);
    tf.textColor = th.primaryTextColor;
    tf.backgroundColor = MGComposeFieldFillColor(th);
    tf.layer.cornerRadius = 10.0f;
    MGComposeApplyContinuousCurve(tf.layer);
    tf.leftView = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 12.0f, 10.0f)] autorelease];
    tf.leftViewMode = UITextFieldViewModeAlways;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    tf.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    tf.returnKeyType = retKey;
    tf.delegate = delegate;
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:tf];
    return tf;
}

#pragma mark - MGComposeCheckView

@interface MGComposeCheckView : UIView {
    BOOL _checked;
    BOOL _isDark;
    UIColor *_accentColor;
}
@property (nonatomic, assign) BOOL checked;
- (void)updateDark:(BOOL)isDark accentColor:(UIColor *)accent;
@end

@implementation MGComposeCheckView

@synthesize checked = _checked;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)dealloc {
    [_accentColor release];
    [super dealloc];
}

- (void)setChecked:(BOOL)checked {
    if (_checked != checked) {
        _checked = checked;
        [self setNeedsDisplay];
    }
}

- (void)updateDark:(BOOL)isDark accentColor:(UIColor *)accent {
    if (_isDark != isDark || _accentColor != accent) {
        _isDark = isDark;
        [_accentColor release];
        _accentColor = [accent retain];
        [self setNeedsDisplay];
    }
}

- (void)drawRect:(CGRect)rect {
    (void)rect;
    CGRect b = self.bounds;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGRect circle = CGRectInset(b, 1.5f, 1.5f);
    if (_checked) {
        UIColor *fill = _accentColor ? _accentColor : MGComposeRGB(0x007AFF, 1.0f);
        [fill setFill];
        CGContextFillEllipseInRect(ctx, circle);

        [[UIColor whiteColor] setStroke];
        CGContextSetLineWidth(ctx, 2.0f);
        CGContextSetLineCap(ctx, kCGLineCapRound);
        CGContextSetLineJoin(ctx, kCGLineJoinRound);
        CGFloat w = b.size.width;
        CGFloat h = b.size.height;
        CGContextMoveToPoint(ctx, w * 0.28f, h * 0.51f);
        CGContextAddLineToPoint(ctx, w * 0.44f, h * 0.67f);
        CGContextAddLineToPoint(ctx, w * 0.74f, h * 0.35f);
        CGContextStrokePath(ctx);
    } else {
        UIColor *stroke = _isDark ? [UIColor colorWithWhite:1.0f alpha:0.35f] : MGComposeRGB(0xC7C7CC, 1.0f);
        [stroke setStroke];
        CGContextSetLineWidth(ctx, 1.5f);
        CGContextStrokeEllipseInRect(ctx, circle);
    }
}

@end

#pragma mark - MGComposeCell

@interface MGComposeCell : UITableViewCell {
    MGComposeCheckView *_checkView;
    UIImageView *_actionIcon;
    MGAvatarView *_avatarView;
    UILabel *_nameLbl;
    UILabel *_statusLbl;
    UIView *_sepView;
    UIView *_selBgView;
    BOOL _isActionRow;
    BOOL _hasStatus;
    BOOL _multiSelect;
    BOOL _reserveIndexSpace;
    int64_t _peerId;
    BOOL _hasCachedActionIcon;
    MGIconKind _lastActionIconKind;
    UIColor *_lastActionAccentColor;
}
@property (nonatomic, assign, readonly) int64_t peerId;
- (void)configureActionWithTitle:(NSString *)title icon:(MGIconKind)iconKind isLast:(BOOL)isLast;
- (void)configureWithDialog:(MGDialogItem *)item
                     isLast:(BOOL)isLast
                multiSelect:(BOOL)multiSelect
                   selected:(BOOL)selected
          reserveIndexSpace:(BOOL)reserveIndexSpace;
- (void)refreshAvatarIfPeerId:(int64_t)peerId title:(NSString *)title online:(BOOL)online;
@end

@implementation MGComposeCell

@synthesize peerId = _peerId;

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.opaque = YES;
        self.contentView.opaque = YES;
        self.selectionStyle = UITableViewCellSelectionStyleDefault;

        _selBgView = [[UIView alloc] initWithFrame:CGRectZero];
        self.selectedBackgroundView = _selBgView;

        _checkView = [[MGComposeCheckView alloc] initWithFrame:CGRectZero];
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
        _nameLbl.font = MGComposeRegularFont(17.0f);
        [self.contentView addSubview:_nameLbl];

        _statusLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        _statusLbl.opaque = YES;
        _statusLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        _statusLbl.font = MGComposeRegularFont(13.0f);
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
    [_lastActionAccentColor release];
    [super dealloc];
}

- (void)configureActionWithTitle:(NSString *)title icon:(MGIconKind)iconKind isLast:(BOOL)isLast {
    MGTheme *th = [MGTheme current];
    UIColor *bg = MGComposeBackgroundColor(th);
    UIColor *accent = th.accentColor;
    _isActionRow = YES;
    _multiSelect = NO;
    _hasStatus = NO;
    _reserveIndexSpace = NO;
    _peerId = 0;

    if (self.backgroundColor != bg) self.backgroundColor = bg;
    if (self.contentView.backgroundColor != bg) self.contentView.backgroundColor = bg;
    _selBgView.backgroundColor = MGComposeSelectionHighlightColor(th);

    if (!_checkView.hidden) _checkView.hidden = YES;
    if (!_avatarView.hidden) _avatarView.hidden = YES;
    if (_actionIcon.hidden) _actionIcon.hidden = NO;
    if (!_actionIcon.image || !_hasCachedActionIcon || _lastActionIconKind != iconKind || !_lastActionAccentColor || ![_lastActionAccentColor isEqual:accent]) {
        [MGIconCatalog applyIcon:iconKind size:kMGComposeIconSize color:accent toImageView:_actionIcon];
        _hasCachedActionIcon = YES;
        _lastActionIconKind = iconKind;
        [_lastActionAccentColor release];
        _lastActionAccentColor = [accent retain];
    }

    if (_nameLbl.backgroundColor != bg) _nameLbl.backgroundColor = bg;
    if ([_nameLbl respondsToSelector:@selector(setAttributedText:)] && _nameLbl.attributedText != nil) {
        _nameLbl.attributedText = nil;
    }
    _nameLbl.font = MGComposeRegularFont(17.0f);
    if (_nameLbl.textColor != accent) _nameLbl.textColor = accent;
    NSString *safeTitle = title ? title : @"";
    if (_nameLbl.text != safeTitle && ![_nameLbl.text isEqualToString:safeTitle]) {
        _nameLbl.text = safeTitle;
    }

    if (!_statusLbl.hidden) _statusLbl.hidden = YES;
    if (_sepView.hidden != isLast) _sepView.hidden = isLast;
    _sepView.backgroundColor = MGComposeSeparatorColor(th);
    [self setNeedsLayout];
}

- (void)configureWithDialog:(MGDialogItem *)item
                     isLast:(BOOL)isLast
                multiSelect:(BOOL)multiSelect
                   selected:(BOOL)selected
          reserveIndexSpace:(BOOL)reserveIndexSpace {
    MGTheme *th = [MGTheme current];
    UIColor *bg = MGComposeBackgroundColor(th);
    _isActionRow = NO;
    _multiSelect = multiSelect;
    _reserveIndexSpace = reserveIndexSpace;
    _peerId = item.peerId;

    if (self.backgroundColor != bg) self.backgroundColor = bg;
    if (self.contentView.backgroundColor != bg) self.contentView.backgroundColor = bg;
    _selBgView.backgroundColor = MGComposeSelectionHighlightColor(th);

    if (_checkView.hidden != !multiSelect) _checkView.hidden = !multiSelect;
    [_checkView updateDark:th.isDark accentColor:th.accentColor];
    _checkView.checked = selected;

    if (!_actionIcon.hidden) _actionIcon.hidden = YES;
    if (_avatarView.hidden) _avatarView.hidden = NO;
    [_avatarView configureWithPeerId:item.peerId title:item.title online:item.online hasStory:NO];

    if (_nameLbl.backgroundColor != bg) _nameLbl.backgroundColor = bg;
    MGComposeSetNameOnLabel(_nameLbl, item.title, th.primaryTextColor);

    NSString *st = MGComposeStatusStringForDialog(item);
    _hasStatus = (st.length > 0);
    if (_statusLbl.hidden != !_hasStatus) _statusLbl.hidden = !_hasStatus;
    if (_hasStatus) {
        if (_statusLbl.text != st && ![_statusLbl.text isEqualToString:st]) {
            _statusLbl.text = st;
        }
        _statusLbl.font = MGComposeRegularFont(13.0f);
        _statusLbl.textColor = MGComposeStatusColor(th, item.online);
        if (_statusLbl.backgroundColor != bg) _statusLbl.backgroundColor = bg;
    }

    if (_sepView.hidden != isLast) _sepView.hidden = isLast;
    _sepView.backgroundColor = MGComposeSeparatorColor(th);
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
    BOOL compactW = (w <= 320.0f);
    CGFloat side = compactW ? kMGComposeSearchPillPadCompact : kMGComposeRightPad;
    CGFloat iconX = compactW ? kMGComposeIconCompactX : kMGComposeIconX;
    CGFloat avatarX = compactW ? kMGComposeAvatarCompactX : kMGComposeAvatarX;
    CGFloat textLeft = compactW ? kMGComposeTextLeftCompactX : kMGComposeTextLeftX;

    if (_isActionRow) {
        _actionIcon.frame = CGRectMake(iconX, (h - kMGComposeIconSize) * 0.5f, kMGComposeIconSize, kMGComposeIconSize);
        _nameLbl.frame = CGRectMake(textLeft, (h - 22.0f) * 0.5f, MAX(0.0f, w - textLeft - side), 22.0f);
        _sepView.frame = CGRectMake(textLeft, h - px, MAX(0.0f, w - textLeft - side), px);
    } else {
        CGFloat shift = _multiSelect ? (compactW ? kMGComposeMultiSelectCompact : kMGComposeMultiSelectInset) : 0.0f;
        if (_multiSelect) {
            CGFloat cs = 22.0f;
            _checkView.frame = CGRectMake(avatarX, (h - cs) * 0.5f, cs, cs);
        }
        _avatarView.frame = CGRectMake(avatarX + shift, (h - kMGComposeAvatarSize) * 0.5f, kMGComposeAvatarSize, kMGComposeAvatarSize);

        CGFloat leftInset = textLeft + shift;
        CGFloat textRight = _reserveIndexSpace ? (kMGComposeIndexBarWidth + 4.0f) : side;
        CGFloat textW = MAX(0.0f, w - leftInset - textRight);
        if (_hasStatus) {
            _nameLbl.frame = CGRectMake(leftInset, 7.0f, textW, 21.0f);
            _statusLbl.frame = CGRectMake(leftInset, 28.0f, textW, 17.0f);
        } else {
            _nameLbl.frame = CGRectMake(leftInset, (h - 22.0f) * 0.5f, textW, 22.0f);
        }
        _sepView.frame = CGRectMake(leftInset, h - px, MAX(0.0f, w - leftInset - side), px);
    }
}

@end

#pragma mark - MGComposeIndexBar

@protocol MGComposeIndexBarDelegate <NSObject>
- (void)composeIndexBarDidSelectIndex:(NSInteger)index;
@end

@interface MGComposeIndexBar : UIView {
    NSArray *_titles;
    NSMutableArray *_labels;
    UIColor *_textColor;
    NSInteger _lastIndex;
    id<MGComposeIndexBarDelegate> _delegate;
}
@property (nonatomic, assign) id<MGComposeIndexBarDelegate> delegate;
- (void)setTitles:(NSArray *)titles textColor:(UIColor *)color;
@end

@implementation MGComposeIndexBar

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
        [_delegate composeIndexBarDidSelectIndex:idx];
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

#pragma mark - MGComposeAddContactSheetView

@interface MGComposeAddContactSheetView : UIView <UITextFieldDelegate> {
    UIView *_dimView;
    MGLiquidGlassView *_card;
    UILabel *_titleLabel;
    UITextField *_firstField;
    UITextField *_lastField;
    UITextField *_targetField;
    UIButton *_cancelBtn;
    UIButton *_addBtn;
    void (^_completion)(NSString *firstName, NSString *lastName, NSString *phoneOrUsername);
}
- (void)presentInView:(UIView *)host;
@end

@implementation MGComposeAddContactSheetView

- (void)dealloc {
    [_dimView release];
    [_card release];
    [_titleLabel release];
    [_firstField release];
    [_lastField release];
    [_targetField release];
    [_cancelBtn release];
    [_addBtn release];
    [_completion release];
    [super dealloc];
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
        _card.cornerRadius = 20.0f;
        [self addSubview:_card];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.text = MGComposeLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт");
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.font = MGComposeMediumFont(17.5f);
        _titleLabel.textColor = th.primaryTextColor;
        _titleLabel.backgroundColor = [UIColor clearColor];
        [_card.contentView addSubview:_titleLabel];

        _firstField = MGComposeMakeSheetField(MGComposeLoc(@"Contacts.FirstName", @"First Name", @"Имя"), th, UIReturnKeyNext, self);
        _firstField.autocapitalizationType = UITextAutocapitalizationTypeWords;
        [_card.contentView addSubview:_firstField];

        _lastField = MGComposeMakeSheetField(MGComposeLoc(@"Contacts.LastName", @"Last Name", @"Фамилия"), th, UIReturnKeyNext, self);
        _lastField.autocapitalizationType = UITextAutocapitalizationTypeWords;
        [_card.contentView addSubview:_lastField];

        _targetField = MGComposeMakeSheetField(MGComposeLoc(@"Contacts.PhoneOrUsername", @"Phone or @username", @"Телефон или @username"), th, UIReturnKeyDone, self);
        _targetField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        _targetField.autocorrectionType = UITextAutocorrectionTypeNo;
        [_card.contentView addSubview:_targetField];

        _cancelBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [_cancelBtn setTitle:MGLoc(@"Common.Cancel") forState:UIControlStateNormal];
        [_cancelBtn setTitleColor:th.secondaryTextColor forState:UIControlStateNormal];
        _cancelBtn.backgroundColor = MGComposeFieldFillColor(th);
        _cancelBtn.layer.cornerRadius = 12.0f;
        MGComposeApplyContinuousCurve(_cancelBtn.layer);
        _cancelBtn.titleLabel.font = MGComposeMediumFont(15.5f);
        [_cancelBtn addTarget:self action:@selector(onCancel) forControlEvents:UIControlEventTouchUpInside];
        [MGAnimation attachHighlightAlphaToButton:_cancelBtn];
        [_card.contentView addSubview:_cancelBtn];

        _addBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [_addBtn setTitle:MGComposeLoc(@"Contacts.Add", @"Add", @"Добавить") forState:UIControlStateNormal];
        [_addBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _addBtn.backgroundColor = th.accentColor;
        _addBtn.layer.cornerRadius = 12.0f;
        MGComposeApplyContinuousCurve(_addBtn.layer);
        _addBtn.titleLabel.font = MGComposeMediumFont(15.5f);
        [_addBtn addTarget:self action:@selector(onAdd) forControlEvents:UIControlEventTouchUpInside];
        [MGAnimation attachHighlightAlphaToButton:_addBtn];
        [_card.contentView addSubview:_addBtn];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _dimView.frame = b;

    CGFloat cardW = MIN(b.size.width - 36.0f, 320.0f);
    CGFloat y = 18.0f;
    _titleLabel.frame = CGRectMake(18.0f, y, cardW - 36.0f, 24.0f);
    y += 34.0f;

    _firstField.frame = CGRectMake(18.0f, y, cardW - 36.0f, 40.0f);
    y += 48.0f;
    _lastField.frame = CGRectMake(18.0f, y, cardW - 36.0f, 40.0f);
    y += 48.0f;
    _targetField.frame = CGRectMake(18.0f, y, cardW - 36.0f, 40.0f);
    y += 52.0f;

    CGFloat bw = (cardW - 44.0f) * 0.5f;
    _cancelBtn.frame = CGRectMake(18.0f, y, bw, 42.0f);
    _addBtn.frame = CGRectMake(26.0f + bw, y, bw, 42.0f);
    y += 58.0f;

    CGFloat availH = MAX(220.0f, b.size.height - 240.0f);
    CGFloat originY = MAX(28.0f, (availH - y) * 0.5f);
    _card.frame = CGRectMake((b.size.width - cardW) * 0.5f, originY, cardW, y);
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

#pragma mark - MGComposeGroupSheetView

@interface MGComposeGroupSheetView : UIView <UITextFieldDelegate> {
    UIView *_dimView;
    MGLiquidGlassView *_card;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    UITextField *_nameField;
    UIButton *_cancelBtn;
    UIButton *_createBtn;
    void (^_completion)(NSString *groupName);
}
- (id)initWithMemberCount:(NSUInteger)count initialName:(NSString *)initialName completion:(void (^)(NSString *groupName))completion;
- (void)presentInView:(UIView *)host;
@end

@implementation MGComposeGroupSheetView

- (void)dealloc {
    [_dimView release];
    [_card release];
    [_titleLabel release];
    [_subtitleLabel release];
    [_nameField release];
    [_cancelBtn release];
    [_createBtn release];
    [_completion release];
    [super dealloc];
}

- (id)initWithMemberCount:(NSUInteger)count initialName:(NSString *)initialName completion:(void (^)(NSString *groupName))completion {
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
        _card.cornerRadius = 20.0f;
        [self addSubview:_card];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.text = MGComposeLoc(@"Compose.NewGroup", @"New Group", @"Новая группа");
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.font = MGComposeMediumFont(17.5f);
        _titleLabel.textColor = th.primaryTextColor;
        _titleLabel.backgroundColor = [UIColor clearColor];
        [_card.contentView addSubview:_titleLabel];

        _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _subtitleLabel.text = MGComposeIsRu()
            ? [NSString stringWithFormat:@"Выбрано участников: %lu", (unsigned long)count]
            : [NSString stringWithFormat:@"%lu member(s) selected", (unsigned long)count];
        _subtitleLabel.textAlignment = NSTextAlignmentCenter;
        _subtitleLabel.font = MGComposeRegularFont(13.0f);
        _subtitleLabel.textColor = th.secondaryTextColor;
        _subtitleLabel.backgroundColor = [UIColor clearColor];
        [_card.contentView addSubview:_subtitleLabel];

        _nameField = MGComposeMakeSheetField(MGComposeLoc(@"Compose.GroupName", @"Group Name", @"Название группы"), th, UIReturnKeyDone, self);
        _nameField.autocapitalizationType = UITextAutocapitalizationTypeWords;
        if (initialName.length) {
            _nameField.text = initialName;
        }
        [_card.contentView addSubview:_nameField];

        _cancelBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [_cancelBtn setTitle:MGLoc(@"Common.Cancel") forState:UIControlStateNormal];
        [_cancelBtn setTitleColor:th.secondaryTextColor forState:UIControlStateNormal];
        _cancelBtn.backgroundColor = MGComposeFieldFillColor(th);
        _cancelBtn.layer.cornerRadius = 12.0f;
        MGComposeApplyContinuousCurve(_cancelBtn.layer);
        _cancelBtn.titleLabel.font = MGComposeMediumFont(15.5f);
        [_cancelBtn addTarget:self action:@selector(onCancel) forControlEvents:UIControlEventTouchUpInside];
        [MGAnimation attachHighlightAlphaToButton:_cancelBtn];
        [_card.contentView addSubview:_cancelBtn];

        _createBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [_createBtn setTitle:MGComposeLoc(@"Compose.Create", @"Create", @"Создать") forState:UIControlStateNormal];
        [_createBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _createBtn.backgroundColor = th.accentColor;
        _createBtn.layer.cornerRadius = 12.0f;
        MGComposeApplyContinuousCurve(_createBtn.layer);
        _createBtn.titleLabel.font = MGComposeMediumFont(15.5f);
        [_createBtn addTarget:self action:@selector(onCreate) forControlEvents:UIControlEventTouchUpInside];
        [MGAnimation attachHighlightAlphaToButton:_createBtn];
        [_card.contentView addSubview:_createBtn];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _dimView.frame = b;

    CGFloat cardW = MIN(b.size.width - 36.0f, 320.0f);
    CGFloat y = 18.0f;
    _titleLabel.frame = CGRectMake(18.0f, y, cardW - 36.0f, 24.0f);
    y += 26.0f;
    _subtitleLabel.frame = CGRectMake(18.0f, y, cardW - 36.0f, 18.0f);
    y += 28.0f;

    _nameField.frame = CGRectMake(18.0f, y, cardW - 36.0f, 40.0f);
    y += 54.0f;

    CGFloat bw = (cardW - 44.0f) * 0.5f;
    _cancelBtn.frame = CGRectMake(18.0f, y, bw, 42.0f);
    _createBtn.frame = CGRectMake(26.0f + bw, y, bw, 42.0f);
    y += 58.0f;

    CGFloat availH = MAX(220.0f, b.size.height - 240.0f);
    CGFloat originY = MAX(28.0f, (availH - y) * 0.5f);
    _card.frame = CGRectMake((b.size.width - cardW) * 0.5f, originY, cardW, y);
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    (void)textField;
    [self onCreate];
    return YES;
}

- (void)presentInView:(UIView *)host {
    UIView *target = host ? host : [[UIApplication sharedApplication] keyWindow];
    UIImage *backdrop = [MGLiquidGlassView captureFrostedBackdropFromView:target];
    self.frame = target.bounds;
    [target addSubview:self];
    [_card applyFrostedBackdropSnapshot:backdrop fromView:target];
    _card.alpha = 0.0f;
    _card.transform = CGAffineTransformMakeScale(0.90f, 0.90f);
    [MGAnimation springDuration:0.30 damping:0.78f velocity:0.4f animations:^{
        _dimView.alpha = 1.0f;
        _card.alpha = 1.0f;
        _card.transform = CGAffineTransformIdentity;
    } completion:nil];
    [_nameField becomeFirstResponder];
}

- (void)dismiss {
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

- (void)onCreate {
    NSString *name = [_nameField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!name.length) {
        [_nameField becomeFirstResponder];
        return;
    }
    void (^cb)(NSString *) = [[_completion copy] autorelease];
    [self dismiss];
    if (cb) cb(name);
}

@end

#pragma mark - MGComposeChannelSheetView

@interface MGComposeChannelSheetView : UIView <UITextFieldDelegate> {
    UIView *_dimView;
    MGLiquidGlassView *_card;
    UILabel *_titleLabel;
    UITextField *_nameField;
    UITextField *_descField;
    UIButton *_cancelBtn;
    UIButton *_createBtn;
    void (^_completion)(NSString *channelName, NSString *descriptionText);
}
- (void)presentInView:(UIView *)host;
@end

@implementation MGComposeChannelSheetView

- (void)dealloc {
    [_dimView release];
    [_card release];
    [_titleLabel release];
    [_nameField release];
    [_descField release];
    [_cancelBtn release];
    [_createBtn release];
    [_completion release];
    [super dealloc];
}

- (id)initWithCompletion:(void (^)(NSString *channelName, NSString *descriptionText))completion {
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
        _card.cornerRadius = 20.0f;
        [self addSubview:_card];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.text = MGComposeLoc(@"Compose.NewChannel", @"New Channel", @"Новый канал");
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.font = MGComposeMediumFont(17.5f);
        _titleLabel.textColor = th.primaryTextColor;
        _titleLabel.backgroundColor = [UIColor clearColor];
        [_card.contentView addSubview:_titleLabel];

        _nameField = MGComposeMakeSheetField(MGComposeLoc(@"Compose.ChannelName", @"Channel Name", @"Название канала"), th, UIReturnKeyNext, self);
        _nameField.autocapitalizationType = UITextAutocapitalizationTypeSentences;
        [_card.contentView addSubview:_nameField];

        _descField = MGComposeMakeSheetField(MGComposeLoc(@"Compose.ChannelDescription", @"Description (optional)", @"Описание (необязательно)"), th, UIReturnKeyDone, self);
        _descField.autocapitalizationType = UITextAutocapitalizationTypeSentences;
        [_card.contentView addSubview:_descField];

        _cancelBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [_cancelBtn setTitle:MGLoc(@"Common.Cancel") forState:UIControlStateNormal];
        [_cancelBtn setTitleColor:th.secondaryTextColor forState:UIControlStateNormal];
        _cancelBtn.backgroundColor = MGComposeFieldFillColor(th);
        _cancelBtn.layer.cornerRadius = 12.0f;
        MGComposeApplyContinuousCurve(_cancelBtn.layer);
        _cancelBtn.titleLabel.font = MGComposeMediumFont(15.5f);
        [_cancelBtn addTarget:self action:@selector(onCancel) forControlEvents:UIControlEventTouchUpInside];
        [MGAnimation attachHighlightAlphaToButton:_cancelBtn];
        [_card.contentView addSubview:_cancelBtn];

        _createBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [_createBtn setTitle:MGComposeLoc(@"Compose.Create", @"Create", @"Создать") forState:UIControlStateNormal];
        [_createBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _createBtn.backgroundColor = th.accentColor;
        _createBtn.layer.cornerRadius = 12.0f;
        MGComposeApplyContinuousCurve(_createBtn.layer);
        _createBtn.titleLabel.font = MGComposeMediumFont(15.5f);
        [_createBtn addTarget:self action:@selector(onCreate) forControlEvents:UIControlEventTouchUpInside];
        [MGAnimation attachHighlightAlphaToButton:_createBtn];
        [_card.contentView addSubview:_createBtn];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _dimView.frame = b;

    CGFloat cardW = MIN(b.size.width - 36.0f, 320.0f);
    CGFloat y = 18.0f;
    _titleLabel.frame = CGRectMake(18.0f, y, cardW - 36.0f, 24.0f);
    y += 34.0f;

    _nameField.frame = CGRectMake(18.0f, y, cardW - 36.0f, 40.0f);
    y += 48.0f;
    _descField.frame = CGRectMake(18.0f, y, cardW - 36.0f, 40.0f);
    y += 54.0f;

    CGFloat bw = (cardW - 44.0f) * 0.5f;
    _cancelBtn.frame = CGRectMake(18.0f, y, bw, 42.0f);
    _createBtn.frame = CGRectMake(26.0f + bw, y, bw, 42.0f);
    y += 58.0f;

    CGFloat availH = MAX(220.0f, b.size.height - 240.0f);
    CGFloat originY = MAX(28.0f, (availH - y) * 0.5f);
    _card.frame = CGRectMake((b.size.width - cardW) * 0.5f, originY, cardW, y);
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == _nameField) {
        [_descField becomeFirstResponder];
    } else {
        [self onCreate];
    }
    return YES;
}

- (void)presentInView:(UIView *)host {
    UIView *target = host ? host : [[UIApplication sharedApplication] keyWindow];
    UIImage *backdrop = [MGLiquidGlassView captureFrostedBackdropFromView:target];
    self.frame = target.bounds;
    [target addSubview:self];
    [_card applyFrostedBackdropSnapshot:backdrop fromView:target];
    _card.alpha = 0.0f;
    _card.transform = CGAffineTransformMakeScale(0.90f, 0.90f);
    [MGAnimation springDuration:0.30 damping:0.78f velocity:0.4f animations:^{
        _dimView.alpha = 1.0f;
        _card.alpha = 1.0f;
        _card.transform = CGAffineTransformIdentity;
    } completion:nil];
    [_nameField becomeFirstResponder];
}

- (void)dismiss {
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

- (void)onCreate {
    NSString *name = [_nameField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *desc = [_descField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!name.length) {
        [_nameField becomeFirstResponder];
        return;
    }
    void (^cb)(NSString *, NSString *) = [[_completion copy] autorelease];
    [self dismiss];
    if (cb) cb(name, desc ? desc : @"");
}

@end

#pragma mark - MGComposeViewController

@interface MGComposeViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, MGComposeIndexBarDelegate> {
    UITableView *_tableView;

    UIView *_navBar;
    UIView *_navLine;
    MGLiquidGlassView *_leftPill;
    MGLiquidGlassView *_titlePill;
    MGLiquidGlassView *_rightPill;
    UILabel *_titleLabel;
    UIButton *_leftButton;
    UIButton *_rightButton;

    UIView *_groupBar;
    UIView *_groupBarLine;
    UITextField *_groupNameField;
    UILabel *_groupCountLabel;

    UIView *_headerView;
    MGLiquidGlassView *_searchGlassPill;
    UIImageView *_searchLoupe;
    UITextField *_searchField;
    UIButton *_searchCancelBtn;

    MGComposeIndexBar *_indexBar;

    NSArray *_allContacts;
    NSArray *_filteredContacts;
    NSArray *_globalSearchPeers;
    NSArray *_sectionTitles;
    NSArray *_sectionRows;

    BOOL _isSearching;
    BOOL _searchActive;
    BOOL _isPushed;
    BOOL _groupSelectMode;
    NSUInteger _searchSeq;

    NSMutableDictionary *_selectedPeersById;
}
@end

@implementation MGComposeViewController

- (id)init {
    self = [super init];
    if (self) {
        _selectedPeersById = [[NSMutableDictionary alloc] init];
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
    [_titlePill release];
    [_rightPill release];
    [_titleLabel release];
    [_leftButton release];
    [_rightButton release];
    [_groupBar release];
    [_groupBarLine release];
    [_groupNameField release];
    [_groupCountLabel release];
    [_headerView release];
    [_searchGlassPill release];
    [_searchLoupe release];
    [_searchField release];
    [_searchCancelBtn release];
    [_indexBar release];
    [_allContacts release];
    [_filteredContacts release];
    [_globalSearchPeers release];
    [_sectionTitles release];
    [_sectionRows release];
    [_selectedPeersById release];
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
    UIColor *bg = MGComposeBackgroundColor(th);
    UIColor *sep = MGComposeSeparatorColor(th);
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

    /* Collapsible Glass Search Header */
    CGFloat initW = self.view.bounds.size.width;
    CGFloat initScrollH = MGComposeSearchScrollHeightForWidth(initW);
    _headerView = [[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, initW, initScrollH)];
    _headerView.backgroundColor = [UIColor clearColor];

    _searchGlassPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _searchGlassPill.pillShape = YES;
    _searchGlassPill.cornerRadius = 22.0f;
    _searchGlassPill.showsShadow = NO;
    [_headerView addSubview:_searchGlassPill];

    _searchLoupe = [[UIImageView alloc] initWithFrame:CGRectZero];
    _searchLoupe.contentMode = UIViewContentModeScaleAspectFit;
    [MGIconCatalog applyIcon:MGIconSearch size:18.0f color:th.secondaryTextColor toImageView:_searchLoupe];
    [_searchGlassPill.contentView addSubview:_searchLoupe];

    _searchField = [[UITextField alloc] initWithFrame:CGRectZero];
    _searchField.placeholder = MGComposeLoc(@"Contacts.SearchPlaceholder", @"Search", @"Поиск");
    _searchField.font = MGComposeRegularFont(17.0f);
    _searchField.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _searchField.textColor = th.primaryTextColor;
    _searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _searchField.autocorrectionType = UITextAutocorrectionTypeNo;
    _searchField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _searchField.returnKeyType = UIReturnKeySearch;
    _searchField.delegate = self;
    [_searchField addTarget:self action:@selector(onSearchEditingChanged) forControlEvents:UIControlEventEditingChanged];
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_searchField];
    [_searchGlassPill.contentView addSubview:_searchField];

    _searchCancelBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_searchCancelBtn setTitle:MGLoc(@"Common.Cancel") forState:UIControlStateNormal];
    [_searchCancelBtn setTitleColor:th.accentColor forState:UIControlStateNormal];
    _searchCancelBtn.titleLabel.font = MGComposeRegularFont(17.0f);
    _searchCancelBtn.alpha = 0.0f;
    _searchCancelBtn.hidden = YES;
    [_searchCancelBtn addTarget:self action:@selector(onSearchCancel) forControlEvents:UIControlEventTouchUpInside];
    [_headerView addSubview:_searchCancelBtn];

    _tableView.tableHeaderView = _headerView;

    /* Right Alphabetical Index Bar (20pt width, 11pt bold accent, haptic pan scrub) */
    _indexBar = [[MGComposeIndexBar alloc] initWithFrame:CGRectZero];
    _indexBar.delegate = self;
    _indexBar.hidden = YES;
    [self.view addSubview:_indexBar];

    /* New Group name + selected count bar (shown only in group selection mode) */
    _groupBar = [[UIView alloc] initWithFrame:CGRectZero];
    _groupBar.backgroundColor = bg;
    _groupBar.hidden = YES;
    [self.view addSubview:_groupBar];

    _groupBarLine = [[UIView alloc] initWithFrame:CGRectZero];
    _groupBarLine.backgroundColor = sep;
    [_groupBar addSubview:_groupBarLine];

    _groupNameField = MGComposeMakeSheetField(MGComposeLoc(@"Compose.GroupName", @"Group Name", @"Название группы"), th, UIReturnKeyDone, self);
    _groupNameField.autocapitalizationType = UITextAutocapitalizationTypeWords;
    [_groupBar addSubview:_groupNameField];

    _groupCountLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _groupCountLabel.font = MGComposeMediumFont(13.0f);
    _groupCountLabel.textColor = th.accentColor;
    _groupCountLabel.textAlignment = NSTextAlignmentRight;
    _groupCountLabel.backgroundColor = [UIColor clearColor];
    [_groupBar addSubview:_groupCountLabel];

    /* Transparent floating nav strip (zero solid bar backing; v13.5 glass pills float above table) */
    _navBar = [[UIView alloc] initWithFrame:CGRectZero];
    _navBar.opaque = NO;
    _navBar.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_navBar];

    _navLine = [[UIView alloc] initWithFrame:CGRectZero];
    _navLine.backgroundColor = [UIColor clearColor];
    _navLine.hidden = YES;
    [_navBar addSubview:_navLine];

    _leftPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _leftPill.pillShape = YES;
    [_navBar addSubview:_leftPill];

    _leftButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _leftButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _leftButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _leftButton.imageView.contentMode = UIViewContentModeCenter;
    _leftButton.titleLabel.lineBreakMode = NSLineBreakByClipping;
    _leftButton.titleLabel.adjustsFontSizeToFitWidth = NO;
    [_leftButton addTarget:self action:@selector(onLeftNavTap) forControlEvents:UIControlEventTouchUpInside];
    [_leftPill.contentView addSubview:_leftButton];
    [MGAnimation attachPressBounceToButton:_leftButton targetView:_leftPill];

    _titlePill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _titlePill.pillShape = YES;
    _titlePill.showsShadow = NO;
    [_navBar addSubview:_titlePill];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.text = MGComposeLoc(@"Compose.NewMessage", @"New Message", @"Новое сообщение");
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
    _titleLabel.textColor = th.primaryTextColor;
    _titleLabel.backgroundColor = [UIColor clearColor];
    _titleLabel.adjustsFontSizeToFitWidth = YES;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_titlePill.contentView addSubview:_titleLabel];

    _rightPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _rightPill.pillShape = YES;
    [_navBar addSubview:_rightPill];

    _rightButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _rightButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _rightButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _rightButton.imageView.contentMode = UIViewContentModeCenter;
    _rightButton.titleLabel.lineBreakMode = NSLineBreakByClipping;
    _rightButton.titleLabel.adjustsFontSizeToFitWidth = NO;
    [_rightButton addTarget:self action:@selector(onRightNavTap) forControlEvents:UIControlEventTouchUpInside];
    [_rightPill.contentView addSubview:_rightButton];
    [MGAnimation attachPressBounceToButton:_rightButton targetView:_rightPill];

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
    _searchField.placeholder = MGComposeLoc(@"Contacts.SearchPlaceholder", @"Search", @"Поиск");
    _groupNameField.placeholder = MGComposeLoc(@"Compose.GroupName", @"Group Name", @"Название группы");
    [_searchCancelBtn setTitle:MGLoc(@"Common.Cancel") forState:UIControlStateNormal];
    [self updateNavBarState];
    [self updateGroupBarState];
    [_tableView reloadData];
}

- (void)applyTheme {
    MGTheme *th = [MGTheme current];
    UIColor *bg = MGComposeBackgroundColor(th);
    UIColor *sep = MGComposeSeparatorColor(th);

    self.view.backgroundColor = bg;
    _tableView.backgroundColor = bg;
    _headerView.backgroundColor = [UIColor clearColor];
    _navBar.backgroundColor = [UIColor clearColor];
    _navBar.opaque = NO;
    _navLine.hidden = YES;
    _titleLabel.textColor = th.primaryTextColor;
    [_leftPill applyTheme];
    [_titlePill applyTheme];
    [_rightPill applyTheme];
    [_leftButton setTitleColor:th.accentColor forState:UIControlStateNormal];
    [_rightButton setTitleColor:th.accentColor forState:UIControlStateNormal];
    [_rightButton setTitleColor:[th.accentColor colorWithAlphaComponent:0.35f] forState:UIControlStateDisabled];

    _groupBar.backgroundColor = bg;
    _groupBarLine.backgroundColor = sep;
    _groupNameField.backgroundColor = MGComposeFieldFillColor(th);
    _groupNameField.textColor = th.primaryTextColor;
    _groupCountLabel.textColor = th.accentColor;
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_groupNameField];

    [_searchGlassPill applyTheme];
    [MGIconCatalog applyIcon:MGIconSearch size:18.0f color:th.secondaryTextColor toImageView:_searchLoupe];
    _searchField.textColor = th.primaryTextColor;
    _searchCancelBtn.titleLabel.font = MGComposeMediumFont(self.view.bounds.size.width <= 320.0f ? 16.0f : 17.0f);
    [_searchCancelBtn setTitleColor:th.accentColor forState:UIControlStateNormal];
    [_searchCancelBtn setTitleColor:[th.accentColor colorWithAlphaComponent:0.45f] forState:UIControlStateHighlighted];
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_searchField];
    /* Refresh swatches on the toolbar pills as well. */
    [self updateNavBarState];

    [self updateNavBarState];
    [self updateIndexBar];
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
            MGComposeCell *cell = (MGComposeCell *)[_tableView cellForRowAtIndexPath:ip];
            [cell refreshAvatarIfPeerId:d.peerId title:d.title online:d.online];
        }
    }
}

#pragma mark - Nav Bar & Group Mode State

- (void)updateNavBarState {
    MGTheme *th = [MGTheme current];

    if (_groupSelectMode) {
        NSUInteger n = _selectedPeersById.count;
        _titleLabel.text = MGComposeLoc(@"Compose.NewGroup", @"New Group", @"Новая группа");

        [_leftButton setTitle:nil forState:UIControlStateNormal];
        [MGIconCatalog applyIcon:MGIconBack size:20.0f color:th.accentColor toButton:_leftButton];
        _leftButton.hidden = NO;
        _leftPill.hidden = NO;

        [_rightButton setImage:nil forState:UIControlStateNormal];
        [_rightButton setTitle:MGComposeLoc(@"Compose.Create", @"Create", @"Создать") forState:UIControlStateNormal];
        [_rightButton setTitleColor:th.accentColor forState:UIControlStateNormal];
        [_rightButton setTitleColor:[th.accentColor colorWithAlphaComponent:0.35f] forState:UIControlStateDisabled];
        _rightButton.titleLabel.font = MGComposeMediumFont(16.0f);
        _rightButton.enabled = (n > 0);
        _rightButton.alpha = (n > 0) ? 1.0f : 0.45f;
        _rightButton.hidden = NO;
        _rightPill.hidden = NO;
    } else {
        _titleLabel.text = MGComposeLoc(@"Compose.NewMessage", @"New Message", @"Новое сообщение");

        if (_isPushed) {
            [_leftButton setTitle:nil forState:UIControlStateNormal];
            [MGIconCatalog applyIcon:MGIconBack size:20.0f color:th.accentColor toButton:_leftButton];
        } else {
            [_leftButton setImage:nil forState:UIControlStateNormal];
            [_leftButton setTitle:MGLoc(@"Common.Cancel") forState:UIControlStateNormal];
            [_leftButton setTitleColor:th.accentColor forState:UIControlStateNormal];
            _leftButton.titleLabel.font = MGComposeMediumFont(16.0f);
        }
        _leftButton.hidden = NO;
        _leftPill.hidden = NO;
        _rightButton.hidden = YES;
        _rightPill.hidden = YES;
    }
    [self.view setNeedsLayout];
}

- (void)updateGroupBarState {
    _groupBar.hidden = !_groupSelectMode;
    if (_groupSelectMode) {
        NSUInteger n = _selectedPeersById.count;
        _groupCountLabel.text = MGComposeIsRu()
            ? [NSString stringWithFormat:@"%lu чел.", (unsigned long)n]
            : [NSString stringWithFormat:@"%lu sel.", (unsigned long)n];
    }
    [self.view setNeedsLayout];
}

- (void)setGroupSelectMode:(BOOL)enabled {
    _groupSelectMode = enabled;
    if (!enabled) {
        [_selectedPeersById removeAllObjects];
        _groupNameField.text = @"";
        [_groupNameField resignFirstResponder];
    }
    [self updateNavBarState];
    [self updateGroupBarState];
    [self updateIndexBar];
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
        [filtered sortUsingComparator:^NSComparisonResult(MGDialogItem *a, MGDialogItem *b) {
            NSString *ka = MGComposeSectionKeyForTitle(a.title);
            NSString *kb = MGComposeSectionKeyForTitle(b.title);
            NSInteger ra = MGComposeSectionRank(ka);
            NSInteger rb = MGComposeSectionRank(kb);
            if (ra != rb) return (ra < rb) ? NSOrderedAscending : NSOrderedDescending;
            NSComparisonResult c = [a.title localizedCaseInsensitiveCompare:b.title];
            if (c != NSOrderedSame) return c;
            if (a.peerId < b.peerId) return NSOrderedAscending;
            if (a.peerId > b.peerId) return NSOrderedDescending;
            return NSOrderedSame;
        }];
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

    [_filteredContacts release];
    _filteredContacts = [filtered copy];

    /* Build alphabetical sections (A-Z, А-Я, #) when not searching */
    if (!searching && filtered.count > 0) {
        NSMutableDictionary *buckets = [NSMutableDictionary dictionary];
        for (MGDialogItem *d in filtered) {
            NSString *key = MGComposeSectionKeyForTitle(d.title);
            NSMutableArray *list = [buckets objectForKey:key];
            if (!list) {
                list = [NSMutableArray array];
                [buckets setObject:list forKey:key];
            }
            [list addObject:d];
        }
        NSArray *keys = [[buckets allKeys] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            NSInteger ra = MGComposeSectionRank(a);
            NSInteger rb = MGComposeSectionRank(b);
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

- (BOOL)shouldShowIndexBar {
    return (!_isSearching && _sectionTitles.count > 0);
}

- (void)updateIndexBar {
    BOOL show = [self shouldShowIndexBar];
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
    if (textField == _searchField) {
        _searchActive = YES;
        [self updateSearchCancelAnimated:YES];
    }
}

- (void)textFieldDidEndEditing:(UITextField *)textField {
    if (textField == _searchField && !_searchField.text.length) {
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
        [_tableView reloadData];
        return;
    }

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
        [_tableView reloadData];
    }];
}

#pragma mark - Scroll Snap

- (void)snapSearchBarIfNeeded:(UIScrollView *)scrollView {
    if (_isSearching || [_searchField isFirstResponder]) return;
    CGFloat scrollH = MGComposeSearchScrollHeightForWidth(scrollView.bounds.size.width);
    CGFloat snapThreshold = scrollH * 0.5f;
    CGFloat topInset = scrollView.contentInset.top;
    CGFloat offset = scrollView.contentOffset.y + topInset;
    if (offset > 0.0f && offset < scrollH) {
        CGFloat target = (offset < snapThreshold) ? -topInset : (-topInset + scrollH);
        [scrollView setContentOffset:CGPointMake(0.0f, target) animated:YES];
    }
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    (void)scrollView;
    if ([_searchField isFirstResponder]) {
        [_searchField resignFirstResponder];
    }
    if ([_groupNameField isFirstResponder]) {
        [_groupNameField resignFirstResponder];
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
    if (_groupSelectMode) {
        [self setGroupSelectMode:NO];
        return;
    }
    if (_isPushed && self.navigationController) {
        [self.navigationController popViewControllerAnimated:YES];
    } else if ([self respondsToSelector:@selector(dismissViewControllerAnimated:completion:)]) {
        [self dismissViewControllerAnimated:YES completion:nil];
    } else {
        [self dismissModalViewControllerAnimated:YES];
    }
}

- (void)onRightNavTap {
    if (!_groupSelectMode) return;
    if (_selectedPeersById.count == 0) return;
    [MGPlatform triggerSelectionHaptic];

    NSString *inlineName = [_groupNameField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (inlineName.length > 0) {
        [self finalizeCreateGroupWithName:inlineName];
        return;
    }

    __block MGComposeViewController *vcRef = self;
    MGComposeGroupSheetView *sheet = [[MGComposeGroupSheetView alloc] initWithMemberCount:_selectedPeersById.count
                                                                              initialName:inlineName
                                                                               completion:^(NSString *groupName) {
        [vcRef finalizeCreateGroupWithName:groupName];
    }];
    [sheet presentInView:self.view.window];
    [sheet release];
}

- (void)openCreatedDialogWithPeerId:(int64_t)peerId {
    if (peerId == 0) return;
    MGDialogItem *match = nil;
    for (MGDialogItem *d in [[MGSession shared] cachedDialogs]) {
        if (d.peerId == peerId) {
            match = d;
            break;
        }
    }
    if (!match) return;
    MGChatViewController *vc = [[MGChatViewController alloc] initWithDialog:match];
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        [self presentViewController:vc animated:YES completion:nil];
    }
    [vc release];
}

- (void)finalizeCreateGroupWithName:(NSString *)groupName {
    NSString *clean = [groupName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!clean.length) return;
    NSArray *members = [_selectedPeersById allValues];
    [self setGroupSelectMode:NO];
    [[MGSession shared] createGroupWithTitle:clean dialogs:members completion:^(int64_t peerId, NSString *error) {
        if (error.length) {
            [MGAlertSheet showInfoTitle:MGComposeLoc(@"Compose.NewGroup", @"New Group", @"Новая группа")
                                message:error
                                okTitle:MGLoc(@"Common.OK")
                                 inView:self.view.window];
            return;
        }
        [self openCreatedDialogWithPeerId:peerId];
    }];
}

- (void)presentNewContactSheet {
    __block MGComposeViewController *vcRef = self;
    MGComposeAddContactSheetView *sheet = [[MGComposeAddContactSheetView alloc] initWithCompletion:^(NSString *firstName, NSString *lastName, NSString *phoneOrUsername) {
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
                [MGAlertSheet showInfoTitle:MGComposeLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт")
                                    message:(error.length ? error : MGComposeLoc(@"Contacts.UserNotFound", @"User not found.", @"Пользователь не найден."))
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view.window];
                return;
            }
            [self commitAddContactForDialog:dialog firstName:firstName lastName:lastName];
        }];
        return;
    }

    NSString *digits = MGComposeNormalizeDigits(cleanTarget);
    MGDialogItem *matched = nil;
    if (digits.length >= 4) {
        for (MGDialogItem *d in _allContacts) {
            if ([MGComposeNormalizeDigits(d.phone) isEqualToString:digits]) {
                matched = d;
                break;
            }
        }
        if (!matched) {
            for (MGDialogItem *d in [[MGSession shared] cachedDialogs]) {
                if (d.peerType == 1 && [MGComposeNormalizeDigits(d.phone) isEqualToString:digits]) {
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
                [MGAlertSheet showInfoTitle:MGComposeLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт")
                                    message:MGComposeLoc(@"Contacts.Added", @"Contact added.", @"Контакт добавлен.")
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view.window];
                return;
            }
            [MGAlertSheet showInfoTitle:MGComposeLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт")
                                message:(error.length ? error : MGComposeLoc(@"Contacts.UserNotFound", @"User not found. Try @username.", @"Пользователь не найден. Попробуйте @username."))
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
            [MGAlertSheet showInfoTitle:MGComposeLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт")
                                message:MGComposeLoc(@"Contacts.UserNotFound", @"User not found. Try @username.", @"Пользователь не найден. Попробуйте @username.")
                                okTitle:MGLoc(@"Common.OK")
                                 inView:self.view.window];
        }
    }];
}

- (void)commitAddContactForDialog:(MGDialogItem *)dialog firstName:(NSString *)firstName lastName:(NSString *)lastName {
    void (^done)(NSString *) = ^(NSString *error) {
        if (error.length) {
            [MGAlertSheet showInfoTitle:MGComposeLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт")
                                message:error
                                okTitle:MGLoc(@"Common.OK")
                                 inView:self.view.window];
            return;
        }
        [[MGSession shared] syncContactsWithCompletion:nil];
        [MGAlertSheet showInfoTitle:MGComposeLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт")
                            message:MGComposeLoc(@"Contacts.Added", @"Contact added.", @"Контакт добавлен.")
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

- (void)presentNewChannelSheet {
    MGComposeViewController *vcRef = self;
    MGComposeChannelSheetView *sheet = [[MGComposeChannelSheetView alloc] initWithCompletion:^(NSString *channelName, NSString *descriptionText) {
        NSString *clean = [channelName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!clean.length) return;
        [[MGSession shared] createChannelWithTitle:clean about:descriptionText completion:^(int64_t peerId, NSString *error) {
            if (error.length) {
                [MGAlertSheet showInfoTitle:MGComposeLoc(@"Compose.NewChannel", @"New Channel", @"Новый канал")
                                    message:error
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:vcRef.view.window];
                return;
            }
            [vcRef openCreatedDialogWithPeerId:peerId];
        }];
    }];
    [sheet presentInView:self.view.window];
    [sheet release];
}

#pragma mark - Layout

- (void)layoutSearchHeader {
    CGFloat w = _headerView.bounds.size.width;
    if (w <= 0.0f) return;
    BOOL compactW = (w <= 320.0f);
    CGFloat side = MGComposeSideInset(w);
    CGFloat scrollH = MGComposeSearchScrollHeightForWidth(w);
    CGFloat pillH = MGComposeSearchPillHeightForWidth(w);
    BOOL showCancel = _searchActive || _searchField.text.length > 0;
    CGFloat cancelW = 0.0f;
    if (showCancel) {
        CGSize sz = [_searchCancelBtn.titleLabel.text sizeWithFont:_searchCancelBtn.titleLabel.font];
        cancelW = MAX(compactW ? 52.0f : 60.0f, ceilf(sz.width) + (compactW ? 12.0f : 16.0f));
    }
    CGFloat pillY = floorf((scrollH - pillH) * 0.5f);
    CGFloat cancelGap = compactW ? 6.0f : 8.0f;
    CGFloat pillW = MAX(80.0f, w - side * 2.0f - (showCancel ? (cancelW + cancelGap) : 0.0f));
    _searchGlassPill.frame = CGRectMake(side, pillY, pillW, pillH);
    _searchGlassPill.pillShape = YES;
    _searchGlassPill.cornerRadius = pillH * 0.5f;
    CGFloat loupeX = 14.0f;
    CGFloat fieldX = 38.0f;
    _searchLoupe.frame = CGRectMake(loupeX, floorf((pillH - 18.0f) * 0.5f), 18.0f, 18.0f);
    _searchField.frame = CGRectMake(fieldX, 1.0f, MAX(20.0f, pillW - fieldX - 12.0f), pillH - 2.0f);
    _searchCancelBtn.frame = CGRectMake(w - side - cancelW, pillY, cancelW, pillH);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    if (b.size.width <= 0.0f || b.size.height <= 0.0f) return;

    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self.view];
    CGFloat px = 1.0f / [UIScreen mainScreen].scale;
    CGFloat w = b.size.width;
    BOOL compactW = (w <= 320.0f);
    CGFloat side = MGComposeSideInset(w);
    CGFloat barH = 44.0f;
    CGFloat barGap = 8.0f;
    CGFloat pillSide = compactW ? 12.0f : 16.0f;
    CGFloat searchScrollH = MGComposeSearchScrollHeightForWidth(w);

    CGFloat navContentY = [MGPlatform topBarOriginYForView:self.view];
    CGFloat navBottom = navContentY + 52.0f;
    _navBar.backgroundColor = [UIColor clearColor];
    _navBar.opaque = NO;
    _navBar.frame = CGRectMake(0.0f, 0.0f, w, navBottom);
    _navLine.hidden = YES;

    /* Left: Back icon circle or Cancel capsule (h=44pt, pillShape=YES) */
    BOOL leftIsIcon = (_isPushed || _groupSelectMode);
    _leftButton.titleLabel.font = MGComposeMediumFont(16.0f);
    CGFloat leftW = barH;
    if (!leftIsIcon) {
        NSString *lt = [_leftButton titleForState:UIControlStateNormal];
        CGFloat tw = lt.length ? ceilf([lt sizeWithFont:_leftButton.titleLabel.font].width) : 0.0f;
        leftW = MAX(barH + 14.0f, tw + 28.0f);
    }
    _leftPill.hidden = NO;
    _leftPill.pillShape = YES;
    _leftPill.frame = CGRectMake(pillSide, navContentY, leftW, barH);
    _leftButton.frame = _leftPill.bounds;

    /* Right: Create capsule in group mode (h=44pt, pillShape=YES) */
    CGFloat rightW = 0.0f;
    BOOL rightShown = !_rightButton.hidden;
    if (rightShown) {
        _rightButton.titleLabel.font = MGComposeMediumFont(16.0f);
        NSString *rt = [_rightButton titleForState:UIControlStateNormal];
        CGFloat tw = rt.length ? ceilf([rt sizeWithFont:_rightButton.titleLabel.font].width) : 0.0f;
        rightW = MAX(barH + 14.0f, tw + 28.0f);
        _rightPill.hidden = NO;
        _rightPill.pillShape = YES;
        _rightPill.frame = CGRectMake(w - pillSide - rightW, navContentY, rightW, barH);
        _rightButton.frame = _rightPill.bounds;
    } else {
        _rightPill.hidden = YES;
    }

    /* Centered floating glass title capsule (h=44pt, pillShape=YES) */
    CGFloat titleX = pillSide + leftW + barGap;
    CGFloat titleRight = w - pillSide - (rightShown ? (rightW + barGap) : 0.0f);
    CGFloat titleW = MAX(64.0f, titleRight - titleX);
    _titlePill.hidden = NO;
    _titlePill.pillShape = YES;
    _titlePill.frame = CGRectMake(titleX, navContentY, titleW, barH);
    _titleLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
    _titleLabel.frame = CGRectMake(12.0f, 0.0f, MAX(0.0f, titleW - 24.0f), barH);

    CGFloat topContentInset = navBottom;
    if (_groupSelectMode) {
        _groupBar.frame = CGRectMake(0.0f, navBottom, w, kMGComposeGroupBarHeight);
        _groupBarLine.frame = CGRectMake(0.0f, kMGComposeGroupBarHeight - px, w, px);
        CGFloat countW = compactW ? 62.0f : 68.0f;
        _groupNameField.frame = CGRectMake(side, 5.0f, MAX(80.0f, w - side * 2.0f - countW - 8.0f), kMGComposeGroupBarHeight - 10.0f);
        _groupCountLabel.frame = CGRectMake(w - side - countW, 0.0f, countW, kMGComposeGroupBarHeight);
        topContentInset += kMGComposeGroupBarHeight;
    }

    _tableView.frame = b;
    UIEdgeInsets inset = UIEdgeInsetsMake(topContentInset, 0.0f, safe.bottom, 0.0f);
    if (!UIEdgeInsetsEqualToEdgeInsets(_tableView.contentInset, inset)) {
        BOOL wasAtTop = (_tableView.contentOffset.y <= -_tableView.contentInset.top + 1.0f);
        _tableView.contentInset = inset;
        _tableView.scrollIndicatorInsets = inset;
        if (wasAtTop) {
            _tableView.contentOffset = CGPointMake(0.0f, -inset.top);
        }
    }

    _headerView.frame = CGRectMake(0.0f, 0.0f, w, searchScrollH);
    [self layoutSearchHeader];

    CGFloat idxTop = topContentInset + 8.0f;
    CGFloat idxH = MAX(60.0f, b.size.height - idxTop - safe.bottom - 8.0f);
    _indexBar.frame = CGRectMake(w - kMGComposeIndexBarWidth, idxTop, kMGComposeIndexBarWidth, idxH);

    [self.view insertSubview:_navBar aboveSubview:_tableView];
    [self.view bringSubviewToFront:_navBar];
    [_navBar bringSubviewToFront:_leftPill];
    [_navBar bringSubviewToFront:_titlePill];
    [_navBar bringSubviewToFront:_rightPill];
    if (_groupSelectMode) [self.view bringSubviewToFront:_groupBar];
    if (!_indexBar.hidden) [self.view bringSubviewToFront:_indexBar];
}

#pragma mark - MGComposeIndexBarDelegate

- (void)composeIndexBarDidSelectIndex:(NSInteger)index {
    if (_isSearching) return;
    if (index < 0 || index >= (NSInteger)_sectionRows.count) return;
    NSArray *rows = [_sectionRows objectAtIndex:(NSUInteger)index];
    if (!rows.count) return;
    NSInteger tableSec = [self showActionsSection] ? (index + 1) : index;
    NSIndexPath *ip = [NSIndexPath indexPathForRow:0 inSection:tableSec];
    [_tableView scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionTop animated:NO];
}

#pragma mark - Table Structure Helpers

- (BOOL)showActionsSection {
    return (!_isSearching && !_groupSelectMode);
}

- (MGDialogItem *)dialogForIndexPath:(NSIndexPath *)indexPath {
    if (!indexPath) return nil;
    if ([self showActionsSection] && indexPath.section == 0) {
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
    if (_sectionRows.count > 0) {
        NSInteger secIdx = [self showActionsSection] ? (indexPath.section - 1) : indexPath.section;
        if (secIdx >= 0 && secIdx < (NSInteger)_sectionRows.count) {
            NSArray *rows = [_sectionRows objectAtIndex:(NSUInteger)secIdx];
            if (indexPath.row < (NSInteger)rows.count) {
                return [rows objectAtIndex:(NSUInteger)indexPath.row];
            }
        }
        return nil;
    }
    return nil;
}

#pragma mark - UITableViewDataSource & Delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    if (_isSearching) {
        return _globalSearchPeers.count > 0 ? 2 : 1;
    }
    NSInteger extra = [self showActionsSection] ? 1 : 0;
    return extra + (NSInteger)_sectionRows.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    if (_isSearching) {
        if (section == 0) return (NSInteger)_filteredContacts.count;
        return (NSInteger)_globalSearchPeers.count;
    }
    if ([self showActionsSection] && section == 0) {
        return MGComposeActionCount;
    }
    NSInteger secIdx = [self showActionsSection] ? (section - 1) : section;
    if (secIdx >= 0 && secIdx < (NSInteger)_sectionRows.count) {
        NSArray *rows = [_sectionRows objectAtIndex:(NSUInteger)secIdx];
        return (NSInteger)rows.count;
    }
    return 0;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    (void)tableView;
    if (_isSearching) {
        if (section == 1 && _globalSearchPeers.count > 0) {
            return kMGComposeSectionHeaderHeight;
        }
        return 0.0f;
    }
    if ([self showActionsSection] && section == 0) {
        return 0.0f;
    }
    if (_sectionTitles.count > 0) {
        return kMGComposeSectionHeaderHeight;
    }
    return 0.0f;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSString *title = nil;
    if (_isSearching) {
        if (section == 1 && _globalSearchPeers.count > 0) {
            title = MGComposeLoc(@"Search.Global", @"Global Search", @"Глобальный поиск");
        }
    } else if (_sectionTitles.count > 0) {
        NSInteger secIdx = [self showActionsSection] ? (section - 1) : section;
        if (secIdx >= 0 && secIdx < (NSInteger)_sectionTitles.count) {
            title = [_sectionTitles objectAtIndex:(NSUInteger)secIdx];
        }
    }
    if (!title.length) return nil;

    MGTheme *th = [MGTheme current];
    CGFloat w = tableView.bounds.size.width;
    CGFloat side = MGComposeSideInset(w);
    UIView *v = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, kMGComposeSectionHeaderHeight)] autorelease];
    v.backgroundColor = MGComposeSectionHeaderBgColor(th);
    v.opaque = YES;

    UILabel *lbl = [[[UILabel alloc] initWithFrame:CGRectMake(side, 0.0f, w - side * 2.0f, kMGComposeSectionHeaderHeight)] autorelease];
    lbl.text = title;
    lbl.font = MGComposeRegularFont(13.0f);
    lbl.textColor = MGComposeSectionHeaderTextColor(th);
    lbl.backgroundColor = [UIColor clearColor];
    [v addSubview:lbl];
    return v;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    if ([self showActionsSection] && indexPath.section == 0) {
        return kMGComposeActionRowHeight;
    }
    return kMGComposeContactRowHeight;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"MGComposeCellFlat";
    MGComposeCell *cell = (MGComposeCell *)[tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[[MGComposeCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
    }

    if ([self showActionsSection] && indexPath.section == 0) {
        NSString *title = @"";
        MGIconKind icon = MGIconContacts;
        if (indexPath.row == MGComposeActionNewGroup) {
            title = MGComposeLoc(@"Compose.NewGroup", @"New Group", @"Новая группа");
            icon = MGIconContacts;
        } else if (indexPath.row == MGComposeActionNewContact) {
            title = MGComposeLoc(@"Contacts.NewContact", @"New Contact", @"Новый контакт");
            icon = MGIconNavAdd;
        } else if (indexPath.row == MGComposeActionNewChannel) {
            title = MGComposeLoc(@"Compose.NewChannel", @"New Channel", @"Новый канал");
            icon = MGIconBookmark;
        }
        BOOL isLastAction = (indexPath.row == MGComposeActionCount - 1);
        [cell configureActionWithTitle:title icon:icon isLast:isLastAction];
        return cell;
    }

    MGDialogItem *d = [self dialogForIndexPath:indexPath];
    NSInteger rowsInSec = [self tableView:tableView numberOfRowsInSection:indexPath.section];
    BOOL isLast = (indexPath.row == rowsInSec - 1);
    BOOL isSelected = (_groupSelectMode && d && [_selectedPeersById objectForKey:[NSNumber numberWithLongLong:d.peerId]] != nil);
    [cell configureWithDialog:d
                       isLast:isLast
                  multiSelect:_groupSelectMode
                     selected:isSelected
            reserveIndexSpace:[self shouldShowIndexBar]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if ([self showActionsSection] && indexPath.section == 0) {
        [MGPlatform triggerSelectionHaptic];
        if (indexPath.row == MGComposeActionNewGroup) {
            [self setGroupSelectMode:YES];
        } else if (indexPath.row == MGComposeActionNewContact) {
            [self presentNewContactSheet];
        } else if (indexPath.row == MGComposeActionNewChannel) {
            [self presentNewChannelSheet];
        }
        return;
    }

    MGDialogItem *d = [self dialogForIndexPath:indexPath];
    if (!d) return;

    if (_groupSelectMode) {
        [MGPlatform triggerSelectionHaptic];
        NSNumber *pk = [NSNumber numberWithLongLong:d.peerId];
        if ([_selectedPeersById objectForKey:pk]) {
            [_selectedPeersById removeObjectForKey:pk];
        } else {
            [_selectedPeersById setObject:d forKey:pk];
        }
        [self updateNavBarState];
        [self updateGroupBarState];
        [_tableView reloadRowsAtIndexPaths:[NSArray arrayWithObject:indexPath] withRowAnimation:UITableViewRowAnimationNone];
        return;
    }

    MGChatViewController *vc = [[MGChatViewController alloc] initWithDialog:d];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}

@end
