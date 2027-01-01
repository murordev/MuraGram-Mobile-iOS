#import "MGPlatform.h"
#import "MGTheme.h"
#include <sys/sysctl.h>
#include <objc/message.h>

static NSString *const kMGLanguageDefaultsKey = @"mg.language_code";
NSString *const MGLanguageDidChangeNotification = @"MGLanguageDidChangeNotification";

@implementation MGPlatform

+ (void)parseIOSVersionMajor:(int *)outMajor minor:(int *)outMinor {
    static int cachedMajor = 0;
    static int cachedMinor = 0;
    static BOOL parsed = NO;
    if (!parsed) {
        NSString *ver = [[UIDevice currentDevice] systemVersion];
        NSArray *parts = [ver componentsSeparatedByString:@"."];
        cachedMajor = parts.count > 0 ? [[parts objectAtIndex:0] intValue] : 5;
        cachedMinor = parts.count > 1 ? [[parts objectAtIndex:1] intValue] : 0;
        parsed = YES;
    }
    if (outMajor) *outMajor = cachedMajor;
    if (outMinor) *outMinor = cachedMinor;
}

+ (int)iosMajorVersion {
    int maj = 0;
    [self parseIOSVersionMajor:&maj minor:NULL];
    return maj;
}

+ (int)iosMinorVersion {
    int min = 0;
    [self parseIOSVersionMajor:NULL minor:&min];
    return min;
}

+ (BOOL)isAtLeastIOS:(int)major minor:(int)minor {
    int curMaj = 0, curMin = 0;
    [self parseIOSVersionMajor:&curMaj minor:&curMin];
    if (curMaj > major) return YES;
    if (curMaj < major) return NO;
    return curMin >= minor;
}

+ (mg_device_tier)deviceTier {
    static mg_device_tier cached = MG_TIER_AVERAGE;
    static BOOL inited = NO;
    if (!inited) {
        uint64_t mem = 0;
        size_t sz = sizeof(mem);
        if (sysctlbyname("hw.memsize", &mem, &sz, NULL, 0) != 0 || mem == 0) {
            mem = (uint64_t)[[NSProcessInfo processInfo] physicalMemory];
        }
        uint32_t cores = (uint32_t)[[NSProcessInfo processInfo] processorCount];
        cached = mg_classify_device(mem, cores);
        inited = YES;
    }
    return cached;
}

+ (mg_glass_mode)glassMode {
    return mg_select_glass_mode([self iosMajorVersion], [self deviceTier]);
}

+ (mg_ui_metrics)metricsForWidth:(CGFloat)width {
    static CGFloat cachedW = -1.0f;
    static mg_ui_metrics cachedM;
    if (fabsf((float)(width - cachedW)) > 0.5f) {
        mg_compute_ui_metrics((float)width, [self iosMajorVersion], [self deviceTier], &cachedM);
        cachedW = width;
    }
    return cachedM;
}

+ (UIEdgeInsets)safeAreaInsetsForView:(UIView *)view {
    static BOOL sCheckedSafeArea = NO;
    static BOOL sSupportsSafeArea = NO;
    static SEL sSafeAreaSel = NULL;
    if (!sCheckedSafeArea) {
        sSafeAreaSel = @selector(safeAreaInsets);
        sSupportsSafeArea = [UIView instancesRespondToSelector:sSafeAreaSel];
        sCheckedSafeArea = YES;
    }
    if (sSupportsSafeArea && view) {
#if defined(__arm64__) || defined(__x86_64__)
        typedef UIEdgeInsets (*SafeAreaFn)(id, SEL);
        SafeAreaFn fn = (SafeAreaFn)(void *)objc_msgSend;
        return fn(view, sSafeAreaSel);
#else
        typedef void (*SafeAreaStretFn)(UIEdgeInsets *, id, SEL);
        SafeAreaStretFn fn = (SafeAreaStretFn)(void *)objc_msgSend_stret;
        UIEdgeInsets insets = UIEdgeInsetsZero;
        fn(&insets, view, sSafeAreaSel);
        return insets;
#endif
    }
    CGFloat top = ([self iosMajorVersion] >= 7) ? 20.0f : 0.0f;
    return UIEdgeInsetsMake(top, 0.0f, 0.0f, 0.0f);
}

+ (void)enableFullScreenLayoutForViewController:(UIViewController *)vc {
    if (!vc) return;
    SEL wantsSel = NSSelectorFromString(@"setWantsFullScreenLayout:");
    if ([vc respondsToSelector:wantsSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, wantsSel, YES);
    }
    SEL edgesSel = NSSelectorFromString(@"setEdgesForExtendedLayout:");
    if ([vc respondsToSelector:edgesSel]) {
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(vc, edgesSel, (NSUInteger)15); /* UIRectEdgeAll */
    }
    SEL extOpaqueSel = NSSelectorFromString(@"setExtendedLayoutIncludesOpaqueBars:");
    if ([vc respondsToSelector:extOpaqueSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, extOpaqueSel, YES);
    }
}

+ (CGFloat)topBarOriginYForView:(UIView *)view {
    /* On iOS 11+ use real safeAreaInsets when available.
       Notched iPhones (safe.top > 30): pills sit at safe.top + 2pt.
       Non-notched iOS 11+ (safe.top == 20): pills sit at safe.top + 4pt. */
    if ([UIView instancesRespondToSelector:@selector(safeAreaInsets)]) {
        UIEdgeInsets safe = [self safeAreaInsetsForView:view];
        if (safe.top > 0.0f) {
            return (safe.top > 30.0f) ? (safe.top + 2.0f) : (safe.top + 4.0f);
        }
    }

    UIApplication *app = [UIApplication sharedApplication];
    CGFloat sbH = 0.0f;
    if (!app.statusBarHidden) {
        CGRect sbf = app.statusBarFrame;
        sbH = MIN(sbf.size.height, sbf.size.width);
        if (sbH <= 0.0f) sbH = 20.0f;
    }

    /* On iOS < 11 (or before safeAreaInsets is populated), check whether the OS
       already pushed the view below the status bar (SDK 5.1 wantsFullScreenLayout = NO)
       vs full-screen under the status bar (origin.y == 0). */
    if (view && view.window) {
        CGRect winRect = [view convertRect:view.bounds toView:nil];
        if (winRect.origin.y >= sbH - 1.0f) {
            return 4.0f;
        }
        return MAX(4.0f, (sbH - winRect.origin.y) + 4.0f);
    }

    if ([self iosMajorVersion] >= 7) {
        return sbH + 4.0f;
    }
    return 4.0f;
}

+ (void)disableAutomaticInsetsForScrollView:(UIScrollView *)scrollView inViewController:(UIViewController *)vc {
    if (vc) {
        SEL adjSel = NSSelectorFromString(@"setAutomaticallyAdjustsScrollViewInsets:");
        if ([vc respondsToSelector:adjSel]) {
            typedef void (*SetBoolFn)(id, SEL, BOOL);
            ((SetBoolFn)objc_msgSend)(vc, adjSel, NO);
        }
    }
    if (scrollView) {
        SEL behSel = NSSelectorFromString(@"setContentInsetAdjustmentBehavior:");
        if ([scrollView respondsToSelector:behSel]) {
            typedef void (*SetIntFn)(id, SEL, NSInteger);
            ((SetIntFn)objc_msgSend)(scrollView, behSel, (NSInteger)2); /* UIScrollViewContentInsetAdjustmentNever */
        }
    }
}

static UIFont *MGCachedSystemFont(CGFloat size, int weightKind) {
    enum { MGFONT_SLOTS = 64 };
    static struct { BOOL valid; CGFloat size; int kind; UIFont *font; } sSlots[MGFONT_SLOTS];
    int quant = (int)(size * 10.0f + (size >= 0.0f ? 0.5f : -0.5f));
    unsigned slot = ((unsigned)quant * 2654435761u ^ (unsigned)weightKind * 40503u) % MGFONT_SLOTS;
    if (sSlots[slot].valid && sSlots[slot].kind == weightKind &&
        fabsf((float)(sSlots[slot].size - size)) < 0.01f) {
        return sSlots[slot].font;
    }
    UIFont *font = nil;
    if (weightKind == 2) {
        SEL wsel = NSSelectorFromString(@"systemFontOfSize:weight:");
        if ([UIFont respondsToSelector:wsel]) {
            typedef UIFont *(*WeightFn)(id, SEL, CGFloat, CGFloat);
            WeightFn fn = (WeightFn)objc_msgSend;
            font = fn([UIFont class], wsel, size, (CGFloat)0.3);
        }
        if (!font) font = [UIFont boldSystemFontOfSize:size];
    } else if (weightKind == 1) {
        font = [UIFont boldSystemFontOfSize:size];
    } else {
        font = [UIFont systemFontOfSize:size];
    }
    if (font) {
        [sSlots[slot].font release];
        sSlots[slot].valid = YES;
        sSlots[slot].size = size;
        sSlots[slot].kind = weightKind;
        sSlots[slot].font = [font retain];
    }
    return font;
}

+ (UIFont *)systemFontOfSize:(CGFloat)size bold:(BOOL)bold {
    return MGCachedSystemFont(size, bold ? 1 : 0);
}

+ (UIFont *)systemFontOfSize:(CGFloat)size semibold:(BOOL)semibold {
    return MGCachedSystemFont(size, semibold ? 2 : 0);
}

+ (UIFont *)systemFontOfSize:(CGFloat)size weight:(CGFloat)weight {
    enum { MGWFONT_SLOTS = 64 };
    static struct { BOOL valid; CGFloat size; int wQuant; UIFont *font; } sWSlots[MGWFONT_SLOTS];
    int sQuant = (int)(size * 10.0f + (size >= 0.0f ? 0.5f : -0.5f));
    int wQuant = (int)(weight * 1000.0f + (weight >= 0.0f ? 0.5f : -0.5f));
    unsigned slot = ((unsigned)sQuant * 2654435761u ^ (unsigned)wQuant * 40503u) % MGWFONT_SLOTS;
    if (sWSlots[slot].valid && sWSlots[slot].wQuant == wQuant &&
        fabsf((float)(sWSlots[slot].size - size)) < 0.01f) {
        return sWSlots[slot].font;
    }
    UIFont *font = nil;
    SEL wsel = NSSelectorFromString(@"systemFontOfSize:weight:");
    if ([UIFont respondsToSelector:wsel]) {
        typedef UIFont *(*WeightFn)(id, SEL, CGFloat, CGFloat);
        WeightFn fn = (WeightFn)objc_msgSend;
        font = fn([UIFont class], wsel, size, weight);
    }
    if (!font) {
        font = (weight >= 0.25f) ? [UIFont boldSystemFontOfSize:size] : [UIFont systemFontOfSize:size];
    }
    if (font) {
        [sWSlots[slot].font release];
        sWSlots[slot].valid = YES;
        sWSlots[slot].size = size;
        sWSlots[slot].wQuant = wQuant;
        sWSlots[slot].font = [font retain];
    }
    return font;
}

+ (CGFloat)hairlineWidth {
    return 1.0f / MAX(1.0f, [UIScreen mainScreen].scale);
}

+ (void)setAllowsGroupOpacity:(BOOL)allows onLayer:(CALayer *)layer {
    if (!layer) return;
    SEL s = NSSelectorFromString(@"setAllowsGroupOpacity:");
    if ([layer respondsToSelector:s]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(layer, s, allows);
    }
}

+ (void)animateWithSpringDamping:(CGFloat)damping duration:(NSTimeInterval)duration animations:(void (^)(void))animations completion:(void (^)(BOOL finished))completion {
    if (!animations) return;
    SEL s = NSSelectorFromString(@"animateWithDuration:delay:usingSpringWithDamping:initialSpringVelocity:options:animations:completion:");
    if ([UIView respondsToSelector:s]) {
        typedef void (*SpringFn)(id, SEL, NSTimeInterval, NSTimeInterval, CGFloat, CGFloat, UIViewAnimationOptions, void (^)(void), void (^)(BOOL));
        ((SpringFn)objc_msgSend)([UIView class], s, duration, (NSTimeInterval)0.0, damping, (CGFloat)0.0, (UIViewAnimationOptions)0, animations, completion);
    } else {
        [UIView animateWithDuration:duration animations:animations completion:completion];
    }
}

+ (UIFont *)roundedFontOfSize:(CGFloat)size bold:(BOOL)bold {
    return [self systemFontOfSize:size semibold:bold];
}

+ (void)triggerSelectionHaptic {
    if (![self isAtLeastIOS:10 minor:0]) return;
    static id gen = nil;
    static SEL sel = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class cls = NSClassFromString(@"UISelectionFeedbackGenerator");
        if (cls) {
            gen = [[cls alloc] init];
            sel = NSSelectorFromString(@"selectionChanged");
        }
    });
    if (gen && [gen respondsToSelector:sel]) [gen performSelector:sel];
}

+ (void)applyDarkKeyboard:(BOOL)dark toTextField:(UITextField *)field {
    if (!field) return;
    /* Every text field in the app should keep its text on the vertical center —
       iOS otherwise pins single-line content to the top on some versions. */
    field.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    if (!dark) {
        field.keyboardAppearance = UIKeyboardAppearanceDefault;
        return;
    }
    if ([self isAtLeastIOS:7 minor:0]) {
        field.keyboardAppearance = (UIKeyboardAppearance)1; /* UIKeyboardAppearanceDark */
    } else {
        field.keyboardAppearance = UIKeyboardAppearanceAlert;
    }
}

+ (void)triggerImpactHaptic {
    if (![self isAtLeastIOS:10 minor:0]) return;
    Class cls = NSClassFromString(@"UIImpactFeedbackGenerator");
    if (!cls) return;
    SEL initSel = NSSelectorFromString(@"initWithStyle:");
    id obj = [cls alloc];
    if ([obj respondsToSelector:initSel]) {
        typedef id (*InitFn)(id, SEL, NSInteger);
        InitFn fn = (InitFn)objc_msgSend;
        id gen = fn(obj, initSel, 0); /* light */
        SEL impSel = NSSelectorFromString(@"impactOccurred");
        if ([gen respondsToSelector:impSel]) [gen performSelector:impSel];
        [gen release];
    } else {
        [obj release];
    }
}

+ (BOOL)isPad {
    static BOOL sIsPad = NO;
    static BOOL sInit = NO;
    if (!sInit) {
        if ([[UIDevice currentDevice] respondsToSelector:@selector(userInterfaceIdiom)]) {
            sIsPad = ([[UIDevice currentDevice] userInterfaceIdiom] == UIUserInterfaceIdiomPad);
        }
        sInit = YES;
    }
    return sIsPad;
}

+ (BOOL)isCompactPhone {
    if ([self isPad]) return NO;
    CGRect b = [UIScreen mainScreen].bounds;
    CGFloat minSide = MIN(b.size.width, b.size.height);
    return minSide <= 320.0f;
}

+ (CGFloat)compactSideInsetForWidth:(CGFloat)w {
    return (w <= 320.0f) ? 10.0f : 16.0f;
}

+ (NSString *)preferredLanguageCode {
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:kMGLanguageDefaultsKey];
    if ([saved isEqualToString:@"ru"] || [saved isEqualToString:@"en"]) return saved;
    NSArray *langs = [NSLocale preferredLanguages];
    NSString *first = langs.count ? [langs objectAtIndex:0] : @"en";
    if ([first hasPrefix:@"ru"]) return @"ru";
    return @"en";
}

+ (void)setLanguageCode:(NSString *)code {
    NSString *norm = [code isEqualToString:@"ru"] ? @"ru" : @"en";
    [[NSUserDefaults standardUserDefaults] setObject:norm forKey:kMGLanguageDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGLanguageDidChangeNotification object:nil];
}

+ (NSString *)localized:(NSString *)key {
    static NSDictionary *enDict = nil;
    static NSDictionary *ruDict = nil;
    static NSString *loadedLang = nil;
    NSString *lang = [self preferredLanguageCode];

    if (!enDict) {
        NSString *p = [[NSBundle mainBundle] pathForResource:@"Localizable" ofType:@"strings" inDirectory:@"en.lproj"];
        if (!p) p = [[NSBundle mainBundle] pathForResource:@"Localizable" ofType:@"strings"];
        if (p) enDict = [[NSDictionary alloc] initWithContentsOfFile:p];
        if (!enDict) enDict = [[NSDictionary alloc] init];
    }
    if ([lang isEqualToString:@"ru"] && (!ruDict || ![loadedLang isEqualToString:@"ru"])) {
        [ruDict release];
        NSString *p = [[NSBundle mainBundle] pathForResource:@"Localizable" ofType:@"strings" inDirectory:@"ru.lproj"];
        ruDict = p ? [[NSDictionary alloc] initWithContentsOfFile:p] : nil;
        if (!ruDict) ruDict = [[NSDictionary alloc] init];
        [loadedLang release];
        loadedLang = [@"ru" copy];
    }

    NSString *val = nil;
    if ([lang isEqualToString:@"ru"]) val = [ruDict objectForKey:key];
    if (!val) val = [enDict objectForKey:key];
    return val ? val : key;
}

+ (NSString *)documentsDirectory {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    return paths.count ? [paths objectAtIndex:0] : NSTemporaryDirectory();
}

+ (NSString *)appSupportDirectory {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES);
    NSString *base = paths.count ? [paths objectAtIndex:0] : [self documentsDirectory];
    NSString *dir = [base stringByAppendingPathComponent:@"MuraGramMobile"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return dir;
}

+ (NSString *)cachesDirectory {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
    NSString *base = paths.count ? [paths objectAtIndex:0] : NSTemporaryDirectory();
    NSString *dir = [base stringByAppendingPathComponent:@"MuraGramMobile"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return dir;
}

@end
