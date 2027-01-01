#import <UIKit/UIKit.h>

@interface MGVideoPlayerView : UIView

+ (MGVideoPlayerView *)presentInView:(UIView *)host
                                path:(NSString *)path
                               title:(NSString *)title
                            subtitle:(NSString *)subtitle
                                loop:(BOOL)loop
                               muted:(BOOL)muted
                           audioOnly:(BOOL)audioOnly
                        shareHandler:(void (^)(NSString *path))shareHandler;

- (void)dismiss;

@end
