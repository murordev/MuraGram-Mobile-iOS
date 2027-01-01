#import "MGSettingsKit.h"
#import "MGPlatform.h"
#import "MGSession.h"

typedef enum MGFolderAlertMode {
    MGFolderAlertCreate = 1,
    MGFolderAlertRename = 2
} MGFolderAlertMode;

@interface MGFoldersViewController : MGSetBaseViewController <UIAlertViewDelegate> {
    NSMutableArray *_folders;
    BOOL _isLoading;
    BOOL _isSaving;
    NSString *_lastError;
    MGFolderAlertMode _alertMode;
    int32_t _editingFilterId;
}
@end

@implementation MGFoldersViewController

- (id)init {
    self = [super init];
    if (self) {
        _folders = [[NSMutableArray alloc] init];
        self.navTitle = MGSetLoc(@"Chat Folders", @"Папки с чатами");
    }
    return self;
}

- (void)dealloc {
    [_folders release];
    [_lastError release];
    [super dealloc];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navTitle = MGSetLoc(@"Chat Folders", @"Папки с чатами");
    [self setRightButtonIcon:MGIconNavAdd target:self action:@selector(onAddFolderTap)];

    NSArray *cached = [[MGSession shared] cachedDialogFilters];
    if ([cached isKindOfClass:[NSArray class]] && cached.count > 0) {
        [_folders removeAllObjects];
        [_folders addObjectsFromArray:cached];
        [self reloadList];
    }
    [self syncFolders];
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Chat Folders", @"Папки с чатами");
    [super onLanguageChanged];
}

- (void)syncFolders {
    _isLoading = YES;
    [_lastError release];
    _lastError = nil;
    if (self.isViewLoaded && _folders.count == 0) {
        [self reloadList];
    }
    [[MGSession shared] syncDialogFiltersWithCompletion:^(NSArray *filters, NSString *error) {
        _isLoading = NO;
        [_lastError release];
        _lastError = [error copy];
        if ([filters isKindOfClass:[NSArray class]]) {
            [_folders removeAllObjects];
            [_folders addObjectsFromArray:filters];
        }
        if (self.isViewLoaded) {
            [self reloadList];
        }
    }];
}

- (NSInteger)chatCountForFolder:(NSDictionary *)folder {
    NSArray *inc = [folder objectForKey:@"include"];
    if ([inc isKindOfClass:[NSArray class]]) return (NSInteger)inc.count;
    NSNumber *dc = [folder objectForKey:@"dialog_count"];
    if (dc) return [dc integerValue];
    NSArray *incPeers = [folder objectForKey:@"included_peers"];
    if ([incPeers isKindOfClass:[NSArray class]]) return (NSInteger)incPeers.count;
    NSArray *incAlt = [folder objectForKey:@"include_peers"];
    if ([incAlt isKindOfClass:[NSArray class]]) return (NSInteger)incAlt.count;
    return 0;
}

- (NSString *)subtitleForFolder:(NSDictionary *)folder {
    NSMutableArray *parts = [NSMutableArray array];
    if ([[folder objectForKey:@"contacts"] intValue]) [parts addObject:MGSetLoc(@"Contacts", @"Контакты")];
    if ([[folder objectForKey:@"non_contacts"] intValue]) [parts addObject:MGSetLoc(@"Non-Contacts", @"Не контакты")];
    if ([[folder objectForKey:@"groups"] intValue]) [parts addObject:MGSetLoc(@"Groups", @"Группы")];
    if ([[folder objectForKey:@"broadcasts"] intValue]) [parts addObject:MGSetLoc(@"Channels", @"Каналы")];
    if ([[folder objectForKey:@"bots"] intValue]) [parts addObject:MGSetLoc(@"Bots", @"Боты")];
    NSInteger cnt = [self chatCountForFolder:folder];
    if (cnt > 0) {
        [parts addObject:[NSString stringWithFormat:MGSetLoc(@"%ld chats", @"%ld чатов"), (long)cnt]];
    }
    if (!parts.count) {
        return MGSetLoc(@"No chats selected", @"Чаты не выбраны");
    }
    return [parts componentsJoinedByString:@", "];
}

- (void)onAddFolderTap {
    if (_isSaving) return;
    [MGPlatform triggerSelectionHaptic];
    _alertMode = MGFolderAlertCreate;
    _editingFilterId = 0;

    UIAlertView *av = [[UIAlertView alloc]
        initWithTitle:MGSetLoc(@"New Folder", @"Новая папка")
              message:MGSetLoc(@"Enter a name for the chat folder.", @"Введите название для новой папки.")
             delegate:self
    cancelButtonTitle:MGSetLoc(@"Cancel", @"Отмена")
    otherButtonTitles:MGSetLoc(@"Create", @"Создать"), nil];
    if ([av respondsToSelector:@selector(setAlertViewStyle:)]) {
        av.alertViewStyle = UIAlertViewStylePlainTextInput;
        UITextField *tf = [av textFieldAtIndex:0];
        tf.placeholder = MGSetLoc(@"e.g. Work", @"Например, Работа");
        tf.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    }
    [av show];
    [av release];
}

- (void)promptRenameFolder:(NSDictionary *)folder {
    if (_isSaving || !folder) return;
    int32_t fid = [[folder objectForKey:@"id"] intValue];
    if (fid <= 0) return;
    _alertMode = MGFolderAlertRename;
    _editingFilterId = fid;

    NSString *currentTitle = [folder objectForKey:@"title"];
    UIAlertView *av = [[UIAlertView alloc]
        initWithTitle:MGSetLoc(@"Rename Folder", @"Переименовать папку")
              message:MGSetLoc(@"Enter a new name for this folder.", @"Введите новое название для папки.")
             delegate:self
    cancelButtonTitle:MGSetLoc(@"Cancel", @"Отмена")
    otherButtonTitles:MGSetLoc(@"Save", @"Сохранить"), nil];
    if ([av respondsToSelector:@selector(setAlertViewStyle:)]) {
        av.alertViewStyle = UIAlertViewStylePlainTextInput;
        UITextField *tf = [av textFieldAtIndex:0];
        tf.text = currentTitle ? currentTitle : @"";
        tf.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    }
    [av show];
    [av release];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex == alertView.cancelButtonIndex) return;
    if (![alertView respondsToSelector:@selector(textFieldAtIndex:)]) return;
    NSString *raw = [alertView textFieldAtIndex:0].text;
    NSString *title = raw ? [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
    if (!title.length) return;
    if (title.length > 12) {
        title = [title substringToIndex:12];
    }

    int32_t targetId = _editingFilterId;
    if (_alertMode == MGFolderAlertCreate) {
        int32_t nextId = 2;
        for (NSDictionary *f in _folders) {
            int32_t fid = [[f objectForKey:@"id"] intValue];
            if (fid >= nextId) nextId = fid + 1;
        }
        targetId = nextId;
    }
    if (targetId <= 0) return;

    MGFolderAlertMode mode = _alertMode;
    _isSaving = YES;
    [[MGSession shared] updateDialogFilterId:targetId title:title completion:^(NSString *error) {
        _isSaving = NO;
        if (error.length) {
            if (self.isViewLoaded) {
                [self showError:error title:MGSetLoc(@"Folders", @"Папки")];
            }
            return;
        }
        if (self.isViewLoaded) {
            [self showToast:(mode == MGFolderAlertCreate)
                            ? MGSetLoc(@"Folder created", @"Папка создана")
                            : MGSetLoc(@"Folder renamed", @"Папка переименована")];
        }
        [self syncFolders];
    }];
}

- (void)showFolderInfo:(NSDictionary *)folder {
    NSString *title = [folder objectForKey:@"title"];
    NSString *emo = [folder objectForKey:@"emoticon"];
    NSString *header = (emo.length && title.length) ? [NSString stringWithFormat:@"%@ %@", emo, title]
                     : (title.length ? title : MGSetLoc(@"Folder", @"Папка"));
    int32_t fid = [[folder objectForKey:@"id"] intValue];
    NSInteger incCnt = [self chatCountForFolder:folder];
    NSArray *exc = [folder objectForKey:@"exclude"];
    NSInteger excCnt = [exc isKindOfClass:[NSArray class]] ? (NSInteger)exc.count : 0;
    NSString *sub = [self subtitleForFolder:folder];

    NSString *msg = MGSetIsRu()
        ? [NSString stringWithFormat:@"ID папки: %d\nВключено чатов: %ld\nИсключено чатов: %ld\nФильтры: %@",
           (int)fid, (long)incCnt, (long)excCnt, sub]
        : [NSString stringWithFormat:@"Folder ID: %d\nIncluded chats: %ld\nExcluded chats: %ld\nFilters: %@",
           (int)fid, (long)incCnt, (long)excCnt, sub];
    [self showInfo:msg title:header];
}

- (void)confirmDeleteFolder:(NSDictionary *)folder {
    int32_t fid = [[folder objectForKey:@"id"] intValue];
    NSString *title = [folder objectForKey:@"title"];
    if (fid <= 0) return;

    NSString *msg = MGSetIsRu()
        ? [NSString stringWithFormat:@"Удалить папку «%@»? Сами чаты останутся на месте.", title.length ? title : @""]
        : [NSString stringWithFormat:@"Delete folder \"%@\"? Your chats will not be deleted.", title.length ? title : @""];
    __block MGFoldersViewController *weakSelf = self;
    [self showConfirmTitle:MGSetLoc(@"Delete Folder", @"Удалить папку")
                   message:msg
               cancelTitle:MGSetLoc(@"Cancel", @"Отмена")
               actionTitle:MGSetLoc(@"Delete", @"Удалить")
               destructive:YES
                  onAction:^{
        if (!weakSelf) return;
        weakSelf->_isSaving = YES;
        [[MGSession shared] updateDialogFilterId:fid title:@"" completion:^(NSString *error) {
            weakSelf->_isSaving = NO;
            if (error.length) {
                if (weakSelf.isViewLoaded) {
                    [weakSelf showError:error title:MGSetLoc(@"Delete Folder", @"Удалить папку")];
                }
                return;
            }
            if (weakSelf.isViewLoaded) {
                [weakSelf showToast:MGSetLoc(@"Folder deleted", @"Папка удалена")];
            }
            [weakSelf syncFolders];
        }];
    }];
}

- (void)onFolderTap:(NSDictionary *)folder {
    NSString *title = [folder objectForKey:@"title"];
    NSString *emo = [folder objectForKey:@"emoticon"];
    NSString *sheetTitle = (emo.length && title.length) ? [NSString stringWithFormat:@"%@ %@", emo, title]
                         : (title.length ? title : MGSetLoc(@"Folder", @"Папка"));
    NSDictionary *retainedFolder = [[folder copy] autorelease];
    NSArray *options = [NSArray arrayWithObjects:
                        MGSetLoc(@"Rename", @"Переименовать"),
                        MGSetLoc(@"Info", @"Информация"),
                        MGSetLoc(@"Delete Folder", @"Удалить папку"),
                        nil];
    __block MGFoldersViewController *weakSelf = self;
    [self showOptionSheetTitle:sheetTitle options:options selected:-1 onSelect:^(NSInteger index) {
        if (!weakSelf) return;
        if (index == 0) [weakSelf promptRenameFolder:retainedFolder];
        else if (index == 1) [weakSelf showFolderInfo:retainedFolder];
        else if (index == 2) [weakSelf confirmDeleteFolder:retainedFolder];
    }];
}

- (void)rebuildSections {
    [super rebuildSections];
    __block MGFoldersViewController *weakSelf = self;

    if (_folders.count > 0) {
        MGSetSection *list = [MGSetSection sectionWithHeader:MGSetLoc(@"Folders", @"Папки")
                                                      footer:MGSetLoc(@"Tap a folder to rename it, view its filters, or delete it.",
                                                                      @"Нажмите на папку, чтобы переименовать её, посмотреть фильтры или удалить.")];
        for (NSDictionary *folder in _folders) {
            NSString *emo = [folder objectForKey:@"emoticon"];
            NSString *t = [folder objectForKey:@"title"];
            NSString *display = (emo.length > 0 && t.length > 0)
                ? [NSString stringWithFormat:@"%@ %@", emo, t]
                : (t.length ? t : MGSetLoc(@"Folder", @"Папка"));
            NSInteger cnt = [self chatCountForFolder:folder];
            NSString *detail = (cnt > 0) ? [NSString stringWithFormat:@"%ld", (long)cnt] : nil;
            NSDictionary *captured = folder;

            MGSetRow *row = [MGSetRow disclosure:display
                                          detail:detail
                                            icon:MGIconFolder
                                       iconColor:MGSetRGB(0x0A84FF)
                                           onTap:^{
                if (weakSelf) [weakSelf onFolderTap:captured];
            }];
            row.subtitle = [self subtitleForFolder:folder];
            [list addRow:row];
        }
        [_sections addObject:list];
    }

    NSString *emptyFooter = nil;
    if (_folders.count == 0) {
        if (_isLoading) {
            emptyFooter = MGSetLoc(@"Loading folders from Telegram...", @"Загрузка папок из Telegram...");
        } else if (_lastError.length) {
            emptyFooter = _lastError;
        } else {
            emptyFooter = MGSetLoc(@"No chat folders yet. Create folders for different groups of chats and quickly switch between them.",
                                   @"Пока нет ни одной папки. Создавайте папки для разных групп чатов и быстро переключайтесь между ними.");
        }
    }

    MGSetSection *createSec = [MGSetSection sectionWithHeader:(_folders.count == 0 ? MGSetLoc(@"Chat Folders", @"Папки с чатами") : nil)
                                                       footer:emptyFooter];
    MGSetRow *createRow = [MGSetRow action:MGSetLoc(@"Create New Folder", @"Создать новую папку")
                               destructive:NO
                                     onTap:^{
        if (weakSelf) [weakSelf onAddFolderTap];
    }];
    createRow.hasIcon = YES;
    createRow.icon = MGIconNavAdd;
    createRow.iconColor = MGSetRGB(0x34C759);
    [createSec addRow:createRow];
    [_sections addObject:createSec];
}

@end
