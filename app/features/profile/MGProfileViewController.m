#import "MGProfileViewController.h"
#import "MGAlertSheet.h"
#import "MGAnimation.h"
#import "MGAvatarView.h"
#import "MGBubbleCache.h"
#import "MGChatViewController.h"
#import "MGIconCatalog.h"
#import "MGEmojiLabel.h"
#import "MGLiquidGlassView.h"
#import "MGMediaViewerView.h"
#import "MGMusicPlayer.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGSpring.h"
#import "MGTheme.h"
#import "MGVideoPlayerView.h"
#import "MGSettingsViewController.h"
#import <AVFoundation/AVFoundation.h>
#include "mg_qr.h"
#include <objc/message.h>

static void MGProfileEnableFullScreenLayout(UIViewController *vc) {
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

static UIColor *MGNFTPatternColor(UIImage *source, int64_t docId, int32_t color) {
    if (!source) return nil;
    static NSCache *sPatternCache = nil;
    if (!sPatternCache) {
        sPatternCache = [[NSCache alloc] init];
        [sPatternCache setCountLimit:64];
    }
    NSString *key = [NSString stringWithFormat:@"%lld_%d", (long long)docId, (int)color];
    UIColor *cached = [sPatternCache objectForKey:key];
    if (cached) return cached;

    CGSize tileSize = CGSizeMake(48.0f, 48.0f);
    UIGraphicsBeginImageContext(tileSize);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGContextSetAlpha(ctx, 0.78f);
        [source drawInRect:CGRectMake(0.0f, 0.0f, tileSize.width, tileSize.height)];
        if (color != 0) {
            CGContextSetBlendMode(ctx, kCGBlendModeSourceIn);
            CGContextSetRGBFillColor(ctx, ((color >> 16) & 255) / 255.0f,
                                     ((color >> 8) & 255) / 255.0f,
                                     (color & 255) / 255.0f, 1.0f);
            CGContextFillRect(ctx, CGRectMake(0.0f, 0.0f, tileSize.width, tileSize.height));
        }
    }
    UIImage *tile = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    UIColor *patCol = tile ? [UIColor colorWithPatternImage:tile] : nil;
    if (patCol) [sPatternCache setObject:patCol forKey:key];
    return patCol;
}

typedef enum {
    MGProfileActionMessage = 1,
    MGProfileActionMute,
    MGProfileActionCall,
    MGProfileActionSearch,
    MGProfileActionShare,
    MGProfileActionLeave,
    MGProfileActionSettings,
    MGProfileActionGift,
    MGProfileActionSetPhoto,
    MGProfileActionEdit
} MGProfileAction;

/* Tab kinds */
enum {
    MGProfileTabGifts = 0,
    MGProfileTabMedia = 1,
    MGProfileTabFiles = 2,
    MGProfileTabLinks = 3,
    MGProfileTabMusic = 4,
    MGProfileTabVoice = 5
};

#pragma mark - Helpers (Palette, DC Info, QR)

static CGFloat MGPixelSize(void) {
    CGFloat s = [UIScreen mainScreen].scale;
    return (s >= 1.0f) ? (1.0f / s) : 1.0f;
}

static UIFont *MGMediumFont(CGFloat size) {
    SEL wsel = NSSelectorFromString(@"systemFontOfSize:weight:");
    if ([UIFont respondsToSelector:wsel]) {
        typedef UIFont *(*WeightFn)(id, SEL, CGFloat, CGFloat);
        WeightFn fn = (WeightFn)objc_msgSend;
        UIFont *f = fn([UIFont class], wsel, size, (CGFloat)0.23);
        if (f) return f;
    }
    return [MGPlatform systemFontOfSize:size semibold:YES];
}

static UIColor *MGBlendColors(UIColor *a, UIColor *b, CGFloat t) {
    CGFloat ar = 0, ag = 0, ab = 0, aa = 1;
    CGFloat br = 0, bg = 0, bb = 0, ba = 1;
    if (![a getRed:&ar green:&ag blue:&ab alpha:&aa]) ar = ag = ab = 0.5f;
    if (![b getRed:&br green:&bg blue:&bb alpha:&ba]) br = bg = bb = 0.5f;
    return [UIColor colorWithRed:ar + (br - ar) * t
                           green:ag + (bg - ag) * t
                            blue:ab + (bb - ab) * t
                           alpha:1.0f];
}

static UIColor *MGNormPaletteColor(UIColor *c, BOOL isDark) {
    CGFloat h = 0, s = 0, b = 0, a = 1;
    if (![c getHue:&h saturation:&s brightness:&b alpha:&a]) {
        CGFloat r = 0, g = 0, bl = 0;
        if ([c getRed:&r green:&g blue:&bl alpha:&a]) {
            [[UIColor colorWithRed:r green:g blue:bl alpha:1.0f] getHue:&h saturation:&s brightness:&b alpha:&a];
        }
    }
    if (isDark) {
        CGFloat ns = MIN(0.76f, MAX(0.42f, s));
        return [UIColor colorWithHue:h saturation:ns brightness:0.32f alpha:1.0f];
    } else {
        CGFloat ns = MIN(0.46f, MAX(0.24f, s * 0.68f));
        return [UIColor colorWithHue:h saturation:ns brightness:0.95f alpha:1.0f];
    }
}

static void MGExtractSoftPalette(UIImage *avatarImg, int64_t peerId, BOOL isSaved, BOOL isDark,
                                 UIColor **outTop, UIColor **outMid, UIColor *baseBg) {
    (void)baseBg;
    UIColor *rawTop = nil, *rawBot = nil;
    if (avatarImg && avatarImg.CGImage) {
        const int sz = 24;
        uint8_t buf[24 * 24 * 4];
        memset(buf, 0, sizeof(buf));
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(buf, sz, sz, 8, sz * 4, cs,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(cs);
        if (ctx) {
            CGContextDrawImage(ctx, CGRectMake(0, 0, sz, sz), avatarImg.CGImage);
            CGContextRelease(ctx);
            double bW[12] = {0}, bR[12] = {0}, bG[12] = {0}, bB[12] = {0};
            for (int y = 0; y < sz; ++y) {
                for (int x = 0; x < sz; ++x) {
                    const uint8_t *p = &buf[(y * sz + x) * 4];
                    double r = p[0] / 255.0, g = p[1] / 255.0, b = p[2] / 255.0;
                    double mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
                    double d = mx - mn;
                    double sat = (mx > 0.01) ? (d / mx) : 0.0;
                    if (sat < 0.14 || mx < 0.12) continue;
                    double hue = 0.0;
                    if (d > 0.0001) {
                        if (mx == r) hue = (g - b) / d + (g < b ? 6.0 : 0.0);
                        else if (mx == g) hue = (b - r) / d + 2.0;
                        else hue = (r - g) / d + 4.0;
                        hue /= 6.0;
                    }
                    int bin = ((int)(hue * 12.0)) % 12;
                    if (bin < 0) bin += 12;
                    double w = sat * sat * (0.35 + mx);
                    bW[bin] += w;
                    bR[bin] += r * w;
                    bG[bin] += g * w;
                    bB[bin] += b * w;
                }
            }
            int best1 = -1, best2 = -1;
            for (int i = 0; i < 12; ++i) {
                if (bW[i] > 0.05 && (best1 < 0 || bW[i] > bW[best1])) best1 = i;
            }
            if (best1 >= 0) {
                rawTop = [UIColor colorWithRed:(CGFloat)(bR[best1] / bW[best1])
                                         green:(CGFloat)(bG[best1] / bW[best1])
                                          blue:(CGFloat)(bB[best1] / bW[best1])
                                         alpha:1.0f];
                for (int i = 0; i < 12; ++i) {
                    int dist = abs(i - best1);
                    if (dist > 6) dist = 12 - dist;
                    if (dist >= 2 && bW[i] > 0.04 && (best2 < 0 || bW[i] > bW[best2])) best2 = i;
                }
                if (best2 >= 0) {
                    rawBot = [UIColor colorWithRed:(CGFloat)(bR[best2] / bW[best2])
                                             green:(CGFloat)(bG[best2] / bW[best2])
                                              blue:(CGFloat)(bB[best2] / bW[best2])
                                             alpha:1.0f];
                } else {
                    CGFloat h = 0, s = 0, br = 0, al = 1;
                    [rawTop getHue:&h saturation:&s brightness:&br alpha:&al];
                    h = fmodf((float)h + 0.08f, 1.0f);
                    rawBot = [UIColor colorWithHue:h saturation:s brightness:br alpha:1.0f];
                }
            }
        }
    }
    if (!rawTop || !rawBot) {
        UIColor *aTop = nil, *aBot = nil;
        [MGAvatarView colorsForPeerId:peerId saved:isSaved top:&aTop bottom:&aBot];
        if (!rawTop) rawTop = aTop;
        if (!rawBot) rawBot = aBot;
    }
    *outTop = MGNormPaletteColor(rawTop, isDark);
    *outMid = MGNormPaletteColor(rawBot, isDark);
}

static NSString *MGDataCenterDescription(int32_t dcId) {
    switch (dcId) {
        case 1: return @"DC1, Miami, US";
        case 2: return @"DC2, Amsterdam, NL";
        case 3: return @"DC3, Miami, US";
        case 4: return @"DC4, Amsterdam, NL";
        case 5: return @"DC5, Singapore, SG";
        default: return nil;
    }
}

static UIImage *MGGenerateProfileQRImage(NSString *urlString, CGFloat dim) {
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

#pragma mark - QR Scanner View Controller

@interface MGProfileQRScannerController : UIViewController <AVCaptureMetadataOutputObjectsDelegate> {
    AVCaptureSession *_session;
    AVCaptureVideoPreviewLayer *_previewLayer;
    BOOL _handled;
    MGLiquidGlassView *_closePill;
    UIButton *_closeBtn;
    UILabel *_hintLabel;
    void (^_onScanString)(NSString *code);
}
@property (nonatomic, copy) void (^onScanString)(NSString *code);
@end

@implementation MGProfileQRScannerController
@synthesize onScanString = _onScanString;

- (void)dealloc {
    [_session stopRunning];
    [_session release];
    [_previewLayer release];
    [_closePill release];
    [_closeBtn release];
    [_hintLabel release];
    [_onScanString release];
    [super dealloc];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];

    Class metaCls = NSClassFromString(@"AVCaptureMetadataOutput");
    if (metaCls && [AVCaptureDevice devicesWithMediaType:AVMediaTypeVideo].count > 0) {
        AVCaptureDevice *dev = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
        AVCaptureDeviceInput *inp = [AVCaptureDeviceInput deviceInputWithDevice:dev error:NULL];
        if (inp) {
            _session = [[AVCaptureSession alloc] init];
            if ([_session canAddInput:inp]) [_session addInput:inp];
            id out = [[[metaCls alloc] init] autorelease];
            if ([_session canAddOutput:out]) {
                [_session addOutput:out];
                [out setMetadataObjectsDelegate:self queue:dispatch_get_main_queue()];
                NSArray *types = [out availableMetadataObjectTypes];
                if ([types containsObject:@"org.iso.QRCode"]) {
                    [out setMetadataObjectTypes:[NSArray arrayWithObject:@"org.iso.QRCode"]];
                }
            }
            _previewLayer = [[AVCaptureVideoPreviewLayer layerWithSession:_session] retain];
            _previewLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
            _previewLayer.frame = self.view.bounds;
            [self.view.layer addSublayer:_previewLayer];
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                [_session startRunning];
            });
        }
    }

    _closePill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _closePill.pillShape = YES;
    _closePill.darkMediaStyle = YES;
    [_closePill applyTheme];
    [self.view addSubview:_closePill];

    _closeBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [MGIconCatalog applyIcon:MGIconClose size:18.0f color:[UIColor whiteColor] toButton:_closeBtn];
    [_closeBtn addTarget:self action:@selector(onClose) forControlEvents:UIControlEventTouchUpInside];
    [_closePill.contentView addSubview:_closeBtn];

    _hintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _hintLabel.text = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"]
        ? @"Наведите камеру на QR-код" : @"Point camera at a QR code";
    _hintLabel.font = [MGPlatform systemFontOfSize:15.0f semibold:YES];
    _hintLabel.textColor = [UIColor whiteColor];
    _hintLabel.textAlignment = NSTextAlignmentCenter;
    _hintLabel.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.45f];
    _hintLabel.layer.cornerRadius = 16.0f;
    _hintLabel.layer.masksToBounds = YES;
    [self.view addSubview:_hintLabel];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _previewLayer.frame = self.view.bounds;
    CGFloat topY = [MGPlatform topBarOriginYForView:self.view];
    _closePill.frame = CGRectMake(14.0f, topY, 40.0f, 40.0f);
    _closeBtn.frame = _closePill.bounds;
    _hintLabel.frame = CGRectMake((self.view.bounds.size.width - 250.0f) * 0.5f,
                                  self.view.bounds.size.height - 92.0f, 250.0f, 34.0f);
}

- (void)onClose {
    [_session stopRunning];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)captureOutput:(AVCaptureOutput *)captureOutput didOutputMetadataObjects:(NSArray *)metadataObjects fromConnection:(AVCaptureConnection *)connection {
    (void)captureOutput; (void)connection;
    if (_handled || metadataObjects.count == 0) return;
    id obj = [metadataObjects objectAtIndex:0];
    if ([obj respondsToSelector:@selector(stringValue)]) {
        NSString *val = [obj stringValue];
        if (val.length) {
            _handled = YES;
            [_session stopRunning];
            void (^cb)(NSString *) = [[_onScanString copy] autorelease];
            [self dismissViewControllerAnimated:YES completion:^{
                if (cb) cb(val);
            }];
        }
    }
}

@end

#pragma mark - In-Chat Search Controller

@interface MGProfileChatSearchController : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate> {
    MGDialogItem *_dialog;
    NSArray *_results;
    BOOL _searching;
    MGLiquidGlassView *_topGlass;
    UIButton *_backBtn;
    UITextField *_searchField;
    UITableView *_tableView;
    UILabel *_emptyLabel;
    UIActivityIndicatorView *_spinner;
    void (^_onPickMessage)(MGMessageItem *msg);
}
@property (nonatomic, copy) void (^onPickMessage)(MGMessageItem *msg);
- (id)initWithDialog:(MGDialogItem *)dialog;
@end

@implementation MGProfileChatSearchController
@synthesize onPickMessage = _onPickMessage;

- (id)initWithDialog:(MGDialogItem *)dialog {
    self = [super init];
    if (self) {
        _dialog = [dialog retain];
        _results = [[NSArray alloc] init];
    }
    return self;
}

- (void)dealloc {
    [_dialog release];
    [_results release];
    [_topGlass release];
    [_backBtn release];
    [_searchField release];
    [_tableView release];
    [_emptyLabel release];
    [_spinner release];
    [_onPickMessage release];
    [super dealloc];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    MGTheme *th = [MGTheme current];
    self.view.backgroundColor = th.groupedBackgroundColor;

    _tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.backgroundColor = [UIColor clearColor];
    _tableView.separatorColor = th.separatorColor;
    if ([_tableView respondsToSelector:@selector(setKeyboardDismissMode:)]) {
        [_tableView setValue:[NSNumber numberWithInteger:1] forKey:@"keyboardDismissMode"];
    }
    [MGPlatform disableAutomaticInsetsForScrollView:_tableView inViewController:self];
    [self.view addSubview:_tableView];

    _emptyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _emptyLabel.text = MGLoc(@"Profile.SearchPlaceholder");
    _emptyLabel.font = [MGPlatform systemFontOfSize:14.5f bold:NO];
    _emptyLabel.textColor = th.secondaryTextColor;
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_emptyLabel];

    _topGlass = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _topGlass.pillShape = YES;
    [_topGlass applyTheme];
    [self.view addSubview:_topGlass];

    _backBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [MGIconCatalog applyIcon:MGIconBack size:20.0f color:th.primaryTextColor toButton:_backBtn];
    [_backBtn addTarget:self action:@selector(onClose) forControlEvents:UIControlEventTouchUpInside];
    [_topGlass.contentView addSubview:_backBtn];

    _searchField = [[UITextField alloc] initWithFrame:CGRectZero];
    _searchField.placeholder = MGLoc(@"Profile.SearchPlaceholder");
    _searchField.font = [MGPlatform systemFontOfSize:15.5f bold:NO];
    _searchField.textColor = th.primaryTextColor;
    _searchField.returnKeyType = UIReturnKeySearch;
    _searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _searchField.delegate = self;
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_searchField];
    [_topGlass.contentView addSubview:_searchField];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:(th.isDark ? UIActivityIndicatorViewStyleWhite : UIActivityIndicatorViewStyleGray)];
    _spinner.hidesWhenStopped = YES;
    [_topGlass.contentView addSubview:_spinner];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [_searchField becomeFirstResponder];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    CGFloat topY = [MGPlatform topBarOriginYForView:self.view];
    CGFloat side = 12.0f;
    CGFloat barH = 42.0f;
    _topGlass.frame = CGRectMake(side, topY, b.size.width - side * 2.0f, barH);
    _backBtn.frame = CGRectMake(4.0f, 1.0f, 38.0f, barH - 2.0f);
    _spinner.center = CGPointMake(_topGlass.bounds.size.width - 22.0f, barH * 0.5f);
    _searchField.frame = CGRectMake(44.0f, 2.0f, _topGlass.bounds.size.width - 78.0f, barH - 4.0f);

    _tableView.frame = b;
    UIEdgeInsets ins = UIEdgeInsetsMake(topY + barH + 8.0f, 0.0f, 16.0f, 0.0f);
    _tableView.contentInset = ins;
    _tableView.scrollIndicatorInsets = ins;
    _emptyLabel.frame = CGRectMake(24.0f, topY + barH + 60.0f, b.size.width - 48.0f, 24.0f);
}

- (void)onClose {
    [_searchField resignFirstResponder];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    (void)textField;
    [self runSearch];
    return YES;
}

- (void)runSearch {
    NSString *q = [_searchField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!q.length || _searching) return;
    _searching = YES;
    [_spinner startAnimating];
    _emptyLabel.hidden = YES;
    [[MGSession shared] loadSharedMediaForDialog:_dialog filterKind:-1 query:q offsetId:0 limit:50 completion:^(NSArray *messages, int32_t totalCount, NSString *error) {
        (void)totalCount;
        _searching = NO;
        [_spinner stopAnimating];
        if (!error.length && messages) {
            [_results release];
            _results = [messages retain];
        }
        _emptyLabel.hidden = (_results.count > 0);
        if (_results.count == 0) _emptyLabel.text = error.length ? error : MGLoc(@"Profile.NoSharedItems");
        [_tableView reloadData];
    }];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return (NSInteger)_results.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)indexPath;
    return 62.0f;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"MGSearchHitCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid] autorelease];
        cell.backgroundColor = [UIColor clearColor];
        cell.contentView.backgroundColor = [UIColor clearColor];
        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.detailTextLabel.backgroundColor = [UIColor clearColor];
        cell.textLabel.font = [MGPlatform systemFontOfSize:14.5f semibold:YES];
        cell.detailTextLabel.font = [MGPlatform systemFontOfSize:13.5f bold:NO];
    }
    MGTheme *th = [MGTheme current];
    cell.textLabel.textColor = th.primaryTextColor;
    cell.detailTextLabel.textColor = th.secondaryTextColor;

    MGMessageItem *m = [_results objectAtIndex:(NSUInteger)indexPath.row];
    NSString *who = m.senderName.length ? m.senderName : (m.outgoing ? MGLoc(@"Common.You") : _dialog.title);
    cell.textLabel.text = [NSString stringWithFormat:@"%@ · %@", who ? who : @"", m.formattedTime ? m.formattedTime : @""];
    cell.detailTextLabel.text = m.text.length ? m.text : (m.docFileName.length ? m.docFileName : MGLoc(@"Media.File"));
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    MGMessageItem *m = [_results objectAtIndex:(NSUInteger)indexPath.row];
    void (^pick)(MGMessageItem *) = [[_onPickMessage copy] autorelease];
    [_searchField resignFirstResponder];
    [self dismissViewControllerAnimated:YES completion:^{
        if (pick) pick(m);
    }];
}

@end

#pragma mark - Media Grid Cell (3 items per row)

@interface MGProfileMediaGridCell : UITableViewCell {
    NSMutableArray *_tileButtons;
    NSMutableArray *_tileImages;
    NSMutableArray *_durationPills;
    NSArray *_boundItems;
    void (^_onTapIndex)(NSUInteger col);
}
@property (nonatomic, copy) void (^onTapIndex)(NSUInteger col);
- (void)configureWithItems:(NSArray *)items width:(CGFloat)width;
@end

@implementation MGProfileMediaGridCell
@synthesize onTapIndex = _onTapIndex;

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        _tileButtons = [[NSMutableArray alloc] initWithCapacity:3];
        _tileImages = [[NSMutableArray alloc] initWithCapacity:3];
        _durationPills = [[NSMutableArray alloc] initWithCapacity:3];
        for (NSUInteger i = 0; i < 3; ++i) {
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.tag = (NSInteger)i;
            btn.clipsToBounds = YES;
            [btn addTarget:self action:@selector(onTileTap:) forControlEvents:UIControlEventTouchUpInside];

            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectZero];
            iv.contentMode = UIViewContentModeScaleAspectFill;
            iv.clipsToBounds = YES;
            iv.userInteractionEnabled = NO;
            [btn addSubview:iv];

            UILabel *dur = [[UILabel alloc] initWithFrame:CGRectZero];
            dur.font = [MGPlatform systemFontOfSize:10.5f semibold:YES];
            dur.textColor = [UIColor whiteColor];
            dur.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.56f];
            dur.textAlignment = NSTextAlignmentCenter;
            dur.layer.cornerRadius = 5.0f;
            dur.layer.masksToBounds = YES;
            dur.hidden = YES;
            dur.userInteractionEnabled = NO;
            [btn addSubview:dur];

            [self.contentView addSubview:btn];
            [_tileButtons addObject:btn];
            [_tileImages addObject:iv];
            [_durationPills addObject:dur];
            [iv release];
            [dur release];
        }
    }
    return self;
}

- (void)dealloc {
    [_tileButtons release];
    [_tileImages release];
    [_durationPills release];
    [_boundItems release];
    [_onTapIndex release];
    [super dealloc];
}

- (void)onTileTap:(UIButton *)sender {
    if (_onTapIndex) _onTapIndex((NSUInteger)sender.tag);
}

- (void)configureWithItems:(NSArray *)items width:(CGFloat)width {
    [_boundItems release];
    _boundItems = [items retain];
    MGTheme *th = [MGTheme current];
    CGFloat gap = 1.5f;
    CGFloat tileSz = floorf((width - gap * 2.0f) / 3.0f);
    for (NSUInteger i = 0; i < 3; ++i) {
        UIButton *btn = [_tileButtons objectAtIndex:i];
        UIImageView *iv = [_tileImages objectAtIndex:i];
        UILabel *dur = [_durationPills objectAtIndex:i];
        if (i >= items.count) {
            btn.hidden = YES;
            iv.image = nil;
            continue;
        }
        btn.hidden = NO;
        CGFloat x = (CGFloat)i * (tileSz + gap);
        CGFloat w = (i == 2) ? (width - x) : tileSz;
        btn.frame = CGRectMake(x, 0.0f, w, tileSz);
        iv.frame = btn.bounds;

        MGMessageItem *msg = [items objectAtIndex:i];
        MGSession *sess = [MGSession shared];
        UIImage *img = [sess cachedTileImageForMessage:msg size:CGSizeMake(tileSz, tileSz)];
        if (img) {
            iv.image = img;
            iv.backgroundColor = [UIColor clearColor];
        } else {
            iv.image = nil;
            iv.backgroundColor = [UIColor colorWithWhite:(th.isDark ? 0.16f : 0.88f) alpha:0.65f];
        }
        [sess downloadGridTileForMessage:msg];

        if (msg.mediaType == 2 || msg.mediaType == 8 || msg.mediaType == 5) {
            dur.hidden = NO;
            if (msg.mediaType == 5) {
                dur.text = @"GIF";
            } else {
                int32_t sec = MAX(0, msg.docDuration);
                dur.text = [NSString stringWithFormat:@"▶ %d:%02d", sec / 60, sec % 60];
            }
            CGSize dsz = [dur.text sizeWithFont:dur.font];
            dur.frame = CGRectMake(5.0f, tileSz - 21.0f, dsz.width + 10.0f, 16.0f);
        } else {
            dur.hidden = YES;
        }
    }
}

@end

#pragma mark - Gifts Grid Cell (3 items per row)

@interface MGProfileGiftGridCell : UITableViewCell {
    NSMutableArray *_cardButtons;
    NSMutableArray *_giftImages;
    NSMutableArray *_giftPatterns;
    NSMutableArray *_giftEmojis;
    NSMutableArray *_senderAvatars;
    NSMutableArray *_pinBadges;
    NSMutableArray *_starBadges;
    NSMutableArray *_backdropGradients;
    void (^_onTapIndex)(NSUInteger col);
}
@property (nonatomic, copy) void (^onTapIndex)(NSUInteger col);
- (void)configureWithGifts:(NSArray *)gifts width:(CGFloat)width;
@end

@implementation MGProfileGiftGridCell
@synthesize onTapIndex = _onTapIndex;

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        _cardButtons = [[NSMutableArray alloc] initWithCapacity:3];
        _giftImages = [[NSMutableArray alloc] initWithCapacity:3];
        _giftPatterns = [[NSMutableArray alloc] initWithCapacity:3];
        _giftEmojis = [[NSMutableArray alloc] initWithCapacity:3];
        _senderAvatars = [[NSMutableArray alloc] initWithCapacity:3];
        _pinBadges = [[NSMutableArray alloc] initWithCapacity:3];
        _starBadges = [[NSMutableArray alloc] initWithCapacity:3];
        _backdropGradients = [[NSMutableArray alloc] initWithCapacity:3];

        for (NSUInteger i = 0; i < 3; ++i) {
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.tag = (NSInteger)i;
            btn.layer.cornerRadius = 14.0f;
            btn.layer.masksToBounds = YES;
            [btn addTarget:self action:@selector(onGiftTap:) forControlEvents:UIControlEventTouchUpInside];

            CAGradientLayer *gradient = [CAGradientLayer layer];
            gradient.name = @"MGNFTBackdropGradient";
            gradient.startPoint = CGPointMake(0.15f, 0.0f);
            gradient.endPoint = CGPointMake(0.85f, 1.0f);
            gradient.hidden = YES;
            [btn.layer insertSublayer:gradient atIndex:0];
            [_backdropGradients addObject:gradient];

            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectZero];
            iv.contentMode = UIViewContentModeScaleAspectFit;
            iv.userInteractionEnabled = NO;
            [btn addSubview:iv];

            UIImageView *pattern = [[UIImageView alloc] initWithFrame:CGRectZero];
            pattern.contentMode = UIViewContentModeScaleAspectFill;
            pattern.clipsToBounds = YES;
            pattern.alpha = 0.24f;
            pattern.userInteractionEnabled = NO;
            [btn insertSubview:pattern belowSubview:iv];

            UILabel *em = [[UILabel alloc] initWithFrame:CGRectZero];
            em.textAlignment = NSTextAlignmentCenter;
            em.font = [MGPlatform systemFontOfSize:44.0f bold:NO];
            em.backgroundColor = [UIColor clearColor];
            em.userInteractionEnabled = NO;
            [btn addSubview:em];

            MGAvatarView *av = [[MGAvatarView alloc] initWithFrame:CGRectZero];
            av.userInteractionEnabled = NO;
            [btn addSubview:av];

            UIView *pinBadge = [[UIView alloc] initWithFrame:CGRectZero];
            pinBadge.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.28f];
            pinBadge.layer.cornerRadius = 12.0f;
            pinBadge.userInteractionEnabled = NO;
            UIImageView *pinIcon = [[UIImageView alloc] initWithFrame:CGRectMake(5.0f, 5.0f, 14.0f, 14.0f)];
            [MGIconCatalog applyIcon:MGIconPinned size:14.0f color:[UIColor whiteColor] toImageView:pinIcon];
            [pinBadge addSubview:pinIcon];
            [pinIcon release];
            [btn addSubview:pinBadge];

            UILabel *star = [[UILabel alloc] initWithFrame:CGRectZero];
            star.font = [MGPlatform systemFontOfSize:10.5f semibold:YES];
            star.textColor = [UIColor whiteColor];
            star.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.35f];
            star.textAlignment = NSTextAlignmentCenter;
            star.layer.cornerRadius = 7.0f;
            star.layer.masksToBounds = YES;
            star.userInteractionEnabled = NO;
            [btn addSubview:star];

            [MGAnimation attachPressBounceToButton:btn targetView:btn];
            [self.contentView addSubview:btn];
            [_cardButtons addObject:btn];
            [_giftImages addObject:iv];
            [_giftPatterns addObject:pattern];
            [_giftEmojis addObject:em];
            [_senderAvatars addObject:av];
            [_pinBadges addObject:pinBadge];
            [_starBadges addObject:star];
            [iv release];
            [pattern release];
            [em release];
            [av release];
            [pinBadge release];
            [star release];
        }
    }
    return self;
}

- (void)dealloc {
    [_cardButtons release];
    [_giftImages release];
    [_giftPatterns release];
    [_giftEmojis release];
    [_senderAvatars release];
    [_pinBadges release];
    [_starBadges release];
    [_backdropGradients release];
    [_onTapIndex release];
    [super dealloc];
}

- (void)onGiftTap:(UIButton *)sender {
    if (_onTapIndex) _onTapIndex((NSUInteger)sender.tag);
}

- (void)configureWithGifts:(NSArray *)gifts width:(CGFloat)width {
    MGTheme *th = [MGTheme current];
    CGFloat side = (width <= 320.0f) ? 10.0f : 12.0f;
    CGFloat gap = (width <= 320.0f) ? 6.0f : 8.0f;
    CGFloat cardSz = floorf((width - side * 2.0f - gap * 2.0f) / 3.0f);
    for (NSUInteger i = 0; i < 3; ++i) {
        UIButton *btn = [_cardButtons objectAtIndex:i];
        UIImageView *iv = [_giftImages objectAtIndex:i];
        UIImageView *pattern = [_giftPatterns objectAtIndex:i];
        UILabel *em = [_giftEmojis objectAtIndex:i];
        MGAvatarView *av = [_senderAvatars objectAtIndex:i];
        UIView *pinBadge = [_pinBadges objectAtIndex:i];
        UILabel *star = [_starBadges objectAtIndex:i];
        CAGradientLayer *gradient = [_backdropGradients objectAtIndex:i];
        if (i >= gifts.count) {
            btn.hidden = YES;
            iv.image = nil;
            pattern.image = nil;
            gradient.hidden = YES;
            continue;
        }
        btn.hidden = NO;
        MGStarGiftItem *g = [gifts objectAtIndex:i];
        if (g.isUnique) {
            int32_t bg = g.backdropCenterColor ? g.backdropCenterColor : g.backdropEdgeColor;
            if (bg) {
                btn.backgroundColor = [UIColor colorWithRed:((bg >> 16) & 0xff) / 255.0f
                                                      green:((bg >> 8) & 0xff) / 255.0f
                                                       blue:(bg & 0xff) / 255.0f alpha:1.0f];
            } else {
                btn.backgroundColor = th.isDark
                    ? [UIColor colorWithWhite:0.13f alpha:1.0f]
                    : [UIColor colorWithWhite:0.90f alpha:1.0f];
            }
            if (g.backdropCenterColor && g.backdropEdgeColor) {
                gradient.hidden = NO;
                gradient.frame = CGRectMake(0.0f, 0.0f, cardSz, cardSz);
                uint32_t c0 = (uint32_t)g.backdropEdgeColor;
                uint32_t c1 = (uint32_t)g.backdropCenterColor;
                gradient.colors = [NSArray arrayWithObjects:
                    (id)[UIColor colorWithRed:((c0 >> 16) & 255) / 255.0f green:((c0 >> 8) & 255) / 255.0f blue:(c0 & 255) / 255.0f alpha:1.0f].CGColor,
                    (id)[UIColor colorWithRed:((c1 >> 16) & 255) / 255.0f green:((c1 >> 8) & 255) / 255.0f blue:(c1 & 255) / 255.0f alpha:1.0f].CGColor, nil];
            } else {
                gradient.hidden = YES;
            }
            btn.layer.borderWidth = 1.0f;
            btn.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.35f].CGColor;
        } else {
            gradient.hidden = YES;
            btn.backgroundColor = th.isDark
                ? [UIColor colorWithWhite:1.0f alpha:0.08f]
                : [UIColor colorWithWhite:1.0f alpha:0.55f];
            btn.layer.borderWidth = 0.6f;
            btn.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:(th.isDark ? 0.10f : 0.65f)].CGColor;
        }

        CGFloat x = side + (CGFloat)i * (cardSz + gap);
        btn.frame = CGRectMake(x, 0.0f, cardSz, cardSz);
        if (!gradient.hidden) {
            gradient.frame = btn.bounds;
        }
        CGFloat imgSz = floorf(cardSz * 0.69f);
        iv.frame = CGRectMake((cardSz - imgSz) * 0.5f, (cardSz - imgSz) * 0.5f, imgSz, imgSz);
        em.frame = iv.frame;
        pattern.frame = btn.bounds;

        if (!g.nameHidden && g.fromId != 0) {
            av.hidden = NO;
            av.frame = CGRectMake(g.pinned ? 34.0f : 6.0f, 6.0f, 22.0f, 22.0f);
            [av configureWithPeerId:g.fromId title:(g.fromName.length ? g.fromName : @"?") online:NO hasStory:NO];
        } else {
            av.hidden = YES;
        }
        pinBadge.hidden = !g.pinned;
        pinBadge.frame = CGRectMake(6.0f, 6.0f, 24.0f, 24.0f);

        star.transform = CGAffineTransformIdentity;
        star.font = [MGPlatform systemFontOfSize:10.5f semibold:YES];
        if (g.isUnique && g.giftNum > 0) {
            star.hidden = NO;
            static NSNumberFormatter *giftNumberFormatter = nil;
            if (!giftNumberFormatter) {
                giftNumberFormatter = [[NSNumberFormatter alloc] init];
                giftNumberFormatter.numberStyle = NSNumberFormatterDecimalStyle;
                giftNumberFormatter.usesGroupingSeparator = YES;
                giftNumberFormatter.groupingSeparator = @",";
                giftNumberFormatter.groupingSize = 3;
            }
            star.text = [NSString stringWithFormat:@"#%@", [giftNumberFormatter stringFromNumber:[NSNumber numberWithInt:g.giftNum]]];
            star.font = [MGPlatform systemFontOfSize:10.0f semibold:YES];
            star.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.55f];
            star.textAlignment = NSTextAlignmentCenter;
            CGSize numberSize = [star.text sizeWithFont:star.font];
            CGFloat ribbonW = MIN(cardSz - 16.0f, numberSize.width + 12.0f);
            star.frame = CGRectMake(0.0f, 0.0f, ribbonW, 17.0f);
            star.layer.cornerRadius = 0.0f;
            CGFloat ribbonExtent = (ribbonW + 17.0f) * 0.7071f;
            star.center = CGPointMake(cardSz - ribbonExtent * 0.5f + 3.0f,
                                      ribbonExtent * 0.5f - 3.0f);
            star.transform = CGAffineTransformMakeRotation((CGFloat)(M_PI / 4.0));
        } else if (g.stars > 0) {
            star.hidden = NO;
            star.text = [NSString stringWithFormat:@"★ %lld", (long long)g.stars];
            star.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.35f];
            CGSize ssz = [star.text sizeWithFont:star.font];
            star.frame = CGRectMake(cardSz - ssz.width - 14.0f, cardSz - 20.0f, ssz.width + 8.0f, 14.0f);
        } else {
            star.hidden = YES;
        }

        UIImage *stImg = nil;
        UIImage *patternImg = nil;
        if (g.patternDoc && g.patternDoc.docId != 0) {
            MGSession *sess = [MGSession shared];
            NSString *patternPath = [sess cachedDocumentPathForMessage:g.patternDoc];
            if (patternPath && [[NSFileManager defaultManager] fileExistsAtPath:patternPath]) {
                patternImg = [MGSession decodeImageAtPath:patternPath];
            }
            if (!patternImg) {
                patternImg = [sess cachedThumbImageForMessage:g.patternDoc size:CGSizeMake(cardSz, cardSz) hasCaption:NO];
                [sess downloadThumbForMessage:g.patternDoc completion:nil];
            }
        }
        UIColor *patternCol = (g.isUnique && patternImg) ? MGNFTPatternColor(patternImg, g.patternDoc.docId, g.backdropPatternColor) : nil;
        pattern.image = nil;
        pattern.backgroundColor = patternCol ? patternCol : [UIColor clearColor];
        pattern.hidden = (patternCol == nil);
        if (g.stickerDoc && g.stickerDoc.docId != 0) {
            MGSession *sess = [MGSession shared];
            NSString *docP = [sess cachedDocumentPathForMessage:g.stickerDoc];
            if (docP && [[NSFileManager defaultManager] fileExistsAtPath:docP]) {
                stImg = [MGSession decodeImageAtPath:docP];
            }
            if (!stImg) {
                stImg = [sess cachedThumbImageForMessage:g.stickerDoc size:CGSizeMake(imgSz, imgSz) hasCaption:NO];
            }
            if (!stImg) {
                [sess downloadThumbForMessage:g.stickerDoc completion:nil];
                if ([[g.stickerDoc.docMime lowercaseString] isEqualToString:@"image/webp"]) {
                    [sess downloadDocumentForMessage:g.stickerDoc completion:nil];
                }
            }
        }
        if (stImg) {
            iv.hidden = NO;
            iv.image = stImg;
            em.hidden = YES;
        } else {
            iv.hidden = YES;
            iv.image = nil;
            em.hidden = NO;
            em.text = g.stickerDoc.docStickerAlt.length ? g.stickerDoc.docStickerAlt : @"🎁";
        }
    }
}

@end

#pragma mark - Shared Media List Cell (Files, Links, Music, Voice)

typedef enum {
    MGProfileSharedKindFile = 0,
    MGProfileSharedKindLink,
    MGProfileSharedKindMusic,
    MGProfileSharedKindVoice,
    MGProfileSharedKindVideo
} MGProfileSharedKind;

static UIColor *MGProfileSharedBadgeColor(MGProfileSharedKind kind) {
    switch (kind) {
        case MGProfileSharedKindFile:
            return [UIColor colorWithRed:0.0f green:(136.0f / 255.0f) blue:1.0f alpha:1.0f];
        case MGProfileSharedKindLink:
            return [UIColor colorWithRed:0.0f green:(178.0f / 255.0f) blue:(169.0f / 255.0f) alpha:1.0f];
        case MGProfileSharedKindMusic:
            return [UIColor colorWithRed:1.0f green:(84.0f / 255.0f) blue:(120.0f / 255.0f) alpha:1.0f];
        case MGProfileSharedKindVoice:
            return [UIColor colorWithRed:1.0f green:(149.0f / 255.0f) blue:0.0f alpha:1.0f];
        case MGProfileSharedKindVideo:
        default:
            return [UIColor colorWithRed:(142.0f / 255.0f) green:(108.0f / 255.0f) blue:1.0f alpha:1.0f];
    }
}

static MGIconKind MGProfileSharedIconKind(MGProfileSharedKind kind) {
    switch (kind) {
        case MGProfileSharedKindFile:  return MGIconFileDocument;
        case MGProfileSharedKindLink:  return MGIconGlobe;
        case MGProfileSharedKindMusic: return MGIconMusicPlay;
        case MGProfileSharedKindVoice: return MGIconMic;
        case MGProfileSharedKindVideo: return MGIconPlay;
    }
    return MGIconFileDocument;
}

static NSString *MGProfileSharedSizeString(int32_t bytes) {
    if (bytes <= 0) return @"";
    double b = (double)bytes;
    if (b < 1024.0) return [NSString stringWithFormat:@"%d B", (int)bytes];
    if (b < 1024.0 * 1024.0) return [NSString stringWithFormat:@"%.1f KB", b / 1024.0];
    if (b < 1024.0 * 1024.0 * 1024.0) return [NSString stringWithFormat:@"%.1f MB", b / (1024.0 * 1024.0)];
    return [NSString stringWithFormat:@"%.2f GB", b / (1024.0 * 1024.0 * 1024.0)];
}

static NSString *MGProfileSharedDateString(int32_t ts) {
    if (ts <= 0) return @"";
    time_t now = time(NULL);
    time_t t = (time_t)ts;
    struct tm nowTm, msgTm;
    localtime_r(&now, &nowTm);
    localtime_r(&t, &msgTm);
    if (nowTm.tm_year == msgTm.tm_year && nowTm.tm_yday == msgTm.tm_yday) {
        return [NSString stringWithFormat:@"%02d:%02d", msgTm.tm_hour, msgTm.tm_min];
    }
    static NSDateFormatter *sSameYearFmt = nil;
    static NSDateFormatter *sOldFmt = nil;
    if (!sSameYearFmt) {
        sSameYearFmt = [[NSDateFormatter alloc] init];
        sSameYearFmt.locale = [NSLocale currentLocale];
        sSameYearFmt.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"ddMMM" options:0 locale:sSameYearFmt.locale];
        sOldFmt = [[NSDateFormatter alloc] init];
        sOldFmt.locale = [NSLocale currentLocale];
        sOldFmt.dateFormat = @"dd.MM.yy";
    }
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)ts];
    if (nowTm.tm_year == msgTm.tm_year) {
        return [sSameYearFmt stringFromDate:date];
    }
    return [sOldFmt stringFromDate:date];
}

static void MGProfileSharedMusicMeta(MGMessageItem *m, NSString **outTitle, NSString **outArtist) {
    NSString *title = nil;
    NSString *artist = nil;
    if (m.text.length > 0) {
        NSRange tab = [m.text rangeOfString:@"\t"];
        if (tab.location != NSNotFound) {
            artist = [m.text substringToIndex:tab.location];
            title = [m.text substringFromIndex:tab.location + 1];
        } else {
            NSRange dash = [m.text rangeOfString:@" \u2014 "];
            if (dash.location == NSNotFound) dash = [m.text rangeOfString:@" - "];
            if (dash.location != NSNotFound) {
                artist = [m.text substringToIndex:dash.location];
                title = [m.text substringFromIndex:dash.location + dash.length];
            } else {
                title = m.text;
            }
        }
    }
    if (!title.length) {
        NSString *fn = [[MGSession shared] documentFileNameForMessage:m];
        if (!fn.length) fn = m.docFileName;
        if (fn.length) title = [fn stringByDeletingPathExtension];
    }
    if (!title.length) title = MGLoc(@"Media.Audio");
    if (outTitle) *outTitle = title;
    if (outArtist) *outArtist = artist ? artist : @"";
}

static NSString *MGProfileSharedLinkHost(NSString *text) {
    if (!text.length) return @"";
    NSString *lower = [text lowercaseString];
    NSRange start = [lower rangeOfString:@"https://"];
    if (start.location == NSNotFound) start = [lower rangeOfString:@"http://"];
    if (start.location == NSNotFound) return @"";
    NSString *rest = [text substringFromIndex:start.location];
    NSRange ws = [rest rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (ws.location != NSNotFound) rest = [rest substringToIndex:ws.location];
    NSURL *url = [NSURL URLWithString:rest];
    NSString *host = [url host];
    if (host.length) {
        if ([[host lowercaseString] hasPrefix:@"www."]) host = [host substringFromIndex:4];
        return host;
    }
    return @"";
}

@interface MGProfileSharedItemCell : UITableViewCell {
    UIImageView *_cardBgView;
    UIImageView *_highlightView;
    UIView *_iconBadge;
    UIImageView *_iconView;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    UIView *_sepView;
    CGFloat _cardSide;
    BOOL _isFirstRow;
    BOOL _isLastRow;
}
- (void)configureWithKind:(MGProfileSharedKind)kind
                    title:(NSString *)title
                 subtitle:(NSString *)subtitle
                  isFirst:(BOOL)isFirst
                   isLast:(BOOL)isLast
                sideInset:(CGFloat)sideInset;
@end

@implementation MGProfileSharedItemCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];

        _cardBgView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _cardBgView.userInteractionEnabled = NO;
        _cardBgView.contentMode = UIViewContentModeScaleToFill;
        [self.contentView addSubview:_cardBgView];

        _highlightView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _highlightView.userInteractionEnabled = NO;
        _highlightView.alpha = 0.0f;
        _highlightView.hidden = YES;
        [self.contentView addSubview:_highlightView];

        _iconBadge = [[UIView alloc] initWithFrame:CGRectZero];
        _iconBadge.userInteractionEnabled = NO;
        _iconBadge.layer.cornerRadius = 20.0f;
        _iconBadge.layer.masksToBounds = YES;
        [self.contentView addSubview:_iconBadge];

        _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _iconView.contentMode = UIViewContentModeCenter;
        _iconView.userInteractionEnabled = NO;
        [_iconBadge addSubview:_iconView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.userInteractionEnabled = NO;
        [self.contentView addSubview:_titleLabel];

        _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _subtitleLabel.backgroundColor = [UIColor clearColor];
        _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _subtitleLabel.userInteractionEnabled = NO;
        [self.contentView addSubview:_subtitleLabel];

        _sepView = [[UIView alloc] initWithFrame:CGRectZero];
        _sepView.userInteractionEnabled = NO;
        [self.contentView addSubview:_sepView];
    }
    return self;
}

- (void)dealloc {
    [_cardBgView release];
    [_highlightView release];
    [_iconBadge release];
    [_iconView release];
    [_titleLabel release];
    [_subtitleLabel release];
    [_sepView release];
    [super dealloc];
}

- (void)setHighlightVisible:(BOOL)visible animated:(BOOL)animated {
    if (visible) {
        _highlightView.hidden = NO;
        _highlightView.alpha = 1.0f;
        if (!MGIsReduceMotionEnabled()) {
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

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat h = self.contentView.bounds.size.height;
    CGFloat side = _cardSide;
    CGFloat topPad = _isFirstRow ? 10.0f : 0.0f;
    CGFloat bottomPad = _isLastRow ? 14.0f : 0.0f;
    CGFloat cardH = MAX(0.0f, h - topPad - bottomPad);
    CGRect cardFrame = CGRectMake(side, topPad, MAX(0.0f, w - side * 2.0f), cardH);
    _cardBgView.frame = cardFrame;
    _highlightView.frame = cardFrame;

    CGFloat badge = 40.0f;
    _iconBadge.frame = CGRectMake(CGRectGetMinX(cardFrame) + 14.0f,
                                  topPad + floorf((cardH - badge) * 0.5f),
                                  badge, badge);
    _iconBadge.layer.cornerRadius = badge * 0.5f;
    _iconView.frame = _iconBadge.bounds;

    CGFloat tx = CGRectGetMinX(cardFrame) + 14.0f + badge + 12.0f;
    CGFloat rightEdge = CGRectGetMaxX(cardFrame) - 14.0f;
    CGFloat tw = MAX(40.0f, rightEdge - tx);
    CGFloat cy = topPad + cardH * 0.5f;
    _titleLabel.frame = CGRectMake(tx, cy - 21.0f, tw, 21.0f);
    _subtitleLabel.frame = CGRectMake(tx, cy + 2.0f, tw, 18.0f);

    CGFloat hl = [MGPlatform hairlineWidth];
    _sepView.frame = CGRectMake(tx, topPad + cardH - hl, MAX(0.0f, rightEdge - tx), hl);
}

- (void)configureWithKind:(MGProfileSharedKind)kind
                    title:(NSString *)title
                 subtitle:(NSString *)subtitle
                  isFirst:(BOOL)isFirst
                   isLast:(BOOL)isLast
                sideInset:(CGFloat)sideInset {
    MGTheme *th = [MGTheme current];
    _isFirstRow = isFirst;
    _isLastRow = isLast;
    _cardSide = sideInset;

    UIImage *cardImg = [MGBubbleCache settingsCardImageFirst:isFirst last:isLast];
    _cardBgView.image = cardImg;
    if ([cardImg respondsToSelector:@selector(imageWithRenderingMode:)]) {
        _highlightView.image = [cardImg imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        _highlightView.tintColor = th.highlightedBackgroundColor;
        _highlightView.backgroundColor = [UIColor clearColor];
        _highlightView.layer.cornerRadius = 0.0f;
        _highlightView.layer.masksToBounds = NO;
    } else {
        _highlightView.image = nil;
        _highlightView.backgroundColor = [UIColor colorWithWhite:(th.isDark ? 1.0f : 0.0f) alpha:(th.isDark ? 0.08f : 0.06f)];
        _highlightView.layer.cornerRadius = (isFirst && isLast) ? 26.0f : 0.0f;
        _highlightView.layer.masksToBounds = YES;
    }
    _highlightView.alpha = 0.0f;
    _highlightView.hidden = YES;

    _iconBadge.backgroundColor = MGProfileSharedBadgeColor(kind);
    [_iconView setImage:[MGIconCatalog coloredIcon:MGProfileSharedIconKind(kind) size:20.0f color:[UIColor whiteColor]]];

    CGFloat titleSz = MAX(14.0f, [MGTheme listFontSize] - 1.0f);
    _titleLabel.font = [MGPlatform systemFontOfSize:titleSz semibold:YES];
    _titleLabel.text = title ? title : @"";
    _titleLabel.textColor = th.primaryTextColor;
    _subtitleLabel.font = [MGPlatform systemFontOfSize:MAX(12.0f, titleSz - 3.0f) bold:NO];
    _subtitleLabel.text = subtitle ? subtitle : @"";
    _subtitleLabel.textColor = th.secondaryTextColor;
    _sepView.backgroundColor = th.separatorColor;
    _sepView.hidden = isLast;
    [self setNeedsLayout];
}

@end

#pragma mark - Shared Media Empty State Cell

@interface MGProfileSharedEmptyCell : UITableViewCell {
    UIView *_badgeView;
    UIImageView *_iconView;
    UILabel *_messageLabel;
    UIActivityIndicatorView *_spinner;
}
- (void)configureWithText:(NSString *)text icon:(MGIconKind)iconKind loading:(BOOL)loading;
@end

@implementation MGProfileSharedEmptyCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];

        _badgeView = [[UIView alloc] initWithFrame:CGRectZero];
        _badgeView.layer.cornerRadius = 32.0f;
        _badgeView.layer.masksToBounds = YES;
        _badgeView.userInteractionEnabled = NO;
        [self.contentView addSubview:_badgeView];

        _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _iconView.contentMode = UIViewContentModeCenter;
        _iconView.userInteractionEnabled = NO;
        [_badgeView addSubview:_iconView];

        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
        _spinner.hidesWhenStopped = YES;
        [_badgeView addSubview:_spinner];

        _messageLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _messageLabel.textAlignment = NSTextAlignmentCenter;
        _messageLabel.numberOfLines = 2;
        _messageLabel.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_messageLabel];
    }
    return self;
}

- (void)dealloc {
    [_badgeView release];
    [_iconView release];
    [_messageLabel release];
    [_spinner release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat h = self.contentView.bounds.size.height;
    CGFloat badge = 64.0f;
    CGFloat blockH = badge + 14.0f + 24.0f;
    CGFloat top = MAX(18.0f, floorf((h - blockH) * 0.5f));
    _badgeView.frame = CGRectMake(floorf((w - badge) * 0.5f), top, badge, badge);
    _iconView.frame = _badgeView.bounds;
    _spinner.center = CGPointMake(badge * 0.5f, badge * 0.5f);
    _messageLabel.frame = CGRectMake(24.0f, top + badge + 12.0f, MAX(40.0f, w - 48.0f), 44.0f);
}

- (void)configureWithText:(NSString *)text icon:(MGIconKind)iconKind loading:(BOOL)loading {
    MGTheme *th = [MGTheme current];
    _badgeView.backgroundColor = [th.accentColor colorWithAlphaComponent:(th.isDark ? 0.20f : 0.11f)];
    _messageLabel.font = [MGPlatform systemFontOfSize:15.0f semibold:NO];
    _messageLabel.textColor = th.secondaryTextColor;
    _messageLabel.text = text ? text : @"";
    if (loading) {
        _iconView.hidden = YES;
        _iconView.image = nil;
        _spinner.activityIndicatorViewStyle = th.isDark ? UIActivityIndicatorViewStyleWhite : UIActivityIndicatorViewStyleGray;
        [_spinner startAnimating];
    } else {
        [_spinner stopAnimating];
        _iconView.hidden = NO;
        [_iconView setImage:[MGIconCatalog coloredIcon:iconKind size:26.0f color:th.accentColor]];
    }
    [self setNeedsLayout];
}

@end

#pragma mark - Profile View Controller

@interface MGProfileEmojiTitleView : UIView {
    NSString *_titleText;
    UIFont *_titleFont;
    UIColor *_titleColor;
    NSArray *_titleParts;
    CGFloat _titleWidth;
}
- (void)setTitleText:(NSString *)text font:(UIFont *)font color:(UIColor *)color;
- (CGFloat)titleWidth;
@end

@implementation MGProfileEmojiTitleView
- (void)dealloc {
    [_titleText release];
    [_titleFont release];
    [_titleColor release];
    [_titleParts release];
    [super dealloc];
}

- (CGFloat)titleWidth { return _titleWidth; }

- (void)setTitleText:(NSString *)text font:(UIFont *)font color:(UIColor *)color {
    if ((_titleText == text || [_titleText isEqualToString:text]) &&
        (_titleFont == font || [_titleFont isEqual:font]) &&
        (_titleColor == color || [_titleColor isEqual:color])) return;
    if (_titleText != text) {
        [_titleText release];
        _titleText = [text copy];
    }
    if (_titleFont != font) {
        [_titleFont release];
        _titleFont = [font retain];
    }
    if (_titleColor != color) {
        [_titleColor release];
        _titleColor = [color retain];
    }

    NSArray *runs = MGEmojiInlineRuns(_titleText);
    NSMutableArray *parts = [NSMutableArray array];
    NSUInteger cursor = 0;
    _titleWidth = 0.0f;
    for (NSDictionary *run in runs) {
        NSRange range = [[run objectForKey:@"range"] rangeValue];
        if (range.location > cursor) {
            NSString *plain = [_titleText substringWithRange:NSMakeRange(cursor, range.location - cursor)];
            CGSize size = [plain sizeWithFont:_titleFont];
            NSDictionary *part = [NSDictionary dictionaryWithObjectsAndKeys:
                                  plain, @"text",
                                  [NSNumber numberWithFloat:ceilf(size.width)], @"width", nil];
            [parts addObject:part];
            _titleWidth += ceilf(size.width);
        }
        UIImage *source = [run objectForKey:@"image"];
        CGFloat pxWidth = source.CGImage ? (CGFloat)CGImageGetWidth(source.CGImage) : 64.0f;
        if (pxWidth < 1.0f) pxWidth = 64.0f;
        UIImage *image = source.CGImage
            ? [UIImage imageWithCGImage:source.CGImage
                                  scale:(pxWidth / MAX(16.0f, _titleFont.pointSize))
                            orientation:UIImageOrientationUp]
            : source;
        CGFloat imageWidth = image ? image.size.width : _titleFont.pointSize;
        NSDictionary *part = [NSDictionary dictionaryWithObjectsAndKeys:
                              image ? image : [NSNull null], @"image",
                              [NSNumber numberWithFloat:imageWidth], @"width", nil];
        [parts addObject:part];
        _titleWidth += imageWidth;
        cursor = NSMaxRange(range);
    }
    if (cursor < _titleText.length) {
        NSString *plain = [_titleText substringFromIndex:cursor];
        CGSize size = [plain sizeWithFont:_titleFont];
        NSDictionary *part = [NSDictionary dictionaryWithObjectsAndKeys:
                              plain, @"text",
                              [NSNumber numberWithFloat:ceilf(size.width)], @"width", nil];
        [parts addObject:part];
        _titleWidth += ceilf(size.width);
    }
    [_titleParts release];
    _titleParts = [parts copy];
    [self.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];

    for (NSDictionary *part in _titleParts) {
        UILabel *label = [part objectForKey:@"text"] ? [[[UILabel alloc] initWithFrame:CGRectZero] autorelease] : nil;
        if (label) {
            label.text = [part objectForKey:@"text"];
            label.font = _titleFont;
            label.textColor = _titleColor;
            label.backgroundColor = [UIColor clearColor];
            label.lineBreakMode = NSLineBreakByClipping;
            [self addSubview:label];
        } else {
            id value = [part objectForKey:@"image"];
            if (value != [NSNull null]) {
                UIImageView *imageView = [[[UIImageView alloc] initWithImage:value] autorelease];
                imageView.contentMode = UIViewContentModeScaleAspectFit;
                [self addSubview:imageView];
            }
        }
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat x = floorf((self.bounds.size.width - _titleWidth) * 0.5f);
    CGFloat y = floorf((self.bounds.size.height - _titleFont.lineHeight) * 0.5f);
    NSUInteger viewIndex = 0;
    for (NSDictionary *part in _titleParts) {
        CGFloat width = [[part objectForKey:@"width"] floatValue];
        UIView *view = [self.subviews objectAtIndex:viewIndex++];
        if ([part objectForKey:@"text"]) {
            view.frame = CGRectMake(x, y, width, _titleFont.lineHeight);
        } else {
            CGFloat side = MIN(_titleFont.pointSize, self.bounds.size.height);
            view.frame = CGRectMake(x, floorf((self.bounds.size.height - side) * 0.5f), width, side);
        }
        x += width;
    }
}
@end

@interface MGProfileViewController () <UITableViewDataSource, UITableViewDelegate, UIDocumentInteractionControllerDelegate> {
    MGDialogItem *_dialog;
    MGPeerFullInfo *_fullInfo;
    BOOL _isSelfProfile;
    BOOL _isSavedMessages;
    BOOL _isGroupChat;
    BOOL _isBroadcastChannel;
    BOOL _didLeavePeer;

    UITableView *_tableView;
    UIView *_headerBgView;
    CAGradientLayer *_headerGradLayer;
    UIView *_bodyBgView;
    UIView *_tableHeader;

    /* Sticky / collapsing top bar */
    UIView *_stickyTopBg;
    UIView *_stickyTopSep;
    MGLiquidGlassView *_backPill;
    UIButton *_backButton;
    MGLiquidGlassView *_morePill;
    UIButton *_moreButton;
    UILabel *_compactTitleLabel;
    UIImageView *_compactVerifiedBg;
    UIImageView *_compactVerifiedFg;
    UILabel *_compactSubtitleLabel;

    /* Profile Hero Header */
    MGAvatarView *_avatarView;
    UILabel *_nameLabel;
    MGProfileEmojiTitleView *_emojiTitleView;
    UIImageView *_nameVerifiedBg;
    UIImageView *_nameVerifiedFg;
    UILabel *_statusLabel;

    NSMutableArray *_actionCircles;
    NSMutableArray *_actionLabels;
    NSMutableArray *_actionButtons;
    NSMutableArray *_actionKinds;

    /* Saved Music Card */
    UIButton *_savedMusicCard;
    UIView *_musicDiscBadge;
    UILabel *_musicTitleLabel;
    UILabel *_musicArtistLabel;

    /* Personal Channel Card */
    UIView *_channelWrapper;
    UILabel *_channelHeaderLabel;
    UILabel *_channelSubsBadge;
    UIButton *_channelCard;
    MGAvatarView *_channelAvatar;
    UILabel *_channelNameLabel;
    UILabel *_channelDateLabel;
    UILabel *_channelPreviewLabel;

    /* Info Card */
    UIImageView *_infoCardBg;
    UILabel *_bioTitle;
    UILabel *_bioValue;
    UIView *_sepBio;
    UILabel *_usernameTitle;
    UILabel *_usernameValue;
    UIButton *_usernameBtn;
    UIButton *_qrButton;
    UIView *_sepUser;
    UILabel *_idTitle;
    UILabel *_idValue;
    UIImageView *_idCalIcon;
    UIButton *_idBtn;
    UIView *_sepId;
    UILabel *_bdayTitle;
    UILabel *_bdayValue;
    UIView *_sepBday;
    UILabel *_phoneTitle;
    UILabel *_phoneValue;
    UIButton *_phoneBtn;

    /* Add Contact Card */
    UIButton *_addContactBtn;
    UIImageView *_addContactIcon;
    UILabel *_addContactLabel;

    /* Sticky Shared Media Tabs */
    UIView *_tabsSectionView;
    MGLiquidGlassView *_tabsGlass;
    UIScrollView *_tabsScroll;
    UIView *_tabIndicator;
    UIView *_tabsBottomSep;
    UIColor *_stickyBgColor;
    CGFloat _lastAvFrac;
    CGFloat _lastBarFrac;
    NSMutableArray *_tabButtons;
    NSMutableArray *_tabKinds;
    CGFloat _tabsSlotY;
    CGFloat _heroGradientHeight;
    NSInteger _selectedTabKind; /* MGProfileTab... */
    BOOL _userPickedTab;

    NSMutableArray *_tabItems[6];
    int32_t _tabTotals[6];
    BOOL _tabLoading[6];
    BOOL _tabHasMore[6];
    BOOL _tabLoadedOnce[6];
    NSString *_giftsNextOffset;

    /* Floating Send Gift CTA + Date Pill + Toast + QR + Gift Detail Modal */
    UIButton *_sendGiftFloatingBtn;
    UIImageView *_dateBadgeBg;
    UILabel *_dateBadgeLabel;
    int32_t _lastDateBadgeMonthKey;
    NSString *_lastDateBadgeString;
    BOOL _tabsStuck;
    UILabel *_toastLabel;
    UIView *_qrOverlay;
    UIView *_qrCardView;
    NSString *_qrLinkString;
     UIView *_giftModalOverlay;
     UIView *_giftModalSheet;
     int64_t _giftModalFromId;
     uint8_t _giftModalFromType;
     NSString *_giftModalFromName;
    MGMusicMiniBar *_musicMiniBar;
    NSArray *_savedMusicTracks;
    UIView *_contactEditOverlay;
    UITextField *_contactFirstField;
    UITextField *_contactLastField;
    UIDocumentInteractionController *_docInteraction;
}
@end

@implementation MGProfileViewController

- (id)initSelfProfile {
    MGDialogItem *d = [[[MGDialogItem alloc] init] autorelease];
    d.peerId = [[MGSession shared] selfUserId];
    d.peerType = 1;
    d.title = [[MGSession shared] selfDisplayName];
    d.username = [[MGSession shared] selfUsername];
    d.phone = [[MGSession shared] selfPhone];
    d.online = YES;
    self = [self initWithDialog:d];
    if (self) {
        _isSelfProfile = YES;
        _isSavedMessages = NO;
    }
    return self;
}

- (id)initWithDialog:(MGDialogItem *)dialog {
    self = [super init];
    if (self) {
        _dialog = [dialog retain];
        _isSavedMessages = (dialog.peerId == [[MGSession shared] selfUserId] && dialog.peerId != 0) ||
                           [dialog.title isEqualToString:@"Saved Messages"] ||
                           [dialog.title isEqualToString:@"Избранное"];
        _isGroupChat = [dialog isGroupChat];
        _isBroadcastChannel = [dialog isBroadcastChannel];
        _selectedTabKind = MGProfileTabMedia;
        for (int i = 0; i < 6; ++i) {
            _tabItems[i] = [[NSMutableArray alloc] init];
            _tabHasMore[i] = YES;
        }
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_dialog release];
    [_fullInfo release];
    [_tableView release];
    [_headerBgView release];
    [_headerGradLayer release];
    [_bodyBgView release];
    [_tableHeader release];
    [_stickyTopBg release];
    [_stickyTopSep release];
    [_backPill release];
    [_backButton release];
    [_morePill release];
    [_moreButton release];
    [_compactTitleLabel release];
    [_compactVerifiedBg release];
    [_compactVerifiedFg release];
    [_compactSubtitleLabel release];
    [_avatarView release];
    [_nameLabel release];
    [_emojiTitleView release];
    [_nameVerifiedBg release];
    [_nameVerifiedFg release];
    [_statusLabel release];
    [_actionCircles release];
    [_actionLabels release];
    [_actionButtons release];
    [_actionKinds release];
    [_savedMusicCard release];
    [_musicDiscBadge release];
    [_musicTitleLabel release];
    [_musicArtistLabel release];
    [_channelWrapper release];
    [_channelHeaderLabel release];
    [_channelSubsBadge release];
    [_channelCard release];
    [_channelAvatar release];
    [_channelNameLabel release];
    [_channelDateLabel release];
    [_channelPreviewLabel release];
    [_infoCardBg release];
    [_bioTitle release];
    [_bioValue release];
    [_sepBio release];
    [_usernameTitle release];
    [_usernameValue release];
    [_usernameBtn release];
    [_qrButton release];
    [_sepUser release];
    [_idTitle release];
    [_idValue release];
    [_idCalIcon release];
    [_idBtn release];
    [_sepId release];
    [_bdayTitle release];
    [_bdayValue release];
    [_sepBday release];
    [_phoneTitle release];
    [_phoneValue release];
    [_phoneBtn release];
    [_addContactBtn release];
    [_addContactIcon release];
    [_addContactLabel release];
    [_tabsSectionView release];
    [_tabsGlass release];
    [_tabsScroll release];
    [_tabIndicator release];
    [_tabsBottomSep release];
    [_stickyBgColor release];
    [_tabButtons release];
    [_tabKinds release];
    for (int i = 0; i < 6; ++i) [_tabItems[i] release];
    [_giftsNextOffset release];
    [_sendGiftFloatingBtn release];
    [_dateBadgeBg release];
    [_dateBadgeLabel release];
    [_lastDateBadgeString release];
    [_toastLabel release];
    [_qrOverlay release];
    [_qrCardView release];
    [_qrLinkString release];
     [_giftModalOverlay release];
     [_giftModalSheet release];
     [_giftModalFromName release];
    [_musicMiniBar release];
    [_savedMusicTracks release];
    [_contactEditOverlay release];
    [_contactFirstField release];
    [_contactLastField release];
    [_docInteraction release];
    [super dealloc];
}

- (BOOL)isPeerVerified {
    if (_dialog.verified || (_fullInfo && _fullInfo.verified)) return YES;
    if (_dialog.peerId == 3768126556LL) return YES;
    NSString *u = _fullInfo.username.length ? _fullInfo.username : _dialog.username;
    if ([[u lowercaseString] isEqualToString:@"muragram_tg"]) return YES;
    return NO;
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

- (void)viewDidLoad {
    [super viewDidLoad];
    MGProfileEnableFullScreenLayout(self);
    MGTheme *th = [MGTheme current];
    self.view.backgroundColor = th.groupedBackgroundColor;

    /* Full-screen persistent soft color backdrop */
    _headerBgView = [[UIView alloc] initWithFrame:self.view.bounds];
    _headerBgView.userInteractionEnabled = NO;
    _headerGradLayer = [[CAGradientLayer layer] retain];
    _headerGradLayer.startPoint = CGPointMake(0.5f, 0.0f);
    _headerGradLayer.endPoint = CGPointMake(0.5f, 1.0f);
    [_headerBgView.layer addSublayer:_headerGradLayer];
    [self.view addSubview:_headerBgView];

    _tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.backgroundColor = [UIColor clearColor];
    [MGPlatform disableAutomaticInsetsForScrollView:_tableView inViewController:self];
    [self.view addSubview:_tableView];

    /* Table Header View */
    _tableHeader = [[UIView alloc] initWithFrame:CGRectZero];
    _tableHeader.backgroundColor = [UIColor clearColor];

    /* Clean grouped background behind body sections below action buttons */
    _bodyBgView = [[UIView alloc] initWithFrame:CGRectZero];
    _bodyBgView.userInteractionEnabled = NO;
    _bodyBgView.backgroundColor = th.groupedBackgroundColor;
    [_tableHeader addSubview:_bodyBgView];

    _avatarView = [[MGAvatarView alloc] initWithFrame:CGRectZero];
    [_avatarView configureWithPeerId:_dialog.peerId
                               title:(_isSavedMessages ? MGLoc(@"Settings.SavedMessages") : _dialog.title)
                              online:NO
                            hasStory:NO];
    [_tableHeader addSubview:_avatarView];

    _nameLabel = [[MGEmojiLabel alloc] initWithFrame:CGRectZero];
    _nameLabel.text = _isSavedMessages ? MGLoc(@"Settings.SavedMessages") : _dialog.title;
    _nameLabel.textAlignment = NSTextAlignmentCenter;
    _nameLabel.font = [MGPlatform systemFontOfSize:28.0f semibold:YES];
    _nameLabel.textColor = th.primaryTextColor;
    _nameLabel.backgroundColor = [UIColor clearColor];
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _nameLabel.hidden = YES;
    _emojiTitleView = [[MGProfileEmojiTitleView alloc] initWithFrame:CGRectZero];
    _emojiTitleView.backgroundColor = [UIColor clearColor];
    [_tableHeader addSubview:_emojiTitleView];

    _nameVerifiedBg = [[UIImageView alloc] initWithFrame:CGRectZero];
    _nameVerifiedBg.hidden = YES;
    [_tableHeader addSubview:_nameVerifiedBg];
    _nameVerifiedFg = [[UIImageView alloc] initWithFrame:CGRectZero];
    _nameVerifiedFg.hidden = YES;
    [_tableHeader addSubview:_nameVerifiedFg];

    _statusLabel = [[MGEmojiLabel alloc] initWithFrame:CGRectZero];
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _statusLabel.font = [MGPlatform systemFontOfSize:16.0f bold:NO];
    _statusLabel.backgroundColor = [UIColor clearColor];
    [_tableHeader addSubview:_statusLabel];

    _actionCircles = [[NSMutableArray alloc] initWithCapacity:4];
    _actionLabels = [[NSMutableArray alloc] initWithCapacity:4];
    _actionButtons = [[NSMutableArray alloc] initWithCapacity:4];
    _actionKinds = [[NSMutableArray alloc] initWithCapacity:4];
    [self rebuildActions];

    /* Saved Music Card */
    _savedMusicCard = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _savedMusicCard.layer.cornerRadius = 26.0f;
    _savedMusicCard.layer.masksToBounds = YES;
    _savedMusicCard.hidden = YES;
    [_savedMusicCard addTarget:self action:@selector(onTapSavedMusic) forControlEvents:UIControlEventTouchUpInside];
    UILongPressGestureRecognizer *musicLp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onLongPressSavedMusic:)];
    musicLp.minimumPressDuration = 0.40;
    [_savedMusicCard addGestureRecognizer:musicLp];
    [musicLp release];
    [_tableHeader addSubview:_savedMusicCard];

    _musicDiscBadge = [[UIView alloc] initWithFrame:CGRectZero];
    _musicDiscBadge.layer.cornerRadius = 21.0f;
    _musicDiscBadge.layer.masksToBounds = YES;
    _musicDiscBadge.userInteractionEnabled = NO;
    [_savedMusicCard addSubview:_musicDiscBadge];

    UIImageView *discIv = [[UIImageView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 42.0f, 42.0f)];
    discIv.tag = 55;
    discIv.contentMode = UIViewContentModeCenter;
    [_musicDiscBadge addSubview:discIv];
    [discIv release];

    _musicTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _musicTitleLabel.font = [MGPlatform systemFontOfSize:14.5f semibold:YES];
    _musicTitleLabel.backgroundColor = [UIColor clearColor];
    _musicTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _musicTitleLabel.userInteractionEnabled = NO;
    [_savedMusicCard addSubview:_musicTitleLabel];

    _musicArtistLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _musicArtistLabel.font = [MGPlatform systemFontOfSize:12.5f bold:NO];
    _musicArtistLabel.backgroundColor = [UIColor clearColor];
    _musicArtistLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _musicArtistLabel.userInteractionEnabled = NO;
    [_savedMusicCard addSubview:_musicArtistLabel];

    /* Personal Channel Card */
    _channelWrapper = [[UIView alloc] initWithFrame:CGRectZero];
    _channelWrapper.hidden = YES;
    [_tableHeader addSubview:_channelWrapper];

    _channelHeaderLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _channelHeaderLabel.text = MGLoc(@"Profile.Channel");
    _channelHeaderLabel.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
    _channelHeaderLabel.backgroundColor = [UIColor clearColor];
    [_channelWrapper addSubview:_channelHeaderLabel];

    _channelSubsBadge = [[UILabel alloc] initWithFrame:CGRectZero];
    _channelSubsBadge.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
    _channelSubsBadge.textAlignment = NSTextAlignmentRight;
    _channelSubsBadge.backgroundColor = [UIColor clearColor];
    [_channelWrapper addSubview:_channelSubsBadge];

    _channelCard = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _channelCard.layer.cornerRadius = 26.0f;
    _channelCard.layer.masksToBounds = YES;
    [_channelCard addTarget:self action:@selector(onTapPersonalChannel) forControlEvents:UIControlEventTouchUpInside];
    [_channelWrapper addSubview:_channelCard];

    _channelAvatar = [[MGAvatarView alloc] initWithFrame:CGRectZero];
    _channelAvatar.userInteractionEnabled = NO;
    [_channelCard addSubview:_channelAvatar];

    _channelNameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _channelNameLabel.font = [MGPlatform systemFontOfSize:16.0f semibold:YES];
    _channelNameLabel.backgroundColor = [UIColor clearColor];
    _channelNameLabel.userInteractionEnabled = NO;
    [_channelCard addSubview:_channelNameLabel];

    _channelDateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _channelDateLabel.font = [MGPlatform systemFontOfSize:14.0f bold:NO];
    _channelDateLabel.textAlignment = NSTextAlignmentRight;
    _channelDateLabel.backgroundColor = [UIColor clearColor];
    _channelDateLabel.userInteractionEnabled = NO;
    [_channelCard addSubview:_channelDateLabel];

    _channelPreviewLabel = [[MGEmojiLabel alloc] initWithFrame:CGRectZero];
    _channelPreviewLabel.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
    _channelPreviewLabel.backgroundColor = [UIColor clearColor];
    _channelPreviewLabel.userInteractionEnabled = NO;
    [_channelCard addSubview:_channelPreviewLabel];

    /* Info Card (Telegram-iOS v13.5 inset rounded r=26 card) */
    _infoCardBg = [[UIImageView alloc] initWithFrame:CGRectZero];
    _infoCardBg.userInteractionEnabled = YES;
    _infoCardBg.layer.cornerRadius = 26.0f;
    _infoCardBg.layer.masksToBounds = YES;
    [_tableHeader addSubview:_infoCardBg];

    _bioTitle = [[UILabel alloc] initWithFrame:CGRectZero];
    _bioTitle.text = MGLoc(@"Profile.Bio");
    _bioTitle.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
    _bioTitle.backgroundColor = [UIColor clearColor];
    [_infoCardBg addSubview:_bioTitle];

    _bioValue = [[MGEmojiLabel alloc] initWithFrame:CGRectZero];
    _bioValue.font = [MGPlatform systemFontOfSize:17.0f bold:NO];
    _bioValue.numberOfLines = 0;
    _bioValue.backgroundColor = [UIColor clearColor];
    [_infoCardBg addSubview:_bioValue];

    _sepBio = [[UIView alloc] initWithFrame:CGRectZero];
    [_infoCardBg addSubview:_sepBio];

    _usernameTitle = [[UILabel alloc] initWithFrame:CGRectZero];
    _usernameTitle.text = MGLoc(@"Profile.Username");
    _usernameTitle.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
    _usernameTitle.backgroundColor = [UIColor clearColor];
    [_infoCardBg addSubview:_usernameTitle];

    _usernameValue = [[UILabel alloc] initWithFrame:CGRectZero];
    _usernameValue.font = [MGPlatform systemFontOfSize:17.0f bold:NO];
    _usernameValue.backgroundColor = [UIColor clearColor];
    [_infoCardBg addSubview:_usernameValue];

    _usernameBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_usernameBtn addTarget:self action:@selector(onCopyUsername) forControlEvents:UIControlEventTouchUpInside];
    [_infoCardBg addSubview:_usernameBtn];

    _qrButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_qrButton addTarget:self action:@selector(onShowQR) forControlEvents:UIControlEventTouchUpInside];
    [_infoCardBg addSubview:_qrButton];

    _sepUser = [[UIView alloc] initWithFrame:CGRectZero];
    [_infoCardBg addSubview:_sepUser];

    _idTitle = [[UILabel alloc] initWithFrame:CGRectZero];
    _idTitle.text = MGLoc(@"Profile.UserId");
    _idTitle.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
    _idTitle.backgroundColor = [UIColor clearColor];
    [_infoCardBg addSubview:_idTitle];

    _idValue = [[UILabel alloc] initWithFrame:CGRectZero];
    _idValue.font = [MGPlatform systemFontOfSize:17.0f bold:NO];
    _idValue.backgroundColor = [UIColor clearColor];
    [_infoCardBg addSubview:_idValue];

    _idCalIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
    _idCalIcon.contentMode = UIViewContentModeScaleAspectFit;
    _idCalIcon.userInteractionEnabled = NO;
    [_infoCardBg addSubview:_idCalIcon];

    _idBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_idBtn addTarget:self action:@selector(onCopyId) forControlEvents:UIControlEventTouchUpInside];
    [_infoCardBg addSubview:_idBtn];

    _sepId = [[UIView alloc] initWithFrame:CGRectZero];
    [_infoCardBg addSubview:_sepId];

    _bdayTitle = [[UILabel alloc] initWithFrame:CGRectZero];
    _bdayTitle.text = MGLoc(@"Profile.Birthday");
    _bdayTitle.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
    _bdayTitle.backgroundColor = [UIColor clearColor];
    [_infoCardBg addSubview:_bdayTitle];

    _bdayValue = [[UILabel alloc] initWithFrame:CGRectZero];
    _bdayValue.font = [MGPlatform systemFontOfSize:17.0f bold:NO];
    _bdayValue.backgroundColor = [UIColor clearColor];
    [_infoCardBg addSubview:_bdayValue];

    _sepBday = [[UIView alloc] initWithFrame:CGRectZero];
    [_infoCardBg addSubview:_sepBday];

    _phoneTitle = [[UILabel alloc] initWithFrame:CGRectZero];
    _phoneTitle.text = MGLoc(@"Profile.Phone");
    _phoneTitle.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
    _phoneTitle.backgroundColor = [UIColor clearColor];
    [_infoCardBg addSubview:_phoneTitle];

    _phoneValue = [[UILabel alloc] initWithFrame:CGRectZero];
    _phoneValue.font = [MGPlatform systemFontOfSize:17.0f bold:NO];
    _phoneValue.backgroundColor = [UIColor clearColor];
    [_infoCardBg addSubview:_phoneValue];

    _phoneBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_phoneBtn addTarget:self action:@selector(onCopyPhone) forControlEvents:UIControlEventTouchUpInside];
    [_infoCardBg addSubview:_phoneBtn];

    /* Add Contact Card */
    _addContactBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _addContactBtn.layer.cornerRadius = 26.0f;
    _addContactBtn.layer.masksToBounds = YES;
    _addContactBtn.hidden = YES;
    [_addContactBtn addTarget:self action:@selector(onAddContactTap) forControlEvents:UIControlEventTouchUpInside];
    [_tableHeader addSubview:_addContactBtn];

    _addContactIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
    _addContactIcon.contentMode = UIViewContentModeScaleAspectFit;
    _addContactIcon.userInteractionEnabled = NO;
    [_addContactBtn addSubview:_addContactIcon];

    _addContactLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _addContactLabel.text = MGLoc(@"Profile.AddToContacts");
    _addContactLabel.font = [MGPlatform systemFontOfSize:15.5f semibold:YES];
    _addContactLabel.backgroundColor = [UIColor clearColor];
    _addContactLabel.userInteractionEnabled = NO;
    [_addContactBtn addSubview:_addContactLabel];

    /* Sticky Floating Glass Capsule Tabs (Telegram-iOS v13.5) */
    _tabsSectionView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44.0f)];
    _tabsSectionView.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_tabsSectionView];

    _tabsGlass = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _tabsGlass.tag = 987;
    _tabsGlass.pillShape = YES;
    _tabsGlass.cornerRadius = 22.0f;
    _tabsGlass.showsShadow = YES;
    _tabsGlass.backgroundColor = [UIColor clearColor];
    [_tabsSectionView addSubview:_tabsGlass];

    _tabsScroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
    _tabsScroll.showsHorizontalScrollIndicator = NO;
    _tabsScroll.backgroundColor = [UIColor clearColor];
    _tabsScroll.layer.masksToBounds = YES;
    [_tabsGlass.contentView addSubview:_tabsScroll];
    _lastAvFrac = -1.0f;
    _lastBarFrac = -1.0f;

    _tabIndicator = [[UIView alloc] initWithFrame:CGRectZero];
    _tabIndicator.layer.cornerRadius = 19.0f;
    _tabIndicator.layer.masksToBounds = YES;
    _tabIndicator.userInteractionEnabled = NO;
    [_tabsScroll addSubview:_tabIndicator];

    _tabsBottomSep = [[UIView alloc] initWithFrame:CGRectZero];
    _tabsBottomSep.userInteractionEnabled = NO;
    _tabsBottomSep.backgroundColor = th.separatorColor;
    _tabsBottomSep.hidden = YES;
    [_tabsSectionView addSubview:_tabsBottomSep];

    _tabButtons = [[NSMutableArray alloc] initWithCapacity:6];
    _tabKinds = [[NSMutableArray alloc] initWithCapacity:6];
    [self rebuildTabs];

    /* Sticky Collapsing Top Bar */
    _stickyTopBg = [[UIView alloc] initWithFrame:CGRectZero];
    _stickyTopBg.alpha = 0.0f;
    [self.view addSubview:_stickyTopBg];

    _stickyTopSep = [[UIView alloc] initWithFrame:CGRectZero];
    _stickyTopSep.userInteractionEnabled = NO;
    _stickyTopSep.backgroundColor = th.separatorColor;
    [_stickyTopBg addSubview:_stickyTopSep];

    _compactTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _compactTitleLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
    _compactTitleLabel.backgroundColor = [UIColor clearColor];
    _compactTitleLabel.alpha = 0.0f;
    [self.view addSubview:_compactTitleLabel];

    _compactVerifiedBg = [[UIImageView alloc] initWithFrame:CGRectZero];
    _compactVerifiedBg.hidden = YES;
    _compactVerifiedBg.alpha = 0.0f;
    [self.view addSubview:_compactVerifiedBg];
    _compactVerifiedFg = [[UIImageView alloc] initWithFrame:CGRectZero];
    _compactVerifiedFg.hidden = YES;
    _compactVerifiedFg.alpha = 0.0f;
    [self.view addSubview:_compactVerifiedFg];

    _compactSubtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _compactSubtitleLabel.font = [MGPlatform systemFontOfSize:12.5f bold:NO];
    _compactSubtitleLabel.backgroundColor = [UIColor clearColor];
    _compactSubtitleLabel.alpha = 0.0f;
    [self.view addSubview:_compactSubtitleLabel];

    _backPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _backPill.pillShape = YES;
    _backPill.showsShadow = YES;
    _backPill.darkMediaStyle = NO;
    [self.view addSubview:_backPill];

    _backButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _backButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_backButton addTarget:self action:@selector(onBack) forControlEvents:UIControlEventTouchUpInside];
    [_backPill.contentView addSubview:_backButton];
    [MGAnimation attachPressBounceToButton:_backButton targetView:_backPill];

    _morePill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _morePill.pillShape = YES;
    _morePill.showsShadow = YES;
    _morePill.darkMediaStyle = NO;
    [self.view addSubview:_morePill];

    _moreButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _moreButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_moreButton addTarget:self action:@selector(onMoreTap) forControlEvents:UIControlEventTouchUpInside];
    [_morePill.contentView addSubview:_moreButton];
    [MGAnimation attachPressBounceToButton:_moreButton targetView:_morePill];

    /* Floating Send Gift CTA hidden in read-only mode */
    _sendGiftFloatingBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _sendGiftFloatingBtn.hidden = YES;

    _musicMiniBar = [[MGMusicMiniBar alloc] initWithFrame:CGRectZero];
    _musicMiniBar.hidden = ![[MGMusicPlayer shared] isActive];
    [self.view addSubview:_musicMiniBar];

    _dateBadgeBg = [[UIImageView alloc] initWithFrame:CGRectZero];
    _dateBadgeBg.alpha = 0.0f;
    _dateBadgeBg.userInteractionEnabled = NO;
    [self.view addSubview:_dateBadgeBg];

    _dateBadgeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _dateBadgeLabel.font = [MGPlatform systemFontOfSize:12.5f semibold:YES];
    _dateBadgeLabel.textColor = [UIColor whiteColor];
    _dateBadgeLabel.textAlignment = NSTextAlignmentCenter;
    _dateBadgeLabel.backgroundColor = [UIColor clearColor];
    [_dateBadgeBg addSubview:_dateBadgeLabel];

    _toastLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _toastLabel.font = [MGPlatform systemFontOfSize:13.5f semibold:YES];
    _toastLabel.textColor = [UIColor whiteColor];
    _toastLabel.backgroundColor = [UIColor colorWithWhite:0.08f alpha:0.86f];
    _toastLabel.textAlignment = NSTextAlignmentCenter;
    _toastLabel.layer.cornerRadius = 16.0f;
    _toastLabel.layer.masksToBounds = YES;
    _toastLabel.alpha = 0.0f;
    _toastLabel.hidden = YES;
    [self.view addSubview:_toastLabel];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onDialogsUpdated) name:MGSessionDialogsDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onAvatarDownloaded:) name:MGSessionAvatarDidDownloadNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onMediaThumbDownloaded:) name:MGSessionPhotoDidDownloadNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onMediaThumbDownloaded:) name:MGSessionDocumentDidDownloadNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applyTheme) name:MGThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onLanguageChanged) name:MGLanguageDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onMusicPlayerChanged) name:MGMusicPlayerDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onMusicPlayerProgress) name:MGMusicPlayerProgressNotification object:nil];

    [self applyTheme];
    [self applyDisplayedData];

    if (_isSelfProfile && _dialog.peerId == 0) {
        _dialog.peerId = [[MGSession shared] selfUserId];
    }
    if (_dialog.peerId != 0) {
        if (!_isSavedMessages) {
            [[MGSession shared] loadFullInfoForDialog:_dialog completion:^(MGPeerFullInfo *info, NSString *error) {
                (void)error;
                if (!info) return;
                [_fullInfo release];
                _fullInfo = [info retain];
                [self applyDisplayedData];
                [self updateHeaderGradient];
                if (_fullInfo.stargiftsCount > 0 && !_tabLoadedOnce[MGProfileTabGifts]) {
                    [self loadGiftsReset:YES];
                }
            }];
        }
        if (!_isSelfProfile || _isSavedMessages) {
            [self loadMediaForTab:MGProfileTabMedia reset:YES];
        }
        if (!_isGroupChat && !_isBroadcastChannel && !_isSavedMessages) {
            if (!_isSelfProfile) {
                [self loadGiftsReset:YES];
            }
            /* The full-info response only carries the latest saved track. Self profiles need the playlist so the
               saved-music island can play through every track, exactly like the peer case. */
            [[MGSession shared] loadSavedMusicForDialog:_dialog offset:0 limit:50 completion:^(NSArray *tracks, int32_t totalCount, NSString *error) {
                (void)totalCount;
                if (!error.length && tracks.count > 0) {
                    [_savedMusicTracks release];
                    _savedMusicTracks = [tracks copy];
                    [self applyDisplayedData];
                }
            }];
        }
    }
}

- (void)onMusicPlayerChanged {
    _musicMiniBar.hidden = YES;
    [self updateMusicCardPlayState];
}

- (void)onAvatarDownloaded:(NSNotification *)note {
    NSNumber *p = note.object;
    if ([p isKindOfClass:[NSNumber class]] && p.longLongValue == _dialog.peerId) {
        [self updateHeaderGradient];
    }
}

- (void)onMediaThumbDownloaded:(NSNotification *)note {
    (void)note;
    if (_selectedTabKind != MGProfileTabMedia && _selectedTabKind != MGProfileTabGifts) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refreshVisibleGridCells) object:nil];
    [self performSelector:@selector(refreshVisibleGridCells) withObject:nil afterDelay:0.06];
}

- (void)refreshVisibleGridCells {
    if (_selectedTabKind != MGProfileTabMedia && _selectedTabKind != MGProfileTabGifts) return;
    NSArray *items = _tabItems[_selectedTabKind];
    CGFloat w = _tableView.bounds.size.width;
    for (NSIndexPath *ip in [_tableView indexPathsForVisibleRows]) {
        UITableViewCell *cell = [_tableView cellForRowAtIndexPath:ip];
        NSUInteger base = (NSUInteger)ip.row * 3u;
        if (base >= items.count) continue;
        NSUInteger take = MIN((NSUInteger)3u, items.count - base);
        NSArray *slice = [items subarrayWithRange:NSMakeRange(base, take)];
        if (_selectedTabKind == MGProfileTabMedia && [cell isKindOfClass:[MGProfileMediaGridCell class]]) {
            [(MGProfileMediaGridCell *)cell configureWithItems:slice width:w];
        } else if (_selectedTabKind == MGProfileTabGifts && [cell isKindOfClass:[MGProfileGiftGridCell class]]) {
            [(MGProfileGiftGridCell *)cell configureWithGifts:slice width:w];
        }
    }
}

- (void)updateHeaderGradient {
    MGTheme *th = [MGTheme current];
    UIImage *av = [[MGSession shared] cachedAvatarImageForPeer:_dialog.peerId size:CGSizeMake(64.0f, 64.0f)];
    UIColor *top = nil, *mid = nil;
    MGExtractSoftPalette(av, _dialog.peerId, _isSavedMessages, th.isDark, &top, &mid, th.groupedBackgroundColor);
    UIColor *low = MGBlendColors(mid, th.groupedBackgroundColor, th.isDark ? 0.68f : 0.60f);
    _headerGradLayer.colors = [NSArray arrayWithObjects:
                               (id)top.CGColor,
                               (id)mid.CGColor,
                               (id)low.CGColor,
                               (id)th.groupedBackgroundColor.CGColor, nil];
    _headerGradLayer.locations = [NSArray arrayWithObjects:
                                  [NSNumber numberWithFloat:0.0f],
                                  [NSNumber numberWithFloat:0.45f],
                                  [NSNumber numberWithFloat:0.85f],
                                  [NSNumber numberWithFloat:1.0f], nil];
    _headerBgView.backgroundColor = th.groupedBackgroundColor;
}

- (void)onLanguageChanged {
    _phoneTitle.text = MGLoc(@"Profile.Phone");
    _usernameTitle.text = MGLoc(@"Profile.Username");
    _idTitle.text = MGLoc(@"Profile.UserId");
    _bioTitle.text = MGLoc(@"Profile.Bio");
    _bdayTitle.text = MGLoc(@"Profile.Birthday");
    _channelHeaderLabel.text = MGLoc(@"Profile.PersonalChannelSectionTitle");
    _addContactLabel.text = MGLoc(@"Profile.AddToContacts");
    [self rebuildTabs];
    [self rebuildActions];
    [self applyDisplayedData];
}

- (void)applyTheme {
    MGTheme *th = [MGTheme current];
    self.view.backgroundColor = th.groupedBackgroundColor;
    _bodyBgView.backgroundColor = th.groupedBackgroundColor;
    [_stickyBgColor release];
    _stickyBgColor = [th.glassTintColor retain];
    _stickyTopBg.backgroundColor = _stickyBgColor;
    _stickyTopSep.backgroundColor = th.separatorColor;
    _tabsSectionView.backgroundColor = [UIColor clearColor];
    _tabsBottomSep.hidden = YES;
    _compactTitleLabel.textColor = th.primaryTextColor;
    _compactSubtitleLabel.textColor = th.secondaryTextColor;
    _nameLabel.textColor = th.primaryTextColor;

    [MGIconCatalog applyIcon:MGIconVerifiedBg size:18.0f color:th.accentColor toImageView:_nameVerifiedBg];
    [MGIconCatalog applyIcon:MGIconVerifiedFg size:18.0f color:[UIColor whiteColor] toImageView:_nameVerifiedFg];
    [MGIconCatalog applyIcon:MGIconVerifiedBg size:15.0f color:th.accentColor toImageView:_compactVerifiedBg];
    [MGIconCatalog applyIcon:MGIconVerifiedFg size:15.0f color:[UIColor whiteColor] toImageView:_compactVerifiedFg];

    UIColor *cardBg = th.surfaceColor;
    _infoCardBg.backgroundColor = cardBg;
    _savedMusicCard.backgroundColor = cardBg;
    _channelCard.backgroundColor = cardBg;
    _addContactBtn.backgroundColor = cardBg;

    _musicDiscBadge.backgroundColor = [th.accentColor colorWithAlphaComponent:(th.isDark ? 0.22f : 0.14f)];
    UIImageView *discIv = (UIImageView *)[_musicDiscBadge viewWithTag:55];
    BOOL isPlayingThis = [self isPlayingSavedMusicOfThisProfile];
    [MGIconCatalog applyIcon:(isPlayingThis ? MGIconPause : MGIconPlay) size:18.0f color:th.accentColor toImageView:discIv];
    _musicTitleLabel.textColor = th.primaryTextColor;
    _musicArtistLabel.textColor = th.secondaryTextColor;

    _channelHeaderLabel.textColor = th.sectionHeaderTextColor;
    _channelSubsBadge.textColor = th.sectionHeaderTextColor;
    _channelNameLabel.textColor = th.primaryTextColor;
    _channelDateLabel.textColor = th.secondaryTextColor;
    _channelPreviewLabel.textColor = th.secondaryTextColor;

    _bioTitle.textColor = th.secondaryTextColor;
    _bioValue.textColor = th.primaryTextColor;
    _sepBio.backgroundColor = th.separatorColor;
    _usernameTitle.textColor = th.secondaryTextColor;
    _usernameValue.textColor = th.accentColor;
    _sepUser.backgroundColor = th.separatorColor;
    _idTitle.textColor = th.secondaryTextColor;
    _idValue.textColor = th.primaryTextColor;
    _sepId.backgroundColor = th.separatorColor;
    _bdayTitle.textColor = th.secondaryTextColor;
    _bdayValue.textColor = th.primaryTextColor;
    _sepBday.backgroundColor = th.separatorColor;
    _phoneTitle.textColor = th.secondaryTextColor;
    _phoneValue.textColor = th.accentColor;

    [MGIconCatalog applyIcon:MGIconQrSmall size:22.0f color:th.accentColor toButton:_qrButton];
    [MGIconCatalog applyIcon:MGIconCalendar size:22.0f color:th.accentColor toImageView:_idCalIcon];
    [MGIconCatalog applyIcon:MGIconContacts size:22.0f color:th.accentColor toImageView:_addContactIcon];
    _addContactLabel.textColor = th.accentColor;

    _sendGiftFloatingBtn.backgroundColor = th.accentColor;
    [_sendGiftFloatingBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];

    _backPill.darkMediaStyle = NO;
    _morePill.darkMediaStyle = NO;
    [_backPill applyTheme];
    [_morePill applyTheme];
    _tabsGlass.backgroundColor = [UIColor clearColor];
    [_tabsGlass applyTheme];
    [MGIconCatalog applyIcon:MGIconBack size:22.0f color:th.accentColor toButton:_backButton];
    [MGIconCatalog applyIcon:MGIconMore size:22.0f color:th.accentColor toButton:_moreButton];
    _dateBadgeBg.image = [MGBubbleCache pillBadgeImageWithColor:[UIColor colorWithWhite:(th.isDark ? 0.16f : 0.0f) alpha:(th.isDark ? 0.78f : 0.42f)]];

    [self updateHeaderGradient];
    [self updateTabAppearanceAnimated:NO];
    [self rebuildActions];
    [_tableView reloadData];
}

- (void)rebuildActions {
    MGTheme *th = [MGTheme current];
    for (UIView *v in _actionCircles) [v removeFromSuperview];
    for (UIView *v in _actionLabels) [v removeFromSuperview];
    for (UIView *v in _actionButtons) [v removeFromSuperview];
    [_actionCircles removeAllObjects];
    [_actionLabels removeAllObjects];
    [_actionButtons removeAllObjects];
    [_actionKinds removeAllObjects];

    NSMutableArray *kinds = [NSMutableArray array];
    NSMutableArray *icons = [NSMutableArray array];
    NSMutableArray *titles = [NSMutableArray array];

    MGIconKind muteIcon = _dialog.muted ? MGIconProfileUnmute : MGIconProfileMute;
    BOOL hasGifts = !_isSavedMessages && ((_fullInfo && _fullInfo.stargiftsCount > 0) || (_tabItems[MGProfileTabGifts].count > 0));
    if (_isSelfProfile) {
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionMessage]];
        [icons addObject:[NSNumber numberWithInt:MGIconBookmark]];
        [titles addObject:MGLoc(@"Settings.SavedMessages")];
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionShare]];
        [icons addObject:[NSNumber numberWithInt:MGIconProfileShare]];
        [titles addObject:MGLoc(@"Profile.Share")];
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionSettings]];
        [icons addObject:[NSNumber numberWithInt:MGIconSettings]];
        [titles addObject:MGLoc(@"Tab.Settings")];
    } else if (_isSavedMessages) {
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionMessage]];
        [icons addObject:[NSNumber numberWithInt:MGIconProfileMessage]];
        [titles addObject:MGLoc(@"Profile.Message")];
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionSearch]];
        [icons addObject:[NSNumber numberWithInt:MGIconProfileSearch]];
        [titles addObject:MGLoc(@"Profile.Search")];
    } else if (_isBroadcastChannel) {
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionMute]];
        [icons addObject:[NSNumber numberWithInt:muteIcon]];
        [titles addObject:(_dialog.muted ? MGLoc(@"Profile.Unmute") : MGLoc(@"Profile.Mute"))];
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionSearch]];
        [icons addObject:[NSNumber numberWithInt:MGIconProfileSearch]];
        [titles addObject:MGLoc(@"Profile.Search")];
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionShare]];
        [icons addObject:[NSNumber numberWithInt:MGIconProfileShare]];
        [titles addObject:MGLoc(@"Profile.Share")];
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionLeave]];
        [icons addObject:[NSNumber numberWithInt:MGIconProfileLeave]];
        [titles addObject:MGLoc(@"Profile.Leave")];
    } else if (_isGroupChat) {
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionMessage]];
        [icons addObject:[NSNumber numberWithInt:MGIconProfileMessage]];
        [titles addObject:MGLoc(@"Profile.Message")];
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionMute]];
        [icons addObject:[NSNumber numberWithInt:muteIcon]];
        [titles addObject:(_dialog.muted ? MGLoc(@"Profile.Unmute") : MGLoc(@"Profile.Mute"))];
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionSearch]];
        [icons addObject:[NSNumber numberWithInt:MGIconProfileSearch]];
        [titles addObject:MGLoc(@"Profile.Search")];
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionLeave]];
        [icons addObject:[NSNumber numberWithInt:MGIconProfileLeave]];
        [titles addObject:MGLoc(@"Profile.Leave")];
    } else {
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionMessage]];
        [icons addObject:[NSNumber numberWithInt:MGIconProfileMessage]];
        [titles addObject:MGLoc(@"Profile.Message")];
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionCall]];
        [icons addObject:[NSNumber numberWithInt:MGIconProfileCall]];
        [titles addObject:MGLoc(@"Profile.Call")];
        [kinds addObject:[NSNumber numberWithInt:MGProfileActionMute]];
        [icons addObject:[NSNumber numberWithInt:muteIcon]];
        [titles addObject:(_dialog.muted ? MGLoc(@"Profile.Unmute") : MGLoc(@"Profile.Mute"))];
        if (hasGifts) {
            [kinds addObject:[NSNumber numberWithInt:MGProfileActionGift]];
            [icons addObject:[NSNumber numberWithInt:MGIconGift]];
            [titles addObject:MGLoc(@"Profile.Gift")];
        } else {
            [kinds addObject:[NSNumber numberWithInt:MGProfileActionSearch]];
            [icons addObject:[NSNumber numberWithInt:MGIconProfileSearch]];
            [titles addObject:MGLoc(@"Profile.Search")];
        }
    }

    for (NSUInteger i = 0; i < kinds.count; ++i) {
        MGIconKind kind = (MGIconKind)[[icons objectAtIndex:i] intValue];
        MGProfileAction action = (MGProfileAction)[[kinds objectAtIndex:i] intValue];

        MGLiquidGlassView *circle = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
        circle.pillShape = YES;
        circle.showsShadow = YES;
        circle.darkMediaStyle = NO;
        circle.userInteractionEnabled = NO;

        UIImageView *iv = [[UIImageView alloc] initWithFrame:circle.contentView.bounds];
        iv.tag = 10;
        iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        iv.contentMode = UIViewContentModeCenter;
        [MGIconCatalog applyIcon:kind size:22.0f color:th.accentColor toImageView:iv];
        [circle.contentView addSubview:iv];
        [iv release];

        UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectZero];
        lbl.text = [titles objectAtIndex:i];
        lbl.font = [MGPlatform systemFontOfSize:11.0f bold:NO];
        lbl.textColor = th.primaryTextColor;
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.backgroundColor = [UIColor clearColor];
        lbl.lineBreakMode = NSLineBreakByTruncatingTail;
        lbl.userInteractionEnabled = NO;

        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.tag = (NSInteger)action;
        [btn addTarget:self action:@selector(onPillTap:) forControlEvents:UIControlEventTouchUpInside];

        [_tableHeader addSubview:circle];
        [_tableHeader addSubview:lbl];
        [_tableHeader addSubview:btn];
        [_actionCircles addObject:circle];
        [_actionLabels addObject:lbl];
        [_actionButtons addObject:btn];
        [_actionKinds addObject:[NSNumber numberWithInt:(int)action]];

        [MGAnimation attachPressBounceToButton:btn targetView:circle];
        [circle release];
        [lbl release];
    }
    if (self.isViewLoaded && self.view.bounds.size.width > 0.0f) {
        [self layoutTableHeader];
    }
    [self.view setNeedsLayout];
}

- (void)rebuildTabs {
    for (UIButton *b in _tabButtons) [b removeFromSuperview];
    [_tabButtons removeAllObjects];
    [_tabKinds removeAllObjects];

    BOOL showGifts = !_isSavedMessages && ((_fullInfo && _fullInfo.stargiftsCount > 0) || (_tabItems[MGProfileTabGifts].count > 0));
    if (showGifts) {
        [_tabKinds addObject:[NSNumber numberWithInt:MGProfileTabGifts]];
    }
    [_tabKinds addObject:[NSNumber numberWithInt:MGProfileTabMedia]];
    [_tabKinds addObject:[NSNumber numberWithInt:MGProfileTabFiles]];
    [_tabKinds addObject:[NSNumber numberWithInt:MGProfileTabLinks]];
    [_tabKinds addObject:[NSNumber numberWithInt:MGProfileTabMusic]];
    [_tabKinds addObject:[NSNumber numberWithInt:MGProfileTabVoice]];

    if (!showGifts && _selectedTabKind == MGProfileTabGifts) {
        _selectedTabKind = MGProfileTabMedia;
    }

    for (NSUInteger i = 0; i < _tabKinds.count; ++i) {
        NSInteger tk = [[_tabKinds objectAtIndex:i] integerValue];
        NSString *title = MGLoc(@"Profile.TabMedia");
        if (tk == MGProfileTabGifts) {
            title = MGLoc(@"Profile.TabGifts");
        } else if (tk == MGProfileTabFiles) title = MGLoc(@"Profile.TabFiles");
        else if (tk == MGProfileTabLinks) title = MGLoc(@"Profile.TabLinks");
        else if (tk == MGProfileTabMusic) title = MGLoc(@"Profile.TabMusic");
        else if (tk == MGProfileTabVoice) title = MGLoc(@"Profile.TabVoice");

        UIButton *tb = [UIButton buttonWithType:UIButtonTypeCustom];
        tb.tag = tk;
        tb.titleLabel.font = [MGPlatform systemFontOfSize:15.0f semibold:NO];
        [tb setTitle:title forState:UIControlStateNormal];
        [tb addTarget:self action:@selector(onTabTap:) forControlEvents:UIControlEventTouchUpInside];
        [_tabsScroll addSubview:tb];
        [_tabButtons addObject:tb];
    }
    [self updateTabAppearanceAnimated:NO];
}

- (void)onDialogsUpdated {
    if (_isSelfProfile) {
        [self applyDisplayedData];
        return;
    }
    BOOL wasMuted = _dialog.muted;
    for (MGDialogItem *d in [[MGSession shared] cachedDialogs]) {
        if (d.peerId == _dialog.peerId) {
            [_dialog release];
            _dialog = [d retain];
            break;
        }
    }
    if (wasMuted != _dialog.muted) [self rebuildActions];
    [self applyDisplayedData];
}

- (void)applyDisplayedData {
    MGTheme *th = [MGTheme current];
    BOOL wasBroadcast = _isBroadcastChannel;
    BOOL wasGroup = _isGroupChat;
    if (_fullInfo && !_isSavedMessages && !_isSelfProfile) {
        if (_fullInfo.isBroadcast) _isBroadcastChannel = YES;
        if (_fullInfo.isMegagroup) _isGroupChat = YES;
        if (!_fullInfo.isBroadcast && _fullInfo.isMegagroup) _isBroadcastChannel = NO;
    }
    NSString *title = _isSelfProfile
        ? [[MGSession shared] selfDisplayName]
        : (_isSavedMessages
           ? MGLoc(@"Settings.SavedMessages")
           : ((_fullInfo && _fullInfo.title.length) ? _fullInfo.title : _dialog.title));
    _nameLabel.text = title;
    _compactTitleLabel.text = title;
    [_emojiTitleView setTitleText:title
                             font:_nameLabel.font
                            color:[MGTheme current].primaryTextColor];
    [_avatarView configureWithPeerId:_dialog.peerId title:title online:NO hasStory:NO];

    BOOL ver = [self isPeerVerified] && !_isSavedMessages;
    _nameVerifiedBg.hidden = !ver;
    _nameVerifiedFg.hidden = !ver;
    _compactVerifiedBg.hidden = !ver;
    _compactVerifiedFg.hidden = !ver;

    BOOL isChatPeer = (_isGroupChat || _isBroadcastChannel || _dialog.peerType == 3);
    NSString *status = nil;
    BOOL online = NO;
    if (_isSelfProfile) {
        status = MGLoc(@"Status.Online");
        online = YES;
    } else if (_isBroadcastChannel) {
        int32_t count = (_fullInfo && _fullInfo.membersCount > 0) ? _fullInfo.membersCount : _dialog.participantsCount;
        status = [MGSession formatParticipantCount:count broadcast:YES];
    } else if (_isGroupChat || _dialog.peerType == 3) {
        int32_t count = (_fullInfo && _fullInfo.membersCount > 0) ? _fullInfo.membersCount : _dialog.participantsCount;
        status = [MGSession formatParticipantCount:count broadcast:NO];
    } else if (_fullInfo.statusText.length) {
        status = _fullInfo.statusText;
        online = _fullInfo.online;
    } else {
        status = _dialog.statusText;
        online = _dialog.online;
    }
    _statusLabel.hidden = (_isSavedMessages || status.length == 0);
    _statusLabel.text = status ? status : @"";
    _statusLabel.textColor = (online && !isChatPeer) ? th.accentColor : th.secondaryTextColor;
    [self updateCompactSubtitle];

    /* Saved Music Card */
    MGMessageItem *firstTrack = (!_isSavedMessages && _savedMusicTracks.count > 0) ? [_savedMusicTracks objectAtIndex:0] : ((!_isSavedMessages && _fullInfo) ? _fullInfo.savedMusic : nil);
    if (!_isSavedMessages && firstTrack && firstTrack.docId != 0) {
        _savedMusicCard.hidden = NO;
        [self applyMusicCardTrack:firstTrack];
    } else {
        _savedMusicCard.hidden = YES;
    }

    /* Personal Channel */
    if (!_isSavedMessages && _fullInfo && _fullInfo.personalChannelId != 0 && _fullInfo.personalChannelTitle.length > 0) {
        _channelWrapper.hidden = NO;
        _channelSubsBadge.text = [MGSession formatParticipantCount:_fullInfo.personalChannelMembers broadcast:YES];
        _channelNameLabel.text = _fullInfo.personalChannelTitle;
        [_channelAvatar configureWithPeerId:_fullInfo.personalChannelId title:_fullInfo.personalChannelTitle online:NO hasStory:NO];
        if (_fullInfo.personalChannelDate > 0) {
            static NSDateFormatter *sChDateFmt = nil;
            if (!sChDateFmt) {
                sChDateFmt = [[NSDateFormatter alloc] init];
                sChDateFmt.locale = [NSLocale currentLocale];
                sChDateFmt.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"dMMM" options:0 locale:sChDateFmt.locale];
            }
            _channelDateLabel.text = [sChDateFmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)_fullInfo.personalChannelDate]];
        } else {
            _channelDateLabel.text = @"";
        }
        _channelPreviewLabel.text = _fullInfo.personalChannelPreview.length ? _fullInfo.personalChannelPreview : @"";
    } else {
        _channelWrapper.hidden = YES;
    }

    /* Info card fields */
    NSString *bio = _isSavedMessages ? nil : _fullInfo.bio;
    _bioValue.text = bio.length ? bio : @"";

    NSString *uname = _isSavedMessages ? nil : (_fullInfo.username.length ? _fullInfo.username : (_isSelfProfile ? [[MGSession shared] selfUsername] : _dialog.username));
    _usernameValue.text = uname.length ? [@"@" stringByAppendingString:uname] : @"";

    int64_t showId = _isSavedMessages ? 0 : (_dialog.peerId ? _dialog.peerId : [[MGSession shared] selfUserId]);
    _idValue.text = (showId != 0) ? [NSString stringWithFormat:@"%lld", (long long)showId] : @"";
    int32_t dc = (_fullInfo && _fullInfo.dcId > 0) ? _fullInfo.dcId : _dialog.avatarDcId;
    NSString *dcDesc = MGDataCenterDescription(dc);
    _idTitle.text = dcDesc.length ? dcDesc : MGLoc(@"Profile.UserId");

    if (!_isSavedMessages && _fullInfo && _fullInfo.birthdayDay > 0 && _fullInfo.birthdayMonth > 0) {
        NSDateComponents *bc = [[[NSDateComponents alloc] init] autorelease];
        bc.day = _fullInfo.birthdayDay;
        bc.month = _fullInfo.birthdayMonth;
        bc.year = _fullInfo.birthdayYear > 1900 ? _fullInfo.birthdayYear : 2000;
        NSDate *bd = [[NSCalendar currentCalendar] dateFromComponents:bc];
        static NSDateFormatter *sBdFull = nil, *sBdShort = nil;
        if (!sBdFull) {
            sBdFull = [[NSDateFormatter alloc] init];
            sBdFull.locale = [NSLocale currentLocale];
            sBdFull.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"dMMMMyyyy" options:0 locale:sBdFull.locale];
            sBdShort = [[NSDateFormatter alloc] init];
            sBdShort.locale = [NSLocale currentLocale];
            sBdShort.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"dMMMM" options:0 locale:sBdShort.locale];
        }
        _bdayValue.text = [(_fullInfo.birthdayYear > 1900 ? sBdFull : sBdShort) stringFromDate:bd];
    } else {
        _bdayValue.text = @"";
    }

    NSString *phone = _isSavedMessages ? nil : (_fullInfo.phone.length ? _fullInfo.phone : (_isSelfProfile ? [[MGSession shared] selfPhone] : _dialog.phone));
    if (phone.length && ![phone hasPrefix:@"+"]) phone = [@"+" stringByAppendingString:phone];
    if (isChatPeer || _isSavedMessages) phone = @"";
    _phoneValue.text = phone.length ? phone : @"";

    BOOL canManageContact = (!_isSelfProfile && !_isSavedMessages && !isChatPeer && _fullInfo && !_fullInfo.isBot);
    _addContactBtn.hidden = !canManageContact;
    if (canManageContact) {
        BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
        if (_fullInfo.isContact) {
            _addContactLabel.text = ru ? @"Изменить контакт" : @"Edit Contact";
            [MGIconCatalog applyIcon:MGIconEdit size:20.0f color:th.accentColor toImageView:_addContactIcon];
        } else {
            _addContactLabel.text = MGLoc(@"Profile.AddToContacts");
            [MGIconCatalog applyIcon:MGIconContacts size:22.0f color:th.accentColor toImageView:_addContactIcon];
        }
    }

    NSString *firstWord = [[title componentsSeparatedByString:@" "] objectAtIndex:0];
    [_sendGiftFloatingBtn setTitle:[NSString stringWithFormat:@"🎁 %@ %@", MGLoc(@"Profile.SendGiftTo"), firstWord.length ? firstWord : title]
                          forState:UIControlStateNormal];

    BOOL hasGifts = !_isSavedMessages && ((_fullInfo && _fullInfo.stargiftsCount > 0) || (_tabItems[MGProfileTabGifts].count > 0));
    if (hasGifts && !_userPickedTab && _selectedTabKind != MGProfileTabGifts) {
        _selectedTabKind = MGProfileTabGifts;
    }
    [self rebuildTabs];
    if (wasBroadcast != _isBroadcastChannel || wasGroup != _isGroupChat || hasGifts) {
        [self rebuildActions];
    }
    [self updateSendGiftFloatingVisibility];
    [self layoutTableHeader];
}

- (void)updateCompactSubtitle {
    NSInteger tk = _selectedTabKind;
    NSArray *items = _tabItems[tk];
    int32_t total = _tabTotals[tk];
    if (total <= 0) total = (int32_t)items.count;
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    if (total > 0) {
        if (tk == MGProfileTabGifts) {
            _compactSubtitleLabel.text = ru
                ? [NSString stringWithFormat:@"%d подарков", (int)total]
                : [NSString stringWithFormat:@"%d gifts", (int)total];
        } else if (tk == MGProfileTabMedia) {
            int photos = 0, videos = 0;
            for (MGMessageItem *m in items) {
                if (m.mediaType == 1) photos++;
                else videos++;
            }
            if (photos > 0 && videos > 0 && (photos + videos == total)) {
                _compactSubtitleLabel.text = ru
                    ? [NSString stringWithFormat:@"%d фото, %d видео", photos, videos]
                    : [NSString stringWithFormat:@"%d photos, %d videos", photos, videos];
            } else {
                _compactSubtitleLabel.text = [NSString stringWithFormat:@"%d %@", (int)total, MGLoc(@"Profile.TabMedia")];
            }
        } else {
            NSString *key = @"Profile.TabMedia";
            if (tk == MGProfileTabFiles) key = @"Profile.TabFiles";
            else if (tk == MGProfileTabLinks) key = @"Profile.TabLinks";
            else if (tk == MGProfileTabMusic) key = @"Profile.TabMusic";
            else if (tk == MGProfileTabVoice) key = @"Profile.TabVoice";
            _compactSubtitleLabel.text = [NSString stringWithFormat:@"%d · %@", (int)total, MGLoc(key)];
        }
    } else {
        _compactSubtitleLabel.text = _statusLabel.text ? _statusLabel.text : @"";
    }
}

#pragma mark - Data Loading (Gifts & Shared Media)

- (void)loadGiftsReset:(BOOL)reset {
    if (_tabLoading[MGProfileTabGifts]) return;
    if (!reset && (!_tabHasMore[MGProfileTabGifts] || !_giftsNextOffset.length)) return;
    _tabLoading[MGProfileTabGifts] = YES;
    _tabLoadedOnce[MGProfileTabGifts] = YES;
    NSString *off = reset ? @"" : (_giftsNextOffset ? _giftsNextOffset : @"");
    int64_t expectedPeer = _dialog.peerId;
    [[MGSession shared] loadSavedStarGiftsForDialog:_dialog offset:off limit:60 completion:^(NSArray *gifts, int32_t totalCount, NSString *nextOffset, NSString *error) {
        _tabLoading[MGProfileTabGifts] = NO;
        if (_dialog.peerId != expectedPeer) return;
        if (!error.length && gifts) {
            if (reset) [_tabItems[MGProfileTabGifts] removeAllObjects];
            [_tabItems[MGProfileTabGifts] addObjectsFromArray:gifts];
            if (totalCount > 0) _tabTotals[MGProfileTabGifts] = totalCount;
            [_giftsNextOffset release];
            _giftsNextOffset = [nextOffset copy];
            _tabHasMore[MGProfileTabGifts] = (nextOffset.length > 0 && gifts.count > 0);
            MGSession *sess = [MGSession shared];
            for (MGStarGiftItem *g in gifts) {
                if (g.stickerDoc && g.stickerDoc.docId != 0) {
                    [sess downloadThumbForMessage:g.stickerDoc completion:nil];
                }
            }
            if (gifts.count > 0) {
                if (!_userPickedTab) _selectedTabKind = MGProfileTabGifts;
                [self rebuildTabs];
                [self rebuildActions];
                [self updateSendGiftFloatingVisibility];
            }
        } else {
            _tabHasMore[MGProfileTabGifts] = NO;
        }
        if (_selectedTabKind == MGProfileTabGifts) {
            [self updateCompactSubtitle];
            [_tableView reloadData];
        }
    }];
}

- (void)loadMediaForTab:(NSInteger)tabKind reset:(BOOL)reset {
    if (tabKind == MGProfileTabGifts) {
        [self loadGiftsReset:reset];
        return;
    }
    if (tabKind < MGProfileTabMedia || tabKind > MGProfileTabVoice) return;
    if (_tabLoading[tabKind]) return;
    if (!reset && !_tabHasMore[tabKind]) return;

    _tabLoading[tabKind] = YES;
    _tabLoadedOnce[tabKind] = YES;
    int32_t offsetId = 0;
    if (!reset && _tabItems[tabKind].count > 0) {
        MGMessageItem *last = [_tabItems[tabKind] lastObject];
        offsetId = last.msgId;
    }
    int filterKind = (int)(tabKind - 1);
    int64_t expectedPeer = _dialog.peerId;
    [[MGSession shared] loadSharedMediaForDialog:_dialog filterKind:filterKind query:@"" offsetId:offsetId limit:60 completion:^(NSArray *messages, int32_t totalCount, NSString *error) {
        _tabLoading[tabKind] = NO;
        if (_dialog.peerId != expectedPeer) return;
        if (!error.length && messages) {
            if (reset) [_tabItems[tabKind] removeAllObjects];
            [_tabItems[tabKind] addObjectsFromArray:messages];
            if (totalCount > 0) _tabTotals[tabKind] = totalCount;
            _tabHasMore[tabKind] = (messages.count >= 50);

            if (tabKind == MGProfileTabMedia) {
                MGSession *sess = [MGSession shared];
                for (MGMessageItem *m in messages) {
                    [sess downloadGridTileForMessage:m];
                }
            }
        } else {
            _tabHasMore[tabKind] = NO;
        }
        if (tabKind == _selectedTabKind) {
            [self updateCompactSubtitle];
            [_tableView reloadData];
        }
    }];
}

- (void)updateTabAppearanceAnimated:(BOOL)animated {
    MGTheme *th = [MGTheme current];
    CGFloat barW = _tabsScroll.bounds.size.width > 0.0f ? _tabsScroll.bounds.size.width : _tabsSectionView.bounds.size.width;
    CGFloat barH = 44.0f;
    CGFloat lensInset = 3.0f;
    CGFloat lensH = barH - lensInset * 2.0f;
    void (^apply)(void) = ^{
        CGFloat x = lensInset + 2.0f;
        CGRect activeFrame = CGRectZero;
        for (NSUInteger i = 0; i < _tabButtons.count; ++i) {
            UIButton *tb = [_tabButtons objectAtIndex:i];
            NSString *t = [tb titleForState:UIControlStateNormal];
            BOOL sel = (tb.tag == _selectedTabKind);
            UIFont *tabFont = sel ? MGMediumFont(14.5f) : [MGPlatform systemFontOfSize:14.5f bold:NO];
            tb.titleLabel.font = tabFont;
            CGSize sz = [t sizeWithFont:tabFont];
            CGFloat w = ceilf(sz.width) + 22.0f;
            tb.frame = CGRectMake(x, 0.0f, w, barH);
            [tb setTitleColor:(sel ? th.primaryTextColor : th.secondaryTextColor) forState:UIControlStateNormal];
            if (sel) activeFrame = tb.frame;
            x += w + 2.0f;
        }
        _tabsScroll.contentSize = CGSizeMake(MAX(x + lensInset + 2.0f, barW), barH);
        _tabIndicator.layer.cornerRadius = lensH * 0.5f;
        _tabIndicator.backgroundColor = th.isDark
            ? [UIColor colorWithWhite:1.0f alpha:0.14f]
            : [UIColor colorWithWhite:0.0f alpha:0.07f];
        if (activeFrame.size.width > 0.0f) {
            _tabIndicator.frame = CGRectMake(activeFrame.origin.x, lensInset, activeFrame.size.width, lensH);
            [_tabsScroll sendSubviewToBack:_tabIndicator];
        } else {
            _tabIndicator.frame = CGRectZero;
        }
        if (activeFrame.size.width > 0.0f && _tabsScroll.bounds.size.width > 0.0f) {
            CGRect vis = CGRectInset(activeFrame, -16.0f, 0.0f);
            [_tabsScroll scrollRectToVisible:vis animated:animated];
        }
    };
    if (animated) {
        [MGAnimation springDuration:0.36 damping:0.84f velocity:0.3f animations:apply completion:nil];
    } else {
        apply();
    }
}

- (void)updateSendGiftFloatingVisibility {
    _sendGiftFloatingBtn.hidden = YES;
}

- (void)onTabTap:(UIButton *)sender {
    NSInteger tk = sender.tag;
    if (tk == _selectedTabKind) return;
    [MGPlatform triggerSelectionHaptic];
    _userPickedTab = YES;
    _selectedTabKind = tk;
    [self updateTabAppearanceAnimated:YES];
    [self updateCompactSubtitle];
    [self updateSendGiftFloatingVisibility];
    if (!_tabLoadedOnce[tk]) {
        [self loadMediaForTab:tk reset:YES];
    }
    [UIView transitionWithView:_tableView duration:0.18 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
        [_tableView reloadData];
    } completion:nil];
}

#pragma mark - Actions & Modals

- (void)showToast:(NSString *)text {
    if (!text.length) return;
    _toastLabel.text = text;
    CGRect b = self.view.bounds;
    CGSize sz = [text sizeWithFont:_toastLabel.font];
    CGFloat w = MIN(b.size.width - 40.0f, MAX(120.0f, ceilf(sz.width) + 28.0f));
    _toastLabel.frame = CGRectMake((b.size.width - w) * 0.5f, b.size.height - 96.0f, w, 34.0f);
    _toastLabel.hidden = NO;
    _toastLabel.alpha = 0.0f;
    [UIView animateWithDuration:0.18 animations:^{
        _toastLabel.alpha = 1.0f;
    } completion:^(BOOL finished) {
        (void)finished;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.24 animations:^{
                _toastLabel.alpha = 0.0f;
            } completion:^(BOOL fin2) {
                (void)fin2;
                if (_toastLabel.alpha < 0.05f) _toastLabel.hidden = YES;
            }];
        });
    }];
}

- (NSArray *)savedMusicPlaylist {
    if (_savedMusicTracks.count > 0) return _savedMusicTracks;
    if (_fullInfo && _fullInfo.savedMusic && _fullInfo.savedMusic.docId != 0) {
        return [NSArray arrayWithObject:_fullInfo.savedMusic];
    }
    return nil;
}

- (void)applyMusicCardTrack:(MGMessageItem *)track {
    if (!track || track.docId == 0) return;
    NSString *performer = @"";
    NSString *title = track.docFileName;
    NSRange tab = [track.text rangeOfString:@"\t"];
    if (tab.location != NSNotFound) {
        performer = [track.text substringToIndex:tab.location];
        NSString *t2 = [track.text substringFromIndex:tab.location + 1];
        if (t2.length) title = t2;
    }
    _musicTitleLabel.text = title.length ? title : @"Audio";
    _musicArtistLabel.text = performer.length ? performer : MGLoc(@"MediaPlayer.UnknownArtist");
    UIImageView *discIv = (UIImageView *)[_musicDiscBadge viewWithTag:55];
    BOOL isPlayingThis = [self isPlayingSavedMusicOfThisProfile];
    [MGIconCatalog applyIcon:(isPlayingThis ? MGIconPause : MGIconPlay) size:18.0f color:[MGTheme current].accentColor toImageView:discIv];
}

- (void)updateMusicCardPlayState {
    if (_savedMusicCard.hidden) return;
    UIImageView *discIv = (UIImageView *)[_musicDiscBadge viewWithTag:55];
    BOOL isPlayingThis = [self isPlayingSavedMusicOfThisProfile];
    [MGIconCatalog applyIcon:(isPlayingThis ? MGIconPause : MGIconPlay) size:18.0f color:[MGTheme current].accentColor toImageView:discIv];

    MGMessageItem *track = isPlayingThis ? [[MGMusicPlayer shared] currentTrack] : nil;
    if (!track) {
        NSArray *list = [self savedMusicPlaylist];
        if (list.count > 0) track = [list objectAtIndex:0];
    }
    [self applyMusicCardTrack:track];
}

/* Is the shared player running exactly this profile's saved music? */
- (BOOL)isPlayingSavedMusicOfThisProfile {
    MGMusicPlayer *mp = [MGMusicPlayer shared];
    NSArray *list = [self savedMusicPlaylist];
    NSArray *queue = mp.playlist;
    if (!mp.isActive || list.count == 0 || queue.count == 0) return NO;
    MGMessageItem *first = [list objectAtIndex:0];
    MGMessageItem *queueFirst = [queue objectAtIndex:0];
    if (first.docId == 0 || queueFirst.docId != first.docId) return NO;
    NSMutableSet *ids = [NSMutableSet setWithCapacity:list.count];
    for (MGMessageItem *track in list) {
        if (track.docId != 0) [ids addObject:[NSNumber numberWithLongLong:track.docId]];
    }
    for (MGMessageItem *track in queue) {
        if (track.docId == 0 || ![ids containsObject:[NSNumber numberWithLongLong:track.docId]]) return NO;
    }
    return YES;
}

- (void)onMusicPlayerProgress {
    /* Progress doesn't need to rebuild card text */
}

- (void)onTapSavedMusic {
    NSArray *list = [self savedMusicPlaylist];
    if (!list.count) return;
    if ([self isPlayingSavedMusicOfThisProfile]) {
        [[MGMusicPlayer shared] togglePlayPause];
        [self updateMusicCardPlayState];
        return;
    }
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    NSString *firstWord = [[_nameLabel.text componentsSeparatedByString:@" "] objectAtIndex:0];
    NSString *plTitle = ru
        ? [NSString stringWithFormat:@"Плейлист %@", firstWord.length ? firstWord : _nameLabel.text]
        : [NSString stringWithFormat:@"%@'s Playlist", firstWord.length ? firstWord : _nameLabel.text];
    [[MGMusicPlayer shared] playTracks:list startIndex:0 playlistTitle:plTitle];
    [self updateMusicCardPlayState];
}

- (void)onLongPressSavedMusic:(UILongPressGestureRecognizer *)lp {
    if (lp.state != UIGestureRecognizerStateBegan) return;
    [MGPlatform triggerSelectionHaptic];
    if (![self isPlayingSavedMusicOfThisProfile]) {
        [self onTapSavedMusic];
    }
    [[MGMusicPlayer shared] presentFullPlayer];
}

- (void)onTapPersonalChannel {
    if (!_fullInfo || _fullInfo.personalChannelId == 0) return;
    [MGPlatform triggerSelectionHaptic];
    MGDialogItem *ch = [[MGSession shared] peerDialogForId:_fullInfo.personalChannelId
                                                  peerType:3
                                             fallbackTitle:_fullInfo.personalChannelTitle];
    if (ch) {
        if (_fullInfo.personalChannelAccessHash != 0) ch.accessHash = _fullInfo.personalChannelAccessHash;
        if (_fullInfo.personalChannelUsername.length) ch.username = _fullInfo.personalChannelUsername;
        ch.isBroadcast = YES;
        MGChatViewController *vc = [[MGChatViewController alloc] initWithDialog:ch targetMessageId:_fullInfo.personalChannelMsgId];
        [self.navigationController pushViewController:vc animated:YES];
        [vc release];
    }
}

- (void)onAddContactTap {
    [MGPlatform triggerSelectionHaptic];
    if (_fullInfo && _fullInfo.isContact) {
        [self showEditContactOverlay];
        return;
    }
    _addContactBtn.enabled = NO;
    [[MGSession shared] addContactForDialog:_dialog completion:^(NSString *error) {
        _addContactBtn.enabled = YES;
        if (error.length) {
            [self showToast:error];
        } else {
            if (_fullInfo) _fullInfo.isContact = YES;
            [self applyDisplayedData];
            [self showToast:MGLoc(@"Profile.ContactAdded")];
        }
    }];
}

- (void)showEditContactOverlay {
    [self dismissEditContactOverlay];
    UIView *host = self.view.window ? (UIView *)self.view.window : self.view;
    CGRect hb = host.bounds;
    MGTheme *th = [MGTheme current];
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];

    _contactEditOverlay = [[UIView alloc] initWithFrame:hb];
    _contactEditOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.50f];
    _contactEditOverlay.alpha = 0.0f;

    UIButton *bg = [UIButton buttonWithType:UIButtonTypeCustom];
    bg.frame = hb;
    [bg addTarget:self action:@selector(dismissEditContactOverlay) forControlEvents:UIControlEventTouchUpInside];
    [_contactEditOverlay addSubview:bg];

    CGFloat cw = MIN(300.0f, hb.size.width - 40.0f);
    CGFloat ch = 266.0f;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((hb.size.width - cw) * 0.5f, (hb.size.height - ch) * 0.42f, cw, ch)];
    card.backgroundColor = th.surfaceColor;
    card.layer.cornerRadius = 22.0f;
    card.layer.masksToBounds = YES;
    card.tag = 8811;
    [_contactEditOverlay addSubview:card];

    UILabel *ttl = [[UILabel alloc] initWithFrame:CGRectMake(16.0f, 16.0f, cw - 32.0f, 24.0f)];
    ttl.text = ru ? @"Изменить контакт" : @"Edit Contact";
    ttl.font = [MGPlatform roundedFontOfSize:18.0f bold:YES];
    ttl.textColor = th.primaryTextColor;
    ttl.textAlignment = NSTextAlignmentCenter;
    ttl.backgroundColor = [UIColor clearColor];
    [card addSubview:ttl];
    [ttl release];

    NSString *fullName = _nameLabel.text ? _nameLabel.text : @"";
    NSRange sp = [fullName rangeOfString:@" "];
    NSString *defFirst = (sp.location != NSNotFound) ? [fullName substringToIndex:sp.location] : fullName;
    NSString *defLast = (sp.location != NSNotFound) ? [fullName substringFromIndex:sp.location + 1] : @"";

    _contactFirstField = [[UITextField alloc] initWithFrame:CGRectMake(16.0f, 54.0f, cw - 32.0f, 40.0f)];
    _contactFirstField.placeholder = ru ? @"Имя" : @"First Name";
    _contactFirstField.text = defFirst;
    _contactFirstField.font = [MGPlatform systemFontOfSize:15.5f bold:NO];
    _contactFirstField.textColor = th.primaryTextColor;
    _contactFirstField.backgroundColor = th.groupedBackgroundColor;
    _contactFirstField.layer.cornerRadius = 12.0f;
    _contactFirstField.leftView = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 40)] autorelease];
    _contactFirstField.leftViewMode = UITextFieldViewModeAlways;
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_contactFirstField];
    [card addSubview:_contactFirstField];

    _contactLastField = [[UITextField alloc] initWithFrame:CGRectMake(16.0f, 104.0f, cw - 32.0f, 40.0f)];
    _contactLastField.placeholder = ru ? @"Фамилия" : @"Last Name";
    _contactLastField.text = defLast;
    _contactLastField.font = [MGPlatform systemFontOfSize:15.5f bold:NO];
    _contactLastField.textColor = th.primaryTextColor;
    _contactLastField.backgroundColor = th.groupedBackgroundColor;
    _contactLastField.layer.cornerRadius = 12.0f;
    _contactLastField.leftView = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 40)] autorelease];
    _contactLastField.leftViewMode = UITextFieldViewModeAlways;
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_contactLastField];
    [card addSubview:_contactLastField];

    UIButton *saveBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    saveBtn.frame = CGRectMake(16.0f, 158.0f, cw - 32.0f, 44.0f);
    saveBtn.backgroundColor = th.accentColor;
    saveBtn.layer.cornerRadius = 14.0f;
    saveBtn.titleLabel.font = [MGPlatform systemFontOfSize:15.5f semibold:YES];
    [saveBtn setTitle:(ru ? @"Сохранить" : @"Save") forState:UIControlStateNormal];
    [saveBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [saveBtn addTarget:self action:@selector(onSaveEditedContact) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachHighlightAlphaToButton:saveBtn];
    [card addSubview:saveBtn];

    UIButton *delBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    delBtn.frame = CGRectMake(16.0f, 210.0f, cw - 32.0f, 40.0f);
    delBtn.backgroundColor = [th.destructiveColor colorWithAlphaComponent:0.12f];
    delBtn.layer.cornerRadius = 14.0f;
    delBtn.titleLabel.font = [MGPlatform systemFontOfSize:15.0f semibold:YES];
    [delBtn setTitle:(ru ? @"Удалить из контактов" : @"Delete Contact") forState:UIControlStateNormal];
    [delBtn setTitleColor:th.destructiveColor forState:UIControlStateNormal];
    [delBtn addTarget:self action:@selector(onDeleteEditedContact) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachHighlightAlphaToButton:delBtn];
    [card addSubview:delBtn];

    card.transform = CGAffineTransformMakeScale(0.88f, 0.88f);
    [host addSubview:_contactEditOverlay];
    [MGAnimation springDuration:0.34 damping:0.80f velocity:0.45f animations:^{
        _contactEditOverlay.alpha = 1.0f;
        card.transform = CGAffineTransformIdentity;
    } completion:^(BOOL fin) {
        (void)fin;
        [_contactFirstField becomeFirstResponder];
    }];
    [card release];
}

- (void)dismissEditContactOverlay {
    if (!_contactEditOverlay) return;
    [_contactFirstField resignFirstResponder];
    [_contactLastField resignFirstResponder];
    UIView *ov = _contactEditOverlay;
    UIView *card = [[ov viewWithTag:8811] retain];
    _contactEditOverlay = nil;
    [_contactFirstField release]; _contactFirstField = nil;
    [_contactLastField release]; _contactLastField = nil;
    [UIView animateWithDuration:0.18f delay:0.0f
                        options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        ov.alpha = 0.0f;
        card.transform = CGAffineTransformMakeScale(0.94f, 0.94f);
    } completion:^(BOOL fin) {
        (void)fin;
        [card release];
        [ov removeFromSuperview];
        [ov release];
    }];
}

- (void)onSaveEditedContact {
    NSString *fn = [_contactFirstField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *ln = [_contactLastField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!fn.length) return;
    [MGPlatform triggerSelectionHaptic];
    [self dismissEditContactOverlay];
    [[MGSession shared] updateContactForDialog:_dialog firstName:fn lastName:ln completion:^(NSString *error) {
        if (error.length) {
            [self showToast:error];
        } else {
            NSString *joined = ln.length ? [NSString stringWithFormat:@"%@ %@", fn, ln] : fn;
            _dialog.title = joined;
            if (_fullInfo) _fullInfo.title = joined;
            [self applyDisplayedData];
            [self showToast:MGLoc(@"Common.Done")];
        }
    }];
}

- (void)onDeleteEditedContact {
    [MGPlatform triggerImpactHaptic];
    [self dismissEditContactOverlay];
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    [[MGSession shared] deleteContactForDialog:_dialog completion:^(NSString *error) {
        if (error.length) {
            [self showToast:error];
        } else {
            if (_fullInfo) _fullInfo.isContact = NO;
            [self applyDisplayedData];
            [self showToast:(ru ? @"Удалено из контактов" : @"Removed from contacts")];
        }
    }];
}

- (void)onSendGiftTap {
    [MGPlatform triggerSelectionHaptic];
    NSString *uname = _fullInfo.username.length ? _fullInfo.username : _dialog.username;
    NSString *url = uname.length
        ? [NSString stringWithFormat:@"https://t.me/%@", uname]
        : @"https://t.me/";
    NSURL *u = [NSURL URLWithString:url];
    if (u && [[UIApplication sharedApplication] canOpenURL:u]) {
        [[UIApplication sharedApplication] openURL:u];
    }
}

- (void)showGiftModal:(MGStarGiftItem *)gift {
     if (!gift) return;
     [MGPlatform triggerSelectionHaptic];
     [self dismissGiftModal];
     /* UIButton.tag is NSInteger and truncates large Telegram IDs on 32-bit
        devices. Keep the full peer identity on the controller instead. */
     _giftModalFromId = gift.fromId;
     _giftModalFromType = gift.fromType > 0 ? gift.fromType : 1;
     [_giftModalFromName release];
     _giftModalFromName = [gift.fromName copy];

    UIView *host = self.view.window ? (UIView *)self.view.window : self.view;
    CGRect hb = host.bounds;
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:host];
    MGTheme *th = [MGTheme current];

    _giftModalOverlay = [[UIView alloc] initWithFrame:hb];
    _giftModalOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.52f];
    _giftModalOverlay.alpha = 0.0f;

    UIButton *bgDismiss = [UIButton buttonWithType:UIButtonTypeCustom];
    bgDismiss.frame = hb;
    [bgDismiss addTarget:self action:@selector(dismissGiftModal) forControlEvents:UIControlEventTouchUpInside];
    [_giftModalOverlay addSubview:bgDismiss];

    BOOL hasMsg = gift.message.length > 0;
    CGFloat cardW = MIN(320.0f, hb.size.width - 24.0f);
    CGFloat cardX = (hb.size.width - cardW) * 0.5f;
    CGFloat rowH = 44.0f;
    CGFloat tblW = cardW - 28.0f;

    UIFont *msgFont = [MGPlatform systemFontOfSize:14.5f bold:NO];
    CGFloat msgRowH = rowH;
    if (hasMsg) {
        CGSize msz = [gift.message sizeWithFont:msgFont
                             constrainedToSize:CGSizeMake(tblW - 28.0f, 160.0f)
                                 lineBreakMode:NSLineBreakByWordWrapping];
        if (msz.height > rowH - 12.0f) {
            msgRowH = ceilf(msz.height) + 20.0f;
            if (msgRowH < rowH) msgRowH = rowH;
        }
    }
    CGFloat tblH = rowH * 3.0f + (hasMsg ? msgRowH : 0.0f);
    CGFloat sheetH = 180.0f + tblH + 18.0f + 48.0f + 22.0f;
    CGFloat targetY = floorf((hb.size.height - sheetH) * 0.52f);
    if (targetY < 48.0f) targetY = 48.0f;

    _giftModalSheet = [[UIView alloc] initWithFrame:CGRectMake(cardX, hb.size.height, cardW, sheetH)];
    _giftModalSheet.backgroundColor = th.isDark
        ? [UIColor colorWithRed:0.12f green:0.13f blue:0.12f alpha:1.0f]
        : [UIColor colorWithWhite:0.98f alpha:1.0f];
    _giftModalSheet.layer.cornerRadius = 26.0f;
    _giftModalSheet.layer.masksToBounds = YES;
    [_giftModalOverlay addSubview:_giftModalSheet];

    CGFloat w = cardW;
    UIImageView *gIv = [[UIImageView alloc] initWithFrame:CGRectMake((w - 108.0f) * 0.5f, 18.0f, 108.0f, 108.0f)];
    gIv.contentMode = UIViewContentModeScaleAspectFit;
    UIImage *stImg = nil;
    if (gift.stickerDoc && gift.stickerDoc.docId != 0) {
        NSString *dp = [[MGSession shared] cachedDocumentPathForMessage:gift.stickerDoc];
        if (dp && [[NSFileManager defaultManager] fileExistsAtPath:dp]) stImg = [MGSession decodeImageAtPath:dp];
        if (!stImg) stImg = [[MGSession shared] cachedThumbImageForMessage:gift.stickerDoc size:CGSizeMake(108.0f, 108.0f) hasCaption:NO];
    }
    if (stImg) {
        gIv.image = stImg;
        [_giftModalSheet addSubview:gIv];
    } else {
        UILabel *em = [[UILabel alloc] initWithFrame:gIv.frame];
        em.text = gift.stickerDoc.docStickerAlt.length ? gift.stickerDoc.docStickerAlt : @"🎁";
        em.font = [MGPlatform systemFontOfSize:74.0f bold:NO];
        em.textAlignment = NSTextAlignmentCenter;
        em.backgroundColor = [UIColor clearColor];
        [_giftModalSheet addSubview:em];
        [em release];
    }
    [gIv release];

    UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(16.0f, 132.0f, w - 32.0f, 28.0f)];
    titleLbl.text = gift.title.length ? gift.title : MGLoc(@"Profile.Gift");
    titleLbl.font = [MGPlatform roundedFontOfSize:22.0f bold:YES];
    titleLbl.textColor = th.primaryTextColor;
    titleLbl.textAlignment = NSTextAlignmentCenter;
    titleLbl.backgroundColor = [UIColor clearColor];
    [_giftModalSheet addSubview:titleLbl];
    [titleLbl release];

    NSString *giftDescription = nil;
    if (gift.isUnique) {
        NSMutableArray *parts = [NSMutableArray array];
        if (gift.modelName.length) [parts addObject:gift.modelName];
        if (gift.patternName.length) [parts addObject:gift.patternName];
        if (gift.backdropName.length) [parts addObject:gift.backdropName];
        if (parts.count) giftDescription = [parts componentsJoinedByString:@" · "];
    }
    if (giftDescription.length) {
        UILabel *descLbl = [[UILabel alloc] initWithFrame:CGRectMake(18.0f, 158.0f, w - 36.0f, 18.0f)];
        descLbl.text = giftDescription;
        descLbl.font = [MGPlatform systemFontOfSize:12.5f bold:NO];
        descLbl.textColor = th.secondaryTextColor;
        descLbl.textAlignment = NSTextAlignmentCenter;
        descLbl.backgroundColor = [UIColor clearColor];
        descLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [_giftModalSheet addSubview:descLbl];
        [descLbl release];
    }

    UIView *tblCard = [[UIView alloc] initWithFrame:CGRectMake(14.0f, 180.0f, tblW, tblH)];
    tblCard.backgroundColor = th.isDark ? [UIColor colorWithWhite:1.0f alpha:0.06f] : [UIColor colorWithWhite:0.0f alpha:0.045f];
    tblCard.layer.cornerRadius = 16.0f;
    tblCard.layer.masksToBounds = YES;
    [_giftModalSheet addSubview:tblCard];

    CGFloat keyW = 76.0f;
    CGFloat valX = 94.0f;

    /* Row 0: From */
    UILabel *k0 = [[UILabel alloc] initWithFrame:CGRectMake(14.0f, 0.0f, keyW, rowH)];
    k0.text = MGLoc(@"Profile.GiftFrom");
    k0.font = [MGPlatform systemFontOfSize:14.0f bold:NO];
    k0.textColor = th.secondaryTextColor;
    k0.backgroundColor = [UIColor clearColor];
    [tblCard addSubview:k0];
    [k0 release];

    if (!gift.nameHidden && gift.fromId != 0) {
        MGAvatarView *fav = [[MGAvatarView alloc] initWithFrame:CGRectMake(valX, 10.0f, 24.0f, 24.0f)];
        [fav configureWithPeerId:gift.fromId title:(gift.fromName.length ? gift.fromName : @"?") online:NO hasStory:NO];
        [tblCard addSubview:fav];
        [fav release];

        UIButton *favBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        favBtn.frame = CGRectMake(valX - 4.0f, 0.0f, tblW - valX + 4.0f, rowH);
         [favBtn addTarget:self action:@selector(onGiftFromTap:) forControlEvents:UIControlEventTouchUpInside];
        [tblCard addSubview:favBtn];
    }

    CGFloat fromX = (!gift.nameHidden && gift.fromId != 0) ? (valX + 30.0f) : valX;
    UILabel *v0 = [[UILabel alloc] initWithFrame:CGRectMake(fromX, 0.0f, MAX(40.0f, tblW - fromX - 12.0f), rowH)];
    v0.text = (!gift.nameHidden && gift.fromName.length) ? gift.fromName : @"Anonymous";
    v0.font = [MGPlatform systemFontOfSize:14.5f semibold:YES];
    v0.textColor = th.primaryTextColor;
    v0.backgroundColor = [UIColor clearColor];
    [tblCard addSubview:v0];
    [v0 release];

    if (!gift.nameHidden && gift.fromId != 0) {
        UIButton *nameBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        nameBtn.frame = v0.frame;
         [nameBtn addTarget:self action:@selector(onGiftFromTap:) forControlEvents:UIControlEventTouchUpInside];
        [tblCard addSubview:nameBtn];
    }

    UIView *s1 = [[UIView alloc] initWithFrame:CGRectMake(14.0f, rowH - 0.5f, tblW - 28.0f, 0.5f)];
    s1.backgroundColor = th.separatorColor;
    [tblCard addSubview:s1];
    [s1 release];

    /* Row 1: Date */
    UILabel *k1 = [[UILabel alloc] initWithFrame:CGRectMake(14.0f, rowH, keyW, rowH)];
    k1.text = MGLoc(@"Profile.GiftDate");
    k1.font = [MGPlatform systemFontOfSize:14.0f bold:NO];
    k1.textColor = th.secondaryTextColor;
    k1.backgroundColor = [UIColor clearColor];
    [tblCard addSubview:k1];
    [k1 release];

    static NSDateFormatter *sGiftFmt = nil;
    if (!sGiftFmt) {
        sGiftFmt = [[NSDateFormatter alloc] init];
        sGiftFmt.locale = [NSLocale currentLocale];
        sGiftFmt.dateFormat = @"dd.MM.yy в HH:mm";
    }
    NSString *gDateStr = gift.date > 0 ? [sGiftFmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)gift.date]] : @"";
    UILabel *v1 = [[UILabel alloc] initWithFrame:CGRectMake(valX, rowH, tblW - valX - 12.0f, rowH)];
    v1.text = gDateStr;
    v1.font = [MGPlatform systemFontOfSize:14.0f bold:NO];
    v1.lineBreakMode = NSLineBreakByTruncatingTail;
    v1.textColor = th.primaryTextColor;
    v1.backgroundColor = [UIColor clearColor];
    [tblCard addSubview:v1];
    [v1 release];

    UIView *s2 = [[UIView alloc] initWithFrame:CGRectMake(14.0f, rowH * 2.0f - 0.5f, tblW - 28.0f, 0.5f)];
    s2.backgroundColor = th.separatorColor;
    [tblCard addSubview:s2];
    [s2 release];

    /* Row 2: Value */
    UILabel *k2 = [[UILabel alloc] initWithFrame:CGRectMake(14.0f, rowH * 2.0f, keyW, rowH)];
    k2.text = MGLoc(@"Profile.GiftValue");
    k2.font = [MGPlatform systemFontOfSize:14.0f bold:NO];
    k2.textColor = th.secondaryTextColor;
    k2.backgroundColor = [UIColor clearColor];
    [tblCard addSubview:k2];
    [k2 release];

    UILabel *v2 = [[UILabel alloc] initWithFrame:CGRectMake(valX, rowH * 2.0f, tblW - valX - 12.0f, rowH)];
    if (gift.isUnique && gift.valueAmount > 0 && gift.valueCurrency.length) {
        NSNumberFormatter *priceFormatter = [[[NSNumberFormatter alloc] init] autorelease];
        priceFormatter.numberStyle = NSNumberFormatterDecimalStyle;
        priceFormatter.usesGroupingSeparator = YES;
        v2.text = [NSString stringWithFormat:@"≈ %@ %@",
                   [priceFormatter stringFromNumber:[NSNumber numberWithLongLong:gift.valueAmount]],
                   gift.valueCurrency];
    } else {
        int64_t officialGiftValue = gift.stars > 0 ? gift.stars : gift.convertStars;
        v2.text = officialGiftValue > 0
            ? [NSString stringWithFormat:@"⭐️ %lld", (long long)officialGiftValue]
            : @"—";
    }
    v2.font = [MGPlatform systemFontOfSize:14.5f semibold:YES];
    v2.textColor = th.primaryTextColor;
    v2.backgroundColor = [UIColor clearColor];
    [tblCard addSubview:v2];
    [v2 release];

    if (hasMsg) {
        UIView *s3 = [[UIView alloc] initWithFrame:CGRectMake(14.0f, rowH * 3.0f - 0.5f, tblW - 28.0f, 0.5f)];
        s3.backgroundColor = th.separatorColor;
        [tblCard addSubview:s3];
        [s3 release];

        UILabel *vm = [[UILabel alloc] initWithFrame:CGRectMake(14.0f, rowH * 3.0f + 4.0f, tblW - 28.0f, msgRowH - 8.0f)];
        vm.text = gift.message;
        vm.font = msgFont;
        vm.textColor = th.primaryTextColor;
        vm.numberOfLines = 0;
        vm.backgroundColor = [UIColor clearColor];
        [tblCard addSubview:vm];
        [vm release];
    }
    [tblCard release];

    UIButton *okBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    okBtn.frame = CGRectMake(14.0f, CGRectGetMaxY(tblCard.frame) + 18.0f, tblW, 48.0f);
    okBtn.backgroundColor = th.accentColor;
    okBtn.layer.cornerRadius = 24.0f;
    okBtn.titleLabel.font = [MGPlatform systemFontOfSize:16.0f semibold:YES];
    [okBtn setTitle:MGLoc(@"Common.OK") forState:UIControlStateNormal];
    [okBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [okBtn addTarget:self action:@selector(dismissGiftModal) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachHighlightAlphaToButton:okBtn];
    [_giftModalSheet addSubview:okBtn];

    (void)safe;
    [host addSubview:_giftModalOverlay];
    [MGAnimation springDuration:0.36 damping:0.84f velocity:0.35f animations:^{
        _giftModalOverlay.alpha = 1.0f;
        _giftModalSheet.frame = CGRectMake(cardX, targetY, cardW, sheetH);
    } completion:nil];
}

 - (void)dismissGiftModal {
     if (!_giftModalOverlay) return;
    UIView *ov = _giftModalOverlay;
    UIView *sh = _giftModalSheet;
     _giftModalOverlay = nil;
     _giftModalSheet = nil;
     _giftModalFromId = 0;
     _giftModalFromType = 0;
     [_giftModalFromName release];
     _giftModalFromName = nil;
    CGRect f = sh.frame;
    f.origin.y = ov.bounds.size.height;
    [UIView animateWithDuration:0.24 animations:^{
        ov.alpha = 0.0f;
        sh.frame = f;
    } completion:^(BOOL fin) {
        (void)fin;
        [ov removeFromSuperview];
        [ov release];
        [sh release];
    }];
}

 - (void)onGiftFromTap:(UIButton *)sender {
     (void)sender;
     [MGPlatform triggerSelectionHaptic];
     int64_t uid = _giftModalFromId;
     uint8_t peerType = _giftModalFromType > 0 ? _giftModalFromType : 1;
     if (uid == 0) return;
     NSString *fallbackName = [_giftModalFromName retain];
     [self dismissGiftModal];
     MGDialogItem *peer = [[MGSession shared] peerDialogForId:uid
                                                        peerType:peerType
                                                   fallbackTitle:fallbackName];
     [fallbackName release];
    if (peer) {
        if (!peer.title.length || [peer.title hasPrefix:@"-"] || [peer.title isEqualToString:[NSString stringWithFormat:@"%lld", (long long)uid]]) {
            for (MGStarGiftItem *g in _tabItems[MGProfileTabGifts]) {
                if (g.fromId == uid && g.fromName.length > 0) {
                    peer.title = g.fromName;
                    break;
                }
            }
        }
        MGProfileViewController *vc = [[MGProfileViewController alloc] initWithDialog:peer];
        [self.navigationController pushViewController:vc animated:YES];
        [vc release];
    }
}

- (void)onCopyUsername {
    if (!_usernameValue.text.length) return;
    [MGPlatform triggerSelectionHaptic];
    [UIPasteboard generalPasteboard].string = _usernameValue.text;
    [self showToast:MGLoc(@"Bot.Copied")];
}

- (void)onCopyId {
    if (!_idValue.text.length) return;
    [MGPlatform triggerSelectionHaptic];
    [UIPasteboard generalPasteboard].string = _idValue.text;
    [self showToast:MGLoc(@"Bot.Copied")];
}

- (void)onShowQR {
    NSString *uname = _fullInfo.username.length ? _fullInfo.username : _dialog.username;
    if (!uname.length) {
        [self showToast:MGLoc(@"Profile.NoLink")];
        return;
    }
    [MGPlatform triggerSelectionHaptic];
    [_qrOverlay removeFromSuperview];
    [_qrOverlay release];
    [_qrCardView release];
    _qrCardView = nil;
    [_qrLinkString release];

    UIView *host = self.view.window ? (UIView *)self.view.window : self.view;
    CGRect hb = host.bounds;
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:host];
    CGFloat topY = [MGPlatform topBarOriginYForView:self.view];
    CGFloat botPad = MAX(safe.bottom, 16.0f) + 14.0f;

    _qrLinkString = [[@"https://t.me/" stringByAppendingString:uname] retain];

    _qrOverlay = [[UIView alloc] initWithFrame:hb];
    _qrOverlay.backgroundColor = [UIColor colorWithRed:0.11f green:0.11f blue:0.12f alpha:0.97f];
    _qrOverlay.alpha = 0.0f;

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    closeBtn.frame = CGRectMake(16.0f, topY, 40.0f, 40.0f);
    closeBtn.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.12f];
    closeBtn.layer.cornerRadius = 20.0f;
    closeBtn.layer.borderWidth = 0.7f;
    closeBtn.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.20f].CGColor;
    [MGIconCatalog applyIcon:MGIconClose size:17.0f color:[UIColor whiteColor] toButton:closeBtn];
    [closeBtn addTarget:self action:@selector(onDismissQR) forControlEvents:UIControlEventTouchUpInside];
    [_qrOverlay addSubview:closeBtn];

    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    NSString *scanTitle = ru ? @"Сканировать QR-код" : @"Scan QR Code";
    UIFont *scanFont = [MGPlatform systemFontOfSize:14.0f semibold:YES];
    CGSize scanSz = [scanTitle sizeWithFont:scanFont];
    CGFloat scanW = ceilf(scanSz.width) + 52.0f;
    UIButton *scanBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    scanBtn.frame = CGRectMake(hb.size.width - 16.0f - scanW, topY, scanW, 40.0f);
    scanBtn.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.12f];
    scanBtn.layer.cornerRadius = 20.0f;
    scanBtn.layer.borderWidth = 0.7f;
    scanBtn.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.20f].CGColor;
    [MGIconCatalog applyIcon:MGIconQR size:18.0f color:[UIColor whiteColor] toButton:scanBtn];
    scanBtn.titleLabel.font = scanFont;
    [scanBtn setTitle:scanTitle forState:UIControlStateNormal];
    [scanBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    scanBtn.imageEdgeInsets = UIEdgeInsetsMake(0.0f, -6.0f, 0.0f, 4.0f);
    scanBtn.titleEdgeInsets = UIEdgeInsetsMake(0.0f, 4.0f, 0.0f, 0.0f);
    [scanBtn addTarget:self action:@selector(onOpenQRScanner) forControlEvents:UIControlEventTouchUpInside];
    [_qrOverlay addSubview:scanBtn];

    CGFloat cardW = MIN(276.0f, hb.size.width - 56.0f);
    CGFloat qrSz = cardW - 44.0f;
    CGFloat cardH = qrSz + 78.0f;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((hb.size.width - cardW) * 0.5f,
                                                            (hb.size.height - cardH) * 0.5f,
                                                            cardW, cardH)];
    card.backgroundColor = [UIColor whiteColor];
    card.layer.cornerRadius = 28.0f;
    card.layer.masksToBounds = YES;
    _qrCardView = card;
    [_qrOverlay addSubview:card];

    UIImageView *qrIv = [[UIImageView alloc] initWithFrame:CGRectMake(22.0f, 22.0f, qrSz, qrSz)];
    qrIv.image = MGGenerateProfileQRImage(_qrLinkString, qrSz);
    [card addSubview:qrIv];
    [qrIv release];

    UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(14.0f, qrSz + 28.0f, cardW - 28.0f, 34.0f)];
    lbl.text = [[@"@" stringByAppendingString:uname] uppercaseString];
    lbl.font = [MGPlatform roundedFontOfSize:22.0f bold:YES];
    lbl.textColor = [UIColor colorWithWhite:0.08f alpha:1.0f];
    lbl.textAlignment = NSTextAlignmentCenter;
    lbl.adjustsFontSizeToFitWidth = YES;
    lbl.backgroundColor = [UIColor clearColor];
    [card addSubview:lbl];
    [lbl release];

    UIButton *shareBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    shareBtn.frame = CGRectMake(20.0f, hb.size.height - botPad - 44.0f, 44.0f, 44.0f);
    shareBtn.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.12f];
    shareBtn.layer.cornerRadius = 22.0f;
    shareBtn.layer.borderWidth = 0.7f;
    shareBtn.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.20f].CGColor;
    [MGIconCatalog applyIcon:MGIconProfileShare size:20.0f color:[UIColor whiteColor] toButton:shareBtn];
    [shareBtn addTarget:self action:@selector(onShareQRCard) forControlEvents:UIControlEventTouchUpInside];
    [_qrOverlay addSubview:shareBtn];

    UIButton *saveBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    saveBtn.frame = CGRectMake(hb.size.width - 64.0f, hb.size.height - botPad - 44.0f, 44.0f, 44.0f);
    saveBtn.backgroundColor = [UIColor colorWithWhite:1.0f alpha:0.12f];
    saveBtn.layer.cornerRadius = 22.0f;
    saveBtn.layer.borderWidth = 0.7f;
    saveBtn.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.20f].CGColor;
    [MGIconCatalog applyIcon:MGIconSave size:20.0f color:[UIColor whiteColor] toButton:saveBtn];
    [saveBtn addTarget:self action:@selector(onSaveQRCard) forControlEvents:UIControlEventTouchUpInside];
    [_qrOverlay addSubview:saveBtn];

    card.transform = CGAffineTransformMakeScale(0.90f, 0.90f);
    [host addSubview:_qrOverlay];
    [MGAnimation springDuration:0.32 damping:0.84f velocity:0.4f animations:^{
        _qrOverlay.alpha = 1.0f;
        card.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (UIImage *)renderedQRCardImage {
    if (!_qrCardView) return nil;
    UIGraphicsBeginImageContextWithOptions(_qrCardView.bounds.size, NO, [UIScreen mainScreen].scale);
    [_qrCardView.layer renderInContext:UIGraphicsGetCurrentContext()];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (void)onShareQRCard {
    [MGPlatform triggerSelectionHaptic];
    UIImage *img = [self renderedQRCardImage];
    NSMutableArray *items = [NSMutableArray array];
    if (img) [items addObject:img];
    if (_qrLinkString.length) [items addObject:_qrLinkString];
    if (items.count == 0) return;
    [self onDismissQR];
    Class activityClass = NSClassFromString(@"UIActivityViewController");
    if (activityClass) {
        UIActivityViewController *vc = [[activityClass alloc] initWithActivityItems:items applicationActivities:nil];
        if ([vc respondsToSelector:@selector(popoverPresentationController)]) {
            id pop = [vc performSelector:@selector(popoverPresentationController)];
            if (pop) {
                [pop setValue:self.view forKey:@"sourceView"];
                [pop setValue:[NSValue valueWithCGRect:self.view.bounds] forKey:@"sourceRect"];
            }
        }
        [self presentViewController:vc animated:YES completion:nil];
        [vc release];
    }
}

- (void)onSaveQRCard {
    [MGPlatform triggerSelectionHaptic];
    UIImage *img = [self renderedQRCardImage];
    if (!img) return;
    UIImageWriteToSavedPhotosAlbum(img, nil, NULL, NULL);
    [self onDismissQR];
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    [self showToast:(ru ? @"Сохранено в галерею" : @"Saved to Photos")];
}

- (void)onOpenQRScanner {
    [MGPlatform triggerSelectionHaptic];
    [self onDismissQR];
    MGProfileQRScannerController *sc = [[MGProfileQRScannerController alloc] init];
    sc.onScanString = ^(NSString *code) {
        if (!code.length) return;
        [[MGSession shared] resolveTelegramLink:code completion:^(MGDialogItem *dialog, int32_t targetMsgId, NSString *error) {
            if (dialog) {
                MGChatViewController *chat = [[MGChatViewController alloc] initWithDialog:dialog targetMessageId:targetMsgId];
                [self.navigationController pushViewController:chat animated:YES];
                [chat release];
            } else {
                [self showToast:(error.length ? error : code)];
            }
        }];
    };
    [self presentViewController:sc animated:YES completion:nil];
    [sc release];
}

- (void)onDismissQR {
    UIView *ov = _qrOverlay;
    UIView *card = _qrCardView;
    _qrOverlay = nil;
    _qrCardView = nil;
    [UIView animateWithDuration:0.20 animations:^{
        ov.alpha = 0.0f;
        card.transform = CGAffineTransformMakeScale(0.92f, 0.92f);
    } completion:^(BOOL fin) {
        (void)fin;
        [ov removeFromSuperview];
        [ov release];
        [card release];
    }];
}

- (void)onBack {
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)onMoreTap {
    [MGPlatform triggerSelectionHaptic];
    if (_isSavedMessages) {
        [self openInChatSearch];
        return;
    }
    NSString *uname = _fullInfo.username.length ? _fullInfo.username : _dialog.username;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil
                                                       delegate:(id<UIActionSheetDelegate>)self
                                              cancelButtonTitle:MGLoc(@"Common.Cancel")
                                         destructiveButtonTitle:(!_isSelfProfile && (_isGroupChat || _isBroadcastChannel)) ? MGLoc(@"Profile.Leave") : nil
                                              otherButtonTitles:MGLoc(@"Profile.Share"),
                                                                (uname.length ? @"QR" : nil),
                                                                (!_isSelfProfile ? MGLoc(@"Profile.Search") : nil), nil];
    sheet.tag = 502;
    if ([MGPlatform isPad]) {
        [sheet showFromRect:_morePill.bounds inView:_morePill animated:YES];
    } else {
        [sheet showInView:self.view];
    }
    [sheet release];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (sheet.tag != 502 || buttonIndex == sheet.cancelButtonIndex) return;
    if (buttonIndex == sheet.destructiveButtonIndex) {
        [self confirmLeave];
        return;
    }
    NSString *title = [sheet buttonTitleAtIndex:buttonIndex];
    if ([title isEqualToString:MGLoc(@"Profile.Share")]) [self sharePeer];
    else if ([title isEqualToString:@"QR"]) [self onShowQR];
    else if ([title isEqualToString:MGLoc(@"Profile.Search")]) [self openInChatSearch];
}

- (void)openChatForPeerAtMessageId:(int32_t)msgId {
    NSArray *vcs = self.navigationController.viewControllers;
    if (vcs.count >= 2) {
        UIViewController *prev = [vcs objectAtIndex:vcs.count - 2];
        if ([prev isKindOfClass:[MGChatViewController class]]) {
            MGChatViewController *chat = (MGChatViewController *)prev;
            if ([chat dialog].peerId == _dialog.peerId) {
                [self.navigationController popViewControllerAnimated:YES];
                if (msgId > 0) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.28 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [chat scrollToMessageId:msgId];
                    });
                }
                return;
            }
        }
    }
    MGChatViewController *chat = [[MGChatViewController alloc] initWithDialog:_dialog targetMessageId:msgId];
    [self.navigationController pushViewController:chat animated:YES];
    [chat release];
}

- (void)openInChatSearch {
    MGProfileChatSearchController *sc = [[MGProfileChatSearchController alloc] initWithDialog:_dialog];
    sc.onPickMessage = ^(MGMessageItem *msg) {
        [self openChatForPeerAtMessageId:msg.msgId];
    };
    [self presentViewController:sc animated:YES completion:nil];
    [sc release];
}

- (void)onPillTap:(UIButton *)sender {
    [MGPlatform triggerSelectionHaptic];
    MGProfileAction action = (MGProfileAction)sender.tag;
    if (action == MGProfileActionMessage) {
        if (_isSelfProfile) {
            MGDialogItem *saved = nil;
            int64_t selfId = [[MGSession shared] selfUserId];
            for (MGDialogItem *d in [[MGSession shared] cachedDialogs]) {
                if (d.peerId == selfId || [d.title isEqualToString:@"Saved Messages"]) {
                    saved = d;
                    break;
                }
            }
            if (!saved) {
                saved = [[[MGDialogItem alloc] init] autorelease];
                saved.peerId = selfId ? selfId : 100001;
                saved.peerType = 1;
                saved.title = @"Saved Messages";
            }
            MGChatViewController *chat = [[MGChatViewController alloc] initWithDialog:saved];
            [self.navigationController pushViewController:chat animated:YES];
            [chat release];
        } else {
            [self openChatForPeerAtMessageId:0];
        }
    } else if (action == MGProfileActionSetPhoto) {
        if ([UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) {
            UIImagePickerController *picker = [[[UIImagePickerController alloc] init] autorelease];
            picker.delegate = (id<UIImagePickerControllerDelegate, UINavigationControllerDelegate>)self;
            picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
            [self presentViewController:picker animated:YES completion:nil];
        }
    } else if (action == MGProfileActionEdit) {
        UIAlertView *av = [[[UIAlertView alloc] initWithTitle:MGLoc(@"Profile.Edit")
                                                      message:nil
                                                     delegate:self
                                            cancelButtonTitle:MGLoc(@"Common.Cancel")
                                            otherButtonTitles:MGLoc(@"Common.Save"), nil] autorelease];
        av.alertViewStyle = UIAlertViewStylePlainTextInput;
        UITextField *tf = [av textFieldAtIndex:0];
        tf.text = _nameLabel.text;
        av.tag = 501;
        [av show];
    } else if (action == MGProfileActionSettings) {
        UIViewController *parent = self.navigationController.parentViewController;
        if ([parent respondsToSelector:@selector(selectTab:)]) {
            typedef void (*TabFn)(id, SEL, NSInteger);
            ((TabFn)objc_msgSend)(parent, @selector(selectTab:), (NSInteger)2);
        } else if (self.tabBarController) {
            [self.tabBarController setSelectedIndex:2];
        } else {
            MGSettingsViewController *svc = [[[MGSettingsViewController alloc] init] autorelease];
            [self.navigationController pushViewController:svc animated:YES];
        }
    } else if (action == MGProfileActionMute) {
        [self toggleMute];
    } else if (action == MGProfileActionShare) {
        [self sharePeer];
    } else if (action == MGProfileActionLeave) {
        [self confirmLeave];
    } else if (action == MGProfileActionGift) {
        _userPickedTab = YES;
        _selectedTabKind = MGProfileTabGifts;
        [self updateTabAppearanceAnimated:YES];
        [self updateCompactSubtitle];
        [self updateSendGiftFloatingVisibility];
        [_tableView reloadData];
        CGFloat targetY = MAX(-_tableView.contentInset.top, _tabsSlotY - _tableView.contentInset.top);
        [_tableView setContentOffset:CGPointMake(0.0f, targetY) animated:YES];
    } else if (action == MGProfileActionCall) {
        NSString *phone = _fullInfo.phone.length ? _fullInfo.phone : _dialog.phone;
        if (phone.length) {
            NSString *clean = [[phone componentsSeparatedByCharactersInSet:[[NSCharacterSet characterSetWithCharactersInString:@"+0123456789"] invertedSet]] componentsJoinedByString:@""];
            if (![clean hasPrefix:@"+"]) clean = [@"+" stringByAppendingString:clean];
            NSURL *u = [NSURL URLWithString:[@"tel:" stringByAppendingString:clean]];
            if (u && [[UIApplication sharedApplication] canOpenURL:u]) {
                [[UIApplication sharedApplication] openURL:u];
                return;
            }
        }
        [self sharePeer];
    } else if (action == MGProfileActionSearch) {
        [self openInChatSearch];
    }
}

- (void)toggleMute {
    BOOL target = !_dialog.muted;
    _dialog.muted = target;
    [self rebuildActions];
    [[MGSession shared] setMuted:target forDialog:_dialog completion:^(NSString *error) {
        if (error.length) {
            _dialog.muted = !target;
            [self rebuildActions];
        }
    }];
}

- (void)sharePeer {
    NSString *uname = _fullInfo.username.length ? _fullInfo.username : _dialog.username;
    NSString *shareItem = uname.length
        ? [@"https://t.me/" stringByAppendingString:uname]
        : [NSString stringWithFormat:@"%@ (ID: %lld)", _nameLabel.text ? _nameLabel.text : @"", (long long)_dialog.peerId];
    Class activityClass = NSClassFromString(@"UIActivityViewController");
    if (activityClass) {
        UIActivityViewController *vc = [[activityClass alloc] initWithActivityItems:[NSArray arrayWithObject:shareItem]
                                                              applicationActivities:nil];
        if ([vc respondsToSelector:@selector(popoverPresentationController)]) {
            id pop = [vc performSelector:@selector(popoverPresentationController)];
            if (pop) {
                [pop setValue:self.view forKey:@"sourceView"];
                [pop setValue:[NSValue valueWithCGRect:_nameLabel.frame] forKey:@"sourceRect"];
            }
        }
        [self presentViewController:vc animated:YES completion:nil];
        [vc release];
    } else {
        [[UIPasteboard generalPasteboard] setString:shareItem];
        [self showToast:MGLoc(@"Bot.Copied")];
    }
}

- (void)confirmLeave {
    NSString *msg = [NSString stringWithFormat:MGLoc(@"Profile.LeaveConfirm"), _nameLabel.text ? _nameLabel.text : _dialog.title];
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:MGLoc(@"Profile.Leave")
                                                    message:msg
                                                   delegate:self
                                          cancelButtonTitle:MGLoc(@"Common.Cancel")
                                          otherButtonTitles:MGLoc(@"Profile.Leave"), nil];
    alert.tag = 501;
    [alert show];
    [alert release];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (alertView.tag != 501 || buttonIndex == alertView.cancelButtonIndex) return;
    [[MGSession shared] leaveDialog:_dialog completion:^(NSString *error) {
        if (error.length) {
            [MGAlertSheet showInfoTitle:MGLoc(@"Profile.Leave")
                                message:error
                                okTitle:MGLoc(@"Common.OK")
                                 inView:self.view.window];
        } else if (!_didLeavePeer) {
            _didLeavePeer = YES;
            [self.navigationController popToRootViewControllerAnimated:YES];
        }
    }];
}

#pragma mark - Table Header & Collapsing Layout

- (void)layoutTableHeader {
    CGFloat w = self.view.bounds.size.width;
    if (w <= 0.0f) return;
    BOOL narrow = (w <= 320.0f);
    CGFloat cardSide = narrow ? 12.0f : 16.0f;
    CGFloat cardW = MAX(120.0f, w - cardSide * 2.0f);
    CGFloat cardRadius = 26.0f;
    CGFloat px = MGPixelSize();

    /* ProfileHeaderLayout.swift (v13.5): 120x120 hero avatar (96x96 compact) */
    CGFloat avatarSz = narrow ? 96.0f : 120.0f;
    CGFloat avatarY = narrow ? 8.0f : 12.0f;
    _avatarView.frame = CGRectMake(floorf((w - avatarSz) * 0.5f), avatarY, avatarSz, avatarSz);

    CGFloat y = avatarY + avatarSz + (narrow ? 10.0f : 14.0f);
    _nameLabel.font = [MGPlatform systemFontOfSize:(narrow ? 24.0f : 28.0f) semibold:YES];
    [_emojiTitleView setTitleText:_nameLabel.text
                             font:_nameLabel.font
                            color:[MGTheme current].primaryTextColor];
    CGSize nsz = [_nameLabel.text sizeWithFont:_nameLabel.font];
    BOOL showVer = !_nameVerifiedBg.hidden;
    CGFloat verW = showVer ? 22.0f : 0.0f;
    CGFloat maxNW = w - (narrow ? 32.0f : 48.0f) - verW;
    CGFloat useNW = MIN(maxNW, ceilf(nsz.width) + 4.0f);
    CGFloat startNX = floorf((w - (useNW + verW)) * 0.5f);
    _nameLabel.frame = CGRectMake(startNX, y, useNW, 34.0f);
    CGFloat titleWidth = MIN(maxNW, ceilf([_emojiTitleView titleWidth]));
    _emojiTitleView.frame = CGRectMake(floorf((w - (titleWidth + verW)) * 0.5f),
                                       y, titleWidth, 34.0f);
    if (showVer) {
        CGRect vr = CGRectMake(CGRectGetMaxX(_emojiTitleView.frame) + 4.0f, y + 8.0f, 18.0f, 18.0f);
        _nameVerifiedBg.frame = vr;
        _nameVerifiedFg.frame = vr;
    }
    y += 35.0f;

    if (!_statusLabel.hidden) {
        _statusLabel.font = [MGPlatform systemFontOfSize:16.0f bold:NO];
        _statusLabel.frame = CGRectMake(cardSide + 8.0f, y, w - (cardSide + 8.0f) * 2.0f, 22.0f);
        y += narrow ? 30.0f : 34.0f;
    } else {
        y += narrow ? 14.0f : 18.0f;
    }

    /* Telegram-iOS v13.5 circular liquid glass action buttons (54x54 / 48x48 compact) */
    NSUInteger actionCount = _actionCircles.count;
    CGFloat circleSz = narrow ? 48.0f : 54.0f;
    CGFloat labelGap = 6.0f;
    CGFloat labelH = 14.0f;
    CGFloat slotW = (actionCount > 0) ? floorf((w - cardSide * 2.0f) / (CGFloat)actionCount) : 0.0f;
    CGFloat maxSpan = (actionCount > 0) ? MIN(w - cardSide * 2.0f, (CGFloat)actionCount * (narrow ? 72.0f : 86.0f)) : 0.0f;
    if (actionCount > 0) slotW = floorf(maxSpan / (CGFloat)actionCount);
    CGFloat rowStartX = floorf((w - slotW * (CGFloat)actionCount) * 0.5f);

    for (NSUInteger i = 0; i < actionCount; ++i) {
        MGLiquidGlassView *circle = (MGLiquidGlassView *)[_actionCircles objectAtIndex:i];
        UILabel *lbl = [_actionLabels objectAtIndex:i];
        UIButton *btn = [_actionButtons objectAtIndex:i];
        CGFloat sx = rowStartX + (CGFloat)i * slotW;
        CGFloat cx = sx + floorf((slotW - circleSz) * 0.5f);
        circle.frame = CGRectMake(cx, y, circleSz, circleSz);
        circle.pillShape = YES;
        circle.cornerRadius = circleSz * 0.5f;
        [circle setNeedsLayout];
        [circle layoutIfNeeded];
        circle.contentView.frame = circle.bounds;
        UIImageView *iv = (UIImageView *)[circle.contentView viewWithTag:10];
        if (iv) {
            iv.contentMode = UIViewContentModeCenter;
            iv.frame = circle.bounds;
        }
        lbl.font = [MGPlatform systemFontOfSize:11.0f bold:NO];
        lbl.frame = CGRectMake(sx + 2.0f, y + circleSz + labelGap, MAX(10.0f, slotW - 4.0f), labelH);
        btn.frame = CGRectMake(sx, y, slotW, circleSz + labelGap + labelH);
    }
    y += circleSz + labelGap + labelH + (narrow ? 16.0f : 20.0f);

    /* Background switches cleanly to groupedBackgroundColor right below the action buttons row */
    CGFloat barH = narrow ? 40.0f : 44.0f;
    CGFloat topInset = [MGPlatform topBarOriginYForView:self.view] + barH + (narrow ? 2.0f : 6.0f);
    CGFloat bodyStartY = y;
    _heroGradientHeight = topInset + bodyStartY;

    CGFloat sectionGap = 16.0f;
    _savedMusicCard.layer.cornerRadius = cardRadius;
    _savedMusicCard.layer.masksToBounds = YES;
    _channelCard.layer.cornerRadius = cardRadius;
    _channelCard.layer.masksToBounds = YES;
    _infoCardBg.layer.cornerRadius = cardRadius;
    _infoCardBg.layer.masksToBounds = YES;
    _addContactBtn.layer.cornerRadius = cardRadius;
    _addContactBtn.layer.masksToBounds = YES;

    /* Inset rounded r=26 cards on groupedBackgroundColor */
    BOOL hasAnyBodyBlock = NO;

    /* Saved Music Card */
    if (!_savedMusicCard.hidden) {
        if (hasAnyBodyBlock) y += sectionGap;
        hasAnyBodyBlock = YES;
        CGFloat cardH = 60.0f;
        _savedMusicCard.frame = CGRectMake(cardSide, y, cardW, cardH);
        _musicDiscBadge.frame = CGRectMake(14.0f, floorf((cardH - 42.0f) * 0.5f), 42.0f, 42.0f);
        UIImageView *discIv = (UIImageView *)[_musicDiscBadge viewWithTag:55];
        if (discIv) discIv.frame = _musicDiscBadge.bounds;
        _musicTitleLabel.frame = CGRectMake(68.0f, 11.0f, cardW - 84.0f, 20.0f);
        _musicArtistLabel.frame = CGRectMake(68.0f, 32.0f, cardW - 84.0f, 16.0f);
        y += cardH;
    }

    /* Personal Channel Card */
    if (!_channelWrapper.hidden) {
        if (hasAnyBodyBlock) y += sectionGap;
        hasAnyBodyBlock = YES;
        CGFloat headerH = 26.0f;
        CGFloat cardH = 68.0f;
        CGFloat sectionH = headerH + cardH;
        _channelWrapper.frame = CGRectMake(cardSide, y, cardW, sectionH);

        _channelHeaderLabel.text = MGLoc(@"Profile.Channel");
        _channelHeaderLabel.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
        _channelHeaderLabel.textColor = [MGTheme current].sectionHeaderTextColor;
        _channelHeaderLabel.frame = CGRectMake(16.0f, 2.0f, cardW * 0.55f, 18.0f);

        _channelSubsBadge.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
        _channelSubsBadge.textColor = [MGTheme current].sectionHeaderTextColor;
        _channelSubsBadge.textAlignment = NSTextAlignmentRight;
        _channelSubsBadge.frame = CGRectMake(cardW * 0.55f, 2.0f, cardW * 0.45f - 16.0f, 18.0f);

        _channelCard.frame = CGRectMake(0.0f, headerH, cardW, cardH);
        _channelAvatar.frame = CGRectMake(14.0f, floorf((cardH - 44.0f) * 0.5f), 44.0f, 44.0f);
        _channelDateLabel.frame = CGRectMake(cardW - 88.0f, 13.0f, 72.0f, 17.0f);
        _channelNameLabel.frame = CGRectMake(70.0f, 12.0f, cardW - 164.0f, 20.0f);
        _channelPreviewLabel.frame = CGRectMake(70.0f, 35.0f, cardW - 86.0f, 18.0f);

        y += sectionH;
    }

    BOOL hasBio = _bioValue.text.length > 0;
    BOOL hasUser = _usernameValue.text.length > 0;
    BOOL hasId = _idValue.text.length > 0;
    BOOL hasBday = _bdayValue.text.length > 0;
    BOOL hasPhone = _phoneValue.text.length > 0;
    BOOL hasAnyInfo = (hasBio || hasUser || hasId || hasBday || hasPhone);

    /* Info Card (inset rounded r=26 card, Label 15pt on top, Value 17pt below) */
    _infoCardBg.hidden = !hasAnyInfo;
    if (hasAnyInfo) {
        if (hasAnyBodyBlock) y += sectionGap;
        hasAnyBodyBlock = YES;
        CGFloat cy = 0.0f;
        CGFloat innerPad = 18.0f;

        _bioTitle.hidden = !hasBio;
        _bioValue.hidden = !hasBio;
        if (hasBio) {
            CGSize bioSz = [_bioValue.text sizeWithFont:_bioValue.font
                                       constrainedToSize:CGSizeMake(cardW - innerPad * 2.0f, 260.0f)
                                           lineBreakMode:NSLineBreakByWordWrapping];
            CGFloat valH = MAX(22.0f, ceilf(bioSz.height) + 2.0f);
            _bioTitle.frame = CGRectMake(innerPad, cy + 12.0f, cardW - innerPad * 2.0f, 18.0f);
            _bioValue.frame = CGRectMake(innerPad, cy + 33.0f, cardW - innerPad * 2.0f, valH);
            cy += 44.0f + valH;
        }

        _sepBio.hidden = !(hasBio && (hasUser || hasId || hasBday || hasPhone));
        if (!_sepBio.hidden) _sepBio.frame = CGRectMake(innerPad, cy - px, cardW - innerPad, px);

        _usernameTitle.hidden = !hasUser;
        _usernameValue.hidden = !hasUser;
        _usernameBtn.hidden = !hasUser;
        _qrButton.hidden = !hasUser;
        if (hasUser) {
            _usernameTitle.frame = CGRectMake(innerPad, cy + 11.0f, cardW - 76.0f, 18.0f);
            _usernameValue.frame = CGRectMake(innerPad, cy + 32.0f, cardW - 76.0f, 22.0f);
            _usernameBtn.frame = CGRectMake(0.0f, cy, cardW - 56.0f, 64.0f);
            _qrButton.frame = CGRectMake(cardW - 54.0f, cy + 10.0f, 44.0f, 44.0f);
            cy += 64.0f;
        }

        _sepUser.hidden = !(hasUser && (hasId || hasBday || hasPhone));
        if (!_sepUser.hidden) _sepUser.frame = CGRectMake(innerPad, cy - px, cardW - innerPad, px);

        _idTitle.hidden = !hasId;
        _idValue.hidden = !hasId;
        _idCalIcon.hidden = !hasId;
        _idBtn.hidden = !hasId;
        if (hasId) {
            _idTitle.frame = CGRectMake(innerPad, cy + 11.0f, cardW - 76.0f, 18.0f);
            _idValue.frame = CGRectMake(innerPad, cy + 32.0f, cardW - 76.0f, 22.0f);
            _idCalIcon.frame = CGRectMake(cardW - 44.0f, cy + 20.0f, 24.0f, 24.0f);
            _idBtn.frame = CGRectMake(0.0f, cy, cardW, 64.0f);
            cy += 64.0f;
        }

        _sepId.hidden = !(hasId && (hasBday || hasPhone));
        if (!_sepId.hidden) _sepId.frame = CGRectMake(innerPad, cy - px, cardW - innerPad, px);

        _bdayTitle.hidden = !hasBday;
        _bdayValue.hidden = !hasBday;
        if (hasBday) {
            _bdayTitle.frame = CGRectMake(innerPad, cy + 11.0f, cardW - innerPad * 2.0f, 18.0f);
            _bdayValue.frame = CGRectMake(innerPad, cy + 32.0f, cardW - innerPad * 2.0f, 22.0f);
            cy += 64.0f;
        }

        _sepBday.hidden = !(hasBday && hasPhone);
        if (!_sepBday.hidden) _sepBday.frame = CGRectMake(innerPad, cy - px, cardW - innerPad, px);

        _phoneTitle.hidden = !hasPhone;
        _phoneValue.hidden = !hasPhone;
        _phoneBtn.hidden = !hasPhone;
        if (hasPhone) {
            _phoneTitle.frame = CGRectMake(innerPad, cy + 11.0f, cardW - innerPad * 2.0f, 18.0f);
            _phoneValue.frame = CGRectMake(innerPad, cy + 32.0f, cardW - innerPad * 2.0f, 22.0f);
            _phoneBtn.frame = CGRectMake(0.0f, cy, cardW, 64.0f);
            cy += 64.0f;
        }

        _infoCardBg.frame = CGRectMake(cardSide, y, cardW, cy);
        y += cy;
    }

    if (!_addContactBtn.hidden) {
        if (hasAnyBodyBlock) y += sectionGap;
        hasAnyBodyBlock = YES;
        CGFloat acH = narrow ? 48.0f : 52.0f;
        _addContactBtn.frame = CGRectMake(cardSide, y, cardW, acH);
        _addContactIcon.frame = CGRectMake(18.0f, floorf((acH - 22.0f) * 0.5f), 22.0f, 22.0f);
        _addContactLabel.frame = CGRectMake(54.0f, 0.0f, cardW - 72.0f, acH);
        y += acH;
    }

    if (hasAnyBodyBlock) y += sectionGap;

    BOOL showTabs = !(_isSelfProfile && !_isSavedMessages);
    _tabsSectionView.hidden = !showTabs;
    _tabsSlotY = y;
    if (showTabs) {
        y += 52.0f;
    } else {
        y += 24.0f;
    }

    _bodyBgView.frame = CGRectMake(0.0f, bodyStartY, w, MAX(0.0f, y - bodyStartY));
    [_tableHeader sendSubviewToBack:_bodyBgView];

    CGFloat prevH = _tableView.tableHeaderView ? _tableView.tableHeaderView.frame.size.height : 0.0f;
    _tableHeader.frame = CGRectMake(0.0f, 0.0f, w, y);
    if (_tableView.tableHeaderView != _tableHeader || fabsf((float)(prevH - y)) > 0.5f) {
        _tableView.tableHeaderView = _tableHeader;
    }
    [self scrollViewDidScroll:_tableView];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self.view];
    CGFloat w = b.size.width;
    BOOL narrow = (w <= 320.0f);
    CGFloat topY = [MGPlatform topBarOriginYForView:self.view];
    CGFloat barH = narrow ? 40.0f : 44.0f;
    CGFloat side = narrow ? 10.0f : 16.0f;
    CGFloat px = MGPixelSize();

    BOOL rootProfile = (self.navigationController.viewControllers.count <= 1);
    _backPill.hidden = rootProfile;
    _backPill.pillShape = YES;
    _backPill.cornerRadius = barH * 0.5f;
    _backPill.frame = CGRectMake(side, topY, barH, barH);
    [_backPill layoutIfNeeded];
    _backPill.contentView.frame = _backPill.bounds;
    _backButton.frame = _backPill.bounds;

    _morePill.hidden = _isSavedMessages;
    _morePill.pillShape = YES;
    _morePill.cornerRadius = barH * 0.5f;
    _morePill.frame = CGRectMake(w - side - barH, topY, barH, barH);
    [_morePill layoutIfNeeded];
    _morePill.contentView.frame = _morePill.bounds;
    _moreButton.frame = _morePill.bounds;

    CGFloat topBarBottom = topY + barH;
    _stickyTopBg.frame = CGRectMake(0.0f, 0.0f, w, topBarBottom);
    _stickyTopSep.frame = CGRectMake(0.0f, MAX(0.0f, topBarBottom - px), w, px);
    CGFloat titleX = rootProfile ? (narrow ? 12.0f : 16.0f) : (side + barH + 8.0f);
    BOOL showVer = !_compactVerifiedBg.hidden;
    CGFloat verW = showVer ? 18.0f : 0.0f;
    CGFloat maxTitleW = MAX(60.0f, w - titleX - side - (_morePill.hidden ? 0.0f : (barH + 8.0f)) - verW);
    CGSize csz = [_compactTitleLabel.text sizeWithFont:_compactTitleLabel.font];
    CGFloat useCTW = MIN(maxTitleW, ceilf(csz.width) + 2.0f);
    _compactTitleLabel.frame = CGRectMake(titleX, topY + 3.0f, useCTW, 21.0f);
    if (showVer) {
        CGRect cvr = CGRectMake(CGRectGetMaxX(_compactTitleLabel.frame) + 3.0f, topY + 6.0f, 15.0f, 15.0f);
        _compactVerifiedBg.frame = cvr;
        _compactVerifiedFg.frame = cvr;
    }
    _compactSubtitleLabel.frame = CGRectMake(titleX, topY + 23.0f, maxTitleW + verW, 16.0f);

    _tableView.frame = b;
    _musicMiniBar.hidden = YES;
    CGFloat bottomPad = rootProfile ? 84.0f : (safe.bottom + 28.0f);
    UIEdgeInsets ins = UIEdgeInsetsMake(topBarBottom + (narrow ? 2.0f : 6.0f), 0.0f, bottomPad, 0.0f);
    if (!UIEdgeInsetsEqualToEdgeInsets(_tableView.contentInset, ins)) {
        _tableView.contentInset = ins;
        _tableView.scrollIndicatorInsets = ins;
    }

    [self layoutTableHeader];

    CGFloat gradLayerH = MAX(topBarBottom, _heroGradientHeight);
    CGFloat gradH = gradLayerH + 24.0f;
    _headerBgView.frame = CGRectMake(0.0f, 0.0f, w, gradH);
    _headerGradLayer.frame = CGRectMake(0.0f, 0.0f, w, gradLayerH);

    CGFloat topBarBottom2 = CGRectGetMaxY(_stickyTopBg.frame);
    CGFloat secH = 44.0f;
    CGFloat tabSide = narrow ? 12.0f : 16.0f;
    CGFloat tabW = MAX(120.0f, w - tabSide * 2.0f);
    _tabsSectionView.frame = CGRectMake(0.0f, MAX(topBarBottom2, topBarBottom2 + _tabsSlotY), w, secH);
    _tabsGlass.pillShape = YES;
    _tabsGlass.cornerRadius = secH * 0.5f;
    _tabsGlass.frame = CGRectMake(tabSide, 0.0f, tabW, secH);
    _tabsScroll.frame = _tabsGlass.contentView.bounds;
    _tabsScroll.layer.cornerRadius = secH * 0.5f;
    _tabsScroll.layer.masksToBounds = YES;
    _tabsBottomSep.hidden = YES;
    [self updateTabAppearanceAnimated:NO];
    [self scrollViewDidScroll:_tableView];
}

#pragma mark - 4-Stage Profile Scroll Transitions

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    CGFloat topBarBottom = CGRectGetMaxY(_stickyTopBg.frame);
    CGFloat offY = scrollView.contentOffset.y + scrollView.contentInset.top;
    CGFloat w = self.view.bounds.size.width;
    BOOL narrow = (w <= 320.0f);

    /* Sticky floating glass capsule tabs follow header slot smoothly and pin below topBarBottom */
    if (!_tabsSectionView.hidden) {
        CGFloat naturalY = topBarBottom + _tabsSlotY - offY;
        CGFloat tabsY = MAX(topBarBottom + 4.0f, naturalY);
        CGFloat secH = 44.0f;
        CGFloat tabSide = narrow ? 12.0f : 16.0f;
        CGFloat tabW = MAX(120.0f, w - tabSide * 2.0f);
        CGRect targetTabsFrame = CGRectMake(0.0f, tabsY, w, secH);
        if (!CGRectEqualToRect(_tabsSectionView.frame, targetTabsFrame)) {
            _tabsSectionView.frame = targetTabsFrame;
        }
        CGRect targetGlassFrame = CGRectMake(tabSide, 0.0f, tabW, secH);
        if (!CGRectEqualToRect(_tabsGlass.frame, targetGlassFrame)) {
            _tabsGlass.frame = targetGlassFrame;
            _tabsScroll.frame = _tabsGlass.contentView.bounds;
            _tabsScroll.layer.cornerRadius = secH * 0.5f;
            _tabsBottomSep.hidden = YES;
        }
        BOOL stuck = (naturalY <= topBarBottom + 5.0f);
        if (_tabsStuck != stuck) {
            _tabsStuck = stuck;
            _tabsSectionView.backgroundColor = [UIColor clearColor];
        }
    }

    /* Keep hero gradient pinned behind header area while scrolling */
    if (_heroGradientHeight > 0.0f) {
        CGFloat gradLayerH = MAX(topBarBottom, _heroGradientHeight - offY);
        CGFloat gradH = gradLayerH + 24.0f;
        CGRect gf = CGRectMake(0.0f, 0.0f, w, gradH);
        CGRect glf = CGRectMake(0.0f, 0.0f, w, gradLayerH);
        if (!CGRectEqualToRect(_headerBgView.frame, gf) || !CGRectEqualToRect(_headerGradLayer.frame, glf)) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            _headerBgView.frame = gf;
            _headerGradLayer.frame = glf;
            [CATransaction commit];
        }
    }

    /* Stage 1 -> 2 -> 3 -> 4 smooth collapse */
    CGFloat avCollapseStart = 12.0f;
    CGFloat avCollapseEnd = MAX(60.0f, CGRectGetMaxY(_avatarView.frame));
    CGFloat avFrac = MIN(1.0f, MAX(0.0f, (offY - avCollapseStart) / MAX(1.0f, avCollapseEnd - avCollapseStart)));
    if (fabsf((float)(avFrac - _lastAvFrac)) > 0.002f) {
        _lastAvFrac = avFrac;
        _avatarView.alpha = 1.0f - avFrac;
        CGFloat avScale = 1.0f - avFrac * 0.25f;
        _avatarView.transform = CGAffineTransformMakeScale(avScale, avScale);
    }

    CGFloat nameY = CGRectGetMaxY(_nameLabel.frame);
    CGFloat barFrac = MIN(1.0f, MAX(0.0f, (offY - (nameY - 56.0f)) / 36.0f));
    if (fabsf((float)(barFrac - _lastBarFrac)) > 0.002f) {
        _lastBarFrac = barFrac;
        _stickyTopBg.alpha = barFrac;
        _compactTitleLabel.alpha = barFrac;
        _compactSubtitleLabel.alpha = barFrac;
        _compactVerifiedBg.alpha = barFrac;
        _compactVerifiedFg.alpha = barFrac;
    }

    /* Infinite load next batch when near bottom */
    if (scrollView.contentSize.height > scrollView.bounds.size.height) {
        CGFloat distBottom = scrollView.contentSize.height - (scrollView.contentOffset.y + scrollView.bounds.size.height);
        if (distBottom < 380.0f) {
            [self loadMediaForTab:_selectedTabKind reset:NO];
        }
    }

    /* Floating month/year date badge while scrolling shared media */
    NSArray *vis = [_tableView indexPathsForVisibleRows];
    if (vis.count > 0 && _selectedTabKind != MGProfileTabGifts && offY > (_tableHeader.bounds.size.height - 20.0f)) {
        NSIndexPath *topIp = [vis objectAtIndex:0];
        NSArray *items = _tabItems[_selectedTabKind];
        NSUInteger idx = (_selectedTabKind == MGProfileTabMedia) ? (NSUInteger)topIp.row * 3u : (NSUInteger)topIp.row;
        if (idx < items.count) {
            MGMessageItem *m = [items objectAtIndex:idx];
            if (m.date > 0) {
                int32_t monthKey = (int32_t)(m.date / (86400 * 28));
                if (monthKey != _lastDateBadgeMonthKey || !_lastDateBadgeString.length) {
                    static NSDateFormatter *sMonthFmt = nil;
                    if (!sMonthFmt) {
                        sMonthFmt = [[NSDateFormatter alloc] init];
                        sMonthFmt.locale = [NSLocale currentLocale];
                        sMonthFmt.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"MMMMyyyy" options:0 locale:sMonthFmt.locale];
                    }
                    NSString *dstr = [sMonthFmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)m.date]];
                    if (dstr.length) {
                        dstr = [dstr stringByReplacingOccurrencesOfString:@" г." withString:@""];
                        dstr = [dstr stringByReplacingOccurrencesOfString:@" Г." withString:@""];
                        dstr = [dstr stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                        if (dstr.length > 0) {
                            dstr = [NSString stringWithFormat:@"%@%@",
                                    [[dstr substringToIndex:1] uppercaseString],
                                    [dstr substringFromIndex:1]];
                        }
                        _lastDateBadgeMonthKey = monthKey;
                        [_lastDateBadgeString release];
                        _lastDateBadgeString = [dstr copy];
                        _dateBadgeLabel.text = _lastDateBadgeString;
                        CGSize sz = [_dateBadgeLabel.text sizeWithFont:_dateBadgeLabel.font];
                        CGFloat pw = MAX(80.0f, sz.width + 24.0f);
                        _dateBadgeBg.frame = CGRectMake((w - pw) * 0.5f, topBarBottom + 48.0f, pw, 26.0f);
                        _dateBadgeLabel.frame = _dateBadgeBg.bounds;
                    }
                }
                if (_lastDateBadgeString.length) {
                    _dateBadgeBg.alpha = 1.0f;
                    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideDateBadge) object:nil];
                    [self performSelector:@selector(hideDateBadge) withObject:nil afterDelay:1.0];
                }
            }
        }
    }
}

- (void)hideDateBadge {
    [UIView animateWithDuration:0.25 animations:^{
        _dateBadgeBg.alpha = 0.0f;
    }];
}

#pragma mark - Shared Media & Gifts Table DataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    if (_isSelfProfile && !_isSavedMessages) return 0;
    return 1;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return 0.0f;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section;
    NSArray *items = _tabItems[_selectedTabKind];
    if (items.count == 0) return 1;
    if (_selectedTabKind == MGProfileTabMedia || _selectedTabKind == MGProfileTabGifts) {
        return (NSInteger)((items.count + 2u) / 3u);
    }
    return (NSInteger)items.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (_tabItems[_selectedTabKind].count == 0) return 180.0f;
    if (_selectedTabKind == MGProfileTabMedia) {
        CGFloat tileSz = floorf((tableView.bounds.size.width - 3.0f) / 3.0f);
        return tileSz + 1.5f;
    }
    if (_selectedTabKind == MGProfileTabGifts) {
        CGFloat side = (tableView.bounds.size.width <= 320.0f) ? 10.0f : 12.0f;
        CGFloat gap = (tableView.bounds.size.width <= 320.0f) ? 6.0f : 8.0f;
        CGFloat cardSz = floorf((tableView.bounds.size.width - side * 2.0f - gap * 2.0f) / 3.0f);
        return cardSz + gap;
    }
    NSInteger count = (NSInteger)_tabItems[_selectedTabKind].count;
    CGFloat rowH = (tableView.bounds.size.width <= 320.0f) ? 62.0f : 68.0f;
    if (indexPath.row == 0) rowH += 10.0f;
    if (indexPath.row == count - 1) rowH += 14.0f;
    return rowH;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSArray *items = _tabItems[_selectedTabKind];
    if (items.count == 0) {
        static NSString *eid = @"MGProfileSharedEmptyCell";
        MGProfileSharedEmptyCell *cell = (MGProfileSharedEmptyCell *)[tableView dequeueReusableCellWithIdentifier:eid];
        if (!cell) {
            cell = [[[MGProfileSharedEmptyCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:eid] autorelease];
        }
        MGIconKind ik = MGIconFolder;
        if (_selectedTabKind == MGProfileTabFiles) ik = MGIconFileDocument;
        else if (_selectedTabKind == MGProfileTabLinks) ik = MGIconGlobe;
        else if (_selectedTabKind == MGProfileTabMusic) ik = MGIconMusicPlay;
        else if (_selectedTabKind == MGProfileTabVoice) ik = MGIconMic;
        else if (_selectedTabKind == MGProfileTabGifts) ik = MGIconGift;
        BOOL loading = _tabLoading[_selectedTabKind];
        NSString *msg = loading ? MGLoc(@"Profile.LoadingMedia") : MGLoc(@"Profile.NoSharedItems");
        [cell configureWithText:msg icon:ik loading:loading];
        return cell;
    }

    if (_selectedTabKind == MGProfileTabGifts) {
        static NSString *gfid = @"MGProfileGiftRow";
        MGProfileGiftGridCell *cell = (MGProfileGiftGridCell *)[tableView dequeueReusableCellWithIdentifier:gfid];
        if (!cell) {
            cell = [[[MGProfileGiftGridCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:gfid] autorelease];
        }
        NSUInteger base = (NSUInteger)indexPath.row * 3u;
        NSUInteger take = MIN((NSUInteger)3u, items.count - base);
        NSArray *slice = [items subarrayWithRange:NSMakeRange(base, take)];
        [cell configureWithGifts:slice width:tableView.bounds.size.width];
        cell.onTapIndex = ^(NSUInteger col) {
            NSUInteger target = base + col;
            if (target < items.count) {
                [self showGiftModal:[items objectAtIndex:target]];
            }
        };
        return cell;
    }

    if (_selectedTabKind == MGProfileTabMedia) {
        static NSString *gid = @"MGProfileGridRow";
        MGProfileMediaGridCell *cell = (MGProfileMediaGridCell *)[tableView dequeueReusableCellWithIdentifier:gid];
        if (!cell) {
            cell = [[[MGProfileMediaGridCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:gid] autorelease];
        }
        NSUInteger base = (NSUInteger)indexPath.row * 3u;
        NSUInteger take = MIN((NSUInteger)3u, items.count - base);
        NSArray *slice = [items subarrayWithRange:NSMakeRange(base, take)];
        [cell configureWithItems:slice width:tableView.bounds.size.width];
        cell.onTapIndex = ^(NSUInteger col) {
            NSUInteger target = base + col;
            if (target < items.count) {
                [self openMediaItemAtIndex:target];
            }
        };
        return cell;
    }

    static NSString *lid = @"MGProfileSharedItemCell";
    MGProfileSharedItemCell *cell = (MGProfileSharedItemCell *)[tableView dequeueReusableCellWithIdentifier:lid];
    if (!cell) {
        cell = [[[MGProfileSharedItemCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:lid] autorelease];
    }

    MGMessageItem *m = [items objectAtIndex:(NSUInteger)indexPath.row];
    CGFloat side = (tableView.bounds.size.width <= 320.0f) ? 12.0f : 16.0f;
    BOOL isFirst = (indexPath.row == 0);
    BOOL isLast = (indexPath.row == (NSInteger)items.count - 1);
    NSString *dateStr = MGProfileSharedDateString(m.date);
    if (!dateStr.length) dateStr = m.formattedTime ? m.formattedTime : @"";

    MGProfileSharedKind kind = MGProfileSharedKindFile;
    NSString *title = @"";
    NSString *subtitle = @"";
    if (_selectedTabKind == MGProfileTabFiles) {
        kind = MGProfileSharedKindFile;
        NSString *fn = [[MGSession shared] documentFileNameForMessage:m];
        if (!fn.length) fn = m.docFileName;
        title = fn.length ? fn : MGLoc(@"Media.File");
        NSString *ext = [[fn pathExtension] uppercaseString];
        NSString *sz = MGProfileSharedSizeString(m.docSize);
        NSMutableArray *parts = [NSMutableArray array];
        if (ext.length > 0 && ext.length <= 6) [parts addObject:ext];
        if (sz.length) [parts addObject:sz];
        if (dateStr.length) [parts addObject:dateStr];
        subtitle = [parts componentsJoinedByString:@" \u00B7 "];
        if (!subtitle.length) subtitle = m.senderName ? m.senderName : @"";
    } else if (_selectedTabKind == MGProfileTabLinks) {
        kind = MGProfileSharedKindLink;
        title = m.text.length ? m.text : @"URL";
        NSString *host = MGProfileSharedLinkHost(m.text);
        if (!host.length) host = m.senderName.length ? m.senderName : _dialog.title;
        if (host.length && dateStr.length) {
            subtitle = [NSString stringWithFormat:@"%@ \u00B7 %@", host, dateStr];
        } else {
            subtitle = host.length ? host : dateStr;
        }
    } else if (_selectedTabKind == MGProfileTabMusic) {
        kind = MGProfileSharedKindMusic;
        NSString *mt = nil;
        NSString *ar = nil;
        MGProfileSharedMusicMeta(m, &mt, &ar);
        title = mt ? mt : @"";
        int32_t dur = MAX(0, m.docDuration);
        NSString *durStr = (m.docDuration > 0) ? [NSString stringWithFormat:@"%d:%02d", dur / 60, dur % 60] : @"";
        NSMutableArray *parts = [NSMutableArray array];
        if (ar.length) [parts addObject:ar];
        if (durStr.length) [parts addObject:durStr];
        if (parts.count == 0 && dateStr.length) [parts addObject:dateStr];
        subtitle = [parts componentsJoinedByString:@" \u00B7 "];
    } else {
        BOOL isVideo = (m.mediaType == 8);
        kind = isVideo ? MGProfileSharedKindVideo : MGProfileSharedKindVoice;
        title = isVideo ? MGLoc(@"Media.VideoMessage") : MGLoc(@"Media.Voice");
        int32_t dur = MAX(0, m.docDuration);
        NSString *durStr = (m.docDuration > 0) ? [NSString stringWithFormat:@"%d:%02d", dur / 60, dur % 60] : @"";
        NSMutableArray *parts = [NSMutableArray array];
        if (durStr.length) [parts addObject:durStr];
        if (dateStr.length) [parts addObject:dateStr];
        subtitle = [parts componentsJoinedByString:@" \u00B7 "];
    }
    [cell configureWithKind:kind title:title subtitle:subtitle isFirst:isFirst isLast:isLast sideInset:side];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSArray *items = _tabItems[_selectedTabKind];
    if (items.count == 0 || _selectedTabKind == MGProfileTabMedia || _selectedTabKind == MGProfileTabGifts) return;
    MGMessageItem *m = [items objectAtIndex:(NSUInteger)indexPath.row];
    if (_selectedTabKind == MGProfileTabMusic) {
        [[MGMusicPlayer shared] playTracks:items startIndex:(NSUInteger)indexPath.row playlistTitle:_nameLabel.text];
        return;
    }
    if (_selectedTabKind == MGProfileTabFiles) {
        MGSession *sess = [MGSession shared];
        if ([sess isDocumentCachedForMessage:m]) {
            NSString *p = [sess cachedDocumentPathForMessage:m];
            [self presentPreviewForPath:p];
            return;
        }
        [self showToast:MGLoc(@"File.Downloading")];
        [sess downloadDocumentForMessage:m completionWithError:^(NSString *filePath, NSString *error) {
            if (filePath.length) {
                [self presentPreviewForPath:filePath];
            } else if (error.length) {
                [self showToast:error];
            }
        }];
    } else {
        [self openChatForPeerAtMessageId:m.msgId];
    }
}

- (void)openMediaItemAtIndex:(NSUInteger)index {
    NSArray *items = _tabItems[MGProfileTabMedia];
    if (index >= items.count) return;
    [MGMediaViewerView presentInView:self.view
                               items:items
                          startIndex:index
                         dialogTitle:_nameLabel.text
                        shareHandler:^(NSString *path) {
        [self presentPreviewForPath:path];
    }
                   viewInChatHandler:^(MGMessageItem *clickedMsg) {
        if (clickedMsg && clickedMsg.msgId > 0) {
            [self openChatForPeerAtMessageId:clickedMsg.msgId];
        }
    }];
}

- (void)presentPreviewForPath:(NSString *)path {
    if (!path.length) return;
    [_docInteraction release];
    _docInteraction = [[UIDocumentInteractionController interactionControllerWithURL:[NSURL fileURLWithPath:path]] retain];
    _docInteraction.delegate = self;
    if (![_docInteraction presentPreviewAnimated:YES]) {
        [_docInteraction presentOptionsMenuFromRect:self.view.bounds inView:self.view animated:YES];
    }
}

- (UIViewController *)documentInteractionControllerViewControllerForPreview:(UIDocumentInteractionController *)controller {
    (void)controller;
    return self;
}

@end
