#import "MGSettingsKit.h"
#import "MGPlatform.h"
#import "MGSession.h"

static NSString *const kMGStkSuggestEmojiKey = @"mg_stickers_suggest_by_emoji";
static NSString *const kMGStkLoopAnimatedKey = @"mg_stickers_loop_animated";

@interface MGStickersViewController : MGSetBaseViewController {
    NSMutableArray *_stickerSets; /* MGStickerSetItem objects */
    BOOL _suggestByEmoji;
    BOOL _loopAnimated;
    BOOL _isLoading;
    BOOL _isUninstalling;
    NSString *_lastError;
}
@end

@implementation MGStickersViewController

- (id)init {
    self = [super init];
    if (self) {
        _stickerSets = [[NSMutableArray alloc] init];
        self.navTitle = MGSetLoc(@"Stickers and Emoji", @"Стикеры и эмодзи");
        _suggestByEmoji = [self boolForKey:kMGStkSuggestEmojiKey defaultValue:YES];
        _loopAnimated = [self boolForKey:kMGStkLoopAnimatedKey defaultValue:YES];
    }
    return self;
}

- (void)dealloc {
    [_stickerSets release];
    [_lastError release];
    [super dealloc];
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

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navTitle = MGSetLoc(@"Stickers and Emoji", @"Стикеры и эмодзи");
    [self loadStickerSets];
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Stickers and Emoji", @"Стикеры и эмодзи");
    [super onLanguageChanged];
}

- (void)loadStickerSets {
    _isLoading = YES;
    [_lastError release];
    _lastError = nil;
    if (self.isViewLoaded && _stickerSets.count == 0) {
        [self reloadList];
    }
    [[MGSession shared] loadStickerSetsWithCompletion:^(NSArray *sets, NSString *error) {
        _isLoading = NO;
        [_lastError release];
        _lastError = [error copy];
        if (!error && [sets isKindOfClass:[NSArray class]]) {
            [_stickerSets removeAllObjects];
            for (id obj in sets) {
                if ([obj isKindOfClass:[MGStickerSetItem class]]) {
                    [_stickerSets addObject:obj];
                }
            }
        }
        if (self.isViewLoaded) {
            [self reloadList];
        }
    }];
}

- (NSString *)subtitleForStickerSet:(MGStickerSetItem *)item {
    NSString *countStr = MGSetIsRu()
        ? [NSString stringWithFormat:@"%d стикеров", (int)item.count]
        : [NSString stringWithFormat:@"%d sticker%s", (int)item.count, (item.count == 1) ? "" : "s"];
    if (item.animated) {
        return [NSString stringWithFormat:@"%@ · %@", countStr, MGSetLoc(@"Animated", @"Анимированный")];
    }
    return countStr;
}

- (void)confirmUninstallSet:(MGStickerSetItem *)item {
    if (_isUninstalling || !item || item.setId == 0) return;
    NSString *name = item.title.length ? item.title : (item.shortName.length ? item.shortName : MGSetLoc(@"Sticker Set", @"Набор стикеров"));
    NSString *msg = MGSetIsRu()
        ? [NSString stringWithFormat:@"Удалить набор «%@»?", name]
        : [NSString stringWithFormat:@"Uninstall \"%@\" sticker set?", name];
    __block MGStickersViewController *weakSelf = self;
    [self showConfirmTitle:MGSetLoc(@"Uninstall Stickers", @"Удалить набор")
                   message:msg
               cancelTitle:MGSetLoc(@"Cancel", @"Отмена")
               actionTitle:MGSetLoc(@"Uninstall", @"Удалить")
               destructive:YES
                  onAction:^{
        if (!weakSelf) return;
        weakSelf->_isUninstalling = YES;
        [[MGSession shared] uninstallStickerSet:item completion:^(NSString *error) {
            weakSelf->_isUninstalling = NO;
            if (error.length) {
                if (weakSelf.isViewLoaded) {
                    [weakSelf showError:error title:MGSetLoc(@"Stickers", @"Стикеры")];
                }
                return;
            }
            if (weakSelf.isViewLoaded) {
                [weakSelf showToast:MGSetLoc(@"Sticker set removed", @"Набор удалён")];
            }
            [weakSelf loadStickerSets];
        }];
    }];
}

- (void)rebuildSections {
    [super rebuildSections];
    __block MGStickersViewController *weakSelf = self;

    /* 1. Preferences (InstalledStickerPacksController.swift: .service) */
    MGSetSection *prefs = [MGSetSection sectionWithHeader:nil
                                                   footer:MGSetLoc(@"Tap an installed sticker set below to remove it from your account.",
                                                                   @"Нажмите на установленный набор стикеров ниже, чтобы удалить его.")];
    [prefs addRow:[MGSetRow toggle:MGSetLoc(@"Suggest by Emoji", @"Подсказки по эмодзи")
                                on:_suggestByEmoji
                          onSwitch:^(BOOL on) {
        if (!weakSelf) return;
        weakSelf->_suggestByEmoji = on;
        [weakSelf setBool:on forKey:kMGStkSuggestEmojiKey];
    }]];
    [prefs addRow:[MGSetRow toggle:MGSetLoc(@"Loop Animated Stickers", @"Зацикливать анимацию")
                                on:_loopAnimated
                          onSwitch:^(BOOL on) {
        if (!weakSelf) return;
        weakSelf->_loopAnimated = on;
        [weakSelf setBool:on forKey:kMGStkLoopAnimatedKey];
    }]];
    [_sections addObject:prefs];

    /* 2. Installed Sticker Sets (.stickers) */
    NSString *footer = nil;
    if (_stickerSets.count == 0) {
        if (_isLoading) {
            footer = MGSetLoc(@"Loading installed sticker sets...", @"Загрузка установленных наборов...");
        } else if (_lastError.length) {
            footer = _lastError;
        } else {
            footer = MGSetLoc(@"No installed sticker sets found.", @"Установленные наборы стикеров не найдены.");
        }
    }

    MGSetSection *setsSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Installed Sticker Sets", @"Установленные наборы")
                                                     footer:footer];
    for (MGStickerSetItem *item in _stickerSets) {
        NSString *title = item.title.length ? item.title : (item.shortName.length ? item.shortName : MGSetLoc(@"Sticker Pack", @"Набор стикеров"));
        MGStickerSetItem *captured = item;
        MGSetRow *row = [MGSetRow disclosure:title
                                      detail:nil
                                        icon:MGIconEmoji
                                   iconColor:item.animated ? MGSetRGB(0xAF52DE) : MGSetRGB(0xFF9F0A)
                                       onTap:^{
            if (weakSelf) [weakSelf confirmUninstallSet:captured];
        }];
        row.kind = MGSetRowValue;
        row.subtitle = [self subtitleForStickerSet:item];
        [setsSec addRow:row];
    }
    [_sections addObject:setsSec];
}

@end
