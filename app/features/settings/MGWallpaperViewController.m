#import "MGSettingsKit.h"
#import "MGChatPreviewView.h"
#import "MGPlatform.h"
#import "MGTheme.h"

@interface MGWallpaperViewController : MGSetBaseViewController
@end

@interface MGWallpaperViewController () {
    MGChatPreviewView *_preview;
}
@end

static NSUInteger MGWallpaperBadgeHex(MGWallpaperKind kind) {
    switch ((NSInteger)kind) {
        case MGWallpaperClassic:    return 0x6BA587;
        case MGWallpaperSkyViolet:  return 0x7A8CEB;
        case MGWallpaperAqua:       return 0x45B7B8;
        case MGWallpaperOrchid:     return 0xA855F7;
        case MGWallpaperMint:       return 0x34D399;
        case MGWallpaperPeriwinkle: return 0x818CF8;
        case MGWallpaperMeadow:     return 0x4CAF50;
        case MGWallpaperSunset:     return 0xF59E0B;
        case MGWallpaperPeach:      return 0xFB7185;
        case MGWallpaperLegacy:     return 0x5AC8FA;
        default:                    return 0x0088FF;
    }
}

@implementation MGWallpaperViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGSetLoc(@"Chat Background", @"Фон чатов");
        self.showBackButton = YES;
    }
    return self;
}

- (void)dealloc {
    [_preview release];
    [super dealloc];
}

- (UIView *)buildTableHeaderViewForWidth:(CGFloat)w {
    CGFloat side = MGSetCardSideInset(w);
    CGFloat topPad = 8.0f;
    CGFloat botPad = 6.0f;
    CGFloat cardW = MAX(120.0f, w - side * 2.0f);
    CGFloat cardH = (w <= 320.0f) ? 156.0f : 184.0f;
    CGFloat totalH = topPad + cardH + botPad;

    UIView *container = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, totalH)] autorelease];
    container.backgroundColor = [UIColor clearColor];

    if (!_preview) {
        _preview = [[MGChatPreviewView alloc] initWithFrame:CGRectMake(side, topPad, cardW, cardH)];
    } else {
        [_preview removeFromSuperview];
        _preview.frame = CGRectMake(side, topPad, cardW, cardH);
    }
    _preview.layer.cornerRadius = 26.0f;
    _preview.layer.masksToBounds = YES;
    [_preview reloadPreview];
    [container addSubview:_preview];

    return container;
}

- (void)rebuildSections {
    [_sections removeAllObjects];

    __block MGWallpaperViewController *weakSelf = self;

    MGSetSection *effSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Wallpaper Effects", @"Эффекты фона")
                                                    footer:nil];
    MGSetRow *blurRow = [MGSetRow toggle:MGSetLoc(@"Blurred", @"Размытие")
                                      on:[MGTheme wallpaperBlurEnabled]
                                onSwitch:^(BOOL on) {
        [MGTheme setWallpaperBlurEnabled:on];
        if (weakSelf && weakSelf->_preview) {
            [weakSelf->_preview reloadPreview];
        }
    }];
    blurRow.hasIcon = YES;
    blurRow.icon = MGIconGradient;
    blurRow.iconColor = MGSetRGB(0x5E5CE6);
    [effSec addRow:blurRow];

    MGSetRow *motionRow = [MGSetRow toggle:MGSetLoc(@"Motion", @"Движение")
                                        on:[MGTheme wallpaperMotionEnabled]
                                  onSwitch:^(BOOL on) {
        [MGTheme setWallpaperMotionEnabled:on];
    }];
    motionRow.hasIcon = YES;
    motionRow.icon = MGIconAppearance;
    motionRow.iconColor = MGSetRGB(0x32ADE6);
    [effSec addRow:motionRow];
    [_sections addObject:effSec];

    MGSetSection *sec = [MGSetSection sectionWithHeader:MGSetLoc(@"Chat Background", @"Фон чатов")
                                                 footer:nil];
    NSInteger count = [MGTheme wallpaperCount];
    MGWallpaperKind activeKind = [MGTheme wallpaperKind];

    for (NSInteger i = 0; i < count; ++i) {
        MGWallpaperKind kind = (MGWallpaperKind)i;
        NSString *title = [MGTheme wallpaperTitle:kind];
        BOOL checked = (activeKind == kind);
        MGSetRow *row = [MGSetRow check:title checked:checked onTap:^{
            [MGTheme setWallpaperKind:kind];
        }];
        row.hasIcon = YES;
        row.icon = MGIconWallpaper;
        row.iconColor = MGSetRGB(MGWallpaperBadgeHex(kind));
        [sec addRow:row];
    }

    [_sections addObject:sec];
}

- (void)applyTheme {
    [self rebuildSections];
    [super applyTheme];
    if (_preview) {
        [_preview reloadPreview];
    }
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Chat Background", @"Фон чатов");
    [super onLanguageChanged];
}

@end
