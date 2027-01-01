#import "MGSettingsKit.h"
#import "MGAccentColorViewController.h"
#import "MGAnimation.h"
#import "MGAppearanceDetailControllers.h"
#import "MGBubbleCache.h"
#import "MGChatPreviewView.h"
#import "MGPlatform.h"
#import "MGStickersViewController.h"
#import "MGTheme.h"
#import "MGWallpaperViewController.h"

static const NSInteger kMGAppearanceCarouselTag = 8101;
static const NSInteger kMGAppearanceAppIconTag  = 8102;

static NSString *MGThemeDisplayNameForEmoticon(NSString *emoticon) {
    if ([emoticon isEqualToString:@"🎨"]) return MGSetLoc(@"Day Classic", @"Классическая");
    if ([emoticon isEqualToString:@"🏠"]) return MGSetLoc(@"Home", @"Уют");
    if ([emoticon isEqualToString:@"🐤"]) return MGSetLoc(@"Duck", @"Утёнок");
    if ([emoticon isEqualToString:@"☃️"]) return MGSetLoc(@"Arctic", @"Арктика");
    if ([emoticon isEqualToString:@"💎"]) return MGSetLoc(@"Diamond", @"Бриллиант");
    if ([emoticon isEqualToString:@"👩‍🏫"]) return MGSetLoc(@"School", @"Школа");
    if ([emoticon isEqualToString:@"🌷"]) return MGSetLoc(@"Rose", @"Роза");
    if ([emoticon isEqualToString:@"💜"]) return MGSetLoc(@"Lavender", @"Лаванда");
    if ([emoticon isEqualToString:@"🎄"]) return MGSetLoc(@"Festive", @"Праздник");
    if ([emoticon isEqualToString:@"🎮"]) return MGSetLoc(@"Gaming", @"Игра");
    return emoticon.length ? emoticon : MGSetLoc(@"Default", @"Стандартная");
}

static UIColor *MGThemeAccentDotForEmoticon(NSString *emoticon) {
    NSDictionary *spec = [MGTheme previewSpecForEmoticon:emoticon dark:[MGTheme isNightMode]];
    NSNumber *hexNum = [spec objectForKey:@"accent"];
    NSUInteger hex = hexNum ? (NSUInteger)[hexNum unsignedIntValue] : 0x0088FF;
    return MGSetRGB(hex);
}

#pragma mark - MGThemeCarouselCell

@interface MGThemeCarouselCell : UITableViewCell {
    UIImageView *_cardBgView;
    UIScrollView *_scrollView;
    NSMutableArray *_cardButtons;
    NSMutableArray *_cardImages;
    NSMutableArray *_cardTitles;
    NSMutableArray *_cardBorderViews;
    UIView *_botLine;
    NSArray *_emoticons;
    void (^_onSelectTheme)(NSString *emoticon);
}
- (void)bindWithWidth:(CGFloat)w
               isLast:(BOOL)isLast
             onSelect:(void (^)(NSString *emoticon))onSelect;
@end

@implementation MGThemeCarouselCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _cardBgView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _cardBgView.userInteractionEnabled = NO;
        [self.contentView addSubview:_cardBgView];

        _scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
        _scrollView.showsHorizontalScrollIndicator = NO;
        _scrollView.showsVerticalScrollIndicator = NO;
        _scrollView.alwaysBounceHorizontal = YES;
        _scrollView.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_scrollView];

        _botLine = [[UIView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_botLine];

        _cardButtons = [[NSMutableArray alloc] init];
        _cardImages = [[NSMutableArray alloc] init];
        _cardTitles = [[NSMutableArray alloc] init];
        _cardBorderViews = [[NSMutableArray alloc] init];

        /* Put Day Classic (🎨) first like Telegram-iOS-master ThemeCarouselItem */
        NSMutableArray *ordered = [NSMutableArray array];
        NSArray *all = [MGTheme emojiThemeEmoticons];
        if ([all containsObject:@"🎨"]) {
            [ordered addObject:@"🎨"];
        }
        for (NSString *em in all) {
            if (![em isEqualToString:@"🎨"]) {
                [ordered addObject:em];
            }
        }
        _emoticons = [ordered retain];

        for (NSUInteger i = 0; i < _emoticons.count; ++i) {
            UIButton *btn = [[UIButton alloc] initWithFrame:CGRectZero];
            btn.tag = (NSInteger)i;
            btn.backgroundColor = [UIColor clearColor];
            [btn addTarget:self action:@selector(onTapCard:) forControlEvents:UIControlEventTouchUpInside];
            [_scrollView addSubview:btn];
            [_cardButtons addObject:btn];
            [btn release];

            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectZero];
            /* Corners are already baked into themeCardImageForEmoticon — skip offscreen masksToBounds. */
            iv.userInteractionEnabled = NO;
            [btn addSubview:iv];
            [_cardImages addObject:iv];
            [iv release];

            UIView *bv = [[UIView alloc] initWithFrame:CGRectZero];
            bv.userInteractionEnabled = NO;
            bv.backgroundColor = [UIColor clearColor];
            bv.layer.cornerRadius = 16.0f;
            [btn addSubview:bv];
            [_cardBorderViews addObject:bv];
            [bv release];

            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectZero];
            lbl.backgroundColor = [UIColor clearColor];
            lbl.textAlignment = NSTextAlignmentCenter;
            lbl.lineBreakMode = NSLineBreakByTruncatingTail;
            [btn addSubview:lbl];
            [_cardTitles addObject:lbl];
            [lbl release];

            [MGAnimation attachPressBounceToButton:btn targetView:iv];
        }
    }
    return self;
}

- (void)dealloc {
    [_cardBgView release];
    [_scrollView release];
    [_cardButtons release];
    [_cardImages release];
    [_cardTitles release];
    [_cardBorderViews release];
    [_botLine release];
    [_emoticons release];
    [_onSelectTheme release];
    [super dealloc];
}

- (void)onTapCard:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)_emoticons.count) return;
    NSString *em = [_emoticons objectAtIndex:(NSUInteger)sender.tag];
    [MGPlatform triggerSelectionHaptic];
    if ((NSUInteger)sender.tag < _cardImages.count && [MGTheme animationsEnabled]) {
        UIView *iv = [_cardImages objectAtIndex:(NSUInteger)sender.tag];
        [MGAnimation bounceView:iv scale:1.06f duration:0.26];
    }
    if (_onSelectTheme) {
        _onSelectTheme(em);
    }
}

- (void)bindWithWidth:(CGFloat)w
               isLast:(BOOL)isLast
             onSelect:(void (^)(NSString *emoticon))onSelect {
    [_onSelectTheme release];
    _onSelectTheme = [onSelect copy];

    MGTheme *th = [MGTheme current];
    NSString *activeEm = [MGTheme currentEmoticon];
    CGFloat side = MGSetCardSideInset(w);
    CGFloat cardW = MAX(120.0f, w - side * 2.0f);
    CGFloat cellH = 144.0f;
    CGFloat px = [MGPlatform hairlineWidth];

    _cardBgView.backgroundColor = [UIColor clearColor];
    _cardBgView.opaque = NO;
    _cardBgView.image = [MGBubbleCache settingsCardImageFirst:YES last:isLast];
    _cardBgView.frame = CGRectMake(side, 0.0f, cardW, cellH);

    _scrollView.frame = CGRectMake(side, 0.0f, cardW, cellH);
    _scrollView.backgroundColor = [UIColor clearColor];
    _botLine.backgroundColor = th.separatorColor;
    _botLine.hidden = isLast;
    _botLine.frame = CGRectMake(side + 16.0f, cellH - px, MAX(0.0f, cardW - 32.0f), px);

    CGFloat itemW = 76.0f;
    CGFloat itemH = 106.0f;
    CGFloat gap = 10.0f;
    CGFloat startX = 12.0f;
    CGFloat curX = startX;
    CGFloat selectedMidX = -1.0f;

    for (NSUInteger i = 0; i < _emoticons.count; ++i) {
        NSString *em = [_emoticons objectAtIndex:i];
        BOOL sel = [activeEm isEqualToString:em];
        if (sel) selectedMidX = curX + itemW * 0.5f;

        UIButton *btn = [_cardButtons objectAtIndex:i];
        btn.frame = CGRectMake(curX, 10.0f, itemW, itemH + 20.0f);

        UIImageView *iv = [_cardImages objectAtIndex:i];
        iv.frame = CGRectMake(0.0f, 0.0f, itemW, itemH);
        iv.image = [MGChatPreviewView themeCardImageForEmoticon:em
                                                       selected:NO
                                                           size:CGSizeMake(itemW, itemH)];

        UIView *bv = [_cardBorderViews objectAtIndex:i];
        bv.frame = iv.frame;
        UIColor *accent = MGThemeAccentDotForEmoticon(em);
        if (sel) {
            bv.layer.borderWidth = 2.0f;
            bv.layer.borderColor = accent.CGColor;
        } else {
            bv.layer.borderWidth = 0.0f;
            bv.layer.borderColor = [UIColor clearColor].CGColor;
        }

        UILabel *lbl = [_cardTitles objectAtIndex:i];
        lbl.frame = CGRectMake(-2.0f, itemH + 4.0f, itemW + 4.0f, 16.0f);
        lbl.text = MGThemeDisplayNameForEmoticon(em);
        lbl.font = [MGPlatform systemFontOfSize:11.5f semibold:sel];
        lbl.textColor = sel ? th.accentColor : th.secondaryTextColor;

        curX += itemW + gap;
    }

    _scrollView.contentSize = CGSizeMake(curX - gap + startX, cellH);
    if (selectedMidX > 0.0f && _scrollView.contentSize.width > cardW) {
        CGFloat targetX = MAX(0.0f, MIN(_scrollView.contentSize.width - cardW, selectedMidX - cardW * 0.5f));
        if (fabsf((float)(_scrollView.contentOffset.x - targetX)) > cardW * 0.45f) {
            [_scrollView setContentOffset:CGPointMake(targetX, 0.0f) animated:NO];
        }
    }
}

@end

#pragma mark - MGInlineAppIconCell

@interface MGInlineAppIconCell : UITableViewCell {
    UIImageView *_cardBgView;
    MGAppIconGridView *_gridView;
    UIView *_botLine;
}
- (void)bindWithWidth:(CGFloat)w isLast:(BOOL)isLast onSelect:(void (^)(NSString *iconName))onSelect;
@end

@implementation MGInlineAppIconCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _cardBgView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _cardBgView.userInteractionEnabled = NO;
        [self.contentView addSubview:_cardBgView];

        _gridView = [[MGAppIconGridView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_gridView];

        _botLine = [[UIView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_botLine];
    }
    return self;
}

- (void)dealloc {
    [_cardBgView release];
    [_gridView release];
    [_botLine release];
    [super dealloc];
}

- (void)bindWithWidth:(CGFloat)w isLast:(BOOL)isLast onSelect:(void (^)(NSString *iconName))onSelect {
    MGTheme *th = [MGTheme current];
    CGFloat side = MGSetCardSideInset(w);
    CGFloat cardW = MAX(120.0f, w - side * 2.0f);
    CGFloat cardH = [MGAppIconGridView preferredHeightForWidth:cardW];
    CGFloat px = [MGPlatform hairlineWidth];

    _cardBgView.image = [MGBubbleCache settingsCardImageFirst:YES last:isLast];
    _cardBgView.frame = CGRectMake(side, 0.0f, cardW, cardH);
    _gridView.frame = _cardBgView.frame;
    _gridView.onSelectIcon = onSelect;
    [_gridView reloadSelection];

    _botLine.backgroundColor = th.separatorColor;
    _botLine.hidden = isLast;
    _botLine.frame = CGRectMake(side + 16.0f, cardH - px, MAX(0.0f, cardW - 32.0f), px);
}

@end

#pragma mark - MGAppearanceViewController

@interface MGAppearanceViewController : MGSetBaseViewController
@end

@interface MGAppearanceViewController () {
    MGChatPreviewView *_preview;
}
@end

@implementation MGAppearanceViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGSetLoc(@"Appearance", @"Оформление");
        self.showBackButton = YES;
    }
    return self;
}

- (void)dealloc {
    [_preview release];
    [super dealloc];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [MGTheme evaluateAutoNightIfNeeded];
    if (self.isViewLoaded) {
        [self rebuildSections];
        [_tableView reloadData];
        if (_preview) {
            [_preview reloadPreview];
        }
    }
}

- (UIView *)buildTableHeaderViewForWidth:(CGFloat)w {
    CGFloat side = MGSetCardSideInset(w);
    CGFloat topPad = 8.0f;
    CGFloat botPad = 6.0f;
    CGFloat cardW = MAX(120.0f, w - side * 2.0f);
    CGFloat cardH = (w <= 320.0f) ? 156.0f : 186.0f;
    CGFloat totalH = topPad + cardH + botPad;

    UIView *container = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, totalH)] autorelease];
    container.backgroundColor = [UIColor clearColor];

    if (!_preview) {
        _preview = [[MGChatPreviewView alloc] initWithFrame:CGRectMake(side, topPad, cardW, cardH)];
    } else {
        [_preview removeFromSuperview];
        _preview.frame = CGRectMake(side, topPad, cardW, cardH);
    }
    _preview.isListMode = NO;
    _preview.layer.cornerRadius = 26.0f;
    _preview.layer.masksToBounds = YES;
    [_preview reloadPreview];
    [container addSubview:_preview];

    return container;
}

- (NSString *)autoNightSummaryText {
    switch ([MGTheme autoNightMode]) {
        case MGAutoNightSystem:    return MGSetLoc(@"System", @"Системный");
        case MGAutoNightScheduled: return MGSetLoc(@"Scheduled", @"По расписанию");
        case MGAutoNightAutomatic: return MGSetLoc(@"Automatic", @"Автоматически");
        case MGAutoNightOff:
        default:                   return MGSetLoc(@"Off", @"Выкл.");
    }
}

- (NSString *)textSizeSummaryText {
    if ([MGTheme useSystemFontSize]) {
        return MGSetLoc(@"System", @"Системный");
    }
    CGFloat chatSz = [MGTheme chatFontSize];
    CGFloat listSz = [MGTheme listFontSize];
    if (fabsf((float)(chatSz - listSz)) < 0.25f) {
        return [NSString stringWithFormat:@"%.0f pt", chatSz];
    }
    return [NSString stringWithFormat:@"%.0f pt / %.0f pt", chatSz, listSz];
}

- (void)presentCornerRadiusSheet {
    NSArray *options = [NSArray arrayWithObjects:@"8 pt", @"10 pt", @"12 pt", @"14 pt", @"16 pt", nil];
    static const CGFloat kRadii[] = { 8.0f, 10.0f, 12.0f, 14.0f, 16.0f };
    CGFloat current = [MGTheme bubbleCornerRadius];
    NSInteger selected = 4;
    CGFloat bestDiff = 1000.0f;
    for (NSInteger i = 0; i < 5; ++i) {
        CGFloat d = (CGFloat)fabs((double)(current - kRadii[i]));
        if (d < bestDiff) {
            bestDiff = d;
            selected = i;
        }
    }

    __block MGAppearanceViewController *weakSelf = self;
    [self showOptionSheetTitle:MGSetLoc(@"Message Corners", @"Скругление сообщений")
                       options:options
                      selected:selected
                      onSelect:^(NSInteger index) {
        if (index < 0 || index >= 5) return;
        [MGTheme setBubbleCornerRadius:kRadii[index]];
        [weakSelf rebuildSections];
        if (weakSelf->_preview) {
            [weakSelf->_preview reloadPreview];
        }
        [weakSelf->_tableView reloadData];
    }];
}

- (void)rebuildSections {
    [_sections removeAllObjects];

    MGTheme *th = [MGTheme current];
    __block MGAppearanceViewController *weakSelf = self;

    /* Section 1 — Color Theme (Carousel + Chat Background + Accent Color) */
    NSString *themeHeader = [MGTheme isNightMode]
        ? MGSetLoc(@"Night Color Theme", @"Ночная цветовая тема")
        : MGSetLoc(@"Color Theme", @"Цветовая тема");
    MGSetSection *themeSec = [MGSetSection sectionWithHeader:themeHeader footer:nil];

    MGSetRow *carouselRow = [[[MGSetRow alloc] init] autorelease];
    carouselRow.kind = MGSetRowCustom;
    carouselRow.tag = kMGAppearanceCarouselTag;
    [themeSec addRow:carouselRow];

    NSString *wpTitle = [MGTheme wallpaperTitle:[MGTheme wallpaperKind]];
    MGSetRow *wpRow = [MGSetRow disclosure:MGSetLoc(@"Chat Background", @"Фон чатов")
                                    detail:wpTitle
                                      icon:MGIconWallpaper
                                 iconColor:MGSetRGB(0x34C759)
                                     onTap:^{
        MGWallpaperViewController *vc = [[MGWallpaperViewController alloc] init];
        [weakSelf.navigationController pushViewController:vc animated:YES];
        [vc release];
    }];
    [themeSec addRow:wpRow];

    MGSetRow *accentRow = [MGSetRow disclosure:MGSetLoc(@"Accent Color", @"Цвет акцента")
                                        detail:nil
                                          icon:MGIconBrush
                                     iconColor:th.accentColor
                                         onTap:^{
        MGAccentColorViewController *vc = [[MGAccentColorViewController alloc] init];
        [weakSelf.navigationController pushViewController:vc animated:YES];
        [vc release];
    }];
    [themeSec addRow:accentRow];
    [_sections addObject:themeSec];

    /* Section 2 — Night Mode (Night Theme toggle + Auto-Night Mode disclosure) */
    MGSetSection *nightSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Night Mode", @"Ночной режим")
                                                      footer:nil];
    MGSetRow *nightRow = [MGSetRow toggle:MGSetLoc(@"Night Theme", @"Ночная тема")
                                       on:[MGTheme isNightMode]
                                 onSwitch:^(BOOL on) {
        [MGTheme animateThemeTransitionInWindow:weakSelf.view.window];
        [MGTheme setNightMode:on];
    }];
    nightRow.hasIcon = YES;
    nightRow.icon = MGIconMoon;
    nightRow.iconColor = MGSetRGB(0x5E5CE6);
    [nightSec addRow:nightRow];

    MGSetRow *autoNightRow = [MGSetRow disclosure:MGSetLoc(@"Auto-Night Mode", @"Автоночной режим")
                                           detail:[self autoNightSummaryText]
                                             icon:MGIconClockFrame
                                        iconColor:MGSetRGB(0x32ADE6)
                                            onTap:^{
        MGAutoNightViewController *vc = [[MGAutoNightViewController alloc] init];
        [weakSelf.navigationController pushViewController:vc animated:YES];
        [vc release];
    }];
    [nightSec addRow:autoNightRow];
    [_sections addObject:nightSec];

    /* Section 3 — Appearance & Text */
    MGSetSection *textSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Appearance & Text", @"Текст и оформление")
                                                     footer:nil];

    MGSetRow *textSizeRow = [MGSetRow disclosure:MGSetLoc(@"Text Size", @"Размер текста")
                                          detail:[self textSizeSummaryText]
                                            icon:MGIconAppearance
                                       iconColor:MGSetRGB(0x0088FF)
                                           onTap:^{
        MGTextSizeViewController *vc = [[MGTextSizeViewController alloc] init];
        [weakSelf.navigationController pushViewController:vc animated:YES];
        [vc release];
    }];
    [textSec addRow:textSizeRow];

    NSString *cornerText = [NSString stringWithFormat:@"%.0f pt", [MGTheme bubbleCornerRadius]];
    MGSetRow *cornersRow = [MGSetRow disclosure:MGSetLoc(@"Message Corners", @"Скругление сообщений")
                                         detail:cornerText
                                           icon:MGIconGradient
                                      iconColor:MGSetRGB(0xFF9F0A)
                                          onTap:^{
        [weakSelf presentCornerRadiusSheet];
    }];
    [textSec addRow:cornersRow];

    MGSetRow *mergeRow = [MGSetRow toggle:MGSetLoc(@"Adjust Adjacent Corners", @"Сглаживать углы")
                                       on:[MGTheme mergeBubbleCorners]
                                 onSwitch:^(BOOL on) {
        [MGTheme setMergeBubbleCorners:on];
        if (weakSelf->_preview) {
            [weakSelf->_preview reloadPreview];
        }
    }];
    [textSec addRow:mergeRow];

    MGSetRow *animRow = [MGSetRow disclosure:MGSetLoc(@"Animations", @"Анимации")
                                      detail:[MGTheme powerSavingEnabled]
                                        ? MGSetLoc(@"Off", @"Выкл.")
                                        : MGSetLoc(@"On", @"Вкл.")
                                        icon:MGIconPlay
                                   iconColor:MGSetRGB(0xAF52DE)
                                       onTap:^{
        MGAnimationsSettingsViewController *vc = [[MGAnimationsSettingsViewController alloc] init];
        [weakSelf.navigationController pushViewController:vc animated:YES];
        [vc release];
    }];
    [textSec addRow:animRow];

    MGSetRow *stickersRow = [MGSetRow disclosure:MGSetLoc(@"Stickers and Emoji", @"Стикеры и эмодзи")
                                          detail:nil
                                            icon:MGIconEmoji
                                       iconColor:MGSetRGB(0xFF2D55)
                                           onTap:^{
        MGStickersViewController *vc = [[MGStickersViewController alloc] init];
        [weakSelf.navigationController pushViewController:vc animated:YES];
        [vc release];
    }];
    [textSec addRow:stickersRow];
    [_sections addObject:textSec];

    /* Section 4 — App Icon (inline 4-column grid + detail screen option) */
    MGSetSection *iconSec = [MGSetSection sectionWithHeader:MGSetLoc(@"App Icon", @"Иконка приложения")
                                                     footer:nil];
    MGSetRow *iconGridRow = [[[MGSetRow alloc] init] autorelease];
    iconGridRow.kind = MGSetRowCustom;
    iconGridRow.tag = kMGAppearanceAppIconTag;
    [iconSec addRow:iconGridRow];

    NSString *iconDetail = [MGAppIconGridView displayTitleForIconName:[MGTheme selectedAppIconName]];
    MGSetRow *iconAllRow = [MGSetRow disclosure:MGSetLoc(@"App Icon", @"Иконка приложения")
                                         detail:iconDetail
                                          onTap:^{
        MGAppIconViewController *vc = [[MGAppIconViewController alloc] init];
        [weakSelf.navigationController pushViewController:vc animated:YES];
        [vc release];
    }];
    [iconSec addRow:iconAllRow];
    [_sections addObject:iconSec];

    /* Section 5 — Other */
    MGSetSection *otherSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Other", @"Другое")
                                                      footer:MGSetLoc(@"Tap the left or right side of a photo or video to view the previous or next item.",
                                                                      @"Нажмите на левый или правый край фото или видео, чтобы перейти к предыдущему или следующему медиафайлу.")];
    MGSetRow *nextMediaRow = [MGSetRow toggle:MGSetLoc(@"Tap for Next Media", @"Следующее медиа по нажатию")
                                           on:[MGTheme tapNextMedia]
                                     onSwitch:^(BOOL on) {
        [MGTheme setTapNextMedia:on];
    }];
    [otherSec addRow:nextMediaRow];
    [_sections addObject:otherSec];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= 0 && indexPath.section < (NSInteger)_sections.count) {
        MGSetSection *s = [_sections objectAtIndex:(NSUInteger)indexPath.section];
        if (indexPath.row >= 0 && indexPath.row < (NSInteger)s.rows.count) {
            MGSetRow *r = [s.rows objectAtIndex:(NSUInteger)indexPath.row];
            if (r.kind == MGSetRowCustom) {
                if (r.tag == kMGAppearanceCarouselTag) return 144.0f;
                if (r.tag == kMGAppearanceAppIconTag) {
                    CGFloat w = tableView.bounds.size.width;
                    CGFloat cardW = MAX(120.0f, w - MGSetCardSideInset(w) * 2.0f);
                    return [MGAppIconGridView preferredHeightForWidth:cardW];
                }
            }
        }
    }
    return [super tableView:tableView heightForRowAtIndexPath:indexPath];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= 0 && indexPath.section < (NSInteger)_sections.count) {
        MGSetSection *s = [_sections objectAtIndex:(NSUInteger)indexPath.section];
        if (indexPath.row >= 0 && indexPath.row < (NSInteger)s.rows.count) {
            MGSetRow *r = [s.rows objectAtIndex:(NSUInteger)indexPath.row];
            if (r.kind == MGSetRowCustom && r.tag == kMGAppearanceCarouselTag) {
                static NSString *cid = @"MGThemeCarouselCell";
                MGThemeCarouselCell *cell = (MGThemeCarouselCell *)[tableView dequeueReusableCellWithIdentifier:cid];
                if (!cell) {
                    cell = [[[MGThemeCarouselCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
                }
                BOOL isLast = (indexPath.row == (NSInteger)s.rows.count - 1);
                __block MGAppearanceViewController *weakSelf = self;
                [cell bindWithWidth:tableView.bounds.size.width isLast:isLast onSelect:^(NSString *emoticon) {
                    [MGTheme animateThemeTransitionInWindow:weakSelf.view.window];
                    [MGTheme selectEmojiTheme:emoticon];
                }];
                return cell;
            }
            if (r.kind == MGSetRowCustom && r.tag == kMGAppearanceAppIconTag) {
                static NSString *cid = @"MGInlineAppIconCell";
                MGInlineAppIconCell *cell = (MGInlineAppIconCell *)[tableView dequeueReusableCellWithIdentifier:cid];
                if (!cell) {
                    cell = [[[MGInlineAppIconCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
                }
                BOOL isLast = (indexPath.row == (NSInteger)s.rows.count - 1);
                __block MGAppearanceViewController *weakSelf = self;
                [cell bindWithWidth:tableView.bounds.size.width isLast:isLast onSelect:^(NSString *iconName) {
                    [MGAppIconViewController applyAppIconNamed:iconName fromController:weakSelf];
                }];
                return cell;
            }
        }
    }
    return [super tableView:tableView cellForRowAtIndexPath:indexPath];
}

- (void)applyTheme {
    [self rebuildSections];
    [super applyTheme];
    if (_preview) {
        [_preview reloadPreview];
    }
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Appearance", @"Оформление");
    [super onLanguageChanged];
}

@end
