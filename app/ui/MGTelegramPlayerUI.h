#import <UIKit/UIKit.h>

@interface MGTelegramPlayPauseView : UIView

@property (nonatomic, retain) UIColor *tintColorOverride;
@property (nonatomic, assign, readonly) BOOL isShowingPause;

- (void)setShowingPause:(BOOL)pause animated:(BOOL)animated;

@end

@interface MGTelegramScrubberView : UIView <UIGestureRecognizerDelegate>

@property (nonatomic, assign) CGFloat lineHeight;
@property (nonatomic, assign) BOOL roundCaps;
@property (nonatomic, assign) BOOL verticalPanEnabled;
@property (nonatomic, assign) BOOL showsKnob;
@property (nonatomic, retain) UIColor *trackBackgroundColor;
@property (nonatomic, retain) UIColor *trackForegroundColor;
@property (nonatomic, retain) UIColor *trackBufferingColor;

@property (nonatomic, assign) double duration;
@property (nonatomic, assign) double timestamp;
@property (nonatomic, assign) float bufferingProgress;
@property (nonatomic, assign, readonly) BOOL isScrubbing;

@property (nonatomic, copy) void (^onScrubStart)(void);
@property (nonatomic, copy) void (^onScrubChanged)(double timestamp, double multiplier);
@property (nonatomic, copy) void (^onScrubEnd)(double timestamp, BOOL committed);

@end

@interface MGTelegramSeekButton : UIControl

- (id)initWithForward:(BOOL)isForward;

@end

@interface MGTelegramVideoControlsView : UIView

@property (nonatomic, retain, readonly) MGTelegramSeekButton *backwardButton;
@property (nonatomic, retain, readonly) UIControl *playPauseButton;
@property (nonatomic, retain, readonly) MGTelegramPlayPauseView *playPauseIcon;
@property (nonatomic, retain, readonly) MGTelegramSeekButton *forwardButton;
@property (nonatomic, assign) BOOL displaySeekControls;
@property (nonatomic, assign) BOOL controlsVisible;

- (void)setPlaying:(BOOL)playing animated:(BOOL)animated;
- (void)setControlsVisible:(BOOL)visible animated:(BOOL)animated;

@end

@interface MGTelegramGalleryScrubberBar : UIView

@property (nonatomic, retain, readonly) MGTelegramScrubberView *scrubber;
@property (nonatomic, retain, readonly) UILabel *leftTimeLabel;
@property (nonatomic, retain, readonly) UILabel *rightTimeLabel;

- (void)updateWithTimestamp:(double)timestamp duration:(double)duration bufferingProgress:(float)buffering;
- (void)setScrubPrecisionText:(NSString *)text visible:(BOOL)visible;

@end

@interface MGTelegramRateToastView : UIView

- (void)setRate:(double)rate;
- (void)showInView:(UIView *)host topY:(CGFloat)topY;
- (void)hideAnimated;

@end

/* Telegram SettingsNavigationIconComponent: dual gears + 4pt dot + speed badge + 60° open spring rotation */
@interface MGTelegramSettingsButton : UIControl

- (void)setSpeedText:(NSString *)speedText animated:(BOOL)animated;
- (void)setMenuOpen:(BOOL)open animated:(BOOL)animated;

@end

/* Telegram SliderContextItem: 0.2x..2.5x frosted glass pill slider with dual-color clipped labels */
@interface MGTelegramSpeedSliderView : UIView <UIGestureRecognizerDelegate>

@property (nonatomic, assign) double value;
@property (nonatomic, copy) NSString *titleText;
@property (nonatomic, copy) void (^onValueChanged)(double value, BOOL finished);

@end

@interface MGTelegramContextMenuAction : NSObject

@property (nonatomic, copy) NSString *actionId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) NSInteger iconKind; /* -1 for none */
@property (nonatomic, assign) BOOL checked;
@property (nonatomic, assign) BOOL destructive;
@property (nonatomic, assign) BOOL startsNewSection;
@property (nonatomic, assign) double presetRate; /* > 0 for speed presets */
@property (nonatomic, copy) void (^handler)(void);

+ (id)actionWithId:(NSString *)aid
             title:(NSString *)title
          iconKind:(NSInteger)iconKind
           checked:(BOOL)checked
       destructive:(BOOL)destructive
  startsNewSection:(BOOL)newSection
           handler:(void (^)(void))handler;

@end

/* Authentic Telegram ContextController presentation for Gallery / Video player */
@interface MGTelegramVideoContextMenu : UIView

@property (nonatomic, copy) void (^onDismiss)(void);

+ (MGTelegramVideoContextMenu *)presentInView:(UIView *)host
                                   anchorRect:(CGRect)anchorRectInHost
                                  anchorOnTop:(BOOL)anchorOnTop
                                  showSlider:(BOOL)showSlider
                                  sliderTitle:(NSString *)sliderTitle
                                  initialRate:(double)initialRate
                                onRateChanged:(void (^)(double rate, BOOL finished))onRateChanged
                                 sectionTitle:(NSString *)sectionTitle
                                      actions:(NSArray *)actions
                                    onDismiss:(void (^)(void))onDismiss;

- (void)dismissAnimated:(BOOL)animated;

@end

#ifdef __cplusplus
extern "C" {
#endif

UIImage *MGTelegramRateIconImage(NSString *rateText, BOOL large, UIColor *color);
UIImage *MGTelegramMoreCircleImage(void);
UIImage *MGTelegramCloseCrossImage(CGFloat size, UIColor *color);
UIImage *MGTelegramSheetGrabberImage(UIColor *color);
NSString *MGTelegramFormatDuration(NSTimeInterval sec, BOOL remaining, NSTimeInterval total);
NSString *MGTelegramFormatRateBadge(double rate);

#ifdef __cplusplus
}
#endif
