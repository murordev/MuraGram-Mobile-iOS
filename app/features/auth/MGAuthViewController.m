#import "MGAuthViewController.h"
#import "MGAnimation.h"
#import "MGIconCatalog.h"
#import "MGLiquidGlassView.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGTheme.h"
#import <QuartzCore/QuartzCore.h>
#include <time.h>
#include "mg_qr.h"

typedef enum MGAuthStep {
    MGAuthStepSplash = 0,
    MGAuthStepPhone,
    MGAuthStepCountrySelect,
    MGAuthStepCode,
    MGAuthStepPassword,
    MGAuthStepQR
} MGAuthStep;

@interface MGCountryItem : NSObject
@property (nonatomic, copy) NSString *code;
@property (nonatomic, copy) NSString *countryId;
@property (nonatomic, copy) NSString *pattern;
@property (nonatomic, copy) NSString *name;
@end

@implementation MGCountryItem
@synthesize code = _code, countryId = _countryId, pattern = _pattern, name = _name;
- (void)dealloc {
    [_code release];
    [_countryId release];
    [_pattern release];
    [_name release];
    [super dealloc];
}
@end

@interface MGAuthViewController () <UIScrollViewDelegate, UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate> {
    MGAuthStep _step;

    /* Splash / RMIntro */
    UIView *_splashContainer;
    UIImageView *_sphereView;
    UIImageView *_planeView;
    UIScrollView *_introPager;
    UIPageControl *_introPageControl;
    UIButton *_startMessagingButton;
    UIButton *_altLangButton;
    NSTimer *_introPlaneTimer;
    CGFloat _introPlaneAngle;

    /* Top navigation controls */
    MGLiquidGlassView *_navBackPill;
    UIButton *_navBackButton;

    /* Auth steps container (Phone, Code, 2FA, QR, Country) */
    UIScrollView *_scrollContainer;
    UILabel *_headerTitleLabel;
    UILabel *_headerSubtitleLabel;

    /* Phone Entry Mode (from AuthorizationSequencePhoneEntryControllerNode) */
    UIView *_phoneCard;
    UIButton *_countryPickerButton;
    UILabel *_countryTitleLabel;
    UIImageView *_countryArrow;
    UIView *_phoneDivider;
    UILabel *_countryCodePrefixLabel;
    UITextField *_countryCodeField;
    UIView *_codeNumberDivider;
    UITextField *_phoneNumberField;

    /* Code Entry Mode */
    UIView *_codeDigitsContainer;
    NSMutableArray *_codeDigitBoxes;
    UITextField *_hiddenCodeInput;
    NSInteger _expectedCodeLength;

    /* Password Entry Mode */
    UIView *_passwordCard;
    UITextField *_passwordField;

    /* Action buttons */
    UIButton *_continueButton;
    UIActivityIndicatorView *_continueSpinner;
    UIButton *_qrSwitchButton;
    UIButton *_resendCodeButton;
    BOOL _resendingCode;

    /* QR Code screen */
    UIView *_qrContainer;
    UIImageView *_qrImageView;
    UIView *_qrCenterCircle;
    UIImageView *_qrCenterPlane;
    UILabel *_qrInstructionLabel;
    NSTimer *_qrRefreshTimer;
    NSString *_activeQrUrl;
    int32_t _qrExpiresAt;

    /* Country selection table (AuthorizationSequenceCountrySelectionController) */
    UIView *_countrySelectContainer;
    MGLiquidGlassView *_countrySearchPill;
    UIImageView *_countrySearchLoupe;
    UITextField *_countrySearchField;
    UITableView *_countryTableView;
    NSArray *_allCountries;
    NSArray *_filteredCountries;
    MGCountryItem *_selectedCountry;

    UILabel *_inlineErrorLabel;
    NSString *_registeredPhoneCodeHash;
    CGFloat _activeKeyboardHeight;
    BOOL _lastBuiltIntroNarrow;
}
@end

@implementation MGAuthViewController

- (void)dealloc {
    [self stopIntroTimer];
    [self stopQrPolling];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_splashContainer release];
    [_sphereView release];
    [_planeView release];
    [_introPager release];
    [_introPageControl release];
    [_startMessagingButton release];
    [_altLangButton release];
    [_navBackPill release];
    [_navBackButton release];
    [_scrollContainer release];
    [_headerTitleLabel release];
    [_headerSubtitleLabel release];
    [_phoneCard release];
    [_countryPickerButton release];
    [_countryTitleLabel release];
    [_countryArrow release];
    [_phoneDivider release];
    [_countryCodePrefixLabel release];
    [_countryCodeField release];
    [_codeNumberDivider release];
    [_phoneNumberField release];
    [_codeDigitsContainer release];
    [_codeDigitBoxes release];
    [_hiddenCodeInput release];
    [_passwordCard release];
    [_passwordField release];
    [_continueButton release];
    [_continueSpinner release];
    [_qrSwitchButton release];
    [_resendCodeButton release];
    [_qrContainer release];
    [_qrImageView release];
    [_qrCenterCircle release];
    [_qrCenterPlane release];
    [_qrInstructionLabel release];
    [_activeQrUrl release];
    [_countrySelectContainer release];
    [_countrySearchPill release];
    [_countrySearchLoupe release];
    [_countrySearchField release];
    [_countryTableView release];
    [_allCountries release];
    [_filteredCountries release];
    [_selectedCountry release];
    [_inlineErrorLabel release];
    [_registeredPhoneCodeHash release];
    [super dealloc];
}

static const char *kEmbeddedPhoneCountries =
"7;RU;XXX XXX-XX-XX;Россия\n"
"1;US;XXX XXX-XXXX;USA\n"
"380;UA;XX XXX-XX-XX;Україна\n"
"375;BY;XX XXX-XX-XX;Беларусь\n"
"7;KZ;XXX XXX-XX-XX;Казахстан\n"
"998;UZ;XX XXX-XXXX;O'zbekiston\n"
"994;AZ;XX XXX-XX-XX;Azərbaycan\n"
"374;AM;XX XXX-XXX;Հայաստան\n"
"995;GE;XXX XX-XX-XX;საქართველო\n"
"992;TJ;XX XXX-XXXX;Тоҷикистон\n"
"996;KG;XXX XX-XX-XX;Кыргызстан\n"
"993;TM;X XX-XX-XX;Türkmenistan\n"
"373;MD;XX XXX-XXX;Moldova\n"
"371;LV;XX XXX-XXX;Latvija\n"
"370;LT;XXX XX-XXX;Lietuva\n"
"372;EE;XXXX XXXX;Eesti\n"
"49;DE;XXX XXXXXXXX;Deutschland\n"
"44;GB;XXXX XXXXXX;United Kingdom\n"
"33;FR;X XX XX XX XX;France\n"
"39;IT;XXX XXX XXXX;Italia\n"
"34;ES;XXX XX XX XX;España\n"
"90;TR;XXX XXX XX XX;Türkiye\n"
"971;AE;XX XXX XXXX;United Arab Emirates\n"
"972;IL;XX XXX-XXXX;Israel\n"
"86;CN;XXX XXXX XXXX;China\n";

- (void)loadCountriesDatabase {
    if (_allCountries && _allCountries.count > 0) return;
    NSString *path = [[NSBundle mainBundle] pathForResource:@"PhoneCountries" ofType:@"txt"];
    if (!path) {
        path = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:@"PhoneCountries.txt"];
    }
    if (!path || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        path = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"PhoneCountries.txt"];
    }
    NSString *content = (path && [[NSFileManager defaultManager] fileExistsAtPath:path])
        ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL]
        : nil;
    if (!content.length) {
        content = [NSString stringWithUTF8String:kEmbeddedPhoneCountries];
    }
    NSMutableArray *arr = [NSMutableArray array];
    if (content.length) {
        NSArray *lines = [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
        for (NSString *line in lines) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (!trimmed.length) continue;
            NSArray *parts = [trimmed componentsSeparatedByString:@";"];
            if (parts.count >= 4) {
                MGCountryItem *item = [[MGCountryItem alloc] init];
                item.code = [parts objectAtIndex:0];
                item.countryId = [parts objectAtIndex:1];
                item.pattern = [parts objectAtIndex:2];
                item.name = [parts objectAtIndex:3];
                [arr addObject:item];
                [item release];
            }
        }
    }
    [arr sortUsingComparator:^NSComparisonResult(MGCountryItem *a, MGCountryItem *b) {
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
    _allCountries = [arr retain];
    _filteredCountries = [arr retain];

    /* Default country: detect by locale or fallback to RU/US */
    NSLocale *loc = [NSLocale currentLocale];
    NSString *countryCode = [loc objectForKey:NSLocaleCountryCode];
    for (MGCountryItem *it in _allCountries) {
        if ([it.countryId isEqualToString:countryCode]) {
            _selectedCountry = [it retain];
            break;
        }
    }
    if (!_selectedCountry && _allCountries.count > 0) {
        for (MGCountryItem *it in _allCountries) {
            if ([it.code isEqualToString:@"7"] || [it.code isEqualToString:@"1"]) {
                _selectedCountry = [it retain];
                break;
            }
        }
    }
    if (!_selectedCountry && _allCountries.count > 0) {
        _selectedCountry = [[_allCountries objectAtIndex:0] retain];
    }
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (NSUInteger)supportedInterfaceOrientations {
    return [MGPlatform isPad] ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskPortrait;
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)toInterfaceOrientation {
    if ([MGPlatform isPad]) return YES;
    return toInterfaceOrientation == UIInterfaceOrientationPortrait;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [MGPlatform enableFullScreenLayoutForViewController:self];
    [self loadCountriesDatabase];
    _step = MGAuthStepSplash;

    MGTheme *th = [MGTheme current];
    self.view.backgroundColor = th.backgroundColor;

    /* 1. Splash Screen Container (RMIntro) */
    _splashContainer = [[UIView alloc] initWithFrame:self.view.bounds];
    _splashContainer.backgroundColor = th.backgroundColor;
    _splashContainer.opaque = YES;
    [self.view addSubview:_splashContainer];

    _sphereView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _sphereView.contentMode = UIViewContentModeScaleAspectFit;
    _sphereView.backgroundColor = [UIColor clearColor];
    _sphereView.opaque = NO;
    UIImage *sph = [UIImage imageNamed:@"MuraGram__Card"];
    if (!sph) sph = [UIImage imageNamed:@"telegram_sphere@2x.png"];
    if (!sph) sph = [UIImage imageNamed:@"telegram_sphere.png"];
    _sphereView.image = sph;
    [_splashContainer addSubview:_sphereView];

    _planeView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _planeView.contentMode = UIViewContentModeScaleAspectFit;
    _planeView.backgroundColor = [UIColor clearColor];
    _planeView.opaque = NO;
    UIImage *pln = [UIImage imageNamed:@"telegram_plane1@2x.png"];
    if (!pln) pln = [UIImage imageNamed:@"telegram_plane1.png"];
    _planeView.image = pln;
    /* Новый логотип уже содержит "самолётик", отдельный вращающийся самолёт не нужен. */
    _planeView.hidden = (sph != nil);
    [_sphereView addSubview:_planeView];

    _introPager = [[UIScrollView alloc] initWithFrame:CGRectZero];
    _introPager.pagingEnabled = YES;
    _introPager.delegate = self;
    _introPager.showsHorizontalScrollIndicator = NO;
    _introPager.showsVerticalScrollIndicator = NO;
    _introPager.alwaysBounceVertical = NO;
    if ([_introPager respondsToSelector:@selector(setDirectionalLockEnabled:)]) {
        _introPager.directionalLockEnabled = YES;
    }
    _introPager.backgroundColor = [UIColor clearColor];
    _introPager.opaque = NO;
    [_splashContainer addSubview:_introPager];

    _introPageControl = [[UIPageControl alloc] initWithFrame:CGRectZero];
    _introPageControl.numberOfPages = 6;
    _introPageControl.currentPage = 0;
    _introPageControl.userInteractionEnabled = NO;
    _introPageControl.backgroundColor = [UIColor clearColor];
    _introPageControl.opaque = NO;
    if ([_introPageControl respondsToSelector:@selector(setPageIndicatorTintColor:)]) {
        _introPageControl.pageIndicatorTintColor = th.isDark
            ? [UIColor colorWithRed:0x5E/255.0f green:0x5E/255.0f blue:0x5E/255.0f alpha:1.0f]
            : [UIColor colorWithRed:0xD9/255.0f green:0xD9/255.0f blue:0xD9/255.0f alpha:1.0f];
        _introPageControl.currentPageIndicatorTintColor = th.accentColor;
    }
    [_splashContainer addSubview:_introPageControl];

    /* SolidRoundedButtonNode v13.5 spec: height 50pt, cornerRadius 25pt (pill) */
    _startMessagingButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _startMessagingButton.backgroundColor = th.accentColor;
    _startMessagingButton.layer.cornerRadius = 25.0f;
    [_startMessagingButton setTitle:MGLoc(@"Auth.StartMessaging") forState:UIControlStateNormal];
    [_startMessagingButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _startMessagingButton.titleLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
    [_startMessagingButton addTarget:self action:@selector(onStartMessagingTap) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_startMessagingButton targetView:_startMessagingButton];
    [_splashContainer addSubview:_startMessagingButton];

    _altLangButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _altLangButton.titleLabel.font = [MGPlatform systemFontOfSize:18.0f bold:NO];
    [_altLangButton setTitleColor:th.accentColor forState:UIControlStateNormal];
    [_altLangButton addTarget:self action:@selector(onAltLanguageTap) forControlEvents:UIControlEventTouchUpInside];
    [_splashContainer addSubview:_altLangButton];

    /* 2. Top Navigation Back Floating Glass Circle (44x44pt, pillShape=YES) */
    _navBackPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _navBackPill.pillShape = YES;
    _navBackPill.cornerRadius = 22.0f;
    _navBackPill.hidden = YES;
    [self.view addSubview:_navBackPill];

    _navBackButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [MGIconCatalog applyIcon:MGIconBack size:20.0f color:th.primaryTextColor toButton:_navBackButton];
    [_navBackButton addTarget:self action:@selector(onNavBackTap) forControlEvents:UIControlEventTouchUpInside];
    [_navBackPill.contentView addSubview:_navBackButton];
    [MGAnimation attachPressBounceToButton:_navBackButton targetView:_navBackPill];

    /* 3. Auth Form Scroll Container */
    _scrollContainer = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    _scrollContainer.alwaysBounceVertical = YES;
    _scrollContainer.hidden = YES;
    [MGPlatform disableAutomaticInsetsForScrollView:_scrollContainer inViewController:self];
    [self.view addSubview:_scrollContainer];

    UITapGestureRecognizer *tapDismiss = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onDismissKeyboard)];
    tapDismiss.cancelsTouchesInView = NO;
    [_scrollContainer addGestureRecognizer:tapDismiss];
    [tapDismiss release];

    _headerTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _headerTitleLabel.textAlignment = NSTextAlignmentCenter;
    _headerTitleLabel.font = [MGPlatform systemFontOfSize:28.0f bold:YES];
    _headerTitleLabel.textColor = th.primaryTextColor;
    _headerTitleLabel.backgroundColor = [UIColor clearColor];
    _headerTitleLabel.adjustsFontSizeToFitWidth = YES;
    [_scrollContainer addSubview:_headerTitleLabel];

    _headerSubtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _headerSubtitleLabel.textAlignment = NSTextAlignmentCenter;
    _headerSubtitleLabel.font = [MGPlatform systemFontOfSize:17.0f bold:NO];
    _headerSubtitleLabel.textColor = th.primaryTextColor;
    _headerSubtitleLabel.numberOfLines = 0;
    _headerSubtitleLabel.backgroundColor = [UIColor clearColor];
    [_scrollContainer addSubview:_headerSubtitleLabel];

    /* Phone Entry (borderless hairline PhoneAndCountryNode matching AuthorizationUI) */
    _phoneCard = [[UIView alloc] initWithFrame:CGRectZero];
    _phoneCard.backgroundColor = [UIColor clearColor];
    UIView *phoneTopLine = [[UIView alloc] initWithFrame:CGRectZero];
    phoneTopLine.tag = 901;
    phoneTopLine.backgroundColor = th.separatorColor;
    [_phoneCard addSubview:phoneTopLine];
    [phoneTopLine release];
    UIView *phoneBottomLine = [[UIView alloc] initWithFrame:CGRectZero];
    phoneBottomLine.tag = 902;
    phoneBottomLine.backgroundColor = th.separatorColor;
    [_phoneCard addSubview:phoneBottomLine];
    [phoneBottomLine release];
    [_scrollContainer addSubview:_phoneCard];

    _countryPickerButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _countryPickerButton.backgroundColor = [UIColor clearColor];
    [_countryPickerButton addTarget:self action:@selector(onOpenCountrySelect) forControlEvents:UIControlEventTouchUpInside];
    [_phoneCard addSubview:_countryPickerButton];

    _countryTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _countryTitleLabel.font = [MGPlatform systemFontOfSize:20.0f bold:NO];
    _countryTitleLabel.textColor = th.accentColor;
    _countryTitleLabel.backgroundColor = [UIColor clearColor];
    _countryTitleLabel.userInteractionEnabled = NO;
    [_countryPickerButton addSubview:_countryTitleLabel];

    _countryArrow = [[UIImageView alloc] initWithFrame:CGRectZero];
    _countryArrow.userInteractionEnabled = NO;
    [MGIconCatalog applyIcon:MGIconDisclosure size:13.0f color:th.disclosureArrowColor toImageView:_countryArrow];
    [_countryPickerButton addSubview:_countryArrow];

    _phoneDivider = [[UIView alloc] initWithFrame:CGRectZero];
    _phoneDivider.backgroundColor = th.separatorColor;
    [_phoneCard addSubview:_phoneDivider];

    _countryCodePrefixLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _countryCodePrefixLabel.text = @"+";
    _countryCodePrefixLabel.font = [MGPlatform systemFontOfSize:20.0f bold:NO];
    _countryCodePrefixLabel.textColor = th.primaryTextColor;
    _countryCodePrefixLabel.textAlignment = NSTextAlignmentCenter;
    _countryCodePrefixLabel.backgroundColor = [UIColor clearColor];
    [_phoneCard addSubview:_countryCodePrefixLabel];

    _countryCodeField = [[UITextField alloc] initWithFrame:CGRectZero];
    _countryCodeField.font = [MGPlatform systemFontOfSize:20.0f bold:NO];
    _countryCodeField.textColor = th.primaryTextColor;
    _countryCodeField.keyboardType = UIKeyboardTypeNumberPad;
    _countryCodeField.delegate = self;
    [_countryCodeField addTarget:self action:@selector(onCountryCodeChanged) forControlEvents:UIControlEventEditingChanged];
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_countryCodeField];
    [_phoneCard addSubview:_countryCodeField];

    _codeNumberDivider = [[UIView alloc] initWithFrame:CGRectZero];
    _codeNumberDivider.backgroundColor = th.separatorColor;
    [_phoneCard addSubview:_codeNumberDivider];

    _phoneNumberField = [[UITextField alloc] initWithFrame:CGRectZero];
    _phoneNumberField.placeholder = MGLoc(@"Auth.PhonePlaceholder");
    _phoneNumberField.font = [MGPlatform systemFontOfSize:20.0f bold:NO];
    _phoneNumberField.textColor = th.primaryTextColor;
    _phoneNumberField.keyboardType = UIKeyboardTypeNumberPad;
    _phoneNumberField.delegate = self;
    [_phoneNumberField addTarget:self action:@selector(onPhoneNumberChanged) forControlEvents:UIControlEventEditingChanged];
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_phoneNumberField];
    [_phoneCard addSubview:_phoneNumberField];

    /* Code Entry Digits View (CodeInputView: 43x51 pt outlined boxes, r=15pt, active accent border) */
    _codeDigitsContainer = [[UIView alloc] initWithFrame:CGRectZero];
    _codeDigitsContainer.backgroundColor = [UIColor clearColor];
    [_scrollContainer addSubview:_codeDigitsContainer];

    _codeDigitBoxes = [[NSMutableArray alloc] initWithCapacity:6];
    _expectedCodeLength = 5;
    for (NSInteger i = 0; i < 6; ++i) {
        UIView *box = [[UIView alloc] initWithFrame:CGRectZero];
        box.backgroundColor = [UIColor clearColor];
        box.layer.cornerRadius = 15.0f;
        box.layer.borderWidth = 1.35f;
        box.layer.borderColor = (i == 0 ? th.accentColor.CGColor : th.separatorColor.CGColor);

        UILabel *dig = [[UILabel alloc] initWithFrame:CGRectZero];
        dig.tag = 10;
        dig.textAlignment = NSTextAlignmentCenter;
        dig.font = [MGPlatform systemFontOfSize:23.0f bold:NO];
        dig.textColor = th.primaryTextColor;
        dig.backgroundColor = [UIColor clearColor];
        [box addSubview:dig];
        [dig release];

        [_codeDigitsContainer addSubview:box];
        [_codeDigitBoxes addObject:box];
        [box release];
    }

    _hiddenCodeInput = [[UITextField alloc] initWithFrame:CGRectMake(-100.0f, -100.0f, 1.0f, 1.0f)];
    _hiddenCodeInput.keyboardType = UIKeyboardTypeNumberPad;
    if ([MGPlatform isAtLeastIOS:12 minor:0] && [_hiddenCodeInput respondsToSelector:@selector(setTextContentType:)]) {
        [_hiddenCodeInput performSelector:@selector(setTextContentType:) withObject:@"one-time-code"];
    }
    _hiddenCodeInput.alpha = 0.01f;
    _hiddenCodeInput.delegate = self;
    [_hiddenCodeInput addTarget:self action:@selector(onCodeInputChanged) forControlEvents:UIControlEventEditingChanged];
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_hiddenCodeInput];
    [_scrollContainer addSubview:_hiddenCodeInput];

    UITapGestureRecognizer *tapDigits = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onTapCodeDigits)];
    [_codeDigitsContainer addGestureRecognizer:tapDigits];
    [tapDigits release];

    /* Password Entry (borderless field + bottom hairline matching AuthorizationSequencePasswordEntry) */
    _passwordCard = [[UIView alloc] initWithFrame:CGRectZero];
    _passwordCard.backgroundColor = [UIColor clearColor];
    UIView *pwBottomLine = [[UIView alloc] initWithFrame:CGRectZero];
    pwBottomLine.tag = 903;
    pwBottomLine.backgroundColor = th.separatorColor;
    [_passwordCard addSubview:pwBottomLine];
    [pwBottomLine release];
    [_scrollContainer addSubview:_passwordCard];

    _passwordField = [[UITextField alloc] initWithFrame:CGRectZero];
    _passwordField.placeholder = MGLoc(@"Auth.PasswordPlaceholder");
    _passwordField.font = [MGPlatform systemFontOfSize:20.0f bold:NO];
    _passwordField.textColor = th.primaryTextColor;
    _passwordField.secureTextEntry = YES;
    _passwordField.returnKeyType = UIReturnKeyDone;
    _passwordField.delegate = self;
    [_passwordField addTarget:self action:@selector(updateContinueButtonState) forControlEvents:UIControlEventEditingChanged];
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_passwordField];
    [_passwordCard addSubview:_passwordField];

    _inlineErrorLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _inlineErrorLabel.textAlignment = NSTextAlignmentCenter;
    _inlineErrorLabel.font = [MGPlatform systemFontOfSize:14.0f bold:NO];
    _inlineErrorLabel.textColor = th.destructiveColor;
    _inlineErrorLabel.numberOfLines = 0;
    _inlineErrorLabel.backgroundColor = [UIColor clearColor];
    [_scrollContainer addSubview:_inlineErrorLabel];

    /* SolidRoundedButtonNode v13.5 spec: height 50pt, cornerRadius 25pt (pill) */
    _continueButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _continueButton.backgroundColor = th.accentColor;
    _continueButton.layer.cornerRadius = 25.0f;
    [_continueButton setTitle:MGLoc(@"Common.Continue") forState:UIControlStateNormal];
    [_continueButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _continueButton.titleLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
    [_continueButton addTarget:self action:@selector(onContinueTap) forControlEvents:UIControlEventTouchUpInside];
    [MGAnimation attachPressBounceToButton:_continueButton targetView:_continueButton];
    [_scrollContainer addSubview:_continueButton];

    _continueSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _continueSpinner.hidesWhenStopped = YES;
    [_continueButton addSubview:_continueSpinner];

    _qrSwitchButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_qrSwitchButton setTitle:MGLoc(@"Auth.SignInWithQR") forState:UIControlStateNormal];
    [_qrSwitchButton setTitleColor:th.accentColor forState:UIControlStateNormal];
    _qrSwitchButton.titleLabel.font = [MGPlatform systemFontOfSize:16.0f bold:NO];
    [_qrSwitchButton addTarget:self action:@selector(onSwitchToQrTap) forControlEvents:UIControlEventTouchUpInside];
    [_scrollContainer addSubview:_qrSwitchButton];

    _resendCodeButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_resendCodeButton setTitle:([[MGPlatform preferredLanguageCode] hasPrefix:@"ru"] ? @"Отправить код снова" : @"Resend code") forState:UIControlStateNormal];
    [_resendCodeButton setTitleColor:th.accentColor forState:UIControlStateNormal];
    [_resendCodeButton setTitleColor:th.secondaryTextColor forState:UIControlStateDisabled];
    _resendCodeButton.titleLabel.font = [MGPlatform systemFontOfSize:16.0f bold:NO];
    [_resendCodeButton addTarget:self action:@selector(onResendCodeTap) forControlEvents:UIControlEventTouchUpInside];
    _resendCodeButton.hidden = YES;
    [_scrollContainer addSubview:_resendCodeButton];

    /* QR Code Display Container */
    _qrContainer = [[UIView alloc] initWithFrame:CGRectZero];
    _qrContainer.backgroundColor = [UIColor clearColor];
    _qrContainer.hidden = YES;
    [_scrollContainer addSubview:_qrContainer];

    _qrImageView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _qrImageView.contentMode = UIViewContentModeScaleAspectFit;
    _qrImageView.backgroundColor = [UIColor whiteColor];
    _qrImageView.layer.cornerRadius = 16.0f;
    _qrImageView.layer.masksToBounds = YES;
    [_qrContainer addSubview:_qrImageView];

    _qrCenterCircle = [[UIView alloc] initWithFrame:CGRectZero];
    _qrCenterCircle.backgroundColor = th.accentColor;
    _qrCenterCircle.layer.cornerRadius = 22.0f;
    [_qrContainer addSubview:_qrCenterCircle];

    _qrCenterPlane = [[UIImageView alloc] initWithFrame:CGRectZero];
    _qrCenterPlane.contentMode = UIViewContentModeScaleAspectFit;
    /* Полноцветный логотип: белый кот с чёрными деталями на акцентном круге. */
    _qrCenterPlane.image = [UIImage imageNamed:@"MuraGram__Logo"];
    if (!_qrCenterPlane.image) _qrCenterPlane.image = [MGIconCatalog coloredIcon:MGIconMuraGramLogo size:22.0f color:[UIColor whiteColor]];
    [_qrCenterCircle addSubview:_qrCenterPlane];

    _qrInstructionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _qrInstructionLabel.textAlignment = NSTextAlignmentCenter;
    _qrInstructionLabel.font = [MGPlatform systemFontOfSize:14.5f bold:NO];
    _qrInstructionLabel.textColor = th.secondaryTextColor;
    _qrInstructionLabel.numberOfLines = 0;
    _qrInstructionLabel.backgroundColor = [UIColor clearColor];
    [_qrContainer addSubview:_qrInstructionLabel];

    /* 4. Country Selection Container */
    _countrySelectContainer = [[UIView alloc] initWithFrame:self.view.bounds];
    _countrySelectContainer.backgroundColor = th.backgroundColor;
    _countrySelectContainer.hidden = YES;
    [self.view addSubview:_countrySelectContainer];

    _countrySearchPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _countrySearchPill.pillShape = YES;
    _countrySearchPill.cornerRadius = 22.0f;
    [_countrySelectContainer addSubview:_countrySearchPill];

    _countrySearchLoupe = [[UIImageView alloc] initWithFrame:CGRectZero];
    [MGIconCatalog applyIcon:MGIconSearch size:16.0f color:th.secondaryTextColor toImageView:_countrySearchLoupe];
    [_countrySearchPill.contentView addSubview:_countrySearchLoupe];

    _countrySearchField = [[UITextField alloc] initWithFrame:CGRectZero];
    _countrySearchField.placeholder = MGLoc(@"Auth.CountrySearchPlaceholder");
    _countrySearchField.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
    _countrySearchField.textColor = th.primaryTextColor;
    _countrySearchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _countrySearchField.delegate = self;
    [_countrySearchField addTarget:self action:@selector(onCountrySearchChanged) forControlEvents:UIControlEventEditingChanged];
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_countrySearchField];
    [_countrySearchPill.contentView addSubview:_countrySearchField];

    _countryTableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _countryTableView.dataSource = self;
    _countryTableView.delegate = self;
    _countryTableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _countryTableView.backgroundColor = [UIColor clearColor];
    if ([_countryTableView respondsToSelector:@selector(setKeyboardDismissMode:)]) {
        [_countryTableView setValue:[NSNumber numberWithInteger:1] forKey:@"keyboardDismissMode"]; /* UIScrollViewKeyboardDismissModeOnDrag */
    }
    [MGPlatform disableAutomaticInsetsForScrollView:_countryTableView inViewController:self];
    [_countrySelectContainer addSubview:_countryTableView];

    /* Swipe right on Country table to go back to Phone entry */
    UISwipeGestureRecognizer *swipeBack = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(onNavBackTap)];
    swipeBack.direction = UISwipeGestureRecognizerDirectionRight;
    [_countrySelectContainer addGestureRecognizer:swipeBack];
    [swipeBack release];

    [self.view bringSubviewToFront:_navBackPill];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onKeyboardFrame:) name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onKeyboardFrame:) name:UIKeyboardWillHideNotification object:nil];
    if (&UIKeyboardWillChangeFrameNotification != NULL) {
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onKeyboardFrame:) name:UIKeyboardWillChangeFrameNotification object:nil];
    }
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onLanguageChanged) name:MGLanguageDidChangeNotification object:nil];

    [self buildIntroPages];
    [self applyCountryItem:_selectedCountry];
    [self updateStepVisibility];
    [self startIntroTimer];
}

- (void)startIntroTimer {
    [self stopIntroTimer];
    if (_planeView.hidden) return;
    _introPlaneTimer = [[NSTimer scheduledTimerWithTimeInterval:0.03 target:self selector:@selector(onIntroPlaneTick) userInfo:nil repeats:YES] retain];
}

- (void)stopIntroTimer {
    if (_introPlaneTimer) {
        [_introPlaneTimer invalidate];
        [_introPlaneTimer release];
        _introPlaneTimer = nil;
    }
}

- (void)onIntroPlaneTick {
    _introPlaneAngle += 0.04f;
    if (_introPlaneAngle > 2.0f * M_PI) _introPlaneAngle -= 2.0f * M_PI;
    CGFloat offsetX = sinf(_introPlaneAngle) * 5.0f;
    CGFloat offsetY = cosf(_introPlaneAngle) * 4.0f;
    _planeView.transform = CGAffineTransformTranslate(CGAffineTransformMakeRotation(sinf(_introPlaneAngle) * 0.08f), offsetX, offsetY);
}

- (void)onLanguageChanged {
    [self buildIntroPages];
    [_countryTableView reloadData];
    [self updateStepVisibility];
}

- (void)buildIntroPages {
    for (UIView *v in _introPager.subviews) [v removeFromSuperview];

    /* Telegram RMIntro page order: [1, 2, 6, 3, 4, 5] */
    NSArray *titles = [NSArray arrayWithObjects:
        MGLoc(@"Tour.Title1"),
        MGLoc(@"Tour.Title2"),
        MGLoc(@"Tour.Title6"),
        MGLoc(@"Tour.Title3"),
        MGLoc(@"Tour.Title4"),
        MGLoc(@"Tour.Title5"),
        nil];
    NSArray *texts = [NSArray arrayWithObjects:
        MGLoc(@"Tour.Text1"),
        MGLoc(@"Tour.Text2"),
        MGLoc(@"Tour.Text6"),
        MGLoc(@"Tour.Text3"),
        MGLoc(@"Tour.Text4"),
        MGLoc(@"Tour.Text5"),
        nil];

    MGTheme *th = [MGTheme current];
    CGFloat w = self.view.bounds.size.width;
    BOOL narrow = (w <= 320.0f);
    _lastBuiltIntroNarrow = narrow;
    CGFloat h = _introPager.bounds.size.height > 0.0f ? _introPager.bounds.size.height : (narrow ? 132.0f : 185.0f);
    CGFloat titleFontSz = narrow ? 30.0f : 35.0f;
    CGFloat descFontSz = narrow ? 15.5f : 17.0f;
    CGFloat titleH = narrow ? 38.0f : 44.0f;
    CGFloat descY = narrow ? 40.0f : 50.0f;
    CGFloat descPadX = narrow ? 16.0f : 24.0f;

    for (NSInteger i = 0; i < 6; ++i) {
        UIView *p = [[UIView alloc] initWithFrame:CGRectMake((CGFloat)i * w, 0.0f, w, h)];
        p.tag = 100 + i;
        p.backgroundColor = [UIColor clearColor];
        p.opaque = NO;

        UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(descPadX, 0.0f, w - descPadX * 2.0f, titleH)];
        titleLbl.tag = 201;
        titleLbl.textAlignment = NSTextAlignmentCenter;
        titleLbl.font = [MGPlatform systemFontOfSize:titleFontSz bold:YES];
        titleLbl.adjustsFontSizeToFitWidth = YES;
        titleLbl.textColor = th.primaryTextColor;
        titleLbl.backgroundColor = [UIColor clearColor];
        titleLbl.opaque = NO;
        titleLbl.text = [titles objectAtIndex:i];
        [p addSubview:titleLbl];
        [titleLbl release];

        UILabel *descLbl = [[UILabel alloc] initWithFrame:CGRectMake(descPadX, descY, w - descPadX * 2.0f, MAX(60.0f, h - descY))];
        descLbl.tag = 202;
        descLbl.textAlignment = NSTextAlignmentCenter;
        descLbl.font = [MGPlatform systemFontOfSize:descFontSz bold:NO];
        descLbl.textColor = th.primaryTextColor;
        descLbl.backgroundColor = [UIColor clearColor];
        descLbl.opaque = NO;
        descLbl.numberOfLines = 0;
        NSString *raw = [texts objectAtIndex:i];
        NSString *clean = [raw stringByReplacingOccurrencesOfString:@"**" withString:@""];
        if ([MGPlatform isAtLeastIOS:6 minor:0] &&
            [descLbl respondsToSelector:@selector(setAttributedText:)] &&
            [raw rangeOfString:@"**"].location != NSNotFound) {
            NSMutableString *plain = [NSMutableString string];
            NSMutableArray *boldRanges = [NSMutableArray array];
            NSScanner *sc = [NSScanner scannerWithString:raw];
            [sc setCharactersToBeSkipped:nil];
            while (![sc isAtEnd]) {
                NSString *chunk = nil;
                if ([sc scanUpToString:@"**" intoString:&chunk] && chunk.length) {
                    [plain appendString:chunk];
                }
                if ([sc scanString:@"**" intoString:NULL]) {
                    NSString *boldChunk = nil;
                    if ([sc scanUpToString:@"**" intoString:&boldChunk] && boldChunk.length) {
                        NSRange r = NSMakeRange(plain.length, boldChunk.length);
                        [plain appendString:boldChunk];
                        [boldRanges addObject:[NSValue valueWithRange:r]];
                    }
                    [sc scanString:@"**" intoString:NULL];
                }
            }
            NSMutableAttributedString *attr = [[[NSMutableAttributedString alloc] initWithString:plain] autorelease];
            UIFont *regF = [MGPlatform systemFontOfSize:descFontSz bold:NO];
            UIFont *boldF = [MGPlatform systemFontOfSize:descFontSz bold:YES];
            [attr addAttribute:NSFontAttributeName value:regF range:NSMakeRange(0, plain.length)];
            [attr addAttribute:NSForegroundColorAttributeName value:th.primaryTextColor range:NSMakeRange(0, plain.length)];
            for (NSValue *rv in boldRanges) {
                [attr addAttribute:NSFontAttributeName value:boldF range:[rv rangeValue]];
            }
            descLbl.attributedText = attr;
        } else {
            descLbl.text = clean;
        }
        [p addSubview:descLbl];
        [descLbl release];

        [_introPager addSubview:p];
        [p release];
    }
    _introPager.contentSize = CGSizeMake(w * 6.0f, h);

    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    [_altLangButton setTitle:ru ? MGLoc(@"Auth.ContinueOnEnglish") : MGLoc(@"Auth.ContinueOnRussian") forState:UIControlStateNormal];
    [_resendCodeButton setTitle:(ru ? @"Отправить код снова" : @"Resend code") forState:UIControlStateNormal];
}

- (void)onAltLanguageTap {
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    [MGPlatform setLanguageCode:ru ? @"en" : @"ru"];
    [MGPlatform triggerSelectionHaptic];
}

- (void)onStartMessagingTap {
    [MGPlatform triggerSelectionHaptic];
    [self transitionToStep:MGAuthStepPhone];
}

- (void)onNavBackTap {
    [MGPlatform triggerSelectionHaptic];
    if (_step == MGAuthStepCountrySelect) {
        [self transitionToStep:MGAuthStepPhone];
    } else if (_step == MGAuthStepPhone || _step == MGAuthStepQR) {
        [self transitionToStep:MGAuthStepSplash];
    } else if (_step == MGAuthStepCode) {
        [self transitionToStep:MGAuthStepPhone];
    } else if (_step == MGAuthStepPassword) {
        [self transitionToStep:MGAuthStepPhone];
    }
}

- (void)onOpenCountrySelect {
    [self.view endEditing:YES];
    [MGPlatform triggerSelectionHaptic];
    [self transitionToStep:MGAuthStepCountrySelect];
}

- (void)onSwitchToQrTap {
    [self.view endEditing:YES];
    [MGPlatform triggerSelectionHaptic];
    [self transitionToStep:MGAuthStepQR];
}

- (void)onTapCodeDigits {
    [_hiddenCodeInput becomeFirstResponder];
}

- (void)onDismissKeyboard {
    [self.view endEditing:YES];
}

- (void)applyCountryItem:(MGCountryItem *)item {
    if (!item) return;
    [_selectedCountry release];
    _selectedCountry = [item retain];
    _countryTitleLabel.text = item.name;
    _countryCodeField.text = item.code;
}

- (void)onCountryCodeChanged {
    NSString *code = _countryCodeField.text;
    for (MGCountryItem *it in _allCountries) {
        if ([it.code isEqualToString:code]) {
            [_selectedCountry release];
            _selectedCountry = [it retain];
            _countryTitleLabel.text = it.name;
            break;
        }
    }
}

- (void)updateContinueButtonState {
    if (!_continueButton) return;
    MGTheme *th = [MGTheme current];
    BOOL canProceed = YES;
    if (_step == MGAuthStepPhone) {
        NSString *c = [_countryCodeField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *n = [_phoneNumberField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        canProceed = (c.length > 0 && n.length > 0);
    } else if (_step == MGAuthStepPassword) {
        canProceed = (_passwordField.text.length > 0);
    }
    if ([_continueSpinner isAnimating]) canProceed = NO;
    _continueButton.enabled = canProceed;
    if (canProceed) {
        _continueButton.backgroundColor = th.accentColor;
        [_continueButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    } else {
        _continueButton.backgroundColor = th.isDark
            ? [UIColor colorWithWhite:0.16f alpha:1.0f]
            : [UIColor colorWithRed:0.89f green:0.89f blue:0.91f alpha:1.0f];
        [_continueButton setTitleColor:th.secondaryTextColor forState:UIControlStateNormal];
    }
}

- (void)shakeView:(UIView *)v {
    if (!v) return;
    CAKeyframeAnimation *anim = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
    anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    anim.duration = 0.42;
    anim.values = [NSArray arrayWithObjects:
        [NSNumber numberWithFloat:-12.0f], [NSNumber numberWithFloat:12.0f],
        [NSNumber numberWithFloat:-9.0f], [NSNumber numberWithFloat:9.0f],
        [NSNumber numberWithFloat:-5.0f], [NSNumber numberWithFloat:5.0f],
        [NSNumber numberWithFloat:0.0f], nil];
    [v.layer addAnimation:anim forKey:@"shake"];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == _passwordField) {
        [self onContinueTap];
        return NO;
    }
    return YES;
}

- (void)onPhoneNumberChanged {
    _inlineErrorLabel.textColor = [MGTheme current].destructiveColor;
    _inlineErrorLabel.text = @"";
    [self updateContinueButtonState];
}

- (void)onCodeInputChanged {
    MGTheme *th = [MGTheme current];
    NSInteger expected = (_expectedCodeLength >= 4 && _expectedCodeLength <= 6) ? _expectedCodeLength : 5;
    NSString *code = _hiddenCodeInput.text;
    if ((NSInteger)code.length > expected) {
        code = [code substringToIndex:(NSUInteger)expected];
        _hiddenCodeInput.text = code;
    }
    NSInteger activeIdx = (NSInteger)code.length;
    if (activeIdx >= expected) activeIdx = expected - 1;
    for (NSInteger i = 0; i < (NSInteger)_codeDigitBoxes.count; ++i) {
        UIView *box = [_codeDigitBoxes objectAtIndex:i];
        box.hidden = (i >= expected);
        if (i >= expected) continue;
        UILabel *dig = (UILabel *)[box viewWithTag:10];
        if (i < (NSInteger)code.length) {
            dig.text = [code substringWithRange:NSMakeRange((NSUInteger)i, 1)];
        } else {
            dig.text = @"";
        }
        box.layer.borderColor = (i == activeIdx) ? th.accentColor.CGColor : th.separatorColor.CGColor;
    }
    if ((NSInteger)code.length == expected) {
        [self submitCode:code];
    }
}

- (void)onCountrySearchChanged {
    NSString *q = [_countrySearchField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    if (!q.length) {
        [_filteredCountries release];
        _filteredCountries = [_allCountries retain];
    } else {
        NSMutableArray *res = [NSMutableArray array];
        for (MGCountryItem *it in _allCountries) {
            if ([it.name.lowercaseString rangeOfString:q].location != NSNotFound ||
                [it.code rangeOfString:q].location != NSNotFound) {
                [res addObject:it];
            }
        }
        [_filteredCountries release];
        _filteredCountries = [res retain];
    }
    [_countryTableView reloadData];
}

- (void)transitionToStep:(MGAuthStep)nextStep {
    _step = nextStep;
    _inlineErrorLabel.textColor = [MGTheme current].destructiveColor;
    _inlineErrorLabel.text = @"";
    [self updateStepVisibility];
    [UIView transitionWithView:self.view duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    } completion:nil];
    [self updateKeyboardScrollOffset:YES];
}

- (void)updateStepVisibility {
    BOOL isSplash = (_step == MGAuthStepSplash);
    BOOL isCountry = (_step == MGAuthStepCountrySelect);
    BOOL isPhone = (_step == MGAuthStepPhone);
    BOOL isCode = (_step == MGAuthStepCode);
    BOOL isPassword = (_step == MGAuthStepPassword);
    BOOL isQR = (_step == MGAuthStepQR);

    _splashContainer.hidden = !isSplash;
    _countrySelectContainer.hidden = !isCountry;
    _scrollContainer.hidden = (isSplash || isCountry);
    _navBackPill.hidden = isSplash;
    if (!isSplash) {
        if (isCountry) {
            [_countrySelectContainer bringSubviewToFront:_countrySearchPill];
        }
        [MGIconCatalog applyIcon:MGIconBack size:20.0f color:[MGTheme current].primaryTextColor toButton:_navBackButton];
        [_navBackPill applyTheme];
        [self.view bringSubviewToFront:_navBackPill];
    }

    _phoneCard.hidden = !isPhone;
    _codeDigitsContainer.hidden = !isCode;
    _passwordCard.hidden = !isPassword;
    _qrContainer.hidden = !isQR;
    _continueButton.hidden = (isQR || isCode);
    _qrSwitchButton.hidden = !isPhone;
    _resendCodeButton.hidden = !(isCode && _registeredPhoneCodeHash.length > 0);
    [self updateContinueButtonState];

    if (isSplash) {
        [self.view endEditing:YES];
        [self stopQrPolling];
    } else if (isCountry) {
        [self.view endEditing:YES];
        _countrySearchField.text = @"";
        [self onCountrySearchChanged];
        [_countrySearchField becomeFirstResponder];
    } else if (isPhone) {
        _headerTitleLabel.text = MGLoc(@"Auth.PhoneTitle");
        _headerSubtitleLabel.text = MGLoc(@"Auth.PhoneSubtitle");
        [_phoneNumberField becomeFirstResponder];
        [self stopQrPolling];
    } else if (isCode) {
        _headerTitleLabel.text = MGLoc(@"Auth.CodeTitle");
        _headerSubtitleLabel.text = [NSString stringWithFormat:@"+%@ %@", _selectedCountry.code ? _selectedCountry.code : @"", _phoneNumberField.text ? _phoneNumberField.text : @""];
        _resendingCode = NO;
        _resendCodeButton.enabled = YES;
        [_resendCodeButton setTitle:([[MGPlatform preferredLanguageCode] hasPrefix:@"ru"] ? @"Отправить код снова" : @"Resend code") forState:UIControlStateNormal];
        _hiddenCodeInput.text = @"";
        [self onCodeInputChanged];
        [_hiddenCodeInput becomeFirstResponder];
    } else if (isPassword) {
        _headerTitleLabel.text = MGLoc(@"Auth.PasswordTitle");
        _headerSubtitleLabel.text = MGLoc(@"Auth.PasswordSubtitle");
        _passwordField.text = @"";
        [_passwordField becomeFirstResponder];
    } else if (isQR) {
        _headerTitleLabel.text = MGLoc(@"Auth.QrTitle");
        _headerSubtitleLabel.text = MGLoc(@"Auth.QrSubtitle");
        _qrInstructionLabel.text = MGLoc(@"Auth.QrLoading");
        [_activeQrUrl release];
        _activeQrUrl = nil;
        _qrExpiresAt = 0;
        _qrImageView.image = nil;
        [self.view endEditing:YES];
        [self startQrPolling];
    }
}

- (void)onContinueTap {
    [MGPlatform triggerSelectionHaptic];
    if (_step == MGAuthStepPhone) {
        NSString *code = [_countryCodeField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *num = [_phoneNumberField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!code.length || !num.length) {
            _inlineErrorLabel.text = MGLoc(@"Auth.FieldRequired");
            return;
        }
        NSString *full = [NSString stringWithFormat:@"+%@%@", code, num];
        [_continueButton setTitle:@"" forState:UIControlStateNormal];
        [_continueSpinner startAnimating];
        [self updateContinueButtonState];
        [[MGSession shared] sendCodeToPhone:full completion:^(NSString *phoneCodeHash, NSString *error) {
            [_continueSpinner stopAnimating];
            [_continueButton setTitle:MGLoc(@"Common.Continue") forState:UIControlStateNormal];
            [self updateContinueButtonState];
            if (phoneCodeHash.length) {
                [_registeredPhoneCodeHash release];
                _registeredPhoneCodeHash = [phoneCodeHash copy];
                int32_t srvLen = [[MGSession shared] lastSentCodeLength];
                _expectedCodeLength = (srvLen >= 4 && srvLen <= 6) ? (NSInteger)srvLen : 6;
                [self transitionToStep:MGAuthStepCode];
            } else {
                _inlineErrorLabel.text = error.length ? error : @"Error";
                [self shakeView:_phoneCard];
            }
        }];
    } else if (_step == MGAuthStepPassword) {
        NSString *pw = _passwordField.text;
        if (!pw.length) {
            _inlineErrorLabel.text = MGLoc(@"Auth.FieldRequired");
            [self shakeView:_passwordCard];
            return;
        }
        [_continueButton setTitle:@"" forState:UIControlStateNormal];
        [_continueSpinner startAnimating];
        [self updateContinueButtonState];
        [[MGSession shared] checkPassword:pw completion:^(NSString *error) {
            [_continueSpinner stopAnimating];
            [_continueButton setTitle:MGLoc(@"Common.Continue") forState:UIControlStateNormal];
            [self updateContinueButtonState];
            if (error.length) {
                _inlineErrorLabel.text = error;
                [self shakeView:_passwordCard];
            }
        }];
    }
}

- (void)submitCode:(NSString *)code {
    NSString *c = [_countryCodeField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *n = [_phoneNumberField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *full = [NSString stringWithFormat:@"+%@%@", c, n];
    MGTheme *th = [MGTheme current];
    [[MGSession shared] signInWithPhone:full hash:_registeredPhoneCodeHash code:code completion:^(BOOL need2FA, NSString *error) {
        if (need2FA) {
            [self transitionToStep:MGAuthStepPassword];
        } else if (error.length) {
            _inlineErrorLabel.textColor = th.destructiveColor;
            _inlineErrorLabel.text = error;
            for (UIView *box in _codeDigitBoxes) {
                box.layer.borderColor = th.destructiveColor.CGColor;
            }
            [self shakeView:_codeDigitsContainer];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (_step == MGAuthStepCode) {
                    _hiddenCodeInput.text = @"";
                    [self onCodeInputChanged];
                }
            });
        }
    }];
}

- (void)onResendCodeTap {
    if (_resendingCode || !_registeredPhoneCodeHash.length) return;
    NSString *c = [_countryCodeField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *n = [_phoneNumberField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!c.length || !n.length) return;
    NSString *full = [NSString stringWithFormat:@"+%@%@", c, n];

    [MGPlatform triggerSelectionHaptic];
    _resendingCode = YES;
    _resendCodeButton.enabled = NO;
    _inlineErrorLabel.text = @"";
    BOOL ru = [[MGPlatform preferredLanguageCode] hasPrefix:@"ru"];

    __block MGAuthViewController *weakSelf = self;
    [[MGSession shared] resendCodeToPhone:full hash:_registeredPhoneCodeHash completion:^(NSString *phoneCodeHash, NSString *error) {
        if (!weakSelf) return;
        MGAuthViewController *strongSelf = weakSelf;
        strongSelf->_resendingCode = NO;
        strongSelf->_resendCodeButton.enabled = YES;
        MGTheme *th = [MGTheme current];
        if (phoneCodeHash.length) {
            [strongSelf->_registeredPhoneCodeHash release];
            strongSelf->_registeredPhoneCodeHash = [phoneCodeHash copy];
            int32_t srvLen = [[MGSession shared] lastSentCodeLength];
            if (srvLen >= 4 && srvLen <= 6) {
                strongSelf->_expectedCodeLength = (NSInteger)srvLen;
                [strongSelf.view setNeedsLayout];
                [strongSelf onCodeInputChanged];
            }
            strongSelf->_inlineErrorLabel.textColor = th.accentColor;
            strongSelf->_inlineErrorLabel.text = ru ? @"Код отправлен повторно" : @"Code resent";
        } else {
            strongSelf->_inlineErrorLabel.textColor = th.destructiveColor;
            strongSelf->_inlineErrorLabel.text = error.length ? error : (ru ? @"Не удалось отправить код" : @"Failed to resend code");
            [strongSelf shakeView:strongSelf->_codeDigitsContainer];
        }
        strongSelf->_resendCodeButton.hidden = !(strongSelf->_step == MGAuthStepCode && strongSelf->_registeredPhoneCodeHash.length > 0);
    }];
}

- (void)startQrPolling {
    [self stopQrPolling];
    [self pollQrTick];
    _qrRefreshTimer = [[NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(pollQrTick) userInfo:nil repeats:YES] retain];
}

- (void)stopQrPolling {
    if (_qrRefreshTimer) {
        [_qrRefreshTimer invalidate];
        [_qrRefreshTimer release];
        _qrRefreshTimer = nil;
    }
}

- (UIImage *)generateQrImageForUrl:(NSString *)url size:(CGFloat)dim {
    if (!url.length) return nil;
    NSData *data = [url dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t modules[MG_QR_MAX_MODULES];
    int side = 0, mask = 0;
    if (mg_qr_encode_min_version((const uint8_t *)data.bytes, data.length, 4, modules, sizeof(modules), &side, &mask) != MG_OK || side <= 0) {
        return nil;
    }

    /* Спецификация QR требует "тихую зону" в 4 модуля по краям: без неё
       камера телефона часто не находит код, особенно на экране. */
    const int quiet = 4;
    const int total = side + quiet * 2;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(dim, dim), YES, [UIScreen mainScreen].scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetShouldAntialias(ctx, false);
    CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
    [[UIColor whiteColor] setFill];
    CGContextFillRect(ctx, CGRectMake(0.0f, 0.0f, dim, dim));

    CGFloat mod = dim / (CGFloat)total;
    [[UIColor blackColor] setFill];
    for (int y = 0; y < side; ++y) {
        for (int x = 0; x < side; ++x) {
            if (modules[y * side + x]) {
                CGContextFillRect(ctx, CGRectMake((CGFloat)(x + quiet) * mod,
                                                  (CGFloat)(y + quiet) * mod,
                                                  mod, mod));
            }
        }
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (void)pollQrTick {
    if (_step != MGAuthStepQR) return;
    [[MGSession shared] pollQrLoginWithCompletion:^(NSString *loginUrl, int32_t expires, BOOL loggedIn, BOOL need2FA, NSString *error) {
        if (_step != MGAuthStepQR) return;
        if (loggedIn) {
            [self stopQrPolling];
            return;
        }
        if (need2FA) {
            [self stopQrPolling];
            [self transitionToStep:MGAuthStepPassword];
            return;
        }
        if (loginUrl.length) {
            /* Токен живёт ~30 секунд. Показываем новый QR только когда старый
               истёк, иначе картинка перерисовывается на ходу и её не поймать. */
            time_t now = time(NULL);
            BOOL expired = (_qrExpiresAt <= 0) || (now >= (time_t)_qrExpiresAt - 1);
            if (!_activeQrUrl || ![loginUrl isEqualToString:_activeQrUrl] || expired) {
                [_activeQrUrl release];
                _activeQrUrl = [loginUrl copy];
                _qrExpiresAt = expires;
                _qrImageView.image = [self generateQrImageForUrl:loginUrl size:220.0f];
                _qrInstructionLabel.text = @"";
            }
        } else if (error.length) {
            _qrInstructionLabel.text = error;
        }
    }];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView == _introPager) {
        CGFloat w = scrollView.bounds.size.width;
        if (w > 0.0f) {
            NSInteger page = (NSInteger)floorf((scrollView.contentOffset.x + w * 0.5f) / w);
            _introPageControl.currentPage = MAX(0, MIN(5, page));
        }
    }
}

- (void)onKeyboardFrame:(NSNotification *)note {
    CGRect endF = [[note.userInfo objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect conv = [self.view convertRect:endF fromView:nil];
    _activeKeyboardHeight = MAX(0.0f, self.view.bounds.size.height - conv.origin.y);
    [UIView animateWithDuration:0.25 animations:^{
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    }];
    [self updateKeyboardScrollOffset:YES];
}

/* Сдвигает форму так, чтобы основная кнопка (а на шаге телефона — ещё и QR)
   оставалась над клавиатурой на маленьких экранах вроде iPhone 5c. */
- (void)updateKeyboardScrollOffset:(BOOL)animated {
    if (_scrollContainer.hidden) return;
    if (_activeKeyboardHeight <= 0.0f) {
        [_scrollContainer setContentOffset:CGPointZero animated:animated];
        return;
    }
    CGFloat visible = _scrollContainer.bounds.size.height - _activeKeyboardHeight;
    UIView *target = (_step == MGAuthStepPhone) ? _qrSwitchButton : ((_step == MGAuthStepCode) ? _resendCodeButton : _continueButton);
    if (!target || target.hidden) return;
    CGFloat offset = CGRectGetMaxY(target.frame) + 10.0f - visible;
    if (offset < 0.0f) offset = 0.0f;
    [_scrollContainer setContentOffset:CGPointMake(0.0f, offset) animated:animated];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self.view];
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    CGFloat topY = [MGPlatform topBarOriginYForView:self.view];
    BOOL narrow = (w <= 320.0f);
    BOOL compactH = (h <= 568.0f);

    if (narrow != _lastBuiltIntroNarrow) {
        [self buildIntroPages];
    }

    _splashContainer.frame = b;
    _countrySelectContainer.frame = b;

    CGFloat barH = 44.0f;
    CGFloat navSide = narrow ? 12.0f : 16.0f;
    _navBackPill.pillShape = YES;
    _navBackPill.frame = CGRectMake(navSide, topY, barH, barH);
    _navBackButton.frame = _navBackPill.bounds;
    if (_step != MGAuthStepSplash) {
        [self.view bringSubviewToFront:_navBackPill];
    }

    /* Splash layout (RMIntroViewController) */
    CGFloat sphereSz = (narrow && compactH) ? 148.0f : (narrow ? 164.0f : 200.0f);
    CGFloat sphereY = topY + (compactH ? 6.0f : 44.0f);
    _sphereView.frame = CGRectMake((w - sphereSz) * 0.5f, sphereY, sphereSz, sphereSz);
    CGFloat planeW = floorf(sphereSz * 0.42f);
    CGFloat planeH = floorf(planeW * 74.0f / 82.0f);
    _planeView.frame = CGRectMake((sphereSz - planeW) * 0.5f, (sphereSz - planeH) * 0.5f, planeW, planeH);

    CGFloat pagerGap = compactH ? 12.0f : 18.0f;
    CGFloat pagerY = sphereY + sphereSz + pagerGap;
    CGFloat pagerH = (narrow && compactH) ? 132.0f : 154.0f;
    _introPager.frame = CGRectMake(0.0f, pagerY, w, pagerH);
    CGFloat descPadX = narrow ? 16.0f : 24.0f;
    CGFloat titleH = narrow ? 38.0f : 44.0f;
    CGFloat descY = narrow ? 40.0f : 50.0f;
    for (UIView *p in _introPager.subviews) {
        if (p.tag >= 100 && p.tag <= 105) {
            NSInteger idx = p.tag - 100;
            p.frame = CGRectMake((CGFloat)idx * w, 0.0f, w, pagerH);
            UILabel *tLbl = (UILabel *)[p viewWithTag:201];
            if (tLbl) tLbl.frame = CGRectMake(descPadX, 0.0f, w - descPadX * 2.0f, titleH);
            UILabel *dLbl = (UILabel *)[p viewWithTag:202];
            if (dLbl) dLbl.frame = CGRectMake(descPadX, descY, w - descPadX * 2.0f, MAX(60.0f, pagerH - descY));
        }
    }
    _introPager.contentSize = CGSizeMake(w * 6.0f, pagerH);
    _introPageControl.frame = CGRectMake(0.0f, pagerY + pagerH + (compactH ? 2.0f : -2.0f), w, 18.0f);

    CGFloat btnSide = narrow ? 16.0f : 24.0f;
    CGFloat btnW = MIN(w - btnSide * 2.0f, 382.0f);
    CGFloat startBtnH = 50.0f;
    CGFloat startBtnY = h - safe.bottom - (compactH ? 54.0f : 74.0f) - startBtnH;
    _startMessagingButton.frame = CGRectMake((w - btnW) * 0.5f, startBtnY, btnW, startBtnH);
    _startMessagingButton.layer.cornerRadius = 25.0f;
    _startMessagingButton.titleLabel.font = [MGPlatform systemFontOfSize:(narrow ? 16.5f : 17.0f) semibold:YES];
    _altLangButton.frame = CGRectMake(20.0f, startBtnY + startBtnH + (compactH ? 4.0f : 12.0f), w - 40.0f, compactH ? 40.0f : 44.0f);
    _altLangButton.titleLabel.font = [MGPlatform systemFontOfSize:(narrow ? 16.0f : 18.0f) bold:NO];

    /* Auth steps scroll container layout */
    CGFloat availH = h;
    CGFloat scrollTop = topY + barH;
    _scrollContainer.frame = CGRectMake(0.0f, scrollTop, w, availH - scrollTop);
    UIEdgeInsets scrollInsets = UIEdgeInsetsMake(0.0f, 0.0f, _activeKeyboardHeight, 0.0f);
    _scrollContainer.contentInset = scrollInsets;
    _scrollContainer.scrollIndicatorInsets = scrollInsets;

    CGFloat px = 1.0f / MAX(1.0f, [UIScreen mainScreen].scale);
    if (px < 0.5f) px = 0.66f;

    CGFloat fieldX = narrow ? 16.0f : 24.0f;
    CGFloat fieldW = MIN(w - fieldX * 2.0f, 382.0f);
    if (w > 430.0f) fieldX = floorf((w - fieldW) * 0.5f);

    _headerTitleLabel.font = [MGPlatform systemFontOfSize:(narrow ? 24.0f : 28.0f) bold:YES];
    _headerSubtitleLabel.font = [MGPlatform systemFontOfSize:(narrow ? 15.0f : 17.0f) bold:NO];

    CGFloat curY = narrow ? 2.0f : 8.0f;
    CGFloat titleBoxH = narrow ? 30.0f : 36.0f;
    CGFloat subBoxH = narrow ? 38.0f : 44.0f;
    _headerTitleLabel.frame = CGRectMake(fieldX, curY, w - fieldX * 2.0f, titleBoxH);
    curY += titleBoxH + (narrow ? 4.0f : 6.0f);
    _headerSubtitleLabel.frame = CGRectMake(fieldX, curY, w - fieldX * 2.0f, subBoxH);
    curY += subBoxH + (narrow ? 6.0f : 10.0f);

    CGFloat cardH = narrow ? 104.0f : 115.0f;
    CGFloat rowH = narrow ? 52.0f : 57.0f;
    _phoneCard.frame = CGRectMake(fieldX, curY, fieldW, cardH);
    [[_phoneCard viewWithTag:901] setFrame:CGRectMake(0.0f, 0.0f, fieldW, px)];
    [[_phoneCard viewWithTag:902] setFrame:CGRectMake(0.0f, cardH - px, fieldW, px)];
    _countryPickerButton.frame = CGRectMake(0.0f, 0.0f, fieldW, rowH);
    _countryTitleLabel.frame = CGRectMake(12.0f, floorf((rowH - 25.0f) * 0.5f), fieldW - 44.0f, 25.0f);
    _countryArrow.frame = CGRectMake(fieldW - 22.0f, floorf((rowH - 14.0f) * 0.5f), 12.0f, 14.0f);
    _phoneDivider.frame = CGRectMake(0.0f, rowH, fieldW, px);

    CGFloat numY = rowH + floorf((cardH - rowH - 32.0f) * 0.5f);
    _countryCodePrefixLabel.frame = CGRectMake(4.0f, numY, 18.0f, 32.0f);
    _countryCodeField.frame = CGRectMake(22.0f, numY, narrow ? 50.0f : 58.0f, 32.0f);
    CGFloat divX = narrow ? 76.0f : 86.0f;
    _codeNumberDivider.frame = CGRectMake(divX, rowH + 6.0f, px, cardH - rowH - 12.0f);
    _phoneNumberField.frame = CGRectMake(divX + 10.0f, numY, fieldW - (divX + 14.0f), 32.0f);

    /* Code Digits Container layout (4-6 boxes, dynamically sized to fit 320pt cleanly) */
    NSInteger boxCount = (_expectedCodeLength >= 4 && _expectedCodeLength <= 6) ? _expectedCodeLength : 5;
    CGFloat boxH = narrow ? 44.0f : 51.0f;
    CGFloat boxW = narrow ? (boxCount >= 6 ? 35.0f : 37.0f) : (boxCount >= 6 ? 41.0f : 43.0f);
    CGFloat boxGap = narrow ? (boxCount >= 6 ? 8.0f : 10.0f) : (boxCount >= 6 ? 10.0f : 15.0f);
    CGFloat totalBoxesW = (CGFloat)boxCount * boxW + (CGFloat)(boxCount - 1) * boxGap;
    _codeDigitsContainer.frame = CGRectMake((w - totalBoxesW) * 0.5f, curY + 6.0f, totalBoxesW, boxH);
    for (NSInteger i = 0; i < (NSInteger)_codeDigitBoxes.count; ++i) {
        UIView *box = [_codeDigitBoxes objectAtIndex:i];
        box.hidden = (i >= boxCount);
        if (i >= boxCount) continue;
        box.frame = CGRectMake((CGFloat)i * (boxW + boxGap), 0.0f, boxW, boxH);
        box.layer.cornerRadius = narrow ? 12.0f : 15.0f;
        UILabel *dig = (UILabel *)[box viewWithTag:10];
        dig.frame = box.bounds;
    }

    _passwordCard.frame = CGRectMake(fieldX, curY + 6.0f, fieldW, 48.0f);
    [[_passwordCard viewWithTag:903] setFrame:CGRectMake(0.0f, 48.0f - px, fieldW, px)];
    _passwordField.frame = CGRectMake(4.0f, 4.0f, fieldW - 8.0f, 40.0f);

    CGFloat formBottom = CGRectGetMaxY(_phoneCard.frame) + (narrow ? 6.0f : 10.0f);
    if (_step == MGAuthStepPassword) {
        formBottom = CGRectGetMaxY(_passwordCard.frame) + (narrow ? 6.0f : 10.0f);
    } else if (_step == MGAuthStepCode) {
        formBottom = CGRectGetMaxY(_codeDigitsContainer.frame) + (narrow ? 6.0f : 10.0f);
    }
    _inlineErrorLabel.frame = CGRectMake(fieldX, formBottom, w - fieldX * 2.0f, 20.0f);

    CGFloat btnH = 50.0f;
    CGFloat btnGap = narrow ? 18.0f : 26.0f;
    _continueButton.layer.cornerRadius = 25.0f;
    _continueButton.frame = CGRectMake(fieldX, formBottom + btnGap, fieldW, btnH);
    _continueSpinner.frame = CGRectMake((fieldW - 20.0f) * 0.5f, (btnH - 20.0f) * 0.5f, 20.0f, 20.0f);

    _qrSwitchButton.frame = CGRectMake(fieldX, CGRectGetMaxY(_continueButton.frame) + (narrow ? 6.0f : 10.0f), w - fieldX * 2.0f, narrow ? 38.0f : 44.0f);
    _resendCodeButton.frame = CGRectMake(fieldX, formBottom + (narrow ? 24.0f : 26.0f), w - fieldX * 2.0f, narrow ? 38.0f : 44.0f);

    /* QR Code Container layout */
    CGFloat qrBox = MIN(220.0f, w - 60.0f);
    _qrContainer.frame = CGRectMake(0.0f, curY, w, qrBox + 80.0f);
    _qrImageView.frame = CGRectMake((w - qrBox) * 0.5f, 0.0f, qrBox, qrBox);
    _qrCenterCircle.frame = CGRectMake((w - 44.0f) * 0.5f, (qrBox - 44.0f) * 0.5f, 44.0f, 44.0f);
    _qrCenterPlane.frame = CGRectMake(11.0f, 11.0f, 22.0f, 22.0f);
    _qrInstructionLabel.frame = CGRectMake(fieldX, qrBox + 16.0f, w - fieldX * 2.0f, 40.0f);

    CGFloat totalScrollH = formBottom + (narrow ? 140.0f : 180.0f);
    _scrollContainer.contentSize = CGSizeMake(w, totalScrollH);

    /* Country selection layout (v13.5 floating 44pt glass back circle + search capsule) */
    CGFloat side = narrow ? 12.0f : 16.0f;
    CGFloat countryTopY = topY;
    if (_step == MGAuthStepCountrySelect) {
        _navBackPill.pillShape = YES;
        _navBackPill.frame = CGRectMake(navSide, countryTopY, barH, barH);
        _navBackButton.frame = _navBackPill.bounds;
    }
    CGFloat searchH = barH;
    CGFloat searchX = navSide + barH + 8.0f;
    CGFloat searchW = MAX(140.0f, w - searchX - side);
    _countrySearchPill.frame = CGRectMake(searchX, countryTopY, searchW, searchH);
    _countrySearchPill.pillShape = YES;
    _countrySearchPill.cornerRadius = 22.0f;
    _countrySearchLoupe.frame = CGRectMake(14.0f, floorf((searchH - 16.0f) * 0.5f), 16.0f, 16.0f);
    _countrySearchField.frame = CGRectMake(36.0f, floorf((searchH - 32.0f) * 0.5f), MAX(20.0f, searchW - 48.0f), 32.0f);

    _countryTableView.frame = b;
    if (_step == MGAuthStepCountrySelect) {
        [_countrySelectContainer bringSubviewToFront:_countrySearchPill];
        [self.view bringSubviewToFront:_navBackPill];
    }
    UIEdgeInsets tableInsets = UIEdgeInsetsMake(countryTopY + 52.0f, 0.0f, _activeKeyboardHeight, 0.0f);
    _countryTableView.contentInset = tableInsets;
    _countryTableView.scrollIndicatorInsets = tableInsets;
}

#pragma mark - UITableViewDataSource / Delegate for Country Selection

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return (NSInteger)_filteredCountries.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)indexPath;
    return 48.0f;
}

static NSString *MGEmojiFlagForCountryId(NSString *countryId) {
    if (countryId.length != 2) return @"";
    NSString *up = [countryId uppercaseString];
    unichar c0 = [up characterAtIndex:0];
    unichar c1 = [up characterAtIndex:1];
    if (c0 < 'A' || c0 > 'Z' || c1 < 'A' || c1 > 'Z') return @"";
    uint32_t u0 = 0x1F1E6u + (uint32_t)(c0 - 'A');
    uint32_t u1 = 0x1F1E6u + (uint32_t)(c1 - 'A');
    uint32_t pair[2] = { u0, u1 };
    return [[[NSString alloc] initWithBytes:pair length:sizeof(pair) encoding:NSUTF32LittleEndianStringEncoding] autorelease];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)indexPath;
    cell.backgroundColor = [MGTheme current].backgroundColor;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"MGCountryCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:cid] autorelease];
        cell.backgroundColor = [UIColor clearColor];
        cell.textLabel.font = [MGPlatform systemFontOfSize:17.0f bold:NO];
        cell.detailTextLabel.font = [MGPlatform systemFontOfSize:17.0f bold:NO];

        UIView *sep = [[UIView alloc] initWithFrame:CGRectZero];
        sep.tag = 50;
        sep.backgroundColor = [MGTheme current].separatorColor;
        [cell.contentView addSubview:sep];
        [sep release];
    }
    MGTheme *th = [MGTheme current];
    MGCountryItem *it = [_filteredCountries objectAtIndex:(NSUInteger)indexPath.row];
    NSString *flag = MGEmojiFlagForCountryId(it.countryId);
    cell.textLabel.text = flag.length ? [NSString stringWithFormat:@"%@  %@", flag, it.name] : it.name;
    cell.textLabel.textColor = th.primaryTextColor;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"+%@", it.code];
    cell.detailTextLabel.textColor = th.secondaryTextColor;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    UIView *sep = [cell.contentView viewWithTag:50];
    CGFloat px = 1.0f / [UIScreen mainScreen].scale;
    sep.frame = CGRectMake(16.0f, 48.0f - px, tableView.bounds.size.width - 16.0f, px);
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [MGPlatform triggerSelectionHaptic];
    MGCountryItem *it = [_filteredCountries objectAtIndex:(NSUInteger)indexPath.row];
    [self applyCountryItem:it];
    [self transitionToStep:MGAuthStepPhone];
}

@end
