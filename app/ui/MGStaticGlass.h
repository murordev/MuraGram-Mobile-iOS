#import <UIKit/UIKit.h>

typedef enum MGStaticGlassTintKind {
    MGStaticGlassTintPanel = 0,
    MGStaticGlassTintColor = 1,
    MGStaticGlassTintMedia = 2
} MGStaticGlassTintKind;

@interface MGStaticGlassImageCache : NSObject
+ (instancetype)shared;
- (UIImage *)imageForSize:(CGSize)size
             cornerRadius:(CGFloat)cornerRadius
                   isDark:(BOOL)isDark
                 tintKind:(MGStaticGlassTintKind)tintKind
                tintColor:(UIColor *)tintColor
               outMargins:(UIEdgeInsets *)outMargins;
- (void)clearCache;
@end

/* Exact ObjC MRC port of Telegram-iOS 13.5 StaticGlassBackgroundView.swift.
   Renders captured iOS 27 Liquid Glass textures (SGL1 raw-deflate .bin assets)
   at 60 FPS on iPhone 5c (A6) with zero live blur passes. */
@interface MGStaticGlassView : UIView {
    UIImageView *_imageView;
    UIView *_contentView;
    CGSize _lastSize;
    CGFloat _lastRadius;
    BOOL _lastDark;
    MGStaticGlassTintKind _lastTintKind;
    UIColor *_lastTintColor;
}

@property (nonatomic, retain, readonly) UIView *contentView;

- (void)updateSize:(CGSize)size
      cornerRadius:(CGFloat)cornerRadius
            isDark:(BOOL)isDark
          tintKind:(MGStaticGlassTintKind)tintKind
         tintColor:(UIColor *)tintColor
           animate:(BOOL)animateImageChange;

@end
