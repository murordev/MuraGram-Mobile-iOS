#import "MGMusicPlayer.h"
#import "MGAnimation.h"
#import "MGIconCatalog.h"
#import "MGLiquidGlassView.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGSpring.h"
#import "MGTelegramPlayerUI.h"
#import "MGTheme.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <objc/message.h>

NSString *const MGMusicPlayerDidChangeNotification = @"MGMusicPlayerDidChangeNotification";
NSString *const MGMusicPlayerProgressNotification = @"MGMusicPlayerProgressNotification";

static void MGMusicExtractTitleAndArtist(MGMessageItem *track, NSString **outTitle, NSString **outArtist) {
    NSString *title = nil;
    NSString *artist = nil;
    if (track.text.length > 0) {
        NSRange tab = [track.text rangeOfString:@"\t"];
        if (tab.location != NSNotFound) {
            artist = [track.text substringToIndex:tab.location];
            title = [track.text substringFromIndex:tab.location + 1];
        } else {
            NSRange dash = [track.text rangeOfString:@" — "];
            if (dash.location == NSNotFound) dash = [track.text rangeOfString:@" - "];
            if (dash.location != NSNotFound) {
                artist = [track.text substringToIndex:dash.location];
                title = [track.text substringFromIndex:dash.location + dash.length];
            } else {
                title = track.text;
            }
        }
    }
    if (!title.length) title = track.docFileName.length ? track.docFileName : MGLoc(@"MediaPlayer.UnknownTrack");
    if (!artist.length) artist = track.senderName.length ? track.senderName : MGLoc(@"MediaPlayer.UnknownArtist");
    if (outTitle) *outTitle = title;
    if (outArtist) *outArtist = artist;
}

static UIColor *MGMusicHexColor(NSUInteger rgb, CGFloat alpha) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0f
                           green:((rgb >> 8) & 0xFF) / 255.0f
                            blue:(rgb & 0xFF) / 255.0f
                           alpha:alpha];
}

static UIFont *MGMusicTabularFont(CGFloat size, BOOL semibold) {
    if ([UIFont respondsToSelector:@selector(monospacedDigitSystemFontOfSize:weight:)]) {
        return [UIFont monospacedDigitSystemFontOfSize:size weight:(semibold ? 0.23 : 0.0)];
    }
    return [MGPlatform systemFontOfSize:size semibold:semibold];
}

#pragma mark - MGMusicIconButton (Telegram IconButtonNode with circular ripple)

@interface MGMusicIconButton : UIControl {
    UIView *_circleView;
    UIImageView *_iconView;
    BOOL _hasDownHighlight;
}
@property (nonatomic, retain) UIColor *circleColor;
@property (nonatomic, retain) UIImage *iconImage;
@property (nonatomic, assign) CGFloat circleInset;
@property (nonatomic, retain, readonly) UIImageView *iconView;
@end

@implementation MGMusicIconButton
@synthesize circleColor = _circleColor, iconImage = _iconImage, circleInset = _circleInset, iconView = _iconView;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.exclusiveTouch = YES;

        _circleView = [[UIView alloc] initWithFrame:self.bounds];
        _circleView.userInteractionEnabled = NO;
        _circleView.alpha = 0.0f;
        _circleView.layer.masksToBounds = YES;
        [self addSubview:_circleView];

        _iconView = [[UIImageView alloc] initWithFrame:self.bounds];
        _iconView.contentMode = UIViewContentModeCenter;
        _iconView.userInteractionEnabled = NO;
        [self addSubview:_iconView];
    }
    return self;
}

- (void)dealloc {
    [_circleView release];
    [_iconView release];
    [_circleColor release];
    [_iconImage release];
    [super dealloc];
}

- (void)setCircleColor:(UIColor *)circleColor {
    if (_circleColor == circleColor) return;
    [_circleColor release];
    _circleColor = [circleColor retain];
    _circleView.backgroundColor = circleColor;
}

- (void)setIconImage:(UIImage *)iconImage {
    if (_iconImage == iconImage) return;
    [_iconImage release];
    _iconImage = [iconImage retain];
    _iconView.image = iconImage;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGRect cf = CGRectInset(b, _circleInset, _circleInset);
    if (cf.size.width < 10.0f || cf.size.height < 10.0f) cf = b;
    _circleView.bounds = CGRectMake(0.0f, 0.0f, cf.size.width, cf.size.height);
    _circleView.center = CGPointMake(b.size.width * 0.5f, b.size.height * 0.5f);
    _circleView.layer.cornerRadius = MIN(cf.size.width, cf.size.height) * 0.5f;
    _iconView.frame = b;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    if (_hasDownHighlight == highlighted) return;
    _hasDownHighlight = highlighted;
    if (MGIsReduceMotionEnabled()) {
        _circleView.alpha = highlighted ? 1.0f : 0.0f;
        self.transform = CGAffineTransformIdentity;
        return;
    }
    if (highlighted) {
        [UIView animateWithDuration:0.18
                              delay:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            self.transform = CGAffineTransformMakeScale(0.80f, 0.80f);
            _circleView.alpha = 1.0f;
        } completion:nil];
    } else {
        [MGAnimation springDuration:0.35 damping:0.68f velocity:0.25f animations:^{
            self.transform = CGAffineTransformIdentity;
            _circleView.alpha = 0.0f;
        } completion:nil];
    }
}

@end

#pragma mark - Marquee Title Label with Horizontal Edge Fade Mask

@interface MGMarqueeLabel : UIView {
    UILabel *_label;
    UILabel *_mirrorLabel;
    CAGradientLayer *_maskLayer;
    BOOL _animating;
}
@property (nonatomic, copy) NSString *text;
@property (nonatomic, retain) UIFont *font;
@property (nonatomic, retain) UIColor *textColor;
@end

@implementation MGMarqueeLabel

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.clipsToBounds = YES;
        self.backgroundColor = [UIColor clearColor];

        _label = [[UILabel alloc] initWithFrame:CGRectZero];
        _label.backgroundColor = [UIColor clearColor];
        [self addSubview:_label];

        _mirrorLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _mirrorLabel.backgroundColor = [UIColor clearColor];
        _mirrorLabel.hidden = YES;
        [self addSubview:_mirrorLabel];

        _maskLayer = [[CAGradientLayer alloc] init];
        _maskLayer.startPoint = CGPointMake(0.0f, 0.5f);
        _maskLayer.endPoint = CGPointMake(1.0f, 0.5f);
        _maskLayer.colors = [NSArray arrayWithObjects:
                             (id)[UIColor whiteColor].CGColor,
                             (id)[UIColor whiteColor].CGColor,
                             (id)[UIColor clearColor].CGColor,
                             nil];
        _maskLayer.locations = [NSArray arrayWithObjects:
                                [NSNumber numberWithFloat:0.0f],
                                [NSNumber numberWithFloat:0.86f],
                                [NSNumber numberWithFloat:1.0f],
                                nil];
    }
    return self;
}

- (void)dealloc {
    [_label release];
    [_mirrorLabel release];
    [_maskLayer release];
    [super dealloc];
}

- (NSString *)text { return _label.text; }
- (void)setText:(NSString *)text {
    if ([_label.text isEqualToString:text]) return;
    _label.text = text;
    _mirrorLabel.text = text;
    [self restartMarqueeIfNeeded];
}

- (UIFont *)font { return _label.font; }
- (void)setFont:(UIFont *)font {
    _label.font = font;
    _mirrorLabel.font = font;
    [self restartMarqueeIfNeeded];
}

- (UIColor *)textColor { return _label.textColor; }
- (void)setTextColor:(UIColor *)textColor {
    _label.textColor = textColor;
    _mirrorLabel.textColor = textColor;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self restartMarqueeIfNeeded];
}

- (void)restartMarqueeIfNeeded {
    [_label.layer removeAllAnimations];
    [_mirrorLabel.layer removeAllAnimations];
    _animating = NO;
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w <= 0.0f || h <= 0.0f || !_label.text.length) {
        _label.frame = self.bounds;
        _mirrorLabel.hidden = YES;
        self.layer.mask = nil;
        return;
    }
    CGSize tsz = [_label.text sizeWithFont:_label.font];
    CGFloat tw = ceilf(tsz.width);
    if (tw <= w) {
        _label.frame = CGRectMake(0.0f, 0.0f, w, h);
        _mirrorLabel.hidden = YES;
        self.layer.mask = nil;
        return;
    }
    CGFloat fadeFrac = MAX(0.75f, (w - 18.0f) / w);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _maskLayer.frame = self.bounds;
    _maskLayer.locations = [NSArray arrayWithObjects:
                            [NSNumber numberWithFloat:0.0f],
                            [NSNumber numberWithFloat:(float)fadeFrac],
                            [NSNumber numberWithFloat:1.0f],
                            nil];
    [CATransaction commit];
    self.layer.mask = _maskLayer;

    CGFloat gap = 36.0f;
    _label.frame = CGRectMake(0.0f, 0.0f, tw, h);
    _mirrorLabel.frame = CGRectMake(tw + gap, 0.0f, tw, h);
    _mirrorLabel.hidden = NO;

    CGFloat dist = tw + gap;
    NSTimeInterval dur = MAX(4.0, (double)dist / 36.0);
    _animating = YES;

    CAKeyframeAnimation *a1 = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
    a1.values = [NSArray arrayWithObjects:[NSNumber numberWithFloat:0.0f],
                 [NSNumber numberWithFloat:0.0f],
                 [NSNumber numberWithFloat:(float)(-dist)], nil];
    a1.keyTimes = [NSArray arrayWithObjects:[NSNumber numberWithFloat:0.0f],
                   [NSNumber numberWithFloat:0.22f],
                   [NSNumber numberWithFloat:1.0f], nil];
    a1.duration = dur;
    a1.repeatCount = HUGE_VALF;
    [_label.layer addAnimation:a1 forKey:@"marquee"];
    [_mirrorLabel.layer addAnimation:a1 forKey:@"marquee"];
}

@end

#pragma mark - 4-Bar Audio Equalizer Indicator

@interface MGMusicEqualizerView : UIView {
    NSMutableArray *_bars;
    BOOL _animating;
}
@property (nonatomic, retain) UIColor *barColor;
- (void)setAnimating:(BOOL)animating;
@end

@implementation MGMusicEqualizerView
@synthesize barColor = _barColor;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        _bars = [[NSMutableArray alloc] initWithCapacity:4];
        for (int i = 0; i < 4; i++) {
            UIView *bar = [[UIView alloc] initWithFrame:CGRectZero];
            bar.backgroundColor = [UIColor whiteColor];
            bar.layer.cornerRadius = 1.0f;
            [self addSubview:bar];
            [_bars addObject:bar];
            [bar release];
        }
    }
    return self;
}

- (void)dealloc {
    [_bars release];
    [_barColor release];
    [super dealloc];
}

- (void)setBarColor:(UIColor *)barColor {
    if (_barColor == barColor) return;
    [_barColor release];
    _barColor = [barColor retain];
    UIColor *c = barColor ? barColor : [UIColor whiteColor];
    for (UIView *bar in _bars) bar.backgroundColor = c;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat bw = 2.5f;
    CGFloat gap = 2.0f;
    CGFloat totalW = bw * 4.0f + gap * 3.0f;
    CGFloat sx = floorf((w - totalW) * 0.5f);
    CGFloat baseH = MAX(4.0f, h * 0.72f);
    CGFloat sy = floorf((h - baseH) * 0.5f);
    static const CGFloat rests[4] = { 0.45f, 0.90f, 0.62f, 0.78f };
    for (NSUInteger i = 0; i < _bars.count; i++) {
        UIView *bar = [_bars objectAtIndex:i];
        CGFloat bh = floorf(baseH * rests[i]);
        bar.frame = CGRectMake(sx + (CGFloat)i * (bw + gap), sy + baseH - bh, bw, bh);
    }
    if (_animating) [self applyBarAnimations];
}

- (void)applyBarAnimations {
    static const float durations[4] = { 0.48f, 0.36f, 0.56f, 0.42f };
    static const float mins[4] = { 0.32f, 0.40f, 0.28f, 0.36f };
    static const float maxs[4] = { 1.00f, 0.88f, 0.96f, 0.84f };
    for (NSUInteger i = 0; i < _bars.count; i++) {
        UIView *bar = [_bars objectAtIndex:i];
        [bar.layer removeAnimationForKey:@"eq"];
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.scale.y"];
        a.fromValue = [NSNumber numberWithFloat:mins[i]];
        a.toValue = [NSNumber numberWithFloat:maxs[i]];
        a.duration = durations[i];
        a.autoreverses = YES;
        a.repeatCount = HUGE_VALF;
        a.timeOffset = (CFTimeInterval)i * 0.13;
        [bar.layer addAnimation:a forKey:@"eq"];
    }
}

- (void)setAnimating:(BOOL)animating {
    if (_animating == animating) return;
    _animating = animating;
    if (animating && !MGIsReduceMotionEnabled()) {
        [self applyBarAnimations];
    } else {
        for (UIView *bar in _bars) [bar.layer removeAnimationForKey:@"eq"];
    }
}

@end

#pragma mark - Playlist Cell (ListMessageFileItemNode, height 62 pt)

@interface MGMusicPlaylistCell : UITableViewCell {
    UIImageView *_artView;
    UIView *_activeOverlay;
    UIImageView *_activeIcon;
    MGMusicEqualizerView *_eqView;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    UILabel *_reorderLabel;
    UIView *_sepView;
}
- (void)configureWithTrack:(MGMessageItem *)track artwork:(UIImage *)art isCurrent:(BOOL)cur isPlaying:(BOOL)playing isLast:(BOOL)last;
@end

@implementation MGMusicPlaylistCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _artView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _artView.contentMode = UIViewContentModeScaleAspectFill;
        _artView.layer.cornerRadius = 20.0f;
        _artView.layer.masksToBounds = YES;
        [self.contentView addSubview:_artView];

        _activeOverlay = [[UIView alloc] initWithFrame:CGRectZero];
        _activeOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.35f];
        _activeOverlay.hidden = YES;
        [_artView addSubview:_activeOverlay];

        _activeIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
        _activeIcon.contentMode = UIViewContentModeCenter;
        [_activeOverlay addSubview:_activeIcon];

        _eqView = [[MGMusicEqualizerView alloc] initWithFrame:CGRectZero];
        _eqView.hidden = YES;
        [_activeOverlay addSubview:_eqView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = [MGPlatform systemFontOfSize:16.0f semibold:YES];
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_titleLabel];

        _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _subtitleLabel.font = [MGPlatform systemFontOfSize:14.0f bold:NO];
        _subtitleLabel.backgroundColor = [UIColor clearColor];
        _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_subtitleLabel];

        _reorderLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _reorderLabel.text = @"\u2261";
        _reorderLabel.font = [MGPlatform systemFontOfSize:20.0f bold:NO];
        _reorderLabel.textAlignment = NSTextAlignmentCenter;
        _reorderLabel.backgroundColor = [UIColor clearColor];
        _reorderLabel.textColor = [UIColor colorWithRed:142.0f/255.0f green:142.0f/255.0f blue:147.0f/255.0f alpha:0.55f];
        [self.contentView addSubview:_reorderLabel];

        _sepView = [[UIView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_sepView];
    }
    return self;
}

- (void)dealloc {
    [_artView release];
    [_activeOverlay release];
    [_activeIcon release];
    [_eqView release];
    [_titleLabel release];
    [_subtitleLabel release];
    [_reorderLabel release];
    [_sepView release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat h = self.contentView.bounds.size.height;
    _artView.frame = CGRectMake(14.0f, floorf((h - 40.0f) * 0.5f), 40.0f, 40.0f);
    _artView.layer.cornerRadius = 20.0f;
    _activeOverlay.frame = _artView.bounds;
    _activeIcon.frame = _artView.bounds;
    _eqView.frame = CGRectMake(10.0f, 11.0f, 20.0f, 18.0f);

    _reorderLabel.frame = CGRectMake(w - 38.0f, floorf((h - 24.0f) * 0.5f), 24.0f, 24.0f);

    CGFloat tx = 66.0f;
    CGFloat tw = MAX(40.0f, w - tx - 42.0f);
    _titleLabel.frame = CGRectMake(tx, 11.0f, tw, 20.0f);
    _subtitleLabel.frame = CGRectMake(tx, 33.0f, tw, 18.0f);

    CGFloat hl = [MGPlatform hairlineWidth];
    _sepView.frame = CGRectMake(tx, h - hl, MAX(0.0f, w - tx - 14.0f), hl);
}

- (void)configureWithTrack:(MGMessageItem *)track artwork:(UIImage *)art isCurrent:(BOOL)cur isPlaying:(BOOL)playing isLast:(BOOL)last {
    MGTheme *th = [MGTheme current];
    NSString *tt = nil, *ar = nil;
    MGMusicExtractTitleAndArtist(track, &tt, &ar);
    _titleLabel.text = tt;
    _titleLabel.textColor = th.primaryTextColor;

    NSString *durStr = (track.docDuration > 0) ? MGTelegramFormatDuration((NSTimeInterval)track.docDuration, NO, 0.0) : @"";
    if (durStr.length && ar.length) {
        _subtitleLabel.text = [NSString stringWithFormat:@"%@ \u2022 %@", durStr, ar];
    } else if (durStr.length) {
        _subtitleLabel.text = durStr;
    } else {
        _subtitleLabel.text = ar ? ar : @"";
    }
    _subtitleLabel.textColor = th.secondaryTextColor;

    _sepView.backgroundColor = th.separatorColor;
    _sepView.hidden = last;

    if (art) {
        _artView.contentMode = UIViewContentModeScaleAspectFill;
        _artView.image = art;
        _artView.backgroundColor = [UIColor clearColor];
        _activeOverlay.hidden = !cur;
        _activeOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.35f];
        if (cur) {
            if (playing) {
                _activeIcon.hidden = YES;
                _eqView.hidden = NO;
                [_eqView setAnimating:YES];
            } else {
                _eqView.hidden = YES;
                [_eqView setAnimating:NO];
                _activeIcon.hidden = NO;
                _activeIcon.image = [MGIconCatalog coloredIcon:MGIconMusicPlay size:18.0f color:[UIColor whiteColor]];
            }
        } else {
            _eqView.hidden = YES;
            [_eqView setAnimating:NO];
            _activeIcon.hidden = YES;
        }
    } else {
        _artView.contentMode = UIViewContentModeCenter;
        _artView.image = nil;
        _artView.backgroundColor = [UIColor colorWithRed:10.0f/255.0f green:132.0f/255.0f blue:255.0f/255.0f alpha:1.0f];
        _activeOverlay.hidden = NO;
        _activeOverlay.backgroundColor = [UIColor clearColor];
        _eqView.hidden = YES;
        [_eqView setAnimating:NO];
        _activeIcon.hidden = NO;
        MGIconKind ik = (cur && playing) ? MGIconMusicPause : MGIconMusicPlay;
        _activeIcon.image = [MGIconCatalog coloredIcon:ik size:18.0f color:[UIColor whiteColor]];
    }
}

@end

#pragma mark - Full Sheet Player View (OverlayAudioPlayerControllerNode + OverlayAudioPlayerControlsNode)

@interface MGMusicFullPlayerView : UIView <UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate> {
    UIView *_dimView;
    UIView *_sheetView;

    UIView *_historyHeaderView;
    UIView *_grabberView;
    MGLiquidGlassView *_closeGlassBtn;
    UIButton *_closeBtn;
    MGLiquidGlassView *_addGlassBtn;
    UIButton *_addBtn;
    UILabel *_headerTitleLabel;
    UITableView *_queueTable;

    UIView *_controlsPanel;
    UIButton *_artButton;
    UIImageView *_artImageView;
    UIActivityIndicatorView *_dlSpinner;
    MGMarqueeLabel *_titleLabel;
    UIButton *_artistBtn;
    UIButton *_shareBtn;

    MGTelegramScrubberView *_scrubber;
    UILabel *_elapsedLabel;
    UILabel *_remainLabel;
    UIButton *_speedBtn;

    MGMusicIconButton *_orderBtn;
    MGMusicIconButton *_prevBtn;
    MGMusicIconButton *_playBtn;
    MGTelegramPlayPauseView *_playPauseIcon;
    MGMusicIconButton *_nextBtn;
    MGMusicIconButton *_repeatBtn;

    UIButton *_saveProfileBtn;
    UIImageView *_saveProfileIcon;
    UILabel *_saveProfileLabel;
    BOOL _savingProfileInFlight;
    BOOL _savedOverrideValid;
    int64_t _savedOverrideDocId;
    BOOL _savedOverrideValue;

    MGTelegramVideoContextMenu *_speedContextMenu;

    UIView *_expandedArtOverlay;
    UIImageView *_expandedArtView;

    BOOL _isAnimatingArt;
    BOOL _panningSheet;
    NSTimer *_seekTimer;
    BOOL _seekWasPlaying;
    NSInteger _seekStepTick;
    float _seekPrevRate;
    BOOL _lastKnownPaused;
    BOOL _hasInitPlayState;
    BOOL _dismissToBottom;
    NSArray *_lastReloadPlaylist;
    NSUInteger _lastReloadIndex;
    BOOL _lastReloadPlaying;
    BOOL _lastReloadDark;
    BOOL _needsScrollToCurrent;
}
- (void)animateIn;
- (void)animateOutWithCompletion:(void (^)(void))completion;
- (void)refreshUI;
- (void)refreshProgress;
- (void)reloadArtwork;
- (void)markNeedsScrollToCurrent;
@end

@interface MGMusicPlayer () {
    NSArray *_playlist;
    NSUInteger _currentIndex;
    NSString *_playlistTitle;
    AVPlayer *_player;
    NSTimer *_timer;
    BOOL _isActive;
    BOOL _isPlaying;
    BOOL _isDownloading;
    float _downloadProgress;
    BOOL _shuffle;
    NSInteger _repeatMode; /* 0=off, 1=all, 2=one */
    float _rate;
    UIImage *_currentArtwork;
    int64_t _loadingDocId;
    MGMusicFullPlayerView *_fullView;
    NSMutableDictionary *_artworkCache;
    BOOL _remoteSetup;
}
@property (nonatomic, assign) BOOL shuffle;
@property (nonatomic, assign) NSInteger repeatMode;
@property (nonatomic, assign) float rate;
- (void)jumpToIndex:(NSUInteger)idx;
- (void)shareCurrentTrackFromView:(UIView *)v;
- (UIImage *)cachedArtworkForTrack:(MGMessageItem *)track;
- (void)seekByDelta:(NSTimeInterval)delta;
@end

@implementation MGMusicFullPlayerView

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];

        _dimView = [[UIView alloc] initWithFrame:self.bounds];
        _dimView.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.50f];
        [self addSubview:_dimView];

        UITapGestureRecognizer *dimTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onCollapse)];
        [_dimView addGestureRecognizer:dimTap];
        [dimTap release];

        _sheetView = [[UIView alloc] initWithFrame:self.bounds];
        _sheetView.clipsToBounds = YES;
        _sheetView.layer.cornerRadius = 26.0f;
        if ([_sheetView.layer respondsToSelector:@selector(setMaskedCorners:)]) {
            [_sheetView.layer setValue:[NSNumber numberWithUnsignedInteger:(1u << 0) | (1u << 1)] forKey:@"maskedCorners"];
        }
        [self addSubview:_sheetView];

        _queueTable = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
        _queueTable.dataSource = self;
        _queueTable.delegate = self;
        _queueTable.separatorStyle = UITableViewCellSeparatorStyleNone;
        _queueTable.showsVerticalScrollIndicator = YES;
        _queueTable.layer.cornerRadius = 26.0f;
        _queueTable.layer.masksToBounds = YES;
        [MGPlatform disableAutomaticInsetsForScrollView:_queueTable inViewController:nil];
        [_sheetView addSubview:_queueTable];

        _historyHeaderView = [[UIView alloc] initWithFrame:CGRectZero];
        [_sheetView addSubview:_historyHeaderView];

        _grabberView = [[UIView alloc] initWithFrame:CGRectZero];
        _grabberView.layer.cornerRadius = 3.0f;
        _grabberView.userInteractionEnabled = NO;
        [_historyHeaderView addSubview:_grabberView];

        _closeGlassBtn = [[MGLiquidGlassView alloc] initWithFrame:CGRectMake(16.0f, 14.0f, 44.0f, 44.0f)];
        _closeGlassBtn.pillShape = YES;
        _closeGlassBtn.cornerRadius = 22.0f;
        _closeGlassBtn.hidden = YES;
        [_historyHeaderView addSubview:_closeGlassBtn];

        _closeBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _closeBtn.frame = _closeGlassBtn.bounds;
        [_closeBtn addTarget:self action:@selector(onCollapse) forControlEvents:UIControlEventTouchUpInside];
        [MGAnimation attachPressBounceToButton:_closeBtn targetView:_closeGlassBtn];
        [_closeGlassBtn.contentView addSubview:_closeBtn];

        _addGlassBtn = [[MGLiquidGlassView alloc] initWithFrame:CGRectMake(0.0f, 16.0f, 44.0f, 44.0f)];
        _addGlassBtn.pillShape = YES;
        _addGlassBtn.cornerRadius = 22.0f;
        _addGlassBtn.hidden = YES;
        [_historyHeaderView addSubview:_addGlassBtn];

        _addBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _addBtn.frame = _addGlassBtn.bounds;
        [_addBtn addTarget:self action:@selector(onAddMusicTap) forControlEvents:UIControlEventTouchUpInside];
        [MGAnimation attachPressBounceToButton:_addBtn targetView:_addGlassBtn];
        [_addGlassBtn.contentView addSubview:_addBtn];

        _headerTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _headerTitleLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
        _headerTitleLabel.textAlignment = NSTextAlignmentCenter;
        _headerTitleLabel.backgroundColor = [UIColor clearColor];
        _headerTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _headerTitleLabel.hidden = YES;
        [_historyHeaderView addSubview:_headerTitleLabel];

        _controlsPanel = [[UIView alloc] initWithFrame:CGRectZero];
        _controlsPanel.layer.shadowColor = [UIColor blackColor].CGColor;
        _controlsPanel.layer.shadowOffset = CGSizeMake(0.0f, -4.0f);
        _controlsPanel.layer.shadowRadius = 18.0f;
        _controlsPanel.layer.shadowOpacity = 0.16f;
        [_sheetView addSubview:_controlsPanel];

        _artButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _artButton.layer.cornerRadius = 10.0f;
        _artButton.layer.masksToBounds = YES;
        [_artButton addTarget:self action:@selector(onAlbumArtTap) forControlEvents:UIControlEventTouchUpInside];
        [_controlsPanel addSubview:_artButton];

        _artImageView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _artImageView.contentMode = UIViewContentModeScaleAspectFill;
        _artImageView.userInteractionEnabled = NO;
        [_artButton addSubview:_artImageView];

        _dlSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
        _dlSpinner.hidesWhenStopped = YES;
        [_artButton addSubview:_dlSpinner];

        _titleLabel = [[MGMarqueeLabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
        [_controlsPanel addSubview:_titleLabel];

        _artistBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _artistBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        _artistBtn.titleLabel.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
        _artistBtn.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [MGAnimation attachHighlightAlphaToButton:_artistBtn];
        [_artistBtn addTarget:self action:@selector(onArtistTap) forControlEvents:UIControlEventTouchUpInside];
        [_controlsPanel addSubview:_artistBtn];

        _shareBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [MGAnimation attachHighlightAlphaToButton:_shareBtn];
        [_shareBtn addTarget:self action:@selector(onMore) forControlEvents:UIControlEventTouchUpInside];
        [_controlsPanel addSubview:_shareBtn];

        _scrubber = [[MGTelegramScrubberView alloc] initWithFrame:CGRectZero];
        _scrubber.lineHeight = 7.0f;
        _scrubber.roundCaps = YES;
        _scrubber.verticalPanEnabled = YES;
        _scrubber.showsKnob = YES;
        __block MGMusicFullPlayerView *weakSelf = self;
        _scrubber.onScrubChanged = ^(double timestamp, double multiplier) {
            (void)multiplier;
            [weakSelf updateScrubbingTime:timestamp];
        };
        _scrubber.onScrubEnd = ^(double timestamp, BOOL committed) {
            if (committed) {
                NSTimeInterval d = [MGMusicPlayer shared].duration;
                if (d > 0.1) [[MGMusicPlayer shared] seekToFraction:(float)(timestamp / d)];
            }
            [weakSelf refreshProgress];
        };
        [_controlsPanel addSubview:_scrubber];

        _elapsedLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _elapsedLabel.font = MGMusicTabularFont(12.0f, YES);
        _elapsedLabel.backgroundColor = [UIColor clearColor];
        [_controlsPanel addSubview:_elapsedLabel];

        _remainLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _remainLabel.font = MGMusicTabularFont(12.0f, YES);
        _remainLabel.textAlignment = NSTextAlignmentRight;
        _remainLabel.backgroundColor = [UIColor clearColor];
        [_controlsPanel addSubview:_remainLabel];

        _speedBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [MGAnimation attachHighlightAlphaToButton:_speedBtn];
        [_speedBtn addTarget:self action:@selector(onSpeedTap) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *speedLP = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onSpeedLongPress:)];
        speedLP.minimumPressDuration = 0.32;
        [_speedBtn addGestureRecognizer:speedLP];
        [speedLP release];
        [_controlsPanel addSubview:_speedBtn];

        _orderBtn = [[MGMusicIconButton alloc] initWithFrame:CGRectZero];
        [_orderBtn addTarget:self action:@selector(onShuffle) forControlEvents:UIControlEventTouchUpInside];
        [_controlsPanel addSubview:_orderBtn];

        _prevBtn = [[MGMusicIconButton alloc] initWithFrame:CGRectZero];
        [_prevBtn addTarget:self action:@selector(onPrev) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *prevLP = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onPrevLongPress:)];
        prevLP.minimumPressDuration = 0.3;
        [_prevBtn addGestureRecognizer:prevLP];
        [prevLP release];
        [_controlsPanel addSubview:_prevBtn];

        _playBtn = [[MGMusicIconButton alloc] initWithFrame:CGRectZero];
        [_playBtn addTarget:self action:@selector(onPlay) forControlEvents:UIControlEventTouchUpInside];
        [_controlsPanel addSubview:_playBtn];

        _playPauseIcon = [[MGTelegramPlayPauseView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 72.0f, 72.0f)];
        [_playBtn addSubview:_playPauseIcon];

        _nextBtn = [[MGMusicIconButton alloc] initWithFrame:CGRectZero];
        [_nextBtn addTarget:self action:@selector(onNext) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *nextLP = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onNextLongPress:)];
        nextLP.minimumPressDuration = 0.3;
        [_nextBtn addGestureRecognizer:nextLP];
        [nextLP release];
        [_controlsPanel addSubview:_nextBtn];

        _repeatBtn = [[MGMusicIconButton alloc] initWithFrame:CGRectZero];
        [_repeatBtn addTarget:self action:@selector(onRepeat) forControlEvents:UIControlEventTouchUpInside];
        [_controlsPanel addSubview:_repeatBtn];

        _saveProfileBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _saveProfileBtn.layer.masksToBounds = YES;
        [_saveProfileBtn addTarget:self action:@selector(onSaveToProfileTap) forControlEvents:UIControlEventTouchUpInside];
        [MGAnimation attachPressBounceToButton:_saveProfileBtn targetView:_saveProfileBtn];
        [_controlsPanel addSubview:_saveProfileBtn];

        _saveProfileIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
        _saveProfileIcon.contentMode = UIViewContentModeCenter;
        _saveProfileIcon.userInteractionEnabled = NO;
        [_saveProfileBtn addSubview:_saveProfileIcon];

        _saveProfileLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _saveProfileLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
        _saveProfileLabel.backgroundColor = [UIColor clearColor];
        _saveProfileLabel.userInteractionEnabled = NO;
        [_saveProfileBtn addSubview:_saveProfileLabel];

        UIPanGestureRecognizer *sheetPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onSheetPan:)];
        sheetPan.delegate = self;
        [_sheetView addGestureRecognizer:sheetPan];
        [sheetPan release];

        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshUI) name:MGThemeDidChangeNotification object:nil];
        [self refreshUI];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_seekTimer invalidate]; [_seekTimer release]; _seekTimer = nil;
    [_lastReloadPlaylist release]; _lastReloadPlaylist = nil;
    [_dimView release];
    [_sheetView release];
    [_historyHeaderView release];
    [_grabberView release];
    [_closeGlassBtn release];
    [_closeBtn release];
    [_addGlassBtn release];
    [_addBtn release];
    [_headerTitleLabel release];
    [_queueTable release];
    [_controlsPanel release];
    [_artButton release];
    [_artImageView release];
    [_dlSpinner release];
    [_titleLabel release];
    [_artistBtn release];
    [_shareBtn release];
    [_scrubber release];
    [_elapsedLabel release];
    [_remainLabel release];
    [_speedBtn release];
    [_orderBtn release];
    [_prevBtn release];
    [_playBtn release];
    [_playPauseIcon release];
    [_nextBtn release];
    [_repeatBtn release];
    [_saveProfileBtn release];
    [_saveProfileIcon release];
    [_saveProfileLabel release];
    [_speedContextMenu release];
    [_expandedArtOverlay release];
    [_expandedArtView release];
    [super dealloc];
}

- (void)animateIn {
    [self layoutIfNeeded];
    CGFloat sheetH = _sheetView.bounds.size.height;
    if (sheetH <= 0.0f) sheetH = self.bounds.size.height;
    _dismissToBottom = YES;
    _dimView.alpha = 0.0f;
    _sheetView.transform = CGAffineTransformMakeTranslation(0.0f, sheetH);
    [UIView animateWithDuration:0.22 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        _dimView.alpha = 1.0f;
    } completion:nil];
    [MGAnimation springDuration:0.34 damping:0.88f velocity:0.35f animations:^{
        _sheetView.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)animateOutWithCompletion:(void (^)(void))completion {
    if (_speedContextMenu) {
        [_speedContextMenu dismissAnimated:NO];
        [_speedContextMenu release];
        _speedContextMenu = nil;
    }
    CGFloat sheetH = _sheetView.bounds.size.height;
    if (sheetH <= 0.0f) sheetH = self.bounds.size.height;
    /* Always slide smoothly back DOWN to the bottom edge */
    CGFloat targetY = sheetH + 24.0f;
    _dismissToBottom = NO;
    [UIView animateWithDuration:0.26 delay:0.0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        _dimView.alpha = 0.0f;
        _sheetView.transform = CGAffineTransformMakeTranslation(0.0f, targetY);
    } completion:^(BOOL fin) {
        (void)fin;
        _sheetView.transform = CGAffineTransformIdentity;
        if (completion) completion();
    }];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (b.size.width <= 0.0f || b.size.height <= 0.0f) return;
    _dimView.frame = b;

    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self];
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    CGFloat topSafe = (safe.top >= 44.0f) ? safe.top : ((safe.top > 0.0f) ? safe.top : 20.0f);
    CGFloat botSafe = safe.bottom;

    MGMusicPlayer *mp = [MGMusicPlayer shared];
    BOOL hasList = (mp.playlist.count > 1);
    BOOL hasTitleHeader = (mp.playlistTitle.length > 0);
    BOOL shortScreen = (h <= 480.0f);
    BOOL narrowScreen = (w < 340.0f);

    CGFloat sideInset = 16.0f;
    CGFloat infoY = shortScreen ? 12.0f : 18.0f;
    CGFloat artSz = 46.0f;
    CGFloat scrubY = shortScreen ? 66.0f : 72.0f;
    CGFloat timeY = scrubY + (shortScreen ? 22.0f : 26.0f);
    CGFloat iconBtnSz = narrowScreen ? 66.0f : 80.0f;
    CGFloat auxBtnSz = narrowScreen ? 46.0f : 52.0f;
    CGFloat rowY = timeY + (shortScreen ? 16.0f : 22.0f);
    CGFloat saveBtnH = shortScreen ? 46.0f : 50.0f;
    CGFloat saveBtnY = rowY + iconBtnSz + (shortScreen ? 6.0f : 10.0f);
    CGFloat bottomPad = MAX(botSafe + 8.0f, shortScreen ? 12.0f : 18.0f);
    CGFloat controlsH = saveBtnY + saveBtnH + bottomPad;

    CGFloat headerH = hasTitleHeader ? 68.0f : 24.0f;
    CGFloat sheetY = hasList ? topSafe : MAX(topSafe, h - controlsH - headerH);
    CGFloat sheetH = h - sheetY;
    _sheetView.bounds = CGRectMake(0.0f, 0.0f, w, sheetH);
    _sheetView.center = CGPointMake(w * 0.5f, sheetY + sheetH * 0.5f);
    _sheetView.layer.cornerRadius = 38.0f;

    _historyHeaderView.frame = CGRectMake(0.0f, 0.0f, w, headerH);
    _grabberView.frame = CGRectMake(floorf((w - 36.0f) * 0.5f), 8.0f, 36.0f, 5.0f);

    _closeGlassBtn.hidden = !hasTitleHeader;
    _addGlassBtn.hidden = !hasTitleHeader;
    _headerTitleLabel.hidden = !hasTitleHeader;
    if (hasTitleHeader) {
        _closeGlassBtn.frame = CGRectMake(16.0f, 16.0f, 44.0f, 44.0f);
        _closeGlassBtn.cornerRadius = 22.0f;
        _closeBtn.frame = _closeGlassBtn.bounds;
        _addGlassBtn.frame = CGRectMake(w - 60.0f, 16.0f, 44.0f, 44.0f);
        _addGlassBtn.cornerRadius = 22.0f;
        _addBtn.frame = _addGlassBtn.bounds;
        _headerTitleLabel.frame = CGRectMake(72.0f, 27.0f, MAX(40.0f, w - 144.0f), 22.0f);
    }

    CGFloat cardInset = narrowScreen ? 12.0f : 16.0f;
    CGFloat listH = MAX(0.0f, sheetH - headerH - controlsH);
    _queueTable.hidden = !hasList;
    _queueTable.frame = CGRectMake(cardInset, headerH, MAX(60.0f, w - cardInset * 2.0f), listH);
    _queueTable.layer.cornerRadius = 26.0f;
    if (hasList && listH > 0.0f) {
        CGFloat topInset = MAX(0.0f, listH - floorf(62.0f * 3.5f));
        _queueTable.contentInset = UIEdgeInsetsMake(topInset, 0.0f, 4.0f, 0.0f);
        _queueTable.scrollIndicatorInsets = UIEdgeInsetsMake(topInset, 0.0f, 0.0f, 0.0f);
    }

    _controlsPanel.frame = CGRectMake(0.0f, sheetH - controlsH, w, controlsH);
    if (w > 0.0f && controlsH > 0.0f) {
        CGPathRef cp = CGPathCreateWithRect(_controlsPanel.bounds, NULL);
        _controlsPanel.layer.shadowPath = cp;
        CGPathRelease(cp);
    }

    /* Row 1: 46x46 artwork, marquee title, artist button, share button */
    _artButton.frame = CGRectMake(sideInset, infoY, artSz, artSz);
    _artButton.layer.cornerRadius = 10.0f;
    _artImageView.frame = _artButton.bounds;
    _dlSpinner.center = CGPointMake(artSz * 0.5f, artSz * 0.5f);

    _shareBtn.frame = CGRectMake(w - 52.0f, infoY, 42.0f, 42.0f);

    CGFloat textX = 72.0f;
    CGFloat textW = MAX(60.0f, _shareBtn.frame.origin.x - textX - 8.0f);
    _titleLabel.frame = CGRectMake(textX, infoY, textW, 22.0f);
    _artistBtn.frame = CGRectMake(textX, infoY + 24.0f, textW, 20.0f);

    /* Row 2: Scrubber + elapsed/remaining + rate icon */
    CGFloat scrubInset = 25.0f;
    _scrubber.frame = CGRectMake(scrubInset, scrubY, w - scrubInset * 2.0f, 26.0f);

    _elapsedLabel.frame = CGRectMake(scrubInset, timeY, 84.0f, 18.0f);
    _remainLabel.frame = CGRectMake(w - scrubInset - 90.0f, timeY, 90.0f, 18.0f);

    NSString *remText = _remainLabel.text.length ? _remainLabel.text : @"-0:00";
    CGFloat remW = ceilf([remText sizeWithFont:_remainLabel.font].width);
    _speedBtn.frame = CGRectMake(w - scrubInset - remW - 34.0f, timeY - 9.0f, 28.0f, 36.0f);

    /* Row 3: Order | Prev | Play/Pause | Next | Repeat (clean IconButtonNode ripples) */
    CGFloat playX = floorf((w - iconBtnSz) * 0.5f);
    CGFloat centerGap = narrowScreen ? -4.0f : 2.0f;
    CGFloat prevX = playX - centerGap - iconBtnSz;
    CGFloat nextX = playX + iconBtnSz + centerGap;

    CGFloat sideBtnX = narrowScreen ? 8.0f : 12.0f;
    _orderBtn.frame = CGRectMake(sideBtnX, rowY + (iconBtnSz - auxBtnSz) * 0.5f, auxBtnSz, auxBtnSz);
    _repeatBtn.frame = CGRectMake(w - sideBtnX - auxBtnSz, rowY + (iconBtnSz - auxBtnSz) * 0.5f, auxBtnSz, auxBtnSz);

    _prevBtn.frame = CGRectMake(prevX, rowY, iconBtnSz, iconBtnSz);
    _nextBtn.frame = CGRectMake(nextX, rowY, iconBtnSz, iconBtnSz);
    _playBtn.frame = CGRectMake(playX, rowY, iconBtnSz, iconBtnSz);

    CGFloat ppSz = 72.0f;
    _playPauseIcon.frame = CGRectMake(floorf((iconBtnSz - ppSz) * 0.5f), floorf((iconBtnSz - ppSz) * 0.5f), ppSz, ppSz);

    /* Row 4: Add to Profile / Remove from Profile pill button */
    CGFloat saveInset = narrowScreen ? 20.0f : 24.0f;
    _saveProfileBtn.frame = CGRectMake(saveInset, saveBtnY, w - saveInset * 2.0f, saveBtnH);
    _saveProfileBtn.layer.cornerRadius = saveBtnH * 0.5f;
    [self layoutSaveProfileContents];

    if (_expandedArtOverlay && _expandedArtOverlay.superview) {
        _expandedArtOverlay.frame = b;
        CGFloat side = MIN(360.0f, w - 32.0f);
        _expandedArtView.frame = CGRectMake(floorf((w - side) * 0.5f), floorf((h - side) * 0.5f), side, side);
    }
    if (_speedContextMenu && _speedContextMenu.superview) {
        _speedContextMenu.frame = b;
    }
}

- (void)layoutSaveProfileContents {
    CGFloat bw = _saveProfileBtn.bounds.size.width;
    CGFloat bh = _saveProfileBtn.bounds.size.height;
    if (bw <= 0.0f || bh <= 0.0f) return;
    NSString *txt = _saveProfileLabel.text.length ? _saveProfileLabel.text : @"";
    CGSize tsz = [txt sizeWithFont:_saveProfileLabel.font];
    CGFloat iconSz = _saveProfileIcon.hidden ? 0.0f : 22.0f;
    CGFloat gap = _saveProfileIcon.hidden ? 0.0f : 8.0f;
    CGFloat totalW = MIN(bw - 24.0f, iconSz + gap + ceilf(tsz.width));
    CGFloat sx = floorf((bw - totalW) * 0.5f);
    if (!_saveProfileIcon.hidden) {
        _saveProfileIcon.frame = CGRectMake(sx, floorf((bh - iconSz) * 0.5f), iconSz, iconSz);
        _saveProfileLabel.frame = CGRectMake(sx + iconSz + gap, 0.0f, MAX(20.0f, totalW - iconSz - gap), bh);
    } else {
        _saveProfileLabel.frame = CGRectMake(sx, 0.0f, totalW, bh);
    }
}

- (BOOL)isTrackSavedInProfile:(MGMessageItem *)track {
    if (!track || track.docId == 0) return NO;
    if (_savedOverrideValid && _savedOverrideDocId == track.docId) {
        return _savedOverrideValue;
    }
    MGSession *sess = [MGSession shared];
    SEL sel = NSSelectorFromString(@"isSavedMusicDocId:");
    if ([sess respondsToSelector:sel]) {
        typedef BOOL (*IsSavedFn)(id, SEL, int64_t);
        return ((IsSavedFn)(void *)objc_msgSend)(sess, sel, track.docId);
    }
    return NO;
}

- (void)refreshUI {
    MGMusicPlayer *mp = [MGMusicPlayer shared];
    MGTheme *th = [MGTheme current];

    UIColor *sheetBg = th.isDark ? MGMusicHexColor(0x1C1C1D, 1.0f) : MGMusicHexColor(0xEFEFF4, 1.0f);
    UIColor *panelBg = th.isDark ? MGMusicHexColor(0x1C1C1D, 1.0f) : [UIColor whiteColor];
    UIColor *cardBg = th.isDark ? MGMusicHexColor(0x2C2C2E, 1.0f) : [UIColor whiteColor];
    UIColor *rippleCol = th.isDark ? [UIColor colorWithWhite:1.0f alpha:0.16f] : MGMusicHexColor(0xDEDEDE, 0.45f);
    UIColor *artPlaceholderBg = th.isDark ? MGMusicHexColor(0x3A3A3C, 1.0f) : MGMusicHexColor(0xE5E5EA, 1.0f);

    _sheetView.backgroundColor = sheetBg;
    _historyHeaderView.backgroundColor = sheetBg;
    _queueTable.backgroundColor = cardBg;
    _controlsPanel.backgroundColor = panelBg;

    UIColor *grabCol = th.isDark ? [UIColor colorWithWhite:1.0f alpha:0.50f] : MGMusicHexColor(0xDEDEDE, 1.0f);
    _grabberView.backgroundColor = grabCol;

    [_closeGlassBtn applyTheme];
    [_closeBtn setImage:MGTelegramCloseCrossImage(16.0f, th.primaryTextColor) forState:UIControlStateNormal];
    [_addGlassBtn applyTheme];
    [MGIconCatalog applyIcon:MGIconNavAdd size:20.0f color:th.primaryTextColor toButton:_addBtn];
    _headerTitleLabel.text = mp.playlistTitle ? mp.playlistTitle : @"";
    _headerTitleLabel.textColor = th.primaryTextColor;

    _titleLabel.textColor = th.primaryTextColor;
    _titleLabel.text = mp.currentTitle;
    [_artistBtn setTitle:mp.currentArtist forState:UIControlStateNormal];
    [_artistBtn setTitleColor:th.secondaryTextColor forState:UIControlStateNormal];

    _elapsedLabel.textColor = th.secondaryTextColor;
    _remainLabel.textColor = th.secondaryTextColor;

    _dlSpinner.activityIndicatorViewStyle = th.isDark ? UIActivityIndicatorViewStyleWhite : UIActivityIndicatorViewStyleGray;
    if (mp.isDownloading) [_dlSpinner startAnimating];
    else [_dlSpinner stopAnimating];

    UIImage *art = mp.currentArtwork;
    if (art) {
        _artImageView.contentMode = UIViewContentModeScaleAspectFill;
        _artImageView.image = art;
        _artButton.backgroundColor = [UIColor clearColor];
    } else {
        _artImageView.contentMode = UIViewContentModeCenter;
        _artImageView.image = [MGIconCatalog coloredIcon:MGIconAlbumPlaceholder size:28.0f color:th.secondaryTextColor];
        _artButton.backgroundColor = artPlaceholderBg;
    }

    [MGIconCatalog applyIcon:MGIconMusicShare size:22.0f color:th.primaryTextColor toButton:_shareBtn];

    _scrubber.trackBackgroundColor = th.isDark ? [UIColor colorWithWhite:1.0f alpha:0.25f] : MGMusicHexColor(0xDEDEDE, 0.50f);
    _scrubber.trackForegroundColor = th.primaryTextColor;
    _scrubber.trackBufferingColor = [th.primaryTextColor colorWithAlphaComponent:0.35f];
    _scrubber.verticalPanEnabled = (mp.duration > 600.0);

    _orderBtn.circleColor = rippleCol;
    _prevBtn.circleColor = rippleCol;
    _playBtn.circleColor = rippleCol;
    _nextBtn.circleColor = rippleCol;
    _repeatBtn.circleColor = rippleCol;

    _prevBtn.iconImage = [MGIconCatalog coloredIcon:MGIconMusicPrev size:28.0f color:th.primaryTextColor];
    _nextBtn.iconImage = [MGIconCatalog coloredIcon:MGIconMusicNext size:28.0f color:th.primaryTextColor];

    _playPauseIcon.tintColorOverride = th.primaryTextColor;
    BOOL paused = !mp.isPlaying;
    BOOL animated = _hasInitPlayState && (_lastKnownPaused != paused);
    _lastKnownPaused = paused;
    _hasInitPlayState = YES;
    [_playPauseIcon setShowingPause:!paused animated:animated];

    MGIconKind orderIcon = mp.shuffle ? MGIconMusicShuffle : MGIconMusicOrderReverse;
    UIColor *orderCol = mp.shuffle ? th.accentColor : th.secondaryTextColor;
    _orderBtn.iconImage = [MGIconCatalog coloredIcon:orderIcon size:24.0f color:orderCol];

    MGIconKind repIcon = (mp.repeatMode == 2) ? MGIconMusicRepeatOne : MGIconRepeat;
    UIColor *repCol = (mp.repeatMode > 0) ? th.accentColor : th.secondaryTextColor;
    _repeatBtn.iconImage = [MGIconCatalog coloredIcon:repIcon size:24.0f color:repCol];

    [_speedBtn setImage:MGTelegramRateIconImage(MGTelegramFormatRateBadge(mp.rate), NO, th.secondaryTextColor) forState:UIControlStateNormal];

    MGMessageItem *curTrack = mp.currentTrack;
    BOOL isSaved = [self isTrackSavedInProfile:curTrack];
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    if (isSaved) {
        _saveProfileBtn.backgroundColor = th.isDark ? [UIColor colorWithWhite:1.0f alpha:0.18f] : MGMusicHexColor(0xDEDEDE, 0.55f);
        _saveProfileIcon.hidden = YES;
        _saveProfileLabel.text = ru ? @"Убрать из профиля" : @"Remove from Profile";
        _saveProfileLabel.textColor = th.primaryTextColor;
    } else {
        _saveProfileBtn.backgroundColor = th.isDark ? [UIColor whiteColor] : MGMusicHexColor(0x0088FF, 1.0f);
        UIColor *fg = th.isDark ? [UIColor blackColor] : [UIColor whiteColor];
        _saveProfileIcon.hidden = NO;
        _saveProfileIcon.image = [MGIconCatalog coloredIcon:MGIconSaveMusic size:22.0f color:fg];
        _saveProfileLabel.text = ru ? @"Добавить в профиль" : @"Add to Profile";
        _saveProfileLabel.textColor = fg;
    }
    _saveProfileBtn.hidden = (curTrack == nil || curTrack.docId == 0);
    [self layoutSaveProfileContents];

    BOOL tableDirty = (_lastReloadPlaylist != mp.playlist ||
                       _lastReloadIndex != mp.currentIndex ||
                       _lastReloadPlaying != mp.isPlaying ||
                       _lastReloadDark != th.isDark);
    if (tableDirty) {
        [_lastReloadPlaylist release];
        _lastReloadPlaylist = [mp.playlist retain];
        _lastReloadIndex = mp.currentIndex;
        _lastReloadPlaying = mp.isPlaying;
        _lastReloadDark = th.isDark;
        [_queueTable reloadData];
    }
    [self setNeedsLayout];
    if (_needsScrollToCurrent && mp.playlist.count > 1 && mp.currentIndex < mp.playlist.count) {
        _needsScrollToCurrent = NO;
        [self layoutIfNeeded];
        NSIndexPath *ip = [NSIndexPath indexPathForRow:(NSInteger)mp.currentIndex inSection:0];
        [_queueTable scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
    }
    [self refreshProgress];
}

- (void)markNeedsScrollToCurrent {
    _needsScrollToCurrent = YES;
}

- (void)reloadArtwork {
    [_lastReloadPlaylist release];
    _lastReloadPlaylist = nil;
    [self refreshUI];
}

- (void)refreshProgress {
    MGMusicPlayer *mp = [MGMusicPlayer shared];
    NSTimeInterval cur = mp.currentTime;
    NSTimeInterval dur = mp.duration;
    _scrubber.duration = dur;
    _scrubber.verticalPanEnabled = (dur > 600.0);
    if (!_scrubber.isScrubbing) {
        _scrubber.timestamp = cur;
        _elapsedLabel.text = MGTelegramFormatDuration(cur, NO, dur);
        _remainLabel.text = (dur > 0.5) ? MGTelegramFormatDuration(cur, YES, dur) : @"-:--";
    }
}

- (void)updateScrubbingTime:(double)timestamp {
    NSTimeInterval dur = [MGMusicPlayer shared].duration;
    _elapsedLabel.text = MGTelegramFormatDuration(timestamp, NO, dur);
    _remainLabel.text = (dur > 0.5) ? MGTelegramFormatDuration(timestamp, YES, dur) : @"-:--";
}

#pragma mark - Actions

- (void)onCollapse { [[MGMusicPlayer shared] collapseToMiniPlayer]; }
- (void)onPlay { [MGPlatform triggerSelectionHaptic]; [[MGMusicPlayer shared] togglePlayPause]; }
- (void)onPrev { [MGPlatform triggerSelectionHaptic]; [[MGMusicPlayer shared] playPrevious]; }
- (void)onNext { [MGPlatform triggerSelectionHaptic]; [[MGMusicPlayer shared] playNext]; }
- (void)onMore { [MGPlatform triggerSelectionHaptic]; [[MGMusicPlayer shared] shareCurrentTrackFromView:_shareBtn]; }
- (void)onArtistTap { [MGPlatform triggerSelectionHaptic]; }

- (void)onShuffle {
    [MGPlatform triggerSelectionHaptic];
    MGMusicPlayer *mp = [MGMusicPlayer shared];
    mp.shuffle = !mp.shuffle;
    [self refreshUI];
}

- (void)onRepeat {
    [MGPlatform triggerSelectionHaptic];
    MGMusicPlayer *mp = [MGMusicPlayer shared];
    mp.repeatMode = (mp.repeatMode + 1) % 3;
    [self refreshUI];
}

- (void)onSpeedTap {
    [MGPlatform triggerSelectionHaptic];
    MGMusicPlayer *mp = [MGMusicPlayer shared];
    float next = 1.0f;
    if (mp.rate < 0.9f) next = 1.0f;
    else if (mp.rate < 1.35f) next = 1.5f;
    else if (mp.rate < 1.85f) next = 2.0f;
    else next = 1.0f;
    [mp setPlaybackRate:next];
    [self refreshUI];
}

- (void)onSpeedLongPress:(UILongPressGestureRecognizer *)lp {
    if (lp.state != UIGestureRecognizerStateBegan) return;
    [MGPlatform triggerSelectionHaptic];
    [self showSpeedMenu];
}

- (void)showSpeedMenu {
    if (_speedContextMenu) {
        [_speedContextMenu dismissAnimated:NO];
        [_speedContextMenu release];
        _speedContextMenu = nil;
    }
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    double curRate = (double)[MGMusicPlayer shared].rate;
    static const double rates[4] = { 0.5, 1.0, 1.5, 2.0 };
    NSArray *names = [NSArray arrayWithObjects:
                      @"0.5x",
                      (ru ? @"Обычная (1x)" : @"Normal (1x)"),
                      @"1.5x",
                      @"2x",
                      nil];
    __block MGMusicFullPlayerView *weakSelf = self;
    NSMutableArray *actions = [NSMutableArray arrayWithCapacity:4];
    for (int i = 0; i < 4; i++) {
        double r = rates[i];
        BOOL sel = (fabs(curRate - r) < 0.05);
        MGTelegramContextMenuAction *act = [MGTelegramContextMenuAction actionWithId:[NSString stringWithFormat:@"rate_%d", i]
                                                                               title:[names objectAtIndex:(NSUInteger)i]
                                                                            iconKind:(sel ? MGIconMenuCheck : -1)
                                                                             checked:sel
                                                                         destructive:NO
                                                                    startsNewSection:NO
                                                                             handler:^{
            [[MGMusicPlayer shared] setPlaybackRate:(float)r];
            [weakSelf refreshUI];
        }];
        act.presetRate = r;
        [actions addObject:act];
    }

    CGRect anchor = [_speedBtn convertRect:_speedBtn.bounds toView:self];
    _speedContextMenu = [[MGTelegramVideoContextMenu presentInView:self
                                                        anchorRect:anchor
                                                       anchorOnTop:NO
                                                        showSlider:YES
                                                       sliderTitle:(ru ? @"Скорость" : @"Speed")
                                                       initialRate:curRate
                                                     onRateChanged:^(double rate, BOOL finished) {
        [[MGMusicPlayer shared] setPlaybackRate:(float)rate];
        (void)finished;
    }
                                                      sectionTitle:(ru ? @"Скорость воспроизведения" : @"Playback Speed")
                                                           actions:actions
                                                         onDismiss:^{
        [weakSelf->_speedContextMenu release];
        weakSelf->_speedContextMenu = nil;
    }] retain];
}

- (void)onAddMusicTap {
    [self onSaveToProfileTap];
}

- (void)onSaveToProfileTap {
    if (_savingProfileInFlight) return;
    MGMessageItem *track = [MGMusicPlayer shared].currentTrack;
    if (!track || track.docId == 0) return;
    [MGPlatform triggerSelectionHaptic];

    BOOL currentlySaved = [self isTrackSavedInProfile:track];
    BOOL targetUnsave = currentlySaved;

    MGSession *sess = [MGSession shared];
    SEL saveSel = NSSelectorFromString(@"saveMusicMessage:unsave:completion:");
    if (![sess respondsToSelector:saveSel]) return;

    _savingProfileInFlight = YES;
    int64_t expectedDoc = track.docId;
    __block MGMusicFullPlayerView *weakSelf = self;
    void (^done)(NSString *) = ^(NSString *error) {
        weakSelf->_savingProfileInFlight = NO;
        if (!error.length) {
            weakSelf->_savedOverrideValid = YES;
            weakSelf->_savedOverrideDocId = expectedDoc;
            weakSelf->_savedOverrideValue = !targetUnsave;
        }
        [weakSelf refreshUI];
    };
    typedef void (*SaveFn)(id, SEL, MGMessageItem *, BOOL, void (^)(NSString *));
    ((SaveFn)(void *)objc_msgSend)(sess, saveSel, track, targetUnsave, done);
}

#pragma mark - Long Press Seek (Prev / Next)

- (void)onPrevLongPress:(UILongPressGestureRecognizer *)lp {
    if (lp.state == UIGestureRecognizerStateBegan) {
        [_seekTimer invalidate]; [_seekTimer release];
        _seekStepTick = 0;
        _seekTimer = [[NSTimer scheduledTimerWithTimeInterval:0.1
                                                      target:self
                                                    selector:@selector(onSeekBackTick)
                                                    userInfo:nil
                                                     repeats:YES] retain];
    } else if (lp.state == UIGestureRecognizerStateEnded || lp.state == UIGestureRecognizerStateCancelled) {
        [_seekTimer invalidate]; [_seekTimer release]; _seekTimer = nil;
    }
}

- (void)onSeekBackTick {
    _seekStepTick++;
    NSTimeInterval delta = (_seekStepTick > 40) ? 3.2 : ((_seekStepTick > 20) ? 1.6 : 0.8);
    [[MGMusicPlayer shared] seekByDelta:-delta];
    [self refreshProgress];
}

- (void)onNextLongPress:(UILongPressGestureRecognizer *)lp {
    MGMusicPlayer *mp = [MGMusicPlayer shared];
    if (lp.state == UIGestureRecognizerStateBegan) {
        _seekPrevRate = mp.rate;
        _seekWasPlaying = mp.isPlaying;
        if (!_seekWasPlaying) [mp togglePlayPause];
        [mp setPlaybackRate:4.0f];
    } else if (lp.state == UIGestureRecognizerStateEnded || lp.state == UIGestureRecognizerStateCancelled) {
        [mp setPlaybackRate:(_seekPrevRate > 0.1f ? _seekPrevRate : 1.0f)];
        if (!_seekWasPlaying && mp.isPlaying) [mp togglePlayPause];
    }
}

#pragma mark - Album Art Fullscreen Expansion

- (void)onAlbumArtTap {
    UIImage *art = [MGMusicPlayer shared].currentArtwork;
    if (!art || _isAnimatingArt) return;
    _isAnimatingArt = YES;

    CGRect startRect = [_artButton convertRect:_artButton.bounds toView:self];
    [_expandedArtOverlay release];
    [_expandedArtView release];

    _expandedArtOverlay = [[UIView alloc] initWithFrame:self.bounds];
    _expandedArtOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.0f];
    Class blurCls = NSClassFromString(@"UIVisualEffectView");
    Class effCls = NSClassFromString(@"UIBlurEffect");
    UIView *blurView = nil;
    if (blurCls && effCls) {
        typedef id (*EffFn)(id, SEL, NSInteger);
        typedef id (*InitEffFn)(id, SEL, id);
        id eff = ((EffFn)(void *)objc_msgSend)(effCls, @selector(effectWithStyle:), (NSInteger)([MGTheme current].isDark ? 2 : 1));
        if (eff) {
            blurView = ((InitEffFn)(void *)objc_msgSend)([blurCls alloc], @selector(initWithEffect:), eff);
            blurView.frame = _expandedArtOverlay.bounds;
            blurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            blurView.alpha = 0.0f;
            [_expandedArtOverlay addSubview:blurView];
            [blurView release];
        }
    }
    [self addSubview:_expandedArtOverlay];

    _expandedArtView = [[UIImageView alloc] initWithFrame:startRect];
    _expandedArtView.image = art;
    _expandedArtView.contentMode = UIViewContentModeScaleAspectFill;
    _expandedArtView.layer.cornerRadius = 10.0f;
    _expandedArtView.layer.masksToBounds = YES;
    [_expandedArtOverlay addSubview:_expandedArtView];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onCloseExpandedArt)];
    [_expandedArtOverlay addGestureRecognizer:tap];
    [tap release];

    CGFloat side = MIN(360.0f, self.bounds.size.width - 32.0f);
    CGRect endRect = CGRectMake(floorf((self.bounds.size.width - side) * 0.5f),
                                floorf((self.bounds.size.height - side) * 0.5f),
                                side, side);
    _artButton.alpha = 0.0f;
    [MGAnimation springDuration:0.38 damping:0.86f velocity:0.3f animations:^{
        if (blurView) blurView.alpha = 1.0f;
        else _expandedArtOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.82f];
        _expandedArtView.frame = endRect;
        _expandedArtView.layer.cornerRadius = 8.0f;
    } completion:^(BOOL fin) {
        (void)fin;
        _isAnimatingArt = NO;
    }];
}

- (void)onCloseExpandedArt {
    if (!_expandedArtOverlay || _isAnimatingArt) return;
    _isAnimatingArt = YES;
    CGRect backRect = [_artButton convertRect:_artButton.bounds toView:self];
    [MGAnimation springDuration:0.30 damping:0.90f velocity:0.2f animations:^{
        _expandedArtOverlay.alpha = 0.0f;
        _expandedArtView.frame = backRect;
        _expandedArtView.layer.cornerRadius = 10.0f;
    } completion:^(BOOL fin) {
        (void)fin;
        _artButton.alpha = 1.0f;
        [_expandedArtOverlay removeFromSuperview];
        [_expandedArtOverlay release]; _expandedArtOverlay = nil;
        [_expandedArtView release]; _expandedArtView = nil;
        _isAnimatingArt = NO;
    }];
}

#pragma mark - Sheet Pan Gesture & TableView Scroll Dismiss

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        CGPoint pt = [gestureRecognizer locationInView:_sheetView];
        if (CGRectContainsPoint(_scrubber.frame, [_sheetView convertPoint:pt toView:_controlsPanel])) {
            return NO;
        }
        if (CGRectContainsPoint(_controlsPanel.frame, pt) || CGRectContainsPoint(_historyHeaderView.frame, pt)) {
            return YES;
        }
        return NO;
    }
    return YES;
}

- (void)onSheetPan:(UIPanGestureRecognizer *)pan {
    CGPoint tr = [pan translationInView:self];
    if (pan.state == UIGestureRecognizerStateBegan) {
        _panningSheet = YES;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat ty = MAX(0.0f, tr.y);
        _sheetView.transform = CGAffineTransformMakeTranslation(0.0f, ty);
        CGFloat frac = 1.0f - MIN(1.0f, ty / MAX(200.0f, self.bounds.size.height * 0.5f));
        _dimView.alpha = frac;
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        _panningSheet = NO;
        CGPoint vel = [pan velocityInView:self];
        if (tr.y > 60.0f || vel.y > 300.0f) {
            _dismissToBottom = YES;
            [[MGMusicPlayer shared] collapseToMiniPlayer];
        } else {
            [MGAnimation springDuration:0.28 damping:0.9f velocity:0.2f animations:^{
                _sheetView.transform = CGAffineTransformIdentity;
                _dimView.alpha = 1.0f;
            } completion:nil];
        }
    }
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    (void)decelerate;
    if (scrollView == _queueTable) {
        CGFloat offsetFromRest = scrollView.contentOffset.y + scrollView.contentInset.top;
        if (offsetFromRest <= -10.0f) {
            [[MGMusicPlayer shared] collapseToMiniPlayer];
        }
    }
}

#pragma mark - Playlist Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return (NSInteger)[MGMusicPlayer shared].playlist.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)indexPath;
    return 62.0f;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"MGMusicPlaylistCell";
    MGMusicPlaylistCell *cell = (MGMusicPlaylistCell *)[tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[[MGMusicPlaylistCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
    }
    MGMusicPlayer *mp = [MGMusicPlayer shared];
    MGMessageItem *t = [mp.playlist objectAtIndex:(NSUInteger)indexPath.row];
    BOOL cur = ((NSUInteger)indexPath.row == mp.currentIndex);
    UIImage *art = cur ? mp.currentArtwork : [mp cachedArtworkForTrack:t];
    BOOL last = ((NSUInteger)indexPath.row + 1 == mp.playlist.count);
    [cell configureWithTrack:t artwork:art isCurrent:cur isPlaying:mp.isPlaying isLast:last];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [MGPlatform triggerSelectionHaptic];
    [[MGMusicPlayer shared] jumpToIndex:(NSUInteger)indexPath.row];
}

@end

#pragma mark - Global Music Player Controller

@implementation MGMusicPlayer
@synthesize shuffle = _shuffle, repeatMode = _repeatMode, rate = _rate;

+ (MGMusicPlayer *)shared {
    static MGMusicPlayer *s = nil;
    if (!s) s = [[MGMusicPlayer alloc] init];
    return s;
}

- (id)init {
    self = [super init];
    if (self) {
        _rate = 1.0f;
        _artworkCache = [[NSMutableDictionary alloc] init];
        [self setupRemoteControlsIfAvailable];
    }
    return self;
}

- (void)dealloc {
    [_timer invalidate]; [_timer release];
    [_player release];
    [_playlist release];
    [_playlistTitle release];
    [_currentArtwork release];
    [_fullView release];
    [_artworkCache release];
    [super dealloc];
}

- (void)setupRemoteControlsIfAvailable {
    if (_remoteSetup) return;
    _remoteSetup = YES;
    Class rcCls = NSClassFromString(@"MPRemoteCommandCenter");
    if (!rcCls) return;
    MPRemoteCommandCenter *rcc = (MPRemoteCommandCenter *)[rcCls performSelector:@selector(sharedCommandCenter)];
    if (!rcc) return;
    [rcc.playCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
        (void)e;
        if (!self.isPlaying) [self togglePlayPause];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [rcc.pauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
        (void)e;
        if (self.isPlaying) [self togglePlayPause];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [rcc.togglePlayPauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
        (void)e;
        [self togglePlayPause];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [rcc.nextTrackCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
        (void)e;
        [self playNext];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
    [rcc.previousTrackCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
        (void)e;
        [self playPrevious];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
}

- (void)updateNowPlayingInfo {
    Class npCls = NSClassFromString(@"MPNowPlayingInfoCenter");
    if (!npCls) return;
    MPNowPlayingInfoCenter *center = (MPNowPlayingInfoCenter *)[npCls performSelector:@selector(defaultCenter)];
    if (!center) return;
    if (![self isActive]) {
        center.nowPlayingInfo = nil;
        return;
    }
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    NSString *tt = [self currentTitle];
    NSString *ar = [self currentArtist];
    if (tt.length) [info setObject:tt forKey:MPMediaItemPropertyTitle];
    if (ar.length) [info setObject:ar forKey:MPMediaItemPropertyArtist];
    NSTimeInterval dur = [self duration];
    if (dur > 0.1) [info setObject:[NSNumber numberWithDouble:dur] forKey:MPMediaItemPropertyPlaybackDuration];
    [info setObject:[NSNumber numberWithDouble:[self currentTime]] forKey:MPNowPlayingInfoPropertyElapsedPlaybackTime];
    [info setObject:[NSNumber numberWithFloat:(_isPlaying ? _rate : 0.0f)] forKey:MPNowPlayingInfoPropertyPlaybackRate];
    if (_currentArtwork) {
        Class artCls = NSClassFromString(@"MPMediaItemArtwork");
        if (artCls) {
            id mpArt = [[artCls alloc] initWithImage:_currentArtwork];
            if (mpArt) {
                [info setObject:mpArt forKey:MPMediaItemPropertyArtwork];
                [mpArt release];
            }
        }
    }
    center.nowPlayingInfo = info;
}

- (BOOL)isActive { return _isActive && _playlist.count > 0; }
- (BOOL)isPlaying { return _isPlaying; }
- (BOOL)isDownloading { return _isDownloading; }
- (float)downloadProgress { return _downloadProgress; }
- (NSArray *)playlist { return _playlist; }
- (NSUInteger)currentIndex { return _currentIndex; }
- (NSString *)playlistTitle { return _playlistTitle; }
- (UIImage *)currentArtwork { return _currentArtwork; }

- (UIImage *)cachedArtworkForTrack:(MGMessageItem *)track {
    if (!track || track.docId == 0) return nil;
    NSNumber *key = [NSNumber numberWithLongLong:track.docId];
    UIImage *cached = [_artworkCache objectForKey:key];
    if (cached) return cached;
    NSString *thumbPath = [[MGSession shared] cachedThumbPathForMessage:track];
    if (!thumbPath.length || ![[NSFileManager defaultManager] fileExistsAtPath:thumbPath]) {
        return nil; /* Avoid stripped gray placeholder hiding the vibrant blue play circle */
    }
    UIImage *thumb = [[MGSession shared] cachedThumbImageForMessage:track size:CGSizeMake(100.0f, 100.0f) hasCaption:NO];
    if (thumb) [_artworkCache setObject:thumb forKey:key];
    return thumb;
}

- (MGMessageItem *)currentTrack {
    if (_currentIndex < _playlist.count) return [_playlist objectAtIndex:_currentIndex];
    return nil;
}

- (NSString *)currentTitle {
    MGMessageItem *t = [self currentTrack];
    if (!t) return @"";
    NSString *tt = nil, *ar = nil;
    MGMusicExtractTitleAndArtist(t, &tt, &ar);
    return tt ? tt : @"";
}

- (NSString *)currentArtist {
    MGMessageItem *t = [self currentTrack];
    if (!t) return @"";
    NSString *tt = nil, *ar = nil;
    MGMusicExtractTitleAndArtist(t, &tt, &ar);
    return ar ? ar : @"";
}

- (NSTimeInterval)currentTime {
    if (!_player) return 0.0;
    Float64 sec = CMTimeGetSeconds(_player.currentTime);
    return (isnan(sec) || sec < 0.0) ? 0.0 : sec;
}

- (NSTimeInterval)duration {
    MGMessageItem *t = [self currentTrack];
    if (_player && _player.currentItem) {
        Float64 d = CMTimeGetSeconds(_player.currentItem.duration);
        if (!isnan(d) && !isinf(d) && d > 0.5) return d;
    }
    return (t && t.docDuration > 0) ? (NSTimeInterval)t.docDuration : 0.0;
}

- (float)progress {
    NSTimeInterval d = [self duration];
    if (d <= 0.1) return 0.0f;
    return (float)MIN(1.0, MAX(0.0, [self currentTime] / d));
}

- (void)playTracks:(NSArray *)tracks startIndex:(NSUInteger)index playlistTitle:(NSString *)title {
    if (!tracks.count) return;
    if (index >= tracks.count) index = 0;
    [_playlist release];
    _playlist = [tracks copy];
    _currentIndex = index;
    [_playlistTitle release];
    _playlistTitle = [title copy];
    _isActive = YES;
    [self loadAndPlayCurrent];
    [self presentFullPlayer];
}

- (void)jumpToIndex:(NSUInteger)idx {
    if (idx >= _playlist.count) return;
    _currentIndex = idx;
    [self loadAndPlayCurrent];
}

- (void)extractArtworkForTrack:(MGMessageItem *)track filePath:(NSString *)filePath {
    UIImage *thumb = nil;
    if (track.docId != 0) {
        thumb = [[MGSession shared] cachedThumbImageForMessage:track size:CGSizeMake(300.0f, 300.0f) hasCaption:NO];
    }
    if (thumb) {
        [_currentArtwork release];
        _currentArtwork = [thumb retain];
        [_artworkCache setObject:thumb forKey:[NSNumber numberWithLongLong:track.docId]];
        [_fullView reloadArtwork];
        [self updateNowPlayingInfo];
        [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerDidChangeNotification object:self];
    }
    if (!filePath.length) return;
    int64_t expectedDoc = track.docId;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:filePath] options:nil];
        UIImage *id3Art = nil;
        for (AVMetadataItem *item in asset.commonMetadata) {
            if ([item.commonKey isEqualToString:AVMetadataCommonKeyArtwork]) {
                NSData *imgData = nil;
                if ([item.value isKindOfClass:[NSData class]]) imgData = (NSData *)item.value;
                else if ([item.value isKindOfClass:[NSDictionary class]]) {
                    imgData = [(NSDictionary *)item.value objectForKey:@"data"];
                }
                if (imgData.length) {
                    id3Art = [UIImage imageWithData:imgData];
                    if (id3Art) break;
                }
            }
        }
        if (id3Art) {
            [id3Art retain];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (expectedDoc != 0) [_artworkCache setObject:id3Art forKey:[NSNumber numberWithLongLong:expectedDoc]];
                if ([self currentTrack].docId == expectedDoc) {
                    [_currentArtwork release];
                    _currentArtwork = id3Art;
                    [_fullView reloadArtwork];
                    [self updateNowPlayingInfo];
                    [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerDidChangeNotification object:self];
                } else {
                    [id3Art release];
                }
            });
        }
    });
}

- (void)loadAndPlayCurrent {
    MGMessageItem *track = [self currentTrack];
    if (!track) return;

    [_timer invalidate]; [_timer release]; _timer = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
    [_player pause];
    [_player release];
    _player = nil;
    _isPlaying = NO;
    _downloadProgress = 0.0f;
    [_currentArtwork release];
    _currentArtwork = nil;

    MGSession *sess = [MGSession shared];
    if ([sess isDocumentCachedForMessage:track]) {
        _isDownloading = NO;
        NSString *p = [sess cachedDocumentPathForMessage:track];
        [self startAVPlayerAtPath:p forTrack:track];
        return;
    }

    _isDownloading = YES;
    _loadingDocId = track.docId;
    [self extractArtworkForTrack:track filePath:nil];
    [_fullView refreshUI];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerDidChangeNotification object:self];

    int64_t expectedDoc = track.docId;
    MGMessageItem *tRet = [track retain];
    [sess downloadDocumentForMessage:track completionWithError:^(NSString *filePath, NSString *error) {
        (void)error;
        if (_loadingDocId == expectedDoc) {
            _isDownloading = NO;
            if (filePath.length && [self currentTrack].docId == expectedDoc) {
                [self startAVPlayerAtPath:filePath forTrack:tRet];
            } else {
                [_fullView refreshUI];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerDidChangeNotification object:self];
            }
        }
        [tRet release];
    }];
}

- (void)startAVPlayerAtPath:(NSString *)path forTrack:(MGMessageItem *)track {
    if (!path.length) return;
    AVAudioSession *as = [AVAudioSession sharedInstance];
    if ([as respondsToSelector:@selector(setCategory:error:)]) {
        [as setCategory:AVAudioSessionCategoryPlayback error:NULL];
        [as setActive:YES error:NULL];
    }
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:[NSURL fileURLWithPath:path]];
    _player = [[AVPlayer alloc] initWithPlayerItem:item];
    [_player play];
    if (fabsf(_rate - 1.0f) > 0.05f) _player.rate = _rate;
    _isPlaying = YES;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onTrackFinished:)
                                                 name:AVPlayerItemDidPlayToEndTimeNotification
                                               object:item];
    _timer = [[NSTimer scheduledTimerWithTimeInterval:0.20
                                               target:self
                                             selector:@selector(onTick)
                                             userInfo:nil
                                              repeats:YES] retain];
    [self extractArtworkForTrack:track filePath:path];
    [_fullView refreshUI];
    [self updateNowPlayingInfo];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerDidChangeNotification object:self];
}

- (void)onTick {
    [_fullView refreshProgress];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerProgressNotification object:self];
}

- (void)onTrackFinished:(NSNotification *)note {
    (void)note;
    if (_repeatMode == 2) {
        [_player seekToTime:kCMTimeZero];
        [_player play];
        if (fabsf(_rate - 1.0f) > 0.05f) _player.rate = _rate;
        return;
    }
    if (_currentIndex + 1 < _playlist.count || _repeatMode == 1 || _shuffle) {
        [self playNext];
    } else {
        _isPlaying = NO;
        [_player seekToTime:kCMTimeZero];
        [_fullView refreshUI];
        [self updateNowPlayingInfo];
        [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerDidChangeNotification object:self];
    }
}

- (void)togglePlayPause {
    if (!_isActive) return;
    if (!_player) {
        if (!_isDownloading) [self loadAndPlayCurrent];
        return;
    }
    if (_isPlaying) {
        [_player pause];
        _isPlaying = NO;
    } else {
        [_player play];
        if (fabsf(_rate - 1.0f) > 0.05f) _player.rate = _rate;
        _isPlaying = YES;
    }
    [_fullView refreshUI];
    [self updateNowPlayingInfo];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerDidChangeNotification object:self];
}

- (void)playNext {
    if (_playlist.count == 0) return;
    if (_shuffle && _playlist.count > 1) {
        NSUInteger nx = _currentIndex;
        while (nx == _currentIndex) nx = (NSUInteger)arc4random_uniform((uint32_t)_playlist.count);
        _currentIndex = nx;
    } else {
        _currentIndex = (_currentIndex + 1) % _playlist.count;
    }
    [self loadAndPlayCurrent];
}

- (void)playPrevious {
    if (_playlist.count == 0) return;
    if ([self currentTime] > 3.0 && _player) {
        [_player seekToTime:kCMTimeZero];
        [_fullView refreshProgress];
        [self updateNowPlayingInfo];
        [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerProgressNotification object:self];
        return;
    }
    if (_currentIndex == 0) _currentIndex = _playlist.count - 1;
    else _currentIndex--;
    [self loadAndPlayCurrent];
}

- (void)seekToFraction:(float)fraction {
    NSTimeInterval dur = [self duration];
    if (!_player || dur <= 0.1) return;
    if (fraction < 0.0f) fraction = 0.0f;
    if (fraction > 1.0f) fraction = 1.0f;
    [_player seekToTime:CMTimeMakeWithSeconds((double)fraction * dur, 600)];
    [_fullView refreshProgress];
    [self updateNowPlayingInfo];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerProgressNotification object:self];
}

- (void)seekByDelta:(NSTimeInterval)delta {
    NSTimeInterval dur = [self duration];
    if (!_player || dur <= 0.1) return;
    NSTimeInterval next = MAX(0.0, MIN(dur, [self currentTime] + delta));
    [_player seekToTime:CMTimeMakeWithSeconds(next, 600)];
    [_fullView refreshProgress];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerProgressNotification object:self];
}

- (void)setPlaybackRate:(float)rate {
    _rate = rate;
    if (_player && _isPlaying) _player.rate = rate;
    [_fullView refreshUI];
    [self updateNowPlayingInfo];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerDidChangeNotification object:self];
}

- (void)stop {
    [_timer invalidate]; [_timer release]; _timer = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
    [_player pause];
    [_player release]; _player = nil;
    _isActive = NO;
    _isPlaying = NO;
    _isDownloading = NO;
    _loadingDocId = 0;
    [_playlist release]; _playlist = nil;
    [_currentArtwork release]; _currentArtwork = nil;
    [self updateNowPlayingInfo];
    [self collapseToMiniPlayer];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGMusicPlayerDidChangeNotification object:self];
}

- (void)shareCurrentTrackFromView:(UIView *)v {
    MGMessageItem *t = [self currentTrack];
    if (!t) return;
    NSString *p = [[MGSession shared] cachedDocumentPathForMessage:t];
    if (!p.length || ![[NSFileManager defaultManager] fileExistsAtPath:p]) return;
    Class cls = NSClassFromString(@"UIActivityViewController");
    if (!cls) return;
    UIActivityViewController *vc = [[cls alloc] initWithActivityItems:[NSArray arrayWithObject:[NSURL fileURLWithPath:p]] applicationActivities:nil];
    UIViewController *root = [UIApplication sharedApplication].keyWindow.rootViewController;
    while (root.presentedViewController) root = root.presentedViewController;
    if ([vc respondsToSelector:@selector(popoverPresentationController)]) {
        id pop = [vc performSelector:@selector(popoverPresentationController)];
        if (pop) {
            [pop setValue:v forKey:@"sourceView"];
            [pop setValue:[NSValue valueWithCGRect:v.bounds] forKey:@"sourceRect"];
        }
    }
    [root presentViewController:vc animated:YES completion:nil];
    [vc release];
}

- (void)presentFullPlayer {
    if (![self isActive]) return;
    UIWindow *win = [UIApplication sharedApplication].keyWindow;
    if (!win) return;
    if (!_fullView) {
        _fullView = [[MGMusicFullPlayerView alloc] initWithFrame:win.bounds];
    } else {
        _fullView.frame = win.bounds;
    }
    [_fullView markNeedsScrollToCurrent];
    [_fullView refreshUI];
    if (_fullView.superview != win) {
        [win addSubview:_fullView];
        [_fullView animateIn];
    }
}

- (void)collapseToMiniPlayer {
    if (!_fullView || !_fullView.superview) return;
    MGMusicFullPlayerView *fv = _fullView;
    [fv animateOutWithCompletion:^{
        [fv removeFromSuperview];
    }];
}

@end

#pragma mark - Mini Player Page View (prev | current | next slot)

@interface MGMusicMiniPageView : UIView {
    UILabel *_titleLabel;
    UILabel *_artistLabel;
}
- (void)setTitle:(NSString *)title artist:(NSString *)artist titleColor:(UIColor *)tCol artistColor:(UIColor *)aCol;
@end

@implementation MGMusicMiniPageView

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = [MGPlatform systemFontOfSize:12.0f semibold:YES];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.backgroundColor = [UIColor clearColor];
        [self addSubview:_titleLabel];

        _artistLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _artistLabel.font = [MGPlatform systemFontOfSize:10.0f bold:NO];
        _artistLabel.textAlignment = NSTextAlignmentCenter;
        _artistLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _artistLabel.backgroundColor = [UIColor clearColor];
        [self addSubview:_artistLabel];
    }
    return self;
}

- (void)dealloc {
    [_titleLabel release];
    [_artistLabel release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    BOOL hasArtist = (_artistLabel.text.length > 0 && !_artistLabel.hidden);
    if (hasArtist) {
        _titleLabel.frame = CGRectMake(2.0f, 5.0f, MAX(10.0f, w - 4.0f), 15.0f);
        _artistLabel.frame = CGRectMake(2.0f, 21.0f, MAX(10.0f, w - 4.0f), 13.0f);
    } else {
        _titleLabel.frame = CGRectMake(2.0f, 12.0f, MAX(10.0f, w - 4.0f), 16.0f);
        _artistLabel.frame = CGRectZero;
    }
}

- (void)setTitle:(NSString *)title artist:(NSString *)artist titleColor:(UIColor *)tCol artistColor:(UIColor *)aCol {
    _titleLabel.text = title ? title : @"";
    _titleLabel.textColor = tCol;
    _artistLabel.text = artist ? artist : @"";
    _artistLabel.textColor = aCol;
    _artistLabel.hidden = (artist.length == 0);
    [self setNeedsLayout];
}

@end

#pragma mark - Mini Player Bar (MediaNavigationAccessoryHeaderNode / MediaPlaybackHeaderPanelComponent)

@interface MGMusicMiniBar () <UIScrollViewDelegate> {
    MGLiquidGlassView *_glass;
    UIButton *_playBtn;
    MGTelegramPlayPauseView *_playPauseIcon;
    UIScrollView *_pagerScroll;
    MGMusicMiniPageView *_prevPage;
    MGMusicMiniPageView *_currPage;
    MGMusicMiniPageView *_nextPage;
    UIButton *_rateBtn;
    UIButton *_closeBtn;
    UIView *_progressBg;
    UIView *_progressFg;
    BOOL _lastPaused;
    BOOL _hasInitPlay;
    BOOL _showsRateBtn;
    BOOL _ignoreScrollEvents;
    BOOL _embeddedInContainer;
}
@end

@implementation MGMusicMiniBar
@synthesize embeddedInContainer = _embeddedInContainer;

- (void)setEmbeddedInContainer:(BOOL)embeddedInContainer {
    if (_embeddedInContainer == embeddedInContainer) return;
    _embeddedInContainer = embeddedInContainer;
    [self setNeedsLayout];
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        _glass = [[MGLiquidGlassView alloc] initWithFrame:self.bounds];
        _glass.pillShape = YES;
        _glass.cornerRadius = 20.0f;
        _glass.contentView.clipsToBounds = YES;
        _glass.contentView.layer.cornerRadius = 20.0f;
        [self addSubview:_glass];

        _playBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [MGAnimation attachHighlightAlphaToButton:_playBtn];
        [_playBtn addTarget:self action:@selector(onPlay) forControlEvents:UIControlEventTouchUpInside];
        [_glass.contentView addSubview:_playBtn];

        _playPauseIcon = [[MGTelegramPlayPauseView alloc] initWithFrame:CGRectMake(6.0f, 6.0f, 28.0f, 28.0f)];
        [_playBtn addSubview:_playPauseIcon];

        _pagerScroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
        _pagerScroll.pagingEnabled = YES;
        _pagerScroll.showsHorizontalScrollIndicator = NO;
        _pagerScroll.showsVerticalScrollIndicator = NO;
        _pagerScroll.bounces = YES;
        _pagerScroll.delegate = self;
        _pagerScroll.backgroundColor = [UIColor clearColor];
        [MGPlatform disableAutomaticInsetsForScrollView:_pagerScroll inViewController:nil];
        [_glass.contentView addSubview:_pagerScroll];

        UITapGestureRecognizer *pagerTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onExpand)];
        [_pagerScroll addGestureRecognizer:pagerTap];
        [pagerTap release];

        _prevPage = [[MGMusicMiniPageView alloc] initWithFrame:CGRectZero];
        _currPage = [[MGMusicMiniPageView alloc] initWithFrame:CGRectZero];
        _nextPage = [[MGMusicMiniPageView alloc] initWithFrame:CGRectZero];
        [_pagerScroll addSubview:_prevPage];
        [_pagerScroll addSubview:_currPage];
        [_pagerScroll addSubview:_nextPage];

        _rateBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [MGAnimation attachHighlightAlphaToButton:_rateBtn];
        [_rateBtn addTarget:self action:@selector(onRateTap) forControlEvents:UIControlEventTouchUpInside];
        [_glass.contentView addSubview:_rateBtn];

        _closeBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        [MGAnimation attachHighlightAlphaToButton:_closeBtn];
        [_closeBtn addTarget:self action:@selector(onClose) forControlEvents:UIControlEventTouchUpInside];
        [_glass.contentView addSubview:_closeBtn];

        _progressBg = [[UIView alloc] initWithFrame:CGRectZero];
        _progressBg.userInteractionEnabled = NO;
        [_glass.contentView addSubview:_progressBg];

        _progressFg = [[UIView alloc] initWithFrame:CGRectZero];
        _progressFg.userInteractionEnabled = NO;
        [_progressBg addSubview:_progressFg];

        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshState) name:MGMusicPlayerDidChangeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshProgressOnly) name:MGMusicPlayerProgressNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshState) name:MGThemeDidChangeNotification object:nil];

        [self refreshState];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_glass release];
    [_playBtn release];
    [_playPauseIcon release];
    [_pagerScroll release];
    [_prevPage release];
    [_currPage release];
    [_nextPage release];
    [_rateBtn release];
    [_closeBtn release];
    [_progressBg release];
    [_progressFg release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (b.size.width <= 0.0f || b.size.height <= 0.0f) return;
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    CGFloat r = h * 0.5f;

    _glass.frame = b;
    _glass.pillShape = !_embeddedInContainer;
    _glass.cornerRadius = _embeddedInContainer ? 0.0f : r;
    _glass.showsShadow = !_embeddedInContainer;
    _glass.hidden = NO;
    /* When embedded inside the unified Folders+Music glass card, suppress nested glass chrome */
    if (_embeddedInContainer) {
        _glass.contentView.clipsToBounds = YES;
        _glass.contentView.layer.cornerRadius = 0.0f;
        for (UIView *sub in _glass.subviews) {
            if (sub != _glass.contentView) sub.hidden = YES;
        }
        _glass.layer.shadowOpacity = 0.0f;
        _glass.layer.borderWidth = 0.0f;
    } else {
        _glass.contentView.clipsToBounds = YES;
        _glass.contentView.layer.cornerRadius = r;
        for (UIView *sub in _glass.subviews) {
            if (sub != _glass.contentView && ![sub isKindOfClass:[UIImageView class]]) {
                sub.hidden = NO;
            }
        }
        [_glass applyTheme];
    }

    _playBtn.frame = CGRectMake(0.0f, 0.0f, 40.0f, h);
    _playPauseIcon.frame = CGRectMake(6.0f, floorf((h - 28.0f) * 0.5f), 28.0f, 28.0f);

    _closeBtn.frame = CGRectMake(w - 44.0f, 0.0f, 44.0f, h);
    _rateBtn.frame = CGRectMake(w - 44.0f - 30.0f, 0.0f, 30.0f, h);
    _rateBtn.hidden = !_showsRateBtn;

    CGFloat rightW = _showsRateBtn ? 74.0f : 44.0f;
    CGFloat tx = 44.0f;
    CGFloat tw = MAX(40.0f, w - tx - rightW);
    _pagerScroll.frame = CGRectMake(tx, 0.0f, tw, h);

    NSArray *list = [MGMusicPlayer shared].playlist;
    BOOL canPage = (list.count > 1);
    _pagerScroll.scrollEnabled = canPage;
    _ignoreScrollEvents = YES;
    if (canPage) {
        _pagerScroll.contentSize = CGSizeMake(tw * 3.0f, h);
        _prevPage.frame = CGRectMake(0.0f, 0.0f, tw, h);
        _currPage.frame = CGRectMake(tw, 0.0f, tw, h);
        _nextPage.frame = CGRectMake(tw * 2.0f, 0.0f, tw, h);
        _prevPage.hidden = NO;
        _nextPage.hidden = NO;
        if (!_pagerScroll.isDragging && !_pagerScroll.isDecelerating) {
            _pagerScroll.contentOffset = CGPointMake(tw, 0.0f);
        }
    } else {
        _pagerScroll.contentSize = CGSizeMake(tw, h);
        _currPage.frame = CGRectMake(0.0f, 0.0f, tw, h);
        _prevPage.hidden = YES;
        _nextPage.hidden = YES;
        _pagerScroll.contentOffset = CGPointZero;
    }
    _ignoreScrollEvents = NO;

    _progressBg.frame = CGRectMake(0.0f, h - 2.0f, w, 2.0f);
    [self refreshProgressOnly];
}

- (void)refreshState {
    MGMusicPlayer *mp = [MGMusicPlayer shared];
    self.hidden = ![mp isActive];
    if (self.hidden) return;

    MGTheme *th = [MGTheme current];
    [_glass applyTheme];

    _showsRateBtn = (mp.duration > 600.0 || fabsf(mp.rate - 1.0f) > 0.05f);

    NSArray *list = mp.playlist;
    NSUInteger idx = mp.currentIndex;
    NSString *curTitle = mp.currentTitle;
    NSString *curArtist = mp.currentArtist;
    [_currPage setTitle:curTitle artist:curArtist titleColor:th.primaryTextColor artistColor:th.secondaryTextColor];

    if (list.count > 1) {
        NSUInteger prevIdx = (idx == 0) ? (list.count - 1) : (idx - 1);
        NSUInteger nextIdx = (idx + 1) % list.count;
        NSString *pt = nil, *pa = nil, *nt = nil, *na = nil;
        MGMusicExtractTitleAndArtist([list objectAtIndex:prevIdx], &pt, &pa);
        MGMusicExtractTitleAndArtist([list objectAtIndex:nextIdx], &nt, &na);
        [_prevPage setTitle:pt artist:pa titleColor:th.primaryTextColor artistColor:th.secondaryTextColor];
        [_nextPage setTitle:nt artist:na titleColor:th.primaryTextColor artistColor:th.secondaryTextColor];
    }

    _playPauseIcon.tintColorOverride = th.primaryTextColor;
    BOOL paused = !mp.isPlaying;
    BOOL anim = _hasInitPlay && (_lastPaused != paused);
    _lastPaused = paused;
    _hasInitPlay = YES;
    [_playPauseIcon setShowingPause:!paused animated:anim];

    [_rateBtn setImage:MGTelegramRateIconImage(MGTelegramFormatRateBadge(mp.rate), NO, th.primaryTextColor) forState:UIControlStateNormal];
    [_closeBtn setImage:MGTelegramCloseCrossImage(12.0f, th.primaryTextColor) forState:UIControlStateNormal];

    _progressBg.backgroundColor = [th.secondaryTextColor colorWithAlphaComponent:0.15f];
    _progressFg.backgroundColor = th.primaryTextColor;
    [self setNeedsLayout];
    [self refreshProgressOnly];
}

- (void)refreshProgressOnly {
    MGMusicPlayer *mp = [MGMusicPlayer shared];
    CGFloat bw = _progressBg.bounds.size.width;
    if (bw <= 0.0f) return;
    CGFloat progW = floorf(bw * MIN(1.0f, MAX(0.0f, mp.progress)));
    _progressFg.frame = CGRectMake(0.0f, 0.0f, progW, 2.0f);
}

#pragma mark - Pager Scroll Delegate (Swipe left/right switches track)

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (_ignoreScrollEvents || scrollView != _pagerScroll) return;
    CGFloat tw = scrollView.bounds.size.width;
    if (tw <= 0.0f) return;
    CGFloat dist = fabsf((float)(scrollView.contentOffset.x - tw));
    CGFloat fade = MAX(0.0f, 1.0f - dist / (tw * 0.4f));
    _rateBtn.alpha = _showsRateBtn ? fade : 0.0f;
}

- (void)finishPagerSwipeIfNeeded:(UIScrollView *)scrollView {
    if (_ignoreScrollEvents || scrollView != _pagerScroll) return;
    CGFloat tw = scrollView.bounds.size.width;
    if (tw <= 0.0f || [MGMusicPlayer shared].playlist.count <= 1) return;
    CGFloat ox = scrollView.contentOffset.x;
    if (ox < tw * 0.5f) {
        [MGPlatform triggerSelectionHaptic];
        [[MGMusicPlayer shared] playPrevious];
    } else if (ox > tw * 1.5f) {
        [MGPlatform triggerSelectionHaptic];
        [[MGMusicPlayer shared] playNext];
    }
    _ignoreScrollEvents = YES;
    scrollView.contentOffset = CGPointMake(tw, 0.0f);
    _ignoreScrollEvents = NO;
    _rateBtn.alpha = _showsRateBtn ? 1.0f : 0.0f;
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    [self finishPagerSwipeIfNeeded:scrollView];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (!decelerate) {
        [self finishPagerSwipeIfNeeded:scrollView];
    }
}

- (void)onExpand { [MGPlatform triggerSelectionHaptic]; [[MGMusicPlayer shared] presentFullPlayer]; }
- (void)onPlay { [MGPlatform triggerSelectionHaptic]; [[MGMusicPlayer shared] togglePlayPause]; }
- (void)onClose { [MGPlatform triggerSelectionHaptic]; [[MGMusicPlayer shared] stop]; }

- (void)onRateTap {
    [MGPlatform triggerSelectionHaptic];
    MGMusicPlayer *mp = [MGMusicPlayer shared];
    float next = 1.0f;
    if (mp.rate < 0.9f) next = 1.0f;
    else if (mp.rate < 1.35f) next = 1.5f;
    else if (mp.rate < 1.85f) next = 2.0f;
    else next = 1.0f;
    [mp setPlaybackRate:next];
}

@end
