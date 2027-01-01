#import <UIKit/UIKit.h>

@class MGMessageItem;

@interface MGMediaViewerView : UIView

+ (MGMediaViewerView *)presentInView:(UIView *)host
                               items:(NSArray *)mediaItems
                          startIndex:(NSUInteger)startIndex
                         dialogTitle:(NSString *)dialogTitle
                        shareHandler:(void (^)(NSString *path))shareHandler;

+ (MGMediaViewerView *)presentInView:(UIView *)host
                               items:(NSArray *)mediaItems
                          startIndex:(NSUInteger)startIndex
                         dialogTitle:(NSString *)dialogTitle
                        shareHandler:(void (^)(NSString *path))shareHandler
                   viewInChatHandler:(void (^)(MGMessageItem *msg))viewInChatHandler;

- (void)dismiss;

@end
