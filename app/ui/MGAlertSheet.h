#import <UIKit/UIKit.h>

@interface MGAlertSheet : UIView

+ (void)showInfoTitle:(NSString *)title message:(NSString *)message okTitle:(NSString *)okTitle inView:(UIView *)host;
+ (void)showApiPromptWithCurrentId:(int32_t)apiId
                       currentHash:(NSString *)apiHash
                            inView:(UIView *)host
                        completion:(void (^)(int32_t newId, NSString *newHash))completion;

@end
