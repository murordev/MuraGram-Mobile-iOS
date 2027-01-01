#import <UIKit/UIKit.h>

@interface MGAvatarView : UIView

@property (nonatomic, assign) int64_t peerId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) BOOL online;
@property (nonatomic, assign) BOOL hasStory;
@property (nonatomic, assign) BOOL isSavedMessages;

+ (void)colorsForPeerId:(int64_t)peerId saved:(BOOL)saved top:(UIColor **)top bottom:(UIColor **)bottom;
- (void)configureWithPeerId:(int64_t)peerId title:(NSString *)title online:(BOOL)online hasStory:(BOOL)hasStory;

@end
