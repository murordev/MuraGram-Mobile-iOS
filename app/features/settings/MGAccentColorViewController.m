#import "MGSettingsKit.h"
#import "MGChatPreviewView.h"
#import "MGPlatform.h"
#import "MGTheme.h"

@interface MGAccentColorViewController : MGSetBaseViewController
@end

@interface MGAccentColorViewController () {
    MGChatPreviewView *_preview;
}
@end

static const NSUInteger kMGAccentHexList[] = {
    0x0088FF, /* Telegram Blue */
    0x3E88F7, /* Sky */
    0x34C759, /* Green */
    0xFF9F0A, /* Orange */
    0xFF453A, /* Red */
    0xFF2D55, /* Pink */
    0xAF52DE, /* Purple */
    0x32ADE6, /* Teal */
    0x8E8E93  /* Graphite */
};

static NSString *MGAccentNameAtIndex(NSInteger idx) {
    switch (idx) {
        case 0: return MGSetLoc(@"Telegram Blue", @"Синий Telegram");
        case 1: return MGSetLoc(@"Sky", @"Небесный");
        case 2: return MGSetLoc(@"Green", @"Зелёный");
        case 3: return MGSetLoc(@"Orange", @"Оранжевый");
        case 4: return MGSetLoc(@"Red", @"Красный");
        case 5: return MGSetLoc(@"Pink", @"Розовый");
        case 6: return MGSetLoc(@"Purple", @"Фиолетовый");
        case 7: return MGSetLoc(@"Teal", @"Бирюзовый");
        case 8: return MGSetLoc(@"Graphite", @"Графитовый");
        default: return @"";
    }
}

@implementation MGAccentColorViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGSetLoc(@"Accent Color", @"Цвет акцента");
        self.showBackButton = YES;
    }
    return self;
}

- (void)dealloc {
    [_preview release];
    [super dealloc];
}

- (UIView *)buildTableHeaderViewForWidth:(CGFloat)w {
    CGFloat h = (w <= 320.0f) ? 150.0f : 180.0f;
    UIView *container = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, h)] autorelease];
    container.backgroundColor = [MGTheme current].groupedBackgroundColor;

    if (!_preview) {
        _preview = [[MGChatPreviewView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, h)];
    } else {
        [_preview removeFromSuperview];
        _preview.frame = CGRectMake(0.0f, 0.0f, w, h);
    }
    [_preview reloadPreview];
    [container addSubview:_preview];

    return container;
}

- (void)rebuildSections {
    [_sections removeAllObjects];

    MGSetSection *sec = [MGSetSection sectionWithHeader:MGSetLoc(@"Accent Color", @"Цвет акцента")
                                                 footer:nil];
    NSUInteger activeHex = [MGTheme accentHex];
    NSInteger count = (NSInteger)(sizeof(kMGAccentHexList) / sizeof(kMGAccentHexList[0]));

    for (NSInteger i = 0; i < count; ++i) {
        NSUInteger hex = kMGAccentHexList[i];
        NSString *name = MGAccentNameAtIndex(i);
        BOOL checked = (activeHex == hex);
        MGSetRow *row = [MGSetRow check:name checked:checked onTap:^{
            [MGTheme setAccentHex:hex];
        }];
        row.hasIcon = YES;
        row.icon = MGIconBrush;
        row.iconColor = MGSetRGB(hex);
        [sec addRow:row];
    }

    [_sections addObject:sec];
}

- (void)applyTheme {
    [self rebuildSections];
    [super applyTheme];
    if (_preview) {
        [_preview reloadPreview];
    }
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Accent Color", @"Цвет акцента");
    [super onLanguageChanged];
}

@end
