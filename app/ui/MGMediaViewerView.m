#import "MGMediaViewerView.h"
#import "MGAnimation.h"
#import "MGHEVCVideoView.h"
#import "MGSession.h"
#import "MGIconCatalog.h"
#import "MGPlatform.h"
#import "MGTelegramPlayerUI.h"
#import "MGTheme.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <QuartzCore/QuartzCore.h>

static void *kMGGalleryItemStatusCtx = &kMGGalleryItemStatusCtx;

static UIView *MGGalleryGlassPill(CGFloat radius) {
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

@interface MGMediaPageView : UIView <UIScrollViewDelegate, UIGestureRecognizerDelegate> {
    MGMessageItem *_msg;
    BOOL _isVideo;
    BOOL _isActive;
    UIScrollView *_zoomScroll;
    UIImageView *_imageView;
    CGFloat _rotation;
    UIActivityIndicatorView *_spinner;

    UIButton *_videoActionBtn;
    CAShapeLayer *_progressRing;
    UILabel *_progressLabel;
    UILabel *_sizePill;
    UIView *_videoLayerHost;
}
@property (nonatomic, retain) MGMessageItem *msg;
@property (nonatomic, readonly) BOOL isVideo;
@property (nonatomic, readonly) UIScrollView *zoomScroll;
@property (nonatomic, readonly) UIImageView *imageView;
@property (nonatomic, readonly) UIView *videoLayerHost;
@property (nonatomic, copy) void (^onActionTap)(MGMediaPageView *page);

- (id)initWithFrame:(CGRect)frame message:(MGMessageItem *)msg;
- (void)loadMediaContent;
- (void)refreshDownloadProgress;
- (void)resetZoom;
- (void)setActive:(BOOL)active;
@end

@implementation MGMediaPageView
@synthesize msg = _msg, isVideo = _isVideo, zoomScroll = _zoomScroll, imageView = _imageView, videoLayerHost = _videoLayerHost, onActionTap = _onActionTap;

- (id)initWithFrame:(CGRect)frame message:(MGMessageItem *)msg {
    self = [super initWithFrame:frame];
    if (self) {
        _msg = [msg retain];
        _isVideo = (msg.mediaType == 2 && msg.docId != 0);
        self.backgroundColor = [UIColor clearColor];

        _zoomScroll = [[UIScrollView alloc] initWithFrame:self.bounds];
        _zoomScroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _zoomScroll.minimumZoomScale = 1.0f;
        _zoomScroll.maximumZoomScale = _isVideo ? 1.0f : 5.0f;
        _zoomScroll.showsHorizontalScrollIndicator = NO;
        _zoomScroll.showsVerticalScrollIndicator = NO;
        _zoomScroll.delegate = self;
        _zoomScroll.backgroundColor = [UIColor clearColor];
        [self addSubview:_zoomScroll];

        _imageView = [[UIImageView alloc] initWithFrame:_zoomScroll.bounds];
        _imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _imageView.contentMode = UIViewContentModeScaleAspectFit;
        _imageView.userInteractionEnabled = YES;
        [_zoomScroll addSubview:_imageView];

        if (_isVideo) {
            _videoLayerHost = [[UIView alloc] initWithFrame:self.bounds];
            _videoLayerHost.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            _videoLayerHost.backgroundColor = [UIColor clearColor];
            _videoLayerHost.userInteractionEnabled = NO;
            [self addSubview:_videoLayerHost];

            _videoActionBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
            _videoActionBtn.frame = CGRectMake(0.0f, 0.0f, 58.0f, 58.0f);
            _videoActionBtn.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.54f];
            _videoActionBtn.layer.cornerRadius = 29.0f;
            [_videoActionBtn addTarget:self action:@selector(onVideoActionTap) forControlEvents:UIControlEventTouchUpInside];
            [self addSubview:_videoActionBtn];

            _progressRing = [[CAShapeLayer layer] retain];
            _progressRing.fillColor = [UIColor clearColor].CGColor;
            _progressRing.strokeColor = [UIColor whiteColor].CGColor;
            _progressRing.lineWidth = 3.2f;
            _progressRing.lineCap = kCALineCapRound;
            _progressRing.hidden = YES;
            _progressRing.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(29.0f, 29.0f)
                                                                radius:24.0f
                                                            startAngle:-(CGFloat)M_PI_2
                                                              endAngle:(CGFloat)(M_PI * 1.5)
                                                             clockwise:YES].CGPath;
            [_videoActionBtn.layer addSublayer:_progressRing];

            _progressLabel = [[UILabel alloc] initWithFrame:_videoActionBtn.bounds];
            _progressLabel.font = [MGPlatform systemFontOfSize:12.5f bold:YES];
            _progressLabel.textColor = [UIColor whiteColor];
            _progressLabel.textAlignment = NSTextAlignmentCenter;
            _progressLabel.backgroundColor = [UIColor clearColor];
            _progressLabel.hidden = YES;
            [_videoActionBtn addSubview:_progressLabel];

            _sizePill = [[UILabel alloc] initWithFrame:CGRectZero];
            _sizePill.font = [MGPlatform systemFontOfSize:12.0f semibold:YES];
            _sizePill.textColor = [UIColor whiteColor];
            _sizePill.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.56f];
            _sizePill.textAlignment = NSTextAlignmentCenter;
            _sizePill.layer.cornerRadius = 9.0f;
            _sizePill.layer.masksToBounds = YES;
            _sizePill.hidden = YES;
            [self addSubview:_sizePill];
        } else {
            UIRotationGestureRecognizer *rot = [[UIRotationGestureRecognizer alloc] initWithTarget:self action:@selector(onRotate:)];
            rot.delegate = self;
            [_imageView addGestureRecognizer:rot];
            [rot release];
        }

        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
        _spinner.hidesWhenStopped = YES;
        [self addSubview:_spinner];

        [self loadMediaContent];
        [self refreshDownloadProgress];
    }
    return self;
}

- (void)dealloc {
    [_msg release];
    [_zoomScroll release];
    [_imageView release];
    [_videoLayerHost release];
    [_videoActionBtn release];
    [_progressRing release];
    [_progressLabel release];
    [_sizePill release];
    [_spinner release];
    [_onActionTap release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _spinner.center = CGPointMake(b.size.width * 0.5f, b.size.height * 0.5f);
    if (_zoomScroll.zoomScale <= 1.01f) {
        _imageView.frame = _zoomScroll.bounds;
    }
    if (_videoActionBtn) {
        _videoActionBtn.center = CGPointMake(b.size.width * 0.5f, b.size.height * 0.5f);
        if (!_sizePill.hidden) {
            CGSize sz = [_sizePill.text sizeWithFont:_sizePill.font];
            CGFloat pw = sz.width + 18.0f;
            _sizePill.frame = CGRectMake((b.size.width - pw) * 0.5f,
                                         CGRectGetMaxY(_videoActionBtn.frame) + 10.0f,
                                         pw, 20.0f);
        }
    }
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    (void)scrollView;
    return _isVideo ? nil : _imageView;
}

- (void)scrollViewDidZoom:(UIScrollView *)scrollView {
    if (_isVideo) return;
    CGSize bs = scrollView.bounds.size;
    CGSize cs = scrollView.contentSize;
    CGFloat offX = (cs.width < bs.width) ? ((bs.width - cs.width) * 0.5f) : 0.0f;
    CGFloat offY = (cs.height < bs.height) ? ((bs.height - cs.height) * 0.5f) : 0.0f;
    _imageView.center = CGPointMake(cs.width * 0.5f + offX, cs.height * 0.5f + offY);
}

- (void)onRotate:(UIRotationGestureRecognizer *)gr {
    if (_isVideo) return;
    if (gr.state == UIGestureRecognizerStateChanged || gr.state == UIGestureRecognizerStateEnded) {
        _rotation += gr.rotation;
        gr.rotation = 0.0f;
        _imageView.transform = CGAffineTransformMakeRotation(_rotation);
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)gestureRecognizer; (void)otherGestureRecognizer;
    return YES;
}

- (void)resetZoom {
    _rotation = 0.0f;
    _imageView.transform = CGAffineTransformIdentity;
    if (_zoomScroll.zoomScale != 1.0f) {
        [_zoomScroll setZoomScale:1.0f animated:NO];
    }
}

- (void)toggleDoubleTapAtPoint:(CGPoint)ptInSelf {
    if (_isVideo) return;
    if (_zoomScroll.zoomScale > 1.2f || fabsf((float)_rotation) > 0.05f) {
        _rotation = 0.0f;
        [UIView animateWithDuration:0.22 animations:^{
            _imageView.transform = CGAffineTransformIdentity;
            [_zoomScroll setZoomScale:1.0f animated:NO];
        }];
    } else {
        CGPoint p = [_imageView convertPoint:ptInSelf fromView:self];
        CGFloat z = 2.5f;
        CGFloat w = _zoomScroll.bounds.size.width / z;
        CGFloat h = _zoomScroll.bounds.size.height / z;
        CGRect zoomRect = CGRectMake(p.x - w * 0.5f, p.y - h * 0.5f, w, h);
        [_zoomScroll zoomToRect:zoomRect animated:YES];
    }
}

- (void)setActive:(BOOL)active {
    _isActive = active;
    if (!_isVideo) return;
    [self refreshDownloadProgress];
}

- (void)onVideoActionTap {
    if (_onActionTap) _onActionTap(self);
}

- (void)loadMediaContent {
    MGSession *sess = [MGSession shared];
    if (_isVideo) {
        UIImage *thumb = [sess cachedThumbImageForMessage:_msg size:CGSizeMake(280.0f, 280.0f) hasCaption:NO];
        if (thumb) {
            _imageView.image = thumb;
        } else {
            NSString *tp = [sess cachedThumbPathForMessage:_msg];
            if (tp && [[NSFileManager defaultManager] fileExistsAtPath:tp]) {
                _imageView.image = [MGSession decodeImageAtPath:tp];
            } else if (!_msg.thumbFailed) {
                [sess downloadThumbForMessage:_msg completion:nil];
            }
        }
        return;
    }

    UIImage *memImg = [sess cachedFullPhotoImageForMessage:_msg];
    if (memImg) {
        [_spinner stopAnimating];
        _imageView.image = memImg;
        return;
    }

    NSString *path = [sess cachedPhotoPathForMessage:_msg];
    if (path && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [_spinner stopAnimating];
        MGMediaPageView *pageRef = [self retain];
        NSString *pCopy = [path copy];
        int64_t expectedId = _msg.photoId;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            UIImage *decoded = [UIImage imageWithContentsOfFile:pCopy];
            if (decoded) {
                UIGraphicsBeginImageContextWithOptions(decoded.size, NO, decoded.scale);
                [decoded drawAtPoint:CGPointZero];
                UIImage *ready = UIGraphicsGetImageFromCurrentImageContext();
                UIGraphicsEndImageContext();
                if (ready) decoded = ready;
            }
            [decoded retain];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (decoded) {
                    [[MGSession shared] cacheFullPhotoImage:decoded forPhotoId:expectedId];
                }
                if (pageRef.msg.photoId == expectedId && decoded) {
                    pageRef.imageView.image = decoded;
                }
                [decoded release];
                [pCopy release];
                [pageRef release];
            });
        });
    } else {
        UIImage *thumb = [sess cachedThumbImageForMessage:_msg size:CGSizeMake(240.0f, 240.0f) hasCaption:NO];
        if (thumb) _imageView.image = thumb;
        [_spinner startAnimating];
        [sess downloadPhotoForMessage:_msg completion:nil];
    }
}

- (void)refreshDownloadProgress {
    if (!_isVideo) return;
    MGSession *sess = [MGSession shared];
    BOOL dl = [sess isDocumentDownloading:_msg.docId];
    BOOL cached = !dl && [sess isDocumentCachedForMessage:_msg];
    if (cached) {
        _videoActionBtn.hidden = YES;
        _progressRing.hidden = YES;
        _progressLabel.hidden = YES;
        _sizePill.hidden = YES;
        _imageView.hidden = _isActive;
        return;
    }
    _imageView.hidden = NO;
    _videoActionBtn.hidden = NO;
    if (dl) {
        float prog = [sess downloadProgressForDocument:_msg.docId];
        [_videoActionBtn setImage:nil forState:UIControlStateNormal];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _progressRing.hidden = NO;
        _progressRing.strokeEnd = MAX(0.06f, MIN(1.0f, prog));
        [CATransaction commit];
        _progressLabel.hidden = NO;
        _progressLabel.text = [NSString stringWithFormat:@"%d%%", (int)(prog * 100.0f)];
        if (_msg.docSize > 0) {
            int64_t rec = [sess downloadedBytesForDocument:_msg.docId];
            _sizePill.hidden = NO;
            _sizePill.text = [NSString stringWithFormat:@"%.1f / %.1f MB",
                              (double)rec / (1024.0 * 1024.0),
                              (double)_msg.docSize / (1024.0 * 1024.0)];
        } else {
            _sizePill.hidden = YES;
        }
    } else {
        _progressRing.hidden = YES;
        _progressLabel.hidden = YES;
        [_videoActionBtn setImage:[MGIconCatalog coloredIcon:MGIconDownloadArrow size:24.0f color:[UIColor whiteColor]]
                         forState:UIControlStateNormal];
        if (_msg.docSize > 0) {
            _sizePill.hidden = NO;
            _sizePill.text = [NSString stringWithFormat:@"%.1f MB", (double)_msg.docSize / (1024.0 * 1024.0)];
        } else {
            _sizePill.hidden = YES;
        }
    }
    [self setNeedsLayout];
}

@end

@interface MGMediaViewerView () <UIScrollViewDelegate, UIGestureRecognizerDelegate> {
    NSArray *_items;
    NSUInteger _currentIndex;
    NSString *_dialogTitle;
    void (^_shareHandler)(NSString *path);
    void (^_viewInChatHandler)(MGMessageItem *msg);

    UIView *_backdrop;
    UIScrollView *_pagerScroll;
    NSMutableDictionary *_activePages;

    /* Top Chrome (GalleryControllerNode + GalleryTitleView) */
    UIView *_topScrim;
    CAGradientLayer *_topScrimGrad;
    UIView *_backPill;
    UIButton *_closeBtn;
    UIView *_titlePill;
    UILabel *_authorLabel;
    UILabel *_dateLabel;
    UIView *_albumTagPill;
    UILabel *_counterLabel;
    UIView *_morePill;
    UIButton *_moreBtn;
    UIView *_photoSharePill;
    UIButton *_photoShareBtn;

    /* Caption */
    UIView *_captionCard;
    UILabel *_captionLabel;

    /* Bottom Photo Chrome */
    UIView *_photoBottomScrim;
    CAGradientLayer *_photoBottomGrad;
    UIView *_viewInChatPill;
    UIButton *_viewInChatBtn;
    UIView *_photoSavePill;
    UIButton *_photoSaveBtn;

    /* Bottom Video Scrubber & Controls (UniversalVideoGalleryItem + VideoPlaybackControlsComponent) */
    UIView *_bottomScrim;
    CAGradientLayer *_bottomScrimGrad;
    MGTelegramGalleryScrubberBar *_scrubberBar;
    UIView *_vidSharePill;
    UIButton *_vidShareBtn;
    UIView *_vidRightPill;
    UIButton *_vidMuteBtn;
    MGTelegramSettingsButton *_vidSpeedBtn;
    UIButton *_vidAspectBtn;

    MGTelegramVideoControlsView *_centerControls;
    UILabel *_seekBadge;
    UILabel *_toastLabel;
    MGTelegramRateToastView *_rateToast;

    /* Active Video Player */
    AVPlayer *_player;
    AVPlayerItem *_playerItem;
    AVPlayerLayer *_playerLayer;
    id _timeObserver;
    BOOL _observingItem;
    BOOL _isSeeking;
    BOOL _loop;
    BOOL _muted;
    BOOL _fillMode;
    double _playbackRate;
    int64_t _playingDocId;
    NSString *_playingPath;
    NSString *_pendingH264Path;
    BOOL _usingH264Cache;
    MGHEVCVideoView *_swVideoView;
    BOOL _softwareVideoAttempted;

    NSTimer *_longSeekTimer;
    NSInteger _longSeekTicks;
    BOOL _longSeekWasPlaying;
    BOOL _edgeRateActive;
    float _edgeRateSavedRate;

    /* Popups */
    MGTelegramVideoContextMenu *_contextMenu;
    NSInteger _openMenuKind;

    BOOL _controlsVisible;
    BOOL _dismissing;
    CGSize _lastSize;
}
@end

@implementation MGMediaViewerView

+ (MGMediaViewerView *)presentInView:(UIView *)host
                                items:(NSArray *)mediaItems
                           startIndex:(NSUInteger)startIndex
                          dialogTitle:(NSString *)dialogTitle
                         shareHandler:(void (^)(NSString *path))shareHandler {
    return [self presentInView:host
                         items:mediaItems
                    startIndex:startIndex
                   dialogTitle:dialogTitle
                  shareHandler:shareHandler
             viewInChatHandler:nil];
}

+ (MGMediaViewerView *)presentInView:(UIView *)host
                                items:(NSArray *)mediaItems
                           startIndex:(NSUInteger)startIndex
                          dialogTitle:(NSString *)dialogTitle
                         shareHandler:(void (^)(NSString *path))shareHandler
                    viewInChatHandler:(void (^)(MGMessageItem *msg))viewInChatHandler {
    if (!host || !mediaItems.count) return nil;
    if (startIndex >= mediaItems.count) startIndex = 0;
    MGMediaViewerView *v = [[MGMediaViewerView alloc] initWithFrame:host.bounds
                                                              items:mediaItems
                                                         startIndex:startIndex
                                                        dialogTitle:dialogTitle
                                                       shareHandler:shareHandler
                                                  viewInChatHandler:viewInChatHandler];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [host addSubview:v];
    [v release];
    return v;
}

- (id)initWithFrame:(CGRect)frame
              items:(NSArray *)items
         startIndex:(NSUInteger)startIndex
        dialogTitle:(NSString *)dialogTitle
       shareHandler:(void (^)(NSString *))shareHandler
  viewInChatHandler:(void (^)(MGMessageItem *))viewInChatHandler {
    self = [super initWithFrame:frame];
    if (self) {
        _items = [items retain];
        _currentIndex = startIndex;
        _dialogTitle = [(dialogTitle ? dialogTitle : @"") copy];
        _shareHandler = [shareHandler copy];
        _viewInChatHandler = [viewInChatHandler copy];
        _activePages = [[NSMutableDictionary alloc] initWithCapacity:4];
        _controlsVisible = YES;
        _playbackRate = 1.0;

        _backdrop = [[UIView alloc] initWithFrame:self.bounds];
        _backdrop.backgroundColor = [UIColor blackColor];
        [self addSubview:_backdrop];

        _pagerScroll = [[UIScrollView alloc] initWithFrame:self.bounds];
        _pagerScroll.pagingEnabled = YES;
        _pagerScroll.showsHorizontalScrollIndicator = NO;
        _pagerScroll.showsVerticalScrollIndicator = NO;
        _pagerScroll.delegate = self;
        _pagerScroll.backgroundColor = [UIColor clearColor];
        [self addSubview:_pagerScroll];

        _centerControls = [[MGTelegramVideoControlsView alloc] initWithFrame:CGRectZero];
        [_centerControls setControlsVisible:NO animated:NO];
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

        _captionCard = [[UIView alloc] initWithFrame:CGRectZero];
        _captionCard.backgroundColor = [UIColor clearColor];
        [MGPlatform setAllowsGroupOpacity:NO onLayer:_captionCard.layer];
        _captionCard.hidden = YES;
        [self addSubview:_captionCard];

        _captionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _captionLabel.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
        _captionLabel.textColor = [UIColor whiteColor];
        _captionLabel.numberOfLines = 4;
        _captionLabel.backgroundColor = [UIColor clearColor];
        _captionLabel.shadowColor = [UIColor colorWithWhite:0.0f alpha:0.65f];
        _captionLabel.shadowOffset = CGSizeMake(0.0f, 1.0f);
        [_captionCard addSubview:_captionLabel];

        [self buildTopBar];
        [self buildBottomBars];

        UITapGestureRecognizer *dbl = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onDoubleTap:)];
        dbl.numberOfTapsRequired = 2;
        dbl.delegate = self;
        [self addGestureRecognizer:dbl];

        UITapGestureRecognizer *sgl = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onSingleTap:)];
        sgl.numberOfTapsRequired = 1;
        sgl.delegate = self;
        [sgl requireGestureRecognizerToFail:dbl];
        [self addGestureRecognizer:sgl];

        UILongPressGestureRecognizer *edgeLP = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onEdgeRateLongPress:)];
        edgeLP.minimumPressDuration = 0.35;
        edgeLP.delegate = self;
        [self addGestureRecognizer:edgeLP];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPanDismiss:)];
        pan.delegate = self;
        [self addGestureRecognizer:pan];

        [dbl release];
        [sgl release];
        [edgeLP release];
        [pan release];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onPhotoUpdated:)
                                                     name:MGSessionPhotoDidDownloadNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onDocUpdated:)
                                                     name:MGSessionDocumentDidDownloadNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onDocProgress:)
                                                     name:MGSessionDocumentProgressNotification
                                                   object:nil];

        [self layoutIfNeeded];
        [self syncPageWindow];
        [self updateChromeForCurrentIndex];

        self.alpha = 0.0f;
        [UIView animateWithDuration:0.18 animations:^{
            self.alpha = 1.0f;
        }];
    }
    return self;
}

- (void)dealloc {
    [self cleanupPlayer];
    [_contextMenu dismissAnimated:NO];
    [_contextMenu release]; _contextMenu = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_items release];
    [_dialogTitle release];
    [_playingPath release];
    [_pendingH264Path release];
    [_shareHandler release];
    [_viewInChatHandler release];
    [_backdrop release];
    [_pagerScroll release];
    [_activePages release];
    [_topScrimGrad release];
    [_topScrim release];
    [_backPill release];
    [_closeBtn release];
    [_titlePill release];
    [_authorLabel release];
    [_dateLabel release];
    [_albumTagPill release];
    [_counterLabel release];
    [_morePill release];
    [_moreBtn release];
    [_photoSharePill release];
    [_photoShareBtn release];
    [_captionCard release];
    [_captionLabel release];
    [_photoBottomGrad release];
    [_photoBottomScrim release];
    [_viewInChatPill release];
    [_viewInChatBtn release];
    [_photoSavePill release];
    [_photoSaveBtn release];
    [_bottomScrimGrad release];
    [_bottomScrim release];
    [_scrubberBar release];
    [_vidSharePill release];
    [_vidShareBtn release];
    [_vidRightPill release];
    [_vidMuteBtn release];
    [_vidSpeedBtn release];
    [_vidAspectBtn release];
    [_centerControls release];
    [_seekBadge release];
    [_toastLabel release];
    [_rateToast release];
    [super dealloc];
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

    _backPill = MGGalleryGlassPill(22.0f);
    [_topScrim addSubview:_backPill];

    _closeBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_closeBtn setImage:[MGIconCatalog coloredIcon:MGIconBack size:22.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_closeBtn addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_closeBtn targetView:_backPill];
    [_backPill addSubview:_closeBtn];

    _titlePill = MGGalleryGlassPill(19.0f);
    [_topScrim addSubview:_titlePill];

    _authorLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _authorLabel.font = [MGPlatform systemFontOfSize:16.5f semibold:YES];
    _authorLabel.textColor = [UIColor whiteColor];
    _authorLabel.textAlignment = NSTextAlignmentCenter;
    _authorLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _authorLabel.backgroundColor = [UIColor clearColor];
    [_titlePill addSubview:_authorLabel];

    _dateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _dateLabel.font = [MGPlatform systemFontOfSize:12.0f bold:NO];
    _dateLabel.textColor = [UIColor colorWithWhite:1.0f alpha:0.55f];
    _dateLabel.textAlignment = NSTextAlignmentCenter;
    _dateLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _dateLabel.backgroundColor = [UIColor clearColor];
    [_titlePill addSubview:_dateLabel];

    _albumTagPill = MGGalleryGlassPill(11.0f);
    [_topScrim addSubview:_albumTagPill];

    _counterLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _counterLabel.font = [MGPlatform systemFontOfSize:12.0f semibold:YES];
    _counterLabel.textColor = [UIColor whiteColor];
    _counterLabel.textAlignment = NSTextAlignmentCenter;
    _counterLabel.backgroundColor = [UIColor clearColor];
    [_albumTagPill addSubview:_counterLabel];

    _morePill = MGGalleryGlassPill(22.0f);
    [_topScrim addSubview:_morePill];

    _moreBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_moreBtn setImage:MGTelegramMoreCircleImage() forState:UIControlStateNormal];
    [_moreBtn addTarget:self action:@selector(onMoreTap) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_moreBtn targetView:_morePill];
    [_morePill addSubview:_moreBtn];

    _photoSharePill = MGGalleryGlassPill(22.0f);
    [_topScrim addSubview:_photoSharePill];

    _photoShareBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_photoShareBtn setImage:[MGIconCatalog coloredIcon:MGIconProfileShare size:21.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_photoShareBtn addTarget:self action:@selector(onShareCurrent) forControlEvents:UIControlEventTouchUpInside];
    [_photoSharePill addSubview:_photoShareBtn];
}

- (void)buildBottomBars {
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];

    _photoBottomScrim = [[UIView alloc] initWithFrame:CGRectZero];
    _photoBottomScrim.backgroundColor = [UIColor clearColor];
    [MGPlatform setAllowsGroupOpacity:NO onLayer:_photoBottomScrim.layer];
    [self addSubview:_photoBottomScrim];

    _photoBottomGrad = [[CAGradientLayer layer] retain];
    _photoBottomGrad.colors = [NSArray arrayWithObjects:
                                (id)[UIColor colorWithWhite:0.0f alpha:0.0f].CGColor,
                                (id)[UIColor colorWithWhite:0.0f alpha:0.72f].CGColor, nil];
    [_photoBottomScrim.layer addSublayer:_photoBottomGrad];

    _viewInChatPill = MGGalleryGlassPill(20.0f);
    [_photoBottomScrim addSubview:_viewInChatPill];

    _viewInChatBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_viewInChatBtn setImage:[MGIconCatalog coloredIcon:MGIconChats size:15.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_viewInChatBtn setTitle:(ru ? @" Посмотреть в чате" : @" View in Chat") forState:UIControlStateNormal];
    [_viewInChatBtn setTitleColor:[UIColor colorWithWhite:1.0f alpha:0.96f] forState:UIControlStateNormal];
    _viewInChatBtn.titleLabel.font = [MGPlatform systemFontOfSize:13.0f semibold:YES];
    _viewInChatBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
    _viewInChatBtn.contentEdgeInsets = UIEdgeInsetsMake(0.0f, 12.0f, 0.0f, 12.0f);
    [_viewInChatBtn addTarget:self action:@selector(onViewInChat) forControlEvents:UIControlEventTouchUpInside];
    [_viewInChatPill addSubview:_viewInChatBtn];

    _photoSavePill = MGGalleryGlassPill(20.0f);
    [_photoBottomScrim addSubview:_photoSavePill];

    _photoSaveBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_photoSaveBtn setImage:[MGIconCatalog coloredIcon:MGIconContextSave size:16.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_photoSaveBtn setTitle:[@" " stringByAppendingString:MGLoc(@"Common.Save")] forState:UIControlStateNormal];
    [_photoSaveBtn setTitleColor:[UIColor colorWithWhite:1.0f alpha:0.96f] forState:UIControlStateNormal];
    _photoSaveBtn.titleLabel.font = [MGPlatform systemFontOfSize:13.0f semibold:YES];
    _photoSaveBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
    _photoSaveBtn.contentEdgeInsets = UIEdgeInsetsMake(0.0f, 12.0f, 0.0f, 12.0f);
    [_photoSaveBtn addTarget:self action:@selector(onSavePhoto) forControlEvents:UIControlEventTouchUpInside];
    [_photoSavePill addSubview:_photoSaveBtn];

    _bottomScrim = [[UIView alloc] initWithFrame:CGRectZero];
    _bottomScrim.backgroundColor = [UIColor clearColor];
    [MGPlatform setAllowsGroupOpacity:NO onLayer:_bottomScrim.layer];
    _bottomScrim.hidden = YES;
    [self addSubview:_bottomScrim];

    _bottomScrimGrad = [[CAGradientLayer layer] retain];
    _bottomScrimGrad.colors = [NSArray arrayWithObjects:
                               (id)[UIColor colorWithWhite:0.0f alpha:0.0f].CGColor,
                               (id)[UIColor colorWithWhite:0.0f alpha:0.75f].CGColor, nil];
    [_bottomScrim.layer addSublayer:_bottomScrimGrad];

    _scrubberBar = [[MGTelegramGalleryScrubberBar alloc] initWithFrame:CGRectZero];
    __block MGMediaViewerView *weakSelf = self;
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

    _vidSharePill = MGGalleryGlassPill(22.0f);
    [_bottomScrim addSubview:_vidSharePill];

    _vidShareBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_vidShareBtn setImage:[MGIconCatalog coloredIcon:MGIconSelectionForward size:22.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_vidShareBtn addTarget:self action:@selector(onShareCurrent) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_vidShareBtn targetView:_vidSharePill];
    [_vidSharePill addSubview:_vidShareBtn];

    _vidRightPill = MGGalleryGlassPill(22.0f);
    [_bottomScrim addSubview:_vidRightPill];

    _vidMuteBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_vidMuteBtn setImage:[MGIconCatalog coloredIcon:MGIconSoundOn size:20.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_vidMuteBtn addTarget:self action:@selector(onToggleMute) forControlEvents:UIControlEventTouchUpInside];
    [_vidRightPill addSubview:_vidMuteBtn];

    _vidSpeedBtn = [[MGTelegramSettingsButton alloc] initWithFrame:CGRectZero];
    [_vidSpeedBtn addTarget:self action:@selector(onGearTap) forControlEvents:UIControlEventTouchUpInside];
    [_vidRightPill addSubview:_vidSpeedBtn];

    _vidAspectBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_vidAspectBtn setImage:[MGIconCatalog coloredIcon:MGIconExpand size:20.0f color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [_vidAspectBtn addTarget:self action:@selector(onToggleAspect) forControlEvents:UIControlEventTouchUpInside];
    [_vidRightPill addSubview:_vidAspectBtn];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (b.size.width <= 0.0f || b.size.height <= 0.0f) return;
    CGFloat topY = [MGPlatform topBarOriginYForView:self];
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self];
    CGFloat botPad = MAX(safe.bottom, 10.0f);
    CGFloat w = b.size.width;

    if (!CGSizeEqualToSize(b.size, _lastSize)) {
        _lastSize = b.size;
        _backdrop.frame = b;
        _pagerScroll.frame = b;
        _pagerScroll.contentSize = CGSizeMake(w * (CGFloat)_items.count, b.size.height);
        _pagerScroll.contentOffset = CGPointMake(w * (CGFloat)_currentIndex, 0.0f);

        for (NSNumber *k in _activePages) {
            NSUInteger idx = [k unsignedIntegerValue];
            MGMediaPageView *pv = [_activePages objectForKey:k];
            pv.frame = CGRectMake(w * (CGFloat)idx, 0.0f, w, b.size.height);
        }
        if (_playerLayer) _playerLayer.frame = b;
    }

    CGFloat side = (w <= 320.0f) ? 10.0f : 14.0f;
    CGFloat barH = (w <= 320.0f) ? 42.0f : 44.0f;
    CGFloat topH = topY + barH + 34.0f;
    _topScrim.frame = CGRectMake(0.0f, 0.0f, w, topH);
    _topScrimGrad.frame = _topScrim.bounds;
    CGFloat cy = topY;

    _backPill.frame = CGRectMake(side, cy, barH, barH);
    _closeBtn.frame = _backPill.bounds;
    _morePill.frame = CGRectMake(w - side - barH, cy, barH, barH);
    _moreBtn.frame = _morePill.bounds;
    _photoSharePill.frame = CGRectMake(w - side - barH, cy, barH, barH);
    _photoShareBtn.frame = _photoSharePill.bounds;

    NSString *au = _authorLabel.text.length ? _authorLabel.text : @"";
    NSString *dt = _dateLabel.text.length ? _dateLabel.text : @"";
    CGFloat maxTitleW = MAX(100.0f, w - 136.0f);
    CGFloat t1w = [au sizeWithFont:_authorLabel.font].width;
    CGFloat t2w = dt.length ? [dt sizeWithFont:_dateLabel.font].width : 0.0f;
    CGFloat pillW = MIN(maxTitleW, MAX(120.0f, MAX(t1w, t2w) + 32.0f));
    CGFloat pillH = dt.length ? 42.0f : 38.0f;
    _titlePill.frame = CGRectMake(floorf((w - pillW) * 0.5f), cy + 1.0f, pillW, pillH);
    _titlePill.layer.cornerRadius = pillH * 0.5f;
    if (dt.length) {
        _authorLabel.frame = CGRectMake(14.0f, 4.0f, pillW - 28.0f, 20.0f);
        _dateLabel.frame = CGRectMake(14.0f, 23.0f, pillW - 28.0f, 15.0f);
        _dateLabel.hidden = NO;
    } else {
        _authorLabel.frame = CGRectMake(14.0f, 0.0f, pillW - 28.0f, pillH);
        _dateLabel.hidden = YES;
    }

    if (_items.count > 1) {
        _albumTagPill.hidden = NO;
        CGFloat cw = MAX(56.0f, [_counterLabel.text sizeWithFont:_counterLabel.font].width + 20.0f);
        _albumTagPill.frame = CGRectMake(floorf((w - cw) * 0.5f), CGRectGetMaxY(_titlePill.frame) + 4.0f, cw, 22.0f);
        _counterLabel.frame = _albumTagPill.bounds;
    } else {
        _albumTagPill.hidden = YES;
    }

    _centerControls.frame = CGRectMake(floorf((w - 300.0f) * 0.5f),
                                       floorf((b.size.height - 110.0f) * 0.5f),
                                       300.0f, 110.0f);

    CGFloat sideInset = (botPad <= 32.0f) ? 20.0f : 12.0f;
    CGFloat vidBottomH = 114.0f + botPad;
    _bottomScrim.frame = CGRectMake(0.0f, b.size.height - vidBottomH, w, vidBottomH);
    _bottomScrimGrad.frame = _bottomScrim.bounds;
    _scrubberBar.frame = CGRectMake(sideInset, 10.0f, w - sideInset * 2.0f, 44.0f);
    CGFloat barY = 62.0f;
    _vidSharePill.frame = CGRectMake(sideInset, barY, 44.0f, 44.0f);
    _vidShareBtn.frame = _vidSharePill.bounds;
    CGFloat rightW = 3.0f * 42.0f + 8.0f;
    _vidRightPill.frame = CGRectMake(w - sideInset - rightW, barY, rightW, 44.0f);
    _vidMuteBtn.frame = CGRectMake(4.0f, 0.0f, 42.0f, 44.0f);
    _vidSpeedBtn.frame = CGRectMake(46.0f, 0.0f, 42.0f, 44.0f);
    _vidAspectBtn.frame = CGRectMake(88.0f, 0.0f, 42.0f, 44.0f);

    CGFloat photoBottomH = 66.0f + botPad;
    _photoBottomScrim.frame = CGRectMake(0.0f, b.size.height - photoBottomH, w, photoBottomH);
    _photoBottomGrad.frame = _photoBottomScrim.bounds;
    CGFloat btnY = 12.0f;
    CGFloat btnH = 40.0f;
    CGFloat btnGap = 12.0f;
    CGFloat chatBtnW = MIN(190.0f, MAX(140.0f, floorf((w - 36.0f - btnGap) * 0.58f)));
    CGFloat saveBtnW = MIN(140.0f, MAX(92.0f, w - 32.0f - chatBtnW - btnGap));
    CGFloat totalBtnsW = chatBtnW + btnGap + saveBtnW;
    CGFloat btnsStartX = floorf((w - totalBtnsW) * 0.5f);
    _viewInChatPill.frame = CGRectMake(btnsStartX, btnY, chatBtnW, btnH);
    _viewInChatBtn.frame = _viewInChatPill.bounds;
    _photoSavePill.frame = CGRectMake(btnsStartX + chatBtnW + btnGap, btnY, saveBtnW, btnH);
    _photoSaveBtn.frame = _photoSavePill.bounds;

    MGMessageItem *cur = [self currentMessage];
    if (cur.text.length > 0) {
        _captionCard.hidden = !_controlsVisible;
        CGFloat capMaxW = w - 28.0f;
        CGSize csz = [cur.text sizeWithFont:_captionLabel.font
                          constrainedToSize:CGSizeMake(capMaxW - 24.0f, 96.0f)
                              lineBreakMode:NSLineBreakByWordWrapping];
        CGFloat cardH = ceilf(csz.height) + 16.0f;
        BOOL isVid = (cur.mediaType == 2 && cur.docId != 0 && !_bottomScrim.hidden);
        CGFloat refBottomH = isVid ? vidBottomH : photoBottomH;
        CGFloat cardY = b.size.height - refBottomH - cardH - 6.0f;
        _captionCard.frame = CGRectMake(14.0f, cardY, capMaxW, cardH);
        _captionLabel.frame = CGRectMake(12.0f, 8.0f, capMaxW - 24.0f, ceilf(csz.height));
    } else {
        _captionCard.hidden = YES;
    }
}

- (MGMessageItem *)currentMessage {
    if (_currentIndex < _items.count) return [_items objectAtIndex:_currentIndex];
    return nil;
}

- (void)syncPageWindow {
    if (!_items.count) return;
    CGFloat w = _pagerScroll.bounds.size.width;
    CGFloat h = _pagerScroll.bounds.size.height;
    if (w <= 0.0f) w = self.bounds.size.width;
    if (h <= 0.0f) h = self.bounds.size.height;

    NSInteger lo = MAX(0, (NSInteger)_currentIndex - 1);
    NSInteger hi = MIN((NSInteger)_items.count - 1, (NSInteger)_currentIndex + 1);

    NSArray *keys = [_activePages allKeys];
    for (NSNumber *k in keys) {
        NSInteger idx = [k integerValue];
        if (idx < lo || idx > hi) {
            MGMediaPageView *pv = [_activePages objectForKey:k];
            [pv removeFromSuperview];
            [_activePages removeObjectForKey:k];
        }
    }

    __block MGMediaViewerView *weakSelf = self;
    for (NSInteger idx = lo; idx <= hi; ++idx) {
        NSNumber *k = [NSNumber numberWithInteger:idx];
        MGMediaPageView *pv = [_activePages objectForKey:k];
        if (!pv) {
            MGMessageItem *m = [_items objectAtIndex:(NSUInteger)idx];
            pv = [[MGMediaPageView alloc] initWithFrame:CGRectMake(w * (CGFloat)idx, 0.0f, w, h) message:m];
            pv.onActionTap = ^(MGMediaPageView *page) {
                [weakSelf handleVideoPageAction:page];
            };
            [_pagerScroll addSubview:pv];
            [_activePages setObject:pv forKey:k];
            [pv release];
        }
        [pv setActive:(idx == (NSInteger)_currentIndex)];
    }
}

- (void)handleVideoPageAction:(MGMediaPageView *)page {
    if (!page || !page.isVideo) return;
    MGSession *sess = [MGSession shared];
    MGMessageItem *m = page.msg;
    if ([sess isDocumentCachedForMessage:m]) {
        [self updateVideoPlaybackForCurrentPage];
        return;
    }
    if ([sess isDocumentDownloading:m.docId]) return;
    [sess downloadDocumentForMessage:m completionWithError:^(NSString *p, NSString *err) {
        (void)p;
        if (err.length) [self showToast:err];
    }];
    [page refreshDownloadProgress];
}

- (void)updateChromeForCurrentIndex {
    MGMessageItem *m = [self currentMessage];
    if (!m) return;

    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    _counterLabel.text = [NSString stringWithFormat:(ru ? @"%lu из %lu" : @"%lu of %lu"),
                          (unsigned long)(_currentIndex + 1),
                          (unsigned long)_items.count];

    NSString *who = m.senderName.length ? m.senderName : _dialogTitle;
    NSString *tm = m.formattedTime.length ? m.formattedTime : @"";
    _authorLabel.text = who.length ? who : @"";
    _dateLabel.text = tm.length ? tm : @"";

    if (m.text.length > 0) {
        _captionCard.hidden = !_controlsVisible;
        _captionLabel.text = m.text;
    } else {
        _captionCard.hidden = YES;
        _captionLabel.text = @"";
    }

    BOOL isVid = (m.mediaType == 2 && m.docId != 0);
    _morePill.hidden = !isVid;
    _photoSharePill.hidden = isVid;
    _photoBottomScrim.hidden = isVid;

    if (isVid) {
        [self updateVideoPlaybackForCurrentPage];
    } else {
        [self cleanupPlayer];
        _bottomScrim.hidden = YES;
        [_centerControls setControlsVisible:NO animated:NO];
    }

    NSString *saveTitle = [@" " stringByAppendingString:MGLoc(@"Common.Save")];
    [_photoSaveBtn setTitle:saveTitle forState:UIControlStateNormal];
    [self setNeedsLayout];
}

#pragma mark - Active Video Playback

- (void)cleanupPlayer {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(autoHideControls) object:nil];
    [_longSeekTimer invalidate]; [_longSeekTimer release]; _longSeekTimer = nil;
    [_swVideoView stop];
    [_swVideoView removeFromSuperview];
    [_swVideoView release];
    _swVideoView = nil;
    _softwareVideoAttempted = NO;
    [_playingPath release];
    _playingPath = nil;
    [_pendingH264Path release];
    _pendingH264Path = nil;
    _usingH264Cache = NO;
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
    [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
    [_player pause];
    [_playerLayer removeFromSuperlayer];
    [_playerLayer release]; _playerLayer = nil;
    [_player release]; _player = nil;
    [_playerItem release]; _playerItem = nil;
    _playingDocId = 0;
}

- (void)activateSoftwareVideoForPage:(MGMediaPageView *)page {
    if (_swVideoView || _softwareVideoAttempted || !_playingPath.length || !page) return;
    _softwareVideoAttempted = YES;

    MGHEVCVideoView *v = [[MGHEVCVideoView alloc] initWithPath:_playingPath];
    v.frame = page.videoLayerHost.bounds;
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    __block MGMediaViewerView *weakSelf = self;
    v.onFailure = ^{
        [weakSelf softwareVideoDidFail];
    };
    v.onH264CacheReady = ^(NSString *h264Path) {
        [weakSelf->_pendingH264Path release];
        weakSelf->_pendingH264Path = [h264Path copy];
    };
    [page.videoLayerHost addSubview:v];
    if ([v startWithClockPlayer:_player]) {
        _swVideoView = v;
        _playerLayer.hidden = YES;
        [page.videoLayerHost bringSubviewToFront:v];
    } else {
        [v removeFromSuperview];
        [v release];
        BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
        [self showToast:(ru ? @"Не удалось запустить программный декодер H.265" : @"Could not start software H.265 decoder")];
    }
}

- (void)softwareVideoDidFail {
    if (!_swVideoView) return;
    [_swVideoView stop];
    [_swVideoView removeFromSuperview];
    [_swVideoView release];
    _swVideoView = nil;
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    [self showToast:(ru ? @"Не удалось декодировать H.265 программно" : @"Could not decode H.265 in software")];
}

- (void)updateVideoPlaybackForCurrentPage {
    MGMessageItem *m = [self currentMessage];
    if (!m || m.mediaType != 2) {
        [self cleanupPlayer];
        return;
    }
    MGMediaPageView *page = [_activePages objectForKey:[NSNumber numberWithUnsignedInteger:_currentIndex]];
    MGSession *sess = [MGSession shared];
    BOOL cached = [sess isDocumentCachedForMessage:m];
    if (!cached) {
        [self cleanupPlayer];
        _bottomScrim.hidden = YES;
        [_centerControls setControlsVisible:NO animated:NO];
        [page refreshDownloadProgress];
        return;
    }

    if (_playingDocId == m.docId && _player) {
        _bottomScrim.hidden = NO;
        [page setActive:YES];
        [self updatePlayButtonAnimated:NO];
        return;
    }

    [self cleanupPlayer];
    NSString *path = [sess cachedDocumentPathForMessage:m];
    if (!path.length) return;
    _playingPath = [path copy];

    if (!_muted) {
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
        [[AVAudioSession sharedInstance] setActive:YES error:nil];
    }

    _playingDocId = m.docId;
    NSString *h264 = [MGHEVCVideoView cachedH264PathForHEVCPath:path];
    if (h264.length) {
        _usingH264Cache = YES;
    } else {
        h264 = path;
    }
    NSURL *url = [NSURL fileURLWithPath:h264];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    _playerItem = [[AVPlayerItem alloc] initWithAsset:asset];
    _player = [[AVPlayer alloc] initWithPlayerItem:_playerItem];
    [self applyMuteState];

    _playerLayer = [[AVPlayerLayer playerLayerWithPlayer:_player] retain];
    _playerLayer.videoGravity = _fillMode ? AVLayerVideoGravityResizeAspectFill : AVLayerVideoGravityResizeAspect;
    _playerLayer.frame = page.videoLayerHost.bounds;
    [page.videoLayerHost.layer addSublayer:_playerLayer];

    [_playerItem addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:kMGGalleryItemStatusCtx];
    _observingItem = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onItemEnded:)
                                                 name:AVPlayerItemDidPlayToEndTimeNotification
                                               object:_playerItem];

    __block MGMediaViewerView *weakSelf = self;
    _timeObserver = [[_player addPeriodicTimeObserverForInterval:CMTimeMakeWithSeconds(0.15, 600)
                                                           queue:dispatch_get_main_queue()
                                                      usingBlock:^(CMTime time) {
        [weakSelf updateProgressTime:time];
    }] retain];

    [_scrubberBar updateWithTimestamp:0.0 duration:(m.docDuration > 0 ? (double)m.docDuration : 0.0) bufferingProgress:1.0f];
    _bottomScrim.hidden = NO;
    [page setActive:YES];
    if (!_usingH264Cache && [MGHEVCVideoView canSoftwareDecodeFileAtPath:_playingPath]) {
        [self activateSoftwareVideoForPage:page];
    }
    [_player play];
    [self applySpeed];
    [self updatePlayButtonAnimated:NO];
    [self scheduleControlsAutoHide];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != kMGGalleryItemStatusCtx) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!_playerItem) return;
        if (_playerItem.status == AVPlayerItemStatusReadyToPlay) {
            NSTimeInterval dur = CMTimeGetSeconds(_playerItem.duration);
            if (!isnan(dur) && !isinf(dur) && dur > 0.0) {
                [_scrubberBar updateWithTimestamp:0.0 duration:dur bufferingProgress:1.0f];
            }
            BOOL isHEVC = (!_usingH264Cache && [MGHEVCVideoView canSoftwareDecodeFileAtPath:_playingPath]);
            if (!isHEVC && !_usingH264Cache) {
                AVAsset *asset = _playerItem.asset;
                NSArray *videoTracks = [asset tracksWithMediaType:AVMediaTypeVideo];
                for (AVAssetTrack *vt in videoTracks) {
                    for (id desc in vt.formatDescriptions) {
                        CMFormatDescriptionRef fd = (CMFormatDescriptionRef)desc;
                        FourCharCode sub = CMFormatDescriptionGetMediaSubType(fd);
                        if (sub == 'hvc1' || sub == 'hev1') isHEVC = YES;
                    }
                }
            }
            if (isHEVC) {
                MGMediaPageView *page = [_activePages objectForKey:[NSNumber numberWithUnsignedInteger:_currentIndex]];
                [self activateSoftwareVideoForPage:page];
            }
        } else if (_playerItem.status == AVPlayerItemStatusFailed) {
            BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
            [self showToast:(ru ? @"Не удалось воспроизвести" : @"Unable to play video")];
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

    if (_observingItem && _playerItem) {
        @try { [_playerItem removeObserver:self forKeyPath:@"status"]; } @catch (NSException *ex) { (void)ex; }
        _observingItem = NO;
    }
    [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:_playerItem];
    [_playerItem release];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:h264] options:nil];
    _playerItem = [[AVPlayerItem alloc] initWithAsset:asset];
    [_playerItem addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:kMGGalleryItemStatusCtx];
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
}

- (float)currentSpeed {
    return (float)_playbackRate;
}

- (void)applySpeed {
    if (_player && _player.rate != 0.0f) {
        _player.rate = (float)_playbackRate;
    }
    [_vidSpeedBtn setSpeedText:MGTelegramFormatRateBadge(_playbackRate) animated:YES];
}

- (void)applyMuteState {
    if (!_player) return;
    if ([_player respondsToSelector:@selector(setMuted:)]) [_player setMuted:_muted];
    if ([_player respondsToSelector:@selector(setVolume:)]) [_player setVolume:(_muted ? 0.0f : 1.0f)];
    [_vidMuteBtn setImage:[MGIconCatalog coloredIcon:(_muted ? MGIconSoundOff : MGIconSoundOn) size:20.0f color:[UIColor whiteColor]]
                 forState:UIControlStateNormal];
}

- (void)updatePlayButtonAnimated:(BOOL)animated {
    MGMessageItem *cur = [self currentMessage];
    if (!cur || cur.mediaType != 2 || !_player) {
        [_centerControls setControlsVisible:NO animated:NO];
        return;
    }
    BOOL playing = (_player.rate != 0.0f);
    [_centerControls setPlaying:playing animated:animated];
    [_centerControls setControlsVisible:_controlsVisible animated:animated];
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
    if (!_player) return;
    if (lp.state == UIGestureRecognizerStateBegan) {
        [_longSeekTimer invalidate]; [_longSeekTimer release];
        _longSeekTicks = 0;
        _longSeekWasPlaying = (_player.rate != 0.0f);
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

#pragma mark - Pager Delegate & Notifications

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    [self handlePageScrollChange:scrollView];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (!decelerate) [self handlePageScrollChange:scrollView];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != _pagerScroll) return;
    CGFloat w = _pagerScroll.bounds.size.width;
    if (w <= 0.0f || !_items.count) return;
    NSInteger idx = (NSInteger)floorf((_pagerScroll.contentOffset.x + w * 0.5f) / w);
    if (idx < 0) idx = 0;
    if (idx >= (NSInteger)_items.count) idx = (NSInteger)_items.count - 1;
    if ((NSUInteger)idx != _currentIndex) {
        MGMediaPageView *oldPage = [_activePages objectForKey:[NSNumber numberWithUnsignedInteger:_currentIndex]];
        [oldPage resetZoom];
        _currentIndex = (NSUInteger)idx;
        [self syncPageWindow];
        [self updateChromeForCurrentIndex];
    }
}

- (void)handlePageScrollChange:(UIScrollView *)scrollView {
    if (scrollView != _pagerScroll) return;
    CGFloat w = _pagerScroll.bounds.size.width;
    if (w <= 0.0f || !_items.count) return;
    NSInteger idx = (NSInteger)roundf(_pagerScroll.contentOffset.x / w);
    if (idx < 0) idx = 0;
    if (idx >= (NSInteger)_items.count) idx = (NSInteger)_items.count - 1;
    if ((NSUInteger)idx != _currentIndex) {
        _currentIndex = (NSUInteger)idx;
        [self syncPageWindow];
        [self updateChromeForCurrentIndex];
    }
}

- (void)onPhotoUpdated:(NSNotification *)note {
    NSNumber *n = (NSNumber *)note.object;
    int64_t pid = [n isKindOfClass:[NSNumber class]] ? n.longLongValue : 0;
    for (NSNumber *k in _activePages) {
        MGMediaPageView *pv = [_activePages objectForKey:k];
        if (!pv.isVideo && (pid == 0 || pv.msg.photoId == pid)) {
            [pv loadMediaContent];
        }
    }
}

- (void)onDocUpdated:(NSNotification *)note {
    NSNumber *n = (NSNumber *)note.object;
    int64_t did = [n isKindOfClass:[NSNumber class]] ? n.longLongValue : 0;
    for (NSNumber *k in _activePages) {
        MGMediaPageView *pv = [_activePages objectForKey:k];
        if (pv.isVideo && (did == 0 || pv.msg.docId == did)) {
            [pv loadMediaContent];
            [pv refreshDownloadProgress];
        }
    }
    MGMessageItem *cur = [self currentMessage];
    if (cur && cur.mediaType == 2 && (did == 0 || cur.docId == did)) {
        [self updateVideoPlaybackForCurrentPage];
    }
}

- (void)onDocProgress:(NSNotification *)note {
    NSNumber *n = (NSNumber *)note.object;
    int64_t did = [n isKindOfClass:[NSNumber class]] ? n.longLongValue : 0;
    if (did == 0) return;
    for (NSNumber *k in _activePages) {
        MGMediaPageView *pv = [_activePages objectForKey:k];
        if (pv.isVideo && pv.msg.docId == did) {
            [pv refreshDownloadProgress];
        }
    }
}

#pragma mark - Photo & Video Actions

- (void)onViewInChat {
    [MGPlatform triggerSelectionHaptic];
    MGMessageItem *m = [self currentMessage];
    if (!m) return;
    if (_viewInChatHandler) {
        MGMessageItem *mCopy = [m retain];
        void (^handler)(MGMessageItem *) = [_viewInChatHandler copy];
        /* Tear the gallery down synchronously before the handler opens or
           scrolls the chat, so its chrome can never linger over another screen. */
        _dismissing = YES;
        self.userInteractionEnabled = NO;
        [self cleanupPlayer];
        [self.layer removeAllAnimations];
        [self removeFromSuperview];
        handler(mCopy);
        [mCopy release];
        [handler release];
    } else {
        [self dismiss];
    }
}

- (void)onSavePhoto {
    MGMediaPageView *pv = [_activePages objectForKey:[NSNumber numberWithUnsignedInteger:_currentIndex]];
    if (pv && pv.imageView.image) {
        UIImageWriteToSavedPhotosAlbum(pv.imageView.image, nil, NULL, NULL);
        [MGPlatform triggerSelectionHaptic];
        [_photoSaveBtn setTitle:[@" " stringByAppendingString:MGLoc(@"Common.Done")] forState:UIControlStateNormal];
    }
}

- (void)onShareCurrent {
    MGMessageItem *m = [self currentMessage];
    if (!m || !_shareHandler) return;
    NSString *path = (m.mediaType == 1)
        ? [[MGSession shared] cachedPhotoPathForMessage:m]
        : [[MGSession shared] cachedDocumentPathForMessage:m];
    if (path.length && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
        _shareHandler(path);
    }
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
    [_vidSpeedBtn setMenuOpen:NO animated:YES];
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
    [_vidSpeedBtn setMenuOpen:YES animated:YES];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(autoHideControls) object:nil];

    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    static const double rates[5] = { 0.2, 0.5, 1.0, 1.5, 2.0 };
    NSArray *names = ru
        ? [NSArray arrayWithObjects:@"Очень медленно (0.2x)", @"Медленно (0.5x)", @"Стандартно (1x)", @"Быстро (1.5x)", @"Очень быстро (2x)", nil]
        : [NSArray arrayWithObjects:@"Very Slow (0.2x)", @"Slow (0.5x)", @"Normal (1x)", @"Fast (1.5x)", @"Very Fast (2x)", nil];

    __block MGMediaViewerView *weakSelf = self;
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

    CGRect anchor = [_vidSpeedBtn convertRect:_vidSpeedBtn.bounds toView:self];
    _contextMenu = [[MGTelegramVideoContextMenu presentInView:self
                                                   anchorRect:anchor
                                                  anchorOnTop:NO
                                                   showSlider:YES
                                                  sliderTitle:(ru ? @"Скорость" : @"Speed")
                                                  initialRate:_playbackRate
                                                onRateChanged:^(double rate, BOOL finished) {
        weakSelf->_playbackRate = rate;
        [weakSelf->_vidSpeedBtn setSpeedText:MGTelegramFormatRateBadge(rate) animated:finished];
        if (finished && weakSelf->_player && weakSelf->_player.rate != 0.0f) {
            weakSelf->_player.rate = (float)rate;
        }
    }
                                                 sectionTitle:(ru ? @"Скорость воспроизведения" : @"Playback Speed")
                                                      actions:actions
                                                    onDismiss:^{
        weakSelf->_openMenuKind = 0;
        [weakSelf->_vidSpeedBtn setMenuOpen:NO animated:YES];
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
    __block MGMediaViewerView *weakSelf = self;
    NSMutableArray *actions = [NSMutableArray array];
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
    if (_viewInChatHandler) {
        [actions addObject:[MGTelegramContextMenuAction actionWithId:@"view_in_chat"
                                                               title:(ru ? @"Посмотреть в чате" : @"View in Chat")
                                                            iconKind:MGIconContextGoToMessage
                                                             checked:NO
                                                         destructive:NO
                                                    startsNewSection:YES
                                                             handler:^{
            [weakSelf onViewInChat];
        }]];
    }
    [actions addObject:[MGTelegramContextMenuAction actionWithId:@"share"
                                                           title:(ru ? @"Открыть в..." : @"Open In...")
                                                        iconKind:MGIconContextForward
                                                         checked:NO
                                                     destructive:NO
                                                startsNewSection:(_viewInChatHandler == nil)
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
    [_vidAspectBtn setImage:[MGIconCatalog coloredIcon:(_fillMode ? MGIconCollapse : MGIconExpand) size:20.0f color:[UIColor whiteColor]]
                   forState:UIControlStateNormal];
    [self scheduleControlsAutoHide];
}

- (void)onSaveToGallery {
    [MGPlatform triggerSelectionHaptic];
    [self closePopupMenu];
    MGMessageItem *m = [self currentMessage];
    NSString *path = m ? [[MGSession shared] cachedDocumentPathForMessage:m] : nil;
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    if (path.length && UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(path)) {
        UISaveVideoAtPathToSavedPhotosAlbum(path, nil, NULL, NULL);
        [self showToast:(ru ? @"Сохранено в галерею" : @"Saved to Gallery")];
    } else {
        [self showToast:(ru ? @"Не удалось сохранить" : @"Cannot save video")];
    }
}

- (void)onCopyFrame {
    [MGPlatform triggerSelectionHaptic];
    [self closePopupMenu];
    MGMessageItem *m = [self currentMessage];
    NSString *path = m ? [[MGSession shared] cachedDocumentPathForMessage:m] : nil;
    if (!_player || !path.length) return;
    UIImage *im = _swVideoView ? [_swVideoView currentFrameImage] : nil;
    if (!im) {
        NSString *usePath = [MGHEVCVideoView cachedH264PathForHEVCPath:path];
        if (!usePath.length) usePath = path;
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
    [self onShareCurrent];
}

#pragma mark - Gestures

- (void)onSingleTap:(UITapGestureRecognizer *)tap {
    if (_openMenuKind != 0) {
        [self closePopupMenu];
        return;
    }
    MGMessageItem *cur = [self currentMessage];
    if (cur && cur.mediaType != 2 && [MGTheme tapNextMedia] && tap) {
        CGFloat x = [tap locationInView:self].x;
        CGFloat w = self.bounds.size.width;
        if (w > 0.0f && x < w * 0.25f && _currentIndex > 0) {
            [_pagerScroll setContentOffset:CGPointMake((CGFloat)(_currentIndex - 1u) * w, 0.0f) animated:YES];
            return;
        } else if (w > 0.0f && x > w * 0.75f && _currentIndex + 1u < _items.count) {
            [_pagerScroll setContentOffset:CGPointMake((CGFloat)(_currentIndex + 1u) * w, 0.0f) animated:YES];
            return;
        }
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
    MGMessageItem *cur = [self currentMessage];
    CGPoint pt = [tap locationInView:self];
    if (cur && cur.mediaType == 2 && _player && _playerItem) {
        CGFloat w = self.bounds.size.width;
        if (pt.x < w * 0.30f) {
            [self seekBySeconds:-15.0 showBadge:YES];
        } else if (pt.x > w * 0.70f) {
            [self seekBySeconds:15.0 showBadge:YES];
        } else {
            [self onTogglePlay];
        }
        return;
    }
    MGMediaPageView *pv = [_activePages objectForKey:[NSNumber numberWithUnsignedInteger:_currentIndex]];
    if (pv && !pv.isVideo) {
        CGPoint pInPage = [pv convertPoint:pt fromView:self];
        [pv toggleDoubleTapAtPoint:pInPage];
    }
}

- (void)onEdgeRateLongPress:(UILongPressGestureRecognizer *)lp {
    MGMessageItem *cur = [self currentMessage];
    if (!cur || cur.mediaType != 2 || !_player) return;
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
    MGMediaPageView *pv = [_activePages objectForKey:[NSNumber numberWithUnsignedInteger:_currentIndex]];
    if (pv && !pv.isVideo && pv.zoomScroll.zoomScale > 1.05f) return;

    CGPoint tr = [pan translationInView:self];
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat d = fabsf((float)tr.y);
        CGFloat frac = MAX(0.0f, 1.0f - d / 260.0f);
        _backdrop.alpha = frac;
        _pagerScroll.transform = CGAffineTransformMakeTranslation(0.0f, tr.y);
        _topScrim.alpha = _controlsVisible ? frac : 0.0f;
        _bottomScrim.alpha = _controlsVisible ? frac : 0.0f;
        _photoBottomScrim.alpha = _controlsVisible ? frac : 0.0f;
        _captionCard.alpha = _controlsVisible ? frac : 0.0f;
        _centerControls.alpha = _controlsVisible ? frac : 0.0f;
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGPoint vel = [pan velocityInView:self];
        if (fabsf((float)tr.y) > 90.0f || fabsf((float)vel.y) > 650.0f) {
            [self dismiss];
        } else {
            [UIView animateWithDuration:0.22 animations:^{
                _backdrop.alpha = 1.0f;
                _pagerScroll.transform = CGAffineTransformIdentity;
                _topScrim.alpha = _controlsVisible ? 1.0f : 0.0f;
                _bottomScrim.alpha = _controlsVisible ? 1.0f : 0.0f;
                _photoBottomScrim.alpha = _controlsVisible ? 1.0f : 0.0f;
                _captionCard.alpha = _controlsVisible ? 1.0f : 0.0f;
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

#pragma mark - Controls Visibility & Dismiss

- (void)scheduleControlsAutoHide {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(autoHideControls) object:nil];
    MGMessageItem *cur = [self currentMessage];
    if (cur && cur.mediaType == 2 && _player && _player.rate != 0.0f && _openMenuKind == 0 && !_isSeeking) {
        [self performSelector:@selector(autoHideControls) withObject:nil afterDelay:4.0];
    }
}

- (void)autoHideControls {
    MGMessageItem *cur = [self currentMessage];
    if (cur && cur.mediaType == 2 && _player && _player.rate != 0.0f && _openMenuKind == 0 && !_isSeeking) {
        [self setControlsVisible:NO animated:YES];
    }
}

- (void)setControlsVisible:(BOOL)visible animated:(BOOL)animated {
    _controlsVisible = visible;
    [self updatePlayButtonAnimated:animated];
    MGMessageItem *cur = [self currentMessage];
    BOOL hasCap = (cur && cur.text.length > 0);
    if (visible && hasCap) _captionCard.hidden = NO;

    void (^apply)(void) = ^{
        CGFloat a = visible ? 1.0f : 0.0f;
        _topScrim.alpha = a;
        _bottomScrim.alpha = a;
        _photoBottomScrim.alpha = a;
        if (hasCap) _captionCard.alpha = a;
    };
    if (animated) {
        [UIView animateWithDuration:0.25 animations:apply completion:^(BOOL fin) {
            (void)fin;
            if (!visible) _captionCard.hidden = YES;
        }];
    } else {
        apply();
        if (!visible) _captionCard.hidden = YES;
    }
    if (visible) [self scheduleControlsAutoHide];
}

- (void)dismiss {
    if (_dismissing) return;
    _dismissing = YES;
    self.userInteractionEnabled = NO;
    [self cleanupPlayer];
    [UIView animateWithDuration:0.20 animations:^{
        self.alpha = 0.0f;
    } completion:^(BOOL fin) {
        (void)fin;
        [self removeFromSuperview];
    }];
    /* Safety net: if the fade completion is ever dropped (e.g. app is
       backgrounded mid-animation), make sure the overlay is still removed. */
    [NSTimer scheduledTimerWithTimeInterval:0.40 target:self selector:@selector(forceRemoveIfAttached) userInfo:nil repeats:NO];
}

- (void)forceRemoveIfAttached {
    if ([self superview]) {
        [self removeFromSuperview];
    }
}

@end
