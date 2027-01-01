#import "MGMainTabController.h"
#import "MGAnimation.h"
#import "MGCallsViewController.h"
#import "MGChatListViewController.h"
#import "MGContactsViewController.h"
#import "MGIconCatalog.h"
#import "MGLiquidGlassView.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGSettingsViewController.h"
#import "MGSpring.h"
#import "MGTheme.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <objc/message.h>

/* Telegram-iOS-master v13.5 Floating Liquid Glass Tab Bar & Navigation Transitions:
   - True MGLiquidGlassView pill capsule (live UIVisualEffectView blur on iOS 8+ / StaticGlass fallback)
   - Real NavigationTransitionSpring (CADisplayLink damped oscillator):
       tracking:       dampingRatio = 0.85, response = 0.08
       interactive:    dampingRatio = 0.85, response = 0.30 (preserves finger velocity)
       noninteractive: dampingRatio = 1.00, response = 0.30 (critically damped tap)
   - Custom NavigationTransitionCoordinator push/pop animator (0.34s, 0.3x parallax + dim)
     with interactive left-edge UIScreenEdgePanGestureRecognizer on every navigation stack
   - Full Reduced Motion support (21ar/open-ui AI.md)
   - Pixel-clean 320x568 layout (barW = 300pt, barH = 52pt, itemW = 73pt, side = 10pt, bottom = 10pt) */

enum {
    MGTabIndexContacts = 0,
    MGTabIndexCalls    = 1,
    MGTabIndexChats    = 2,
    MGTabIndexSettings = 3,
    MGTabCount         = 4
};

static const CGFloat kMGTabBarHRegular   = 60.0f;
static const CGFloat kMGTabBarHCompact   = 52.0f;
static const CGFloat kMGTabSideRegular   = 16.0f;
static const CGFloat kMGTabSideCompact   = 10.0f;
static const CGFloat kMGTabGapRegular    = 10.0f;
static const CGFloat kMGTabGapCompact    = 8.0f;
static const CGFloat kMGTabBottomRegular = 18.0f;
static const CGFloat kMGTabBottomCompact = 10.0f;
static const CGFloat kMGTabLensInset     = 4.0f;

static void MGEnableFullScreenLayout(UIViewController *vc) {
    if (!vc) return;
    SEL sel = NSSelectorFromString(@"enableFullScreenLayoutForViewController:");
    if ([MGPlatform respondsToSelector:sel]) {
        ((void (*)(id, SEL, UIViewController *))objc_msgSend)([MGPlatform class], sel, vc);
        return;
    }
    SEL wantsSel = NSSelectorFromString(@"setWantsFullScreenLayout:");
    if ([vc respondsToSelector:wantsSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, wantsSel, YES);
    }
    SEL edgesSel = NSSelectorFromString(@"setEdgesForExtendedLayout:");
    if ([vc respondsToSelector:edgesSel]) {
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(vc, edgesSel, (NSUInteger)15); /* UIRectEdgeAll */
    }
    SEL inclSel = NSSelectorFromString(@"setExtendedLayoutIncludesOpaqueBars:");
    if ([vc respondsToSelector:inclSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, inclSel, YES);
    }
    SEL adjSel = NSSelectorFromString(@"setAutomaticallyAdjustsScrollViewInsets:");
    if ([vc respondsToSelector:adjSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, adjSel, NO);
    }
}

static UIFont *MGTabFont(CGFloat size, CGFloat weight, BOOL boldFallback) {
    SEL wsel = NSSelectorFromString(@"systemFontOfSize:weight:");
    if ([UIFont respondsToSelector:wsel]) {
        typedef UIFont *(*WeightFn)(id, SEL, CGFloat, CGFloat);
        UIFont *f = ((WeightFn)objc_msgSend)([UIFont class], wsel, size, weight);
        if (f) return f;
    }
    return [MGPlatform systemFontOfSize:size semibold:boldFallback];
}

static NSString *MGTabUnreadStr(NSInteger count) {
    if (count >= 1000000) return [NSString stringWithFormat:@"%ldM", (long)(count / 1000000)];
    if (count >= 1000) return [NSString stringWithFormat:@"%ldK", (long)(count / 1000)];
    return [NSString stringWithFormat:@"%ld", (long)count];
}

#pragma mark - MGNavTransitionAnimator

@interface MGNavTransitionAnimator : NSObject <UIViewControllerAnimatedTransitioning> {
    UINavigationControllerOperation _operation;
}
@property (nonatomic, assign) UINavigationControllerOperation operation;
@end

@implementation MGNavTransitionAnimator

@synthesize operation = _operation;

- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)transitionContext {
    (void)transitionContext;
    return MGIsReduceMotionEnabled() ? 0.18 : 0.34;
}

- (void)animateTransition:(id<UIViewControllerContextTransitioning>)transitionContext {
    NSString *fromKey = (&UITransitionContextFromViewControllerKey != NULL)
        ? UITransitionContextFromViewControllerKey
        : @"UITransitionContextFromViewController";
    NSString *toKey = (&UITransitionContextToViewControllerKey != NULL)
        ? UITransitionContextToViewControllerKey
        : @"UITransitionContextToViewController";
    UIViewController *fromVC = [transitionContext viewControllerForKey:fromKey];
    UIViewController *toVC = [transitionContext viewControllerForKey:toKey];
    UIView *container = [transitionContext containerView];

    if (!fromVC || !toVC || !container) {
        [transitionContext completeTransition:![transitionContext transitionWasCancelled]];
        return;
    }

    CGRect finalFrame = [transitionContext finalFrameForViewController:toVC];
    if (CGRectIsEmpty(finalFrame)) {
        finalFrame = container.bounds;
    }
    CGFloat w = finalFrame.size.width;
    CGFloat h = finalFrame.size.height;
    NSTimeInterval duration = [self transitionDuration:transitionContext];
    BOOL isInteractive = [transitionContext isInteractive];
    BOOL isPush = (_operation == UINavigationControllerOperationPush);
    BOOL reduceMotion = MGIsReduceMotionEnabled() && !isInteractive;

    UIView *dimView = [[[UIView alloc] initWithFrame:container.bounds] autorelease];
    dimView.backgroundColor = [UIColor blackColor];
    dimView.userInteractionEnabled = NO;

    UIView *shadowedView = isPush ? toVC.view : fromVC.view;
    CALayer *sl = shadowedView.layer;
    BOOL prevMasks = sl.masksToBounds;

    if (reduceMotion) {
        toVC.view.frame = finalFrame;
        toVC.view.alpha = 0.0f;
        if (isPush) {
            [container addSubview:toVC.view];
        } else {
            [container insertSubview:toVC.view belowSubview:fromVC.view];
        }
        [UIView animateWithDuration:duration
                              delay:0.0
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:^{
            toVC.view.alpha = 1.0f;
            if (!isPush) fromVC.view.alpha = 0.0f;
        } completion:^(BOOL finished) {
            (void)finished;
            fromVC.view.alpha = 1.0f;
            toVC.view.alpha = 1.0f;
            [transitionContext completeTransition:![transitionContext transitionWasCancelled]];
        }];
        return;
    }

    if (isPush) {
        fromVC.view.frame = finalFrame;
        toVC.view.frame = CGRectMake(finalFrame.origin.x + w, finalFrame.origin.y, w, h);
        dimView.alpha = 0.0f;
        [container addSubview:dimView];
        [container addSubview:toVC.view];
    } else {
        toVC.view.frame = CGRectMake(finalFrame.origin.x - 0.30f * w, finalFrame.origin.y, w, h);
        fromVC.view.frame = finalFrame;
        dimView.alpha = 0.10f;
        [container insertSubview:toVC.view belowSubview:fromVC.view];
        [container insertSubview:dimView aboveSubview:toVC.view];
    }

    sl.masksToBounds = NO;
    sl.shadowColor = [UIColor blackColor].CGColor;
    sl.shadowOpacity = 0.08f;
    sl.shadowRadius = 12.0f;
    sl.shadowOffset = CGSizeMake(-3.0f, 0.0f);
    CGPathRef shadowPath = CGPathCreateWithRect(shadowedView.bounds, NULL);
    sl.shadowPath = shadowPath;
    CGPathRelease(shadowPath);

    void (^animations)(void) = ^{
        if (isPush) {
            toVC.view.frame = finalFrame;
            fromVC.view.frame = CGRectMake(finalFrame.origin.x - 0.30f * w, finalFrame.origin.y, w, h);
            dimView.alpha = 0.10f;
        } else {
            toVC.view.frame = finalFrame;
            fromVC.view.frame = CGRectMake(finalFrame.origin.x + w, finalFrame.origin.y, w, h);
            dimView.alpha = 0.0f;
        }
    };

    void (^completion)(BOOL) = ^(BOOL finished) {
        (void)finished;
        BOOL cancelled = [transitionContext transitionWasCancelled];
        [dimView removeFromSuperview];
        sl.shadowOpacity = 0.0f;
        sl.shadowPath = NULL;
        sl.masksToBounds = prevMasks;
        if (cancelled) {
            fromVC.view.frame = finalFrame;
            if (!isPush) {
                toVC.view.frame = finalFrame;
            }
        } else {
            fromVC.view.frame = finalFrame;
            toVC.view.frame = finalFrame;
        }
        [transitionContext completeTransition:!cancelled];
    };

    if (isInteractive) {
        [UIView animateWithDuration:duration
                              delay:0.0
                            options:UIViewAnimationOptionCurveLinear
                         animations:animations
                         completion:completion];
    } else if ([UIView respondsToSelector:@selector(animateWithDuration:delay:usingSpringWithDamping:initialSpringVelocity:options:animations:completion:)]) {
        typedef void (*SpringFn)(id, SEL, NSTimeInterval, NSTimeInterval, CGFloat, CGFloat, UIViewAnimationOptions, void (^)(void), void (^)(BOOL));
        ((SpringFn)objc_msgSend)([UIView class],
                                 @selector(animateWithDuration:delay:usingSpringWithDamping:initialSpringVelocity:options:animations:completion:),
                                 duration,
                                 (NSTimeInterval)0.0,
                                 (CGFloat)1.0f,
                                 (CGFloat)0.0f,
                                 (UIViewAnimationOptions)0,
                                 animations,
                                 completion);
    } else {
        [UIView animateWithDuration:duration
                              delay:0.0
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:animations
                         completion:completion];
    }
}

@end

@interface MGMainTabController () <UINavigationControllerDelegate, UIGestureRecognizerDelegate> {
    NSArray *_navControllers;
    NSInteger _selectedIndex;
    UIView *_contentHost;

    MGLiquidGlassView *_capsule;
    UIView *_lensView;
    NSMutableArray *_tabButtons;
    UIView *_badgeBg;
    UILabel *_badgeLabel;
    MGLiquidGlassView *_searchCircle;
    UIButton *_searchButton;

    MGSpringDriver *_lensSpring;
    MGSpringDriver *_visibilitySpring;
    UIPanGestureRecognizer *_scrubPan;
    id _interactiveTransition;
    NSMutableArray *_edgePopGestures;
    BOOL _isScrubbing;
    CGFloat _scrubStartX;
    CGFloat _scrubStartFrac;
    NSInteger _hoverIndex;
    BOOL _tabBarHidden;
    BOOL _keyboardVisible;
}
@end

@implementation MGMainTabController

@synthesize selectedIndex = _selectedIndex;

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_lensSpring stop];
    [_lensSpring release];
    [_visibilitySpring stop];
    [_visibilitySpring release];
    _scrubPan.delegate = nil;
    [_scrubPan release];
    for (UIGestureRecognizer *gr in _edgePopGestures) {
        gr.delegate = nil;
    }
    [_edgePopGestures release];
    [_interactiveTransition release];
    for (UINavigationController *nav in _navControllers) {
        nav.delegate = nil;
    }
    [_navControllers release];
    [_contentHost release];
    [_capsule release];
    [_lensView release];
    [_tabButtons release];
    [_badgeBg release];
    [_badgeLabel release];
    [_searchCircle release];
    [_searchButton release];
    [super dealloc];
}

- (UINavigationController *)selectedNavigationController {
    if (_selectedIndex < 0 || _selectedIndex >= (NSInteger)_navControllers.count) return nil;
    return [_navControllers objectAtIndex:(NSUInteger)_selectedIndex];
}

- (UINavigationController *)wrapRoot:(UIViewController *)vc {
    MGEnableFullScreenLayout(vc);
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    MGEnableFullScreenLayout(nav);
    nav.navigationBarHidden = YES;
    nav.delegate = self;

    /* Avoid conflicts with stock interactivePopGestureRecognizer and attach left-edge swipe */
    SEL ipgSel = NSSelectorFromString(@"interactivePopGestureRecognizer");
    if ([nav respondsToSelector:ipgSel]) {
        UIGestureRecognizer *stockPop = ((UIGestureRecognizer *(*)(id, SEL))objc_msgSend)(nav, ipgSel);
        if (stockPop) {
            stockPop.enabled = NO;
            stockPop.delegate = nil;
        }
    }

    if ([MGPlatform isAtLeastIOS:7 minor:0] &&
        NSProtocolFromString(@"UIViewControllerAnimatedTransitioning")) {
        Class edgeCls = NSClassFromString(@"UIScreenEdgePanGestureRecognizer");
        if (edgeCls) {
            UIGestureRecognizer *edgePan = [[edgeCls alloc] initWithTarget:self action:@selector(onNavEdgePan:)];
            SEL setEdgesSel = NSSelectorFromString(@"setEdges:");
            if ([edgePan respondsToSelector:setEdgesSel]) {
                ((void (*)(id, SEL, NSUInteger))objc_msgSend)(edgePan, setEdgesSel, (NSUInteger)2); /* UIRectEdgeLeft */
            }
            edgePan.delegate = self;
            [nav.view addGestureRecognizer:edgePan];
            [_edgePopGestures addObject:edgePan];
            [edgePan release];
        }
    }
    return [nav autorelease];
}

- (UIViewController *)createCallsController {
    id callsAlloc = [MGCallsViewController alloc];
    SEL sel = NSSelectorFromString(@"initWithTabMode:");
    if ([callsAlloc respondsToSelector:sel]) {
        typedef id (*InitFn)(id, SEL, BOOL);
        return [((InitFn)objc_msgSend)(callsAlloc, sel, YES) autorelease];
    }
    return [[callsAlloc init] autorelease];
}

- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return [MGPlatform isPad] ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskPortrait;
}
- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o {
    return [MGPlatform isPad] ? YES : (o == UIInterfaceOrientationPortrait);
}

- (NSArray *)tabTitles {
    return [NSArray arrayWithObjects:
        MGLoc(@"Tab.Contacts"),
        MGLoc(@"Tab.Calls"),
        MGLoc(@"Tab.Chats"),
        MGLoc(@"Tab.Settings"),
        nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    MGEnableFullScreenLayout(self);
    MGTheme *th = [MGTheme current];
    self.view.backgroundColor = th.backgroundColor;

    _edgePopGestures = [[NSMutableArray alloc] initWithCapacity:MGTabCount];

    _contentHost = [[UIView alloc] initWithFrame:self.view.bounds];
    _contentHost.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_contentHost];

    UIViewController *contacts = [[[MGContactsViewController alloc] init] autorelease];
    UIViewController *calls = [self createCallsController];
    UIViewController *chats = [[[MGChatListViewController alloc] init] autorelease];
    UIViewController *settings = [[[MGSettingsViewController alloc] init] autorelease];

    _navControllers = [[NSArray alloc] initWithObjects:
        [self wrapRoot:contacts],
        [self wrapRoot:calls],
        [self wrapRoot:chats],
        [self wrapRoot:settings],
        nil];

    /* Unified Telegram 13.5 Liquid Glass floating capsule + detached Search circle */
    _capsule = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _capsule.pillShape = YES;
    _capsule.highContrastTint = NO;
    _capsule.showsShadow = YES;
    [self.view addSubview:_capsule];

    _searchCircle = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _searchCircle.pillShape = YES;
    _searchCircle.highContrastTint = NO;
    _searchCircle.showsShadow = YES;
    [self.view addSubview:_searchCircle];

    _searchButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _searchButton.frame = _searchCircle.bounds;
    _searchButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _searchButton.backgroundColor = [UIColor clearColor];
    _searchButton.exclusiveTouch = YES;
    _searchButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _searchButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _searchButton.accessibilityLabel = MGLoc(@"Chats.SearchPlaceholder");
    [_searchButton addTarget:self action:@selector(onSearchCircleTap:) forControlEvents:UIControlEventTouchUpInside];
    [_searchCircle.contentView addSubview:_searchButton];
    [MGAnimation attachPressBounceToButton:_searchButton targetView:_searchCircle];

    _lensView = [[UIView alloc] initWithFrame:CGRectZero];
    _lensView.userInteractionEnabled = NO;
    [_capsule.contentView addSubview:_lensView];

    _tabButtons = [[NSMutableArray alloc] initWithCapacity:MGTabCount];
    NSArray *titles = [self tabTitles];
    CGFloat vw = self.view.bounds.size.width;
    if (vw <= 0.0f) vw = [UIScreen mainScreen].bounds.size.width;
    BOOL compact = (vw <= 320.0f);
    CGFloat titleFontSz = compact ? 9.5f : 10.0f;

    for (NSInteger i = 0; i < MGTabCount; ++i) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.tag = i;
        btn.backgroundColor = [UIColor clearColor];
        btn.exclusiveTouch = YES;
        btn.accessibilityTraits = UIAccessibilityTraitButton;
        btn.accessibilityLabel = [titles objectAtIndex:(NSUInteger)i];
        [btn addTarget:self action:@selector(onTabTap:) forControlEvents:UIControlEventTouchUpInside];

        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectZero];
        iv.tag = 10;
        iv.contentMode = UIViewContentModeCenter;
        iv.userInteractionEnabled = NO;
        [btn addSubview:iv];
        [iv release];

        UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectZero];
        lbl.tag = 11;
        lbl.text = [titles objectAtIndex:(NSUInteger)i];
        lbl.font = MGTabFont(titleFontSz, 0.25f, NO);
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.backgroundColor = [UIColor clearColor];
        lbl.lineBreakMode = NSLineBreakByTruncatingTail;
        lbl.adjustsFontSizeToFitWidth = YES;
        lbl.minimumFontSize = 8.5f;
        lbl.userInteractionEnabled = NO;
        [btn addSubview:lbl];
        [lbl release];

        [_capsule.contentView addSubview:btn];
        [_tabButtons addObject:btn];

        if (i == MGTabIndexChats) {
            _badgeBg = [[UIView alloc] initWithFrame:CGRectZero];
            _badgeBg.hidden = YES;
            _badgeBg.userInteractionEnabled = NO;
            _badgeBg.layer.cornerRadius = 9.0f;
            _badgeBg.layer.masksToBounds = YES;
            [btn addSubview:_badgeBg];

            _badgeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
            _badgeLabel.backgroundColor = [UIColor clearColor];
            _badgeLabel.textColor = [UIColor whiteColor];
            _badgeLabel.font = MGTabFont(compact ? 11.0f : 11.5f, 0.30f, YES);
            _badgeLabel.textAlignment = NSTextAlignmentCenter;
            _badgeLabel.adjustsFontSizeToFitWidth = YES;
            _badgeLabel.minimumFontSize = 9.0f;
            _badgeLabel.userInteractionEnabled = NO;
            [_badgeBg addSubview:_badgeLabel];
        }
    }

    _scrubPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onScrubPan:)];
    _scrubPan.delegate = self;
    _scrubPan.cancelsTouchesInView = YES;
    _scrubPan.maximumNumberOfTouches = 1;
    [_capsule addGestureRecognizer:_scrubPan];

    __block MGMainTabController *selfRef = self;
    _lensSpring = [[MGSpringDriver alloc] initWithValue:(CGFloat)MGTabIndexChats update:^(CGFloat val) {
        [selfRef applyLensPosition:val];
    }];
    _visibilitySpring = [[MGSpringDriver alloc] initWithValue:0.0f update:^(CGFloat val) {
        [selfRef applyVisibilityProgress:val];
    }];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onThemeChanged) name:MGThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onLanguageChanged) name:MGLanguageDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateUnreadBadge) name:MGSessionDialogsDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onKeyboardWillShow) name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onKeyboardWillHide) name:UIKeyboardWillHideNotification object:nil];

    _selectedIndex = -1;
    _hoverIndex = MGTabIndexChats;
    [self applyVisualThemeAnimated:NO];
    [self selectTab:MGTabIndexChats];
    [self updateUnreadBadge];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return [MGTheme current].isDark ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault;
}

- (void)applyVisualThemeAnimated:(BOOL)animated {
    (void)animated;
    MGTheme *th = [MGTheme current];
    self.view.backgroundColor = th.backgroundColor;
    _lensView.backgroundColor = th.isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.15f]
        : [UIColor colorWithWhite:0.0f alpha:0.075f];
    UIColor *badgeCol = th.systemRedBadgeColor;
    if (!badgeCol) {
        badgeCol = th.isDark
            ? [UIColor colorWithRed:1.0f green:66.0f/255.0f blue:69.0f/255.0f alpha:1.0f]
            : [UIColor colorWithRed:1.0f green:59.0f/255.0f blue:48.0f/255.0f alpha:1.0f];
    }
    _badgeBg.backgroundColor = badgeCol;
    [_capsule applyTheme];
    [_searchCircle applyTheme];
    [MGIconCatalog applyIcon:MGIconSearch size:22.0f color:th.primaryTextColor toButton:_searchButton];
    [self refreshTabColorsForIndex:_isScrubbing ? _hoverIndex : _selectedIndex];
}

- (void)onThemeChanged {
    [self applyVisualThemeAnimated:YES];
    if ([self respondsToSelector:@selector(setNeedsStatusBarAppearanceUpdate)]) {
        [self performSelector:@selector(setNeedsStatusBarAppearanceUpdate)];
    }
}

- (void)onLanguageChanged {
    NSArray *titles = [self tabTitles];
    for (NSInteger i = 0; i < (NSInteger)_tabButtons.count; ++i) {
        UIButton *btn = [_tabButtons objectAtIndex:(NSUInteger)i];
        NSString *t = [titles objectAtIndex:(NSUInteger)i];
        btn.accessibilityLabel = t;
        UILabel *lbl = (UILabel *)[btn viewWithTag:11];
        lbl.text = t;
    }
    [self.view setNeedsLayout];
}

- (void)onKeyboardWillShow {
    _keyboardVisible = YES;
    [self updateEffectiveBarVisibilityAnimated:YES];
}

- (void)onKeyboardWillHide {
    _keyboardVisible = NO;
    [self updateEffectiveBarVisibilityAnimated:YES];
}

- (void)updateUnreadBadge {
    NSArray *dialogs = [[MGSession shared] cachedDialogs];
    NSInteger total = 0;
    for (MGDialogItem *d in dialogs) {
        if (d.unreadCount > 0) total += d.unreadCount;
    }
    if (total > 0) {
        _badgeLabel.text = MGTabUnreadStr(total);
        _badgeBg.hidden = NO;
    } else {
        _badgeLabel.text = nil;
        _badgeBg.hidden = YES;
    }
    [self.view setNeedsLayout];
}

- (void)refreshTabColorsForIndex:(NSInteger)activeIdx {
    MGTheme *th = [MGTheme current];
    UIColor *active = th.accentColor;
    UIColor *inactive = th.isDark ? [UIColor colorWithWhite:1.0f alpha:0.62f]
                                  : [UIColor colorWithWhite:0.0f alpha:0.55f];
    CGFloat vw = self.view.bounds.size.width;
    if (vw <= 0.0f) vw = [UIScreen mainScreen].bounds.size.width;
    BOOL compact = (vw <= 320.0f);
    CGFloat iconSz = compact ? 22.0f : 24.0f;
    CGFloat titleSz = compact ? 9.5f : 10.0f;
    MGIconKind icons[MGTabCount] = { MGIconContacts, MGIconCalls, MGIconChats, MGIconSettings };
    for (NSInteger i = 0; i < (NSInteger)_tabButtons.count && i < MGTabCount; ++i) {
        UIButton *btn = [_tabButtons objectAtIndex:(NSUInteger)i];
        BOOL sel = (i == activeIdx);
        UIColor *col = sel ? active : inactive;
        UIImageView *iv = (UIImageView *)[btn viewWithTag:10];
        [MGIconCatalog applyIcon:icons[i] size:iconSz color:col toImageView:iv];
        UILabel *lbl = (UILabel *)[btn viewWithTag:11];
        lbl.textColor = col;
        lbl.font = MGTabFont(titleSz, sel ? 0.35f : 0.20f, sel);
        btn.accessibilityTraits = sel
            ? (UIAccessibilityTraitButton | UIAccessibilityTraitSelected)
            : UIAccessibilityTraitButton;
    }
}

- (void)applyScrubIconScaleForIndex:(NSInteger)activeIdx {
    for (NSInteger i = 0; i < (NSInteger)_tabButtons.count; ++i) {
        UIButton *btn = [_tabButtons objectAtIndex:(NSUInteger)i];
        UIView *iv = [btn viewWithTag:10];
        iv.transform = (i == activeIdx) ? CGAffineTransformMakeScale(1.12f, 1.12f) : CGAffineTransformIdentity;
    }
}

- (void)applyLensPosition:(CGFloat)fractionalIndex {
    CGSize sz = _capsule.bounds.size;
    if (sz.width <= 0.0f || sz.height <= 0.0f) return;
    CGFloat innerW = sz.width - kMGTabLensInset * 2.0f;
    CGFloat itemW = innerW / (CGFloat)MGTabCount;
    CGFloat itemH = MAX(0.0f, sz.height - kMGTabLensInset * 2.0f);
    CGFloat clamped = MAX(-0.12f, MIN((CGFloat)(MGTabCount - 1) + 0.12f, fractionalIndex));
    CGFloat x = kMGTabLensInset + clamped * itemW;
    _lensView.bounds = CGRectMake(0.0f, 0.0f, itemW, itemH);
    _lensView.center = CGPointMake(x + itemW * 0.5f, kMGTabLensInset + itemH * 0.5f);
    _lensView.layer.cornerRadius = itemH * 0.5f;
}

- (void)applyVisibilityProgress:(CGFloat)hideProgress {
    /* hideProgress: 0 = visible, 1 = hidden */
    CGRect b = self.view.bounds;
    if (b.size.width <= 0.0f || b.size.height <= 0.0f) return;
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self.view];
    BOOL compact = (b.size.width <= 320.0f);
    CGFloat barH = compact ? kMGTabBarHCompact : kMGTabBarHRegular;
    CGFloat side = compact ? kMGTabSideCompact : kMGTabSideRegular;
    CGFloat gap = compact ? kMGTabGapCompact : kMGTabGapRegular;
    CGFloat bottomGap = (safe.bottom > 0.0f) ? MAX(kMGTabBottomRegular, safe.bottom - 10.0f) : (compact ? kMGTabBottomCompact : 12.0f);
    CGFloat availW = MAX(180.0f, b.size.width - side * 2.0f - barH - gap);
    CGFloat barW = MIN(availW, 460.0f);
    CGFloat totalW = barW + gap + barH;
    CGFloat startX = floorf((b.size.width - totalW) * 0.5f);
    CGFloat visibleY = b.size.height - bottomGap - barH;
    CGFloat travel = MGIsReduceMotionEnabled() ? 0.0f : (barH + bottomGap + 12.0f);
    CGFloat curY = visibleY + travel * hideProgress;
    CGFloat alpha = MAX(0.0f, MIN(1.0f, 1.0f - hideProgress * 1.15f));
    BOOL interactive = (hideProgress < 0.5f);

    _capsule.frame = CGRectMake(startX, curY, barW, barH);
    _capsule.alpha = alpha;
    _capsule.userInteractionEnabled = interactive;
    _capsule.cornerRadius = barH * 0.5f;
    [_capsule setNeedsLayout];

    _searchCircle.frame = CGRectMake(startX + barW + gap, curY, barH, barH);
    _searchCircle.alpha = alpha;
    _searchCircle.userInteractionEnabled = interactive;
    _searchCircle.cornerRadius = barH * 0.5f;
    _searchButton.frame = _searchCircle.bounds;
    [_searchCircle setNeedsLayout];
}

- (void)updateEffectiveBarVisibilityAnimated:(BOOL)animated {
    BOOL shouldHide = _tabBarHidden || _keyboardVisible;
    _capsule.accessibilityElementsHidden = shouldHide;
    _searchCircle.accessibilityElementsHidden = shouldHide;
    CGFloat target = shouldHide ? 1.0f : 0.0f;
    if (animated && !MGIsReduceMotionEnabled()) {
        [_visibilitySpring animateTo:target spec:MGSpringNoninteractive() velocity:0.0f setVelocity:NO completion:nil];
    } else {
        [_visibilitySpring snapTo:target];
    }
}

- (void)openChatsSearch {
    if (_selectedIndex != MGTabIndexChats) {
        [self selectTab:MGTabIndexChats];
    }
    if (MGTabIndexChats >= (NSInteger)_navControllers.count) return;
    UINavigationController *chatsNav = [_navControllers objectAtIndex:(NSUInteger)MGTabIndexChats];
    if (chatsNav.viewControllers.count > 1) {
        [chatsNav popToRootViewControllerAnimated:NO];
    }
    UIViewController *root = chatsNav.viewControllers.count > 0 ? [chatsNav.viewControllers objectAtIndex:0] : nil;
    if ([root isKindOfClass:[MGChatListViewController class]] && [root respondsToSelector:@selector(openSearchFromTabBar)]) {
        [(MGChatListViewController *)root openSearchFromTabBar];
    }
}

- (void)onSearchCircleTap:(UIButton *)sender {
    (void)sender;
    if (_isScrubbing) return;
    [MGPlatform triggerSelectionHaptic];
    [self openChatsSearch];
}

- (void)onTabTap:(UIButton *)sender {
    if (_isScrubbing) return;
    [MGPlatform triggerSelectionHaptic];
    NSInteger target = sender.tag;
    if (target == _selectedIndex) {
        UIView *iv = [sender viewWithTag:10];
        if (!MGIsReduceMotionEnabled()) [MGAnimation bounceView:iv scale:1.14f duration:0.26];
        UINavigationController *nav = [_navControllers objectAtIndex:(NSUInteger)target];
        [nav popToRootViewControllerAnimated:YES];
        return;
    }
    [self selectTab:target];
    UIView *iv = [sender viewWithTag:10];
    if (!MGIsReduceMotionEnabled()) [MGAnimation bounceView:iv scale:1.14f duration:0.28];
}

#pragma mark - Interactive Liquid Lens Scrubbing (13.5 NavigationTransitionSpring)

- (UINavigationController *)navControllerForEdgeGesture:(UIGestureRecognizer *)gestureRecognizer {
    for (UINavigationController *nav in _navControllers) {
        if (nav.view == gestureRecognizer.view) return nav;
    }
    return nil;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == _scrubPan) {
        if (_tabBarHidden || _keyboardVisible || _capsule.bounds.size.width <= 0.0f) return NO;
        CGPoint v = [_scrubPan velocityInView:_capsule];
        return fabsf((float)v.x) >= fabsf((float)v.y) * 0.6f;
    }
    if ([_edgePopGestures containsObject:gestureRecognizer]) {
        if (_interactiveTransition) return NO;
        UINavigationController *nav = [self navControllerForEdgeGesture:gestureRecognizer];
        if (!nav || nav != [self selectedNavigationController]) return NO;
        return (nav.viewControllers.count > 1);
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if ([_edgePopGestures containsObject:gestureRecognizer] && otherGestureRecognizer != gestureRecognizer) {
        return [otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]];
    }
    return NO;
}

- (void)onNavEdgePan:(UIPanGestureRecognizer *)pan {
    UINavigationController *nav = [self navControllerForEdgeGesture:pan];
    if (!nav) return;
    CGFloat w = pan.view.bounds.size.width;
    if (w <= 1.0f) w = 320.0f;
    CGPoint trans = [pan translationInView:pan.view];
    CGFloat progress = MAX(0.0f, MIN(1.0f, trans.x / w));

    if (pan.state == UIGestureRecognizerStateBegan) {
        if (nav.viewControllers.count <= 1) return;
        Class pctCls = NSClassFromString(@"UIPercentDrivenInteractiveTransition");
        if (!pctCls) return;
        [_interactiveTransition release];
        _interactiveTransition = [[pctCls alloc] init];
        [nav popViewControllerAnimated:YES];
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        SEL updSel = NSSelectorFromString(@"updateInteractiveTransition:");
        if (_interactiveTransition && [_interactiveTransition respondsToSelector:updSel]) {
            ((void (*)(id, SEL, CGFloat))objc_msgSend)(_interactiveTransition, updSel, progress);
        }
    } else {
        CGFloat vx = [pan velocityInView:pan.view].x;
        BOOL shouldFinish = (pan.state == UIGestureRecognizerStateEnded) &&
                            (progress > 0.35f || vx > 320.0f);
        if (_interactiveTransition) {
            SEL endSel = shouldFinish
                ? NSSelectorFromString(@"finishInteractiveTransition")
                : NSSelectorFromString(@"cancelInteractiveTransition");
            if ([_interactiveTransition respondsToSelector:endSel]) {
                ((void (*)(id, SEL))objc_msgSend)(_interactiveTransition, endSel);
            }
            [_interactiveTransition release];
            _interactiveTransition = nil;
        }
    }
}

- (void)onScrubPan:(UIPanGestureRecognizer *)pan {
    CGSize sz = _capsule.bounds.size;
    CGFloat itemW = (sz.width - kMGTabLensInset * 2.0f) / (CGFloat)MGTabCount;
    if (itemW <= 0.0f) return;

    CGPoint loc = [pan locationInView:_capsule.contentView];
    if (pan.state == UIGestureRecognizerStateBegan) {
        _isScrubbing = YES;
        _scrubStartX = loc.x;
        _scrubStartFrac = _lensSpring.value;
        _hoverIndex = _selectedIndex;
        if (!MGIsReduceMotionEnabled()) {
            [MGAnimation springDuration:0.22 damping:0.78f velocity:0.25f animations:^{
                _lensView.transform = CGAffineTransformMakeScale(1.07f, 1.07f);
                [self applyScrubIconScaleForIndex:_hoverIndex];
            } completion:nil];
        }
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat dx = loc.x - _scrubStartX;
        CGFloat targetFrac = _scrubStartFrac + (dx / itemW);
        targetFrac = MAX(-0.10f, MIN((CGFloat)(MGTabCount - 1) + 0.10f, targetFrac));
        [_lensSpring animateTo:targetFrac spec:MGSpringTracking() velocity:0.0f setVelocity:NO completion:nil];

        NSInteger newIdx = MAX(0, MIN(MGTabCount - 1, (NSInteger)lroundf((float)targetFrac)));
        if (newIdx != _hoverIndex) {
            _hoverIndex = newIdx;
            [MGPlatform triggerSelectionHaptic];
            [self refreshTabColorsForIndex:_hoverIndex];
            if (!MGIsReduceMotionEnabled()) {
                [MGAnimation springDuration:0.20 damping:0.80f velocity:0.2f animations:^{
                    [self applyScrubIconScaleForIndex:_hoverIndex];
                } completion:nil];
            }
        }
    } else {
        CGFloat vx = [pan velocityInView:_capsule.contentView].x / itemW;
        NSInteger target = (pan.state == UIGestureRecognizerStateEnded) ? _hoverIndex : _selectedIndex;
        _isScrubbing = NO;
        [MGAnimation springDuration:0.24 damping:0.82f velocity:0.2f animations:^{
            _lensView.transform = CGAffineTransformIdentity;
            [self applyScrubIconScaleForIndex:-1];
        } completion:nil];
        [_lensSpring animateTo:(CGFloat)target spec:MGSpringInteractive() velocity:vx setVelocity:YES completion:nil];
        if (target != _selectedIndex) {
            [self selectTab:target];
        } else {
            [self refreshTabColorsForIndex:_selectedIndex];
        }
    }
}

- (void)selectTab:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_navControllers.count) return;
    if (_selectedIndex == index) return;

    BOOL animate = (_selectedIndex >= 0) && !MGIsReduceMotionEnabled();
    UINavigationController *oldNav = (_selectedIndex >= 0) ? [_navControllers objectAtIndex:(NSUInteger)_selectedIndex] : nil;

    _selectedIndex = index;
    _hoverIndex = index;
    UINavigationController *newNav = [_navControllers objectAtIndex:(NSUInteger)index];
    [self addChildViewController:newNav];
    newNav.view.frame = _contentHost.bounds;
    newNav.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    if (animate) newNav.view.alpha = 0.0f;
    [_contentHost addSubview:newNav.view];
    [newNav didMoveToParentViewController:self];

    [self refreshTabColorsForIndex:_selectedIndex];
    UIViewController *topVC = newNav.topViewController;
    _tabBarHidden = (newNav.viewControllers.count > 1) || (topVC && topVC.hidesBottomBarWhenPushed);
    [self updateEffectiveBarVisibilityAnimated:NO];

    if (!_isScrubbing) {
        if (animate) {
            [_lensSpring animateTo:(CGFloat)index spec:MGSpringNoninteractive() velocity:0.0f setVelocity:NO completion:nil];
        } else {
            [_lensSpring snapTo:(CGFloat)index];
        }
    }

    if (animate) {
        [UIView animateWithDuration:0.16 animations:^{
            newNav.view.alpha = 1.0f;
            if (oldNav) oldNav.view.alpha = 0.0f;
        } completion:^(BOOL finished) {
            (void)finished;
            if (oldNav && oldNav != [_navControllers objectAtIndex:(NSUInteger)_selectedIndex]) {
                [oldNav willMoveToParentViewController:nil];
                [oldNav.view removeFromSuperview];
                [oldNav removeFromParentViewController];
            }
            if (oldNav) oldNav.view.alpha = 1.0f;
        }];
    } else if (oldNav) {
        [oldNav willMoveToParentViewController:nil];
        [oldNav.view removeFromSuperview];
        [oldNav removeFromParentViewController];
    }
}

- (void)setFloatingTabBarHidden:(BOOL)hidden animated:(BOOL)animated {
    _tabBarHidden = hidden;
    [self updateEffectiveBarVisibilityAnimated:animated];
}

#pragma mark - UINavigationControllerDelegate

- (void)navigationController:(UINavigationController *)navigationController
      willShowViewController:(UIViewController *)viewController
                    animated:(BOOL)animated {
    MGEnableFullScreenLayout(viewController);
    if (navigationController != [self selectedNavigationController]) return;
    BOOL shouldHide = (navigationController.viewControllers.count > 1) || viewController.hidesBottomBarWhenPushed;
    [self setFloatingTabBarHidden:shouldHide animated:animated];
}

- (void)navigationController:(UINavigationController *)navigationController
       didShowViewController:(UIViewController *)viewController
                    animated:(BOOL)animated {
    if (navigationController != [self selectedNavigationController]) return;
    BOOL shouldHide = (navigationController.viewControllers.count > 1) || viewController.hidesBottomBarWhenPushed;
    [self setFloatingTabBarHidden:shouldHide animated:animated];
}

- (id<UIViewControllerAnimatedTransitioning>)navigationController:(UINavigationController *)navigationController
                                animationControllerForOperation:(UINavigationControllerOperation)operation
                                             fromViewController:(UIViewController *)fromVC
                                               toViewController:(UIViewController *)toVC {
    (void)navigationController; (void)fromVC; (void)toVC;
    if (![MGPlatform isAtLeastIOS:7 minor:0]) return nil;
    if (!NSProtocolFromString(@"UIViewControllerAnimatedTransitioning")) return nil;
    if (operation != UINavigationControllerOperationPush &&
        operation != UINavigationControllerOperationPop) {
        return nil;
    }
    MGNavTransitionAnimator *anim = [[[MGNavTransitionAnimator alloc] init] autorelease];
    anim.operation = operation;
    return anim;
}

- (id<UIViewControllerInteractiveTransitioning>)navigationController:(UINavigationController *)navigationController
                         interactionControllerForAnimationController:(id<UIViewControllerAnimatedTransitioning>)animationController {
    (void)navigationController; (void)animationController;
    return _interactiveTransition;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    _contentHost.frame = b;

    [self applyVisibilityProgress:(_tabBarHidden || _keyboardVisible) ? 1.0f : 0.0f];

    CGSize barSize = _capsule.bounds.size;
    CGFloat innerW = barSize.width - kMGTabLensInset * 2.0f;
    CGFloat itemW = innerW / (CGFloat)MGTabCount;
    CGFloat itemH = MAX(0.0f, barSize.height - kMGTabLensInset * 2.0f);
    BOOL compact = (barSize.height <= 54.0f);
    CGFloat iconSz = compact ? 22.0f : 24.0f;

    [self applyLensPosition:_isScrubbing ? _lensSpring.value : (CGFloat)MAX(0, _selectedIndex)];

    for (NSInteger i = 0; i < (NSInteger)_tabButtons.count; ++i) {
        UIButton *btn = [_tabButtons objectAtIndex:(NSUInteger)i];
        CGFloat x = kMGTabLensInset + (CGFloat)i * itemW;
        btn.frame = CGRectMake(x, kMGTabLensInset, itemW, itemH);

        UIImageView *iv = (UIImageView *)[btn viewWithTag:10];
        CGFloat ix = floorf((itemW - iconSz) * 0.5f);
        CGFloat iy = compact ? 4.0f : 7.0f;
        iv.bounds = CGRectMake(0.0f, 0.0f, iconSz, iconSz);
        iv.center = CGPointMake(ix + iconSz * 0.5f, iy + iconSz * 0.5f);

        UILabel *lbl = (UILabel *)[btn viewWithTag:11];
        CGFloat titleH = ceilf(lbl.font.lineHeight);
        lbl.frame = CGRectMake(2.0f, itemH - titleH - (compact ? 3.0f : 5.0f), MAX(0.0f, itemW - 4.0f), titleH);

        if (i == MGTabIndexChats && !_badgeBg.hidden && _badgeLabel.text.length > 0) {
            CGSize ts = [_badgeLabel.text sizeWithFont:_badgeLabel.font];
            CGFloat bh = compact ? 17.0f : 18.0f;
            CGFloat bw = MAX(bh, ceilf(ts.width) + (compact ? 8.0f : 10.0f));
            CGFloat bx = MAX(2.0f, MIN(itemW - bw - 2.0f, ix + iconSz - 6.0f));
            CGFloat by = 3.0f;
            _badgeBg.layer.cornerRadius = bh * 0.5f;
            _badgeBg.frame = CGRectMake(bx, by, bw, bh);
            _badgeLabel.frame = _badgeBg.bounds;
        }
    }
}

@end
