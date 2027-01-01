#import "MGSettingsKit.h"
#import "MGPlatform.h"
#import "MGSession.h"

static NSString *MGNotifL(NSString *en, NSString *ru) {
    NSString *code = [MGPlatform preferredLanguageCode];
    return [code hasPrefix:@"ru"] ? ru : en;
}

static NSString *const kMGNotifPrivateKey       = @"mg_notif_private_enabled";
static NSString *const kMGNotifGroupsKey        = @"mg_notif_groups_enabled";
static NSString *const kMGNotifChannelsKey      = @"mg_notif_channels_enabled";
static NSString *const kMGNotifInAppSoundsKey   = @"mg_notif_inapp_sounds";
static NSString *const kMGNotifInAppVibrateKey  = @"mg_notif_inapp_vibrate";
static NSString *const kMGNotifInAppPreviewKey  = @"mg_notif_inapp_preview";
static NSString *const kMGNotifContactJoinedKey = @"mg_notif_contact_joined";

@interface MGNotificationsViewController : MGSetBaseViewController
@end

@interface MGNotificationsViewController () {
    BOOL _privateEnabled;
    BOOL _groupsEnabled;
    BOOL _channelsEnabled;

    BOOL _inAppSounds;
    BOOL _inAppVibrate;
    BOOL _inAppPreview;

    BOOL _contactJoined;
}
@end

@implementation MGNotificationsViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGNotifL(@"Notifications", @"Уведомления и звуки");
        [self loadLocalPrefs];
    }
    return self;
}

- (BOOL)boolForKey:(NSString *)key defaultValue:(BOOL)defVal {
    id obj = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    return obj ? [obj boolValue] : defVal;
}

- (void)setBool:(BOOL)val forKey:(NSString *)key {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setBool:val forKey:key];
    [ud synchronize];
}

- (void)loadLocalPrefs {
    _privateEnabled  = [self boolForKey:kMGNotifPrivateKey defaultValue:YES];
    _groupsEnabled   = [self boolForKey:kMGNotifGroupsKey defaultValue:YES];
    _channelsEnabled = [self boolForKey:kMGNotifChannelsKey defaultValue:YES];
    _inAppSounds     = [self boolForKey:kMGNotifInAppSoundsKey defaultValue:YES];
    _inAppVibrate    = [self boolForKey:kMGNotifInAppVibrateKey defaultValue:YES];
    _inAppPreview    = [self boolForKey:kMGNotifInAppPreviewKey defaultValue:YES];
    _contactJoined   = [self boolForKey:kMGNotifContactJoinedKey defaultValue:YES];
}

- (void)viewDidLoad {
    self.navTitle = MGNotifL(@"Notifications", @"Уведомления и звуки");
    [super viewDidLoad];
    [self syncFromServer];
}

- (void)onLanguageChanged {
    self.navTitle = MGNotifL(@"Notifications", @"Уведомления и звуки");
    [super onLanguageChanged];
}

- (void)syncFromServer {
    [[MGSession shared] loadNotifySettingsWithCompletion:^(NSDictionary *settings, NSString *error) {
        if (error || !settings) return;

        NSNumber *uMuted = [settings objectForKey:@"usersMuted"];
        NSNumber *cMuted = [settings objectForKey:@"chatsMuted"];
        NSNumber *bMuted = [settings objectForKey:@"broadcastsMuted"];
        NSNumber *signUp = [settings objectForKey:@"contactSignUp"];

        if (uMuted) {
            _privateEnabled = ![uMuted boolValue];
            [self setBool:_privateEnabled forKey:kMGNotifPrivateKey];
        }
        if (cMuted) {
            _groupsEnabled = ![cMuted boolValue];
            [self setBool:_groupsEnabled forKey:kMGNotifGroupsKey];
        }
        if (bMuted) {
            _channelsEnabled = ![bMuted boolValue];
            [self setBool:_channelsEnabled forKey:kMGNotifChannelsKey];
        }
        if (signUp) {
            _contactJoined = [signUp boolValue];
            [self setBool:_contactJoined forKey:kMGNotifContactJoinedKey];
        }
        [self reloadList];
    }];
}

- (void)updateCategory:(NSInteger)category enabled:(BOOL)enabled defaultsKey:(NSString *)key {
    [self setBool:enabled forKey:key];
    [[MGSession shared] updateNotifySettingsForCategory:category muted:!enabled completion:^(NSString *error) {
        if (error) {
            [self showError:error title:MGNotifL(@"Notifications", @"Уведомления")];
            [self syncFromServer];
        }
    }];
}

- (void)resetAllNotifications {
    [[MGSession shared] resetNotifySettingsWithCompletion:^(NSString *error) {
        if (error) {
            [self showError:error title:MGNotifL(@"Reset Failed", @"Ошибка сброса")];
            return;
        }
        _privateEnabled  = YES;
        _groupsEnabled   = YES;
        _channelsEnabled = YES;
        _inAppSounds     = YES;
        _inAppVibrate    = YES;
        _inAppPreview    = YES;
        _contactJoined   = YES;

        [self setBool:YES forKey:kMGNotifPrivateKey];
        [self setBool:YES forKey:kMGNotifGroupsKey];
        [self setBool:YES forKey:kMGNotifChannelsKey];
        [self setBool:YES forKey:kMGNotifInAppSoundsKey];
        [self setBool:YES forKey:kMGNotifInAppVibrateKey];
        [self setBool:YES forKey:kMGNotifInAppPreviewKey];
        [self setBool:YES forKey:kMGNotifContactJoinedKey];

        [self reloadList];
        [self showToast:MGNotifL(@"Notifications reset", @"Уведомления сброшены")];
    }];
}

- (void)rebuildSections {
    [super rebuildSections];
    __block MGNotificationsViewController *weakSelf = self;

    /* Section 1: Message Notifications (live Telegram RPC: 0=users, 1=chats, 2=broadcasts) */
    MGSetSection *sMsg = [MGSetSection sectionWithHeader:MGNotifL(@"Message Notifications", @"Уведомления о сообщениях")
                                                  footer:nil];
    [sMsg addRow:[MGSetRow toggle:MGNotifL(@"Private Chats", @"Личные чаты")
                               on:_privateEnabled
                         onSwitch:^(BOOL on) {
                             weakSelf->_privateEnabled = on;
                             [weakSelf updateCategory:0 enabled:on defaultsKey:kMGNotifPrivateKey];
                         }]];
    [sMsg addRow:[MGSetRow toggle:MGNotifL(@"Groups", @"Группы")
                               on:_groupsEnabled
                         onSwitch:^(BOOL on) {
                             weakSelf->_groupsEnabled = on;
                             [weakSelf updateCategory:1 enabled:on defaultsKey:kMGNotifGroupsKey];
                         }]];
    [sMsg addRow:[MGSetRow toggle:MGNotifL(@"Channels", @"Каналы")
                               on:_channelsEnabled
                         onSwitch:^(BOOL on) {
                             weakSelf->_channelsEnabled = on;
                             [weakSelf updateCategory:2 enabled:on defaultsKey:kMGNotifChannelsKey];
                         }]];
    [_sections addObject:sMsg];

    /* Section 2: In-App Notifications */
    MGSetSection *sInApp = [MGSetSection sectionWithHeader:MGNotifL(@"In-App Notifications", @"Уведомления в приложении")
                                                    footer:nil];
    [sInApp addRow:[MGSetRow toggle:MGNotifL(@"In-App Sounds", @"Звуки в приложении")
                                 on:_inAppSounds
                           onSwitch:^(BOOL on) {
                               weakSelf->_inAppSounds = on;
                               [weakSelf setBool:on forKey:kMGNotifInAppSoundsKey];
                           }]];
    [sInApp addRow:[MGSetRow toggle:MGNotifL(@"In-App Vibrate", @"Вибрация в приложении")
                                 on:_inAppVibrate
                           onSwitch:^(BOOL on) {
                               weakSelf->_inAppVibrate = on;
                               [weakSelf setBool:on forKey:kMGNotifInAppVibrateKey];
                           }]];
    [sInApp addRow:[MGSetRow toggle:MGNotifL(@"In-App Preview", @"Показ текста в приложении")
                                 on:_inAppPreview
                           onSwitch:^(BOOL on) {
                               weakSelf->_inAppPreview = on;
                               [weakSelf setBool:on forKey:kMGNotifInAppPreviewKey];
                           }]];
    [_sections addObject:sInApp];

    /* Section 3: Events */
    MGSetSection *sEvents = [MGSetSection sectionWithHeader:MGNotifL(@"Events", @"События")
                                                     footer:nil];
    [sEvents addRow:[MGSetRow toggle:MGNotifL(@"Contact Joined Telegram", @"Контакт присоединился к Telegram")
                                  on:_contactJoined
                            onSwitch:^(BOOL on) {
                                MGNotificationsViewController *strongSelf = weakSelf;
                                strongSelf->_contactJoined = on;
                                [strongSelf setBool:on forKey:kMGNotifContactJoinedKey];
                                [[MGSession shared] setContactSignUpNotification:on completion:^(NSString *error) {
                                    if (error) {
                                        [strongSelf showError:error title:MGNotifL(@"Notifications", @"Уведомления")];
                                        [strongSelf syncFromServer];
                                    }
                                }];
                            }]];
    [_sections addObject:sEvents];

    /* Section 4: Actions */
    MGSetSection *sReset = [MGSetSection sectionWithHeader:nil
                                                    footer:MGNotifL(@"Undo all custom notification settings for all your chats, groups and channels.",
                                                                    @"Отменить все индивидуальные настройки уведомлений для всех чатов, групп и каналов.")];
    [sReset addRow:[MGSetRow action:MGNotifL(@"Reset All Notifications", @"Сбросить все уведомления")
                        destructive:YES
                              onTap:^{
                                  [weakSelf showConfirmTitle:MGNotifL(@"Reset Notifications", @"Сброс уведомлений")
                                                     message:MGNotifL(@"Reset all notification settings to defaults?",
                                                                      @"Сбросить все настройки уведомлений к значениям по умолчанию?")
                                                 cancelTitle:MGNotifL(@"Cancel", @"Отмена")
                                                 actionTitle:MGNotifL(@"Reset", @"Сбросить")
                                                 destructive:YES
                                                    onAction:^{
                                                        [weakSelf resetAllNotifications];
                                                    }];
                              }]];
    [_sections addObject:sReset];
}

@end
