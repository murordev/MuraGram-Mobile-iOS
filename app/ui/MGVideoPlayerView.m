#import "MGVideoPlayerView.h"
#import "MGAnimation.h"
#import "MGHEVCVideoView.h"
#import "MGIconCatalog.h"
#import "MGPlatform.h"
#import "MGTelegramPlayerUI.h"
#import "MGTheme.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <QuartzCore/QuartzCore.h>

static void *kMGPlayerItemStatusCtx = &kMGPlayerItemStatusCtx;

static UIView *MGVideoGlassPill(CGFloat radius) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectZero];
    v.layer.cornerRadius = radius;
    v.layer.masksToBounds = YES;
    [MGPlatform setAllowsGroupOpacity:NO onLayer:v.layer];
    BOOL useBlur = ([MGPlatform deviceTier] != MG_TIER_LOW);
    Class blurCls = useBlur ? NSClassFromString(@"UIVisualEffectView") : nil;
    Class effCls = useBlur ? NSClassFromString(@"UIBlurEffect") : nil;
    if (blurCls && effCls) {
        id blur = [effCls performSelector:@selector(effectWithStyle:) withObject:(id)(NSInteger)2];
        if (blur) {
            UIView *bv = [(UIView *)[blurCls alloc] performSelector:@selector(initWithEffect:) withObject:blur];
            bv.frame = v.bounds;
            bv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            bv.userInteractionEnabled = NO;
            [v addSubview:bv];
            [bv release];
        }
    }
    v.backgroundColor = [UIColor colorWithWhite:0.06f alpha:(blurCls ? 0.30f : 0.64f)];
    v.layer.borderWidth = 0.6f;
    v.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.16f].CGColor;
    return v;
}

@interface MGVideoPlayerView () <UIGestureRecognizerDelegate> {
    NSString *_path;
    NSString *_titleText;
    NSString *_subtitleText;
    BOOL _loop;
    BOOL _muted;
    BOOL _audioOnly;
    BOOL _fillMode;
    BOOL _controlsVisible;
    BOOL _isSeeking;
    BOOL _observingItem;
    BOOL _dismissing;
    BOOL _isUnsupportedVideo;
    BOOL _hasVideoTrack;
    BOOL _softwareVideoAttempted;
    BOOL _softwareVideoActive;
    BOOL _usingH264Cache;
    NSString *_pendingH264Path;
    MGHEVCVideoView *_swVideoView;
    double _playbackRate;
    void (^_shareHandler)(NSString *path);

    UIView *_backdrop;
    UIView *_videoContainer;
    AVPlayer *_player;
    AVPlayerItem *_playerItem;
    AVPlayerLayer *_playerLayer;
    id _timeObserver;

    UIView *_audioCard;
    UIImageView *_audioIcon;
    UILabel *_audioTitleLabel;

    UIActivityIndicatorView *_spinner;
    UIView *_errorCard;
    UILabel *_errorLabel;
    UIButton *_errorShareBtn;

    MGTelegramVideoControlsView *_centerControls;
    UILabel *_seekBadge;
    UILabel *_toastLabel;
    MGTelegramRateToastView *_rateToast;

    UIView *_topScrim;
    CAGradientLayer *_topScrimGrad;
    UIView *_backPill;
    UIButton *_closeBtn;
    UIView *_titlePill;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    UIView *_morePill;
    UIButton *_moreBtn;

    UIView *_bottomScrim;
    CAGradientLayer *_bottomScrimGrad;
    MGTelegramGalleryScrubberBar *_scrubberBar;
    UIView *_sharePill;
    UIButton *_shareBtn;
    UIView *_rightPill;
    MGTelegramSettingsButton *_speedBtn;
    UIButton *_aspectBtn;
    UIButton *_muteBtn;

    MGTelegramVideoContextMenu *_contextMenu;
    NSInteger _openMenuKind; /* 0=none, 1=settings, 2=more */

    NSTimer *_longSeekTimer;
    NSInteger _longSeekTicks;
    BOOL _longSeekWasPlaying;
    BOOL _edgeRateActive;
    float _edgeRateSavedRate;
}
@end

@implementation MGVideoPlayerView

+ (MGVideoPlayerView *)presentInView:(UIView *)host
                                path:(NSString *)path
                               title:(NSString *)title
                            subtitle:(NSString *)subtitle
                                loop:(BOOL)loop
                               muted:(BOOL)muted
                           audioOnly:(BOOL)audioOnly
                        shareHandler:(void (^)(NSString *path))shareHandler {
    if (!host || !path.length) return nil;
    MGVideoPlayerView *v = [[MGVideoPlayerView alloc] initWithFrame:host.bounds
                                                               path:path
                                                              title:title
                                                           subtitle:subtitle
                                                               loop:loop
                                                              muted:muted
                                                          audioOnly:audioOnly
                                                       shareHandler:shareHandler];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [host addSubview:v];
    [v release];
    return v;
}

- (id)initWithFrame:(CGRect)frame
               path:(NSString *)path
              title:(NSString *)title
           subtitle:(NSString *)subtitle
               loop:(BOOL)loop
              muted:(BOOL)muted
          audioOnly:(BOOL)audioOnly
       shareHandler:(void (^)(NSString *))shareHandler {
    self = [super initWithFrame:frame];
    if (self) {
        _path = [path copy];
        _titleText = [(title.length ? title : [path lastPathComponent]) copy];
        _subtitleText = [(subtitle ? subtitle : @"") copy];
        _loop = loop;
        _muted = muted;
        _audioOnly = audioOnly;
        _controlsVisible = YES;
        _playbackRate = 1.0;
        _shareHandler = [shareHandler copy];

        if (!muted) {
            [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
            [[AVAudioSession sharedInstance] setActive:YES error:nil];
        }

        _backdrop = [[UIView alloc] initWithFrame:self.bounds];
        _backdrop.backgroundColor = [UIColor blackColor];
        [self addSubview:_backdrop];

        _videoContainer = [[UIView alloc] initWithFrame:self.bounds];
        _videoContainer.backgroundColor = [UIColor clearColor];
        [self addSubview:_videoContainer];

        NSString *playPath = (!audioOnly) ? [MGHEVCVideoView cachedH264PathForHEVCPath:path] : nil;
        if (playPath.length) {
            _usingH264Cache = YES;
        } else {
            playPath = path;
        }
        NSURL *url = [NSURL fileURLWithPath:playPath];
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
        _playerItem = [[AVPlayerItem alloc] initWithAsset:asset];
        _player = [[AVPlayer alloc] initWithPlayerItem:_playerItem];
        [self applyMuteState];

        if (!audioOnly) {
            _playerLayer = [[AVPlayerLayer playerLayerWithPlayer:_player] retain];
            _playerLayer.videoGravity = AVLayerVideoGravityResizeAspect;
            _playerLayer.frame = _videoContainer.bounds;
            [_videoContainer.layer addSublayer:_playerLayer];
        } else {
            _audioCard = [[UIView alloc] initWithFrame:CGRectZero];
            _audioCard.backgroundColor = [UIColor colorWithWhite:0.12f alpha:0.92f];
            _audioCard.layer.cornerRadius = 18.0f;
            [self addSubview:_audioCard];

            _audioIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
            _audioIcon.image = [MGIconCatalog coloredIcon:MGIconSoundOn size:44.0f color:[UIColor whiteColor]];
            _audioIcon.contentMode = UIViewContentModeCenter;
            [_audioCard addSubview:_audioIcon];

            _audioTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
            _audioTitleLabel.text = _titleText;
            _audioTitleLabel.textAlignment = NSTextAlignmentCenter;
            _audioTitleLabel.font = [MGPlatform systemFontOfSize:15.5f semibold:YES];
            _audioTitleLabel.textColor = [UIColor whiteColor];
            _audioTitleLabel.numberOfLines = 2;
            _audioTitleLabel.backgroundColor = [UIColor clearColor];
            [_audioCard addSubview:_audioTitleLabel];
        }

        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
        _spinner.hidesWhenStopped = YES;
        [_spinner startAnimating];
        [self addSubview:_spinner];

        _centerControls = [[MGTelegramVideoControlsView alloc] initWithFrame:CGRectZero];
        [_centerControls.playPauseButton addTarget:self action:@selector(onTogglePlay) forControlEvents:UIControlEventTouchUpInside];
        [_centerControls.backwardButton addTarget:self action:@selector(onSeekBack15) forControlEvents:UIControlEventTouchUpInside];
        [_centerControls.forwardButton addTarget:self action:@selector(onSeekFwd15) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *backLP = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onBackLongPress:)];
        backLP.minimumPressDuration = 0.3;
        [_centerControls.backwardButton addGestureRecognizer:backLP];
        [backLP release];
        UILongPressGestureRecognizer *fwdLP = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onFwdLongPress:)];
        fwdLP.minimumPressDuration = 0.3;
        [_centerControls.forwardButton addGestureRecognizer:fwdLP];
        [fwdLP release];
        [self addSubview:_centerControls];

        _seekBadge = [[UILabel alloc] initWithFrame:CGRectZero];
        _seekBadge.font = [MGPlatform systemFontOfSize:15.0f semibold:YES];
        _seekBadge.textColor = [UIColor whiteColor];
        _seekBadge.textAlignment = NSTextAlignmentCenter;
        _seekBadge.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.55f];
        _seekBadge.layer.cornerRadius = 16.0f;
        _seekBadge.layer.masksToBounds = YES;
        _seekBadge.alpha = 0.0f;
        [self addSubview:_seekBadge];

        _toastLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _toastLabel.font = [MGPlatform systemFontOfSize:13.5f semibold:YES];
        _toastLabel.textColor = [UIColor whiteColor];
        _toastLabel.textAlignment = NSTextAlignmentCenter;
        _toastLabel.backgroundColor = [UIColor colorWithWhite:0.12f alpha:0.90f];
        _toastLabel.layer.cornerRadius = 15.0f;
        _toastLabel.layer.masksToBounds = YES;
        _toastLabel.alpha = 0.0f;
        [self addSubview:_toastLabel];

        _rateToast = [[MGTelegramRateToastView alloc] initWithFrame:CGRectZero];

        _errorCard = [[UIView alloc] initWithFrame:CGRectZero];
        _errorCard.backgroundColor = [UIColor colorWithWhite:0.13f alpha:0.94f];
        _errorCard.layer.cornerRadius = 14.0f;
        _errorCard.hidden = YES;
        [self addSubview:_errorCard];

        _errorLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _errorLabel.font = [MGPlatform systemFontOfSize:14.0f bold:NO];
        _errorLabel.textColor = [UIColor whiteColor];
        _errorLabel.textAlignment = NSTextAlignmentCenter;
        _errorLabel.numberOfLines = 0;
        _errorLabel.backgroundColor = [UIColor clearColor];
        [_errorCard addSubview:_errorLabel];

        _errorShareBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [_errorShareBtn setTitle:MGLoc(@"Profile.Share") forState:UIControlStateNormal];
        [_errorShareBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _errorShareBtn.titleLabel.font = [MGPlatform systemFontOfSize:14.0f semibold:YES];
        _errorShareBtn.backgroundColor = [MGTheme current].accentColor;
        _errorShareBtn.layer.cornerRadius = 10.0f;
        [_errorShareBtn addTarget:self action:@selector(onOpenExternal) forControlEvents:UIControlEventTouchUpInside];
        [_errorCard addSubview:_errorShareBtn];

        [self buildTopBar];
        [self buildBottomBar];

        UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onDoubleTap:)];
        doubleTap.numberOfTapsRequired = 2;
        doubleTap.delegate = self;
        [self addGestureRecognizer:doubleTap];

        UITapGestureRecognizer *singleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onSingleTap)];
        singleTap.numberOfTapsRequired = 1;
        singleTap.delegate = self;
        [singleTap requireGestureRecognizerToFail:doubleTap];
        [self addGestureRecognizer:singleTap];

        UILongPressGestureRecognizer *edgeLP = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onEdgeRateLongPress:)];
        edgeLP.minimumPressDuration = 0.35;
        edgeLP.delegate = self;
        [self addGestureRecognizer:edgeLP];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPanDismiss:)];
        pan.delegate = self;
        [self addGestureRecognizer:pan];

        [doubleTap release];
        [singleTap release];
        [edgeLP release];
        [pan release];

        [_playerItem addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:kMGPlayerItemStatusCtx];
        _observingItem = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onItemEnded:)
                                                     name:AVPlayerItemDidPlayToEndTimeNotification
                                                   object:_playerItem];

        __block MGVideoPlayerView *weakSelf = self;
        _timeObserver = [[_player addPeriodicTimeObserverForInterval:CMTimeMakeWithSeconds(0.15, 600)
                                                               queue:dispatch_get_main_queue()
                                                          usingBlock:^(CMTime time) {
            [weakSelf updateProgressTime:time];
        }] retain];

        self.alpha = 0.0f;
        [UIView animateWithDuration:0.18 animations:^{
            self.alpha = 1.0f;
        }];

        [_player play];
        [self updatePlayButtonAnimated:NO];
        [self scheduleControlsAutoHide];
        [self checkVideoCompatibility];
    }
    return self;
}

- (void)buildTopBar {
    _topScrim = [[UIView alloc] initWithFrame:CGRectZero];
    _topScrim.backgroundColor = [UIColor clearColor];
    [MGPlatform setAllowsGroupOpacity:NO onLayer:_topScrim.layer];
    [self addSubview:_topScrim];

    _topScrimGrad = [[CAGradientLayer layer] retain];
    _topScrimGrad.colors = [NSArray arrayWithObjects:
                            (id)[UIColor colorWithWhite:0.0f alpha:0.65f].CGColor,
                            (id)[UIColor colorWithWhite:0.0f alpha:0.0f].CGColor, nil];
    [_topScrim.layer addSublayer:_topScrimGrad];

    _backPill = MGVideoGlassPill(22.0f);
    [_topScrim addSubview:_backPill];

    _closeBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_closeBtn setImage:[MGIconCatalog coloredIcon:MGIconBack size:22.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_closeBtn addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_closeBtn targetView:_backPill];
    [_backPill addSubview:_closeBtn];

    _titlePill = MGVideoGlassPill(19.0f);
    [_topScrim addSubview:_titlePill];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.text = _titleText;
    _titleLabel.font = [MGPlatform systemFontOfSize:16.5f semibold:YES];
    _titleLabel.textColor = [UIColor whiteColor];
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.backgroundColor = [UIColor clearColor];
    [_titlePill addSubview:_titleLabel];

    _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _subtitleLabel.text = _subtitleText;
    _subtitleLabel.font = [MGPlatform systemFontOfSize:12.0f bold:NO];
    _subtitleLabel.textColor = [UIColor colorWithWhite:1.0f alpha:0.55f];
    _subtitleLabel.textAlignment = NSTextAlignmentCenter;
    _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _subtitleLabel.backgroundColor = [UIColor clearColor];
    [_titlePill addSubview:_subtitleLabel];

    _morePill = MGVideoGlassPill(22.0f);
    [_topScrim addSubview:_morePill];

    _moreBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_moreBtn setImage:MGTelegramMoreCircleImage() forState:UIControlStateNormal];
    [_moreBtn addTarget:self action:@selector(onMoreTap) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_moreBtn targetView:_morePill];
    [_morePill addSubview:_moreBtn];
}

- (void)buildBottomBar {
    _bottomScrim = [[UIView alloc] initWithFrame:CGRectZero];
    _bottomScrim.backgroundColor = [UIColor clearColor];
    [MGPlatform setAllowsGroupOpacity:NO onLayer:_bottomScrim.layer];
    [self addSubview:_bottomScrim];

    _bottomScrimGrad = [[CAGradientLayer layer] retain];
    _bottomScrimGrad.colors = [NSArray arrayWithObjects:
                               (id)[UIColor colorWithWhite:0.0f alpha:0.0f].CGColor,
                               (id)[UIColor colorWithWhite:0.0f alpha:0.72f].CGColor, nil];
    [_bottomScrim.layer addSublayer:_bottomScrimGrad];

    _scrubberBar = [[MGTelegramGalleryScrubberBar alloc] initWithFrame:CGRectZero];
    __block MGVideoPlayerView *weakSelf = self;
    _scrubberBar.scrubber.onScrubStart = ^{
        [weakSelf onScrubStart];
    };
    _scrubberBar.scrubber.onScrubChanged = ^(double timestamp, double multiplier) {
        [weakSelf onScrubTimeChanged:timestamp multiplier:multiplier];
    };
    _scrubberBar.scrubber.onScrubEnd = ^(double timestamp, BOOL committed) {
        [weakSelf onScrubTimeEnded:timestamp committed:committed];
    };
    [_bottomScrim addSubview:_scrubberBar];

    _sharePill = MGVideoGlassPill(22.0f);
    [_bottomScrim addSubview:_sharePill];

    _shareBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_shareBtn setImage:[MGIconCatalog coloredIcon:MGIconSelectionForward size:22.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_shareBtn addTarget:self action:@selector(onOpenExternal) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_shareBtn targetView:_sharePill];
    [_sharePill addSubview:_shareBtn];

    _rightPill = MGVideoGlassPill(22.0f);
    [_bottomScrim addSubview:_rightPill];

    _muteBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_muteBtn setImage:[MGIconCatalog coloredIcon:(_muted ? MGIconSoundOff : MGIconSoundOn) size:20.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_muteBtn addTarget:self action:@selector(onToggleMute) forControlEvents:UIControlEventTouchUpInside];
    [_rightPill addSubview:_muteBtn];

    _speedBtn = [[MGTelegramSettingsButton alloc] initWithFrame:CGRectZero];
    [_speedBtn addTarget:self action:@selector(onGearTap) forControlEvents:UIControlEventTouchUpInside];
    [_rightPill addSubview:_speedBtn];

    _aspectBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_aspectBtn setImage:[MGIconCatalog coloredIcon:MGIconExpand size:20.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_aspectBtn addTarget:self action:@selector(onToggleAspect) forControlEvents:UIControlEventTouchUpInside];
    _aspectBtn.hidden = _audioOnly;
    [_rightPill addSubview:_aspectBtn];
}

- (void)cleanupPlayer {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_longSeekTimer invalidate]; [_longSeekTimer release]; _longSeekTimer = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_swVideoView stop];
    [_swVideoView removeFromSuperview];
    [_swVideoView release];
    _swVideoView = nil;
    _softwareVideoActive = NO;
    if (_timeObserver && _player) {
        [_player removeTimeObserver:_timeObserver];
        [_timeObserver release];
        _timeObserver = nil;
    }
    if (_observingItem && _playerItem) {
        @try {
            [_playerItem removeObserver:self forKeyPath:@"status"];
        } @catch (NSException *ex) { (void)ex; }
        _observingItem = NO;
    }
    [_player pause];
    [_playerLayer removeFromSuperlayer];
    [_playerLayer release]; _playerLayer = nil;
    [_player release]; _player = nil;
    [_playerItem release]; _playerItem = nil;
}

- (void)dealloc {
    [self cleanupPlayer];
    [_contextMenu dismissAnimated:NO];
    [_contextMenu release]; _contextMenu = nil;
    [_pendingH264Path release];
    [_path release];
    [_titleText release];
    [_subtitleText release];
    [_shareHandler release];
    [_backdrop release];
    [_videoContainer release];
    [_audioCard release];
    [_audioIcon release];
    [_audioTitleLabel release];
    [_spinner release];
    [_errorCard release];
    [_errorLabel release];
    [_errorShareBtn release];
    [_centerControls release];
    [_seekBadge release];
    [_toastLabel release];
    [_rateToast release];
    [_topScrimGrad release];
    [_topScrim release];
    [_backPill release];
    [_closeBtn release];
    [_titlePill release];
    [_titleLabel release];
    [_subtitleLabel release];
    [_morePill release];
    [_moreBtn release];
    [_bottomScrimGrad release];
    [_bottomScrim release];
    [_scrubberBar release];
    [_sharePill release];
    [_shareBtn release];
    [_rightPill release];
    [_speedBtn release];
    [_aspectBtn release];
    [_muteBtn release];
    [super dealloc];
}

- (void)checkVideoCompatibility {
    if (_audioOnly || !_path.length || _usingH264Cache) return;
    if (_softwareVideoActive || _softwareVideoAttempted) return;

    /* Our MP4 reader does not depend on iOS 10 understanding HEVC, so it also
     * covers files whose video track AVFoundation hides entirely. */
    if ([MGHEVCVideoView canSoftwareDecodeFileAtPath:_path]) {
        _hasVideoTrack = YES;
        if ([self activateSoftwareVideo]) {
            _isUnsupportedVideo = NO;
            return;
        }
        _isUnsupportedVideo = YES;
        [self showUnsupportedVideoCardWithName:@"HEVC (H.265)"];
        return;
    }

    NSURL *url = [NSURL fileURLWithPath:_path];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    NSArray *videoTracks = [asset tracksWithMediaType:AVMediaTypeVideo];
    if (videoTracks.count == 0) return;
    _hasVideoTrack = YES;

    BOOL hasPlayable = NO;
    BOOL isHEVC = NO;
    NSString *unsupportedName = nil;

    for (AVAssetTrack *track in videoTracks) {
        if (track.isPlayable) {
            hasPlayable = YES;
        }
        for (id desc in track.formatDescriptions) {
            CMFormatDescriptionRef fd = (CMFormatDescriptionRef)desc;
            FourCharCode sub = CMFormatDescriptionGetMediaSubType(fd);
            if (sub == 'hvc1' || sub == 'hev1') {
                isHEVC = YES;
                unsupportedName = @"HEVC (H.265)";
            } else if (!isHEVC && (sub == 'vp09' || sub == 'av01')) {
                unsupportedName = (sub == 'vp09') ? @"VP9" : @"AV1";
            }
        }
    }

    if (isHEVC) {
        if ([self activateSoftwareVideo]) {
            _isUnsupportedVideo = NO;
            return;
        }
        _isUnsupportedVideo = YES;
        [self showUnsupportedVideoCardWithName:@"HEVC (H.265)"];
        return;
    }

    if (!hasPlayable) {
        _isUnsupportedVideo = YES;
        [self showUnsupportedVideoCardWithName:(unsupportedName ? unsupportedName : @"HEVC")];
    }
}

- (BOOL)activateSoftwareVideo {
    if (_softwareVideoActive) return YES;
    if (_softwareVideoAttempted) return NO;
    _softwareVideoAttempted = YES;

    MGHEVCVideoView *v = [[MGHEVCVideoView alloc] initWithPath:_path];
    v.frame = _videoContainer.bounds;
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    __block MGVideoPlayerView *weakSelf = self;
    v.onFailure = ^{
        [weakSelf softwareVideoDidFail];
    };
    v.onFirstFrame = ^{
        [weakSelf->_spinner stopAnimating];
    };
    v.onH264CacheReady = ^(NSString *h264Path) {
        [weakSelf->_pendingH264Path release];
        weakSelf->_pendingH264Path = [h264Path copy];
    };
    [_videoContainer addSubview:v];
    if ([v startWithClockPlayer:_player]) {
        _swVideoView = v;
        _softwareVideoActive = YES;
        _playerLayer.hidden = YES;
        [_videoContainer bringSubviewToFront:v];
        return YES;
    }
    [v removeFromSuperview];
    [v release];
    return NO;
}

- (void)softwareVideoDidFail {
    if (!_softwareVideoActive) return;
    _softwareVideoActive = NO;
    [_swVideoView stop];
    [_swVideoView removeFromSuperview];
    [_swVideoView release];
    _swVideoView = nil;
    _isUnsupportedVideo = YES;
    [self showUnsupportedVideoCardWithName:@"HEVC (H.265)"];
}

- (void)showUnsupportedVideoCardWithName:(NSString *)name {
    _errorCard.hidden = NO;
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    _errorLabel.text = ru
        ? [NSString stringWithFormat:@"Видео в формате %@\nне удалось декодировать программно.\nАудио играет на фоне.", name]
        : [NSString stringWithFormat:@"Could not decode %@ in software.\nAudio is playing in background.", name];
    [_errorShareBtn setTitle:(ru ? @"Открыть в VLC / плеере" : @"Open in VLC / Player") forState:UIControlStateNormal];
    [self bringSubviewToFront:_errorCard];
    [self setNeedsLayout];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != kMGPlayerItemStatusCtx) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!_playerItem) return;
        if (_playerItem.status == AVPlayerItemStatusReadyToPlay) {
            [_spinner stopAnimating];
            NSTimeInterval dur = CMTimeGetSeconds(_playerItem.duration);
            if (!isnan(dur) && !isinf(dur) && dur > 0.0) {
                [_scrubberBar updateWithTimestamp:0.0 duration:dur bufferingProgress:1.0f];
            }
            [self checkVideoCompatibility];
        } else if (_playerItem.status == AVPlayerItemStatusFailed) {
            [_spinner stopAnimating];
            [_centerControls setControlsVisible:NO animated:NO];
            _errorCard.hidden = NO;
            BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
            NSString *desc = _playerItem.error.localizedDescription;
            _errorLabel.text = desc.length
                ? [NSString stringWithFormat:@"%@\n%@", (ru ? @"Не удалось воспроизвести видео:" : @"Unable to play video:"), desc]
                : (ru ? @"Формат видео не поддерживается системой." : @"Video format is not supported on this iOS version.");
        }
    });
}

- (void)switchToPendingH264IfReady {
    if (!_pendingH264Path.length || _usingH264Cache || !_player) return;
    NSString *h264 = [_pendingH264Path retain];
    [_pendingH264Path release];
    _pendingH264Path = nil;
    _usingH264Cache = YES;

    [_swVideoView stop];
    [_swVideoView removeFromSuperview];
    [_swVideoView release];
    _swVideoView = nil;
    _softwareVideoActive = NO;

    if (_observingItem && _playerItem) {
        @try { [_playerItem removeObserver:self forKeyPath:@"status"]; } @catch (NSException *ex) { (void)ex; }
        _observingItem = NO;
    }
    [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:_playerItem];
    [_playerItem release];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:h264] options:nil];
    _playerItem = [[AVPlayerItem alloc] initWithAsset:asset];
    [_playerItem addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:kMGPlayerItemStatusCtx];
    _observingItem = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onItemEnded:)
                                                 name:AVPlayerItemDidPlayToEndTimeNotification
                                               object:_playerItem];
    [_player replaceCurrentItemWithPlayerItem:_playerItem];
    _playerLayer.hidden = NO;
    [h264 release];
}

- (void)onItemEnded:(NSNotification *)note {
    (void)note;
    if (!_player) return;
    [self switchToPendingH264IfReady];
    if (_loop) {
        [_player seekToTime:kCMTimeZero];
        [_player play];
        [self applySpeed];
    } else {
        [_player seekToTime:kCMTimeZero];
        [_player pause];
        [self updatePlayButtonAnimated:YES];
        [self setControlsVisible:YES animated:YES];
    }
}

- (void)updateProgressTime:(CMTime)time {
    if (!_playerItem || _isSeeking) return;
    NSTimeInterval cur = CMTimeGetSeconds(time);
    NSTimeInterval dur = CMTimeGetSeconds(_playerItem.duration);
    if (!isnan(cur) && !isinf(cur) && !isnan(dur) && !isinf(dur) && dur > 0.05) {
        [_scrubberBar updateWithTimestamp:cur duration:dur bufferingProgress:1.0f];
    }
    if (_player.rate != 0.0f && [_spinner isAnimating]) {
        [_spinner stopAnimating];
    }
    if (_hasVideoTrack && !_isUnsupportedVideo && !_softwareVideoActive && !_softwareVideoAttempted &&
        !_playerLayer.readyForDisplay && cur > 1.3) {
        if (![self activateSoftwareVideo]) {
            _isUnsupportedVideo = YES;
            [self showUnsupportedVideoCardWithName:@"HEVC (H.265)"];
        }
    }
}

- (float)currentSpeed {
    return (float)_playbackRate;
}

- (void)applySpeed {
    if (_player && _player.rate != 0.0f) {
        _player.rate = (float)_playbackRate;
    }
    [_speedBtn setSpeedText:MGTelegramFormatRateBadge(_playbackRate) animated:YES];
}

- (void)applyMuteState {
    if (!_player) return;
    if ([_player respondsToSelector:@selector(setMuted:)]) {
        [_player setMuted:_muted];
    }
    if ([_player respondsToSelector:@selector(setVolume:)]) {
        [_player setVolume:(_muted ? 0.0f : 1.0f)];
    }
    [_muteBtn setImage:[MGIconCatalog coloredIcon:(_muted ? MGIconSoundOff : MGIconSoundOn) size:20.0f color:[UIColor whiteColor]]
              forState:UIControlStateNormal];
}

- (void)updatePlayButtonAnimated:(BOOL)animated {
    BOOL playing = (_player && _player.rate != 0.0f);
    [_centerControls setPlaying:playing animated:animated];
    if (!_errorCard.hidden) {
        [_centerControls setControlsVisible:NO animated:NO];
    } else {
        [_centerControls setControlsVisible:_controlsVisible animated:animated];
    }
}

- (void)onTogglePlay {
    if (!_player) return;
    [MGPlatform triggerSelectionHaptic];
    if (_player.rate != 0.0f) {
        [_player pause];
        [_swVideoView setPaused:YES];
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(autoHideControls) object:nil];
    } else {
        if (_pendingH264Path.length && CMTimeGetSeconds(_player.currentTime) < 0.2) {
            [self switchToPendingH264IfReady];
        }
        [_player play];
        [_swVideoView setPaused:NO];
        [self applySpeed];
        [self scheduleControlsAutoHide];
    }
    [self updatePlayButtonAnimated:YES];
}

- (void)onSeekBack15 {
    [MGPlatform triggerSelectionHaptic];
    [self seekBySeconds:-15.0 showBadge:YES];
}

- (void)onSeekFwd15 {
    [MGPlatform triggerSelectionHaptic];
    [self seekBySeconds:15.0 showBadge:YES];
}

- (void)onBackLongPress:(UILongPressGestureRecognizer *)lp {
    if (lp.state == UIGestureRecognizerStateBegan) {
        [_longSeekTimer invalidate]; [_longSeekTimer release];
        _longSeekTicks = 0;
        _longSeekWasPlaying = (_player && _player.rate != 0.0f);
        if (_longSeekWasPlaying) [_player pause];
        _longSeekTimer = [[NSTimer scheduledTimerWithTimeInterval:0.1
                                                          target:self
                                                        selector:@selector(onLongSeekBackTick)
                                                        userInfo:nil
                                                         repeats:YES] retain];
    } else if (lp.state == UIGestureRecognizerStateEnded || lp.state == UIGestureRecognizerStateCancelled) {
        [_longSeekTimer invalidate]; [_longSeekTimer release]; _longSeekTimer = nil;
        if (_longSeekWasPlaying) {
            [_player play];
            [self applySpeed];
        }
    }
}

- (void)onLongSeekBackTick {
    _longSeekTicks++;
    double delta = (_longSeekTicks > 40) ? 3.2 : ((_longSeekTicks > 20) ? 1.6 : 0.8);
    [self seekBySeconds:-delta showBadge:NO];
}

- (void)onFwdLongPress:(UILongPressGestureRecognizer *)lp {
    if (!_player) return;
    if (lp.state == UIGestureRecognizerStateBegan) {
        _longSeekWasPlaying = (_player.rate != 0.0f);
        if (!_longSeekWasPlaying) [_player play];
        _player.rate = 4.0f;
        [_rateToast setRate:4.0];
        CGFloat topY = [MGPlatform topBarOriginYForView:self] + 54.0f;
        [_rateToast showInView:self topY:topY];
    } else if (lp.state == UIGestureRecognizerStateEnded || lp.state == UIGestureRecognizerStateCancelled) {
        [_rateToast hideAnimated];
        if (_longSeekWasPlaying) {
            [self applySpeed];
        } else {
            [_player pause];
        }
    }
}

- (void)onScrubStart {
    _isSeeking = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(autoHideControls) object:nil];
}

- (void)onScrubTimeChanged:(double)timestamp multiplier:(double)multiplier {
    if (!_playerItem) return;
    NSTimeInterval dur = CMTimeGetSeconds(_playerItem.duration);
    if (!isnan(dur) && !isinf(dur) && dur > 0.0) {
        _scrubberBar.leftTimeLabel.text = MGTelegramFormatDuration(timestamp, NO, dur);
        _scrubberBar.rightTimeLabel.text = MGTelegramFormatDuration(timestamp, YES, dur);
        NSString *ts = MGTelegramFormatDuration(timestamp, NO, dur);
        if (multiplier < 0.99) {
            NSString *ms = (multiplier < 0.05) ? @"0.01x" : ((multiplier < 0.3) ? @"0.25x" : @"0.5x");
            [_scrubberBar setScrubPrecisionText:[NSString stringWithFormat:@"%@ • %@", ts, ms] visible:YES];
        } else {
            [_scrubberBar setScrubPrecisionText:ts visible:YES];
        }
    }
}

- (void)onScrubTimeEnded:(double)timestamp committed:(BOOL)committed {
    [_scrubberBar setScrubPrecisionText:nil visible:NO];
    if (!_player || !_playerItem || !committed) {
        _isSeeking = NO;
        [self scheduleControlsAutoHide];
        return;
    }
    NSTimeInterval dur = CMTimeGetSeconds(_playerItem.duration);
    if (!isnan(dur) && !isinf(dur) && dur > 0.0) {
        CMTime target = CMTimeMakeWithSeconds(MAX(0.0, MIN(dur, timestamp)), 600);
        [_player seekToTime:target toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) {
            (void)finished;
            _isSeeking = NO;
        }];
    } else {
        _isSeeking = NO;
    }
    [self scheduleControlsAutoHide];
}

- (void)showToast:(NSString *)text {
    if (!text.length) return;
    _toastLabel.text = text;
    CGSize sz = [text sizeWithFont:_toastLabel.font];
    CGFloat w = self.bounds.size.width;
    CGFloat pw = MIN(w - 40.0f, sz.width + 28.0f);
    _toastLabel.frame = CGRectMake((w - pw) * 0.5f, self.bounds.size.height - 134.0f, pw, 30.0f);
    _toastLabel.alpha = 1.0f;
    [UIView animateWithDuration:0.35 delay:1.4 options:0 animations:^{
        _toastLabel.alpha = 0.0f;
    } completion:nil];
}

#pragma mark - Context Menus (Settings & More)

- (void)closePopupMenu {
    _openMenuKind = 0;
    [_speedBtn setMenuOpen:NO animated:YES];
    if (_contextMenu) {
        MGTelegramVideoContextMenu *m = _contextMenu;
        _contextMenu = nil;
        [m dismissAnimated:YES];
        [m release];
    }
    [self scheduleControlsAutoHide];
}

- (void)onGearTap {
    [MGPlatform triggerSelectionHaptic];
    if (_openMenuKind == 1) { [self closePopupMenu]; return; }
    [self closePopupMenu];
    _openMenuKind = 1;
    [_speedBtn setMenuOpen:YES animated:YES];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(autoHideControls) object:nil];

    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    static const double rates[5] = { 0.2, 0.5, 1.0, 1.5, 2.0 };
    NSArray *names = ru
        ? [NSArray arrayWithObjects:@"Очень медленно (0.2x)", @"Медленно (0.5x)", @"Стандартно (1x)", @"Быстро (1.5x)", @"Очень быстро (2x)", nil]
        : [NSArray arrayWithObjects:@"Very Slow (0.2x)", @"Slow (0.5x)", @"Normal (1x)", @"Fast (1.5x)", @"Very Fast (2x)", nil];

    __block MGVideoPlayerView *weakSelf = self;
    NSMutableArray *actions = [NSMutableArray array];
    for (NSInteger i = 0; i < 5; ++i) {
        double r = rates[i];
        BOOL sel = (fabs(_playbackRate - r) < 0.02);
        MGTelegramContextMenuAction *act = [MGTelegramContextMenuAction actionWithId:[NSString stringWithFormat:@"rate_%ld", (long)i]
                                                                               title:[names objectAtIndex:(NSUInteger)i]
                                                                            iconKind:(sel ? MGIconMenuCheck : -1)
                                                                             checked:sel
                                                                         destructive:NO
                                                                    startsNewSection:NO
                                                                             handler:^{
            weakSelf->_playbackRate = r;
            [weakSelf applySpeed];
        }];
        act.presetRate = r;
        [actions addObject:act];
    }
    [actions addObject:[MGTelegramContextMenuAction actionWithId:@"loop"
                                                           title:(ru ? @"Зациклить" : @"Loop")
                                                        iconKind:(_loop ? MGIconMenuCheck : MGIconRepeat)
                                                         checked:_loop
                                                     destructive:NO
                                                startsNewSection:YES
                                                         handler:^{
        weakSelf->_loop = !weakSelf->_loop;
    }]];

    CGRect anchor = [_speedBtn convertRect:_speedBtn.bounds toView:self];
    _contextMenu = [[MGTelegramVideoContextMenu presentInView:self
                                                   anchorRect:anchor
                                                  anchorOnTop:NO
                                                   showSlider:YES
                                                  sliderTitle:(ru ? @"Скорость" : @"Speed")
                                                  initialRate:_playbackRate
                                                onRateChanged:^(double rate, BOOL finished) {
        weakSelf->_playbackRate = rate;
        [weakSelf->_speedBtn setSpeedText:MGTelegramFormatRateBadge(rate) animated:finished];
        if (finished && weakSelf->_player && weakSelf->_player.rate != 0.0f) {
            weakSelf->_player.rate = (float)rate;
        }
    }
                                                 sectionTitle:(ru ? @"Скорость воспроизведения" : @"Playback Speed")
                                                      actions:actions
                                                    onDismiss:^{
        weakSelf->_openMenuKind = 0;
        [weakSelf->_speedBtn setMenuOpen:NO animated:YES];
        [weakSelf->_contextMenu release];
        weakSelf->_contextMenu = nil;
        [weakSelf scheduleControlsAutoHide];
    }] retain];
}

- (void)onMoreTap {
    [MGPlatform triggerSelectionHaptic];
    if (_openMenuKind == 2) { [self closePopupMenu]; return; }
    [self closePopupMenu];
    _openMenuKind = 2;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(autoHideControls) object:nil];

    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    __block MGVideoPlayerView *weakSelf = self;
    NSMutableArray *actions = [NSMutableArray array];
    if (!_audioOnly) {
        [actions addObject:[MGTelegramContextMenuAction actionWithId:@"save"
                                                               title:(ru ? @"Сохранить в галерею" : @"Save to Gallery")
                                                            iconKind:MGIconContextSave
                                                             checked:NO
                                                         destructive:NO
                                                    startsNewSection:NO
                                                             handler:^{
            [weakSelf onSaveToGallery];
        }]];
        [actions addObject:[MGTelegramContextMenuAction actionWithId:@"copy_frame"
                                                               title:(ru ? @"Копировать кадр" : @"Copy Frame")
                                                            iconKind:MGIconContextCopy
                                                             checked:NO
                                                         destructive:NO
                                                    startsNewSection:NO
                                                             handler:^{
            [weakSelf onCopyFrame];
        }]];
    }
    [actions addObject:[MGTelegramContextMenuAction actionWithId:@"share"
                                                           title:(ru ? @"Открыть в..." : @"Open In...")
                                                        iconKind:MGIconContextForward
                                                         checked:NO
                                                     destructive:NO
                                                startsNewSection:(actions.count > 0)
                                                         handler:^{
        [weakSelf onOpenExternal];
    }]];

    CGRect anchor = [_morePill convertRect:_morePill.bounds toView:self];
    _contextMenu = [[MGTelegramVideoContextMenu presentInView:self
                                                   anchorRect:anchor
                                                  anchorOnTop:YES
                                                   showSlider:NO
                                                  sliderTitle:nil
                                                  initialRate:1.0
                                                onRateChanged:nil
                                                 sectionTitle:nil
                                                      actions:actions
                                                    onDismiss:^{
        weakSelf->_openMenuKind = 0;
        [weakSelf->_contextMenu release];
        weakSelf->_contextMenu = nil;
        [weakSelf scheduleControlsAutoHide];
    }] retain];
}

- (void)onToggleMute {
    [MGPlatform triggerSelectionHaptic];
    _muted = !_muted;
    if (!_muted) {
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
        [[AVAudioSession sharedInstance] setActive:YES error:nil];
    }
    [self applyMuteState];
    [self scheduleControlsAutoHide];
}

- (void)onToggleAspect {
    [MGPlatform triggerSelectionHaptic];
    _fillMode = !_fillMode;
    if (_playerLayer) {
        _playerLayer.videoGravity = _fillMode ? AVLayerVideoGravityResizeAspectFill : AVLayerVideoGravityResizeAspect;
    }
    [_swVideoView setFillMode:_fillMode];
    [_aspectBtn setImage:[MGIconCatalog coloredIcon:(_fillMode ? MGIconCollapse : MGIconExpand) size:20.0f color:[UIColor whiteColor]]
                forState:UIControlStateNormal];
    [self scheduleControlsAutoHide];
}

- (void)onSaveToGallery {
    [MGPlatform triggerSelectionHaptic];
    [self closePopupMenu];
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    if (_path.length && UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(_path)) {
        UISaveVideoAtPathToSavedPhotosAlbum(_path, nil, NULL, NULL);
        [self showToast:(ru ? @"Сохранено в галерею" : @"Saved to Gallery")];
    } else {
        [self showToast:(ru ? @"Не удалось сохранить" : @"Cannot save video")];
    }
}

- (void)onCopyFrame {
    [MGPlatform triggerSelectionHaptic];
    [self closePopupMenu];
    if (!_player || !_path.length) return;
    UIImage *im = _swVideoView ? [_swVideoView currentFrameImage] : nil;
    if (!im) {
        NSString *usePath = [MGHEVCVideoView cachedH264PathForHEVCPath:_path];
        if (!usePath.length) usePath = _path;
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:usePath] options:nil];
        AVAssetImageGenerator *gen = [[AVAssetImageGenerator alloc] initWithAsset:asset];
        gen.appliesPreferredTrackTransform = YES;
        CGImageRef cg = [gen copyCGImageAtTime:[_player currentTime] actualTime:NULL error:NULL];
        [gen release];
        if (cg) {
            im = [UIImage imageWithCGImage:cg];
            CGImageRelease(cg);
        }
    }
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    if (im) {
        [[UIPasteboard generalPasteboard] setImage:im];
        [self showToast:(ru ? @"Кадр скопирован" : @"Frame copied")];
    } else {
        [self showToast:(ru ? @"Не удалось скопировать кадр" : @"Failed to copy frame")];
    }
}

- (void)onOpenExternal {
    [MGPlatform triggerSelectionHaptic];
    [self closePopupMenu];
    if (_shareHandler && _path.length) _shareHandler(_path);
}

#pragma mark - Gestures

- (void)onSingleTap {
    if (_openMenuKind != 0) {
        [self closePopupMenu];
        return;
    }
    [self setControlsVisible:!_controlsVisible animated:YES];
}

- (void)seekBySeconds:(double)delta showBadge:(BOOL)showBadge {
    if (!_player || !_playerItem) return;
    NSTimeInterval cur = CMTimeGetSeconds([_player currentTime]);
    NSTimeInterval dur = CMTimeGetSeconds(_playerItem.duration);
    if (isnan(cur) || isinf(cur)) cur = 0.0;
    if (isnan(dur) || isinf(dur) || dur <= 0.1) return;
    NSTimeInterval target = MAX(0.0, MIN(dur, cur + delta));
    [_player seekToTime:CMTimeMakeWithSeconds(target, 600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
    [_scrubberBar updateWithTimestamp:target duration:dur bufferingProgress:1.0f];

    if (showBadge) {
        _seekBadge.text = (delta > 0) ? @"+15s" : @"-15s";
        CGFloat w = self.bounds.size.width;
        CGFloat x = (delta > 0) ? (w * 0.72f - 36.0f) : (w * 0.28f - 36.0f);
        _seekBadge.frame = CGRectMake(x, self.bounds.size.height * 0.5f - 16.0f, 72.0f, 32.0f);
        _seekBadge.alpha = 1.0f;
        [UIView animateWithDuration:0.35 delay:0.35 options:0 animations:^{
            _seekBadge.alpha = 0.0f;
        } completion:nil];
    }
}

- (void)onDoubleTap:(UITapGestureRecognizer *)tap {
    if (!_player || !_playerItem) return;
    CGPoint pt = [tap locationInView:self];
    CGFloat w = self.bounds.size.width;
    if (pt.x < w * 0.30f) {
        [self seekBySeconds:-15.0 showBadge:YES];
    } else if (pt.x > w * 0.70f) {
        [self seekBySeconds:15.0 showBadge:YES];
    } else {
        [self onTogglePlay];
    }
}

- (void)onEdgeRateLongPress:(UILongPressGestureRecognizer *)lp {
    if (!_player || _audioOnly) return;
    CGPoint pt = [lp locationInView:self];
    CGFloat w = self.bounds.size.width;
    if (lp.state == UIGestureRecognizerStateBegan) {
        if (pt.x < w * 0.28f || pt.x > w * 0.72f) {
            _edgeRateActive = YES;
            _edgeRateSavedRate = (_player.rate != 0.0f) ? _player.rate : [self currentSpeed];
            if (_player.rate == 0.0f) [_player play];
            _player.rate = 2.0f;
            [_rateToast setRate:2.0];
            CGFloat topY = [MGPlatform topBarOriginYForView:self] + 54.0f;
            [_rateToast showInView:self topY:topY];
            [MGPlatform triggerSelectionHaptic];
        }
    } else if (lp.state == UIGestureRecognizerStateEnded || lp.state == UIGestureRecognizerStateCancelled) {
        if (_edgeRateActive) {
            _edgeRateActive = NO;
            [_rateToast hideAnimated];
            if (_player.rate != 0.0f) {
                _player.rate = _edgeRateSavedRate;
            }
        }
    }
}

- (void)onPanDismiss:(UIPanGestureRecognizer *)pan {
    CGPoint tr = [pan translationInView:self];
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat d = fabsf((float)tr.y);
        CGFloat frac = MAX(0.0f, 1.0f - d / 260.0f);
        _backdrop.alpha = frac;
        _videoContainer.transform = CGAffineTransformMakeTranslation(0.0f, tr.y);
        _audioCard.transform = CGAffineTransformMakeTranslation(0.0f, tr.y);
        _topScrim.alpha = _controlsVisible ? frac : 0.0f;
        _bottomScrim.alpha = _controlsVisible ? frac : 0.0f;
        _centerControls.alpha = _controlsVisible ? frac : 0.0f;
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGPoint vel = [pan velocityInView:self];
        if (fabsf((float)tr.y) > 90.0f || fabsf((float)vel.y) > 650.0f) {
            [self dismiss];
        } else {
            [UIView animateWithDuration:0.22 animations:^{
                _backdrop.alpha = 1.0f;
                _videoContainer.transform = CGAffineTransformIdentity;
                _audioCard.transform = CGAffineTransformIdentity;
                _topScrim.alpha = _controlsVisible ? 1.0f : 0.0f;
                _bottomScrim.alpha = _controlsVisible ? 1.0f : 0.0f;
                _centerControls.alpha = _controlsVisible ? 1.0f : 0.0f;
            }];
        }
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *v = touch.view;
    while (v && v != self) {
        if ([v isKindOfClass:[UIControl class]] || [v isKindOfClass:[MGTelegramScrubberView class]]) return NO;
        v = v.superview;
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gestureRecognizer;
        CGPoint vel = [pan velocityInView:self];
        return fabsf((float)vel.y) > fabsf((float)vel.x);
    }
    return YES;
}

#pragma mark - Controls Visibility & Layout

- (void)scheduleControlsAutoHide {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(autoHideControls) object:nil];
    if (_player && _player.rate != 0.0f && _openMenuKind == 0 && !_isSeeking) {
        [self performSelector:@selector(autoHideControls) withObject:nil afterDelay:4.0];
    }
}

- (void)autoHideControls {
    if (_player && _player.rate != 0.0f && _openMenuKind == 0 && !_isSeeking) {
        [self setControlsVisible:NO animated:YES];
    }
}

- (void)setControlsVisible:(BOOL)visible animated:(BOOL)animated {
    _controlsVisible = visible;
    [self updatePlayButtonAnimated:animated];
    void (^apply)(void) = ^{
        CGFloat a = visible ? 1.0f : 0.0f;
        _topScrim.alpha = a;
        _bottomScrim.alpha = a;
    };
    if (animated) {
        [UIView animateWithDuration:0.25 animations:apply];
    } else {
        apply();
    }
    if (visible) [self scheduleControlsAutoHide];
}

- (void)dismiss {
    if (_dismissing) return;
    _dismissing = YES;
    [self cleanupPlayer];
    [UIView animateWithDuration:0.20 animations:^{
        self.alpha = 0.0f;
    } completion:^(BOOL fin) {
        (void)fin;
        [self removeFromSuperview];
    }];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (b.size.width <= 0.0f || b.size.height <= 0.0f) return;

    _backdrop.frame = b;
    _videoContainer.frame = b;
    if (_playerLayer) _playerLayer.frame = _videoContainer.bounds;
    if (_swVideoView) _swVideoView.frame = _videoContainer.bounds;
    _spinner.center = CGPointMake(b.size.width * 0.5f, b.size.height * 0.5f);
    _centerControls.frame = CGRectMake(floorf((b.size.width - 300.0f) * 0.5f),
                                       floorf((b.size.height - 110.0f) * 0.5f),
                                       300.0f, 110.0f);

    if (_audioCard) {
        CGFloat cw = MIN(260.0f, b.size.width - 48.0f);
        _audioCard.frame = CGRectMake((b.size.width - cw) * 0.5f, (b.size.height - 150.0f) * 0.5f, cw, 150.0f);
        _audioIcon.frame = CGRectMake((cw - 56.0f) * 0.5f, 22.0f, 56.0f, 56.0f);
        _audioTitleLabel.frame = CGRectMake(14.0f, 86.0f, cw - 28.0f, 44.0f);
    }

    CGFloat ew = MIN(300.0f, b.size.width - 32.0f);
    _errorCard.frame = CGRectMake((b.size.width - ew) * 0.5f, (b.size.height - 164.0f) * 0.5f, ew, 164.0f);
    _errorLabel.frame = CGRectMake(14.0f, 14.0f, ew - 28.0f, 88.0f);
    _errorShareBtn.frame = CGRectMake(18.0f, 110.0f, ew - 36.0f, 40.0f);

    CGFloat topY = [MGPlatform topBarOriginYForView:self];
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self];
    CGFloat botPad = MAX(safe.bottom, 10.0f);
    CGFloat w = b.size.width;

    CGFloat side = (w <= 320.0f) ? 10.0f : 14.0f;
    CGFloat barH = (w <= 320.0f) ? 42.0f : 44.0f;
    CGFloat topH = topY + barH + 28.0f;
    _topScrim.frame = CGRectMake(0.0f, 0.0f, w, topH);
    _topScrimGrad.frame = _topScrim.bounds;

    CGFloat cy = topY;
    _backPill.frame = CGRectMake(side, cy, barH, barH);
    _closeBtn.frame = _backPill.bounds;
    _morePill.frame = CGRectMake(w - side - barH, cy, barH, barH);
    _moreBtn.frame = _morePill.bounds;

    CGFloat maxTitleW = MAX(100.0f, w - 136.0f);
    CGFloat t1w = [_titleText sizeWithFont:_titleLabel.font].width;
    CGFloat t2w = _subtitleText.length ? [_subtitleText sizeWithFont:_subtitleLabel.font].width : 0.0f;
    CGFloat pillW = MIN(maxTitleW, MAX(120.0f, MAX(t1w, t2w) + 32.0f));
    CGFloat pillH = _subtitleText.length ? 42.0f : 38.0f;
    _titlePill.frame = CGRectMake(floorf((w - pillW) * 0.5f), cy + 1.0f, pillW, pillH);
    _titlePill.layer.cornerRadius = pillH * 0.5f;
    if (_subtitleText.length) {
        _titleLabel.frame = CGRectMake(14.0f, 4.0f, pillW - 28.0f, 20.0f);
        _subtitleLabel.frame = CGRectMake(14.0f, 23.0f, pillW - 28.0f, 15.0f);
        _subtitleLabel.hidden = NO;
    } else {
        _titleLabel.frame = CGRectMake(14.0f, 0.0f, pillW - 28.0f, pillH);
        _subtitleLabel.hidden = YES;
    }

    CGFloat sideInset = (botPad <= 32.0f) ? 20.0f : 12.0f;
    CGFloat bottomH = 114.0f + botPad;
    _bottomScrim.frame = CGRectMake(0.0f, b.size.height - bottomH, w, bottomH);
    _bottomScrimGrad.frame = _bottomScrim.bounds;

    _scrubberBar.frame = CGRectMake(sideInset, 10.0f, w - sideInset * 2.0f, 44.0f);

    CGFloat barY = 62.0f;
    _sharePill.frame = CGRectMake(sideInset, barY, 44.0f, 44.0f);
    _shareBtn.frame = _sharePill.bounds;

    NSInteger rightBtns = _audioOnly ? 2 : 3;
    CGFloat rightW = (CGFloat)rightBtns * 42.0f + 8.0f;
    _rightPill.frame = CGRectMake(w - sideInset - rightW, barY, rightW, 44.0f);
    CGFloat rx = 4.0f;
    _muteBtn.frame = CGRectMake(rx, 0.0f, 42.0f, 44.0f);
    rx += 42.0f;
    _speedBtn.frame = CGRectMake(rx, 0.0f, 42.0f, 44.0f);
    rx += 42.0f;
    if (!_audioOnly) {
        _aspectBtn.frame = CGRectMake(rx, 0.0f, 42.0f, 44.0f);
    }
}

@end
