#import "MGAppearanceDetailControllers.h"
#import "MGAnimation.h"
#import "MGBubbleCache.h"
#import "MGChatPreviewView.h"
#import "MGIconCatalog.h"
#import "MGPlatform.h"
#import "MGSpring.h"
#import "MGTheme.h"
#include <math.h>
#include <objc/message.h>

static UIColor *MGDetailRGB(NSUInteger hex) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0f
                           green:((hex >> 8) & 0xFF) / 255.0f
                            blue:(hex & 0xFF) / 255.0f
                           alpha:1.0f];
}

static NSString *MGFormatMinutes(NSInteger minutes) {
    NSInteger h = (minutes / 60) % 24;
    NSInteger m = minutes % 60;
    if (h < 0) h += 24;
    if (m < 0) m += 60;
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)h, (long)m];
}

#pragma mark - MGAppIconGridView

@interface MGAppIconGridView () {
    NSMutableArray *_itemButtons;
    NSMutableArray *_iconViews;
    NSMutableArray *_borderLayers;
    NSMutableArray *_titleLabels;
}
@end

@implementation MGAppIconGridView

@synthesize onSelectIcon = _onSelectIcon;

+ (NSArray *)availableIconSpecs {
    static NSArray *specs = nil;
    if (!specs) {
        specs = [[NSArray alloc] initWithObjects:
                 [NSDictionary dictionaryWithObjectsAndKeys:
                  @"Default", @"name",
                  @"Classic", @"titleEn",
                  @"Классическая", @"titleRu",
                  [NSNumber numberWithUnsignedInt:0x2AABEE], @"top",
                  [NSNumber numberWithUnsignedInt:0x229ED9], @"bot",
                  nil],
                 [NSDictionary dictionaryWithObjectsAndKeys:
                  @"Dark", @"name",
                  @"Dark", @"titleEn",
                  @"Тёмная", @"titleRu",
                  [NSNumber numberWithUnsignedInt:0x262A34], @"top",
                  [NSNumber numberWithUnsignedInt:0x0E1015], @"bot",
                  nil],
                 [NSDictionary dictionaryWithObjectsAndKeys:
                  @"Sky", @"name",
                  @"Sky", @"titleEn",
                  @"Небесная", @"titleRu",
                  [NSNumber numberWithUnsignedInt:0x4EC5FF], @"top",
                  [NSNumber numberWithUnsignedInt:0x007AFF], @"bot",
                  nil],
                 [NSDictionary dictionaryWithObjectsAndKeys:
                  @"Sunset", @"name",
                  @"Sunset", @"titleEn",
                  @"Закат", @"titleRu",
                  [NSNumber numberWithUnsignedInt:0xFF7A45], @"top",
                  [NSNumber numberWithUnsignedInt:0xFF2D55], @"bot",
                  nil],
                 nil];
    }
    return specs;
}

+ (NSString *)displayTitleForIconName:(NSString *)iconName {
    BOOL ru = MGSetIsRu();
    for (NSDictionary *spec in [self availableIconSpecs]) {
        if ([[spec objectForKey:@"name"] isEqualToString:iconName]) {
            return [spec objectForKey:(ru ? @"titleRu" : @"titleEn")];
        }
    }
    return ru ? @"Классическая" : @"Classic";
}

+ (UIImage *)previewImageForIconName:(NSString *)iconName size:(CGFloat)size {
    NSUInteger cTop = 0x2AABEE;
    NSUInteger cBot = 0x229ED9;
    for (NSDictionary *spec in [self availableIconSpecs]) {
        if ([[spec objectForKey:@"name"] isEqualToString:iconName]) {
            cTop = [[spec objectForKey:@"top"] unsignedIntValue];
            cBot = [[spec objectForKey:@"bot"] unsignedIntValue];
            break;
        }
    }

    static NSCache *sAppIconCache = nil;
    if (!sAppIconCache) {
        sAppIconCache = [[NSCache alloc] init];
        [sAppIconCache setCountLimit:24];
    }
    NSString *iconCacheKey = [NSString stringWithFormat:@"%@_%d", iconName ? iconName : @"", (int)lroundf((float)size)];
    UIImage *iconCached = [sAppIconCache objectForKey:iconCacheKey];
    if (iconCached) return iconCached;

    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGRect rect = CGRectMake(0.0f, 0.0f, size, size);
        UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:15.0f];
        CGContextSaveGState(ctx);
        [bp addClip];

        if ([iconName isEqualToString:@"Default"]) {
            UIImage *bundleIcon = [UIImage imageNamed:@"Icon-60@2x.png"];
            if (!bundleIcon) bundleIcon = [UIImage imageNamed:@"Icon@2x.png"];
            if (!bundleIcon) bundleIcon = [UIImage imageNamed:@"Icon.png"];
            if (bundleIcon) {
                [bundleIcon drawInRect:rect];
                CGContextRestoreGState(ctx);
                UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
                UIGraphicsEndImageContext();
                if (out) [sAppIconCache setObject:out forKey:iconCacheKey];
                return out;
            }
        }

        UIColor *top = MGDetailRGB(cTop);
        UIColor *bot = MGDetailRGB(cBot);
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        NSArray *cols = [NSArray arrayWithObjects:(id)top.CGColor, (id)bot.CGColor, nil];
        CGFloat locs[2] = { 0.0f, 1.0f };
        CGGradientRef grad = CGGradientCreateWithColors(cs, (CFArrayRef)cols, locs);
        if (grad) {
            CGContextDrawLinearGradient(ctx, grad, CGPointMake(0.0f, 0.0f), CGPointMake(0.0f, size), 0);
            CGGradientRelease(grad);
        }
        CGColorSpaceRelease(cs);

        /* Subtle glossy highlight at top */
        UIColor *sheenTop = [UIColor colorWithWhite:1.0f alpha:0.22f];
        UIColor *sheenClear = [UIColor colorWithWhite:1.0f alpha:0.0f];
        CGColorSpaceRef scs = CGColorSpaceCreateDeviceRGB();
        NSArray *scols = [NSArray arrayWithObjects:(id)sheenTop.CGColor, (id)sheenClear.CGColor, nil];
        CGGradientRef sgrad = CGGradientCreateWithColors(scs, (CFArrayRef)scols, locs);
        if (sgrad) {
            CGContextDrawLinearGradient(ctx, sgrad, CGPointMake(0.0f, 0.0f), CGPointMake(0.0f, size * 0.52f), 0);
            CGGradientRelease(sgrad);
        }
        CGColorSpaceRelease(scs);

        UIColor *logoCol = [iconName isEqualToString:@"Dark"] ? MGDetailRGB(0x3E88F7) : [UIColor whiteColor];
        CGFloat logoSz = floorf(size * 0.56f);
        UIImage *logo = [MGIconCatalog coloredIcon:MGIconMuraGramLogo size:logoSz color:logoCol];
        if (logo) {
            [logo drawInRect:CGRectMake(floorf((size - logoSz) * 0.5f), floorf((size - logoSz) * 0.5f), logoSz, logoSz)];
        }
        CGContextRestoreGState(ctx);
    }
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (out) [sAppIconCache setObject:out forKey:iconCacheKey];
    return out;
}

+ (CGFloat)preferredHeightForWidth:(CGFloat)width {
    NSArray *specs = [self availableIconSpecs];
    NSInteger cols = (width >= 480.0f) ? 5 : 4;
    NSInteger rows = ((NSInteger)specs.count + cols - 1) / cols;
    if (rows < 1) rows = 1;
    return (CGFloat)rows * 102.0f + 12.0f;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        _itemButtons = [[NSMutableArray alloc] init];
        _iconViews = [[NSMutableArray alloc] init];
        _borderLayers = [[NSMutableArray alloc] init];
        _titleLabels = [[NSMutableArray alloc] init];

        NSArray *specs = [MGAppIconGridView availableIconSpecs];
        for (NSUInteger i = 0; i < specs.count; ++i) {
            NSDictionary *spec = [specs objectAtIndex:i];
            NSString *name = [spec objectForKey:@"name"];

            UIButton *btn = [[UIButton alloc] initWithFrame:CGRectZero];
            btn.tag = (NSInteger)i;
            btn.backgroundColor = [UIColor clearColor];
            [btn addTarget:self action:@selector(onTapIconButton:) forControlEvents:UIControlEventTouchUpInside];
            [self addSubview:btn];
            [_itemButtons addObject:btn];
            [btn release];

            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectZero];
            iv.image = [MGAppIconGridView previewImageForIconName:name size:63.0f];
            /* Corners are already baked into previewImageForIconName — skip offscreen masksToBounds. */
            iv.userInteractionEnabled = NO;
            [btn addSubview:iv];
            [_iconViews addObject:iv];
            [iv release];

            UIView *borderView = [[UIView alloc] initWithFrame:CGRectZero];
            borderView.userInteractionEnabled = NO;
            borderView.backgroundColor = [UIColor clearColor];
            borderView.layer.cornerRadius = 17.5f;
            [btn addSubview:borderView];
            [_borderLayers addObject:borderView];
            [borderView release];

            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectZero];
            lbl.backgroundColor = [UIColor clearColor];
            lbl.textAlignment = NSTextAlignmentCenter;
            lbl.lineBreakMode = NSLineBreakByTruncatingTail;
            [btn addSubview:lbl];
            [_titleLabels addObject:lbl];
            [lbl release];

            [MGAnimation attachPressBounceToButton:btn targetView:iv];
        }
        [self reloadSelection];
    }
    return self;
}

- (void)dealloc {
    [_onSelectIcon release];
    [_itemButtons release];
    [_iconViews release];
    [_borderLayers release];
    [_titleLabels release];
    [super dealloc];
}

- (void)onTapIconButton:(UIButton *)sender {
    NSArray *specs = [MGAppIconGridView availableIconSpecs];
    if (sender.tag < 0 || sender.tag >= (NSInteger)specs.count) return;
    NSDictionary *spec = [specs objectAtIndex:(NSUInteger)sender.tag];
    NSString *name = [spec objectForKey:@"name"];
    [MGPlatform triggerSelectionHaptic];
    if ((NSUInteger)sender.tag < _iconViews.count) {
        UIView *iv = [_iconViews objectAtIndex:(NSUInteger)sender.tag];
        if ([MGTheme animationsEnabled]) {
            [MGAnimation bounceView:iv scale:1.08f duration:0.28];
        }
    }
    if (_onSelectIcon) {
        _onSelectIcon(name);
    }
}

- (void)reloadSelection {
    MGTheme *th = [MGTheme current];
    NSString *active = [MGTheme selectedAppIconName];
    NSArray *specs = [MGAppIconGridView availableIconSpecs];
    BOOL ru = MGSetIsRu();

    for (NSUInteger i = 0; i < specs.count && i < _titleLabels.count; ++i) {
        NSDictionary *spec = [specs objectAtIndex:i];
        NSString *name = [spec objectForKey:@"name"];
        BOOL sel = [active isEqualToString:name];

        UILabel *lbl = [_titleLabels objectAtIndex:i];
        lbl.text = [spec objectForKey:(ru ? @"titleRu" : @"titleEn")];
        lbl.font = [MGPlatform systemFontOfSize:12.0f semibold:sel];
        lbl.textColor = sel ? th.accentColor : th.secondaryTextColor;

        UIView *borderView = [_borderLayers objectAtIndex:i];
        borderView.layer.borderWidth = sel ? 2.0f : 1.0f;
        borderView.layer.borderColor = sel
            ? th.accentColor.CGColor
            : [th.disclosureArrowColor colorWithAlphaComponent:0.40f].CGColor;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (b.size.width <= 0.0f) return;

    NSArray *specs = [MGAppIconGridView availableIconSpecs];
    NSInteger cols = (b.size.width >= 480.0f) ? 5 : 4;
    CGFloat sideInset = 8.0f;
    CGFloat availW = MAX(100.0f, b.size.width - sideInset * 2.0f);
    CGFloat colW = floorf(availW / (CGFloat)cols);
    CGFloat rowH = 102.0f;

    for (NSUInteger i = 0; i < specs.count && i < _itemButtons.count; ++i) {
        NSInteger col = (NSInteger)i % cols;
        NSInteger row = (NSInteger)i / cols;
        CGRect cellR = CGRectMake(sideInset + (CGFloat)col * colW,
                                  6.0f + (CGFloat)row * rowH,
                                  colW, rowH);
        UIButton *btn = [_itemButtons objectAtIndex:i];
        btn.frame = cellR;

        CGFloat iconSz = 63.0f;
        CGRect iconR = CGRectMake(floorf((colW - iconSz) * 0.5f), 11.0f, iconSz, iconSz);
        UIImageView *iv = [_iconViews objectAtIndex:i];
        iv.frame = iconR;

        UIView *bv = [_borderLayers objectAtIndex:i];
        bv.frame = CGRectInset(iconR, -3.0f, -3.0f);

        UILabel *lbl = [_titleLabels objectAtIndex:i];
        lbl.frame = CGRectMake(2.0f, 80.0f, colW - 4.0f, 16.0f);
    }
}

@end

#pragma mark - MGAppIconViewController

static const NSInteger kMGAppIconGridRowTag = 9101;

@interface MGAppIconGridCell : UITableViewCell {
    UIImageView *_cardBgView;
    MGAppIconGridView *_gridView;
}
- (void)bindWithWidth:(CGFloat)w onSelect:(void (^)(NSString *iconName))onSelect;
@end

@implementation MGAppIconGridCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _cardBgView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _cardBgView.userInteractionEnabled = NO;
        [self.contentView addSubview:_cardBgView];

        _gridView = [[MGAppIconGridView alloc] initWithFrame:CGRectZero];
        [self.contentView addSubview:_gridView];
    }
    return self;
}

- (void)dealloc {
    [_cardBgView release];
    [_gridView release];
    [super dealloc];
}

- (void)bindWithWidth:(CGFloat)w onSelect:(void (^)(NSString *iconName))onSelect {
    CGFloat side = MGSetCardSideInset(w);
    CGFloat cardW = MAX(120.0f, w - side * 2.0f);
    CGFloat cardH = [MGAppIconGridView preferredHeightForWidth:cardW];

    _cardBgView.image = [MGBubbleCache settingsCardImageFirst:YES last:YES];
    _cardBgView.frame = CGRectMake(side, 0.0f, cardW, cardH);
    _gridView.frame = _cardBgView.frame;
    _gridView.onSelectIcon = onSelect;
    [_gridView reloadSelection];
}

@end

@implementation MGAppIconViewController

+ (void)applyAppIconNamed:(NSString *)iconName fromController:(MGSetBaseViewController *)controller {
    NSString *norm = iconName.length ? iconName : @"Default";
    [MGTheme setSelectedAppIconName:norm];

    UIApplication *app = [UIApplication sharedApplication];
    SEL supportsSel = NSSelectorFromString(@"supportsAlternateIcons");
    SEL setIconSel = NSSelectorFromString(@"setAlternateIconName:completionHandler:");
    if ([app respondsToSelector:supportsSel] && [app respondsToSelector:setIconSel]) {
        typedef BOOL (*SupportsFn)(id, SEL);
        typedef void (*SetIconFn)(id, SEL, NSString *, void (^)(NSError *));
        BOOL supported = ((SupportsFn)(void *)objc_msgSend)(app, supportsSel);
        if (supported) {
            NSString *altName = [norm isEqualToString:@"Default"] ? nil : norm;
            void (^handler)(NSError *err) = ^(NSError *err) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (err && controller && controller.isViewLoaded) {
                        [controller showToast:[NSString stringWithFormat:@"%@ · %@",
                                               [MGAppIconGridView displayTitleForIconName:norm],
                                               MGSetLoc(@"Icon style saved", @"Стиль иконки сохранён")]];
                    }
                });
            };
            ((SetIconFn)(void *)objc_msgSend)(app, setIconSel, altName, handler);
            return;
        }
    }
    if (controller && controller.isViewLoaded) {
        [controller showToast:[NSString stringWithFormat:@"%@ · %@",
                               [MGAppIconGridView displayTitleForIconName:norm],
                               MGSetLoc(@"iOS 10.3+ required for Home Screen", @"Для смены на экране нужна iOS 10.3+")]];
    }
}

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGSetLoc(@"App Icon", @"Иконка приложения");
        self.showBackButton = YES;
    }
    return self;
}

- (void)rebuildSections {
    [_sections removeAllObjects];
    MGSetSection *sec = [MGSetSection sectionWithHeader:MGSetLoc(@"App Icon", @"Иконка приложения")
                                                 footer:MGSetLoc(@"Choose the home screen icon style for MuraGram Mobile.",
                                                                 @"Выберите стиль иконки MuraGram Mobile для домашнего экрана.")];
    MGSetRow *row = [[[MGSetRow alloc] init] autorelease];
    row.kind = MGSetRowCustom;
    row.tag = kMGAppIconGridRowTag;
    [sec addRow:row];
    [_sections addObject:sec];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= 0 && indexPath.section < (NSInteger)_sections.count) {
        MGSetSection *s = [_sections objectAtIndex:(NSUInteger)indexPath.section];
        if (indexPath.row >= 0 && indexPath.row < (NSInteger)s.rows.count) {
            MGSetRow *r = [s.rows objectAtIndex:(NSUInteger)indexPath.row];
            if (r.kind == MGSetRowCustom && r.tag == kMGAppIconGridRowTag) {
                CGFloat w = tableView.bounds.size.width;
                CGFloat cardW = MAX(120.0f, w - MGSetCardSideInset(w) * 2.0f);
                return [MGAppIconGridView preferredHeightForWidth:cardW];
            }
        }
    }
    return [super tableView:tableView heightForRowAtIndexPath:indexPath];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= 0 && indexPath.section < (NSInteger)_sections.count) {
        MGSetSection *s = [_sections objectAtIndex:(NSUInteger)indexPath.section];
        if (indexPath.row >= 0 && indexPath.row < (NSInteger)s.rows.count) {
            MGSetRow *r = [s.rows objectAtIndex:(NSUInteger)indexPath.row];
            if (r.kind == MGSetRowCustom && r.tag == kMGAppIconGridRowTag) {
                static NSString *cid = @"MGAppIconGridCell";
                MGAppIconGridCell *cell = (MGAppIconGridCell *)[tableView dequeueReusableCellWithIdentifier:cid];
                if (!cell) {
                    cell = [[[MGAppIconGridCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
                }
                __block MGAppIconViewController *weakSelf = self;
                [cell bindWithWidth:tableView.bounds.size.width onSelect:^(NSString *iconName) {
                    [MGAppIconViewController applyAppIconNamed:iconName fromController:weakSelf];
                }];
                return cell;
            }
        }
    }
    return [super tableView:tableView cellForRowAtIndexPath:indexPath];
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"App Icon", @"Иконка приложения");
    [super onLanguageChanged];
}

@end

#pragma mark - Discrete Slider Cell (for Text Size & Brightness Threshold)

@interface MGSliderCardCell : UITableViewCell {
    UIImageView *_cardBgView;
    UILabel *_minLabel;
    UILabel *_maxLabel;
    UILabel *_valueLabel;
    UISlider *_slider;
    BOOL _isDiscrete;
    NSArray *_stepValues;
    NSString *_unitSuffix;
    void (^_onValueChange)(float rawValue, BOOL finished);
}
- (void)configureFirst:(BOOL)isFirst
                  last:(BOOL)isLast
                 width:(CGFloat)w
              minValue:(float)minVal
              maxValue:(float)maxVal
          currentValue:(float)curVal
               enabled:(BOOL)enabled
              discrete:(BOOL)discrete
            stepValues:(NSArray *)steps
              minTitle:(NSString *)minTitle
              maxTitle:(NSString *)maxTitle
            unitSuffix:(NSString *)suffix
            onChange:(void (^)(float value, BOOL finished))onChange;
- (void)refreshValueLabel:(float)val;
@end

@implementation MGSliderCardCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _cardBgView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _cardBgView.userInteractionEnabled = NO;
        [self.contentView addSubview:_cardBgView];

        _minLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _minLabel.backgroundColor = [UIColor clearColor];
        _minLabel.textAlignment = NSTextAlignmentCenter;
        [self.contentView addSubview:_minLabel];

        _maxLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _maxLabel.backgroundColor = [UIColor clearColor];
        _maxLabel.textAlignment = NSTextAlignmentCenter;
        [self.contentView addSubview:_maxLabel];

        _valueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _valueLabel.backgroundColor = [UIColor clearColor];
        _valueLabel.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:_valueLabel];

        _slider = [[UISlider alloc] initWithFrame:CGRectZero];
        [_slider addTarget:self action:@selector(onSliderChanged:) forControlEvents:UIControlEventValueChanged];
        [_slider addTarget:self action:@selector(onSliderEnded:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        [self.contentView addSubview:_slider];
    }
    return self;
}

- (void)dealloc {
    [_cardBgView release];
    [_minLabel release];
    [_maxLabel release];
    [_valueLabel release];
    [_slider release];
    [_stepValues release];
    [_unitSuffix release];
    [_onValueChange release];
    [super dealloc];
}

- (void)configureFirst:(BOOL)isFirst
                  last:(BOOL)isLast
                 width:(CGFloat)w
              minValue:(float)minVal
              maxValue:(float)maxVal
          currentValue:(float)curVal
               enabled:(BOOL)enabled
              discrete:(BOOL)discrete
            stepValues:(NSArray *)steps
              minTitle:(NSString *)minTitle
              maxTitle:(NSString *)maxTitle
            unitSuffix:(NSString *)suffix
            onChange:(void (^)(float value, BOOL finished))onChange {
    _isDiscrete = discrete;
    [_stepValues release];
    _stepValues = [steps retain];
    [_unitSuffix release];
    _unitSuffix = [suffix copy];
    [_onValueChange release];
    _onValueChange = [onChange copy];

    MGTheme *th = [MGTheme current];
    CGFloat side = MGSetCardSideInset(w);
    CGFloat cardW = MAX(120.0f, w - side * 2.0f);
    CGFloat h = 64.0f;

    _cardBgView.image = [MGBubbleCache settingsCardImageFirst:isFirst last:isLast];
    _cardBgView.frame = CGRectMake(side, 0.0f, cardW, h);

    _slider.minimumValue = minVal;
    _slider.maximumValue = maxVal;
    _slider.value = curVal;
    _slider.enabled = enabled;
    _slider.alpha = enabled ? 1.0f : 0.45f;
    if ([_slider respondsToSelector:@selector(setMinimumTrackTintColor:)]) {
        _slider.minimumTrackTintColor = th.accentColor;
    }

    _minLabel.text = minTitle ? minTitle : @"";
    _minLabel.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
    _minLabel.textColor = th.secondaryTextColor;

    _maxLabel.text = maxTitle ? maxTitle : @"";
    _maxLabel.font = [MGPlatform systemFontOfSize:18.0f semibold:YES];
    _maxLabel.textColor = th.primaryTextColor;

    _valueLabel.font = [MGPlatform systemFontOfSize:13.0f semibold:YES];
    _valueLabel.textColor = th.accentColor;
    _valueLabel.hidden = (_unitSuffix.length == 0);
    [self refreshValueLabel:curVal];

    CGFloat innerX = side + 16.0f;
    CGFloat innerR = side + cardW - 16.0f;
    CGFloat minW = minTitle.length ? 26.0f : 0.0f;
    CGFloat maxW = maxTitle.length ? 30.0f : 0.0f;
    CGFloat valW = _valueLabel.hidden ? 0.0f : 44.0f;

    _minLabel.frame = CGRectMake(innerX, 0.0f, minW, h);
    _valueLabel.frame = CGRectMake(innerR - valW, 0.0f, valW, h);
    CGFloat maxX = innerR - valW - (valW > 0.0f ? 6.0f : 0.0f) - maxW;
    _maxLabel.frame = CGRectMake(maxX, 0.0f, maxW, h);

    CGFloat slX = innerX + minW + (minW > 0.0f ? 8.0f : 0.0f);
    CGFloat slRight = maxX - (maxW > 0.0f ? 8.0f : 0.0f);
    _slider.frame = CGRectMake(slX, floorf((h - 32.0f) * 0.5f), MAX(60.0f, slRight - slX), 32.0f);
}

- (void)refreshValueLabel:(float)val {
    if (_isDiscrete && _stepValues.count > 0) {
        NSInteger idx = (NSInteger)lroundf(val);
        if (idx < 0) idx = 0;
        if (idx >= (NSInteger)_stepValues.count) idx = (NSInteger)_stepValues.count - 1;
        float pt = [[_stepValues objectAtIndex:(NSUInteger)idx] floatValue];
        _valueLabel.text = [NSString stringWithFormat:@"%.0f%@", pt, _unitSuffix ? _unitSuffix : @""];
    } else {
        _valueLabel.text = [NSString stringWithFormat:@"%.0f%@", val, _unitSuffix ? _unitSuffix : @""];
    }
}

- (void)onSliderChanged:(UISlider *)sender {
    float val = sender.value;
    if (_isDiscrete) {
        val = (float)lroundf(val);
        sender.value = val;
    }
    [self refreshValueLabel:val];
    if (_onValueChange) {
        _onValueChange(val, NO);
    }
}

- (void)onSliderEnded:(UISlider *)sender {
    float val = sender.value;
    if (_isDiscrete) {
        val = (float)lroundf(val);
        sender.value = val;
    }
    [self refreshValueLabel:val];
    if (_onValueChange) {
        _onValueChange(val, YES);
    }
}

@end

#pragma mark - MGTextSizeViewController

static const NSInteger kMGTextSizeChatSliderTag = 9201;
static const NSInteger kMGTextSizeListSliderTag = 9202;

@interface MGTextSizeViewController () {
    MGChatPreviewView *_preview;
    UISegmentedControl *_modeSwitch;
    BOOL _previewListMode;
    BOOL _isDraggingSlider;
}
@end

@implementation MGTextSizeViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGSetLoc(@"Text Size", @"Размер текста");
        self.showBackButton = YES;
    }
    return self;
}

- (void)dealloc {
    [_preview release];
    [_modeSwitch release];
    [super dealloc];
}

- (UIView *)buildTableHeaderViewForWidth:(CGFloat)w {
    CGFloat side = MGSetCardSideInset(w);
    CGFloat topPad = 8.0f;
    CGFloat cardW = MAX(120.0f, w - side * 2.0f);
    CGFloat cardH = (w <= 320.0f) ? 156.0f : 186.0f;
    CGFloat segH = 30.0f;
    CGFloat totalH = topPad + cardH + 10.0f + segH + 6.0f;

    UIView *container = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, totalH)] autorelease];
    container.backgroundColor = [UIColor clearColor];

    if (!_preview) {
        _preview = [[MGChatPreviewView alloc] initWithFrame:CGRectMake(side, topPad, cardW, cardH)];
    } else {
        [_preview removeFromSuperview];
        _preview.frame = CGRectMake(side, topPad, cardW, cardH);
    }
    _preview.isListMode = _previewListMode;
    _preview.layer.cornerRadius = 26.0f;
    _preview.layer.masksToBounds = YES;
    [_preview reloadPreview];
    [container addSubview:_preview];

    if (!_modeSwitch) {
        NSArray *items = [NSArray arrayWithObjects:
                          MGSetLoc(@"Chat", @"Чат"),
                          MGSetLoc(@"Chat List", @"Список чатов"), nil];
        _modeSwitch = [[UISegmentedControl alloc] initWithItems:items];
        [_modeSwitch addTarget:self action:@selector(onModeSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    } else {
        [_modeSwitch removeFromSuperview];
        [_modeSwitch setTitle:MGSetLoc(@"Chat", @"Чат") forSegmentAtIndex:0];
        [_modeSwitch setTitle:MGSetLoc(@"Chat List", @"Список чатов") forSegmentAtIndex:1];
    }
    _modeSwitch.selectedSegmentIndex = _previewListMode ? 1 : 0;
    if ([_modeSwitch respondsToSelector:@selector(setTintColor:)]) {
        _modeSwitch.tintColor = [MGTheme current].accentColor;
    }
    _modeSwitch.frame = CGRectMake(side, topPad + cardH + 10.0f, cardW, segH);
    [container addSubview:_modeSwitch];

    return container;
}

- (void)onModeSwitchChanged:(UISegmentedControl *)sender {
    _previewListMode = (sender.selectedSegmentIndex == 1);
    if (_preview) {
        _preview.isListMode = _previewListMode;
    }
}

- (NSInteger)stepIndexForFontSize:(CGFloat)size {
    NSArray *steps = [MGTheme fontSizeSteps];
    NSInteger bestIdx = 3;
    CGFloat bestDiff = 1000.0f;
    for (NSInteger i = 0; i < (NSInteger)steps.count; ++i) {
        CGFloat v = [[steps objectAtIndex:(NSUInteger)i] floatValue];
        CGFloat d = (CGFloat)fabs((double)(size - v));
        if (d < bestDiff) {
            bestDiff = d;
            bestIdx = i;
        }
    }
    return bestIdx;
}

- (void)rebuildSections {
    [_sections removeAllObjects];

    BOOL useSys = [MGTheme useSystemFontSize];
    __block MGTextSizeViewController *weakSelf = self;

    MGSetSection *sysSec = [MGSetSection sectionWithHeader:nil
                                                    footer:MGSetLoc(@"Use the system dynamic text size configured in iOS Accessibility settings.",
                                                                    @"Использовать системный размер шрифта из настроек iOS.")];
    [sysSec addRow:[MGSetRow toggle:MGSetLoc(@"Use System Text Size", @"Системный размер")
                                 on:useSys
                           onSwitch:^(BOOL on) {
        [MGTheme setUseSystemFontSize:on];
        if (weakSelf && weakSelf->_preview) {
            [weakSelf->_preview reloadPreview];
        }
    }]];
    [_sections addObject:sysSec];

    NSString *chatHdr = [NSString stringWithFormat:@"%@ · %.0f pt",
                         MGSetLoc(@"Chat Text Size", @"Текст в чатах"),
                         [MGTheme chatFontSize]];
    MGSetSection *chatSec = [MGSetSection sectionWithHeader:chatHdr footer:nil];
    MGSetRow *chatSliderRow = [[[MGSetRow alloc] init] autorelease];
    chatSliderRow.kind = MGSetRowCustom;
    chatSliderRow.tag = kMGTextSizeChatSliderTag;
    [chatSec addRow:chatSliderRow];
    [_sections addObject:chatSec];

    NSString *listHdr = [NSString stringWithFormat:@"%@ · %.0f pt",
                         MGSetLoc(@"Chat List Text Size", @"Текст в списке чатов"),
                         [MGTheme listFontSize]];
    MGSetSection *listSec = [MGSetSection sectionWithHeader:listHdr footer:nil];
    MGSetRow *listSliderRow = [[[MGSetRow alloc] init] autorelease];
    listSliderRow.kind = MGSetRowCustom;
    listSliderRow.tag = kMGTextSizeListSliderTag;
    [listSec addRow:listSliderRow];
    [_sections addObject:listSec];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= 0 && indexPath.section < (NSInteger)_sections.count) {
        MGSetSection *s = [_sections objectAtIndex:(NSUInteger)indexPath.section];
        if (indexPath.row >= 0 && indexPath.row < (NSInteger)s.rows.count) {
            MGSetRow *r = [s.rows objectAtIndex:(NSUInteger)indexPath.row];
            if (r.kind == MGSetRowCustom) return 64.0f;
        }
    }
    return [super tableView:tableView heightForRowAtIndexPath:indexPath];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= 0 && indexPath.section < (NSInteger)_sections.count) {
        MGSetSection *s = [_sections objectAtIndex:(NSUInteger)indexPath.section];
        if (indexPath.row >= 0 && indexPath.row < (NSInteger)s.rows.count) {
            MGSetRow *r = [s.rows objectAtIndex:(NSUInteger)indexPath.row];
            if (r.kind == MGSetRowCustom) {
                static NSString *cid = @"MGTextSizeSliderCell";
                MGSliderCardCell *cell = (MGSliderCardCell *)[tableView dequeueReusableCellWithIdentifier:cid];
                if (!cell) {
                    cell = [[[MGSliderCardCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
                }
                NSArray *steps = [MGTheme fontSizeSteps];
                BOOL isChat = (r.tag == kMGTextSizeChatSliderTag);
                CGFloat curSz = isChat ? [MGTheme rawChatFontSize] : [MGTheme rawListFontSize];
                NSInteger curIdx = [self stepIndexForFontSize:curSz];
                BOOL enabled = ![MGTheme useSystemFontSize];
                __block MGTextSizeViewController *weakSelf = self;

                [cell configureFirst:YES
                                last:YES
                               width:tableView.bounds.size.width
                            minValue:0.0f
                            maxValue:(float)(steps.count - 1)
                        currentValue:(float)curIdx
                             enabled:enabled
                            discrete:YES
                          stepValues:steps
                            minTitle:@"Aa"
                            maxTitle:@"Aa"
                          unitSuffix:@" pt"
                            onChange:^(float value, BOOL finished) {
                    if (!weakSelf) return;
                    NSInteger idx = (NSInteger)lroundf(value);
                    if (idx < 0) idx = 0;
                    if (idx >= (NSInteger)steps.count) idx = (NSInteger)steps.count - 1;
                    CGFloat pt = [[steps objectAtIndex:(NSUInteger)idx] floatValue];

                    weakSelf->_isDraggingSlider = !finished;
                    weakSelf->_previewListMode = !isChat;
                    if (weakSelf->_modeSwitch) {
                        weakSelf->_modeSwitch.selectedSegmentIndex = isChat ? 0 : 1;
                    }
                    if (isChat) {
                        [MGTheme setChatFontSize:pt];
                    } else {
                        [MGTheme setListFontSize:pt];
                    }
                    if (weakSelf->_preview) {
                        weakSelf->_preview.isListMode = !isChat;
                        [weakSelf->_preview reloadPreview];
                    }
                    if (finished) {
                        [weakSelf rebuildSections];
                        [weakSelf->_tableView reloadData];
                    }
                }];
                return cell;
            }
        }
    }
    return [super tableView:tableView cellForRowAtIndexPath:indexPath];
}

- (void)applyTheme {
    if (_isDraggingSlider) {
        if (_preview) [_preview reloadPreview];
        return;
    }
    [self rebuildSections];
    [super applyTheme];
    if (_preview) [_preview reloadPreview];
    if (_modeSwitch && [_modeSwitch respondsToSelector:@selector(setTintColor:)]) {
        _modeSwitch.tintColor = [MGTheme current].accentColor;
    }
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Text Size", @"Размер текста");
    [super onLanguageChanged];
}

@end

#pragma mark - MGAutoNightViewController

static const NSInteger kMGBrightnessSliderTag = 9301;

@interface MGAutoNightViewController () {
    BOOL _isDraggingSlider;
}
@end

@implementation MGAutoNightViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGSetLoc(@"Auto-Night Mode", @"Автоночной режим");
        self.showBackButton = YES;
    }
    return self;
}

- (void)selectMode:(MGAutoNightMode)mode {
    BOOL wasDark = [MGTheme isNightMode];
    [MGTheme setAutoNightMode:mode];
    if (wasDark != [MGTheme isNightMode]) {
        /* Note: crossfade snapshot is best triggered right before change; evaluate below */
    }
    [self rebuildSections];
    [_tableView reloadData];
}

- (void)switchModeWithTransition:(MGAutoNightMode)mode {
    [MGTheme animateThemeTransitionInWindow:self.view.window];
    [MGTheme setAutoNightMode:mode];
    [self rebuildSections];
    [_tableView reloadData];
}

- (void)presentTimePickerForFrom:(BOOL)isFrom {
    NSMutableArray *opts = [NSMutableArray arrayWithCapacity:24];
    for (NSInteger h = 0; h < 24; ++h) {
        [opts addObject:[NSString stringWithFormat:@"%02ld:00", (long)h]];
    }
    NSInteger curMins = isFrom ? [MGTheme autoNightFromMinutes] : [MGTheme autoNightToMinutes];
    NSInteger selIdx = (curMins / 60) % 24;
    if (selIdx < 0) selIdx = 0;

    __block MGAutoNightViewController *weakSelf = self;
    [self showOptionSheetTitle:(isFrom ? MGSetLoc(@"From", @"С") : MGSetLoc(@"To", @"До"))
                       options:opts
                      selected:selIdx
                      onSelect:^(NSInteger index) {
        if (index < 0 || index >= 24) return;
        [MGTheme animateThemeTransitionInWindow:weakSelf.view.window];
        if (isFrom) {
            [MGTheme setAutoNightFromMinutes:index * 60];
        } else {
            [MGTheme setAutoNightToMinutes:index * 60];
        }
        [weakSelf rebuildSections];
        [weakSelf->_tableView reloadData];
    }];
}

- (void)rebuildSections {
    [_sections removeAllObjects];

    MGAutoNightMode mode = [MGTheme autoNightMode];
    BOOL hasSystem = [MGPlatform isAtLeastIOS:13 minor:0];
    __block MGAutoNightViewController *weakSelf = self;

    MGSetSection *modeSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Mode", @"Режим") footer:nil];
    if (hasSystem) {
        [modeSec addRow:[MGSetRow check:MGSetLoc(@"System", @"Системный")
                                checked:(mode == MGAutoNightSystem)
                                  onTap:^{
            [weakSelf switchModeWithTransition:MGAutoNightSystem];
        }]];
    }
    [modeSec addRow:[MGSetRow check:MGSetLoc(@"Disabled", @"Выключен")
                            checked:(mode == MGAutoNightOff)
                              onTap:^{
        [weakSelf switchModeWithTransition:MGAutoNightOff];
    }]];
    [modeSec addRow:[MGSetRow check:MGSetLoc(@"Scheduled", @"По расписанию")
                            checked:(mode == MGAutoNightScheduled)
                              onTap:^{
        [weakSelf switchModeWithTransition:MGAutoNightScheduled];
    }]];
    [modeSec addRow:[MGSetRow check:MGSetLoc(@"Automatic", @"Автоматически")
                            checked:(mode == MGAutoNightAutomatic)
                              onTap:^{
        [weakSelf switchModeWithTransition:MGAutoNightAutomatic];
    }]];
    [_sections addObject:modeSec];

    if (mode == MGAutoNightScheduled) {
        MGSetSection *schedSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Schedule", @"Расписание")
                                                          footer:MGSetLoc(@"Dark theme will turn on automatically during the selected hours.",
                                                                          @"Ночная тема будет автоматически включаться в указанные часы.")];
        MGSetRow *fromRow = [MGSetRow disclosure:MGSetLoc(@"From", @"С")
                                          detail:MGFormatMinutes([MGTheme autoNightFromMinutes])
                                           onTap:^{
            [weakSelf presentTimePickerForFrom:YES];
        }];
        MGSetRow *toRow = [MGSetRow disclosure:MGSetLoc(@"To", @"До")
                                        detail:MGFormatMinutes([MGTheme autoNightToMinutes])
                                         onTap:^{
            [weakSelf presentTimePickerForFrom:NO];
        }];
        [schedSec addRow:fromRow];
        [schedSec addRow:toRow];
        [_sections addObject:schedSec];
    } else if (mode == MGAutoNightAutomatic) {
        int pct = (int)lroundf([MGTheme autoNightBrightnessThreshold] * 100.0f);
        int curScreenPct = (int)lroundf((float)[UIScreen mainScreen].brightness * 100.0f);
        NSString *footer = MGSetIsRu()
            ? [NSString stringWithFormat:@"Ночная тема включится автоматически, если яркость экрана опустится ниже %d%% (сейчас %d%%).", pct, curScreenPct]
            : [NSString stringWithFormat:@"Dark theme will automatically turn on when screen brightness is below %d%% (current %d%%).", pct, curScreenPct];
        MGSetSection *autoSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Brightness Threshold", @"Порог яркости")
                                                         footer:footer];
        MGSetRow *sliderRow = [[[MGSetRow alloc] init] autorelease];
        sliderRow.kind = MGSetRowCustom;
        sliderRow.tag = kMGBrightnessSliderTag;
        [autoSec addRow:sliderRow];
        [_sections addObject:autoSec];
    }
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= 0 && indexPath.section < (NSInteger)_sections.count) {
        MGSetSection *s = [_sections objectAtIndex:(NSUInteger)indexPath.section];
        if (indexPath.row >= 0 && indexPath.row < (NSInteger)s.rows.count) {
            MGSetRow *r = [s.rows objectAtIndex:(NSUInteger)indexPath.row];
            if (r.kind == MGSetRowCustom && r.tag == kMGBrightnessSliderTag) return 64.0f;
        }
    }
    return [super tableView:tableView heightForRowAtIndexPath:indexPath];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= 0 && indexPath.section < (NSInteger)_sections.count) {
        MGSetSection *s = [_sections objectAtIndex:(NSUInteger)indexPath.section];
        if (indexPath.row >= 0 && indexPath.row < (NSInteger)s.rows.count) {
            MGSetRow *r = [s.rows objectAtIndex:(NSUInteger)indexPath.row];
            if (r.kind == MGSetRowCustom && r.tag == kMGBrightnessSliderTag) {
                static NSString *cid = @"MGBrightnessSliderCell";
                MGSliderCardCell *cell = (MGSliderCardCell *)[tableView dequeueReusableCellWithIdentifier:cid];
                if (!cell) {
                    cell = [[[MGSliderCardCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
                }
                float pct = roundf([MGTheme autoNightBrightnessThreshold] * 100.0f);
                __block MGAutoNightViewController *weakSelf = self;
                [cell configureFirst:YES
                                last:YES
                               width:tableView.bounds.size.width
                            minValue:0.0f
                            maxValue:100.0f
                        currentValue:pct
                             enabled:YES
                            discrete:NO
                          stepValues:nil
                            minTitle:@"0%"
                            maxTitle:@"100%"
                          unitSuffix:@"%"
                            onChange:^(float value, BOOL finished) {
                    if (!weakSelf) return;
                    weakSelf->_isDraggingSlider = !finished;
                    [MGTheme setAutoNightBrightnessThreshold:(value / 100.0f)];
                    if (finished) {
                        [weakSelf rebuildSections];
                        [weakSelf->_tableView reloadData];
                    }
                }];
                return cell;
            }
        }
    }
    return [super tableView:tableView cellForRowAtIndexPath:indexPath];
}

- (void)applyTheme {
    if (_isDraggingSlider) return;
    [self rebuildSections];
    [super applyTheme];
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Auto-Night Mode", @"Автоночной режим");
    [super onLanguageChanged];
}

@end

#pragma mark - MGAnimationsSettingsViewController

@implementation MGAnimationsSettingsViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGSetLoc(@"Animations", @"Анимации");
        self.showBackButton = YES;
    }
    return self;
}

- (void)rebuildSections {
    [_sections removeAllObjects];

    BOOL powerSaving = [MGTheme powerSavingEnabled];
    BOOL sysReduce = MGIsReduceMotionEnabled();
    BOOL itemsEnabled = !powerSaving;
    __block MGAnimationsSettingsViewController *weakSelf = self;

    MGSetSection *psSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Power Saving", @"Энергосбережение")
                                                   footer:MGSetLoc(@"Enable Power Saving to disable animations and autoplay across the app.",
                                                                   @"Включите режим энергосбережения, чтобы отключить анимации и автовоспроизведение.")];
    MGSetRow *psRow = [MGSetRow toggle:MGSetLoc(@"Reduce Motion / Power Saving", @"Энергосбережение")
                                    on:powerSaving
                              onSwitch:^(BOOL on) {
        [MGTheme setPowerSavingEnabled:on];
        [weakSelf rebuildSections];
        [weakSelf->_tableView reloadData];
    }];
    psRow.hasIcon = YES;
    psRow.icon = MGIconMoon;
    psRow.iconColor = MGDetailRGB(0xFF9F0A);
    [psSec addRow:psRow];
    [_sections addObject:psSec];

    NSString *optFooter = sysReduce
        ? MGSetLoc(@"iOS Reduce Motion is currently enabled in System Accessibility settings.",
                   @"Системное «Уменьшение движения» включено в настройках универсального доступа iOS.")
        : nil;
    MGSetSection *optSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Power Saving Options", @"Параметры анимации")
                                                    footer:optFooter];

    MGSetRow *animRow = [MGSetRow toggle:MGSetLoc(@"Interface Animations", @"Анимации интерфейса")
                                      on:(itemsEnabled && !sysReduce && [MGTheme rawAnimationsEnabled])
                                onSwitch:^(BOOL on) {
        [MGTheme setAnimationsEnabled:on];
    }];
    animRow.disabled = !itemsEnabled || sysReduce;
    animRow.hasIcon = YES;
    animRow.icon = MGIconGradient;
    animRow.iconColor = MGDetailRGB(0xAF52DE);
    [optSec addRow:animRow];

    MGSetRow *gifRow = [MGSetRow toggle:MGSetLoc(@"Autoplay GIFs", @"Автовоспроизведение GIF")
                                     on:(itemsEnabled && [MGTheme rawAutoplayGifs])
                               onSwitch:^(BOOL on) {
        [MGTheme setAutoplayGifs:on];
    }];
    gifRow.disabled = !itemsEnabled;
    gifRow.hasIcon = YES;
    gifRow.icon = MGIconPlay;
    gifRow.iconColor = MGDetailRGB(0x0088FF);
    [optSec addRow:gifRow];

    MGSetRow *vidRow = [MGSetRow toggle:MGSetLoc(@"Autoplay Videos", @"Автовоспроизведение видео")
                                     on:(itemsEnabled && [MGTheme rawAutoplayVideos])
                               onSwitch:^(BOOL on) {
        [MGTheme setAutoplayVideos:on];
    }];
    vidRow.disabled = !itemsEnabled;
    vidRow.hasIcon = YES;
    vidRow.icon = MGIconVideoCall;
    vidRow.iconColor = MGDetailRGB(0x5856D6);
    [optSec addRow:vidRow];

    MGSetRow *stkRow = [MGSetRow toggle:MGSetLoc(@"Loop Stickers", @"Зацикливать стикеры")
                                     on:(itemsEnabled && [MGTheme rawLoopStickers])
                               onSwitch:^(BOOL on) {
        [MGTheme setLoopStickers:on];
    }];
    stkRow.disabled = !itemsEnabled;
    stkRow.hasIcon = YES;
    stkRow.icon = MGIconEmoji;
    stkRow.iconColor = MGDetailRGB(0x34C759);
    [optSec addRow:stkRow];

    MGSetRow *emjRow = [MGSetRow toggle:MGSetLoc(@"Loop Animated Emoji", @"Зацикливать эмодзи")
                                     on:(itemsEnabled && [MGTheme rawLoopEmoji])
                               onSwitch:^(BOOL on) {
        [MGTheme setLoopEmoji:on];
    }];
    emjRow.disabled = !itemsEnabled;
    emjRow.hasIcon = YES;
    emjRow.icon = MGIconEmoji;
    emjRow.iconColor = MGDetailRGB(0x32ADE6);
    [optSec addRow:emjRow];

    [_sections addObject:optSec];
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Animations", @"Анимации");
    [super onLanguageChanged];
}

@end
