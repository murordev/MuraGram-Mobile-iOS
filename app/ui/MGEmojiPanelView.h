#import <UIKit/UIKit.h>

@class MGMessageItem;

@interface MGEmojiPanelView : UIView

@property (nonatomic, copy) void (^onPickEmoji)(NSString *emoji);
@property (nonatomic, copy) void (^onTapBackspace)(void);
@property (nonatomic, copy) void (^onPickSticker)(MGMessageItem *sticker);
@property (nonatomic, copy) void (^onPickGIF)(MGMessageItem *gif);

- (void)applyTheme;
- (void)reloadMediaContent;
- (void)didUpdateThumbForDocId:(int64_t)docId;
- (void)purgeMemoryCache;

@end
