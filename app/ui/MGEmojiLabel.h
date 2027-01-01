#import <UIKit/UIKit.h>

@interface MGEmojiLabel : UILabel
@end

/* Returns [{range: NSValue, image: UIImage}] for bundled emoji sequences. */
NSArray *MGEmojiInlineRuns(NSString *text);

/* Returns bundled 72x72 emoji image scaled for `pointSize` (cached with tight memory cap). */
UIImage *MGEmojiImageForSequence(NSString *sequence, CGFloat pointSize);

/* Clears in-memory emoji PNG cache (called on memory warning). */
void MGEmojiClearCache(void);

/* Installs the bundled emoji renderer for ordinary UILabels throughout UI. */
void MGEmojiInstallLabelRenderer(void);

/* Draws a label with the stock UIKit path, bypassing the emoji scan. */
void MGEmojiDrawUILabelOriginal(UILabel *label, CGRect rect);

/* Draws a label using the emoji-aware UILabel renderer (installed swizzle). */
void MGEmojiDrawUILabelWithEmoji(UILabel *label, CGRect rect);
