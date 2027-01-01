#import "MGVersionGateViewController.h"
#import "MGAnimation.h"
#import "MGIconCatalog.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGTheme.h"
#import <QuartzCore/QuartzCore.h>
#include <objc/message.h>

static NSString *MGGateLocOr(NSString *key, NSString *fallback) {
    NSString *v = MGLoc(key);
    return (v.length && ![v isEqualToString:key]) ? v : fallback;
}

static NSString *MGGateFormatBytes(int64_t bytes) {
    if (bytes <= 0) return @"0 KB";
    if (bytes < 1024 * 1024) {
        return [NSString stringWithFormat:@"%.0f KB", (double)bytes / 1024.0];
    }
    return [NSString stringWithFormat:@"%.1f MB", (double)bytes / (1024.0 * 1024.0)];
}

@interface MGVersionGateViewController () <UIDocumentInteractionControllerDelegate, UIAlertViewDelegate> {
    UIView *_heroWrap;
    UIImageView *_logoView;
    UIView *_badgeIconCircle;
    UIImageView *_badgeIconView;
    UILabel *_titleLabel;
    UILabel *_versionLabel;
    UILabel *_bodyLabel;

    UIView *_progressWrap;
    UIView *_progressTrack;
    UIView *_progressFill;
    UILabel *_progressLabel;
    UILabel *_statusLabel;
    UIActivityIndicatorView *_spinner;

    UIButton *_primaryBtn;
    UIButton *_destroyBtn;
    UIButton *_skipBtn;

    BOOL _isDownloading;
    BOOL _isInstalling;
    BOOL _isChecking;
    BOOL _isDestroying;
    float _downloadProgress;
    NSString *_downloadedPath;
    UIDocumentInteractionController *_docController;
}
@end

enum {
    MGGateAlertDestroy = 101,
    MGGateAlertSkip = 102,
    MGGateAlertGitHub = 103
};

@implementation MGVersionGateViewController

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_heroWrap release];
    [_logoView release];
    [_badgeIconCircle release];
    [_badgeIconView release];
    [_titleLabel release];
    [_versionLabel release];
    [_bodyLabel release];
    [_progressWrap release];
    [_progressTrack release];
    [_progressFill release];
    [_progressLabel release];
    [_statusLabel release];
    [_spinner release];
    [_primaryBtn release];
    [_destroyBtn release];
    [_skipBtn release];
    [_downloadedPath release];
    [_docController release];
    [super dealloc];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return [MGTheme current].isDark ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [MGPlatform enableFullScreenLayoutForViewController:self];

    MGTheme *th = [MGTheme current];
    self.view.backgroundColor = th.backgroundColor;

    /* Clean Telegram-style hero emblem (real MuraGram logo with small status badge) */
    _heroWrap = [[UIView alloc] initWithFrame:CGRectZero];
    _heroWrap.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_heroWrap];

    _logoView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _logoView.contentMode = UIViewContentModeScaleAspectFit;
    _logoView.backgroundColor = [UIColor clearColor];
    UIImage *logo = [UIImage imageNamed:@"MuraGram__Card"];
    if (!logo) logo = [UIImage imageNamed:@"telegram_sphere@2x.png"];
    if (!logo) logo = [UIImage imageNamed:@"telegram_sphere.png"];
    if (logo) {
        _logoView.image = logo;
        _logoView.layer.cornerRadius = 24.0f;
        _logoView.layer.masksToBounds = YES;
    }
    [_heroWrap addSubview:_logoView];

    _badgeIconCircle = [[UIView alloc] initWithFrame:CGRectZero];
    _badgeIconCircle.layer.cornerRadius = 15.0f;
    _badgeIconCircle.layer.masksToBounds = YES;
    _badgeIconCircle.layer.borderWidth = 2.5f;
    _badgeIconCircle.layer.borderColor = th.backgroundColor.CGColor;
    [_heroWrap addSubview:_badgeIconCircle];

    _badgeIconView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _badgeIconView.contentMode = UIViewContentModeScaleAspectFit;
    [_badgeIconCircle addSubview:_badgeIconView];

    /* Clean centered Telegram typography directly on the canvas — no glass card */
    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.backgroundColor = [UIColor clearColor];
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.numberOfLines = 0;
    _titleLabel.font = [MGPlatform systemFontOfSize:26.0f bold:YES];
    [self.view addSubview:_titleLabel];

    _versionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _versionLabel.backgroundColor = [UIColor clearColor];
    _versionLabel.textAlignment = NSTextAlignmentCenter;
    _versionLabel.numberOfLines = 1;
    _versionLabel.font = [MGPlatform systemFontOfSize:14.0f semibold:YES];
    [self.view addSubview:_versionLabel];

    _bodyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _bodyLabel.backgroundColor = [UIColor clearColor];
    _bodyLabel.textAlignment = NSTextAlignmentCenter;
    _bodyLabel.numberOfLines = 0;
    _bodyLabel.font = [MGPlatform systemFontOfSize:15.5f semibold:NO];
    [self.view addSubview:_bodyLabel];

    /* Inline download progress */
    _progressWrap = [[UIView alloc] initWithFrame:CGRectZero];
    _progressWrap.backgroundColor = [UIColor clearColor];
    _progressWrap.hidden = YES;
    [self.view addSubview:_progressWrap];

    _progressTrack = [[UIView alloc] initWithFrame:CGRectZero];
    _progressTrack.layer.cornerRadius = 2.5f;
    _progressTrack.layer.masksToBounds = YES;
    [_progressWrap addSubview:_progressTrack];

    _progressFill = [[UIView alloc] initWithFrame:CGRectZero];
    _progressFill.layer.cornerRadius = 2.5f;
    _progressFill.layer.masksToBounds = YES;
    [_progressTrack addSubview:_progressFill];

    _progressLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _progressLabel.backgroundColor = [UIColor clearColor];
    _progressLabel.textAlignment = NSTextAlignmentCenter;
    _progressLabel.font = [MGPlatform systemFontOfSize:12.5f semibold:NO];
    [_progressWrap addSubview:_progressLabel];

    _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _statusLabel.backgroundColor = [UIColor clearColor];
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _statusLabel.numberOfLines = 0;
    _statusLabel.font = [MGPlatform systemFontOfSize:13.0f semibold:NO];
    _statusLabel.hidden = YES;
    [self.view addSubview:_statusLabel];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _spinner.hidesWhenStopped = YES;

    /* SolidRoundedButtonNode v13.5 spec: height 50pt, cornerRadius 25pt pill */
    _primaryBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _primaryBtn.layer.cornerRadius = 25.0f;
    _primaryBtn.layer.masksToBounds = YES;
    [_primaryBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_primaryBtn setTitleColor:[UIColor colorWithWhite:1.0f alpha:0.65f] forState:UIControlStateHighlighted];
    _primaryBtn.titleLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
    _primaryBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
    _primaryBtn.titleLabel.minimumFontSize = 13.0f;
    _primaryBtn.contentEdgeInsets = UIEdgeInsetsMake(0.0f, 20.0f, 0.0f, 20.0f);
    [_primaryBtn addTarget:self action:@selector(onPrimaryTapped) forControlEvents:UIControlEventTouchUpInside];
    [_primaryBtn addSubview:_spinner];
    [MGAnimation attachPressBounceToButton:_primaryBtn targetView:_primaryBtn];
    [self.view addSubview:_primaryBtn];

    /* Clean borderless Telegram text buttons below primary CTA */
    _destroyBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _destroyBtn.backgroundColor = [UIColor clearColor];
    [_destroyBtn setTitleColor:th.destructiveColor forState:UIControlStateNormal];
    [_destroyBtn setTitleColor:[th.destructiveColor colorWithAlphaComponent:0.5f] forState:UIControlStateHighlighted];
    _destroyBtn.titleLabel.font = [MGPlatform systemFontOfSize:15.5f semibold:NO];
    _destroyBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
    _destroyBtn.titleLabel.minimumFontSize = 12.5f;
    [_destroyBtn addTarget:self action:@selector(onDestroyTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_destroyBtn];

    _skipBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _skipBtn.backgroundColor = [UIColor clearColor];
    [_skipBtn setTitleColor:th.secondaryTextColor forState:UIControlStateNormal];
    [_skipBtn setTitleColor:[th.secondaryTextColor colorWithAlphaComponent:0.5f] forState:UIControlStateHighlighted];
    _skipBtn.titleLabel.font = [MGPlatform systemFontOfSize:15.0f semibold:NO];
    _skipBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
    _skipBtn.titleLabel.minimumFontSize = 12.0f;
    [_skipBtn addTarget:self action:@selector(onSkipTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_skipBtn];

    NSString *existing = [[MGSession shared] downloadedUpdatePath];
    if (existing.length) {
        _downloadedPath = [existing copy];
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshState)
                                                 name:MGSessionVersionGateDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applyTheme)
                                                 name:MGThemeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshState)
                                                 name:MGLanguageDidChangeNotification
                                               object:nil];

    [self applyTheme];
    [self refreshState];
}

- (void)applyTheme {
    MGTheme *th = [MGTheme current];
    self.view.backgroundColor = th.backgroundColor;
    _badgeIconCircle.layer.borderColor = th.backgroundColor.CGColor;
    _titleLabel.textColor = th.primaryTextColor;
    _bodyLabel.textColor = th.secondaryTextColor;
    _progressLabel.textColor = th.secondaryTextColor;
    _progressTrack.backgroundColor = th.isDark ? [UIColor colorWithWhite:1.0f alpha:0.12f]
                                               : [UIColor colorWithWhite:0.0f alpha:0.08f];
    _progressFill.backgroundColor = th.accentColor;
    [_destroyBtn setTitleColor:th.destructiveColor forState:UIControlStateNormal];
    [_skipBtn setTitleColor:th.secondaryTextColor forState:UIControlStateNormal];
    if ([self respondsToSelector:@selector(setNeedsStatusBarAppearanceUpdate)]) {
        [self setNeedsStatusBarAppearanceUpdate];
    }
}

- (void)refreshState {
    MGTheme *th = [MGTheme current];
    MGSession *sess = [MGSession shared];
    MGVersionGateState st = [sess versionGateState];
    NSString *localVer = [sess localAppVersion];
    NSString *serverVer = [sess gateServerVersion];
    BOOL isMaint = (st == MGVersionGateMaintenance);

    UIColor *amber = [UIColor colorWithRed:0.95f green:0.58f blue:0.08f alpha:1.0f];

    if (isMaint) {
        _badgeIconCircle.backgroundColor = amber;
        [MGIconCatalog applyIcon:MGIconClockFrame size:16.0f color:[UIColor whiteColor] toImageView:_badgeIconView];
        _titleLabel.text = MGGateLocOr(@"Gate.MaintenanceTitle", @"Temporarily Disabled");
        _versionLabel.text = [NSString stringWithFormat:@"MuraGram Mobile  ·  v%@", localVer.length ? localVer : @"1.0.0"];
        _versionLabel.textColor = amber;
        _bodyLabel.text = MGGateLocOr(@"Gate.MaintenanceBody",
                                      @"This version has been temporarily disabled by the developer. An update is not ready yet — please check back later. Network requests have been paused.");
        [_primaryBtn setTitle:(_isChecking
                               ? MGGateLocOr(@"Gate.Checking", @"Checking...")
                               : MGGateLocOr(@"Gate.CheckAgain", @"Check Again"))
                     forState:UIControlStateNormal];
        _primaryBtn.backgroundColor = th.accentColor;
        _destroyBtn.hidden = NO;
    } else {
        _badgeIconCircle.backgroundColor = th.accentColor;
        [MGIconCatalog applyIcon:MGIconDownloadArrow size:16.0f color:[UIColor whiteColor] toImageView:_badgeIconView];
        _titleLabel.text = MGGateLocOr(@"Gate.UpdateTitle", @"Update Required");
        if (serverVer.length && ![serverVer isEqualToString:@"m"]) {
            _versionLabel.text = [NSString stringWithFormat:@"v%@  →  v%@", localVer.length ? localVer : @"1.0.0", serverVer];
        } else {
            _versionLabel.text = [NSString stringWithFormat:@"v%@", localVer.length ? localVer : @"1.0.0"];
        }
        _versionLabel.textColor = th.accentColor;
        _bodyLabel.text = MGGateLocOr(@"Gate.UpdateBody",
                                      @"This version of MuraGram Mobile has been disabled and requires an update to continue. Network requests have been paused.");
        if (_isDownloading) {
            [_primaryBtn setTitle:MGGateLocOr(@"Gate.CancelDownload", @"Cancel") forState:UIControlStateNormal];
            _primaryBtn.backgroundColor = th.isDark ? [UIColor colorWithWhite:0.24f alpha:1.0f]
                                                    : [UIColor colorWithRed:0.86f green:0.88f blue:0.91f alpha:1.0f];
            [_primaryBtn setTitleColor:th.primaryTextColor forState:UIControlStateNormal];
        } else if (_isInstalling) {
            [_primaryBtn setTitle:MGGateLocOr(@"Gate.Installing", @"Installing...") forState:UIControlStateNormal];
            _primaryBtn.backgroundColor = th.accentColor;
            [_primaryBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        } else if (_downloadedPath.length) {
            [_primaryBtn setTitle:MGGateLocOr(@"Gate.InstallUpdate", @"Install Update") forState:UIControlStateNormal];
            _primaryBtn.backgroundColor = th.accentColor;
            [_primaryBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        } else {
            [_primaryBtn setTitle:MGGateLocOr(@"Gate.InstallUpdate", @"Install Update") forState:UIControlStateNormal];
            _primaryBtn.backgroundColor = th.accentColor;
            [_primaryBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        }
        /* No "Destroy Data" button on update screen */
        _destroyBtn.hidden = YES;
    }

    if (isMaint) {
        [_primaryBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    }

    [_destroyBtn setTitle:MGGateLocOr(@"Gate.DestroyData", @"Destroy Data from This Device") forState:UIControlStateNormal];
    [_skipBtn setTitle:MGGateLocOr(@"Gate.SkipUntilNextLaunch", @"Skip Until Next Launch") forState:UIControlStateNormal];

    BOOL busy = (_isChecking || _isDestroying || _isInstalling);
    _primaryBtn.enabled = !busy;
    _destroyBtn.enabled = !_isDestroying;
    _skipBtn.enabled = !_isDestroying;

    if (busy) {
        [_spinner startAnimating];
    } else {
        [_spinner stopAnimating];
    }

    _progressWrap.hidden = !_isDownloading;
    [self.view setNeedsLayout];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize vs = self.view.bounds.size;
    UIEdgeInsets sa = [MGPlatform safeAreaInsetsForView:self.view];
    CGFloat sidePad = (vs.width <= 320.0f) ? 24.0f : 32.0f;
    CGFloat maxTextW = MIN(vs.width - sidePad * 2.0f, 340.0f);
    CGFloat btnW = MIN(vs.width - sidePad * 2.0f, 340.0f);
    CGFloat centerX = floorf(vs.width * 0.5f);

    /* Bottom action stack anchored like Telegram auth screen */
    CGFloat bottomPad = MAX(sa.bottom, 18.0f) + 12.0f;
    CGFloat skipH = 40.0f;
    CGFloat destroyH = _destroyBtn.hidden ? 0.0f : 42.0f;
    CGFloat primaryH = 50.0f;
    CGFloat gapAfterPrimary = _destroyBtn.hidden ? 10.0f : 8.0f;
    CGFloat gapAfterDestroy = _destroyBtn.hidden ? 0.0f : 2.0f;

    CGFloat actionsH = primaryH + gapAfterPrimary + destroyH + gapAfterDestroy + skipH;
    CGFloat actionsTop = vs.height - bottomPad - actionsH;

    _primaryBtn.frame = CGRectMake(floorf((vs.width - btnW) * 0.5f), actionsTop, btnW, primaryH);
    if (_spinner.isAnimating) {
        _spinner.center = CGPointMake(26.0f, primaryH * 0.5f);
    }

    CGFloat nextY = actionsTop + primaryH + gapAfterPrimary;
    if (!_destroyBtn.hidden) {
        _destroyBtn.frame = CGRectMake(floorf((vs.width - btnW) * 0.5f), nextY, btnW, destroyH);
        nextY += destroyH + gapAfterDestroy;
    }
    _skipBtn.frame = CGRectMake(floorf((vs.width - btnW) * 0.5f), nextY, btnW, skipH);

    /* Progress bar / status directly above action stack */
    CGFloat statusBottom = actionsTop - 16.0f;
    if (!_statusLabel.hidden && _statusLabel.text.length > 0) {
        CGSize ssz = [_statusLabel.text sizeWithFont:_statusLabel.font
                                   constrainedToSize:CGSizeMake(maxTextW, 80.0f)
                                       lineBreakMode:NSLineBreakByWordWrapping];
        CGFloat sh = ceilf(ssz.height) + 2.0f;
        _statusLabel.frame = CGRectMake(floorf((vs.width - maxTextW) * 0.5f), statusBottom - sh, maxTextW, sh);
        statusBottom = _statusLabel.frame.origin.y - 10.0f;
    }
    if (!_progressWrap.hidden) {
        CGFloat pw = btnW;
        CGFloat ph = 28.0f;
        _progressWrap.frame = CGRectMake(floorf((vs.width - pw) * 0.5f), statusBottom - ph, pw, ph);
        _progressTrack.frame = CGRectMake(0.0f, 0.0f, pw, 5.0f);
        _progressFill.frame = CGRectMake(0.0f, 0.0f, floorf(pw * MAX(0.0f, MIN(1.0f, _downloadProgress))), 5.0f);
        _progressLabel.frame = CGRectMake(0.0f, 10.0f, pw, 18.0f);
        statusBottom = _progressWrap.frame.origin.y - 12.0f;
    }

    /* Hero section vertically centered in the open canvas above actions */
    CGFloat topBound = sa.top + 20.0f;
    CGFloat logoSz = (vs.height <= 480.0f) ? 84.0f : 104.0f;

    CGSize tsz = [_titleLabel.text sizeWithFont:_titleLabel.font
                              constrainedToSize:CGSizeMake(maxTextW, 120.0f)
                                  lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat titleH = ceilf(tsz.height) + 2.0f;
    CGFloat verH = 20.0f;
    CGSize bsz = [_bodyLabel.text sizeWithFont:_bodyLabel.font
                             constrainedToSize:CGSizeMake(maxTextW, 240.0f)
                                 lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat bodyH = ceilf(bsz.height) + 4.0f;

    CGFloat heroH = logoSz + 24.0f + titleH + 6.0f + verH + 14.0f + bodyH;
    CGFloat freeH = MAX(0.0f, statusBottom - topBound);
    CGFloat hy = topBound + floorf(MAX(0.0f, (freeH - heroH) * 0.44f));

    _heroWrap.frame = CGRectMake(centerX - floorf(logoSz * 0.5f), hy, logoSz, logoSz);
    _logoView.frame = CGRectMake(0.0f, 0.0f, logoSz, logoSz);
    _badgeIconCircle.frame = CGRectMake(logoSz - 24.0f, logoSz - 24.0f, 30.0f, 30.0f);
    _badgeIconView.frame = CGRectMake(7.0f, 7.0f, 16.0f, 16.0f);
    if (!_logoView.image) {
        _logoView.backgroundColor = [MGTheme current].accentColor;
        _logoView.layer.cornerRadius = logoSz * 0.24f;
    }
    hy += logoSz + 24.0f;

    _titleLabel.frame = CGRectMake(floorf((vs.width - maxTextW) * 0.5f), hy, maxTextW, titleH);
    hy += titleH + 6.0f;

    _versionLabel.frame = CGRectMake(floorf((vs.width - maxTextW) * 0.5f), hy, maxTextW, verH);
    hy += verH + 14.0f;

    _bodyLabel.frame = CGRectMake(floorf((vs.width - maxTextW) * 0.5f), hy, maxTextW, bodyH);
}

#pragma mark - Actions

- (void)showStatusMessage:(NSString *)msg isError:(BOOL)isError {
    MGTheme *th = [MGTheme current];
    _statusLabel.text = msg;
    _statusLabel.textColor = isError ? th.destructiveColor : th.secondaryTextColor;
    _statusLabel.hidden = (msg.length == 0);
    [self.view setNeedsLayout];
}

- (void)showAlertWithTag:(NSInteger)tag title:(NSString *)title message:(NSString *)message
             confirmText:(NSString *)confirmText cancelText:(NSString *)cancelText destructive:(BOOL)destructive {
    Class acCls = NSClassFromString(@"UIAlertController");
    if (acCls) {
        typedef id (*CreateFn)(id, SEL, NSString *, NSString *, NSInteger);
        SEL createSel = NSSelectorFromString(@"alertControllerWithTitle:message:preferredStyle:");
        id ac = ((CreateFn)objc_msgSend)(acCls, createSel, title, message, (NSInteger)1);
        Class actCls = NSClassFromString(@"UIAlertAction");
        typedef id (*ActFn)(id, SEL, NSString *, NSInteger, void (^)(id));
        SEL actSel = NSSelectorFromString(@"actionWithTitle:style:handler:");
        SEL addSel = NSSelectorFromString(@"addAction:");
        if (cancelText.length) {
            id cAct = ((ActFn)objc_msgSend)(actCls, actSel, cancelText, (NSInteger)1, ^(id a){ (void)a; });
            ((void (*)(id, SEL, id))objc_msgSend)(ac, addSel, cAct);
        }
        if (confirmText.length) {
            NSInteger style = destructive ? (NSInteger)2 : (NSInteger)0;
            id okAct = ((ActFn)objc_msgSend)(actCls, actSel, confirmText, style, ^(id a){
                (void)a;
                [self handleConfirmedAlertTag:tag];
            });
            ((void (*)(id, SEL, id))objc_msgSend)(ac, addSel, okAct);
        }
        SEL presSel = NSSelectorFromString(@"presentViewController:animated:completion:");
        if ([self respondsToSelector:presSel]) {
            ((void (*)(id, SEL, id, BOOL, void (^)(void)))objc_msgSend)(self, presSel, ac, YES, nil);
            return;
        }
    }
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:title
                                                 message:message
                                                delegate:self
                                       cancelButtonTitle:(cancelText.length ? cancelText : @"OK")
                                       otherButtonTitles:(confirmText.length ? confirmText : nil), nil];
    av.tag = tag;
    [av show];
    [av release];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex != alertView.cancelButtonIndex) {
        [self handleConfirmedAlertTag:alertView.tag];
    }
}

- (void)handleConfirmedAlertTag:(NSInteger)tag {
    if (tag == MGGateAlertDestroy) {
        _isDestroying = YES;
        [self showStatusMessage:MGGateLocOr(@"Gate.Destroying", @"Deleting local data...") isError:NO];
        [self refreshState];
        [[MGSession shared] destroyAllLocalDataWithCompletion:^{
            _isDestroying = NO;
            [self showStatusMessage:MGGateLocOr(@"Gate.Destroyed", @"All local data has been removed from this device.") isError:NO];
            [self refreshState];
        }];
    } else if (tag == MGGateAlertSkip) {
        [[MGSession shared] skipVersionGateForCurrentLaunch];
    } else if (tag == MGGateAlertGitHub) {
        NSURL *url = [[MGSession shared] githubReleasesURL];
        if (url) {
            [[UIApplication sharedApplication] openURL:url];
        }
    }
}

- (void)onPrimaryTapped {
    MGSession *sess = [MGSession shared];
    if ([sess versionGateState] == MGVersionGateMaintenance) {
        _isChecking = YES;
        [self showStatusMessage:nil isError:NO];
        [self refreshState];
        [sess checkAppVersionWithCompletion:^(MGVersionGateState state, NSString *serverVersion, BOOL offline) {
            (void)serverVersion;
            _isChecking = NO;
            if (offline) {
                [self showStatusMessage:MGGateLocOr(@"Gate.StillOffline", @"No connection. Please try again later.") isError:YES];
            } else if (state == MGVersionGateMaintenance) {
                [self showStatusMessage:MGGateLocOr(@"Gate.StillMaintenance", @"Still temporarily disabled. Please check back later.") isError:NO];
            }
            [self refreshState];
        }];
        return;
    }

    if (_isDownloading) {
        [sess cancelUpdateDownload];
        _isDownloading = NO;
        _downloadProgress = 0.0f;
        [self showStatusMessage:MGGateLocOr(@"Gate.DownloadCanceled", @"Download canceled.") isError:NO];
        [self refreshState];
        return;
    }

    if (_downloadedPath.length && [[NSFileManager defaultManager] fileExistsAtPath:_downloadedPath]) {
        [self installUpdateFile:_downloadedPath];
        return;
    }

    [self startIPADownload];
}

- (void)startIPADownload {
    MGSession *sess = [MGSession shared];
    _isDownloading = YES;
    _downloadProgress = 0.0f;
    _progressLabel.text = @"0%";
    [self showStatusMessage:nil isError:NO];
    [self refreshState];

    [sess downloadUpdateIPAWithProgress:^(float progress, int64_t received, int64_t total) {
        _downloadProgress = progress;
        if (total > 0) {
            _progressLabel.text = [NSString stringWithFormat:@"%.0f%%  ·  %@ / %@",
                                   progress * 100.0f, MGGateFormatBytes(received), MGGateFormatBytes(total)];
        } else {
            _progressLabel.text = MGGateFormatBytes(received);
        }
        CGFloat pw = _progressTrack.bounds.size.width;
        _progressFill.frame = CGRectMake(0.0f, 0.0f, floorf(pw * MAX(0.0f, MIN(1.0f, progress))), 5.0f);
    } completion:^(NSString *filePath, NSString *error) {
        _isDownloading = NO;
        if (error.length || !filePath.length) {
            [self showStatusMessage:(error.length ? error : MGGateLocOr(@"Gate.DownloadFailed", @"Failed to download update.")) isError:YES];
            [self refreshState];
            return;
        }
        [_downloadedPath release];
        _downloadedPath = [filePath copy];
        [self refreshState];
        [self installUpdateFile:filePath];
    }];
}

- (void)installUpdateFile:(NSString *)filePath {
    (void)filePath;
    NSString *err = nil;
    if ([[MGSession shared] openDownloadedUpdateInInstallerError:&err]) {
        [self showStatusMessage:MGGateLocOr(@"Gate.InstallerOpened", @"Opening the update file in your installer...") isError:NO];
        [self refreshState];
        return;
    }
    if (err.length) {
        [self showStatusMessage:err isError:YES];
        [self refreshState];
        return;
    }
    /* No jailbreak / compatible installer found — guide user to GitHub Releases. */
    [self showStatusMessage:MGGateLocOr(@"Gate.NoInstallerShort", @"Download the latest IPA from GitHub Releases.") isError:NO];
    [self refreshState];
    [self showAlertWithTag:MGGateAlertGitHub
                     title:MGGateLocOr(@"Gate.NoInstallerTitle", @"Automatic Install Unavailable")
                   message:MGGateLocOr(@"Gate.NoInstallerBody",
                                       @"A compatible installer or file manager (Filza, iFile, Santander, TrollStore, AltStore, SideStore, Feather, or Scarlet) was not found on this device. Please visit https://github.com/murordev/MuraGram-Mobile-iOS/releases to download and install the latest IPA.")
               confirmText:MGGateLocOr(@"Gate.OpenGitHub", @"Open Releases")
                cancelText:MGGateLocOr(@"Common.Cancel", @"Cancel")
               destructive:NO];
}

- (void)onDestroyTapped {
    [self showAlertWithTag:MGGateAlertDestroy
                     title:MGGateLocOr(@"Gate.DestroyConfirmTitle", @"Destroy Local Data?")
                   message:MGGateLocOr(@"Gate.DestroyConfirmBody",
                                       @"This will permanently erase the local database, session, Keychain key, and all cached media from this device.")
               confirmText:MGGateLocOr(@"Gate.DestroyConfirmAction", @"Destroy Data")
                cancelText:MGGateLocOr(@"Common.Cancel", @"Cancel")
               destructive:YES];
}

- (void)onSkipTapped {
    [self showAlertWithTag:MGGateAlertSkip
                     title:MGGateLocOr(@"Gate.SkipConfirmTitle", @"Continue at Your Own Risk?")
                   message:MGGateLocOr(@"Gate.SkipConfirmBody",
                                       @"You acknowledge that this version is disabled by the server and choose to continue until the next launch at your own risk for your device and account.")
               confirmText:MGGateLocOr(@"Gate.SkipConfirmAction", @"I Understand, Continue")
                cancelText:MGGateLocOr(@"Common.Cancel", @"Cancel")
               destructive:NO];
}

- (UIViewController *)documentInteractionControllerViewControllerForPreview:(UIDocumentInteractionController *)controller {
    (void)controller;
    return self;
}

- (BOOL)shouldAutorotate {
    return [MGPlatform isPad];
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return [MGPlatform isPad] ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskPortrait;
}

@end
