#import <UIKit/UIKit.h>

@interface MGLottieView : UIView

@property (nonatomic, assign) NSUInteger loopCount; /* 0 = infinite */
@property (nonatomic, retain) UIColor *tintColorOverride;
@property (nonatomic, copy) void (^completion)(BOOL finished);

- (BOOL)loadTGSData:(NSData *)data cacheKey:(NSString *)cacheKey;
- (BOOL)loadBundledTGSNamed:(NSString *)name;
- (void)play;
- (void)playFromFrame:(NSUInteger)startFrame toFrame:(NSUInteger)endFrame duration:(NSTimeInterval)duration;
- (void)stop;
- (void)renderFrameAtIndex:(NSUInteger)index;
- (BOOL)isPlaying;

/* Renders frame 0 of a .tgs Lottie animation into a crisp UIImage (safe off-main). */
+ (UIImage *)renderFirstFrameFromTGSData:(NSData *)data size:(CGFloat)size cacheKey:(NSString *)cacheKey;

/* Pauses all playing Lottie views while lists are scrolling, then resumes them. */
+ (void)suspendAnimations;
+ (void)resumeAnimations;

@end
