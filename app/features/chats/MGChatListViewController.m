#import "MGChatListViewController.h"
#import "MGAlertSheet.h"
#import "MGAnimation.h"
#import "MGAvatarView.h"
#import "MGBubbleCache.h"
#import "MGChatViewController.h"
#import "MGComposeViewController.h"
#import "MGContactsViewController.h"
#import "MGIconCatalog.h"
#import "MGLiquidGlassView.h"
#import "MGMusicPlayer.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGSpring.h"
#import "MGTheme.h"
#import <QuartzCore/QuartzCore.h>
#include <objc/message.h>

static const CGFloat kMGChatListSideInsetRegular = 16.0f;
static const CGFloat kMGChatListSideInsetCompact = 12.0f;
static const CGFloat kMGChatListTopBarRegular = 44.0f;
static const CGFloat kMGChatListTopBarCompact = 40.0f;
static const CGFloat kMGChatListFoldersRegular = 44.0f;
static const CGFloat kMGChatListFoldersCompact = 38.0f;
static const CGFloat kMGChatListLensInset = 3.0f;
static const CGFloat kMGChatListSearchScrollRegular = 54.0f;
static const CGFloat kMGChatListSearchScrollCompact = 46.0f;
static const CGFloat kMGChatListSearchPillRegular = 44.0f;
static const CGFloat kMGChatListSearchPillCompact = 38.0f;
static const CGFloat kMGChatListRowHeightRegular = 68.0f;
static const CGFloat kMGChatListRowHeightCompact = 58.0f;
static const CGFloat kMGChatListAvatarRegular = 54.0f;
static const CGFloat kMGChatListAvatarCompact = 44.0f;
static const CGFloat kMGChatListUnreadHeight = 18.0f;

static NSString *MGLocOr(NSString *key, NSString *fallback) {
    NSString *v = MGLoc(key);
    return (v && v.length > 0 && ![v isEqualToString:key]) ? v : fallback;
}

static NSString *MGChatListText(NSString *key, NSString *enFallback, NSString *ruFallback) {
    NSString *v = MGLoc(key);
    if (v && v.length > 0 && ![v isEqualToString:key]) return v;
    return [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"] ? ruFallback : enFallback;
}

static UIColor *MGColorFromHex(NSUInteger rgb, CGFloat alpha) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0f
                           green:((rgb >> 8) & 0xFF) / 255.0f
                            blue:(rgb & 0xFF) / 255.0f
                           alpha:alpha];
}

static BOOL MGColorIsVeryLight(UIColor *color) {
    if (!color) return NO;
    CGFloat r = 0.0f, g = 0.0f, b = 0.0f, a = 1.0f;
    if ([color respondsToSelector:@selector(getRed:green:blue:alpha:)] &&
        [color getRed:&r green:&g blue:&b alpha:&a]) {
        /* OK */
    } else if (color.CGColor) {
        const CGFloat *c = CGColorGetComponents(color.CGColor);
        size_t n = CGColorGetNumberOfComponents(color.CGColor);
        if (n >= 4) { r = c[0]; g = c[1]; b = c[2]; }
        else if (n == 2) { r = g = b = c[0]; }
    }
    CGFloat lum = 0.2126f * r + 0.7152f * g + 0.0722f * b;
    return lum > 0.85f;
}

static UIFont *MGChatListFont(CGFloat size, CGFloat weight, BOOL monospacedDigits) {
    UIFont *font = nil;
    if (monospacedDigits) {
        SEL mSel = NSSelectorFromString(@"monospacedDigitSystemFontOfSize:weight:");
        if ([UIFont respondsToSelector:mSel]) {
            typedef UIFont *(*MonoFn)(id, SEL, CGFloat, CGFloat);
            font = ((MonoFn)objc_msgSend)([UIFont class], mSel, size, weight);
        }
    }
    if (!font && weight > 0.01f) {
        SEL wSel = NSSelectorFromString(@"systemFontOfSize:weight:");
        if ([UIFont respondsToSelector:wSel]) {
            typedef UIFont *(*WeightFn)(id, SEL, CGFloat, CGFloat);
            font = ((WeightFn)objc_msgSend)([UIFont class], wSel, size, weight);
        }
    }
    if (!font) {
        if (weight >= 0.35f) font = [MGPlatform systemFontOfSize:size bold:YES];
        else if (weight >= 0.15f) font = [MGPlatform systemFontOfSize:size semibold:YES];
        else font = [MGPlatform systemFontOfSize:size bold:NO];
    }
    return font;
}

static NSString *MGFormatUnreadCount(NSInteger count) {
    if (count <= 0) return @"";
    if (count >= 1000000) {
        double m = (double)count / 1000000.0;
        if (m >= 10.0) return [NSString stringWithFormat:@"%.0fM", m];
        NSString *s = [NSString stringWithFormat:@"%.1fM", m];
        return [s stringByReplacingOccurrencesOfString:@".0M" withString:@"M"];
    }
    if (count >= 1000) {
        double k = (double)count / 1000.0;
        if (k >= 10.0) return [NSString stringWithFormat:@"%.0fK", k];
        NSString *s = [NSString stringWithFormat:@"%.1fK", k];
        return [s stringByReplacingOccurrencesOfString:@".0K" withString:@"K"];
    }
    return [NSString stringWithFormat:@"%ld", (long)count];
}

/* Task A guarded theme color helpers */
static UIColor *MGThemePinnedRowColor(MGTheme *th) {
    SEL sel = NSSelectorFromString(@"pinnedRowBackgroundColor");
    if ([th respondsToSelector:sel]) {
        UIColor *c = ((UIColor *(*)(id, SEL))objc_msgSend)(th, sel);
        if (c) return c;
    }
    return th.isDark ? MGColorFromHex(0x1C1C1D, 1.0f) : MGColorFromHex(0xF7F7F7, 1.0f);
}

static UIColor *MGThemeSecondaryMetaColor(MGTheme *th) {
    return th.isDark ? MGColorFromHex(0x8D8E93, 1.0f) : MGColorFromHex(0x8E8E93, 1.0f);
}

static UIColor *MGThemeMutedPillColor(MGTheme *th) {
    return th.isDark ? MGColorFromHex(0x666666, 1.0f) : MGColorFromHex(0xB6B6BB, 1.0f);
}

static UIColor *MGThemeBadgeTextColor(MGTheme *th, BOOL muted) {
    if (muted) return [UIColor whiteColor];
    if (th.isDark && MGColorIsVeryLight(th.accentColor)) return [UIColor blackColor];
    return [UIColor whiteColor];
}

static UIColor *MGThemeSwipeColor(MGTheme *th, NSString *selName, NSUInteger fallbackHex) {
    SEL sel = NSSelectorFromString(selName);
    if ([th respondsToSelector:sel]) {
        UIColor *c = ((UIColor *(*)(id, SEL))objc_msgSend)(th, sel);
        if (c) return c;
    }
    return MGColorFromHex(fallbackHex, 1.0f);
}

static CGFloat MGThemeListFontSize(void) {
    SEL lsSel = NSSelectorFromString(@"listFontSize");
    if ([MGTheme respondsToSelector:lsSel]) {
        CGFloat sz = ((CGFloat (*)(id, SEL))objc_msgSend)([MGTheme class], lsSel);
        if (sz >= 12.0f && sz <= 24.0f) return sz;
    }
    return 16.0f;
}

static void MGChatListEnableFullScreenLayout(UIViewController *vc) {
    if (!vc) return;
    SEL sel = NSSelectorFromString(@"enableFullScreenLayoutForViewController:");
    if ([MGPlatform respondsToSelector:sel]) {
        ((void (*)(id, SEL, UIViewController *))objc_msgSend)([MGPlatform class], sel, vc);
        return;
    }
    SEL wantsSel = NSSelectorFromString(@"setWantsFullScreenLayout:");
    if ([vc respondsToSelector:wantsSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, wantsSel, YES);
    }
    SEL edgesSel = NSSelectorFromString(@"setEdgesForExtendedLayout:");
    if ([vc respondsToSelector:edgesSel]) {
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(vc, edgesSel, (NSUInteger)15);
    }
    SEL inclSel = NSSelectorFromString(@"setExtendedLayoutIncludesOpaqueBars:");
    if ([vc respondsToSelector:inclSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, inclSel, YES);
    }
    SEL adjSel = NSSelectorFromString(@"setAutomaticallyAdjustsScrollViewInsets:");
    if ([vc respondsToSelector:adjSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, adjSel, NO);
    }
}

static CGFloat MGChatListSideInset(CGFloat width) {
    return (width <= 320.0f) ? kMGChatListSideInsetCompact : kMGChatListSideInsetRegular;
}

static CGFloat MGChatListTopBarHeight(CGFloat width) {
    return (width <= 320.0f) ? kMGChatListTopBarCompact : kMGChatListTopBarRegular;
}

static CGFloat MGChatListFoldersHeight(CGFloat width) {
    return (width <= 320.0f) ? kMGChatListFoldersCompact : kMGChatListFoldersRegular;
}

static CGFloat MGChatListSearchScrollHeight(CGFloat width) {
    return (width <= 320.0f) ? kMGChatListSearchScrollCompact : kMGChatListSearchScrollRegular;
}

static CGFloat MGChatListSearchPillHeight(CGFloat width) {
    return (width <= 320.0f) ? kMGChatListSearchPillCompact : kMGChatListSearchPillRegular;
}

static CGFloat MGChatListRowHeight(CGFloat width) {
    return (width <= 320.0f) ? kMGChatListRowHeightCompact : kMGChatListRowHeightRegular;
}

static CGFloat MGChatListAvatarSize(CGFloat width) {
    return (width <= 320.0f) ? kMGChatListAvatarCompact : kMGChatListAvatarRegular;
}

static CGFloat MGChatListTextLeftInset(CGFloat width) {
    CGFloat gap = (width <= 320.0f) ? 10.0f : 8.0f;
    return MGChatListSideInset(width) + MGChatListAvatarSize(width) + gap;
}

static UIImage *MGCapsuleBadgeImage(UIColor *color) {
    if (!color) return nil;
    if ([MGBubbleCache respondsToSelector:@selector(pillBadgeImageWithColor:height:)]) {
        return [MGBubbleCache pillBadgeImageWithColor:color height:kMGChatListUnreadHeight];
    }
    return [MGBubbleCache pillBadgeImageWithColor:color];
}

static NSUInteger MGDialogsSignature(NSArray *dialogs) {
    NSUInteger h = (NSUInteger)dialogs.count * 2654435761u;
    for (MGDialogItem *d in dialogs) {
        h = (h * 31u) ^ (NSUInteger)d.peerId;
        h = (h * 31u) ^ (NSUInteger)d.topMsgId;
        h = (h * 31u) ^ (NSUInteger)d.date;
        h = (h * 31u) ^ (NSUInteger)d.unreadCount;
        h = (h * 31u) ^ (NSUInteger)d.folderId;
        h = (h * 31u) ^ (NSUInteger)d.avatarPhotoId;
        NSUInteger flags = (d.pinned ? 1u : 0u) | (d.muted ? 2u : 0u) | (d.verified ? 4u : 0u) |
                           (d.online ? 8u : 0u) | (d.lastOutgoing ? 16u : 0u);
        h = (h * 31u) ^ flags;
        if (d.title) h = (h * 31u) ^ [d.title hash];
        if (d.preview) h = (h * 31u) ^ [d.preview hash];
        if (d.formattedTime) h = (h * 31u) ^ [d.formattedTime hash];
        if (d.lastSenderName) h = (h * 31u) ^ [d.lastSenderName hash];
        NSString *draft = [[MGSession shared] draftForDialog:d];
        if (draft.length) h = (h * 31u) ^ [draft hash];
    }
    return h;
}

#pragma mark - MGChatListCell

@interface MGChatListCell : UITableViewCell {
    UIView *_highlightView;
    MGAvatarView *_avatarView;
    UILabel *_titleLabel;
    UIImageView *_verifiedBgView;
    UIImageView *_verifiedFgView;
    UIImageView *_mutedView;
    UIImageView *_statusCheckView;
    UILabel *_timeLabel;
    UILabel *_previewLabel;
    UIImageView *_unreadPillView;
    UILabel *_unreadBadge;
    UIImageView *_pinnedView;
    UIView *_sepView;
    CGFloat _timeTextW;
    CGFloat _titleTextW;
    CGFloat _badgeTextW;
    BOOL _fullWidthSeparator;
    BOOL _hasOutgoingCheck;
    BOOL _hasUnreadCount;
    BOOL _lastVerified;
    BOOL _lastMuted;
    BOOL _lastOutRead;
    BOOL _lastHasOutCheck;
    BOOL _lastPinnedIcon;
    BOOL _lastDark;
    BOOL _lastHadDraft;
    UIColor *_lastAccentColor;
}
- (void)configureWithDialog:(MGDialogItem *)item fullWidthSeparator:(BOOL)fullWidth;
@end

@implementation MGChatListCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.opaque = YES;
        self.contentView.opaque = YES;
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _highlightView = [[UIView alloc] initWithFrame:self.contentView.bounds];
        _highlightView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _highlightView.userInteractionEnabled = NO;
        _highlightView.alpha = 0.0f;
        [self.contentView addSubview:_highlightView];

        _avatarView = [[MGAvatarView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_avatarView];

        CGFloat titleSz = MGThemeListFontSize();
        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.opaque = NO;
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.font = MGChatListFont(titleSz, 0.30f, NO);
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_titleLabel];

        _verifiedBgView = [[UIImageView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_verifiedBgView];

        _verifiedFgView = [[UIImageView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_verifiedFgView];

        _mutedView = [[UIImageView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_mutedView];

        _statusCheckView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _statusCheckView.contentMode = UIViewContentModeScaleAspectFit;
        [self.contentView addSubview:_statusCheckView];

        _timeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _timeLabel.opaque = NO;
        _timeLabel.backgroundColor = [UIColor clearColor];
        _timeLabel.font = MGChatListFont(MAX(11.0f, titleSz - 2.0f), 0.0f, NO);
        _timeLabel.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:_timeLabel];

        _previewLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _previewLabel.opaque = NO;
        _previewLabel.backgroundColor = [UIColor clearColor];
        _previewLabel.font = MGChatListFont(MAX(12.0f, titleSz - 1.0f), 0.0f, NO);
        _previewLabel.numberOfLines = 2;
        _previewLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_previewLabel];

        _unreadPillView = [[UIImageView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_unreadPillView];

        _unreadBadge = [[UILabel alloc] initWithFrame:CGRectZero];
        _unreadBadge.backgroundColor = [UIColor clearColor];
        _unreadBadge.font = MGChatListFont(12.0f, 0.30f, YES);
        _unreadBadge.textColor = [UIColor whiteColor];
        _unreadBadge.textAlignment = NSTextAlignmentCenter;
        [_unreadPillView addSubview:_unreadBadge];

        _pinnedView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _pinnedView.contentMode = UIViewContentModeScaleAspectFit;
        [self.contentView addSubview:_pinnedView];

        _sepView = [[UIView alloc] initWithFrame:CGRectZero];
        _sepView.opaque = YES;
        [self.contentView addSubview:_sepView];
    }
    return self;
}

- (void)dealloc {
    [_highlightView release];
    [_avatarView release];
    [_titleLabel release];
    [_verifiedBgView release];
    [_verifiedFgView release];
    [_mutedView release];
    [_statusCheckView release];
    [_timeLabel release];
    [_previewLabel release];
    [_unreadPillView release];
    [_unreadBadge release];
    [_pinnedView release];
    [_sepView release];
    [_lastAccentColor release];
    [super dealloc];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [_highlightView.layer removeAllAnimations];
    _highlightView.alpha = 0.0f;
}

- (void)updateHighlightState:(BOOL)active animated:(BOOL)animated {
    if (active) {
        [_highlightView.layer removeAllAnimations];
        _highlightView.alpha = 1.0f;
    } else if (animated && !MGIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.28
                              delay:0.0
                            options:(UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState)
                         animations:^{
            _highlightView.alpha = 0.0f;
        } completion:nil];
    } else {
        [_highlightView.layer removeAllAnimations];
        _highlightView.alpha = 0.0f;
    }
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    [self updateHighlightState:(highlighted || self.selected) animated:animated];
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    [super setSelected:selected animated:animated];
    [self updateHighlightState:(selected || self.highlighted) animated:animated];
}

- (void)configureWithDialog:(MGDialogItem *)item fullWidthSeparator:(BOOL)fullWidth {
    MGTheme *th = [MGTheme current];
    BOOL isDark = th.isDark;
    UIColor *accent = th.accentColor;
    BOOL themeChanged = (_lastDark != isDark || !_lastAccentColor || ![_lastAccentColor isEqual:accent]);
    _fullWidthSeparator = fullWidth;

    UIColor *bgCol = item.pinned ? MGThemePinnedRowColor(th) : th.backgroundColor;
    UIColor *metaCol = MGThemeSecondaryMetaColor(th);
    UIColor *hlCol = th.highlightedBackgroundColor
        ? th.highlightedBackgroundColor
        : (isDark ? MGColorFromHex(0x313135, 1.0f) : MGColorFromHex(0xE5E5EA, 1.0f));

    if (self.backgroundColor != bgCol) self.backgroundColor = bgCol;
    if (self.contentView.backgroundColor != bgCol) self.contentView.backgroundColor = bgCol;
    if (_highlightView.backgroundColor != hlCol) _highlightView.backgroundColor = hlCol;

    CGFloat listFontSz = MGThemeListFontSize();
    if (self.contentView.bounds.size.width > 0.0f && self.contentView.bounds.size.width <= 320.0f) {
        listFontSz = MIN(listFontSz, 15.0f);
    }
    BOOL fontChanged = fabsf((float)(_titleLabel.font.pointSize - listFontSz)) > 0.1f;
    if (fontChanged) {
        _titleLabel.font = MGChatListFont(listFontSz, 0.30f, NO);
        _previewLabel.font = MGChatListFont(MAX(12.0f, listFontSz - 1.5f), 0.0f, NO);
        _timeLabel.font = MGChatListFont(MAX(11.0f, listFontSz - 2.5f), 0.0f, NO);
    }

    [_avatarView configureWithPeerId:item.peerId title:item.title online:item.online hasStory:NO];

    NSString *titleText = item.title ? item.title : @"";
    if (fontChanged || (_titleLabel.text != titleText && ![_titleLabel.text isEqualToString:titleText])) {
        _titleLabel.text = titleText;
        CGSize tsz = [titleText sizeWithFont:_titleLabel.font];
        _titleTextW = ceilf(tsz.width);
    }
    if (_titleLabel.textColor != th.primaryTextColor) _titleLabel.textColor = th.primaryTextColor;

    if (_verifiedBgView.hidden != !item.verified) _verifiedBgView.hidden = !item.verified;
    if (_verifiedFgView.hidden != !item.verified) _verifiedFgView.hidden = !item.verified;
    if (item.verified && (!_verifiedBgView.image || !_lastVerified || themeChanged)) {
        [MGIconCatalog applyIcon:MGIconVerifiedBg size:16.0f color:accent toImageView:_verifiedBgView];
        if (!_verifiedFgView.image) {
            [MGIconCatalog applyIcon:MGIconVerifiedFg size:16.0f color:[UIColor whiteColor] toImageView:_verifiedFgView];
        }
    }
    _lastVerified = item.verified;

    if (_mutedView.hidden != !item.muted) _mutedView.hidden = !item.muted;
    if (item.muted && (!_mutedView.image || !_lastMuted || _lastDark != isDark)) {
        [MGIconCatalog applyIcon:MGIconMuted size:14.0f color:metaCol toImageView:_mutedView];
    }
    _lastMuted = item.muted;

    _hasOutgoingCheck = (item.lastOutgoing && item.formattedTime.length > 0);
    if (_statusCheckView.hidden != !_hasOutgoingCheck) _statusCheckView.hidden = !_hasOutgoingCheck;
    BOOL outRead = NO;
    if (_hasOutgoingCheck) {
        SEL readSel = NSSelectorFromString(@"lastOutgoingRead");
        if ([item respondsToSelector:readSel]) {
            outRead = ((BOOL (*)(id, SEL))objc_msgSend)(item, readSel);
        } else {
            SEL roSel = NSSelectorFromString(@"readOutbox");
            if ([item respondsToSelector:roSel]) {
                outRead = ((BOOL (*)(id, SEL))objc_msgSend)(item, roSel);
            }
        }
        if (!_statusCheckView.image || !_lastHasOutCheck || _lastOutRead != outRead || themeChanged) {
            MGIconKind ckKind = outRead ? MGIconCheckDouble : MGIconCheckSingle;
            [MGIconCatalog applyIcon:ckKind size:15.0f color:accent toImageView:_statusCheckView];
        }
    }
    _lastHasOutCheck = _hasOutgoingCheck;
    _lastOutRead = outRead;

    NSString *timeText = item.formattedTime ? item.formattedTime : @"";
    if (fontChanged || (_timeLabel.text != timeText && ![_timeLabel.text isEqualToString:timeText])) {
        _timeLabel.text = timeText;
        CGSize sz = [timeText sizeWithFont:_timeLabel.font];
        _timeTextW = ceilf(sz.width);
    }
    if (_timeLabel.textColor != metaCol) _timeLabel.textColor = metaCol;

    NSString *draftText = [[MGSession shared] draftForDialog:item];
    if (draftText.length > 0) {
        BOOL ru = [[MGPlatform preferredLanguageCode] hasPrefix:@"ru"];
        NSString *prefix = ru ? @"Черновик: " : @"Draft: ";
        NSString *fullDraft = [prefix stringByAppendingString:draftText];
        if ([MGPlatform isAtLeastIOS:6 minor:0] &&
            [_previewLabel respondsToSelector:@selector(setAttributedText:)] &&
            &NSFontAttributeName != NULL &&
            &NSForegroundColorAttributeName != NULL) {
            if (fontChanged || !_lastHadDraft || themeChanged || ![_previewLabel.text isEqualToString:fullDraft]) {
                UIColor *draftCol = th.draftTextColor ? th.draftTextColor : MGColorFromHex(0xDD4B39, 1.0f);
                NSMutableAttributedString *attr = [[[NSMutableAttributedString alloc] initWithString:fullDraft] autorelease];
                [attr addAttribute:NSFontAttributeName value:_previewLabel.font range:NSMakeRange(0, fullDraft.length)];
                [attr addAttribute:NSForegroundColorAttributeName value:metaCol range:NSMakeRange(0, fullDraft.length)];
                [attr addAttribute:NSForegroundColorAttributeName value:draftCol range:NSMakeRange(0, prefix.length)];
                Class psCls = NSClassFromString(@"NSMutableParagraphStyle");
                if (psCls && &NSParagraphStyleAttributeName != NULL) {
                    NSMutableParagraphStyle *ps = [[[psCls alloc] init] autorelease];
                    ps.lineBreakMode = NSLineBreakByTruncatingTail;
                    ps.alignment = NSTextAlignmentLeft;
                    [attr addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, fullDraft.length)];
                }
                _previewLabel.attributedText = attr;
            }
        } else {
            if (_previewLabel.text != fullDraft && ![_previewLabel.text isEqualToString:fullDraft]) {
                _previewLabel.text = fullDraft;
            }
            if (_previewLabel.textColor != metaCol) _previewLabel.textColor = metaCol;
        }
        _lastHadDraft = YES;
    } else {
        NSString *previewText = item.preview.length ? item.preview : @"...";
        if (item.isGroupChat && item.preview.length > 0) {
            NSString *author = item.lastOutgoing ? MGLoc(@"Chats.You") : item.lastSenderName;
            if (author.length > 0) {
                previewText = [NSString stringWithFormat:@"%@: %@", author, item.preview];
            }
        }
        if ([_previewLabel respondsToSelector:@selector(attributedText)] &&
            [_previewLabel performSelector:@selector(attributedText)] != nil &&
            [_previewLabel respondsToSelector:@selector(setAttributedText:)]) {
            _previewLabel.attributedText = nil;
        }
        if (_previewLabel.text != previewText && ![_previewLabel.text isEqualToString:previewText]) {
            _previewLabel.text = previewText;
        }
        if (_previewLabel.textColor != metaCol) _previewLabel.textColor = metaCol;
        _lastHadDraft = NO;
    }

    BOOL showPinnedIcon = NO;
    if (item.unreadCount > 0 || item.unreadCount < 0) {
        if (_unreadPillView.hidden) _unreadPillView.hidden = NO;
        if (!_pinnedView.hidden) _pinnedView.hidden = YES;
        UIColor *pillCol = item.muted ? MGThemeMutedPillColor(th) : accent;
        UIImage *pillImg = MGCapsuleBadgeImage(pillCol);
        if (_unreadPillView.image != pillImg) _unreadPillView.image = pillImg;
        _unreadBadge.textColor = MGThemeBadgeTextColor(th, item.muted);
        if (item.unreadCount > 0) {
            _hasUnreadCount = YES;
            NSString *badgeText = MGFormatUnreadCount(item.unreadCount);
            if (_unreadBadge.text != badgeText && ![_unreadBadge.text isEqualToString:badgeText]) {
                _unreadBadge.text = badgeText;
                CGSize bsz = [badgeText sizeWithFont:_unreadBadge.font];
                _badgeTextW = ceilf(bsz.width);
            }
        } else {
            /* Marked unread dot with no numeric count */
            _hasUnreadCount = NO;
            _unreadBadge.text = @"";
            _badgeTextW = 0.0f;
        }
    } else {
        _hasUnreadCount = NO;
        if (!_unreadPillView.hidden) _unreadPillView.hidden = YES;
        showPinnedIcon = item.pinned;
        if (_pinnedView.hidden != !showPinnedIcon) _pinnedView.hidden = !showPinnedIcon;
        if (showPinnedIcon && (!_pinnedView.image || !_lastPinnedIcon || _lastDark != isDark)) {
            [MGIconCatalog applyIcon:MGIconPinned size:17.0f color:metaCol toImageView:_pinnedView];
        }
    }
    _lastPinnedIcon = showPinnedIcon;
    _lastDark = isDark;
    if (_lastAccentColor != accent) {
        [_lastAccentColor release];
        _lastAccentColor = [accent retain];
    }

    if (_sepView.backgroundColor != th.separatorColor) _sepView.backgroundColor = th.separatorColor;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    CGFloat side = MGChatListSideInset(w);
    CGFloat av = MGChatListAvatarSize(w);
    _avatarView.frame = CGRectMake(side, (h - av) * 0.5f, av, av);

    CGFloat leftX = MGChatListTextLeftInset(w);
    CGFloat rightPad = side;

    CGFloat timeW = (_timeTextW > 0.0f) ? MAX(32.0f, _timeTextW + 2.0f) : 0.0f;
    CGFloat topY = (h <= 62.0f) ? 7.0f : 9.0f;
    _timeLabel.frame = CGRectMake(w - rightPad - timeW, topY + 1.0f, timeW, 16.0f);

    CGFloat checkReserve = 0.0f;
    if (_hasOutgoingCheck && !_statusCheckView.hidden) {
        CGFloat ckW = 15.0f;
        _statusCheckView.frame = CGRectMake(w - rightPad - timeW - ckW - 3.0f, topY + 2.0f, ckW, 15.0f);
        checkReserve = ckW + 5.0f;
    }

    CGFloat badgeReserve = (!_verifiedBgView.hidden ? 18.0f : 0.0f) + (!_mutedView.hidden ? 16.0f : 0.0f);
    CGFloat maxTitleW = MAX(40.0f, w - leftX - timeW - checkReserve - rightPad - badgeReserve - 8.0f);
    CGFloat titleW = MIN(_titleTextW + 2.0f, maxTitleW);
    _titleLabel.frame = CGRectMake(leftX, topY, titleW, 19.0f);

    CGFloat badgeX = leftX + titleW + 4.0f;
    if (!_verifiedBgView.hidden) {
        _verifiedBgView.frame = CGRectMake(badgeX, topY + 2.0f, 15.0f, 15.0f);
        _verifiedFgView.frame = _verifiedBgView.frame;
        badgeX += 18.0f;
    }
    if (!_mutedView.hidden) {
        _mutedView.frame = CGRectMake(badgeX, topY + 3.0f, 13.0f, 13.0f);
    }

    CGFloat rightAccessoryW = 0.0f;
    CGFloat previewY = topY + 20.0f;
    if (!_unreadPillView.hidden) {
        CGFloat bw = _hasUnreadCount ? MAX(kMGChatListUnreadHeight, _badgeTextW + 9.0f) : kMGChatListUnreadHeight;
        CGFloat by = previewY + ((h <= 62.0f) ? 4.0f : 7.0f);
        _unreadPillView.frame = CGRectMake(w - rightPad - bw, by, bw, kMGChatListUnreadHeight);
        _unreadBadge.frame = _unreadPillView.bounds;
        rightAccessoryW = bw + 6.0f;
    } else if (!_pinnedView.hidden) {
        CGFloat by = previewY + ((h <= 62.0f) ? 5.0f : 8.0f);
        _pinnedView.frame = CGRectMake(w - rightPad - 16.0f, by, 16.0f, 16.0f);
        rightAccessoryW = 22.0f;
    }

    CGFloat previewH = MAX(17.0f, h - previewY - 6.0f);
    _previewLabel.frame = CGRectMake(leftX, previewY, MAX(40.0f, w - leftX - rightPad - rightAccessoryW), MIN((h <= 62.0f) ? 24.0f : 36.0f, previewH));

    CGFloat px = 1.0f / [UIScreen mainScreen].scale;
    if (_fullWidthSeparator) {
        _sepView.frame = CGRectMake(0.0f, h - px, w, px);
    } else {
        _sepView.frame = CGRectMake(leftX, h - px, MAX(0.0f, w - leftX - rightPad), px);
    }
}

@end

#pragma mark - MGArchiveRowCell

@interface MGArchiveRowCell : UITableViewCell {
    UIView *_highlightView;
    UIImageView *_badgeView;
    UILabel *_titleLabel;
    UILabel *_previewLabel;
    UIImageView *_unreadPillView;
    UILabel *_unreadBadge;
    UIView *_sepView;
    CGFloat _badgeTextW;
    CGFloat _lastBadgeDiameter;
    BOOL _lastPinned;
    BOOL _lastDark;
}
- (void)configureWithPreview:(NSString *)preview unreadCount:(NSInteger)unreadCount hasUnmutedUnread:(BOOL)hasUnmutedUnread pinned:(BOOL)pinned;
@end

@implementation MGArchiveRowCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.opaque = YES;
        self.contentView.opaque = YES;
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _highlightView = [[UIView alloc] initWithFrame:self.contentView.bounds];
        _highlightView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _highlightView.userInteractionEnabled = NO;
        _highlightView.alpha = 0.0f;
        [self.contentView addSubview:_highlightView];

        _badgeView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _badgeView.backgroundColor = [UIColor clearColor];
        _badgeView.contentMode = UIViewContentModeScaleAspectFit;
        [self.contentView addSubview:_badgeView];

        CGFloat titleSz = MGThemeListFontSize();
        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.opaque = NO;
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.font = MGChatListFont(titleSz, 0.30f, NO);
        [self.contentView addSubview:_titleLabel];

        _previewLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _previewLabel.opaque = NO;
        _previewLabel.backgroundColor = [UIColor clearColor];
        _previewLabel.font = MGChatListFont(MAX(12.0f, titleSz - 1.0f), 0.0f, NO);
        _previewLabel.numberOfLines = 2;
        _previewLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_previewLabel];

        _unreadPillView = [[UIImageView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_unreadPillView];

        _unreadBadge = [[UILabel alloc] initWithFrame:CGRectZero];
        _unreadBadge.backgroundColor = [UIColor clearColor];
        _unreadBadge.font = MGChatListFont(12.0f, 0.30f, YES);
        _unreadBadge.textColor = [UIColor whiteColor];
        _unreadBadge.textAlignment = NSTextAlignmentCenter;
        [_unreadPillView addSubview:_unreadBadge];

        _sepView = [[UIView alloc] initWithFrame:CGRectZero];
        _sepView.opaque = YES;
        [self.contentView addSubview:_sepView];
    }
    return self;
}

- (void)dealloc {
    [_highlightView release];
    [_badgeView release];
    [_titleLabel release];
    [_previewLabel release];
    [_unreadPillView release];
    [_unreadBadge release];
    [_sepView release];
    [super dealloc];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [_highlightView.layer removeAllAnimations];
    _highlightView.alpha = 0.0f;
}

- (void)updateHighlightState:(BOOL)active animated:(BOOL)animated {
    if (active) {
        [_highlightView.layer removeAllAnimations];
        _highlightView.alpha = 1.0f;
    } else if (animated && !MGIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.28
                              delay:0.0
                            options:(UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState)
                         animations:^{
            _highlightView.alpha = 0.0f;
        } completion:nil];
    } else {
        [_highlightView.layer removeAllAnimations];
        _highlightView.alpha = 0.0f;
    }
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    [self updateHighlightState:(highlighted || self.selected) animated:animated];
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    [super setSelected:selected animated:animated];
    [self updateHighlightState:(selected || self.highlighted) animated:animated];
}

- (void)configureWithPreview:(NSString *)preview unreadCount:(NSInteger)unreadCount hasUnmutedUnread:(BOOL)hasUnmutedUnread pinned:(BOOL)pinned {
    MGTheme *th = [MGTheme current];
    UIColor *bgCol = th.backgroundColor;
    UIColor *metaCol = MGThemeSecondaryMetaColor(th);
    UIColor *hlCol = th.highlightedBackgroundColor
        ? th.highlightedBackgroundColor
        : (th.isDark ? MGColorFromHex(0x313135, 1.0f) : MGColorFromHex(0xE5E5EA, 1.0f));

    if (self.backgroundColor != bgCol) self.backgroundColor = bgCol;
    if (self.contentView.backgroundColor != bgCol) self.contentView.backgroundColor = bgCol;
    if (_highlightView.backgroundColor != hlCol) _highlightView.backgroundColor = hlCol;

    CGFloat listFontSz = MGThemeListFontSize();
    if (fabsf((float)(_titleLabel.font.pointSize - listFontSz)) > 0.1f) {
        _titleLabel.font = MGChatListFont(listFontSz, 0.30f, NO);
        _previewLabel.font = MGChatListFont(MAX(12.0f, listFontSz - 1.0f), 0.0f, NO);
    }

    NSString *titleTxt = MGLoc(@"Chats.ArchivedTitle");
    if (_titleLabel.text != titleTxt && ![_titleLabel.text isEqualToString:titleTxt]) {
        _titleLabel.text = titleTxt;
    }
    if (_titleLabel.textColor != th.primaryTextColor) _titleLabel.textColor = th.primaryTextColor;

    NSString *prevTxt = preview.length ? preview : MGLoc(@"Chats.ArchivedEmpty");
    if (_previewLabel.text != prevTxt && ![_previewLabel.text isEqualToString:prevTxt]) {
        _previewLabel.text = prevTxt;
    }
    if (_previewLabel.textColor != metaCol) _previewLabel.textColor = metaCol;

    if (unreadCount > 0) {
        if (_unreadPillView.hidden) _unreadPillView.hidden = NO;
        BOOL muted = !hasUnmutedUnread;
        UIColor *pillCol = muted ? MGThemeMutedPillColor(th) : th.accentColor;
        UIImage *pillImg = MGCapsuleBadgeImage(pillCol);
        if (_unreadPillView.image != pillImg) _unreadPillView.image = pillImg;
        _unreadBadge.textColor = MGThemeBadgeTextColor(th, muted);
        NSString *badgeText = MGFormatUnreadCount(unreadCount);
        if (_unreadBadge.text != badgeText && ![_unreadBadge.text isEqualToString:badgeText]) {
            _unreadBadge.text = badgeText;
            CGSize bsz = [badgeText sizeWithFont:_unreadBadge.font];
            _badgeTextW = ceilf(bsz.width);
        }
    } else {
        if (!_unreadPillView.hidden) _unreadPillView.hidden = YES;
        _unreadBadge.text = @"";
        _badgeTextW = 0.0f;
    }

    if (_lastPinned != pinned || _lastDark != th.isDark) {
        _lastPinned = pinned;
        _lastDark = th.isDark;
        _lastBadgeDiameter = 0.0f;
    }
    if (_sepView.backgroundColor != th.separatorColor) _sepView.backgroundColor = th.separatorColor;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    CGFloat side = MGChatListSideInset(w);
    CGFloat av = MGChatListAvatarSize(w);
    _badgeView.frame = CGRectMake(side, (h - av) * 0.5f, av, av);

    if (fabsf((float)(_lastBadgeDiameter - av)) > 0.5f || !_badgeView.image) {
        _lastBadgeDiameter = av;
        _badgeView.image = [MGBubbleCache archiveAvatarImagePinned:_lastPinned diameter:av];
    }

    CGFloat leftX = MGChatListTextLeftInset(w);
    CGFloat rightPad = side;
    CGFloat topY = (h <= 62.0f) ? 7.0f : 9.0f;
    _titleLabel.frame = CGRectMake(leftX, topY, MAX(40.0f, w - leftX - rightPad), 19.0f);

    CGFloat rightAccessoryW = 0.0f;
    CGFloat previewY = topY + 20.0f;
    if (!_unreadPillView.hidden) {
        CGFloat bw = MAX(kMGChatListUnreadHeight, _badgeTextW + 9.0f);
        _unreadPillView.frame = CGRectMake(w - rightPad - bw, previewY + ((h <= 62.0f) ? 4.0f : 7.0f), bw, kMGChatListUnreadHeight);
        _unreadBadge.frame = _unreadPillView.bounds;
        rightAccessoryW = bw + 6.0f;
    }

    CGFloat previewH = MAX(17.0f, h - previewY - 6.0f);
    _previewLabel.frame = CGRectMake(leftX, previewY, MAX(40.0f, w - leftX - rightPad - rightAccessoryW), MIN((h <= 62.0f) ? 24.0f : 36.0f, previewH));

    /* Always full-width separator below Archive row */
    CGFloat px = 1.0f / [UIScreen mainScreen].scale;
    _sepView.frame = CGRectMake(0.0f, h - px, w, px);
}

@end

#pragma mark - MGChatListViewController

typedef enum MGChatListActionSheetTag {
    MGActionSheetTagLongPress = 9301,
    MGActionSheetTagConfirmDelete = 9302
} MGChatListActionSheetTag;

typedef enum MGSearchFilterTab {
    MGSearchFilterChats = 0,
    MGSearchFilterGlobal = 1,
    MGSearchFilterMessages = 2
} MGSearchFilterTab;

@interface MGChatListViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UIActionSheetDelegate> {
    UITableView *_tableView;
    UIView *_tableHeader;
    MGLiquidGlassView *_searchPill;
    UIImageView *_searchLoupe;
    UITextField *_searchField;
    UIButton *_searchCancelBtn;

    /* Pinned Glass Capsule Folders Bar (OUTSIDE tableHeaderView) */
    MGLiquidGlassView *_foldersCapsule;
    UIScrollView *_foldersScroll;
    UIView *_foldersLensView;
    NSMutableArray *_folderTabButtons;

    /* Pinned Search Filter Capsule Bar (visible when searching) */
    MGLiquidGlassView *_searchFilterCapsule;
    UIView *_searchFilterLensView;
    NSMutableArray *_searchFilterButtons;
    NSInteger _searchFilterTab;

    /* Floating Top Bar */
    MGLiquidGlassView *_editPill;
    UIButton *_editButton;
    MGLiquidGlassView *_headerGlass;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    MGLiquidGlassView *_composePill;
    UIButton *_composeButton;
    MGLiquidGlassView *_searchTriggerPill;
    UIButton *_searchTriggerButton;
    MGMusicMiniBar *_musicMiniBar;
    UIView *_topBarBg;
    UIView *_topBarDivider;

    /* Centered empty state */
    UIView *_emptyView;
    UIImageView *_emptyIconView;
    UILabel *_emptyTitleLabel;
    UILabel *_emptySubtitleLabel;
    MGIconKind _emptyIconKind;
    UIColor *_emptyIconColor;
    BOOL _emptyIconReady;

    id _refreshControl;
    BOOL _topBarDividerVisible;

    NSArray *_allDialogs;
    NSArray *_filteredDialogs;
    NSArray *_archivedDialogs;
    NSArray *_serverFolders;
    NSInteger _selectedFolder;
    BOOL _searchBarVisible;
    BOOL _searchCollapsedInitialized;
    BOOL _archiveMode;
    BOOL _isUpdatingDialogs;
    BOOL _isEditingList;
    MGDialogItem *_actionDialog;
    NSArray *_actionSheetKeys;

    BOOL _isSearching;
    NSArray *_searchLocalPeers;
    NSArray *_searchGlobalPeers;
    NSArray *_searchMessageHits;
    NSUInteger _searchSeq;
    BOOL _searchInFlight;
    BOOL _needsReloadOnAppear;
    BOOL _needsReloadAfterScroll;
    BOOL _needsReapplyLens;
    BOOL _hasLoadedTable;
    NSUInteger _lastFilteredSig;
    NSUInteger _lastArchivedSig;
    BOOL _lastShowsArchive;
    BOOL _lastArchiveMode;
    NSInteger _lastAppliedFolder;
    BOOL _lastTableThemeDark;
    CGFloat _lastPopulatedFoldersHeight;
    BOOL _lastLayoutHasMusic;
    BOOL _lastLayoutShowFolders;
    BOOL _lastLayoutShowSearchFilter;
    BOOL _barsOrderedOnce;
}
@end

@implementation MGChatListViewController

- (id)init {
    return [self initWithArchiveMode:NO];
}

- (id)initWithArchiveMode:(BOOL)archiveMode {
    self = [super init];
    if (self) {
        _archiveMode = archiveMode;
        _searchFilterTab = MGSearchFilterChats;
        _folderTabButtons = [[NSMutableArray alloc] init];
        _searchFilterButtons = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_tableView release];
    [_tableHeader release];
    [_searchPill release];
    [_searchLoupe release];
    [_searchField release];
    [_searchCancelBtn release];
    [_foldersCapsule release];
    [_foldersScroll release];
    [_foldersLensView release];
    [_folderTabButtons release];
    [_searchFilterCapsule release];
    [_searchFilterLensView release];
    [_searchFilterButtons release];
    [_editPill release];
    [_editButton release];
    [_headerGlass release];
    [_titleLabel release];
    [_subtitleLabel release];
    [_composePill release];
    [_composeButton release];
    [_searchTriggerPill release];
    [_searchTriggerButton release];
    [_musicMiniBar release];
    [_topBarBg release];
    [_topBarDivider release];
    [_emptyView release];
    [_emptyIconView release];
    [_emptyTitleLabel release];
    [_emptySubtitleLabel release];
    [_emptyIconColor release];
    [_refreshControl release];
    [_allDialogs release];
    [_filteredDialogs release];
    [_archivedDialogs release];
    [_serverFolders release];
    [_actionDialog release];
    [_actionSheetKeys release];
    [_searchLocalPeers release];
    [_searchGlobalPeers release];
    [_searchMessageHits release];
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
    MGChatListEnableFullScreenLayout(self);
    MGTheme *th = [MGTheme current];
    self.view.backgroundColor = th.backgroundColor;

    _tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.backgroundColor = [UIColor clearColor];
    _tableView.alwaysBounceVertical = YES;
    [MGPlatform disableAutomaticInsetsForScrollView:_tableView inViewController:self];
    [self.view addSubview:_tableView];

    /* Pull-to-refresh removed (dialog updates arrive automatically via MTProto updates & sync) */

    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onChatListLongPress:)];
    lp.minimumPressDuration = 0.45;
    [_tableView addGestureRecognizer:lp];
    [lp release];

    [self buildEmptyState];
    [self buildTableHeader];
    [self buildPinnedFoldersBar];
    [self buildSearchFilterBar];
    [self buildFloatingTopBar];

    _musicMiniBar = [[MGMusicMiniBar alloc] initWithFrame:CGRectZero];
    _musicMiniBar.hidden = ![[MGMusicPlayer shared] isActive];
    [self.view addSubview:_musicMiniBar];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadData) name:MGSessionDialogsDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateSubtitle) name:MGSessionVersionGateDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applyTheme) name:MGThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onMusicPlayerChanged) name:MGMusicPlayerDidChangeNotification object:nil];

    if (!_archiveMode) {
        _serverFolders = [[[MGSession shared] cachedDialogFilters] retain];
    }
    [self reloadData];

    _isUpdatingDialogs = YES;
    [self updateSubtitle];
    [[MGSession shared] syncDialogsWithCompletion:^(NSString *error) {
        (void)error;
        _isUpdatingDialogs = NO;
        [self updateSubtitle];
    }];

    if (_archiveMode) return;
    [[MGSession shared] syncDialogFiltersWithCompletion:^(NSArray *filters, NSString *error) {
        (void)error;
        NSInteger prevFolder = _selectedFolder;
        [_serverFolders release];
        _serverFolders = filters ? [filters copy] : nil;
        if (_selectedFolder != 0) {
            BOOL stillThere = NO;
            for (NSDictionary *f in _serverFolders) {
                if ([[f objectForKey:@"id"] integerValue] == _selectedFolder) { stillThere = YES; break; }
            }
            if (!stillThere) _selectedFolder = 0;
        }
        [self populateFoldersAnimated:NO];
        if (prevFolder != 0 || _selectedFolder != 0) {
            [self applyFilter];
        } else {
            [self layoutFloatingBars];
        }
    }];
}

- (void)buildEmptyState {
    MGTheme *th = [MGTheme current];
    _emptyView = [[UIView alloc] initWithFrame:CGRectZero];
    _emptyView.backgroundColor = [UIColor clearColor];
    _emptyView.userInteractionEnabled = NO;
    _emptyView.hidden = YES;
    [self.view insertSubview:_emptyView aboveSubview:_tableView];

    _emptyIconView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _emptyIconView.contentMode = UIViewContentModeScaleAspectFit;
    _emptyIconView.backgroundColor = [UIColor clearColor];
    [_emptyView addSubview:_emptyIconView];

    _emptyTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _emptyTitleLabel.backgroundColor = [UIColor clearColor];
    _emptyTitleLabel.textAlignment = NSTextAlignmentCenter;
    _emptyTitleLabel.font = MGChatListFont(17.0f, 0.32f, NO);
    _emptyTitleLabel.textColor = th.primaryTextColor;
    _emptyTitleLabel.numberOfLines = 1;
    _emptyTitleLabel.adjustsFontSizeToFitWidth = YES;
    _emptyTitleLabel.minimumFontSize = 13.0f;
    [_emptyView addSubview:_emptyTitleLabel];

    _emptySubtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _emptySubtitleLabel.backgroundColor = [UIColor clearColor];
    _emptySubtitleLabel.textAlignment = NSTextAlignmentCenter;
    _emptySubtitleLabel.font = MGChatListFont(14.0f, 0.0f, NO);
    _emptySubtitleLabel.textColor = MGThemeSecondaryMetaColor(th);
    _emptySubtitleLabel.numberOfLines = 2;
    _emptySubtitleLabel.lineBreakMode = NSLineBreakByWordWrapping;
    [_emptyView addSubview:_emptySubtitleLabel];
}

- (void)buildTableHeader {
    MGTheme *th = [MGTheme current];
    CGFloat w = self.view.bounds.size.width;
    CGFloat scrollH = MGChatListSearchScrollHeight(w);
    CGFloat pillH = MGChatListSearchPillHeight(w);
    _tableHeader = [[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, scrollH)];
    _tableHeader.backgroundColor = [UIColor clearColor];

    _searchPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _searchPill.pillShape = YES;
    _searchPill.cornerRadius = pillH * 0.5f;
    _searchPill.highContrastTint = NO;
    _searchPill.showsShadow = YES;
    _searchPill.backgroundColor = [UIColor clearColor];
    [_tableHeader addSubview:_searchPill];

    _searchLoupe = [[UIImageView alloc] initWithFrame:CGRectZero];
    _searchLoupe.contentMode = UIViewContentModeScaleAspectFit;
    [MGIconCatalog applyIcon:MGIconSearch size:18.0f color:MGThemeSecondaryMetaColor(th) toImageView:_searchLoupe];
    [_searchPill.contentView addSubview:_searchLoupe];

    _searchField = [[UITextField alloc] initWithFrame:CGRectZero];
    _searchField.placeholder = MGLoc(@"Chats.SearchPlaceholder");
    _searchField.font = MGChatListFont(17.0f, 0.0f, NO);
    _searchField.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _searchField.textColor = th.primaryTextColor;
    _searchField.backgroundColor = [UIColor clearColor];
    _searchField.borderStyle = UITextBorderStyleNone;
    _searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _searchField.returnKeyType = UIReturnKeySearch;
    _searchField.autocorrectionType = UITextAutocorrectionTypeNo;
    _searchField.adjustsFontSizeToFitWidth = YES;
    _searchField.minimumFontSize = 13.0f;
    _searchField.delegate = self;
    [_searchField addTarget:self action:@selector(onSearchChanged) forControlEvents:UIControlEventEditingChanged];
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_searchField];
    [_searchPill.contentView addSubview:_searchField];

    _searchCancelBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_searchCancelBtn setTitle:MGLoc(@"Common.Cancel") forState:UIControlStateNormal];
    [_searchCancelBtn setTitleColor:th.accentColor forState:UIControlStateNormal];
    _searchCancelBtn.titleLabel.font = MGChatListFont(16.0f, 0.23f, NO);
    _searchCancelBtn.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _searchCancelBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _searchCancelBtn.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _searchCancelBtn.hidden = YES;
    [_searchCancelBtn addTarget:self action:@selector(onSearchCancelTap) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_searchCancelBtn targetView:nil];
    [_tableHeader addSubview:_searchCancelBtn];

    _tableView.tableHeaderView = _tableHeader;
}

- (void)buildPinnedFoldersBar {
    MGTheme *th = [MGTheme current];
    CGFloat foldersH = MGChatListFoldersHeight(self.view.bounds.size.width);
    _foldersCapsule = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _foldersCapsule.pillShape = YES;
    _foldersCapsule.cornerRadius = foldersH * 0.5f;
    _foldersCapsule.highContrastTint = NO;
    _foldersCapsule.showsShadow = YES;
    _foldersCapsule.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_foldersCapsule];

    _foldersScroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
    _foldersScroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _foldersScroll.showsHorizontalScrollIndicator = NO;
    _foldersScroll.backgroundColor = [UIColor clearColor];
    _foldersScroll.clipsToBounds = YES;
    _foldersScroll.layer.cornerRadius = foldersH * 0.5f;
    _foldersScroll.layer.masksToBounds = YES;
    [_foldersCapsule.contentView addSubview:_foldersScroll];

    _foldersLensView = [[UIView alloc] initWithFrame:CGRectZero];
    _foldersLensView.layer.cornerRadius = (foldersH - kMGChatListLensInset * 2.0f) * 0.5f;
    _foldersLensView.userInteractionEnabled = NO;
    [_foldersScroll addSubview:_foldersLensView];
    [self applyLensStyleToView:_foldersLensView];

    UIView *foldersSep = [[UIView alloc] initWithFrame:CGRectZero];
    foldersSep.tag = 9961;
    foldersSep.backgroundColor = th.separatorColor;
    foldersSep.userInteractionEnabled = NO;
    foldersSep.hidden = YES;
    [_foldersCapsule.contentView addSubview:foldersSep];
    [foldersSep release];
}

- (void)buildSearchFilterBar {
    CGFloat foldersH = MGChatListFoldersHeight(self.view.bounds.size.width);
    _searchFilterCapsule = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _searchFilterCapsule.pillShape = YES;
    _searchFilterCapsule.cornerRadius = foldersH * 0.5f;
    _searchFilterCapsule.highContrastTint = NO;
    _searchFilterCapsule.showsShadow = YES;
    _searchFilterCapsule.hidden = YES;
    [self.view addSubview:_searchFilterCapsule];

    _searchFilterLensView = [[UIView alloc] initWithFrame:CGRectZero];
    _searchFilterLensView.layer.cornerRadius = (foldersH - kMGChatListLensInset * 2.0f) * 0.5f;
    _searchFilterLensView.userInteractionEnabled = NO;
    [_searchFilterCapsule.contentView addSubview:_searchFilterLensView];
    [self applyLensStyleToView:_searchFilterLensView];

    NSArray *titles = [NSArray arrayWithObjects:
                       MGLocOr(@"Search.TabChats", @"Chats"),
                       MGLocOr(@"Search.TabGlobal", @"Global"),
                       MGLocOr(@"Search.TabMessages", @"Messages"),
                       nil];
    for (NSInteger i = 0; i < (NSInteger)titles.count; ++i) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.tag = i;
        [btn setTitle:[titles objectAtIndex:(NSUInteger)i] forState:UIControlStateNormal];
        btn.titleLabel.font = MGChatListFont(15.0f, 0.23f, NO);
        btn.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        btn.titleLabel.adjustsFontSizeToFitWidth = YES;
        btn.titleLabel.minimumFontSize = 12.0f;
        btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
        [btn addTarget:self action:@selector(onSelectSearchFilter:) forControlEvents:UIControlEventTouchUpInside];
        [_searchFilterCapsule.contentView addSubview:btn];
        [_searchFilterButtons addObject:btn];
    }
    [self updateSearchFilterColors];
}

- (void)applyLensStyleToView:(UIView *)lens {
    if (!lens) return;
    MGTheme *th = [MGTheme current];
    lens.layer.shadowOpacity = 0.0f;
    lens.layer.shadowRadius = 0.0f;
    if (lens == _foldersLensView) {
        CGFloat viewW = self.view.bounds.size.width;
        if (viewW <= 0.0f) viewW = [UIScreen mainScreen].bounds.size.width;
        CGFloat barH = MGChatListFoldersHeight(viewW);
        lens.layer.borderWidth = 0.0f;
        lens.layer.cornerRadius = (barH - kMGChatListLensInset * 2.0f) * 0.5f;
        lens.backgroundColor = th.isDark
            ? [UIColor colorWithWhite:1.0f alpha:0.14f]
            : [UIColor colorWithWhite:0.0f alpha:0.07f];
        return;
    }
    lens.layer.borderWidth = 0.5f;
    if (th.isDark) {
        lens.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.13f];
        lens.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.10f].CGColor;
    } else {
        lens.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.08f];
        lens.layer.borderColor = [UIColor colorWithWhite:0.0f alpha:0.05f].CGColor;
    }
}

- (void)buildFloatingTopBar {
    MGTheme *th = [MGTheme current];

    _topBarBg = [[UIView alloc] initWithFrame:CGRectZero];
    _topBarBg.userInteractionEnabled = NO;
    _topBarBg.backgroundColor = [UIColor clearColor];
    _topBarBg.hidden = YES;
    [self.view addSubview:_topBarBg];

    _topBarDivider = [[UIView alloc] initWithFrame:CGRectZero];
    _topBarDivider.userInteractionEnabled = NO;
    _topBarDivider.backgroundColor = th.separatorColor;
    _topBarDivider.alpha = 0.0f;
    _topBarDivider.hidden = YES;
    [_topBarBg addSubview:_topBarDivider];

    _editPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _editPill.pillShape = YES;
    _editPill.highContrastTint = NO;
    [self.view addSubview:_editPill];

    _editButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _editButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_editButton setTitle:MGLoc(@"Common.Edit") forState:UIControlStateNormal];
    [_editButton setTitleColor:th.accentColor forState:UIControlStateNormal];
    _editButton.titleLabel.font = MGChatListFont(17.0f, 0.0f, NO);
    _editButton.titleLabel.textAlignment = NSTextAlignmentCenter;
    _editButton.titleLabel.lineBreakMode = NSLineBreakByClipping;
    _editButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _editButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _editButton.accessibilityLabel = MGLoc(@"Common.Edit");
    [_editButton addTarget:self action:@selector(onEditTap) forControlEvents:UIControlEventTouchUpInside];
    [_editPill.contentView addSubview:_editButton];
    [MGAnimation attachPressBounceToButton:_editButton targetView:_editPill];

    _headerGlass = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _headerGlass.pillShape = YES;
    _headerGlass.highContrastTint = NO;
    [self.view addSubview:_headerGlass];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.text = _archiveMode ? MGLoc(@"Chats.ArchivedTitle") : MGLocOr(@"Tab.Chats", @"Chats");
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.font = MGChatListFont(16.0f, 0.32f, NO);
    _titleLabel.textColor = th.primaryTextColor;
    _titleLabel.backgroundColor = [UIColor clearColor];
    _titleLabel.adjustsFontSizeToFitWidth = YES;
    _titleLabel.minimumFontSize = 12.0f;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_headerGlass.contentView addSubview:_titleLabel];

    _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _subtitleLabel.text = MGLoc(@"Chats.Connected");
    _subtitleLabel.textAlignment = NSTextAlignmentCenter;
    _subtitleLabel.font = MGChatListFont(11.0f, 0.0f, NO);
    _subtitleLabel.textColor = MGThemeSecondaryMetaColor(th);
    _subtitleLabel.backgroundColor = [UIColor clearColor];
    _subtitleLabel.adjustsFontSizeToFitWidth = YES;
    _subtitleLabel.minimumFontSize = 9.0f;
    _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_headerGlass.contentView addSubview:_subtitleLabel];

    _composePill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _composePill.pillShape = YES;
    _composePill.highContrastTint = NO;
    [self.view addSubview:_composePill];

    _composeButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _composeButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _composeButton.titleLabel.text = nil;
    _composeButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _composeButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _composeButton.accessibilityLabel = MGLocOr(@"Compose.NewMessage", @"New Message");
    [MGIconCatalog applyIcon:MGIconCompose size:20.0f color:th.accentColor toButton:_composeButton];
    [_composeButton addTarget:self action:@selector(onComposeTap) forControlEvents:UIControlEventTouchUpInside];
    [_composePill.contentView addSubview:_composeButton];
    [MGAnimation attachPressBounceToButton:_composeButton targetView:_composePill];

    _searchTriggerPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _searchTriggerPill.pillShape = YES;
    _searchTriggerPill.highContrastTint = NO;
    [self.view addSubview:_searchTriggerPill];

    _searchTriggerButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _searchTriggerButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _searchTriggerButton.titleLabel.text = nil;
    _searchTriggerButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _searchTriggerButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _searchTriggerButton.accessibilityLabel = MGLoc(@"Chats.SearchPlaceholder");
    [MGIconCatalog applyIcon:MGIconSearch size:19.0f color:th.accentColor toButton:_searchTriggerButton];
    [_searchTriggerButton addTarget:self action:@selector(onSearchTriggerTap) forControlEvents:UIControlEventTouchUpInside];
    [_searchTriggerPill.contentView addSubview:_searchTriggerButton];
    [MGAnimation attachPressBounceToButton:_searchTriggerButton targetView:_searchTriggerPill];

    if (_archiveMode) {
        [_editButton setTitle:nil forState:UIControlStateNormal];
        _editButton.accessibilityLabel = MGLocOr(@"Common.Back", @"Back");
        [MGIconCatalog applyIcon:MGIconBack size:20.0f color:th.accentColor toButton:_editButton];
        _composePill.hidden = YES;
    }
    [self updateSubtitle];
}

- (void)updateSubtitle {
    if (_archiveMode) {
        _subtitleLabel.text = [NSString stringWithFormat:@"%lu", (unsigned long)_archivedDialogs.count];
        _subtitleLabel.hidden = (_archivedDialogs.count == 0);
    } else if (_isUpdatingDialogs) {
        _subtitleLabel.text = MGLocOr(@"Chats.Updating", @"Updating...");
        _subtitleLabel.hidden = NO;
    } else {
        NSString *status = nil;
        SEL statusSel = NSSelectorFromString(@"connectionStatusText");
        if ([[MGSession shared] respondsToSelector:statusSel]) {
            status = ((NSString *(*)(id, SEL))objc_msgSend)([MGSession shared], statusSel);
        }
        if (status.length > 0) {
            _subtitleLabel.text = status;
            _subtitleLabel.hidden = NO;
        } else {
            _subtitleLabel.text = MGLoc(@"Chats.Connected");
            _subtitleLabel.hidden = NO;
        }
    }
    [self layoutHeaderTitleLabels];
}

- (void)layoutHeaderTitleLabels {
    CGRect hb = _headerGlass.contentView.bounds;
    if (hb.size.width <= 0.0f || hb.size.height <= 0.0f) {
        hb = _headerGlass.bounds;
    }
    if (hb.size.width <= 0.0f || hb.size.height <= 0.0f) return;
    if (_subtitleLabel.hidden) {
        _titleLabel.frame = CGRectMake(6.0f, 0.0f, hb.size.width - 12.0f, hb.size.height);
    } else if (hb.size.height <= 41.0f) {
        _titleLabel.frame = CGRectMake(6.0f, 3.0f, hb.size.width - 12.0f, 19.0f);
        _subtitleLabel.frame = CGRectMake(6.0f, 21.0f, hb.size.width - 12.0f, 13.0f);
    } else {
        _titleLabel.frame = CGRectMake(6.0f, 4.0f, hb.size.width - 12.0f, 20.0f);
        _subtitleLabel.frame = CGRectMake(6.0f, 23.0f, hb.size.width - 12.0f, 14.0f);
    }
}

#pragma mark - Folders Logic & Glass Capsule Bar

- (BOOL)foldersBarVisible {
    return (!_archiveMode && !_isSearching && !_searchBarVisible && _serverFolders.count > 0);
}

- (BOOL)searchFilterBarVisible {
    return (_isSearching || (_searchBarVisible && [_searchField isFirstResponder]));
}

- (BOOL)dialog:(MGDialogItem *)d matchesFolderDict:(NSDictionary *)activeFilterDict {
    if (!d || d.folderId == 1) return NO;
    if (!activeFilterDict) return YES;

    NSArray *inc = [activeFilterDict objectForKey:@"include"];
    NSArray *exc = [activeFilterDict objectForKey:@"exclude"];
    BOOL contactsFlag = [[activeFilterDict objectForKey:@"contacts"] boolValue];
    BOOL nonContactsFlag = [[activeFilterDict objectForKey:@"non_contacts"] boolValue];
    BOOL groupsFlag = [[activeFilterDict objectForKey:@"groups"] boolValue];
    BOOL broadcastsFlag = [[activeFilterDict objectForKey:@"broadcasts"] boolValue];
    BOOL botsFlag = [[activeFilterDict objectForKey:@"bots"] boolValue];
    BOOL excMuted = [[activeFilterDict objectForKey:@"exclude_muted"] boolValue];
    BOOL excRead = [[activeFilterDict objectForKey:@"exclude_read"] boolValue];

    NSNumber *pidNum = [NSNumber numberWithLongLong:d.peerId];
    if (exc && [exc containsObject:pidNum]) return NO;
    if (excMuted && d.muted) return NO;
    if (excRead && d.unreadCount <= 0) return NO;

    if (inc && [inc containsObject:pidNum]) return YES;
    if (groupsFlag && [d isGroupChat]) return YES;
    if (broadcastsFlag && [d isBroadcastChannel]) return YES;
    if (botsFlag && [d.statusText isEqualToString:@"bot"]) return YES;
    if (contactsFlag && d.peerType == 1 && ![d.statusText isEqualToString:@"bot"]) return YES;
    if (nonContactsFlag && d.peerType == 1) return YES;
    return NO;
}

- (void)unreadStatsForFolderDict:(NSDictionary *)filterDict outCount:(NSInteger *)outCount outHasUnmuted:(BOOL *)outHasUnmuted {
    NSInteger unread = 0;
    BOOL hasUnmuted = NO;
    for (MGDialogItem *d in _allDialogs) {
        if (d.folderId == 1) continue;
        if (![self dialog:d matchesFolderDict:filterDict]) continue;
        if (d.unreadCount > 0) {
            unread += 1;
            if (!d.muted) hasUnmuted = YES;
        }
    }
    if (outCount) *outCount = unread;
    if (outHasUnmuted) *outHasUnmuted = hasUnmuted;
}

- (NSArray *)activeFolderItems {
    NSMutableArray *res = [NSMutableArray array];
    [res addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                    [NSNumber numberWithInteger:0], @"id",
                    MGLoc(@"Folder.All"), @"title", nil]];
    for (NSDictionary *f in _serverFolders) {
        NSInteger fid = [[f objectForKey:@"id"] integerValue];
        if (fid == 0) continue;
        NSString *t = [f objectForKey:@"title"];
        /* Plain folder names matching Telegram-iOS-master IMG_0011.MP4 (no displaced emoji in tab bar) */
        NSString *fullTitle = t.length ? t : [f objectForKey:@"emoticon"];
        if (!fullTitle.length) continue;
        [res addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                        [NSNumber numberWithInteger:fid], @"id",
                        fullTitle, @"title",
                        f, @"filter", nil]];
    }
    return res;
}

- (void)populateFoldersAnimated:(BOOL)animated {
    CGRect previousLensFrame = _foldersLensView.frame;
    NSArray *existingSubs = [_foldersScroll.subviews copy];
    for (UIView *v in existingSubs) {
        if (v != _foldersLensView) [v removeFromSuperview];
    }
    [existingSubs release];
    [_folderTabButtons removeAllObjects];

    if (_archiveMode || _serverFolders.count == 0) {
        _foldersScroll.contentSize = CGSizeZero;
        _foldersLensView.hidden = YES;
        return;
    }

    MGTheme *th = [MGTheme current];
    UIColor *metaCol = MGThemeSecondaryMetaColor(th);
    NSArray *folders = [self activeFolderItems];
    UIFont *tabFont = MGChatListFont(15.0f, 0.23f, NO);
    UIFont *badgeFont = MGChatListFont(12.0f, 0.23f, YES);

    CGFloat viewW = self.view.bounds.size.width;
    if (viewW <= 0.0f) viewW = [UIScreen mainScreen].bounds.size.width;
    CGFloat barH = MGChatListFoldersHeight(viewW);
    _lastPopulatedFoldersHeight = barH;
    CGFloat pillH = barH;
    CGFloat lensH = barH - kMGChatListLensInset * 2.0f;
    _foldersLensView.layer.cornerRadius = lensH * 0.5f;
    [self applyLensStyleToView:_foldersLensView];
    CGFloat x = kMGChatListLensInset + 2.0f;
    CGRect targetLensFrame = CGRectZero;

    for (NSInteger i = 0; i < (NSInteger)folders.count; ++i) {
        NSDictionary *f = [folders objectAtIndex:(NSUInteger)i];
        NSInteger fid = [[f objectForKey:@"id"] integerValue];
        NSString *title = [f objectForKey:@"title"];
        NSDictionary *filterDict = [f objectForKey:@"filter"];
        BOOL active = (fid == _selectedFolder);

        NSInteger unreadCount = 0;
        BOOL hasUnmuted = NO;
        [self unreadStatsForFolderDict:filterDict outCount:&unreadCount outHasUnmuted:&hasUnmuted];

        CGSize titleSz = [title sizeWithFont:tabFont];
        CGFloat badgeW = 0.0f;
        NSString *badgeText = nil;
        if (unreadCount > 0) {
            badgeText = MGFormatUnreadCount(unreadCount);
            CGSize bsz = [badgeText sizeWithFont:badgeFont];
            badgeW = MAX(kMGChatListUnreadHeight, ceilf(bsz.width) + 10.0f);
        }

        CGFloat innerW = ceilf(titleSz.width) + (badgeW > 0.0f ? (5.0f + badgeW) : 0.0f);
        CGFloat tabW = innerW + 24.0f;

        UIButton *tab = [UIButton buttonWithType:UIButtonTypeCustom];
        tab.tag = fid;
        tab.frame = CGRectMake(x, 0.0f, tabW, pillH);
        tab.backgroundColor = [UIColor clearColor];
        [tab addTarget:self action:@selector(onSelectFolder:) forControlEvents:UIControlEventTouchUpInside];

        UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(12.0f, 0.0f, ceilf(titleSz.width) + 2.0f, pillH)];
        lbl.text = title;
        lbl.font = tabFont;
        lbl.textColor = active ? th.primaryTextColor : metaCol;
        lbl.backgroundColor = [UIColor clearColor];
        lbl.userInteractionEnabled = NO;
        [tab addSubview:lbl];
        [lbl release];

        if (badgeW > 0.0f) {
            UIImageView *pill = [[UIImageView alloc] initWithFrame:CGRectMake(12.0f + ceilf(titleSz.width) + 5.0f, (pillH - kMGChatListUnreadHeight) * 0.5f, badgeW, kMGChatListUnreadHeight)];
            BOOL muted = !hasUnmuted;
            pill.image = MGCapsuleBadgeImage(muted ? MGThemeMutedPillColor(th) : th.accentColor);
            pill.userInteractionEnabled = NO;

            UILabel *blbl = [[UILabel alloc] initWithFrame:pill.bounds];
            blbl.text = badgeText;
            blbl.font = badgeFont;
            blbl.textColor = MGThemeBadgeTextColor(th, muted);
            blbl.textAlignment = NSTextAlignmentCenter;
            blbl.backgroundColor = [UIColor clearColor];
            [pill addSubview:blbl];
            [blbl release];

            [tab addSubview:pill];
            [pill release];
        }

        [_foldersScroll addSubview:tab];
        [_folderTabButtons addObject:tab];

        if (active) {
            targetLensFrame = CGRectMake(x, kMGChatListLensInset, tabW, lensH);
        }
        x += tabW + 2.0f;
    }

    _foldersScroll.contentSize = CGSizeMake(x + kMGChatListLensInset + 2.0f, barH);
    _foldersLensView.hidden = CGRectIsEmpty(targetLensFrame);
    [_foldersScroll sendSubviewToBack:_foldersLensView];

    if (animated && !CGRectIsEmpty(previousLensFrame) && !CGRectIsEmpty(targetLensFrame)) {
        _foldersLensView.frame = previousLensFrame;
        [MGAnimation springDuration:0.28 damping:0.82f velocity:0.4f animations:^{
            _foldersLensView.frame = targetLensFrame;
        } completion:nil];
    } else {
        _foldersLensView.frame = targetLensFrame;
    }
    if (!CGRectIsEmpty(targetLensFrame) && _foldersScroll.bounds.size.width > 0.0f) {
        CGRect vis = CGRectInset(targetLensFrame, -16.0f, 0.0f);
        [_foldersScroll scrollRectToVisible:vis animated:animated];
    }
}

- (void)onSelectFolder:(UIButton *)sender {
    if (_selectedFolder == sender.tag) return;
    [MGPlatform triggerSelectionHaptic];
    _selectedFolder = sender.tag;
    [self populateFoldersAnimated:YES];
    [UIView transitionWithView:_tableView
                      duration:0.18
                       options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                    animations:^{
        [self applyFilter];
    } completion:nil];
}

#pragma mark - Search Filter Capsule Bar

- (void)updateSearchFilterColors {
    MGTheme *th = [MGTheme current];
    UIColor *metaCol = MGThemeSecondaryMetaColor(th);
    for (UIButton *btn in _searchFilterButtons) {
        BOOL active = (btn.tag == _searchFilterTab);
        [btn setTitleColor:(active ? th.primaryTextColor : metaCol) forState:UIControlStateNormal];
    }
}

- (void)layoutSearchFilterButtonsAnimated:(BOOL)animated {
    CGRect b = _searchFilterCapsule.contentView.bounds;
    if (b.size.width <= 0.0f || b.size.height <= 0.0f) {
        b = _searchFilterCapsule.bounds;
    }
    if (b.size.width <= 0.0f || _searchFilterButtons.count == 0) return;

    CGFloat count = (CGFloat)_searchFilterButtons.count;
    CGFloat innerW = b.size.width - kMGChatListLensInset * 2.0f;
    CGFloat pillW = floorf(innerW / count);
    CGFloat pillH = b.size.height - kMGChatListLensInset * 2.0f;
    CGRect target = CGRectZero;

    for (NSInteger i = 0; i < (NSInteger)_searchFilterButtons.count; ++i) {
        UIButton *btn = [_searchFilterButtons objectAtIndex:(NSUInteger)i];
        CGFloat bx = kMGChatListLensInset + pillW * (CGFloat)i;
        CGFloat bw = (i == (NSInteger)_searchFilterButtons.count - 1) ? (b.size.width - kMGChatListLensInset - bx) : pillW;
        btn.frame = CGRectMake(bx, kMGChatListLensInset, bw, pillH);
        if (btn.tag == _searchFilterTab) {
            target = btn.frame;
        }
    }
    if (animated && !CGRectIsEmpty(_searchFilterLensView.frame)) {
        [MGAnimation springDuration:0.25 damping:0.84f velocity:0.35f animations:^{
            _searchFilterLensView.frame = target;
        } completion:nil];
    } else {
        _searchFilterLensView.frame = target;
    }
}

- (void)onSelectSearchFilter:(UIButton *)sender {
    if (_searchFilterTab == sender.tag) return;
    [MGPlatform triggerSelectionHaptic];
    _searchFilterTab = sender.tag;
    [self updateSearchFilterColors];
    [self layoutSearchFilterButtonsAnimated:YES];
    [_tableView reloadData];
}

#pragma mark - Theme & Data

- (UIStatusBarStyle)preferredStatusBarStyle {
    return [MGTheme current].isDark ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault;
}

- (void)applyTheme {
    MGTheme *th = [MGTheme current];
    UIColor *metaCol = MGThemeSecondaryMetaColor(th);
    self.view.backgroundColor = th.backgroundColor;
    _topBarBg.backgroundColor = [UIColor clearColor];
    _topBarBg.hidden = YES;
    _topBarDivider.hidden = YES;
    [_editPill applyTheme];
    [_headerGlass applyTheme];
    [_composePill applyTheme];
    [_searchTriggerPill applyTheme];
    _foldersCapsule.backgroundColor = [UIColor clearColor];
    [_foldersCapsule applyTheme];
    _searchFilterCapsule.backgroundColor = [UIColor clearColor];
    [_searchFilterCapsule applyTheme];
    _searchPill.backgroundColor = [UIColor clearColor];
    [_searchPill applyTheme];
    [self applyLensStyleToView:_foldersLensView];
    [self applyLensStyleToView:_searchFilterLensView];

    if ([self respondsToSelector:@selector(setNeedsStatusBarAppearanceUpdate)]) {
        [self performSelector:@selector(setNeedsStatusBarAppearanceUpdate)];
    }

    [MGIconCatalog applyIcon:MGIconSearch size:18.0f color:metaCol toImageView:_searchLoupe];
    _searchField.textColor = th.primaryTextColor;
    [_searchCancelBtn setTitleColor:th.accentColor forState:UIControlStateNormal];
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_searchField];

    _titleLabel.textColor = th.primaryTextColor;
    _subtitleLabel.textColor = metaCol;
    [_editButton setTitleColor:th.accentColor forState:UIControlStateNormal];
    if (_archiveMode) {
        [MGIconCatalog applyIcon:MGIconBack size:20.0f color:th.accentColor toButton:_editButton];
    }
    [MGIconCatalog applyIcon:MGIconCompose size:20.0f color:th.accentColor toButton:_composeButton];
    UIView *foldersSep = [_foldersCapsule.contentView viewWithTag:9961];
    if (foldersSep) foldersSep.hidden = YES;
    [self updateSearchTriggerIcon];
    [self updateSearchFilterColors];
    [self populateFoldersAnimated:NO];
    _lastTableThemeDark = th.isDark;
    _hasLoadedTable = YES;
    [_tableView reloadData];
}

- (void)reloadData {
    if (!self.isViewLoaded || self.view.window == nil) {
        _needsReloadOnAppear = YES;
        return;
    }
    if (_tableView.isDragging || _tableView.isDecelerating) {
        _needsReloadAfterScroll = YES;
        return;
    }
    _needsReloadAfterScroll = NO;
    [_allDialogs release];
    _allDialogs = [[[MGSession shared] cachedDialogs] retain];
    [self populateFoldersAnimated:NO];
    [self applyFilter];
    [self updateSubtitle];
}

- (void)reloadTableIfNeededForFilteredSig:(NSUInteger)sig archivedSig:(NSUInteger)archSig showsArchive:(BOOL)showsArchive {
    BOOL themeDark = [MGTheme current].isDark;
    BOOL changed = (!_hasLoadedTable ||
                    _lastFilteredSig != sig ||
                    _lastArchivedSig != archSig ||
                    _lastShowsArchive != showsArchive ||
                    _lastArchiveMode != _archiveMode ||
                    _lastAppliedFolder != _selectedFolder ||
                    _lastTableThemeDark != themeDark);
    if (changed) {
        _hasLoadedTable = YES;
        _lastFilteredSig = sig;
        _lastArchivedSig = archSig;
        _lastShowsArchive = showsArchive;
        _lastArchiveMode = _archiveMode;
        _lastAppliedFolder = _selectedFolder;
        _lastTableThemeDark = themeDark;
        [_tableView reloadData];
    }
}

- (void)applyFilter {
    NSString *raw = [_searchField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (raw.length == 0) {
        BOOL wasSearching = _isSearching;
        _isSearching = NO;
        _searchInFlight = NO;
        _searchSeq++;
        [_searchLocalPeers release]; _searchLocalPeers = nil;
        [_searchGlobalPeers release]; _searchGlobalPeers = nil;
        [_searchMessageHits release]; _searchMessageHits = nil;

        NSMutableArray *arch = [NSMutableArray array];
        for (MGDialogItem *d in _allDialogs) {
            if (d.folderId == 1) [arch addObject:d];
        }
        [_archivedDialogs release];
        _archivedDialogs = [arch retain];
        NSUInteger archSig = MGDialogsSignature(_archivedDialogs);

        if (_archiveMode) {
            [_filteredDialogs release];
            _filteredDialogs = [arch retain];
            if (wasSearching) _hasLoadedTable = NO;
            [self reloadTableIfNeededForFilteredSig:archSig archivedSig:archSig showsArchive:NO];
            [self layoutFloatingBars];
            return;
        }

        NSMutableArray *res = [NSMutableArray array];
        NSDictionary *activeFilterDict = nil;
        if (_selectedFolder > 0 && _serverFolders.count > 0) {
            for (NSDictionary *f in _serverFolders) {
                if ([[f objectForKey:@"id"] integerValue] == _selectedFolder) {
                    activeFilterDict = f;
                    break;
                }
            }
        }

        for (MGDialogItem *d in _allDialogs) {
            if (d.folderId == 1) continue;
            if (activeFilterDict) {
                if (![self dialog:d matchesFolderDict:activeFilterDict]) continue;
            } else if (_selectedFolder != 0) {
                continue;
            }
            [res addObject:d];
        }
        [_filteredDialogs release];
        _filteredDialogs = [res retain];
        if (wasSearching) _hasLoadedTable = NO;
        [self reloadTableIfNeededForFilteredSig:MGDialogsSignature(_filteredDialogs)
                                    archivedSig:archSig
                                   showsArchive:[self showsArchiveRow]];
        [self layoutFloatingBars];
        return;
    }

    _isSearching = YES;
    _hasLoadedTable = NO;
    NSString *q = raw;
    NSString *qNoAt = [q hasPrefix:@"@"] ? [q substringFromIndex:1] : q;

    NSMutableArray *exactOrPrefix = [NSMutableArray array];
    NSMutableArray *otherMatches = [NSMutableArray array];
    for (MGDialogItem *d in _allDialogs) {
        BOOL titleMatch = d.title.length && ([d.title rangeOfString:q options:NSCaseInsensitiveSearch].location != NSNotFound);
        BOOL userMatch = d.username.length && qNoAt.length && ([d.username rangeOfString:qNoAt options:NSCaseInsensitiveSearch].location != NSNotFound);
        BOOL phoneMatch = d.phone.length && ([d.phone rangeOfString:q options:NSCaseInsensitiveSearch].location != NSNotFound);
        BOOL prevMatch = d.preview.length && ([d.preview rangeOfString:q options:NSCaseInsensitiveSearch].location != NSNotFound);
        if (!titleMatch && !userMatch && !phoneMatch && !prevMatch) continue;

        BOOL prefix = (d.title.length && [d.title rangeOfString:q options:(NSCaseInsensitiveSearch | NSAnchoredSearch)].location != NSNotFound) ||
                      (d.username.length && qNoAt.length && [d.username rangeOfString:qNoAt options:(NSCaseInsensitiveSearch | NSAnchoredSearch)].location != NSNotFound);
        if (prefix) [exactOrPrefix addObject:d];
        else [otherMatches addObject:d];
    }
    [exactOrPrefix addObjectsFromArray:otherMatches];

    [_searchLocalPeers release];
    _searchLocalPeers = [exactOrPrefix copy];

    NSArray *localMsgs = [[MGSession shared] searchLocalMessagesForQuery:q];
    [_searchMessageHits release];
    _searchMessageHits = [localMsgs copy];

    [self layoutFloatingBars];
    [_tableView reloadData];

    /* Debounced 0.25s remote global search */
    _searchSeq++;
    NSUInteger seq = _searchSeq;
    _searchInFlight = YES;
    NSString *qCopy = [[q copy] autorelease];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (seq != _searchSeq || !_isSearching) return;
        [self runGlobalSearchForQuery:qCopy seq:seq];
    });
}

- (void)runGlobalSearchForQuery:(NSString *)q seq:(NSUInteger)seq {
    [[MGSession shared] searchGlobalWithQuery:q completion:^(MGGlobalSearchResult *result, NSString *error) {
        (void)error;
        if (seq != _searchSeq || !_isSearching) return;
        _searchInFlight = NO;
        if (result) {
            NSMutableArray *mergedLocal = [NSMutableArray arrayWithArray:_searchLocalPeers ? _searchLocalPeers : [NSArray array]];
            NSMutableSet *seenPeers = [NSMutableSet set];
            for (MGDialogItem *d in mergedLocal) {
                [seenPeers addObject:[NSNumber numberWithLongLong:d.peerId]];
            }
            for (MGDialogItem *d in result.localDialogs) {
                NSNumber *pk = [NSNumber numberWithLongLong:d.peerId];
                if (![seenPeers containsObject:pk]) {
                    [seenPeers addObject:pk];
                    [mergedLocal addObject:d];
                }
            }
            [_searchLocalPeers release];
            _searchLocalPeers = [mergedLocal copy];

            NSMutableArray *globalOnly = [NSMutableArray array];
            for (MGDialogItem *d in result.globalPeers) {
                NSNumber *pk = [NSNumber numberWithLongLong:d.peerId];
                if (![seenPeers containsObject:pk]) {
                    [seenPeers addObject:pk];
                    [globalOnly addObject:d];
                }
            }
            [_searchGlobalPeers release];
            _searchGlobalPeers = [globalOnly copy];

            NSMutableArray *mergedMsgs = [NSMutableArray arrayWithArray:_searchMessageHits ? _searchMessageHits : [NSArray array]];
            NSMutableSet *seenMsgs = [NSMutableSet set];
            for (MGSearchMessageHit *h in mergedMsgs) {
                [seenMsgs addObject:[NSString stringWithFormat:@"%lld_%d", (long long)h.dialog.peerId, h.message.msgId]];
            }
            for (MGSearchMessageHit *h in result.messages) {
                NSString *mk = [NSString stringWithFormat:@"%lld_%d", (long long)h.dialog.peerId, h.message.msgId];
                if (![seenMsgs containsObject:mk]) {
                    [seenMsgs addObject:mk];
                    [mergedMsgs addObject:h];
                }
            }
            [_searchMessageHits release];
            _searchMessageHits = [mergedMsgs copy];
        }
        [_tableView reloadData];
    }];
}

#pragma mark - Search Events & Actions

- (void)onSearchChanged {
    [self applyFilter];
}

- (void)textFieldDidBeginEditing:(UITextField *)textField {
    if (textField == _searchField) {
        _searchBarVisible = YES;
        [self updateSearchTriggerIcon];
        [UIView animateWithDuration:0.20 animations:^{
            [self layoutFloatingBars];
        }];
    }
}

- (void)textFieldDidEndEditing:(UITextField *)textField {
    if (textField == _searchField && !_isSearching) {
        [self layoutFloatingBars];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    NSString *q = [textField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (q.length > 0) {
        _searchSeq++;
        _searchInFlight = YES;
        [self runGlobalSearchForQuery:q seq:_searchSeq];
    }
    return YES;
}

- (void)onSearchCancelTap {
    [MGPlatform triggerSelectionHaptic];
    _searchField.text = @"";
    [_searchField resignFirstResponder];
    _searchBarVisible = NO;
    _isSearching = NO;
    _searchFilterTab = MGSearchFilterChats;
    [self updateSearchFilterColors];
    [self updateSearchTriggerIcon];
    [self applyFilter];
    CGFloat collapseY = -_tableView.contentInset.top + MGChatListSearchScrollHeight(self.view.bounds.size.width);
    [_tableView setContentOffset:CGPointMake(0.0f, collapseY) animated:YES];
}

- (void)onEditTap {
    if (_archiveMode) {
        [MGPlatform triggerSelectionHaptic];
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }
    [MGPlatform triggerSelectionHaptic];
    _isEditingList = !_tableView.editing;
    [_tableView setEditing:_isEditingList animated:YES];
    [_editButton setTitle:_isEditingList ? MGLoc(@"Common.Done") : MGLoc(@"Common.Edit") forState:UIControlStateNormal];
    _editButton.titleLabel.font = MGChatListFont(17.0f, _isEditingList ? 0.40f : 0.0f, NO);
    [self layoutFloatingBars];
}

- (void)onComposeTap {
    [MGPlatform triggerSelectionHaptic];
    MGComposeViewController *vc = [[MGComposeViewController alloc] init];
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[[UINavigationController alloc] initWithRootViewController:vc] autorelease];
        [self presentViewController:nav animated:YES completion:nil];
    }
    [vc release];
}

- (void)onSearchTriggerTap {
    [MGPlatform triggerSelectionHaptic];
    if (_searchBarVisible || _isSearching) {
        [self onSearchCancelTap];
        return;
    }
    _searchBarVisible = YES;
    [self updateSearchTriggerIcon];
    [self layoutFloatingBars];
    CGFloat revealY = -_tableView.contentInset.top;
    [_tableView setContentOffset:CGPointMake(0.0f, revealY) animated:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (_searchBarVisible) [_searchField becomeFirstResponder];
    });
}

- (void)openSearchFromTabBar {
    if (_archiveMode) return;
    if (_isSearching) return;
    _searchBarVisible = YES;
    [self updateSearchTriggerIcon];
    [self layoutFloatingBars];
    CGFloat revealY = -_tableView.contentInset.top;
    [_tableView setContentOffset:CGPointMake(0.0f, revealY) animated:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (_searchBarVisible) [_searchField becomeFirstResponder];
    });
}

- (void)updateSearchTriggerIcon {
    MGTheme *th = [MGTheme current];
    [_searchTriggerButton setTitle:nil forState:UIControlStateNormal];
    if (_searchBarVisible || _isSearching) {
        [MGIconCatalog applyIcon:MGIconClose size:19.0f color:th.accentColor toButton:_searchTriggerButton];
    } else {
        [MGIconCatalog applyIcon:MGIconSearch size:19.0f color:th.accentColor toButton:_searchTriggerButton];
    }
}

#pragma mark - Lifecycle & Layout

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    BOOL active = [[MGMusicPlayer shared] isActive];
    _musicMiniBar.hidden = !active;
    if (_needsReloadOnAppear || _needsReloadAfterScroll) {
        _needsReloadOnAppear = NO;
        _needsReloadAfterScroll = NO;
        [_allDialogs release];
        _allDialogs = [[[MGSession shared] cachedDialogs] retain];
        [self populateFoldersAnimated:NO];
        [self applyFilter];
        [self updateSubtitle];
    }
    [self layoutFloatingBars];
}

- (void)onMusicPlayerChanged {
    BOOL active = [[MGMusicPlayer shared] isActive];
    _musicMiniBar.hidden = !active;
    [self layoutFloatingBars];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutFloatingBars];
}

- (void)layoutFloatingBars {
    CGRect b = self.view.bounds;
    if (b.size.width <= 0.0f || b.size.height <= 0.0f) return;
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self.view];
    mg_ui_metrics m = [MGPlatform metricsForWidth:b.size.width];
    CGFloat w = b.size.width;
    BOOL compactW = (w <= 320.0f);
    CGFloat pillH = MGChatListTopBarHeight(w);
    CGFloat side = compactW ? kMGChatListSideInsetCompact : kMGChatListSideInsetRegular;
    CGFloat gap = compactW ? 6.0f : 8.0f;
    CGFloat foldersH = MGChatListFoldersHeight(w);
    CGFloat searchScrollH = MGChatListSearchScrollHeight(w);
    CGFloat searchPillH = MGChatListSearchPillHeight(w);
    CGFloat topY = [MGPlatform topBarOriginYForView:self.view];

    /* Floating Telegram-iOS v13.5 liquid glass navigation pills */
    CGFloat leftPillW = pillH;
    if (!_archiveMode) {
        NSString *editTxt = _tableView.editing ? MGLoc(@"Common.Done") : MGLoc(@"Common.Edit");
        UIFont *editFont = MGChatListFont(17.0f, _tableView.editing ? 0.30f : 0.0f, NO);
        _editButton.titleLabel.font = editFont;
        CGSize eSz = [editTxt sizeWithFont:editFont];
        leftPillW = MAX(pillH, ceilf(eSz.width) + (compactW ? 20.0f : 26.0f));
    }
    _editPill.frame = CGRectMake(side, topY, leftPillW, pillH);
    _editButton.frame = _editPill.bounds;

    /* Right: single Compose circular glass pill (Search lives in the detached Tab Bar circle!) */
    BOOL showTopSearch = _archiveMode;
    _searchTriggerPill.hidden = !showTopSearch;
    _searchTriggerPill.frame = CGRectMake(w - side - pillH, topY, pillH, pillH);
    _searchTriggerButton.frame = _searchTriggerPill.bounds;

    CGFloat rightEdge = showTopSearch ? (CGRectGetMinX(_searchTriggerPill.frame) - gap) : (w - side);
    if (!_archiveMode) {
        _composePill.hidden = NO;
        _composePill.frame = CGRectMake(rightEdge - pillH, topY, pillH, pillH);
        _composeButton.frame = _composePill.bounds;
        rightEdge = CGRectGetMinX(_composePill.frame) - gap;
    } else {
        _composePill.hidden = YES;
    }

    /* Center title glass pill */
    CGFloat headerX = CGRectGetMaxX(_editPill.frame) + gap;
    CGFloat headerW = MAX(72.0f, rightEdge - headerX);
    _headerGlass.frame = CGRectMake(headerX, topY, headerW, pillH);
    [self layoutHeaderTitleLabels];

    CGFloat topChromeBottom = topY + pillH;

    /* Floating glass capsule folders bar / unified folders + mini-player card */
    BOOL showSearchFilter = [self searchFilterBarVisible];
    BOOL showFolders = (!showSearchFilter && [self foldersBarVisible]);
    BOOL hasMusicBar = (_musicMiniBar && !_musicMiniBar.hidden);
    BOOL unifyFoldersAndMusic = (showFolders && hasMusicBar);

    _foldersCapsule.hidden = !showFolders;
    if (showFolders) {
        CGFloat fTop = topChromeBottom + (compactW ? 6.0f : 8.0f);
        CGFloat fSide = compactW ? kMGChatListSideInsetCompact : kMGChatListSideInsetRegular;
        CGFloat musicH = 40.0f;
        CGFloat cardW = w - fSide * 2.0f;
        CGFloat cardH = unifyFoldersAndMusic ? (foldersH + musicH) : foldersH;
        CGFloat cardR = unifyFoldersAndMusic ? 20.0f : (foldersH * 0.5f);
        _foldersCapsule.frame = CGRectMake(fSide, fTop, cardW, cardH);
        _foldersCapsule.pillShape = !unifyFoldersAndMusic;
        _foldersCapsule.cornerRadius = cardR;
        _foldersCapsule.showsShadow = YES;
        _foldersCapsule.backgroundColor = [UIColor clearColor];
        _foldersScroll.frame = CGRectMake(0.0f, 0.0f, cardW, foldersH);
        _foldersScroll.layer.cornerRadius = unifyFoldersAndMusic ? 0.0f : (foldersH * 0.5f);
        _foldersScroll.layer.masksToBounds = YES;

        UIView *foldersSep = [_foldersCapsule.contentView viewWithTag:9961];
        if (foldersSep) {
            foldersSep.hidden = !unifyFoldersAndMusic;
            if (unifyFoldersAndMusic) {
                CGFloat hl = [MGPlatform hairlineWidth];
                foldersSep.backgroundColor = [MGTheme current].separatorColor;
                foldersSep.frame = CGRectMake(0.0f, foldersH, cardW, hl);
                [_foldersCapsule.contentView bringSubviewToFront:foldersSep];
            }
        }
        if (unifyFoldersAndMusic) {
            if (_musicMiniBar.superview != _foldersCapsule.contentView) {
                [_foldersCapsule.contentView addSubview:_musicMiniBar];
            }
            _musicMiniBar.embeddedInContainer = YES;
            _musicMiniBar.frame = CGRectMake(0.0f, foldersH, cardW, musicH);
            [_musicMiniBar setNeedsLayout];
        } else {
            if (_musicMiniBar && _musicMiniBar.superview != self.view) {
                [self.view addSubview:_musicMiniBar];
            }
            if (_musicMiniBar) _musicMiniBar.embeddedInContainer = NO;
        }
        if (_needsReapplyLens || fabsf((float)(_lastPopulatedFoldersHeight - foldersH)) > 0.5f) {
            _needsReapplyLens = NO;
            [self populateFoldersAnimated:NO];
        }
        topChromeBottom = fTop + cardH + 6.0f;
    } else if (hasMusicBar) {
        if (_musicMiniBar.superview != self.view) {
            [self.view addSubview:_musicMiniBar];
        }
        _musicMiniBar.embeddedInContainer = NO;
        CGFloat musicH = 40.0f;
        _musicMiniBar.frame = CGRectMake(side, topChromeBottom + 6.0f, w - side * 2.0f, musicH);
        [_musicMiniBar setNeedsLayout];
        topChromeBottom += musicH + 8.0f;
    } else if (_musicMiniBar) {
        if (_musicMiniBar.superview != self.view) {
            [self.view addSubview:_musicMiniBar];
        }
        _musicMiniBar.embeddedInContainer = NO;
    }

    _searchFilterCapsule.hidden = !showSearchFilter;
    if (showSearchFilter) {
        CGFloat sTop = topChromeBottom + (compactW ? 6.0f : 8.0f);
        CGFloat sSide = compactW ? kMGChatListSideInsetCompact : kMGChatListSideInsetRegular;
        _searchFilterCapsule.frame = CGRectMake(sSide, sTop, w - sSide * 2.0f, foldersH);
        _searchFilterCapsule.pillShape = YES;
        _searchFilterCapsule.cornerRadius = foldersH * 0.5f;
        _searchFilterCapsule.showsShadow = YES;
        _searchFilterCapsule.backgroundColor = [UIColor clearColor];
        _searchFilterLensView.layer.cornerRadius = (foldersH - kMGChatListLensInset * 2.0f) * 0.5f;
        [self layoutSearchFilterButtonsAnimated:NO];
        topChromeBottom = sTop + foldersH + 4.0f;
    }

    /* Transparent top backing so the chat list scrolls cleanly behind the floating glass pills */
    _topBarBg.frame = CGRectMake(0.0f, 0.0f, w, topChromeBottom);
    _topBarBg.backgroundColor = [UIColor clearColor];
    _topBarBg.hidden = YES;
    _topBarDivider.hidden = YES;

    if (!_barsOrderedOnce ||
        _lastLayoutHasMusic != hasMusicBar ||
        _lastLayoutShowFolders != showFolders ||
        _lastLayoutShowSearchFilter != showSearchFilter) {
        _barsOrderedOnce = YES;
        _lastLayoutHasMusic = hasMusicBar;
        _lastLayoutShowFolders = showFolders;
        _lastLayoutShowSearchFilter = showSearchFilter;
    }
    [self.view bringSubviewToFront:_editPill];
    [self.view bringSubviewToFront:_headerGlass];
    [self.view bringSubviewToFront:_composePill];
    [self.view bringSubviewToFront:_searchTriggerPill];
    if (hasMusicBar && !unifyFoldersAndMusic) [self.view bringSubviewToFront:_musicMiniBar];
    if (showFolders) [self.view bringSubviewToFront:_foldersCapsule];
    if (showSearchFilter) [self.view bringSubviewToFront:_searchFilterCapsule];

    /* Floating glass search pill inside tableHeaderView */
    _tableHeader.frame = CGRectMake(0.0f, 0.0f, w, searchScrollH);
    BOOL showCancel = showSearchFilter;
    _searchCancelBtn.hidden = !showCancel;
    CGFloat cancelW = 0.0f;
    if (showCancel) {
        CGSize cSz = [MGLoc(@"Common.Cancel") sizeWithFont:_searchCancelBtn.titleLabel.font];
        cancelW = ceilf(cSz.width) + 12.0f;
        _searchCancelBtn.frame = CGRectMake(w - side - cancelW, (searchScrollH - searchPillH) * 0.5f, cancelW, searchPillH);
        cancelW += 8.0f;
    }
    CGFloat pillY = (searchScrollH - searchPillH) * 0.5f;
    CGFloat pillW = MAX(120.0f, w - side * 2.0f - cancelW);
    _searchPill.frame = CGRectMake(side, pillY, pillW, searchPillH);
    _searchPill.pillShape = YES;
    _searchPill.cornerRadius = searchPillH * 0.5f;
    _searchPill.showsShadow = YES;
    _searchPill.backgroundColor = [UIColor clearColor];
    _searchLoupe.frame = CGRectMake(14.0f, (searchPillH - 18.0f) * 0.5f, 18.0f, 18.0f);
    _searchField.frame = CGRectMake(38.0f, 2.0f, MAX(40.0f, pillW - 50.0f), searchPillH - 4.0f);
    if (_tableView.tableHeaderView != _tableHeader) {
        _tableView.tableHeaderView = _tableHeader;
    }

    _tableView.frame = b;
    UIEdgeInsets prevInset = _tableView.contentInset;
    CGFloat tabBarH = m.tab_bar_height;
    CGFloat tabBottom = tabBarH + safe.bottom + 14.0f;
    UIEdgeInsets inset = UIEdgeInsetsMake(topChromeBottom, 0.0f, tabBottom, 0.0f);
    if (!UIEdgeInsetsEqualToEdgeInsets(prevInset, inset)) {
        CGFloat offsetDelta = prevInset.top - inset.top;
        CGPoint curOffset = _tableView.contentOffset;
        _tableView.contentInset = inset;
        _tableView.scrollIndicatorInsets = inset;
        if (_searchCollapsedInitialized) {
            _tableView.contentOffset = CGPointMake(curOffset.x, curOffset.y + offsetDelta);
        }
    }

    if (!_searchCollapsedInitialized) {
        _searchCollapsedInitialized = YES;
        _tableView.contentOffset = CGPointMake(0.0f, -inset.top + searchScrollH);
    }
}

#pragma mark - Archive & Search Helpers

- (BOOL)showsArchiveRow {
    return (!_archiveMode && _selectedFolder == 0 && !_isSearching && _archivedDialogs.count > 0);
}

- (NSString *)archivePreviewText {
    NSMutableArray *names = [NSMutableArray array];
    for (MGDialogItem *d in _archivedDialogs) {
        if (d.title.length) [names addObject:d.title];
        if (names.count >= 3) break;
    }
    return [names componentsJoinedByString:@", "];
}

- (void)archiveUnreadCount:(NSInteger *)outCount hasUnmutedUnread:(BOOL *)outHasUnmuted pinned:(BOOL *)outPinned {
    NSInteger total = 0;
    BOOL hasUnmuted = NO;
    BOOL pinned = NO;
    for (MGDialogItem *d in _archivedDialogs) {
        if (d.unreadCount > 0) {
            total += d.unreadCount;
            if (!d.muted) hasUnmuted = YES;
        }
        if (d.pinned) pinned = YES;
    }
    if (outCount) *outCount = total;
    if (outHasUnmuted) *outHasUnmuted = hasUnmuted;
    if (outPinned) *outPinned = (pinned || hasUnmuted);
}

- (NSInteger)dialogRowForTableRow:(NSInteger)row {
    return row - ([self showsArchiveRow] ? 1 : 0);
}

- (NSArray *)activeSearchSections {
    NSMutableArray *secs = [NSMutableArray array];
    if (_searchFilterTab == MGSearchFilterChats) {
        if (_searchLocalPeers.count > 0) {
            [secs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                             MGLoc(@"Search.ChatsAndContacts"), @"title",
                             _searchLocalPeers, @"items",
                             @"peer", @"kind", nil]];
        }
    } else if (_searchFilterTab == MGSearchFilterGlobal) {
        if (_searchGlobalPeers.count > 0 || _searchInFlight) {
            NSString *hdr = _searchGlobalPeers.count > 0 ? MGLoc(@"Search.Global") : MGLoc(@"Search.Searching");
            [secs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                             hdr, @"title",
                             _searchGlobalPeers ? _searchGlobalPeers : [NSArray array], @"items",
                             @"peer", @"kind", nil]];
        }
    } else if (_searchFilterTab == MGSearchFilterMessages) {
        if (_searchMessageHits.count > 0) {
            [secs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                             MGLoc(@"Search.Messages"), @"title",
                             _searchMessageHits, @"items",
                             @"msg", @"kind", nil]];
        }
    }
    return secs;
}

#pragma mark - UITableViewDataSource / Delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    if (!_isSearching) return 1;
    return (NSInteger)[self activeSearchSections].count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return _isSearching ? 28.0f : 0.0f;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (!_isSearching) return nil;
    NSArray *secs = [self activeSearchSections];
    if (section < 0 || section >= (NSInteger)secs.count) return nil;
    NSDictionary *sec = [secs objectAtIndex:(NSUInteger)section];
    MGTheme *th = [MGTheme current];
    CGFloat hw = tableView.bounds.size.width;
    CGFloat side = MGChatListSideInset(hw);

    UIView *hv = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, hw, 28.0f)] autorelease];
    hv.backgroundColor = th.groupedBackgroundColor;

    UILabel *lbl = [[[UILabel alloc] initWithFrame:CGRectMake(side, 0.0f, hw - side * 2.0f, 28.0f)] autorelease];
    lbl.text = [[sec objectForKey:@"title"] uppercaseString];
    lbl.font = MGChatListFont(12.0f, 0.30f, NO);
    lbl.textColor = MGThemeSecondaryMetaColor(th);
    lbl.backgroundColor = [UIColor clearColor];
    [hv addSubview:lbl];
    return hv;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    if (!_isSearching) {
        (void)section;
        return (NSInteger)_filteredDialogs.count + ([self showsArchiveRow] ? 1 : 0);
    }
    NSArray *secs = [self activeSearchSections];
    if (section < 0 || section >= (NSInteger)secs.count) return 0;
    NSArray *items = [[secs objectAtIndex:(NSUInteger)section] objectForKey:@"items"];
    return (NSInteger)items.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)indexPath;
    return MGChatListRowHeight(tableView.bounds.size.width);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!_isSearching && [self showsArchiveRow] && indexPath.row == 0) {
        static NSString *acid = @"MGArchiveCell";
        MGArchiveRowCell *ac = (MGArchiveRowCell *)[tableView dequeueReusableCellWithIdentifier:acid];
        if (!ac) {
            ac = [[[MGArchiveRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:acid] autorelease];
        }
        NSInteger archUnread = 0;
        BOOL archHasUnmuted = NO;
        BOOL archPinned = NO;
        [self archiveUnreadCount:&archUnread hasUnmutedUnread:&archHasUnmuted pinned:&archPinned];
        [ac configureWithPreview:[self archivePreviewText]
                     unreadCount:archUnread
                hasUnmutedUnread:archHasUnmuted
                          pinned:archPinned];
        return ac;
    }

    static NSString *cid = @"MGChatCell";
    MGChatListCell *cell = (MGChatListCell *)[tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[[MGChatListCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
    }

    if (!_isSearching) {
        NSInteger row = [self dialogRowForTableRow:indexPath.row];
        if (row < 0 || row >= (NSInteger)_filteredDialogs.count) return cell;
        MGDialogItem *item = [_filteredDialogs objectAtIndex:(NSUInteger)row];
        BOOL isLastRow = (row == (NSInteger)_filteredDialogs.count - 1);
        BOOL isLastPinned = NO;
        if (item.pinned && !isLastRow) {
            MGDialogItem *nextItem = [_filteredDialogs objectAtIndex:(NSUInteger)(row + 1)];
            if (!nextItem.pinned) isLastPinned = YES;
        } else if (item.pinned && isLastRow) {
            isLastPinned = YES;
        }
        [cell configureWithDialog:item fullWidthSeparator:(isLastPinned || isLastRow)];
        return cell;
    }

    NSArray *secs = [self activeSearchSections];
    if (indexPath.section < 0 || indexPath.section >= (NSInteger)secs.count) return cell;
    NSDictionary *sec = [secs objectAtIndex:(NSUInteger)indexPath.section];
    NSArray *items = [sec objectForKey:@"items"];
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)items.count) return cell;
    BOOL isLastRow = (indexPath.row == (NSInteger)items.count - 1);

    if ([[sec objectForKey:@"kind"] isEqualToString:@"msg"]) {
        MGSearchMessageHit *hit = [items objectAtIndex:(NSUInteger)indexPath.row];
        if (!hit || !hit.dialog) return cell;
        MGDialogItem *rowDlg = [[[MGDialogItem alloc] init] autorelease];
        rowDlg.peerId = hit.dialog.peerId;
        rowDlg.peerType = hit.dialog.peerType;
        rowDlg.accessHash = hit.dialog.accessHash;
        rowDlg.title = hit.dialog.title.length ? hit.dialog.title : @"Chat";
        rowDlg.verified = hit.dialog.verified;
        rowDlg.preview = hit.message ? hit.message.text : @"";
        rowDlg.formattedTime = hit.message ? hit.message.formattedTime : @"";
        [cell configureWithDialog:rowDlg fullWidthSeparator:isLastRow];
    } else {
        MGDialogItem *peer = [items objectAtIndex:(NSUInteger)indexPath.row];
        if (peer) [cell configureWithDialog:peer fullWidthSeparator:isLastRow];
    }
    return cell;
}

#pragma mark - Swipe Actions (iOS 11+ / iOS 8-10 / iOS 5-7)

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    if (_isSearching) return NO;
    if ([self showsArchiveRow] && indexPath.row == 0) return NO;
    return YES;
}

- (MGDialogItem *)dialogAtTableIndexPath:(NSIndexPath *)indexPath {
    if (!indexPath || _isSearching) return nil;
    NSInteger row = [self dialogRowForTableRow:indexPath.row];
    if (row < 0 || row >= (NSInteger)_filteredDialogs.count) return nil;
    return [_filteredDialogs objectAtIndex:(NSUInteger)row];
}

- (id)makeContextualActionWithStyle:(NSInteger)style title:(NSString *)title color:(UIColor *)color icon:(MGIconKind)icon handler:(void (^)(void))block {
    Class cls = NSClassFromString(@"UIContextualAction");
    if (!cls) return nil;
    SEL createSel = NSSelectorFromString(@"contextualActionWithStyle:title:handler:");
    if (![cls respondsToSelector:createSel]) return nil;

    void (^copiedBlock)(void) = [[block copy] autorelease];
    void (^ctxHandler)(id, UIView *, void (^)(BOOL)) = ^(id action, UIView *sourceView, void (^completionHandler)(BOOL)) {
        (void)action; (void)sourceView;
        if (copiedBlock) copiedBlock();
        if (completionHandler) completionHandler(YES);
    };
    typedef id (*CreateFn)(id, SEL, NSInteger, NSString *, void (^)(id, UIView *, void (^)(BOOL)));
    id act = ((CreateFn)objc_msgSend)(cls, createSel, style, title, ctxHandler);

    if (act) {
        SEL bgSel = NSSelectorFromString(@"setBackgroundColor:");
        if ([act respondsToSelector:bgSel] && color) {
            ((void (*)(id, SEL, UIColor *))objc_msgSend)(act, bgSel, color);
        }
        SEL imgSel = NSSelectorFromString(@"setImage:");
        if ([act respondsToSelector:imgSel]) {
            UIImage *img = [MGIconCatalog coloredIcon:icon size:22.0f color:[UIColor whiteColor]];
            if (img) ((void (*)(id, SEL, UIImage *))objc_msgSend)(act, imgSel, img);
        }
    }
    return act;
}

- (id)makeSwipeConfigurationWithActions:(NSArray *)actions performsFullSwipe:(BOOL)fullSwipe {
    Class cls = NSClassFromString(@"UISwipeActionsConfiguration");
    if (!cls || actions.count == 0) return nil;
    SEL createSel = NSSelectorFromString(@"configurationWithActions:");
    if (![cls respondsToSelector:createSel]) return nil;
    typedef id (*CfgFn)(id, SEL, NSArray *);
    id cfg = ((CfgFn)objc_msgSend)(cls, createSel, actions);
    if (cfg) {
        SEL fsSel = NSSelectorFromString(@"setPerformsFirstActionWithFullSwipe:");
        if ([cfg respondsToSelector:fsSel]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(cfg, fsSel, fullSwipe);
        }
    }
    return cfg;
}

/* iOS 11+ Leading Swipe: Read/Unread, Pin/Unpin */
- (id)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    MGDialogItem *item = [self dialogAtTableIndexPath:indexPath];
    if (!item) return nil;
    MGTheme *th = [MGTheme current];

    MGDialogItem *retainedItem = [[item retain] autorelease];
    BOOL isUnread = (item.unreadCount != 0);
    NSString *readTitle = isUnread ? MGLocOr(@"Chat.Read", @"Read") : MGLocOr(@"Chat.Unread", @"Unread");
    MGIconKind readIcon = isUnread ? MGIconCheckDouble : MGIconChats;
    id readAct = [self makeContextualActionWithStyle:0
                                               title:readTitle
                                               color:th.accentColor
                                                icon:readIcon
                                             handler:^{
        [self toggleReadForDialog:retainedItem];
    }];

    BOOL isPinned = item.pinned;
    NSString *pinTitle = isPinned ? MGLocOr(@"Chat.Unpin", @"Unpin") : MGLocOr(@"Chat.Pin", @"Pin");
    UIColor *pinColor = MGThemeSwipeColor(th, @"swipePinColor", 0x00C900);
    id pinAct = [self makeContextualActionWithStyle:0
                                              title:pinTitle
                                              color:pinColor
                                               icon:(isPinned ? MGIconContextUnpin : MGIconContextPin)
                                            handler:^{
        [self togglePinForDialog:retainedItem];
    }];

    NSMutableArray *acts = [NSMutableArray array];
    if (readAct) [acts addObject:readAct];
    if (pinAct) [acts addObject:pinAct];
    return [self makeSwipeConfigurationWithActions:acts performsFullSwipe:YES];
}

/* iOS 11+ Trailing Swipe: Mute/Unmute, Archive/Unarchive, Delete */
- (id)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    MGDialogItem *item = [self dialogAtTableIndexPath:indexPath];
    if (!item) return nil;
    MGTheme *th = [MGTheme current];

    MGDialogItem *retainedItem = [[item retain] autorelease];
    NSIndexPath *ipCopy = [[indexPath copy] autorelease];

    UIColor *delColor = MGThemeSwipeColor(th, @"swipeDestructiveColor", 0xFF3824);
    id delAct = [self makeContextualActionWithStyle:1 /* UIContextualActionStyleDestructive */
                                              title:MGLoc(@"Common.Delete")
                                              color:delColor
                                               icon:MGIconContextDelete
                                            handler:^{
        [self confirmDeleteDialog:retainedItem atIndexPath:ipCopy];
    }];

    BOOL isArchived = (item.folderId == 1);
    NSString *archTitle = isArchived ? MGLoc(@"Chat.Unarchive") : MGLoc(@"Chat.Archive");
    UIColor *archColor = MGThemeSwipeColor(th, @"swipeArchiveColor", 0xBCBCC3);
    id archAct = [self makeContextualActionWithStyle:0
                                               title:archTitle
                                               color:archColor
                                                icon:MGIconArchive
                                             handler:^{
        [self toggleArchiveForDialog:retainedItem folderId:(isArchived ? 0 : 1)];
    }];

    BOOL isMuted = item.muted;
    NSString *muteTitle = isMuted ? MGLoc(@"Chat.Unmute") : MGLoc(@"Chat.Mute");
    UIColor *muteColor = MGThemeSwipeColor(th, @"swipeMuteColor", 0xF09A37);
    id muteAct = [self makeContextualActionWithStyle:0
                                               title:muteTitle
                                               color:muteColor
                                                icon:(isMuted ? MGIconProfileUnmute : MGIconProfileMute)
                                             handler:^{
        [self toggleMuteForDialog:retainedItem];
    }];

    /* Order is reversed visually: index 0 appears at far right edge */
    NSMutableArray *acts = [NSMutableArray array];
    if (delAct) [acts addObject:delAct];
    if (archAct) [acts addObject:archAct];
    if (muteAct) [acts addObject:muteAct];
    return [self makeSwipeConfigurationWithActions:acts performsFullSwipe:NO];
}

/* iOS 8-10 fallback using UITableViewRowAction */
- (NSArray *)tableView:(UITableView *)tableView editActionsForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([MGPlatform isAtLeastIOS:11 minor:0]) return nil;
    Class cls = NSClassFromString(@"UITableViewRowAction");
    if (!cls) return nil;
    SEL createSel = NSSelectorFromString(@"rowActionWithStyle:title:handler:");
    if (![cls respondsToSelector:createSel]) return nil;

    MGDialogItem *item = [self dialogAtTableIndexPath:indexPath];
    if (!item) return nil;
    MGTheme *th = [MGTheme current];
    MGDialogItem *retainedItem = [[item retain] autorelease];
    NSIndexPath *ipCopy = [[indexPath copy] autorelease];

    typedef id (*RowActFn)(id, SEL, NSInteger, NSString *, void (^)(id, NSIndexPath *));
    RowActFn fn = (RowActFn)objc_msgSend;

    id delAct = fn(cls, createSel, 0 /* Destructive */, MGLoc(@"Common.Delete"), ^(id a, NSIndexPath *ip) {
        (void)a; (void)ip;
        [tableView setEditing:NO animated:YES];
        [self confirmDeleteDialog:retainedItem atIndexPath:ipCopy];
    });
    if (delAct) [delAct performSelector:@selector(setBackgroundColor:) withObject:MGThemeSwipeColor(th, @"swipeDestructiveColor", 0xFF3824)];

    BOOL isArchived = (item.folderId == 1);
    id archAct = fn(cls, createSel, 1 /* Normal */, isArchived ? MGLoc(@"Chat.Unarchive") : MGLoc(@"Chat.Archive"), ^(id a, NSIndexPath *ip) {
        (void)a; (void)ip;
        [tableView setEditing:NO animated:YES];
        [self toggleArchiveForDialog:retainedItem folderId:(isArchived ? 0 : 1)];
    });
    if (archAct) [archAct performSelector:@selector(setBackgroundColor:) withObject:MGThemeSwipeColor(th, @"swipeArchiveColor", 0xBCBCC3)];

    BOOL isMuted = item.muted;
    id muteAct = fn(cls, createSel, 1 /* Normal */, isMuted ? MGLoc(@"Chat.Unmute") : MGLoc(@"Chat.Mute"), ^(id a, NSIndexPath *ip) {
        (void)a; (void)ip;
        [tableView setEditing:NO animated:YES];
        [self toggleMuteForDialog:retainedItem];
    });
    if (muteAct) [muteAct performSelector:@selector(setBackgroundColor:) withObject:MGThemeSwipeColor(th, @"swipeMuteColor", 0xF09A37)];

    BOOL isPinned = item.pinned;
    id pinAct = fn(cls, createSel, 1 /* Normal */, isPinned ? MGLocOr(@"Chat.Unpin", @"Unpin") : MGLocOr(@"Chat.Pin", @"Pin"), ^(id a, NSIndexPath *ip) {
        (void)a; (void)ip;
        [tableView setEditing:NO animated:YES];
        [self togglePinForDialog:retainedItem];
    });
    if (pinAct) [pinAct performSelector:@selector(setBackgroundColor:) withObject:MGThemeSwipeColor(th, @"swipePinColor", 0x00C900)];

    NSMutableArray *acts = [NSMutableArray array];
    if (delAct) [acts addObject:delAct];
    if (archAct) [acts addObject:archAct];
    if (muteAct) [acts addObject:muteAct];
    if (pinAct) [acts addObject:pinAct];
    return acts;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    if (editingStyle == UITableViewCellEditingStyleDelete && !_isSearching) {
        MGDialogItem *item = [self dialogAtTableIndexPath:indexPath];
        if (!item) return;
        [self confirmDeleteDialog:item atIndexPath:indexPath];
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)indexPath;
    return MGLoc(@"Common.Delete");
}

#pragma mark - Dialog Actions

- (void)toggleArchiveForDialog:(MGDialogItem *)item folderId:(int32_t)targetFid {
    if (!item) return;
    [MGPlatform triggerSelectionHaptic];
    [[MGSession shared] setFolderId:targetFid forDialog:item completion:^(NSString *error) {
        if (error.length) {
            NSLog(@"[MGChatList] folder change error: %@", error);
        }
    }];
}

- (void)toggleMuteForDialog:(MGDialogItem *)item {
    if (!item) return;
    [MGPlatform triggerSelectionHaptic];
    [[MGSession shared] setMuted:!item.muted forDialog:item completion:^(NSString *error) {
        if (error.length) {
            NSLog(@"[MGChatList] mute error: %@", error);
        }
    }];
}

- (void)togglePinForDialog:(MGDialogItem *)item {
    if (!item) return;
    [MGPlatform triggerSelectionHaptic];
    SEL pinSel = NSSelectorFromString(@"toggleDialogPin:pinned:completion:");
    if ([[MGSession shared] respondsToSelector:pinSel]) {
        typedef void (*PinFn)(id, SEL, MGDialogItem *, BOOL, void (^)(NSString *));
        ((PinFn)objc_msgSend)([MGSession shared], pinSel, item, !item.pinned, ^(NSString *error) {
            if (error.length) NSLog(@"[MGChatList] pin error: %@", error);
        });
    } else {
        NSLog(@"[MGChatList] toggleDialogPin:pinned:completion: not implemented yet");
    }
}

- (void)toggleReadForDialog:(MGDialogItem *)item {
    if (!item) return;
    [MGPlatform triggerSelectionHaptic];
    BOOL markUnread = (item.unreadCount == 0);
    SEL unreadSel = NSSelectorFromString(@"markDialogUnread:unread:completion:");
    if ([[MGSession shared] respondsToSelector:unreadSel]) {
        typedef void (*UnreadFn)(id, SEL, MGDialogItem *, BOOL, void (^)(NSString *));
        ((UnreadFn)objc_msgSend)([MGSession shared], unreadSel, item, markUnread, ^(NSString *error) {
            if (error.length) NSLog(@"[MGChatList] unread error: %@", error);
        });
    } else if (!markUnread) {
        [[MGSession shared] markReadForDialog:item maxMsgId:item.topMsgId];
    } else {
        NSLog(@"[MGChatList] markDialogUnread:unread:completion: not implemented yet");
    }
}

- (void)performDeleteDialog:(MGDialogItem *)item revoke:(BOOL)revoke {
    if (!item) return;
    [MGPlatform triggerImpactHaptic];
    SEL delSel = NSSelectorFromString(@"deleteDialogHistory:revoke:completion:");
    if ([[MGSession shared] respondsToSelector:delSel]) {
        typedef void (*DelFn)(id, SEL, MGDialogItem *, BOOL, void (^)(NSString *));
        ((DelFn)objc_msgSend)([MGSession shared], delSel, item, revoke, ^(NSString *error) {
            if (error.length) {
                [MGAlertSheet showInfoTitle:MGLocOr(@"Common.Error", @"Error")
                                    message:error
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view];
            }
        });
    } else if ([item isGroupChat] || [item isBroadcastChannel]) {
        [[MGSession shared] leaveDialog:item completion:^(NSString *error) {
            if (error.length) {
                [MGAlertSheet showInfoTitle:MGLocOr(@"Common.Error", @"Error")
                                    message:error
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view];
            }
        }];
    } else {
        [MGAlertSheet showInfoTitle:MGLoc(@"Common.Delete")
                            message:MGLocOr(@"Chat.DeleteUnavailable", @"Delete history is not available in this build yet.")
                            okTitle:MGLoc(@"Common.OK")
                             inView:self.view];
    }
}

- (void)confirmDeleteDialog:(MGDialogItem *)item atIndexPath:(NSIndexPath *)ip {
    if (!item) return;
    [_actionDialog release];
    _actionDialog = [item retain];

    BOOL isPrivate = (item.peerType == 1);
    NSString *title = [NSString stringWithFormat:@"%@ \"%@\"?", MGLoc(@"Common.Delete"), item.title ? item.title : @""];
    UIActionSheet *sheet = nil;
    if (isPrivate) {
        sheet = [[UIActionSheet alloc] initWithTitle:title
                                            delegate:self
                                   cancelButtonTitle:MGLoc(@"Common.Cancel")
                              destructiveButtonTitle:MGLocOr(@"Chat.DeleteForEveryone", @"Delete for Everyone")
                                   otherButtonTitles:MGLocOr(@"Chat.DeleteForMe", @"Delete for Me"), nil];
    } else {
        sheet = [[UIActionSheet alloc] initWithTitle:title
                                            delegate:self
                                   cancelButtonTitle:MGLoc(@"Common.Cancel")
                              destructiveButtonTitle:MGLoc(@"Common.Delete")
                                   otherButtonTitles:nil];
    }
    sheet.tag = MGActionSheetTagConfirmDelete;
    if ([MGPlatform isPad] && ip) {
        CGRect cellRect = [_tableView rectForRowAtIndexPath:ip];
        [sheet showFromRect:cellRect inView:_tableView animated:YES];
    } else {
        [sheet showInView:self.view];
    }
    [sheet release];
}

- (void)onChatListLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan) return;
    if (_isSearching || _tableView.editing) return;
    CGPoint pt = [gr locationInView:_tableView];
    NSIndexPath *ip = [_tableView indexPathForRowAtPoint:pt];
    MGDialogItem *item = [self dialogAtTableIndexPath:ip];
    if (!item) return;

    [MGPlatform triggerImpactHaptic];
    [_actionDialog release];
    _actionDialog = [item retain];

    BOOL isUnread = (item.unreadCount != 0);
    BOOL isPinned = item.pinned;
    BOOL isMuted = item.muted;
    BOOL isArchived = (item.folderId == 1);

    NSString *readTitle = isUnread ? MGLocOr(@"Chat.Read", @"Mark as Read") : MGLocOr(@"Chat.Unread", @"Mark as Unread");
    NSString *pinTitle = isPinned ? MGLocOr(@"Chat.Unpin", @"Unpin") : MGLocOr(@"Chat.Pin", @"Pin");
    NSString *muteTitle = isMuted ? MGLoc(@"Chat.Unmute") : MGLoc(@"Chat.Mute");
    NSString *archTitle = isArchived ? MGLoc(@"Chat.Unarchive") : MGLoc(@"Chat.Archive");

    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:item.title
                                                       delegate:self
                                              cancelButtonTitle:nil
                                         destructiveButtonTitle:MGLoc(@"Common.Delete")
                                              otherButtonTitles:readTitle, pinTitle, muteTitle, archTitle, MGLoc(@"Common.Cancel"), nil];
    sheet.cancelButtonIndex = 5;
    sheet.tag = MGActionSheetTagLongPress;

    [_actionSheetKeys release];
    _actionSheetKeys = [[NSArray alloc] initWithObjects:@"delete", @"read", @"pin", @"mute", @"archive", @"cancel", nil];

    if ([MGPlatform isPad]) {
        CGRect cellRect = [_tableView rectForRowAtIndexPath:ip];
        [sheet showFromRect:cellRect inView:_tableView animated:YES];
    } else {
        [sheet showInView:self.view];
    }
    [sheet release];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (sheet.tag == MGActionSheetTagConfirmDelete) {
        MGDialogItem *item = [[_actionDialog retain] autorelease];
        [_actionDialog release];
        _actionDialog = nil;
        if (!item || buttonIndex == (NSInteger)sheet.cancelButtonIndex) return;
        BOOL isPrivate = (item.peerType == 1);
        if (isPrivate) {
            if (buttonIndex == (NSInteger)sheet.destructiveButtonIndex) {
                [self performDeleteDialog:item revoke:YES];
            } else {
                [self performDeleteDialog:item revoke:NO];
            }
        } else if (buttonIndex == (NSInteger)sheet.destructiveButtonIndex) {
            [self performDeleteDialog:item revoke:NO];
        }
        return;
    }

    if (sheet.tag == MGActionSheetTagLongPress) {
        MGDialogItem *item = [[_actionDialog retain] autorelease];
        [_actionDialog release];
        _actionDialog = nil;
        NSArray *keys = [[_actionSheetKeys retain] autorelease];
        [_actionSheetKeys release];
        _actionSheetKeys = nil;

        if (!item || buttonIndex == (NSInteger)sheet.cancelButtonIndex) return;
        if (buttonIndex < 0 || buttonIndex >= (NSInteger)keys.count) return;
        NSString *key = [keys objectAtIndex:(NSUInteger)buttonIndex];
        if ([key isEqualToString:@"read"]) {
            [self toggleReadForDialog:item];
        } else if ([key isEqualToString:@"pin"]) {
            [self togglePinForDialog:item];
        } else if ([key isEqualToString:@"mute"]) {
            [self toggleMuteForDialog:item];
        } else if ([key isEqualToString:@"archive"]) {
            [self toggleArchiveForDialog:item folderId:(item.folderId == 1 ? 0 : 1)];
        } else if ([key isEqualToString:@"delete"]) {
            [self confirmDeleteDialog:item atIndexPath:nil];
        }
    }
}

#pragma mark - Scroll & Pull-Down Collapsible Search

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    (void)scrollView;
    if ([_searchField isFirstResponder]) {
        [_searchField resignFirstResponder];
    }
}

- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)targetContentOffset {
    (void)velocity;
    if (_isSearching || [_searchField isFirstResponder]) return;
    CGFloat scrollH = MGChatListSearchScrollHeight(scrollView.bounds.size.width);
    CGFloat minY = -scrollView.contentInset.top;
    CGFloat snapMax = minY + scrollH;
    CGFloat ty = targetContentOffset->y;
    if (ty > minY && ty < snapMax) {
        CGFloat mid = minY + scrollH * 0.5f;
        if (ty < mid) {
            targetContentOffset->y = minY;
            _searchBarVisible = YES;
        } else {
            targetContentOffset->y = snapMax;
            _searchBarVisible = NO;
        }
        [self updateSearchTriggerIcon];
    }
}

- (void)flushDeferredReloadIfNeeded {
    if (!_needsReloadAfterScroll) return;
    if (_tableView.isDragging || _tableView.isDecelerating) return;
    if (!self.isViewLoaded || self.view.window == nil) return;
    _needsReloadAfterScroll = NO;
    [_allDialogs release];
    _allDialogs = [[[MGSession shared] cachedDialogs] retain];
    [self populateFoldersAnimated:NO];
    [self applyFilter];
    [self updateSubtitle];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    (void)scrollView;
    if (!decelerate) [self flushDeferredReloadIfNeeded];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    (void)scrollView;
    [self flushDeferredReloadIfNeeded];
}

#pragma mark - Selection

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)indexPath;
    if ([cell isKindOfClass:[MGChatListCell class]] || [cell isKindOfClass:[MGArchiveRowCell class]]) {
        cell.backgroundColor = cell.contentView.backgroundColor;
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [_searchField resignFirstResponder];
    if (!_isSearching) {
        if ([self showsArchiveRow] && indexPath.row == 0) {
            MGChatListViewController *vc = [[MGChatListViewController alloc] initWithArchiveMode:YES];
            if (self.navigationController) {
                [self.navigationController pushViewController:vc animated:YES];
            } else {
                UINavigationController *nav = [[[UINavigationController alloc] initWithRootViewController:vc] autorelease];
                [self presentViewController:nav animated:YES completion:nil];
            }
            [vc release];
            return;
        }
        MGDialogItem *item = [self dialogAtTableIndexPath:indexPath];
        if (!item) return;
        MGChatViewController *vc = [[MGChatViewController alloc] initWithDialog:item];
        [self.navigationController pushViewController:vc animated:YES];
        [vc release];
        return;
    }

    NSArray *secs = [self activeSearchSections];
    if (indexPath.section < 0 || indexPath.section >= (NSInteger)secs.count) return;
    NSDictionary *sec = [secs objectAtIndex:(NSUInteger)indexPath.section];
    NSArray *items = [sec objectForKey:@"items"];
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)items.count) return;
    if ([[sec objectForKey:@"kind"] isEqualToString:@"msg"]) {
        MGSearchMessageHit *hit = [items objectAtIndex:(NSUInteger)indexPath.row];
        if (!hit || !hit.dialog) return;
        MGChatViewController *vc = [[MGChatViewController alloc] initWithDialog:hit.dialog targetMessageId:hit.message ? hit.message.msgId : 0];
        [self.navigationController pushViewController:vc animated:YES];
        [vc release];
    } else {
        MGDialogItem *peer = [items objectAtIndex:(NSUInteger)indexPath.row];
        if (!peer) return;
        MGChatViewController *vc = [[MGChatViewController alloc] initWithDialog:peer];
        [self.navigationController pushViewController:vc animated:YES];
        [vc release];
    }
}

@end
