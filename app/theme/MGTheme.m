#import "MGTheme.h"
#import "MGSpring.h"
#include <math.h>
#include <objc/message.h>

NSString *const MGThemeDidChangeNotification = @"MGThemeDidChangeNotification";
static NSString *const kMGThemeKindKey = @"mg.theme.kind";
static NSString *const kMGAccentHexKey = @"mg.theme.accent";
static NSString *const kMGWallpaperKindKey = @"mg.theme.wallpaper";
static NSString *const kMGEmojiThemeKey = @"mg.theme.emoticon";
static NSString *const kMGNightModeKey = @"mg.theme.night";
static NSString *const kMGBubbleRadiusKey = @"mg.theme.bubble_radius";
static NSString *const kMGMergeBubbleCornersKey = @"mg.theme.merge_bubble_corners";
static NSString *const kMGChatFontSizeKey = @"mg.theme.chat_font_size";
static NSString *const kMGListFontSizeKey = @"mg.theme.list_font_size";
static NSString *const kMGUseSystemFontSizeKey = @"mg.theme.use_system_font_size";
static NSString *const kMGWallpaperBlurKey = @"mg.theme.wallpaper_blur";
static NSString *const kMGWallpaperMotionKey = @"mg.theme.wallpaper_motion";
static NSString *const kMGWallpaperPatternIntensityKey = @"mg.theme.wallpaper_pattern_intensity";
static NSString *const kMGAutoNightModeKey = @"mg.theme.auto_night_mode";
static NSString *const kMGAutoNightFromMinKey = @"mg.theme.auto_night_from_min";
static NSString *const kMGAutoNightToMinKey = @"mg.theme.auto_night_to_min";
static NSString *const kMGAutoNightBrightnessKey = @"mg.theme.auto_night_brightness";
static NSString *const kMGPowerSavingKey = @"mg.theme.power_saving";
static NSString *const kMGAnimationsEnabledKey = @"mg.theme.animations_enabled";
static NSString *const kMGAutoplayGifsKey = @"mg.theme.autoplay_gifs";
static NSString *const kMGAutoplayVideosKey = @"mg.theme.autoplay_videos";
static NSString *const kMGLoopStickersKey = @"mg.theme.loop_stickers";
static NSString *const kMGLoopEmojiKey = @"mg.theme.loop_emoji";
static NSString *const kMGTapNextMediaKey = @"mg.theme.tap_next_media";
static NSString *const kMGSelectedAppIconKey = @"mg.theme.selected_app_icon";
static NSString *const kMGCustomAccentFlagKey = @"mg.theme.custom_accent";
static NSString *const kMGCustomWpFlagKey = @"mg.theme.custom_wp";
static NSString *const kMGServerThemesCacheKey = @"mg.theme.server_cache";

static UIColor *ColorFromRGB(NSUInteger rgb, CGFloat alpha) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0f
                           green:((rgb >> 8) & 0xff) / 255.0f
                            blue:(rgb & 0xff) / 255.0f
                           alpha:alpha];
}

static BOOL UIColorIsNearlyWhite(UIColor *color) {
    if (!color) return NO;
    CGFloat r = 0.0f, g = 0.0f, b = 0.0f, a = 1.0f;
    if ([color respondsToSelector:@selector(getRed:green:blue:alpha:)] &&
        [color getRed:&r green:&g blue:&b alpha:&a]) {
        return (r >= 0.92f && g >= 0.92f && b >= 0.92f && a >= 0.5f);
    }
    CGColorRef cg = color.CGColor;
    if (!cg) return NO;
    const CGFloat *comps = CGColorGetComponents(cg);
    size_t n = CGColorGetNumberOfComponents(cg);
    if (n >= 4) {
        return (comps[0] >= 0.92f && comps[1] >= 0.92f && comps[2] >= 0.92f && comps[3] >= 0.5f);
    }
    if (n == 2) {
        return (comps[0] >= 0.92f && comps[1] >= 0.5f);
    }
    return NO;
}

static BOOL ColorIsLight(NSUInteger rgb) {
    CGFloat r = ((rgb >> 16) & 0xff) / 255.0f;
    CGFloat g = ((rgb >> 8) & 0xff) / 255.0f;
    CGFloat b = (rgb & 0xff) / 255.0f;
    return (0.299f * r + 0.587f * g + 0.114f * b) > 0.72f;
}

static UIColor *WarmBubbleTop(NSUInteger rgb, BOOL isDark) {
    CGFloat r = ((rgb >> 16) & 0xff) / 255.0f;
    CGFloat g = ((rgb >> 8) & 0xff) / 255.0f;
    CGFloat b = (rgb & 0xff) / 255.0f;
    if (isDark) {
        r = r * 0.74f + 0.04f;
        g = g * 0.74f + 0.03f;
        b = b * 0.70f + 0.01f;
    } else {
        r = r * 0.90f + 0.07f;
        g = g * 0.90f + 0.06f;
        b = b * 0.88f + 0.04f;
    }
    return [UIColor colorWithRed:MAX(0.0f, MIN(1.0f, r))
                           green:MAX(0.0f, MIN(1.0f, g))
                            blue:MAX(0.0f, MIN(1.0f, b))
                           alpha:1.0f];
}

static UIColor *WarmBubbleBottom(NSUInteger rgb, BOOL isDark) {
    CGFloat r = ((rgb >> 16) & 0xff) / 255.0f;
    CGFloat g = ((rgb >> 8) & 0xff) / 255.0f;
    CGFloat b = (rgb & 0xff) / 255.0f;
    if (isDark) {
        r = r * 0.65f + 0.02f;
        g = g * 0.68f + 0.04f;
        b = b * 0.60f;
    } else {
        r = r * 0.82f + 0.03f;
        g = g * 0.83f + 0.04f;
        b = b * 0.78f + 0.01f;
    }
    return [UIColor colorWithRed:MAX(0.0f, MIN(1.0f, r))
                           green:MAX(0.0f, MIN(1.0f, g))
                            blue:MAX(0.0f, MIN(1.0f, b))
                           alpha:1.0f];
}

@interface MGTheme ()
@property (nonatomic, assign, readwrite) MGThemeKind kind;
@property (nonatomic, assign, readwrite) BOOL isDark;
@property (nonatomic, copy, readwrite) NSString *activeEmoticon;
@property (nonatomic, retain, readwrite) NSArray *activeWallpaperColors;
@property (nonatomic, assign, readwrite) int64_t activePatternDocId;
@property (nonatomic, assign, readwrite) NSInteger activePatternIntensity;
@property (nonatomic, retain, readwrite) UIColor *backgroundColor;
@property (nonatomic, retain, readwrite) UIColor *groupedBackgroundColor;
@property (nonatomic, retain, readwrite) UIColor *surfaceColor;
@property (nonatomic, retain, readwrite) UIColor *glassTintColor;
@property (nonatomic, retain, readwrite) UIColor *glassBorderColor;
@property (nonatomic, retain, readwrite) UIColor *glassHighlightColor;
@property (nonatomic, retain, readwrite) UIColor *separatorColor;
@property (nonatomic, retain, readwrite) UIColor *primaryTextColor;
@property (nonatomic, retain, readwrite) UIColor *secondaryTextColor;
@property (nonatomic, retain, readwrite) UIColor *accentColor;
@property (nonatomic, retain, readwrite) UIColor *brandSkyColor;
@property (nonatomic, retain, readwrite) UIColor *incomingBubbleColor;
@property (nonatomic, retain, readwrite) UIColor *outgoingBubbleTopColor;
@property (nonatomic, retain, readwrite) UIColor *outgoingBubbleBottomColor;
@property (nonatomic, retain, readwrite) UIColor *outgoingTextColor;
@property (nonatomic, retain, readwrite) UIColor *unreadBadgeColor;
@property (nonatomic, retain, readwrite) UIColor *unreadBadgeTextColor;
@property (nonatomic, retain, readwrite) UIColor *mutedBadgeColor;
@property (nonatomic, retain, readwrite) UIColor *onlineGreenColor;
@property (nonatomic, retain, readwrite) UIColor *destructiveColor;
@property (nonatomic, retain, readwrite) UIColor *pinnedRowBackgroundColor;
@property (nonatomic, retain, readwrite) UIColor *highlightedBackgroundColor;
@property (nonatomic, retain, readwrite) UIColor *systemRedBadgeColor;
@property (nonatomic, retain, readwrite) UIColor *draftTextColor;
@property (nonatomic, retain, readwrite) UIColor *sectionHeaderTextColor;
@property (nonatomic, retain, readwrite) UIColor *tabUnselectedColor;
@property (nonatomic, retain, readwrite) UIColor *disclosureArrowColor;
@property (nonatomic, retain, readwrite) UIColor *swipeDestructiveColor;
@property (nonatomic, retain, readwrite) UIColor *swipePinColor;
@property (nonatomic, retain, readwrite) UIColor *swipeMuteColor;
@property (nonatomic, retain, readwrite) UIColor *swipeArchiveColor;
@property (nonatomic, assign, readwrite) CGFloat chatFontSize;
@property (nonatomic, assign, readwrite) CGFloat listFontSize;
@property (nonatomic, assign, readwrite) BOOL useSystemFontSize;
@property (nonatomic, assign, readwrite) BOOL mergeBubbleCorners;
@property (nonatomic, assign, readwrite) BOOL wallpaperBlurEnabled;
@property (nonatomic, assign, readwrite) BOOL wallpaperMotionEnabled;
@property (nonatomic, assign, readwrite) NSInteger wallpaperPatternIntensity;
@property (nonatomic, assign, readwrite) BOOL animationsEnabled;
@property (nonatomic, assign, readwrite) BOOL powerSavingEnabled;
@property (nonatomic, assign, readwrite) BOOL autoplayGifs;
@property (nonatomic, assign, readwrite) BOOL autoplayVideos;
@property (nonatomic, assign, readwrite) BOOL loopStickers;
@property (nonatomic, assign, readwrite) BOOL loopEmoji;
@property (nonatomic, assign, readwrite) BOOL tapNextMedia;
@property (nonatomic, copy, readwrite) NSString *selectedAppIconName;
@end

static MGTheme *sCurrentTheme = nil;
static NSMutableDictionary *sServerThemes = nil;
static BOOL sMGRadiusLoaded = NO;
static CGFloat sMGRadius = 16.0f;
static BOOL sMGAccentLoaded = NO;
static NSUInteger sMGAccent = 0x0088FF;
static UIView *sCrossfadeOverlay = nil;

@implementation MGTheme

@synthesize kind = _kind, isDark = _isDark;
@synthesize activeEmoticon = _activeEmoticon, activeWallpaperColors = _activeWallpaperColors;
@synthesize activePatternDocId = _activePatternDocId, activePatternIntensity = _activePatternIntensity;
@synthesize backgroundColor = _backgroundColor, groupedBackgroundColor = _groupedBackgroundColor;
@synthesize surfaceColor = _surfaceColor, glassTintColor = _glassTintColor;
@synthesize glassBorderColor = _glassBorderColor, glassHighlightColor = _glassHighlightColor;
@synthesize separatorColor = _separatorColor, primaryTextColor = _primaryTextColor;
@synthesize secondaryTextColor = _secondaryTextColor, accentColor = _accentColor;
@synthesize brandSkyColor = _brandSkyColor, incomingBubbleColor = _incomingBubbleColor;
@synthesize outgoingBubbleTopColor = _outgoingBubbleTopColor, outgoingBubbleBottomColor = _outgoingBubbleBottomColor;
@synthesize outgoingTextColor = _outgoingTextColor, unreadBadgeColor = _unreadBadgeColor;
@synthesize unreadBadgeTextColor = _unreadBadgeTextColor;
@synthesize mutedBadgeColor = _mutedBadgeColor, onlineGreenColor = _onlineGreenColor;
@synthesize destructiveColor = _destructiveColor;
@synthesize pinnedRowBackgroundColor = _pinnedRowBackgroundColor;
@synthesize highlightedBackgroundColor = _highlightedBackgroundColor;
@synthesize systemRedBadgeColor = _systemRedBadgeColor;
@synthesize draftTextColor = _draftTextColor;
@synthesize sectionHeaderTextColor = _sectionHeaderTextColor;
@synthesize tabUnselectedColor = _tabUnselectedColor;
@synthesize disclosureArrowColor = _disclosureArrowColor;
@synthesize swipeDestructiveColor = _swipeDestructiveColor;
@synthesize swipePinColor = _swipePinColor;
@synthesize swipeMuteColor = _swipeMuteColor;
@synthesize swipeArchiveColor = _swipeArchiveColor;
@synthesize chatFontSize = _chatFontSize;
@synthesize listFontSize = _listFontSize;
@synthesize useSystemFontSize = _useSystemFontSize;
@synthesize mergeBubbleCorners = _mergeBubbleCorners;
@synthesize wallpaperBlurEnabled = _wallpaperBlurEnabled;
@synthesize wallpaperMotionEnabled = _wallpaperMotionEnabled;
@synthesize wallpaperPatternIntensity = _wallpaperPatternIntensity;
@synthesize animationsEnabled = _animationsEnabled;
@synthesize powerSavingEnabled = _powerSavingEnabled;
@synthesize autoplayGifs = _autoplayGifs;
@synthesize autoplayVideos = _autoplayVideos;
@synthesize loopStickers = _loopStickers;
@synthesize loopEmoji = _loopEmoji;
@synthesize tapNextMedia = _tapNextMedia;
@synthesize selectedAppIconName = _selectedAppIconName;

- (void)dealloc {
    [_activeEmoticon release];
    [_activeWallpaperColors release];
    [_backgroundColor release];
    [_groupedBackgroundColor release];
    [_surfaceColor release];
    [_glassTintColor release];
    [_glassBorderColor release];
    [_glassHighlightColor release];
    [_separatorColor release];
    [_primaryTextColor release];
    [_secondaryTextColor release];
    [_accentColor release];
    [_brandSkyColor release];
    [_incomingBubbleColor release];
    [_outgoingBubbleTopColor release];
    [_outgoingBubbleBottomColor release];
    [_outgoingTextColor release];
    [_unreadBadgeColor release];
    [_unreadBadgeTextColor release];
    [_mutedBadgeColor release];
    [_onlineGreenColor release];
    [_destructiveColor release];
    [_pinnedRowBackgroundColor release];
    [_highlightedBackgroundColor release];
    [_systemRedBadgeColor release];
    [_draftTextColor release];
    [_sectionHeaderTextColor release];
    [_tabUnselectedColor release];
    [_disclosureArrowColor release];
    [_swipeDestructiveColor release];
    [_swipePinColor release];
    [_swipeMuteColor release];
    [_swipeArchiveColor release];
    [_selectedAppIconName release];
    [super dealloc];
}

+ (NSArray *)emojiThemeEmoticons {
    static NSArray *list = nil;
    if (!list) {
        list = [[NSArray alloc] initWithObjects:
                @"🏠", @"🐤", @"☃️", @"💎", @"👩‍🏫",
                @"🌷", @"💜", @"🎄", @"🎮", @"🎨", nil];
    }
    return list;
}

+ (NSDictionary *)builtinSpecForEmoticon:(NSString *)emoticon dark:(BOOL)dark {
    /* Built-in fallbacks matching Telegram's 10 official Emoji Chat Themes (Day & Night) */
    if ([emoticon isEqualToString:@"🏠"]) {
        return dark
            ? [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x3E88F7], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x61BCF9], [NSNumber numberWithUnsignedInt:0x0088FF], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x101822], [NSNumber numberWithUnsignedInt:0x152230], [NSNumber numberWithUnsignedInt:0x0D131A], [NSNumber numberWithUnsignedInt:0x182534], nil], @"wp",
               [NSNumber numberWithInt:-40], @"intensity", nil]
            : [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x0088FF], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xE1FFC7], [NSNumber numberWithUnsignedInt:0xCEFAAC], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xDBDDBB], [NSNumber numberWithUnsignedInt:0x6BA587], [NSNumber numberWithUnsignedInt:0xD5D88D], [NSNumber numberWithUnsignedInt:0x88B884], nil], @"wp",
               [NSNumber numberWithInt:50], @"intensity", nil];
    }
    if ([emoticon isEqualToString:@"🐤"]) {
        return dark
            ? [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x5AC463], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x3A7942], [NSNumber numberWithUnsignedInt:0x27552F], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x111D14], [NSNumber numberWithUnsignedInt:0x17281B], [NSNumber numberWithUnsignedInt:0x0C150E], [NSNumber numberWithUnsignedInt:0x1D3021], nil], @"wp",
               [NSNumber numberWithInt:-40], @"intensity", nil]
            : [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x4DA83B], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x68B84E], [NSNumber numberWithUnsignedInt:0x458E34], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xDCEB92], [NSNumber numberWithUnsignedInt:0x8FE1D6], [NSNumber numberWithUnsignedInt:0x67A3F2], [NSNumber numberWithUnsignedInt:0x85D685], nil], @"wp",
               [NSNumber numberWithInt:50], @"intensity", nil];
    }
    if ([emoticon isEqualToString:@"☃️"]) {
        return dark
            ? [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x54B8D4], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x2F778F], [NSNumber numberWithUnsignedInt:0x1F4F5F], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x101C24], [NSNumber numberWithUnsignedInt:0x162733], [NSNumber numberWithUnsignedInt:0x0C151B], [NSNumber numberWithUnsignedInt:0x1A2E3A], nil], @"wp",
               [NSNumber numberWithInt:-40], @"intensity", nil]
            : [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x3696B8], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x4AAFC8], [NSNumber numberWithUnsignedInt:0x2F7C92], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xB0CDEB], [NSNumber numberWithUnsignedInt:0x9FB0EA], [NSNumber numberWithUnsignedInt:0xBBEAD5], [NSNumber numberWithUnsignedInt:0xB2E3DD], nil], @"wp",
               [NSNumber numberWithInt:50], @"intensity", nil];
    }
    if ([emoticon isEqualToString:@"💎"]) {
        return dark
            ? [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x7B6CE8], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x4F469C], [NSNumber numberWithUnsignedInt:0x342D6B], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x151428], [NSNumber numberWithUnsignedInt:0x1D1B36], [NSNumber numberWithUnsignedInt:0x0F0F1E], [NSNumber numberWithUnsignedInt:0x242042], nil], @"wp",
               [NSNumber numberWithInt:-40], @"intensity", nil]
            : [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x6E5EE0], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x7B68E6], [NSNumber numberWithUnsignedInt:0x5748BC], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x8ADBF2], [NSNumber numberWithUnsignedInt:0x888DEC], [NSNumber numberWithUnsignedInt:0xE39FEA], [NSNumber numberWithUnsignedInt:0x679CED], nil], @"wp",
               [NSNumber numberWithInt:50], @"intensity", nil];
    }
    if ([emoticon isEqualToString:@"👩‍🏫"]) {
        return dark
            ? [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x5BB38F], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x3A725D], [NSNumber numberWithUnsignedInt:0x244B3D], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x111A18], [NSNumber numberWithUnsignedInt:0x162420], [NSNumber numberWithUnsignedInt:0x0D1312], [NSNumber numberWithUnsignedInt:0x1C2B27], nil], @"wp",
               [NSNumber numberWithInt:-40], @"intensity", nil]
            : [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x2F8F6B], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x3EA47E], [NSNumber numberWithUnsignedInt:0x2B785B], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xDAEAC8], [NSNumber numberWithUnsignedInt:0xBBEAD5], [NSNumber numberWithUnsignedInt:0x8FE1D6], [NSNumber numberWithUnsignedInt:0xB2E3DD], nil], @"wp",
               [NSNumber numberWithInt:50], @"intensity", nil];
    }
    if ([emoticon isEqualToString:@"🌷"]) {
        return dark
            ? [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0xED786C], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x9E444B], [NSNumber numberWithUnsignedInt:0x6A2C32], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x211419], [NSNumber numberWithUnsignedInt:0x2D1B22], [NSNumber numberWithUnsignedInt:0x170E12], [NSNumber numberWithUnsignedInt:0x321E26], nil], @"wp",
               [NSNumber numberWithInt:-40], @"intensity", nil]
            : [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0xDF5270], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xEA657B], [NSNumber numberWithUnsignedInt:0xBD3752], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xFFC3B2], [NSNumber numberWithUnsignedInt:0xE2C0FF], [NSNumber numberWithUnsignedInt:0xFFE7B2], [NSNumber numberWithUnsignedInt:0xF8CECE], nil], @"wp",
               [NSNumber numberWithInt:50], @"intensity", nil];
    }
    if ([emoticon isEqualToString:@"💜"]) {
        return dark
            ? [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0xB46AE0], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x703F93], [NSNumber numberWithUnsignedInt:0x492663], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x1B1324], [NSNumber numberWithUnsignedInt:0x251A30], [NSNumber numberWithUnsignedInt:0x130D1A], [NSNumber numberWithUnsignedInt:0x2B1D38], nil], @"wp",
               [NSNumber numberWithInt:-40], @"intensity", nil]
            : [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x9A48D6], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xAA5CE0], [NSNumber numberWithUnsignedInt:0x7C33B3], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x8DC0EB], [NSNumber numberWithUnsignedInt:0xB9D1EA], [NSNumber numberWithUnsignedInt:0xC6B1EF], [NSNumber numberWithUnsignedInt:0xEBD7EF], nil], @"wp",
               [NSNumber numberWithInt:50], @"intensity", nil];
    }
    if ([emoticon isEqualToString:@"🎄"]) {
        /* Christmas theme: super bright vivid sunshine-yellow gradient */
        return dark
            ? [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0xFFE042], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xFFF559], [NSNumber numberWithUnsignedInt:0xFFD438], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x16130F], [NSNumber numberWithUnsignedInt:0x201A14], [NSNumber numberWithUnsignedInt:0x0F0D0A], [NSNumber numberWithUnsignedInt:0x261E16], nil], @"wp",
               [NSNumber numberWithInt:-40], @"intensity", nil]
            : [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0xF7C325], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xFFF76E], [NSNumber numberWithUnsignedInt:0xFFDA45], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xEAA36E], [NSNumber numberWithUnsignedInt:0xF0E486], [NSNumber numberWithUnsignedInt:0xF29EBF], [NSNumber numberWithUnsignedInt:0xE8C06E], nil], @"wp",
               [NSNumber numberWithInt:50], @"intensity", nil];
    }
    if ([emoticon isEqualToString:@"🎮"]) {
        return dark
            ? [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x5C8DF6], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x4165C4], [NSNumber numberWithUnsignedInt:0x6B3FA8], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x121222], [NSNumber numberWithUnsignedInt:0x1B1830], [NSNumber numberWithUnsignedInt:0x0C0C18], [NSNumber numberWithUnsignedInt:0x221C38], nil], @"wp",
               [NSNumber numberWithInt:-40], @"intensity", nil]
            : [NSDictionary dictionaryWithObjectsAndKeys:
               [NSNumber numberWithUnsignedInt:0x5B50D6], @"accent",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x5B97F4], [NSNumber numberWithUnsignedInt:0x9F4AC7], nil], @"bubbles",
               [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x97BEEB], [NSNumber numberWithUnsignedInt:0xB1E9EA], [NSNumber numberWithUnsignedInt:0xC6B1EF], [NSNumber numberWithUnsignedInt:0xEFB7DC], nil], @"wp",
               [NSNumber numberWithInt:50], @"intensity", nil];
    }
    /* 🎨 Default / Palette — Telegram-iOS-master Day & Dark */
    return dark
        ? [NSDictionary dictionaryWithObjectsAndKeys:
           [NSNumber numberWithUnsignedInt:0x3E88F7], @"accent",
           [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x61BCF9], [NSNumber numberWithUnsignedInt:0x0088FF], nil], @"bubbles",
           [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0x14181D], [NSNumber numberWithUnsignedInt:0x1B2129], [NSNumber numberWithUnsignedInt:0x0E1114], [NSNumber numberWithUnsignedInt:0x1F2731], nil], @"wp",
           [NSNumber numberWithInt:-40], @"intensity", nil]
        : [NSDictionary dictionaryWithObjectsAndKeys:
           [NSNumber numberWithUnsignedInt:0x0088FF], @"accent",
           [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xE1FFC7], [NSNumber numberWithUnsignedInt:0xCEFAAC], nil], @"bubbles",
           [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInt:0xDBDDBB], [NSNumber numberWithUnsignedInt:0x6BA587], [NSNumber numberWithUnsignedInt:0xD5D88D], [NSNumber numberWithUnsignedInt:0x88B884], nil], @"wp",
           [NSNumber numberWithInt:50], @"intensity", nil];
}

+ (void)ensureServerThemesLoaded {
    if (!sServerThemes) {
        NSDictionary *saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kMGServerThemesCacheKey];
        sServerThemes = saved ? [saved mutableCopy] : [[NSMutableDictionary alloc] init];
    }
}

+ (NSDictionary *)previewSpecForEmoticon:(NSString *)emoticon dark:(BOOL)dark {
    [self ensureServerThemesLoaded];
    NSString *key = emoticon.length ? emoticon : @"🎨";
    NSDictionary *builtin = [self builtinSpecForEmoticon:key dark:dark];
    NSDictionary *srv = emoticon.length ? [sServerThemes objectForKey:emoticon] : nil;
    NSDictionary *variant = srv ? [srv objectForKey:(dark ? @"night" : @"day")] : nil;
    if (variant) {
        if ([key isEqualToString:@"🎄"]) {
            NSMutableDictionary *merged = [NSMutableDictionary dictionaryWithDictionary:variant];
            [merged setObject:[builtin objectForKey:@"bubbles"] forKey:@"bubbles"];
            [merged setObject:[builtin objectForKey:@"accent"] forKey:@"accent"];
            return merged;
        }
        return variant;
    }
    return builtin;
}

+ (void)updateServerEmojiThemes:(NSDictionary *)themesByEmoticon {
    if (!themesByEmoticon.count) return;
    [self ensureServerThemesLoaded];
    [sServerThemes addEntriesFromDictionary:themesByEmoticon];
    [[NSUserDefaults standardUserDefaults] setObject:sServerThemes forKey:kMGServerThemesCacheKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[self current] reloadActiveTheme];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGThemeDidChangeNotification object:nil];
}

+ (NSString *)currentEmoticon {
    NSString *em = [[NSUserDefaults standardUserDefaults] stringForKey:kMGEmojiThemeKey];
    return em.length ? em : @"🎨";
}

+ (BOOL)isNightMode {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud objectForKey:kMGNightModeKey]) {
        return [ud boolForKey:kMGNightModeKey];
    }
    MGThemeKind k = (MGThemeKind)[ud integerForKey:kMGThemeKindKey];
    return (k == MGThemeNight || k == MGThemeOLED || k == MGThemeTinted || k == MGThemeCrimsonNight);
}

+ (void)setNightMode:(BOOL)night {
    [[NSUserDefaults standardUserDefaults] setBool:night forKey:kMGNightModeKey];
    [[NSUserDefaults standardUserDefaults] setInteger:(night ? MGThemeNight : MGThemeDay) forKey:kMGThemeKindKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[self current] reloadActiveTheme];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGThemeDidChangeNotification object:nil];
}

+ (void)selectEmojiTheme:(NSString *)emoticon {
    if (!emoticon.length) emoticon = @"🎨";
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setObject:emoticon forKey:kMGEmojiThemeKey];
    [ud setBool:NO forKey:kMGCustomAccentFlagKey];
    [ud setBool:NO forKey:kMGCustomWpFlagKey];
    [ud synchronize];
    [[self current] reloadActiveTheme];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGThemeDidChangeNotification object:nil];
}

+ (CGFloat)bubbleCornerRadius {
    if (sMGRadiusLoaded) return sMGRadius;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud objectForKey:kMGBubbleRadiusKey]) {
        CGFloat v = (CGFloat)[ud floatForKey:kMGBubbleRadiusKey];
        /* Telegram's adjustable range is 8...16 (auxiliaryRadius = mainRadius / 2) */
        if (v < 8.0f) v = 8.0f;
        if (v > 16.0f) v = 16.0f;
        sMGRadius = v;
    } else {
        sMGRadius = 16.0f; /* Official default 16pt */
    }
    sMGRadiusLoaded = YES;
    return sMGRadius;
}

+ (void)setBubbleCornerRadius:(CGFloat)radius {
    if (radius < 8.0f) radius = 8.0f;
    if (radius > 16.0f) radius = 16.0f;
    sMGRadius = radius;
    sMGRadiusLoaded = YES;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setFloat:(float)radius forKey:kMGBubbleRadiusKey];
    [ud synchronize];
    [[self current] reloadActiveTheme];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGThemeDidChangeNotification object:nil];
}

+ (NSUInteger)accentHex {
    if (!sMGAccentLoaded) {
        NSInteger saved = [[NSUserDefaults standardUserDefaults] integerForKey:kMGAccentHexKey];
        sMGAccent = saved > 0 ? (NSUInteger)saved : 0x0088FF;
        sMGAccentLoaded = YES;
    }
    return sMGAccent;
}

+ (NSInteger)themeCount { return 10; }

+ (NSString *)themeTitle:(MGThemeKind)kind {
    (void)kind;
    return [self currentEmoticon];
}

+ (NSUInteger)defaultAccentForTheme:(MGThemeKind)kind {
    (void)kind;
    return 0x0088FF;
}

+ (MGWallpaperKind)defaultWallpaperForTheme:(MGThemeKind)kind {
    (void)kind;
    return MGWallpaperClassic;
}

- (void)reloadActiveTheme {
    NSString *em = [MGTheme currentEmoticon];
    BOOL dark = [MGTheme isNightMode];
    NSDictionary *spec = [MGTheme previewSpecForEmoticon:em dark:dark];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    BOOL customAccent = [ud boolForKey:kMGCustomAccentFlagKey];
    BOOL customWp = [ud boolForKey:kMGCustomWpFlagKey];

    NSUInteger specAcc = (NSUInteger)[[spec objectForKey:@"accent"] unsignedIntValue];
    if (specAcc == 0) specAcc = 0x0088FF;
    NSUInteger acc = customAccent ? [MGTheme accentHex] : specAcc;

    self.activeEmoticon = em;
    self.kind = dark ? MGThemeNight : MGThemeDay;
    self.isDark = dark;
    self.accentColor = ColorFromRGB(acc, 1.0f);
    self.brandSkyColor = ColorFromRGB(0xE06040, 1.0f);
    self.onlineGreenColor = ColorFromRGB(0x4CC91F, 1.0f);
    self.draftTextColor = ColorFromRGB(0xDD4B39, 1.0f);
    self.swipePinColor = ColorFromRGB(0x00C900, 1.0f);
    self.swipeMuteColor = ColorFromRGB(0xF09A37, 1.0f);
    self.swipeArchiveColor = ColorFromRGB(0xBCBCC3, 1.0f);

    NSArray *wpCols = [spec objectForKey:@"wp"];
    int64_t patDoc = [[spec objectForKey:@"patternDocId"] longLongValue];
    NSInteger inten = [spec objectForKey:@"intensity"] ? [[spec objectForKey:@"intensity"] integerValue] : (dark ? -40 : 50);

    if (customWp) {
        self.activeWallpaperColors = nil;
        self.activePatternDocId = 0;
        self.activePatternIntensity = dark ? -40 : 50;
    } else {
        self.activeWallpaperColors = wpCols;
        self.activePatternDocId = patDoc;
        self.activePatternIntensity = inten;
    }

    if (!dark) {
        self.backgroundColor = ColorFromRGB(0xFFFFFF, 1.0f);
        self.groupedBackgroundColor = ColorFromRGB(0xEFEFF4, 1.0f);
        self.surfaceColor = ColorFromRGB(0xFFFFFF, 1.0f);
        self.glassTintColor = ColorFromRGB(0xFFFFFF, 0.70f);
        self.glassBorderColor = ColorFromRGB(0xFFFFFF, 0.60f);
        self.glassHighlightColor = ColorFromRGB(0xE5E5EA, 1.0f);
        self.separatorColor = ColorFromRGB(0xC8C7CC, 1.0f);
        self.primaryTextColor = ColorFromRGB(0x000000, 1.0f);
        self.secondaryTextColor = ColorFromRGB(0x8E8E93, 1.0f);
        self.incomingBubbleColor = ColorFromRGB(0xFFFFFF, 1.0f);
        self.unreadBadgeColor = self.accentColor;
        self.unreadBadgeTextColor = [UIColor whiteColor];
        self.mutedBadgeColor = ColorFromRGB(0xB6B6BB, 1.0f);
        self.destructiveColor = ColorFromRGB(0xFF3B30, 1.0f);
        self.pinnedRowBackgroundColor = ColorFromRGB(0xF7F7F7, 1.0f);
        self.highlightedBackgroundColor = ColorFromRGB(0xE5E5EA, 1.0f);
        self.systemRedBadgeColor = ColorFromRGB(0xFF383C, 1.0f);
        self.sectionHeaderTextColor = ColorFromRGB(0x6D6D72, 1.0f);
        self.tabUnselectedColor = ColorFromRGB(0x000000, 1.0f);
        self.disclosureArrowColor = ColorFromRGB(0xBAB9BE, 1.0f);
        self.swipeDestructiveColor = ColorFromRGB(0xFF3824, 1.0f);
    } else {
        self.backgroundColor = ColorFromRGB(0x000000, 1.0f);
        self.groupedBackgroundColor = ColorFromRGB(0x000000, 1.0f);
        self.surfaceColor = ColorFromRGB(0x1C1C1D, 1.0f);
        self.glassTintColor = ColorFromRGB(0x1C1C1C, 0.85f);
        self.glassBorderColor = ColorFromRGB(0xFFFFFF, 0.30f);
        self.glassHighlightColor = ColorFromRGB(0x2C2C2E, 1.0f);
        self.separatorColor = ColorFromRGB(0x545458, 0.55f);
        self.primaryTextColor = ColorFromRGB(0xFFFFFF, 1.0f);
        self.secondaryTextColor = ColorFromRGB(0x98989E, 1.0f);
        self.incomingBubbleColor = ColorFromRGB(0x1D1D1D, 0.90f);
        self.unreadBadgeColor = self.accentColor;
        self.unreadBadgeTextColor = UIColorIsNearlyWhite(self.unreadBadgeColor)
            ? [UIColor blackColor]
            : [UIColor whiteColor];
        self.mutedBadgeColor = ColorFromRGB(0x666666, 1.0f);
        self.destructiveColor = ColorFromRGB(0xEB5545, 1.0f);
        self.pinnedRowBackgroundColor = ColorFromRGB(0x1C1C1D, 1.0f);
        self.highlightedBackgroundColor = ColorFromRGB(0x313135, 1.0f);
        self.systemRedBadgeColor = ColorFromRGB(0xFF4245, 1.0f);
        self.sectionHeaderTextColor = ColorFromRGB(0x8D8E93, 1.0f);
        self.tabUnselectedColor = ColorFromRGB(0xFFFFFF, 1.0f);
        self.disclosureArrowColor = ColorFromRGB(0xFFFFFF, 0.28f);
        self.swipeDestructiveColor = ColorFromRGB(0xC70C0C, 1.0f);
    }

    NSArray *bcols = [spec objectForKey:@"bubbles"];
    if (!customAccent && bcols.count > 0) {
        NSUInteger cTop = (NSUInteger)[[bcols objectAtIndex:0] unsignedIntValue];
        NSUInteger cBot = (NSUInteger)[[bcols lastObject] unsignedIntValue];
        self.outgoingBubbleTopColor = ColorFromRGB(cTop, 1.0f);
        self.outgoingBubbleBottomColor = ColorFromRGB(cBot, 1.0f);
        self.outgoingTextColor = (ColorIsLight(cTop) && ColorIsLight(cBot))
            ? [UIColor blackColor]
            : [UIColor whiteColor];
    } else {
        self.outgoingBubbleTopColor = WarmBubbleTop(acc, dark);
        self.outgoingBubbleBottomColor = WarmBubbleBottom(acc, dark);
        self.outgoingTextColor = [UIColor whiteColor];
    }

    self.chatFontSize = [MGTheme chatFontSize];
    self.listFontSize = [MGTheme listFontSize];
    self.useSystemFontSize = [MGTheme useSystemFontSize];
    self.mergeBubbleCorners = [MGTheme mergeBubbleCorners];
    self.wallpaperBlurEnabled = [MGTheme wallpaperBlur];
    self.wallpaperMotionEnabled = [MGTheme wallpaperMotion];
    self.wallpaperPatternIntensity = [MGTheme wallpaperPatternIntensity];
    self.powerSavingEnabled = [MGTheme powerSavingEnabled];
    self.animationsEnabled = [MGTheme animationsEnabled];
    self.autoplayGifs = [MGTheme autoplayGifs];
    self.autoplayVideos = [MGTheme autoplayVideos];
    self.loopStickers = [MGTheme loopStickers];
    self.loopEmoji = [MGTheme loopEmoji];
    self.tapNextMedia = [MGTheme tapNextMedia];
    self.selectedAppIconName = [MGTheme selectedAppIconName];
}

+ (MGTheme *)current {
    if (!sCurrentTheme) {
        sCurrentTheme = [[MGTheme alloc] init];
        [sCurrentTheme reloadActiveTheme];
    }
    return sCurrentTheme;
}

+ (void)selectColorTheme:(MGThemeKind)kind {
    [self setThemeKind:kind];
}

+ (void)setThemeKind:(MGThemeKind)kind {
    BOOL dark = (kind == MGThemeNight || kind == MGThemeOLED || kind == MGThemeTinted || kind == MGThemeCrimsonNight);
    [self setNightMode:dark];
}

+ (void)setAccentHex:(NSUInteger)rgbHex {
    sMGAccent = rgbHex > 0 ? rgbHex : 0x0088FF;
    sMGAccentLoaded = YES;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:(NSInteger)rgbHex forKey:kMGAccentHexKey];
    [ud setBool:YES forKey:kMGCustomAccentFlagKey];
    [ud synchronize];
    [[self current] reloadActiveTheme];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGThemeDidChangeNotification object:nil];
}

+ (NSInteger)wallpaperCount {
    return 10;
}

+ (MGWallpaperKind)wallpaperKind {
    NSInteger saved = [[NSUserDefaults standardUserDefaults] integerForKey:kMGWallpaperKindKey];
    if (saved < 0 || saved >= [self wallpaperCount]) return MGWallpaperClassic;
    return (MGWallpaperKind)saved;
}

+ (void)setWallpaperKind:(MGWallpaperKind)kind {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:(NSInteger)kind forKey:kMGWallpaperKindKey];
    [ud setBool:YES forKey:kMGCustomWpFlagKey];
    [ud synchronize];
    [[self current] reloadActiveTheme];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGThemeDidChangeNotification object:nil];
}

+ (NSString *)wallpaperTitle:(MGWallpaperKind)kind {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSString *code = [ud stringForKey:@"mg.language_code"];
    if (!code.length) code = [ud stringForKey:@"mg.lang.code"];
    if (!code.length) {
        NSArray *langs = [NSLocale preferredLanguages];
        code = langs.count ? [langs objectAtIndex:0] : @"en";
    }
    BOOL ru = [code hasPrefix:@"ru"];
    switch ((NSInteger)kind) {
        case MGWallpaperClassic:    return ru ? @"Классические" : @"Classic Green";
        case MGWallpaperSkyViolet:  return ru ? @"Небесные"     : @"Sky Violet";
        case MGWallpaperAqua:       return ru ? @"Аквамарин"    : @"Aqua Rose";
        case MGWallpaperOrchid:     return ru ? @"Ультрамарин"  : @"Electric Orchid";
        case MGWallpaperMint:       return ru ? @"Мята"         : @"Mint Mist";
        case MGWallpaperPeriwinkle: return ru ? @"Лаванда"      : @"Lavender";
        case MGWallpaperMeadow:     return ru ? @"Изумруд"      : @"Meadow Breeze";
        case MGWallpaperSunset:     return ru ? @"Закат"        : @"Sunset Gold";
        case MGWallpaperPeach:      return ru ? @"Персик"       : @"Peach Blossom";
        case MGWallpaperLegacy:     return ru ? @"Лёд"          : @"Ice Blue";
    }
    return ru ? @"Классические" : @"Classic Green";
}

#pragma mark - Appearance Preferences

+ (void)notifyPreferenceChanged {
    [[self current] reloadActiveTheme];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGThemeDidChangeNotification object:nil];
}

+ (BOOL)boolPrefForKey:(NSString *)key defaultValue:(BOOL)defVal {
    id obj = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    return obj ? [obj boolValue] : defVal;
}

+ (void)setBoolPref:(BOOL)val forKey:(NSString *)key {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setBool:val forKey:key];
    [ud synchronize];
    [self notifyPreferenceChanged];
}

+ (BOOL)mergeBubbleCorners {
    return [self boolPrefForKey:kMGMergeBubbleCornersKey defaultValue:YES];
}

+ (void)setMergeBubbleCorners:(BOOL)merge {
    [self setBoolPref:merge forKey:kMGMergeBubbleCornersKey];
}

+ (NSArray *)fontSizeSteps {
    static NSArray *steps = nil;
    if (!steps) {
        steps = [[NSArray alloc] initWithObjects:
                 [NSNumber numberWithFloat:14.0f],
                 [NSNumber numberWithFloat:15.0f],
                 [NSNumber numberWithFloat:16.0f],
                 [NSNumber numberWithFloat:17.0f],
                 [NSNumber numberWithFloat:19.0f],
                 [NSNumber numberWithFloat:23.0f],
                 [NSNumber numberWithFloat:26.0f],
                 nil];
    }
    return steps;
}

+ (CGFloat)snapFontSizeToStep:(CGFloat)size {
    NSArray *steps = [self fontSizeSteps];
    CGFloat best = 17.0f;
    CGFloat bestDiff = 1000.0f;
    for (NSNumber *n in steps) {
        CGFloat v = (CGFloat)[n floatValue];
        CGFloat d = (CGFloat)fabs((double)(size - v));
        if (d < bestDiff) {
            bestDiff = d;
            best = v;
        }
    }
    return best;
}

+ (CGFloat)systemPreferredBodyFontSize {
    SEL prefSel = NSSelectorFromString(@"preferredFontForTextStyle:");
    if ([UIFont respondsToSelector:prefSel]) {
        typedef UIFont *(*PrefFontFn)(id, SEL, NSString *);
        PrefFontFn fn = (PrefFontFn)(void *)objc_msgSend;
        UIFont *f = fn([UIFont class], prefSel, @"UICTFontTextStyleBody");
        if (f && f.pointSize >= 12.0f && f.pointSize <= 34.0f) {
            return f.pointSize;
        }
    }
    return 17.0f;
}

+ (CGFloat)rawChatFontSize {
    id obj = [[NSUserDefaults standardUserDefaults] objectForKey:kMGChatFontSizeKey];
    if (!obj) return 17.0f;
    return [self snapFontSizeToStep:(CGFloat)[obj floatValue]];
}

+ (CGFloat)chatFontSize {
    if ([self useSystemFontSize]) {
        return [self systemPreferredBodyFontSize];
    }
    return [self rawChatFontSize];
}

+ (void)setChatFontSize:(CGFloat)size {
    CGFloat snapped = [self snapFontSizeToStep:size];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setFloat:(float)snapped forKey:kMGChatFontSizeKey];
    [ud synchronize];
    [self notifyPreferenceChanged];
}

+ (CGFloat)rawListFontSize {
    id obj = [[NSUserDefaults standardUserDefaults] objectForKey:kMGListFontSizeKey];
    if (!obj) return 17.0f;
    return [self snapFontSizeToStep:(CGFloat)[obj floatValue]];
}

+ (CGFloat)listFontSize {
    if ([self useSystemFontSize]) {
        return [self systemPreferredBodyFontSize];
    }
    return [self rawListFontSize];
}

+ (void)setListFontSize:(CGFloat)size {
    CGFloat snapped = [self snapFontSizeToStep:size];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setFloat:(float)snapped forKey:kMGListFontSizeKey];
    [ud synchronize];
    [self notifyPreferenceChanged];
}

+ (BOOL)useSystemFontSize {
    return [self boolPrefForKey:kMGUseSystemFontSizeKey defaultValue:NO];
}

+ (void)setUseSystemFontSize:(BOOL)useSystem {
    [self setBoolPref:useSystem forKey:kMGUseSystemFontSizeKey];
}

+ (BOOL)wallpaperBlur {
    return [self boolPrefForKey:kMGWallpaperBlurKey defaultValue:NO];
}

+ (void)setWallpaperBlur:(BOOL)blur {
    [self setBoolPref:blur forKey:kMGWallpaperBlurKey];
}

+ (BOOL)wallpaperBlurEnabled {
    return [self wallpaperBlur];
}

+ (void)setWallpaperBlurEnabled:(BOOL)enabled {
    [self setWallpaperBlur:enabled];
}

+ (BOOL)wallpaperMotion {
    return [self boolPrefForKey:kMGWallpaperMotionKey defaultValue:NO];
}

+ (void)setWallpaperMotion:(BOOL)motion {
    [self setBoolPref:motion forKey:kMGWallpaperMotionKey];
}

+ (BOOL)wallpaperMotionEnabled {
    return [self wallpaperMotion];
}

+ (void)setWallpaperMotionEnabled:(BOOL)enabled {
    [self setWallpaperMotion:enabled];
}

+ (NSInteger)wallpaperPatternIntensity {
    id obj = [[NSUserDefaults standardUserDefaults] objectForKey:kMGWallpaperPatternIntensityKey];
    if (!obj) return 50;
    NSInteger v = [obj integerValue];
    if (v < 0) v = 0;
    if (v > 100) v = 100;
    return v;
}

+ (void)setWallpaperPatternIntensity:(NSInteger)intensity {
    if (intensity < 0) intensity = 0;
    if (intensity > 100) intensity = 100;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:intensity forKey:kMGWallpaperPatternIntensityKey];
    [ud synchronize];
    [self notifyPreferenceChanged];
}

+ (MGAutoNightMode)autoNightMode {
    NSInteger val = [[NSUserDefaults standardUserDefaults] integerForKey:kMGAutoNightModeKey];
    if (val < MGAutoNightOff || val > MGAutoNightAutomatic) return MGAutoNightOff;
    if (val == MGAutoNightSystem) {
        NSString *ver = [[UIDevice currentDevice] systemVersion];
        if ([ver intValue] < 13) return MGAutoNightOff;
    }
    return (MGAutoNightMode)val;
}

+ (void)setAutoNightMode:(MGAutoNightMode)mode {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:(NSInteger)mode forKey:kMGAutoNightModeKey];
    [ud synchronize];
    [self evaluateAutoNightIfNeeded];
    [self notifyPreferenceChanged];
}

+ (NSInteger)autoNightFromMinutes {
    id obj = [[NSUserDefaults standardUserDefaults] objectForKey:kMGAutoNightFromMinKey];
    if (!obj) return 22 * 60;
    NSInteger v = [obj integerValue];
    if (v < 0) v = 0;
    if (v >= 24 * 60) v = 23 * 60 + 59;
    return v;
}

+ (void)setAutoNightFromMinutes:(NSInteger)minutes {
    if (minutes < 0) minutes = 0;
    if (minutes >= 24 * 60) minutes = 23 * 60 + 59;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:minutes forKey:kMGAutoNightFromMinKey];
    [ud synchronize];
    [self evaluateAutoNightIfNeeded];
    [self notifyPreferenceChanged];
}

+ (NSInteger)autoNightToMinutes {
    id obj = [[NSUserDefaults standardUserDefaults] objectForKey:kMGAutoNightToMinKey];
    if (!obj) return 7 * 60;
    NSInteger v = [obj integerValue];
    if (v < 0) v = 0;
    if (v >= 24 * 60) v = 23 * 60 + 59;
    return v;
}

+ (void)setAutoNightToMinutes:(NSInteger)minutes {
    if (minutes < 0) minutes = 0;
    if (minutes >= 24 * 60) minutes = 23 * 60 + 59;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:minutes forKey:kMGAutoNightToMinKey];
    [ud synchronize];
    [self evaluateAutoNightIfNeeded];
    [self notifyPreferenceChanged];
}

+ (float)autoNightBrightnessThreshold {
    id obj = [[NSUserDefaults standardUserDefaults] objectForKey:kMGAutoNightBrightnessKey];
    if (!obj) return 0.25f;
    float v = [obj floatValue];
    if (v < 0.0f) v = 0.0f;
    if (v > 1.0f) v = 1.0f;
    return v;
}

+ (void)setAutoNightBrightnessThreshold:(float)threshold {
    if (threshold < 0.0f) threshold = 0.0f;
    if (threshold > 1.0f) threshold = 1.0f;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setFloat:threshold forKey:kMGAutoNightBrightnessKey];
    [ud synchronize];
    [self evaluateAutoNightIfNeeded];
    [self notifyPreferenceChanged];
}

+ (void)evaluateAutoNightIfNeeded {
    MGAutoNightMode mode = [self autoNightMode];
    if (mode == MGAutoNightOff) return;

    BOOL shouldBeDark = [self isNightMode];
    if (mode == MGAutoNightSystem) {
        UIScreen *scr = [UIScreen mainScreen];
        SEL tcSel = NSSelectorFromString(@"traitCollection");
        if ([scr respondsToSelector:tcSel]) {
            id tc = [scr performSelector:tcSel];
            SEL styleSel = NSSelectorFromString(@"userInterfaceStyle");
            if (tc && [tc respondsToSelector:styleSel]) {
                typedef NSInteger (*StyleFn)(id, SEL);
                StyleFn fn = (StyleFn)(void *)objc_msgSend;
                NSInteger style = fn(tc, styleSel);
                if (style == 2) {
                    shouldBeDark = YES;
                } else if (style == 1) {
                    shouldBeDark = NO;
                }
            }
        }
    } else if (mode == MGAutoNightScheduled) {
        NSCalendar *cal = [NSCalendar currentCalendar];
        NSDateComponents *comps = [cal components:(NSHourCalendarUnit | NSMinuteCalendarUnit) fromDate:[NSDate date]];
        NSInteger nowMins = comps.hour * 60 + comps.minute;
        NSInteger fromMins = [self autoNightFromMinutes];
        NSInteger toMins = [self autoNightToMinutes];
        if (fromMins < toMins) {
            shouldBeDark = (nowMins >= fromMins && nowMins < toMins);
        } else if (fromMins > toMins) {
            shouldBeDark = (nowMins >= fromMins || nowMins < toMins);
        }
    } else if (mode == MGAutoNightAutomatic) {
        CGFloat br = [UIScreen mainScreen].brightness;
        shouldBeDark = (br <= (CGFloat)[self autoNightBrightnessThreshold]);
    }

    if (shouldBeDark != [self isNightMode]) {
        [self setNightMode:shouldBeDark];
    }
}

+ (BOOL)powerSavingEnabled {
    return [self boolPrefForKey:kMGPowerSavingKey defaultValue:NO];
}

+ (void)setPowerSavingEnabled:(BOOL)enabled {
    [self setBoolPref:enabled forKey:kMGPowerSavingKey];
}

+ (BOOL)rawAnimationsEnabled {
    return [self boolPrefForKey:kMGAnimationsEnabledKey defaultValue:YES];
}

+ (BOOL)animationsEnabled {
    if (MGIsReduceMotionEnabled()) return NO;
    if ([self powerSavingEnabled]) return NO;
    return [self rawAnimationsEnabled];
}

+ (void)setAnimationsEnabled:(BOOL)enabled {
    [self setBoolPref:enabled forKey:kMGAnimationsEnabledKey];
}

+ (BOOL)rawAutoplayGifs {
    return [self boolPrefForKey:kMGAutoplayGifsKey defaultValue:YES];
}

+ (BOOL)autoplayGifs {
    if ([self powerSavingEnabled]) return NO;
    return [self rawAutoplayGifs];
}

+ (void)setAutoplayGifs:(BOOL)enabled {
    [self setBoolPref:enabled forKey:kMGAutoplayGifsKey];
}

+ (BOOL)rawAutoplayVideos {
    return [self boolPrefForKey:kMGAutoplayVideosKey defaultValue:YES];
}

+ (BOOL)autoplayVideos {
    if ([self powerSavingEnabled]) return NO;
    return [self rawAutoplayVideos];
}

+ (void)setAutoplayVideos:(BOOL)enabled {
    [self setBoolPref:enabled forKey:kMGAutoplayVideosKey];
}

+ (BOOL)rawLoopStickers {
    return [self boolPrefForKey:kMGLoopStickersKey defaultValue:YES];
}

+ (BOOL)loopStickers {
    if ([self powerSavingEnabled]) return NO;
    return [self rawLoopStickers];
}

+ (void)setLoopStickers:(BOOL)enabled {
    [self setBoolPref:enabled forKey:kMGLoopStickersKey];
}

+ (BOOL)rawLoopEmoji {
    return [self boolPrefForKey:kMGLoopEmojiKey defaultValue:YES];
}

+ (BOOL)loopEmoji {
    if ([self powerSavingEnabled]) return NO;
    return [self rawLoopEmoji];
}

+ (void)setLoopEmoji:(BOOL)enabled {
    [self setBoolPref:enabled forKey:kMGLoopEmojiKey];
}

+ (BOOL)tapNextMedia {
    return [self boolPrefForKey:kMGTapNextMediaKey defaultValue:YES];
}

+ (void)setTapNextMedia:(BOOL)enabled {
    [self setBoolPref:enabled forKey:kMGTapNextMediaKey];
}

+ (NSString *)selectedAppIconName {
    NSString *name = [[NSUserDefaults standardUserDefaults] stringForKey:kMGSelectedAppIconKey];
    return name.length ? name : @"Default";
}

+ (void)setSelectedAppIconName:(NSString *)name {
    NSString *norm = name.length ? name : @"Default";
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setObject:norm forKey:kMGSelectedAppIconKey];
    [ud synchronize];
    [self notifyPreferenceChanged];
}

+ (void)animateThemeTransitionInWindow:(UIWindow *)window {
    if (MGIsReduceMotionEnabled() || ![self rawAnimationsEnabled]) return;
    if (!window) {
        window = [UIApplication sharedApplication].keyWindow;
    }
    if (!window) {
        NSArray *wins = [UIApplication sharedApplication].windows;
        if (wins.count > 0) window = [wins objectAtIndex:0];
    }
    if (!window || window.bounds.size.width <= 0.0f || window.bounds.size.height <= 0.0f) return;

    if (sCrossfadeOverlay) {
        [sCrossfadeOverlay removeFromSuperview];
        [sCrossfadeOverlay release];
        sCrossfadeOverlay = nil;
    }

    UIView *snap = nil;
    SEL snapSel = NSSelectorFromString(@"snapshotViewAfterScreenUpdates:");
    if ([window respondsToSelector:snapSel]) {
        typedef UIView *(*SnapFn)(id, SEL, BOOL);
        SnapFn fn = (SnapFn)(void *)objc_msgSend;
        snap = fn(window, snapSel, NO);
    }
    if (!snap) {
        UIGraphicsBeginImageContextWithOptions(window.bounds.size, YES, 0.0f);
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        if (ctx) {
            [window.layer renderInContext:ctx];
        }
        UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (img) {
            UIImageView *iv = [[[UIImageView alloc] initWithFrame:window.bounds] autorelease];
            iv.image = img;
            snap = iv;
        }
    }
    if (!snap) return;

    snap.frame = window.bounds;
    snap.userInteractionEnabled = NO;
    snap.alpha = 1.0f;
    [window addSubview:snap];
    sCrossfadeOverlay = [snap retain];

    dispatch_async(dispatch_get_main_queue(), ^{
        if (snap != sCrossfadeOverlay) return;
        [window bringSubviewToFront:snap];
        [UIView animateWithDuration:0.30
                              delay:0.0
                            options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            snap.alpha = 0.0f;
        } completion:^(BOOL finished) {
            (void)finished;
            [snap removeFromSuperview];
            if (sCrossfadeOverlay == snap) {
                [sCrossfadeOverlay release];
                sCrossfadeOverlay = nil;
            }
        }];
    });
}

@end
