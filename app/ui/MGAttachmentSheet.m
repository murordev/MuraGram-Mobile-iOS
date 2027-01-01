#import "MGAttachmentSheet.h"
#import "MGAnimation.h"
#import "MGAvatarView.h"
#import "MGIconCatalog.h"
#import "MGLiquidGlassView.h"
#import "MGLottieView.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGTheme.h"
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <math.h>
#include <objc/message.h>

static BOOL MGAttachIsRu(void) {
    return [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
}

static NSString *MGFormatMediaDuration(double secs) {
    if (secs < 0.0) secs = 0.0;
    int total = (int)floor(secs + 0.5);
    int h = total / 3600;
    int m = (total % 3600) / 60;
    int s = total % 60;
    if (h > 0) return [NSString stringWithFormat:@"%d:%02d:%02d", h, m, s];
    return [NSString stringWithFormat:@"%d:%02d", m, s];
}

static NSString *MGFormatFileSize(unsigned long long bytes) {
    if (bytes < 1024ULL) return [NSString stringWithFormat:@"%llu B", bytes];
    if (bytes < 1024ULL * 1024ULL) return [NSString stringWithFormat:@"%.1f KB", (double)bytes / 1024.0];
    if (bytes < 1024ULL * 1024ULL * 1024ULL) return [NSString stringWithFormat:@"%.1f MB", (double)bytes / (1024.0 * 1024.0)];
    return [NSString stringWithFormat:@"%.2f GB", (double)bytes / (1024.0 * 1024.0 * 1024.0)];
}

static UIColor *MGAttachFileBadgeColor(NSString *ext) {
    NSString *e = [ext lowercaseString];
    if ([e isEqualToString:@"pdf"]) return [UIColor colorWithRed:0.90f green:0.28f blue:0.25f alpha:1.0f];
    if ([e isEqualToString:@"doc"] || [e isEqualToString:@"docx"] || [e isEqualToString:@"rtf"] || [e isEqualToString:@"txt"])
        return [UIColor colorWithRed:0.19f green:0.49f blue:0.90f alpha:1.0f];
    if ([e isEqualToString:@"xls"] || [e isEqualToString:@"xlsx"] || [e isEqualToString:@"csv"])
        return [UIColor colorWithRed:0.19f green:0.68f blue:0.36f alpha:1.0f];
    if ([e isEqualToString:@"zip"] || [e isEqualToString:@"rar"] || [e isEqualToString:@"7z"] || [e isEqualToString:@"tar"])
        return [UIColor colorWithRed:0.56f green:0.36f blue:0.88f alpha:1.0f];
    if ([e isEqualToString:@"mp3"] || [e isEqualToString:@"m4a"] || [e isEqualToString:@"wav"] || [e isEqualToString:@"ogg"] || [e isEqualToString:@"flac"])
        return [UIColor colorWithRed:0.95f green:0.45f blue:0.15f alpha:1.0f];
    if ([e isEqualToString:@"mp4"] || [e isEqualToString:@"mov"] || [e isEqualToString:@"m4v"] || [e isEqualToString:@"mkv"])
        return [UIColor colorWithRed:0.24f green:0.56f blue:0.96f alpha:1.0f];
    return [UIColor colorWithRed:0.42f green:0.47f blue:0.56f alpha:1.0f];
}

static BOOL MGEnsurePhotosFrameworkLoaded(void) {
    static BOOL sTried = NO;
    static BOOL sAvail = NO;
    if (!sTried) {
        sTried = YES;
        if ([MGPlatform isAtLeastIOS:8 minor:0]) {
            dlopen("/System/Library/Frameworks/Photos.framework/Photos", RTLD_LAZY);
            sAvail = (NSClassFromString(@"PHPhotoLibrary") != nil &&
                      NSClassFromString(@"PHAsset") != nil &&
                      NSClassFromString(@"PHImageManager") != nil &&
                      NSClassFromString(@"PHFetchOptions") != nil &&
                      NSClassFromString(@"PHImageRequestOptions") != nil);
        }
    }
    return sAvail;
}

static BOOL MGEnsureAssetsLibraryLoaded(void) {
    static BOOL sTried = NO;
    static BOOL sAvail = NO;
    if (!sTried) {
        sTried = YES;
        dlopen("/System/Library/Frameworks/AssetsLibrary.framework/AssetsLibrary", RTLD_LAZY);
        sAvail = (NSClassFromString(@"ALAssetsLibrary") != nil);
    }
    return sAvail;
}

static UIImage *MGAttachDownscaleImage(UIImage *src, CGFloat maxDim) {
    if (!src) return nil;
    CGSize sz = src.size;
    if (sz.width <= 0.0f || sz.height <= 0.0f) return src;
    if (sz.width <= maxDim && sz.height <= maxDim) return src;
    CGFloat scale = maxDim / MAX(sz.width, sz.height);
    CGSize target = CGSizeMake(floorf((float)(sz.width * scale)), floorf((float)(sz.height * scale)));
    if (target.width < 1.0f || target.height < 1.0f) return src;
    UIGraphicsBeginImageContextWithOptions(target, YES, 1.0f);
    [src drawInRect:CGRectMake(0.0f, 0.0f, target.width, target.height)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out ? out : src;
}

#pragma mark - Check Badge (Telegram InteractiveCheckNode style)

@interface MGAttachCheckView : UIView {
    UIView *_circle;
    UILabel *_numLabel;
    NSInteger _orderIndex;
}
- (void)setOrderIndex:(NSInteger)index animated:(BOOL)animated;
@end

@implementation MGAttachCheckView

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _orderIndex = 0;
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];

        _circle = [[UIView alloc] initWithFrame:CGRectZero];
        _circle.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.22f];
        _circle.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.95f].CGColor;
        _circle.layer.borderWidth = 1.6f;
        _circle.layer.shadowColor = [UIColor blackColor].CGColor;
        _circle.layer.shadowOpacity = 0.25f;
        _circle.layer.shadowRadius = 2.0f;
        _circle.layer.shadowOffset = CGSizeMake(0.0f, 1.0f);
        [self addSubview:_circle];

        _numLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _numLabel.backgroundColor = [UIColor clearColor];
        _numLabel.textColor = [UIColor whiteColor];
        _numLabel.textAlignment = NSTextAlignmentCenter;
        _numLabel.font = [MGPlatform systemFontOfSize:13.0f bold:YES];
        _numLabel.hidden = YES;
        [_circle addSubview:_numLabel];
    }
    return self;
}

- (void)dealloc {
    [_circle release];
    [_numLabel release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat d = 24.0f;
    CGFloat x = floorf((self.bounds.size.width - d) * 0.5f);
    CGFloat y = floorf((self.bounds.size.height - d) * 0.5f);
    _circle.frame = CGRectMake(x, y, d, d);
    _circle.layer.cornerRadius = d * 0.5f;
    _numLabel.frame = _circle.bounds;
}

- (void)setOrderIndex:(NSInteger)index animated:(BOOL)animated {
    BOOL wasSelected = (_orderIndex > 0);
    BOOL isSelected = (index > 0);
    _orderIndex = index;

    if (isSelected) {
        _circle.backgroundColor = [MGTheme current].accentColor;
        _circle.layer.borderColor = [UIColor whiteColor].CGColor;
        _circle.layer.borderWidth = 1.5f;
        _numLabel.text = [NSString stringWithFormat:@"%ld", (long)index];
        _numLabel.hidden = NO;
    } else {
        _circle.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.22f];
        _circle.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.95f].CGColor;
        _circle.layer.borderWidth = 1.6f;
        _numLabel.hidden = YES;
    }

    if (animated && (wasSelected != isSelected || isSelected)) {
        [MGAnimation bounceView:_circle scale:(isSelected ? 1.18f : 0.88f) duration:0.22];
    }
}

@end

#pragma mark - Media Grid Row Cell (3 tiles per row for UITableView recycling)

@protocol MGAttachMediaRowDelegate <NSObject>
- (void)attachMediaRowDidTapCamera;
- (void)attachMediaRowDidTapAssetAtIndex:(NSUInteger)assetIdx;
- (void)attachMediaRowDidToggleAssetAtIndex:(NSUInteger)assetIdx;
@end

@interface MGAttachMediaTile : UIView {
    UIImageView *_imageView;
    UIView *_cameraBg;
    UIImageView *_cameraIcon;
    UILabel *_cameraLabel;
    UIView *_videoBadge;
    UIImageView *_videoIcon;
    UILabel *_videoDuration;
    UIView *_dimOverlay;
    MGAttachCheckView *_checkView;
    UIButton *_bodyBtn;
    UIButton *_checkBtn;
}
@property (nonatomic, assign) id<MGAttachMediaRowDelegate> delegate;
@property (nonatomic, assign) NSUInteger assetIndex;
@property (nonatomic, assign) BOOL isCameraTile;
@property (nonatomic, assign) int32_t requestId;
@property (nonatomic, assign) NSUInteger generation;
@property (nonatomic, retain) UIImageView *imageView;
@end

@implementation MGAttachMediaTile
@synthesize delegate = _delegate;
@synthesize assetIndex = _assetIndex;
@synthesize isCameraTile = _isCameraTile;
@synthesize requestId = _requestId;
@synthesize generation = _generation;
@synthesize imageView = _imageView;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.clipsToBounds = YES;
        self.backgroundColor = [UIColor colorWithWhite:0.5f alpha:0.15f];

        _imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _imageView.contentMode = UIViewContentModeScaleAspectFill;
        _imageView.clipsToBounds = YES;
        [self addSubview:_imageView];

        _dimOverlay = [[UIView alloc] initWithFrame:CGRectZero];
        _dimOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.24f];
        _dimOverlay.userInteractionEnabled = NO;
        _dimOverlay.hidden = YES;
        [self addSubview:_dimOverlay];

        _cameraBg = [[UIView alloc] initWithFrame:CGRectZero];
        _cameraBg.backgroundColor = [UIColor colorWithRed:0.11f green:0.12f blue:0.14f alpha:1.0f];
        _cameraBg.userInteractionEnabled = NO;
        _cameraBg.hidden = YES;
        [self addSubview:_cameraBg];

        _cameraIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
        _cameraIcon.contentMode = UIViewContentModeCenter;
        _cameraIcon.userInteractionEnabled = NO;
        [MGIconCatalog applyIcon:MGIconAttachCamera size:34.0f color:[UIColor whiteColor] toImageView:_cameraIcon];
        [_cameraBg addSubview:_cameraIcon];

        _cameraLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _cameraLabel.backgroundColor = [UIColor clearColor];
        _cameraLabel.textColor = [UIColor colorWithWhite:1.0f alpha:0.86f];
        _cameraLabel.textAlignment = NSTextAlignmentCenter;
        _cameraLabel.font = [MGPlatform systemFontOfSize:11.0f semibold:YES];
        _cameraLabel.text = MGAttachIsRu() ? @"Камера" : @"Camera";
        _cameraLabel.userInteractionEnabled = NO;
        [_cameraBg addSubview:_cameraLabel];

        _videoBadge = [[UIView alloc] initWithFrame:CGRectZero];
        _videoBadge.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.55f];
        _videoBadge.layer.cornerRadius = 9.0f;
        _videoBadge.layer.masksToBounds = YES;
        _videoBadge.userInteractionEnabled = NO;
        _videoBadge.hidden = YES;
        [self addSubview:_videoBadge];

        _videoIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
        _videoIcon.contentMode = UIViewContentModeScaleAspectFit;
        [MGIconCatalog applyIcon:MGIconPlay size:10.0f color:[UIColor whiteColor] toImageView:_videoIcon];
        [_videoBadge addSubview:_videoIcon];

        _videoDuration = [[UILabel alloc] initWithFrame:CGRectZero];
        _videoDuration.backgroundColor = [UIColor clearColor];
        _videoDuration.textColor = [UIColor whiteColor];
        _videoDuration.font = [MGPlatform systemFontOfSize:11.0f semibold:YES];
        [_videoBadge addSubview:_videoDuration];

        _bodyBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _bodyBtn.backgroundColor = [UIColor clearColor];
        [_bodyBtn addTarget:self action:@selector(onBodyTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_bodyBtn];

        _checkView = [[MGAttachCheckView alloc] initWithFrame:CGRectZero];
        [self addSubview:_checkView];

        _checkBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _checkBtn.backgroundColor = [UIColor clearColor];
        [_checkBtn addTarget:self action:@selector(onCheckTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_checkBtn];
    }
    return self;
}

- (void)dealloc {
    [_imageView release];
    [_cameraBg release];
    [_cameraIcon release];
    [_cameraLabel release];
    [_videoBadge release];
    [_videoIcon release];
    [_videoDuration release];
    [_dimOverlay release];
    [_checkView release];
    [_bodyBtn release];
    [_checkBtn release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _imageView.frame = b;
    _dimOverlay.frame = b;
    _cameraBg.frame = b;
    _bodyBtn.frame = b;

    CGFloat iconSz = 38.0f;
    CGFloat totalCamH = iconSz + 16.0f;
    CGFloat camY = floorf((b.size.height - totalCamH) * 0.5f);
    _cameraIcon.frame = CGRectMake(floorf((b.size.width - iconSz) * 0.5f), camY, iconSz, iconSz);
    _cameraLabel.frame = CGRectMake(4.0f, camY + iconSz - 2.0f, b.size.width - 8.0f, 16.0f);

    CGFloat checkHit = 36.0f;
    _checkView.frame = CGRectMake(b.size.width - 31.0f, 3.0f, 28.0f, 28.0f);
    _checkBtn.frame = CGRectMake(b.size.width - checkHit, 0.0f, checkHit, checkHit);

    if (!_videoBadge.hidden) {
        CGSize dsz = [_videoDuration.text sizeWithFont:_videoDuration.font];
        CGFloat bw = ceilf(dsz.width) + 22.0f;
        CGFloat bh = 18.0f;
        _videoBadge.frame = CGRectMake(b.size.width - bw - 5.0f, b.size.height - bh - 5.0f, bw, bh);
        _videoIcon.frame = CGRectMake(5.0f, 4.0f, 10.0f, 10.0f);
        _videoDuration.frame = CGRectMake(17.0f, 0.0f, ceilf(dsz.width) + 2.0f, bh);
    }
}

- (void)configureCameraMode:(BOOL)camera isVideo:(BOOL)isVideo duration:(double)dur orderIndex:(NSInteger)order animated:(BOOL)animated {
    _isCameraTile = camera;
    _cameraBg.hidden = !camera;
    _imageView.hidden = camera;
    _checkView.hidden = camera;
    _checkBtn.hidden = camera;
    if (camera) {
        _videoBadge.hidden = YES;
        _dimOverlay.hidden = YES;
        _imageView.image = nil;
        return;
    }
    _videoBadge.hidden = !isVideo;
    if (isVideo) {
        _videoDuration.text = MGFormatMediaDuration(dur);
    }
    _dimOverlay.hidden = (order <= 0);
    [_checkView setOrderIndex:order animated:animated];
    [self setNeedsLayout];
}

- (void)onBodyTap {
    if (_isCameraTile) {
        if ([_delegate respondsToSelector:@selector(attachMediaRowDidTapCamera)]) {
            [_delegate attachMediaRowDidTapCamera];
        }
    } else {
        if ([_delegate respondsToSelector:@selector(attachMediaRowDidTapAssetAtIndex:)]) {
            [_delegate attachMediaRowDidTapAssetAtIndex:_assetIndex];
        }
    }
}

- (void)onCheckTap {
    if (!_isCameraTile && [_delegate respondsToSelector:@selector(attachMediaRowDidToggleAssetAtIndex:)]) {
        [_delegate attachMediaRowDidToggleAssetAtIndex:_assetIndex];
    }
}

@end

@interface MGAttachMediaRowCell : UITableViewCell {
    NSMutableArray *_tiles;
}
@property (nonatomic, retain) NSArray *tiles;
@end

@implementation MGAttachMediaRowCell
@synthesize tiles = _tiles;

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        _tiles = [[NSMutableArray alloc] initWithCapacity:3];
        for (int i = 0; i < 3; ++i) {
            MGAttachMediaTile *t = [[MGAttachMediaTile alloc] initWithFrame:CGRectZero];
            [self.contentView addSubview:t];
            [_tiles addObject:t];
            [t release];
        }
    }
    return self;
}

- (void)dealloc {
    [_tiles release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat gap = 2.0f;
    CGFloat tileW = floorf((b.size.width - gap * 2.0f) / 3.0f);
    CGFloat tileH = MAX(1.0f, b.size.height - gap);
    for (int i = 0; i < 3; ++i) {
        MGAttachMediaTile *t = [_tiles objectAtIndex:(NSUInteger)i];
        CGFloat x = (CGFloat)i * (tileW + gap);
        CGFloat w = (i == 2) ? (b.size.width - x) : tileW;
        t.frame = CGRectMake(x, 0.0f, w, tileH);
    }
}

@end

#pragma mark - Tab Item Button (Telegram AttachmentPanel tab with real TGS animation)

@interface MGAttachTabItem : UIButton {
    MGLottieView *_lottie;
    UIImageView *_fallbackIcon;
    UILabel *_titleLabel;
    BOOL _hasLottie;
    BOOL _selectedState;
}
@property (nonatomic, assign) MGAttachmentTab tab;
- (id)initWithTab:(MGAttachmentTab)tab tgsName:(NSString *)tgsName fallbackIcon:(MGIconKind)fallback title:(NSString *)title;
- (void)setTabSelected:(BOOL)selected animated:(BOOL)animated;
- (void)applyTheme;
@end

@implementation MGAttachTabItem
@synthesize tab = _tab;

- (id)initWithTab:(MGAttachmentTab)tab tgsName:(NSString *)tgsName fallbackIcon:(MGIconKind)fallback title:(NSString *)title {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _tab = tab;
        self.backgroundColor = [UIColor clearColor];

        _lottie = [[MGLottieView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 30.0f, 30.0f)];
        _lottie.userInteractionEnabled = NO;
        _lottie.loopCount = 1;
        _hasLottie = [_lottie loadBundledTGSNamed:tgsName];
        if (_hasLottie) {
            [self addSubview:_lottie];
        } else {
            _fallbackIcon = [[UIImageView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 28.0f, 28.0f)];
            _fallbackIcon.contentMode = UIViewContentModeCenter;
            _fallbackIcon.userInteractionEnabled = NO;
            [MGIconCatalog applyIcon:fallback size:24.0f color:[MGTheme current].secondaryTextColor toImageView:_fallbackIcon];
            [self addSubview:_fallbackIcon];
        }

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.text = title;
        _titleLabel.font = [MGPlatform systemFontOfSize:10.0f semibold:NO];
        _titleLabel.userInteractionEnabled = NO;
        [self addSubview:_titleLabel];

        [self applyTheme];
    }
    return self;
}

- (void)dealloc {
    [_lottie release];
    [_fallbackIcon release];
    [_titleLabel release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    CGFloat iconSz = (_tab == MGAttachmentTabContact) ? 44.0f : 28.0f;
    CGFloat iconY = floorf(7.0f + (30.0f - iconSz) * 0.5f);
    CGRect iconFrame = CGRectMake(floorf((b.size.width - iconSz) * 0.5f), iconY, iconSz, iconSz);
    if (_hasLottie) {
        _lottie.frame = iconFrame;
        if (_lottie.layer.contents == nil) {
            [_lottie renderFrameAtIndex:0];
        }
    } else if (_fallbackIcon) {
        _fallbackIcon.frame = iconFrame;
    }
    _titleLabel.frame = CGRectMake(2.0f, 39.0f, b.size.width - 4.0f, 14.0f);
}

- (void)applyTheme {
    MGTheme *th = [MGTheme current];
    UIColor *tint = _selectedState ? th.accentColor : th.secondaryTextColor;
    _titleLabel.textColor = tint;
    _titleLabel.font = [MGPlatform systemFontOfSize:10.0f semibold:_selectedState];
    if (_hasLottie) {
        _lottie.tintColorOverride = tint;
    } else if (_fallbackIcon) {
        MGIconKind k = MGIconAttachPhoto;
        if (_tab == MGAttachmentTabFile) k = MGIconAttachFile;
        else if (_tab == MGAttachmentTabContact) k = MGIconAttachContact;
        [MGIconCatalog applyIcon:k size:24.0f color:tint toImageView:_fallbackIcon];
    }
}

- (void)setTabSelected:(BOOL)selected animated:(BOOL)animated {
    BOOL changed = (_selectedState != selected);
    _selectedState = selected;
    [self applyTheme];
    if (selected && (changed || animated) && _hasLottie) {
        [_lottie stop];
        [_lottie playFromFrame:0 toFrame:34 duration:0.55];
    }
    if (animated && selected) {
        UIView *target = _hasLottie ? (UIView *)_lottie : (UIView *)_fallbackIcon;
        [MGAnimation bounceView:target scale:1.10f duration:0.24];
    }
}

@end

#pragma mark - Attachment Asset Wrapper (PHAsset or ALAsset)

@interface MGAttachAssetItem : NSObject
@property (nonatomic, retain) id rawAsset; /* PHAsset or ALAsset */
@property (nonatomic, assign) BOOL isPHAsset;
@property (nonatomic, assign) BOOL isVideo;
@property (nonatomic, assign) double duration;
@property (nonatomic, copy) NSString *identifier;
@end

@implementation MGAttachAssetItem
@synthesize rawAsset = _rawAsset, isPHAsset = _isPHAsset, isVideo = _isVideo, duration = _duration, identifier = _identifier;
- (void)dealloc {
    [_rawAsset release];
    [_identifier release];
    [super dealloc];
}
@end

#pragma mark - Main Sheet (Telegram AttachmentController + AttachmentPanel + MediaPickerScreen)

@interface MGAttachmentSheet () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UIGestureRecognizerDelegate, MGAttachMediaRowDelegate> {
    UIView *_dimView;
    UIView *_sheetContainer;
    UIView *_grabber;
    UIView *_headerView;
    UIButton *_closeBtn;
    UILabel *_titleLabel;
    UIButton *_rightHeaderBtn;
    UIView *_headerSep;

    UITableView *_galleryTable;
    UITableView *_filesTable;
    UITableView *_contactsTable;

    UIView *_galleryEmptyView;
    UILabel *_galleryEmptyTitle;
    UILabel *_galleryEmptyDesc;
    UIButton *_galleryEmptyBtn;

    UIView *_contactsSearchWrap;
    UITextField *_contactsSearchField;
    UIActivityIndicatorView *_contactsSpinner;

    /* Floating glass bottom tab pill (AttachmentPanel.swift) */
    UIView *_tabGlass;
    UIView *_tabGlassBgTint;
    UIView *_tabLensPill;
    NSMutableArray *_tabItems;

    /* Floating caption + send bar (AttachmentPanel selecting state) */
    UIView *_captionGlass;
    UIView *_captionGlassBgTint;
    UITextField *_captionField;
    UIButton *_captionSendBtn;
    UIView *_captionCountBadge;
    UILabel *_captionCountLabel;

    MGAttachmentTab _activeTab;
    BOOL _hasCamera;
    BOOL _expanded;
    BOOL _dismissing;
    BOOL _loadingAssets;
    BOOL _sendingSelection;
    BOOL _libraryDenied;

    CGFloat _keyboardHeight;
    CGFloat _panStartY;
    CGFloat _panStartSheetY;
    BOOL _panActive;

    NSMutableArray *_assets;          /* MGAttachAssetItem */
    NSMutableArray *_selectedIds;     /* NSString identifier order */
    NSMutableDictionary *_selectedMap;/* identifier -> MGAttachAssetItem */
    id _phImageManager;
    id _alLibrary;
    NSCache *_thumbCache;

    NSMutableArray *_localFiles;      /* NSString full paths */
    NSMutableArray *_allContacts;     /* MGDialogItem */
    NSMutableArray *_filteredContacts;/* MGDialogItem */

    void (^_legacyCompletion)(MGAttachmentOption);
}
@end

@implementation MGAttachmentSheet

@synthesize onPickImage = _onPickImage;
@synthesize onPickVideoPath = _onPickVideoPath;
@synthesize onPickFilePath = _onPickFilePath;
@synthesize onPickSystemFiles = _onPickSystemFiles;
@synthesize onPickRawMedia = _onPickRawMedia;
@synthesize onPickCamera = _onPickCamera;
@synthesize onPickSystemLibrary = _onPickSystemLibrary;
@synthesize onPickContact = _onPickContact;

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_dimView release];
    [_sheetContainer release];
    [_grabber release];
    [_headerView release];
    [_closeBtn release];
    [_titleLabel release];
    [_rightHeaderBtn release];
    [_headerSep release];
    [_galleryTable release];
    [_filesTable release];
    [_contactsTable release];
    [_galleryEmptyView release];
    [_galleryEmptyTitle release];
    [_galleryEmptyDesc release];
    [_galleryEmptyBtn release];
    [_contactsSearchWrap release];
    [_contactsSearchField release];
    [_contactsSpinner release];
    [_tabGlass release];
    [_tabGlassBgTint release];
    [_tabLensPill release];
    [_tabItems release];
    [_captionGlass release];
    [_captionGlassBgTint release];
    [_captionField release];
    [_captionSendBtn release];
    [_captionCountBadge release];
    [_captionCountLabel release];
    [_assets release];
    [_selectedIds release];
    [_selectedMap release];
    [_phImageManager release];
    [_alLibrary release];
    [_thumbCache release];
    [_localFiles release];
    [_allContacts release];
    [_filteredContacts release];
    [_onPickImage release];
    [_onPickVideoPath release];
    [_onPickFilePath release];
    [_onPickSystemFiles release];
    [_onPickRawMedia release];
    [_onPickCamera release];
    [_onPickSystemLibrary release];
    [_onPickContact release];
    [_legacyCompletion release];
    [super dealloc];
}

- (id)initWithHasCamera:(BOOL)hasCamera contacts:(NSArray *)contacts {
    self = [super initWithFrame:[UIScreen mainScreen].bounds];
    if (self) {
        _hasCamera = hasCamera;
        _activeTab = MGAttachmentTabGallery;
        _assets = [[NSMutableArray alloc] init];
        _selectedIds = [[NSMutableArray alloc] init];
        _selectedMap = [[NSMutableDictionary alloc] init];
        _localFiles = [[NSMutableArray alloc] init];
        _allContacts = [[NSMutableArray alloc] init];
        _filteredContacts = [[NSMutableArray alloc] init];
        _thumbCache = [[NSCache alloc] init];
        [_thumbCache setCountLimit:([MGPlatform deviceTier] == MG_TIER_LOW ? 48 : 120)];

        if (contacts.count > 0) {
            [_allContacts addObjectsFromArray:contacts];
            [_filteredContacts addObjectsFromArray:contacts];
        } else {
            NSArray *cached = [[MGSession shared] cachedContacts];
            if (cached.count > 0) {
                [_allContacts addObjectsFromArray:cached];
                [_filteredContacts addObjectsFromArray:cached];
            }
        }

        [self buildUI];
        [self loadLocalFiles];
        [self loadPhotoLibraryAssets];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onKeyboardWillChange:)
                                                     name:UIKeyboardWillChangeFrameNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onKeyboardWillHide:)
                                                     name:UIKeyboardWillHideNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onMemoryWarning)
                                                     name:UIApplicationDidReceiveMemoryWarningNotification
                                                   object:nil];
    }
    return self;
}

- (void)onMemoryWarning {
    [_thumbCache removeAllObjects];
}

- (void)buildUI {
    MGTheme *th = [MGTheme current];
    BOOL ru = MGAttachIsRu();

    self.backgroundColor = [UIColor clearColor];
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    _dimView = [[UIView alloc] initWithFrame:self.bounds];
    _dimView.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.42f];
    _dimView.alpha = 0.0f;
    UITapGestureRecognizer *dimTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onDimTap)];
    [_dimView addGestureRecognizer:dimTap];
    [dimTap release];
    [self addSubview:_dimView];

    /* Sheet container matching Telegram AttachmentContainer */
    _sheetContainer = [[UIView alloc] initWithFrame:CGRectZero];
    _sheetContainer.backgroundColor = th.isDark
        ? [UIColor colorWithRed:0.11f green:0.11f blue:0.12f alpha:1.0f]
        : [UIColor colorWithRed:0.95f green:0.95f blue:0.97f alpha:1.0f];
    _sheetContainer.layer.cornerRadius = 22.0f;
    _sheetContainer.layer.masksToBounds = YES;
    _sheetContainer.layer.borderWidth = th.isDark ? 0.5f : 0.0f;
    _sheetContainer.layer.borderColor = th.isDark ? [UIColor colorWithWhite:1.0f alpha:0.12f].CGColor : NULL;
    [self addSubview:_sheetContainer];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onSheetPan:)];
    pan.delegate = self;
    [_sheetContainer addGestureRecognizer:pan];
    [pan release];

    /* Header */
    _headerView = [[UIView alloc] initWithFrame:CGRectZero];
    _headerView.backgroundColor = th.isDark
        ? [UIColor colorWithRed:0.11f green:0.11f blue:0.12f alpha:0.96f]
        : [UIColor colorWithRed:0.97f green:0.97f blue:0.98f alpha:0.96f];
    [_sheetContainer addSubview:_headerView];

    _grabber = [[UIView alloc] initWithFrame:CGRectZero];
    _grabber.backgroundColor = th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.28f]
        : [UIColor colorWithWhite:0.0f alpha:0.20f];
    _grabber.layer.cornerRadius = 2.5f;
    [_headerView addSubview:_grabber];

    _closeBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _closeBtn.backgroundColor = th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.12f]
        : [UIColor colorWithWhite:0.0f alpha:0.07f];
    _closeBtn.layer.cornerRadius = 16.0f;
    _closeBtn.layer.masksToBounds = YES;
    [MGIconCatalog applyIcon:MGIconClose size:15.0f color:th.primaryTextColor toButton:_closeBtn];
    [_closeBtn addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_closeBtn targetView:_closeBtn];
    [_headerView addSubview:_closeBtn];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.backgroundColor = [UIColor clearColor];
    _titleLabel.textColor = th.primaryTextColor;
    _titleLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.text = ru ? @"Недавние" : @"Recents";
    [_headerView addSubview:_titleLabel];

    _rightHeaderBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _rightHeaderBtn.backgroundColor = th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.12f]
        : [UIColor colorWithWhite:0.0f alpha:0.06f];
    _rightHeaderBtn.layer.cornerRadius = 16.0f;
    _rightHeaderBtn.layer.masksToBounds = YES;
    _rightHeaderBtn.titleLabel.font = [MGPlatform systemFontOfSize:13.5f semibold:YES];
    [_rightHeaderBtn setTitle:(ru ? @"Альбомы" : @"Albums") forState:UIControlStateNormal];
    [_rightHeaderBtn setTitleColor:th.accentColor forState:UIControlStateNormal];
    [_rightHeaderBtn addTarget:self action:@selector(onRightHeaderTap) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_rightHeaderBtn targetView:_rightHeaderBtn];
    [_headerView addSubview:_rightHeaderBtn];

    _headerSep = [[UIView alloc] initWithFrame:CGRectZero];
    _headerSep.backgroundColor = th.separatorColor;
    [_headerView addSubview:_headerSep];

    /* Gallery table (3-col photo grid) */
    _galleryTable = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _galleryTable.backgroundColor = [UIColor clearColor];
    _galleryTable.separatorStyle = UITableViewCellSeparatorStyleNone;
    _galleryTable.dataSource = self;
    _galleryTable.delegate = self;
    _galleryTable.showsVerticalScrollIndicator = YES;
    [_sheetContainer addSubview:_galleryTable];

    /* Empty / Permission state for gallery */
    _galleryEmptyView = [[UIView alloc] initWithFrame:CGRectZero];
    _galleryEmptyView.backgroundColor = [UIColor clearColor];
    _galleryEmptyView.hidden = YES;
    [_sheetContainer addSubview:_galleryEmptyView];

    UIImageView *emptyIcon = [[[UIImageView alloc] initWithFrame:CGRectZero] autorelease];
    emptyIcon.tag = 71;
    emptyIcon.contentMode = UIViewContentModeCenter;
    [MGIconCatalog applyIcon:MGIconAttachPhoto size:44.0f color:th.secondaryTextColor toImageView:emptyIcon];
    [_galleryEmptyView addSubview:emptyIcon];

    _galleryEmptyTitle = [[UILabel alloc] initWithFrame:CGRectZero];
    _galleryEmptyTitle.backgroundColor = [UIColor clearColor];
    _galleryEmptyTitle.textColor = th.primaryTextColor;
    _galleryEmptyTitle.textAlignment = NSTextAlignmentCenter;
    _galleryEmptyTitle.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
    _galleryEmptyTitle.text = ru ? @"Нет доступа к фото" : @"No Photo Access";
    [_galleryEmptyView addSubview:_galleryEmptyTitle];

    _galleryEmptyDesc = [[UILabel alloc] initWithFrame:CGRectZero];
    _galleryEmptyDesc.backgroundColor = [UIColor clearColor];
    _galleryEmptyDesc.textColor = th.secondaryTextColor;
    _galleryEmptyDesc.textAlignment = NSTextAlignmentCenter;
    _galleryEmptyDesc.numberOfLines = 0;
    _galleryEmptyDesc.font = [MGPlatform systemFontOfSize:13.5f bold:NO];
    _galleryEmptyDesc.text = ru ? @"Откройте системную медиатеку или разрешите доступ в Настройках." : @"Open the system library or allow photo access in Settings.";
    [_galleryEmptyView addSubview:_galleryEmptyDesc];

    _galleryEmptyBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _galleryEmptyBtn.backgroundColor = th.accentColor;
    _galleryEmptyBtn.layer.cornerRadius = 18.0f;
    _galleryEmptyBtn.layer.masksToBounds = YES;
    _galleryEmptyBtn.titleLabel.font = [MGPlatform systemFontOfSize:15.0f semibold:YES];
    [_galleryEmptyBtn setTitle:(ru ? @"Выбрать фото" : @"Choose Photo") forState:UIControlStateNormal];
    [_galleryEmptyBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_galleryEmptyBtn addTarget:self action:@selector(onGalleryFallbackTap) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_galleryEmptyBtn targetView:_galleryEmptyBtn];
    [_galleryEmptyView addSubview:_galleryEmptyBtn];

    /* Files table */
    _filesTable = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    _filesTable.backgroundColor = [UIColor clearColor];
    _filesTable.backgroundView = nil;
    _filesTable.dataSource = self;
    _filesTable.delegate = self;
    _filesTable.hidden = YES;
    [_sheetContainer addSubview:_filesTable];

    /* Contacts search + table */
    _contactsSearchWrap = [[UIView alloc] initWithFrame:CGRectZero];
    _contactsSearchWrap.backgroundColor = th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.09f]
        : [UIColor colorWithWhite:0.0f alpha:0.06f];
    _contactsSearchWrap.layer.cornerRadius = 18.0f;
    _contactsSearchWrap.layer.masksToBounds = YES;
    _contactsSearchWrap.hidden = YES;
    [_sheetContainer addSubview:_contactsSearchWrap];

    UIImageView *sIcon = [[[UIImageView alloc] initWithFrame:CGRectMake(12.0f, 9.0f, 18.0f, 18.0f)] autorelease];
    [MGIconCatalog applyIcon:MGIconSearch size:16.0f color:th.secondaryTextColor toImageView:sIcon];
    [_contactsSearchWrap addSubview:sIcon];

    _contactsSearchField = [[UITextField alloc] initWithFrame:CGRectZero];
    _contactsSearchField.backgroundColor = [UIColor clearColor];
    _contactsSearchField.textColor = th.primaryTextColor;
    _contactsSearchField.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
    _contactsSearchField.placeholder = ru ? @"Поиск контактов" : @"Search contacts";
    _contactsSearchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _contactsSearchField.delegate = self;
    _contactsSearchField.returnKeyType = UIReturnKeySearch;
    [_contactsSearchField addTarget:self action:@selector(onContactsSearchChanged) forControlEvents:UIControlEventEditingChanged];
    [_contactsSearchWrap addSubview:_contactsSearchField];

    _contactsTable = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _contactsTable.backgroundColor = [UIColor clearColor];
    _contactsTable.separatorColor = th.separatorColor;
    _contactsTable.dataSource = self;
    _contactsTable.delegate = self;
    _contactsTable.hidden = YES;
    [_sheetContainer addSubview:_contactsTable];

    _contactsSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:(th.isDark ? UIActivityIndicatorViewStyleWhite : UIActivityIndicatorViewStyleGray)];
    _contactsSpinner.hidesWhenStopped = YES;
    [_contactsTable addSubview:_contactsSpinner];

    /* Floating glass tab bar (AttachmentPanel.swift — single crisp rounded pill) */
    UIView *tabContainer = [[UIView alloc] initWithFrame:CGRectZero];
    tabContainer.backgroundColor = [UIColor clearColor];
    tabContainer.layer.masksToBounds = NO;
    [_sheetContainer addSubview:tabContainer];
    _tabGlass = tabContainer;

    _tabGlassBgTint = [[UIView alloc] initWithFrame:CGRectZero];
    _tabGlassBgTint.userInteractionEnabled = NO;
    _tabGlassBgTint.backgroundColor = th.isDark
        ? [UIColor colorWithRed:0.15f green:0.15f blue:0.17f alpha:0.94f]
        : [UIColor colorWithWhite:0.99f alpha:0.95f];
    _tabGlassBgTint.layer.borderWidth = 0.5f;
    _tabGlassBgTint.layer.borderColor = th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.16f].CGColor
        : [UIColor colorWithWhite:0.0f alpha:0.10f].CGColor;
    _tabGlassBgTint.layer.masksToBounds = YES;
    [tabContainer addSubview:_tabGlassBgTint];

    _tabLensPill = [[UIView alloc] initWithFrame:CGRectZero];
    _tabLensPill.userInteractionEnabled = NO;
    _tabLensPill.backgroundColor = th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.14f]
        : [UIColor colorWithWhite:0.0f alpha:0.065f];
    [tabContainer addSubview:_tabLensPill];

    _tabItems = [[NSMutableArray alloc] init];
    struct {
        MGAttachmentTab tab;
        NSString *tgs;
        MGIconKind icon;
        NSString *title;
    } tabs[] = {
        { MGAttachmentTabGallery, @"TabPhoto",    MGIconAttachPhoto,   ru ? @"Галерея" : @"Gallery" },
        { MGAttachmentTabFile,    @"TabFile",     MGIconAttachFile,    ru ? @"Файл"    : @"File"    },
        { MGAttachmentTabContact, @"TabContacts", MGIconAttachContact, ru ? @"Контакт" : @"Contact" }
    };
    for (int i = 0; i < 3; ++i) {
        MGAttachTabItem *item = [[MGAttachTabItem alloc] initWithTab:tabs[i].tab
                                                             tgsName:tabs[i].tgs
                                                        fallbackIcon:tabs[i].icon
                                                               title:tabs[i].title];
        [item addTarget:self action:@selector(onTabTap:) forControlEvents:UIControlEventTouchUpInside];
        [item setTabSelected:(i == 0) animated:NO];
        [tabContainer addSubview:item];
        [_tabItems addObject:item];
        [item release];
    }

    /* Floating Caption + Send bar (single crisp rounded pill) */
    UIView *capContainer = [[UIView alloc] initWithFrame:CGRectZero];
    capContainer.backgroundColor = [UIColor clearColor];
    capContainer.layer.masksToBounds = NO;
    capContainer.alpha = 0.0f;
    capContainer.hidden = YES;
    [_sheetContainer addSubview:capContainer];
    _captionGlass = capContainer;

    _captionGlassBgTint = [[UIView alloc] initWithFrame:CGRectZero];
    _captionGlassBgTint.userInteractionEnabled = NO;
    _captionGlassBgTint.backgroundColor = th.isDark
        ? [UIColor colorWithRed:0.15f green:0.15f blue:0.17f alpha:0.96f]
        : [UIColor colorWithWhite:0.99f alpha:0.97f];
    _captionGlassBgTint.layer.borderWidth = 0.5f;
    _captionGlassBgTint.layer.borderColor = th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.16f].CGColor
        : [UIColor colorWithWhite:0.0f alpha:0.10f].CGColor;
    _captionGlassBgTint.layer.masksToBounds = YES;
    [capContainer addSubview:_captionGlassBgTint];

    _captionField = [[UITextField alloc] initWithFrame:CGRectZero];
    _captionField.backgroundColor = [UIColor clearColor];
    _captionField.textColor = th.primaryTextColor;
    _captionField.font = [MGPlatform systemFontOfSize:16.0f bold:NO];
    _captionField.placeholder = ru ? @"Добавить подпись..." : @"Add a caption...";
    _captionField.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _captionField.returnKeyType = UIReturnKeySend;
    _captionField.delegate = self;
    [capContainer addSubview:_captionField];

    _captionSendBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _captionSendBtn.backgroundColor = th.accentColor;
    _captionSendBtn.layer.cornerRadius = 19.0f;
    _captionSendBtn.layer.masksToBounds = YES;
    [MGIconCatalog applyIcon:MGIconSend size:18.0f color:[UIColor whiteColor] toButton:_captionSendBtn];
    [_captionSendBtn addTarget:self action:@selector(onSendSelectionTap) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_captionSendBtn targetView:_captionSendBtn];
    [capContainer addSubview:_captionSendBtn];

    _captionCountBadge = [[UIView alloc] initWithFrame:CGRectZero];
    _captionCountBadge.backgroundColor = [UIColor whiteColor];
    _captionCountBadge.layer.cornerRadius = 9.0f;
    _captionCountBadge.layer.masksToBounds = YES;
    _captionCountBadge.layer.borderWidth = 1.5f;
    _captionCountBadge.layer.borderColor = th.accentColor.CGColor;
    _captionCountBadge.userInteractionEnabled = NO;
    [capContainer addSubview:_captionCountBadge];

    _captionCountLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _captionCountLabel.backgroundColor = [UIColor clearColor];
    _captionCountLabel.textColor = th.accentColor;
    _captionCountLabel.font = [MGPlatform systemFontOfSize:11.0f bold:YES];
    _captionCountLabel.textAlignment = NSTextAlignmentCenter;
    [_captionCountBadge addSubview:_captionCountLabel];
}

#pragma mark - Layout

- (CGFloat)collapsedSheetHeightForBounds:(CGRect)b {
    return floorf(b.size.height * 0.68f);
}

- (CGFloat)expandedSheetTopForBounds:(CGRect)b {
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self];
    return MAX(safe.top, 20.0f) + 6.0f;
}

- (CGFloat)restingSheetYForBounds:(CGRect)b {
    if (_expanded) {
        return [self expandedSheetTopForBounds:b];
    }
    return MAX([self expandedSheetTopForBounds:b], b.size.height - [self collapsedSheetHeightForBounds:b]);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (b.size.width < 10.0f || b.size.height < 10.0f) return;

    _dimView.frame = b;

    CGFloat sheetY = _panActive ? _sheetContainer.frame.origin.y : [self restingSheetYForBounds:b];
    CGFloat sheetH = MAX(200.0f, b.size.height - sheetY + 40.0f);
    _sheetContainer.frame = CGRectMake(0.0f, sheetY, b.size.width, sheetH);

    CGFloat visH = MAX(160.0f, b.size.height - sheetY);
    CGFloat headerH = 58.0f;
    _headerView.frame = CGRectMake(0.0f, 0.0f, b.size.width, headerH);
    _grabber.frame = CGRectMake(floorf((b.size.width - 36.0f) * 0.5f), 7.0f, 36.0f, 5.0f);
    _closeBtn.frame = CGRectMake(14.0f, 18.0f, 32.0f, 32.0f);

    NSString *rt = [_rightHeaderBtn titleForState:UIControlStateNormal];
    CGFloat rw = 0.0f;
    if (rt.length > 0 && !_rightHeaderBtn.hidden) {
        CGSize rsz = [rt sizeWithFont:_rightHeaderBtn.titleLabel.font];
        rw = MAX(56.0f, ceilf(rsz.width) + 22.0f);
        _rightHeaderBtn.frame = CGRectMake(b.size.width - rw - 14.0f, 18.0f, rw, 32.0f);
    }

    CGFloat titlePad = MAX(58.0f, rw + 26.0f);
    _titleLabel.frame = CGRectMake(titlePad, 18.0f, MAX(60.0f, b.size.width - titlePad * 2.0f), 32.0f);
    _headerSep.frame = CGRectMake(0.0f, headerH - 0.5f, b.size.width, 0.5f);

    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self];
    CGFloat bottomSafe = MAX(safe.bottom, 12.0f);
    CGFloat tabH = 62.0f;
    CGFloat tabW = MIN(b.size.width - 40.0f, 240.0f);
    CGFloat tabY = visH - bottomSafe - tabH - _keyboardHeight;

    CGFloat contentBottomInset = bottomSafe + tabH + 14.0f;

    /* Gallery table */
    CGRect bodyFrame = CGRectMake(0.0f, headerH, b.size.width, MAX(60.0f, visH - headerH));
    _galleryTable.frame = bodyFrame;
    _galleryTable.contentInset = UIEdgeInsetsMake(0.0f, 0.0f, contentBottomInset, 0.0f);
    _galleryTable.scrollIndicatorInsets = _galleryTable.contentInset;

    /* Gallery empty state */
    _galleryEmptyView.frame = bodyFrame;
    UIView *emptyIcon = [_galleryEmptyView viewWithTag:71];
    CGFloat ecY = floorf((bodyFrame.size.height - contentBottomInset - 150.0f) * 0.5f);
    if (ecY < 16.0f) ecY = 16.0f;
    emptyIcon.frame = CGRectMake(floorf((bodyFrame.size.width - 52.0f) * 0.5f), ecY, 52.0f, 52.0f);
    _galleryEmptyTitle.frame = CGRectMake(24.0f, ecY + 56.0f, bodyFrame.size.width - 48.0f, 24.0f);
    _galleryEmptyDesc.frame = CGRectMake(32.0f, ecY + 84.0f, bodyFrame.size.width - 64.0f, 38.0f);
    _galleryEmptyBtn.frame = CGRectMake(floorf((bodyFrame.size.width - 172.0f) * 0.5f), ecY + 132.0f, 172.0f, 38.0f);

    /* Files table */
    _filesTable.frame = bodyFrame;
    _filesTable.contentInset = UIEdgeInsetsMake(0.0f, 0.0f, contentBottomInset, 0.0f);
    _filesTable.scrollIndicatorInsets = _filesTable.contentInset;

    /* Contacts search + table */
    CGFloat searchH = 36.0f;
    _contactsSearchWrap.frame = CGRectMake(14.0f, headerH + 8.0f, b.size.width - 28.0f, searchH);
    _contactsSearchField.frame = CGRectMake(36.0f, 0.0f, _contactsSearchWrap.bounds.size.width - 44.0f, searchH);
    CGFloat cTop = headerH + 8.0f + searchH + 8.0f;
    _contactsTable.frame = CGRectMake(0.0f, cTop, b.size.width, MAX(60.0f, visH - cTop));
    _contactsTable.contentInset = UIEdgeInsetsMake(0.0f, 0.0f, contentBottomInset, 0.0f);
    _contactsTable.scrollIndicatorInsets = _contactsTable.contentInset;
    _contactsSpinner.center = CGPointMake(_contactsTable.bounds.size.width * 0.5f, 80.0f);

    /* Floating glass tab pill — crisp single rounded pill */
    _tabGlass.frame = CGRectMake(floorf((b.size.width - tabW) * 0.5f), tabY, tabW, tabH);
    _tabGlass.layer.shadowColor = [UIColor blackColor].CGColor;
    _tabGlass.layer.shadowOpacity = [MGTheme current].isDark ? 0.38f : 0.16f;
    _tabGlass.layer.shadowRadius = 12.0f;
    _tabGlass.layer.shadowOffset = CGSizeMake(0.0f, 4.0f);
    _tabGlass.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_tabGlass.bounds cornerRadius:tabH * 0.5f].CGPath;
    _tabGlassBgTint.frame = _tabGlass.bounds;
    _tabGlassBgTint.layer.cornerRadius = tabH * 0.5f;

    CGFloat pad = 4.0f;
    CGFloat colW = floorf((tabW - pad * 2.0f) / 3.0f);
    for (NSUInteger i = 0; i < _tabItems.count; ++i) {
        UIView *item = [_tabItems objectAtIndex:i];
        item.frame = CGRectMake(pad + (CGFloat)i * colW, 0.0f, colW, tabH);
    }
    _tabLensPill.frame = CGRectMake(pad + (CGFloat)_activeTab * colW, pad, colW, tabH - pad * 2.0f);
    _tabLensPill.layer.cornerRadius = (tabH - pad * 2.0f) * 0.5f;

    /* Floating caption + send bar */
    CGFloat capH = 48.0f;
    CGFloat capW = b.size.width - 24.0f;
    CGFloat capY = visH - ((_keyboardHeight > 0.0f) ? (_keyboardHeight + 8.0f) : bottomSafe) - capH;
    _captionGlass.frame = CGRectMake(12.0f, capY, capW, capH);
    _captionGlass.layer.shadowColor = [UIColor blackColor].CGColor;
    _captionGlass.layer.shadowOpacity = [MGTheme current].isDark ? 0.38f : 0.16f;
    _captionGlass.layer.shadowRadius = 12.0f;
    _captionGlass.layer.shadowOffset = CGSizeMake(0.0f, 4.0f);
    _captionGlass.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_captionGlass.bounds cornerRadius:capH * 0.5f].CGPath;
    _captionGlassBgTint.frame = _captionGlass.bounds;
    _captionGlassBgTint.layer.cornerRadius = capH * 0.5f;
    CGFloat sendSz = 38.0f;
    CGFloat sendX = capW - sendSz - 5.0f;
    CGFloat sendY = floorf((capH - sendSz) * 0.5f);
    _captionSendBtn.frame = CGRectMake(sendX, sendY, sendSz, sendSz);
    _captionCountBadge.frame = CGRectMake(sendX + sendSz - 14.0f, MAX(1.0f, sendY - 3.0f), 18.0f, 18.0f);
    _captionCountLabel.frame = _captionCountBadge.bounds;
    CGFloat fieldH = 30.0f;
    _captionField.frame = CGRectMake(18.0f, floorf((capH - fieldH) * 0.5f), MAX(40.0f, sendX - 24.0f), fieldH);

    [_sheetContainer bringSubviewToFront:_headerView];
    [_sheetContainer bringSubviewToFront:_tabGlass];
    [_sheetContainer bringSubviewToFront:_captionGlass];
}

#pragma mark - Tab Switching

- (void)onTabTap:(MGAttachTabItem *)btn {
    [MGPlatform triggerSelectionHaptic];
    [self selectTab:btn.tab animated:YES];
}

- (void)selectTab:(MGAttachmentTab)tab animated:(BOOL)animated {
    _activeTab = tab;
    BOOL ru = MGAttachIsRu();

    if (tab == MGAttachmentTabGallery) {
        _titleLabel.text = ru ? @"Недавние" : @"Recents";
        _rightHeaderBtn.hidden = NO;
        [_rightHeaderBtn setTitle:(_selectedIds.count > 0 ? (ru ? @"Сбросить" : @"Clear") : (ru ? @"Альбомы" : @"Albums"))
                         forState:UIControlStateNormal];
    } else if (tab == MGAttachmentTabFile) {
        _titleLabel.text = ru ? @"Файлы" : @"Files";
        _rightHeaderBtn.hidden = YES;
        [self loadLocalFiles];
    } else {
        _titleLabel.text = ru ? @"Контакты" : @"Contacts";
        _rightHeaderBtn.hidden = YES;
        [self ensureContactsLoaded];
    }

    [_captionField resignFirstResponder];
    if (tab != MGAttachmentTabContact) {
        [_contactsSearchField resignFirstResponder];
    }

    BOOL showGalleryEmpty = (tab == MGAttachmentTabGallery && _libraryDenied);
    _galleryTable.hidden = (tab != MGAttachmentTabGallery || showGalleryEmpty);
    _galleryEmptyView.hidden = !showGalleryEmpty;
    _filesTable.hidden = (tab != MGAttachmentTabFile);
    _contactsSearchWrap.hidden = (tab != MGAttachmentTabContact);
    _contactsTable.hidden = (tab != MGAttachmentTabContact);

    for (NSUInteger i = 0; i < _tabItems.count; ++i) {
        MGAttachTabItem *item = [_tabItems objectAtIndex:i];
        [item setTabSelected:(item.tab == tab) animated:animated];
    }

    [self updateSelectionBarAnimated:animated];

    CGFloat pad = 4.0f;
    CGFloat colW = floorf((_tabGlass.bounds.size.width - pad * 2.0f) / 3.0f);
    CGRect targetLens = CGRectMake(pad + (CGFloat)tab * colW, pad, colW, _tabGlass.bounds.size.height - pad * 2.0f);

    if (animated && colW > 10.0f) {
        [MGAnimation springDuration:0.34 damping:0.78f velocity:0.4f animations:^{
            _tabLensPill.frame = targetLens;
        } completion:nil];
    } else {
        _tabLensPill.frame = targetLens;
    }
    [self setNeedsLayout];
}

- (void)updateSelectionBarAnimated:(BOOL)animated {
    BOOL showCaption = (_activeTab == MGAttachmentTabGallery && _selectedIds.count > 0);
    BOOL ru = MGAttachIsRu();

    if (_activeTab == MGAttachmentTabGallery) {
        [_rightHeaderBtn setTitle:(_selectedIds.count > 0 ? (ru ? @"Сбросить" : @"Clear") : (ru ? @"Альбомы" : @"Albums"))
                         forState:UIControlStateNormal];
    }

    _captionCountLabel.text = [NSString stringWithFormat:@"%lu", (unsigned long)_selectedIds.count];
    _captionCountBadge.hidden = (_selectedIds.count == 0);

    if (showCaption) {
        _captionGlass.hidden = NO;
    } else {
        _tabGlass.hidden = NO;
    }

    void (^apply)(void) = ^{
        _tabGlass.alpha = showCaption ? 0.0f : 1.0f;
        _captionGlass.alpha = showCaption ? 1.0f : 0.0f;
    };
    if (animated) {
        [MGAnimation easeOutDuration:0.20 animations:apply completion:^(BOOL fin) {
            (void)fin;
            BOOL nowCaption = (_activeTab == MGAttachmentTabGallery && _selectedIds.count > 0);
            if (nowCaption) _tabGlass.hidden = YES;
            else _captionGlass.hidden = YES;
        }];
    } else {
        apply();
        if (showCaption) _tabGlass.hidden = YES;
        else _captionGlass.hidden = YES;
    }
    [self setNeedsLayout];
}

- (void)onRightHeaderTap {
    if (_selectedIds.count > 0 && _activeTab == MGAttachmentTabGallery) {
        [_selectedIds removeAllObjects];
        [_selectedMap removeAllObjects];
        [_galleryTable reloadData];
        [self updateSelectionBarAnimated:YES];
        return;
    }
    [self onGalleryFallbackTap];
}

- (void)onGalleryFallbackTap {
    void (^cb)(void) = [_onPickSystemLibrary copy];
    void (^legacy)(MGAttachmentOption) = [_legacyCompletion copy];
    [self dismiss];
    if (cb) {
        cb();
        [cb release];
    } else if (legacy) {
        legacy(MGAttachmentOptionGallery);
    }
    [legacy release];
}

#pragma mark - Photo Library Loading (PHPhotoLibrary runtime + ALAssetsLibrary fallback)

- (void)loadPhotoLibraryAssets {
    if (_loadingAssets) return;
    _loadingAssets = YES;

    if (MGEnsurePhotosFrameworkLoaded()) {
        Class libCls = NSClassFromString(@"PHPhotoLibrary");
        NSInteger status = ((NSInteger (*)(id, SEL))objc_msgSend)(libCls, @selector(authorizationStatus));
        if (status == 0) {
            /* Not determined: request authorization */
            void (^authHandler)(NSInteger) = ^(NSInteger newStatus) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    _loadingAssets = NO;
                    if (newStatus == 3 || newStatus == 4) {
                        _libraryDenied = NO;
                        [self fetchPHAssets];
                    } else {
                        _libraryDenied = YES;
                        [self updateGalleryVisibility];
                    }
                });
            };
            ((void (*)(id, SEL, void (^)(NSInteger)))objc_msgSend)(libCls, @selector(requestAuthorization:), authHandler);
            return;
        }
        if (status == 3 || status == 4) {
            _libraryDenied = NO;
            [self fetchPHAssets];
            return;
        }
        _loadingAssets = NO;
        _libraryDenied = YES;
        [self updateGalleryVisibility];
        return;
    }

    if (MGEnsureAssetsLibraryLoaded()) {
        [self fetchALAssets];
        return;
    }

    _loadingAssets = NO;
    _libraryDenied = YES;
    [self updateGalleryVisibility];
}

- (void)updateGalleryVisibility {
    BOOL showEmpty = (_activeTab == MGAttachmentTabGallery && _libraryDenied);
    _galleryTable.hidden = (_activeTab != MGAttachmentTabGallery || showEmpty);
    _galleryEmptyView.hidden = !showEmpty;
}

- (void)fetchPHAssets {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        Class optCls = NSClassFromString(@"PHFetchOptions");
        Class assetCls = NSClassFromString(@"PHAsset");
        Class mgrCls = NSClassFromString(@"PHImageManager");
        id opts = [[[optCls alloc] init] autorelease];
        NSSortDescriptor *sort = [NSSortDescriptor sortDescriptorWithKey:@"creationDate" ascending:NO];
        ((void (*)(id, SEL, id))objc_msgSend)(opts, @selector(setSortDescriptors:), [NSArray arrayWithObject:sort]);
        NSUInteger limit = ([MGPlatform deviceTier] == MG_TIER_LOW) ? 60 : 120;
        if ([opts respondsToSelector:@selector(setFetchLimit:)]) {
            ((void (*)(id, SEL, NSUInteger))objc_msgSend)(opts, @selector(setFetchLimit:), limit);
        }
        id result = ((id (*)(id, SEL, id))objc_msgSend)(assetCls, @selector(fetchAssetsWithOptions:), opts);
        NSUInteger count = result ? ((NSUInteger (*)(id, SEL))objc_msgSend)(result, @selector(count)) : 0;

        NSMutableArray *list = [NSMutableArray arrayWithCapacity:count];
        for (NSUInteger i = 0; i < count; ++i) {
            id a = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(result, @selector(objectAtIndex:), i);
            if (!a) continue;
            NSInteger mtype = ((NSInteger (*)(id, SEL))objc_msgSend)(a, @selector(mediaType));
            if (mtype != 1 && mtype != 2) continue; /* image or video only */
            MGAttachAssetItem *item = [[MGAttachAssetItem alloc] init];
            item.rawAsset = a;
            item.isPHAsset = YES;
            item.isVideo = (mtype == 2);
            if (item.isVideo && [a respondsToSelector:@selector(duration)]) {
                item.duration = ((double (*)(id, SEL))objc_msgSend)(a, @selector(duration));
            }
            NSString *lid = ((id (*)(id, SEL))objc_msgSend)(a, @selector(localIdentifier));
            item.identifier = lid ? lid : [NSString stringWithFormat:@"ph_%lu", (unsigned long)i];
            [list addObject:item];
            [item release];
        }
        id mgr = ((id (*)(id, SEL))objc_msgSend)(mgrCls, @selector(defaultManager));

        dispatch_async(dispatch_get_main_queue(), ^{
            _loadingAssets = NO;
            [_phImageManager release];
            _phImageManager = [mgr retain];
            [_assets removeAllObjects];
            [_assets addObjectsFromArray:list];
            _libraryDenied = NO;
            [self updateGalleryVisibility];
            [_galleryTable reloadData];
        });
    });
}

- (void)fetchALAssets {
    Class libCls = NSClassFromString(@"ALAssetsLibrary");
    if (!_alLibrary) _alLibrary = [[libCls alloc] init];
    NSMutableArray *collected = [[NSMutableArray alloc] init];
    SEL enumSel = NSSelectorFromString(@"enumerateGroupsWithTypes:usingBlock:failureBlock:");
    if (![_alLibrary respondsToSelector:enumSel]) {
        [collected release];
        _loadingAssets = NO;
        _libraryDenied = YES;
        [self updateGalleryVisibility];
        return;
    }

    /* Also guard against duplicate finish calls from ALAssetsLibrary */
    __block BOOL done = NO;
    void (^groupBlock)(id, BOOL *) = ^(id group, BOOL *stop) {
        (void)stop;
        if (done) return;
        if (!group) {
            done = YES;
            NSArray *rev = [[collected reverseObjectEnumerator] allObjects];
            [collected release];
            dispatch_async(dispatch_get_main_queue(), ^{
                _loadingAssets = NO;
                [_assets removeAllObjects];
                [_assets addObjectsFromArray:rev];
                _libraryDenied = NO;
                [self updateGalleryVisibility];
                [_galleryTable reloadData];
            });
            return;
        }
        SEL enumAssets = NSSelectorFromString(@"enumerateAssetsUsingBlock:");
        void (^assetBlock)(id, NSUInteger, BOOL *) = ^(id result, NSUInteger idx, BOOL *astop) {
            (void)idx;
            if (!result) return;
            if (collected.count >= 90) { *astop = YES; return; }
            NSString *type = ((id (*)(id, SEL, id))objc_msgSend)(result, @selector(valueForProperty:), @"ALAssetPropertyType");
            BOOL isVid = [type isEqualToString:@"ALAssetTypeVideo"];
            if (!isVid && ![type isEqualToString:@"ALAssetTypePhoto"]) return;
            MGAttachAssetItem *item = [[MGAttachAssetItem alloc] init];
            item.rawAsset = result;
            item.isPHAsset = NO;
            item.isVideo = isVid;
            if (isVid) {
                NSNumber *dn = ((id (*)(id, SEL, id))objc_msgSend)(result, @selector(valueForProperty:), @"ALAssetPropertyDuration");
                item.duration = [dn doubleValue];
            }
            NSURL *u = ((id (*)(id, SEL, id))objc_msgSend)(result, @selector(valueForProperty:), @"ALAssetPropertyAssetURL");
            item.identifier = u ? [u absoluteString] : [NSString stringWithFormat:@"al_%lu", (unsigned long)collected.count];
            [collected addObject:item];
            [item release];
        };
        ((void (*)(id, SEL, id))objc_msgSend)(group, enumAssets, assetBlock);
    };
    void (^failBlock)(NSError *) = ^(NSError *err) {
        (void)err;
        if (done) return;
        done = YES;
        [collected release];
        dispatch_async(dispatch_get_main_queue(), ^{
            _loadingAssets = NO;
            _libraryDenied = YES;
            [self updateGalleryVisibility];
        });
    };
    /* ALAssetsGroupSavedPhotos = 1 << 4 = 16 */
    ((void (*)(id, SEL, NSUInteger, id, id))objc_msgSend)(_alLibrary, enumSel, (NSUInteger)16, groupBlock, failBlock);
}

- (void)loadThumbnailForItem:(MGAttachAssetItem *)item intoTile:(MGAttachMediaTile *)tile {
    if (!item || !tile) return;
    UIImage *cached = [_thumbCache objectForKey:item.identifier];
    if (cached) {
        tile.imageView.image = cached;
        return;
    }
    tile.imageView.image = nil;
    NSUInteger gen = ++tile.generation;
    NSString *key = [[item.identifier copy] autorelease];

    if (!item.isPHAsset) {
        SEL thSel = NSSelectorFromString(@"thumbnail");
        if ([item.rawAsset respondsToSelector:thSel]) {
            CGImageRef cg = ((CGImageRef (*)(id, SEL))objc_msgSend)(item.rawAsset, thSel);
            if (cg) {
                UIImage *img = [UIImage imageWithCGImage:cg];
                if (img) {
                    [_thumbCache setObject:img forKey:key];
                    tile.imageView.image = img;
                }
            }
        }
        return;
    }

    if (!_phImageManager) return;
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    if (scale > 2.0f) scale = 2.0f;
    CGFloat px = 110.0f * scale;

    Class optCls = NSClassFromString(@"PHImageRequestOptions");
    id opts = [[[optCls alloc] init] autorelease];
    ((void (*)(id, SEL, BOOL))objc_msgSend)(opts, @selector(setNetworkAccessAllowed:), YES);
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(opts, @selector(setResizeMode:), (NSInteger)1); /* Fast */
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(opts, @selector(setDeliveryMode:), (NSInteger)0); /* Opportunistic */

    SEL reqSel = NSSelectorFromString(@"requestImageForAsset:targetSize:contentMode:options:resultHandler:");
    void (^handler)(UIImage *, NSDictionary *) = ^(UIImage *img, NSDictionary *info) {
        (void)info;
        if (!img) return;
        [_thumbCache setObject:img forKey:key];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (tile.generation == gen) {
                tile.imageView.image = img;
            }
        });
    };
    /* contentMode 1 = AspectFill */
    int32_t rid = ((int32_t (*)(id, SEL, id, CGSize, NSInteger, id, id))objc_msgSend)(
        _phImageManager, reqSel, item.rawAsset, CGSizeMake(px, px), (NSInteger)1, opts, handler);
    tile.requestId = rid;
}

#pragma mark - Selection & Send

- (NSInteger)selectionOrderForItem:(MGAttachAssetItem *)item {
    if (!item || !item.identifier) return 0;
    NSUInteger idx = [_selectedIds indexOfObject:item.identifier];
    if (idx == NSNotFound) return 0;
    return (NSInteger)idx + 1;
}

- (void)toggleSelectionForAssetAtIndex:(NSUInteger)assetIdx {
    if (assetIdx >= _assets.count) return;
    MGAttachAssetItem *item = [_assets objectAtIndex:assetIdx];
    if (!item.identifier) return;
    [MGPlatform triggerSelectionHaptic];

    NSUInteger existing = [_selectedIds indexOfObject:item.identifier];
    if (existing != NSNotFound) {
        [_selectedIds removeObjectAtIndex:existing];
        [_selectedMap removeObjectForKey:item.identifier];
    } else {
        [_selectedIds addObject:item.identifier];
        [_selectedMap setObject:item forKey:item.identifier];
    }

    /* Update visible tiles without jarring full reload */
    for (UITableViewCell *c in [_galleryTable visibleCells]) {
        if (![c isKindOfClass:[MGAttachMediaRowCell class]]) continue;
        MGAttachMediaRowCell *rc = (MGAttachMediaRowCell *)c;
        for (MGAttachMediaTile *t in rc.tiles) {
            if (t.hidden || t.isCameraTile) continue;
            if (t.assetIndex < _assets.count) {
                MGAttachAssetItem *ai = [_assets objectAtIndex:t.assetIndex];
                NSInteger ord = [self selectionOrderForItem:ai];
                [t configureCameraMode:NO isVideo:ai.isVideo duration:ai.duration orderIndex:ord animated:(t.assetIndex == assetIdx)];
            }
        }
    }
    [self updateSelectionBarAnimated:YES];
}

- (void)attachMediaRowDidTapCamera {
    void (^cb)(void) = [_onPickCamera copy];
    void (^legacy)(MGAttachmentOption) = [_legacyCompletion copy];
    [self dismiss];
    if (cb) {
        cb();
        [cb release];
    } else if (legacy) {
        legacy(MGAttachmentOptionCamera);
    }
    [legacy release];
}

- (void)attachMediaRowDidTapAssetAtIndex:(NSUInteger)assetIdx {
    [self toggleSelectionForAssetAtIndex:assetIdx];
}

- (void)attachMediaRowDidToggleAssetAtIndex:(NSUInteger)assetIdx {
    [self toggleSelectionForAssetAtIndex:assetIdx];
}

- (void)onSendSelectionTap {
    if (_sendingSelection || _selectedIds.count == 0) return;
    _sendingSelection = YES;
    [MGPlatform triggerImpactHaptic];

    NSString *caption = [_captionField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray *itemsToSend = [NSMutableArray arrayWithCapacity:_selectedIds.count];
    for (NSString *ident in _selectedIds) {
        MGAttachAssetItem *it = [_selectedMap objectForKey:ident];
        if (it) [(NSMutableArray *)itemsToSend addObject:it];
    }

    void (^onImg)(UIImage *, NSString *) = [_onPickImage copy];
    void (^onVid)(NSString *, NSString *) = [_onPickVideoPath copy];
    id mgr = [_phImageManager retain];

    [self dismiss];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        CGFloat maxDim = ([MGPlatform deviceTier] == MG_TIER_LOW) ? 1600.0f : 2560.0f;
        for (NSUInteger i = 0; i < itemsToSend.count; ++i) {
            MGAttachAssetItem *it = [itemsToSend objectAtIndex:i];
            NSString *cap = (i == itemsToSend.count - 1) ? caption : @"";

            if (it.isPHAsset && mgr) {
                if (it.isVideo) {
                    Class optCls = NSClassFromString(@"PHVideoRequestOptions");
                    id opts = [[[optCls alloc] init] autorelease];
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(opts, @selector(setNetworkAccessAllowed:), YES);
                    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
                    __block NSString *outPath = nil;
                    SEL avSel = NSSelectorFromString(@"requestAVAssetForVideo:options:resultHandler:");
                    void (^vHandler)(id, id, NSDictionary *) = ^(id avAsset, id audioMix, NSDictionary *info) {
                        (void)audioMix; (void)info;
                        if (avAsset && [avAsset respondsToSelector:@selector(URL)]) {
                            NSURL *u = ((id (*)(id, SEL))objc_msgSend)(avAsset, @selector(URL));
                            if (u && [u isFileURL]) {
                                NSString *ext = [[u pathExtension] lowercaseString];
                                if (!ext.length) ext = @"mp4";
                                NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                                                 [NSString stringWithFormat:@"mg_vid_%u.%@", (unsigned)arc4random(), ext]];
                                [[NSFileManager defaultManager] removeItemAtPath:tmp error:NULL];
                                if ([[NSFileManager defaultManager] copyItemAtURL:u toURL:[NSURL fileURLWithPath:tmp] error:NULL]) {
                                    outPath = [tmp retain];
                                }
                            }
                        }
                        dispatch_semaphore_signal(sem);
                    };
                    ((void (*)(id, SEL, id, id, id))objc_msgSend)(mgr, avSel, it.rawAsset, opts, vHandler);
                    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30LL * NSEC_PER_SEC));
                    dispatch_release(sem);
                    if (outPath) {
                        NSString *finalPath = [outPath autorelease];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (onVid) onVid(finalPath, cap);
                        });
                    }
                } else {
                    Class optCls = NSClassFromString(@"PHImageRequestOptions");
                    id opts = [[[optCls alloc] init] autorelease];
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(opts, @selector(setNetworkAccessAllowed:), YES);
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(opts, @selector(setSynchronous:), YES);
                    ((void (*)(id, SEL, NSInteger))objc_msgSend)(opts, @selector(setDeliveryMode:), (NSInteger)1); /* HighQualityFormat */
                    __block UIImage *fetched = nil;
                    SEL reqSel = NSSelectorFromString(@"requestImageForAsset:targetSize:contentMode:options:resultHandler:");
                    void (^iHandler)(UIImage *, NSDictionary *) = ^(UIImage *img, NSDictionary *info) {
                        (void)info;
                        if (img) {
                            [fetched release];
                            fetched = [img retain];
                        }
                    };
                    ((int32_t (*)(id, SEL, id, CGSize, NSInteger, id, id))objc_msgSend)(
                        mgr, reqSel, it.rawAsset, CGSizeMake(maxDim, maxDim), (NSInteger)0, opts, iHandler);
                    if (fetched) {
                        UIImage *scaled = [MGAttachDownscaleImage(fetched, maxDim) retain];
                        [fetched release];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (onImg) onImg(scaled, cap);
                            [scaled release];
                        });
                    }
                }
            } else if (!it.isPHAsset && it.rawAsset) {
                SEL repSel = NSSelectorFromString(@"defaultRepresentation");
                if ([it.rawAsset respondsToSelector:repSel]) {
                    id rep = ((id (*)(id, SEL))objc_msgSend)(it.rawAsset, repSel);
                    if (rep && !it.isVideo) {
                        SEL fullSel = NSSelectorFromString(@"fullScreenImage");
                        if ([rep respondsToSelector:fullSel]) {
                            CGImageRef cg = ((CGImageRef (*)(id, SEL))objc_msgSend)(rep, fullSel);
                            if (cg) {
                                UIImage *img = MGAttachDownscaleImage([UIImage imageWithCGImage:cg], maxDim);
                                [img retain];
                                dispatch_async(dispatch_get_main_queue(), ^{
                                    if (onImg) onImg(img, cap);
                                    [img release];
                                });
                            }
                        }
                    }
                }
            }
        }
        [mgr release];
        [onImg release];
        [onVid release];
    });
}

#pragma mark - Local Files & Contacts Loading

- (void)loadLocalFiles {
    NSMutableArray *out = [NSMutableArray array];
    NSArray *dirs = [NSArray arrayWithObjects:
                     [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/Files"],
                     [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"],
                     [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/Inbox"], nil];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *dir in dirs) {
        NSArray *names = [fm contentsOfDirectoryAtPath:dir error:NULL];
        for (NSString *n in names) {
            if ([n hasPrefix:@"."]) continue;
            NSString *full = [dir stringByAppendingPathComponent:n];
            BOOL isDir = NO;
            if ([fm fileExistsAtPath:full isDirectory:&isDir] && !isDir) {
                [out addObject:full];
            }
        }
    }
    NSArray *sorted = [out sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSDictionary *aa = [fm attributesOfItemAtPath:a error:NULL];
        NSDictionary *ab = [fm attributesOfItemAtPath:b error:NULL];
        NSDate *da = [aa objectForKey:NSFileModificationDate];
        NSDate *db = [ab objectForKey:NSFileModificationDate];
        if (da && db) return [db compare:da];
        return [[a lastPathComponent] caseInsensitiveCompare:[b lastPathComponent]];
    }];
    [_localFiles removeAllObjects];
    [_localFiles addObjectsFromArray:sorted];
    [_filesTable reloadData];
}

- (void)ensureContactsLoaded {
    if (_allContacts.count > 0) {
        [self filterContacts];
        return;
    }
    [_contactsSpinner startAnimating];
    [[MGSession shared] syncContactsWithCompletion:^(NSArray *contacts, NSString *error) {
        (void)error;
        [_contactsSpinner stopAnimating];
        if (contacts.count > 0) {
            [_allContacts removeAllObjects];
            [_allContacts addObjectsFromArray:contacts];
            [self filterContacts];
        }
    }];
}

- (void)onContactsSearchChanged {
    [self filterContacts];
}

- (void)filterContacts {
    NSString *q = [[_contactsSearchField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    [_filteredContacts removeAllObjects];
    if (!q.length) {
        [_filteredContacts addObjectsFromArray:_allContacts];
    } else {
        for (MGDialogItem *d in _allContacts) {
            NSString *t = [d.title lowercaseString];
            NSString *u = [d.username lowercaseString];
            NSString *p = [d.phone lowercaseString];
            if ((t && [t rangeOfString:q].location != NSNotFound) ||
                (u && [u rangeOfString:q].location != NSNotFound) ||
                (p && [p rangeOfString:q].location != NSNotFound)) {
                [_filteredContacts addObject:d];
            }
        }
    }
    [_contactsTable reloadData];
}

#pragma mark - UITableViewDataSource / Delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if (tableView == _filesTable) return 2;
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (tableView == _galleryTable) {
        NSUInteger totalSlots = _assets.count + (_hasCamera ? 1 : 0);
        return (NSInteger)((totalSlots + 2) / 3);
    }
    if (tableView == _filesTable) {
        if (section == 0) {
            return NSClassFromString(@"UIDocumentPickerViewController") ? 2 : 1;
        }
        return _localFiles.count > 0 ? (NSInteger)_localFiles.count : 1;
    }
    return (NSInteger)_filteredContacts.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (tableView == _filesTable && section == 1) {
        return MGLoc(@"Attach.LocalFilesHeader");
    }
    return nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == _galleryTable) {
        CGFloat w = tableView.bounds.size.width;
        if (w < 100.0f) w = 320.0f;
        CGFloat tileW = floorf((w - 4.0f) / 3.0f);
        return tileW + 2.0f;
    }
    if (tableView == _filesTable) {
        if (indexPath.section == 0) return 60.0f;
        return _localFiles.count > 0 ? 58.0f : 68.0f;
    }
    return 58.0f;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MGTheme *th = [MGTheme current];

    if (tableView == _galleryTable) {
        static NSString *rid = @"MGAttachMediaRow";
        MGAttachMediaRowCell *cell = [tableView dequeueReusableCellWithIdentifier:rid];
        if (!cell) {
            cell = [[[MGAttachMediaRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid] autorelease];
        }
        NSUInteger baseSlot = (NSUInteger)indexPath.row * 3;
        NSUInteger camOffset = _hasCamera ? 1 : 0;
        for (int i = 0; i < 3; ++i) {
            MGAttachMediaTile *tile = [cell.tiles objectAtIndex:(NSUInteger)i];
            tile.delegate = self;
            NSUInteger slot = baseSlot + (NSUInteger)i;
            if (_hasCamera && slot == 0) {
                tile.hidden = NO;
                [tile configureCameraMode:YES isVideo:NO duration:0.0 orderIndex:0 animated:NO];
            } else {
                NSUInteger assetIdx = slot - camOffset;
                if (assetIdx < _assets.count) {
                    tile.hidden = NO;
                    tile.assetIndex = assetIdx;
                    MGAttachAssetItem *it = [_assets objectAtIndex:assetIdx];
                    NSInteger ord = [self selectionOrderForItem:it];
                    [tile configureCameraMode:NO isVideo:it.isVideo duration:it.duration orderIndex:ord animated:NO];
                    [self loadThumbnailForItem:it intoTile:tile];
                } else {
                    tile.hidden = YES;
                    tile.imageView.image = nil;
                }
            }
        }
        return cell;
    }

    if (tableView == _filesTable) {
        if (indexPath.section == 0) {
            static NSString *aid = @"MGAttachFileAct";
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:aid];
            if (!cell) {
                cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:aid] autorelease];
                UIView *badge = [[[UIView alloc] initWithFrame:CGRectMake(14.0f, 10.0f, 40.0f, 40.0f)] autorelease];
                badge.tag = 201;
                badge.layer.cornerRadius = 20.0f;
                badge.layer.masksToBounds = YES;
                [cell.contentView addSubview:badge];
                UIImageView *iv = [[[UIImageView alloc] initWithFrame:badge.bounds] autorelease];
                iv.tag = 202;
                iv.contentMode = UIViewContentModeCenter;
                [badge addSubview:iv];
                UILabel *t = [[[UILabel alloc] initWithFrame:CGRectMake(66.0f, 10.0f, 220.0f, 21.0f)] autorelease];
                t.tag = 203;
                t.backgroundColor = [UIColor clearColor];
                t.autoresizingMask = UIViewAutoresizingFlexibleWidth;
                [cell.contentView addSubview:t];
                UILabel *s = [[[UILabel alloc] initWithFrame:CGRectMake(66.0f, 31.0f, 220.0f, 18.0f)] autorelease];
                s.tag = 204;
                s.backgroundColor = [UIColor clearColor];
                s.autoresizingMask = UIViewAutoresizingFlexibleWidth;
                [cell.contentView addSubview:s];
            }
            cell.backgroundColor = th.isDark
                ? [UIColor colorWithRed:0.16f green:0.16f blue:0.18f alpha:1.0f]
                : [UIColor whiteColor];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            UIView *badge = [cell.contentView viewWithTag:201];
            UIImageView *iv = (UIImageView *)[cell.contentView viewWithTag:202];
            UILabel *t = (UILabel *)[cell.contentView viewWithTag:203];
            UILabel *s = (UILabel *)[cell.contentView viewWithTag:204];
            t.textColor = th.primaryTextColor;
            t.font = [MGPlatform systemFontOfSize:16.0f semibold:YES];
            s.textColor = th.secondaryTextColor;
            s.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
            if (indexPath.row == 0) {
                badge.backgroundColor = [UIColor colorWithRed:0.0f green:0.53f blue:1.0f alpha:1.0f];
                [MGIconCatalog applyIcon:MGIconAttachPhoto size:20.0f color:[UIColor whiteColor] toImageView:iv];
                t.text = MGLoc(@"Attach.RawMediaTitle");
                s.text = MGLoc(@"Attach.RawMediaSubtitle");
            } else {
                badge.backgroundColor = [UIColor colorWithRed:0.58f green:0.35f blue:0.95f alpha:1.0f];
                [MGIconCatalog applyIcon:MGIconFolder size:20.0f color:[UIColor whiteColor] toImageView:iv];
                t.text = MGLoc(@"Attach.SystemFilesTitle");
                s.text = MGLoc(@"Attach.SystemFilesSubtitle");
            }
            return cell;
        }

        if (_localFiles.count == 0) {
            static NSString *eid = @"MGAttachNoFiles";
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:eid];
            if (!cell) {
                cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:eid] autorelease];
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            cell.backgroundColor = th.isDark
                ? [UIColor colorWithRed:0.16f green:0.16f blue:0.18f alpha:1.0f]
                : [UIColor whiteColor];
            cell.textLabel.text = MGLoc(@"Attach.NoFilesHint");
            cell.textLabel.textColor = th.secondaryTextColor;
            cell.textLabel.font = [MGPlatform systemFontOfSize:13.5f bold:NO];
            cell.textLabel.numberOfLines = 0;
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            return cell;
        }

        static NSString *fid = @"MGAttachLocalFile";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:fid];
        if (!cell) {
            cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:fid] autorelease];
            UIView *badge = [[[UIView alloc] initWithFrame:CGRectMake(14.0f, 9.0f, 40.0f, 40.0f)] autorelease];
            badge.tag = 301;
            badge.layer.cornerRadius = 10.0f;
            badge.layer.masksToBounds = YES;
            [cell.contentView addSubview:badge];
            UILabel *extL = [[[UILabel alloc] initWithFrame:badge.bounds] autorelease];
            extL.tag = 302;
            extL.textColor = [UIColor whiteColor];
            extL.backgroundColor = [UIColor clearColor];
            extL.textAlignment = NSTextAlignmentCenter;
            [badge addSubview:extL];
            UILabel *nameL = [[[UILabel alloc] initWithFrame:CGRectMake(66.0f, 9.0f, 230.0f, 21.0f)] autorelease];
            nameL.tag = 303;
            nameL.backgroundColor = [UIColor clearColor];
            nameL.lineBreakMode = NSLineBreakByTruncatingMiddle;
            nameL.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            [cell.contentView addSubview:nameL];
            UILabel *metaL = [[[UILabel alloc] initWithFrame:CGRectMake(66.0f, 30.0f, 230.0f, 18.0f)] autorelease];
            metaL.tag = 304;
            metaL.backgroundColor = [UIColor clearColor];
            metaL.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            [cell.contentView addSubview:metaL];
        }
        cell.backgroundColor = th.isDark
            ? [UIColor colorWithRed:0.16f green:0.16f blue:0.18f alpha:1.0f]
            : [UIColor whiteColor];
        NSString *path = [_localFiles objectAtIndex:(NSUInteger)indexPath.row];
        NSString *name = [path lastPathComponent];
        NSString *ext = [[name pathExtension] uppercaseString];
        if (!ext.length) ext = @"FILE";
        if (ext.length > 4) ext = [ext substringToIndex:4];
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
        unsigned long long sz = [[attrs objectForKey:NSFileSize] unsignedLongLongValue];
        UIView *badge = [cell.contentView viewWithTag:301];
        UILabel *extL = (UILabel *)[cell.contentView viewWithTag:302];
        UILabel *nameL = (UILabel *)[cell.contentView viewWithTag:303];
        UILabel *metaL = (UILabel *)[cell.contentView viewWithTag:304];
        badge.backgroundColor = MGAttachFileBadgeColor(ext);
        extL.text = ext;
        extL.font = [MGPlatform systemFontOfSize:10.0f bold:YES];
        nameL.text = name;
        nameL.textColor = th.primaryTextColor;
        nameL.font = [MGPlatform systemFontOfSize:15.5f semibold:NO];
        metaL.text = MGFormatFileSize(sz);
        metaL.textColor = th.secondaryTextColor;
        metaL.font = [MGPlatform systemFontOfSize:12.5f bold:NO];
        return cell;
    }

    /* Contacts */
    static NSString *cid = @"MGAttachContact";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
        MGAvatarView *av = [[[MGAvatarView alloc] initWithFrame:CGRectMake(14.0f, 9.0f, 40.0f, 40.0f)] autorelease];
        av.tag = 401;
        [cell.contentView addSubview:av];
        UILabel *nl = [[[UILabel alloc] initWithFrame:CGRectMake(66.0f, 9.0f, 230.0f, 21.0f)] autorelease];
        nl.tag = 402;
        nl.backgroundColor = [UIColor clearColor];
        nl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [cell.contentView addSubview:nl];
        UILabel *sl = [[[UILabel alloc] initWithFrame:CGRectMake(66.0f, 30.0f, 230.0f, 18.0f)] autorelease];
        sl.tag = 403;
        sl.backgroundColor = [UIColor clearColor];
        sl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [cell.contentView addSubview:sl];
    }
    cell.backgroundColor = [UIColor clearColor];
    MGDialogItem *d = [_filteredContacts objectAtIndex:(NSUInteger)indexPath.row];
    MGAvatarView *av = (MGAvatarView *)[cell.contentView viewWithTag:401];
    UILabel *nl = (UILabel *)[cell.contentView viewWithTag:402];
    UILabel *sl = (UILabel *)[cell.contentView viewWithTag:403];
    [av configureWithPeerId:d.peerId title:d.title online:d.online hasStory:NO];
    nl.text = d.title.length ? d.title : @"?";
    nl.textColor = th.primaryTextColor;
    nl.font = [MGPlatform systemFontOfSize:16.0f semibold:YES];
    NSString *sub = d.phone.length ? d.phone : (d.username.length ? [@"@" stringByAppendingString:d.username] : d.statusText);
    sl.text = sub.length ? sub : (MGAttachIsRu() ? @"Контакт" : @"Contact");
    sl.textColor = d.online ? th.accentColor : th.secondaryTextColor;
    sl.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (tableView == _filesTable) {
        if (indexPath.section == 0) {
            if (indexPath.row == 0) {
                void (^cb)(void) = [_onPickRawMedia copy];
                void (^legacy)(MGAttachmentOption) = [_legacyCompletion copy];
                [self dismiss];
                if (cb) { cb(); [cb release]; }
                else if (legacy) legacy(MGAttachmentOptionFile);
                [legacy release];
            } else {
                void (^cb)(void) = [_onPickSystemFiles copy];
                void (^legacy)(MGAttachmentOption) = [_legacyCompletion copy];
                [self dismiss];
                if (cb) { cb(); [cb release]; }
                else if (legacy) legacy(MGAttachmentOptionFile);
                [legacy release];
            }
            return;
        }
        if (_localFiles.count == 0) return;
        NSString *path = [[_localFiles objectAtIndex:(NSUInteger)indexPath.row] retain];
        void (^cb)(NSString *, BOOL, NSString *) = [_onPickFilePath copy];
        [self dismiss];
        if (cb) {
            cb(path, YES, @"");
            [cb release];
        }
        [path release];
        return;
    }

    if (tableView == _contactsTable) {
        if ((NSUInteger)indexPath.row >= _filteredContacts.count) return;
        MGDialogItem *d = [[_filteredContacts objectAtIndex:(NSUInteger)indexPath.row] retain];
        void (^cb)(MGDialogItem *, NSString *) = [_onPickContact copy];
        void (^legacy)(MGAttachmentOption) = [_legacyCompletion copy];
        [self dismiss];
        if (cb) {
            cb(d, @"");
            [cb release];
        } else if (legacy) {
            legacy(MGAttachmentOptionContact);
        }
        [legacy release];
        [d release];
    }
}

#pragma mark - UITextFieldDelegate

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == _captionField) {
        [self onSendSelectionTap];
        return NO;
    }
    [textField resignFirstResponder];
    return YES;
}

#pragma mark - Keyboard Handling

- (void)onKeyboardWillChange:(NSNotification *)n {
    CGRect kbEnd = [[n.userInfo objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = [self convertRect:kbEnd fromView:nil];
    CGFloat overlap = MAX(0.0f, CGRectGetMaxY(self.bounds) - local.origin.y);
    double dur = [[n.userInfo objectForKey:UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    if (dur <= 0.0) dur = 0.25;
    _keyboardHeight = overlap;
    [UIView animateWithDuration:dur animations:^{
        [self setNeedsLayout];
        [self layoutIfNeeded];
    }];
}

- (void)onKeyboardWillHide:(NSNotification *)n {
    double dur = [[n.userInfo objectForKey:UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    if (dur <= 0.0) dur = 0.22;
    _keyboardHeight = 0.0f;
    [UIView animateWithDuration:dur animations:^{
        [self setNeedsLayout];
        [self layoutIfNeeded];
    }];
}

#pragma mark - Drag / Expand / Dismiss Physics (AttachmentContainer)

- (UIScrollView *)activeScrollView {
    if (_activeTab == MGAttachmentTabGallery) return _galleryTable;
    if (_activeTab == MGAttachmentTabFile) return _filesTable;
    return _contactsTable;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gr {
    if (![gr isKindOfClass:[UIPanGestureRecognizer class]]) return YES;
    UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gr;
    CGPoint pt = [pan locationInView:_sheetContainer];
    CGPoint vel = [pan velocityInView:_sheetContainer];
    if (fabsf((float)vel.x) > fabsf((float)vel.y)) return NO;

    /* Always allow dragging the header / grabber */
    if (pt.y <= 58.0f) return YES;

    UIScrollView *sv = [self activeScrollView];
    if (!sv || sv.hidden) return YES;
    if (!_expanded && vel.y < 0.0f) return YES;
    if (sv.contentOffset.y <= 0.5f && vel.y > 0.0f) return YES;
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gr shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    (void)gr; (void)other;
    return NO;
}

- (void)onSheetPan:(UIPanGestureRecognizer *)pan {
    CGRect b = self.bounds;
    CGFloat minY = [self expandedSheetTopForBounds:b];
    CGFloat collapsedY = MAX(minY, b.size.height - [self collapsedSheetHeightForBounds:b]);

    if (pan.state == UIGestureRecognizerStateBegan) {
        _panActive = YES;
        _panStartY = [pan locationInView:self].y;
        _panStartSheetY = _sheetContainer.frame.origin.y;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat dy = [pan locationInView:self].y - _panStartY;
        CGFloat nextY = _panStartSheetY + dy;
        if (nextY < minY) {
            /* Rubber-band above expanded top */
            CGFloat over = minY - nextY;
            nextY = minY - over * 0.22f;
        }
        CGRect f = _sheetContainer.frame;
        f.origin.y = nextY;
        f.size.height = MAX(200.0f, b.size.height - nextY + 40.0f);
        _sheetContainer.frame = f;
        [self setNeedsLayout];
        [self layoutIfNeeded];
        CGFloat prog = 1.0f;
        if (nextY > collapsedY) {
            prog = MAX(0.0f, 1.0f - (nextY - collapsedY) / MAX(120.0f, b.size.height - collapsedY));
        }
        _dimView.alpha = prog;
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        _panActive = NO;
        CGFloat curY = _sheetContainer.frame.origin.y;
        CGFloat vy = [pan velocityInView:self].y;

        if (vy > 650.0f && curY > minY + 40.0f) {
            [self dismiss];
            return;
        }
        if (vy < -550.0f) {
            _expanded = YES;
        } else if (curY > collapsedY + (b.size.height - collapsedY) * 0.36f) {
            [self dismiss];
            return;
        } else if (curY < (minY + collapsedY) * 0.5f) {
            _expanded = YES;
        } else {
            _expanded = NO;
        }

        [MGAnimation springDuration:0.38 damping:0.84f velocity:0.25f animations:^{
            _dimView.alpha = 1.0f;
            [self setNeedsLayout];
            [self layoutIfNeeded];
        } completion:nil];
    }
}

- (void)onDimTap {
    if ([_captionField isFirstResponder] || [_contactsSearchField isFirstResponder]) {
        [_captionField resignFirstResponder];
        [_contactsSearchField resignFirstResponder];
        return;
    }
    [self dismiss];
}

#pragma mark - Presentation & Dismissal

- (void)presentInView:(UIView *)host {
    UIView *target = host ? host : [[UIApplication sharedApplication] keyWindow];
    self.frame = target.bounds;
    [target addSubview:self];
    [target bringSubviewToFront:self];

    [self setNeedsLayout];
    [self layoutIfNeeded];

    CGRect finalFrame = _sheetContainer.frame;
    /* Animate via translation transform so internal subviews & glass pills never glitch during spring */
    CGFloat slideDist = MAX(200.0f, self.bounds.size.height - finalFrame.origin.y + 24.0f);
    _sheetContainer.transform = CGAffineTransformMakeTranslation(0.0f, slideDist);
    _dimView.alpha = 0.0f;

    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        _dimView.alpha = 1.0f;
    } completion:nil];

    [MGAnimation springDuration:0.42 damping:0.84f velocity:0.35f animations:^{
        _sheetContainer.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)dismiss {
    if (_dismissing) return;
    _dismissing = YES;
    self.userInteractionEnabled = NO;
    [_captionField resignFirstResponder];
    [_contactsSearchField resignFirstResponder];

    CGFloat slideDist = MAX(200.0f, self.bounds.size.height - _sheetContainer.frame.origin.y + 24.0f);

    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        _dimView.alpha = 0.0f;
        _sheetContainer.transform = CGAffineTransformMakeTranslation(0.0f, slideDist);
    } completion:^(BOOL fin) {
        (void)fin;
        [self removeFromSuperview];
    }];
}

+ (MGAttachmentSheet *)presentInView:(UIView *)host
                           hasCamera:(BOOL)hasCamera
                            contacts:(NSArray *)contacts {
    MGAttachmentSheet *sheet = [[MGAttachmentSheet alloc] initWithHasCamera:hasCamera contacts:contacts];
    [sheet presentInView:host];
    return [sheet autorelease];
}

+ (void)presentInView:(UIView *)host
           hasCamera:(BOOL)hasCamera
          completion:(void (^)(MGAttachmentOption option))completion {
    MGAttachmentSheet *sheet = [[MGAttachmentSheet alloc] initWithHasCamera:hasCamera contacts:nil];
    sheet->_legacyCompletion = [completion copy];
    [sheet presentInView:host];
    [sheet release];
}

@end
