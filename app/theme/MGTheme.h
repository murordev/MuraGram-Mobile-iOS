#import <UIKit/UIKit.h>

typedef enum MGThemeKind {
    MGThemeDay          = 0,
    MGThemeNight        = 1,
    MGThemeOLED         = 2,
    MGThemeDayBlue      = 3,
    MGThemeTinted       = 4,
    MGThemePinkBlue     = 5,
    MGThemePinkGold     = 6,
    MGThemeForest       = 7,
    MGThemeLavender     = 8,
    MGThemeCrimsonNight = 9
} MGThemeKind;

typedef enum MGWallpaperKind {
    MGWallpaperClassic    = 0,
    MGWallpaperSkyViolet  = 1,
    MGWallpaperAqua       = 2,
    MGWallpaperOrchid     = 3,
    MGWallpaperMint       = 4,
    MGWallpaperPeriwinkle = 5,
    MGWallpaperMeadow     = 6,
    MGWallpaperSunset     = 7,
    MGWallpaperPeach      = 8,
    MGWallpaperLegacy     = 9,
    MGWallpaperArctic     = 1,
    MGWallpaperMidnight   = 9
} MGWallpaperKind;

typedef enum MGAutoNightMode {
    MGAutoNightOff       = 0,
    MGAutoNightSystem    = 1,
    MGAutoNightScheduled = 2,
    MGAutoNightAutomatic = 3
} MGAutoNightMode;

extern NSString *const MGThemeDidChangeNotification;

@interface MGTheme : NSObject

@property (nonatomic, assign, readonly) MGThemeKind kind;
@property (nonatomic, assign, readonly) BOOL isDark;
@property (nonatomic, copy, readonly) NSString *activeEmoticon;
@property (nonatomic, retain, readonly) NSArray *activeWallpaperColors;
@property (nonatomic, assign, readonly) int64_t activePatternDocId;
@property (nonatomic, assign, readonly) NSInteger activePatternIntensity;

@property (nonatomic, retain, readonly) UIColor *backgroundColor;
@property (nonatomic, retain, readonly) UIColor *groupedBackgroundColor;
@property (nonatomic, retain, readonly) UIColor *surfaceColor;
@property (nonatomic, retain, readonly) UIColor *glassTintColor;
@property (nonatomic, retain, readonly) UIColor *glassBorderColor;
@property (nonatomic, retain, readonly) UIColor *glassHighlightColor;
@property (nonatomic, retain, readonly) UIColor *separatorColor;

@property (nonatomic, retain, readonly) UIColor *primaryTextColor;
@property (nonatomic, retain, readonly) UIColor *secondaryTextColor;
@property (nonatomic, retain, readonly) UIColor *accentColor;
@property (nonatomic, retain, readonly) UIColor *brandSkyColor;

@property (nonatomic, retain, readonly) UIColor *incomingBubbleColor;
@property (nonatomic, retain, readonly) UIColor *outgoingBubbleTopColor;
@property (nonatomic, retain, readonly) UIColor *outgoingBubbleBottomColor;
@property (nonatomic, retain, readonly) UIColor *outgoingTextColor;

@property (nonatomic, retain, readonly) UIColor *unreadBadgeColor;
@property (nonatomic, retain, readonly) UIColor *unreadBadgeTextColor;
@property (nonatomic, retain, readonly) UIColor *mutedBadgeColor;
@property (nonatomic, retain, readonly) UIColor *onlineGreenColor;
@property (nonatomic, retain, readonly) UIColor *destructiveColor;

@property (nonatomic, retain, readonly) UIColor *pinnedRowBackgroundColor;
@property (nonatomic, retain, readonly) UIColor *highlightedBackgroundColor;
@property (nonatomic, retain, readonly) UIColor *systemRedBadgeColor;
@property (nonatomic, retain, readonly) UIColor *draftTextColor;
@property (nonatomic, retain, readonly) UIColor *sectionHeaderTextColor;
@property (nonatomic, retain, readonly) UIColor *tabUnselectedColor;
@property (nonatomic, retain, readonly) UIColor *disclosureArrowColor;
@property (nonatomic, retain, readonly) UIColor *swipeDestructiveColor;
@property (nonatomic, retain, readonly) UIColor *swipePinColor;
@property (nonatomic, retain, readonly) UIColor *swipeMuteColor;
@property (nonatomic, retain, readonly) UIColor *swipeArchiveColor;

@property (nonatomic, assign, readonly) CGFloat chatFontSize;
@property (nonatomic, assign, readonly) CGFloat listFontSize;
@property (nonatomic, assign, readonly) BOOL useSystemFontSize;
@property (nonatomic, assign, readonly) BOOL mergeBubbleCorners;
@property (nonatomic, assign, readonly) BOOL wallpaperBlurEnabled;
@property (nonatomic, assign, readonly) BOOL wallpaperMotionEnabled;
@property (nonatomic, assign, readonly) NSInteger wallpaperPatternIntensity;
@property (nonatomic, assign, readonly) BOOL animationsEnabled;
@property (nonatomic, assign, readonly) BOOL powerSavingEnabled;
@property (nonatomic, assign, readonly) BOOL autoplayGifs;
@property (nonatomic, assign, readonly) BOOL autoplayVideos;
@property (nonatomic, assign, readonly) BOOL loopStickers;
@property (nonatomic, assign, readonly) BOOL loopEmoji;
@property (nonatomic, assign, readonly) BOOL tapNextMedia;
@property (nonatomic, copy, readonly) NSString *selectedAppIconName;

+ (MGTheme *)current;
+ (NSArray *)emojiThemeEmoticons;
+ (NSString *)currentEmoticon;
+ (BOOL)isNightMode;
+ (void)setNightMode:(BOOL)night;
+ (void)selectEmojiTheme:(NSString *)emoticon;
+ (void)updateServerEmojiThemes:(NSDictionary *)themesByEmoticon;
+ (NSDictionary *)previewSpecForEmoticon:(NSString *)emoticon dark:(BOOL)dark;

+ (CGFloat)bubbleCornerRadius;
+ (void)setBubbleCornerRadius:(CGFloat)radius;
+ (BOOL)mergeBubbleCorners;
+ (void)setMergeBubbleCorners:(BOOL)merge;

+ (NSArray *)fontSizeSteps;
+ (CGFloat)chatFontSize;
+ (CGFloat)rawChatFontSize;
+ (void)setChatFontSize:(CGFloat)size;
+ (CGFloat)listFontSize;
+ (CGFloat)rawListFontSize;
+ (void)setListFontSize:(CGFloat)size;
+ (BOOL)useSystemFontSize;
+ (void)setUseSystemFontSize:(BOOL)useSystem;

+ (BOOL)wallpaperBlur;
+ (void)setWallpaperBlur:(BOOL)blur;
+ (BOOL)wallpaperBlurEnabled;
+ (void)setWallpaperBlurEnabled:(BOOL)enabled;
+ (BOOL)wallpaperMotion;
+ (void)setWallpaperMotion:(BOOL)motion;
+ (BOOL)wallpaperMotionEnabled;
+ (void)setWallpaperMotionEnabled:(BOOL)enabled;
+ (NSInteger)wallpaperPatternIntensity;
+ (void)setWallpaperPatternIntensity:(NSInteger)intensity;

+ (MGAutoNightMode)autoNightMode;
+ (void)setAutoNightMode:(MGAutoNightMode)mode;
+ (NSInteger)autoNightFromMinutes;
+ (void)setAutoNightFromMinutes:(NSInteger)minutes;
+ (NSInteger)autoNightToMinutes;
+ (void)setAutoNightToMinutes:(NSInteger)minutes;
+ (float)autoNightBrightnessThreshold;
+ (void)setAutoNightBrightnessThreshold:(float)threshold;
+ (void)evaluateAutoNightIfNeeded;

+ (BOOL)powerSavingEnabled;
+ (void)setPowerSavingEnabled:(BOOL)enabled;
+ (BOOL)animationsEnabled;
+ (BOOL)rawAnimationsEnabled;
+ (void)setAnimationsEnabled:(BOOL)enabled;
+ (BOOL)autoplayGifs;
+ (BOOL)rawAutoplayGifs;
+ (void)setAutoplayGifs:(BOOL)enabled;
+ (BOOL)autoplayVideos;
+ (BOOL)rawAutoplayVideos;
+ (void)setAutoplayVideos:(BOOL)enabled;
+ (BOOL)loopStickers;
+ (BOOL)rawLoopStickers;
+ (void)setLoopStickers:(BOOL)enabled;
+ (BOOL)loopEmoji;
+ (BOOL)rawLoopEmoji;
+ (void)setLoopEmoji:(BOOL)enabled;
+ (BOOL)tapNextMedia;
+ (void)setTapNextMedia:(BOOL)enabled;

+ (NSString *)selectedAppIconName;
+ (void)setSelectedAppIconName:(NSString *)name;

+ (void)animateThemeTransitionInWindow:(UIWindow *)window;

+ (NSInteger)themeCount;
+ (NSString *)themeTitle:(MGThemeKind)kind;
+ (NSUInteger)defaultAccentForTheme:(MGThemeKind)kind;
+ (MGWallpaperKind)defaultWallpaperForTheme:(MGThemeKind)kind;
+ (void)selectColorTheme:(MGThemeKind)kind;
+ (void)setThemeKind:(MGThemeKind)kind;
+ (void)setAccentHex:(NSUInteger)rgbHex;
+ (NSUInteger)accentHex;
+ (MGWallpaperKind)wallpaperKind;
+ (void)setWallpaperKind:(MGWallpaperKind)kind;
+ (NSInteger)wallpaperCount;
+ (NSString *)wallpaperTitle:(MGWallpaperKind)kind;

@end
