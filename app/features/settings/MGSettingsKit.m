#import "MGSettingsKit.h"
#import "MGAlertSheet.h"
#import "MGAnimation.h"
#import "MGBubbleCache.h"
#import "MGLiquidGlassView.h"
#import "MGPlatform.h"
#import "MGSpring.h"
#include <objc/message.h>

static void MGSetEnableFullScreenLayout(UIViewController *vc) {
    SEL sel = NSSelectorFromString(@"enableFullScreenLayoutForViewController:");
    if ([MGPlatform respondsToSelector:sel]) {
        ((void (*)(id, SEL, id))objc_msgSend)([MGPlatform class], sel, vc);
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
    SEL extSel = NSSelectorFromString(@"setExtendedLayoutIncludesOpaqueBars:");
    if ([vc respondsToSelector:extSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, extSel, YES);
    }
}

static CGFloat MGSetPx(void) {
    CGFloat s = [UIScreen mainScreen].scale;
    return (s > 0.0f) ? (1.0f / s) : 1.0f;
}

static CGFloat MGSetRowHeightForRow(MGSetRow *row) {
    return (row && row.subtitle.length > 0) ? 60.0f : 52.0f;
}

#pragma mark - MGSetRow

@implementation MGSetRow
@synthesize kind = _kind, tag = _tag, title = _title, detail = _detail, subtitle = _subtitle;
@synthesize hasIcon = _hasIcon, icon = _icon, iconColor = _iconColor;
@synthesize switchOn = _switchOn, checked = _checked, disabled = _disabled;
@synthesize onTap = _onTap, onSwitch = _onSwitch;

- (void)dealloc {
    [_title release];
    [_detail release];
    [_subtitle release];
    [_iconColor release];
    [_onTap release];
    [_onSwitch release];
    [super dealloc];
}

+ (instancetype)disclosure:(NSString *)title
                    detail:(NSString *)detail
                      icon:(MGIconKind)icon
                 iconColor:(UIColor *)iconColor
                     onTap:(void (^)(void))onTap {
    MGSetRow *r = [[[MGSetRow alloc] init] autorelease];
    r.kind = MGSetRowDisclosure;
    r.title = title;
    r.detail = detail;
    r.hasIcon = (iconColor != nil);
    r.icon = icon;
    r.iconColor = iconColor;
    r.onTap = onTap;
    return r;
}

+ (instancetype)disclosure:(NSString *)title
                    detail:(NSString *)detail
                     onTap:(void (^)(void))onTap {
    return [self disclosure:title detail:detail icon:0 iconColor:nil onTap:onTap];
}

+ (instancetype)toggle:(NSString *)title
                    on:(BOOL)on
              onSwitch:(void (^)(BOOL on))onSwitch {
    MGSetRow *r = [[[MGSetRow alloc] init] autorelease];
    r.kind = MGSetRowSwitch;
    r.title = title;
    r.switchOn = on;
    r.onSwitch = onSwitch;
    return r;
}

+ (instancetype)action:(NSString *)title
           destructive:(BOOL)destructive
                 onTap:(void (^)(void))onTap {
    MGSetRow *r = [[[MGSetRow alloc] init] autorelease];
    r.kind = destructive ? MGSetRowDestruct : MGSetRowAction;
    r.title = title;
    r.onTap = onTap;
    return r;
}

+ (instancetype)check:(NSString *)title
              checked:(BOOL)checked
                onTap:(void (^)(void))onTap {
    MGSetRow *r = [[[MGSetRow alloc] init] autorelease];
    r.kind = MGSetRowCheck;
    r.title = title;
    r.checked = checked;
    r.onTap = onTap;
    return r;
}

@end

#pragma mark - MGSetSection

@implementation MGSetSection
@synthesize header = _header, footer = _footer, rows = _rows;

- (id)init {
    self = [super init];
    if (self) {
        _rows = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc {
    [_header release];
    [_footer release];
    [_rows release];
    [super dealloc];
}

+ (instancetype)sectionWithHeader:(NSString *)header footer:(NSString *)footer {
    MGSetSection *s = [[[MGSetSection alloc] init] autorelease];
    s.header = header;
    s.footer = footer;
    return s;
}

- (void)addRow:(MGSetRow *)row {
    if (row) [_rows addObject:row];
}

@end

#pragma mark - MGSetCell

@interface MGSetCell : UITableViewCell {
    UIImageView *_cardBgView;
    UIImageView *_highlightView;
    UIView *_botLine;
    UIImageView *_iconView;
    UILabel *_titleLbl;
    UILabel *_subLbl;
    UILabel *_detailLbl;
    UIImageView *_chevView;
    UISwitch *_switchCtrl;
    UIImageView *_checkView;
    UILabel *_secHeaderLbl;
    UILabel *_secFooterLbl;
    MGSetRow *_row;
    BOOL _lastDark;
    BOOL _lastIsFirst;
    BOOL _lastIsLast;
    BOOL _highlightPrepared;
    BOOL _hasChevIcon;
    BOOL _hasCheckIcon;
    BOOL _lastFontNarrow;
    BOOL _hasFont;
}
- (void)bindRow:(MGSetRow *)row
        isFirst:(BOOL)isFirst
         isLast:(BOOL)isLast
          width:(CGFloat)w
      topHeader:(NSString *)topHeader
      topGapH:(CGFloat)topGapH
   bottomFooter:(NSString *)bottomFooter
     botGapH:(CGFloat)botGapH;
@end

@implementation MGSetCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.opaque = YES;
        self.contentView.opaque = YES;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.clipsToBounds = NO;
        self.contentView.clipsToBounds = NO;

        _cardBgView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _cardBgView.userInteractionEnabled = NO;
        _cardBgView.contentMode = UIViewContentModeScaleToFill;
        _cardBgView.opaque = NO;

        _highlightView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _highlightView.userInteractionEnabled = NO;
        _highlightView.alpha = 0.0f;
        _highlightView.hidden = YES;

        _botLine = [[UIView alloc] initWithFrame:CGRectZero];
        _botLine.opaque = YES;
        _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;

        _titleLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLbl.backgroundColor = [UIColor clearColor];
        _titleLbl.lineBreakMode = NSLineBreakByTruncatingTail;

        _subLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        _subLbl.backgroundColor = [UIColor clearColor];
        _subLbl.lineBreakMode = NSLineBreakByTruncatingTail;

        _detailLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        _detailLbl.backgroundColor = [UIColor clearColor];
        _detailLbl.textAlignment = NSTextAlignmentRight;
        _detailLbl.lineBreakMode = NSLineBreakByTruncatingTail;

        _chevView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _chevView.contentMode = UIViewContentModeCenter;

        _switchCtrl = [[UISwitch alloc] initWithFrame:CGRectZero];
        [_switchCtrl addTarget:self action:@selector(onSwitchToggle) forControlEvents:UIControlEventValueChanged];

        _checkView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _checkView.contentMode = UIViewContentModeCenter;

        _secHeaderLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        _secHeaderLbl.backgroundColor = [UIColor clearColor];
        _secHeaderLbl.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
        _secHeaderLbl.numberOfLines = 0;
        _secHeaderLbl.hidden = YES;

        _secFooterLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        _secFooterLbl.backgroundColor = [UIColor clearColor];
        _secFooterLbl.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
        _secFooterLbl.numberOfLines = 0;
        _secFooterLbl.hidden = YES;

        [self.contentView addSubview:_secHeaderLbl];
        [self.contentView addSubview:_secFooterLbl];
        [self.contentView addSubview:_cardBgView];
        [self.contentView addSubview:_highlightView];
        [self.contentView addSubview:_iconView];
        [self.contentView addSubview:_titleLbl];
        [self.contentView addSubview:_subLbl];
        [self.contentView addSubview:_detailLbl];
        [self.contentView addSubview:_chevView];
        [self.contentView addSubview:_switchCtrl];
        [self.contentView addSubview:_checkView];
        [self.contentView addSubview:_botLine];
    }
    return self;
}

- (void)dealloc {
    [_row release];
    [_cardBgView release];
    [_highlightView release];
    [_botLine release];
    [_iconView release];
    [_titleLbl release];
    [_subLbl release];
    [_detailLbl release];
    [_chevView release];
    [_switchCtrl release];
    [_checkView release];
    [_secHeaderLbl release];
    [_secFooterLbl release];
    [super dealloc];
}

- (void)prepareHighlightIfNeeded {
    if (_highlightPrepared) return;
    _highlightPrepared = YES;
    MGTheme *th = [MGTheme current];
    _highlightView.image = nil;
    _highlightView.backgroundColor = th.highlightedBackgroundColor;
    if (_lastIsFirst && _lastIsLast) {
        _highlightView.layer.mask = nil;
        _highlightView.layer.cornerRadius = 26.0f;
        _highlightView.layer.masksToBounds = YES;
    } else if (_lastIsFirst || _lastIsLast) {
        UIRectCorner corners = _lastIsFirst
            ? (UIRectCornerTopLeft | UIRectCornerTopRight)
            : (UIRectCornerBottomLeft | UIRectCornerBottomRight);
        UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:_highlightView.bounds
                                                 byRoundingCorners:corners
                                                       cornerRadii:CGSizeMake(26.0f, 26.0f)];
        CAShapeLayer *mask = [CAShapeLayer layer];
        mask.path = bp.CGPath;
        _highlightView.layer.cornerRadius = 0.0f;
        _highlightView.layer.masksToBounds = NO;
        _highlightView.layer.mask = mask;
    } else {
        _highlightView.layer.mask = nil;
        _highlightView.layer.cornerRadius = 0.0f;
        _highlightView.layer.masksToBounds = NO;
    }
}

- (void)setHighlightVisible:(BOOL)visible animated:(BOOL)animated {
    if (!_row || _row.kind == MGSetRowSwitch || _row.disabled) {
        _highlightView.alpha = 0.0f;
        _highlightView.hidden = YES;
        self.contentView.transform = CGAffineTransformIdentity;
        return;
    }
    BOOL reduceMotion = MGIsReduceMotionEnabled();
    if (visible) {
        [self prepareHighlightIfNeeded];
        _highlightView.hidden = NO;
        _highlightView.alpha = 1.0f;
        if (!reduceMotion) {
            [MGAnimation easeOutDuration:0.10 animations:^{
                self.contentView.transform = CGAffineTransformMakeScale(0.985f, 0.985f);
            } completion:nil];
        }
    } else if (animated) {
        [MGAnimation easeOutDuration:0.24 animations:^{
            _highlightView.alpha = 0.0f;
            self.contentView.transform = CGAffineTransformIdentity;
        } completion:^(BOOL finished) {
            if (finished && _highlightView.alpha < 0.05f) {
                _highlightView.hidden = YES;
            }
        }];
    } else {
        _highlightView.alpha = 0.0f;
        _highlightView.hidden = YES;
        self.contentView.transform = CGAffineTransformIdentity;
    }
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    [self setHighlightVisible:highlighted animated:animated];
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    [super setSelected:selected animated:animated];
    [self setHighlightVisible:(selected || self.highlighted) animated:animated];
}

- (void)onSwitchToggle {
    if (!_row) return;
    _row.switchOn = _switchCtrl.on;
    if (_row.onSwitch) {
        _row.onSwitch(_switchCtrl.on);
    }
}

- (void)bindRow:(MGSetRow *)row
        isFirst:(BOOL)isFirst
         isLast:(BOOL)isLast
          width:(CGFloat)w
      topHeader:(NSString *)topHeader
      topGapH:(CGFloat)topGapH
   bottomFooter:(NSString *)bottomFooter
     botGapH:(CGFloat)botGapH {
    [_row release];
    _row = [row retain];

    MGTheme *th = [MGTheme current];
    BOOL narrow = (w <= 320.0f);
    CGFloat px = MGSetPx();
    CGFloat fontSz = narrow ? 15.5f : 17.0f;
    CGFloat sideInset = MGSetCardSideInset(w);
    CGFloat cardX = sideInset;
    CGFloat cardW = MAX(120.0f, w - sideInset * 2.0f);

    BOOL themeChanged = (_lastDark != th.isDark);
    BOOL shapeChanged = (_lastIsFirst != isFirst || _lastIsLast != isLast);
    _lastDark = th.isDark;
    _lastIsFirst = isFirst;
    _lastIsLast = isLast;
    if (themeChanged || shapeChanged) {
        _highlightPrepared = NO;
    }

    /* Opaque background matches groupedBackgroundColor so CoreAnimation skips
       alpha compositing across every row on iPhone 5c (A6). */
    self.backgroundColor = th.groupedBackgroundColor;
    self.contentView.backgroundColor = th.groupedBackgroundColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    if (!isFirst && !isLast) {
        /* Middle rows are pure solid rectangles — skip stretched image completely! */
        _cardBgView.image = nil;
        _cardBgView.backgroundColor = th.surfaceColor;
    } else {
        _cardBgView.image = [MGBubbleCache settingsCardImageFirst:isFirst last:isLast];
        _cardBgView.backgroundColor = [UIColor clearColor];
    }

    /* Clear any highlight mask only when the shape actually changes */
    if (shapeChanged && _highlightView.layer.mask) {
        _highlightView.layer.mask = nil;
    }
    _highlightView.alpha = 0.0f;
    _highlightView.hidden = YES;

    _botLine.backgroundColor = th.separatorColor;
    _botLine.hidden = isLast;

    BOOL showIcon = row.hasIcon && row.iconColor != nil;
    _iconView.hidden = !showIcon;
    if (showIcon) {
        _iconView.image = [MGBubbleCache settingsBadgeIcon:row.icon badgeColor:row.iconColor];
    }

    if (!_hasFont || _lastFontNarrow != narrow) {
        _hasFont = YES;
        _lastFontNarrow = narrow;
        _titleLbl.font = [MGPlatform systemFontOfSize:fontSz bold:NO];
        _subLbl.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
        _detailLbl.font = [MGPlatform systemFontOfSize:fontSz bold:NO];
    }

    _titleLbl.backgroundColor = [UIColor clearColor];
    _subLbl.backgroundColor = [UIColor clearColor];
    _detailLbl.backgroundColor = [UIColor clearColor];

    _titleLbl.text = row.title ? row.title : @"";
    if (row.kind == MGSetRowDestruct) {
        _titleLbl.textColor = th.destructiveColor;
    } else if (row.kind == MGSetRowAction) {
        _titleLbl.textColor = row.disabled ? th.secondaryTextColor : th.accentColor;
    } else {
        _titleLbl.textColor = row.disabled ? th.secondaryTextColor : th.primaryTextColor;
    }

    BOOL hasSub = (row.subtitle.length > 0);
    _subLbl.hidden = !hasSub;
    _subLbl.text = hasSub ? row.subtitle : @"";
    _subLbl.textColor = th.secondaryTextColor;

    BOOL showDetail = (row.detail.length > 0);
    _detailLbl.hidden = !showDetail;
    _detailLbl.text = showDetail ? row.detail : @"";
    _detailLbl.textColor = th.secondaryTextColor;

    BOOL showChev = (row.kind == MGSetRowDisclosure);
    _chevView.hidden = !showChev;
    if (showChev && (!_hasChevIcon || themeChanged)) {
        _hasChevIcon = YES;
        [MGIconCatalog applyIcon:MGIconDisclosure size:13.0f color:th.disclosureArrowColor toImageView:_chevView];
    }

    BOOL showSwitch = (row.kind == MGSetRowSwitch);
    _switchCtrl.hidden = !showSwitch;
    if (showSwitch) {
        if (_switchCtrl.on != row.switchOn) _switchCtrl.on = row.switchOn;
        _switchCtrl.enabled = !row.disabled;
        if ([_switchCtrl respondsToSelector:@selector(setOnTintColor:)]) {
            _switchCtrl.onTintColor = th.isDark ? MGSetRGB(0x67CE67) : MGSetRGB(0x34C759);
        }
    }

    BOOL showCheck = (row.kind == MGSetRowCheck && row.checked);
    _checkView.hidden = !showCheck;
    if (showCheck && (!_hasCheckIcon || themeChanged)) {
        _hasCheckIcon = YES;
        [MGIconCatalog applyIcon:MGIconCheckmark size:18.0f color:th.accentColor toImageView:_checkView];
    }

    CGFloat h = MGSetRowHeightForRow(row);
    CGFloat cardY = topGapH;
    CGRect cardFrame = CGRectMake(cardX, cardY, cardW, h);
    if (!CGRectEqualToRect(_cardBgView.frame, cardFrame)) {
        _cardBgView.frame = cardFrame;
        _highlightView.frame = cardFrame;
        _highlightPrepared = NO;
    }
    self.contentView.transform = CGAffineTransformIdentity;

    if (topHeader.length > 0 && topGapH > 0.0f) {
        CGFloat padX = cardX + 16.0f;
        CGFloat maxW = MAX(80.0f, w - padX * 2.0f);
        _secHeaderLbl.hidden = NO;
        _secHeaderLbl.text = [topHeader uppercaseString];
        _secHeaderLbl.textColor = th.sectionHeaderTextColor;
        CGSize hsz = [_secHeaderLbl.text sizeWithFont:_secHeaderLbl.font
                                    constrainedToSize:CGSizeMake(maxW, 160.0f)
                                        lineBreakMode:NSLineBreakByWordWrapping];
        _secHeaderLbl.frame = CGRectMake(padX, topGapH - 7.0f - ceilf(hsz.height), maxW, ceilf(hsz.height));
    } else {
        _secHeaderLbl.hidden = YES;
    }

    if (bottomFooter.length > 0 && botGapH > 0.0f) {
        CGFloat padX = cardX + 16.0f;
        CGFloat maxW = MAX(80.0f, w - padX * 2.0f);
        _secFooterLbl.hidden = NO;
        _secFooterLbl.text = bottomFooter;
        _secFooterLbl.textColor = th.sectionHeaderTextColor;
        _secFooterLbl.frame = CGRectMake(padX, cardY + h + 6.0f, maxW, MAX(10.0f, botGapH - 12.0f));
    } else {
        _secFooterLbl.hidden = YES;
    }

    CGFloat iconSz = 30.0f;
    CGFloat textX = showIcon ? (cardX + 56.0f) : (cardX + 16.0f);
    CGFloat innerRight = cardX + cardW - 16.0f;

    if (showIcon) {
        _iconView.frame = CGRectMake(cardX + 14.0f, cardY + floorf((h - iconSz) * 0.5f), iconSz, iconSz);
    }

    CGFloat rightEdge = innerRight;
    if (showSwitch) {
        CGSize swSz = _switchCtrl.bounds.size;
        if (swSz.width < 40.0f) swSz = CGSizeMake(51.0f, 31.0f);
        _switchCtrl.frame = CGRectMake(innerRight - swSz.width, cardY + floorf((h - swSz.height) * 0.5f), swSz.width, swSz.height);
        rightEdge = CGRectGetMinX(_switchCtrl.frame) - 8.0f;
    } else if (showChev) {
        _chevView.frame = CGRectMake(innerRight - 10.0f, cardY + floorf((h - 14.0f) * 0.5f), 12.0f, 14.0f);
        rightEdge = innerRight - 18.0f;
    } else if (showCheck) {
        _checkView.frame = CGRectMake(innerRight - 20.0f, cardY + floorf((h - 20.0f) * 0.5f), 20.0f, 20.0f);
        rightEdge = innerRight - 28.0f;
    }

    CGFloat detailW = 0.0f;
    if (showDetail) {
        CGSize ds = [row.detail sizeWithFont:_detailLbl.font];
        CGFloat maxRatio = narrow ? 0.40f : 0.48f;
        CGFloat maxDW = floorf(MAX(0.0f, rightEdge - textX) * maxRatio);
        detailW = MIN(ceilf(ds.width) + 2.0f, maxDW);
        _detailLbl.frame = CGRectMake(rightEdge - detailW, cardY, detailW, h);
    }

    CGFloat titleW = MAX(40.0f, rightEdge - detailW - (detailW > 0.0f ? 8.0f : 0.0f) - textX);
    if (hasSub) {
        _titleLbl.frame = CGRectMake(textX, cardY + 10.0f, titleW, 21.0f);
        _subLbl.frame = CGRectMake(textX, cardY + 33.0f, titleW, 17.0f);
    } else {
        _titleLbl.frame = CGRectMake(textX, cardY, titleW, h);
    }

    _botLine.frame = CGRectMake(textX, cardY + h - px, MAX(0.0f, innerRight - textX), px);
}

@end

#pragma mark - MGSetBaseViewController

@interface MGSetBaseViewController () <UIActionSheetDelegate> {
    BOOL _hasCustomLeftButton;
    MGIconKind _leftIcon;
    BOOL _hasCustomRightIcon;
    MGIconKind _rightIcon;
    void (^_sheetCallback)(NSInteger idx);
    void (^_confirmCallback)(void);
    UILabel *_toastLabel;
    NSInteger _sheetTagKind;
}
@end

@implementation MGSetBaseViewController

@synthesize navTitle = _navTitle;
@synthesize showBackButton = _showBackButton;

- (id)init {
    self = [super init];
    if (self) {
        _sections = [[NSMutableArray alloc] init];
        _showBackButton = YES;
        self.hidesBottomBarWhenPushed = YES;
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _tableView.dataSource = nil;
    _tableView.delegate = nil;
    [_tableView release];
    [_leftPill release];
    [_titlePill release];
    [_rightPill release];
    [_backButton release];
    [_navTitleLabel release];
    [_rightButton release];
    [_sections release];
    [_navTitle release];
    [_sheetCallback release];
    [_confirmCallback release];
    [_toastLabel release];
    [super dealloc];
}

- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return [MGPlatform isPad] ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskPortrait;
}
- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o {
    return [MGPlatform isPad] ? YES : (o == UIInterfaceOrientationPortrait);
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return [MGTheme current].isDark ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    MGSetEnableFullScreenLayout(self);
    MGTheme *th = [MGTheme current];
    self.view.backgroundColor = th.groupedBackgroundColor;

    /* 1. Full-bleed plain UITableView (zero grouped borders/lines on iOS 10.3.3).
       Section headers & footers are rendered directly inside cells so they NEVER stick. */
    _tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.backgroundColor = th.groupedBackgroundColor;
    _tableView.sectionHeaderHeight = 0.0f;
    _tableView.sectionFooterHeight = 0.0f;
    _tableView.clipsToBounds = YES;
    _tableView.alwaysBounceVertical = YES;
    if ([_tableView respondsToSelector:@selector(setCellLayoutMarginsFollowReadableWidth:)]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(_tableView, @selector(setCellLayoutMarginsFollowReadableWidth:), NO);
    }
    _tableView.tableFooterView = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 1.0f, 0.01f)] autorelease];
    if ([_tableView respondsToSelector:@selector(setEstimatedRowHeight:)]) {
        typedef void (*EstFn)(id, SEL, CGFloat);
        ((EstFn)objc_msgSend)(_tableView, @selector(setEstimatedRowHeight:), 0.0f);
        ((EstFn)objc_msgSend)(_tableView, @selector(setEstimatedSectionHeaderHeight:), 0.0f);
        ((EstFn)objc_msgSend)(_tableView, @selector(setEstimatedSectionFooterHeight:), 0.0f);
    }
    [MGPlatform disableAutomaticInsetsForScrollView:_tableView inViewController:self];
    [self.view addSubview:_tableView];

    /* 2. Floating Telegram-iOS 13.5 MGLiquidGlassView capsule navigation bar */
    _leftPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _leftPill.pillShape = YES;
    _leftPill.cornerRadius = 22.0f;
    [self.view addSubview:_leftPill];

    _backButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _backButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _backButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    [_backButton addTarget:self action:@selector(onBackTap) forControlEvents:UIControlEventTouchUpInside];
    [_leftPill.contentView addSubview:_backButton];
    [MGAnimation attachPressBounceToButton:_backButton targetView:_leftPill];

    _titlePill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _titlePill.pillShape = YES;
    _titlePill.cornerRadius = 22.0f;
    _titlePill.userInteractionEnabled = NO;
    [self.view addSubview:_titlePill];

    _navTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _navTitleLabel.text = _navTitle ? _navTitle : @"";
    _navTitleLabel.textAlignment = NSTextAlignmentCenter;
    _navTitleLabel.backgroundColor = [UIColor clearColor];
    _navTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_titlePill.contentView addSubview:_navTitleLabel];

    _rightPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _rightPill.pillShape = YES;
    _rightPill.cornerRadius = 22.0f;
    _rightPill.hidden = YES;
    [self.view addSubview:_rightPill];

    _rightButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _rightButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _rightButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _rightButton.hidden = YES;
    [_rightPill.contentView addSubview:_rightButton];
    [MGAnimation attachPressBounceToButton:_rightButton targetView:_rightPill];

    _toastLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _toastLabel.hidden = YES;
    _toastLabel.alpha = 0.0f;
    _toastLabel.textAlignment = NSTextAlignmentCenter;
    _toastLabel.textColor = [UIColor whiteColor];
    _toastLabel.backgroundColor = [UIColor colorWithWhite:0.08f alpha:0.88f];
    _toastLabel.font = [MGPlatform systemFontOfSize:13.5f semibold:YES];
    _toastLabel.numberOfLines = 2;
    _toastLabel.layer.cornerRadius = 10.0f;
    _toastLabel.layer.masksToBounds = YES;
    [self.view addSubview:_toastLabel];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applyTheme) name:MGThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onLanguageChanged) name:MGLanguageDidChangeNotification object:nil];

    [self applyTheme];
    [self reloadList];
}

- (void)setShowBackButton:(BOOL)showBackButton {
    _showBackButton = showBackButton;
    if (self.isViewLoaded) {
        [self refreshLeftButtonAppearance];
        [self.view setNeedsLayout];
    }
}

- (void)setNavTitle:(NSString *)navTitle {
    if (_navTitle != navTitle) {
        [_navTitle release];
        _navTitle = [navTitle copy];
    }
    _navTitleLabel.text = _navTitle ? _navTitle : @"";
    if (self.isViewLoaded) {
        [self.view setNeedsLayout];
    }
}

- (void)refreshLeftButtonAppearance {
    MGTheme *th = [MGTheme current];
    if (_hasCustomLeftButton) {
        [MGIconCatalog applyIcon:_leftIcon size:21.0f color:th.primaryTextColor toButton:_backButton];
        _leftPill.hidden = NO;
        _backButton.hidden = NO;
    } else if (_showBackButton) {
        [MGIconCatalog applyIcon:MGIconBack size:22.0f color:th.primaryTextColor toButton:_backButton];
        _leftPill.hidden = NO;
        _backButton.hidden = NO;
    } else {
        _leftPill.hidden = YES;
        _backButton.hidden = YES;
    }
}

- (void)setLeftButtonIcon:(MGIconKind)icon target:(id)target action:(SEL)action {
    _hasCustomLeftButton = YES;
    _leftIcon = icon;
    [_backButton removeTarget:nil action:NULL forControlEvents:UIControlEventTouchUpInside];
    [_backButton setTitle:nil forState:UIControlStateNormal];
    if (target && action) {
        [_backButton addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    }
    [self refreshLeftButtonAppearance];
    if (self.isViewLoaded) [self.view setNeedsLayout];
}

- (void)clearLeftButton {
    _hasCustomLeftButton = NO;
    [_backButton removeTarget:nil action:NULL forControlEvents:UIControlEventTouchUpInside];
    [_backButton addTarget:self action:@selector(onBackTap) forControlEvents:UIControlEventTouchUpInside];
    [self refreshLeftButtonAppearance];
    if (self.isViewLoaded) [self.view setNeedsLayout];
}

- (void)setRightButtonTitle:(NSString *)title target:(id)target action:(SEL)action {
    _hasCustomRightIcon = NO;
    [_rightButton removeTarget:nil action:NULL forControlEvents:UIControlEventTouchUpInside];
    [_rightButton setImage:nil forState:UIControlStateNormal];
    [_rightButton setTitle:title forState:UIControlStateNormal];
    MGTheme *th = [MGTheme current];
    [_rightButton setTitleColor:th.accentColor forState:UIControlStateNormal];
    [_rightButton setTitleColor:[th.accentColor colorWithAlphaComponent:0.45f] forState:UIControlStateHighlighted];
    _rightButton.titleLabel.font = [MGPlatform systemFontOfSize:16.0f semibold:YES];
    _rightButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    if (target && action) [_rightButton addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    BOOL hidden = (title.length == 0);
    _rightButton.hidden = hidden;
    _rightPill.hidden = hidden;
    if (self.isViewLoaded) [self.view setNeedsLayout];
}

- (void)setRightButtonIcon:(MGIconKind)icon target:(id)target action:(SEL)action {
    _hasCustomRightIcon = YES;
    _rightIcon = icon;
    [_rightButton removeTarget:nil action:NULL forControlEvents:UIControlEventTouchUpInside];
    [_rightButton setTitle:nil forState:UIControlStateNormal];
    [MGIconCatalog applyIcon:icon size:22.0f color:[MGTheme current].accentColor toButton:_rightButton];
    _rightButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    if (target && action) [_rightButton addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    _rightButton.hidden = NO;
    _rightPill.hidden = NO;
    if (self.isViewLoaded) [self.view setNeedsLayout];
}

- (void)clearRightButton {
    _hasCustomRightIcon = NO;
    [_rightButton removeTarget:nil action:NULL forControlEvents:UIControlEventTouchUpInside];
    _rightButton.hidden = YES;
    _rightPill.hidden = YES;
}

- (void)onBackTap {
    [self.navigationController popViewControllerAnimated:YES];
}

- (CGFloat)tableBottomInset {
    return [MGPlatform safeAreaInsetsForView:self.view].bottom + 24.0f;
}

- (UIView *)buildTableHeaderViewForWidth:(CGFloat)w {
    (void)w;
    return nil;
}

- (void)rebuildSections {
    [_sections removeAllObjects];
}

- (void)applyTableHeaderForWidth:(CGFloat)w {
    UIView *hdr = [self buildTableHeaderViewForWidth:w];
    if (!hdr) {
        /* Grouped UITableView adds a default 35pt top inset when tableHeaderView is nil. */
        hdr = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, 0.01f)] autorelease];
        hdr.backgroundColor = [UIColor clearColor];
    }
    _tableView.tableHeaderView = hdr;
}

- (void)reloadList {
    [self rebuildSections];
    if (self.isViewLoaded) {
        CGFloat w = self.view.bounds.size.width;
        if (w > 0.0f) {
            [self applyTableHeaderForWidth:w];
        }
        [_tableView reloadData];
    }
}

- (void)applyTheme {
    MGTheme *th = [MGTheme current];
    self.view.backgroundColor = th.groupedBackgroundColor;
    _tableView.backgroundColor = th.groupedBackgroundColor;
    [_leftPill applyTheme];
    [_titlePill applyTheme];
    [_rightPill applyTheme];
    _navTitleLabel.textColor = th.primaryTextColor;
    [self refreshLeftButtonAppearance];
    if (!_rightButton.hidden) {
        if (_hasCustomRightIcon) {
            [MGIconCatalog applyIcon:_rightIcon size:22.0f color:th.accentColor toButton:_rightButton];
        } else if ([_rightButton titleForState:UIControlStateNormal].length > 0) {
            [_rightButton setTitleColor:th.accentColor forState:UIControlStateNormal];
            [_rightButton setTitleColor:[th.accentColor colorWithAlphaComponent:0.45f] forState:UIControlStateHighlighted];
        }
    }
    if ([self respondsToSelector:@selector(setNeedsStatusBarAppearanceUpdate)]) {
        [self performSelector:@selector(setNeedsStatusBarAppearanceUpdate)];
    }
    [_tableView reloadData];
}

- (void)onLanguageChanged {
    [self reloadList];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    if (b.size.width <= 0.0f || b.size.height <= 0.0f) return;

    CGFloat w = b.size.width;
    CGFloat topY = [MGPlatform topBarOriginYForView:self.view];
    BOOL narrow = (w <= 320.0f);
    CGFloat pillH = narrow ? 40.0f : 44.0f;
    CGFloat sidePad = narrow ? 10.0f : 12.0f;
    CGFloat pillGap = 8.0f;

    BOOL showLeft = (_hasCustomLeftButton || _showBackButton);
    _leftPill.hidden = !showLeft;
    _backButton.hidden = !showLeft;
    CGFloat leftW = showLeft ? pillH : 0.0f;
    if (showLeft) {
        _leftPill.pillShape = YES;
        _leftPill.cornerRadius = pillH * 0.5f;
        _leftPill.frame = CGRectMake(sidePad, topY, leftW, pillH);
        [_leftPill layoutIfNeeded];
        _leftPill.contentView.frame = _leftPill.bounds;
        _backButton.frame = _leftPill.bounds;
    }

    BOOL showRight = !_rightButton.hidden;
    _rightPill.hidden = !showRight;
    CGFloat rightW = 0.0f;
    if (showRight) {
        NSString *rt = [_rightButton titleForState:UIControlStateNormal];
        if (rt.length > 0) {
            CGSize ts = [rt sizeWithFont:_rightButton.titleLabel.font];
            rightW = MAX(52.0f, ceilf(ts.width) + 24.0f);
        } else {
            rightW = pillH;
        }
        _rightPill.pillShape = YES;
        _rightPill.cornerRadius = pillH * 0.5f;
        _rightPill.frame = CGRectMake(w - sidePad - rightW, topY, rightW, pillH);
        [_rightPill layoutIfNeeded];
        _rightPill.contentView.frame = _rightPill.bounds;
        _rightButton.frame = _rightPill.bounds;
    }

    UIFont *titleFont = [MGPlatform systemFontOfSize:(narrow ? 16.0f : 17.0f) semibold:YES];
    _navTitleLabel.font = titleFont;
    NSString *titleText = _navTitle ? _navTitle : @"";
    BOOL showTitle = (titleText.length > 0);
    _titlePill.hidden = !showTitle;
    if (showTitle) {
        CGFloat minX = showLeft ? (sidePad + leftW + pillGap) : sidePad;
        CGFloat maxX = showRight ? (w - sidePad - rightW - pillGap) : (w - sidePad);
        CGFloat availW = MAX(48.0f, maxX - minX);
        CGSize tsz = [titleText sizeWithFont:titleFont];
        CGFloat desiredW = MAX(72.0f, ceilf(tsz.width) + 32.0f);
        CGFloat titleW = MIN(desiredW, availW);
        CGFloat centeredX = floorf((w - titleW) * 0.5f);
        CGFloat titleX = MAX(minX, MIN(centeredX, maxX - titleW));
        _titlePill.pillShape = YES;
        _titlePill.cornerRadius = pillH * 0.5f;
        _titlePill.frame = CGRectMake(titleX, topY, titleW, pillH);
        [_titlePill layoutIfNeeded];
        _titlePill.contentView.frame = _titlePill.bounds;
        _navTitleLabel.frame = CGRectMake(16.0f, 0.0f, MAX(16.0f, titleW - 32.0f), pillH);
    }

    /* Full-bleed table scrolls behind floating glass capsules */
    BOOL sizeChanged = (fabsf((float)(_tableView.frame.size.width - b.size.width)) > 0.5f ||
                        fabsf((float)(_tableView.frame.size.height - b.size.height)) > 0.5f);
    _tableView.frame = b;

    CGFloat topInset = topY + pillH + (narrow ? 6.0f : 8.0f);
    UIEdgeInsets ins = UIEdgeInsetsMake(topInset, 0.0f, [self tableBottomInset], 0.0f);
    BOOL insetsChanged = !UIEdgeInsetsEqualToEdgeInsets(_tableView.contentInset, ins);
    if (insetsChanged) {
        _tableView.contentInset = ins;
        _tableView.scrollIndicatorInsets = UIEdgeInsetsMake(topY + pillH, 0.0f, ins.bottom, 0.0f);
    }

    CGFloat topPad = 0.0f;
    (void)topPad;
    if (!_firstLayoutDone || sizeChanged) {
        BOOL wasFirst = !_firstLayoutDone;
        _firstLayoutDone = YES;
        [self applyTableHeaderForWidth:w];
        [_tableView reloadData];
        if (wasFirst) {
            _tableView.contentOffset = CGPointMake(0.0f, -topInset);
        }
    }

    [self.view bringSubviewToFront:_leftPill];
    [self.view bringSubviewToFront:_titlePill];
    [self.view bringSubviewToFront:_rightPill];
    [self.view bringSubviewToFront:_toastLabel];
}

#pragma mark - UITableViewDataSource & Delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    return (NSInteger)_sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    if (section < 0 || section >= (NSInteger)_sections.count) return 0;
    MGSetSection *s = [_sections objectAtIndex:(NSUInteger)section];
    return (NSInteger)s.rows.count;
}

- (CGFloat)sectionTopGapForSection:(NSInteger)section width:(CGFloat)w {
    if (section < 0 || section >= (NSInteger)_sections.count) return 0.0f;
    MGSetSection *s = [_sections objectAtIndex:(NSUInteger)section];
    if (!s.header.length) {
        if (section == 0) return 12.0f;
        MGSetSection *prev = [_sections objectAtIndex:(NSUInteger)(section - 1)];
        return prev.footer.length ? 8.0f : 16.0f;
    }
    CGFloat padX = MGSetCardSideInset(w) + 16.0f;
    UIFont *f = [MGPlatform systemFontOfSize:13.0f bold:NO];
    CGSize sz = [[s.header uppercaseString] sizeWithFont:f
                                       constrainedToSize:CGSizeMake(MAX(100.0f, w - padX * 2.0f), 160.0f)
                                           lineBreakMode:NSLineBreakByWordWrapping];
    return ceilf(sz.height) + ((section == 0) ? 16.0f : 22.0f);
}

- (CGFloat)sectionBottomGapForSection:(NSInteger)section width:(CGFloat)w {
    if (section < 0 || section >= (NSInteger)_sections.count) return 0.0f;
    MGSetSection *s = [_sections objectAtIndex:(NSUInteger)section];
    if (!s.footer.length) return 0.0f;
    CGFloat padX = MGSetCardSideInset(w) + 16.0f;
    UIFont *f = [MGPlatform systemFontOfSize:13.0f bold:NO];
    CGSize sz = [s.footer sizeWithFont:f
                     constrainedToSize:CGSizeMake(MAX(100.0f, w - padX * 2.0f), 260.0f)
                         lineBreakMode:NSLineBreakByWordWrapping];
    return ceilf(sz.height) + 14.0f;
}

- (BOOL)isCustomSectionFirstRow:(NSInteger)section {
    if (section < 0 || section >= (NSInteger)_sections.count) return NO;
    MGSetSection *s = [_sections objectAtIndex:(NSUInteger)section];
    if (s.rows.count == 0) return NO;
    return (((MGSetRow *)[s.rows objectAtIndex:0]).kind == MGSetRowCustom);
}

- (BOOL)isCustomSectionLastRow:(NSInteger)section {
    if (section < 0 || section >= (NSInteger)_sections.count) return NO;
    MGSetSection *s = [_sections objectAtIndex:(NSUInteger)section];
    if (s.rows.count == 0) return NO;
    return (((MGSetRow *)[s.rows lastObject]).kind == MGSetRowCustom);
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    if (![self isCustomSectionFirstRow:section]) return 0.0f;
    return [self sectionTopGapForSection:section width:tableView.bounds.size.width];
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (![self isCustomSectionFirstRow:section]) return nil;
    CGFloat w = tableView.bounds.size.width;
    CGFloat h = [self sectionTopGapForSection:section width:w];
    UIView *v = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, h)] autorelease];
    v.backgroundColor = [MGTheme current].groupedBackgroundColor;
    if (section >= 0 && section < (NSInteger)_sections.count) {
        MGSetSection *s = [_sections objectAtIndex:(NSUInteger)section];
        if (s.header.length) {
            CGFloat padX = MGSetCardSideInset(w) + 16.0f;
            CGFloat maxW = MAX(80.0f, w - padX * 2.0f);
            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(padX, 0.0f, maxW, h - 7.0f)];
            lbl.text = [s.header uppercaseString];
            lbl.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
            lbl.textColor = [MGTheme current].sectionHeaderTextColor;
            lbl.backgroundColor = [UIColor clearColor];
            lbl.numberOfLines = 0;
            [lbl sizeToFit];
            lbl.frame = CGRectMake(padX, h - 7.0f - lbl.bounds.size.height, maxW, lbl.bounds.size.height);
            [v addSubview:lbl];
            [lbl release];
        }
    }
    return v;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    if (![self isCustomSectionLastRow:section]) return 0.0f;
    return [self sectionBottomGapForSection:section width:tableView.bounds.size.width];
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    if (![self isCustomSectionLastRow:section]) return nil;
    CGFloat w = tableView.bounds.size.width;
    CGFloat h = [self sectionBottomGapForSection:section width:w];
    UIView *v = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, h)] autorelease];
    v.backgroundColor = [MGTheme current].groupedBackgroundColor;
    if (section >= 0 && section < (NSInteger)_sections.count) {
        MGSetSection *s = [_sections objectAtIndex:(NSUInteger)section];
        if (s.footer.length) {
            CGFloat padX = MGSetCardSideInset(w) + 16.0f;
            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(padX, 6.0f, MAX(80.0f, w - padX * 2.0f), MAX(10.0f, h - 12.0f))];
            lbl.text = s.footer;
            lbl.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
            lbl.textColor = [MGTheme current].sectionHeaderTextColor;
            lbl.backgroundColor = [UIColor clearColor];
            lbl.numberOfLines = 0;
            [v addSubview:lbl];
            [lbl release];
        }
    }
    return v;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section < 0 || indexPath.section >= (NSInteger)_sections.count) return 52.0f;
    MGSetSection *s = [_sections objectAtIndex:(NSUInteger)indexPath.section];
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)s.rows.count) return 52.0f;
    MGSetRow *r = [s.rows objectAtIndex:(NSUInteger)indexPath.row];
    CGFloat w = tableView.bounds.size.width;
    CGFloat h = MGSetRowHeightForRow(r);
    if (indexPath.row == 0 && r.kind != MGSetRowCustom) {
        h += [self sectionTopGapForSection:indexPath.section width:w];
    }
    if (indexPath.row == (NSInteger)s.rows.count - 1 && r.kind != MGSetRowCustom) {
        h += [self sectionBottomGapForSection:indexPath.section width:w];
    }
    return h;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)indexPath;
    UIColor *bg = [MGTheme current].groupedBackgroundColor;
    cell.backgroundColor = bg;
    cell.contentView.backgroundColor = bg;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"MGSetCell";
    MGSetCell *cell = (MGSetCell *)[tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[[MGSetCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
    }
    MGSetSection *s = [_sections objectAtIndex:(NSUInteger)indexPath.section];
    MGSetRow *r = [s.rows objectAtIndex:(NSUInteger)indexPath.row];
    BOOL isFirst = (indexPath.row == 0);
    BOOL isLast = (indexPath.row == (NSInteger)s.rows.count - 1);
    CGFloat w = tableView.bounds.size.width;
    CGFloat topGap = isFirst ? [self sectionTopGapForSection:indexPath.section width:w] : 0.0f;
    CGFloat botGap = isLast ? [self sectionBottomGapForSection:indexPath.section width:w] : 0.0f;
    [cell bindRow:r
          isFirst:isFirst
           isLast:isLast
            width:w
        topHeader:(isFirst ? s.header : nil)
          topGapH:topGap
     bottomFooter:(isLast ? s.footer : nil)
          botGapH:botGap];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section < 0 || indexPath.section >= (NSInteger)_sections.count) return;
    MGSetSection *s = [_sections objectAtIndex:(NSUInteger)indexPath.section];
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)s.rows.count) return;
    MGSetRow *r = [s.rows objectAtIndex:(NSUInteger)indexPath.row];
    if (r.disabled || r.kind == MGSetRowSwitch) return;
    if (r.onTap) {
        [MGPlatform triggerSelectionHaptic];
        r.onTap();
    }
}

#pragma mark - Sheets & Alerts

- (void)showOptionSheetTitle:(NSString *)title
                     options:(NSArray *)options
                    selected:(NSInteger)selected
                    onSelect:(void (^)(NSInteger index))onSelect {
    [_sheetCallback release];
    _sheetCallback = [onSelect copy];
    _sheetTagKind = 1;
    UIActionSheet *sh = [[UIActionSheet alloc] initWithTitle:title
                                                    delegate:self
                                           cancelButtonTitle:nil
                                      destructiveButtonTitle:nil
                                           otherButtonTitles:nil];
    for (NSInteger i = 0; i < (NSInteger)options.count; ++i) {
        NSString *opt = [options objectAtIndex:(NSUInteger)i];
        NSString *label = (i == selected) ? [NSString stringWithFormat:@"✓ %@", opt] : opt;
        [sh addButtonWithTitle:label];
    }
    NSInteger cancelIdx = [sh addButtonWithTitle:MGSetLoc(@"Cancel", @"Отмена")];
    sh.cancelButtonIndex = cancelIdx;
    [sh showInView:self.view.window ? self.view.window : self.view];
    [sh release];
}

- (void)showConfirmTitle:(NSString *)title
                 message:(NSString *)message
             cancelTitle:(NSString *)cancelTitle
             actionTitle:(NSString *)actionTitle
             destructive:(BOOL)destructive
                onAction:(void (^)(void))onAction {
    [_confirmCallback release];
    _confirmCallback = [onAction copy];
    _sheetTagKind = 2;
    UIActionSheet *sh = [[UIActionSheet alloc] initWithTitle:(message.length ? message : title)
                                                    delegate:self
                                           cancelButtonTitle:(cancelTitle.length ? cancelTitle : MGSetLoc(@"Cancel", @"Отмена"))
                                      destructiveButtonTitle:(destructive ? actionTitle : nil)
                                           otherButtonTitles:(!destructive ? actionTitle : nil), nil];
    [sh showInView:self.view.window ? self.view.window : self.view];
    [sh release];
}

- (void)actionSheet:(UIActionSheet *)actionSheet clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex == actionSheet.cancelButtonIndex) {
        [_sheetCallback release]; _sheetCallback = nil;
        [_confirmCallback release]; _confirmCallback = nil;
        return;
    }
    if (_sheetTagKind == 1) {
        void (^cb)(NSInteger) = [[_sheetCallback copy] autorelease];
        [_sheetCallback release]; _sheetCallback = nil;
        if (cb) cb(buttonIndex);
    } else if (_sheetTagKind == 2) {
        void (^cb)(void) = [[_confirmCallback copy] autorelease];
        [_confirmCallback release]; _confirmCallback = nil;
        if (cb) cb();
    }
}

- (void)showError:(NSString *)error title:(NSString *)title {
    [MGAlertSheet showInfoTitle:(title.length ? title : MGSetLoc(@"Error", @"Ошибка"))
                        message:(error.length ? error : MGSetLoc(@"Unknown error", @"Неизвестная ошибка"))
                        okTitle:@"OK"
                         inView:self.view.window ? self.view.window : self.view];
}

- (void)showInfo:(NSString *)message title:(NSString *)title {
    [MGAlertSheet showInfoTitle:(title.length ? title : @"MuraGram")
                        message:message
                        okTitle:@"OK"
                         inView:self.view.window ? self.view.window : self.view];
}

- (void)showToast:(NSString *)text {
    if (!text.length) return;
    _toastLabel.text = text;
    CGFloat maxW = MAX(140.0f, self.view.bounds.size.width - 48.0f);
    CGSize sz = [text sizeWithFont:_toastLabel.font
                 constrainedToSize:CGSizeMake(maxW - 24.0f, 60.0f)
                     lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat tw = MIN(maxW, ceilf(sz.width) + 28.0f);
    CGFloat th = MAX(34.0f, ceilf(sz.height) + 14.0f);
    _toastLabel.frame = CGRectMake(floorf((self.view.bounds.size.width - tw) * 0.5f),
                                   self.view.bounds.size.height - [self tableBottomInset] - th - 16.0f,
                                   tw, th);
    _toastLabel.hidden = NO;
    _toastLabel.transform = MGIsReduceMotionEnabled() ? CGAffineTransformIdentity : CGAffineTransformMakeTranslation(0.0f, 18.0f);
    _toastLabel.alpha = 0.0f;
    if (MGIsReduceMotionEnabled()) {
        _toastLabel.alpha = 1.0f;
    } else if ([UIView respondsToSelector:@selector(animateWithDuration:delay:usingSpringWithDamping:initialSpringVelocity:options:animations:completion:)]) {
        MGSpringSpec sp = MGSpringInteractive();
        [UIView animateWithDuration:0.32
                              delay:0.0
             usingSpringWithDamping:sp.dampingRatio
              initialSpringVelocity:0.4f
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            _toastLabel.transform = CGAffineTransformIdentity;
            _toastLabel.alpha = 1.0f;
        } completion:nil];
    } else {
        [UIView animateWithDuration:0.24
                              delay:0.0
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            _toastLabel.transform = CGAffineTransformIdentity;
            _toastLabel.alpha = 1.0f;
        } completion:nil];
    }
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideToast) object:nil];
    [self performSelector:@selector(hideToast) withObject:nil afterDelay:1.8];
}

- (void)hideToast {
    [UIView animateWithDuration:0.20 animations:^{
        _toastLabel.alpha = 0.0f;
        if (!MGIsReduceMotionEnabled()) {
            _toastLabel.transform = CGAffineTransformMakeTranslation(0.0f, 10.0f);
        }
    } completion:^(BOOL finished) {
        (void)finished;
        _toastLabel.hidden = YES;
        _toastLabel.transform = CGAffineTransformIdentity;
    }];
}

@end
