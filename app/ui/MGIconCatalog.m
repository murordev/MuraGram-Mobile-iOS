#import "MGIconCatalog.h"
#import "MGPlatform.h"

@implementation MGIconCatalog

+ (NSCache *)iconCache {
    static NSCache *cache = nil;
    if (!cache) {
        cache = [[NSCache alloc] init];
        [cache setCountLimit:([MGPlatform deviceTier] == MG_TIER_LOW ? 96 : 256)];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidReceiveMemoryWarningNotification
                                                        object:nil
                                                         queue:nil
                                                    usingBlock:^(NSNotification *n) {
            (void)n;
            [cache removeAllObjects];
        }];
    }
    return cache;
}

+ (NSString *)assetNameForKind:(MGIconKind)kind {
    switch (kind) {
        case MGIconContacts:       return @"Chat List__Tabs__IconContacts";
        case MGIconCalls:          return @"Chat List__Tabs__IconCalls";
        case MGIconChats:          return @"Chat List__Tabs__IconChats";
        case MGIconSettings:       return @"Chat List__Tabs__IconSettings";
        case MGIconCompose:        return @"Chat List__ComposeIcon";
        case MGIconSearch:         return @"Components__Search Bar__Loupe";
        case MGIconBack:           return @"Navigation__Back";
        case MGIconSend:           return @"Chat__Input__Text__SendIcon";
        case MGIconMic:            return @"Chat__Input__Text__IconMicrophone";
        case MGIconAttach:         return @"Chat__Input__Text__IconAttachment";
        case MGIconEmoji:          return @"Chat__Input__Text__AccessoryIconStickers";
        case MGIconMuted:          return @"Chat List__PeerMutedIcon";
        case MGIconPinned:         return @"Chat List__PeerPinnedIcon";
        case MGIconVerifiedBg:     return @"Chat List__PeerVerifiedIconBackground";
        case MGIconVerifiedFg:     return @"Chat List__PeerVerifiedIconForeground";
        case MGIconCheckSingle:    return @"Chat__CheckSingle";
        case MGIconCheckDouble:    return @"Chat__CheckDouble";
        case MGIconQR:             return @"Navigation__ScanQr";
        case MGIconPhone:          return @"Item List__Icons__Phone";
        case MGIconBell:           return @"Item List__Icons__Notifications";
        case MGIconMoon:           return @"Item List__Icons__Moon";
        case MGIconGlobe:          return @"Item List__Icons__Language";
        case MGIconBookmark:       return @"Item List__Icons__SavedMessages";
        case MGIconDevices:        return @"Item List__Icons__Devices";
        case MGIconFolder:         return @"Item List__Icons__Folder";
        case MGIconPrivacy:        return @"Item List__Icons__Privacy";
        case MGIconData:           return @"Item List__Icons__Data";
        case MGIconAppearance:     return @"Item List__Icons__Appearance";
        case MGIconWallpaper:      return @"Item List__Icons__Wallpaper";
        case MGIconBrush:          return @"Item List__Icons__Brush";
        case MGIconGradient:       return @"Item List__Icons__Gradient";
        case MGIconCheckmark:      return @"Navigation__Done";
        case MGIconDownArrow:      return @"Chat__Input__Search__DownButton";
        case MGIconProfileMessage: return @"Peer Info__ButtonMessage";
        case MGIconProfileMute:    return @"Peer Info__ButtonMute";
        case MGIconProfileCall:    return @"Peer Info__ButtonCall";
        case MGIconProfileSearch:  return @"Peer Info__ButtonSearch";
        case MGIconProfileShare:   return @"Navigation__Share";
        case MGIconProfileLeave:   return @"Peer Info__ButtonLeave";
        case MGIconSavedMessages:  return @"Avatar__SavedMessagesIcon";
        case MGIconAddStory:       return @"Chat List__AddStoryIcon";
        case MGIconDisclosure:     return @"Item List__DisclosureArrow";
        case MGIconLock:           return @"Chat List__StatusLockIcon";
        case MGIconMuraGramLogo:   return @"MuraGram__Logo";
        case MGIconMore:           return @"Peer Info__ButtonMore";
        case MGIconItemSettings:   return @"Item List__Icons__Settings";
        case MGIconItemDown:       return @"Chat__Input__Search__DownButton";
        case MGIconNavDone:        return @"Navigation__Done";
        case MGIconNavAdd:         return @"Navigation__Add";
        case MGIconNavSearch:      return @"Navigation__Search";
        case MGIconChat:           return @"Item List__Icons__Chat";
        case MGIconFileDocument:   return @"Chat__FileDocument";
        case MGIconDownload:       return @"Chat__DownloadBadge";
        case MGIconDownloadArrow:  return @"Chat__DownloadArrow";
        case MGIconPlay:           return @"Chat__PlayBadge";
        case MGIconPause:          return @"Chat__VoicePause";
        case MGIconSave:           return @"Chat__SaveGlyph";
        case MGIconSoundOn:        return @"Chat__SoundOn";
        case MGIconSoundOff:       return @"Chat__SoundOff";
        case MGIconFullscreen:     return @"Media Gallery__Fullscreen";
        case MGIconRepeat:         return @"GlobalMusicPlayer__Repeat";
        case MGIconCopy:           return @"Chat__CopyGlyph";
        case MGIconClose:          return @"Navigation__Close";
        case MGIconClockFrame:     return @"Chat__ClockFrame";
        case MGIconClockMin:       return @"Chat__ClockMin";
        case MGIconProfileUnmute:  return @"Peer Info__ButtonUnmute";
        case MGIconQrSmall:        return @"Settings__QrButtonIcon";
        case MGIconVideoCall:      return @"Chat__VideoCall";
        case MGIconCalendar:         return @"Chat__Calendar";
        case MGIconGift:             return @"Chat__Gift";
        case MGIconMusicPlay:        return @"GlobalMusicPlayer__Play";
        case MGIconMusicPause:       return @"GlobalMusicPlayer__Pause";
        case MGIconMusicPrev:        return @"GlobalMusicPlayer__Previous";
        case MGIconMusicNext:        return @"GlobalMusicPlayer__Next";
        case MGIconMusicShuffle:     return @"GlobalMusicPlayer__Shuffle";
        case MGIconMusicRepeatOne:   return @"GlobalMusicPlayer__RepeatOne";
        case MGIconAlbumPlaceholder: return @"GlobalMusicPlayer__AlbumArtPlaceholder";
        case MGIconEdit:             return @"Chat__EditGlyph";
        case MGIconArchive:          return @"Avatar__ArchiveAvatarIcon";
        case MGIconContextReply:     return @"Chat__Context Menu__Reply";
        case MGIconContextCopy:      return @"Chat__Context Menu__Copy";
        case MGIconContextForward:   return @"Chat__Context Menu__Forward";
        case MGIconContextPin:       return @"Chat__Context Menu__Pin";
        case MGIconContextUnpin:     return @"Chat__Context Menu__Unpin";
        case MGIconContextDelete:    return @"Chat__Context Menu__Delete";
        case MGIconContextSave:      return @"Chat__Context Menu__Save";
        case MGIconContextExpandArrow: return @"Chat__Context Menu__ReactionExpandArrow";
        case MGIconMusicShare:       return @"GlobalMusicPlayer__Share";
        case MGIconMusicOrderReverse: return @"GlobalMusicPlayer__OrderReverse";
        case MGIconPlayspeed24:      return @"Chat__Context Menu__Playspeed24";
        case MGIconPlayspeed30:      return @"Chat__Context Menu__Playspeed30";
        case MGIconMenuCheck:        return @"Chat__Context Menu__Check";
        case MGIconExpand:           return @"Chat__Context Menu__Expand";
        case MGIconCollapse:         return @"Chat__Context Menu__Collapse";
        case MGIconGalleryBackward:  return @"Media Gallery__BackwardButton";
        case MGIconGalleryForward:   return @"Media Gallery__ForwardButton";
        case MGIconGalleryPiP:       return @"Media Gallery__PictureInPictureButton";
        case MGIconGalleryRateToast: return @"Media Gallery__VideoRateToast";
        case MGIconGalleryDraw:      return @"Media Gallery__Draw";
        case MGIconSelectionForward: return @"Chat__Input__Accessory Panels__MessageSelectionForward";
        case MGIconSelectionDelete:  return @"Chat__Input__Accessory Panels__MessageSelectionTrash";
        case MGIconSaveMusic:        return @"Peer Info__SaveMusic";
        case MGIconSavedMusic:       return @"Peer Info__SavedMusic";
        case MGIconContextGoToMessage: return @"Chat__Context Menu__GoToMessage";
        case MGIconGallerySettingsNoDot: return @"Media Gallery__NavigationSettingsNoDot";
        default:                   return nil;
    }
}

+ (UIImage *)rawAssetForKind:(MGIconKind)kind {
    NSString *name = [self assetNameForKind:kind];
    if (!name) return nil;
    static NSCache *sRawAssetCache = nil;
    if (!sRawAssetCache) {
        sRawAssetCache = [[NSCache alloc] init];
        [sRawAssetCache setCountLimit:64];
    }
    UIImage *hit = [sRawAssetCache objectForKey:name];
    if (hit) return hit;
    UIImage *raw = [UIImage imageNamed:name];
    if (raw) [sRawAssetCache setObject:raw forKey:name];
    return raw;
}

+ (UIImage *)drawVectorFallback:(MGIconKind)kind size:(CGFloat)size color:(UIColor *)color {
    CGFloat scale = [UIScreen mainScreen].scale;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [color setStroke];
    [color setFill];
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineWidth(ctx, MAX(1.5f, size * 0.09f));

    if (kind == MGIconCheckSingle) {
        CGContextMoveToPoint(ctx, size * 0.18f, size * 0.54f);
        CGContextAddLineToPoint(ctx, size * 0.40f, size * 0.76f);
        CGContextAddLineToPoint(ctx, size * 0.82f, size * 0.28f);
        CGContextStrokePath(ctx);
    } else if (kind == MGIconCheckDouble) {
        CGContextMoveToPoint(ctx, size * 0.08f, size * 0.54f);
        CGContextAddLineToPoint(ctx, size * 0.28f, size * 0.76f);
        CGContextAddLineToPoint(ctx, size * 0.62f, size * 0.28f);
        CGContextMoveToPoint(ctx, size * 0.36f, size * 0.54f);
        CGContextAddLineToPoint(ctx, size * 0.54f, size * 0.76f);
        CGContextAddLineToPoint(ctx, size * 0.90f, size * 0.28f);
        CGContextStrokePath(ctx);
    } else if (kind == MGIconProfileShare) {
        CGContextStrokeRect(ctx, CGRectMake(size * 0.20f, size * 0.40f, size * 0.60f, size * 0.42f));
        CGContextMoveToPoint(ctx, size * 0.50f, size * 0.62f);
        CGContextAddLineToPoint(ctx, size * 0.50f, size * 0.18f);
        CGContextMoveToPoint(ctx, size * 0.34f, size * 0.33f);
        CGContextAddLineToPoint(ctx, size * 0.50f, size * 0.18f);
        CGContextAddLineToPoint(ctx, size * 0.66f, size * 0.33f);
        CGContextStrokePath(ctx);
    } else if (kind == MGIconProfileLeave) {
        CGContextMoveToPoint(ctx, size * 0.56f, size * 0.14f);
        CGContextAddLineToPoint(ctx, size * 0.20f, size * 0.14f);
        CGContextAddLineToPoint(ctx, size * 0.20f, size * 0.86f);
        CGContextAddLineToPoint(ctx, size * 0.56f, size * 0.86f);
        CGContextStrokePath(ctx);
        CGContextMoveToPoint(ctx, size * 0.46f, size * 0.50f);
        CGContextAddLineToPoint(ctx, size * 0.84f, size * 0.50f);
        CGContextMoveToPoint(ctx, size * 0.69f, size * 0.34f);
        CGContextAddLineToPoint(ctx, size * 0.84f, size * 0.50f);
        CGContextAddLineToPoint(ctx, size * 0.69f, size * 0.66f);
        CGContextStrokePath(ctx);
    } else if (kind == MGIconKeyboard) {
        UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(size * 0.08f, size * 0.20f, size * 0.84f, size * 0.60f)
                                                        cornerRadius:size * 0.14f];
        CGContextAddPath(ctx, body.CGPath);
        CGContextStrokePath(ctx);
        CGFloat keySize = MAX(1.2f, size * 0.075f);
        for (int row = 0; row < 2; ++row) {
            CGFloat ky = size * (0.33f + (CGFloat)row * 0.14f);
            for (int col = 0; col < 4; ++col) {
                CGFloat kx = size * (0.20f + (CGFloat)col * 0.17f);
                CGContextFillEllipseInRect(ctx, CGRectMake(kx, ky, keySize, keySize));
            }
        }
        CGContextMoveToPoint(ctx, size * 0.28f, size * 0.64f);
        CGContextAddLineToPoint(ctx, size * 0.72f, size * 0.64f);
        CGContextStrokePath(ctx);
    } else if (kind == MGIconAttachCamera) {
        /* Camera silhouette */
        CGFloat w = size * 0.74f;
        CGFloat h = size * 0.54f;
        CGFloat x = (size - w) * 0.5f;
        CGFloat y = size * 0.32f;
        UIBezierPath *cam = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y, w, h) cornerRadius:size * 0.10f];
        CGContextAddPath(ctx, cam.CGPath);
        CGContextStrokePath(ctx);
        /* Top flash/prism */
        CGContextMoveToPoint(ctx, size * 0.36f, y);
        CGContextAddLineToPoint(ctx, size * 0.40f, size * 0.22f);
        CGContextAddLineToPoint(ctx, size * 0.60f, size * 0.22f);
        CGContextAddLineToPoint(ctx, size * 0.64f, y);
        CGContextStrokePath(ctx);
        /* Center lens */
        CGFloat lensD = size * 0.26f;
        CGContextStrokeEllipseInRect(ctx, CGRectMake((size - lensD) * 0.5f, y + (h - lensD) * 0.5f, lensD, lensD));
    } else if (kind == MGIconAttachPhoto) {
        /* Photo gallery frame with mountains and sun */
        CGFloat fw = size * 0.72f;
        CGFloat fh = size * 0.60f;
        CGFloat fx = (size - fw) * 0.5f;
        CGFloat fy = (size - fh) * 0.5f;
        UIBezierPath *frame = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(fx, fy, fw, fh) cornerRadius:size * 0.10f];
        CGContextAddPath(ctx, frame.CGPath);
        CGContextStrokePath(ctx);
        /* Sun */
        CGFloat sunD = size * 0.12f;
        CGContextFillEllipseInRect(ctx, CGRectMake(fx + size * 0.12f, fy + size * 0.12f, sunD, sunD));
        /* Mountains */
        CGContextSaveGState(ctx);
        CGContextAddPath(ctx, frame.CGPath);
        CGContextClip(ctx);
        CGContextMoveToPoint(ctx, fx, fy + fh);
        CGContextAddLineToPoint(ctx, fx + size * 0.22f, fy + size * 0.34f);
        CGContextAddLineToPoint(ctx, fx + size * 0.44f, fy + size * 0.50f);
        CGContextAddLineToPoint(ctx, fx + size * 0.58f, fy + size * 0.38f);
        CGContextAddLineToPoint(ctx, fx + fw, fy + fh);
        CGContextClosePath(ctx);
        CGContextFillPath(ctx);
        CGContextRestoreGState(ctx);
    } else if (kind == MGIconAttachFile) {
        /* Document with folded top corner */
        CGFloat dw = size * 0.56f;
        CGFloat dh = size * 0.70f;
        CGFloat dx = (size - dw) * 0.5f;
        CGFloat dy = (size - dh) * 0.5f;
        CGFloat fold = size * 0.18f;
        CGContextMoveToPoint(ctx, dx, dy);
        CGContextAddLineToPoint(ctx, dx + dw - fold, dy);
        CGContextAddLineToPoint(ctx, dx + dw, dy + fold);
        CGContextAddLineToPoint(ctx, dx + dw, dy + dh);
        CGContextAddLineToPoint(ctx, dx, dy + dh);
        CGContextClosePath(ctx);
        CGContextStrokePath(ctx);
        /* Fold line */
        CGContextMoveToPoint(ctx, dx + dw - fold, dy);
        CGContextAddLineToPoint(ctx, dx + dw - fold, dy + fold);
        CGContextAddLineToPoint(ctx, dx + dw, dy + fold);
        CGContextStrokePath(ctx);
    } else if (kind == MGIconAttachContact) {
        /* Person silhouette */
        CGFloat headD = size * 0.28f;
        CGFloat headY = size * 0.18f;
        CGContextStrokeEllipseInRect(ctx, CGRectMake((size - headD) * 0.5f, headY, headD, headD));
        CGFloat bodyW = size * 0.62f;
        CGFloat bodyH = size * 0.32f;
        CGFloat bodyX = (size - bodyW) * 0.5f;
        CGFloat bodyY = size * 0.54f;
        UIBezierPath *torso = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(bodyX, bodyY, bodyW, bodyH)
                                                   byRoundingCorners:(UIRectCornerTopLeft | UIRectCornerTopRight)
                                                         cornerRadii:CGSizeMake(bodyW * 0.45f, bodyW * 0.45f)];
        CGContextAddPath(ctx, torso.CGPath);
        CGContextStrokePath(ctx);
    } else if (kind == MGIconRoundVideo) {
        /* Camcorder video circle icon */
        CGFloat d = size * 0.72f;
        CGFloat r = d * 0.5f;
        CGFloat cx = size * 0.5f;
        CGFloat cy = size * 0.5f;
        CGContextStrokeEllipseInRect(ctx, CGRectMake(cx - r, cy - r, d, d));
        /* Inner video camera symbol */
        CGFloat boxW = size * 0.28f;
        CGFloat boxH = size * 0.22f;
        CGFloat boxX = cx - boxW * 0.60f;
        CGFloat boxY = cy - boxH * 0.5f;
        UIBezierPath *box = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(boxX, boxY, boxW, boxH) cornerRadius:2.0f];
        [box fill];
        CGContextMoveToPoint(ctx, boxX + boxW + 1.0f, cy - 1.0f);
        CGContextAddLineToPoint(ctx, boxX + boxW + size * 0.14f, cy - size * 0.10f);
        CGContextAddLineToPoint(ctx, boxX + boxW + size * 0.14f, cy + size * 0.10f);
        CGContextClosePath(ctx);
        CGContextFillPath(ctx);
    } else {
        /* MuraGram Paper Plane Logo */
        CGContextMoveToPoint(ctx, size * 0.84f, size * 0.20f);
        CGContextAddLineToPoint(ctx, size * 0.14f, size * 0.48f);
        CGContextAddLineToPoint(ctx, size * 0.38f, size * 0.58f);
        CGContextAddLineToPoint(ctx, size * 0.70f, size * 0.32f);
        CGContextAddLineToPoint(ctx, size * 0.46f, size * 0.62f);
        CGContextAddLineToPoint(ctx, size * 0.72f, size * 0.80f);
        CGContextClosePath(ctx);
        CGContextFillPath(ctx);
    }

    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

+ (UIImage *)tintImage:(UIImage *)img size:(CGFloat)size color:(UIColor *)color {
    if (!img) return nil;
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    CGSize target = size > 0 ? CGSizeMake(size, size) : img.size;
    if (target.width <= 0 || target.height <= 0) target = CGSizeMake(24.0f, 24.0f);

    /* Preserve aspect ratio inside target square, snapped to device pixels so
       the mask edges land exactly on the pixel grid (no half-pixel blur). */
    CGFloat srcW = img.size.width > 0 ? img.size.width : target.width;
    CGFloat srcH = img.size.height > 0 ? img.size.height : target.height;
    CGFloat ratio = MIN(target.width / srcW, target.height / srcH);
    CGFloat drawW = srcW * ratio;
    CGFloat drawH = srcH * ratio;
    CGFloat drawX = floorf((float)(((target.width - drawW) * 0.5f) * scale + 0.5f)) / scale;
    CGFloat drawY = floorf((float)(((target.height - drawH) * 0.5f) * scale + 0.5f)) / scale;
    CGRect drawRect = CGRectMake(drawX, drawY, drawW, drawH);

    UIGraphicsBeginImageContextWithOptions(target, NO, scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) {
        UIGraphicsEndImageContext();
        return nil;
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);
    CGContextTranslateCTM(ctx, 0.0f, target.height);
    CGContextScaleCTM(ctx, 1.0f, -1.0f);
    CGRect flipRect = CGRectMake(drawRect.origin.x, target.height - drawRect.origin.y - drawRect.size.height, drawW, drawH);

    if (color) {
        CGContextClipToMask(ctx, flipRect, img.CGImage);
        [color setFill];
        CGContextFillRect(ctx, CGRectMake(0.0f, 0.0f, target.width, target.height));
    } else {
        CGContextDrawImage(ctx, flipRect, img.CGImage);
    }

    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

+ (UIImage *)templateIcon:(MGIconKind)kind size:(CGFloat)size {
    UIImage *raw = [self rawAssetForKind:kind];
    if (!raw) raw = [self drawVectorFallback:kind size:size color:[UIColor blackColor]];
    UIImage *resized = [self tintImage:raw size:size color:[UIColor blackColor]];
    if ([resized respondsToSelector:@selector(imageWithRenderingMode:)]) {
        return [resized imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
    return resized;
}

+ (UIImage *)coloredIcon:(MGIconKind)kind size:(CGFloat)size color:(UIColor *)color {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (color && [color respondsToSelector:@selector(getRed:green:blue:alpha:)]) {
        [color getRed:&r green:&g blue:&b alpha:&a];
    } else if (color) {
        const CGFloat *comps = CGColorGetComponents(color.CGColor);
        size_t n = CGColorGetNumberOfComponents(color.CGColor);
        if (n >= 4) { r = comps[0]; g = comps[1]; b = comps[2]; a = comps[3]; }
        else if (n == 2) { r = g = b = comps[0]; a = comps[1]; }
    }
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    /* Snap the requested point size to whole device pixels so cached icons are
       rendered at the exact pixel dimensions they will be displayed at. */
    CGFloat snapped = (size > 0.0f) ? (floorf((float)(size * scale + 0.5f)) / scale) : size;
    int sizePx = (snapped > 0.0f) ? (int)lroundf((float)(snapped * scale)) : 0;

    enum { MGICON_LRU = 24 };
    static struct {
        BOOL valid;
        int kind;
        int sizePx;
        int scaleX100;
        unsigned rgba;
        UIImage *image;
    } sLru[MGICON_LRU];
    static int sNext = 0;
    int scaleX100 = (int)lroundf((float)(scale * 100.0f));
    unsigned rgba = ((unsigned)lroundf((float)(r * 255.0f)) << 24) | ((unsigned)lroundf((float)(g * 255.0f)) << 16) |
                    ((unsigned)lroundf((float)(b * 255.0f)) << 8) | (unsigned)lroundf((float)(a * 255.0f));
    for (int i = 0; i < MGICON_LRU; ++i) {
        if (sLru[i].valid && sLru[i].kind == (int)kind &&
            sLru[i].sizePx == sizePx && sLru[i].scaleX100 == scaleX100 &&
            sLru[i].rgba == rgba) {
            return sLru[i].image;
        }
    }
    NSString *key = [NSString stringWithFormat:@"%d_%dpx_%d_%02x%02x%02x%02x",
                     (int)kind, sizePx, scaleX100,
                     (unsigned)lroundf((float)(r * 255.0f)), (unsigned)lroundf((float)(g * 255.0f)),
                     (unsigned)lroundf((float)(b * 255.0f)), (unsigned)lroundf((float)(a * 255.0f))];
    NSCache *cache = [self iconCache];
    UIImage *cached = [cache objectForKey:key];
    if (cached) {
        int slot = sNext;
        sNext = (sNext + 1) % MGICON_LRU;
        [sLru[slot].image release];
        sLru[slot].valid = YES;
        sLru[slot].kind = (int)kind;
        sLru[slot].sizePx = sizePx;
        sLru[slot].scaleX100 = scaleX100;
        sLru[slot].rgba = rgba;
        sLru[slot].image = [cached retain];
        return cached;
    }

    CGFloat drawSize = (snapped > 0.0f) ? snapped : size;
    UIImage *raw = [self rawAssetForKind:kind];
    UIImage *result = raw ? [self tintImage:raw size:drawSize color:color] : [self drawVectorFallback:kind size:drawSize color:color];
    if (result) {
        [cache setObject:result forKey:key];
        int slot = sNext;
        sNext = (sNext + 1) % MGICON_LRU;
        [sLru[slot].image release];
        sLru[slot].valid = YES;
        sLru[slot].kind = (int)kind;
        sLru[slot].sizePx = sizePx;
        sLru[slot].scaleX100 = scaleX100;
        sLru[slot].rgba = rgba;
        sLru[slot].image = [result retain];
    }
    return result;
}

+ (void)applyIcon:(MGIconKind)kind size:(CGFloat)size color:(UIColor *)color toImageView:(UIImageView *)iv {
    if (!iv) return;
    /* Pre-tint via CoreGraphics so every iOS version (5.1..27) updates color immediately with zero template-tint lag.
       Center mode keeps the icon at its exact pixel-snapped size, never stretched. */
    iv.contentMode = UIViewContentModeCenter;
    iv.opaque = NO;
    iv.backgroundColor = [UIColor clearColor];
    iv.image = [self coloredIcon:kind size:size color:color];
}

+ (void)applyIcon:(MGIconKind)kind size:(CGFloat)size color:(UIColor *)color toButton:(UIButton *)btn {
    if (!btn) return;
    UIImage *img = [self coloredIcon:kind size:size color:color];
    btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    btn.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    if ([btn respondsToSelector:@selector(setAdjustsImageWhenHighlighted:)]) {
        btn.adjustsImageWhenHighlighted = NO;
    }
    if (btn.imageView) {
        btn.imageView.contentMode = UIViewContentModeCenter;
    }
    [btn setImage:img forState:UIControlStateNormal];
}

@end
