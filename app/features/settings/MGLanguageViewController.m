#import "MGSettingsKit.h"
#import "MGPlatform.h"
#import "MGTheme.h"

@interface MGLanguageViewController : MGSetBaseViewController
@end

@implementation MGLanguageViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGSetLoc(@"Language", @"Язык");
        self.showBackButton = YES;
    }
    return self;
}

- (void)selectLanguageCode:(NSString *)code {
    NSString *norm = [code isEqualToString:@"ru"] ? @"ru" : @"en";
    [MGPlatform setLanguageCode:norm];
}

- (void)rebuildSections {
    [_sections removeAllObjects];

    NSString *current = [MGPlatform preferredLanguageCode];
    BOOL isRu = [current hasPrefix:@"ru"];
    __block MGLanguageViewController *weakSelf = self;

    MGSetSection *sec = [MGSetSection sectionWithHeader:MGSetLoc(@"Interface Language", @"Язык интерфейса")
                                                 footer:nil];

    MGSetRow *enRow = [MGSetRow check:@"English" checked:!isRu onTap:^{
        [weakSelf selectLanguageCode:@"en"];
    }];
    enRow.subtitle = @"English";
    [sec addRow:enRow];

    MGSetRow *ruRow = [MGSetRow check:@"Русский" checked:isRu onTap:^{
        [weakSelf selectLanguageCode:@"ru"];
    }];
    ruRow.subtitle = @"Russian";
    [sec addRow:ruRow];

    [_sections addObject:sec];
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Language", @"Язык");
    [super onLanguageChanged];
}

@end
