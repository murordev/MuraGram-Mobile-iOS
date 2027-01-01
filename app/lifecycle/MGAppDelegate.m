#import "MGAppDelegate.h"
#import "MGAuthViewController.h"
#import "MGMainTabController.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGTheme.h"
#import "MGEmojiLabel.h"
#import "MGVersionGateViewController.h"

@interface MGAppDelegate () {
    BOOL _showingGate;
}
- (void)updateVersionGateOverlay;
@end

@implementation MGAppDelegate

@synthesize window = _window;

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_window release];
    [super dealloc];
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    (void)application;
    (void)launchOptions;
    MGEmojiInstallLabelRenderer();
    [MGTheme evaluateAutoNightIfNeeded];

    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    self.window.backgroundColor = [MGTheme current].backgroundColor;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateRootController)
                                                 name:MGSessionAuthDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onThemeChanged)
                                                 name:MGThemeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateVersionGateOverlay)
                                                 name:MGSessionVersionGateDidChangeNotification
                                               object:nil];

    [self updateRootController];
    [self.window makeKeyAndVisible];
    [self updateVersionGateOverlay];
    return YES;
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    (void)application;
    [MGTheme evaluateAutoNightIfNeeded];
    [[MGSession shared] checkAppVersionWithCompletion:nil];
    [self updateVersionGateOverlay];
}

- (void)onThemeChanged {
    self.window.backgroundColor = [MGTheme current].backgroundColor;
}

- (void)updateVersionGateOverlay {
    MGVersionGateState st = [[MGSession shared] versionGateState];
    BOOL shouldBlock = (st == MGVersionGateMaintenance || st == MGVersionGateUpdateRequired);
    if (shouldBlock) {
        if (!_showingGate || ![self.window.rootViewController isKindOfClass:[MGVersionGateViewController class]]) {
            _showingGate = YES;
            MGVersionGateViewController *gate = [[[MGVersionGateViewController alloc] init] autorelease];
            [MGPlatform enableFullScreenLayoutForViewController:gate];
            self.window.rootViewController = gate;
        } else {
            [(MGVersionGateViewController *)self.window.rootViewController refreshState];
        }
    } else if (_showingGate) {
        _showingGate = NO;
        [self updateRootController];
    }
}

- (void)updateRootController {
    MGVersionGateState st = [[MGSession shared] versionGateState];
    if (st == MGVersionGateMaintenance || st == MGVersionGateUpdateRequired) {
        _showingGate = YES;
        MGVersionGateViewController *gate = [[[MGVersionGateViewController alloc] init] autorelease];
        [MGPlatform enableFullScreenLayoutForViewController:gate];
        self.window.rootViewController = gate;
        return;
    }
    _showingGate = NO;
    UIViewController *root = nil;
    if ([[MGSession shared] isAuthorized]) {
        root = [[[MGMainTabController alloc] init] autorelease];
    } else {
        root = [[[MGAuthViewController alloc] init] autorelease];
    }
    [MGPlatform enableFullScreenLayoutForViewController:root];
    self.window.rootViewController = root;
}

- (UIInterfaceOrientationMask)application:(UIApplication *)application supportedInterfaceOrientationsForWindow:(UIWindow *)window {
    (void)application; (void)window;
    if ([MGPlatform isPad]) {
        return UIInterfaceOrientationMaskAll;
    }
    return UIInterfaceOrientationMaskPortrait;
}

@end
