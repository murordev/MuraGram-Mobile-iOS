#import <UIKit/UIKit.h>

@class MGDialogItem;

@interface MGChatViewController : UIViewController

- (id)initWithDialog:(MGDialogItem *)dialog;
- (id)initWithDialog:(MGDialogItem *)dialog targetMessageId:(int32_t)targetMsgId;
- (MGDialogItem *)dialog;
- (void)scrollToMessageId:(int32_t)targetId;

@end
