#import "MGSettingsKit.h"
#import "MGAppearanceViewController.h"
#import "MGAnimation.h"
#import "MGAvatarView.h"
#import "MGCallsViewController.h"
#import "MGChatViewController.h"
#import "MGDataAndStorageViewController.h"
#import "MGDevicesViewController.h"
#import "MGEditProfileViewController.h"
#import "MGFoldersViewController.h"
#import "MGIconCatalog.h"
#import "MGLanguageViewController.h"
#import "MGNotificationsViewController.h"
#import "MGPlatform.h"
#import "MGPrivacyViewController.h"
#import "MGProfileViewController.h"
#import "MGSession.h"
#import "MGSpring.h"
#import "MGStickersViewController.h"
#import "MGTheme.h"
#include "mg_qr.h"
#include <objc/message.h>

static NSString *MGSettingsL(NSString *en, NSString *ru) {
    NSString *code = [MGPlatform preferredLanguageCode];
    return [code hasPrefix:@"ru"] ? ru : en;
}

static UIImage *MGSettingsGenerateQRImage(NSString *urlString, CGFloat dim) {
    NSData *data = [urlString dataUsingEncoding:NSUTF8StringEncoding];
    if (!data.length) return nil;
    uint8_t modules[MG_QR_MAX_MODULES];
    int side = 0, mask = 0;
    if (mg_qr_encode_min_version((const uint8_t *)data.bytes, data.length, 4, modules, sizeof(modules), &side, &mask) != MG_OK || side <= 0) {
        return nil;
    }
    const int quiet = 2;
    const int total = side + quiet * 2;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(dim, dim), YES, [UIScreen mainScreen].scale);
    [[UIColor whiteColor] setFill];
    UIRectFill(CGRectMake(0.0f, 0.0f, dim, dim));

    CGFloat mod = dim / (CGFloat)total;
    CGFloat off = (CGFloat)quiet * mod;
    [[UIColor blackColor] setFill];

    int cMin = side / 2 - 2;
    int cMax = side / 2 + 2;
    for (int y = 0; y < side; ++y) {
        for (int x = 0; x < side; ++x) {
            BOOL inTL = (x < 7 && y < 7);
            BOOL inTR = (x >= side - 7 && y < 7);
            BOOL inBL = (x < 7 && y >= side - 7);
            if (inTL || inTR || inBL) continue;
            if (x >= cMin && x <= cMax && y >= cMin && y <= cMax) continue;
            if (modules[y * side + x]) {
                CGRect mr = CGRectMake(off + (CGFloat)x * mod, off + (CGFloat)y * mod, mod + 0.35f, mod + 0.35f);
                [[UIBezierPath bezierPathWithRoundedRect:mr cornerRadius:mod * 0.30f] fill];
            }
        }
    }

    CGPoint finders[3] = {
        CGPointMake(off, off),
        CGPointMake(off + (CGFloat)(side - 7) * mod, off),
        CGPointMake(off, off + (CGFloat)(side - 7) * mod)
    };
    for (int f = 0; f < 3; ++f) {
        CGRect outer = CGRectMake(finders[f].x, finders[f].y, 7.0f * mod, 7.0f * mod);
        CGRect innerW = CGRectInset(outer, mod, mod);
        CGRect innerB = CGRectInset(outer, 2.0f * mod, 2.0f * mod);
        [[UIColor blackColor] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:outer cornerRadius:mod * 1.9f] fill];
        [[UIColor whiteColor] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:innerW cornerRadius:mod * 1.2f] fill];
        [[UIColor blackColor] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:innerB cornerRadius:mod * 0.8f] fill];
    }

    CGFloat badgeD = 5.0f * mod;
    CGRect badgeR = CGRectMake((dim - badgeD) * 0.5f, (dim - badgeD) * 0.5f, badgeD, badgeD);
    [[UIColor whiteColor] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectInset(badgeR, -mod * 0.45f, -mod * 0.45f)] fill];
    [[UIColor blackColor] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:badgeR] fill];
    UIImage *plane = [MGIconCatalog coloredIcon:MGIconMuraGramLogo size:badgeD * 0.62f color:[UIColor whiteColor]];
    if (plane) {
        [plane drawInRect:CGRectMake(CGRectGetMidX(badgeR) - badgeD * 0.31f,
                                     CGRectGetMidY(badgeR) - badgeD * 0.31f,
                                     badgeD * 0.62f, badgeD * 0.62f)];
    }

    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

/* Telegram-iOS-master v13.5 ProfileHeaderLayout for Settings v2:
   Centered 120x120 avatar (96x96 on 320pt), 28pt semibold name (24pt on 320pt),
   16pt regular secondary subtitle (phone / @username). */
@interface MGSettingsHeaderControl : UIControl {
    MGAvatarView *_avatarView;
    UILabel *_nameLabel;
    UILabel *_subLabel;
}
- (void)configureWithName:(NSString *)name
                 subtitle:(NSString *)subtitle
                   peerId:(int64_t)peerId
                    width:(CGFloat)w;
@end

@implementation MGSettingsHeaderControl

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.clipsToBounds = NO;
        self.backgroundColor = [UIColor clearColor];

        _avatarView = [[MGAvatarView alloc] initWithFrame:CGRectZero];
        _avatarView.userInteractionEnabled = NO;
        [self addSubview:_avatarView];

        _nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _nameLabel.backgroundColor = [UIColor clearColor];
        _nameLabel.textAlignment = NSTextAlignmentCenter;
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _nameLabel.userInteractionEnabled = NO;
        [self addSubview:_nameLabel];

        _subLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _subLabel.backgroundColor = [UIColor clearColor];
        _subLabel.textAlignment = NSTextAlignmentCenter;
        _subLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _subLabel.userInteractionEnabled = NO;
        [self addSubview:_subLabel];
    }
    return self;
}

- (void)dealloc {
    [_avatarView release];
    [_nameLabel release];
    [_subLabel release];
    [super dealloc];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    if (MGIsReduceMotionEnabled()) {
        self.alpha = highlighted ? 0.72f : 1.0f;
        return;
    }
    if (highlighted) {
        [MGAnimation easeOutDuration:0.10 animations:^{
            self.transform = CGAffineTransformMakeScale(0.96f, 0.96f);
            self.alpha = 0.84f;
        } completion:nil];
    } else {
        [MGAnimation springDuration:0.32 damping:0.82f velocity:0.35f animations:^{
            self.transform = CGAffineTransformIdentity;
            self.alpha = 1.0f;
        } completion:nil];
    }
}

- (void)configureWithName:(NSString *)name
                 subtitle:(NSString *)subtitle
                   peerId:(int64_t)peerId
                    width:(CGFloat)w {
    MGTheme *th = [MGTheme current];
    BOOL narrow = (w <= 320.0f);
    CGFloat avatarSz = narrow ? 96.0f : 120.0f;
    CGFloat topPad = narrow ? 6.0f : 10.0f;
    CGFloat nameGap = narrow ? 10.0f : 12.0f;
    CGFloat nameFontSz = narrow ? 24.0f : 28.0f;
    CGFloat nameH = narrow ? 30.0f : 34.0f;
    CGFloat subFontSz = narrow ? 14.5f : 16.0f;
    CGFloat subH = narrow ? 19.0f : 21.0f;
    BOOL hasSub = (subtitle.length > 0);
    CGFloat bottomPad = narrow ? 10.0f : 14.0f;

    CGFloat totalH = topPad + avatarSz + nameGap + nameH + (hasSub ? (3.0f + subH) : 0.0f) + bottomPad;
    self.frame = CGRectMake(0.0f, 0.0f, w, totalH);
    self.backgroundColor = [UIColor clearColor];

    CGFloat avatarX = floorf((w - avatarSz) * 0.5f);
    _avatarView.frame = CGRectMake(avatarX, topPad, avatarSz, avatarSz);
    [_avatarView configureWithPeerId:peerId title:(name.length ? name : @"MuraGram") online:NO hasStory:NO];

    CGFloat sidePad = MGSetCardSideInset(w);
    CGFloat textW = MAX(100.0f, w - sidePad * 2.0f);
    CGFloat nameY = topPad + avatarSz + nameGap;
    _nameLabel.text = name.length ? name : @"MuraGram";
    _nameLabel.textColor = th.primaryTextColor;
    _nameLabel.font = [MGPlatform systemFontOfSize:nameFontSz semibold:YES];
    _nameLabel.frame = CGRectMake(sidePad, nameY, textW, nameH);

    _subLabel.hidden = !hasSub;
    _subLabel.text = hasSub ? subtitle : @"";
    _subLabel.textColor = th.secondaryTextColor;
    _subLabel.font = [MGPlatform systemFontOfSize:subFontSz bold:NO];
    _subLabel.frame = CGRectMake(sidePad, nameY + nameH + 3.0f, textW, subH);
}

@end

@interface MGSettingsViewController : MGSetBaseViewController
@end

@interface MGSettingsViewController () {
    NSInteger _devicesCount;
    UIView *_qrOverlay;
    NSString *_qrLinkString;
}
@end

@implementation MGSettingsViewController

- (id)init {
    self = [super init];
    if (self) {
        self.showBackButton = NO;
        self.hidesBottomBarWhenPushed = NO;
        self.navTitle = @"";
        _devicesCount = (NSInteger)[[MGSession shared] cachedAuthorizations].count;
    }
    return self;
}

- (void)dealloc {
    [_qrOverlay removeFromSuperview];
    [_qrOverlay release];
    [_qrLinkString release];
    [super dealloc];
}

- (void)viewDidLoad {
    self.showBackButton = NO;
    self.navTitle = @"";
    [super viewDidLoad];
    SEL fsSel = NSSelectorFromString(@"enableFullScreenLayoutForViewController:");
    if ([MGPlatform respondsToSelector:fsSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)([MGPlatform class], fsSel, self);
    }
    [self setLeftButtonIcon:MGIconQrSmall target:self action:@selector(onQRTap)];
    [self setRightButtonTitle:MGSettingsL(@"Edit", @"Изм.") target:self action:@selector(onEditTap)];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(onProfileOrAvatarChanged) name:MGSessionDialogsDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(onProfileOrAvatarChanged) name:MGSessionAvatarDidDownloadNotification object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.navTitle = @"";
    [self setLeftButtonIcon:MGIconQrSmall target:self action:@selector(onQRTap)];
    [self setRightButtonTitle:MGSettingsL(@"Edit", @"Изм.") target:self action:@selector(onEditTap)];
    [self refreshHeaderAndCounts];
}

- (void)refreshHeaderAndCounts {
    MGSession *sess = [MGSession shared];
    NSInteger cached = (NSInteger)[sess cachedAuthorizations].count;
    if (cached > 0) {
        _devicesCount = cached;
    }
    [self reloadList];

    int64_t selfId = [sess selfUserId];
    if (selfId != 0) {
        [sess ensureAvatarForPeer:selfId];
    }

    __block MGSettingsViewController *weakSelf = self;
    [sess loadAuthorizationsWithCompletion:^(NSArray *sessions, NSString *error) {
        if (!error && sessions && weakSelf) {
            NSInteger newCount = (NSInteger)sessions.count;
            if (newCount != weakSelf->_devicesCount) {
                weakSelf->_devicesCount = newCount;
                [weakSelf reloadList];
            }
        }
    }];
}

- (void)onProfileOrAvatarChanged {
    /* Only refresh the header view when profile/avatar changes — avoid blowing away
       and re-rendering all settings rows on every unrelated dialog notification. */
    if (!self.isViewLoaded || !self.view.window) return;
    CGFloat w = self.view.bounds.size.width;
    if (w > 0.0f && [_tableView.tableHeaderView isKindOfClass:[MGSettingsHeaderControl class]]) {
        MGSession *s = [MGSession shared];
        NSString *name = [s selfDisplayName];
        if (!name.length) name = @"MuraGram";
        [(MGSettingsHeaderControl *)_tableView.tableHeaderView configureWithName:name
                                                                        subtitle:[self formattedSelfSubtitle]
                                                                          peerId:[s selfUserId]
                                                                           width:w];
    }
}

- (void)onLanguageChanged {
    self.navTitle = @"";
    [self setLeftButtonIcon:MGIconQrSmall target:self action:@selector(onQRTap)];
    [self setRightButtonTitle:MGSettingsL(@"Edit", @"Изм.") target:self action:@selector(onEditTap)];
    [super onLanguageChanged];
}

- (void)applyTheme {
    [super applyTheme];
    [self reloadList];
}

- (CGFloat)tableBottomInset {
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self.view];
    mg_ui_metrics m = [MGPlatform metricsForWidth:self.view.bounds.size.width];
    return m.tab_bar_height + safe.bottom + 24.0f;
}

- (NSString *)formattedSelfSubtitle {
    MGSession *s = [MGSession shared];
    NSString *phone = [s selfPhone];
    NSString *uname = [s selfUsername];

    NSString *cleanPhone = @"";
    if (phone.length > 0) {
        cleanPhone = [phone hasPrefix:@"+"] ? phone : [@"+" stringByAppendingString:phone];
    }
    NSString *cleanUser = @"";
    if (uname.length > 0) {
        cleanUser = [uname hasPrefix:@"@"] ? uname : [@"@" stringByAppendingString:uname];
    }

    if (cleanPhone.length > 0 && cleanUser.length > 0) {
        return [NSString stringWithFormat:@"%@  ·  %@", cleanPhone, cleanUser];
    }
    if (cleanPhone.length > 0) return cleanPhone;
    if (cleanUser.length > 0) return cleanUser;
    return @"";
}

- (UIView *)buildTableHeaderViewForWidth:(CGFloat)w {
    if (w <= 0.0f) return nil;
    MGSession *s = [MGSession shared];
    NSString *name = [s selfDisplayName];
    if (!name.length) {
        name = MGSettingsL(@"Account", @"Аккаунт");
    }
    NSString *sub = [self formattedSelfSubtitle];
    int64_t selfId = [s selfUserId];

    MGSettingsHeaderControl *hdr = [[[MGSettingsHeaderControl alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, 204.0f)] autorelease];
    [hdr configureWithName:name subtitle:sub peerId:selfId width:w];
    [hdr addTarget:self action:@selector(onProfileHeaderTap) forControlEvents:UIControlEventTouchUpInside];
    return hdr;
}

- (void)onQRTap {
    [MGPlatform triggerSelectionHaptic];
    MGSession *s = [MGSession shared];
    NSString *uname = [s selfUsername];
    if (!uname.length) {
        [self showInfo:MGSettingsL(@"Set a username in Edit Profile to share your personal QR code.",
                                   @"Укажите имя пользователя в настройках профиля, чтобы поделиться своим QR-кодом.")
                 title:MGSettingsL(@"QR Code", @"QR-код")];
        return;
    }

    [_qrOverlay removeFromSuperview];
    [_qrOverlay release];
    _qrOverlay = nil;
    [_qrLinkString release];
    _qrLinkString = [[@"https://t.me/" stringByAppendingString:uname] retain];

    UIView *host = self.view.window ? (UIView *)self.view.window : self.view;
    CGRect hb = host.bounds;
    CGFloat topY = [MGPlatform topBarOriginYForView:self.view];

    _qrOverlay = [[UIView alloc] initWithFrame:hb];
    _qrOverlay.backgroundColor = [UIColor colorWithRed:0.08f green:0.08f blue:0.09f alpha:0.95f];
    _qrOverlay.alpha = 0.0f;

    UIButton *dismissBg = [UIButton buttonWithType:UIButtonTypeCustom];
    dismissBg.frame = _qrOverlay.bounds;
    [dismissBg addTarget:self action:@selector(onDismissQR) forControlEvents:UIControlEventTouchUpInside];
    [_qrOverlay addSubview:dismissBg];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    closeBtn.frame = CGRectMake(16.0f, topY, 44.0f, 44.0f);
    closeBtn.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.14f];
    closeBtn.layer.cornerRadius = 22.0f;
    [MGIconCatalog applyIcon:MGIconClose size:18.0f color:[UIColor whiteColor] toButton:closeBtn];
    [closeBtn addTarget:self action:@selector(onDismissQR) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:closeBtn targetView:closeBtn];
    [_qrOverlay addSubview:closeBtn];

    CGFloat cardW = MIN(288.0f, hb.size.width - 48.0f);
    CGFloat qrSz = cardW - 44.0f;
    CGFloat cardH = 36.0f + qrSz + 68.0f;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(floorf((hb.size.width - cardW) * 0.5f),
                                                            floorf((hb.size.height - cardH) * 0.5f),
                                                            cardW, cardH)];
    card.backgroundColor = [UIColor whiteColor];
    card.layer.cornerRadius = 26.0f;
    card.layer.masksToBounds = YES;
    [_qrOverlay addSubview:card];
    [card release];

    UIImageView *qrIv = [[UIImageView alloc] initWithFrame:CGRectMake(22.0f, 24.0f, qrSz, qrSz)];
    qrIv.image = MGSettingsGenerateQRImage(_qrLinkString, qrSz);
    qrIv.contentMode = UIViewContentModeScaleAspectFit;
    [card addSubview:qrIv];
    [qrIv release];

    UILabel *handleLbl = [[UILabel alloc] initWithFrame:CGRectMake(16.0f, 24.0f + qrSz + 10.0f, cardW - 32.0f, 24.0f)];
    handleLbl.text = [@"@" stringByAppendingString:uname];
    handleLbl.font = [MGPlatform systemFontOfSize:19.0f semibold:YES];
    handleLbl.textColor = [UIColor colorWithWhite:0.08f alpha:1.0f];
    handleLbl.textAlignment = NSTextAlignmentCenter;
    [card addSubview:handleLbl];
    [handleLbl release];

    UILabel *linkLbl = [[UILabel alloc] initWithFrame:CGRectMake(16.0f, 24.0f + qrSz + 36.0f, cardW - 32.0f, 18.0f)];
    linkLbl.text = _qrLinkString;
    linkLbl.font = [MGPlatform systemFontOfSize:13.5f bold:NO];
    linkLbl.textColor = [UIColor colorWithWhite:0.46f alpha:1.0f];
    linkLbl.textAlignment = NSTextAlignmentCenter;
    [card addSubview:linkLbl];
    [linkLbl release];

    UIButton *copyBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    CGFloat btnW = cardW;
    copyBtn.frame = CGRectMake(CGRectGetMinX(card.frame), CGRectGetMaxY(card.frame) + 16.0f, btnW, 48.0f);
    copyBtn.backgroundColor = MGSetRGB(0x0088FF);
    copyBtn.layer.cornerRadius = 24.0f;
    [copyBtn setTitle:MGSettingsL(@"Copy Link", @"Скопировать ссылку") forState:UIControlStateNormal];
    [copyBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    copyBtn.titleLabel.font = [MGPlatform systemFontOfSize:16.0f semibold:YES];
    [copyBtn addTarget:self action:@selector(onCopyQRLink) forControlEvents:UIControlEventTouchUpInside];
    [_qrOverlay addSubview:copyBtn];

    [host addSubview:_qrOverlay];
    [UIView animateWithDuration:0.22 animations:^{
        _qrOverlay.alpha = 1.0f;
    }];
}

- (void)onCopyQRLink {
    if (_qrLinkString.length) {
        [UIPasteboard generalPasteboard].string = _qrLinkString;
    }
    [self onDismissQR];
    [self showToast:MGSettingsL(@"Link copied", @"Ссылка скопирована")];
}

- (void)onDismissQR {
    if (!_qrOverlay) return;
    UIView *ov = [_qrOverlay retain];
    [_qrOverlay release];
    _qrOverlay = nil;
    [UIView animateWithDuration:0.18 animations:^{
        ov.alpha = 0.0f;
    } completion:^(BOOL finished) {
        (void)finished;
        [ov removeFromSuperview];
        [ov release];
    }];
}

- (void)onEditTap {
    [MGPlatform triggerSelectionHaptic];
    MGEditProfileViewController *vc = [[MGEditProfileViewController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}

- (void)onProfileHeaderTap {
    [MGPlatform triggerSelectionHaptic];
    MGProfileViewController *vc = [[MGProfileViewController alloc] initSelfProfile];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}

- (void)openSavedMessages {
    MGSession *sess = [MGSession shared];
    MGDialogItem *saved = nil;

    SEL savedSel = NSSelectorFromString(@"savedMessagesDialog");
    if ([sess respondsToSelector:savedSel]) {
        saved = ((id (*)(id, SEL))objc_msgSend)(sess, savedSel);
    }

    if (!saved) {
        int64_t selfId = [sess selfUserId];
        for (MGDialogItem *d in [sess cachedDialogs]) {
            if ((selfId != 0 && d.peerId == selfId) ||
                [d.title isEqualToString:@"Saved Messages"] ||
                [d.title isEqualToString:@"Избранное"]) {
                saved = d;
                break;
            }
        }
    }

    if (!saved) {
        saved = [[[MGDialogItem alloc] init] autorelease];
        saved.peerId = [sess selfUserId] ? [sess selfUserId] : 100001;
        saved.peerType = 1;
        saved.title = MGSettingsL(@"Saved Messages", @"Избранное");
    }

    MGChatViewController *chat = [[MGChatViewController alloc] initWithDialog:saved];
    [self.navigationController pushViewController:chat animated:YES];
    [chat release];
}

- (void)rebuildSections {
    [super rebuildSections];
    __block MGSettingsViewController *weakSelf = self;

    /* Exact Telegram-iOS-master v13.5 section order & PresentationResourcesSettings.swift badge hex colors */

    /* Section 1: myProfile */
    MGSetSection *sProfile = [MGSetSection sectionWithHeader:nil footer:nil];
    [sProfile addRow:[MGSetRow disclosure:MGSettingsL(@"My Profile", @"Мой профиль")
                                   detail:nil
                                     icon:MGIconContacts
                                iconColor:MGSetRGB(0xFF453A)
                                    onTap:^{ [weakSelf onProfileHeaderTap]; }]];
    [_sections addObject:sProfile];

    /* Section 2: shortcuts (Saved Messages, Recent Calls, Devices, Chat Folders) */
    MGSetSection *sShortcuts = [MGSetSection sectionWithHeader:nil footer:nil];
    [sShortcuts addRow:[MGSetRow disclosure:MGSettingsL(@"Saved Messages", @"Избранное")
                                     detail:nil
                                       icon:MGIconBookmark
                                  iconColor:MGSetRGB(0x0A84FF)
                                      onTap:^{ [weakSelf openSavedMessages]; }]];

    [sShortcuts addRow:[MGSetRow disclosure:MGSettingsL(@"Recent Calls", @"Недавние звонки")
                                     detail:nil
                                       icon:MGIconPhone
                                  iconColor:MGSetRGB(0x34C759)
                                      onTap:^{
                                          MGCallsViewController *vc = [[MGCallsViewController alloc] init];
                                          [weakSelf.navigationController pushViewController:vc animated:YES];
                                          [vc release];
                                      }]];

    NSString *devDetail = (_devicesCount > 0) ? [NSString stringWithFormat:@"%ld", (long)_devicesCount] : nil;
    [sShortcuts addRow:[MGSetRow disclosure:MGSettingsL(@"Devices", @"Устройства")
                                     detail:devDetail
                                       icon:MGIconDevices
                                  iconColor:MGSetRGB(0xFF9F0A)
                                      onTap:^{
                                          MGDevicesViewController *vc = [[MGDevicesViewController alloc] init];
                                          [weakSelf.navigationController pushViewController:vc animated:YES];
                                          [vc release];
                                      }]];

    [sShortcuts addRow:[MGSetRow disclosure:MGSettingsL(@"Chat Folders", @"Папки с чатами")
                                     detail:nil
                                       icon:MGIconFolder
                                  iconColor:MGSetRGB(0x32ADE6)
                                      onTap:^{
                                          MGFoldersViewController *vc = [[MGFoldersViewController alloc] init];
                                          [weakSelf.navigationController pushViewController:vc animated:YES];
                                          [vc release];
                                      }]];
    [_sections addObject:sShortcuts];

    /* Section 3: advanced (Notifications & Sounds, Privacy & Security, Data & Storage, Appearance, Language, Stickers) */
    MGSetSection *sAdvanced = [MGSetSection sectionWithHeader:nil footer:nil];
    [sAdvanced addRow:[MGSetRow disclosure:MGSettingsL(@"Notifications and Sounds", @"Уведомления и звуки")
                                    detail:nil
                                      icon:MGIconBell
                                 iconColor:MGSetRGB(0xFF453A)
                                     onTap:^{
                                         MGNotificationsViewController *vc = [[MGNotificationsViewController alloc] init];
                                         [weakSelf.navigationController pushViewController:vc animated:YES];
                                         [vc release];
                                     }]];

    [sAdvanced addRow:[MGSetRow disclosure:MGSettingsL(@"Privacy and Security", @"Конфиденциальность")
                                    detail:nil
                                      icon:MGIconPrivacy
                                 iconColor:MGSetRGB(0x8E8E93)
                                     onTap:^{
                                         MGPrivacyViewController *vc = [[MGPrivacyViewController alloc] init];
                                         [weakSelf.navigationController pushViewController:vc animated:YES];
                                         [vc release];
                                     }]];

    [sAdvanced addRow:[MGSetRow disclosure:MGSettingsL(@"Data and Storage", @"Данные и память")
                                    detail:nil
                                      icon:MGIconData
                                 iconColor:MGSetRGB(0x34C759)
                                     onTap:^{
                                         MGDataAndStorageViewController *vc = [[MGDataAndStorageViewController alloc] init];
                                         [weakSelf.navigationController pushViewController:vc animated:YES];
                                         [vc release];
                                     }]];

    [sAdvanced addRow:[MGSetRow disclosure:MGSettingsL(@"Appearance", @"Оформление")
                                    detail:nil
                                      icon:MGIconAppearance
                                 iconColor:MGSetRGB(0x32ADE6)
                                     onTap:^{
                                         MGAppearanceViewController *vc = [[MGAppearanceViewController alloc] init];
                                         [weakSelf.navigationController pushViewController:vc animated:YES];
                                         [vc release];
                                     }]];

    NSString *langDetail = [[MGPlatform preferredLanguageCode] hasPrefix:@"ru"] ? @"Русский" : @"English";
    [sAdvanced addRow:[MGSetRow disclosure:MGSettingsL(@"Language", @"Язык")
                                    detail:langDetail
                                      icon:MGIconGlobe
                                 iconColor:MGSetRGB(0xAF52DE)
                                     onTap:^{
                                         MGLanguageViewController *vc = [[MGLanguageViewController alloc] init];
                                         [weakSelf.navigationController pushViewController:vc animated:YES];
                                         [vc release];
                                     }]];

    [sAdvanced addRow:[MGSetRow disclosure:MGSettingsL(@"Stickers and Emoji", @"Стикеры и эмодзи")
                                    detail:nil
                                      icon:MGIconEmoji
                                 iconColor:MGSetRGB(0xFF9F0A)
                                     onTap:^{
                                         MGStickersViewController *vc = [[MGStickersViewController alloc] init];
                                         [weakSelf.navigationController pushViewController:vc animated:YES];
                                         [vc release];
                                     }]];
    [_sections addObject:sAdvanced];

    /* Section 4: support (FAQ, About) */
    MGSetSection *sSupport = [MGSetSection sectionWithHeader:nil
                                                      footer:MGSettingsL(
                                                          @"MuraGram Mobile is an unofficial client powered by the Telegram API. Not affiliated with Telegram Messenger Inc.",
                                                          @"MuraGram Mobile — неофициальный клиент на базе Telegram API. Не связан с Telegram Messenger Inc.")];
    [sSupport addRow:[MGSetRow disclosure:MGSettingsL(@"MuraGram FAQ", @"Вопросы о MuraGram")
                                   detail:nil
                                     icon:MGIconChat
                                iconColor:MGSetRGB(0x32ADE6)
                                    onTap:^{
                                        [weakSelf showInfo:MGSettingsL(
                                            @"MuraGram Mobile is an unofficial third-party client that connects directly to Telegram servers via the Telegram API (MTProto 2.0 on pure C99).\n\nNot affiliated with or endorsed by Telegram Messenger Inc. Tap Edit in the top right corner to change your name, bio, or username.",
                                            @"MuraGram Mobile — неофициальный сторонний клиент, который подключается напрямую к серверам Telegram через Telegram API (MTProto 2.0 на чистом C99).\n\nПриложение не связано с Telegram Messenger Inc. Нажмите «Изм.» в правом верхнем углу, чтобы изменить имя, описание или имя пользователя.")
                                                     title:MGSettingsL(@"MuraGram FAQ", @"Вопросы о MuraGram")];
                                    }]];

    [sSupport addRow:[MGSetRow disclosure:MGSettingsL(@"About MuraGram", @"О MuraGram")
                                   detail:@"v1.0.1"
                                     icon:MGIconSettings
                                iconColor:MGSetRGB(0xFFCC02)
                                    onTap:^{
                                        [weakSelf showInfo:MGSettingsL(
                                            @"MuraGram Mobile v1.0.1\n\nUnofficial client powered by the Telegram API for iOS 5.1–27.\nPure C99 MTProto 2.0 (Layer 229).\n\nNot affiliated with or endorsed by Telegram Messenger Inc. Your use of the service is governed by the Telegram Terms of Service.\n\nNo ads. No paid subscriptions. No hidden tracking.",
                                            @"MuraGram Mobile v1.0.1\n\nНеофициальный клиент на базе Telegram API для iOS 5.1–27.\nДвижок MTProto 2.0 на чистом C99 (Layer 229).\n\nПриложение не связано с Telegram Messenger Inc. Использование сервиса регулируется Условиями использования Telegram.\n\nБез рекламы, без подписок и без скрытой слежки.")
                                                     title:@"MuraGram Mobile"];
                                    }]];
    [_sections addObject:sSupport];

    /* Section 5: Log Out */
    MGSetSection *sLogout = [MGSetSection sectionWithHeader:nil footer:nil];
    [sLogout addRow:[MGSetRow action:MGSettingsL(@"Log Out", @"Выйти")
                         destructive:YES
                               onTap:^{
                                   [weakSelf showConfirmTitle:MGSettingsL(@"Log Out", @"Выйти из аккаунта")
                                                      message:MGSettingsL(@"Are you sure you want to log out of MuraGram?", @"Вы уверены, что хотите выйти из MuraGram?")
                                                  cancelTitle:MGSettingsL(@"Cancel", @"Отмена")
                                                  actionTitle:MGSettingsL(@"Log Out", @"Выйти")
                                                  destructive:YES
                                                     onAction:^{
                                                         [[MGSession shared] logout];
                                                     }];
                               }]];
    [_sections addObject:sLogout];
}

@end
