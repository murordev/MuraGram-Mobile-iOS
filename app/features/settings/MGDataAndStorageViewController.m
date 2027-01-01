#import "MGSettingsKit.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGStorageUsageViewController.h"

static NSString *const kMGDataAutoCellModeKey   = @"mg.data.auto_download.cellular";
static NSString *const kMGDataAutoWifiModeKey   = @"mg.data.auto_download.wifi";
static NSString *const kMGDataAutoplayGifsKey   = @"mg.data.autoplay.gifs";
static NSString *const kMGDataAutoplayVideosKey = @"mg.data.autoplay.videos";
static NSString *const kMGDataSavePhotosKey     = @"mg.data.save_incoming_photos";
static NSString *const kMGDataDownloadBgKey     = @"mg.data.download_in_background";

/* Legacy boolean keys migrated smoothly if the new mode keys are absent */
static NSString *const kMGLegacyAutoCellKey     = @"mg_data_auto_cellular";
static NSString *const kMGLegacyAutoWifiKey     = @"mg_data_auto_wifi";

enum {
    MGAutoDownloadOff            = 0,
    MGAutoDownloadPhotos         = 1,
    MGAutoDownloadPhotosVideos   = 2,
    MGAutoDownloadAll            = 3
};

static const NSInteger kMGDefaultCellularMode = MGAutoDownloadPhotos;
static const NSInteger kMGDefaultWifiMode     = MGAutoDownloadAll;

@interface MGDataAndStorageViewController : MGSetBaseViewController {
    uint64_t _cacheBytes;
    BOOL _cacheLoaded;
    NSInteger _cellularMode;
    NSInteger _wifiMode;
    BOOL _autoplayGifs;
    BOOL _autoplayVideos;
    BOOL _saveIncomingPhotos;
    BOOL _downloadInBackground;
}
@end

@implementation MGDataAndStorageViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGSetLoc(@"Data and Storage", @"Данные и память");
        [self loadPrefs];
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

- (NSInteger)clampAutoDownloadMode:(NSInteger)mode {
    if (mode < MGAutoDownloadOff || mode > MGAutoDownloadAll) {
        return MGAutoDownloadPhotos;
    }
    return mode;
}

- (void)loadPrefs {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];

    id cellObj = [ud objectForKey:kMGDataAutoCellModeKey];
    if (cellObj) {
        _cellularMode = [self clampAutoDownloadMode:[cellObj integerValue]];
    } else {
        id legacyCell = [ud objectForKey:kMGLegacyAutoCellKey];
        if (legacyCell) {
            _cellularMode = [legacyCell boolValue] ? kMGDefaultCellularMode : MGAutoDownloadOff;
        } else {
            _cellularMode = kMGDefaultCellularMode;
        }
    }

    id wifiObj = [ud objectForKey:kMGDataAutoWifiModeKey];
    if (wifiObj) {
        _wifiMode = [self clampAutoDownloadMode:[wifiObj integerValue]];
    } else {
        id legacyWifi = [ud objectForKey:kMGLegacyAutoWifiKey];
        if (legacyWifi) {
            _wifiMode = [legacyWifi boolValue] ? kMGDefaultWifiMode : MGAutoDownloadOff;
        } else {
            _wifiMode = kMGDefaultWifiMode;
        }
    }

    _autoplayGifs         = [self boolForKey:kMGDataAutoplayGifsKey defaultValue:YES];
    _autoplayVideos       = [self boolForKey:kMGDataAutoplayVideosKey defaultValue:YES];
    _saveIncomingPhotos   = [self boolForKey:kMGDataSavePhotosKey defaultValue:NO];
    _downloadInBackground = [self boolForKey:kMGDataDownloadBgKey defaultValue:YES];
}

- (void)saveCellularMode:(NSInteger)mode {
    _cellularMode = [self clampAutoDownloadMode:mode];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:_cellularMode forKey:kMGDataAutoCellModeKey];
    [ud setBool:(_cellularMode != MGAutoDownloadOff) forKey:kMGLegacyAutoCellKey];
    [ud synchronize];
}

- (void)saveWifiMode:(NSInteger)mode {
    _wifiMode = [self clampAutoDownloadMode:mode];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:_wifiMode forKey:kMGDataAutoWifiModeKey];
    [ud setBool:(_wifiMode != MGAutoDownloadOff) forKey:kMGLegacyAutoWifiKey];
    [ud synchronize];
}

- (NSArray *)autoDownloadOptions {
    return [NSArray arrayWithObjects:
            MGSetLoc(@"Off", @"Выключено"),
            MGSetLoc(@"Photos", @"Фото"),
            MGSetLoc(@"Photos & Videos", @"Фото и видео"),
            MGSetLoc(@"All", @"Все"),
            nil];
}

- (NSString *)labelForAutoDownloadMode:(NSInteger)mode {
    NSArray *opts = [self autoDownloadOptions];
    if (mode >= 0 && mode < (NSInteger)opts.count) {
        return [opts objectAtIndex:(NSUInteger)mode];
    }
    return [opts objectAtIndex:0];
}

- (void)refreshStorageSize {
    [[MGSession shared] calculateStorageUsageWithCompletion:^(NSArray *categoryBytes, uint64_t totalBytes) {
        (void)categoryBytes;
        _cacheBytes = totalBytes;
        _cacheLoaded = YES;
        if (self.isViewLoaded) {
            [self reloadList];
        }
    }];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navTitle = MGSetLoc(@"Data and Storage", @"Данные и память");
    [self refreshStorageSize];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshStorageSize];
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Data and Storage", @"Данные и память");
    [super onLanguageChanged];
}

- (void)openStorageUsage {
    MGStorageUsageViewController *vc = [[MGStorageUsageViewController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}

- (void)pickCellularMode {
    __block MGDataAndStorageViewController *weakSelf = self;
    [self showOptionSheetTitle:MGSetLoc(@"Using Cellular", @"Через мобильную сеть")
                       options:[self autoDownloadOptions]
                      selected:_cellularMode
                      onSelect:^(NSInteger index) {
        if (!weakSelf) return;
        [weakSelf saveCellularMode:index];
        [weakSelf reloadList];
    }];
}

- (void)pickWifiMode {
    __block MGDataAndStorageViewController *weakSelf = self;
    [self showOptionSheetTitle:MGSetLoc(@"Using Wi-Fi", @"Через Wi-Fi")
                       options:[self autoDownloadOptions]
                      selected:_wifiMode
                      onSelect:^(NSInteger index) {
        if (!weakSelf) return;
        [weakSelf saveWifiMode:index];
        [weakSelf reloadList];
    }];
}

- (void)confirmResetAutoDownload {
    __block MGDataAndStorageViewController *weakSelf = self;
    [self showConfirmTitle:MGSetLoc(@"Reset Auto-Download Settings", @"Сброс настроек автозагрузки")
                   message:MGSetLoc(@"Are you sure you want to reset your automatic media download settings to default?",
                                    @"Вы уверены, что хотите сбросить настройки автозагрузки медиа по умолчанию?")
               cancelTitle:MGSetLoc(@"Cancel", @"Отмена")
               actionTitle:MGSetLoc(@"Reset", @"Сбросить")
               destructive:YES
                  onAction:^{
        if (!weakSelf) return;
        [weakSelf saveCellularMode:kMGDefaultCellularMode];
        [weakSelf saveWifiMode:kMGDefaultWifiMode];
        [weakSelf reloadList];
        [weakSelf showToast:MGSetLoc(@"Auto-download settings reset", @"Настройки автозагрузки сброшены")];
    }];
}

- (void)rebuildSections {
    [super rebuildSections];
    __block MGDataAndStorageViewController *weakSelf = self;

    /* 1. Usage (DataAndStorageSettingsController.swift: .usage) */
    MGSetSection *usage = [MGSetSection sectionWithHeader:nil footer:nil];
    NSString *cacheDetail = _cacheLoaded ? [MGSession formatByteCount:_cacheBytes]
                                         : MGSetLoc(@"...", @"...");
    [usage addRow:[MGSetRow disclosure:MGSetLoc(@"Storage Usage", @"Использование памяти")
                                detail:cacheDetail
                                  icon:MGIconData
                             iconColor:MGSetRGB(0xFF9F0A)
                                 onTap:^{
        if (weakSelf) [weakSelf openStorageUsage];
    }]];
    [_sections addObject:usage];

    /* 2. Automatic Media Download (.autoDownload) */
    MGSetSection *autoDl = [MGSetSection sectionWithHeader:MGSetLoc(@"Automatic Media Download", @"Автозагрузка медиа")
                                                    footer:nil];
    [autoDl addRow:[MGSetRow disclosure:MGSetLoc(@"Using Cellular", @"Через мобильную сеть")
                                 detail:[self labelForAutoDownloadMode:_cellularMode]
                                   icon:MGIconPhone
                              iconColor:MGSetRGB(0x34C759)
                                  onTap:^{
        if (weakSelf) [weakSelf pickCellularMode];
    }]];
    [autoDl addRow:[MGSetRow disclosure:MGSetLoc(@"Using Wi-Fi", @"Через Wi-Fi")
                                 detail:[self labelForAutoDownloadMode:_wifiMode]
                                   icon:MGIconGlobe
                              iconColor:MGSetRGB(0x0A84FF)
                                  onTap:^{
        if (weakSelf) [weakSelf pickWifiMode];
    }]];

    BOOL canReset = (_cellularMode != kMGDefaultCellularMode || _wifiMode != kMGDefaultWifiMode);
    MGSetRow *resetRow = [MGSetRow action:MGSetLoc(@"Reset Auto-Download Settings", @"Сбросить настройки автозагрузки")
                              destructive:NO
                                    onTap:^{
        if (weakSelf) [weakSelf confirmResetAutoDownload];
    }];
    resetRow.disabled = !canReset;
    [autoDl addRow:resetRow];
    [_sections addObject:autoDl];

    /* 3. Auto-Play Media (.autoPlay) */
    MGSetSection *autoPlay = [MGSetSection sectionWithHeader:MGSetLoc(@"Auto-Play Media", @"Автовоспроизведение медиа")
                                                      footer:nil];
    [autoPlay addRow:[MGSetRow toggle:MGSetLoc(@"GIFs", @"GIF")
                                   on:_autoplayGifs
                             onSwitch:^(BOOL on) {
        if (!weakSelf) return;
        weakSelf->_autoplayGifs = on;
        [weakSelf setBool:on forKey:kMGDataAutoplayGifsKey];
    }]];
    [autoPlay addRow:[MGSetRow toggle:MGSetLoc(@"Videos", @"Видео")
                                   on:_autoplayVideos
                             onSwitch:^(BOOL on) {
        if (!weakSelf) return;
        weakSelf->_autoplayVideos = on;
        [weakSelf setBool:on forKey:kMGDataAutoplayVideosKey];
    }]];
    [_sections addObject:autoPlay];

    /* 4. Other (.other) */
    MGSetSection *other = [MGSetSection sectionWithHeader:MGSetLoc(@"Other", @"Другое")
                                                   footer:MGSetLoc(@"Continue downloading media files while the app is running in the background.",
                                                                   @"Продолжать загрузку медиафайлов, когда приложение работает в фоновом режиме.")];
    [other addRow:[MGSetRow toggle:MGSetLoc(@"Save Incoming Photos", @"Сохранять входящие фото")
                                on:_saveIncomingPhotos
                          onSwitch:^(BOOL on) {
        if (!weakSelf) return;
        weakSelf->_saveIncomingPhotos = on;
        [weakSelf setBool:on forKey:kMGDataSavePhotosKey];
    }]];
    [other addRow:[MGSetRow toggle:MGSetLoc(@"Download in Background", @"Загрузка в фоновом режиме")
                                on:_downloadInBackground
                          onSwitch:^(BOOL on) {
        if (!weakSelf) return;
        weakSelf->_downloadInBackground = on;
        [weakSelf setBool:on forKey:kMGDataDownloadBgKey];
    }]];
    [_sections addObject:other];
}

@end
