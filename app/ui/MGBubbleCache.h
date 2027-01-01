#import <UIKit/UIKit.h>
#import "MGIconCatalog.h"
#import "MGTheme.h"

@interface MGBubbleCache : NSObject

+ (UIImage *)bubbleImageOutgoing:(BOOL)outgoing hasTail:(BOOL)hasTail mergeTop:(BOOL)mergeTop mergeBottom:(BOOL)mergeBottom;
+ (UIImage *)bubbleImageOutgoing:(BOOL)outgoing hasTail:(BOOL)hasTail;
+ (UIImage *)bubbleImageOutgoing:(BOOL)outgoing;
+ (UIImage *)settingsCardImageFirst:(BOOL)isFirst last:(BOOL)isLast;
+ (UIImage *)settingsBadgeIcon:(MGIconKind)kind badgeColor:(UIColor *)badgeColor;
+ (UIImage *)settingsBadgeIcon:(MGIconKind)kind gradientColors:(NSArray *)colors;
+ (UIImage *)archiveAvatarImagePinned:(BOOL)pinned diameter:(CGFloat)diameter;
+ (UIImage *)glassCapsuleImageCornerRadius:(CGFloat)radius withShadow:(BOOL)withShadow;
+ (UIImage *)glassCapsuleImageCornerRadius:(CGFloat)radius withShadow:(BOOL)withShadow tinted:(BOOL)tinted;
+ (UIImage *)glassCapsuleImageCornerRadius:(CGFloat)radius withShadow:(BOOL)withShadow tinted:(BOOL)tinted darkMedia:(BOOL)darkMedia;
+ (UIImage *)pillBadgeImageWithColor:(UIColor *)color;
+ (UIImage *)pillBadgeImageWithColor:(UIColor *)color height:(CGFloat)height;
+ (void)invalidate;

@end

@interface MGBubbleCache (Wallpapers)

+ (UIImage *)wallpaperImageForSize:(CGSize)size kind:(MGWallpaperKind)kind dark:(BOOL)dark;
+ (UIImage *)wallpaperImageForSize:(CGSize)size
                          colors:(NSArray *)hexColors
                    patternDocId:(int64_t)docId
                       intensity:(NSInteger)intensity
                            dark:(BOOL)dark;
+ (UIImage *)currentWallpaperImageForSize:(CGSize)size;
+ (UIImage *)patternImageForDocId:(int64_t)docId;
+ (BOOL)rasterizeTGVFile:(NSString *)tgvPath toPatternDocId:(int64_t)docId;

@end
