#import "MGSettingsKit.h"
#import "MGPlatform.h"
#import "MGSession.h"

@interface MGDevicesViewController : MGSetBaseViewController {
    MGDeviceSessionItem *_currentSession;
    NSArray *_otherSessions;
    BOOL _isLoading;
    BOOL _isTerminating;
    NSString *_lastError;
}
@end

@implementation MGDevicesViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGSetLoc(@"Devices", @"Устройства");
    }
    return self;
}

- (void)dealloc {
    [_currentSession release];
    [_otherSessions release];
    [_lastError release];
    [super dealloc];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navTitle = MGSetLoc(@"Devices", @"Устройства");
    [self applySessions:[[MGSession shared] cachedAuthorizations]];
    [self refreshSessions];
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Devices", @"Устройства");
    [super onLanguageChanged];
}

- (void)refreshSessions {
    _isLoading = YES;
    [_lastError release];
    _lastError = nil;
    [[MGSession shared] loadAuthorizationsWithCompletion:^(NSArray *sessions, NSString *error) {
        _isLoading = NO;
        [_lastError release];
        _lastError = [error copy];
        if (sessions.count > 0 || !error) {
            [self applySessions:sessions];
        } else if (self.isViewLoaded) {
            [self reloadList];
        }
    }];
}

- (void)applySessions:(NSArray *)sessions {
    MGDeviceSessionItem *cur = nil;
    NSMutableArray *others = [NSMutableArray array];
    for (MGDeviceSessionItem *it in sessions) {
        if (it.isCurrent && !cur) cur = it;
        else [others addObject:it];
    }
    if (!cur) {
        cur = [[[MGDeviceSessionItem alloc] init] autorelease];
        cur.deviceModel = [[UIDevice currentDevice] name];
        cur.platform = [[UIDevice currentDevice] model];
        cur.systemVersion = [NSString stringWithFormat:@"iOS %@", [[UIDevice currentDevice] systemVersion]];
        cur.appName = @"MuraGram Mobile";
        cur.appVersion = @"1.0";
        cur.country = @"MTProto 2.0";
        cur.isCurrent = YES;
    }
    [_currentSession release];
    _currentSession = [cur retain];
    [_otherSessions release];
    _otherSessions = [others retain];
    if (self.isViewLoaded) {
        [self reloadList];
    }
}

- (NSString *)subtitleForSession:(MGDeviceSessionItem *)it {
    NSMutableArray *parts = [NSMutableArray array];
    if (it.appName.length) [parts addObject:it.appName];
    if (it.appVersion.length) [parts addObject:it.appVersion];

    NSString *loc = nil;
    if (it.country.length && it.ip.length) {
        loc = [NSString stringWithFormat:@"%@ (%@)", it.country, it.ip];
    } else if (it.country.length) {
        loc = it.country;
    } else if (it.ip.length) {
        loc = it.ip;
    }
    if (loc.length) [parts addObject:loc];
    return [parts componentsJoinedByString:@" · "];
}

- (void)confirmTerminateSession:(MGDeviceSessionItem *)it {
    if (_isTerminating || !it || it.hashId == 0) return;
    NSString *dev = it.deviceModel.length ? it.deviceModel : MGSetLoc(@"Session", @"Сеанс");
    NSString *sub = [self subtitleForSession:it];
    NSString *msg = sub.length
        ? [NSString stringWithFormat:@"%@\n%@\n\n%@",
           dev, sub, MGSetLoc(@"Terminate this session?", @"Завершить этот сеанс?")]
        : [NSString stringWithFormat:@"%@\n\n%@",
           dev, MGSetLoc(@"Terminate this session?", @"Завершить этот сеанс?")];
    int64_t hashId = it.hashId;
    __block MGDevicesViewController *weakSelf = self;
    [self showConfirmTitle:MGSetLoc(@"Terminate Session", @"Завершить сеанс")
                   message:msg
               cancelTitle:MGSetLoc(@"Cancel", @"Отмена")
               actionTitle:MGSetLoc(@"Terminate", @"Завершить")
               destructive:YES
                  onAction:^{
        if (!weakSelf) return;
        weakSelf->_isTerminating = YES;
        [weakSelf reloadList];
        [[MGSession shared] resetAuthorizationHash:hashId completion:^(NSString *error) {
            weakSelf->_isTerminating = NO;
            if (error.length) {
                if (weakSelf.isViewLoaded) {
                    [weakSelf showError:error title:MGSetLoc(@"Devices", @"Устройства")];
                    [weakSelf reloadList];
                }
                return;
            }
            if (weakSelf.isViewLoaded) {
                [weakSelf showToast:MGSetLoc(@"Session terminated", @"Сеанс завершён")];
            }
            [weakSelf applySessions:[[MGSession shared] cachedAuthorizations]];
        }];
    }];
}

- (void)confirmTerminateAllOthers {
    if (_isTerminating || _otherSessions.count == 0) return;
    __block MGDevicesViewController *weakSelf = self;
    [self showConfirmTitle:MGSetLoc(@"Terminate All Other Sessions", @"Завершить все другие сеансы")
                   message:MGSetLoc(@"Are you sure you want to log out all other devices except this one?",
                                    @"Вы уверены, что хотите завершить все остальные активные сеансы, кроме текущего?")
               cancelTitle:MGSetLoc(@"Cancel", @"Отмена")
               actionTitle:MGSetLoc(@"Terminate All", @"Завершить все")
               destructive:YES
                  onAction:^{
        if (!weakSelf) return;
        NSArray *targets = [[weakSelf->_otherSessions copy] autorelease];
        NSMutableArray *hashes = [NSMutableArray array];
        for (MGDeviceSessionItem *s in targets) {
            if (s.hashId != 0) [hashes addObject:[NSNumber numberWithLongLong:s.hashId]];
        }
        if (!hashes.count) return;
        weakSelf->_isTerminating = YES;
        [weakSelf reloadList];
        __block NSUInteger pending = hashes.count;
        __block NSString *firstErr = nil;
        for (NSNumber *hNum in hashes) {
            [[MGSession shared] resetAuthorizationHash:[hNum longLongValue] completion:^(NSString *error) {
                if (error.length && !firstErr) {
                    firstErr = [error copy];
                }
                if (pending > 0) --pending;
                if (pending == 0) {
                    weakSelf->_isTerminating = NO;
                    if (weakSelf.isViewLoaded) {
                        if (firstErr) {
                            [weakSelf showError:firstErr title:MGSetLoc(@"Devices", @"Устройства")];
                        } else {
                            [weakSelf showToast:MGSetLoc(@"Other sessions terminated", @"Другие сеансы завершены")];
                        }
                    }
                    [firstErr release];
                    [weakSelf applySessions:[[MGSession shared] cachedAuthorizations]];
                }
            }];
        }
    }];
}

- (void)rebuildSections {
    [super rebuildSections];
    __block MGDevicesViewController *weakSelf = self;

    /* 1. This Device (RecentSessionsController.swift: .currentSession) */
    NSString *curFooter = _otherSessions.count > 0
        ? MGSetLoc(@"Logs out all devices except for this one.",
                   @"Завершит все активные сеансы, кроме текущего.")
        : (_lastError.length ? _lastError
                             : MGSetLoc(@"No other active sessions found.",
                                        @"Другие активные сеансы не найдены."));

    MGSetSection *curSec = [MGSetSection sectionWithHeader:MGSetLoc(@"This Device", @"Это устройство")
                                                    footer:curFooter];
    if (_currentSession) {
        NSString *devTitle = _currentSession.deviceModel.length
            ? _currentSession.deviceModel
            : [[UIDevice currentDevice] name];
        MGSetRow *curRow = [[[MGSetRow alloc] init] autorelease];
        curRow.kind = MGSetRowValue;
        curRow.title = devTitle;
        curRow.subtitle = [self subtitleForSession:_currentSession];
        curRow.detail = MGSetLoc(@"Online", @"В сети");
        curRow.hasIcon = YES;
        curRow.icon = MGIconDevices;
        curRow.iconColor = MGSetRGB(0x34C759);
        [curSec addRow:curRow];
    }

    if (_otherSessions.count > 0) {
        NSString *termTitle = _isTerminating
            ? MGSetLoc(@"Terminating Sessions...", @"Завершение сеансов...")
            : MGSetLoc(@"Terminate All Other Sessions", @"Завершить все другие сеансы");
        MGSetRow *termAll = [MGSetRow action:termTitle
                                 destructive:YES
                                       onTap:^{
            if (weakSelf) [weakSelf confirmTerminateAllOthers];
        }];
        termAll.disabled = _isTerminating;
        [curSec addRow:termAll];
    }
    [_sections addObject:curSec];

    /* 2. Active Sessions (.otherSessions) */
    if (_otherSessions.count > 0) {
        MGSetSection *otherSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Active Sessions", @"Активные сеансы")
                                                          footer:MGSetLoc(@"Tap a session to terminate it.",
                                                                          @"Нажмите на сеанс, чтобы завершить его.")];
        for (MGDeviceSessionItem *it in _otherSessions) {
            NSString *devTitle = it.deviceModel.length ? it.deviceModel : (it.platform.length ? it.platform : MGSetLoc(@"Device", @"Устройство"));
            MGDeviceSessionItem *captured = it;
            MGSetRow *row = [[[MGSetRow alloc] init] autorelease];
            row.kind = MGSetRowValue;
            row.title = devTitle;
            row.subtitle = [self subtitleForSession:it];
            row.detail = it.formattedActive.length ? it.formattedActive : nil;
            row.hasIcon = YES;
            row.icon = MGIconDevices;
            row.iconColor = MGSetRGB(0x0A84FF);
            row.disabled = _isTerminating;
            row.onTap = ^{
                if (weakSelf) [weakSelf confirmTerminateSession:captured];
            };
            [otherSec addRow:row];
        }
        [_sections addObject:otherSec];
    }
}

@end
