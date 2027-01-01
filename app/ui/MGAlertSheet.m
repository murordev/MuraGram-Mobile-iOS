#import "MGAlertSheet.h"
#import "MGAnimation.h"
#import "MGLiquidGlassView.h"
#import "MGPlatform.h"
#import "MGTheme.h"
#import <QuartzCore/QuartzCore.h>

typedef enum {
    MGAlertActionStyleGeneric = 0,
    MGAlertActionStylePrimary = 1,
    MGAlertActionStyleDestructive = 2
} MGAlertActionStyle;

/* Crisp Telegram-style press feedback: the pill dims on touch-down instead of
   showing a muddy legacy highlight overlay. */
@interface MGAlertActionButton : UIButton
@end

@implementation MGAlertActionButton

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    CGFloat targetAlpha = highlighted ? 0.55f : (self.enabled ? 1.0f : 0.45f);
    if (highlighted) {
        [UIView animateWithDuration:0.10 delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.alpha = targetAlpha;
            self.transform = CGAffineTransformMakeScale(0.96f, 0.96f);
        } completion:nil];
    } else {
        [MGAnimation springDuration:0.32 damping:0.62f velocity:0.30f animations:^{
            self.alpha = targetAlpha;
            self.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    if (!self.highlighted) {
        self.alpha = enabled ? 1.0f : 0.45f;
    }
}

@end

@interface MGAlertSheet () {
    UIView *_dimView;
    MGLiquidGlassView *_card;
    UILabel *_titleLabel;
    UILabel *_msgLabel;
    UITextField *_field1;
    UITextField *_field2;
    UIView *_separator;
    UIButton *_cancelBtn;
    UIButton *_okBtn;
    BOOL _hasFields;
    BOOL _dismissing;
    void (^_completion)(int32_t, NSString *);
}
- (UIButton *)makeActionButtonWithTitle:(NSString *)title style:(MGAlertActionStyle)style;
@end

static CGFloat MGAlertScale(void) {
    CGFloat s = [UIScreen mainScreen].scale;
    return (s < 1.0f) ? 1.0f : s;
}

static CGFloat MGAlertRoundToScale(CGFloat v) {
    CGFloat s = MGAlertScale();
    return floorf((float)(v * s + 0.5f)) / s;
}

static UIColor *MGAlertHairlineColor(MGTheme *th) {
    return th.isDark ? [UIColor colorWithWhite:1.0f alpha:0.14f]
                     : [UIColor colorWithWhite:0.0f alpha:0.10f];
}

@implementation MGAlertSheet

- (void)dealloc {
    [_dimView release];
    [_card release];
    [_titleLabel release];
    [_msgLabel release];
    [_field1 release];
    [_field2 release];
    [_separator release];
    [_cancelBtn release];
    [_okBtn release];
    [_completion release];
    [super dealloc];
}

- (id)initWithTitle:(NSString *)title
            message:(NSString *)message
          hasFields:(BOOL)hasFields
              apiId:(int32_t)apiId
            apiHash:(NSString *)apiHash
        cancelTitle:(NSString *)cancelTitle
            okTitle:(NSString *)okTitle
         completion:(void (^)(int32_t, NSString *))completion {
    self = [super initWithFrame:[UIScreen mainScreen].bounds];
    if (self) {
        _hasFields = hasFields;
        _completion = [completion copy];
        BOOL compact = ([UIScreen mainScreen].bounds.size.width <= 320.0f);
        MGTheme *th = [MGTheme current];

        self.backgroundColor = [UIColor clearColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

        _dimView = [[UIView alloc] initWithFrame:self.bounds];
        _dimView.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.22f];
        _dimView.alpha = 0.0f;
        _dimView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_dimView];

        _card = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
        _card.pillShape = NO;
        _card.cornerRadius = compact ? 20.0f : 26.0f;
        _card.showsShadow = YES;
        _card.highContrastTint = YES;
        [self addSubview:_card];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.text = title;
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.numberOfLines = 0;
        _titleLabel.font = [MGPlatform roundedFontOfSize:(compact ? 16.0f : 17.0f) bold:YES];
        _titleLabel.textColor = th.primaryTextColor;
        _titleLabel.backgroundColor = [UIColor clearColor];
        [_card.contentView addSubview:_titleLabel];

        _msgLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _msgLabel.text = message;
        _msgLabel.textAlignment = NSTextAlignmentCenter;
        _msgLabel.numberOfLines = 0;
        _msgLabel.font = [MGPlatform systemFontOfSize:(compact ? 13.0f : 14.0f) bold:NO];
        _msgLabel.textColor = th.secondaryTextColor;
        _msgLabel.backgroundColor = [UIColor clearColor];
        [_card.contentView addSubview:_msgLabel];

        if (_hasFields) {
            _field1 = [[UITextField alloc] initWithFrame:CGRectZero];
            _field1.placeholder = @"api_id (e.g. 123456)";
            _field1.keyboardType = UIKeyboardTypeNumberPad;
            _field1.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
            _field1.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
            _field1.textColor = th.primaryTextColor;
            _field1.backgroundColor = th.groupedBackgroundColor;
            _field1.layer.cornerRadius = 10.0f;
            _field1.layer.masksToBounds = YES;
            _field1.leftView = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 12.0f, 12.0f)] autorelease];
            _field1.leftViewMode = UITextFieldViewModeAlways;
            if (apiId > 0) _field1.text = [NSString stringWithFormat:@"%d", (int)apiId];
            [_card.contentView addSubview:_field1];

            _field2 = [[UITextField alloc] initWithFrame:CGRectZero];
            _field2.placeholder = @"api_hash";
            _field2.autocapitalizationType = UITextAutocapitalizationTypeNone;
            _field2.autocorrectionType = UITextAutocorrectionTypeNo;
            _field2.font = [MGPlatform systemFontOfSize:15.0f bold:NO];
            _field2.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
            _field2.textColor = th.primaryTextColor;
            _field2.backgroundColor = th.groupedBackgroundColor;
            _field2.layer.cornerRadius = 10.0f;
            _field2.layer.masksToBounds = YES;
            _field2.leftView = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 12.0f, 12.0f)] autorelease];
            _field2.leftViewMode = UITextFieldViewModeAlways;
            _field2.text = apiHash ? apiHash : @"";
            [_card.contentView addSubview:_field2];
        }

        if (cancelTitle.length) {
            _cancelBtn = [[self makeActionButtonWithTitle:cancelTitle style:MGAlertActionStyleGeneric] retain];
            [_cancelBtn addTarget:self action:@selector(onCancel) forControlEvents:UIControlEventTouchUpInside];
            [_card.contentView addSubview:_cancelBtn];
        }

        _okBtn = [[self makeActionButtonWithTitle:okTitle style:MGAlertActionStylePrimary] retain];
        [_okBtn addTarget:self action:@selector(onOK) forControlEvents:UIControlEventTouchUpInside];
        [_card.contentView addSubview:_okBtn];

        /* Crisp 1-pixel hairline divider between content and the action pills. */
        _separator = [[UIView alloc] initWithFrame:CGRectZero];
        _separator.backgroundColor = MGAlertHairlineColor(th);
        _separator.userInteractionEnabled = NO;
        [_card.contentView addSubview:_separator];
    }
    return self;
}

- (UIButton *)makeActionButtonWithTitle:(NSString *)title style:(MGAlertActionStyle)style {
    MGTheme *th = [MGTheme current];
    BOOL compact = ([UIScreen mainScreen].bounds.size.width <= 320.0f);
    MGAlertActionButton *btn = [MGAlertActionButton buttonWithType:UIButtonTypeCustom];
    [btn setTitle:title forState:UIControlStateNormal];
    btn.titleLabel.font = [MGPlatform roundedFontOfSize:(compact ? 16.0f : 17.0f) bold:(style != MGAlertActionStyleGeneric)];
    btn.titleLabel.adjustsFontSizeToFitWidth = YES;
    if ([btn.titleLabel respondsToSelector:@selector(setMinimumScaleFactor:)]) {
        btn.titleLabel.minimumScaleFactor = 0.75f;
    }
    btn.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    btn.titleLabel.textAlignment = NSTextAlignmentCenter;
    btn.exclusiveTouch = YES;
    btn.showsTouchWhenHighlighted = NO;
    if ([btn respondsToSelector:@selector(setAdjustsImageWhenHighlighted:)]) {
        btn.adjustsImageWhenHighlighted = NO;
    }
    btn.layer.cornerRadius = 24.0f;
    btn.layer.masksToBounds = YES;
    btn.autoresizingMask = UIViewAutoresizingNone;
    if (style == MGAlertActionStylePrimary) {
        btn.backgroundColor = th.accentColor;
        [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    } else if (style == MGAlertActionStyleDestructive) {
        btn.backgroundColor = th.destructiveColor;
        [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    } else {
        btn.backgroundColor = [th.primaryTextColor colorWithAlphaComponent:(th.isDark ? 0.12f : 0.08f)];
        [btn setTitleColor:th.primaryTextColor forState:UIControlStateNormal];
    }
    return btn;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _dimView.frame = b;

    BOOL compact = (b.size.width <= 320.0f);
    CGFloat cardW = MIN(300.0f, b.size.width - (compact ? 20.0f : 32.0f));
    if (cardW < 160.0f) cardW = MAX(120.0f, b.size.width - 20.0f);
    CGFloat sideInset = compact ? 24.0f : 30.0f;
    CGFloat innerW = MAX(40.0f, cardW - sideInset * 2.0f);
    CGFloat y = compact ? 20.0f : 22.0f;

    _card.cornerRadius = compact ? 20.0f : 26.0f;

    NSString *titleText = _titleLabel.text;
    if (titleText.length) {
        CGSize ts = [titleText sizeWithFont:_titleLabel.font
                          constrainedToSize:CGSizeMake(innerW, 80.0f)
                              lineBreakMode:NSLineBreakByWordWrapping];
        CGFloat titleH = ceilf((float)ts.height);
        _titleLabel.hidden = NO;
        _titleLabel.frame = CGRectMake(sideInset, y, innerW, titleH);
        y += titleH;
    } else {
        _titleLabel.hidden = YES;
        _titleLabel.frame = CGRectZero;
    }

    NSString *msgText = _msgLabel.text;
    if (msgText.length) {
        if (titleText.length) y += 6.0f;
        CGSize ms = [msgText sizeWithFont:_msgLabel.font
                        constrainedToSize:CGSizeMake(innerW, 320.0f)
                            lineBreakMode:NSLineBreakByWordWrapping];
        CGFloat msgH = ceilf((float)ms.height) + 1.0f;
        _msgLabel.hidden = NO;
        _msgLabel.frame = CGRectMake(sideInset, y, innerW, msgH);
        y += msgH;
    } else {
        _msgLabel.hidden = YES;
        _msgLabel.frame = CGRectZero;
    }

    if (_hasFields) {
        CGFloat fieldH = 42.0f;
        y += 14.0f;
        _field1.frame = CGRectMake(sideInset, y, innerW, fieldH);
        y += fieldH + 8.0f;
        _field2.frame = CGRectMake(sideInset, y, innerW, fieldH);
        y += fieldH;
    }

    CGFloat actionSide = compact ? 12.0f : 16.0f;
    CGFloat actionGap = 8.0f;
    CGFloat actionH = 48.0f;
    CGFloat scale = MGAlertScale();
    CGFloat sepH = 1.0f / scale;

    y += 14.0f;
    y = MGAlertRoundToScale(y);
    _separator.hidden = NO;
    _separator.frame = CGRectMake(actionSide + 2.0f, y, cardW - (actionSide + 2.0f) * 2.0f, sepH);
    y += sepH + 12.0f;
    y = MGAlertRoundToScale(y);

    CGFloat availBtnW = cardW - actionSide * 2.0f;
    if (_cancelBtn) {
        CGFloat bw = floorf((float)((availBtnW - actionGap) * 0.5f));
        _cancelBtn.frame = CGRectMake(actionSide, y, bw, actionH);
        _okBtn.frame = CGRectMake(actionSide + bw + actionGap, y, bw, actionH);
    } else {
        _okBtn.frame = CGRectMake(actionSide, y, availBtnW, actionH);
    }
    _cancelBtn.layer.cornerRadius = actionH * 0.5f;
    _okBtn.layer.cornerRadius = actionH * 0.5f;
    y += actionH + actionSide;

    CGFloat cardH = y;
    CGFloat topLimit = 26.0f;
    CGFloat availH = _hasFields ? MAX(cardH, b.size.height - 230.0f) : b.size.height;
    CGFloat originY = MAX(topLimit, floorf((float)((availH - cardH) * 0.5f)));
    CGFloat originX = floorf((float)((b.size.width - cardW) * 0.5f));
    _card.frame = CGRectMake(originX, originY, cardW, cardH);
}

- (void)presentInView:(UIView *)host {
    UIView *target = host ? host : [[UIApplication sharedApplication] keyWindow];
    UIImage *backdrop = [MGLiquidGlassView captureFrostedBackdropFromView:target];
    self.frame = target.bounds;
    [target addSubview:self];
    [_card applyFrostedBackdropSnapshot:backdrop fromView:target];
    [self setNeedsLayout];
    [self layoutIfNeeded];

    _dimView.alpha = 0.0f;
    _card.alpha = 0.0f;
    _card.transform = CGAffineTransformMakeScale(1.14f, 1.14f);

    /* Stage dialog content for a subtle cascade while the card springs in. */
    NSMutableArray *staged = [NSMutableArray array];
    if (_titleLabel && !_titleLabel.hidden) [staged addObject:_titleLabel];
    if (_msgLabel && !_msgLabel.hidden) [staged addObject:_msgLabel];
    if (_field1) [staged addObject:_field1];
    if (_field2) [staged addObject:_field2];
    if (_cancelBtn) [staged addObject:_cancelBtn];
    if (_okBtn) [staged addObject:_okBtn];
    for (UIView *v in staged) {
        v.alpha = 0.0f;
        v.transform = CGAffineTransformMakeTranslation(0.0f, 8.0f);
    }

    [UIView animateWithDuration:0.20f
                          delay:0.0f
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         _dimView.alpha = 1.0f;
                     }
                     completion:nil];
    [UIView animateWithDuration:0.18f
                          delay:0.0f
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         _card.alpha = 1.0f;
                     }
                     completion:nil];
    [MGAnimation springDuration:0.38f damping:0.82f velocity:0.0f animations:^{
        _card.transform = CGAffineTransformIdentity;
    } completion:nil];
    NSUInteger stageIdx = 0;
    for (UIView *v in staged) {
        [MGAnimation easeOutDuration:0.24 delay:(0.05 + 0.025 * (NSTimeInterval)stageIdx) animations:^{
            v.alpha = 1.0f;
            v.transform = CGAffineTransformIdentity;
        } completion:nil];
        stageIdx++;
    }
    if (_field1) [_field1 becomeFirstResponder];
}

- (void)dismiss {
    if (_dismissing) return;
    _dismissing = YES;
    [self endEditing:YES];
    [UIView animateWithDuration:0.18f
                          delay:0.0f
                        options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
                         _dimView.alpha = 0.0f;
                         _card.alpha = 0.0f;
                         _card.transform = CGAffineTransformMakeScale(0.96f, 0.96f);
                     }
                     completion:^(BOOL finished) {
                         (void)finished;
                         [self removeFromSuperview];
                     }];
}

- (void)onCancel {
    [self dismiss];
}

- (void)onOK {
    if (_completion) {
        _completion((int32_t)[_field1.text intValue], _field2.text);
    }
    [self dismiss];
}

+ (void)showInfoTitle:(NSString *)title message:(NSString *)message okTitle:(NSString *)okTitle inView:(UIView *)host {
    MGAlertSheet *sheet = [[MGAlertSheet alloc] initWithTitle:title
                                                      message:message
                                                    hasFields:NO
                                                        apiId:0
                                                      apiHash:nil
                                                  cancelTitle:nil
                                                      okTitle:okTitle
                                                   completion:nil];
    [sheet presentInView:host];
    [sheet release];
}

+ (void)showApiPromptWithCurrentId:(int32_t)apiId
                       currentHash:(NSString *)apiHash
                            inView:(UIView *)host
                        completion:(void (^)(int32_t newId, NSString *newHash))completion {
    MGAlertSheet *sheet = [[MGAlertSheet alloc] initWithTitle:@"MuraGram API ID & Hash"
                                                      message:MGLoc(@"Auth.ApiPrompt")
                                                    hasFields:YES
                                                        apiId:apiId
                                                      apiHash:apiHash
                                                  cancelTitle:MGLoc(@"Common.Cancel")
                                                      okTitle:MGLoc(@"Common.Save")
                                                   completion:completion];
    [sheet presentInView:host];
    [sheet release];
}

@end
