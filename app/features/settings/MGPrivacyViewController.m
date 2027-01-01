#import "MGSettingsKit.h"
#import "MGBlockedPeersViewController.h"
#import "MGDevicesViewController.h"
#import "MGPlatform.h"
#import "MGSession.h"

static NSString *MGPrivL(NSString *en, NSString *ru) {
    NSString *code = [MGPlatform preferredLanguageCode];
    return [code hasPrefix:@"ru"] ? ru : en;
}

/* Exact key_kind values from core/client/mg_client.c build_input_privacy_key */
enum {
    MGPrivKeyLastSeen      = 0, /* inputPrivacyKeyStatusTimestamp */
    MGPrivKeyProfilePhoto  = 1, /* inputPrivacyKeyProfilePhoto */
    MGPrivKeyPhoneNumber   = 2, /* inputPrivacyKeyPhoneNumber */
    MGPrivKeyForwards      = 3, /* inputPrivacyKeyForwards */
    MGPrivKeyCalls         = 4, /* inputPrivacyKeyPhoneCall */
    MGPrivKeyChatInvite    = 5, /* inputPrivacyKeyChatInvite */
    MGPrivKeyBio           = 6, /* inputPrivacyKeyAbout */
    MGPrivKeyVoiceMessages = 9  /* inputPrivacyKeyVoiceMessages */
};

static NSString *const kMGPrivRulesKey       = @"mg_privacy_rules_by_key";
static NSString *const kMGPrivArchiveMuteKey = @"mg_privacy_archive_and_mute";
static NSString *const kMGPrivAccountTTLKey  = @"mg_privacy_account_ttl_days";
static NSString *const kMGPrivHistoryTTLKey  = @"mg_privacy_history_ttl_period";

@interface MGPrivacyViewController : MGSetBaseViewController
@end

@interface MGPrivacyViewController () {
    NSMutableDictionary *_rulesByKey;
    NSInteger _blockedCount;
    NSInteger _sessionsCount;
    BOOL _archiveAndMute;
    int32_t _accountTTLDays;
    int32_t _historyTTLPeriod;
    BOOL _sensitiveEnabled;
    BOOL _sensitiveCanChange;
    BOOL _sensitiveLoaded;
}
@end

@implementation MGPrivacyViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGPrivL(@"Privacy", @"Конфиденциальность");
        [self loadLocalPrefs];
    }
    return self;
}

- (void)dealloc {
    [_rulesByKey release];
    [super dealloc];
}

- (void)loadLocalPrefs {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSDictionary *saved = [ud dictionaryForKey:kMGPrivRulesKey];
    [_rulesByKey release];
    _rulesByKey = saved ? [[NSMutableDictionary alloc] initWithDictionary:saved] : [[NSMutableDictionary alloc] init];

    _archiveAndMute = [ud boolForKey:kMGPrivArchiveMuteKey];

    id acctObj = [ud objectForKey:kMGPrivAccountTTLKey];
    _accountTTLDays = acctObj ? (int32_t)[acctObj intValue] : 180;
    if (_accountTTLDays <= 0) _accountTTLDays = 180;

    id histObj = [ud objectForKey:kMGPrivHistoryTTLKey];
    _historyTTLPeriod = histObj ? (int32_t)[histObj intValue] : 0;
    if (_historyTTLPeriod < 0) _historyTTLPeriod = 0;

    _sessionsCount = (NSInteger)[[MGSession shared] cachedAuthorizations].count;
}

- (void)saveRules {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setObject:_rulesByKey forKey:kMGPrivRulesKey];
    [ud synchronize];
}

- (NSInteger)ruleForKey:(NSInteger)keyKind {
    NSString *k = [NSString stringWithFormat:@"%ld", (long)keyKind];
    NSNumber *n = [_rulesByKey objectForKey:k];
    if (!n) return 0;
    NSInteger v = [n integerValue];
    return (v >= 0 && v <= 2) ? v : 0;
}

- (void)setLocalRule:(NSInteger)ruleKind forKey:(NSInteger)keyKind {
    NSString *k = [NSString stringWithFormat:@"%ld", (long)keyKind];
    [_rulesByKey setObject:[NSNumber numberWithInteger:ruleKind] forKey:k];
    [self saveRules];
}

- (NSString *)ruleDisplayText:(NSInteger)ruleKind {
    switch (ruleKind) {
        case 1:  return MGPrivL(@"My Contacts", @"Мои контакты");
        case 2:  return MGPrivL(@"Nobody", @"Никто");
        default: return MGPrivL(@"Everybody", @"Все");
    }
}

- (NSString *)historyTTLDisplayText {
    if (_historyTTLPeriod <= 0) return MGPrivL(@"Off", @"Выкл.");
    if (_historyTTLPeriod <= 86400) return MGPrivL(@"1 day", @"1 день");
    if (_historyTTLPeriod <= 604800) return MGPrivL(@"1 week", @"1 неделя");
    return MGPrivL(@"1 month", @"1 месяц");
}

- (NSInteger)historyTTLSelectedIndex {
    if (_historyTTLPeriod <= 0) return 0;
    if (_historyTTLPeriod <= 86400) return 1;
    if (_historyTTLPeriod <= 604800) return 2;
    return 3;
}

- (NSString *)accountTTLDisplayText {
    if (_accountTTLDays <= 45) return MGPrivL(@"1 month", @"1 месяц");
    if (_accountTTLDays <= 120) return MGPrivL(@"3 months", @"3 месяца");
    if (_accountTTLDays <= 240) return MGPrivL(@"6 months", @"6 месяцев");
    return MGPrivL(@"12 months", @"12 месяцев");
}

- (NSInteger)accountTTLSelectedIndex {
    if (_accountTTLDays <= 45) return 0;
    if (_accountTTLDays <= 120) return 1;
    if (_accountTTLDays <= 240) return 2;
    return 3;
}

- (void)viewDidLoad {
    self.navTitle = MGPrivL(@"Privacy", @"Конфиденциальность");
    [super viewDidLoad];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self syncFromServer];
}

- (void)onLanguageChanged {
    self.navTitle = MGPrivL(@"Privacy", @"Конфиденциальность");
    [super onLanguageChanged];
}

- (void)syncFromServer {
    MGSession *sess = [MGSession shared];
    __block MGPrivacyViewController *weakSelf = self;

    [sess loadBlockedPeersWithCompletion:^(NSArray *peers, NSString *error) {
        if (!error && peers) {
            _blockedCount = (NSInteger)peers.count;
            [self reloadList];
        }
    }];

    [sess loadAuthorizationsWithCompletion:^(NSArray *sessions, NSString *error) {
        if (!error && sessions) {
            _sessionsCount = (NSInteger)sessions.count;
            [self reloadList];
        }
    }];

    [sess loadGlobalPrivacyWithCompletion:^(BOOL archiveAndMute, int32_t accountTTLDays, int32_t historyTTLPeriod, NSString *error) {
        if (!error) {
            _archiveAndMute = archiveAndMute;
            [[NSUserDefaults standardUserDefaults] setBool:archiveAndMute forKey:kMGPrivArchiveMuteKey];

            if (accountTTLDays > 0) {
                _accountTTLDays = accountTTLDays;
                [[NSUserDefaults standardUserDefaults] setInteger:accountTTLDays forKey:kMGPrivAccountTTLKey];
            }
            if (historyTTLPeriod >= 0) {
                _historyTTLPeriod = historyTTLPeriod;
                [[NSUserDefaults standardUserDefaults] setInteger:historyTTLPeriod forKey:kMGPrivHistoryTTLKey];
            }
            [[NSUserDefaults standardUserDefaults] synchronize];
            [self reloadList];
        }
    }];

    [sess loadContentSettingsWithCompletion:^(BOOL sensitiveEnabled, BOOL canChange, NSString *error) {
        if (!weakSelf) return;
        MGPrivacyViewController *strongSelf = weakSelf;
        if (!error) {
            strongSelf->_sensitiveEnabled = sensitiveEnabled;
            strongSelf->_sensitiveCanChange = canChange;
            strongSelf->_sensitiveLoaded = YES;
            [strongSelf reloadList];
        }
    }];

    NSInteger keys[] = {
        MGPrivKeyPhoneNumber,
        MGPrivKeyLastSeen,
        MGPrivKeyProfilePhoto,
        MGPrivKeyBio,
        MGPrivKeyForwards,
        MGPrivKeyCalls,
        MGPrivKeyVoiceMessages,
        MGPrivKeyChatInvite
    };
    size_t count = sizeof(keys) / sizeof(keys[0]);
    for (size_t i = 0; i < count; ++i) {
        NSInteger k = keys[i];
        [sess loadPrivacyRuleForKey:k completion:^(NSInteger ruleKind, NSString *error) {
            if (!error && ruleKind >= 0 && ruleKind <= 2) {
                [self setLocalRule:ruleKind forKey:k];
                [self reloadList];
            }
        }];
    }
}

- (void)promptPrivacyRuleForKey:(NSInteger)keyKind title:(NSString *)title {
    NSArray *opts = [NSArray arrayWithObjects:
                     MGPrivL(@"Everybody", @"Все"),
                     MGPrivL(@"My Contacts", @"Мои контакты"),
                     MGPrivL(@"Nobody", @"Никто"),
                     nil];
    NSInteger current = [self ruleForKey:keyKind];
    __block MGPrivacyViewController *weakSelf = self;
    [self showOptionSheetTitle:title
                       options:opts
                      selected:current
                      onSelect:^(NSInteger index) {
                          if (!weakSelf || index < 0 || index > 2) return;
                          MGPrivacyViewController *strongSelf = weakSelf;
                          [strongSelf setLocalRule:index forKey:keyKind];
                          [strongSelf reloadList];
                          [[MGSession shared] setPrivacyRuleForKey:keyKind ruleKind:index completion:^(NSString *error) {
                              if (error) {
                                  [strongSelf showError:error title:title];
                                  [strongSelf syncFromServer];
                              }
                          }];
                      }];
}

- (void)promptAutoDelete {
    NSArray *opts = [NSArray arrayWithObjects:
                     MGPrivL(@"Off", @"Выкл."),
                     MGPrivL(@"1 day", @"1 день"),
                     MGPrivL(@"1 week", @"1 неделя"),
                     MGPrivL(@"1 month", @"1 месяц"),
                     nil];
    static const int32_t periods[] = { 0, 86400, 604800, 2678400 };
    __block MGPrivacyViewController *weakSelf = self;
    [self showOptionSheetTitle:MGPrivL(@"Auto-Delete Messages", @"Автоудаление сообщений")
                       options:opts
                      selected:[self historyTTLSelectedIndex]
                      onSelect:^(NSInteger index) {
                          if (!weakSelf || index < 0 || index > 3) return;
                          MGPrivacyViewController *strongSelf = weakSelf;
                          int32_t period = periods[index];
                          strongSelf->_historyTTLPeriod = period;
                          NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
                          [ud setInteger:period forKey:kMGPrivHistoryTTLKey];
                          [ud synchronize];
                          [strongSelf reloadList];
                          [[MGSession shared] setDefaultHistoryTTL:period completion:^(NSString *error) {
                              if (error) {
                                  [strongSelf showError:error title:MGPrivL(@"Auto-Delete", @"Автоудаление")];
                                  [strongSelf syncFromServer];
                              }
                          }];
                      }];
}

- (void)promptAccountTTL {
    NSArray *opts = [NSArray arrayWithObjects:
                     MGPrivL(@"1 month", @"1 месяц"),
                     MGPrivL(@"3 months", @"3 месяца"),
                     MGPrivL(@"6 months", @"6 месяцев"),
                     MGPrivL(@"12 months", @"12 месяцев"),
                     nil];
    static const int32_t daysVals[] = { 30, 90, 180, 365 };
    __block MGPrivacyViewController *weakSelf = self;
    [self showOptionSheetTitle:MGPrivL(@"If Away For", @"Если я не захожу")
                       options:opts
                      selected:[self accountTTLSelectedIndex]
                      onSelect:^(NSInteger index) {
                          if (!weakSelf || index < 0 || index > 3) return;
                          MGPrivacyViewController *strongSelf = weakSelf;
                          int32_t days = daysVals[index];
                          strongSelf->_accountTTLDays = days;
                          NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
                          [ud setInteger:days forKey:kMGPrivAccountTTLKey];
                          [ud synchronize];
                          [strongSelf reloadList];
                          [[MGSession shared] setAccountTTL:days completion:^(NSString *error) {
                              if (error) {
                                  [strongSelf showError:error title:MGPrivL(@"Delete My Account", @"Удаление аккаунта")];
                                  [strongSelf syncFromServer];
                              }
                          }];
                      }];
}

- (MGSetRow *)privacyRow:(NSString *)title keyKind:(NSInteger)keyKind {
    __block MGPrivacyViewController *weakSelf = self;
    NSString *val = [self ruleDisplayText:[self ruleForKey:keyKind]];
    return [MGSetRow disclosure:title
                         detail:val
                          onTap:^{
                              [weakSelf promptPrivacyRuleForKey:keyKind title:title];
                          }];
}

- (void)rebuildSections {
    [super rebuildSections];
    __block MGPrivacyViewController *weakSelf = self;

    /* Section 1: General */
    MGSetSection *sGeneral = [MGSetSection sectionWithHeader:nil footer:nil];
    NSString *blkDetail = (_blockedCount > 0) ? [NSString stringWithFormat:@"%ld", (long)_blockedCount] : MGPrivL(@"None", @"Нет");
    [sGeneral addRow:[MGSetRow disclosure:MGPrivL(@"Blocked Users", @"Заблокированные")
                                   detail:blkDetail
                                     icon:MGIconPrivacy
                                iconColor:MGSetRGB(0xFF453A)
                                    onTap:^{
                                        MGBlockedPeersViewController *vc = [[MGBlockedPeersViewController alloc] init];
                                        [weakSelf.navigationController pushViewController:vc animated:YES];
                                        [vc release];
                                    }]];

    NSString *sessDetail = (_sessionsCount > 0) ? [NSString stringWithFormat:@"%ld", (long)_sessionsCount] : nil;
    [sGeneral addRow:[MGSetRow disclosure:MGPrivL(@"Active Sessions", @"Активные сеансы")
                                   detail:sessDetail
                                     icon:MGIconDevices
                                iconColor:MGSetRGB(0xFF9F0A)
                                    onTap:^{
                                        MGDevicesViewController *vc = [[MGDevicesViewController alloc] init];
                                        [weakSelf.navigationController pushViewController:vc animated:YES];
                                        [vc release];
                                    }]];

    [sGeneral addRow:[MGSetRow disclosure:MGPrivL(@"Auto-Delete Messages", @"Автоудаление сообщений")
                                   detail:[self historyTTLDisplayText]
                                     icon:MGIconClockFrame
                                iconColor:MGSetRGB(0x0088FF)
                                    onTap:^{
                                        [weakSelf promptAutoDelete];
                                    }]];
    [_sections addObject:sGeneral];

    /* Section 2: Privacy */
    MGSetSection *sPrivacy = [MGSetSection sectionWithHeader:MGPrivL(@"Privacy", @"Конфиденциальность")
                                                      footer:MGPrivL(@"Change who can see your personal information and reach you on Telegram.",
                                                                     @"Управляйте тем, кто может видеть ваши данные и связываться с вами.")];
    [sPrivacy addRow:[self privacyRow:MGPrivL(@"Phone Number", @"Номер телефона") keyKind:MGPrivKeyPhoneNumber]];
    [sPrivacy addRow:[self privacyRow:MGPrivL(@"Last Seen", @"Последняя активность") keyKind:MGPrivKeyLastSeen]];
    [sPrivacy addRow:[self privacyRow:MGPrivL(@"Profile Photos", @"Фотографии профиля") keyKind:MGPrivKeyProfilePhoto]];
    [sPrivacy addRow:[self privacyRow:MGPrivL(@"Bio", @"О себе") keyKind:MGPrivKeyBio]];
    [sPrivacy addRow:[self privacyRow:MGPrivL(@"Forwards", @"Пересылка сообщений") keyKind:MGPrivKeyForwards]];
    [sPrivacy addRow:[self privacyRow:MGPrivL(@"Calls", @"Звонки") keyKind:MGPrivKeyCalls]];
    [sPrivacy addRow:[self privacyRow:MGPrivL(@"Voice Messages", @"Голосовые сообщения") keyKind:MGPrivKeyVoiceMessages]];
    [sPrivacy addRow:[self privacyRow:MGPrivL(@"Groups & Channels", @"Группы и каналы") keyKind:MGPrivKeyChatInvite]];
    [_sections addObject:sPrivacy];

    /* Section 3: New Chats from Unknown Users */
    MGSetSection *sArchive = [MGSetSection sectionWithHeader:MGPrivL(@"New Chats from Unknown Users", @"Новые чаты от незнакомцев")
                                                      footer:MGPrivL(@"Automatically archive and mute new chats from non-contacts.",
                                                                     @"Автоматически архивировать и отключать уведомления для новых чатов не из контактов.")];
    [sArchive addRow:[MGSetRow toggle:MGPrivL(@"Archive and Mute", @"Архивировать и без звука")
                                   on:_archiveAndMute
                             onSwitch:^(BOOL on) {
                                 MGPrivacyViewController *strongSelf = weakSelf;
                                 strongSelf->_archiveAndMute = on;
                                 NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
                                 [ud setBool:on forKey:kMGPrivArchiveMuteKey];
                                 [ud synchronize];
                                 [[MGSession shared] setGlobalPrivacyArchiveAndMute:on completion:^(NSString *error) {
                                     if (error) {
                                         [strongSelf showError:error title:MGPrivL(@"Privacy", @"Конфиденциальность")];
                                         [strongSelf syncFromServer];
                                     }
                                 }];
                             }]];
    [_sections addObject:sArchive];

    /* Section 4: Sensitive Content */
    NSString *sensitiveFooter = (_sensitiveLoaded && !_sensitiveCanChange)
        ? MGPrivL(@"Changing sensitive content filtering is restricted by your account or region settings.",
                  @"Изменение фильтрации деликатного контента ограничено настройками аккаунта или региона.")
        : MGPrivL(@"Display media in public channels that may contain sensitive content.",
                  @"Показывать медиа в публичных каналах, которые могут содержать деликатный контент.");
    MGSetSection *sSensitive = [MGSetSection sectionWithHeader:MGPrivL(@"Sensitive Content", @"Деликатный контент")
                                                        footer:sensitiveFooter];
    MGSetRow *sensitiveRow = [MGSetRow toggle:MGPrivL(@"Disable Filtering", @"Отключить фильтрацию")
                                           on:_sensitiveEnabled
                                     onSwitch:^(BOOL on) {
                                         if (!weakSelf) return;
                                         MGPrivacyViewController *strongSelf = weakSelf;
                                         strongSelf->_sensitiveEnabled = on;
                                         [[MGSession shared] setSensitiveContentEnabled:on completion:^(NSString *error) {
                                             if (!weakSelf) return;
                                             MGPrivacyViewController *ss = weakSelf;
                                             if (error) {
                                                 ss->_sensitiveEnabled = !on;
                                                 [ss reloadList];
                                                 [ss showError:error title:MGPrivL(@"Sensitive Content", @"Деликатный контент")];
                                             }
                                         }];
                                     }];
    sensitiveRow.disabled = (!_sensitiveLoaded || !_sensitiveCanChange);
    [sSensitive addRow:sensitiveRow];
    [_sections addObject:sSensitive];

    /* Section 5: Delete My Account */
    MGSetSection *sDelete = [MGSetSection sectionWithHeader:MGPrivL(@"Delete My Account", @"Удалить мой аккаунт")
                                                     footer:MGPrivL(@"If you do not come online at least once within this period, your account will be deleted along with all messages and contacts.",
                                                                    @"Если вы не зайдёте в Telegram хотя бы один раз за этот период, ваш аккаунт будет удалён вместе со всеми сообщениями и контактами.")];
    [sDelete addRow:[MGSetRow disclosure:MGPrivL(@"If Away For", @"Если я не захожу")
                                  detail:[self accountTTLDisplayText]
                                   onTap:^{
                                       [weakSelf promptAccountTTL];
                                   }]];
    [_sections addObject:sDelete];
}

@end
