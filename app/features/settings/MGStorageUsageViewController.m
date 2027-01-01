#import "MGSettingsKit.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import <QuartzCore/QuartzCore.h>

static NSString *const kMGStorageKeepMediaKey = @"mg.storage.keep_media";

enum {
    MGKeepMedia3Days   = 0,
    MGKeepMedia1Week   = 1,
    MGKeepMedia1Month  = 2,
    MGKeepMediaForever = 3
};

@interface MGStorageBarView : UIView {
    NSArray *_shares;
    NSArray *_colors;
}
- (void)setShares:(NSArray *)shares colors:(NSArray *)colors;
@end

@implementation MGStorageBarView

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.10f];
        self.layer.cornerRadius = 6.0f;
        self.layer.masksToBounds = YES;
    }
    return self;
}

- (void)dealloc {
    [_shares release];
    [_colors release];
    [super dealloc];
}

- (void)setShares:(NSArray *)shares colors:(NSArray *)colors {
    [_shares release];
    _shares = [shares copy];
    [_colors release];
    _colors = [colors copy];
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    (void)rect;
    if (!_shares.count) return;
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat x = 0.0f;
    for (NSUInteger i = 0; i < _shares.count; ++i) {
        float f = [[_shares objectAtIndex:i] floatValue];
        if (f <= 0.001f) continue;
        CGFloat segW = floorf(w * f);
        if (segW < 2.0f) segW = 2.0f;
        if (i == _shares.count - 1 || x + segW > w) segW = w - x;
        if (segW <= 0.0f) break;
        UIColor *c = (i < _colors.count) ? [_colors objectAtIndex:i] : [UIColor lightGrayColor];
        [c setFill];
        UIRectFill(CGRectMake(x, 0.0f, segW, h));
        x += segW;
    }
}

@end

@interface MGStorageUsageViewController : MGSetBaseViewController {
    NSArray *_categorySizes;
    uint64_t _totalBytes;
    NSInteger _keepMediaMode;
    BOOL _isCalculating;
    BOOL _isClearing;
}
@end

@implementation MGStorageUsageViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGSetLoc(@"Storage Usage", @"Использование памяти");
        [self loadKeepMediaPref];
    }
    return self;
}

- (void)dealloc {
    [_categorySizes release];
    [super dealloc];
}

- (void)loadKeepMediaPref {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    id val = [ud objectForKey:kMGStorageKeepMediaKey];
    if (val) {
        NSInteger m = [val integerValue];
        if (m < MGKeepMedia3Days || m > MGKeepMediaForever) m = MGKeepMediaForever;
        _keepMediaMode = m;
    } else {
        NSUInteger legacy = [[MGSession shared] keepMediaOption];
        /* legacy: 0 = 1 Week, 1 = 1 Month, 2 = Forever */
        if (legacy == 0) _keepMediaMode = MGKeepMedia1Week;
        else if (legacy == 1) _keepMediaMode = MGKeepMedia1Month;
        else _keepMediaMode = MGKeepMediaForever;
    }
}

- (void)pruneOlderThanDays:(NSInteger)days {
    NSString *cachesDir = [MGPlatform cachesDirectory];
    if (!cachesDir.length || days <= 0) return;
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-(NSTimeInterval)days * 86400.0];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray *subpaths = [fm subpathsOfDirectoryAtPath:cachesDir error:NULL];
        for (NSString *rel in subpaths) {
            NSString *full = [cachesDir stringByAppendingPathComponent:rel];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:full isDirectory:&isDir] || isDir) continue;
            NSDictionary *attrs = [fm attributesOfItemAtPath:full error:NULL];
            NSDate *mod = [attrs objectForKey:NSFileModificationDate];
            if (mod && [mod compare:cutoff] == NSOrderedAscending) {
                [fm removeItemAtPath:full error:NULL];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.isViewLoaded && !_isClearing) {
                [self refreshUsage];
            }
        });
    });
}

- (void)saveKeepMediaMode:(NSInteger)mode {
    if (mode < MGKeepMedia3Days || mode > MGKeepMediaForever) return;
    _keepMediaMode = mode;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:mode forKey:kMGStorageKeepMediaKey];
    [ud synchronize];

    /* Mirror to MGSession policy (0 = 1 Week, 1 = 1 Month, 2 = Forever) */
    if (mode == MGKeepMedia3Days) {
        [[MGSession shared] setKeepMediaOption:0];
        [self pruneOlderThanDays:3];
    } else if (mode == MGKeepMedia1Week) {
        [[MGSession shared] setKeepMediaOption:0];
    } else if (mode == MGKeepMedia1Month) {
        [[MGSession shared] setKeepMediaOption:1];
    } else {
        [[MGSession shared] setKeepMediaOption:2];
    }
}

- (NSArray *)keepMediaOptions {
    return [NSArray arrayWithObjects:
            MGSetLoc(@"3 Days", @"3 дня"),
            MGSetLoc(@"1 Week", @"1 неделя"),
            MGSetLoc(@"1 Month", @"1 месяц"),
            MGSetLoc(@"Forever", @"Всегда"),
            nil];
}

- (NSString *)labelForKeepMediaMode:(NSInteger)mode {
    NSArray *opts = [self keepMediaOptions];
    if (mode >= 0 && mode < (NSInteger)opts.count) {
        return [opts objectAtIndex:(NSUInteger)mode];
    }
    return [opts lastObject];
}

- (NSArray *)categoryColors {
    return [NSArray arrayWithObjects:
            MGSetRGB(0x0A84FF), /* Photos */
            MGSetRGB(0xFF9F0A), /* Videos */
            MGSetRGB(0xFF453A), /* Audio / Voice */
            MGSetRGB(0x34C759), /* Stickers */
            MGSetRGB(0xAF52DE), /* Documents */
            MGSetRGB(0x8E8E93), /* Other */
            nil];
}

- (NSArray *)categoryTitles {
    return [NSArray arrayWithObjects:
            MGSetLoc(@"Photos", @"Фотографии"),
            MGSetLoc(@"Videos", @"Видео"),
            MGSetLoc(@"Voice & Audio", @"Голосовые и аудио"),
            MGSetLoc(@"Stickers", @"Стикеры"),
            MGSetLoc(@"Documents", @"Документы"),
            MGSetLoc(@"Other", @"Другое"),
            nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navTitle = MGSetLoc(@"Storage Usage", @"Использование памяти");
    [self refreshUsage];
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Storage Usage", @"Использование памяти");
    [super onLanguageChanged];
}

- (void)refreshUsage {
    _isCalculating = YES;
    [self reloadList];
    [[MGSession shared] calculateStorageUsageWithCompletion:^(NSArray *categoryBytes, uint64_t totalBytes) {
        _isCalculating = NO;
        [_categorySizes release];
        _categorySizes = [categoryBytes retain];
        _totalBytes = totalBytes;
        if (self.isViewLoaded) {
            [self reloadList];
        }
    }];
}

- (uint64_t)bytesForCategory:(NSUInteger)idx {
    if (idx < _categorySizes.count) {
        return [[_categorySizes objectAtIndex:idx] unsignedLongLongValue];
    }
    return 0ULL;
}

- (void)pickKeepMedia {
    __block MGStorageUsageViewController *weakSelf = self;
    [self showOptionSheetTitle:MGSetLoc(@"Keep Media", @"Хранить медиа")
                       options:[self keepMediaOptions]
                      selected:_keepMediaMode
                      onSelect:^(NSInteger index) {
        if (!weakSelf) return;
        [weakSelf saveKeepMediaMode:index];
        [weakSelf reloadList];
    }];
}

- (void)confirmClearAll {
    if (_isClearing || _isCalculating || _totalBytes == 0ULL) return;
    NSString *sizeStr = [MGSession formatByteCount:_totalBytes];
    NSString *msg = MGSetIsRu()
        ? [NSString stringWithFormat:@"Очистить весь кеш (%@)? Медиафайлы останутся в облаке Telegram и их можно будет загрузить снова.", sizeStr]
        : [NSString stringWithFormat:@"Clear all cached media (%@)? Files remain in the Telegram cloud and can be re-downloaded anytime.", sizeStr];
    NSString *act = MGSetIsRu()
        ? [NSString stringWithFormat:@"Очистить (%@)", sizeStr]
        : [NSString stringWithFormat:@"Clear (%@)", sizeStr];
    __block MGStorageUsageViewController *weakSelf = self;
    [self showConfirmTitle:MGSetLoc(@"Clear Cache", @"Очистить кеш")
                   message:msg
               cancelTitle:MGSetLoc(@"Cancel", @"Отмена")
               actionTitle:act
               destructive:YES
                  onAction:^{
        if (weakSelf) {
            [weakSelf performClearCategories:[NSArray arrayWithObjects:
                                              [NSNumber numberWithInt:MGStorageCategoryPhotos],
                                              [NSNumber numberWithInt:MGStorageCategoryVideos],
                                              [NSNumber numberWithInt:MGStorageCategoryAudio],
                                              [NSNumber numberWithInt:MGStorageCategoryStickers],
                                              [NSNumber numberWithInt:MGStorageCategoryFiles],
                                              [NSNumber numberWithInt:MGStorageCategoryOther],
                                              nil]];
        }
    }];
}

- (void)confirmClearCategory:(NSInteger)catIndex title:(NSString *)title bytes:(uint64_t)bytes {
    if (_isClearing || _isCalculating || bytes == 0ULL) return;
    NSString *sizeStr = [MGSession formatByteCount:bytes];
    NSString *msg = MGSetIsRu()
        ? [NSString stringWithFormat:@"Удалить кеш категории «%@» (%@)?", title, sizeStr]
        : [NSString stringWithFormat:@"Clear cached %@ (%@)?", title, sizeStr];
    __block MGStorageUsageViewController *weakSelf = self;
    [self showConfirmTitle:title
                   message:msg
               cancelTitle:MGSetLoc(@"Cancel", @"Отмена")
               actionTitle:MGSetLoc(@"Clear", @"Очистить")
               destructive:YES
                  onAction:^{
        if (weakSelf) {
            [weakSelf performClearCategories:[NSArray arrayWithObject:[NSNumber numberWithInteger:catIndex]]];
        }
    }];
}

- (void)performClearCategories:(NSArray *)categories {
    if (_isClearing || !categories.count) return;
    _isClearing = YES;
    [self reloadList];
    [[MGSession shared] clearStorageCategories:categories completion:^(uint64_t freedBytes) {
        _isClearing = NO;
        NSString *freedStr = [MGSession formatByteCount:freedBytes];
        NSString *toast = MGSetIsRu()
            ? [NSString stringWithFormat:@"Очищено: %@", freedStr]
            : [NSString stringWithFormat:@"Cleared %@", freedStr];
        if (self.isViewLoaded) {
            [self showToast:toast];
        }
        [self refreshUsage];
    }];
}

- (UIView *)buildTableHeaderViewForWidth:(CGFloat)w {
    MGTheme *th = [MGTheme current];
    CGFloat side = MGSetCardSideInset(w);
    CGFloat cardW = MAX(140.0f, w - side * 2.0f);
    CGFloat pad = 18.0f;
    CGFloat h = 104.0f;

    UIView *hdr = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, h)] autorelease];
    hdr.backgroundColor = th.groupedBackgroundColor;

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(side, 10.0f, cardW, h - 14.0f)];
    card.backgroundColor = th.surfaceColor;
    card.layer.cornerRadius = 26.0f;
    card.layer.masksToBounds = YES;
    [hdr addSubview:card];
    [card release];

    UILabel *totalLbl = [[UILabel alloc] initWithFrame:CGRectMake(pad, 14.0f, MAX(80.0f, cardW - pad * 2.0f), 28.0f)];
    totalLbl.backgroundColor = [UIColor clearColor];
    totalLbl.textAlignment = NSTextAlignmentCenter;
    totalLbl.font = [MGPlatform roundedFontOfSize:22.0f bold:YES];
    totalLbl.textColor = th.primaryTextColor;
    if (_isClearing) {
        totalLbl.text = MGSetLoc(@"Clearing cache...", @"Очистка кеша...");
    } else if (_isCalculating) {
        totalLbl.text = MGSetLoc(@"Calculating...", @"Подсчёт...");
    } else {
        totalLbl.text = [MGSession formatByteCount:_totalBytes];
    }
    [card addSubview:totalLbl];
    [totalLbl release];

    UILabel *subLbl = [[UILabel alloc] initWithFrame:CGRectMake(pad, 41.0f, MAX(80.0f, cardW - pad * 2.0f), 16.0f)];
    subLbl.backgroundColor = [UIColor clearColor];
    subLbl.textAlignment = NSTextAlignmentCenter;
    subLbl.font = [MGPlatform systemFontOfSize:12.5f bold:NO];
    subLbl.textColor = th.secondaryTextColor;
    subLbl.text = MGSetLoc(@"Total MuraGram cache", @"Общий размер кеша MuraGram");
    [card addSubview:subLbl];
    [subLbl release];

    MGStorageBarView *bar = [[MGStorageBarView alloc] initWithFrame:CGRectMake(pad, 64.0f, MAX(80.0f, cardW - pad * 2.0f), 12.0f)];
    bar.backgroundColor = [UIColor colorWithWhite:(th.isDark ? 1.0f : 0.0f) alpha:0.10f];
    NSMutableArray *shares = [NSMutableArray arrayWithCapacity:6];
    for (NSUInteger i = 0; i < 6; ++i) {
        uint64_t b = [self bytesForCategory:i];
        float f = (_totalBytes > 0ULL) ? ((float)b / (float)_totalBytes) : 0.0f;
        [shares addObject:[NSNumber numberWithFloat:f]];
    }
    [bar setShares:shares colors:[self categoryColors]];
    [card addSubview:bar];
    [bar release];

    return hdr;
}

- (void)rebuildSections {
    [super rebuildSections];
    __block MGStorageUsageViewController *weakSelf = self;

    /* 1. Keep Media (StorageUsageController.swift: .keepMedia) */
    MGSetSection *keep = [MGSetSection sectionWithHeader:MGSetLoc(@"Keep Media", @"Хранить медиа")
                                                  footer:MGSetLoc(@"Photos, videos and other files from cloud chats that you have not accessed during this period will be removed from this device to save disk space.",
                                                                  @"Фотографии, видео и другие файлы из облачных чатов, которые не открывались в течение этого времени, будут удалены с устройства для экономии памяти.")];
    [keep addRow:[MGSetRow disclosure:MGSetLoc(@"Keep Media", @"Хранить медиа")
                               detail:[self labelForKeepMediaMode:_keepMediaMode]
                                onTap:^{
        if (weakSelf) [weakSelf pickKeepMedia];
    }]];
    [_sections addObject:keep];

    /* 2. Device Storage breakdown (.storage) */
    MGSetSection *dev = [MGSetSection sectionWithHeader:MGSetLoc(@"Device Storage", @"Память устройства")
                                                 footer:MGSetLoc(@"All media will stay in the Telegram cloud and can be re-downloaded if you need it again.",
                                                                 @"Все медиафайлы останутся в облаке Telegram, и их можно будет загрузить снова в любой момент.")];

    static const MGIconKind kCatIcons[6] = {
        MGIconWallpaper,
        MGIconVideoCall,
        MGIconMusicPlay,
        MGIconEmoji,
        MGIconFileDocument,
        MGIconData
    };
    /* Note exact mapping to MGStorageCategory enum order in MGSession.h:
       0=Photos, 1=Videos, 2=Audio, 3=Stickers, 4=Files, 5=Other */
    NSArray *titles = [self categoryTitles];
    NSArray *colors = [self categoryColors];
    for (NSUInteger i = 0; i < 6; ++i) {
        uint64_t bytes = [self bytesForCategory:i];
        NSString *t = [titles objectAtIndex:i];
        NSString *detail = _isCalculating ? @"..." : [MGSession formatByteCount:bytes];
        NSInteger catIdx = (NSInteger)i;
        MGSetRow *row = [[[MGSetRow alloc] init] autorelease];
        row.kind = MGSetRowValue;
        row.title = t;
        row.detail = detail;
        row.hasIcon = YES;
        row.icon = kCatIcons[i];
        row.iconColor = [colors objectAtIndex:i];
        row.disabled = (_isCalculating || _isClearing || bytes == 0ULL);
        row.onTap = ^{
            if (weakSelf) [weakSelf confirmClearCategory:catIdx title:t bytes:bytes];
        };
        [dev addRow:row];
    }

    /* Action: Clear Cache (<size>) */
    NSString *clearTitle;
    BOOL canClear = (!_isCalculating && !_isClearing && _totalBytes > 0ULL);
    if (_isClearing) {
        clearTitle = MGSetLoc(@"Clearing Cache...", @"Очистка кеша...");
    } else if (_isCalculating) {
        clearTitle = MGSetLoc(@"Calculating Cache...", @"Подсчёт кеша...");
    } else {
        NSString *sz = [MGSession formatByteCount:_totalBytes];
        clearTitle = MGSetIsRu()
            ? [NSString stringWithFormat:@"Очистить кеш (%@)", sz]
            : [NSString stringWithFormat:@"Clear Cache (%@)", sz];
    }
    MGSetRow *clearRow = [MGSetRow action:clearTitle
                              destructive:canClear
                                    onTap:^{
        if (weakSelf) [weakSelf confirmClearAll];
    }];
    clearRow.disabled = !canClear;
    [dev addRow:clearRow];
    [_sections addObject:dev];
}

@end
