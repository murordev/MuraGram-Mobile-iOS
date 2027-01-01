#import <UIKit/UIKit.h>
#import "MGTheme.h"

@interface MGChatPreviewView : UIView

@property (nonatomic, assign) BOOL isListMode;

- (void)reloadPreview;
+ (UIImage *)themeCardImageForEmoticon:(NSString *)emoticon
                                selected:(BOOL)selected
                                    size:(CGSize)size;
+ (UIImage *)themeCardImageForKind:(MGThemeKind)kind
                         accentHex:(NSUInteger)accentHex
                          selected:(BOOL)selected
                              size:(CGSize)size;
+ (UIImage *)colorSwatchImageWithHex:(NSUInteger)rgbHex
                            selected:(BOOL)selected
                                size:(CGFloat)size;

@end
