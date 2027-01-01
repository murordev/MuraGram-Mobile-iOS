#import "MGChatViewController.h"
#import "MGAlertSheet.h"
#import "MGAttachmentSheet.h"
#import "MGEmojiPanelView.h"
#import "MGContactsViewController.h"
#import "MGAnimation.h"
#import "MGAvatarView.h"
#import "MGBubbleCache.h"
#import "MGIconCatalog.h"
#import "MGLiquidGlassView.h"
#import "MGPlatform.h"
#import "MGProfileViewController.h"
#import "MGSession.h"
#import "MGSpring.h"
#import "MGTheme.h"
#import "MGMediaViewerView.h"
#import "MGMusicPlayer.h"
#import "MGVideoPlayerView.h"
#import "MGEmojiLabel.h"
#import "MGLottieView.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#include <objc/message.h>

static void MGChatEnableFullScreenLayout(UIViewController *vc) {
    SEL sel = NSSelectorFromString(@"enableFullScreenLayoutForViewController:");
    if ([MGPlatform respondsToSelector:sel]) {
        ((void (*)(id, SEL, id))objc_msgSend)([MGPlatform class], sel, vc);
        return;
    }
    SEL wantsSel = NSSelectorFromString(@"setWantsFullScreenLayout:");
    if ([vc respondsToSelector:wantsSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, wantsSel, YES);
    }
    SEL edgesSel = NSSelectorFromString(@"setEdgesForExtendedLayout:");
    if ([vc respondsToSelector:edgesSel]) {
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(vc, edgesSel, (NSUInteger)15);
    }
    SEL extSel = NSSelectorFromString(@"setExtendedLayoutIncludesOpaqueBars:");
    if ([vc respondsToSelector:extSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, extSel, YES);
    }
}

static CGFloat MGChatThemeFontSize(void) {
    static SEL sel = NULL;
    static BOOL checked = NO;
    if (!checked) {
        checked = YES;
        sel = NSSelectorFromString(@"chatFontSize");
    }
    if (sel && [[MGTheme class] respondsToSelector:sel]) {
        typedef CGFloat (*FontSizeFn)(id, SEL);
        CGFloat sz = ((FontSizeFn)(void *)objc_msgSend)([MGTheme class], sel);
        if (sz >= 11.0f && sz <= 28.0f) return sz;
    }
    return 16.0f;
}

static BOOL MGChatThemeMergeBubbleCorners(void) {
    static SEL sel = NULL;
    static BOOL checked = NO;
    if (!checked) {
        checked = YES;
        sel = NSSelectorFromString(@"mergeBubbleCorners");
    }
    if (sel && [[MGTheme class] respondsToSelector:sel]) {
        typedef BOOL (*MergeFn)(id, SEL);
        return ((MergeFn)(void *)objc_msgSend)([MGTheme class], sel);
    }
    return YES;
}

static NSString * const MGInlineEmojiImageAttribute = @"MGInlineEmojiImage";
static NSString * const MGInlineEmojiMarkerAttribute = @"MGInlineEmojiPresent";

static int32_t MGDayKeyForTimestamp(int32_t ts) {
    if (ts <= 0) return 0;
    time_t tt = (time_t)ts;
    struct tm tmv;
    if (!localtime_r(&tt, &tmv)) return ts / 86400;
    return (int32_t)((tmv.tm_year + 1900) * 10000 + (tmv.tm_mon + 1) * 100 + tmv.tm_mday);
}

static NSString *MGDurationString(int32_t seconds);
static NSString *MGRxCountString(NSInteger cnt);
static CGFloat MGRxPillWidth(NSInteger cnt, NSArray *reactors, UIFont *cntFont);

static UIFont *MGMediumFontOfSize(CGFloat size) {
    SEL wsel = NSSelectorFromString(@"systemFontOfSize:weight:");
    if ([UIFont respondsToSelector:wsel]) {
        typedef UIFont *(*WeightFn)(id, SEL, CGFloat, CGFloat);
        UIFont *f = ((WeightFn)(void *)objc_msgSend)([UIFont class], wsel, size, (CGFloat)0.23);
        if (f) return f;
    }
    return [MGPlatform systemFontOfSize:size semibold:YES];
}

static UIFont *MGMonospacedFontOfSize(CGFloat size) {
    SEL msel = NSSelectorFromString(@"monospacedDigitSystemFontOfSize:weight:");
    if ([UIFont respondsToSelector:msel]) {
        typedef UIFont *(*MonoFn)(id, SEL, CGFloat, CGFloat);
        UIFont *f = ((MonoFn)(void *)objc_msgSend)([UIFont class], msel, size, (CGFloat)0.0);
        if (f) return f;
    }
    return [MGPlatform systemFontOfSize:size bold:NO];
}

static BOOL MGMessageIsBubblelessMedia(MGMessageItem *m) {
    if (!m || m.albumItems.count > 1) return NO;
    BOOL isSticker = (m.mediaType == 4 && m.docId != 0);
    BOOL isRound = (m.mediaType == 8 && m.docId != 0);
    if (!isSticker && !isRound) return NO;
    if (m.text.length > 0 || m.replyToMsgId > 0 || m.replyPreview.length > 0 || m.fwdFromName.length > 0) return NO;
    return YES;
}

static BOOL MGMessagesCanMerge(MGMessageItem *upper, MGMessageItem *lower, BOOL isSavedMessages, BOOL isGroupChat) {
    if (!MGChatThemeMergeBubbleCorners()) return NO;
    if (!upper || !lower) return NO;
    if (upper.service.length > 0 || lower.service.length > 0) return NO;
    if (lower.showDateHeader) return NO;
    if (MGMessageIsBubblelessMedia(upper) || MGMessageIsBubblelessMedia(lower)) return NO;
    if ([upper hasInlineMarkup]) return NO;
    BOOL upOut = isSavedMessages ? YES : upper.outgoing;
    BOOL loOut = isSavedMessages ? YES : lower.outgoing;
    if (upOut != loOut) return NO;
    if (upper.fromId != lower.fromId && (isGroupChat || (upper.fromId != 0 && lower.fromId != 0))) return NO;
    if (upper.date > 0 && lower.date > 0) {
        int32_t diff = lower.date - upper.date;
        if (diff < 0 || diff > 600) return NO;
    }
    return YES;
}

static CGFloat MGEmojiRunWidth(void *ref) { return [(UIImage *)ref size].width; }
static CGFloat MGEmojiRunAscent(void *ref) { return [(UIImage *)ref size].height * 0.88f; }
static CGFloat MGEmojiRunDescent(void *ref) { return [(UIImage *)ref size].height * 0.12f; }
static void MGEmojiRunRelease(void *ref) { [(id)ref release]; }

@interface MGEmojiTextLabel : UILabel
{
    NSAttributedString *_emojiAttrText;
    BOOL _hasInlineEmoji;
    BOOL _settingAttributed;
    CTFramesetterRef _emojiSetter;
    CTFrameRef _emojiFrame;
    NSAttributedString *_emojiFrameAttr;
    CGSize _emojiFrameSize;
}
- (void)setText:(NSString *)text;
- (void)setAttributedText:(NSAttributedString *)text;
- (NSAttributedString *)attributedText;
- (void)invalidateEmojiFrame;
@end

@implementation MGEmojiTextLabel
- (void)invalidateEmojiFrame {
    if (_emojiFrame) {
        CFRelease(_emojiFrame);
        _emojiFrame = NULL;
    }
    if (_emojiSetter) {
        CFRelease(_emojiSetter);
        _emojiSetter = NULL;
    }
    _emojiFrameAttr = nil;
    _emojiFrameSize = CGSizeZero;
}
- (void)setText:(NSString *)text {
    if (!_settingAttributed && _emojiAttrText) {
        [_emojiAttrText release];
        _emojiAttrText = nil;
        _hasInlineEmoji = NO;
        [self invalidateEmojiFrame];
    }
    [super setText:text];
}
- (void)setAttributedText:(NSAttributedString *)text {
    if (_emojiAttrText != text) {
        [_emojiAttrText release];
        _emojiAttrText = [text retain];
        [self invalidateEmojiFrame];
    }
    _hasInlineEmoji = (text.length > 0 &&
                       [text attribute:MGInlineEmojiMarkerAttribute atIndex:0 effectiveRange:NULL] != nil);
    if (_hasInlineEmoji) {
        /* MGEmojiTextLabel draws this attributed string directly with CoreText;
           skip UIKit's own attributed-text layout for the same content. */
        [self setNeedsDisplay];
        return;
    }
    _settingAttributed = YES;
    if ([UILabel instancesRespondToSelector:@selector(setAttributedText:)]) {
        [super setAttributedText:text];
    } else {
        [super setText:text ? text.string : nil];
    }
    _settingAttributed = NO;
}
- (NSAttributedString *)attributedText { return _emojiAttrText; }
- (void)dealloc {
    if (_emojiFrame) CFRelease(_emojiFrame);
    if (_emojiSetter) CFRelease(_emojiSetter);
    [_emojiAttrText release];
    [super dealloc];
}
- (void)drawRect:(CGRect)rect {
    (void)rect;
    NSAttributedString *value = _emojiAttrText;
    if (!value.length) {
        MGEmojiDrawUILabelWithEmoji(self, self.bounds);
        return;
    }
    if (!_hasInlineEmoji) {
        MGEmojiDrawUILabelWithEmoji(self, self.bounds);
        return;
    }
    CGSize boundsSize = self.bounds.size;
    if (!_emojiFrame || _emojiFrameAttr != value || !CGSizeEqualToSize(_emojiFrameSize, boundsSize)) {
        if (_emojiFrameAttr != value) {
            if (_emojiFrame) { CFRelease(_emojiFrame); _emojiFrame = NULL; }
            if (_emojiSetter) { CFRelease(_emojiSetter); _emojiSetter = NULL; }
            _emojiFrameAttr = nil;
        }
        if (!_emojiSetter) {
            _emojiSetter = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)value);
        }
        if (!_emojiSetter) {
            MGEmojiDrawUILabelWithEmoji(self, self.bounds);
            return;
        }
        CGFloat pathH = boundsSize.height + 4.0f;
        CGPathRef path = CGPathCreateWithRect(CGRectMake(0.0f, 0.0f, boundsSize.width, pathH), NULL);
        if (_emojiFrame) {
            CFRelease(_emojiFrame);
            _emojiFrame = NULL;
        }
        _emojiFrame = path ? CTFramesetterCreateFrame(_emojiSetter, CFRangeMake(0, 0), path, NULL) : NULL;
        if (path) CGPathRelease(path);
        if (!_emojiFrame) {
            MGEmojiDrawUILabelWithEmoji(self, self.bounds);
            return;
        }
        _emojiFrameAttr = value;
        _emojiFrameSize = boundsSize;
    }
    CTFrameRef frame = _emojiFrame;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (frame && ctx) {
        CGFloat pathH = boundsSize.height + 4.0f;
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, 0.0f, pathH);
        CGContextScaleCTM(ctx, 1.0f, -1.0f);
        CTFrameDraw(frame, ctx);
        CGContextRestoreGState(ctx);

        CFArrayRef lines = CTFrameGetLines(frame);
        CFIndex lineCount = CFArrayGetCount(lines);
        CGPoint originsBuf[64];
        CGPoint *origins = (lineCount <= 64) ? originsBuf : (CGPoint *)malloc((size_t)lineCount * sizeof(CGPoint));
        CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), origins);
        for (CFIndex li = 0; li < lineCount; ++li) {
            CTLineRef line = (CTLineRef)CFArrayGetValueAtIndex(lines, li);
            CFArrayRef runs = CTLineGetGlyphRuns(line);
            for (CFIndex ri = 0; ri < CFArrayGetCount(runs); ++ri) {
                CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, ri);
                NSDictionary *attrs = (NSDictionary *)CTRunGetAttributes(run);
                UIImage *image = [attrs objectForKey:MGInlineEmojiImageAttribute];
                if (!image) continue;
                CGFloat ascent = 0.0f, descent = 0.0f;
                CGFloat advance = (CGFloat)CTRunGetTypographicBounds(run, CFRangeMake(0, 0),
                                                                      &ascent, &descent, NULL);
                CGPoint runPoint = CGPointZero;
                CTRunGetPositions(run, CFRangeMake(0, 1), &runPoint);
                CGFloat x = origins[li].x + runPoint.x;
                CGFloat baseline = origins[li].y;
                CGFloat h = ascent + descent;
                CGFloat y = pathH - (baseline - descent + h);
                [image drawInRect:CGRectMake(x, y, advance, h)];
            }
        }
        if (origins != originsBuf) free(origins);
    }
}
@end

@class MGMessageBubbleCell;
@protocol MGMessageBubbleCellDelegate <NSObject>
- (void)messageCellDidTapPhoto:(MGMessageItem *)msg;
- (void)messageCell:(MGMessageBubbleCell *)cell didTapLink:(NSString *)urlString;
- (void)messageCell:(MGMessageBubbleCell *)cell didTapInlineButton:(MGBotButtonItem *)button
         forMessage:(MGMessageItem *)msg buttonView:(UIButton *)buttonView;
- (void)messageCell:(MGMessageBubbleCell *)cell didTapVoiceForMessage:(MGMessageItem *)msg;
- (void)messageCell:(MGMessageBubbleCell *)cell didLongPressMessage:(MGMessageItem *)msg;
- (void)messageCell:(MGMessageBubbleCell *)cell didTapReplyForMessage:(MGMessageItem *)msg;
- (void)messageCell:(MGMessageBubbleCell *)cell didSwipeToReplyMessage:(MGMessageItem *)msg;
- (void)messageCell:(MGMessageBubbleCell *)cell didTapGroupAvatarForMessage:(MGMessageItem *)msg;
- (void)messageCell:(MGMessageBubbleCell *)cell didTapForwardedFromForMessage:(MGMessageItem *)msg;
- (void)messageCell:(MGMessageBubbleCell *)cell didTapReactionKey:(NSString *)key forMessage:(MGMessageItem *)msg;
- (void)messageCell:(MGMessageBubbleCell *)cell didLongPressReactionEntry:(NSDictionary *)entry pillButton:(UIButton *)pillButton forMessage:(MGMessageItem *)msg;
@end

@interface MGVoiceWaveformView : UIView {
    CGFloat _bars[34];
    float _progress;
    UIColor *_activeColor;
    UIColor *_inactiveColor;
    int64_t _waveformSeedId;
    NSData *_waveformData;
    BOOL _hasWaveform;
}
@property (nonatomic, assign) float progress;
@property (nonatomic, retain) UIColor *activeColor;
@property (nonatomic, retain) UIColor *inactiveColor;
- (void)setWaveformData:(NSData *)data seedId:(int64_t)seedId;
@end

@implementation MGVoiceWaveformView
@synthesize progress = _progress, activeColor = _activeColor, inactiveColor = _inactiveColor;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (void)dealloc {
    [_activeColor release];
    [_inactiveColor release];
    [_waveformData release];
    [super dealloc];
}

- (void)setProgress:(float)progress {
    if (progress < 0.0f) progress = 0.0f;
    if (progress > 1.0f) progress = 1.0f;
    if (fabsf(_progress - progress) > 0.005f) {
        _progress = progress;
        [self setNeedsDisplay];
    }
}

- (void)setWaveformData:(NSData *)data seedId:(int64_t)seedId {
    if (_hasWaveform && _waveformSeedId == seedId &&
        (_waveformData == data || [_waveformData isEqualToData:data])) {
        return;
    }
    _hasWaveform = YES;
    _waveformSeedId = seedId;
    [_waveformData release];
    _waveformData = [data copy];
    const NSUInteger barCount = 34;
    if (data.length >= 2) {
        const uint8_t *bytes = (const uint8_t *)data.bytes;
        NSUInteger totalBits = data.length * 8;
        NSUInteger totalSamples = totalBits / 5;
        if (totalSamples > 0) {
            for (NSUInteger i = 0; i < barCount; ++i) {
                NSUInteger startS = (i * totalSamples) / barCount;
                NSUInteger endS = ((i + 1) * totalSamples) / barCount;
                if (endS <= startS) endS = startS + 1;
                CGFloat maxV = 0.0f;
                for (NSUInteger s = startS; s < endS && s < totalSamples; ++s) {
                    NSUInteger bitOff = s * 5;
                    NSUInteger byteIdx = bitOff / 8;
                    NSUInteger bitInByte = bitOff % 8;
                    uint16_t raw = bytes[byteIdx];
                    if (byteIdx + 1 < data.length) raw |= ((uint16_t)bytes[byteIdx + 1] << 8);
                    uint8_t val = (uint8_t)((raw >> bitInByte) & 0x1Fu);
                    CGFloat f = (CGFloat)val / 31.0f;
                    if (f > maxV) maxV = f;
                }
                _bars[i] = MAX(0.10f, MIN(1.0f, maxV));
            }
            [self setNeedsDisplay];
            return;
        }
    }
    uint64_t st = (uint64_t)(seedId ? seedId : 1234567LL);
    for (NSUInteger i = 0; i < barCount; ++i) {
        st = st * 6364136223846793005ULL + 1442695040888963407ULL;
        CGFloat env = sinf((CGFloat)(i + 1) * (CGFloat)M_PI / (CGFloat)(barCount + 1));
        CGFloat rnd = (CGFloat)((st >> 32) & 0xFFu) / 255.0f;
        _bars[i] = MAX(0.12f, MIN(1.0f, 0.16f + env * (0.28f + rnd * 0.56f)));
    }
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    (void)rect;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    const NSUInteger barCount = 34;
    CGFloat step = w / (CGFloat)barCount;
    CGFloat barW = MAX(1.5f, MIN(2.6f, step * 0.54f));
    CGFloat maxH = MAX(6.0f, h - 2.0f);
    CGFloat minH = 3.0f;
    UIColor *act = _activeColor ? _activeColor : [UIColor whiteColor];
    UIColor *inact = _inactiveColor ? _inactiveColor : [UIColor colorWithWhite:1.0f alpha:0.42f];
    CGMutablePathRef activePath = CGPathCreateMutable();
    CGMutablePathRef inactivePath = CGPathCreateMutable();
    CGFloat radius = barW * 0.5f;

    for (NSUInteger i = 0; i < barCount; ++i) {
        CGFloat bh = minH + _bars[i] * (maxH - minH);
        CGFloat bx = floorf((CGFloat)i * step + (step - barW) * 0.5f);
        CGFloat by = floorf((h - bh) * 0.5f);
        CGFloat frac = ((CGFloat)i + 0.5f) / (CGFloat)barCount;
        CGMutablePathRef target = (frac <= _progress) ? activePath : inactivePath;
        CGPathAddRoundedRect(target, NULL, CGRectMake(bx, by, barW, bh), radius, radius);
    }
    CGContextSetFillColorWithColor(ctx, act.CGColor);
    CGContextAddPath(ctx, activePath);
    CGContextFillPath(ctx);
    CGContextSetFillColorWithColor(ctx, inact.CGColor);
    CGContextAddPath(ctx, inactivePath);
    CGContextFillPath(ctx);
    CGPathRelease(activePath);
    CGPathRelease(inactivePath);
}
@end

@interface MGFilePickerController : UITableViewController {
    NSArray *_filePaths;
}
@property (nonatomic, copy) void (^onPick)(NSString *path);
@property (nonatomic, copy) void (^onPickRawMedia)(void);
@property (nonatomic, copy) void (^onPickSystemFiles)(void);
@end

static BOOL MGEmojiIsRenderable(NSString *emoji) {
    if (!emoji.length) return NO;
    NSRange seq = [emoji rangeOfComposedCharacterSequenceAtIndex:0];
    NSString *base = [emoji substringWithRange:seq];
    CTFontRef sys = CTFontCreateWithName(CFSTR("Helvetica"), 20.0f, NULL);
    if (!sys) return YES;
    CTFontRef best = CTFontCreateForString(sys, (CFStringRef)base, CFRangeMake(0, (CFIndex)base.length));
    CFRelease(sys);
    if (!best) return YES;
    CFStringRef name = CTFontCopyPostScriptName(best);
    CFRelease(best);
    if (!name) return YES;
    BOOL lastResort = (CFStringFind(name, CFSTR("LastResort"), kCFCompareCaseInsensitive).location != kCFNotFound);
    CFRelease(name);
    return lastResort ? NO : YES;
}

static UIColor *MGFileIconTint(NSString *ext) {
    NSString *e = [ext lowercaseString];
    if ([e isEqualToString:@"pdf"]) return [UIColor colorWithRed:0.86f green:0.28f blue:0.24f alpha:1.0f];
    if ([e isEqualToString:@"doc"] || [e isEqualToString:@"docx"] || [e isEqualToString:@"rtf"] || [e isEqualToString:@"pages"])
        return [UIColor colorWithRed:0.23f green:0.47f blue:0.85f alpha:1.0f];
    if ([e isEqualToString:@"xls"] || [e isEqualToString:@"xlsx"] || [e isEqualToString:@"csv"] || [e isEqualToString:@"numbers"])
        return [UIColor colorWithRed:0.16f green:0.65f blue:0.36f alpha:1.0f];
    if ([e isEqualToString:@"ppt"] || [e isEqualToString:@"pptx"] || [e isEqualToString:@"key"])
        return [UIColor colorWithRed:0.90f green:0.48f blue:0.16f alpha:1.0f];
    if ([e isEqualToString:@"zip"] || [e isEqualToString:@"rar"] || [e isEqualToString:@"7z"] || [e isEqualToString:@"tar"] || [e isEqualToString:@"gz"])
        return [UIColor colorWithRed:0.55f green:0.42f blue:0.75f alpha:1.0f];
    if ([e isEqualToString:@"mp3"] || [e isEqualToString:@"m4a"] || [e isEqualToString:@"ogg"] || [e isEqualToString:@"wav"] || [e isEqualToString:@"aac"] || [e isEqualToString:@"flac"])
        return [UIColor colorWithRed:0.84f green:0.36f blue:0.60f alpha:1.0f];
    if ([e isEqualToString:@"mp4"] || [e isEqualToString:@"mov"] || [e isEqualToString:@"m4v"] || [e isEqualToString:@"avi"] || [e isEqualToString:@"mkv"])
        return [UIColor colorWithRed:0.18f green:0.66f blue:0.71f alpha:1.0f];
    if ([e isEqualToString:@"jpg"] || [e isEqualToString:@"jpeg"] || [e isEqualToString:@"png"] || [e isEqualToString:@"heic"] || [e isEqualToString:@"gif"])
        return [UIColor colorWithRed:0.44f green:0.55f blue:0.85f alpha:1.0f];
    return [UIColor colorWithRed:0.42f green:0.48f blue:0.56f alpha:1.0f];
}

@interface MGMessageBubbleCell : UITableViewCell {
    UIImageView *_inlineDateBg;
    UILabel *_inlineDateLabel;
    UIImageView *_bubbleView;
    MGAvatarView *_groupAvatarView;
    UIButton *_groupAvatarTap;
    UIButton *_fwdTapBtn;
    UILabel *_fwdHeaderLabel;
    MGAvatarView *_fwdAvatarView;
    UILabel *_fwdNameLabel;
    UIButton *_replyBgBtn;
    UIView *_replyBar;
    UILabel *_replyAuthorLabel;
    UILabel *_replyLabel;
    UIImageView *_photoView;
    UIView *_albumContainer;
    NSMutableArray *_albumTileViews;
    UIView *_photoMetaBg;
    UILabel *_senderLabel;
    UILabel *_textLabel;
    UILabel *_timeLabel;
    UIImageView *_checkView;
    UIImageView *_clockMinView;
    UIImageView *_playBadge;
    CAShapeLayer *_progressRing;
    UILabel *_progressLabel;
    UILabel *_videoInfoPill;
    UILabel *_photoHint;
    UIButton *_photoTapBtn;
    UIView *_fileCard;
    UIImageView *_fileIconView;
    CAShapeLayer *_fileProgressRing;
    UILabel *_fileNameLabel;
    UILabel *_fileMetaLabel;
    UIProgressView *_fileProgressView;
    UIView *_voiceContainer;
    UIButton *_voicePlayBtn;
    MGVoiceWaveformView *_voiceWaveform;
    UILabel *_voiceDurLabel;
    UIView *_voiceUnplayedDot;
    UIView *_inlineButtonsContainer;
    NSMutableArray *_inlineButtonViews;
    NSArray *_boundInlineButtons;
    UIView *_reactionsContainer;
    NSMutableArray *_reactionButtons;
    MGLottieView *_stickerLottieView;
    int64_t _stickerLottieDocId;
    MGMessageItem *_boundMsg;
    id<MGMessageBubbleCellDelegate> _delegate;
    UIImage *_lastBubbleImage;
    BOOL _albumActive;
    BOOL _inlineButtonsActive;
    BOOL _rxValid;
    BOOL _rxEmpty;
    int64_t _rxMsgId;
    CGFloat _rxBubbleW;
    CGFloat _rxBubbleH;
    BOOL _rxOutg;
    BOOL _rxDark;
    BOOL _rxBubbleless;
    BOOL _rxVisual;
    BOOL _rxHasText;
    CGFloat _rxVisualMaxY;
    CGFloat _rxContentOffX;
    NSString *_rxReactions;
    BOOL _msValid;
    int64_t _msMsgId;
    int64_t _msDocId;
    int64_t _msPhotoId;
    int32_t _msDocSize;
    BOOL _msDl;
    BOOL _msCached;
    int _msPct;
    int64_t _msRec;
    int32_t _msDuration;
    BOOL _msUnread;
    BOOL _msRoundPlaying;
    BOOL _msOutg;
    BOOL _msDark;
    NSString *_msName;
    NSUInteger _msAlbumSig;
    NSUInteger _msAlbumCount;
    NSString *_lastBodyText;
    NSAttributedString *_lastAttrBody;
    NSString *_lastTimeText;
    BOOL _plainValid;
    BOOL _plainOutgoing;
    BOOL _plainDark;
    CGFloat _plainFontSize;
    NSString *_plainEmoticon;
    NSString *_rxEmoticon;
    NSString *_msEmoticon;
    BOOL _styleValid;
    int _styleMode;
    BOOL _styleOutgoing;
    BOOL _styleDark;
    NSString *_styleEmoticon;
    UIColor *_styleCheckColor;
    BOOL _voiceStyleValid;
    BOOL _voiceOutgoing;
    BOOL _voiceDarkOut;
    BOOL _voiceDark;
    UIColor *_voiceAccentColor;
    UIColor *_voiceOutTextColor;
    UIColor *_voiceSecondaryColor;
    UIColor *_voiceGlyphColor;
    BOOL _ckValid;
    BOOL _ckOutgoing;
    BOOL _ckSending;
    BOOL _ckRead;
    BOOL _ckVisual;
    unsigned _ckColorKey;
    BOOL _clockSpinOn;
    BOOL _suppressMediaDownloads;
    BOOL _needsDownloadResume;
}
@property (nonatomic, assign) id<MGMessageBubbleCellDelegate> delegate;
@property (nonatomic, assign) BOOL suppressMediaDownloads;
@property (nonatomic, readonly) UIImageView *bubbleView;
@property (nonatomic, readonly) UIImageView *photoView;
@property (nonatomic, readonly) MGVoiceWaveformView *voiceWaveform;
@property (nonatomic, readonly) UILabel *voiceDurLabel;
@property (nonatomic, readonly) UILabel *videoInfoPill;
+ (NSString *)displayTextForMessage:(MGMessageItem *)msg;
+ (UIImage *)playBadgeImage;
+ (UIImage *)downloadBadgeImage;
+ (UIImage *)progressBgImage;
+ (UIImage *)fileCircleImageForState:(NSInteger)state outgoing:(BOOL)outg;
+ (void)ensureGeometryForMessage:(MGMessageItem *)msg width:(CGFloat)width;
+ (void)ensureGeometryForMessage:(MGMessageItem *)msg width:(CGFloat)width isGroupChat:(BOOL)isGroupChat;
+ (CGFloat)heightForMessage:(MGMessageItem *)msg width:(CGFloat)width;
+ (CGFloat)heightForMessage:(MGMessageItem *)msg width:(CGFloat)width isGroupChat:(BOOL)isGroupChat;
- (void)configureWithMessage:(MGMessageItem *)msg width:(CGFloat)width forceOutgoing:(BOOL)forceOutgoing;
- (void)configureWithMessage:(MGMessageItem *)msg width:(CGFloat)width forceOutgoing:(BOOL)forceOutgoing isGroupChat:(BOOL)isGroupChat;
- (BOOL)needsDownloadResume;
- (void)refreshMediaState;
- (void)applyBubbleImage:(UIImage *)img;
- (void)setVoicePlaying:(BOOL)playing downloading:(BOOL)downloading progress:(float)progress elapsed:(int32_t)elapsed;
- (UIImage *)snapshotForDisintegrationWithOutFrame:(CGRect *)outFrame inView:(UIView *)targetView;
@end

@implementation MGMessageBubbleCell
@synthesize delegate = _delegate;
@synthesize suppressMediaDownloads = _suppressMediaDownloads;
@synthesize bubbleView = _bubbleView, photoView = _photoView;
@synthesize voiceWaveform = _voiceWaveform, voiceDurLabel = _voiceDurLabel, videoInfoPill = _videoInfoPill;

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];

        _inlineDateBg = [[UIImageView alloc] initWithFrame:CGRectZero];
        _inlineDateBg.hidden = YES;
        [self.contentView addSubview:_inlineDateBg];

        _inlineDateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _inlineDateLabel.textAlignment = NSTextAlignmentCenter;
        _inlineDateLabel.font = [MGPlatform systemFontOfSize:13.0f semibold:YES];
        _inlineDateLabel.textColor = [UIColor whiteColor];
        _inlineDateLabel.backgroundColor = [UIColor clearColor];
        [_inlineDateBg addSubview:_inlineDateLabel];

        _bubbleView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _bubbleView.userInteractionEnabled = YES;
        [self.contentView addSubview:_bubbleView];

        _fwdTapBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _fwdTapBtn.hidden = YES;
        [_fwdTapBtn addTarget:self action:@selector(onFwdTap) forControlEvents:UIControlEventTouchUpInside];
        [_bubbleView addSubview:_fwdTapBtn];

        _fwdHeaderLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _fwdHeaderLabel.font = [MGPlatform systemFontOfSize:12.0f semibold:YES];
        _fwdHeaderLabel.backgroundColor = [UIColor clearColor];
        _fwdHeaderLabel.userInteractionEnabled = NO;
        _fwdHeaderLabel.hidden = YES;
        [_fwdTapBtn addSubview:_fwdHeaderLabel];

        _fwdAvatarView = [[MGAvatarView alloc] initWithFrame:CGRectZero];
        _fwdAvatarView.userInteractionEnabled = NO;
        _fwdAvatarView.hidden = YES;
        [_fwdTapBtn addSubview:_fwdAvatarView];

        _fwdNameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _fwdNameLabel.font = [MGPlatform systemFontOfSize:12.5f semibold:YES];
        _fwdNameLabel.backgroundColor = [UIColor clearColor];
        _fwdNameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _fwdNameLabel.userInteractionEnabled = NO;
        _fwdNameLabel.hidden = YES;
        [_fwdTapBtn addSubview:_fwdNameLabel];

        _groupAvatarView = [[MGAvatarView alloc] initWithFrame:CGRectZero];
        _groupAvatarView.hidden = YES;
        _groupAvatarView.userInteractionEnabled = NO;
        [self.contentView addSubview:_groupAvatarView];

        _groupAvatarTap = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _groupAvatarTap.hidden = YES;
        [_groupAvatarTap addTarget:self action:@selector(onGroupAvatarTap) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_groupAvatarTap];

        _replyBgBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _replyBgBtn.layer.cornerRadius = 4.0f;
        _replyBgBtn.layer.masksToBounds = YES;
        _replyBgBtn.hidden = YES;
        [_replyBgBtn addTarget:self action:@selector(onReplyTap) forControlEvents:UIControlEventTouchUpInside];
        [_bubbleView addSubview:_replyBgBtn];

        _replyBar = [[UIView alloc] initWithFrame:CGRectZero];
        _replyBar.userInteractionEnabled = NO;
        [_replyBgBtn addSubview:_replyBar];

        _replyAuthorLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _replyAuthorLabel.backgroundColor = [UIColor clearColor];
        _replyAuthorLabel.font = [MGPlatform systemFontOfSize:14.0f semibold:YES];
        _replyAuthorLabel.userInteractionEnabled = NO;
        [_replyBgBtn addSubview:_replyAuthorLabel];

        _replyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _replyLabel.backgroundColor = [UIColor clearColor];
        _replyLabel.font = [MGPlatform systemFontOfSize:14.0f bold:NO];
        _replyLabel.userInteractionEnabled = NO;
        [_replyBgBtn addSubview:_replyLabel];

        _photoView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _photoView.contentMode = UIViewContentModeScaleToFill;
        _photoView.hidden = YES;
        [_bubbleView addSubview:_photoView];

        _albumContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _albumContainer.backgroundColor = [UIColor clearColor];
        _albumContainer.layer.cornerRadius = 12.0f;
        _albumContainer.clipsToBounds = YES;
        _albumContainer.hidden = YES;
        [_bubbleView addSubview:_albumContainer];

        _albumTileViews = [[NSMutableArray alloc] initWithCapacity:10];

        _photoTapBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _photoTapBtn.hidden = YES;
        [_photoTapBtn addTarget:self action:@selector(onPhotoTap) forControlEvents:UIControlEventTouchUpInside];
        [_bubbleView addSubview:_photoTapBtn];

        _photoMetaBg = [[UIView alloc] initWithFrame:CGRectZero];
        _photoMetaBg.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.46f];
        _photoMetaBg.layer.cornerRadius = 9.0f;
        _photoMetaBg.hidden = YES;
        _photoMetaBg.userInteractionEnabled = NO;
        [_bubbleView addSubview:_photoMetaBg];

        _playBadge = [[UIImageView alloc] initWithFrame:CGRectZero];
        _playBadge.image = [MGMessageBubbleCell playBadgeImage];
        _playBadge.hidden = YES;
        _playBadge.userInteractionEnabled = NO;
        [_bubbleView addSubview:_playBadge];

        _progressRing = [[CAShapeLayer layer] retain];
        _progressRing.fillColor = [UIColor clearColor].CGColor;
        _progressRing.strokeColor = [UIColor whiteColor].CGColor;
        _progressRing.lineWidth = 3.0f;
        _progressRing.lineCap = kCALineCapRound;
        _progressRing.hidden = YES;
        _progressRing.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(23.0f, 23.0f)
                                                            radius:19.0f
                                                        startAngle:-(CGFloat)M_PI_2
                                                          endAngle:(CGFloat)(M_PI * 1.5)
                                                         clockwise:YES].CGPath;
        [_playBadge.layer addSublayer:_progressRing];

        _progressLabel = [[UILabel alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 46.0f, 46.0f)];
        _progressLabel.font = [MGPlatform systemFontOfSize:11.0f bold:YES];
        _progressLabel.textColor = [UIColor whiteColor];
        _progressLabel.textAlignment = NSTextAlignmentCenter;
        _progressLabel.backgroundColor = [UIColor clearColor];
        _progressLabel.hidden = YES;
        [_playBadge addSubview:_progressLabel];

        _videoInfoPill = [[UILabel alloc] initWithFrame:CGRectZero];
        _videoInfoPill.font = [MGPlatform systemFontOfSize:11.0f semibold:YES];
        _videoInfoPill.textColor = [UIColor whiteColor];
        _videoInfoPill.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.50f];
        _videoInfoPill.textAlignment = NSTextAlignmentCenter;
        _videoInfoPill.layer.cornerRadius = 8.0f;
        _videoInfoPill.layer.masksToBounds = YES;
        _videoInfoPill.hidden = YES;
        _videoInfoPill.userInteractionEnabled = NO;
        [_bubbleView addSubview:_videoInfoPill];

        _photoHint = [[UILabel alloc] initWithFrame:CGRectZero];
        _photoHint.text = @"⏳";
        _photoHint.font = [MGPlatform systemFontOfSize:20.0f bold:NO];
        _photoHint.textAlignment = NSTextAlignmentCenter;
        _photoHint.backgroundColor = [UIColor clearColor];
        _photoHint.hidden = YES;
        _photoHint.userInteractionEnabled = NO;
        [_bubbleView addSubview:_photoHint];

        _fileCard = [[UIView alloc] initWithFrame:CGRectZero];
        _fileCard.backgroundColor = [UIColor clearColor];
        _fileCard.userInteractionEnabled = NO;
        _fileCard.hidden = YES;
        [_bubbleView addSubview:_fileCard];

        _fileIconView = [[UIImageView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 44.0f, 44.0f)];
        _fileIconView.contentMode = UIViewContentModeScaleAspectFit;
        _fileIconView.userInteractionEnabled = NO;
        [_fileCard addSubview:_fileIconView];

        _fileProgressRing = [[CAShapeLayer layer] retain];
        _fileProgressRing.fillColor = [UIColor clearColor].CGColor;
        _fileProgressRing.strokeColor = [UIColor whiteColor].CGColor;
        _fileProgressRing.lineWidth = 2.6f;
        _fileProgressRing.lineCap = kCALineCapRound;
        _fileProgressRing.hidden = YES;
        _fileProgressRing.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(22.0f, 22.0f)
                                                                radius:18.5f
                                                            startAngle:-(CGFloat)M_PI_2
                                                              endAngle:(CGFloat)(M_PI * 1.5)
                                                             clockwise:YES].CGPath;
        [_fileIconView.layer addSublayer:_fileProgressRing];

        _fileNameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _fileNameLabel.backgroundColor = [UIColor clearColor];
        _fileNameLabel.font = [MGPlatform systemFontOfSize:15.0f semibold:YES];
        _fileNameLabel.numberOfLines = 2;
        _fileNameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [_fileCard addSubview:_fileNameLabel];

        _fileMetaLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _fileMetaLabel.backgroundColor = [UIColor clearColor];
        _fileMetaLabel.font = [MGPlatform systemFontOfSize:12.0f bold:NO];
        _fileMetaLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [_fileCard addSubview:_fileMetaLabel];

        _fileProgressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        _fileProgressView.hidden = YES;
        [_fileCard addSubview:_fileProgressView];

        _senderLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _senderLabel.font = [MGPlatform systemFontOfSize:12.5f semibold:YES];
        _senderLabel.backgroundColor = [UIColor clearColor];
        [_bubbleView addSubview:_senderLabel];

        _textLabel = [[MGEmojiTextLabel alloc] initWithFrame:CGRectZero];
        _textLabel.font = [MGPlatform systemFontOfSize:MGChatThemeFontSize() bold:NO];
        _textLabel.backgroundColor = [UIColor clearColor];
        _textLabel.opaque = NO;
        _textLabel.numberOfLines = 0;
        _textLabel.userInteractionEnabled = YES;
        UITapGestureRecognizer *linkTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onTextTap:)];
        [_textLabel addGestureRecognizer:linkTap];
        [linkTap release];
        [_bubbleView addSubview:_textLabel];

        _timeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _timeLabel.font = [MGPlatform systemFontOfSize:11.0f bold:NO];
        _timeLabel.backgroundColor = [UIColor clearColor];
        _timeLabel.opaque = NO;
        _timeLabel.textAlignment = NSTextAlignmentRight;
        [_bubbleView addSubview:_timeLabel];

        _checkView = [[UIImageView alloc] initWithFrame:CGRectZero];
        [_bubbleView addSubview:_checkView];

        _clockMinView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _clockMinView.hidden = YES;
        [_bubbleView addSubview:_clockMinView];

        _voiceContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _voiceContainer.backgroundColor = [UIColor clearColor];
        _voiceContainer.hidden = YES;
        [_bubbleView addSubview:_voiceContainer];

        _voicePlayBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _voicePlayBtn.layer.cornerRadius = 21.0f;
        _voicePlayBtn.layer.masksToBounds = YES;
        [_voicePlayBtn addTarget:self action:@selector(onVoiceTap) forControlEvents:UIControlEventTouchUpInside];
        [_voiceContainer addSubview:_voicePlayBtn];

        _voiceWaveform = [[MGVoiceWaveformView alloc] initWithFrame:CGRectZero];
        _voiceWaveform.userInteractionEnabled = NO;
        [_voiceContainer addSubview:_voiceWaveform];

        _voiceDurLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _voiceDurLabel.font = [MGPlatform systemFontOfSize:12.0f semibold:YES];
        _voiceDurLabel.backgroundColor = [UIColor clearColor];
        [_voiceContainer addSubview:_voiceDurLabel];

        _voiceUnplayedDot = [[UIView alloc] initWithFrame:CGRectZero];
        _voiceUnplayedDot.layer.cornerRadius = 3.0f;
        _voiceUnplayedDot.layer.masksToBounds = YES;
        [_voiceContainer addSubview:_voiceUnplayedDot];

        _inlineButtonsContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _inlineButtonsContainer.backgroundColor = [UIColor clearColor];
        _inlineButtonsContainer.hidden = YES;
        [self.contentView addSubview:_inlineButtonsContainer];

        _inlineButtonViews = [[NSMutableArray alloc] init];

        _reactionsContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _reactionsContainer.backgroundColor = [UIColor clearColor];
        _reactionsContainer.hidden = YES;
        [_bubbleView addSubview:_reactionsContainer];

        _reactionButtons = [[NSMutableArray alloc] init];

        _stickerLottieView = [[MGLottieView alloc] initWithFrame:CGRectZero];
        _stickerLottieView.loopCount = 0;
        _stickerLottieView.hidden = YES;
        [_bubbleView addSubview:_stickerLottieView];

        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onLongPress:)];
        lp.minimumPressDuration = 0.42;
        lp.cancelsTouchesInView = NO;
        [self.contentView addGestureRecognizer:lp];
        [lp release];

        UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(onSwipeLeft:)];
        swipe.direction = UISwipeGestureRecognizerDirectionLeft;
        swipe.cancelsTouchesInView = NO;
        [self.contentView addGestureRecognizer:swipe];
        [swipe release];

        UITapGestureRecognizer *dt = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onDoubleTap:)];
        dt.numberOfTapsRequired = 2;
        dt.cancelsTouchesInView = NO;
        [self.contentView addGestureRecognizer:dt];
        [dt release];
    }
    return self;
}

- (void)dealloc {
    [_boundMsg release];
    [_lastBubbleImage release];
    [_rxReactions release];
    [_msName release];
    [_lastBodyText release];
    [_lastAttrBody release];
    [_lastTimeText release];
    [_plainEmoticon release];
    [_rxEmoticon release];
    [_msEmoticon release];
    [_styleEmoticon release];
    [_styleCheckColor release];
    [_voiceAccentColor release];
    [_voiceOutTextColor release];
    [_voiceSecondaryColor release];
    [_voiceGlyphColor release];
    [_boundInlineButtons release];
    [_inlineButtonViews release];
    [_inlineButtonsContainer release];
    [_reactionButtons release];
    [_reactionsContainer release];
    [_stickerLottieView release];
    [_voiceContainer release];
    [_voicePlayBtn release];
    [_voiceWaveform release];
    [_voiceDurLabel release];
    [_voiceUnplayedDot release];
    [_inlineDateBg release];
    [_inlineDateLabel release];
    [_bubbleView release];
    [_groupAvatarView release];
    [_groupAvatarTap release];
    [_fwdTapBtn release];
    [_fwdHeaderLabel release];
    [_fwdAvatarView release];
    [_fwdNameLabel release];
    [_replyBgBtn release];
    [_replyBar release];
    [_replyAuthorLabel release];
    [_replyLabel release];
    [_photoView release];
    [_albumContainer release];
    [_albumTileViews release];
    [_photoTapBtn release];
    [_photoMetaBg release];
    [_playBadge release];
    [_progressRing release];
    [_progressLabel release];
    [_videoInfoPill release];
    [_photoHint release];
    [_fileCard release];
    [_fileIconView release];
    [_fileProgressRing release];
    [_fileNameLabel release];
    [_fileMetaLabel release];
    [_fileProgressView release];
    [_senderLabel release];
    [_textLabel release];
    [_timeLabel release];
    [_checkView release];
    [_clockMinView release];
    [super dealloc];
}

- (void)applyBubbleImage:(UIImage *)img {
    if (_lastBubbleImage == img) return;
    [_lastBubbleImage release];
    _lastBubbleImage = [img retain];
    _bubbleView.image = img;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    _ckValid = NO;
    _clockSpinOn = NO;
    _needsDownloadResume = NO;
    _suppressMediaDownloads = NO;
}

- (BOOL)needsDownloadResume {
    return _needsDownloadResume;
}

- (void)applyCheckStateForOutgoing:(BOOL)outg
                           sending:(BOOL)isSending
                              read:(BOOL)readOut
                            visual:(BOOL)visual
                             color:(UIColor *)checkCol {
    CGFloat cr = 0.0f, cg = 0.0f, cb = 0.0f, ca = 1.0f;
    if (checkCol && [checkCol getRed:&cr green:&cg blue:&cb alpha:&ca]) {
        /* normalized below */
    } else if (checkCol) {
        const CGFloat *comps = CGColorGetComponents(checkCol.CGColor);
        size_t n = CGColorGetNumberOfComponents(checkCol.CGColor);
        if (n >= 4) { cr = comps[0]; cg = comps[1]; cb = comps[2]; ca = comps[3]; }
        else if (n == 2) { cr = cg = cb = comps[0]; ca = comps[1]; }
    }
    unsigned rgba = ((unsigned)(cr * 255.0f) << 24) | ((unsigned)(cg * 255.0f) << 16) |
                    ((unsigned)(cb * 255.0f) << 8) | (unsigned)(ca * 255.0f);
    if (_ckValid && _ckOutgoing == outg && _ckSending == isSending && _ckRead == readOut &&
        _ckVisual == visual && _ckColorKey == rgba) {
        return;
    }
    _ckValid = YES;
    _ckOutgoing = outg;
    _ckSending = isSending;
    _ckRead = readOut;
    _ckVisual = visual;
    _ckColorKey = rgba;
    if (!outg) {
        if (_clockSpinOn) {
            [_clockMinView.layer removeAnimationForKey:@"mgClockSpin"];
            _clockSpinOn = NO;
        }
        if (!_clockMinView.hidden) _clockMinView.hidden = YES;
        if (!_checkView.hidden) _checkView.hidden = YES;
        return;
    }
    if (_checkView.hidden) _checkView.hidden = NO;
    if (isSending) {
        UIImage *ci = [MGIconCatalog coloredIcon:MGIconClockFrame size:12.0f color:checkCol];
        if (_checkView.image != ci) _checkView.image = ci;
        if (_clockMinView.hidden) _clockMinView.hidden = NO;
        UIImage *cmi = [MGIconCatalog coloredIcon:MGIconClockMin size:12.0f color:checkCol];
        if (_clockMinView.image != cmi) _clockMinView.image = cmi;
        if (!_clockSpinOn) {
            CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
            spin.fromValue = [NSNumber numberWithDouble:0.0];
            spin.toValue = [NSNumber numberWithDouble:(M_PI * 2.0)];
            spin.duration = 1.0;
            spin.repeatCount = HUGE_VALF;
            [_clockMinView.layer addAnimation:spin forKey:@"mgClockSpin"];
            _clockSpinOn = YES;
        }
    } else {
        if (_clockSpinOn) {
            [_clockMinView.layer removeAnimationForKey:@"mgClockSpin"];
            _clockSpinOn = NO;
        }
        if (!_clockMinView.hidden) _clockMinView.hidden = YES;
        CGFloat iconSize = visual ? 13.0f : 14.0f;
        UIImage *ci = [MGIconCatalog coloredIcon:(readOut ? MGIconCheckDouble : MGIconCheckSingle)
                                             size:iconSize
                                            color:checkCol];
        if (_checkView.image != ci) _checkView.image = ci;
    }
}

- (void)onPhotoTap {
    if (_boundMsg && _delegate) {
        [_delegate messageCellDidTapPhoto:_boundMsg];
    }
}

- (void)onAlbumTileTap:(UIButton *)btn {
    if (!_boundMsg || !_delegate) return;
    NSInteger idx = btn.tag;
    if (idx >= 0 && idx < (NSInteger)_boundMsg.albumItems.count) {
        MGMessageItem *sub = [_boundMsg.albumItems objectAtIndex:(NSUInteger)idx];
        [_delegate messageCellDidTapPhoto:sub];
    }
}

- (void)onInlineButtonTap:(UIButton *)btn {
    if (!_boundMsg || !_delegate) return;
    NSInteger idx = btn.tag;
    if (idx >= 0 && idx < (NSInteger)_boundInlineButtons.count) {
        MGBotButtonItem *item = [_boundInlineButtons objectAtIndex:(NSUInteger)idx];
        [_delegate messageCell:self didTapInlineButton:item forMessage:_boundMsg buttonView:btn];
    }
}

- (void)onVoiceTap {
    if (_boundMsg && _delegate) {
        [_delegate messageCell:self didTapVoiceForMessage:_boundMsg];
    }
}

- (void)onLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateBegan && _boundMsg && _delegate) {
        [_delegate messageCell:self didLongPressMessage:_boundMsg];
    }
}

- (void)onSwipeLeft:(UISwipeGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateEnded && _boundMsg && _delegate) {
        [UIView animateWithDuration:0.12 animations:^{
            _bubbleView.transform = CGAffineTransformMakeTranslation(-28.0f, 0.0f);
        } completion:^(BOOL finished) {
            (void)finished;
            [UIView animateWithDuration:0.18 animations:^{
                _bubbleView.transform = CGAffineTransformIdentity;
            }];
        }];
        [_delegate messageCell:self didSwipeToReplyMessage:_boundMsg];
    }
}

- (void)onReplyTap {
    if (_boundMsg && _delegate) {
        [_delegate messageCell:self didTapReplyForMessage:_boundMsg];
    }
}

- (void)onGroupAvatarTap {
    if (_boundMsg && _delegate) {
        [_delegate messageCell:self didTapGroupAvatarForMessage:_boundMsg];
    }
}

- (void)onFwdTap {
    if (_boundMsg && _delegate) {
        [_delegate messageCell:self didTapForwardedFromForMessage:_boundMsg];
    }
}

- (void)onReactionPillTap:(UIButton *)btn {
    if (!_boundMsg || !_delegate) return;
    NSArray *items = [_boundMsg reactionItems];
    NSInteger idx = btn.tag;
    if (idx < 0 || idx >= (NSInteger)items.count) return;
    NSDictionary *entry = [items objectAtIndex:(NSUInteger)idx];
    NSString *key = [entry objectForKey:@"key"];
    if (!key.length) return;
    [MGAnimation bounceView:btn scale:1.30f duration:0.28];
    [MGPlatform triggerSelectionHaptic];
    [_delegate messageCell:self didTapReactionKey:key forMessage:_boundMsg];
}

- (void)onReactionPillLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan || !_boundMsg || !_delegate) return;
    UIButton *btn = (UIButton *)gr.view;
    if (![btn isKindOfClass:[UIButton class]]) return;
    NSArray *items = [_boundMsg reactionItems];
    NSInteger idx = btn.tag;
    if (idx < 0 || idx >= (NSInteger)items.count) return;
    NSDictionary *entry = [items objectAtIndex:(NSUInteger)idx];
    [MGPlatform triggerImpactHaptic];
    [_delegate messageCell:self didLongPressReactionEntry:entry pillButton:btn forMessage:_boundMsg];
}

- (void)onDoubleTap:(UITapGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateEnded && _boundMsg && _boundMsg.msgId > 0 && _delegate) {
        NSArray *recent = [[MGSession shared] recentReactions];
        NSString *quick = recent.count ? [recent objectAtIndex:0] : @"❤️";
        [MGPlatform triggerImpactHaptic];
        [_delegate messageCell:self didTapReactionKey:quick forMessage:_boundMsg];
    }
}

+ (UIImage *)voiceGlyphPlaying:(BOOL)playing downloading:(BOOL)downloading color:(UIColor *)col {
    CGFloat sz = 20.0f;
    if (!downloading) {
        /* Genuine Telegram play / pause glyphs from the original client assets. */
        UIImage *glyph = [MGIconCatalog coloredIcon:(playing ? MGIconPause : MGIconPlay)
                                               size:sz
                                              color:col];
        if (glyph) return glyph;
    }
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(sz, sz), NO, [UIScreen mainScreen].scale);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [col setFill];
    [col setStroke];
    if (downloading) {
        CGContextSetLineWidth(c, 2.2f);
        CGContextAddArc(c, sz * 0.5f, sz * 0.5f, 7.0f, -(CGFloat)M_PI_2, (CGFloat)M_PI, 0);
        CGContextStrokePath(c);
    } else if (playing) {
        UIBezierPath *p1 = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(4.0f, 3.0f, 4.0f, 14.0f) cornerRadius:1.5f];
        UIBezierPath *p2 = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(12.0f, 3.0f, 4.0f, 14.0f) cornerRadius:1.5f];
        [p1 fill];
        [p2 fill];
    } else {
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, 5.5f, 3.0f);
        CGContextAddLineToPoint(c, 16.5f, 10.0f);
        CGContextAddLineToPoint(c, 5.5f, 17.0f);
        CGContextClosePath(c);
        CGContextFillPath(c);
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (void)setVoicePlaying:(BOOL)playing downloading:(BOOL)downloading progress:(float)progress elapsed:(int32_t)elapsed {
    if (!_boundMsg || _boundMsg.mediaType != 6) return;
    MGTheme *th = [MGTheme current];
    BOOL outg = _boundMsg.outgoing;
    BOOL darkOutText = ![th.outgoingTextColor isEqual:[UIColor whiteColor]];
    UIColor *glyphCol = outg ? (darkOutText ? [UIColor colorWithRed:0.35f green:0.20f blue:0.0f alpha:1.0f] : th.outgoingBubbleBottomColor) : [UIColor whiteColor];
    [_voicePlayBtn setImage:[MGMessageBubbleCell voiceGlyphPlaying:playing downloading:downloading color:glyphCol] forState:UIControlStateNormal];
    _voiceWaveform.progress = progress;
    int32_t dur = (elapsed >= 0 && (playing || elapsed > 0)) ? elapsed : MAX(0, _boundMsg.docDuration);
    NSString *durStr = MGDurationString(dur);
    if (_voiceDurLabel.text != durStr && ![_voiceDurLabel.text isEqualToString:durStr]) _voiceDurLabel.text = durStr;
    _voiceUnplayedDot.hidden = !_boundMsg.mediaUnread;
}

- (UIImage *)snapshotForDisintegrationWithOutFrame:(CGRect *)outFrame inView:(UIView *)targetView {
    CGRect localBox = _bubbleView.frame;
    if (!_inlineButtonsContainer.hidden) {
        localBox = CGRectUnion(localBox, _inlineButtonsContainer.frame);
    }
    if (localBox.size.width < 4.0f || localBox.size.height < 4.0f) return nil;
    if (outFrame && targetView) {
        *outFrame = [self.contentView convertRect:localBox toView:targetView];
    }
    UIGraphicsBeginImageContextWithOptions(localBox.size, NO, [UIScreen mainScreen].scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextTranslateCTM(ctx, -localBox.origin.x, -localBox.origin.y);
    [self.contentView.layer renderInContext:ctx];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (void)onTextTap:(UITapGestureRecognizer *)gr {
    if (!_boundMsg || !_delegate || !_boundMsg.cachedLinks.count || !_boundMsg.cachedAttrText.length) return;
    CGPoint pt = [gr locationInView:_textLabel];
    CGRect bounds = _textLabel.bounds;
    if (bounds.size.width <= 1.0f || bounds.size.height <= 1.0f) return;

    CTFramesetterRef fs = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)_boundMsg.cachedAttrText);
    if (!fs) return;
    CGPathRef path = CGPathCreateWithRect(CGRectMake(0.0f, 0.0f, bounds.size.width, bounds.size.height + 8.0f), NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(fs, CFRangeMake(0, 0), path, NULL);
    CFRelease(path);
    CFRelease(fs);
    if (!frame) return;

    CFArrayRef lines = CTFrameGetLines(frame);
    CFIndex nLines = CFArrayGetCount(lines);
    CGPoint *origins = (CGPoint *)calloc((size_t)MAX(1, nLines), sizeof(CGPoint));
    CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), origins);

    CGFloat ctY = (bounds.size.height + 8.0f) - pt.y;
    CFIndex hitIdx = kCFNotFound;
    for (CFIndex i = 0; i < nLines; ++i) {
        CTLineRef line = (CTLineRef)CFArrayGetValueAtIndex(lines, i);
        CGFloat asc = 0.0f, desc = 0.0f, lead = 0.0f;
        CTLineGetTypographicBounds(line, &asc, &desc, &lead);
        CGFloat ly = origins[i].y;
        if (ctY >= ly - desc - 5.0f && ctY <= ly + asc + 5.0f) {
            CGPoint rel = CGPointMake(pt.x - origins[i].x, ctY - ly);
            hitIdx = CTLineGetStringIndexForPosition(line, rel);
            break;
        }
    }
    free(origins);
    CFRelease(frame);

    if (hitIdx == kCFNotFound) return;
    for (NSDictionary *item in _boundMsg.cachedLinks) {
        NSRange r = [[item objectForKey:@"range"] rangeValue];
        NSString *url = [item objectForKey:@"url"];
        if (!url.length) continue;
        if ((NSUInteger)hitIdx >= (r.location > 1 ? r.location - 1 : 0) &&
            (NSUInteger)hitIdx <= r.location + r.length + 1) {
            [_delegate messageCell:self didTapLink:url];
            return;
        }
    }
}

+ (CGSize)textSize:(NSString *)text maxWidth:(CGFloat)maxW font:(UIFont *)font {
    if (!text.length) return CGSizeZero;
    return [text sizeWithFont:font constrainedToSize:CGSizeMake(maxW, 2000.0f) lineBreakMode:NSLineBreakByWordWrapping];
}

+ (NSString *)formatFileSize:(int32_t)bytes {
    if (bytes <= 0) return @"";
    static NSNumberFormatter *nf = nil;
    static NSMutableDictionary *sSizeCache = nil;
    if (!nf) {
        nf = [[NSNumberFormatter alloc] init];
        [nf setNumberStyle:NSNumberFormatterDecimalStyle];
        [nf setMaximumFractionDigits:1];
        [nf setMinimumFractionDigits:1];
        sSizeCache = [[NSMutableDictionary alloc] init];
    }
    NSNumber *key = [NSNumber numberWithInt:bytes];
    NSString *cached = [sSizeCache objectForKey:key];
    if (cached) return cached;
    if (sSizeCache.count > 512) [sSizeCache removeAllObjects];
    double v = 0.0;
    NSString *unit = @"B";
    if (bytes < 1024) {
        v = bytes;
        unit = @"B";
        [nf setMaximumFractionDigits:0];
        [nf setMinimumFractionDigits:0];
    } else if (bytes < 1024 * 1024) {
        v = bytes / 1024.0;
        unit = @"KB";
        [nf setMaximumFractionDigits:1];
        [nf setMinimumFractionDigits:1];
    } else {
        v = bytes / (1024.0 * 1024.0);
        unit = @"MB";
        [nf setMaximumFractionDigits:1];
        [nf setMinimumFractionDigits:1];
    }
    NSString *num = [nf stringFromNumber:[NSNumber numberWithDouble:v]];
    NSString *result = [NSString stringWithFormat:@"%@ %@", num ? num : @"", unit];
    if (result) [sSizeCache setObject:result forKey:key];
    return result;
}

+ (UIImage *)playBadgeImage {
    static UIImage *img = nil;
    if (img) return img;
    CGFloat d = 46.0f;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(d, d), NO, [UIScreen mainScreen].scale);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(c, [UIColor colorWithWhite:0.0f alpha:0.52f].CGColor);
    CGContextFillEllipseInRect(c, CGRectMake(0.0f, 0.0f, d, d));
    UIImage *play = [MGIconCatalog coloredIcon:MGIconPlay size:32.0f color:[UIColor whiteColor]];
    if (play) [play drawInRect:CGRectMake((d - 32.0f) * 0.5f, (d - 32.0f) * 0.5f, 32.0f, 32.0f)];
    img = [UIGraphicsGetImageFromCurrentImageContext() retain];
    UIGraphicsEndImageContext();
    return img;
}

+ (UIImage *)downloadBadgeImage {
    static UIImage *img = nil;
    if (img) return img;
    CGFloat d = 46.0f;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(d, d), NO, [UIScreen mainScreen].scale);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(c, [UIColor colorWithWhite:0.0f alpha:0.52f].CGColor);
    CGContextFillEllipseInRect(c, CGRectMake(0.0f, 0.0f, d, d));
    /* Arrow glyph lifted from the original Telegram download asset (ring removed). */
    CGFloat isz = 24.0f;
    UIImage *arrow = [MGIconCatalog coloredIcon:MGIconDownloadArrow size:isz color:[UIColor whiteColor]];
    if (arrow) [arrow drawInRect:CGRectMake((d - isz) * 0.5f, (d - isz) * 0.5f, isz, isz)];
    img = [UIGraphicsGetImageFromCurrentImageContext() retain];
    UIGraphicsEndImageContext();
    return img;
}

+ (UIImage *)progressBgImage {
    static UIImage *img = nil;
    if (img) return img;
    CGFloat d = 46.0f;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(d, d), NO, [UIScreen mainScreen].scale);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(c, [UIColor colorWithWhite:0.0f alpha:0.62f].CGColor);
    CGContextFillEllipseInRect(c, CGRectMake(0.0f, 0.0f, d, d));
    CGContextSetStrokeColorWithColor(c, [UIColor colorWithWhite:1.0f alpha:0.25f].CGColor);
    CGContextSetLineWidth(c, 3.0f);
    CGContextStrokeEllipseInRect(c, CGRectMake(4.0f, 4.0f, d - 8.0f, d - 8.0f));
    img = [UIGraphicsGetImageFromCurrentImageContext() retain];
    UIGraphicsEndImageContext();
    return img;
}

+ (UIImage *)fileCircleImageForState:(NSInteger)state outgoing:(BOOL)outg {
    /* state: 0 = not downloaded (down arrow), 1 = downloading (close/cancel), 2 = cached (document) */
    static NSMutableDictionary *cache = nil;
    if (!cache) cache = [[NSMutableDictionary alloc] init];
    MGTheme *th = [MGTheme current];
    BOOL darkOutText = outg && ![th.outgoingTextColor isEqual:[UIColor whiteColor]];
    UIColor *circleCol = outg ? [UIColor whiteColor] : th.accentColor;
    UIColor *glyphCol = outg
        ? (darkOutText ? [UIColor colorWithRed:0.42f green:0.24f blue:0.0f alpha:1.0f] : th.outgoingBubbleBottomColor)
        : [UIColor whiteColor];
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [glyphCol getRed:&r green:&g blue:&b alpha:&a];
    NSString *key = [NSString stringWithFormat:@"%ld_%d_%02x%02x%02x_%d",
                     (long)state, outg ? 1 : 0,
                     (unsigned)(r * 255.0f), (unsigned)(g * 255.0f), (unsigned)(b * 255.0f),
                     th.isDark ? 1 : 0];
    UIImage *hit = [cache objectForKey:key];
    if (hit) return hit;

    CGFloat d = 44.0f;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(d, d), NO, [UIScreen mainScreen].scale);
    [circleCol setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0.0f, 0.0f, d, d)] fill];

    MGIconKind kind = (state == 0) ? MGIconDownloadArrow : ((state == 1) ? MGIconClose : MGIconFileDocument);
    CGFloat isz = (state == 0) ? 26.0f : ((state == 1) ? 16.0f : 28.0f);
    UIImage *glyph = [MGIconCatalog coloredIcon:kind size:isz color:glyphCol];
    if (glyph) [glyph drawInRect:CGRectMake((d - isz) * 0.5f, (d - isz) * 0.5f, isz, isz)];

    UIImage *img = [UIGraphicsGetImageFromCurrentImageContext() retain];
    UIGraphicsEndImageContext();
    if (img) {
        [cache setObject:img forKey:key];
        [img release];
    }
    return [cache objectForKey:key];
}

+ (NSString *)displayTextForMessage:(MGMessageItem *)msg {
    if (msg.albumItems.count > 1) {
        for (MGMessageItem *sub in msg.albumItems) {
            if (sub.text.length > 0) return sub.text;
        }
        return @"";
    }
    if (msg.mediaType == 3 || msg.mediaType == 7 || msg.mediaType == 8) {
        /* Files, audio and round video messages are rendered by dedicated views; text is caption only. */
        return msg.text ? msg.text : @"";
    }
    if (msg.mediaType == 6) {
        /* Voice bubbles render their own duration/waveform; captions are not displayed. */
        return @"";
    }
    return msg.text ? msg.text : @"";
}

static NSString *MGDurationString(int32_t seconds) {
    if (seconds < 0) seconds = 0;
    static NSMutableDictionary *sCache = nil;
    if (!sCache) sCache = [[NSMutableDictionary alloc] init];
    NSNumber *key = [NSNumber numberWithInt:seconds];
    NSString *cached = [sCache objectForKey:key];
    if (cached) return cached;
    if (sCache.count > 256) [sCache removeAllObjects];
    NSString *str = [NSString stringWithFormat:@"%02d:%02d", (int)(seconds / 60), (int)(seconds % 60)];
    if (str) [sCache setObject:str forKey:key];
    return str;
}

+ (CGFloat)durationLabelWidth:(NSString *)text {
    static NSMutableDictionary *sWidths = nil;
    if (!sWidths) sWidths = [[NSMutableDictionary alloc] init];
    NSNumber *cached = [sWidths objectForKey:text];
    if (cached) return (CGFloat)[cached floatValue];
    if (sWidths.count > 256) [sWidths removeAllObjects];
    CGSize dsz = [text sizeWithFont:[MGPlatform systemFontOfSize:12.0f semibold:YES]];
    CGFloat w = ceilf(dsz.width) + 2.0f;
    if (text) [sWidths setObject:[NSNumber numberWithFloat:(float)w] forKey:text];
    return w;
}

+ (UIColor *)senderColorForId:(int64_t)uid {
    static const NSUInteger palette[7] = {
        0xE35A5A, 0xE08A3C, 0x9B6BD6, 0x4CAF50, 0x2FA8B5, 0x3D7DD8, 0xD45C9A
    };
    static UIColor *colors[7] = { nil };
    int64_t v = uid < 0 ? -uid : uid;
    NSUInteger idx = (NSUInteger)(v % 7);
    if (!colors[idx]) {
        NSUInteger rgb = palette[idx];
        colors[idx] = [[UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0f
                                       green:((rgb >> 8) & 0xff) / 255.0f
                                        blue:(rgb & 0xff) / 255.0f
                                       alpha:1.0f] retain];
    }
    return colors[idx];
}

static BOOL MGTextMayContainURLOrMention(NSString *body) {
    NSUInteger len = body.length;
    if (!len) return NO;
    unichar buf[128];
    NSUInteger pos = 0;
    BOOL prevPossibleDot = NO;
    while (pos < len) {
        NSUInteger chunk = MIN(len - pos, (NSUInteger)128);
        [body getCharacters:buf range:NSMakeRange(pos, chunk)];
        for (NSUInteger k = 0; k < chunk; ++k) {
            unichar c = buf[k];
            if (c == '@') return YES;
            if (prevPossibleDot) {
                if (c > ' ' && c != '"' && c != ')' && c != ']' && c != ',' && c != ';' && c != '!') return YES;
                prevPossibleDot = NO;
            }
            if (c == '.' && k + 1 < chunk) {
                unichar n = buf[k + 1];
                if (n > ' ' && n != '"' && n != ')' && n != ']' && n != ',' && n != ';') {
                    prevPossibleDot = NO;
                    return YES;
                }
            } else if (c == '.' && k + 1 == chunk && pos + chunk < len) {
                prevPossibleDot = YES;
            } else if (c == ':' && k + 2 < chunk && buf[k + 1] == '/' && buf[k + 2] == '/') {
                return YES;
            }
        }
        pos += chunk;
    }
    return prevPossibleDot;
}

+ (NSAttributedString *)attributedBodyForMessage:(MGMessageItem *)msg outgoing:(BOOL)outg {
    NSString *body = [self displayTextForMessage:msg];
    if (!body.length) return nil;
    BOOL sameSource = (msg.cachedAttrSource == body) ||
                      (msg.cachedAttrSource && [msg.cachedAttrSource isEqualToString:body]);
    if (sameSource) {
        if (msg.cachedBodyPlain) return nil;
        if (msg.cachedAttrText && msg.cachedAttrOutgoing == outg) return msg.cachedAttrText;
    }

    NSString *entStr = msg.entities;
    NSString *rawText = msg.text;
    if (msg.albumItems.count > 1 && !rawText.length) {
        for (MGMessageItem *sub in msg.albumItems) {
            if (sub.text.length > 0) {
                rawText = sub.text;
                entStr = sub.entities;
                break;
            }
        }
    }
    if (entStr.length == 0 && !MGTextMayContainURLOrMention(body)) {
        if (MGEmojiInlineRuns(body).count == 0) {
            msg.cachedAttrSource = body;
            msg.cachedAttrOutgoing = outg;
            msg.cachedLinks = nil;
            msg.cachedBodyPlain = YES;
            msg.cachedAttrText = nil;
            return nil;
        }
    }

    if (![MGPlatform isAtLeastIOS:6 minor:0]) {
        msg.cachedAttrSource = body;
        msg.cachedAttrOutgoing = outg;
        msg.cachedLinks = nil;
        msg.cachedBodyPlain = YES;
        msg.cachedAttrText = nil;
        return nil;
    }

    MGTheme *th = [MGTheme current];
    CGFloat chatFontSz = MGChatThemeFontSize();
    UIFont *regFont = [MGPlatform systemFontOfSize:chatFontSz bold:NO];
    UIFont *boldFont = [MGPlatform systemFontOfSize:chatFontSz bold:YES];
    UIFont *italFont = [UIFont italicSystemFontOfSize:chatFontSz];
    CGFloat codeSz = MAX(11.0f, chatFontSz - 1.5f);
    UIFont *codeFont = [UIFont fontWithName:@"Menlo-Regular" size:codeSz];
    if (!codeFont) codeFont = [UIFont fontWithName:@"Courier" size:codeSz];
    UIColor *baseCol = outg ? th.outgoingTextColor : th.primaryTextColor;
    BOOL darkOutText = ![th.outgoingTextColor isEqual:[UIColor whiteColor]];
    CGFloat accR = 0.0f, accG = 0.0f, accB = 0.0f, accA = 1.0f;
    BOOL lightAcc = ([th.accentColor getRed:&accR green:&accG blue:&accB alpha:&accA] &&
                     (0.299f * accR + 0.587f * accG + 0.114f * accB) > 0.60f);
    UIColor *darkAccent = lightAcc ? [UIColor colorWithRed:0.48f green:0.28f blue:0.0f alpha:1.0f] : th.accentColor;
    UIColor *linkCol = (outg && !darkOutText)
        ? [UIColor colorWithRed:1.0f green:0.96f blue:0.86f alpha:1.0f]
        : (outg ? darkAccent : th.accentColor);
    UIColor *codeBg = (outg && !darkOutText)
        ? [UIColor colorWithWhite:0.0f alpha:0.20f]
        : [UIColor colorWithWhite:(th.isDark ? 1.0f : 0.0f) alpha:(th.isDark ? 0.12f : 0.07f)];

    NSMutableAttributedString *attr = [[[NSMutableAttributedString alloc] initWithString:body] autorelease];
    NSRange full = NSMakeRange(0, body.length);
    [attr addAttribute:NSFontAttributeName value:regFont range:full];
    [attr addAttribute:NSForegroundColorAttributeName value:baseCol range:full];

    NSMutableArray *links = [NSMutableArray array];
    NSMutableArray *customEmojiRuns = [NSMutableArray array];
    NSMutableArray *missingCustomEmojiIds = [NSMutableArray array];
    NSUInteger baseShift = 0;
    if ((msg.mediaType == 3 || msg.mediaType == 6 || msg.mediaType == 7) && rawText.length && body.length > rawText.length) {
        baseShift = body.length - rawText.length;
    }

    if (entStr.length > 0 && rawText.length > 0) {
        NSArray *lines = [entStr componentsSeparatedByString:@"\n"];
        for (NSString *ln in lines) {
            if (!ln.length) continue;
            NSArray *cols = [ln componentsSeparatedByString:@"\t"];
            if (cols.count < 3) continue;
            NSString *k = [cols objectAtIndex:0];
            NSInteger off = [[cols objectAtIndex:1] integerValue] + (NSInteger)baseShift;
            NSInteger len = [[cols objectAtIndex:2] integerValue];
            NSString *extra = (cols.count > 3) ? [cols objectAtIndex:3] : @"";
            if (off < 0 || len <= 0 || (NSUInteger)(off + len) > body.length) continue;
            NSRange r = NSMakeRange((NSUInteger)off, (NSUInteger)len);

            if ([k isEqualToString:@"b"]) {
                [attr addAttribute:NSFontAttributeName value:boldFont range:r];
            } else if ([k isEqualToString:@"i"]) {
                [attr addAttribute:NSFontAttributeName value:italFont range:r];
            } else if ([k isEqualToString:@"c"]) {
                if (codeFont) [attr addAttribute:NSFontAttributeName value:codeFont range:r];
                [attr addAttribute:NSBackgroundColorAttributeName value:codeBg range:r];
            } else if ([k isEqualToString:@"s"]) {
                [attr addAttribute:NSStrikethroughStyleAttributeName value:[NSNumber numberWithInt:NSUnderlineStyleSingle] range:r];
            } else if ([k isEqualToString:@"u"]) {
                [attr addAttribute:NSUnderlineStyleAttributeName value:[NSNumber numberWithInt:NSUnderlineStyleSingle] range:r];
            } else if ([k isEqualToString:@"q"]) {
                [attr addAttribute:NSFontAttributeName value:italFont range:r];
                [attr addAttribute:NSBackgroundColorAttributeName value:codeBg range:r];
            } else if ([k isEqualToString:@"l"] || [k isEqualToString:@"t"] ||
                       [k isEqualToString:@"m"] || [k isEqualToString:@"e"] ||
                       [k isEqualToString:@"h"]) {
                NSString *sub = [body substringWithRange:r];
                NSString *targetUrl = extra.length ? extra : sub;
                if ([k isEqualToString:@"m"] && [targetUrl hasPrefix:@"@"] && targetUrl.length > 1) {
                    targetUrl = [@"https://t.me/" stringByAppendingString:[targetUrl substringFromIndex:1]];
                } else if ([k isEqualToString:@"e"] && ![targetUrl hasPrefix:@"mailto:"]) {
                    targetUrl = [@"mailto:" stringByAppendingString:targetUrl];
                } else if ([k isEqualToString:@"l"] && [targetUrl rangeOfString:@"://"].location == NSNotFound) {
                    targetUrl = [@"https://" stringByAppendingString:targetUrl];
                }
                if (![k isEqualToString:@"h"]) {
                    [attr addAttribute:NSForegroundColorAttributeName value:linkCol range:r];
                    [attr addAttribute:NSUnderlineStyleAttributeName value:[NSNumber numberWithInt:NSUnderlineStyleSingle] range:r];
                    [links addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                      [NSValue valueWithRange:r], @"range",
                                      targetUrl, @"url", nil]];
                } else {
                    [attr addAttribute:NSForegroundColorAttributeName value:linkCol range:r];
                }
            } else if ([k isEqualToString:@"x"] && extra.length > 0) {
                int64_t ceDocId = (int64_t)[extra longLongValue];
                if (ceDocId != 0) {
                    CGFloat ceSz = floorf(chatFontSz * 1.25f + 0.5f);
                    UIImage *ceImg = [[MGSession shared] cachedCustomEmojiImageForDocId:ceDocId size:ceSz];
                    if (ceImg) {
                        [customEmojiRuns addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                                    [NSValue valueWithRange:r], @"range",
                                                    ceImg, @"image",
                                                    nil]];
                    } else {
                        [missingCustomEmojiIds addObject:[NSNumber numberWithLongLong:ceDocId]];
                    }
                }
            }
        }
    }
    if (missingCustomEmojiIds.count > 0) {
        CGFloat ceSz = floorf(chatFontSz * 1.25f + 0.5f);
        [[MGSession shared] requestCustomEmojiImagesForDocIds:missingCustomEmojiIds size:ceSz];
    }

    /* Fallback plain URL + @username detection only when text actually contains '.' or '@' */
    if ([body rangeOfString:@"."].location != NSNotFound || [body rangeOfString:@"://"].location != NSNotFound) {
        static NSDataDetector *sUrlDetector = nil;
        if (!sUrlDetector) {
            sUrlDetector = [[NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:NULL] retain];
        }
        if (sUrlDetector) {
            NSArray *matches = [sUrlDetector matchesInString:body options:0 range:full];
            for (NSTextCheckingResult *m in matches) {
                NSRange r = m.range;
                if (r.location == NSNotFound || r.length == 0) continue;
                BOOL dup = NO;
                for (NSDictionary *ex in links) {
                    if (NSIntersectionRange([[ex objectForKey:@"range"] rangeValue], r).length > 0) { dup = YES; break; }
                }
                if (!dup && m.URL) {
                    [attr addAttribute:NSForegroundColorAttributeName value:linkCol range:r];
                    [attr addAttribute:NSUnderlineStyleAttributeName value:[NSNumber numberWithInt:NSUnderlineStyleSingle] range:r];
                    [links addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                      [NSValue valueWithRange:r], @"range",
                                      m.URL.absoluteString, @"url", nil]];
                }
            }
        }
    }

    if ([body rangeOfString:@"@"].location != NSNotFound) {
        static NSRegularExpression *sMentionRegex = nil;
        if (!sMentionRegex) {
            sMentionRegex = [[NSRegularExpression regularExpressionWithPattern:@"(?<![A-Za-z0-9_])@[A-Za-z0-9_]{3,32}"
                                                                       options:0
                                                                         error:NULL] retain];
        }
        if (sMentionRegex) {
            NSArray *ms = [sMentionRegex matchesInString:body options:0 range:full];
            for (NSTextCheckingResult *m in ms) {
                NSRange r = m.range;
                BOOL dup = NO;
                for (NSDictionary *ex in links) {
                    if (NSIntersectionRange([[ex objectForKey:@"range"] rangeValue], r).length > 0) { dup = YES; break; }
                }
                if (!dup) {
                    NSString *uname = [body substringWithRange:NSMakeRange(r.location + 1, r.length - 1)];
                    [attr addAttribute:NSForegroundColorAttributeName value:linkCol range:r];
                    [links addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                      [NSValue valueWithRange:r], @"range",
                                      [@"https://t.me/" stringByAppendingString:uname], @"url", nil]];
                }
            }
        }
    }

    /* Merge Telegram Premium Custom Emoji runs with standard Twemoji runs.
       Custom emojis override any overlapping standard emoji fallback at the same range. */
    NSArray *baseEmojiRuns = MGEmojiInlineRuns(body);
    NSMutableArray *emojiRuns = [NSMutableArray array];
    if (customEmojiRuns.count > 0) {
        [emojiRuns addObjectsFromArray:customEmojiRuns];
        for (NSDictionary *std in baseEmojiRuns) {
            NSRange sr = [[std objectForKey:@"range"] rangeValue];
            BOOL overlaps = NO;
            for (NSDictionary *ce in customEmojiRuns) {
                NSRange cr = [[ce objectForKey:@"range"] rangeValue];
                if (NSIntersectionRange(sr, cr).length > 0) { overlaps = YES; break; }
            }
            if (!overlaps) [emojiRuns addObject:std];
        }
        [emojiRuns sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            NSUInteger la = [[a objectForKey:@"range"] rangeValue].location;
            NSUInteger lb = [[b objectForKey:@"range"] rangeValue].location;
            if (la < lb) return NSOrderedAscending;
            if (la > lb) return NSOrderedDescending;
            return NSOrderedSame;
        }];
    } else {
        [emojiRuns addObjectsFromArray:baseEmojiRuns];
    }
    if (emojiRuns.count) {
        for (NSInteger i = (NSInteger)emojiRuns.count - 1; i >= 0; --i) {
            NSDictionary *entry = [emojiRuns objectAtIndex:(NSUInteger)i];
            NSRange r = [[entry objectForKey:@"range"] rangeValue];
            UIImage *image = [entry objectForKey:@"image"];
            CTRunDelegateCallbacks callbacks = { kCTRunDelegateVersion1,
                MGEmojiRunRelease, MGEmojiRunAscent, MGEmojiRunDescent, MGEmojiRunWidth };
            CTRunDelegateRef delegate = CTRunDelegateCreate(&callbacks, [image retain]);
            if (!delegate) continue;
            [attr replaceCharactersInRange:r withString:@"\ufffc"];
            NSRange displayRange = NSMakeRange(r.location, 1);
            [attr addAttribute:NSFontAttributeName value:regFont range:displayRange];
            [attr addAttribute:MGInlineEmojiImageAttribute value:image range:displayRange];
            [attr addAttribute:(NSString *)kCTRunDelegateAttributeName
                         value:(id)delegate range:displayRange];
            CFRelease(delegate);
        }
        [attr addAttribute:MGInlineEmojiMarkerAttribute value:@YES range:NSMakeRange(0, attr.length)];
        for (NSUInteger li = 0; li < links.count; ++li) {
            NSMutableDictionary *link = [NSMutableDictionary dictionaryWithDictionary:[links objectAtIndex:li]];
            NSRange old = [[link objectForKey:@"range"] rangeValue];
            NSInteger startDelta = 0, endDelta = 0;
            for (NSDictionary *entry in emojiRuns) {
                NSRange er = [[entry objectForKey:@"range"] rangeValue];
                NSInteger delta = 1 - (NSInteger)er.length;
                if (NSMaxRange(er) <= old.location) startDelta += delta;
                if (NSMaxRange(er) <= NSMaxRange(old)) endDelta += delta;
            }
            NSInteger newStart = (NSInteger)old.location + startDelta;
            NSInteger newEnd = (NSInteger)NSMaxRange(old) + endDelta;
            if (newStart >= 0 && newEnd > newStart) {
                [link setObject:[NSValue valueWithRange:NSMakeRange((NSUInteger)newStart,
                                                                    (NSUInteger)(newEnd - newStart))]
                         forKey:@"range"];
                [links replaceObjectAtIndex:li withObject:link];
            }
        }
    }

    msg.cachedAttrSource = body;
    msg.cachedAttrOutgoing = outg;
    msg.cachedLinks = links;
    if (entStr.length == 0 && links.count == 0 && emojiRuns.count == 0 && missingCustomEmojiIds.count == 0) {
        msg.cachedBodyPlain = YES;
        msg.cachedAttrText = nil;
        return nil;
    }
    if (missingCustomEmojiIds.count > 0) {
        /* Do not cache permanently until pending custom emoji assets finish loading */
        msg.cachedBodyPlain = NO;
        msg.cachedAttrText = nil;
        return attr;
    }
    msg.cachedBodyPlain = NO;
    msg.cachedAttrText = attr;
    return attr;
}

+ (CGSize)attrTextSize:(NSAttributedString *)attr maxWidth:(CGFloat)maxW {
    if (!attr.length) return CGSizeZero;
    CTFramesetterRef fs = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)attr);
    if (!fs) return [attr.string sizeWithFont:[MGPlatform systemFontOfSize:MGChatThemeFontSize() bold:NO]
                            constrainedToSize:CGSizeMake(maxW, 2000.0f)
                                lineBreakMode:NSLineBreakByWordWrapping];
    CGSize fit = CTFramesetterSuggestFrameSizeWithConstraints(fs, CFRangeMake(0, 0), NULL,
                                                              CGSizeMake(maxW, 2000.0f), NULL);
    CFRelease(fs);
    return CGSizeMake(ceilf(fit.width), ceilf(fit.height));
}

+ (NSArray *)albumTileRectsForCount:(NSUInteger)count width:(CGFloat)pw outHeight:(CGFloat *)outH {
    CGFloat gap = 2.0f;
    NSMutableArray *rects = [NSMutableArray arrayWithCapacity:count];
    if (count == 2) {
        CGFloat w = floorf((pw - gap) * 0.5f);
        CGFloat h = floorf(pw * 0.62f);
        [rects addObject:[NSValue valueWithCGRect:CGRectMake(0.0f, 0.0f, w, h)]];
        [rects addObject:[NSValue valueWithCGRect:CGRectMake(w + gap, 0.0f, pw - w - gap, h)]];
        if (outH) *outH = h;
        return rects;
    }
    if (count == 3) {
        CGFloat h = floorf(pw * 0.72f);
        CGFloat w1 = floorf(pw * 0.58f);
        CGFloat w2 = pw - w1 - gap;
        CGFloat h2 = floorf((h - gap) * 0.5f);
        [rects addObject:[NSValue valueWithCGRect:CGRectMake(0.0f, 0.0f, w1, h)]];
        [rects addObject:[NSValue valueWithCGRect:CGRectMake(w1 + gap, 0.0f, w2, h2)]];
        [rects addObject:[NSValue valueWithCGRect:CGRectMake(w1 + gap, h2 + gap, w2, h - h2 - gap)]];
        if (outH) *outH = h;
        return rects;
    }

    /* Balanced rows of 2 or 3 tiles for 4..10 items */
    int rows[4] = {0};
    int nRows = 0;
    if (count == 4) { rows[0] = 2; rows[1] = 2; nRows = 2; }
    else if (count == 5) { rows[0] = 2; rows[1] = 3; nRows = 2; }
    else if (count == 6) { rows[0] = 3; rows[1] = 3; nRows = 2; }
    else if (count == 7) { rows[0] = 2; rows[1] = 2; rows[2] = 3; nRows = 3; }
    else if (count == 8) { rows[0] = 2; rows[1] = 3; rows[2] = 3; nRows = 3; }
    else if (count == 9) { rows[0] = 3; rows[1] = 3; rows[2] = 3; nRows = 3; }
    else { rows[0] = 2; rows[1] = 2; rows[2] = 3; rows[3] = 3; nRows = 4; }

    CGFloat y = 0.0f;
    NSUInteger idx = 0;
    for (int r = 0; r < nRows && idx < count; ++r) {
        int cols = rows[r];
        if (idx + (NSUInteger)cols > count) cols = (int)(count - idx);
        CGFloat rowH = (nRows >= 3)
            ? ((cols == 2) ? floorf(pw * 0.38f) : floorf(pw * 0.31f))
            : ((cols == 2) ? floorf(pw * 0.43f) : floorf(pw * 0.34f));
        CGFloat colW = floorf((pw - gap * (CGFloat)(cols - 1)) / (CGFloat)cols);
        CGFloat x = 0.0f;
        for (int c = 0; c < cols; ++c) {
            CGFloat w = (c == cols - 1) ? (pw - x) : colW;
            [rects addObject:[NSValue valueWithCGRect:CGRectMake(x, y, w, rowH)]];
            x += w + gap;
            idx++;
        }
        y += rowH + ((r < nRows - 1) ? gap : 0.0f);
    }
    if (outH) *outH = y;
    return rects;
}

+ (void)ensureGeometryForMessage:(MGMessageItem *)msg width:(CGFloat)width {
    [self ensureGeometryForMessage:msg width:width isGroupChat:NO];
}

+ (void)ensureGeometryForMessage:(MGMessageItem *)msg width:(CGFloat)width isGroupChat:(BOOL)isGroupChat {
    if (fabsf((float)(msg.cachedLayoutWidth - width)) < 0.5f && msg.cachedRowHeight > 0.0f) {
        return;
    }
    BOOL hasTailLane = (msg.hasTail || msg.mergeTop || msg.mergeBottom);
    CGFloat tailLane = hasTailLane ? 6.0f : 0.0f;
    CGFloat horizPad = 22.0f + tailLane;
    BOOL reserveAvatarCol = (isGroupChat && !msg.outgoing) || (msg.showSenderName && !msg.outgoing);
    CGFloat baseMaxBubbleW = (width <= 500.0f)
        ? MIN(246.0f, floorf(width * 0.77f))
        : MIN(floorf(width * 0.65f), 460.0f);
    if (baseMaxBubbleW < 120.0f) baseMaxBubbleW = MAX(120.0f, width - 36.0f);
    CGFloat maxBubbleW = baseMaxBubbleW - (reserveAvatarCol ? 36.0f : 0.0f);
    CGFloat maxTextW = maxBubbleW - horizPad;
    BOOL isAlbum = (msg.albumItems.count > 1);
    BOOL isPhoto = (msg.mediaType == 1 && msg.photoId != 0);
    BOOL isVoice = (!isAlbum && msg.mediaType == 6 && msg.docId != 0);
    BOOL isVisual = isAlbum || isPhoto || ((msg.mediaType == 2 || msg.mediaType == 4 || msg.mediaType == 5 || msg.mediaType == 8) && msg.docId != 0);
    NSString *body = [self displayTextForMessage:msg];
    BOOL hasText = body.length > 0;
    NSAttributedString *attr = hasText ? [self attributedBodyForMessage:msg outgoing:msg.outgoing] : nil;
    CGSize textSz = CGSizeZero;
    if (hasText) {
        if (attr) textSz = [self attrTextSize:attr maxWidth:maxTextW];
        else textSz = [self textSize:body maxWidth:maxTextW font:[MGPlatform systemFontOfSize:MGChatThemeFontSize() bold:NO]];
    } else if (isVisual || isVoice) {
        textSz = CGSizeZero;
    } else {
        textSz = CGSizeMake(20.0f, 20.0f);
    }
    BOOL hasReply = (msg.replyPreview.length > 0 || msg.replyToMsgId > 0);
    BOOL showSender = (msg.showSenderName && !msg.outgoing && msg.senderName.length > 0);
    BOOL hasFwd = (msg.fwdFromName.length > 0);
    CGFloat senderH = showSender ? 17.0f : 0.0f;
    CGFloat fwdH = hasFwd ? 36.0f : 0.0f;
    CGFloat dateOffset = msg.showDateHeader ? 34.0f : 0.0f;
    CGFloat rowSpacing = msg.mergeBottom ? 1.0f : 2.0f;
    CGFloat fwdW = 0.0f;
    if (hasFwd) {
        CGSize fhSz = [self textSize:MGLoc(@"Chat.ForwardedFrom") maxWidth:maxTextW font:[MGPlatform systemFontOfSize:12.0f semibold:YES]];
        CGSize fnSz = [self textSize:msg.fwdFromName maxWidth:maxTextW - 22.0f font:[MGPlatform systemFontOfSize:12.5f semibold:YES]];
        fwdW = MAX(fhSz.width, 22.0f + fnSz.width);
    }
    CGSize replySz = hasReply ? [self textSize:(msg.replyPreview.length ? msg.replyPreview : @"...") maxWidth:maxTextW - 16.0f font:[MGPlatform systemFontOfSize:14.0f bold:NO]] : CGSizeZero;
    CGSize repAuthSz = (hasReply && msg.replyAuthor.length) ? [self textSize:msg.replyAuthor maxWidth:maxTextW - 16.0f font:[MGPlatform systemFontOfSize:14.0f semibold:YES]] : CGSizeZero;
    CGFloat maxRepW = MAX(replySz.width, repAuthSz.width);
    CGFloat metaW = msg.outgoing ? 60.0f : 42.0f;
    CGFloat replyH = hasReply ? 42.0f : 0.0f;

    NSArray *rxItems = [msg reactionItems];
    CGSize rxSz = CGSizeZero;
    CGFloat rxLastLineW = 0.0f;
    if (rxItems.count > 0) {
        UIFont *cntFont = MGMediumFontOfSize(11.0f);
        CGFloat x = 0.0f, y = 0.0f, maxUsedW = 0.0f;
        CGFloat pillH = 30.0f, hGap = 6.0f, vGap = 6.0f;
        CGFloat availW = MAX(80.0f, maxTextW);
        for (NSDictionary *entry in rxItems) {
            NSInteger cnt = [[entry objectForKey:@"count"] integerValue];
            NSArray *reactors = [entry objectForKey:@"reactors"];
            CGFloat pw = MGRxPillWidth(cnt, reactors, cntFont);
            if (x > 0.0f && x + pw > availW) {
                x = 0.0f;
                y += pillH + vGap;
            }
            x += pw;
            rxLastLineW = x;
            if (x > maxUsedW) maxUsedW = x;
            x += hGap;
        }
        rxSz = CGSizeMake(MIN(availW, maxUsedW), y + pillH);
    }
    msg.cachedReactionsHeight = rxSz.height;

    if (isVoice) {
        BOOL hasInline = [msg hasInlineMarkup];
        CGFloat inlineH = 0.0f;
        if (hasInline) {
            NSArray *rows = [msg markupRows];
            inlineH = 4.0f + (CGFloat)rows.count * 38.0f + (CGFloat)(rows.count > 0 ? rows.count - 1 : 0) * 4.0f;
        }
        CGFloat bubbleW = MIN(252.0f + tailLane, maxBubbleW);
        if (bubbleW < 214.0f + tailLane) bubbleW = MIN(214.0f + tailLane, maxBubbleW);
        if (hasFwd) bubbleW = MAX(bubbleW, MIN(maxBubbleW, fwdW + horizPad));
        if (rxSz.width > 0.0f) bubbleW = MAX(bubbleW, MIN(maxBubbleW, rxSz.width + horizPad));
        CGFloat topExtra = (hasReply || showSender || hasFwd) ? (6.0f + fwdH + replyH + senderH) : 0.0f;
        CGFloat bubbleH = topExtra + 66.0f + (rxSz.height > 0.0f ? (rxSz.height + 16.0f) : 0.0f);
        msg.cachedLayoutWidth = width;
        msg.cachedPhotoSize = CGSizeZero;
        msg.cachedTextSize = CGSizeZero;
        msg.cachedBubbleWidth = bubbleW;
        msg.cachedBubbleHeight = bubbleH;
        msg.cachedInlineMeta = NO;
        msg.cachedInlineMarkupHeight = inlineH;
        msg.cachedRowHeight = dateOffset + bubbleH + inlineH + rowSpacing;
        return;
    }

    if (isVisual) {
        CGFloat maxPW = MIN(272.0f, maxBubbleW - 4.0f - tailLane);
        CGFloat pw = maxPW;
        CGFloat ph = 0.0f;
        if (isAlbum) {
            [self albumTileRectsForCount:msg.albumItems.count width:pw outHeight:&ph];
        } else {
            int32_t mw = isPhoto ? msg.photoW : msg.docW;
            int32_t mh = isPhoto ? msg.photoH : msg.docH;
            if (msg.mediaType == 4) {
                pw = MIN(160.0f, maxPW);
            } else if (msg.mediaType == 5) {
                pw = MIN(220.0f, maxPW);
            } else if (msg.mediaType == 8) {
                pw = msg.roundExpanded ? MIN(276.0f, floorf(width * 0.86f)) : MIN(196.0f, maxPW - 4.0f);
            }
            CGFloat ratio = (msg.mediaType == 8) ? 1.0f : ((mw > 0 && mh > 0) ? ((CGFloat)mh / (CGFloat)mw) : 0.75f);
            ph = floorf(pw * ratio);
            CGFloat minH = (msg.mediaType == 4) ? 80.0f : ((msg.mediaType == 8) ? 160.0f : 96.0f);
            if (ph < minH) ph = minH;
            if (ph > 300.0f) ph = 300.0f;
        }
        BOOL hasInline = [msg hasInlineMarkup];
        CGFloat inlineH = 0.0f;
        CGFloat minInlineW = 0.0f;
        if (hasInline) {
            NSArray *rows = [msg markupRows];
            inlineH = 4.0f + (CGFloat)rows.count * 38.0f + (CGFloat)(rows.count > 0 ? rows.count - 1 : 0) * 4.0f;
            minInlineW = MIN(maxBubbleW, 236.0f + tailLane);
        }
        CGFloat bubbleW = MAX(pw + 4.0f + tailLane, hasText ? MIN(maxBubbleW, textSz.width + horizPad) : (pw + 4.0f + tailLane));
        if (hasReply) bubbleW = MAX(bubbleW, MIN(maxBubbleW, maxRepW + 12.0f + horizPad));
        if (hasFwd) bubbleW = MAX(bubbleW, MIN(maxBubbleW, fwdW + horizPad));
        if (hasInline) bubbleW = MAX(bubbleW, minInlineW);
        if (rxSz.width > 0.0f) bubbleW = MAX(bubbleW, MIN(maxBubbleW, rxSz.width + horizPad));
        CGFloat mediaTop = (hasReply || showSender || hasFwd) ? (6.0f + fwdH + replyH + senderH) : 2.0f;
        CGFloat captionH = hasText ? (textSz.height + 24.0f) : 0.0f;
        CGFloat rxAdd = (rxSz.height > 0.0f) ? (rxSz.height + 8.0f) : 0.0f;
        CGFloat bubbleH = mediaTop + ph + (hasText ? (6.0f + captionH) : 2.0f) + rxAdd;

        msg.cachedLayoutWidth = width;
        msg.cachedPhotoSize = CGSizeMake(pw, ph);
        msg.cachedTextSize = textSz;
        msg.cachedBubbleWidth = bubbleW;
        msg.cachedBubbleHeight = bubbleH;
        msg.cachedInlineMeta = NO;
        msg.cachedInlineMarkupHeight = inlineH;
        msg.cachedRowHeight = dateOffset + bubbleH + inlineH + rowSpacing;
        return;
    }

    BOOL isFileCard = (!isAlbum && (msg.mediaType == 3 || msg.mediaType == 7) && msg.docId != 0);
    if (isFileCard) {
        BOOL hasInline = [msg hasInlineMarkup];
        CGFloat inlineH = 0.0f;
        CGFloat minInlineW = 0.0f;
        if (hasInline) {
            NSArray *rows = [msg markupRows];
            inlineH = 4.0f + (CGFloat)rows.count * 38.0f + (CGFloat)(rows.count > 0 ? rows.count - 1 : 0) * 4.0f;
            minInlineW = MIN(maxBubbleW, 236.0f + tailLane);
        }
        CGFloat bubbleW = MIN(maxBubbleW, 272.0f + tailLane);
        if (bubbleW < 208.0f + tailLane) bubbleW = maxBubbleW;
        if (hasReply) bubbleW = MAX(bubbleW, MIN(maxBubbleW, maxRepW + 12.0f + horizPad));
        if (hasFwd) bubbleW = MAX(bubbleW, MIN(maxBubbleW, fwdW + horizPad));
        if (hasInline) bubbleW = MAX(bubbleW, minInlineW);
        if (rxSz.width > 0.0f) bubbleW = MAX(bubbleW, MIN(maxBubbleW, rxSz.width + horizPad));
        CGFloat top = (hasReply || showSender || hasFwd) ? (6.0f + fwdH + replyH + senderH) : 4.0f;
        CGFloat captionH = hasText ? (textSz.height + 8.0f) : 0.0f;
        CGFloat rxAdd = (rxSz.height > 0.0f) ? (rxSz.height + 8.0f) : 0.0f;
        CGFloat bubbleH = top + 60.0f + captionH + 18.0f + rxAdd;
        msg.cachedLayoutWidth = width;
        msg.cachedPhotoSize = CGSizeZero;
        msg.cachedTextSize = textSz;
        msg.cachedBubbleWidth = bubbleW;
        msg.cachedBubbleHeight = bubbleH;
        msg.cachedInlineMeta = NO;
        msg.cachedInlineMarkupHeight = inlineH;
        msg.cachedRowHeight = dateOffset + bubbleH + inlineH + rowSpacing;
        return;
    }

    UIFont *bodyFont = [MGPlatform systemFontOfSize:MGChatThemeFontSize() bold:NO];
    CGFloat lineH = ceilf(bodyFont.lineHeight);
    BOOL singleLine = (textSz.height <= lineH + 1.0f);
    BOOL inlineMeta = (singleLine && !hasFwd && !hasReply && !showSender && rxSz.height == 0.0f && (textSz.width + metaW + 12.0f <= maxTextW));
    BOOL rxSharesMetaRow = (rxSz.height > 0.0f && (rxLastLineW + metaW + 10.0f <= maxTextW));
    CGFloat textBlockW = MAX(textSz.width, inlineMeta ? (textSz.width + metaW + 8.0f) : textSz.width);
    if (hasReply) textBlockW = MAX(textBlockW, MIN(maxRepW + 16.0f, maxTextW));
    if (hasFwd) textBlockW = MAX(textBlockW, MIN(fwdW, maxTextW));
    if (rxSz.width > 0.0f) {
        CGFloat needRxW = rxSharesMetaRow ? MAX(rxSz.width, rxLastLineW + metaW + 10.0f) : rxSz.width;
        textBlockW = MAX(textBlockW, MIN(maxTextW, needRxW));
    }
    BOOL hasInline = [msg hasInlineMarkup];
    CGFloat inlineH = 0.0f;
    CGFloat minInlineW = 0.0f;
    if (hasInline) {
        NSArray *rows = [msg markupRows];
        inlineH = 4.0f + (CGFloat)rows.count * 38.0f + (CGFloat)(rows.count > 0 ? rows.count - 1 : 0) * 4.0f;
        minInlineW = MIN(maxBubbleW, 236.0f + tailLane);
    }
    CGFloat bubbleW = MIN(maxBubbleW, MAX(40.0f + tailLane, textBlockW + horizPad));
    if (hasInline) bubbleW = MAX(bubbleW, minInlineW);
    CGFloat statusRow = (inlineMeta || rxSharesMetaRow) ? 0.0f : 15.0f;
    CGFloat rxAdd = (rxSz.height > 0.0f) ? (rxSz.height + (rxSharesMetaRow ? 8.0f : 6.0f)) : 0.0f;
    CGFloat bubbleH = 7.0f + fwdH + replyH + senderH + ceilf(textSz.height) + 7.0f + statusRow + rxAdd;
    if (bubbleH < 35.0f) bubbleH = 35.0f;

    msg.cachedLayoutWidth = width;
    msg.cachedPhotoSize = CGSizeZero;
    msg.cachedTextSize = textSz;
    msg.cachedBubbleWidth = bubbleW;
    msg.cachedBubbleHeight = bubbleH;
    msg.cachedInlineMeta = inlineMeta;
    msg.cachedInlineMarkupHeight = inlineH;
    msg.cachedRowHeight = dateOffset + bubbleH + inlineH + rowSpacing;
}

+ (CGFloat)heightForMessage:(MGMessageItem *)msg width:(CGFloat)width {
    return [self heightForMessage:msg width:width isGroupChat:NO];
}

+ (CGFloat)heightForMessage:(MGMessageItem *)msg width:(CGFloat)width isGroupChat:(BOOL)isGroupChat {
    [self ensureGeometryForMessage:msg width:width isGroupChat:isGroupChat];
    return msg.cachedRowHeight;
}

- (void)configureWithMessage:(MGMessageItem *)msg width:(CGFloat)width forceOutgoing:(BOOL)forceOutgoing {
    [self configureWithMessage:msg width:width forceOutgoing:forceOutgoing isGroupChat:NO];
}

- (void)configureWithMessage:(MGMessageItem *)msg width:(CGFloat)width forceOutgoing:(BOOL)forceOutgoing isGroupChat:(BOOL)isGroupChat {
    [_boundMsg release];
    _boundMsg = [msg retain];
    _needsDownloadResume = NO;

    BOOL outg = forceOutgoing ? YES : msg.outgoing;
    BOOL readOut = forceOutgoing ? YES : msg.readOutbox;
    [MGMessageBubbleCell ensureGeometryForMessage:msg width:width isGroupChat:isGroupChat];
    MGTheme *th = [MGTheme current];

    BOOL isAlbum = (msg.albumItems.count > 1);
    BOOL isPhoto = (msg.mediaType == 1 && msg.photoId != 0);
    BOOL isVoice = (!isAlbum && msg.mediaType == 6 && msg.docId != 0);
    BOOL isVisual = isAlbum || isPhoto || ((msg.mediaType == 2 || msg.mediaType == 4 || msg.mediaType == 5 || msg.mediaType == 8) && msg.docId != 0);
    BOOL isFileish = (msg.mediaType == 3 || msg.mediaType == 7);
    BOOL isFileCard = (!isAlbum && isFileish && msg.docId != 0);
    NSString *body = [MGMessageBubbleCell displayTextForMessage:msg];
    BOOL hasText = body.length > 0;
    BOOL hasReply = (msg.replyPreview.length > 0 || msg.replyToMsgId > 0);
    BOOL reserveAvatarCol = (isGroupChat && !outg) || (msg.showSenderName && !outg);
    BOOL showGroupAvatar = (reserveAvatarCol && !msg.mergeBottom && msg.fromId != 0);
    BOOL showSender = (msg.showSenderName && !msg.outgoing && msg.senderName.length > 0);
    BOOL hasFwd = (msg.fwdFromName.length > 0);
    CGFloat dateOffset = msg.showDateHeader ? 34.0f : 0.0f;

    NSString *dhText = (msg.showDateHeader && msg.dateHeaderText.length > 0) ? msg.dateHeaderText : nil;
    if (dhText) {
        _inlineDateBg.hidden = NO;
        _inlineDateBg.image = [MGBubbleCache pillBadgeImageWithColor:[UIColor colorWithWhite:0.0f alpha:(th.isDark ? 0.26f : 0.22f)] height:22.0f];
        UIFont *df = MGMediumFontOfSize(13.0f);
        if (_inlineDateLabel.font != df) _inlineDateLabel.font = df;
        if (_inlineDateLabel.text != dhText && ![_inlineDateLabel.text isEqualToString:dhText]) {
            _inlineDateLabel.text = dhText;
        }
        CGSize dsz = [dhText sizeWithFont:_inlineDateLabel.font];
        CGFloat dw = ceilf(dsz.width) + 16.0f;
        _inlineDateBg.frame = CGRectMake(floorf((width - dw) * 0.5f), 6.0f, dw, 22.0f);
        _inlineDateLabel.frame = _inlineDateBg.bounds;
    } else if (!_inlineDateBg.hidden) {
        _inlineDateBg.hidden = YES;
    }

    _textLabel.hidden = (isVisual && !hasText) || isVoice || (isFileCard && !hasText);
    if (hasText && !isVoice) {
        NSAttributedString *attrBody = [MGMessageBubbleCell attributedBodyForMessage:msg outgoing:outg];
        if (attrBody) {
            if (_lastAttrBody != attrBody) {
                _textLabel.attributedText = attrBody;
                [_lastAttrBody release];
                _lastAttrBody = [attrBody retain];
                [_lastBodyText release];
                _lastBodyText = nil;
            }
            _textLabel.userInteractionEnabled = (msg.cachedLinks.count > 0);
            _plainValid = NO;
        } else {
            BOOL needsBody = (_lastAttrBody != nil) || (_lastBodyText != body && ![_lastBodyText isEqualToString:body]);
            NSString *em = th.activeEmoticon ? th.activeEmoticon : @"";
            BOOL sameEm = (_plainEmoticon == em) || [_plainEmoticon isEqualToString:em];
            CGFloat chatFontSz = MGChatThemeFontSize();
            if (!_plainValid || _plainOutgoing != outg || _plainDark != th.isDark || !sameEm || fabsf((float)(_plainFontSize - chatFontSz)) > 0.05f) {
                _textLabel.font = [MGPlatform systemFontOfSize:chatFontSz bold:NO];
                _textLabel.textColor = outg ? th.outgoingTextColor : th.primaryTextColor;
                _plainValid = YES;
                _plainOutgoing = outg;
                _plainDark = th.isDark;
                _plainFontSize = chatFontSz;
                [_plainEmoticon release];
                _plainEmoticon = [em copy];
            }
            if (needsBody) {
                if (_lastAttrBody) {
                    _textLabel.attributedText = nil;
                    [_lastAttrBody release];
                    _lastAttrBody = nil;
                }
                _textLabel.text = body;
                [_lastBodyText release];
                _lastBodyText = [body retain];
            }
            _textLabel.userInteractionEnabled = NO;
        }
    } else {
        NSString *emptyBody = @"";
        BOOL needsBody = (_lastAttrBody != nil) || (_lastBodyText != emptyBody && ![_lastBodyText isEqualToString:emptyBody]);
        if (needsBody) {
            if (_lastAttrBody) {
                _textLabel.attributedText = nil;
                [_lastAttrBody release];
                _lastAttrBody = nil;
            }
            _textLabel.text = emptyBody;
            [_lastBodyText release];
            _lastBodyText = [emptyBody retain];
        }
        _textLabel.userInteractionEnabled = NO;
        _plainValid = NO;
    }
    _fwdTapBtn.hidden = !hasFwd;
    _fwdHeaderLabel.hidden = !hasFwd;
    _fwdAvatarView.hidden = !hasFwd;
    _fwdNameLabel.hidden = !hasFwd;
    if (hasFwd) {
        if (_fwdHeaderLabel.text == nil) _fwdHeaderLabel.text = MGLoc(@"Chat.ForwardedFrom");
        if (_fwdNameLabel.text != msg.fwdFromName) _fwdNameLabel.text = msg.fwdFromName;
        [_fwdAvatarView configureWithPeerId:msg.fwdFromId title:msg.fwdFromName online:NO hasStory:NO];
    }

    _replyBgBtn.hidden = !hasReply;
    _replyBar.hidden = !hasReply;
    _replyAuthorLabel.hidden = !hasReply;
    _replyLabel.hidden = !hasReply;
    if (hasReply) {
        NSString *ra = msg.replyAuthor.length ? msg.replyAuthor : MGLoc(@"Common.Reply");
        NSString *rp = msg.replyPreview.length ? msg.replyPreview : [NSString stringWithFormat:@"#%d", (int)msg.replyToMsgId];
        if (_replyAuthorLabel.text != ra) _replyAuthorLabel.text = ra;
        if (_replyLabel.text != rp) _replyLabel.text = rp;
    }
    _senderLabel.hidden = !showSender;
    if (showSender) {
        if (_senderLabel.text != msg.senderName) _senderLabel.text = msg.senderName;
        UIColor *senderCol = [MGMessageBubbleCell senderColorForId:msg.fromId];
        if (_senderLabel.textColor != senderCol) _senderLabel.textColor = senderCol;
    } else if (_senderLabel.text.length > 0) {
        _senderLabel.text = @"";
    }
    NSString *timeStr = msg.formattedTime ? msg.formattedTime : @"";
    if (_lastTimeText != timeStr) {
        _timeLabel.text = timeStr;
        [_lastTimeText release];
        _lastTimeText = [timeStr retain];
    }

    [self applyBubbleImage:[MGBubbleCache bubbleImageOutgoing:outg
                                                      hasTail:msg.hasTail
                                                     mergeTop:msg.mergeTop
                                                  mergeBottom:msg.mergeBottom]];

    BOOL hasTailLane = (msg.hasTail || msg.mergeTop || msg.mergeBottom);
    CGFloat tailLeft = (!outg && hasTailLane) ? 6.0f : 0.0f;
    CGFloat tailRight = (outg && hasTailLane) ? 6.0f : 0.0f;
    CGFloat bubbleW = msg.cachedBubbleWidth;
    CGFloat bubbleH = msg.cachedBubbleHeight;
    CGSize textSz = msg.cachedTextSize;
    CGFloat leftBase = reserveAvatarCol ? 40.0f : 3.0f;
    CGFloat x = (msg.mediaType == 8 && msg.roundExpanded)
        ? floorf((width - bubbleW) * 0.5f)
        : (outg ? (width - 3.0f - bubbleW) : leftBase);
    _bubbleView.frame = CGRectMake(x, dateOffset, bubbleW, bubbleH);

    if (showGroupAvatar && !(msg.mediaType == 8 && msg.roundExpanded)) {
        _groupAvatarView.hidden = NO;
        _groupAvatarTap.hidden = NO;
        CGFloat avY = dateOffset + MAX(0.0f, bubbleH - 30.0f);
        _groupAvatarView.frame = CGRectMake(6.0f, avY, 30.0f, 30.0f);
        _groupAvatarTap.frame = CGRectMake(2.0f, MAX(0.0f, avY - 4.0f), 38.0f, 38.0f);
        [_groupAvatarView configureWithPeerId:msg.fromId title:(msg.senderName.length ? msg.senderName : @"?") online:NO hasStory:NO];
    } else {
        _groupAvatarView.hidden = YES;
        _groupAvatarTap.hidden = YES;
    }

    CGFloat bodyW = MAX(20.0f, bubbleW - (tailLeft + tailRight));
    if ([msg hasInlineMarkup] && msg.cachedInlineMarkupHeight > 4.0f) {
        NSArray *rows = [msg markupRows];
        _inlineButtonsContainer.hidden = NO;
        _inlineButtonsContainer.frame = CGRectMake(x + tailLeft, dateOffset + bubbleH + 4.0f, bodyW, msg.cachedInlineMarkupHeight - 4.0f);
        NSMutableArray *flat = [NSMutableArray array];
        for (NSArray *r in rows) [flat addObjectsFromArray:r];
        [_boundInlineButtons release];
        _boundInlineButtons = [flat copy];

        while (_inlineButtonViews.count < flat.count) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.titleLabel.font = [MGPlatform systemFontOfSize:14.5f semibold:YES];
            b.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
            b.titleEdgeInsets = UIEdgeInsetsMake(0.0f, 6.0f, 0.0f, 6.0f);
            b.layer.cornerRadius = 10.0f;
            b.layer.masksToBounds = YES;
            [b addTarget:self action:@selector(onInlineButtonTap:) forControlEvents:UIControlEventTouchUpInside];
            [_inlineButtonsContainer addSubview:b];
            [_inlineButtonViews addObject:b];
        }

        CGFloat ry = 0.0f;
        NSUInteger btnIdx = 0;
        for (NSArray *row in rows) {
            CGFloat gap = 4.0f;
            CGFloat btnW = floorf((bodyW - gap * (CGFloat)(row.count > 0 ? row.count - 1 : 0)) / (CGFloat)MAX(1u, row.count));
            CGFloat rx = 0.0f;
            for (NSUInteger c = 0; c < row.count; ++c) {
                MGBotButtonItem *item = [row objectAtIndex:c];
                UIButton *b = [_inlineButtonViews objectAtIndex:btnIdx];
                b.hidden = NO;
                b.tag = (NSInteger)btnIdx;
                CGFloat w = (c == row.count - 1) ? (bodyW - rx) : btnW;
                b.frame = CGRectMake(rx, ry, w, 38.0f);

                NSString *title = item.text ? item.text : @"";
                if ([item.kind isEqualToString:@"u"] || [item.kind isEqualToString:@"w"] || [item.kind isEqualToString:@"a"]) {
                    title = [title stringByAppendingString:@" ↗"];
                } else if ([item.kind isEqualToString:@"y"]) {
                    title = [title stringByAppendingString:@" ⎘"];
                } else if ([item.kind isEqualToString:@"s"]) {
                    title = [title stringByAppendingString:@" ↪"];
                }
                [b setTitle:title forState:UIControlStateNormal];
                [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
                [b setTitleColor:[UIColor colorWithWhite:1.0f alpha:0.6f] forState:UIControlStateHighlighted];

                UIColor *bgCol = th.isDark
                    ? [UIColor colorWithWhite:1.0f alpha:0.16f]
                    : [UIColor colorWithWhite:0.0f alpha:0.28f];
                if (item.style == 1) bgCol = [th.accentColor colorWithAlphaComponent:0.90f];
                else if (item.style == 2) bgCol = [UIColor colorWithRed:0.90f green:0.23f blue:0.21f alpha:0.90f];
                else if (item.style == 3) bgCol = [UIColor colorWithRed:0.20f green:0.72f blue:0.34f alpha:0.90f];
                b.backgroundColor = bgCol;
                b.enabled = ![item.kind isEqualToString:@"x"];
                b.alpha = b.enabled ? 1.0f : 0.55f;

                rx += w + gap;
                btnIdx++;
            }
            ry += 38.0f + gap;
        }
        for (NSUInteger k = btnIdx; k < _inlineButtonViews.count; ++k) {
            UIButton *b = [_inlineButtonViews objectAtIndex:k];
            b.hidden = YES;
        }
    } else if (_inlineButtonsActive || !_inlineButtonsContainer.hidden) {
        _inlineButtonsContainer.hidden = YES;
        for (UIButton *b in _inlineButtonViews) b.hidden = YES;
    }
    _inlineButtonsActive = ([msg hasInlineMarkup] && msg.cachedInlineMarkupHeight > 4.0f);

    CGFloat metaW = outg ? 58.0f : 42.0f;
    CGFloat leftPad = 11.0f + tailLeft;
    CGFloat rightPad = 11.0f + tailRight;
    CGFloat contentW = bubbleW - (leftPad + rightPad);
    CGFloat textLabelW = contentW;
    if (msg.cachedInlineMeta && !isVisual) {
        textLabelW = MAX(20.0f, contentW - (metaW + 6.0f));
    }

    CGFloat y = 6.0f;
    if (showSender) {
        _senderLabel.frame = CGRectMake(leftPad, y - 1.0f, contentW, 16.0f);
        y += 17.0f;
    }
    if (hasFwd) {
        _fwdTapBtn.frame = CGRectMake(leftPad, y, contentW, 33.0f);
        _fwdHeaderLabel.frame = CGRectMake(0.0f, 0.0f, contentW, 14.0f);
        _fwdAvatarView.frame = CGRectMake(0.0f, 16.0f, 16.0f, 16.0f);
        _fwdNameLabel.frame = CGRectMake(21.0f, 15.5f, MAX(20.0f, contentW - 21.0f), 17.0f);
        y += 36.0f;
    }
    if (hasReply) {
        _replyBgBtn.frame = CGRectMake(leftPad - 2.0f, y, contentW + 4.0f, 38.0f);
        _replyBar.frame = CGRectMake(0.0f, 0.0f, 3.0f, 38.0f);
        _replyAuthorLabel.frame = CGRectMake(9.0f, 2.0f, contentW - 9.0f, 17.0f);
        _replyLabel.frame = CGRectMake(9.0f, 19.0f, contentW - 9.0f, 17.0f);
        y += 42.0f;
    }
    /* Telegram centers single-line contents inside the 35pt minimum bubble height */
    CGFloat textH = ceilf(textSz.height) + 1.0f;
    if (!hasReply && !showSender && !hasFwd && !isVisual && msg.cachedInlineMeta && bubbleH > textH + 12.0f) {
        y = floorf((bubbleH - textH) * 0.5f);
    }

    CGRect visualFrame = CGRectZero;
    if (isVisual) {
        _fileCard.hidden = YES;
        CGSize psz = msg.cachedPhotoSize;
        CGRect pFrame = CGRectMake(tailLeft + (bodyW - psz.width) * 0.5f, (hasReply || showSender || hasFwd) ? y : 2.0f, psz.width, psz.height);
        visualFrame = pFrame;
        CGFloat mediaR = MAX(4.0f, [MGTheme bubbleCornerRadius] - 2.0f);
        if (isAlbum) {
            _photoView.hidden = YES;
            _photoView.image = nil;
            _photoTapBtn.hidden = YES;
            _playBadge.hidden = YES;
            _progressRing.hidden = YES;
            _progressLabel.hidden = YES;
            _videoInfoPill.hidden = YES;
            _photoHint.hidden = YES;

            _albumContainer.hidden = NO;
            _albumActive = YES;
            _albumContainer.frame = pFrame;
            if (_albumContainer.layer.cornerRadius != mediaR) _albumContainer.layer.cornerRadius = mediaR;
            if (!_albumContainer.layer.masksToBounds) _albumContainer.layer.masksToBounds = YES;
            if (!_albumContainer.clipsToBounds) _albumContainer.clipsToBounds = YES;
            CGFloat ah = 0.0f;
            NSArray *tileRects = [MGMessageBubbleCell albumTileRectsForCount:msg.albumItems.count width:psz.width outHeight:&ah];
            while (_albumTileViews.count < msg.albumItems.count) {
                UIImageView *tv = [[UIImageView alloc] initWithFrame:CGRectZero];
                tv.contentMode = UIViewContentModeScaleAspectFill;
                tv.clipsToBounds = YES;
                tv.userInteractionEnabled = YES;

                UIImageView *badge = [[UIImageView alloc] initWithFrame:CGRectZero];
                badge.tag = 77;
                badge.hidden = YES;
                badge.userInteractionEnabled = NO;
                [tv addSubview:badge];
                [badge release];

                UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
                btn.tag = (NSInteger)_albumTileViews.count;
                btn.backgroundColor = [UIColor clearColor];
                [btn addTarget:self action:@selector(onAlbumTileTap:) forControlEvents:UIControlEventTouchUpInside];
                [tv addSubview:btn];

                [_albumContainer addSubview:tv];
                [_albumTileViews addObject:tv];
                [tv release];
            }
            for (NSUInteger i = 0; i < _albumTileViews.count; ++i) {
                UIImageView *tv = [_albumTileViews objectAtIndex:i];
                if (i >= msg.albumItems.count || i >= tileRects.count) {
                    tv.hidden = YES;
                    tv.image = nil;
                    continue;
                }
                tv.hidden = NO;
                CGRect tr = [[tileRects objectAtIndex:i] CGRectValue];
                tv.frame = tr;
                for (UIView *subv in tv.subviews) {
                    if ([subv isKindOfClass:[UIButton class]]) {
                        subv.frame = tv.bounds;
                    } else if (subv.tag == 77) {
                        subv.frame = CGRectMake((tr.size.width - 30.0f) * 0.5f, (tr.size.height - 30.0f) * 0.5f, 30.0f, 30.0f);
                    }
                }
                MGMessageItem *sub = [msg.albumItems objectAtIndex:i];
                UIImage *tileImg = [[MGSession shared] cachedTileImageForMessage:sub size:tr.size];
                if (tileImg) {
                    if (tv.image != tileImg) tv.image = tileImg;
                    if (tv.backgroundColor != [UIColor clearColor]) tv.backgroundColor = [UIColor clearColor];
                } else {
                    if (tv.image != nil) tv.image = nil;
                    static UIColor *sTileDark = nil, *sTileLight = nil;
                    if (!sTileDark) {
                        sTileDark = [[UIColor colorWithWhite:0.22f alpha:0.65f] retain];
                        sTileLight = [[UIColor colorWithWhite:0.85f alpha:0.65f] retain];
                    }
                    UIColor *tileBg = th.isDark ? sTileDark : sTileLight;
                    if (tv.backgroundColor != tileBg) tv.backgroundColor = tileBg;
                }
                if (!tileImg) {
                    if (_suppressMediaDownloads) {
                        _needsDownloadResume = YES;
                    } else if (sub.mediaType == 1) {
                        [[MGSession shared] downloadPhotoForMessage:sub completion:nil];
                    } else if (!sub.thumbFailed) {
                        [[MGSession shared] downloadThumbForMessage:sub completion:nil];
                    }
                }
            }
            [self refreshMediaState];
        } else {
            if (_albumActive || !_albumContainer.hidden) {
                _albumContainer.hidden = YES;
                for (UIImageView *tv in _albumTileViews) {
                    tv.hidden = YES;
                    tv.image = nil;
                }
            }
            _albumActive = NO;
            _photoView.hidden = NO;
            _photoView.frame = pFrame;
            _photoTapBtn.hidden = NO;
            _photoTapBtn.frame = pFrame;

            BOOL circle = (msg.mediaType == 8);
            BOOL isSticker = (msg.mediaType == 4);
            CGFloat mediaCorner = circle ? (psz.width * 0.5f) : (isSticker ? 0.0f : mediaR);
            BOOL mediaClip = (circle || !isSticker);
            if (_photoView.layer.cornerRadius != mediaCorner) _photoView.layer.cornerRadius = mediaCorner;
            if (_photoView.layer.masksToBounds != mediaClip) _photoView.layer.masksToBounds = mediaClip;
            if (_photoView.clipsToBounds != mediaClip) _photoView.clipsToBounds = mediaClip;
            CGFloat borderW = circle ? 1.5f : 0.0f;
            if (_photoView.layer.borderWidth != borderW) _photoView.layer.borderWidth = borderW;
            static UIColor *sCircleBorder = nil;
            if (!sCircleBorder) sCircleBorder = [[UIColor colorWithWhite:1.0f alpha:0.28f] retain];
            CGColorRef borderCol = circle ? sCircleBorder.CGColor : NULL;
            if (_photoView.layer.borderColor != borderCol) _photoView.layer.borderColor = borderCol;
            if ((isSticker || circle) && !hasText && !hasReply && !showSender && !hasFwd) {
                [self applyBubbleImage:nil];
            }

            BOOL isVideoLike = (msg.mediaType == 2 || msg.mediaType == 8 || msg.mediaType == 5);
            if (isVideoLike) {
                _playBadge.frame = CGRectMake(CGRectGetMidX(pFrame) - 23.0f,
                                              CGRectGetMidY(pFrame) - 23.0f,
                                              46.0f, 46.0f);
                [self refreshMediaState];
            } else {
                _playBadge.hidden = YES;
                _progressRing.hidden = YES;
                _progressLabel.hidden = YES;
                _videoInfoPill.hidden = YES;
            }

            UIImage *img = [[MGSession shared] cachedThumbImageForMessage:msg size:psz hasCaption:hasText];
            UIViewContentMode photoMode = (msg.mediaType == 4) ? UIViewContentModeScaleAspectFit : UIViewContentModeScaleToFill;
            if (_photoView.contentMode != photoMode) _photoView.contentMode = photoMode;
            BOOL isTgsSticker = (msg.mediaType == 4 && msg.docId != 0 &&
                                 [[msg.docMime lowercaseString] isEqualToString:@"application/x-tgsticker"]);
            NSData *tgsData = isTgsSticker ? [[MGSession shared] cachedTgsDataForMessage:msg] : nil;
            if (tgsData.length > 0) {
                _stickerLottieView.hidden = NO;
                _stickerLottieView.frame = pFrame;
                if (_stickerLottieDocId != msg.docId) {
                    _stickerLottieDocId = msg.docId;
                    [_stickerLottieView loadTGSData:tgsData cacheKey:[NSString stringWithFormat:@"stk_%lld", (long long)msg.docId]];
                }
                if (![_stickerLottieView isPlaying]) [_stickerLottieView play];
                _photoView.hidden = YES;
                _photoHint.hidden = YES;
                if (!hasText && !hasReply && !showSender && !hasFwd) [self applyBubbleImage:nil];
            } else {
                if (_stickerLottieDocId != 0 || !_stickerLottieView.hidden) {
                    _stickerLottieView.hidden = YES;
                    [_stickerLottieView stop];
                    _stickerLottieDocId = 0;
                }
                if (isTgsSticker && ![[MGSession shared] isDocumentDownloading:msg.docId]) {
                    if (_suppressMediaDownloads) _needsDownloadResume = YES;
                    else [[MGSession shared] downloadDocumentForMessage:msg completion:nil];
                }
            }
            if (tgsData.length == 0 && img) {
                if (_photoView.image != img) _photoView.image = img;
                if (_photoView.backgroundColor != [UIColor clearColor]) _photoView.backgroundColor = [UIColor clearColor];
                _photoHint.hidden = YES;
                if (msg.mediaType == 4 && !hasText && !hasReply && !showSender && !hasFwd) {
                    [self applyBubbleImage:nil];
                }
            } else if (tgsData.length == 0) {
                if (_photoView.image != nil) _photoView.image = nil;
                static UIColor *sPlaceholderDark = nil, *sPlaceholderLight = nil;
                if (!sPlaceholderDark) {
                    sPlaceholderDark = [[UIColor colorWithWhite:0.20f alpha:0.6f] retain];
                    sPlaceholderLight = [[UIColor colorWithWhite:0.85f alpha:0.6f] retain];
                }
                UIColor *phBg = th.isDark ? sPlaceholderDark : sPlaceholderLight;
                if (_photoView.backgroundColor != phBg) _photoView.backgroundColor = phBg;
                BOOL hideHintForBadge = (msg.mediaType == 2 || msg.mediaType == 8);
                _photoHint.hidden = hideHintForBadge;
                _photoHint.frame = pFrame;
                static UIColor *sHintDark = nil, *sHintLight = nil;
                if (!sHintDark) {
                    sHintDark = [[UIColor colorWithWhite:0.95f alpha:1.0f] retain];
                    sHintLight = [[UIColor colorWithWhite:0.35f alpha:1.0f] retain];
                }
                UIColor *hintCol = th.isDark ? sHintDark : sHintLight;
                if (_photoHint.textColor != hintCol) _photoHint.textColor = hintCol;
                NSString *hintText = @"⏳";
                UIFont *hintFont = [MGPlatform systemFontOfSize:20.0f bold:NO];
                if (msg.mediaType == 4 && msg.docStickerAlt.length) {
                    hintText = msg.docStickerAlt;
                    hintFont = [MGPlatform systemFontOfSize:MIN(46.0f, psz.height * 0.55f) bold:NO];
                } else if (msg.mediaType == 5) {
                    hintText = msg.thumbFailed ? @"GIF" : @"⏳";
                    hintFont = [MGPlatform systemFontOfSize:20.0f bold:NO];
                }
                if (_photoHint.text != hintText && ![_photoHint.text isEqualToString:hintText]) _photoHint.text = hintText;
                if (_photoHint.font != hintFont) _photoHint.font = hintFont;
            }
            if (!img && tgsData.length == 0) {
                if (_suppressMediaDownloads) {
                    _needsDownloadResume = YES;
                } else if (msg.mediaType == 1) {
                    [[MGSession shared] downloadPhotoForMessage:msg completion:nil];
                } else if (!msg.thumbFailed) {
                    [[MGSession shared] downloadThumbForMessage:msg completion:nil];
                }
            }
        }

        if (hasText) {
            _photoMetaBg.hidden = YES;
            _textLabel.frame = CGRectMake(leftPad, CGRectGetMaxY(pFrame) + 6.0f, bubbleW - (leftPad + rightPad), textSz.height + 2.0f);
        } else {
            _photoMetaBg.hidden = NO;
        }
        _voiceContainer.hidden = YES;
    } else if (isVoice) {
        _fileCard.hidden = YES;
        if (_albumActive || !_albumContainer.hidden) {
            _albumContainer.hidden = YES;
            for (UIImageView *tv in _albumTileViews) {
                tv.hidden = YES;
                tv.image = nil;
            }
        }
        _albumActive = NO;
        _photoView.hidden = YES;
        if (_photoView.image != nil) _photoView.image = nil;
        if (_photoView.layer.borderWidth != 0.0f) _photoView.layer.borderWidth = 0.0f;
        _photoMetaBg.hidden = YES;
        _playBadge.hidden = YES;
        _progressRing.hidden = YES;
        _progressLabel.hidden = YES;
        _videoInfoPill.hidden = YES;
        _photoHint.hidden = YES;
        _photoTapBtn.hidden = YES;

        _voiceContainer.hidden = NO;
        if (_stickerLottieDocId != 0 || !_stickerLottieView.hidden) {
            _stickerLottieView.hidden = YES;
            [_stickerLottieView stop];
            _stickerLottieDocId = 0;
        }
        CGFloat vy = (hasReply || showSender || hasFwd) ? y : 0.0f;
        _voiceContainer.frame = CGRectMake(0.0f, vy, bubbleW, bubbleH - vy);
        _voicePlayBtn.frame = CGRectMake(12.0f + tailLeft, 12.0f, 42.0f, 42.0f);
        BOOL darkOutText = outg && ![th.outgoingTextColor isEqual:[UIColor whiteColor]];
        BOOL voiceStyleChanged = (!_voiceStyleValid ||
                                  _voiceOutgoing != outg ||
                                  _voiceDarkOut != darkOutText ||
                                  _voiceDark != th.isDark ||
                                  _voiceAccentColor != th.accentColor ||
                                  _voiceOutTextColor != th.outgoingTextColor ||
                                  _voiceSecondaryColor != th.secondaryTextColor);
        if (voiceStyleChanged) {
            _voiceStyleValid = YES;
            _voiceOutgoing = outg;
            _voiceDarkOut = darkOutText;
            _voiceDark = th.isDark;
            [_voiceAccentColor release]; _voiceAccentColor = [th.accentColor retain];
            [_voiceOutTextColor release]; _voiceOutTextColor = [th.outgoingTextColor retain];
            [_voiceSecondaryColor release]; _voiceSecondaryColor = [th.secondaryTextColor retain];
            UIColor *playBg = outg ? [UIColor whiteColor] : th.accentColor;
            UIColor *playFg = outg ? (darkOutText ? [UIColor colorWithRed:0.35f green:0.20f blue:0.0f alpha:1.0f] : th.outgoingBubbleBottomColor) : [UIColor whiteColor];
            _voicePlayBtn.backgroundColor = playBg;
            [_voiceGlyphColor release];
            _voiceGlyphColor = [playFg retain];
            if (outg) {
                _voiceWaveform.activeColor = darkOutText ? [UIColor colorWithWhite:0.0f alpha:0.82f] : [UIColor whiteColor];
                _voiceWaveform.inactiveColor = darkOutText ? [UIColor colorWithWhite:0.0f alpha:0.32f] : [UIColor colorWithWhite:1.0f alpha:0.42f];
            } else {
                _voiceWaveform.activeColor = th.accentColor;
                _voiceWaveform.inactiveColor = [th.accentColor colorWithAlphaComponent:0.32f];
            }
            _voiceDurLabel.textColor = outg ? [th.outgoingTextColor colorWithAlphaComponent:(darkOutText ? 0.72f : 0.90f)] : th.secondaryTextColor;
            _voiceUnplayedDot.backgroundColor = outg ? (darkOutText ? [UIColor colorWithWhite:0.0f alpha:0.65f] : [UIColor whiteColor]) : th.accentColor;
        }
        BOOL dl = [[MGSession shared] isDocumentDownloading:msg.docId];
        UIImage *vGlyph = [MGMessageBubbleCell voiceGlyphPlaying:NO downloading:dl color:(_voiceGlyphColor ? _voiceGlyphColor : [UIColor whiteColor])];
        if (_voicePlayBtn.imageView.image != vGlyph) [_voicePlayBtn setImage:vGlyph forState:UIControlStateNormal];

        CGFloat wfX = 64.0f + tailLeft;
        CGFloat wfW = MAX(80.0f, bubbleW - wfX - 12.0f - tailRight);
        _voiceWaveform.frame = CGRectMake(wfX, 11.0f, wfW, 24.0f);
        _voiceWaveform.progress = 0.0f;
        [_voiceWaveform setWaveformData:msg.docWaveform seedId:msg.docId];

        int32_t dur = MAX(0, msg.docDuration);
        NSString *durStr = MGDurationString(dur);
        if (_voiceDurLabel.text != durStr && ![_voiceDurLabel.text isEqualToString:durStr]) _voiceDurLabel.text = durStr;
        _voiceDurLabel.frame = CGRectMake(wfX, 38.0f, [MGMessageBubbleCell durationLabelWidth:durStr], 15.0f);
        _voiceUnplayedDot.frame = CGRectMake(CGRectGetMaxX(_voiceDurLabel.frame) + 5.0f, 42.5f, 6.0f, 6.0f);
        _voiceUnplayedDot.hidden = !msg.mediaUnread;
    } else {
        _voiceContainer.hidden = YES;
        if (_stickerLottieDocId != 0 || !_stickerLottieView.hidden) {
            _stickerLottieView.hidden = YES;
            [_stickerLottieView stop];
            _stickerLottieDocId = 0;
        }
        if (_albumActive || !_albumContainer.hidden) {
            _albumContainer.hidden = YES;
            for (UIImageView *tv in _albumTileViews) {
                tv.hidden = YES;
                tv.image = nil;
            }
        }
        _albumActive = NO;
        _photoView.hidden = YES;
        if (_photoView.image != nil) _photoView.image = nil;
        if (_photoView.layer.borderWidth != 0.0f) _photoView.layer.borderWidth = 0.0f;
        _photoMetaBg.hidden = YES;
        _playBadge.hidden = YES;
        _progressRing.hidden = YES;
        _progressLabel.hidden = YES;
        _videoInfoPill.hidden = YES;
        _photoHint.hidden = YES;
        if (isFileCard) {
            _fileCard.hidden = NO;
            _fileCard.frame = CGRectMake(0.0f, 0.0f, bubbleW, bubbleH);
            CGFloat iconY = (hasReply || showSender || hasFwd) ? y : 8.0f;
            _fileIconView.frame = CGRectMake(leftPad, iconY, 44.0f, 44.0f);
            CGFloat textX = leftPad + 54.0f;
            CGFloat textW = MAX(40.0f, bubbleW - textX - rightPad);
            _fileNameLabel.frame = CGRectMake(textX, iconY + 1.0f, textW, 36.0f);
            _fileMetaLabel.frame = CGRectMake(textX, iconY + 37.0f, textW, 16.0f);
            _fileProgressView.hidden = YES;
            if (hasText) {
                _textLabel.frame = CGRectMake(leftPad, iconY + 60.0f, bubbleW - (leftPad + rightPad), textH);
            } else {
                _textLabel.frame = CGRectZero;
            }
            NSString *displayName = nil;
            if (_msName.length && _msValid && _msMsgId == msg.msgId && _msDocId == msg.docId) {
                displayName = _msName;
            } else {
                displayName = [[MGSession shared] documentFileNameForMessage:msg];
            }
            if (!displayName.length) displayName = msg.docFileName;
            NSString *shownName = displayName.length ? displayName : MGLoc(@"Media.File");
            if (_fileNameLabel.text != shownName && ![_fileNameLabel.text isEqualToString:shownName]) {
                _fileNameLabel.text = shownName;
            }
            [self refreshMediaState];
        } else {
            _fileCard.hidden = YES;
            _fileProgressRing.hidden = YES;
            _textLabel.frame = CGRectMake(leftPad, y, textLabelW, textH);
        }
        if (isFileish) {
            _photoTapBtn.hidden = NO;
            CGFloat tapTop = (hasReply || showSender || hasFwd) ? y : 0.0f;
            _photoTapBtn.frame = CGRectMake(0.0f, tapTop, bubbleW, MAX(44.0f, bubbleH - tapTop));
        } else {
            _photoTapBtn.hidden = YES;
        }
        if (hasFwd) {
            NSArray *subs = _bubbleView.subviews;
            NSUInteger idxFwd = [subs indexOfObjectIdenticalTo:_fwdTapBtn];
            NSUInteger idxTap = [subs indexOfObjectIdenticalTo:_photoTapBtn];
            if (idxFwd == NSNotFound || (idxTap != NSNotFound && idxFwd < idxTap)) {
                [_bubbleView bringSubviewToFront:_fwdTapBtn];
            }
        }
        if (hasReply) {
            NSArray *subs = _bubbleView.subviews;
            NSUInteger idxReply = [subs indexOfObjectIdenticalTo:_replyBgBtn];
            NSUInteger idxTap = [subs indexOfObjectIdenticalTo:_photoTapBtn];
            if (idxReply == NSNotFound || (idxTap != NSNotFound && idxReply < idxTap)) {
                [_bubbleView bringSubviewToFront:_replyBgBtn];
            }
        }
    }

    BOOL isSending = (outg && (msg.msgId >= 2000000000 || msg.msgId <= 0));
    if (isVisual && !hasText) {
        CGFloat metaW = outg ? 58.0f : 42.0f;
        CGRect pFrame = visualFrame;
        CGFloat edgePad = (msg.mediaType == 8) ? 2.0f : 6.0f;
        _photoMetaBg.frame = CGRectMake(CGRectGetMaxX(pFrame) - metaW - edgePad, CGRectGetMaxY(pFrame) - 22.0f, metaW, 18.0f);
        if (!_styleValid || _styleMode != 2) {
            _styleValid = YES;
            _styleMode = 2;
            _timeLabel.opaque = NO;
            _timeLabel.backgroundColor = [UIColor clearColor];
            _timeLabel.textColor = [UIColor whiteColor];
        }
        if (outg) {
            CGRect ckFrame = CGRectMake(CGRectGetMaxX(_photoMetaBg.frame) - 18.0f, CGRectGetMinY(_photoMetaBg.frame) + 2.5f, 13.0f, 13.0f);
            _checkView.frame = ckFrame;
            _clockMinView.frame = ckFrame;
        }
        _timeLabel.frame = CGRectMake(CGRectGetMinX(_photoMetaBg.frame) + 4.0f, CGRectGetMinY(_photoMetaBg.frame) + 2.0f, 34.0f, 14.0f);
        [self applyCheckStateForOutgoing:outg sending:isSending read:readOut visual:YES color:[UIColor whiteColor]];
        [self layoutReactionsForMessage:msg bubbleWidth:bubbleW bubbleHeight:bubbleH visualFrame:visualFrame isVisual:YES hasText:NO outgoing:outg theme:th];
        return;
    }

    NSString *stEm = th.activeEmoticon ? th.activeEmoticon : @"";
    BOOL stEmSame = (_styleEmoticon == stEm) || [_styleEmoticon isEqualToString:stEm];
    if (!_styleValid || _styleMode != 1 || _styleOutgoing != outg || _styleDark != th.isDark || !stEmSame) {
        UIColor *newCheckCol = [UIColor whiteColor];
        if (outg) {
            BOOL darkOutText = ![th.outgoingTextColor isEqual:[UIColor whiteColor]];
            CGFloat accR = 0.0f, accG = 0.0f, accB = 0.0f, accA = 1.0f;
            BOOL lightAcc = ([th.accentColor getRed:&accR green:&accG blue:&accB alpha:&accA] &&
                             (0.299f * accR + 0.587f * accG + 0.114f * accB) > 0.60f);
            UIColor *darkAccent = lightAcc ? [UIColor colorWithRed:0.48f green:0.28f blue:0.0f alpha:1.0f] : th.accentColor;
            _textLabel.opaque = NO;
            _textLabel.backgroundColor = [UIColor clearColor];
            _timeLabel.opaque = NO;
            _timeLabel.backgroundColor = [UIColor clearColor];
            if (![_textLabel respondsToSelector:@selector(setAttributedText:)]) {
                _textLabel.textColor = th.outgoingTextColor;
            }
            _timeLabel.textColor = [th.outgoingTextColor colorWithAlphaComponent:(darkOutText ? 0.58f : 0.78f)];
            _replyBgBtn.backgroundColor = darkOutText ? [UIColor colorWithWhite:0.0f alpha:0.08f] : [UIColor colorWithWhite:1.0f alpha:0.16f];
            _replyBar.backgroundColor = darkOutText ? darkAccent : [UIColor colorWithWhite:1.0f alpha:0.90f];
            _replyAuthorLabel.textColor = darkOutText ? darkAccent : [UIColor whiteColor];
            _replyLabel.textColor = darkOutText ? [th.outgoingTextColor colorWithAlphaComponent:0.78f] : [UIColor colorWithWhite:1.0f alpha:0.90f];
            _fwdHeaderLabel.textColor = darkOutText ? [th.outgoingTextColor colorWithAlphaComponent:0.80f] : [UIColor colorWithWhite:1.0f alpha:0.88f];
            _fwdNameLabel.textColor = darkOutText ? th.outgoingTextColor : [UIColor whiteColor];
            _fileNameLabel.textColor = th.outgoingTextColor;
            _fileMetaLabel.textColor = [th.outgoingTextColor colorWithAlphaComponent:(darkOutText ? 0.58f : 0.78f)];
            _fileProgressView.progressTintColor = darkOutText ? darkAccent : [UIColor whiteColor];
            _fileProgressView.trackTintColor = darkOutText ? [UIColor colorWithWhite:0.0f alpha:0.16f] : [UIColor colorWithWhite:1.0f alpha:0.30f];
            newCheckCol = darkOutText ? darkAccent : [UIColor colorWithWhite:1.0f alpha:0.88f];
        } else {
            _textLabel.opaque = NO;
            _textLabel.backgroundColor = [UIColor clearColor];
            _timeLabel.opaque = NO;
            _timeLabel.backgroundColor = [UIColor clearColor];
            if (![_textLabel respondsToSelector:@selector(setAttributedText:)]) {
                _textLabel.textColor = th.primaryTextColor;
            }
            _timeLabel.textColor = th.secondaryTextColor;
            _replyBgBtn.backgroundColor = [th.accentColor colorWithAlphaComponent:0.10f];
            _replyBar.backgroundColor = th.accentColor;
            _replyAuthorLabel.textColor = th.accentColor;
            _replyLabel.textColor = th.primaryTextColor;
            _fwdHeaderLabel.textColor = th.accentColor;
            _fwdNameLabel.textColor = th.accentColor;
            _fileNameLabel.textColor = th.primaryTextColor;
            _fileMetaLabel.textColor = th.secondaryTextColor;
            _fileProgressView.progressTintColor = th.accentColor;
            _fileProgressView.trackTintColor = [th.accentColor colorWithAlphaComponent:0.22f];
        }
        _styleValid = YES;
        _styleMode = 1;
        _styleOutgoing = outg;
        _styleDark = th.isDark;
        [_styleEmoticon release];
        _styleEmoticon = [stEm copy];
        [_styleCheckColor release];
        _styleCheckColor = [newCheckCol retain];
    }
    UIColor *checkCol = _styleCheckColor ? _styleCheckColor : [UIColor whiteColor];
    [self applyCheckStateForOutgoing:outg sending:isSending read:readOut visual:NO color:checkCol];

    /* Telegram draws the timestamp/checks inline on the last text line when the
       message is a single line, and in a reserved bottom row otherwise. */
    CGFloat metaY = bubbleH - 19.0f;
    if (msg.cachedInlineMeta && !isVisual) {
        metaY = y + floorf((textH - 14.0f) * 0.5f);
        if (metaY < 2.0f) metaY = 2.0f;
    }
    /* Align timestamp flush with the bottom of the reaction pill (6pt bubble inset). */
    if (msg.cachedReactionsHeight > 0.0f && !isVisual) {
        metaY = bubbleH - 20.0f;
    }
    if (outg) {
        CGRect ckFrame = CGRectMake(bubbleW - rightPad - 13.0f, metaY + 0.5f, 13.0f, 13.0f);
        _checkView.frame = ckFrame;
        _clockMinView.frame = ckFrame;
        _timeLabel.frame = CGRectMake(bubbleW - rightPad - 13.0f - 38.0f, metaY, 36.0f, 14.0f);
    } else {
        _timeLabel.frame = CGRectMake(bubbleW - rightPad - 36.0f, metaY, 34.0f, 14.0f);
    }

    [self layoutReactionsForMessage:msg bubbleWidth:bubbleW bubbleHeight:bubbleH visualFrame:visualFrame isVisual:isVisual hasText:hasText outgoing:outg theme:th];
}

static NSString *MGReactorDisplayTitle(int64_t rpid) {
    MGSession *sess = [MGSession shared];
    if (rpid != 0 && rpid == [sess selfUserId]) {
        NSString *selfName = [sess selfDisplayName];
        return selfName.length ? selfName : MGLoc(@"Common.You");
    }
    MGDialogItem *rd = [sess peerDialogForId:rpid peerType:1 fallbackTitle:nil];
    if (rd.title.length &&
        ![rd.title isEqualToString:@"Saved Messages"] &&
        ![rd.title isEqualToString:@"Избранное"]) {
        return rd.title;
    }
    return [NSString stringWithFormat:@"ID %lld", (long long)rpid];
}

static NSString *MGRxCountString(NSInteger cnt) {
    static NSMutableDictionary *sCache = nil;
    if (!sCache) sCache = [[NSMutableDictionary alloc] init];
    NSNumber *key = [NSNumber numberWithInteger:cnt];
    NSString *cached = [sCache objectForKey:key];
    if (cached) return cached;
    if (sCache.count > 256) [sCache removeAllObjects];
    NSString *str = (cnt >= 1000)
        ? [NSString stringWithFormat:@"%.1fK", (double)cnt / 1000.0]
        : [NSString stringWithFormat:@"%ld", (long)cnt];
    if (str) [sCache setObject:str forKey:key];
    return str;
}

static CGFloat MGRxPillWidth(NSInteger cnt, NSArray *reactors, UIFont *cntFont) {
    BOOL showAvatars = (cnt <= 3 && reactors.count > 0 && reactors.count <= 3);
    if (showAvatars) {
        NSUInteger avCnt = MIN((NSUInteger)3, reactors.count);
        if (avCnt <= 1) return 68.0f;
        return 70.0f + (CGFloat)(avCnt - 1) * 12.0f;
    }
    NSString *cntStr = MGRxCountString(cnt);
    CGFloat cw = ceilf([cntStr sizeWithFont:cntFont].width);
    return MAX(50.0f, 44.0f + cw);
}

static UIImage *MGRxEmojiImage(NSString *display) {
    static NSMutableDictionary *sCache = nil;
    if (!sCache) sCache = [[NSMutableDictionary alloc] init];
    id cached = [sCache objectForKey:display];
    if (cached) return (cached == [NSNull null]) ? nil : (UIImage *)cached;
    if (sCache.count > 256) [sCache removeAllObjects];
    NSArray *runs = MGEmojiInlineRuns(display);
    UIImage *img = runs.count ? [[runs objectAtIndex:0] objectForKey:@"image"] : nil;
    [sCache setObject:(img ? (id)img : (id)[NSNull null]) forKey:display];
    return img;
}

- (void)layoutReactionsForMessage:(MGMessageItem *)msg
                      bubbleWidth:(CGFloat)bubbleW
                     bubbleHeight:(CGFloat)bubbleH
                      visualFrame:(CGRect)visualFrame
                         isVisual:(BOOL)isVisual
                          hasText:(BOOL)hasText
                         outgoing:(BOOL)outg
                            theme:(MGTheme *)th {
    NSArray *rxItems = [msg reactionItems];
    if (rxItems.count > 0 && msg.cachedReactionsHeight > 0.0f) {
        BOOL darkOutText = outg && ![th.outgoingTextColor isEqual:[UIColor whiteColor]];
        BOOL bubbleless = (_bubbleView.image == nil);
        BOOL hasTailLane = (msg.hasTail || msg.mergeTop || msg.mergeBottom);
        CGFloat tailLeft = (!outg && hasTailLane) ? 6.0f : 0.0f;
        CGFloat tailRight = (outg && hasTailLane) ? 6.0f : 0.0f;
        CGFloat leftPad = 11.0f + tailLeft;
        CGFloat rightPad = 11.0f + tailRight;
        /* Match Telegram-iOS ReactionButtonComponent layout:
           For normal bubbles, position reactions relative to the content area (leftPad / rightPad).
           For bubbleless media (stickers / round videos), right-align outgoing reactions
           to the bubble's right edge so they sit perfectly under the tail corner like Telegram. */
        CGFloat rxW = MAX(48.0f, bubbleW - (leftPad + rightPad));
        CGFloat contX = leftPad;
        if (bubbleless) {
            if (outg) {
                contX = bubbleW - rightPad - rxW;
            } else {
                contX = tailLeft;
            }
        }
        NSString *rxStr = msg.reactions ? msg.reactions : @"";
        NSString *rxEm = th.activeEmoticon ? th.activeEmoticon : @"";
        if (_rxValid && !_rxEmpty && _rxMsgId == msg.msgId &&
            _rxBubbleW == bubbleW && _rxBubbleH == bubbleH &&
            _rxOutg == outg && _rxDark == th.isDark &&
            ((_rxEmoticon == rxEm) || [_rxEmoticon isEqualToString:rxEm]) &&
            _rxBubbleless == bubbleless && _rxVisual == isVisual &&
            _rxHasText == hasText && _rxVisualMaxY == CGRectGetMaxY(visualFrame) &&
            _rxContentOffX == contX &&
            (_rxReactions == rxStr || [_rxReactions isEqualToString:rxStr])) {
            return;
        }
        [_rxEmoticon release];
        _rxEmoticon = [rxEm copy];
        _rxEmpty = NO;
        _rxValid = YES;
        _rxMsgId = msg.msgId;
        _rxBubbleW = bubbleW;
        _rxBubbleH = bubbleH;
        _rxOutg = outg;
        _rxDark = th.isDark;
        _rxBubbleless = bubbleless;
        _rxVisual = isVisual;
        _rxHasText = hasText;
        _rxVisualMaxY = CGRectGetMaxY(visualFrame);
        _rxContentOffX = contX;
        [_rxReactions release];
        _rxReactions = [rxStr copy];
        CGFloat rxH = msg.cachedReactionsHeight;
        CGFloat metaW = outg ? 60.0f : 42.0f;

        /* Precompute last line width so single-row pills share bottom row with timestamp like Telegram */
        UIFont *cntFont = MGMediumFontOfSize(11.0f);
        CGFloat probeX = 0.0f, lastLineW = 0.0f;
        CGFloat pillH = 30.0f, hGap = 6.0f, vGap = 6.0f;
        for (NSDictionary *entry in rxItems) {
            NSInteger cnt = [[entry objectForKey:@"count"] integerValue];
            NSArray *reactors = [entry objectForKey:@"reactors"];
            CGFloat pw = MGRxPillWidth(cnt, reactors, cntFont);
            if (probeX > 0.0f && probeX + pw > rxW) probeX = 0.0f;
            probeX += pw;
            lastLineW = probeX;
            probeX += hGap;
        }
        BOOL shareMetaRow = (!isVisual && msg.mediaType != 6 && msg.mediaType != 3 && msg.mediaType != 7 &&
                             (lastLineW + metaW + 10.0f <= rxW));
        CGFloat rxY = (isVisual && !hasText)
            ? (CGRectGetMaxY(visualFrame) + 5.0f)
            : (shareMetaRow ? (bubbleH - rxH - 6.0f) : (bubbleH - 19.0f - rxH - 4.0f));
        _reactionsContainer.hidden = NO;
        _reactionsContainer.frame = CGRectMake(contX, rxY, rxW, rxH);
        [_bubbleView bringSubviewToFront:_reactionsContainer];

        while (_reactionButtons.count < rxItems.count) {
            UIButton *rb = [UIButton buttonWithType:UIButtonTypeCustom];
            rb.layer.cornerRadius = 15.0f;
            rb.layer.masksToBounds = YES;
            [rb addTarget:self action:@selector(onReactionPillTap:) forControlEvents:UIControlEventTouchUpInside];
            [MGAnimation attachPressBounceToButton:rb targetView:nil];

            UILongPressGestureRecognizer *rlp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onReactionPillLongPress:)];
            rlp.minimumPressDuration = 0.35;
            [rb addGestureRecognizer:rlp];
            [rlp release];

            /* Telegram-iOS ReactionButtonComponent: 11pt side insets, 20pt emoji box. */
            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(11.0f, 5.0f, 20.0f, 20.0f)];
            iv.tag = 51;
            iv.contentMode = UIViewContentModeScaleAspectFit;
            iv.userInteractionEnabled = NO;
            [rb addSubview:iv];
            [iv release];

            UILabel *cl = [[UILabel alloc] initWithFrame:CGRectZero];
            cl.tag = 52;
            cl.font = MGMediumFontOfSize(11.0f);
            cl.backgroundColor = [UIColor clearColor];
            cl.userInteractionEnabled = NO;
            cl.textAlignment = NSTextAlignmentLeft;
            [rb addSubview:cl];
            [cl release];

            for (int ai = 0; ai < 3; ++ai) {
                MGAvatarView *av = [[MGAvatarView alloc] initWithFrame:CGRectZero];
                av.tag = 60 + ai;
                av.hidden = YES;
                av.userInteractionEnabled = NO;
                av.layer.cornerRadius = 12.0f;
                av.layer.masksToBounds = YES;
                av.layer.borderWidth = 1.5f;
                [rb addSubview:av];
                [av release];
            }

            [_reactionsContainer addSubview:rb];
            [_reactionButtons addObject:rb];
        }

        /* Pack pills into rows first so outgoing bubbleless rows can be right-aligned
           to the media column like Telegram-iOS (sticker reactions sit under the tail edge). */
        NSMutableArray *pillFrames = [NSMutableArray arrayWithCapacity:rxItems.count];
        CGFloat px = 0.0f, py = 0.0f;
        for (NSUInteger i = 0; i < rxItems.count; ++i) {
            NSDictionary *entry = [rxItems objectAtIndex:i];
            NSInteger cnt = [[entry objectForKey:@"count"] integerValue];
            NSArray *reactors = [entry objectForKey:@"reactors"];
            CGFloat pw = MGRxPillWidth(cnt, reactors, cntFont);
            if (px > 0.0f && px + pw > rxW) {
                px = 0.0f;
                py += pillH + vGap;
            }
            [pillFrames addObject:[NSValue valueWithCGRect:CGRectMake(px, py, pw, pillH)]];
            px += pw + hGap;
        }
        if (outg && bubbleless && pillFrames.count > 0) {
            NSUInteger rowStart = 0;
            while (rowStart < pillFrames.count) {
                CGRect f0 = [[pillFrames objectAtIndex:rowStart] CGRectValue];
                CGFloat rowMaxX = 0.0f;
                NSUInteger rowEnd = rowStart;
                while (rowEnd < pillFrames.count) {
                    CGRect fr = [[pillFrames objectAtIndex:rowEnd] CGRectValue];
                    if (fabsf((float)(fr.origin.y - f0.origin.y)) > 0.5f) break;
                    rowMaxX = MAX(rowMaxX, CGRectGetMaxX(fr));
                    rowEnd++;
                }
                CGFloat shift = rxW - rowMaxX;
                if (shift > 0.5f) {
                    for (NSUInteger k = rowStart; k < rowEnd; ++k) {
                        CGRect fr = [[pillFrames objectAtIndex:k] CGRectValue];
                        fr.origin.x += shift;
                        [pillFrames replaceObjectAtIndex:k withObject:[NSValue valueWithCGRect:fr]];
                    }
                }
                rowStart = rowEnd;
            }
        }

        for (NSUInteger i = 0; i < _reactionButtons.count; ++i) {
            UIButton *rb = [_reactionButtons objectAtIndex:i];
            if (i >= rxItems.count) {
                rb.hidden = YES;
                continue;
            }
            rb.hidden = NO;
            rb.tag = (NSInteger)i;
            NSDictionary *entry = [rxItems objectAtIndex:i];
            NSString *display = [entry objectForKey:@"display"];
            NSInteger cnt = [[entry objectForKey:@"count"] integerValue];
            BOOL chosen = [[entry objectForKey:@"chosen"] boolValue];
            NSArray *reactors = [entry objectForKey:@"reactors"];
            BOOL showAvatars = (cnt <= 3 && reactors.count > 0 && reactors.count <= 3);

            NSString *cntStr = MGRxCountString(cnt);
            rb.frame = [[pillFrames objectAtIndex:i] CGRectValue];
            CGFloat pw = rb.frame.size.width;

            UIColor *pillBg = nil;
            UIColor *pillFg = nil;
            if (chosen) {
                if (outg && !bubbleless) {
                    pillBg = darkOutText ? th.accentColor : [UIColor whiteColor];
                    pillFg = darkOutText ? [UIColor whiteColor] : th.outgoingBubbleBottomColor;
                } else {
                    pillBg = th.accentColor;
                    pillFg = [UIColor whiteColor];
                }
            } else {
                if (bubbleless) {
                    pillBg = [UIColor colorWithWhite:(th.isDark ? 0.14f : 0.96f) alpha:0.86f];
                    pillFg = th.primaryTextColor;
                } else if (outg) {
                    pillBg = darkOutText
                        ? [th.accentColor colorWithAlphaComponent:0.14f]
                        : [UIColor colorWithWhite:1.0f alpha:0.20f];
                    pillFg = th.outgoingTextColor;
                } else {
                    pillBg = [th.accentColor colorWithAlphaComponent:0.12f];
                    pillFg = th.accentColor;
                }
            }
            rb.backgroundColor = pillBg;

            UIImageView *iv = (UIImageView *)[rb viewWithTag:51];
            UIImage *eImg = MGRxEmojiImage(display);
            if (iv.image != eImg) iv.image = eImg;

            UILabel *cl = (UILabel *)[rb viewWithTag:52];
            if (showAvatars) {
                cl.hidden = YES;
                NSUInteger avCnt = MIN((NSUInteger)3, reactors.count);
                for (int ai = 0; ai < 3; ++ai) {
                    MGAvatarView *av = (MGAvatarView *)[rb viewWithTag:60 + ai];
                    if ((NSUInteger)ai < avCnt) {
                        NSDictionary *rr = [reactors objectAtIndex:(NSUInteger)ai];
                        int64_t rpid = [[rr objectForKey:@"peerId"] longLongValue];
                        NSString *rtitle = MGReactorDisplayTitle(rpid);
                        av.hidden = NO;
                        av.frame = CGRectMake(35.0f + (CGFloat)ai * 12.0f, 3.0f, 24.0f, 24.0f);
                        av.layer.borderColor = pillBg.CGColor;
                        [av configureWithPeerId:rpid title:rtitle online:NO hasStory:NO];
                        [rb bringSubviewToFront:av];
                    } else {
                        av.hidden = YES;
                    }
                }
            } else {
                for (int ai = 0; ai < 3; ++ai) {
                    UIView *av = [rb viewWithTag:60 + ai];
                    av.hidden = YES;
                }
                cl.hidden = NO;
                cl.text = cntStr;
                cl.textColor = pillFg;
                cl.frame = CGRectMake(33.0f, 0.0f, MAX(10.0f, pw - 41.0f), pillH);
            }
        }
    } else {
        _rxValid = NO;
        if (_rxEmpty && _reactionsContainer.hidden) return;
        _rxEmpty = YES;
        _reactionsContainer.hidden = YES;
        for (UIButton *rb in _reactionButtons) rb.hidden = YES;
    }
}

- (void)refreshMediaState {
    MGMessageItem *msg = _boundMsg;
    if (!msg) return;
    MGSession *sess = [MGSession shared];
    MGTheme *th = [MGTheme current];
    NSString *msEm = th.activeEmoticon ? th.activeEmoticon : @"";
    BOOL msSameEm = (_msEmoticon == msEm) || [_msEmoticon isEqualToString:msEm];
    if (msg.mediaType == 3 || msg.mediaType == 7) {
        BOOL dl = NO, cached = NO;
        float prog = 0.0f;
        int64_t rec = 0;
        [sess documentStateForMessage:msg downloading:&dl cached:&cached progress:&prog received:&rec];
        BOOL outg = msg.outgoing || (msg.peerId == [sess selfUserId] && msg.peerId != 0);
        BOOL darkOutText = outg && ![th.outgoingTextColor isEqual:[UIColor whiteColor]];
        int pct = dl ? (int)(prog * 100.0f) : 0;
        NSString *fn = [sess documentFileNameForMessage:msg];
        if (!fn.length) fn = msg.docFileName;
        if (_msValid && _msMsgId == msg.msgId && _msDocId == msg.docId && _msPhotoId == 0 &&
            _msOutg == outg && _msDark == th.isDark && msSameEm && _msDl == dl && _msCached == cached &&
            _msPct == pct && _msRec == rec &&
            (_msName == fn || [_msName isEqualToString:fn])) {
            return;
        }
        NSInteger st = dl ? 1 : (cached ? 2 : 0);
        UIColor *ringCol = outg
            ? (darkOutText ? [UIColor colorWithRed:0.42f green:0.24f blue:0.0f alpha:1.0f] : th.outgoingBubbleBottomColor)
            : [UIColor whiteColor];

        _fileProgressView.hidden = YES;
        _fileIconView.image = [MGMessageBubbleCell fileCircleImageForState:st outgoing:outg];
        if (dl) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            _fileProgressRing.hidden = NO;
            _fileProgressRing.strokeColor = ringCol.CGColor;
            _fileProgressRing.strokeEnd = MAX(0.06f, MIN(1.0f, prog));
            [CATransaction commit];
        } else {
            _fileProgressRing.hidden = YES;
        }

        NSString *ext = [[fn pathExtension] uppercaseString];
        if (!ext.length && msg.docMime.length) {
            NSRange slash = [msg.docMime rangeOfString:@"/"];
            if (slash.location != NSNotFound) {
                ext = [[msg.docMime substringFromIndex:slash.location + 1] uppercaseString];
            }
        }
        NSString *sizeStr = [MGMessageBubbleCell formatFileSize:msg.docSize];
        if (dl) {
            NSString *recStr = (rec > 0) ? [MGMessageBubbleCell formatFileSize:(int32_t)MIN(rec, (int64_t)INT32_MAX)] : nil;
            if (recStr.length && sizeStr.length) {
                _fileMetaLabel.text = [NSString stringWithFormat:@"%@ / %@", recStr, sizeStr];
            } else if (sizeStr.length) {
                _fileMetaLabel.text = [NSString stringWithFormat:@"%d%% · %@", pct, sizeStr];
            } else {
                _fileMetaLabel.text = [NSString stringWithFormat:@"%@ %d%%", MGLoc(@"File.Downloading"), pct];
            }
        } else {
            if (sizeStr.length && ext.length) {
                _fileMetaLabel.text = [NSString stringWithFormat:@"%@ %@", sizeStr, ext];
            } else if (sizeStr.length) {
                _fileMetaLabel.text = sizeStr;
            } else {
                _fileMetaLabel.text = cached ? MGLoc(@"File.Open") : MGLoc(@"File.Download");
            }
        }
        _msValid = YES;
        _msMsgId = msg.msgId;
        _msDocId = msg.docId;
        _msPhotoId = 0;
        _msDocSize = msg.docSize;
        _msOutg = outg;
        _msDark = th.isDark;
        _msDl = dl;
        _msCached = cached;
        _msPct = pct;
        _msRec = rec;
        [_msName release];
        _msName = [fn retain];
        [_msEmoticon release];
        _msEmoticon = [msEm copy];
        return;
    }
    if (msg.albumItems.count > 1) {
        NSUInteger count = msg.albumItems.count;
        NSUInteger sig = count * 1315423911u;
        for (NSUInteger i = 0; i < count && i < _albumTileViews.count; ++i) {
            MGMessageItem *sub = [msg.albumItems objectAtIndex:i];
            if (sub.mediaType == 2 && sub.docId != 0) {
                BOOL sdl = NO, sCached = NO;
                float sp = 0.0f;
                int64_t sr = 0;
                [sess documentStateForMessage:sub downloading:&sdl cached:&sCached progress:&sp received:&sr];
                sig = (sig * 131u) ^ (NSUInteger)sub.docId ^ (sdl ? 0x9e3779b9u : 0u) ^ (sCached ? 0x85ebca6bu : 0u);
            }
        }
        if (_msValid && _msMsgId == msg.msgId && _msDocId == 0 && _msPhotoId == 0 &&
            _msAlbumCount == count && _msAlbumSig == sig && _msDark == th.isDark && msSameEm) {
            return;
        }
        for (NSUInteger i = 0; i < count && i < _albumTileViews.count; ++i) {
            MGMessageItem *sub = [msg.albumItems objectAtIndex:i];
            UIImageView *tv = [_albumTileViews objectAtIndex:i];
            UIImageView *badge = (UIImageView *)[tv viewWithTag:77];
            if (!badge) continue;
            if (sub.mediaType == 2 && sub.docId != 0) {
                badge.hidden = NO;
                BOOL dl = NO, cached = NO;
                float sp = 0.0f;
                int64_t sr = 0;
                [sess documentStateForMessage:sub downloading:&dl cached:&cached progress:&sp received:&sr];
                UIImage *bimg = dl ? [MGMessageBubbleCell progressBgImage]
                                   : (cached ? [MGMessageBubbleCell playBadgeImage] : [MGMessageBubbleCell downloadBadgeImage]);
                if (badge.image != bimg) badge.image = bimg;
            } else if (!badge.hidden) {
                badge.hidden = YES;
            }
        }
        _msValid = YES;
        _msMsgId = msg.msgId;
        _msDocId = 0;
        _msPhotoId = 0;
        _msDocSize = 0;
        _msOutg = msg.outgoing;
        _msDark = th.isDark;
        _msDl = NO;
        _msCached = NO;
        _msPct = 0;
        _msRec = 0;
        _msAlbumCount = count;
        _msAlbumSig = sig;
        [_msEmoticon release];
        _msEmoticon = [msEm copy];
        return;
    }
    if (msg.mediaType != 2 && msg.mediaType != 8 && msg.mediaType != 5) return;

    BOOL dl = NO, cached = NO;
    float prog = 0.0f;
    int64_t rec = 0;
    [sess documentStateForMessage:msg downloading:&dl cached:&cached progress:&prog received:&rec];
    BOOL outg = msg.outgoing || (msg.peerId == [sess selfUserId] && msg.peerId != 0);
    int pct = dl ? (int)(prog * 100.0f) : 0;
    if (_msValid && _msMsgId == msg.msgId && _msDocId == msg.docId && _msPhotoId == msg.photoId &&
        _msOutg == outg && _msDark == th.isDark && msSameEm && _msDl == dl && _msCached == cached &&
        _msPct == pct && _msRec == rec && _msDuration == msg.docDuration &&
        _msUnread == msg.mediaUnread && _msRoundPlaying == msg.roundPlaying &&
        _msDocSize == msg.docSize) {
        return;
    }
    CGRect pFrame = _photoView.frame;

    if (dl) {
        _playBadge.hidden = NO;
        _playBadge.image = [MGMessageBubbleCell progressBgImage];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _progressRing.hidden = NO;
        _progressRing.strokeEnd = MAX(0.06f, MIN(1.0f, prog));
        [CATransaction commit];
        _progressLabel.hidden = NO;
        NSString *ptxt = [NSString stringWithFormat:@"%d%%", pct];
        if (_progressLabel.text != ptxt && ![_progressLabel.text isEqualToString:ptxt]) _progressLabel.text = ptxt;
    } else if (cached) {
        _progressRing.hidden = YES;
        _progressLabel.hidden = YES;
        if (msg.mediaType == 8 && msg.roundPlaying) {
            _playBadge.hidden = YES;
        } else if (msg.mediaType == 2 || msg.mediaType == 8) {
            _playBadge.hidden = NO;
            _playBadge.image = [MGMessageBubbleCell playBadgeImage];
        } else {
            _playBadge.hidden = YES;
        }
    } else {
        _progressRing.hidden = YES;
        _progressLabel.hidden = YES;
        if (msg.mediaType == 2 || msg.mediaType == 8) {
            _playBadge.hidden = NO;
            _playBadge.image = [MGMessageBubbleCell downloadBadgeImage];
        } else {
            _playBadge.hidden = YES;
        }
    }

    if (msg.mediaType == 2 || msg.mediaType == 8) {
        if (dl && msg.docSize > 0) {
            NSString *recStr = [MGMessageBubbleCell formatFileSize:(int32_t)MIN(rec, (int64_t)INT32_MAX)];
            NSString *totStr = [MGMessageBubbleCell formatFileSize:msg.docSize];
            NSString *info = recStr.length
                ? [NSString stringWithFormat:@"%@ / %@", recStr, totStr]
                : totStr;
            _videoInfoPill.hidden = NO;
            if (_videoInfoPill.text != info) _videoInfoPill.text = info;
            CGSize isz = [info sizeWithFont:_videoInfoPill.font];
            _videoInfoPill.frame = (msg.mediaType == 8)
                ? CGRectMake(pFrame.origin.x + 2.0f, CGRectGetMaxY(pFrame) - 22.0f, isz.width + 14.0f, 18.0f)
                : CGRectMake(pFrame.origin.x + 8.0f, pFrame.origin.y + 8.0f, isz.width + 14.0f, 18.0f);
        } else {
            NSString *info = nil;
            if (msg.mediaType == 2) {
                NSMutableArray *parts = [NSMutableArray array];
                if (msg.docDuration > 0) {
                    [parts addObject:[NSString stringWithFormat:@"%d:%02d", msg.docDuration / 60, msg.docDuration % 60]];
                }
                if (!cached && msg.docSize > 0) {
                    [parts addObject:[MGMessageBubbleCell formatFileSize:msg.docSize]];
                }
                info = [parts componentsJoinedByString:@" · "];
            }
            if (info.length > 0 && msg.mediaType == 2) {
                _videoInfoPill.hidden = NO;
                if (_videoInfoPill.text != info) _videoInfoPill.text = info;
                CGSize isz = [info sizeWithFont:_videoInfoPill.font];
                _videoInfoPill.frame = CGRectMake(pFrame.origin.x + 8.0f, pFrame.origin.y + 8.0f, isz.width + 14.0f, 18.0f);
            } else if (msg.mediaType == 8 && msg.docDuration > 0 && !dl) {
                NSString *durStr = msg.mediaUnread
                    ? [NSString stringWithFormat:@"%02d:%02d •", msg.docDuration / 60, msg.docDuration % 60]
                    : [NSString stringWithFormat:@"%02d:%02d", msg.docDuration / 60, msg.docDuration % 60];
                _videoInfoPill.hidden = NO;
                if (_videoInfoPill.text != durStr) _videoInfoPill.text = durStr;
                CGSize isz = [durStr sizeWithFont:_videoInfoPill.font];
                _videoInfoPill.frame = CGRectMake(pFrame.origin.x + 2.0f, CGRectGetMaxY(pFrame) - 22.0f, isz.width + 12.0f, 18.0f);
            } else {
                _videoInfoPill.hidden = YES;
            }
        }
    } else {
        _videoInfoPill.hidden = YES;
    }
    _msValid = YES;
    _msMsgId = msg.msgId;
    _msDocId = msg.docId;
    _msPhotoId = msg.photoId;
    _msDocSize = msg.docSize;
    _msOutg = outg;
    _msDark = th.isDark;
    _msDl = dl;
    _msCached = cached;
    _msPct = pct;
    _msRec = rec;
    _msDuration = msg.docDuration;
    _msUnread = msg.mediaUnread;
    _msRoundPlaying = msg.roundPlaying;
    [_msName release];
    _msName = nil;
    [_msEmoticon release];
    _msEmoticon = [msEm copy];
}
@end

#pragma mark - Service messages

static NSString *MGServiceParam(NSArray *parts, NSUInteger index) {
    return (index < parts.count) ? [parts objectAtIndex:index] : @"";
}

static NSString *MGServiceJoinNames(NSString *raw) {
    if (raw.length == 0) return @"";
    return [[raw componentsSeparatedByString:@"\x1e"] componentsJoinedByString:@", "];
}

static NSString *MGServiceDurationString(int32_t seconds) {
    if (seconds <= 0) return @"";
    if (seconds < 60) {
        return (seconds == 1) ? MGLoc(@"Time.SecondOne")
                              : [NSString stringWithFormat:MGLoc(@"Time.Seconds"), (int)seconds];
    }
    if (seconds < 3600) {
        NSInteger n = seconds / 60;
        return (n == 1) ? MGLoc(@"Time.MinuteOne")
                        : [NSString stringWithFormat:MGLoc(@"Time.Minutes"), (int)n];
    }
    if (seconds < 86400) {
        NSInteger n = seconds / 3600;
        return (n == 1) ? MGLoc(@"Time.HourOne")
                        : [NSString stringWithFormat:MGLoc(@"Time.Hours"), (int)n];
    }
    if (seconds < 604800) {
        NSInteger n = seconds / 86400;
        return (n == 1) ? MGLoc(@"Time.DayOne")
                        : [NSString stringWithFormat:MGLoc(@"Time.Days"), (int)n];
    }
    {
        NSInteger n = seconds / 604800;
        return (n == 1) ? MGLoc(@"Time.WeekOne")
                        : [NSString stringWithFormat:MGLoc(@"Time.Weeks"), (int)n];
    }
}

/* Builds a service line. boldMask: bit 0 bolds arg0, bit 1 bolds arg1 (peer names, links). */
static NSMutableAttributedString *MGServiceLine(NSString *format, NSString *arg0, NSString *arg1,
                                                NSUInteger boldMask, NSMutableString *plainOut) {
    NSString *a0 = arg0 ? arg0 : @"";
    NSString *a1 = arg1 ? arg1 : @"";
    NSString *plain = [NSString stringWithFormat:format, a0, a1];
    if (plainOut) [plainOut setString:plain];
    if (![MGPlatform isAtLeastIOS:6 minor:0]) return nil;
    MGTheme *th = [MGTheme current];
    UIFont *bodyFont = [MGPlatform systemFontOfSize:13.0f bold:NO];
    UIFont *nameFont = [MGPlatform systemFontOfSize:13.0f semibold:YES];
    UIColor *bodyColor = [UIColor whiteColor];
    UIColor *nameColor = th.accentColor;
    NSMutableAttributedString *attr = [[[NSMutableAttributedString alloc]
        initWithString:plain
            attributes:[NSDictionary dictionaryWithObjectsAndKeys:
                        bodyFont, NSFontAttributeName,
                        bodyColor, NSForegroundColorAttributeName, nil]] autorelease];
    NSArray *bolds = [NSArray arrayWithObjects:a0, a1, nil];
    NSUInteger bit;
    for (bit = 0; bit < 2; ++bit) {
        if ((boldMask & (1u << bit)) == 0) continue;
        NSString *piece = [bolds objectAtIndex:bit];
        if (piece.length == 0) continue;
        NSRange r = [plain rangeOfString:piece];
        if (r.location == NSNotFound) continue;
        [attr addAttributes:[NSDictionary dictionaryWithObjectsAndKeys:
                             nameFont, NSFontAttributeName,
                             nameColor, NSForegroundColorAttributeName, nil] range:r];
    }
    return attr;
}

static NSAttributedString *MGServiceTextForMessage(MGMessageItem *msg, BOOL isBroadcast, NSMutableString *plainOut) {
    NSArray *parts = [msg.service componentsSeparatedByString:@"\t"];
    NSString *kind = MGServiceParam(parts, 0);
    NSString *p1 = MGServiceParam(parts, 1);
    NSString *p2 = MGServiceParam(parts, 2);
    NSString *p3 = MGServiceParam(parts, 3);
    NSString *p4 = MGServiceParam(parts, 4);
    NSString *author = msg.outgoing ? MGLoc(@"Common.You") : (msg.senderName ? msg.senderName : @"");
    NSString *names = MGServiceJoinNames(p1);

    if ([kind isEqualToString:@"chat_create"]) {
        if (p1.length > 0) {
            return MGServiceLine(MGLoc(@"Notification.CreatedChatWithTitle"), author, p1, 1, plainOut);
        }
        return MGServiceLine(@"%@", MGLoc(@"Notification.CreatedGroup"), @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"channel_create"]) {
        return MGServiceLine(@"%@", MGLoc(@"Notification.CreatedChannel"), @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"chat_title"]) {
        if (isBroadcast) {
            return MGServiceLine(MGLoc(@"Channel.MessageTitleUpdated"), p1, @"", 0, plainOut);
        }
        return MGServiceLine(MGLoc(@"Notification.ChangedGroupName"), author, p1, 1, plainOut);
    }
    if ([kind isEqualToString:@"chat_photo"]) {
        if (isBroadcast) return MGServiceLine(@"%@", MGLoc(@"Channel.MessagePhotoUpdated"), @"", 0, plainOut);
        return MGServiceLine(MGLoc(@"Notification.ChangedGroupPhoto"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"chat_photo_remove"]) {
        if (isBroadcast) return MGServiceLine(@"%@", MGLoc(@"Channel.MessagePhotoRemoved"), @"", 0, plainOut);
        return MGServiceLine(MGLoc(@"Notification.RemovedGroupPhoto"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"chat_join"]) {
        if (isBroadcast) return MGServiceLine(MGLoc(@"Notification.JoinedChannel"), author, @"", 1, plainOut);
        return MGServiceLine(MGLoc(@"Notification.JoinedChat"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"chat_add"]) {
        return MGServiceLine(MGLoc(@"Notification.Invited"), author, names, 3, plainOut);
    }
    if ([kind isEqualToString:@"chat_leave"]) {
        if (isBroadcast) return MGServiceLine(MGLoc(@"Notification.LeftChannel"), author, @"", 1, plainOut);
        return MGServiceLine(MGLoc(@"Notification.LeftChat"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"chat_remove"]) {
        return MGServiceLine(MGLoc(@"Notification.Kicked"), author, names, 3, plainOut);
    }
    if ([kind isEqualToString:@"chat_joined_link"]) {
        if (msg.outgoing) return MGServiceLine(@"%@", MGLoc(@"Notification.JoinedGroupByLinkYou"), @"", 0, plainOut);
        return MGServiceLine(MGLoc(@"Notification.JoinedGroupByLink"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"chat_joined_request"]) {
        if (msg.outgoing) {
            NSString *key = isBroadcast ? @"Notification.JoinedChannelByRequestYou" : @"Notification.JoinedGroupByRequestYou";
            return MGServiceLine(@"%@", MGLoc(key), @"", 0, plainOut);
        }
        return MGServiceLine(MGLoc(@"Notification.JoinedGroupByRequest"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"chat_migrate_to"]) {
        return MGServiceLine(@"%@", MGLoc(@"Notification.ChatMigratedTo"), @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"channel_migrate_from"]) {
        return MGServiceLine(MGLoc(@"Notification.ChatMigratedFrom"), p2, @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"pin"]) {
        if (p1.length > 0) {
            return MGServiceLine(MGLoc(@"Notification.PinnedTextMessage"), author, p1, 1, plainOut);
        }
        return MGServiceLine(MGLoc(@"Notification.PinnedMessage"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"history_clear"]) {
        return MGServiceLine(MGLoc(@"Notification.HistoryCleared"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"screenshot"]) {
        return MGServiceLine(MGLoc(@"Notification.ScreenshotTaken"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"custom"]) {
        return MGServiceLine(@"%@", p1, @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"game"]) {
        return MGServiceLine(MGLoc(@"Notification.GameScore"), author, p1, 1, plainOut);
    }
    if ([kind isEqualToString:@"call"]) {
        int32_t duration = [p1 intValue];
        BOOL video = ([p2 intValue] != 0);
        BOOL missed = ([p3 intValue] != 0);
        BOOL outgoing = ([p4 intValue] != 0);
        NSString *key;
        if (missed) key = video ? @"Notification.VideoCallMissed" : @"Notification.CallMissed";
        else if (outgoing) key = video ? @"Notification.VideoCallOutgoing" : @"Notification.CallOutgoing";
        else key = video ? @"Notification.VideoCallIncoming" : @"Notification.CallIncoming";
        NSMutableAttributedString *line = MGServiceLine(@"%@", MGLoc(key), @"", 0, plainOut);
        if (duration > 0) {
            NSString *dur = [NSString stringWithFormat:@" %d:%02d", (int)(duration / 60), (int)(duration % 60)];
            if (plainOut) [plainOut appendString:dur];
            if (line && [MGPlatform isAtLeastIOS:6 minor:0]) {
                [line appendAttributedString:[[[NSAttributedString alloc]
                    initWithString:dur
                        attributes:[NSDictionary dictionaryWithObjectsAndKeys:
                                    [MGPlatform systemFontOfSize:13.0f bold:NO], NSFontAttributeName,
                                    [[MGTheme current].secondaryTextColor colorWithAlphaComponent:0.94f], NSForegroundColorAttributeName, nil]] autorelease]];
            }
        }
        return line;
    }
    if ([kind isEqualToString:@"ttl"]) {
        int32_t period = [p1 intValue];
        if (period <= 0) {
            return MGServiceLine(MGLoc(@"Notification.AutoDeleteOff"), author, @"", 1, plainOut);
        }
        return MGServiceLine(MGLoc(@"Notification.AutoDeleteSet"), author, MGServiceDurationString(period), 1, plainOut);
    }
    if ([kind isEqualToString:@"theme"]) {
        return MGServiceLine(MGLoc(@"Notification.ThemeChanged"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"wallpaper"]) {
        return MGServiceLine(MGLoc(@"Notification.WallpaperChanged"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"group_call"]) {
        int32_t duration = [p1 intValue];
        return MGServiceLine(duration > 0 ? MGLoc(@"Notification.VoiceChatEnded") : MGLoc(@"Notification.VoiceChatStarted"),
                             author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"invite_call"]) {
        return MGServiceLine(MGLoc(@"Notification.VoiceChatInvite"), author, names, 3, plainOut);
    }
    if ([kind isEqualToString:@"call_scheduled"]) {
        return MGServiceLine(@"%@", MGLoc(@"Notification.VoiceChatScheduled"), @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"boost"]) {
        return MGServiceLine(MGLoc(@"Notification.BoostsApplied"), p1, @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"giveaway_launch"]) {
        return MGServiceLine(MGLoc(@"Notification.GiveawayLaunched"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"giveaway_results"]) {
        return MGServiceLine(MGLoc(@"Notification.GiveawayResults"), p1, @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"gift_premium"]) {
        return MGServiceLine(MGLoc(@"Notification.GiftPremium"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"gift_code"]) {
        return MGServiceLine(MGLoc(@"Notification.GiftCode"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"gift_stars"]) {
        return MGServiceLine(MGLoc(@"Notification.GiftStars"), author, p1, 1, plainOut);
    }
    if ([kind isEqualToString:@"gift_ton"]) {
        return MGServiceLine(MGLoc(@"Notification.GiftTon"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"topic_create"]) {
        return MGServiceLine(MGLoc(@"Notification.TopicCreated"), author, p1, 1, plainOut);
    }
    if ([kind isEqualToString:@"topic_edit"]) {
        if (p1.length == 0) return MGServiceLine(@"%@", MGLoc(@"Notification.TopicCreatedNoAuthor"), @"", 0, plainOut);
        return MGServiceLine(MGLoc(@"Notification.TopicEdited"), author, p1, 1, plainOut);
    }
    if ([kind isEqualToString:@"suggest_photo"]) {
        return MGServiceLine(MGLoc(@"Notification.ProfilePhotoSuggested"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"contact_signup"]) {
        return MGServiceLine(MGLoc(@"Notification.ContactJoined"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"secure_values"]) {
        return MGServiceLine(MGLoc(@"Notification.SecureValuesSent"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"bot_allowed"]) {
        if (p1.length > 0) return MGServiceLine(MGLoc(@"Notification.BotAllowedDomain"), author, p1, 3, plainOut);
        return MGServiceLine(MGLoc(@"Notification.BotAllowed"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"payment"]) {
        return MGServiceLine(@"%@", MGLoc(@"Notification.PaymentSent"), @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"paid_price"]) {
        return MGServiceLine(MGLoc(@"Notification.PaidMessagesPrice"), author, p1, 1, plainOut);
    }
    if ([kind isEqualToString:@"paid_refund"]) {
        return MGServiceLine(@"%@", MGLoc(@"Notification.PaidMessagesRefunded"), @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"stargift"]) {
        return MGServiceLine(MGLoc(@"Notification.StarGift"), author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"no_forwards"]) {
        return MGServiceLine([p1 intValue] != 0 ? MGLoc(@"Notification.NoForwardsOn") : MGLoc(@"Notification.NoForwardsOff"),
                             author, @"", 1, plainOut);
    }
    if ([kind isEqualToString:@"creator"]) {
        return MGServiceLine(@"%@", MGLoc(@"Notification.OwnerChanged"), @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"poll"]) {
        return MGServiceLine(@"%@", MGLoc(@"Notification.PollUpdated"), @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"todo"]) {
        return MGServiceLine(@"%@", MGLoc(@"Notification.TodoUpdated"), @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"bot_created"]) {
        return MGServiceLine(@"%@", MGLoc(@"Notification.BotCreated"), @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"community"]) {
        return MGServiceLine(@"%@", MGLoc(@"Notification.CommunityUpdated"), @"", 0, plainOut);
    }
    if ([kind isEqualToString:@"suggested_post"]) {
        return MGServiceLine(@"%@", MGLoc(@"Notification.SuggestedPostUpdated"), @"", 0, plainOut);
    }
    return MGServiceLine(@"%@", MGLoc(@"Notification.ServiceMessage"), @"", 0, plainOut);
}

@interface MGServiceMessageCell : UITableViewCell {
    UIImageView *_dateBg;
    UILabel *_dateLabel;
    UIImageView *_servicePillBg;
    UILabel *_serviceLabel;
}
+ (CGFloat)heightForMessage:(MGMessageItem *)msg width:(CGFloat)width isBroadcast:(BOOL)isBroadcast;
- (void)configureWithMessage:(MGMessageItem *)msg width:(CGFloat)width isBroadcast:(BOOL)isBroadcast;
@end

@implementation MGServiceMessageCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];

        _dateBg = [[UIImageView alloc] initWithFrame:CGRectZero];
        _dateBg.hidden = YES;
        [self.contentView addSubview:_dateBg];

        _dateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _dateLabel.textAlignment = NSTextAlignmentCenter;
        _dateLabel.font = MGMediumFontOfSize(13.0f);
        _dateLabel.textColor = [UIColor whiteColor];
        _dateLabel.backgroundColor = [UIColor clearColor];
        [_dateBg addSubview:_dateLabel];

        _servicePillBg = [[UIImageView alloc] initWithFrame:CGRectZero];
        _servicePillBg.userInteractionEnabled = NO;
        [self.contentView addSubview:_servicePillBg];

        _serviceLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _serviceLabel.numberOfLines = 0;
        _serviceLabel.textAlignment = NSTextAlignmentCenter;
        _serviceLabel.lineBreakMode = NSLineBreakByWordWrapping;
        _serviceLabel.backgroundColor = [UIColor clearColor];
        _serviceLabel.userInteractionEnabled = NO;
        [self.contentView addSubview:_serviceLabel];
    }
    return self;
}

- (void)dealloc {
    [_dateBg release];
    [_dateLabel release];
    [_servicePillBg release];
    [_serviceLabel release];
    [super dealloc];
}

+ (CGFloat)heightForMessage:(MGMessageItem *)msg width:(CGFloat)width isBroadcast:(BOOL)isBroadcast {
    NSMutableString *plain = [NSMutableString string];
    MGServiceTextForMessage(msg, isBroadcast, plain);
    CGFloat maxW = MAX(60.0f, width - 52.0f);
    UIFont *font = [MGPlatform systemFontOfSize:13.0f bold:NO];
    CGSize sz = [plain sizeWithFont:font constrainedToSize:CGSizeMake(maxW, 2000.0f) lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat h = ceilf(sz.height) + 16.0f;
    if (msg.showDateHeader) h += 34.0f;
    return MAX(h, 32.0f);
}

- (void)configureWithMessage:(MGMessageItem *)msg width:(CGFloat)width isBroadcast:(BOOL)isBroadcast {
    MGTheme *th = [MGTheme current];
    NSMutableString *plain = [NSMutableString string];
    NSAttributedString *text = MGServiceTextForMessage(msg, isBroadcast, plain);
    CGFloat dateOffset = msg.showDateHeader ? 34.0f : 0.0f;

    if (msg.showDateHeader && msg.dateHeaderText.length > 0) {
        _dateBg.hidden = NO;
        _dateBg.image = [MGBubbleCache pillBadgeImageWithColor:[UIColor colorWithWhite:0.0f alpha:(th.isDark ? 0.26f : 0.22f)] height:22.0f];
        _dateLabel.font = MGMediumFontOfSize(13.0f);
        _dateLabel.text = msg.dateHeaderText;
        CGSize dsz = [_dateLabel.text sizeWithFont:_dateLabel.font];
        CGFloat dw = ceilf(dsz.width) + 16.0f;
        _dateBg.frame = CGRectMake(floorf((width - dw) * 0.5f), 6.0f, dw, 22.0f);
        _dateLabel.frame = _dateBg.bounds;
    } else {
        _dateBg.hidden = YES;
    }

    CGFloat maxW = MAX(60.0f, width - 52.0f);
    UIFont *font = [MGPlatform systemFontOfSize:13.0f bold:NO];
    CGSize sz = [plain sizeWithFont:font constrainedToSize:CGSizeMake(maxW, 2000.0f) lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat textW = ceilf(sz.width);
    CGFloat textH = ceilf(sz.height);
    CGFloat pillW = MIN(width - 32.0f, textW + 20.0f);
    CGFloat pillH = textH + 8.0f;
    CGFloat pillX = floorf((width - pillW) * 0.5f);
    CGFloat pillY = dateOffset + 4.0f;

    _servicePillBg.image = [MGBubbleCache pillBadgeImageWithColor:[UIColor colorWithWhite:0.0f alpha:(th.isDark ? 0.26f : 0.22f)] height:22.0f];
    _servicePillBg.frame = CGRectMake(pillX, pillY, pillW, pillH);

    if (text && [_serviceLabel respondsToSelector:@selector(setAttributedText:)]) {
        _serviceLabel.attributedText = text;
    } else {
        _serviceLabel.font = font;
        _serviceLabel.textColor = [UIColor whiteColor];
        _serviceLabel.text = plain;
    }
    _serviceLabel.shadowColor = [UIColor colorWithWhite:0.0f alpha:(th.isDark ? 0.45f : 0.30f)];
    _serviceLabel.shadowOffset = CGSizeMake(0.0f, 0.5f);
    _serviceLabel.frame = CGRectMake(pillX + 10.0f, pillY + 4.0f, pillW - 20.0f, textH);
}

@end

@interface MGChatViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UINavigationControllerDelegate, UIImagePickerControllerDelegate, MGMessageBubbleCellDelegate, UIActionSheetDelegate, UIDocumentInteractionControllerDelegate, UIDocumentPickerDelegate, UIGestureRecognizerDelegate, AVAudioPlayerDelegate> {
    MGDialogItem *_dialog;
    NSArray *_messages;
    BOOL _isSavedMessages;
    BOOL _isGroupChat;
    BOOL _isBroadcastChannel;
    BOOL _isReadOnly;
    BOOL _isMember;

    UIImageView *_wallpaperView;
    UITableView *_tableView;
    UIView *_dateHeaderView;
    UIImageView *_datePillBg;
    UILabel *_datePillLabel;

    /* Telegram 13.5 Triple-Capsule Glass Top Bar */
    MGLiquidGlassView *_backPill;
    UIButton *_backButton;
    MGLiquidGlassView *_titlePill;
    UIButton *_headerTap;
    UILabel *_titleLabel;
    UIImageView *_titleVerifiedBg;
    UIImageView *_titleVerifiedFg;
    UIImageView *_titleMuteIcon;
    CAGradientLayer *_titleFadeMask;
    UILabel *_statusLabel;
    MGLiquidGlassView *_avatarPill;
    MGAvatarView *_avatarView;

    /* Telegram 13.5 Scroll-To-Bottom Pill */
    MGLiquidGlassView *_scrollDownPill;
    UIButton *_scrollDownButton;
    UIImageView *_scrollDownBadgeBg;
    UILabel *_scrollDownBadge;
    BOOL _isAtBottom;
    BOOL _scrollDownVisible;
    BOOL _suppressScrollTracking;
    BOOL _didInitialScroll;
    NSInteger _unreadWhileScrolledUp;
    int32_t _lastMarkedReadId;
    CADisplayLink *_smoothScrollLink;
    CFTimeInterval _smoothScrollStart;
    CFTimeInterval _smoothScrollDuration;
    CGFloat _smoothScrollFromY;
    CGFloat _smoothScrollToY;

    /* Telegram 13.5 Floating Composer */
    MGLiquidGlassView *_attachPill;
    UIButton *_attachButton;
    MGLiquidGlassView *_composerGlass;
    UITextField *_inputField;
    UIButton *_emojiButton;
    UIButton *_sendButton;
    CGFloat _keyboardHeight;
    BOOL _animateLastOutgoing;
    BOOL _showingSend;
    BOOL _roundVideoMode;

    /* Broadcast channel read-only bar */
    MGLiquidGlassView *_readOnlyBar;
    UIButton *_readOnlyButton;

    /* Fullscreen Photo Viewer */
    UIView *_photoOverlay;
    UIImageView *_photoOverlayImg;
    CGFloat _photoScale;
    CGFloat _photoRotation;
    CGPoint _photoPan;

    /* Attachment / Emoji / Files */
    MGEmojiPanelView *_emojiPanel;
    CGFloat _emojiPanelHeight;
    NSArray *_panelStickers;
    BOOL _pickerForVideo;
    BOOL _pickingRawFile;
    UIDocumentInteractionController *_docInteraction;
    BOOL _loadingOlder;
    BOOL _hasMoreHistory;
    BOOL _deferMessagesReload;
    BOOL _hasDeferredMessagesReload;
    BOOL _hasDeferredDialogUpdate;
    int64_t _deferredMessagesPeerId;
    NSMutableSet *_deferredMediaPhotoIds;
    NSMutableSet *_deferredMediaDocIds;
    NSMutableSet *_deferredStateDocIds;
    BOOL _preserveTopOnNextReload;
    BOOL _syncingInitial;
    int32_t _lastDatePillMsgId;
    int32_t _lastDatePillDayKey;
    BOOL _datePillVisible;
    CGFloat *_rowOrigins;
    NSUInteger _rowOriginsCount;
    BOOL _rowOriginsValid;
    CGFloat _rowOriginsWidth;
    CGFloat _rowOriginsHeaderH;
    CGFloat _lastTrackedScrollY;
    int32_t _targetMessageId;
    UIView *_olderHeaderView;
    UIImageView *_olderPillBg;
    UIActivityIndicatorView *_olderSpinner;
    UILabel *_olderLabel;
    UIImageView *_initialLoadingPill;
    UIActivityIndicatorView *_initialSpinner;
    UILabel *_initialLabel;

    /* Empty chat greeting card (sticker + text / Bot START) */
    UIView *_emptyGreetingCard;
    UILabel *_emptyTitleLabel;
    UILabel *_emptySubtitleLabel;
    UIButton *_emptyStickerButton;
    UIButton *_emptyStartButton;
    MGMessageItem *_greetingSticker;

    /* Bot reply keyboard markup */
    UIButton *_botToggleBtn;
    UIView *_botKeyboardPanel;
    UIScrollView *_botKeyboardScroll;
    CGFloat _botKeyboardHeight;
    MGMessageItem *_activeReplyKeyboardMsg;
    NSArray *_botReplyKeyboardBtns;

    /* Floating toast for bot callback answers / copy */
    UILabel *_toastLabel;

    /* Voice & circular video-note inline playback + delete action menu */
    AVAudioPlayer *_voicePlayer;
    int32_t _playingVoiceMsgId;
    int64_t _downloadingVoiceDocId;
    NSTimer *_voiceTimer;

    AVPlayer *_roundPlayer;
    AVPlayerLayer *_roundPlayerLayer;
    CAShapeLayer *_roundProgressRing;
    int32_t _playingRoundMsgId;
    NSTimer *_roundTimer;

    MGMessageItem *_actionMenuMsg;
    UIButton *_messageContextDismissButton;
    UIView *_messageContextBlurView;
    UIScrollView *_messageContextScroll;
    UIView *_messageContextPanel;
    UIView *_messageContextReactionBar;
    UIView *_messageContextTailLarge;
    UIView *_messageContextTailSmall;
    UIImageView *_messageContextSnapshotView;
    MGMessageBubbleCell *_messageContextSourceCell;
    NSArray *_messageContextActions;
    NSArray *_messageContextReactionEmojis;
    BOOL _messageContextReactionsExpanded;
    CGRect _messageContextBubbleFrame;
    BOOL _messageContextBubbleOutgoing;
    UIView *_forwardOverlay;
    NSArray *_forwardDialogs;
    MGMessageItem *_forwardMsg;
    NSMutableDictionary *_lastDisplayedReactions;
    NSMutableSet *_pendingAppearMsgIds;
    UIButton *_reactionPreviewOverlay;
    uint8_t _peerTypingKind;
    NSUInteger _peerTypingSeq;
    CFAbsoluteTime _lastTypingSentAt;

    /* Reply & edit composition state */
    MGMessageItem *_replyingToMsg;
    MGMessageItem *_editingMsg;
    NSString *_loadedDraft;
    MGLiquidGlassView *_replyGlass;
    UIView *_replyGlassBar;
    UILabel *_replyGlassAuthor;
    UILabel *_replyGlassText;
    UIButton *_replyGlassCancel;

    /* Pinned message bar */
    NSArray *_pinnedMessages;
    NSInteger _pinnedIndex;
    BOOL _pinnedBarDismissed;
    MGLiquidGlassView *_pinnedBar;
    UIView *_pinnedStripe;
    UIImageView *_pinnedThumb;
    UILabel *_pinnedTitleLabel;
    UILabel *_pinnedBodyLabel;
    UIButton *_pinnedTapBtn;
    UIButton *_pinnedCloseBtn;
    int32_t _pendingJumpTargetId;
    MGMusicMiniBar *_musicMiniBar;
}
- (void)attachRoundLayerToCell:(MGMessageBubbleCell *)cell msg:(MGMessageItem *)msg;
@end

@implementation MGChatViewController

- (id)initWithDialog:(MGDialogItem *)dialog {
    return [self initWithDialog:dialog targetMessageId:0];
}

- (MGDialogItem *)dialog {
    return _dialog;
}

- (id)initWithDialog:(MGDialogItem *)dialog targetMessageId:(int32_t)targetMsgId {
    self = [super init];
    if (self) {
        _dialog = [dialog retain];
        _targetMessageId = targetMsgId;
        _isAtBottom = YES;
        _isSavedMessages = (dialog.peerId == [[MGSession shared] selfUserId] && dialog.peerId != 0) ||
                           [dialog.title isEqualToString:@"Saved Messages"] ||
                           [dialog.title isEqualToString:@"Избранное"];
        _isGroupChat = [dialog isGroupChat];
        _isBroadcastChannel = [dialog isBroadcastChannel];
        _isMember = dialog.isMember;
        _isReadOnly = _isBroadcastChannel || (dialog.peerType == 3 && !dialog.isMember);
        _lastDisplayedReactions = [[NSMutableDictionary alloc] init];
        _pendingAppearMsgIds = [[NSMutableSet alloc] init];
    }
    return self;
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideDatePillAnimated) object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_dialog release];
    [_messages release];
    [_wallpaperView release];
    [_tableView release];
    [_dateHeaderView release];
    [_datePillBg release];
    [_datePillLabel release];
    [_backPill release];
    [_backButton release];
    [_titlePill release];
    [_headerTap release];
    [_titleLabel release];
    [_titleVerifiedBg release];
    [_titleVerifiedFg release];
    [_titleMuteIcon release];
    [_titleFadeMask release];
    [_statusLabel release];
    [_avatarPill release];
    [_avatarView release];
    [_scrollDownPill release];
    [_scrollDownButton release];
    [_scrollDownBadgeBg release];
    [_scrollDownBadge release];
    [_attachPill release];
    [_attachButton release];
    [_composerGlass release];
    [_inputField release];
    [_emojiButton release];
    [_sendButton release];
    [_readOnlyBar release];
    [_readOnlyButton release];
    [_photoOverlay release];
    [_photoOverlayImg release];
    [_emojiPanel release];
    [_panelStickers release];
    [_docInteraction release];
    [_olderHeaderView release];
    [_olderPillBg release];
    [_olderSpinner release];
    [_olderLabel release];
    [_initialLoadingPill release];
    [_initialSpinner release];
    [_initialLabel release];
    [_emptyGreetingCard release];
    [_emptyTitleLabel release];
    [_emptySubtitleLabel release];
    [_emptyStickerButton release];
    [_emptyStartButton release];
    [_greetingSticker release];
    [_botToggleBtn release];
    [_botKeyboardPanel release];
    [_botKeyboardScroll release];
    [_activeReplyKeyboardMsg release];
    [_botReplyKeyboardBtns release];
    [_toastLabel release];
    [_smoothScrollLink invalidate]; [_smoothScrollLink release]; _smoothScrollLink = nil;
    [_voiceTimer invalidate]; [_voiceTimer release];
    [_voicePlayer stop]; [_voicePlayer release];
    [_roundTimer invalidate]; [_roundTimer release];
    [_roundPlayer pause]; [_roundPlayer release];
    [_roundPlayerLayer removeFromSuperlayer]; [_roundPlayerLayer release];
    [_roundProgressRing removeFromSuperlayer]; [_roundProgressRing release];
    [_actionMenuMsg release];
    _messageContextSourceCell.contentView.alpha = 1.0f;
    [_messageContextDismissButton release];
    [_messageContextBlurView release];
    [_messageContextScroll release];
    [_messageContextPanel release];
    [_messageContextReactionBar release];
    [_messageContextTailLarge release];
    [_messageContextTailSmall release];
    [_messageContextSnapshotView release];
    [_messageContextSourceCell release];
    [_messageContextActions release];
    [_messageContextReactionEmojis release];
    [_forwardOverlay release];
    [_forwardDialogs release];
    [_forwardMsg release];
    [_lastDisplayedReactions release];
    [_pendingAppearMsgIds release];
    [_deferredMediaPhotoIds release];
    [_deferredMediaDocIds release];
    [_deferredStateDocIds release];
    if (_rowOrigins) { free(_rowOrigins); _rowOrigins = NULL; }
    _rowOriginsCount = 0;
    [_reactionPreviewOverlay release];
    [_replyingToMsg release];
    [_editingMsg release];
    [_loadedDraft release];
    [_replyGlass release];
    [_replyGlassBar release];
    [_replyGlassAuthor release];
    [_replyGlassText release];
    [_replyGlassCancel release];
    [_pinnedMessages release];
    [_pinnedBar release];
    [_pinnedStripe release];
    [_pinnedThumb release];
    [_pinnedTitleLabel release];
    [_pinnedBodyLabel release];
    [_pinnedTapBtn release];
    [_pinnedCloseBtn release];
    [_musicMiniBar release];
    [super dealloc];
}

- (NSString *)subtitleForDialog:(MGDialogItem *)d {
    if ([d isBroadcastChannel]) {
        if (d.participantsCount > 0) return [NSString stringWithFormat:MGLoc(@"Peer.SubscribersCount"), d.participantsCount];
        return MGLoc(@"Peer.Channel");
    }
    if ([d isGroupChat] || d.peerType == 3) {
        if (d.participantsCount > 0) return [NSString stringWithFormat:MGLoc(@"Peer.MembersCount"), d.participantsCount];
        return MGLoc(@"Peer.Group");
    }
    if (d.statusText.length) return d.statusText;
    return d.online ? MGLoc(@"Status.Online") : MGLoc(@"Status.Recently");
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideDatePillAnimated) object:nil];
    if (!_isReadOnly && !_editingMsg && _dialog) {
        NSString *draft = [_inputField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!draft) draft = @"";
        NSString *prev = _loadedDraft ? _loadedDraft : @"";
        if (![draft isEqualToString:prev]) {
            [_loadedDraft release];
            _loadedDraft = [draft copy];
            int32_t replyId = _replyingToMsg ? _replyingToMsg.msgId : 0;
            [[MGSession shared] saveDraft:draft forDialog:_dialog replyToMsgId:replyId completion:nil];
        }
    }
    [[MGSession shared] setMediaDecodeSuspended:NO];
    [self stopSmoothScroll];
    [self stopVoicePlayback];
    [self stopRoundPlayback];
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (NSUInteger)supportedInterfaceOrientations {
    return [MGPlatform isPad] ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskPortrait;
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)toInterfaceOrientation {
    if ([MGPlatform isPad]) return YES;
    return toInterfaceOrientation == UIInterfaceOrientationPortrait;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    MGChatEnableFullScreenLayout(self);
    MGTheme *th = [MGTheme current];

    _wallpaperView = [[UIImageView alloc] initWithFrame:self.view.bounds];
    _wallpaperView.opaque = YES;
    _wallpaperView.contentMode = UIViewContentModeScaleToFill;
    [self.view addSubview:_wallpaperView];

    _tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.backgroundColor = [UIColor clearColor];
    if ([_tableView respondsToSelector:@selector(setKeyboardDismissMode:)]) {
        [_tableView setValue:[NSNumber numberWithInteger:1] forKey:@"keyboardDismissMode"]; /* UIScrollViewKeyboardDismissModeOnDrag */
    }
    [MGPlatform disableAutomaticInsetsForScrollView:_tableView inViewController:self];
    [self.view addSubview:_tableView];

    _dateHeaderView = [[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, self.view.bounds.size.width, 36.0f)];
    _dateHeaderView.backgroundColor = [UIColor clearColor];
    _dateHeaderView.userInteractionEnabled = NO;
    _dateHeaderView.alpha = 0.0f;
    _dateHeaderView.hidden = YES;

    _datePillBg = [[UIImageView alloc] initWithFrame:CGRectZero];
    [_dateHeaderView addSubview:_datePillBg];

    _datePillLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _datePillLabel.text = MGLoc(@"Chat.Today");
    _datePillLabel.textAlignment = NSTextAlignmentCenter;
    _datePillLabel.font = MGMediumFontOfSize(13.0f);
    _datePillLabel.backgroundColor = [UIColor clearColor];
    [_datePillBg addSubview:_datePillLabel];

    _tableView.tableHeaderView = nil;
    [self.view addSubview:_dateHeaderView];

    _olderHeaderView = [[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, self.view.bounds.size.width, 38.0f)];
    _olderHeaderView.backgroundColor = [UIColor clearColor];

    _olderPillBg = [[UIImageView alloc] initWithFrame:CGRectZero];
    [_olderHeaderView addSubview:_olderPillBg];

    _olderSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _olderSpinner.hidesWhenStopped = YES;
    _olderSpinner.transform = CGAffineTransformMakeScale(0.75f, 0.75f);
    [_olderPillBg addSubview:_olderSpinner];

    _olderLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _olderLabel.text = MGLoc(@"Chat.LoadingOlder");
    _olderLabel.font = [MGPlatform systemFontOfSize:12.0f semibold:YES];
    _olderLabel.textColor = [UIColor whiteColor];
    _olderLabel.backgroundColor = [UIColor clearColor];
    [_olderPillBg addSubview:_olderLabel];

    _initialLoadingPill = [[UIImageView alloc] initWithFrame:CGRectZero];
    _initialLoadingPill.hidden = YES;
    [self.view addSubview:_initialLoadingPill];

    _initialSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _initialSpinner.hidesWhenStopped = YES;
    _initialSpinner.transform = CGAffineTransformMakeScale(0.80f, 0.80f);
    [_initialLoadingPill addSubview:_initialSpinner];

    _initialLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _initialLabel.text = MGLoc(@"Chat.LoadingOlder");
    _initialLabel.font = [MGPlatform systemFontOfSize:13.0f semibold:YES];
    _initialLabel.textColor = [UIColor whiteColor];
    _initialLabel.backgroundColor = [UIColor clearColor];
    [_initialLoadingPill addSubview:_initialLabel];

    /* 1. Back Capsule */
    _backPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _backPill.pillShape = YES;
    [self.view addSubview:_backPill];

    _backButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _backButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _backButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _backButton.imageView.contentMode = UIViewContentModeCenter;
    [MGIconCatalog applyIcon:MGIconBack size:20.0f color:th.accentColor toButton:_backButton];
    [_backButton addTarget:self action:@selector(onBack) forControlEvents:UIControlEventTouchUpInside];
    [_backPill.contentView addSubview:_backButton];
    [MGAnimation attachPressBounceToButton:_backButton targetView:_backPill];

    /* 2. Centered Title Capsule */
    _titlePill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _titlePill.pillShape = YES;
    [self.view addSubview:_titlePill];

    _headerTap = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_headerTap addTarget:self action:@selector(onOpenProfile) forControlEvents:UIControlEventTouchUpInside];
    [_titlePill.contentView addSubview:_headerTap];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.text = _isSavedMessages ? MGLoc(@"Settings.SavedMessages") : _dialog.title;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.font = [MGPlatform systemFontOfSize:17.0f semibold:YES];
    _titleLabel.backgroundColor = [UIColor clearColor];
    _titleLabel.lineBreakMode = NSLineBreakByClipping;
    _titleLabel.adjustsFontSizeToFitWidth = NO;
    [_headerTap addSubview:_titleLabel];

    _titleMuteIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
    _titleMuteIcon.contentMode = UIViewContentModeScaleAspectFit;
    _titleMuteIcon.userInteractionEnabled = NO;
    _titleMuteIcon.hidden = !_dialog.muted;
    [_headerTap addSubview:_titleMuteIcon];

    _titleVerifiedBg = [[UIImageView alloc] initWithFrame:CGRectZero];
    _titleVerifiedBg.userInteractionEnabled = NO;
    _titleVerifiedBg.hidden = YES;
    [_headerTap addSubview:_titleVerifiedBg];

    _titleVerifiedFg = [[UIImageView alloc] initWithFrame:CGRectZero];
    _titleVerifiedFg.userInteractionEnabled = NO;
    _titleVerifiedFg.hidden = YES;
    [_headerTap addSubview:_titleVerifiedFg];

    _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    NSString *st = [self subtitleForDialog:_dialog];
    _statusLabel.text = _isSavedMessages ? @"" : st;
    _statusLabel.hidden = _isSavedMessages;
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _statusLabel.font = [MGPlatform systemFontOfSize:12.0f bold:NO];
    _statusLabel.backgroundColor = [UIColor clearColor];
    [_headerTap addSubview:_statusLabel];

    /* 3. Avatar Circle Capsule */
    _avatarPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _avatarPill.pillShape = YES;
    [self.view addSubview:_avatarPill];

    _avatarView = [[MGAvatarView alloc] initWithFrame:CGRectZero];
    [_avatarView configureWithPeerId:_dialog.peerId title:_dialog.title online:_dialog.online hasStory:NO];
    _avatarView.userInteractionEnabled = NO;
    _avatarView.layer.masksToBounds = YES;
    [_avatarPill.contentView addSubview:_avatarView];

    UIButton *avBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    avBtn.tag = 99;
    [avBtn addTarget:self action:@selector(onOpenProfile) forControlEvents:UIControlEventTouchUpInside];
    [_avatarPill.contentView addSubview:avBtn];
    [MGAnimation attachPressBounceToButton:avBtn targetView:_avatarPill];

    /* Floating Pinned Message Bar */
    _pinnedBar = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _pinnedBar.pillShape = NO;
    _pinnedBar.cornerRadius = 18.0f;
    _pinnedBar.backgroundColor = [UIColor clearColor];
    _pinnedBar.hidden = YES;
    [self.view addSubview:_pinnedBar];

    _pinnedStripe = [[UIView alloc] initWithFrame:CGRectZero];
    _pinnedStripe.layer.cornerRadius = 1.25f;
    _pinnedStripe.layer.masksToBounds = YES;
    [_pinnedBar.contentView addSubview:_pinnedStripe];

    _pinnedThumb = [[UIImageView alloc] initWithFrame:CGRectZero];
    _pinnedThumb.contentMode = UIViewContentModeScaleAspectFill;
    _pinnedThumb.layer.cornerRadius = 4.0f;
    _pinnedThumb.layer.masksToBounds = YES;
    _pinnedThumb.hidden = YES;
    [_pinnedBar.contentView addSubview:_pinnedThumb];

    _pinnedTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _pinnedTitleLabel.font = [MGPlatform systemFontOfSize:15.0f semibold:YES];
    _pinnedTitleLabel.backgroundColor = [UIColor clearColor];
    [_pinnedBar.contentView addSubview:_pinnedTitleLabel];

    _pinnedBodyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _pinnedBodyLabel.font = [MGPlatform systemFontOfSize:14.5f bold:NO];
    _pinnedBodyLabel.backgroundColor = [UIColor clearColor];
    _pinnedBodyLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_pinnedBar.contentView addSubview:_pinnedBodyLabel];

    _pinnedTapBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_pinnedTapBtn addTarget:self action:@selector(onPinnedBarTap) forControlEvents:UIControlEventTouchUpInside];
    [_pinnedBar.contentView addSubview:_pinnedTapBtn];

    _pinnedCloseBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _pinnedCloseBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _pinnedCloseBtn.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _pinnedCloseBtn.imageView.contentMode = UIViewContentModeCenter;
    [MGIconCatalog applyIcon:MGIconClose size:14.0f color:th.secondaryTextColor toButton:_pinnedCloseBtn];
    [_pinnedCloseBtn addTarget:self action:@selector(onPinnedCloseTap) forControlEvents:UIControlEventTouchUpInside];
    [_pinnedBar.contentView addSubview:_pinnedCloseBtn];
    [MGAnimation attachPressBounceToButton:_pinnedCloseBtn targetView:_pinnedCloseBtn];

    _musicMiniBar = [[MGMusicMiniBar alloc] initWithFrame:CGRectZero];
    _musicMiniBar.hidden = ![[MGMusicPlayer shared] isActive];
    [self.view addSubview:_musicMiniBar];

    /* Scroll-to-Bottom Floating Button */
    _scrollDownPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _scrollDownPill.pillShape = YES;
    _scrollDownPill.alpha = 0.0f;
    _scrollDownPill.hidden = YES;
    [self.view addSubview:_scrollDownPill];

    _scrollDownButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _scrollDownButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _scrollDownButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _scrollDownButton.imageView.contentMode = UIViewContentModeCenter;
    [MGIconCatalog applyIcon:MGIconDownArrow size:20.0f color:th.primaryTextColor toButton:_scrollDownButton];
    [_scrollDownButton addTarget:self action:@selector(onScrollToBottomTap) forControlEvents:UIControlEventTouchUpInside];
    [_scrollDownPill.contentView addSubview:_scrollDownButton];
    [MGAnimation attachPressBounceToButton:_scrollDownButton targetView:_scrollDownPill];

    _scrollDownBadgeBg = [[UIImageView alloc] initWithFrame:CGRectZero];
    _scrollDownBadgeBg.image = [MGBubbleCache pillBadgeImageWithColor:th.accentColor height:20.0f];
    _scrollDownBadgeBg.contentMode = UIViewContentModeScaleToFill;
    _scrollDownBadgeBg.hidden = YES;
    _scrollDownBadgeBg.userInteractionEnabled = NO;
    [self.view addSubview:_scrollDownBadgeBg];

    _scrollDownBadge = [[UILabel alloc] initWithFrame:CGRectZero];
    _scrollDownBadge.backgroundColor = [UIColor clearColor];
    _scrollDownBadge.textColor = [UIColor whiteColor];
    _scrollDownBadge.font = MGMonospacedFontOfSize(12.5f);
    _scrollDownBadge.textAlignment = NSTextAlignmentCenter;
    [_scrollDownBadgeBg addSubview:_scrollDownBadge];

    /* Floating Composer */
    _attachPill = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _attachPill.pillShape = YES;
    [self.view addSubview:_attachPill];

    _attachButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _attachButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _attachButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _attachButton.imageView.contentMode = UIViewContentModeCenter;
    [MGIconCatalog applyIcon:MGIconAttach size:20.0f color:th.secondaryTextColor toButton:_attachButton];
    [_attachButton addTarget:self action:@selector(onAttachTap) forControlEvents:UIControlEventTouchUpInside];
    [_attachPill.contentView addSubview:_attachButton];
    [MGAnimation attachPressBounceToButton:_attachButton targetView:_attachPill];

    _composerGlass = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _composerGlass.pillShape = YES;
    [self.view addSubview:_composerGlass];

    _inputField = [[UITextField alloc] initWithFrame:CGRectZero];
    _inputField.placeholder = MGLoc(@"Chat.MessagePlaceholder");
    _inputField.font = [MGPlatform systemFontOfSize:16.0f bold:NO];
    _inputField.backgroundColor = [UIColor clearColor];
    _inputField.borderStyle = UITextBorderStyleNone;
    _inputField.clearButtonMode = UITextFieldViewModeNever;
    _inputField.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _inputField.returnKeyType = UIReturnKeySend;
    _inputField.delegate = self;
    [_inputField addTarget:self action:@selector(onTextChanged) forControlEvents:UIControlEventEditingChanged];
    [_composerGlass.contentView addSubview:_inputField];

    _botToggleBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _botToggleBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _botToggleBtn.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _botToggleBtn.imageView.contentMode = UIViewContentModeCenter;
    [MGIconCatalog applyIcon:MGIconKeyboard size:20.0f color:th.secondaryTextColor toButton:_botToggleBtn];
    _botToggleBtn.hidden = YES;
    [_botToggleBtn addTarget:self action:@selector(onBotKeyboardToggleTap) forControlEvents:UIControlEventTouchUpInside];
    [_composerGlass.contentView addSubview:_botToggleBtn];
    [MGAnimation attachPressBounceToButton:_botToggleBtn targetView:_botToggleBtn];

    _emojiButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _emojiButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _emojiButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _emojiButton.imageView.contentMode = UIViewContentModeCenter;
    [MGIconCatalog applyIcon:MGIconEmoji size:20.0f color:th.secondaryTextColor toButton:_emojiButton];
    [_emojiButton addTarget:self action:@selector(onEmojiTap) forControlEvents:UIControlEventTouchUpInside];
    [_composerGlass.contentView addSubview:_emojiButton];
    [MGAnimation attachPressBounceToButton:_emojiButton targetView:_emojiButton];

    _sendButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _sendButton.layer.cornerRadius = 17.0f;
    _sendButton.layer.masksToBounds = YES;
    _sendButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _sendButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _sendButton.imageView.contentMode = UIViewContentModeCenter;
    [_sendButton addTarget:self action:@selector(onSendTap) forControlEvents:UIControlEventTouchUpInside];
    UILongPressGestureRecognizer *sendLp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onSendLongPress:)];
    sendLp.minimumPressDuration = 0.35;
    [_sendButton addGestureRecognizer:sendLp];
    [sendLp release];
    [_composerGlass.contentView addSubview:_sendButton];
    [MGAnimation attachPressBounceToButton:_sendButton targetView:_sendButton];

    /* Reply preview bar above composer */
    _replyGlass = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
    _replyGlass.pillShape = NO;
    _replyGlass.cornerRadius = 18.0f;
    _replyGlass.backgroundColor = [UIColor clearColor];
    _replyGlass.hidden = YES;
    _replyGlass.alpha = 0.0f;
    [self.view addSubview:_replyGlass];

    _replyGlassBar = [[UIView alloc] initWithFrame:CGRectZero];
    _replyGlassBar.backgroundColor = th.accentColor;
    _replyGlassBar.layer.cornerRadius = 1.25f;
    _replyGlassBar.layer.masksToBounds = YES;
    [_replyGlass.contentView addSubview:_replyGlassBar];

    _replyGlassAuthor = [[UILabel alloc] initWithFrame:CGRectZero];
    _replyGlassAuthor.backgroundColor = [UIColor clearColor];
    _replyGlassAuthor.font = [MGPlatform systemFontOfSize:13.5f semibold:YES];
    _replyGlassAuthor.textColor = th.accentColor;
    [_replyGlass.contentView addSubview:_replyGlassAuthor];

    _replyGlassText = [[UILabel alloc] initWithFrame:CGRectZero];
    _replyGlassText.backgroundColor = [UIColor clearColor];
    _replyGlassText.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
    _replyGlassText.textColor = th.primaryTextColor;
    _replyGlassText.lineBreakMode = NSLineBreakByTruncatingTail;
    [_replyGlass.contentView addSubview:_replyGlassText];

    _replyGlassCancel = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _replyGlassCancel.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    _replyGlassCancel.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    _replyGlassCancel.imageView.contentMode = UIViewContentModeCenter;
    [MGIconCatalog applyIcon:MGIconClose size:14.0f color:th.secondaryTextColor toButton:_replyGlassCancel];
    [_replyGlassCancel addTarget:self action:@selector(onCancelReplyTap) forControlEvents:UIControlEventTouchUpInside];
    [_replyGlass.contentView addSubview:_replyGlassCancel];
    [MGAnimation attachPressBounceToButton:_replyGlassCancel targetView:_replyGlassCancel];

    if (_isReadOnly) {
        _attachPill.hidden = YES;
        _composerGlass.hidden = YES;

        _readOnlyBar = [[MGLiquidGlassView alloc] initWithFrame:CGRectZero];
        _readOnlyBar.pillShape = YES;
        [self.view addSubview:_readOnlyBar];

        _readOnlyButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
        _readOnlyButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
        _readOnlyButton.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
        _readOnlyButton.imageView.contentMode = UIViewContentModeCenter;
        _readOnlyButton.titleLabel.font = MGMediumFontOfSize(16.0f);
        [_readOnlyButton addTarget:self action:@selector(onReadOnlyMuteTap) forControlEvents:UIControlEventTouchUpInside];
        [_readOnlyBar.contentView addSubview:_readOnlyButton];
        [MGAnimation attachPressBounceToButton:_readOnlyButton targetView:_readOnlyButton];
        [self updateReadOnlyBar];
    }

    /* Empty chat greeting card */
    _emptyGreetingCard = [[UIView alloc] initWithFrame:CGRectZero];
    _emptyGreetingCard.layer.cornerRadius = 18.0f;
    _emptyGreetingCard.layer.masksToBounds = YES;
    _emptyGreetingCard.hidden = YES;
    [self.view insertSubview:_emptyGreetingCard aboveSubview:_tableView];

    _emptyTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _emptyTitleLabel.text = MGLoc(@"Chat.EmptyTitle");
    _emptyTitleLabel.font = [MGPlatform systemFontOfSize:15.0f semibold:YES];
    _emptyTitleLabel.textColor = [UIColor whiteColor];
    _emptyTitleLabel.textAlignment = NSTextAlignmentCenter;
    _emptyTitleLabel.numberOfLines = 0;
    _emptyTitleLabel.backgroundColor = [UIColor clearColor];
    [_emptyGreetingCard addSubview:_emptyTitleLabel];

    _emptySubtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _emptySubtitleLabel.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
    _emptySubtitleLabel.textColor = [UIColor colorWithWhite:1.0f alpha:0.92f];
    _emptySubtitleLabel.textAlignment = NSTextAlignmentCenter;
    _emptySubtitleLabel.numberOfLines = 0;
    _emptySubtitleLabel.backgroundColor = [UIColor clearColor];
    [_emptyGreetingCard addSubview:_emptySubtitleLabel];

    _emptyStickerButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _emptyStickerButton.titleLabel.font = [MGPlatform systemFontOfSize:64.0f bold:NO];
    [_emptyStickerButton setTitle:@"👋" forState:UIControlStateNormal];
    _emptyStickerButton.imageView.contentMode = UIViewContentModeScaleAspectFit;
    [_emptyStickerButton addTarget:self action:@selector(onEmptyStickerTap) forControlEvents:UIControlEventTouchUpInside];
    [_emptyGreetingCard addSubview:_emptyStickerButton];

    _emptyStartButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _emptyStartButton.layer.cornerRadius = 19.0f;
    _emptyStartButton.layer.masksToBounds = YES;
    _emptyStartButton.titleLabel.font = [MGPlatform systemFontOfSize:14.5f semibold:YES];
    [_emptyStartButton setTitle:MGLoc(@"Chat.BotStart") forState:UIControlStateNormal];
    [_emptyStartButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_emptyStartButton addTarget:self action:@selector(onEmptyStartBotTap) forControlEvents:UIControlEventTouchUpInside];
    [_emptyGreetingCard addSubview:_emptyStartButton];

    _toastLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _toastLabel.font = [MGPlatform systemFontOfSize:13.5f semibold:YES];
    _toastLabel.textColor = [UIColor whiteColor];
    _toastLabel.backgroundColor = [UIColor colorWithWhite:0.08f alpha:0.86f];
    _toastLabel.textAlignment = NSTextAlignmentCenter;
    _toastLabel.numberOfLines = 2;
    _toastLabel.layer.cornerRadius = 16.0f;
    _toastLabel.layer.masksToBounds = YES;
    _toastLabel.alpha = 0.0f;
    _toastLabel.hidden = YES;
    [self.view addSubview:_toastLabel];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onMessagesUpdated:) name:MGSessionMessagesDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onDialogsUpdated) name:MGSessionDialogsDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onTypingNotification:) name:MGSessionTypingNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onPhotoDownloaded:) name:MGSessionPhotoDidDownloadNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onMediaDownloaded:) name:MGSessionDocumentDidDownloadNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onMediaProgress:) name:MGSessionDocumentProgressNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onKeyboardFrame:) name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onKeyboardFrame:) name:UIKeyboardWillHideNotification object:nil];
    if (&UIKeyboardWillChangeFrameNotification != NULL) {
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onKeyboardFrame:) name:UIKeyboardWillChangeFrameNotification object:nil];
    }
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applyTheme) name:MGThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onMusicPlayerChanged) name:MGMusicPlayerDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onReactionsLoaded) name:MGSessionReactionsDidLoadNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onCustomEmojiLoaded:) name:MGSessionCustomEmojiDidLoadNotification object:nil];
    [[MGSession shared] preloadReactionsTgs];

    [self applyTheme];
    if (!_isReadOnly) {
        NSString *draft = [[MGSession shared] draftForDialog:_dialog];
        if (draft.length > 0) {
            _inputField.text = draft;
            [_loadedDraft release];
            _loadedDraft = [draft copy];
        }
    }
    [self updateSendButton];
    [self reloadMessagesScrollToBottom:YES];
    _hasMoreHistory = YES;
    [self markLatestRead];
    _syncingInitial = YES;
    [self updateInitialLoadingState];
    [[MGSession shared] syncHistoryForDialog:_dialog completion:^(NSString *error) {
        (void)error;
        _syncingInitial = NO;
        [self updateInitialLoadingState];
        [self refreshPinnedMessages];
    }];
    [self refreshPinnedMessages];
}

- (void)updateGreetingStickerImage {
    if (!_greetingSticker) return;
    UIImage *img = [[MGSession shared] cachedThumbImageForMessage:_greetingSticker size:CGSizeMake(114.0f, 114.0f) hasCaption:NO];
    if (img) {
        [_emptyStickerButton setTitle:nil forState:UIControlStateNormal];
        [_emptyStickerButton setImage:img forState:UIControlStateNormal];
    } else if (_greetingSticker.docStickerAlt.length) {
        [_emptyStickerButton setImage:nil forState:UIControlStateNormal];
        [_emptyStickerButton setTitle:_greetingSticker.docStickerAlt forState:UIControlStateNormal];
    }
}

- (void)updateInitialLoadingState {
    BOOL showLoading = (_syncingInitial && _messages.count == 0);
    _initialLoadingPill.hidden = !showLoading;
    if (showLoading) {
        [_initialSpinner startAnimating];
    } else {
        [_initialSpinner stopAnimating];
    }

    BOOL showEmpty = (!_syncingInitial && _messages.count == 0);
    _emptyGreetingCard.hidden = !showEmpty;
    if (showEmpty) {
        BOOL isBot = [_dialog.statusText isEqualToString:@"bot"];
        _emptyTitleLabel.text = MGLoc(@"Chat.EmptyTitle");
        _emptySubtitleLabel.text = isBot ? MGLoc(@"Chat.EmptyBotGreeting") : MGLoc(@"Chat.EmptyGreeting");
        _emptyStickerButton.hidden = isBot;
        _emptyStartButton.hidden = !isBot;
        if (!isBot && !_greetingSticker) {
            [[MGSession shared] loadGreetingStickerWithCompletion:^(MGMessageItem *sticker) {
                if (sticker) {
                    [_greetingSticker release];
                    _greetingSticker = [sticker retain];
                    [self updateGreetingStickerImage];
                }
            }];
        } else if (!isBot) {
            [self updateGreetingStickerImage];
        }
    }
    [self.view setNeedsLayout];
}

- (void)onEmptyStickerTap {
    if (_isReadOnly) return;
    [MGPlatform triggerImpactHaptic];
    _animateLastOutgoing = YES;
    _isAtBottom = YES;
    if (_greetingSticker && _greetingSticker.docId != 0) {
        [[MGSession shared] sendExistingDocument:_greetingSticker caption:@"" toDialog:_dialog completion:nil];
    } else {
        [[MGSession shared] sendMessage:@"👋" toDialog:_dialog replyTo:0 completion:nil];
    }
}

- (void)onEmptyStartBotTap {
    [MGPlatform triggerImpactHaptic];
    _emptyStartButton.enabled = NO;
    _emptyStartButton.alpha = 0.65f;
    [[MGSession shared] startBotForDialog:_dialog startParam:@"" completion:^(NSString *error) {
        _emptyStartButton.enabled = YES;
        _emptyStartButton.alpha = 1.0f;
        if (error.length) {
            [[MGSession shared] sendMessage:@"/start" toDialog:_dialog replyTo:0 completion:nil];
        }
    }];
}

- (void)showToastMessage:(NSString *)text {
    if (!text.length) return;
    _toastLabel.text = text;
    CGRect b = self.view.bounds;
    CGSize sz = [text sizeWithFont:_toastLabel.font
                 constrainedToSize:CGSizeMake(MAX(160.0f, b.size.width - 64.0f), 60.0f)
                     lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat w = MIN(b.size.width - 40.0f, MAX(120.0f, ceilf(sz.width) + 28.0f));
    CGFloat h = MAX(32.0f, ceilf(sz.height) + 14.0f);
    _toastLabel.frame = CGRectMake((b.size.width - w) * 0.5f, [MGPlatform safeAreaInsetsForView:self.view].top + 52.0f, w, h);
    _toastLabel.hidden = NO;
    _toastLabel.alpha = 0.0f;
    [UIView animateWithDuration:0.18 animations:^{
        _toastLabel.alpha = 1.0f;
    } completion:^(BOOL finished) {
        (void)finished;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.25 animations:^{
                _toastLabel.alpha = 0.0f;
            } completion:^(BOOL fin2) {
                (void)fin2;
                if (_toastLabel.alpha < 0.05f) _toastLabel.hidden = YES;
            }];
        });
    }];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return [MGTheme current].isDark ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault;
}

- (void)applyTheme {
    MGTheme *th = [MGTheme current];
    _wallpaperView.image = [MGBubbleCache currentWallpaperImageForSize:self.view.bounds.size];
    [_backPill applyTheme];
    [_titlePill applyTheme];
    [_avatarPill applyTheme];
    [_scrollDownPill applyTheme];
    [_attachPill applyTheme];
    [_composerGlass applyTheme];
    [_replyGlass applyTheme];
    [_pinnedBar applyTheme];
    _pinnedStripe.backgroundColor = th.accentColor;
    _pinnedTitleLabel.textColor = th.accentColor;
    _pinnedBodyLabel.textColor = th.secondaryTextColor;
    [MGIconCatalog applyIcon:MGIconClose size:14.0f color:th.secondaryTextColor toButton:_pinnedCloseBtn];
    _replyGlassBar.backgroundColor = th.accentColor;
    _replyGlassAuthor.textColor = th.accentColor;
    _replyGlassText.textColor = th.primaryTextColor;
    [MGIconCatalog applyIcon:MGIconClose size:14.0f color:th.secondaryTextColor toButton:_replyGlassCancel];
    if ([self respondsToSelector:@selector(setNeedsStatusBarAppearanceUpdate)]) {
        [self performSelector:@selector(setNeedsStatusBarAppearanceUpdate)];
    }
    _titleLabel.textColor = th.primaryTextColor;
    [MGIconCatalog applyIcon:MGIconMuted size:13.0f color:th.secondaryTextColor toImageView:_titleMuteIcon];
    [MGIconCatalog applyIcon:MGIconVerifiedBg size:15.0f color:th.accentColor toImageView:_titleVerifiedBg];
    [MGIconCatalog applyIcon:MGIconVerifiedFg size:15.0f color:[UIColor whiteColor] toImageView:_titleVerifiedFg];
    _statusLabel.textColor = _dialog.online ? th.accentColor : [UIColor colorWithWhite:(th.isDark ? 1.0f : 0.0f) alpha:0.50f];
    _inputField.textColor = th.primaryTextColor;
    if ([MGPlatform isAtLeastIOS:6 minor:0] && [_inputField respondsToSelector:@selector(setAttributedPlaceholder:)]) {
        NSDictionary *phAttrs = [NSDictionary dictionaryWithObjectsAndKeys:
                                 _inputField.font, NSFontAttributeName,
                                 [UIColor colorWithWhite:(th.isDark ? 1.0f : 0.0f) alpha:0.40f], NSForegroundColorAttributeName, nil];
        NSAttributedString *ph = [[NSAttributedString alloc] initWithString:MGLoc(@"Chat.MessagePlaceholder") attributes:phAttrs];
        _inputField.attributedPlaceholder = ph;
        [ph release];
    } else {
        _inputField.placeholder = MGLoc(@"Chat.MessagePlaceholder");
    }
    [MGPlatform applyDarkKeyboard:th.isDark toTextField:_inputField];
    _datePillBg.image = [MGBubbleCache pillBadgeImageWithColor:[UIColor colorWithWhite:0.0f alpha:(th.isDark ? 0.26f : 0.22f)] height:22.0f];
    _datePillLabel.textColor = [UIColor whiteColor];
    _olderPillBg.image = _datePillBg.image;
    _olderLabel.textColor = [UIColor whiteColor];
    _initialLoadingPill.image = _datePillBg.image;
    _initialLabel.textColor = [UIColor whiteColor];
    _scrollDownBadgeBg.image = [MGBubbleCache pillBadgeImageWithColor:th.accentColor height:20.0f];
    [MGIconCatalog applyIcon:MGIconBack size:20.0f color:th.accentColor toButton:_backButton];
    [MGIconCatalog applyIcon:MGIconDownArrow size:20.0f color:th.primaryTextColor toButton:_scrollDownButton];
    [MGIconCatalog applyIcon:MGIconAttach size:20.0f color:th.secondaryTextColor toButton:_attachButton];
    [MGIconCatalog applyIcon:MGIconEmoji size:20.0f color:th.secondaryTextColor toButton:_emojiButton];
    [MGIconCatalog applyIcon:MGIconKeyboard size:20.0f
                          color:(_botKeyboardHeight > 0.0f ? th.accentColor : th.secondaryTextColor)
                       toButton:_botToggleBtn];
    _emptyGreetingCard.backgroundColor = [UIColor colorWithWhite:(th.isDark ? 0.12f : 0.0f) alpha:(th.isDark ? 0.62f : 0.30f)];
    _emptyStartButton.backgroundColor = th.accentColor;
    if (_botKeyboardPanel) {
        _botKeyboardPanel.backgroundColor = th.surfaceColor;
        UIView *bline = [_botKeyboardPanel viewWithTag:950];
        bline.backgroundColor = th.separatorColor;
        if (_botKeyboardHeight > 0.0f) [self reloadBotKeyboardContent];
    }
    [_readOnlyBar applyTheme];
    [self updateReadOnlyBar];
    if (_emojiPanel) {
        [_emojiPanel applyTheme];
        if (_emojiPanelHeight > 0.0f) [_emojiPanel reloadMediaContent];
    }
    [self updateSendButton];
    [self invalidateRowOrigins];
    for (MGMessageItem *m in _messages) {
        m.cachedAttrText = nil;
        m.cachedBodyPlain = NO;
        m.cachedAttrSource = nil;
        m.cachedLinks = nil;
        m.cachedLayoutWidth = 0.0f;
    }
    [self reloadMessagesScrollToBottom:NO];
    [self.view setNeedsLayout];
}

- (void)markLatestRead {
    MGMessageItem *last = _messages.lastObject;
    int32_t maxId = last ? last.msgId : 0;
    if (last && last.albumItems.count > 1) {
        for (MGMessageItem *sub in last.albumItems) {
            if (sub.msgId > maxId && sub.msgId < 2000000000) maxId = sub.msgId;
        }
    }
    if (maxId > 0 && maxId < 2000000000) {
        if (maxId > _lastMarkedReadId || _dialog.unreadCount > 0) {
            _lastMarkedReadId = maxId;
            [[MGSession shared] markReadForDialog:_dialog maxMsgId:maxId];
        }
    } else if (_dialog.unreadCount > 0 && _dialog.topMsgId > _lastMarkedReadId) {
        _lastMarkedReadId = _dialog.topMsgId;
        [[MGSession shared] markReadForDialog:_dialog maxMsgId:_dialog.topMsgId];
    }
}

- (void)updateReadOnlyBar {
    if (!_readOnlyBar) return;
    MGTheme *th = [MGTheme current];
    BOOL needsJoin = (_dialog.peerType == 3 && !_dialog.isMember);
    _isMember = _dialog.isMember;
    _isReadOnly = _isBroadcastChannel || needsJoin;
    _readOnlyBar.hidden = !_isReadOnly;
    _attachPill.hidden = _isReadOnly;
    _composerGlass.hidden = _isReadOnly;
    if (!_isReadOnly) {
        [self.view setNeedsLayout];
        return;
    }
    if (needsJoin) {
        BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
        [_readOnlyButton setTitle:(ru ? @"ПРИСОЕДИНИТЬСЯ" : @"JOIN") forState:UIControlStateNormal];
        [_readOnlyButton setTitleColor:th.accentColor forState:UIControlStateNormal];
        [_readOnlyButton setTitleColor:[th.accentColor colorWithAlphaComponent:0.55f] forState:UIControlStateHighlighted];
        _readOnlyButton.titleLabel.font = MGMediumFontOfSize(16.0f);
        [_readOnlyButton setImage:nil forState:UIControlStateNormal];
        _readOnlyButton.contentEdgeInsets = UIEdgeInsetsZero;
        _readOnlyButton.imageEdgeInsets = UIEdgeInsetsZero;
        _readOnlyButton.titleEdgeInsets = UIEdgeInsetsZero;
        [_readOnlyButton setNeedsLayout];
        return;
    }
    BOOL muted = _dialog.muted;
    [_readOnlyButton setTitle:(muted ? MGLoc(@"Chat.Unmute") : MGLoc(@"Chat.Mute")) forState:UIControlStateNormal];
    [_readOnlyButton setTitleColor:th.accentColor forState:UIControlStateNormal];
    [_readOnlyButton setTitleColor:[th.accentColor colorWithAlphaComponent:0.55f] forState:UIControlStateHighlighted];
    _readOnlyButton.titleLabel.font = MGMediumFontOfSize(16.0f);
    _readOnlyButton.imageView.contentMode = UIViewContentModeCenter;
    [MGIconCatalog applyIcon:(muted ? MGIconMuted : MGIconBell) size:18.0f
                       color:th.accentColor
                    toButton:_readOnlyButton];
    _readOnlyButton.contentEdgeInsets = UIEdgeInsetsZero;
    _readOnlyButton.imageEdgeInsets = UIEdgeInsetsMake(0.0f, -4.0f, 0.0f, 4.0f);
    _readOnlyButton.titleEdgeInsets = UIEdgeInsetsMake(0.0f, 4.0f, 0.0f, -4.0f);
    [_readOnlyButton setNeedsLayout];
}

- (void)onReadOnlyMuteTap {
    [MGPlatform triggerSelectionHaptic];
    if (_dialog.peerType == 3 && !_dialog.isMember) {
        _readOnlyButton.enabled = NO;
        [[MGSession shared] joinChannelForDialog:_dialog completion:^(NSString *error) {
            _readOnlyButton.enabled = YES;
            if (error.length) {
                [MGAlertSheet showInfoTitle:MGLoc(@"Common.Error")
                                    message:error
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view];
                return;
            }
            _dialog.isMember = YES;
            _isMember = YES;
            _isReadOnly = _isBroadcastChannel;
            [self updateReadOnlyBar];
            [self.view setNeedsLayout];
        }];
        return;
    }
    BOOL target = !_dialog.muted;
    _dialog.muted = target;
    [self updateReadOnlyBar];
    [[MGSession shared] setMuted:target forDialog:_dialog completion:^(NSString *error) {
        if (error.length) {
            _dialog.muted = !target;
            [self updateReadOnlyBar];
        }
    }];
}

- (void)refreshMediaStateForDocId:(int64_t)docId {
    if (docId == 0) return;
    if (_deferMessagesReload || _tableView.isDragging || _tableView.isDecelerating) {
        if (!_deferredStateDocIds) _deferredStateDocIds = [[NSMutableSet alloc] init];
        [_deferredStateDocIds addObject:[NSNumber numberWithLongLong:docId]];
        return;
    }
    NSArray *visible = [_tableView indexPathsForVisibleRows];
    for (NSIndexPath *ip in visible) {
        if (ip.row < 0 || ip.row >= (NSInteger)_messages.count) continue;
        MGMessageItem *msg = [_messages objectAtIndex:(NSUInteger)ip.row];
        BOOL match = (msg.mediaType != 1 && msg.docId == docId);
        if (!match && msg.albumItems.count > 1) {
            for (MGMessageItem *sub in msg.albumItems) {
                if (sub.mediaType != 1 && sub.docId == docId) { match = YES; break; }
            }
        }
        if (match) {
            MGMessageBubbleCell *cell = (MGMessageBubbleCell *)[_tableView cellForRowAtIndexPath:ip];
            if ([cell isKindOfClass:[MGMessageBubbleCell class]]) {
                [cell refreshMediaState];
            }
        }
    }
}

- (void)onMediaProgress:(NSNotification *)note {
    NSNumber *n = (NSNumber *)note.object;
    if ([n isKindOfClass:[NSNumber class]] && n.longLongValue != 0) {
        [self refreshMediaStateForDocId:n.longLongValue];
    }
}

- (void)refreshVisibleMediaWithPhotoId:(int64_t)photoId docId:(int64_t)docId {
    if (_deferMessagesReload || _tableView.isDragging || _tableView.isDecelerating) {
        if (photoId != 0) {
            if (!_deferredMediaPhotoIds) _deferredMediaPhotoIds = [[NSMutableSet alloc] init];
            [_deferredMediaPhotoIds addObject:[NSNumber numberWithLongLong:photoId]];
        }
        if (docId != 0) {
            if (!_deferredMediaDocIds) _deferredMediaDocIds = [[NSMutableSet alloc] init];
            [_deferredMediaDocIds addObject:[NSNumber numberWithLongLong:docId]];
        }
        return;
    }
    CGFloat w = _tableView.bounds.size.width;
    NSArray *visible = [_tableView indexPathsForVisibleRows];
    for (NSIndexPath *ip in visible) {
        if (ip.row < 0 || ip.row >= (NSInteger)_messages.count) continue;
        MGMessageItem *msg = [_messages objectAtIndex:(NSUInteger)ip.row];
        BOOL match = (photoId != 0 && msg.mediaType == 1 && msg.photoId == photoId) ||
                     (docId != 0 && msg.mediaType != 1 && msg.docId == docId);
        if (!match && msg.albumItems.count > 1) {
            for (MGMessageItem *sub in msg.albumItems) {
                if ((photoId != 0 && sub.mediaType == 1 && sub.photoId == photoId) ||
                    (docId != 0 && sub.mediaType != 1 && sub.docId == docId)) {
                    match = YES;
                    break;
                }
            }
        }
        if (match) {
            MGMessageBubbleCell *cell = (MGMessageBubbleCell *)[_tableView cellForRowAtIndexPath:ip];
            if ([cell isKindOfClass:[MGMessageBubbleCell class]]) {
                if (msg.mediaType == 8 && msg.roundPlaying) {
                    [cell refreshMediaState];
                } else {
                    [cell configureWithMessage:msg width:w forceOutgoing:_isSavedMessages isGroupChat:(_isGroupChat && !_isBroadcastChannel)];
                }
            }
        }
    }
}

- (void)flushDeferredMediaRefreshes {
    if (_deferredMediaPhotoIds.count > 0) {
        NSArray *ids = [_deferredMediaPhotoIds allObjects];
        [_deferredMediaPhotoIds removeAllObjects];
        for (NSNumber *n in ids) [self refreshVisibleMediaWithPhotoId:n.longLongValue docId:0];
    }
    if (_deferredMediaDocIds.count > 0) {
        NSArray *ids = [_deferredMediaDocIds allObjects];
        [_deferredMediaDocIds removeAllObjects];
        for (NSNumber *n in ids) [self refreshVisibleMediaWithPhotoId:0 docId:n.longLongValue];
    }
    if (_deferredStateDocIds.count > 0) {
        NSArray *ids = [_deferredStateDocIds allObjects];
        [_deferredStateDocIds removeAllObjects];
        for (NSNumber *n in ids) [self refreshMediaStateForDocId:n.longLongValue];
    }
}

- (void)flushDeferredDialogUpdateIfNeeded {
    if (!_hasDeferredDialogUpdate) return;
    if (_deferMessagesReload || _tableView.isDragging || _tableView.isDecelerating) return;
    _hasDeferredDialogUpdate = NO;
    [self onDialogsUpdated];
}

- (void)resumeVisibleMediaDownloadsIfNeeded {
    if (_deferMessagesReload || _tableView.isDragging || _tableView.isDecelerating) return;
    NSArray *visible = [_tableView indexPathsForVisibleRows];
    CGFloat w = _tableView.bounds.size.width;
    for (NSIndexPath *ip in visible) {
        if (ip.row < 0 || ip.row >= (NSInteger)_messages.count) continue;
        MGMessageBubbleCell *cell = (MGMessageBubbleCell *)[_tableView cellForRowAtIndexPath:ip];
        if (![cell isKindOfClass:[MGMessageBubbleCell class]] || ![cell needsDownloadResume]) continue;
        MGMessageItem *msg = [_messages objectAtIndex:(NSUInteger)ip.row];
        cell.suppressMediaDownloads = NO;
        [cell configureWithMessage:msg width:w forceOutgoing:_isSavedMessages isGroupChat:(_isGroupChat && !_isBroadcastChannel)];
    }
}

- (void)onPhotoDownloaded:(NSNotification *)note {
    NSNumber *n = (NSNumber *)note.object;
    if ([n isKindOfClass:[NSNumber class]] && n.longLongValue != 0) {
        [self refreshVisibleMediaWithPhotoId:n.longLongValue docId:0];
    } else {
        [_tableView reloadData];
    }
}

- (void)onMediaDownloaded:(NSNotification *)note {
    NSNumber *n = (NSNumber *)note.object;
    if ([n isKindOfClass:[NSNumber class]] && n.longLongValue != 0) {
        [self refreshVisibleMediaWithPhotoId:0 docId:n.longLongValue];
        if (_greetingSticker && _greetingSticker.docId == n.longLongValue) {
            [self updateGreetingStickerImage];
        }
    }
    if (_emojiPanelHeight > 0.0f && _emojiPanel) {
        int64_t did = [n isKindOfClass:[NSNumber class]] ? n.longLongValue : 0;
        [_emojiPanel didUpdateThumbForDocId:did];
    }
}

- (void)textFieldDidBeginEditing:(UITextField *)textField {
    (void)textField;
    if (_emojiPanelHeight > 0.0f) [self hideEmojiPanelAnimated:NO];
    if (_botKeyboardHeight > 0.0f) [self hideBotKeyboardAnimated:NO];
}

- (void)onDialogsUpdated {
    if (_deferMessagesReload || _tableView.isDragging || _tableView.isDecelerating) {
        _hasDeferredDialogUpdate = YES;
        return;
    }
    _hasDeferredDialogUpdate = NO;
    for (MGDialogItem *d in [[MGSession shared] cachedDialogs]) {
        if (d.peerId == _dialog.peerId) {
            [_dialog release];
            _dialog = [d retain];
            break;
        }
    }
    MGTheme *th = [MGTheme current];
    _titleLabel.text = _isSavedMessages ? MGLoc(@"Settings.SavedMessages") : _dialog.title;
    _titleMuteIcon.hidden = (!_dialog.muted || _isSavedMessages);
    if (_peerTypingKind != 0 && _peerTypingKind != 6 && !_isSavedMessages) {
        BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
        NSString *tstr = ru ? @"печатает..." : @"typing...";
        if (_peerTypingKind == 2) tstr = ru ? @"записывает голосовое..." : @"recording voice...";
        else if (_peerTypingKind == 3) tstr = ru ? @"записывает кружок..." : @"recording video message...";
        else if (_peerTypingKind == 4) tstr = ru ? @"отправляет фото..." : @"sending photo...";
        else if (_peerTypingKind == 5) tstr = ru ? @"отправляет видео..." : @"sending video...";
        _statusLabel.text = tstr;
        _statusLabel.textColor = th.accentColor;
    } else {
        NSString *st = [self subtitleForDialog:_dialog];
        _statusLabel.text = _isSavedMessages ? @"" : st;
        _statusLabel.textColor = _dialog.online ? th.accentColor : [UIColor colorWithWhite:(th.isDark ? 1.0f : 0.0f) alpha:0.50f];
    }
    [_avatarView configureWithPeerId:_dialog.peerId title:_dialog.title online:_dialog.online hasStory:NO];
    [self updateReadOnlyBar];
}

- (void)onTypingNotification:(NSNotification *)note {
    NSNumber *pid = (NSNumber *)note.object;
    if (![pid isKindOfClass:[NSNumber class]] || [pid longLongValue] != _dialog.peerId) return;
    uint8_t kind = (uint8_t)[[note.userInfo objectForKey:@"kind"] unsignedCharValue];
    _peerTypingKind = (kind == 6) ? 0 : kind;
    _peerTypingSeq++;
    NSUInteger seq = _peerTypingSeq;
    [self onDialogsUpdated];
    if (_peerTypingKind != 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (seq == _peerTypingSeq) {
                _peerTypingKind = 0;
                [self onDialogsUpdated];
            }
        });
    }
}

- (void)updatePinnedBarUI {
    BOOL show = (!_pinnedBarDismissed && _pinnedMessages.count > 0);
    BOOL wasHidden = _pinnedBar.hidden;
    _pinnedBar.hidden = !show;
    if (!show) {
        if (!wasHidden) {
            [self.view setNeedsLayout];
        }
        return;
    }
    if (_pinnedIndex < 0 || _pinnedIndex >= (NSInteger)_pinnedMessages.count) {
        _pinnedIndex = 0;
    }
    MGMessageItem *pm = [_pinnedMessages objectAtIndex:(NSUInteger)_pinnedIndex];
    if (_pinnedMessages.count > 1) {
        _pinnedTitleLabel.text = [NSString stringWithFormat:@"%@ #%ld", MGLoc(@"Chat.PinnedMessage"), (long)(_pinnedMessages.count - _pinnedIndex)];
    } else {
        _pinnedTitleLabel.text = MGLoc(@"Chat.PinnedMessage");
    }
    NSString *body = pm.text.length ? pm.text : @"";
    if (!body.length) {
        if (pm.mediaType == 1) body = MGLoc(@"Media.Photo");
        else if (pm.mediaType == 2) body = MGLoc(@"Media.Video");
        else if (pm.mediaType == 4) body = MGLoc(@"Media.Sticker");
        else if (pm.mediaType == 5) body = @"GIF";
        else if (pm.mediaType == 6) body = MGLoc(@"Media.Voice");
        else if (pm.mediaType == 7) body = MGLoc(@"Media.Audio");
        else if (pm.mediaType == 8) body = MGLoc(@"Media.VideoMessage");
        else if (pm.docFileName.length) body = pm.docFileName;
        else body = MGLoc(@"Media.File");
    }
    _pinnedBodyLabel.text = body;

    UIImage *thumb = nil;
    if (pm.mediaType == 1 && pm.photoId != 0) {
        NSString *pPath = [[MGSession shared] cachedPhotoPathForMessage:pm];
        if (pPath && [[NSFileManager defaultManager] fileExistsAtPath:pPath]) {
            thumb = [MGSession decodeImageAtPath:pPath];
        } else {
            [[MGSession shared] downloadPhotoForMessage:pm completion:nil];
        }
    } else if ((pm.mediaType == 2 || pm.mediaType == 4 || pm.mediaType == 5) && pm.docId != 0) {
        NSString *tPath = [[MGSession shared] cachedThumbPathForMessage:pm];
        if (tPath && [[NSFileManager defaultManager] fileExistsAtPath:tPath]) {
            thumb = [MGSession decodeImageAtPath:tPath];
        } else {
            [[MGSession shared] downloadThumbForMessage:pm completion:nil];
        }
    }
    _pinnedThumb.image = thumb;
    _pinnedThumb.hidden = (thumb == nil);

    [self.view setNeedsLayout];
    if (wasHidden) [self.view layoutIfNeeded];
}

- (void)refreshPinnedMessages {
    if (!_dialog) return;
    int64_t expectedPeer = _dialog.peerId;
    [[MGSession shared] loadPinnedMessagesForDialog:_dialog completion:^(NSArray *messages, NSString *error) {
        (void)error;
        if (_dialog.peerId != expectedPeer) return;
        if (messages.count > 0) {
            [_pinnedMessages release];
            _pinnedMessages = [messages retain];
            _pinnedIndex = 0;
        } else if (!error.length) {
            [_pinnedMessages release];
            _pinnedMessages = nil;
        }
        [self updatePinnedBarUI];
    }];
}

- (void)onPinnedBarTap {
    if (_pinnedMessages.count == 0) return;
    if (_pinnedIndex < 0 || _pinnedIndex >= (NSInteger)_pinnedMessages.count) _pinnedIndex = 0;
    MGMessageItem *pm = [_pinnedMessages objectAtIndex:(NSUInteger)_pinnedIndex];
    if (pm.msgId > 0) {
        [self scrollToMessageId:pm.msgId];
    }
    if (_pinnedMessages.count > 1) {
        _pinnedIndex = (_pinnedIndex + 1) % (NSInteger)_pinnedMessages.count;
        [self updatePinnedBarUI];
    }
}

- (void)onPinnedCloseTap {
    [MGPlatform triggerSelectionHaptic];
    _pinnedBarDismissed = YES;
    [self updatePinnedBarUI];
}

- (void)onMusicPlayerChanged {
    BOOL active = [[MGMusicPlayer shared] isActive];
    BOOL wasHidden = _musicMiniBar.hidden;
    _musicMiniBar.hidden = !active;
    if (wasHidden != _musicMiniBar.hidden) {
        [UIView animateWithDuration:0.22 animations:^{
            [self.view setNeedsLayout];
            [self.view layoutIfNeeded];
        }];
    }
}

- (void)onMessagesUpdated:(NSNotification *)note {
    if (_loadingOlder) return;
    NSNumber *pid = (NSNumber *)note.object;
    if (!pid || [pid longLongValue] == _dialog.peerId) {
        if (_deferMessagesReload || _tableView.isDragging || _tableView.isDecelerating) {
            _hasDeferredMessagesReload = YES;
            _deferredMessagesPeerId = [pid isKindOfClass:[NSNumber class]] ? pid.longLongValue : 0;
            return;
        }
        NSInteger oldCount = (NSInteger)_messages.count;
        BOOL shouldScroll = (_isAtBottom || _animateLastOutgoing);
        [self reloadMessagesScrollToBottom:shouldScroll];
        NSInteger diff = (NSInteger)_messages.count - oldCount;
        if (shouldScroll) {
            [self markLatestRead];
        } else if (diff > 0) {
            _unreadWhileScrolledUp += diff;
            [self updateScrollDownButton];
        }
    }
}

- (void)flushDeferredMessagesReloadIfNeeded {
    if (!_hasDeferredMessagesReload) return;
    if (_tableView.isDragging || _tableView.isDecelerating) return;
    _hasDeferredMessagesReload = NO;
    int64_t dpid = _deferredMessagesPeerId;
    if (dpid != 0 && dpid != _dialog.peerId) return;
    NSInteger oldCount = (NSInteger)_messages.count;
    BOOL shouldScroll = (_isAtBottom || _animateLastOutgoing);
    [self reloadMessagesScrollToBottom:shouldScroll];
    NSInteger diff = (NSInteger)_messages.count - oldCount;
    if (shouldScroll) {
        [self markLatestRead];
    } else if (diff > 0) {
        _unreadWhileScrolledUp += diff;
        [self updateScrollDownButton];
    }
}

- (NSString *)dateTitleForTimestamp:(int32_t)ts {
    if (ts <= 0) return MGLoc(@"Chat.Today");
    static NSDateFormatter *sFmtYear = nil;
    static NSDateFormatter *sFmtNoYear = nil;
    static NSMutableDictionary *sDayTitles = nil;
    static int32_t sTitleTodayKey = -1;
    if (!sFmtYear) {
        NSLocale *loc = [NSLocale currentLocale];
        sFmtYear = [[NSDateFormatter alloc] init];
        sFmtYear.locale = loc;
        sFmtYear.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"dMMMMyyyy" options:0 locale:loc];
        sFmtNoYear = [[NSDateFormatter alloc] init];
        sFmtNoYear.locale = loc;
        sFmtNoYear.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"dMMMM" options:0 locale:loc];
        sDayTitles = [[NSMutableDictionary alloc] init];
    }
    time_t now = time(NULL);
    struct tm tn, ty;
    localtime_r(&now, &tn);
    time_t yt = now - 86400;
    localtime_r(&yt, &ty);
    int32_t todayKey = (tn.tm_year + 1900) * 10000 + (tn.tm_mon + 1) * 100 + tn.tm_mday;
    int32_t yestKey = (ty.tm_year + 1900) * 10000 + (ty.tm_mon + 1) * 100 + ty.tm_mday;
    if (todayKey != sTitleTodayKey) {
        sTitleTodayKey = todayKey;
        [sDayTitles removeAllObjects];
    }
    int32_t key = MGDayKeyForTimestamp(ts);
    if (key == todayKey) return MGLoc(@"Chat.Today");
    if (key == yestKey) return MGLoc(@"Chat.Yesterday");
    NSNumber *nk = [NSNumber numberWithInt:key];
    NSString *cached = [sDayTitles objectForKey:nk];
    if (cached) return cached;
    NSDate *d = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)ts];
    time_t tt = (time_t)ts;
    struct tm dtm;
    localtime_r(&tt, &dtm);
    BOOL sameYear = (dtm.tm_year == tn.tm_year);
    NSString *title = [(sameYear ? sFmtNoYear : sFmtYear) stringFromDate:d];
    if (title) [sDayTitles setObject:title forKey:nk];
    return title;
}

- (void)invalidateRowOrigins {
    _rowOriginsValid = NO;
}

- (void)ensureRowOrigins {
    NSUInteger count = _messages.count;
    CGFloat w = _tableView.bounds.size.width;
    if (w <= 0.0f) w = self.view.bounds.size.width;
    CGFloat headerH = (_tableView.tableHeaderView ? _tableView.tableHeaderView.frame.size.height : 0.0f);
    if (_rowOriginsValid && _rowOriginsCount == count &&
        fabsf((float)(_rowOriginsWidth - w)) < 0.5f &&
        fabsf((float)(_rowOriginsHeaderH - headerH)) < 0.5f) return;
    if (_rowOriginsCount != count) {
        _rowOrigins = (CGFloat *)realloc(_rowOrigins, (count ? count : 1) * sizeof(CGFloat));
        _rowOriginsCount = count;
    }
    _rowOriginsValid = YES;
    _rowOriginsWidth = w;
    _rowOriginsHeaderH = headerH;
    if (count == 0) return;
    CGFloat y = headerH;
    for (NSUInteger i = 0; i < count; ++i) {
        MGMessageItem *m = [_messages objectAtIndex:i];
        _rowOrigins[i] = y;
        CGFloat h = (m.service.length > 0)
            ? [MGServiceMessageCell heightForMessage:m width:w isBroadcast:_isBroadcastChannel]
            : [MGMessageBubbleCell heightForMessage:m width:w isGroupChat:(_isGroupChat && !_isBroadcastChannel)];
        y += h;
    }
}

- (void)showDatePillAnimated {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideDatePillAnimated) object:nil];
    if (_messages.count == 0) return;
    _datePillVisible = YES;
    [self updateDatePill];
    if (_dateHeaderView.hidden) {
        _dateHeaderView.hidden = NO;
        _dateHeaderView.alpha = 0.0f;
    }
    [UIView animateWithDuration:0.18
                          delay:0.0
                        options:(UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction)
                     animations:^{
        _dateHeaderView.alpha = 1.0f;
    } completion:nil];
}

- (void)scheduleHideDatePill {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideDatePillAnimated) object:nil];
    [self performSelector:@selector(hideDatePillAnimated) withObject:nil afterDelay:0.9];
}

- (void)hideDatePillAnimated {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideDatePillAnimated) object:nil];
    _datePillVisible = NO;
    [UIView animateWithDuration:0.25
                          delay:0.0
                        options:(UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction)
                     animations:^{
        _dateHeaderView.alpha = 0.0f;
    } completion:^(BOOL finished) {
        (void)finished;
        if (!_datePillVisible) {
            _dateHeaderView.hidden = YES;
        }
    }];
}

- (void)updateDatePill {
    if (_messages.count == 0) {
        _dateHeaderView.alpha = 0.0f;
        _dateHeaderView.hidden = YES;
        _lastDatePillMsgId = 0;
        _lastDatePillDayKey = -1;
        return;
    }
    [self ensureRowOrigins];
    NSUInteger count = _messages.count;
    CGFloat topLimit = _tableView.contentOffset.y + _tableView.contentInset.top;
    CGFloat probeY = topLimit + 1.0f;
    NSUInteger row = 0;
    if (_rowOrigins && count > 0) {
        NSUInteger lo = 0, hi = count;
        while (lo < hi) {
            NSUInteger mid = (lo + hi) >> 1;
            if (_rowOrigins[mid] <= probeY) lo = mid + 1;
            else hi = mid;
        }
        row = (lo > 0) ? (lo - 1) : 0;
        if (row >= count) row = count - 1;
    }
    MGMessageItem *m = [_messages objectAtIndex:row];
    BOOL hideFloatingForInline = !_datePillVisible;
    if (m.showDateHeader && _rowOrigins) {
        if (_rowOrigins[row] >= topLimit - 6.0f) {
            hideFloatingForInline = YES;
        }
    }
    if (hideFloatingForInline) {
        if (!_dateHeaderView.hidden && !_datePillVisible) _dateHeaderView.hidden = YES;
        else if (_dateHeaderView.hidden != hideFloatingForInline) _dateHeaderView.hidden = hideFloatingForInline;
    } else if (_dateHeaderView.hidden) {
        _dateHeaderView.hidden = NO;
    }
    if (m.msgId == _lastDatePillMsgId && _datePillLabel.text.length > 0) return;
    _lastDatePillMsgId = m.msgId;
    int32_t dayKey = MGDayKeyForTimestamp(m.date);
    if (dayKey == _lastDatePillDayKey && _datePillLabel.text.length > 0) return;
    _lastDatePillDayKey = dayKey;
    NSString *title = [self dateTitleForTimestamp:m.date];
    if (![title isEqualToString:_datePillLabel.text]) {
        _datePillLabel.text = title;
        CGSize dsz = [title sizeWithFont:_datePillLabel.font];
        CGFloat dw = ceilf(dsz.width) + 16.0f;
        CGFloat w = self.view.bounds.size.width;
        _datePillBg.frame = CGRectMake(floorf((w - dw) * 0.5f), 4.0f, dw, 22.0f);
        _datePillLabel.frame = _datePillBg.bounds;
    }
}

- (void)layoutOlderHeader {
    CGFloat w = _tableView.bounds.size.width;
    if (w <= 0.0f) w = self.view.bounds.size.width;
    _olderHeaderView.frame = CGRectMake(0.0f, 0.0f, w, 38.0f);
    CGSize lsz = [_olderLabel.text sizeWithFont:_olderLabel.font];
    CGFloat pw = lsz.width + 40.0f;
    _olderPillBg.frame = CGRectMake((w - pw) * 0.5f, 6.0f, pw, 26.0f);
    _olderSpinner.center = CGPointMake(15.0f, 13.0f);
    _olderLabel.frame = CGRectMake(28.0f, 0.0f, lsz.width + 6.0f, 26.0f);
}

- (void)loadOlderMessages {
    if (_loadingOlder || _hasDeferredMessagesReload || !_hasMoreHistory || _messages.count == 0) return;
    _loadingOlder = YES;
    [self layoutOlderHeader];
    if (_tableView.tableHeaderView != _olderHeaderView) {
        CGPoint off = _tableView.contentOffset;
        _tableView.tableHeaderView = _olderHeaderView;
        _tableView.contentOffset = CGPointMake(off.x, off.y + 38.0f);
    }
    [_olderSpinner startAnimating];

    MGMessageItem *oldest = [_messages objectAtIndex:0];
    int32_t offsetId = oldest.msgId;
    _preserveTopOnNextReload = YES;
    [[MGSession shared] loadOlderMessagesForDialog:_dialog offsetId:offsetId completion:^(BOOL hasMore, NSString *error) {
        _loadingOlder = NO;
        [_olderSpinner stopAnimating];
        if (error.length) {
            _hasMoreHistory = NO;
            _preserveTopOnNextReload = NO;
            CGFloat oldOffsetY = _tableView.contentOffset.y;
            if (_tableView.tableHeaderView == _olderHeaderView) {
                _tableView.tableHeaderView = nil;
                _tableView.contentOffset = CGPointMake(_tableView.contentOffset.x, MAX(-_tableView.contentInset.top, oldOffsetY - 38.0f));
            }
            return;
        }
        _hasMoreHistory = hasMore;
        if (_deferMessagesReload || _tableView.isDragging || _tableView.isDecelerating) {
            _hasDeferredMessagesReload = YES;
            _deferredMessagesPeerId = _dialog.peerId;
            return;
        }
        [self reloadMessagesScrollToBottom:NO];
    }];
}

- (void)reloadMessagesScrollToBottom:(BOOL)scroll {
    CGFloat oldOffsetY = _tableView.contentOffset.y;
    CGFloat oldContentH = _tableView.contentSize.height;
    if (!_loadingOlder && _tableView.tableHeaderView == _olderHeaderView) {
        [_olderSpinner stopAnimating];
        _tableView.tableHeaderView = nil;
    }

    /* Keep the previous message array so unchanged messages can reuse measured
       geometry, attributed text and parsed markup/reaction caches. */
    NSArray *oldMsgs = [_messages retain];
    NSUInteger oldCount = oldMsgs.count;
    uint8_t *oldFlags = NULL;
    if (oldCount > 0) {
        oldFlags = (uint8_t *)malloc(oldCount * sizeof(uint8_t));
        if (oldFlags) {
            for (NSUInteger i = 0; i < oldCount; ++i) {
                MGMessageItem *om = [oldMsgs objectAtIndex:i];
                oldFlags[i] = (uint8_t)((om.mergeTop ? 1 : 0) |
                                        (om.mergeBottom ? 2 : 0) |
                                        (om.hasTail ? 4 : 0) |
                                        (om.showSenderName ? 8 : 0) |
                                        (om.showDateHeader ? 16 : 0));
            }
        }
    }

    NSArray *raw = [[MGSession shared] cachedMessagesForPeer:_dialog.peerId];
    NSMutableArray *grouped = [[NSMutableArray alloc] initWithCapacity:raw.count];
    NSUInteger idx = 0;
    while (idx < raw.count) {
        MGMessageItem *m = [raw objectAtIndex:idx];
        BOOL canAlbum = (m.groupedId != 0 && (m.mediaType == 1 || m.mediaType == 2));
        if (canAlbum) {
            NSUInteger end = idx + 1;
            while (end < raw.count && (end - idx) < 10) {
                MGMessageItem *nx = [raw objectAtIndex:end];
                if (nx.groupedId == m.groupedId &&
                    nx.outgoing == m.outgoing &&
                    (nx.mediaType == 1 || nx.mediaType == 2)) {
                    end++;
                } else {
                    break;
                }
            }
            NSUInteger len = end - idx;
            if (len >= 2) {
                NSArray *run = [raw subarrayWithRange:NSMakeRange(idx, len)];
                BOOL changed = (m.albumItems.count != run.count) ||
                               (((MGMessageItem *)m.albumItems.lastObject).msgId != ((MGMessageItem *)run.lastObject).msgId);
                if (changed) {
                    m.albumItems = run;
                    m.cachedLayoutWidth = 0.0f;
                    m.cachedAttrText = nil;
                    m.cachedBodyPlain = NO;
                }
                [grouped addObject:m];
                idx = end;
                continue;
            }
        }
        if (m.albumItems != nil) {
            m.albumItems = nil;
            m.cachedLayoutWidth = 0.0f;
            m.cachedAttrText = nil;
            m.cachedBodyPlain = NO;
        }
        [grouped addObject:m];
        idx++;
    }

    /* Compute day headers and Telegram-iOS neighbor grouping (mergeTop, mergeBottom, hasTail, showSenderName). */
    MGMessageItem *rkMsg = nil;
    NSInteger prevDayKey = -1;
    for (NSUInteger i = 0; i < grouped.count; ++i) {
        MGMessageItem *cur = [grouped objectAtIndex:i];
        NSInteger dayKey = (cur.date > 0) ? (NSInteger)MGDayKeyForTimestamp(cur.date) : -1;
        BOOL needHeader = (dayKey != prevDayKey && dayKey > 0);
        cur.showDateHeader = needHeader;
        if (needHeader) {
            if (cur.dateHeaderText.length == 0) cur.dateHeaderText = [self dateTitleForTimestamp:cur.date];
        } else {
            cur.dateHeaderText = nil;
        }
        if (dayKey > 0) prevDayKey = dayKey;
        if ([cur hasReplyKeyboard]) rkMsg = cur;
        else if ([cur isReplyKeyboardHide]) rkMsg = nil;
    }

    BOOL isGroupNamed = (_isGroupChat && !_isBroadcastChannel);
    for (NSUInteger i = 0; i < grouped.count; ++i) {
        MGMessageItem *cur = [grouped objectAtIndex:i];
        MGMessageItem *prevMsg = (i > 0) ? [grouped objectAtIndex:i - 1] : nil;
        MGMessageItem *nextMsg = (i + 1 < grouped.count) ? [grouped objectAtIndex:i + 1] : nil;
        if (cur.service.length > 0 || MGMessageIsBubblelessMedia(cur)) {
            cur.mergeTop = NO;
            cur.mergeBottom = NO;
            cur.hasTail = NO;
            cur.showSenderName = NO;
        } else {
            cur.mergeTop = MGMessagesCanMerge(prevMsg, cur, _isSavedMessages, isGroupNamed);
            cur.mergeBottom = MGMessagesCanMerge(cur, nextMsg, _isSavedMessages, isGroupNamed);
            cur.hasTail = !cur.mergeBottom;
            BOOL outg = _isSavedMessages ? YES : cur.outgoing;
            cur.showSenderName = (isGroupNamed && !cur.mergeTop && !outg);
        }
    }

    /* Transfer per-message caches for messages whose displayed content & neighbor grouping are unchanged.
       Both arrays are ordered by msgId, so one linear merge pass is enough. */
    NSMutableArray *headerResetRows = [NSMutableArray array];
    NSUInteger oldScan = 0;
    for (NSUInteger i = 0; i < grouped.count; ++i) {
        MGMessageItem *cur = [grouped objectAtIndex:i];
        while (oldScan < oldCount && ((MGMessageItem *)[oldMsgs objectAtIndex:oldScan]).msgId < cur.msgId) oldScan++;
        if (oldScan >= oldCount) break;
        MGMessageItem *prev = [oldMsgs objectAtIndex:oldScan];
        if (prev.msgId != cur.msgId) continue;
        uint8_t curFlags = (uint8_t)((cur.mergeTop ? 1 : 0) |
                                     (cur.mergeBottom ? 2 : 0) |
                                     (cur.hasTail ? 4 : 0) |
                                     (cur.showSenderName ? 8 : 0) |
                                     (cur.showDateHeader ? 16 : 0));
        BOOL neighborSame = (!oldFlags || oldFlags[oldScan] == curFlags);
        BOOL same = neighborSame &&
                    !(prev == cur && cur.cachedLayoutWidth == 0.0f) &&
                    (cur.date == prev.date) &&
                    (cur.outgoing == prev.outgoing) &&
                    (cur.mediaType == prev.mediaType) &&
                    (cur.photoId == prev.photoId) &&
                    (cur.docId == prev.docId) &&
                    (cur.groupedId == prev.groupedId) &&
                    (cur.albumItems.count == prev.albumItems.count) &&
                    (cur.roundExpanded == prev.roundExpanded) &&
                    ((cur.text == prev.text) || [cur.text isEqualToString:prev.text]) &&
                    ((cur.entities == prev.entities) || [cur.entities isEqualToString:prev.entities]) &&
                    ((cur.replyMarkup == prev.replyMarkup) || [cur.replyMarkup isEqualToString:prev.replyMarkup]) &&
                    ((cur.reactions == prev.reactions) || [cur.reactions isEqualToString:prev.reactions]) &&
                    ((cur.fwdFromName == prev.fwdFromName) || [cur.fwdFromName isEqualToString:prev.fwdFromName]) &&
                    ((cur.replyPreview == prev.replyPreview) || [cur.replyPreview isEqualToString:prev.replyPreview]) &&
                    ((cur.replyAuthor == prev.replyAuthor) || [cur.replyAuthor isEqualToString:prev.replyAuthor]) &&
                    ((cur.senderName == prev.senderName) || [cur.senderName isEqualToString:prev.senderName]) &&
                    ((cur.docFileName == prev.docFileName) || [cur.docFileName isEqualToString:prev.docFileName]) &&
                    ((cur.docStickerAlt == prev.docStickerAlt) || [cur.docStickerAlt isEqualToString:prev.docStickerAlt]) &&
                    ((cur.service == prev.service) || [cur.service isEqualToString:prev.service]);
        if (!same) {
            cur.cachedLayoutWidth = 0.0f;
            if (!neighborSame) {
                [headerResetRows addObject:[NSNumber numberWithUnsignedInteger:i]];
            }
            continue;
        }
        cur.cachedLayoutWidth = prev.cachedLayoutWidth;
        cur.cachedRowHeight = prev.cachedRowHeight;
        cur.cachedBubbleWidth = prev.cachedBubbleWidth;
        cur.cachedBubbleHeight = prev.cachedBubbleHeight;
        cur.cachedTextSize = prev.cachedTextSize;
        cur.cachedPhotoSize = prev.cachedPhotoSize;
        cur.cachedInlineMeta = prev.cachedInlineMeta;
        cur.cachedInlineMarkupHeight = prev.cachedInlineMarkupHeight;
        cur.cachedReactionsHeight = prev.cachedReactionsHeight;
        cur.cachedAttrText = prev.cachedAttrText;
        cur.cachedAttrSource = prev.cachedAttrSource;
        cur.cachedAttrOutgoing = prev.cachedAttrOutgoing;
        cur.cachedBodyPlain = prev.cachedBodyPlain;
        cur.cachedLinks = prev.cachedLinks;
        cur.parsedMarkupRows = prev.parsedMarkupRows;
        cur.parsedReactions = prev.parsedReactions;
        cur.roundPlaying = prev.roundPlaying;
    }

    [_messages release];
    _messages = grouped;
    BOOL rkChanged = (rkMsg != _activeReplyKeyboardMsg && rkMsg.msgId != _activeReplyKeyboardMsg.msgId);
    [_activeReplyKeyboardMsg release];
    _activeReplyKeyboardMsg = [rkMsg retain];
    _botToggleBtn.hidden = (_activeReplyKeyboardMsg == nil);
    if (_activeReplyKeyboardMsg == nil && _botKeyboardHeight > 0.0f) {
        [self hideBotKeyboardAnimated:YES];
    } else if (_activeReplyKeyboardMsg && rkChanged && _botKeyboardHeight > 0.0f) {
        [self reloadBotKeyboardContent];
    }
    NSString *ph = [_activeReplyKeyboardMsg replyMarkupPlaceholder];
    _inputField.placeholder = ph.length ? ph : MGLoc(@"Chat.MessagePlaceholder");

    BOOL animatedInsert = NO;
    BOOL canDiff = (oldCount > 0 && !_preserveTopOnNextReload && _targetMessageId == 0 && _tableView.window != nil);
    BOOL wantAppearAnim = (scroll && _didInitialScroll && !_preserveTopOnNextReload && _targetMessageId == 0 && _tableView.window != nil);
    _suppressScrollTracking = YES;
    if (canDiff && _messages.count > oldCount && (_messages.count - oldCount) <= 6) {
        BOOL prefixMatches = YES;
        NSInteger resolvedTempRow = -1;
        for (NSUInteger i = 0; i < oldCount; ++i) {
            int oldId = ((MGMessageItem *)[oldMsgs objectAtIndex:i]).msgId;
            MGMessageItem *cur = [_messages objectAtIndex:i];
            if (cur.msgId != oldId) {
                if (i == oldCount - 1 && (oldId < 0 || oldId >= 2000000000) && cur.outgoing) {
                    resolvedTempRow = (NSInteger)i;
                } else {
                    prefixMatches = NO;
                    break;
                }
            }
        }
        if (prefixMatches) {
            [self invalidateRowOrigins];
            NSMutableArray *ips = [NSMutableArray array];
            for (NSUInteger i = oldCount; i < _messages.count; ++i) {
                [ips addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:0]];
            }
            NSMutableArray *relIps = [NSMutableArray array];
            for (NSNumber *rn in headerResetRows) {
                NSUInteger row = rn.unsignedIntegerValue;
                if (row < oldCount && (NSInteger)row != resolvedTempRow) {
                    [relIps addObject:[NSIndexPath indexPathForRow:(NSInteger)row inSection:0]];
                }
            }
            [_tableView beginUpdates];
            if (resolvedTempRow >= 0) {
                [_tableView reloadRowsAtIndexPaths:[NSArray arrayWithObject:[NSIndexPath indexPathForRow:resolvedTempRow inSection:0]]
                                  withRowAnimation:UITableViewRowAnimationNone];
            }
            if (relIps.count > 0) {
                [_tableView reloadRowsAtIndexPaths:relIps withRowAnimation:UITableViewRowAnimationNone];
            }
            [_tableView insertRowsAtIndexPaths:ips withRowAnimation:UITableViewRowAnimationNone];
            [_tableView endUpdates];
            animatedInsert = YES;
            if (scroll) {
                [self animateNewMessagesFromIndex:oldCount prevOffsetY:oldOffsetY fromComposer:_animateLastOutgoing];
                _didInitialScroll = YES;
                _isAtBottom = YES;
                _unreadWhileScrolledUp = 0;
                [self setScrollDownVisible:NO animated:YES];
                [self updateDatePill];
            }
        } else {
            [self invalidateRowOrigins];
            [_tableView reloadData];
            if (wantAppearAnim && _messages.count > 0) {
                NSMutableSet *oldIdSet = [NSMutableSet setWithCapacity:oldCount];
                for (MGMessageItem *om in oldMsgs) [oldIdSet addObject:[NSNumber numberWithInt:om.msgId]];
                NSUInteger firstNew = _messages.count;
                while (firstNew > 0) {
                    MGMessageItem *cm = [_messages objectAtIndex:firstNew - 1];
                    if ([oldIdSet containsObject:[NSNumber numberWithInt:cm.msgId]]) break;
                    firstNew--;
                }
                if (firstNew < _messages.count && (_messages.count - firstNew) <= 6) {
                    animatedInsert = YES;
                    [self animateNewMessagesFromIndex:firstNew prevOffsetY:oldOffsetY fromComposer:_animateLastOutgoing];
                    _didInitialScroll = YES;
                    _isAtBottom = YES;
                    _unreadWhileScrolledUp = 0;
                    [self setScrollDownVisible:NO animated:YES];
                    [self updateDatePill];
                }
            }
        }
    } else if (canDiff && _messages.count == oldCount) {
        BOOL sameIds = YES;
        NSMutableArray *editedIps = [NSMutableArray array];
        NSMutableArray *readIps = [NSMutableArray array];
        for (NSUInteger i = 0; i < _messages.count; ++i) {
            MGMessageItem *cur = [_messages objectAtIndex:i];
            MGMessageItem *prev = [oldMsgs objectAtIndex:i];
            if (cur.msgId != prev.msgId) {
                /* Optimistic local msgId (<0 or >=2000000000) replaced with real positive msgId */
                if (!((prev.msgId < 0 || prev.msgId >= 2000000000) && cur.msgId > 0 && cur.msgId < 2000000000 && i == _messages.count - 1)) {
                    sameIds = NO;
                    break;
                }
                [readIps addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:0]];
                continue;
            }
            BOOL contentChanged = (prev == cur && cur.cachedLayoutWidth == 0.0f) ||
                                  ((prev.text != cur.text) && ![prev.text isEqualToString:cur.text]) ||
                                  ((prev.replyMarkup != cur.replyMarkup) && ![prev.replyMarkup isEqualToString:cur.replyMarkup]) ||
                                  ((prev.entities != cur.entities) && ![prev.entities isEqualToString:cur.entities]) ||
                                  ((prev.reactions != cur.reactions) && ![prev.reactions isEqualToString:cur.reactions]) ||
                                  ((prev.replyPreview != cur.replyPreview) && ![prev.replyPreview isEqualToString:cur.replyPreview]) ||
                                  ((prev.replyAuthor != cur.replyAuthor) && ![prev.replyAuthor isEqualToString:cur.replyAuthor]) ||
                                  ((prev.fwdFromName != cur.fwdFromName) && ![prev.fwdFromName isEqualToString:cur.fwdFromName]) ||
                                  prev.mediaType != cur.mediaType ||
                                  prev.photoId != cur.photoId ||
                                  prev.docId != cur.docId ||
                                  prev.date != cur.date ||
                                  prev.albumItems.count != cur.albumItems.count ||
                                  prev.outgoing != cur.outgoing;
            if (contentChanged) {
                cur.cachedLayoutWidth = 0.0f;
                cur.cachedAttrText = nil;
                cur.cachedBodyPlain = NO;
                cur.cachedAttrSource = nil;
                cur.cachedLinks = nil;
                [editedIps addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:0]];
            } else if (prev.readOutbox != cur.readOutbox || prev.mediaUnread != cur.mediaUnread) {
                [readIps addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:0]];
            }
        }
        if (sameIds) {
            if (editedIps.count == 0 && readIps.count == 0 && headerResetRows.count == 0) {
                /* Nothing changed in the visible message window; skip table churn. */
                if (oldFlags) free(oldFlags);
                [oldMsgs release];
                _suppressScrollTracking = NO;
                _animateLastOutgoing = NO;
                return;
            }
            [self invalidateRowOrigins];
            if (editedIps.count > 0 || headerResetRows.count > 0) {
                CGFloat w = _tableView.bounds.size.width;
                [_tableView beginUpdates];
                [_tableView endUpdates];
                for (NSIndexPath *ip in editedIps) {
                    MGMessageBubbleCell *cell = (MGMessageBubbleCell *)[_tableView cellForRowAtIndexPath:ip];
                    if ([cell isKindOfClass:[MGMessageBubbleCell class]]) {
                        MGMessageItem *m = [_messages objectAtIndex:(NSUInteger)ip.row];
                        [UIView transitionWithView:cell.contentView
                                          duration:0.22
                                           options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                                        animations:^{
                            [cell configureWithMessage:m width:w forceOutgoing:_isSavedMessages isGroupChat:(_isGroupChat && !_isBroadcastChannel)];
                        } completion:nil];
                        cell.contentView.transform = CGAffineTransformMakeScale(0.97f, 0.97f);
                        [MGAnimation springDuration:0.26 damping:0.78f velocity:0.4f animations:^{
                            cell.contentView.transform = CGAffineTransformIdentity;
                        } completion:nil];
                    }
                }
                for (NSNumber *rn in headerResetRows) {
                    NSIndexPath *ip = [NSIndexPath indexPathForRow:(NSInteger)rn.unsignedIntegerValue inSection:0];
                    MGMessageBubbleCell *cell = (MGMessageBubbleCell *)[_tableView cellForRowAtIndexPath:ip];
                    if ([cell isKindOfClass:[MGMessageBubbleCell class]]) {
                        MGMessageItem *m = [_messages objectAtIndex:rn.unsignedIntegerValue];
                        [cell configureWithMessage:m width:w forceOutgoing:_isSavedMessages isGroupChat:(_isGroupChat && !_isBroadcastChannel)];
                    }
                }
            }
            if (readIps.count > 0) {
                CGFloat w = _tableView.bounds.size.width;
                for (NSIndexPath *ip in readIps) {
                    MGMessageBubbleCell *cell = (MGMessageBubbleCell *)[_tableView cellForRowAtIndexPath:ip];
                    if ([cell isKindOfClass:[MGMessageBubbleCell class]]) {
                        MGMessageItem *m = [_messages objectAtIndex:(NSUInteger)ip.row];
                        CGAffineTransform curTr = cell.contentView.transform;
                        CGFloat curAlpha = cell.contentView.alpha;
                        [cell configureWithMessage:m width:w forceOutgoing:_isSavedMessages isGroupChat:(_isGroupChat && !_isBroadcastChannel)];
                        if (curAlpha < 0.99f || !CGAffineTransformIsIdentity(curTr)) {
                            cell.contentView.transform = curTr;
                            cell.contentView.alpha = curAlpha;
                        }
                    }
                }
            }
            animatedInsert = YES;
        } else {
            /* The 512-message window may have dropped oldest rows while new
               messages arrived at the tail. Animate it as delete-head + insert-tail. */
            NSInteger drop = -1;
            if (_messages.count > 1) {
                int firstNew = ((MGMessageItem *)[_messages objectAtIndex:0]).msgId;
                for (NSUInteger k = 1; k <= 6 && k < oldCount; ++k) {
                    if (((MGMessageItem *)[oldMsgs objectAtIndex:k]).msgId == firstNew) { drop = (NSInteger)k; break; }
                }
            }
            BOOL shiftOK = (drop > 0);
            if (shiftOK) {
                for (NSUInteger i = (NSUInteger)drop; i < oldCount; ++i) {
                    if (((MGMessageItem *)[oldMsgs objectAtIndex:i]).msgId !=
                        ((MGMessageItem *)[_messages objectAtIndex:(i - (NSUInteger)drop)]).msgId) {
                        shiftOK = NO;
                        break;
                    }
                }
            }
            if (shiftOK) {
                [self invalidateRowOrigins];
                NSMutableArray *delIps = [NSMutableArray array];
                for (NSInteger i = 0; i < drop; ++i) {
                    [delIps addObject:[NSIndexPath indexPathForRow:i inSection:0]];
                }
                NSMutableArray *insIps = [NSMutableArray array];
                for (NSUInteger i = oldCount - (NSUInteger)drop; i < _messages.count; ++i) {
                    [insIps addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:0]];
                }
                NSMutableArray *relIps = [NSMutableArray array];
                for (NSNumber *rn in headerResetRows) {
                    NSUInteger row = rn.unsignedIntegerValue;
                    if (row < oldCount - (NSUInteger)drop) {
                        [relIps addObject:[NSIndexPath indexPathForRow:(NSInteger)row inSection:0]];
                    }
                }
                [_tableView beginUpdates];
                [_tableView deleteRowsAtIndexPaths:delIps withRowAnimation:UITableViewRowAnimationFade];
                if (relIps.count > 0) {
                    [_tableView reloadRowsAtIndexPaths:relIps withRowAnimation:UITableViewRowAnimationNone];
                }
                if (insIps.count > 0) {
                    [_tableView insertRowsAtIndexPaths:insIps withRowAnimation:UITableViewRowAnimationNone];
                }
                [_tableView endUpdates];
                animatedInsert = YES;
                if (scroll) {
                    [self animateNewMessagesFromIndex:(_messages.count - (NSUInteger)drop)
                                          prevOffsetY:oldOffsetY
                                         fromComposer:_animateLastOutgoing];
                    _didInitialScroll = YES;
                    _isAtBottom = YES;
                    _unreadWhileScrolledUp = 0;
                    [self setScrollDownVisible:NO animated:YES];
                    [self updateDatePill];
                }
            } else {
                [self invalidateRowOrigins];
                [_tableView reloadData];
            }
        }
    } else if (canDiff && oldCount > _messages.count && (oldCount - _messages.count) <= 6) {
        NSMutableArray *deletedIps = [NSMutableArray array];
        NSMutableSet *curSet = [NSMutableSet setWithCapacity:_messages.count];
        for (MGMessageItem *m in _messages) [curSet addObject:[NSNumber numberWithInt:m.msgId]];
        for (NSUInteger i = 0; i < oldCount; ++i) {
            if (![curSet containsObject:[NSNumber numberWithInt:((MGMessageItem *)[oldMsgs objectAtIndex:i]).msgId]]) {
                [deletedIps addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:0]];
            }
        }
        if (deletedIps.count == (oldCount - _messages.count)) {
            [_tableView beginUpdates];
            [_tableView deleteRowsAtIndexPaths:deletedIps withRowAnimation:UITableViewRowAnimationFade];
            [_tableView endUpdates];
            animatedInsert = YES;
            [self updateInitialLoadingState];
        } else {
            [self invalidateRowOrigins];
            [_tableView reloadData];
        }
    } else {
        [self invalidateRowOrigins];
        [_tableView reloadData];
        if (wantAppearAnim && oldCount == 0 && _messages.count > 0 && _messages.count <= 6) {
            animatedInsert = YES;
            [self animateNewMessagesFromIndex:0 prevOffsetY:oldOffsetY fromComposer:_animateLastOutgoing];
            _didInitialScroll = YES;
            _isAtBottom = YES;
            _unreadWhileScrolledUp = 0;
            [self setScrollDownVisible:NO animated:YES];
            [self updateDatePill];
        }
    }
    if (oldFlags) free(oldFlags);
    [oldMsgs release];
    (void)animatedInsert;
    _suppressScrollTracking = NO;

    _lastDatePillMsgId = 0;
    _lastDatePillDayKey = -1;
    [self updateDatePill];
    [self updateInitialLoadingState];
    if (_preserveTopOnNextReload) {
        [_tableView layoutIfNeeded];
        CGFloat newContentH = _tableView.contentSize.height;
        _tableView.contentOffset = CGPointMake(_tableView.contentOffset.x,
                                               oldOffsetY + (newContentH - oldContentH));
        _preserveTopOnNextReload = NO;
    }
    if (_targetMessageId > 0 && _messages.count > 0) {
        for (NSUInteger r = 0; r < _messages.count; ++r) {
            MGMessageItem *it = [_messages objectAtIndex:r];
            BOOL hit = (it.msgId == _targetMessageId);
            if (!hit && it.albumItems.count > 1) {
                for (MGMessageItem *sub in it.albumItems) {
                    if (sub.msgId == _targetMessageId) { hit = YES; break; }
                }
            }
            if (hit) {
                _targetMessageId = 0;
                NSIndexPath *ip = [NSIndexPath indexPathForRow:(NSInteger)r inSection:0];
                [_tableView scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    MGMessageBubbleCell *cell = (MGMessageBubbleCell *)[_tableView cellForRowAtIndexPath:ip];
                    if ([cell isKindOfClass:[MGMessageBubbleCell class]]) {
                        [UIView animateWithDuration:0.18 animations:^{
                            cell.bubbleView.transform = CGAffineTransformMakeScale(1.04f, 1.04f);
                        } completion:^(BOOL fin) {
                            (void)fin;
                            [UIView animateWithDuration:0.18 animations:^{
                                cell.bubbleView.transform = CGAffineTransformIdentity;
                            }];
                        }];
                    }
                });
                _animateLastOutgoing = NO;
                return;
            }
        }
        if (_pendingJumpTargetId == 0 && _targetMessageId > 0) {
            int32_t wanted = _targetMessageId;
            _pendingJumpTargetId = wanted;
            [[MGSession shared] loadHistoryAroundMessageId:wanted forDialog:_dialog completion:^(NSString *error) {
                (void)error;
                if (_pendingJumpTargetId == wanted) _pendingJumpTargetId = 0;
                [self reloadMessagesScrollToBottom:NO];
            }];
            return;
        }
    }
    if (scroll && _messages.count > 0 && !animatedInsert) {
        [self scrollTableToBottomAnimated:_didInitialScroll];
        _didInitialScroll = YES;
        _isAtBottom = YES;
        _unreadWhileScrolledUp = 0;
        [self setScrollDownVisible:NO animated:YES];
        [self updateDatePill];
    } else if (!_didInitialScroll && _messages.count > 0) {
        _didInitialScroll = YES;
    }
    _animateLastOutgoing = NO;
}

- (void)animateNewMessagesFromIndex:(NSUInteger)firstNewRow prevOffsetY:(CGFloat)oldOffsetY fromComposer:(BOOL)fromComposer {
    if (_messages.count == 0 || firstNewRow >= _messages.count) return;
    [self stopSmoothScroll];
    _suppressScrollTracking = YES;
    [_tableView layoutIfNeeded];
    CGFloat newMaxY = [self trueBottomMaxOffsetY];
    CGFloat shiftY = MAX(0.0f, newMaxY - oldOffsetY);
    if (shiftY > _tableView.bounds.size.height * 0.75f) {
        /* User was scrolled far above the bottom and sent a message: smooth scroll down and animate the arriving rows on reveal. */
        for (NSUInteger i = firstNewRow; i < _messages.count; ++i) {
            MGMessageItem *nm = [_messages objectAtIndex:i];
            [_pendingAppearMsgIds addObject:[NSNumber numberWithInt:nm.msgId]];
        }
        _suppressScrollTracking = NO;
        [self scrollTableToBottomAnimated:YES];
        return;
    }

    /* Jump model offset to settled bottom so UITableView creates the new cells immediately, then slide everything smoothly up like Telegram ListView. */
    _tableView.contentOffset = CGPointMake(_tableView.contentOffset.x, newMaxY);
    [_tableView layoutIfNeeded];
    _suppressScrollTracking = NO;

    NSArray *visibleCells = [_tableView visibleCells];
    for (UITableViewCell *cell in visibleCells) {
        NSIndexPath *ip = [_tableView indexPathForCell:cell];
        if (!ip || ip.row < 0 || ip.row >= (NSInteger)_messages.count) continue;
        if (ip.row < (NSInteger)firstNewRow) {
            if (shiftY <= 0.5f) continue;
            CGFloat curTy = 0.0f;
            float curAlpha = 1.0f;
            CALayer *pres = (CALayer *)cell.contentView.layer.presentationLayer;
            if (pres && [cell.contentView.layer animationKeys].count > 0) {
                curTy = pres.transform.m42;
                curAlpha = pres.opacity;
            }
            [cell.contentView.layer removeAllAnimations];
            cell.contentView.transform = CGAffineTransformMakeTranslation(0.0f, curTy + shiftY);
            if (curAlpha < 0.99f) {
                cell.contentView.alpha = curAlpha;
            } else {
                cell.contentView.alpha = 1.0f;
            }
            if ([UIView respondsToSelector:@selector(animateWithDuration:delay:usingSpringWithDamping:initialSpringVelocity:options:animations:completion:)]) {
                [UIView animateWithDuration:0.36
                                      delay:0.0
                     usingSpringWithDamping:0.84f
                      initialSpringVelocity:0.35f
                                    options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                                 animations:^{
                                     cell.contentView.transform = CGAffineTransformIdentity;
                                 } completion:nil];
            } else {
                [UIView animateWithDuration:0.28
                                      delay:0.0
                                    options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                                 animations:^{
                                     cell.contentView.transform = CGAffineTransformIdentity;
                                 } completion:nil];
            }
        } else {
            [cell.contentView.layer removeAllAnimations];
            MGMessageItem *nm = [_messages objectAtIndex:(NSUInteger)ip.row];
            NSNumber *k = [NSNumber numberWithInt:nm.msgId];
            if ([_pendingAppearMsgIds containsObject:k]) {
                [_pendingAppearMsgIds removeObject:k];
            }
            BOOL isSend = (fromComposer && nm.outgoing);
            NSTimeInterval stagger = MIN(0.12, (NSTimeInterval)(ip.row - (NSInteger)firstNewRow) * 0.03);
            CGFloat startDY = isSend ? MAX(22.0f, shiftY + 14.0f) : 22.0f;
            CGFloat startDX = isSend ? -8.0f : 0.0f;
            if (MGIsReduceMotionEnabled()) {
                cell.contentView.alpha = 0.0f;
                cell.contentView.transform = CGAffineTransformIdentity;
            } else {
                cell.contentView.alpha = 0.0f;
                cell.contentView.transform = CGAffineTransformTranslate(CGAffineTransformMakeScale(0.92f, 0.92f), startDX, startDY);
            }
            if (stagger > 0.0 && !MGIsReduceMotionEnabled()) {
                [MGAnimation springUnclampedDuration:0.30
                                              delay:stagger
                                            damping:0.84f
                                           velocity:0.40f
                                         animations:^{
                    cell.contentView.alpha = 1.0f;
                    cell.contentView.transform = CGAffineTransformIdentity;
                } completion:nil];
            } else {
                [MGAnimation springDuration:0.30 damping:0.84f velocity:0.40f animations:^{
                    cell.contentView.alpha = 1.0f;
                    cell.contentView.transform = CGAffineTransformIdentity;
                } completion:nil];
            }
        }
    }
}

- (CGFloat)trueBottomMaxOffsetY {
    CGFloat minY = -_tableView.contentInset.top;
    if (_messages.count == 0) return minY;
    NSIndexPath *lastIp = [NSIndexPath indexPathForRow:(NSInteger)_messages.count - 1 inSection:0];
    CGRect lastRect = [_tableView rectForRowAtIndexPath:lastIp];
    CGFloat contentH = MAX(_tableView.contentSize.height, CGRectGetMaxY(lastRect));
    return MAX(minY, contentH + _tableView.contentInset.bottom - _tableView.bounds.size.height);
}

- (void)stopSmoothScroll {
    if (_smoothScrollLink) {
        [_smoothScrollLink invalidate];
        [_smoothScrollLink release];
        _smoothScrollLink = nil;
    }
}

- (void)onSmoothScrollTick:(CADisplayLink *)link {
    (void)link;
    if (!_tableView || _messages.count == 0) {
        [self stopSmoothScroll];
        return;
    }
    CGFloat targetY = [self trueBottomMaxOffsetY];
    _smoothScrollToY = targetY;
    double elapsed = CACurrentMediaTime() - _smoothScrollStart;
    double p = (_smoothScrollDuration > 0.0) ? MIN(1.0, MAX(0.0, elapsed / _smoothScrollDuration)) : 1.0;
    /* Cubic ease-out matching Telegram ListView smooth scroll */
    double inv = 1.0 - p;
    double ease = 1.0 - inv * inv * inv;
    CGFloat nextY = _smoothScrollFromY + (targetY - _smoothScrollFromY) * (CGFloat)ease;
    _suppressScrollTracking = YES;
    _tableView.contentOffset = CGPointMake(_tableView.contentOffset.x, nextY);
    _suppressScrollTracking = NO;
    [self updateDatePill];
    if (p >= 1.0) {
        _suppressScrollTracking = YES;
        _tableView.contentOffset = CGPointMake(_tableView.contentOffset.x, targetY);
        _suppressScrollTracking = NO;
        [self stopSmoothScroll];
        [MGLottieView resumeAnimations];
    }
}

- (void)scrollTableToBottomAnimated:(BOOL)animated {
    if (_messages.count == 0) return;
    [self stopSmoothScroll];
    _suppressScrollTracking = YES;
    [_tableView layoutIfNeeded];
    CGFloat maxY = [self trueBottomMaxOffsetY];
    CGFloat curY = _tableView.contentOffset.y;
    if (fabsf((float)(curY - maxY)) > 0.5f) {
        if (animated) {
            _smoothScrollFromY = curY;
            _smoothScrollToY = maxY;
            _smoothScrollStart = CACurrentMediaTime();
            _smoothScrollDuration = (fabsf((float)(maxY - curY)) > 400.0f) ? 0.38 : 0.30;
            [MGLottieView suspendAnimations];
            _smoothScrollLink = [[CADisplayLink displayLinkWithTarget:self selector:@selector(onSmoothScrollTick:)] retain];
            [_smoothScrollLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        } else {
            _tableView.contentOffset = CGPointMake(_tableView.contentOffset.x, maxY);
        }
    }
    _suppressScrollTracking = NO;
}

- (void)setScrollDownVisible:(BOOL)visible animated:(BOOL)animated {
    if (_scrollDownVisible == visible) return;
    _scrollDownVisible = visible;
    BOOL reduceMotion = MGIsReduceMotionEnabled();
    if (visible) {
        _scrollDownPill.hidden = NO;
        _scrollDownPill.transform = reduceMotion ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.25f, 0.25f);
        if (_unreadWhileScrolledUp > 0) {
            _scrollDownBadgeBg.hidden = NO;
            _scrollDownBadgeBg.transform = reduceMotion ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.25f, 0.25f);
        }
    }
    void (^apply)(void) = ^{
        _scrollDownPill.alpha = visible ? 1.0f : 0.0f;
        _scrollDownPill.transform = (visible || reduceMotion) ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.25f, 0.25f);
        BOOL showBadge = (visible && _unreadWhileScrolledUp > 0);
        _scrollDownBadgeBg.alpha = showBadge ? 1.0f : 0.0f;
        _scrollDownBadgeBg.transform = (showBadge || reduceMotion) ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.25f, 0.25f);
    };
    if (animated) {
        [MGAnimation springDuration:0.28 damping:0.82f velocity:0.45f animations:apply completion:^(BOOL finished) {
            (void)finished;
            if (!_scrollDownVisible) {
                _scrollDownPill.hidden = YES;
                _scrollDownPill.transform = CGAffineTransformIdentity;
                _scrollDownBadgeBg.hidden = YES;
                _scrollDownBadgeBg.transform = CGAffineTransformIdentity;
            }
        }];
    } else {
        apply();
        if (!visible) {
            _scrollDownPill.hidden = YES;
            _scrollDownPill.transform = CGAffineTransformIdentity;
            _scrollDownBadgeBg.hidden = YES;
            _scrollDownBadgeBg.transform = CGAffineTransformIdentity;
        }
    }
}

- (void)updateScrollDownButton {
    if (_unreadWhileScrolledUp > 0 && _scrollDownVisible) {
        BOOL wasHidden = _scrollDownBadgeBg.hidden;
        _scrollDownBadgeBg.hidden = NO;
        _scrollDownBadge.text = _unreadWhileScrolledUp > 99 ? @"99+" : [NSString stringWithFormat:@"%ld", (long)_unreadWhileScrolledUp];
        CGSize sz = [_scrollDownBadge.text sizeWithFont:_scrollDownBadge.font];
        CGFloat bw = MAX(20.0f, ceilf(sz.width) + 12.0f);
        CGFloat bh = 20.0f;
        CGRect pillFrame = _scrollDownPill.frame;
        _scrollDownBadgeBg.frame = CGRectMake(floorf(CGRectGetMidX(pillFrame) - bw * 0.5f),
                                              CGRectGetMinY(pillFrame) - bh - 4.0f,
                                              bw,
                                              bh);
        _scrollDownBadge.frame = _scrollDownBadgeBg.bounds;
        if (wasHidden) {
            if (MGIsReduceMotionEnabled()) {
                _scrollDownBadgeBg.alpha = 1.0f;
                _scrollDownBadgeBg.transform = CGAffineTransformIdentity;
            } else {
                _scrollDownBadgeBg.alpha = 0.0f;
                _scrollDownBadgeBg.transform = CGAffineTransformMakeScale(0.25f, 0.25f);
                [MGAnimation springDuration:0.28 damping:0.82f velocity:0.45f animations:^{
                    _scrollDownBadgeBg.alpha = 1.0f;
                    _scrollDownBadgeBg.transform = CGAffineTransformIdentity;
                } completion:nil];
            }
        }
    } else {
        if (!_scrollDownBadgeBg.hidden) {
            if (MGIsReduceMotionEnabled()) {
                _scrollDownBadgeBg.alpha = 0.0f;
                _scrollDownBadgeBg.hidden = YES;
            } else {
                [MGAnimation springDuration:0.24 damping:0.85f velocity:0.3f animations:^{
                    _scrollDownBadgeBg.alpha = 0.0f;
                    _scrollDownBadgeBg.transform = CGAffineTransformMakeScale(0.25f, 0.25f);
                } completion:^(BOOL finished) {
                    (void)finished;
                    if (_unreadWhileScrolledUp <= 0 || !_scrollDownVisible) {
                        _scrollDownBadgeBg.hidden = YES;
                        _scrollDownBadgeBg.transform = CGAffineTransformIdentity;
                    }
                }];
            }
        }
    }
}

- (void)onScrollToBottomTap {
    [MGPlatform triggerSelectionHaptic];
    [self scrollTableToBottomAnimated:YES];
    _isAtBottom = YES;
    _unreadWhileScrolledUp = 0;
    [self setScrollDownVisible:NO animated:YES];
    [self markLatestRead];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    (void)scrollView;
    _deferMessagesReload = YES;
    [[MGSession shared] setMediaDecodeSuspended:YES];
    [MGLottieView suspendAnimations];
    [self stopSmoothScroll];
    [self showDatePillAnimated];
    if ([_inputField isFirstResponder]) {
        [_inputField resignFirstResponder];
    }
    if (_emojiPanelHeight > 0.0f) {
        [self hideEmojiPanelAnimated:YES];
    }
    if (_botKeyboardHeight > 0.0f) {
        [self hideBotKeyboardAnimated:YES];
    }
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    (void)scrollView;
    _deferMessagesReload = decelerate;
    if (!decelerate) {
        [self scheduleHideDatePill];
        [[MGSession shared] setMediaDecodeSuspended:NO];
        [self flushDeferredMessagesReloadIfNeeded];
        [self flushDeferredMediaRefreshes];
        [self flushDeferredDialogUpdateIfNeeded];
        [self resumeVisibleMediaDownloadsIfNeeded];
        [MGLottieView resumeAnimations];
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    (void)scrollView;
    _deferMessagesReload = NO;
    [self scheduleHideDatePill];
    [[MGSession shared] setMediaDecodeSuspended:NO];
    [self flushDeferredMessagesReloadIfNeeded];
    [self flushDeferredMediaRefreshes];
    [self flushDeferredDialogUpdateIfNeeded];
    [self resumeVisibleMediaDownloadsIfNeeded];
    [MGLottieView resumeAnimations];
}

- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {
    (void)scrollView;
    [MGLottieView resumeAnimations];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (_suppressScrollTracking) return;
    CGFloat contentH = scrollView.contentSize.height;
    CGFloat minY = -scrollView.contentInset.top;
    CGFloat maxY = MAX(minY, contentH + scrollView.contentInset.bottom - scrollView.bounds.size.height);
    BOOL atBottom = (maxY - scrollView.contentOffset.y <= 80.0f);
    _isAtBottom = atBottom;
    if (atBottom) {
        if (_scrollDownVisible) {
            _unreadWhileScrolledUp = 0;
            [self setScrollDownVisible:NO animated:YES];
        }
    } else {
        if (!_scrollDownVisible) {
            [self setScrollDownVisible:YES animated:YES];
            [self updateScrollDownButton];
        }
    }
    if (fabsf((float)(scrollView.contentOffset.y - _lastTrackedScrollY)) >= 24.0f) {
        _lastTrackedScrollY = scrollView.contentOffset.y;
        [self updateDatePill];
    }
    CGFloat topThreshold = minY + 180.0f;
    if (scrollView.contentOffset.y < topThreshold && !_loadingOlder && _hasMoreHistory && _messages.count > 0) {
        [self loadOlderMessages];
    }
}

- (void)onKeyboardFrame:(NSNotification *)note {
    NSDictionary *ui = note.userInfo;
    CGRect endF = [[ui objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect conv = [self.view convertRect:endF fromView:nil];
    CGFloat nextH = MAX(0.0f, self.view.bounds.size.height - conv.origin.y);
    if (fabsf((float)(nextH - _keyboardHeight)) < 0.5f) return;
    _keyboardHeight = nextH;

    NSTimeInterval dur = 0.25;
    NSNumber *durNum = [ui objectForKey:UIKeyboardAnimationDurationUserInfoKey];
    if ([durNum respondsToSelector:@selector(doubleValue)] && [durNum doubleValue] > 0.01) {
        dur = [durNum doubleValue];
    }
    NSInteger curve = UIViewAnimationCurveEaseInOut;
    NSNumber *curveNum = [ui objectForKey:UIKeyboardAnimationCurveUserInfoKey];
    if ([curveNum respondsToSelector:@selector(integerValue)]) {
        curve = [curveNum integerValue];
    }
    UIViewAnimationOptions opts = (UIViewAnimationOptions)((curve << 16) | UIViewAnimationOptionBeginFromCurrentState);
    [UIView animateWithDuration:dur delay:0.0 options:opts animations:^{
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    } completion:nil];
}

- (void)updateSendButton {
    MGTheme *th = [MGTheme current];
    BOOL hasText = [_inputField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0;
    BOOL editing = (_editingMsg != nil);
    BOOL showPrimary = (hasText || editing);
    BOOL changed = (showPrimary != _showingSend);
    _showingSend = showPrimary;

    void (^apply)(void) = ^{
        if (editing) {
            _sendButton.backgroundColor = th.accentColor;
            [MGIconCatalog applyIcon:MGIconCheckmark size:18.0f color:[UIColor whiteColor] toButton:_sendButton];
        } else if (hasText) {
            _sendButton.backgroundColor = th.accentColor;
            [MGIconCatalog applyIcon:MGIconSend size:18.0f color:[UIColor whiteColor] toButton:_sendButton];
        } else {
            _sendButton.backgroundColor = [UIColor clearColor];
            MGIconKind icon = _roundVideoMode ? MGIconRoundVideo : MGIconMic;
            [MGIconCatalog applyIcon:icon size:21.0f color:th.secondaryTextColor toButton:_sendButton];
        }
        _sendButton.imageView.contentMode = UIViewContentModeCenter;
    };

    if (changed) {
        _sendButton.transform = CGAffineTransformMakeScale(0.70f, 0.70f);
        apply();
        [MGAnimation springDuration:0.30 damping:0.62f velocity:0.7f animations:^{
            _sendButton.transform = CGAffineTransformIdentity;
        } completion:nil];
    } else {
        apply();
    }
}

- (void)onTextChanged {
    [self updateSendButton];
    if (_isSavedMessages || _isBroadcastChannel) return;
    NSString *txt = _inputField.text;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (txt.length > 0) {
        if (now - _lastTypingSentAt >= 4.0) {
            _lastTypingSentAt = now;
            [[MGSession shared] sendTyping:1 forDialog:_dialog];
        }
    } else if (_lastTypingSentAt > 0.0) {
        _lastTypingSentAt = 0.0;
        [[MGSession shared] sendTyping:6 forDialog:_dialog];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    (void)textField;
    [self onSendTap];
    return YES;
}

- (void)startReplyToMessage:(MGMessageItem *)msg {
    if (!msg || _isReadOnly) return;
    [MGPlatform triggerSelectionHaptic];
    if (_editingMsg) {
        [_editingMsg release];
        _editingMsg = nil;
        [self updateSendButton];
    }
    [_replyingToMsg release];
    _replyingToMsg = [msg retain];

    NSString *author = msg.senderName.length ? msg.senderName : (msg.outgoing ? MGLoc(@"Common.You") : _dialog.title);
    _replyGlassAuthor.text = author.length ? author : MGLoc(@"Common.Reply");

    NSString *body = msg.text.length ? msg.text : @"";
    if (!body.length) {
        if (msg.mediaType == 1) body = @"[Photo]";
        else if (msg.mediaType == 2) body = @"[Video]";
        else if (msg.mediaType == 4) body = @"[Sticker]";
        else if (msg.mediaType == 5) body = @"[GIF]";
        else if (msg.mediaType == 6) body = @"[Voice message]";
        else if (msg.mediaType == 7) body = @"[Audio]";
        else if (msg.mediaType == 8) body = @"[Video message]";
        else if (msg.docFileName.length) body = msg.docFileName;
        else body = @"[Media]";
    }
    _replyGlassText.text = body;
    _replyGlass.hidden = NO;
    [UIView animateWithDuration:0.22 animations:^{
        _replyGlass.alpha = 1.0f;
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    }];
    [_inputField becomeFirstResponder];
}

- (void)startEditMessage:(MGMessageItem *)msg {
    if (!msg || !msg.text.length || msg.msgId <= 0) return;
    [MGPlatform triggerSelectionHaptic];
    [_replyingToMsg release];
    _replyingToMsg = nil;
    [_editingMsg release];
    _editingMsg = [msg retain];

    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    _replyGlassAuthor.text = ru ? @"Редактирование" : @"Edit Message";
    _replyGlassText.text = msg.text;
    _inputField.text = msg.text;
    [self updateSendButton];
    _replyGlass.hidden = NO;
    [UIView animateWithDuration:0.22 animations:^{
        _replyGlass.alpha = 1.0f;
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    }];
    [_inputField becomeFirstResponder];
}

- (void)onCancelReplyTap {
    if (!_replyingToMsg && !_editingMsg) return;
    BOOL wasEditing = (_editingMsg != nil);
    [MGPlatform triggerSelectionHaptic];
    [_replyingToMsg release];
    _replyingToMsg = nil;
    [_editingMsg release];
    _editingMsg = nil;
    if (wasEditing) {
        _inputField.text = _loadedDraft.length ? _loadedDraft : @"";
        [self updateSendButton];
    }
    [UIView animateWithDuration:0.20 animations:^{
        _replyGlass.alpha = 0.0f;
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    } completion:^(BOOL finished) {
        (void)finished;
        if (!_replyingToMsg && !_editingMsg) _replyGlass.hidden = YES;
    }];
}

- (void)scrollToMessageId:(int32_t)targetId {
    if (targetId <= 0) return;
    for (NSUInteger i = 0; i < _messages.count; ++i) {
        MGMessageItem *m = [_messages objectAtIndex:i];
        BOOL match = (m.msgId == targetId);
        if (!match && m.albumItems.count > 1) {
            for (MGMessageItem *sub in m.albumItems) {
                if (sub.msgId == targetId) { match = YES; break; }
            }
        }
        if (match) {
            [MGPlatform triggerSelectionHaptic];
            NSIndexPath *ip = [NSIndexPath indexPathForRow:(NSInteger)i inSection:0];
            [_tableView scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                MGMessageBubbleCell *cell = (MGMessageBubbleCell *)[_tableView cellForRowAtIndexPath:ip];
                if ([cell isKindOfClass:[MGMessageBubbleCell class]]) {
                    [UIView animateWithDuration:0.18 animations:^{
                        cell.bubbleView.transform = CGAffineTransformMakeScale(1.04f, 1.04f);
                    } completion:^(BOOL fin) {
                        (void)fin;
                        [UIView animateWithDuration:0.18 animations:^{
                            cell.bubbleView.transform = CGAffineTransformIdentity;
                        }];
                    }];
                }
            });
            return;
        }
    }
    if (_pendingJumpTargetId == targetId) return;
    _pendingJumpTargetId = targetId;
    _targetMessageId = targetId;
    [[MGSession shared] loadHistoryAroundMessageId:targetId forDialog:_dialog completion:^(NSString *error) {
        if (_pendingJumpTargetId == targetId) _pendingJumpTargetId = 0;
        if (error.length) {
            [self showToastMessage:error];
            return;
        }
        [self reloadMessagesScrollToBottom:NO];
    }];
}

- (void)messageCell:(MGMessageBubbleCell *)cell didTapReplyForMessage:(MGMessageItem *)msg {
    (void)cell;
    if (msg && msg.replyToMsgId > 0) {
        [self scrollToMessageId:msg.replyToMsgId];
    }
}

- (void)messageCell:(MGMessageBubbleCell *)cell didSwipeToReplyMessage:(MGMessageItem *)msg {
    (void)cell;
    if (msg) {
        [self startReplyToMessage:msg];
    }
}

- (void)messageCell:(MGMessageBubbleCell *)cell didTapGroupAvatarForMessage:(MGMessageItem *)msg {
    (void)cell;
    if (!msg || msg.fromId == 0) return;
    [MGPlatform triggerSelectionHaptic];
    MGDialogItem *peer = [[MGSession shared] peerDialogForId:msg.fromId
                                                    peerType:1
                                               fallbackTitle:msg.senderName];
    if (!peer) return;
    MGProfileViewController *vc = [[MGProfileViewController alloc] initWithDialog:peer];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}

- (void)messageCell:(MGMessageBubbleCell *)cell didTapForwardedFromForMessage:(MGMessageItem *)msg {
    (void)cell;
    if (!msg) return;
    [MGPlatform triggerSelectionHaptic];
    if (msg.fwdFromId == 0) {
        [self showToastMessage:MGLoc(@"Chat.ForwardedHidden")];
        return;
    }
    MGDialogItem *peer = [[MGSession shared] peerDialogForId:msg.fwdFromId
                                                    peerType:msg.fwdFromType
                                               fallbackTitle:msg.fwdFromName];
    if (!peer) return;
    if (peer.peerType == 2 || peer.peerType == 3) {
        MGChatViewController *vc = [[MGChatViewController alloc] initWithDialog:peer targetMessageId:msg.fwdChannelPost];
        [self.navigationController pushViewController:vc animated:YES];
        [vc release];
    } else {
        MGProfileViewController *vc = [[MGProfileViewController alloc] initWithDialog:peer];
        [self.navigationController pushViewController:vc animated:YES];
        [vc release];
    }
}

- (void)onSendTap {
    NSString *txt = [_inputField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!txt.length && !_editingMsg) {
        /* Tap on mic/video icon when text is empty toggles Voice <-> Video Message mode like Telegram */
        [MGPlatform triggerSelectionHaptic];
        _roundVideoMode = !_roundVideoMode;
        MGTheme *th = [MGTheme current];
        MGIconKind icon = _roundVideoMode ? MGIconRoundVideo : MGIconMic;
        [UIView animateWithDuration:0.12 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
            _sendButton.transform = CGAffineTransformMakeScale(0.35f, 0.35f);
        } completion:^(BOOL finished) {
            (void)finished;
            _sendButton.backgroundColor = [UIColor clearColor];
            [MGIconCatalog applyIcon:icon size:21.0f color:th.secondaryTextColor toButton:_sendButton];
            [MGAnimation springDuration:0.32 damping:0.65f velocity:0.6f animations:^{
                _sendButton.transform = CGAffineTransformIdentity;
            } completion:nil];
        }];
        return;
    }
    [MGPlatform triggerImpactHaptic];
    if (_editingMsg) {
        int32_t editId = _editingMsg.msgId;
        [_editingMsg release];
        _editingMsg = nil;
        [_replyingToMsg release];
        _replyingToMsg = nil;
        _inputField.text = _loadedDraft.length ? _loadedDraft : @"";
        _lastTypingSentAt = 0.0;
        [UIView animateWithDuration:0.20 animations:^{
            _replyGlass.alpha = 0.0f;
            [self.view setNeedsLayout];
            [self.view layoutIfNeeded];
        } completion:^(BOOL finished) {
            (void)finished;
            if (!_replyingToMsg && !_editingMsg) _replyGlass.hidden = YES;
        }];
        [self updateSendButton];
        [self hideEmojiPanelAnimated:YES];
        [[MGSession shared] editMessageId:editId text:txt inDialog:_dialog completion:^(NSString *error) {
            if (error.length) {
                [MGAlertSheet showInfoTitle:MGLoc(@"Common.Error")
                                    message:error
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view];
            }
        }];
        return;
    }
    _animateLastOutgoing = YES;
    _isAtBottom = YES;
    _inputField.text = @"";
    _lastTypingSentAt = 0.0;
    int32_t replyId = _replyingToMsg ? _replyingToMsg.msgId : 0;
    [self onCancelReplyTap];
    [self updateSendButton];
    [self hideEmojiPanelAnimated:YES];
    if (_loadedDraft.length > 0) {
        [_loadedDraft release];
        _loadedDraft = [@"" copy];
        [[MGSession shared] saveDraft:@"" forDialog:_dialog replyToMsgId:0 completion:nil];
    }
    [[MGSession shared] sendMessage:txt toDialog:_dialog replyTo:replyId completion:nil];
}

- (void)onSendLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateBegan) {
        NSString *txt = [_inputField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (txt.length || _editingMsg) return;
        [MGPlatform triggerImpactHaptic];
        BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
        NSString *hint = _roundVideoMode
            ? (ru ? @"Удерживайте для записи видеосообщения" : @"Hold to record video message")
            : (ru ? @"Удерживайте для записи голосового сообщения" : @"Hold to record voice message");
        [self showToastMessage:hint];
    }
}

#pragma mark - Emoji / stickers panel

- (void)onEmojiTap {
    [MGPlatform triggerSelectionHaptic];
    if (_emojiPanelHeight > 0.0f) {
        [self hideEmojiPanelAnimated:YES];
        [_inputField becomeFirstResponder];
        return;
    }
    if (_botKeyboardHeight > 0.0f) [self hideBotKeyboardAnimated:NO];
    [_inputField resignFirstResponder];
    _keyboardHeight = 0.0f;
    [self buildEmojiPanelIfNeeded];
    [[MGSession shared] loadStickerDocsIfNeeded];
    [_emojiPanel reloadMediaContent];
    _emojiPanel.hidden = NO;
    _emojiPanelHeight = (self.view.bounds.size.width <= 320.0f) ? 268.0f : 292.0f;
    [MGIconCatalog applyIcon:MGIconKeyboard size:20.0f color:[MGTheme current].accentColor toButton:_emojiButton];
    [MGAnimation springDuration:0.32 damping:0.84f velocity:0.3f animations:^{
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    } completion:nil];
}

- (void)hideEmojiPanelAnimated:(BOOL)animated {
    [MGIconCatalog applyIcon:MGIconEmoji size:20.0f color:[MGTheme current].secondaryTextColor toButton:_emojiButton];
    if (_emojiPanelHeight <= 0.0f) {
        _emojiPanel.hidden = YES;
        return;
    }
    _emojiPanelHeight = 0.0f;
    void (^finish)(BOOL) = ^(BOOL finished) {
        (void)finished;
        if (_emojiPanelHeight <= 0.0f) {
            _emojiPanel.hidden = YES;
            [_emojiPanel purgeMemoryCache];
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.22 animations:^{
            [self.view setNeedsLayout];
            [self.view layoutIfNeeded];
        } completion:finish];
    } else {
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
        finish(YES);
    }
}

- (void)buildEmojiPanelIfNeeded {
    if (_emojiPanel) return;
    _emojiPanel = [[MGEmojiPanelView alloc] initWithFrame:CGRectZero];
    _emojiPanel.hidden = YES;
    __block MGChatViewController *bself = self;
    _emojiPanel.onPickEmoji = ^(NSString *emoji) {
        if (!bself || !emoji.length) return;
        NSString *cur = bself->_inputField.text ? bself->_inputField.text : @"";
        bself->_inputField.text = [cur stringByAppendingString:emoji];
        [bself onTextChanged];
    };
    _emojiPanel.onTapBackspace = ^{
        if (!bself) return;
        NSString *cur = bself->_inputField.text;
        if (cur.length == 0) return;
        NSRange rng = [cur rangeOfComposedCharacterSequenceAtIndex:(cur.length - 1)];
        bself->_inputField.text = [cur substringToIndex:rng.location];
        [bself onTextChanged];
    };
    _emojiPanel.onPickSticker = ^(MGMessageItem *sticker) {
        if (!bself || !sticker) return;
        bself->_animateLastOutgoing = YES;
        bself->_isAtBottom = YES;
        [[MGSession shared] sendExistingDocument:sticker caption:@"" toDialog:bself->_dialog completion:nil];
    };
    _emojiPanel.onPickGIF = ^(MGMessageItem *gif) {
        if (!bself || !gif) return;
        NSString *cap = [bself->_inputField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        bself->_animateLastOutgoing = YES;
        bself->_isAtBottom = YES;
        if (cap.length) {
            bself->_inputField.text = @"";
            [bself updateSendButton];
        }
        [[MGSession shared] sendExistingDocument:gif caption:cap toDialog:bself->_dialog completion:nil];
    };
    [self.view addSubview:_emojiPanel];
}

#pragma mark - Bot reply keyboard markup

- (void)onBotKeyboardToggleTap {
    [MGPlatform triggerSelectionHaptic];
    if (_botKeyboardHeight > 0.0f) {
        [self hideBotKeyboardAnimated:YES];
        return;
    }
    if (!_activeReplyKeyboardMsg) return;
    if (_emojiPanelHeight > 0.0f) [self hideEmojiPanelAnimated:NO];
    [_inputField resignFirstResponder];
    _keyboardHeight = 0.0f;
    [self buildBotKeyboardPanelIfNeeded];
    [self reloadBotKeyboardContent];
    NSArray *rows = [_activeReplyKeyboardMsg markupRows];
    CGFloat desired = 16.0f + (CGFloat)rows.count * 46.0f;
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self.view];
    _botKeyboardHeight = MIN(250.0f, MAX(110.0f, desired)) + safe.bottom;
    _botKeyboardPanel.hidden = NO;
    [MGIconCatalog applyIcon:MGIconKeyboard size:20.0f color:[MGTheme current].accentColor toButton:_botToggleBtn];
    [UIView animateWithDuration:0.24 animations:^{
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    }];
}

- (void)hideBotKeyboardAnimated:(BOOL)animated {
    [MGIconCatalog applyIcon:MGIconKeyboard size:20.0f color:[MGTheme current].secondaryTextColor toButton:_botToggleBtn];
    if (_botKeyboardHeight <= 0.0f) {
        _botKeyboardPanel.hidden = YES;
        return;
    }
    _botKeyboardHeight = 0.0f;
    void (^finish)(BOOL) = ^(BOOL finished) {
        (void)finished;
        if (_botKeyboardHeight <= 0.0f) _botKeyboardPanel.hidden = YES;
    };
    if (animated) {
        [UIView animateWithDuration:0.22 animations:^{
            [self.view setNeedsLayout];
            [self.view layoutIfNeeded];
        } completion:finish];
    } else {
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
        finish(YES);
    }
}

- (void)buildBotKeyboardPanelIfNeeded {
    if (_botKeyboardPanel) return;
    MGTheme *th = [MGTheme current];
    _botKeyboardPanel = [[UIView alloc] initWithFrame:CGRectZero];
    _botKeyboardPanel.backgroundColor = th.surfaceColor;
    _botKeyboardPanel.hidden = YES;
    [self.view addSubview:_botKeyboardPanel];

    UIView *line = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    line.tag = 950;
    line.backgroundColor = th.separatorColor;
    [_botKeyboardPanel addSubview:line];

    _botKeyboardScroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
    _botKeyboardScroll.showsHorizontalScrollIndicator = NO;
    [_botKeyboardPanel addSubview:_botKeyboardScroll];
}

- (void)reloadBotKeyboardContent {
    [self buildBotKeyboardPanelIfNeeded];
    for (UIView *v in [NSArray arrayWithArray:_botKeyboardScroll.subviews]) [v removeFromSuperview];
    MGTheme *th = [MGTheme current];
    NSArray *rows = [_activeReplyKeyboardMsg markupRows];
    NSMutableArray *flat = [NSMutableArray array];
    CGFloat panelW = self.view.bounds.size.width;
    if (panelW < 100.0f) panelW = 320.0f;
    CGFloat pad = 8.0f;
    CGFloat gap = 6.0f;
    CGFloat ry = 8.0f;
    for (NSArray *row in rows) {
        CGFloat availW = panelW - pad * 2.0f - gap * (CGFloat)(row.count > 0 ? row.count - 1 : 0);
        CGFloat btnW = floorf(availW / (CGFloat)MAX(1u, row.count));
        CGFloat rx = pad;
        for (NSUInteger c = 0; c < row.count; ++c) {
            MGBotButtonItem *item = [row objectAtIndex:c];
            CGFloat w = (c == row.count - 1) ? (panelW - pad - rx) : btnW;
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.frame = CGRectMake(rx, ry, w, 40.0f);
            btn.tag = (NSInteger)flat.count;
            btn.layer.cornerRadius = 10.0f;
            btn.layer.masksToBounds = YES;
            btn.titleLabel.font = [MGPlatform systemFontOfSize:14.5f semibold:YES];
            btn.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
            btn.titleEdgeInsets = UIEdgeInsetsMake(0.0f, 6.0f, 0.0f, 6.0f);
            [btn setTitle:item.text forState:UIControlStateNormal];

            UIColor *bg = th.isDark ? [UIColor colorWithWhite:1.0f alpha:0.12f] : [UIColor colorWithWhite:0.0f alpha:0.06f];
            UIColor *fg = th.primaryTextColor;
            if (item.style == 1) { bg = th.accentColor; fg = [UIColor whiteColor]; }
            else if (item.style == 2) { bg = th.destructiveColor; fg = [UIColor whiteColor]; }
            else if (item.style == 3) { bg = [UIColor colorWithRed:0.20f green:0.72f blue:0.34f alpha:1.0f]; fg = [UIColor whiteColor]; }
            btn.backgroundColor = bg;
            [btn setTitleColor:fg forState:UIControlStateNormal];
            [btn addTarget:self action:@selector(onBotReplyKeyboardBtnTap:) forControlEvents:UIControlEventTouchUpInside];
            [_botKeyboardScroll addSubview:btn];
            [flat addObject:item];
            rx += w + gap;
        }
        ry += 40.0f + gap;
    }
    [_botReplyKeyboardBtns release];
    _botReplyKeyboardBtns = [flat copy];
    _botKeyboardScroll.contentSize = CGSizeMake(panelW, ry + 8.0f);
}

- (void)onBotReplyKeyboardBtnTap:(UIButton *)btn {
    NSInteger idx = btn.tag;
    if (idx < 0 || idx >= (NSInteger)_botReplyKeyboardBtns.count) return;
    MGBotButtonItem *item = [_botReplyKeyboardBtns objectAtIndex:(NSUInteger)idx];
    [MGPlatform triggerImpactHaptic];

    if ([item.kind isEqualToString:@"w"] && item.payload.length) {
        [self messageCell:nil didTapLink:item.payload];
        return;
    }
    if ([item.kind isEqualToString:@"h"]) {
        [self showToastMessage:MGLoc(@"Bot.PhoneUnavailable")];
        return;
    }
    if ([item.kind isEqualToString:@"g"] || [item.kind isEqualToString:@"l"] || [item.kind isEqualToString:@"r"]) {
        [self showToastMessage:MGLoc(@"Bot.LocationUnavailable")];
        return;
    }
    if (item.text.length > 0) {
        _animateLastOutgoing = YES;
        _isAtBottom = YES;
        [[MGSession shared] sendMessage:item.text toDialog:_dialog replyTo:0 completion:nil];
        if (([_activeReplyKeyboardMsg replyMarkupFlags] & 2u) != 0) {
            [self hideBotKeyboardAnimated:YES];
        }
    }
}

- (void)reloadEmojiPanelContent {
    [self buildEmojiPanelIfNeeded];
    [_emojiPanel reloadMediaContent];
}

- (void)onAttachTap {
    [MGPlatform triggerSelectionHaptic];
    [_inputField resignFirstResponder];
    [self hideEmojiPanelAnimated:YES];
    BOOL hasCamera = [UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera];
    NSArray *contacts = [[MGSession shared] cachedContacts];
    MGAttachmentSheet *sheet = [MGAttachmentSheet presentInView:self.view
                                                      hasCamera:hasCamera
                                                       contacts:contacts];
    sheet.onPickImage = ^(UIImage *image, NSString *caption) {
        if (!image) return;
        UIImage *scaled = [self downscalePhoto:image maxDimension:2560.0f];
        NSData *jpeg = UIImageJPEGRepresentation(scaled, 0.92f);
        if (!jpeg.length) return;
        NSString *cap = caption.length ? caption : [_inputField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!caption.length && _inputField.text.length) {
            _inputField.text = @"";
            [self updateSendButton];
        }
        _animateLastOutgoing = YES;
        _isAtBottom = YES;
        [[MGSession shared] sendPhotoData:jpeg caption:cap toDialog:_dialog completion:nil];
    };
    sheet.onPickVideoPath = ^(NSString *path, NSString *caption) {
        if (!path.length) return;
        if (caption.length) _inputField.text = caption;
        [self sendVideoAtPath:path];
    };
    sheet.onPickFilePath = ^(NSString *path, BOOL asRawFile, NSString *caption) {
        if (!path.length) return;
        if (caption.length) _inputField.text = caption;
        [self sendFileAtPath:path asRawFile:asRawFile];
    };
    sheet.onPickSystemFiles = ^{
        [self presentSystemDocumentPicker];
    };
    sheet.onPickRawMedia = ^{
        [self presentRawMediaFilePicker];
    };
    sheet.onPickCamera = ^{
        [self presentCameraPicker];
    };
    sheet.onPickSystemLibrary = ^{
        [self presentMediaPickerForVideo:NO];
    };
    sheet.onPickContact = ^(MGDialogItem *contact, NSString *caption) {
        (void)caption;
        if (!contact) return;
        NSMutableString *txt = [NSMutableString string];
        if (contact.title.length) [txt appendString:contact.title];
        if (contact.phone.length) {
            if (txt.length) [txt appendString:@"\n"];
            [txt appendString:contact.phone];
        }
        if (contact.username.length) {
            if (txt.length) [txt appendString:@"\n"];
            [txt appendFormat:@"@%@", contact.username];
        }
        if (!txt.length) return;
        _animateLastOutgoing = YES;
        _isAtBottom = YES;
        [[MGSession shared] sendMessage:txt toDialog:_dialog replyTo:0 completion:nil];
    };
}

- (void)presentContactPicker {
    MGContactsViewController *contacts = [[MGContactsViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:contacts];
    nav.navigationBarHidden = YES;
    [self presentViewController:nav animated:YES completion:nil];
    [contacts release];
    [nav release];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (sheet.tag == 9002) {
        MGMessageItem *msg = [[_actionMenuMsg retain] autorelease];
        [_actionMenuMsg release];
        _actionMenuMsg = nil;
        if (!msg || buttonIndex == sheet.cancelButtonIndex) return;
        if (buttonIndex == sheet.destructiveButtonIndex) {
            [self disintegrateAndDeleteMessage:msg];
            return;
        }
        NSString *btnTitle = [sheet buttonTitleAtIndex:buttonIndex];
        if ([btnTitle isEqualToString:MGLoc(@"Common.Reply")]) {
            [self startReplyToMessage:msg];
        } else if ([btnTitle isEqualToString:MGLoc(@"Common.Copy")] && msg.text.length > 0) {
            [UIPasteboard generalPasteboard].string = msg.text;
            [self showToastMessage:MGLoc(@"Bot.Copied")];
        } else if ([btnTitle isEqualToString:MGLoc(@"Chat.PinMessage")] || [btnTitle isEqualToString:MGLoc(@"Chat.UnpinMessage")]) {
            BOOL unpin = [btnTitle isEqualToString:MGLoc(@"Chat.UnpinMessage")];
            _pinnedBarDismissed = NO;
            [[MGSession shared] pinMessageId:msg.msgId inDialog:_dialog unpin:unpin completion:^(NSString *error) {
                if (error.length) {
                    [self showToastMessage:error];
                } else {
                    [self refreshPinnedMessages];
                }
            }];
        }
    }
}

- (void)presentCameraPicker {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) {
        [MGAlertSheet showInfoTitle:MGLoc(@"Attach.Unavailable")
                            message:MGLoc(@"Attach.CameraUnavailable")
                            okTitle:MGLoc(@"Common.OK")
                             inView:self.view];
        return;
    }
    _pickerForVideo = NO;
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypeCamera;
    picker.delegate = self;
    picker.mediaTypes = [NSArray arrayWithObject:@"public.image"];
    [self presentViewController:picker animated:YES completion:nil];
    [picker release];
}

- (void)presentMediaPickerForVideo:(BOOL)video {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) {
        [MGAlertSheet showInfoTitle:MGLoc(@"Attach.Unavailable")
                            message:MGLoc(@"Attach.LibraryUnavailable")
                            okTitle:MGLoc(@"Common.OK")
                             inView:self.view];
        return;
    }
    _pickerForVideo = video;
    _pickingRawFile = NO;
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.delegate = self;
    if (video) {
        picker.mediaTypes = [NSArray arrayWithObject:@"public.movie"];
        picker.videoQuality = UIImagePickerControllerQualityTypeHigh;
        if ([picker respondsToSelector:@selector(setVideoExportPreset:)]) {
            @try {
                [picker setValue:@"AVAssetExportPresetPassthrough" forKey:@"videoExportPreset"];
            } @catch (NSException *ex) { (void)ex; }
        }
    } else {
        picker.mediaTypes = [NSArray arrayWithObject:@"public.image"];
    }
    [self presentViewController:picker animated:YES completion:nil];
    [picker release];
}

- (void)presentRawMediaFilePicker {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) {
        [MGAlertSheet showInfoTitle:MGLoc(@"Attach.Unavailable")
                            message:MGLoc(@"Attach.LibraryUnavailable")
                            okTitle:MGLoc(@"Common.OK")
                             inView:self.view];
        return;
    }
    _pickerForVideo = NO;
    _pickingRawFile = YES;
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.delegate = self;
    picker.mediaTypes = [NSArray arrayWithObjects:@"public.image", @"public.movie", nil];
    picker.videoQuality = UIImagePickerControllerQualityTypeHigh;
    if ([picker respondsToSelector:@selector(setVideoExportPreset:)]) {
        @try {
            [picker setValue:@"AVAssetExportPresetPassthrough" forKey:@"videoExportPreset"];
        } @catch (NSException *ex) { (void)ex; }
    }
    [self presentViewController:picker animated:YES completion:nil];
    [picker release];
}

- (void)presentSystemDocumentPicker {
    Class pickerCls = NSClassFromString(@"UIDocumentPickerViewController");
    if (!pickerCls) {
        [self showToastMessage:MGLoc(@"Attach.Unavailable")];
        return;
    }
    @try {
        NSArray *types = [NSArray arrayWithObjects:@"public.item", @"public.data", @"public.content", @"public.image", @"public.movie", nil];
        id picker = [[pickerCls alloc] initWithDocumentTypes:types inMode:UIDocumentPickerModeImport];
        [picker setDelegate:self];
        [self presentViewController:picker animated:YES completion:nil];
        [picker release];
    } @catch (NSException *ex) {
        (void)ex;
        [MGAlertSheet showInfoTitle:MGLoc(@"Attach.File")
                            message:MGLoc(@"Attach.Unavailable")
                            okTitle:MGLoc(@"Common.OK")
                             inView:self.view];
    }
}

- (void)presentFilePicker {
    MGFilePickerController *fp = [[[MGFilePickerController alloc] initWithStyle:UITableViewStyleGrouped] autorelease];
    fp.title = MGLoc(@"Attach.File");
    fp.onPick = ^(NSString *path) {
        [self dismissViewControllerAnimated:YES completion:^{
            [self sendFileAtPath:path asRawFile:YES];
        }];
    };
    fp.onPickRawMedia = ^{
        [self dismissViewControllerAnimated:YES completion:^{
            [self presentRawMediaFilePicker];
        }];
    };
    fp.onPickSystemFiles = ^{
        [self dismissViewControllerAnimated:YES completion:^{
            [self presentSystemDocumentPicker];
        }];
    };
    UINavigationController *nav = [[[UINavigationController alloc] initWithRootViewController:fp] autorelease];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)importPickedFileURL:(NSURL *)url {
    if (!url) return;
    BOOL scoped = NO;
    if ([url respondsToSelector:@selector(startAccessingSecurityScopedResource)]) {
        scoped = [url startAccessingSecurityScopedResource];
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *name = [url lastPathComponent];
    if (!name.length) name = @"file";
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"MGPickedFiles"];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *dst = [dir stringByAppendingPathComponent:name];
    if ([fm fileExistsAtPath:dst]) {
        NSString *base = [name stringByDeletingPathExtension];
        NSString *ext = [name pathExtension];
        NSInteger n = 2;
        do {
            NSString *cand = ext.length
                ? [NSString stringWithFormat:@"%@ (%ld).%@", base, (long)n, ext]
                : [NSString stringWithFormat:@"%@ (%ld)", base, (long)n];
            dst = [dir stringByAppendingPathComponent:cand];
            n++;
        } while ([fm fileExistsAtPath:dst] && n < 999);
    }
    NSError *err = nil;
    BOOL ok = [fm copyItemAtPath:[url path] toPath:dst error:&err];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (ok) {
        [self sendFileAtPath:dst asRawFile:YES];
    } else {
        [MGAlertSheet showInfoTitle:MGLoc(@"Common.Error")
                            message:(err.localizedDescription ? err.localizedDescription : MGLoc(@"Attach.Unavailable"))
                            okTitle:MGLoc(@"Common.OK")
                             inView:self.view];
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray *)urls {
    (void)controller;
    NSURL *url = urls.count > 0 ? [urls objectAtIndex:0] : nil;
    [self importPickedFileURL:url];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    (void)controller;
    [self importPickedFileURL:url];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    (void)controller;
}

- (void)sendFileAtPath:(NSString *)path {
    [self sendFileAtPath:path asRawFile:NO];
}

- (void)sendFileAtPath:(NSString *)path asRawFile:(BOOL)rawFile {
    if (!path) return;
    NSString *name = [path lastPathComponent];
    NSString *ext = [[name pathExtension] lowercaseString];
    if (!rawFile && ([ext isEqualToString:@"mp4"] || [ext isEqualToString:@"m4v"] || [ext isEqualToString:@"mov"])) {
        [self sendVideoAtPath:path];
        return;
    }
    uint8_t kind = 3;
    if (!rawFile && [ext isEqualToString:@"gif"]) kind = 5;
    else if (!rawFile && ([ext isEqualToString:@"mp3"] || [ext isEqualToString:@"m4a"] ||
                          [ext isEqualToString:@"wav"] || [ext isEqualToString:@"ogg"] ||
                          [ext isEqualToString:@"oga"] || [ext isEqualToString:@"aac"])) kind = 7;
    NSString *mime = @"application/octet-stream";
    if ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"]) mime = @"image/jpeg";
    else if ([ext isEqualToString:@"png"]) mime = @"image/png";
    else if ([ext isEqualToString:@"gif"]) mime = @"image/gif";
    else if ([ext isEqualToString:@"mp4"] || [ext isEqualToString:@"m4v"] || [ext isEqualToString:@"mov"]) mime = @"video/mp4";
    else if ([ext isEqualToString:@"mp3"]) mime = @"audio/mpeg";
    else if ([ext isEqualToString:@"m4a"]) mime = @"audio/mp4";
    else if ([ext isEqualToString:@"wav"]) mime = @"audio/x-wav";
    else if ([ext isEqualToString:@"ogg"] || [ext isEqualToString:@"oga"]) mime = @"audio/ogg";
    else if ([ext isEqualToString:@"aac"]) mime = @"audio/aac";
    else if ([ext isEqualToString:@"pdf"]) mime = @"application/pdf";
    else if ([ext isEqualToString:@"zip"]) mime = @"application/zip";
    else if ([ext isEqualToString:@"txt"]) mime = @"text/plain";
    NSString *cap = [_inputField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    _inputField.text = @"";
    [self updateSendButton];
    _animateLastOutgoing = YES;
    _isAtBottom = YES;
    [[MGSession shared] sendDocumentAtPath:path fileName:name mimeType:mime mediaKind:kind
                                     width:0 height:0 duration:0 caption:cap toDialog:_dialog completion:nil];
}

- (void)sendVideoAtPath:(NSString *)path {
    if (!path) return;
    int32_t duration = 0;
    int32_t width = 0, height = 0;
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
    if (asset) {
        Float64 secs = CMTimeGetSeconds(asset.duration);
        if (secs > 0.0 && secs < 3600.0) duration = (int32_t)(secs + 0.5);
        NSArray *tracks = [asset tracksWithMediaType:AVMediaTypeVideo];
        if (tracks.count > 0) {
            AVAssetTrack *track = [tracks objectAtIndex:0];
            CGSize sz = track.naturalSize;
            CGAffineTransform t = track.preferredTransform;
            if (fabs(t.b) > 0.5f || fabs(t.c) > 0.5f) {
                CGFloat tmp = sz.width; sz.width = sz.height; sz.height = tmp;
            }
            width = (int32_t)sz.width;
            height = (int32_t)sz.height;
        }
    }
    NSString *cap = [_inputField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *ext = [[path pathExtension] lowercaseString];
    NSString *name = @"video.mp4";
    NSString *mime = @"video/mp4";
    if ([ext isEqualToString:@"mov"]) {
        name = @"video.mov";
        mime = @"video/quicktime";
    } else if ([ext isEqualToString:@"m4v"]) {
        name = @"video.m4v";
    } else if (ext.length) {
        name = [@"video." stringByAppendingString:ext];
    }
    _inputField.text = @"";
    [self updateSendButton];
    _animateLastOutgoing = YES;
    _isAtBottom = YES;
    [[MGSession shared] sendDocumentAtPath:path fileName:name mimeType:mime mediaKind:2
                                     width:width height:height duration:duration caption:cap
                                  toDialog:_dialog completion:^(NSString *error) {
        (void)error;
        [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    }];
}

- (UIImage *)downscalePhoto:(UIImage *)src maxDimension:(CGFloat)maxDim {
    CGSize sz = src.size;
    if (sz.width <= 0.0f || sz.height <= 0.0f) return src;
    CGFloat scale = 1.0f;
    if (sz.width > maxDim || sz.height > maxDim) {
        scale = maxDim / MAX(sz.width, sz.height);
    }
    CGSize target = CGSizeMake(floorf(sz.width * scale), floorf(sz.height * scale));
    UIGraphicsBeginImageContextWithOptions(target, YES, 1.0f);
    [src drawInRect:CGRectMake(0.0f, 0.0f, target.width, target.height)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out ? out : src;
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    BOOL asRaw = _pickingRawFile;
    _pickingRawFile = NO;
    NSURL *movieURL = [info objectForKey:UIImagePickerControllerMediaURL];
    if (movieURL && [movieURL isFileURL]) {
        NSString *srcExt = [[movieURL pathExtension] lowercaseString];
        if (!srcExt.length) srcExt = @"mp4";
        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                         [NSString stringWithFormat:@"mg_video_%u.%@", (unsigned)arc4random(), srcExt]];
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:NULL];
        [[NSFileManager defaultManager] copyItemAtURL:movieURL toURL:[NSURL fileURLWithPath:tmp] error:NULL];
        [picker dismissViewControllerAnimated:YES completion:nil];
        if (asRaw) {
            [self sendFileAtPath:tmp asRawFile:YES];
        } else {
            [self sendVideoAtPath:tmp];
        }
        return;
    }
    if (asRaw) {
        NSURL *imgURL = [info objectForKey:@"UIImagePickerControllerImageURL"];
        if (imgURL && [imgURL isFileURL]) {
            NSString *ext = [[imgURL pathExtension] lowercaseString];
            if (!ext.length) ext = @"jpg";
            NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                             [NSString stringWithFormat:@"photo_%u.%@", (unsigned)arc4random(), ext]];
            [[NSFileManager defaultManager] removeItemAtPath:tmp error:NULL];
            if ([[NSFileManager defaultManager] copyItemAtURL:imgURL toURL:[NSURL fileURLWithPath:tmp] error:NULL]) {
                [picker dismissViewControllerAnimated:YES completion:nil];
                [self sendFileAtPath:tmp asRawFile:YES];
                return;
            }
        }
        UIImage *imgRaw = [info objectForKey:UIImagePickerControllerOriginalImage];
        [picker dismissViewControllerAnimated:YES completion:nil];
        if (!imgRaw) return;
        NSData *fullJpeg = UIImageJPEGRepresentation(imgRaw, 0.98f);
        if (!fullJpeg.length) return;
        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                         [NSString stringWithFormat:@"photo_%u.jpg", (unsigned)arc4random()]];
        [fullJpeg writeToFile:tmp atomically:YES];
        [self sendFileAtPath:tmp asRawFile:YES];
        return;
    }
    UIImage *img = [info objectForKey:UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!img) return;
    UIImage *scaled = [self downscalePhoto:img maxDimension:2560.0f];
    NSData *jpeg = UIImageJPEGRepresentation(scaled, 0.92f);
    if (!jpeg.length) return;
    NSString *cap = [_inputField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    _inputField.text = @"";
    [self updateSendButton];
    _animateLastOutgoing = YES;
    _isAtBottom = YES;
    [[MGSession shared] sendPhotoData:jpeg caption:cap toDialog:_dialog completion:nil];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    _pickingRawFile = NO;
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)downloadAndOpenMessage:(MGMessageItem *)msg
                          loop:(BOOL)loop
                         muted:(BOOL)muted
                     audioOnly:(BOOL)audioOnly
                       gifAnim:(BOOL)gifAnim {
    MGSession *sess = [MGSession shared];
    if ([sess isDocumentCachedForMessage:msg]) {
        NSString *path = [sess cachedDocumentPathForMessage:msg];
        NSString *title = msg.senderName.length ? msg.senderName : _dialog.title;
        NSString *sub = [NSString stringWithFormat:@"%@ · %@", [self dateTitleForTimestamp:msg.date], msg.formattedTime ? msg.formattedTime : @""];
        if (gifAnim) [self showMediaOverlayAtPath:path];
        else [self playVideoAtPath:path title:title subtitle:sub loop:loop muted:muted audioOnly:audioOnly];
        return;
    }
    if ([sess isDocumentDownloading:msg.docId]) {
        /* Still downloading: keep showing live progress on the bubble itself */
        return;
    }
    [[MGSession shared] downloadDocumentForMessage:msg completionWithError:^(NSString *p, NSString *err) {
        if (!p && err.length) {
            [MGAlertSheet showInfoTitle:MGLoc(@"Common.Error")
                                message:err
                                okTitle:MGLoc(@"Common.OK")
                                 inView:self.view.window];
        }
    }];
    [self refreshMediaStateForDocId:msg.docId];
}

- (void)scrollToMessageId:(int32_t)msgId animated:(BOOL)animated {
    if (msgId <= 0) return;
    for (NSUInteger r = 0; r < _messages.count; ++r) {
        MGMessageItem *it = [_messages objectAtIndex:r];
        BOOL hit = (it.msgId == msgId);
        if (!hit && it.albumItems.count > 1) {
            for (MGMessageItem *sub in it.albumItems) {
                if (sub.msgId == msgId) { hit = YES; break; }
            }
        }
        if (hit) {
            NSIndexPath *ip = [NSIndexPath indexPathForRow:(NSInteger)r inSection:0];
            [_tableView scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:animated];
            return;
        }
    }
}

- (BOOL)isInternalTelegramURLString:(NSString *)urlString {
    if (!urlString.length) return NO;
    if ([urlString hasPrefix:@"@"]) return YES;
    NSString *lower = [urlString lowercaseString];
    if ([lower hasPrefix:@"tg://"]) return YES;
    NSString *s = urlString;
    if ([s rangeOfString:@"://"].location == NSNotFound) s = [@"https://" stringByAppendingString:s];
    NSURL *u = [NSURL URLWithString:s];
    NSString *host = [u.host lowercaseString];
    if ([host hasPrefix:@"www."]) host = [host substringFromIndex:4];
    if ([host isEqualToString:@"t.me"] ||
        [host isEqualToString:@"telegram.me"] ||
        [host isEqualToString:@"telegram.dog"]) {
        return YES;
    }
    return NO;
}

- (void)messageCell:(MGMessageBubbleCell *)cell didTapLink:(NSString *)urlString {
    (void)cell;
    if (!urlString.length) return;
    [MGPlatform triggerSelectionHaptic];
    if ([self isInternalTelegramURLString:urlString]) {
        [[MGSession shared] resolveTelegramLink:urlString completion:^(MGDialogItem *dialog, int32_t targetMsgId, NSString *error) {
            if (dialog) {
                if (dialog.peerId == _dialog.peerId) {
                    if (targetMsgId > 0) [self scrollToMessageId:targetMsgId animated:YES];
                    return;
                }
                MGChatViewController *chat = [[MGChatViewController alloc] initWithDialog:dialog targetMessageId:targetMsgId];
                [self.navigationController pushViewController:chat animated:YES];
                [chat release];
            } else if (error.length) {
                [MGAlertSheet showInfoTitle:MGLoc(@"Common.Error")
                                    message:error
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view.window];
            }
        }];
        return;
    }
    NSURL *u = [NSURL URLWithString:urlString];
    if (!u) {
        u = [NSURL URLWithString:[urlString stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding]];
    }
    if (u && [[UIApplication sharedApplication] canOpenURL:u]) {
        [[UIApplication sharedApplication] openURL:u];
    }
}

- (void)messageCell:(MGMessageBubbleCell *)cell didTapInlineButton:(MGBotButtonItem *)button
         forMessage:(MGMessageItem *)msg buttonView:(UIButton *)buttonView {
    (void)cell;
    if (!button || !msg) return;
    [MGPlatform triggerSelectionHaptic];

    if ([button.kind isEqualToString:@"c"] || [button.kind isEqualToString:@"m"]) {
        UIActivityIndicatorView *spin = [[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite] autorelease];
        spin.center = CGPointMake(buttonView.bounds.size.width - 16.0f, buttonView.bounds.size.height * 0.5f);
        spin.transform = CGAffineTransformMakeScale(0.75f, 0.75f);
        [spin startAnimating];
        [buttonView addSubview:spin];
        buttonView.enabled = NO;

        BOOL isGame = [button.kind isEqualToString:@"m"];
        [[MGSession shared] sendBotCallbackForMessage:msg data:button.callbackData isGame:isGame
                                           completion:^(MGBotCallbackAnswer *answer, NSString *error) {
            [spin removeFromSuperview];
            buttonView.enabled = YES;
            if (error.length) {
                [self showToastMessage:error];
                return;
            }
            if (answer) {
                if (answer.message.length) {
                    if (answer.alert) {
                        [MGAlertSheet showInfoTitle:(_dialog.title.length ? _dialog.title : @"MuraGram")
                                            message:answer.message
                                            okTitle:MGLoc(@"Common.OK")
                                             inView:self.view.window];
                    } else {
                        [self showToastMessage:answer.message];
                    }
                }
                if (answer.hasUrl && answer.url.length) {
                    [self messageCell:nil didTapLink:answer.url];
                }
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [[MGSession shared] syncUpdatesNow];
            });
        }];
        return;
    }

    if ([button.kind isEqualToString:@"u"] || [button.kind isEqualToString:@"w"] || [button.kind isEqualToString:@"a"]) {
        if (button.payload.length) {
            [self messageCell:nil didTapLink:button.payload];
        }
        return;
    }

    if ([button.kind isEqualToString:@"y"]) {
        NSString *cp = button.payload.length ? button.payload : button.text;
        if (cp.length) {
            [UIPasteboard generalPasteboard].string = cp;
            [self showToastMessage:MGLoc(@"Bot.Copied")];
        }
        return;
    }

    if ([button.kind isEqualToString:@"s"]) {
        NSString *q = button.payload ? button.payload : @"";
        NSRange colon = [q rangeOfString:@":"];
        BOOL samePeer = [q hasPrefix:@"1:"];
        NSString *query = (colon.location != NSNotFound) ? [q substringFromIndex:colon.location + 1] : q;
        NSString *botUser = _dialog.username.length ? [@"@" stringByAppendingString:_dialog.username] : @"";
        NSString *prefill = botUser.length
            ? (query.length ? [NSString stringWithFormat:@"%@ %@", botUser, query] : [botUser stringByAppendingString:@" "])
            : query;
        if (samePeer && prefill.length) {
            _inputField.text = prefill;
            [self updateSendButton];
            [_inputField becomeFirstResponder];
        } else if (prefill.length) {
            [UIPasteboard generalPasteboard].string = prefill;
            [self showToastMessage:MGLoc(@"Bot.Copied")];
        }
        return;
    }

    if ([button.kind isEqualToString:@"p"] && button.payload.length) {
        [self messageCell:nil didTapLink:[NSString stringWithFormat:@"tg://user?id=%@", button.payload]];
        return;
    }

    if (button.text.length) {
        [self showToastMessage:button.text];
    }
}

- (void)openUnifiedMediaGalleryForMessage:(MGMessageItem *)target {
    if (!target) return;
    NSMutableArray *mediaItems = [NSMutableArray array];
    NSUInteger startIndex = NSNotFound;
    for (MGMessageItem *m in _messages) {
        NSArray *group = (m.albumItems.count > 1) ? m.albumItems : [NSArray arrayWithObject:m];
        for (MGMessageItem *it in group) {
            BOOL isMedia = (it.mediaType == 1 && it.photoId != 0) || (it.mediaType == 2 && it.docId != 0);
            if (!isMedia) continue;
            if (it == target || (it.msgId == target.msgId && it.photoId == target.photoId && it.docId == target.docId)) {
                startIndex = mediaItems.count;
            }
            [mediaItems addObject:it];
        }
    }
    if (mediaItems.count == 0) {
        [mediaItems addObject:target];
        startIndex = 0;
    }
    if (startIndex == NSNotFound) startIndex = 0;
    NSString *title = _isSavedMessages ? MGLoc(@"Settings.SavedMessages") : _dialog.title;
    [MGMediaViewerView presentInView:self.view
                               items:mediaItems
                          startIndex:startIndex
                         dialogTitle:title
                        shareHandler:^(NSString *fp) {
        [self presentShareForPath:fp];
    }
                   viewInChatHandler:^(MGMessageItem *clickedMsg) {
        if (clickedMsg && clickedMsg.msgId > 0) {
            [self scrollToMessageId:clickedMsg.msgId animated:YES];
        }
    }];
}

- (void)messageCellDidTapPhoto:(MGMessageItem *)msg {
    if (!msg) return;
    if (msg.mediaType == 1) {
        [self openUnifiedMediaGalleryForMessage:msg];
        return;
    }
    if (msg.mediaType == 2) {
        if ([[MGSession shared] isDocumentCachedForMessage:msg]) {
            [self openUnifiedMediaGalleryForMessage:msg];
        } else {
            [self downloadAndOpenMessage:msg loop:NO muted:NO audioOnly:NO gifAnim:NO];
        }
        return;
    }
    if (msg.mediaType == 4 || msg.mediaType == 5) {
        if (msg.mediaType == 5) {
            NSString *gifPath = [[MGSession shared] cachedDocumentPathForMessage:msg];
            NSString *ext = [[gifPath pathExtension] lowercaseString];
            BOOL isGifFile = [ext isEqualToString:@"gif"];
            [self downloadAndOpenMessage:msg loop:YES muted:YES audioOnly:NO gifAnim:isGifFile];
            return;
        }
        UIImage *thumb = [[MGSession shared] cachedThumbImageForMessage:msg
                                                                  size:CGSizeMake(280.0f, 280.0f)
                                                            hasCaption:NO];
        if (thumb) {
            [self showImageOverlay:thumb];
        } else {
            [[MGSession shared] downloadThumbForMessage:msg completion:^(NSString *p) {
                if (!p) return;
                UIImage *im = [MGSession decodeImageAtPath:p];
                if (im) [self showImageOverlay:im];
            }];
        }
        return;
    }
    if (msg.mediaType == 8) {
        [self toggleRoundPlaybackForMessage:msg];
        return;
    }
    if (msg.mediaType == 7) {
        NSMutableArray *tracks = [NSMutableArray array];
        NSUInteger targetIdx = 0;
        for (MGMessageItem *it in _messages) {
            if (it.mediaType == 7 && it.docId != 0) {
                if (it.msgId == msg.msgId || it.docId == msg.docId) targetIdx = tracks.count;
                [tracks addObject:it];
            }
        }
        if (tracks.count == 0) [tracks addObject:msg];
        [[MGMusicPlayer shared] playTracks:tracks startIndex:targetIdx playlistTitle:(_isSavedMessages ? MGLoc(@"Settings.SavedMessages") : _dialog.title)];
        return;
    }
    if ([[MGSession shared] isDocumentCachedForMessage:msg]) {
        NSString *path = [[MGSession shared] cachedDocumentPathForMessage:msg];
        [self presentPreviewForPath:path];
    } else if (![[MGSession shared] isDocumentDownloading:msg.docId]) {
        [[MGSession shared] downloadDocumentForMessage:msg completionWithError:^(NSString *p, NSString *err) {
            if (p) [self presentPreviewForPath:p];
            else if (err.length) {
                [MGAlertSheet showInfoTitle:MGLoc(@"Common.Error")
                                    message:err
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view.window];
            }
        }];
    }
}

#pragma mark - Circular Video Notes ("Кружки")

- (MGMessageBubbleCell *)visibleCellForMessageId:(int32_t)msgId {
    if (msgId == 0) return nil;
    for (NSIndexPath *ip in [_tableView indexPathsForVisibleRows]) {
        if (ip.row < 0 || ip.row >= (NSInteger)_messages.count) continue;
        MGMessageItem *m = [_messages objectAtIndex:(NSUInteger)ip.row];
        if (m.msgId == msgId) {
            MGMessageBubbleCell *c = (MGMessageBubbleCell *)[_tableView cellForRowAtIndexPath:ip];
            if ([c isKindOfClass:[MGMessageBubbleCell class]]) return c;
        }
    }
    return nil;
}

- (void)stopRoundPlayback {
    [_roundTimer invalidate];
    [_roundTimer release];
    _roundTimer = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:nil];

    AVPlayer *oldPlayer = _roundPlayer;
    AVPlayerLayer *oldLayer = _roundPlayerLayer;
    CAShapeLayer *oldRing = _roundProgressRing;
    _roundPlayer = nil;
    _roundPlayerLayer = nil;
    _roundProgressRing = nil;
    [oldPlayer pause];

    int32_t prevId = _playingRoundMsgId;
    _playingRoundMsgId = 0;
    if (prevId != 0) {
        MGMessageItem *prevMsg = nil;
        for (MGMessageItem *m in _messages) {
            if (m.msgId == prevId) { prevMsg = m; break; }
        }
        if (prevMsg) {
            prevMsg.roundPlaying = NO;
        }
        if (prevMsg && prevMsg.roundExpanded) {
            prevMsg.roundExpanded = NO;
            prevMsg.cachedLayoutWidth = 0.0f;
            MGMessageBubbleCell *c = [self visibleCellForMessageId:prevId];
            if (_tableView.window && c) {
                CGFloat w = _tableView.bounds.size.width;
                [MGMessageBubbleCell ensureGeometryForMessage:prevMsg width:w isGroupChat:(_isGroupChat && !_isBroadcastChannel)];
                CGFloat newR = prevMsg.cachedPhotoSize.width * 0.5f;
                [CATransaction begin];
                [CATransaction setAnimationDuration:0.36];
                [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
                if (oldLayer) {
                    oldLayer.frame = CGRectMake(0.0f, 0.0f, prevMsg.cachedPhotoSize.width, prevMsg.cachedPhotoSize.height);
                    oldLayer.cornerRadius = newR;
                    oldLayer.opacity = 0.0f;
                }
                if (oldRing) {
                    oldRing.opacity = 0.0f;
                }
                [CATransaction commit];

                [MGAnimation springDuration:0.36 damping:0.86f velocity:0.35f animations:^{
                    [_tableView beginUpdates];
                    [_tableView endUpdates];
                    [self invalidateRowOrigins];
                    [c configureWithMessage:prevMsg width:w forceOutgoing:_isSavedMessages isGroupChat:(_isGroupChat && !_isBroadcastChannel)];
                } completion:^(BOOL finished) {
                    (void)finished;
                    [oldPlayer release];
                    [oldLayer removeFromSuperlayer];
                    [oldLayer release];
                    [oldRing removeFromSuperlayer];
                    [oldRing release];
                }];
                return;
            }
        } else {
            MGMessageBubbleCell *c = [self visibleCellForMessageId:prevId];
            if (c) [c refreshMediaState];
        }
    }
    [oldPlayer release];
    [oldLayer removeFromSuperlayer];
    [oldLayer release];
    [oldRing removeFromSuperlayer];
    [oldRing release];
}

- (void)attachRoundLayerToCell:(MGMessageBubbleCell *)cell msg:(MGMessageItem *)msg {
    [self attachRoundLayerToCell:cell msg:msg animated:NO];
}

- (void)attachRoundLayerToCell:(MGMessageBubbleCell *)cell msg:(MGMessageItem *)msg animated:(BOOL)animated {
    if (!cell || !_roundPlayerLayer) return;
    UIImageView *pv = cell.photoView;
    CGRect pb = pv.bounds;
    if (pb.size.width < 10.0f) return;
    [CATransaction begin];
    if (animated) {
        [CATransaction setAnimationDuration:0.42];
        [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
    } else {
        [CATransaction setDisableActions:YES];
    }
    _roundPlayerLayer.frame = pb;
    _roundPlayerLayer.cornerRadius = pb.size.width * 0.5f;
    _roundPlayerLayer.masksToBounds = YES;
    if (_roundPlayerLayer.superlayer != pv.layer) {
        [_roundPlayerLayer removeFromSuperlayer];
        [pv.layer addSublayer:_roundPlayerLayer];
    }
    if (!_roundProgressRing) {
        _roundProgressRing = [[CAShapeLayer layer] retain];
        _roundProgressRing.fillColor = [UIColor clearColor].CGColor;
        _roundProgressRing.strokeColor = [UIColor colorWithWhite:1.0f alpha:0.92f].CGColor;
        _roundProgressRing.lineWidth = 3.2f;
        _roundProgressRing.lineCap = kCALineCapRound;
    }
    _roundProgressRing.frame = pb;
    _roundProgressRing.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(pb.size.width * 0.5f, pb.size.height * 0.5f)
                                                            radius:pb.size.width * 0.5f - 3.2f
                                                        startAngle:-(CGFloat)M_PI_2
                                                          endAngle:(CGFloat)(M_PI * 1.5)
                                                         clockwise:YES].CGPath;
    if (_roundProgressRing.superlayer != pv.layer) {
        [_roundProgressRing removeFromSuperlayer];
        [pv.layer addSublayer:_roundProgressRing];
    }
    [CATransaction commit];
    (void)msg;
}

- (void)startRoundAtPath:(NSString *)path forMessage:(MGMessageItem *)msg {
    if (!path.length || !msg) return;
    [self stopVoicePlayback];
    [self stopRoundPlayback];

    if (msg.mediaUnread) {
        [[MGSession shared] markMediaReadForMessage:msg inDialog:_dialog];
    }

    AVAudioSession *as = [AVAudioSession sharedInstance];
    if ([as respondsToSelector:@selector(setCategory:error:)]) {
        [as setCategory:AVAudioSessionCategoryPlayback error:NULL];
        [as setActive:YES error:NULL];
    }

    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:[NSURL fileURLWithPath:path]];
    _roundPlayer = [[AVPlayer alloc] initWithPlayerItem:item];
    _roundPlayerLayer = [[AVPlayerLayer playerLayerWithPlayer:_roundPlayer] retain];
    _roundPlayerLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
    _playingRoundMsgId = msg.msgId;
    msg.roundPlaying = YES;
    msg.roundExpanded = YES;
    msg.cachedLayoutWidth = 0.0f;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onRoundEnded:)
                                                 name:AVPlayerItemDidPlayToEndTimeNotification
                                               object:item];

    MGMessageBubbleCell *cell = [self visibleCellForMessageId:msg.msgId];
    if (cell) {
        /* Attach layer at current small size first so its expansion animates smoothly with the bubble */
        [self attachRoundLayerToCell:cell msg:msg animated:NO];
        CGFloat w = _tableView.bounds.size.width;
        [MGAnimation springDuration:0.42 damping:0.84f velocity:0.35f animations:^{
            if (_tableView.window) {
                [_tableView beginUpdates];
                [_tableView endUpdates];
                [self invalidateRowOrigins];
            }
            [cell configureWithMessage:msg width:w forceOutgoing:_isSavedMessages isGroupChat:(_isGroupChat && !_isBroadcastChannel)];
            [self attachRoundLayerToCell:cell msg:msg animated:YES];
        } completion:nil];
    } else if (_tableView.window) {
        [_tableView beginUpdates];
        [_tableView endUpdates];
        [self invalidateRowOrigins];
    }
    [_roundPlayer play];
    _roundTimer = [[NSTimer scheduledTimerWithTimeInterval:0.05
                                                    target:self
                                                  selector:@selector(onRoundTick)
                                                  userInfo:nil
                                                   repeats:YES] retain];
}

- (void)onRoundTick {
    if (!_roundPlayer || _playingRoundMsgId == 0) return;
    MGMessageBubbleCell *cell = [self visibleCellForMessageId:_playingRoundMsgId];
    if (!cell) {
        /* Scrolled offscreen: pause cleanly */
        [self stopRoundPlayback];
        return;
    }
    AVPlayerItem *it = _roundPlayer.currentItem;
    if (!it) return;
    Float64 dur = CMTimeGetSeconds(it.duration);
    Float64 cur = CMTimeGetSeconds(_roundPlayer.currentTime);
    if (dur > 0.05 && cur >= 0.0) {
        float frac = (float)MIN(1.0, MAX(0.0, cur / dur));
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _roundProgressRing.strokeEnd = frac;
        [CATransaction commit];
        int32_t rem = (int32_t)MAX(0.0, ceil(dur - cur));
        cell.videoInfoPill.hidden = NO;
        cell.videoInfoPill.text = [NSString stringWithFormat:@"%02d:%02d", (int)(rem / 60), (int)(rem % 60)];
    }
}

- (void)onRoundEnded:(NSNotification *)note {
    (void)note;
    [self stopRoundPlayback];
}

- (void)toggleRoundPlaybackForMessage:(MGMessageItem *)msg {
    if (!msg) return;
    MGSession *sess = [MGSession shared];
    if (_playingRoundMsgId == msg.msgId && _roundPlayer) {
        [self stopRoundPlayback];
        return;
    }
    if ([sess isDocumentCachedForMessage:msg]) {
        NSString *path = [sess cachedDocumentPathForMessage:msg];
        [self startRoundAtPath:path forMessage:msg];
        return;
    }
    if ([sess isDocumentDownloading:msg.docId]) return;
    MGMessageItem *mRet = [msg retain];
    [sess downloadDocumentForMessage:msg completionWithError:^(NSString *p, NSString *err) {
        if (p.length && self.view.window) {
            [self startRoundAtPath:p forMessage:mRet];
        } else if (!p && err.length) {
            [self showToastMessage:err];
        }
        [mRet release];
    }];
    [self refreshMediaStateForDocId:msg.docId];
}

#pragma mark - Voice Messages ("Голосовые")

- (void)stopVoicePlayback {
    [_voiceTimer invalidate];
    [_voiceTimer release];
    _voiceTimer = nil;
    [_voicePlayer stop];
    [_voicePlayer release];
    _voicePlayer = nil;
    int32_t prevId = _playingVoiceMsgId;
    _playingVoiceMsgId = 0;
    _downloadingVoiceDocId = 0;
    if (prevId != 0) {
        MGMessageBubbleCell *cell = [self visibleCellForMessageId:prevId];
        if (cell) [cell setVoicePlaying:NO downloading:NO progress:0.0f elapsed:-1];
    }
}

- (void)messageCell:(MGMessageBubbleCell *)cell didTapVoiceForMessage:(MGMessageItem *)msg {
    if (!msg) return;
    [MGPlatform triggerSelectionHaptic];
    if (_playingVoiceMsgId == msg.msgId && _voicePlayer) {
        if (_voicePlayer.isPlaying) {
            [_voicePlayer pause];
            [_voiceTimer invalidate]; [_voiceTimer release]; _voiceTimer = nil;
            float p = (_voicePlayer.duration > 0.0) ? (float)(_voicePlayer.currentTime / _voicePlayer.duration) : 0.0f;
            [cell setVoicePlaying:NO downloading:NO progress:p elapsed:(int32_t)_voicePlayer.currentTime];
        } else {
            [_voicePlayer play];
            _voiceTimer = [[NSTimer scheduledTimerWithTimeInterval:0.05 target:self selector:@selector(onVoiceTick) userInfo:nil repeats:YES] retain];
            float p = (_voicePlayer.duration > 0.0) ? (float)(_voicePlayer.currentTime / _voicePlayer.duration) : 0.0f;
            [cell setVoicePlaying:YES downloading:NO progress:p elapsed:(int32_t)_voicePlayer.currentTime];
        }
        return;
    }

    [self stopRoundPlayback];
    [self stopVoicePlayback];
    if (msg.mediaUnread) {
        [[MGSession shared] markMediaReadForMessage:msg inDialog:_dialog];
    }
    _downloadingVoiceDocId = msg.docId;
    [cell setVoicePlaying:NO downloading:YES progress:0.0f elapsed:-1];

    MGMessageItem *mRet = [msg retain];
    [[MGSession shared] prepareVoiceWavForMessage:msg completion:^(NSString *wavPath, NSString *error) {
        if (_downloadingVoiceDocId != mRet.docId) {
            [mRet release];
            return;
        }
        _downloadingVoiceDocId = 0;
        if (!wavPath.length) {
            MGMessageBubbleCell *c = [self visibleCellForMessageId:mRet.msgId];
            if (c) [c setVoicePlaying:NO downloading:NO progress:0.0f elapsed:-1];
            if (error.length) [self showToastMessage:error];
            [mRet release];
            return;
        }
        AVAudioSession *as = [AVAudioSession sharedInstance];
        if ([as respondsToSelector:@selector(setCategory:error:)]) {
            [as setCategory:AVAudioSessionCategoryPlayback error:NULL];
            [as setActive:YES error:NULL];
        }
        NSError *aerr = nil;
        AVAudioPlayer *ap = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:wavPath] error:&aerr];
        if (!ap || aerr) {
            [ap release];
            [self showToastMessage:@"Cannot play voice"];
            [mRet release];
            return;
        }
        ap.delegate = self;
        [ap prepareToPlay];
        _voicePlayer = ap;
        _playingVoiceMsgId = mRet.msgId;
        [ap play];
        MGMessageBubbleCell *c = [self visibleCellForMessageId:mRet.msgId];
        if (c) [c setVoicePlaying:YES downloading:NO progress:0.0f elapsed:0];
        _voiceTimer = [[NSTimer scheduledTimerWithTimeInterval:0.05 target:self selector:@selector(onVoiceTick) userInfo:nil repeats:YES] retain];
        [mRet release];
    }];
}

- (void)onVoiceTick {
    if (!_voicePlayer || _playingVoiceMsgId == 0) return;
    MGMessageBubbleCell *c = [self visibleCellForMessageId:_playingVoiceMsgId];
    if (!c) return;
    double dur = _voicePlayer.duration;
    double cur = _voicePlayer.currentTime;
    float prog = (dur > 0.05) ? (float)(cur / dur) : 0.0f;
    [c setVoicePlaying:_voicePlayer.isPlaying downloading:NO progress:prog elapsed:(int32_t)cur];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    (void)player; (void)flag;
    [self stopVoicePlayback];
}

#pragma mark - Long Press Menu + Dust Particle Disintegration ("Сгорание на частицы")

static UIView *MGCreateBlurView(BOOL isDark, CGRect frame, BOOL material) {
    Class veCls = NSClassFromString(@"UIVisualEffectView");
    Class blurCls = NSClassFromString(@"UIBlurEffect");
    if (!veCls || !blurCls) return nil;
    SEL bSel = NSSelectorFromString(@"effectWithStyle:");
    if (![blurCls respondsToSelector:bSel]) return nil;
    typedef id (*BlurFn)(id, SEL, NSInteger);
    NSInteger style = isDark ? 2 : 1; /* UIBlurEffectStyleDark / Light */
    if (material && [MGPlatform isAtLeastIOS:13 minor:0]) {
        style = isDark ? 18 : 13; /* UIBlurEffectStyleSystemMaterialDark / SystemMaterialLight */
    }
    id effect = ((BlurFn)objc_msgSend)(blurCls, bSel, style);
    if (!effect) return nil;
    SEL initSel = NSSelectorFromString(@"initWithEffect:");
    id ve = [veCls alloc];
    if (![ve respondsToSelector:initSel]) {
        [ve release];
        return nil;
    }
    typedef id (*InitFn)(id, SEL, id);
    UIView *view = ((InitFn)objc_msgSend)(ve, initSel, effect);
    view.frame = frame;
    view.userInteractionEnabled = NO;
    return view;
}

static UIImage *MGSolidColorImage(UIColor *color) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1.0f, 1.0f), NO, 1.0f);
    [color setFill];
    UIRectFill(CGRectMake(0.0f, 0.0f, 1.0f, 1.0f));
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (void)onReactionsLoaded {
    if (_messageContextReactionBar) {
        [self populateReactionBarButtons];
    }
}

- (void)onCustomEmojiLoaded:(NSNotification *)note {
    if (_deferMessagesReload || _tableView.isDragging || _tableView.isDecelerating) return;
    NSSet *loadedIds = [note.object isKindOfClass:[NSSet class]] ? (NSSet *)note.object : nil;
    NSArray *visible = [_tableView indexPathsForVisibleRows];
    if (visible.count == 0) return;
    CGFloat w = _tableView.bounds.size.width;
    for (NSIndexPath *ip in visible) {
        if (ip.row < 0 || ip.row >= (NSInteger)_messages.count) continue;
        MGMessageItem *msg = [_messages objectAtIndex:(NSUInteger)ip.row];
        if (!msg.entities.length || [msg.entities rangeOfString:@"x\t"].location == NSNotFound) continue;
        BOOL hit = (loadedIds == nil || loadedIds.count == 0);
        if (!hit) {
            for (NSNumber *n in loadedIds) {
                NSString *needle = [NSString stringWithFormat:@"%lld", n.longLongValue];
                if ([msg.entities rangeOfString:needle].location != NSNotFound) { hit = YES; break; }
            }
        }
        if (!hit) continue;
        msg.cachedAttrText = nil;
        msg.cachedAttrSource = nil;
        msg.cachedBodyPlain = NO;
        MGMessageBubbleCell *cell = (MGMessageBubbleCell *)[_tableView cellForRowAtIndexPath:ip];
        if ([cell isKindOfClass:[MGMessageBubbleCell class]]) {
            [cell configureWithMessage:msg width:w forceOutgoing:_isSavedMessages isGroupChat:(_isGroupChat && !_isBroadcastChannel)];
        }
    }
}

- (UIButton *)buildReactionButtonWithEmoji:(NSString *)reaction
                                       tag:(NSInteger)tag
                                     frame:(CGRect)frame
                                    iconPt:(CGFloat)iconPt
                                    chosen:(BOOL)chosen
                                     theme:(MGTheme *)theme
                                  animated:(BOOL)animated {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.tag = tag;
    btn.frame = frame;
    if (chosen) {
        btn.backgroundColor = [theme.accentColor colorWithAlphaComponent:0.26f];
        btn.layer.cornerRadius = frame.size.width * 0.5f;
        btn.layer.masksToBounds = YES;
    }

    NSData *tgsData = [[MGSession shared] reactionTgsDataForEmoji:reaction kind:0];
    if (tgsData.length > 0) {
        MGLottieView *lv = [[MGLottieView alloc] initWithFrame:btn.bounds];
        lv.loopCount = 0;
        if ([lv loadTGSData:tgsData cacheKey:[NSString stringWithFormat:@"rx0_%@", reaction]]) {
            [lv play];
            [btn addSubview:lv];
            [lv release];
        } else {
            [lv release];
            tgsData = nil;
        }
    }
    if (tgsData.length == 0) {
        NSArray *runs = MGEmojiInlineRuns(reaction);
        UIImage *image = runs.count ? [[runs objectAtIndex:0] objectForKey:@"image"] : nil;
        btn.imageView.contentMode = UIViewContentModeScaleAspectFit;
        CGFloat pxWidth = image.CGImage ? (CGFloat)CGImageGetWidth(image.CGImage) : 64.0f;
        if (pxWidth < 1.0f) pxWidth = 64.0f;
        UIImage *displayImg = image.CGImage
            ? [UIImage imageWithCGImage:image.CGImage scale:(pxWidth / iconPt) orientation:UIImageOrientationUp]
            : image;
        if (displayImg) [btn setImage:displayImg forState:UIControlStateNormal];
    }
    if (animated) {
        btn.transform = CGAffineTransformMakeScale(0.25f, 0.25f);
        [MGAnimation springDuration:0.55 damping:0.68f velocity:0.4f animations:^{
            btn.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
    [btn addTarget:self action:@selector(onMessageContextQuickReaction:) forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)populateReactionBarButtons {
    for (UIView *sub in [NSArray arrayWithArray:_messageContextReactionBar.subviews]) {
        if (sub.tag >= 100) [sub removeFromSuperview];
    }
    MGTheme *theme = [MGTheme current];
    BOOL isDark = theme.isDark;
    CGSize barSize = _messageContextReactionBar.bounds.size;
    NSArray *baseReactions = [[MGSession shared] recentReactions];
    NSMutableSet *chosenSet = [NSMutableSet set];
    for (NSDictionary *r in [_actionMenuMsg reactionItems]) {
        if ([[r objectForKey:@"chosen"] boolValue]) {
            NSString *k = [[MGSession shared] normalizeReactionKey:[r objectForKey:@"key"]];
            if (k.length) [chosenSet addObject:k];
        }
    }
    NSArray *extraReactions = [NSArray arrayWithObjects:
                               @"🤔", @"🤯", @"😱", @"🤬", @"😢", @"🎉", @"🤩",
                               @"🙏", @"😍", @"😭", @"😘", @"💩", @"🕊", @"🤡",
                               @"🥱", @"🥴", @"🐳", @"🌭", @"💯", @"🤣", @"⚡", nil];
    NSMutableArray *combined = [NSMutableArray arrayWithArray:baseReactions];
    for (NSString *e in extraReactions) {
        NSString *ne = [[MGSession shared] normalizeReactionKey:e];
        if (ne.length && ![combined containsObject:ne]) [combined addObject:ne];
    }
    NSArray *allEmojis = _messageContextReactionsExpanded ? combined : baseReactions;
    [_messageContextReactionEmojis release];
    _messageContextReactionEmojis = [allEmojis copy];

    BOOL compactWidth = (barSize.width <= 300.0f);
    CGFloat side = compactWidth ? 26.0f : 30.0f;
    CGFloat iconPt = compactWidth ? 24.0f : 28.0f;
    CGFloat leftPad = compactWidth ? 9.0f : 11.0f;
    CGFloat rightPad = compactWidth ? 9.0f : 11.0f;
    NSUInteger cols = 7;
    CGFloat rowH = compactWidth ? 40.0f : 44.0f;
    CGFloat topPad = _messageContextReactionsExpanded ? 9.0f : floorf((barSize.height - side) * 0.5f);

    if (!_messageContextReactionsExpanded) {
        CGFloat arrowBtnSize = compactWidth ? 26.0f : 30.0f;
        CGFloat availW = barSize.width - leftPad - rightPad - arrowBtnSize - 6.0f;
        CGFloat gap = (availW - side * (CGFloat)baseReactions.count) / (CGFloat)(baseReactions.count - 1);
        for (NSUInteger i = 0; i < baseReactions.count; ++i) {
            NSString *reaction = [baseReactions objectAtIndex:i];
            NSString *norm = [[MGSession shared] normalizeReactionKey:reaction];
            CGRect f = CGRectMake(leftPad + (side + gap) * (CGFloat)i, topPad, side, side);
            UIButton *btn = [self buildReactionButtonWithEmoji:reaction
                                                            tag:(100 + (NSInteger)i)
                                                          frame:f
                                                         iconPt:iconPt
                                                         chosen:[chosenSet containsObject:norm]
                                                          theme:theme
                                                       animated:YES];
            [_messageContextReactionBar addSubview:btn];
        }

        UIButton *expandBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        expandBtn.tag = 999;
        expandBtn.frame = CGRectMake(barSize.width - rightPad - arrowBtnSize,
                                     floorf((barSize.height - arrowBtnSize) * 0.5f),
                                     arrowBtnSize, arrowBtnSize);
        expandBtn.layer.cornerRadius = arrowBtnSize * 0.5f;
        expandBtn.layer.masksToBounds = YES;
        expandBtn.backgroundColor = isDark
            ? [UIColor colorWithWhite:1.0f alpha:0.14f]
            : [UIColor colorWithWhite:0.0f alpha:0.08f];
        UIColor *arrowCol = isDark ? [UIColor whiteColor] : [UIColor colorWithWhite:0.25f alpha:0.85f];
        UIImage *arrowImg = [MGIconCatalog coloredIcon:MGIconContextExpandArrow size:(compactWidth ? 12.0f : 14.0f) color:arrowCol];
        if (arrowImg) [expandBtn setImage:arrowImg forState:UIControlStateNormal];
        [expandBtn addTarget:self action:@selector(onMessageContextToggleExpandReactions) forControlEvents:UIControlEventTouchUpInside];
        [_messageContextReactionBar addSubview:expandBtn];
    } else {
        UIScrollView *grid = [[UIScrollView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, barSize.width, barSize.height)];
        grid.tag = 998;
        grid.showsVerticalScrollIndicator = NO;
        grid.showsHorizontalScrollIndicator = NO;
        CGFloat gap = (barSize.width - leftPad - rightPad - side * (CGFloat)cols) / (CGFloat)(cols - 1);
        NSUInteger rows = (allEmojis.count + cols - 1) / cols;
        for (NSUInteger i = 0; i < allEmojis.count; ++i) {
            NSString *reaction = [allEmojis objectAtIndex:i];
            NSString *norm = [[MGSession shared] normalizeReactionKey:reaction];
            NSUInteger col = i % cols;
            NSUInteger row = i / cols;
            CGRect f = CGRectMake(leftPad + (side + gap) * (CGFloat)col,
                                  topPad + (CGFloat)row * rowH,
                                  side, side);
            UIButton *btn = [self buildReactionButtonWithEmoji:reaction
                                                            tag:(100 + (NSInteger)i)
                                                          frame:f
                                                         iconPt:iconPt
                                                         chosen:[chosenSet containsObject:norm]
                                                          theme:theme
                                                       animated:NO];
            [grid addSubview:btn];
        }
        grid.contentSize = CGSizeMake(barSize.width, topPad * 2.0f + (CGFloat)rows * rowH);
        [_messageContextReactionBar addSubview:grid];
        [grid release];
    }
}

- (void)onMessageContextToggleExpandReactions {
    if (!_messageContextReactionBar) return;
    [MGPlatform triggerSelectionHaptic];
    _messageContextReactionsExpanded = !_messageContextReactionsExpanded;
    CGRect bounds = self.view.bounds;
    BOOL smallScreen = (bounds.size.height <= 580.0f);
    UIEdgeInsets safeInsets = [MGPlatform safeAreaInsetsForView:self.view];
    CGFloat headerBottom = safeInsets.top + 44.0f;
    if (_titlePill && _titlePill.superview) {
        headerBottom = CGRectGetMaxY([_titlePill convertRect:_titlePill.bounds toView:self.view]);
    }
    CGFloat topInset = MAX(headerBottom + 8.0f, safeInsets.top + (smallScreen ? 6.0f : 10.0f));
    CGFloat collapsedH = smallScreen ? 44.0f : 52.0f;
    CGFloat tailGap = smallScreen ? 14.0f : 18.0f;
    CGFloat reactionW = _messageContextReactionBar.frame.size.width;
    CGFloat targetH = _messageContextReactionsExpanded
        ? MIN(196.0f, MAX(140.0f, bounds.size.height - topInset - 120.0f))
        : collapsedH;
    CGFloat targetY = MAX(topInset, CGRectGetMinY(_messageContextBubbleFrame) - tailGap - targetH);
    CGFloat rx = _messageContextReactionBar.frame.origin.x;
    if (rx + reactionW > bounds.size.width - 10.0f) rx = bounds.size.width - 10.0f - reactionW;
    rx = MAX(10.0f, rx);
    [MGAnimation springDuration:0.30f damping:0.84f velocity:0.30f animations:^{
        _messageContextReactionBar.frame = CGRectMake(rx, targetY, reactionW, targetH);
        _messageContextReactionBar.layer.cornerRadius = smallScreen ? 22.0f : 26.0f;
        UIView *blur = [_messageContextReactionBar viewWithTag:10];
        if (blur) blur.frame = _messageContextReactionBar.bounds;
        _messageContextTailLarge.alpha = _messageContextReactionsExpanded ? 0.0f : 1.0f;
        _messageContextTailSmall.alpha = _messageContextReactionsExpanded ? 0.0f : 1.0f;
        _messageContextPanel.alpha = _messageContextReactionsExpanded ? 0.0f : 1.0f;
    } completion:^(BOOL finished) {
        (void)finished;
        [self populateReactionBarButtons];
    }];
}

- (void)messageCell:(MGMessageBubbleCell *)cell didLongPressMessage:(MGMessageItem *)msg {
    if (!msg) return;
    [MGPlatform triggerImpactHaptic];
    if ([_inputField isFirstResponder]) {
        [_inputField resignFirstResponder];
    }
    if (_emojiPanelHeight > 0.0f) {
        [self hideEmojiPanelAnimated:NO];
    }
    if (_botKeyboardHeight > 0.0f) {
        [self hideBotKeyboardAnimated:NO];
    }
    _keyboardHeight = 0.0f;
    [self.view layoutIfNeeded];
    [self dismissMessageContextMenu];
    [_actionMenuMsg release];
    _actionMenuMsg = [msg retain];
    _messageContextReactionsExpanded = NO;

    /* Build action specs matching Telegram-iOS ChatInterfaceStateContextMenus.swift */
    NSMutableArray *actionSpecs = [NSMutableArray array];
    if (!_isReadOnly) {
        [actionSpecs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                @"reply", @"id", MGLoc(@"Common.Reply"), @"title",
                                [NSNumber numberWithInt:MGIconContextReply], @"icon", nil]];
    }
    BOOL hasPhoto = (msg.mediaType == 1 && [[MGSession shared] cachedFullPhotoImageForMessage:msg] != nil);
    if (!hasPhoto && msg.mediaType == 1) {
        hasPhoto = ([[MGSession shared] cachedPhotoPathForMessage:msg].length > 0);
    }
    if (hasPhoto) {
        [actionSpecs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                @"save", @"id", MGLoc(@"Chat.SaveToGallery"), @"title",
                                [NSNumber numberWithInt:MGIconContextSave], @"icon", nil]];
    }
    if (msg.text.length > 0) {
        [actionSpecs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                @"copy", @"id", MGLoc(@"Common.Copy"), @"title",
                                [NSNumber numberWithInt:MGIconContextCopy], @"icon", nil]];
        if (!_isReadOnly && msg.outgoing && !msg.service.length && msg.msgId > 0) {
            BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
            [actionSpecs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                    @"edit", @"id", (ru ? @"Изменить" : @"Edit"), @"title",
                                    [NSNumber numberWithInt:MGIconEdit], @"icon", nil]];
        }
        BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
        [actionSpecs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                @"translate", @"id", (ru ? @"Перевести" : @"Translate"), @"title",
                                [NSNumber numberWithInt:MGIconGlobe], @"icon", nil]];
    } else if (hasPhoto) {
        [actionSpecs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                @"copy_image", @"id", MGLoc(@"Chat.CopyImage"), @"title",
                                [NSNumber numberWithInt:MGIconContextCopy], @"icon", nil]];
    }
    if ((msg.docIsVoice || msg.mediaType == 6) && msg.msgId > 0) {
        BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
        [actionSpecs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                @"transcribe", @"id", (ru ? @"Расшифровать" : @"Transcribe"), @"title",
                                [NSNumber numberWithInt:MGIconMic], @"icon", nil]];
    }
    if (msg.msgId > 0) {
        [actionSpecs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                @"forward", @"id", MGLoc(@"Chat.Forward"), @"title",
                                [NSNumber numberWithInt:MGIconContextForward], @"icon", nil]];
    }
    BOOL isPinned = NO;
    for (MGMessageItem *pm in _pinnedMessages) {
        if (pm.msgId == msg.msgId) { isPinned = YES; break; }
    }
    if (msg.msgId > 0) {
        [actionSpecs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                isPinned ? @"unpin" : @"pin", @"id",
                                isPinned ? MGLoc(@"Chat.UnpinMessage") : MGLoc(@"Chat.PinMessage"), @"title",
                                [NSNumber numberWithInt:isPinned ? MGIconContextUnpin : MGIconContextPin], @"icon", nil]];
    }
    [actionSpecs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                            @"delete", @"id", MGLoc(@"Common.Delete"), @"title",
                            [NSNumber numberWithInt:MGIconContextDelete], @"icon",
                            [NSNumber numberWithBool:YES], @"destructive", nil]];
    [_messageContextActions release];
    _messageContextActions = [actionSpecs copy];

    MGTheme *theme = [MGTheme current];
    BOOL isDark = theme.isDark;
    CGRect bounds = self.view.bounds;

    /* Root overlay + blur backdrop matching DefaultDay/DarkPresentationTheme */
    _messageContextDismissButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _messageContextDismissButton.frame = bounds;
    _messageContextDismissButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    UIView *blurBackdrop = MGCreateBlurView(isDark, bounds, NO);
    if (blurBackdrop) {
        blurBackdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _messageContextBlurView = [blurBackdrop retain];
        [_messageContextDismissButton addSubview:_messageContextBlurView];
        _messageContextDismissButton.backgroundColor = isDark
            ? [UIColor colorWithRed:0.0f green:0.0f blue:0.0f alpha:0.60f]
            : [UIColor colorWithRed:0.0f green:(10.0f / 255.0f) blue:(38.0f / 255.0f) alpha:0.20f];
    } else {
        _messageContextDismissButton.backgroundColor = isDark
            ? [UIColor colorWithWhite:0.0f alpha:0.60f]
            : [UIColor colorWithRed:0.0f green:(10.0f / 255.0f) blue:(38.0f / 255.0f) alpha:0.42f];
    }
    [_messageContextDismissButton addTarget:self action:@selector(dismissMessageContextMenu)
                            forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_messageContextDismissButton];

    _messageContextScroll = [[UIScrollView alloc] initWithFrame:bounds];
    _messageContextScroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _messageContextScroll.backgroundColor = [UIColor clearColor];
    _messageContextScroll.showsVerticalScrollIndicator = NO;
    _messageContextScroll.alwaysBounceVertical = YES;
    _messageContextScroll.delaysContentTouches = NO;
    _messageContextScroll.canCancelContentTouches = YES;
    [_messageContextDismissButton addSubview:_messageContextScroll];

    UIButton *scrollDismissBg = [UIButton buttonWithType:UIButtonTypeCustom];
    scrollDismissBg.frame = bounds;
    scrollDismissBg.backgroundColor = [UIColor clearColor];
    [scrollDismissBg addTarget:self action:@selector(dismissMessageContextMenu)
              forControlEvents:UIControlEventTouchUpInside];
    [_messageContextScroll addSubview:scrollDismissBg];

    /* Extract bubble snapshot at its original horizontal edge */
    CGRect sourceRect = CGRectZero;
    UIImage *snapshot = [cell snapshotForDisintegrationWithOutFrame:&sourceRect inView:self.view];
    if (sourceRect.size.width <= 0.0f || sourceRect.size.height <= 0.0f) {
        sourceRect = [cell convertRect:cell.bounds toView:self.view];
    }
    _messageContextBubbleOutgoing = msg.outgoing;

    /* Layout geometry adapted from ContextControllerExtractedPresentationNode.swift */
    BOOL smallScreen = (bounds.size.height <= 580.0f);
    CGFloat sideEdge = (bounds.size.width <= 340.0f) ? 10.0f : 12.0f;
    UIEdgeInsets safeInsets = [MGPlatform safeAreaInsetsForView:self.view];
    CGFloat headerBottom = safeInsets.top + 44.0f;
    if (_titlePill && _titlePill.superview) {
        headerBottom = CGRectGetMaxY([_titlePill convertRect:_titlePill.bounds toView:self.view]);
    }
    CGFloat topInset = MAX(headerBottom + 8.0f, safeInsets.top + (smallScreen ? 6.0f : 10.0f));
    CGFloat bottomInset = safeInsets.bottom + (smallScreen ? 10.0f : 14.0f);
    /* Never let the actions panel slide behind the floating composer/attach pills. */
    CGFloat composerTop = bounds.size.height - safeInsets.bottom - 6.0f - 45.0f;
    if (_composerGlass && !_composerGlass.hidden && _composerGlass.superview) {
        CGRect cf = [_composerGlass convertRect:_composerGlass.bounds toView:self.view];
        if (cf.size.height > 1.0f) composerTop = CGRectGetMinY(cf);
    }
    CGFloat menuBottomLimit = composerTop - 8.0f;
    CGFloat reactionH = smallScreen ? 44.0f : 52.0f;
    CGFloat reactionTailGap = smallScreen ? 14.0f : 18.0f;
    CGFloat contentActionsSpacing = smallScreen ? 6.0f : 7.0f;
    CGFloat rowH = smallScreen ? 38.0f : 44.0f;
    CGFloat sectionSepH = smallScreen ? 6.0f : 8.0f;
    CGFloat px = 1.0f / MAX(1.0f, [UIScreen mainScreen].scale);
    BOOL hasDeleteSection = (actionSpecs.count > 1);
    CGFloat panelH = (CGFloat)actionSpecs.count * rowH + (hasDeleteSection ? sectionSepH : 0.0f);
    CGFloat panelW = MIN(250.0f, bounds.size.width - sideEdge * 2.0f);

    CGFloat contentTopInset = topInset + reactionH + reactionTailGap;
    CGFloat maxBubbleH = bounds.size.height - contentTopInset - bottomInset - contentActionsSpacing - panelH;
    CGFloat bubbleScale = 1.0f;
    if (maxBubbleH >= 64.0f && sourceRect.size.height > maxBubbleH) {
        bubbleScale = MAX(0.55f, maxBubbleH / sourceRect.size.height);
    }
    CGFloat dispW = floorf(sourceRect.size.width * bubbleScale);
    CGFloat dispH = floorf(sourceRect.size.height * bubbleScale);
    CGFloat dispX = msg.outgoing
        ? (CGRectGetMaxX(sourceRect) - dispW)
        : sourceRect.origin.x;
    dispX = MAX(sideEdge, MIN(dispX, bounds.size.width - sideEdge - dispW));

    CGFloat bubbleY = sourceRect.origin.y;
    if (bubbleY < contentTopInset) bubbleY = contentTopInset;
    CGFloat maxBottom = menuBottomLimit;
    CGFloat totalBelow = dispH + contentActionsSpacing + panelH;
    if (bubbleY + totalBelow > maxBottom) {
        bubbleY = maxBottom - totalBelow;
    }
    if (bubbleY < contentTopInset) {
        bubbleY = contentTopInset;
    }

    CGRect targetBubbleFrame = CGRectMake(dispX, bubbleY, dispW, dispH);
    _messageContextBubbleFrame = targetBubbleFrame;

    if (snapshot.CGImage) {
        _messageContextSourceCell = [cell retain];
        _messageContextSourceCell.contentView.alpha = 0.0f;
        _messageContextSnapshotView = [[UIImageView alloc] initWithImage:snapshot];
        _messageContextSnapshotView.frame = sourceRect;
        _messageContextSnapshotView.layer.shadowColor = [UIColor blackColor].CGColor;
        _messageContextSnapshotView.layer.shadowOpacity = 0.24f;
        _messageContextSnapshotView.layer.shadowRadius = 12.0f;
        _messageContextSnapshotView.layer.shadowOffset = CGSizeMake(0.0f, 6.0f);
        CGPathRef sp = CGPathCreateWithRoundedRect(_messageContextSnapshotView.bounds, 16.0f, 16.0f, NULL);
        _messageContextSnapshotView.layer.shadowPath = sp;
        CGPathRelease(sp);
        [_messageContextScroll addSubview:_messageContextSnapshotView];
    }

    /* Reaction pill bar + signature two thought-bubble tail circles above bubble */
    CGFloat reactionW = MIN(312.0f, bounds.size.width - sideEdge * 2.0f);
    CGFloat reactionsY = bubbleY - reactionTailGap - reactionH;
    CGFloat reactionsX = msg.outgoing
        ? MIN(bounds.size.width - sideEdge - reactionW, CGRectGetMaxX(targetBubbleFrame) - reactionW)
        : MAX(sideEdge, targetBubbleFrame.origin.x);
    reactionsX = MAX(sideEdge, MIN(reactionsX, bounds.size.width - sideEdge - reactionW));

    UIColor *menuBgCol = isDark
        ? [UIColor colorWithWhite:(37.0f / 255.0f) alpha:(blurBackdrop ? 0.80f : 0.96f)]
        : [UIColor colorWithWhite:(249.0f / 255.0f) alpha:(blurBackdrop ? 0.82f : 0.96f)];
    UIColor *tailBgCol = isDark
        ? [UIColor colorWithWhite:(44.0f / 255.0f) alpha:0.94f]
        : [UIColor colorWithWhite:(247.0f / 255.0f) alpha:0.94f];

    _messageContextReactionBar = [[UIView alloc] initWithFrame:CGRectMake(reactionsX, reactionsY, reactionW, reactionH)];
    _messageContextReactionBar.backgroundColor = menuBgCol;
    _messageContextReactionBar.layer.cornerRadius = reactionH * 0.5f;
    _messageContextReactionBar.layer.masksToBounds = YES;
    _messageContextReactionBar.layer.borderWidth = 0.5f;
    _messageContextReactionBar.layer.borderColor = isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.12f].CGColor
        : [UIColor colorWithWhite:0.0f alpha:0.08f].CGColor;
    UIView *reactionBlur = MGCreateBlurView(isDark, _messageContextReactionBar.bounds, YES);
    if (reactionBlur) {
        reactionBlur.tag = 10;
        [_messageContextReactionBar addSubview:reactionBlur];
        [reactionBlur release];
    }
    [_messageContextScroll addSubview:_messageContextReactionBar];
    [self populateReactionBarButtons];

    CGFloat tailAnchorX = msg.outgoing
        ? MAX(reactionsX + 28.0f, MIN(CGRectGetMaxX(targetBubbleFrame) - 24.0f, reactionsX + reactionW - 36.0f))
        : MIN(reactionsX + reactionW - 28.0f, MAX(targetBubbleFrame.origin.x + 24.0f, reactionsX + 26.0f));
    _messageContextTailLarge = [[UIView alloc] initWithFrame:CGRectMake(tailAnchorX - 8.0f,
                                                                        reactionsY + reactionH - 4.0f,
                                                                        16.0f, 16.0f)];
    _messageContextTailLarge.backgroundColor = tailBgCol;
    _messageContextTailLarge.layer.cornerRadius = 8.0f;
    _messageContextTailLarge.userInteractionEnabled = NO;
    [_messageContextScroll addSubview:_messageContextTailLarge];

    _messageContextTailSmall = [[UIView alloc] initWithFrame:CGRectMake(tailAnchorX + (msg.outgoing ? 2.0f : -2.0f) - 4.0f,
                                                                        reactionsY + reactionH + 11.0f,
                                                                        8.0f, 8.0f)];
    _messageContextTailSmall.backgroundColor = tailBgCol;
    _messageContextTailSmall.layer.cornerRadius = 4.0f;
    _messageContextTailSmall.userInteractionEnabled = NO;
    [_messageContextScroll addSubview:_messageContextTailSmall];

    /* ContextActionsContainerNode: width 250, cornerRadius 14, aligned to bubble side */
    CGFloat panelX = msg.outgoing
        ? (CGRectGetMaxX(targetBubbleFrame) - panelW)
        : targetBubbleFrame.origin.x;
    panelX = MAX(sideEdge, MIN(panelX, bounds.size.width - sideEdge - panelW));
    CGFloat panelY = CGRectGetMaxY(targetBubbleFrame) + contentActionsSpacing;

    _messageContextPanel = [[UIView alloc] initWithFrame:CGRectMake(panelX, panelY, panelW, panelH)];
    /* Pop out of the corner nearest the bubble like Telegram's ContextActionsContainerNode. */
    _messageContextPanel.layer.anchorPoint = msg.outgoing ? CGPointMake(1.0f, 0.0f) : CGPointMake(0.0f, 0.0f);
    _messageContextPanel.frame = CGRectMake(panelX, panelY, panelW, panelH);
    _messageContextPanel.backgroundColor = menuBgCol;
    _messageContextPanel.layer.cornerRadius = 14.0f;
    _messageContextPanel.layer.masksToBounds = YES;
    _messageContextPanel.layer.borderWidth = 0.5f;
    _messageContextPanel.layer.borderColor = isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.12f].CGColor
        : [UIColor colorWithWhite:0.0f alpha:0.08f].CGColor;
    UIView *panelBlur = MGCreateBlurView(isDark, _messageContextPanel.bounds, YES);
    if (panelBlur) {
        panelBlur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [_messageContextPanel addSubview:panelBlur];
        [panelBlur release];
    }
    [_messageContextScroll addSubview:_messageContextPanel];

    UIColor *primaryCol = isDark ? [UIColor whiteColor] : [UIColor blackColor];
    UIColor *destructiveCol = isDark
        ? [UIColor colorWithRed:(235.0f / 255.0f) green:(85.0f / 255.0f) blue:(69.0f / 255.0f) alpha:1.0f]
        : [UIColor colorWithRed:1.0f green:(59.0f / 255.0f) blue:(48.0f / 255.0f) alpha:1.0f];
    UIColor *itemSepCol = isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.15f]
        : [UIColor colorWithRed:(60.0f / 255.0f) green:(60.0f / 255.0f) blue:(67.0f / 255.0f) alpha:0.20f];
    UIColor *sectionSepCol = isDark
        ? [UIColor colorWithWhite:0.0f alpha:0.20f]
        : [UIColor colorWithWhite:(138.0f / 255.0f) alpha:0.20f];
    UIColor *hlCol = isDark
        ? [UIColor colorWithWhite:1.0f alpha:0.15f]
        : [UIColor colorWithRed:(60.0f / 255.0f) green:(60.0f / 255.0f) blue:(67.0f / 255.0f) alpha:0.20f];
    UIImage *hlImg = MGSolidColorImage(hlCol);

    CGFloat curY = 0.0f;
    for (NSUInteger i = 0; i < actionSpecs.count; ++i) {
        NSDictionary *spec = [actionSpecs objectAtIndex:i];
        BOOL destructive = [[spec objectForKey:@"destructive"] boolValue];
        if (i > 0) {
            if (destructive) {
                UIView *sec = [[UIView alloc] initWithFrame:CGRectMake(0.0f, curY, panelW, sectionSepH)];
                sec.backgroundColor = sectionSepCol;
                [_messageContextPanel addSubview:sec];
                [sec release];
                curY += sectionSepH;
            } else {
                UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(0.0f, curY, panelW, px)];
                sep.backgroundColor = itemSepCol;
                [_messageContextPanel addSubview:sep];
                [sep release];
            }
        }

        NSString *title = [spec objectForKey:@"title"];
        MGIconKind iconKind = (MGIconKind)[[spec objectForKey:@"icon"] intValue];
        UIColor *rowCol = destructive ? destructiveCol : primaryCol;

        UIButton *item = [UIButton buttonWithType:UIButtonTypeCustom];
        item.frame = CGRectMake(0.0f, curY, panelW, rowH);
        item.tag = (NSInteger)i;
        item.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        item.contentEdgeInsets = UIEdgeInsetsMake(0.0f, 16.0f, 0.0f, 52.0f);
        item.titleLabel.font = [MGPlatform systemFontOfSize:(smallScreen ? 15.5f : 17.0f) semibold:NO];
        item.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [item setTitleColor:rowCol forState:UIControlStateNormal];
        [item setTitle:title forState:UIControlStateNormal];
        if (hlImg) [item setBackgroundImage:hlImg forState:UIControlStateHighlighted];
        [item addTarget:self action:@selector(onMessageContextMenuAction:) forControlEvents:UIControlEventTouchUpInside];
        [_messageContextPanel addSubview:item];

        UIImage *iconImg = [MGIconCatalog coloredIcon:iconKind size:(smallScreen ? 20.0f : 22.0f) color:rowCol];
        if (iconImg) {
            UIImageView *iconView = [[UIImageView alloc] initWithImage:iconImg];
            iconView.contentMode = UIViewContentModeCenter;
            iconView.userInteractionEnabled = NO;
            /* ContextActionNode.swift: right-aligned 32pt slot with 12pt trailing inset */
            iconView.frame = CGRectMake(panelW - 12.0f - 32.0f, curY + floorf((rowH - 32.0f) * 0.5f), 32.0f, 32.0f);
            [_messageContextPanel addSubview:iconView];
            [iconView release];
        }
        curY += rowH;
    }

    CGFloat totalScrollH = MAX(bounds.size.height, CGRectGetMaxY(_messageContextPanel.frame) + bottomInset);
    _messageContextScroll.contentSize = CGSizeMake(bounds.size.width, totalScrollH);
    scrollDismissBg.frame = CGRectMake(0.0f, 0.0f, bounds.size.width, totalScrollH);
    if (totalScrollH > bounds.size.height) {
        _messageContextScroll.contentOffset = CGPointMake(0.0f, totalScrollH - bounds.size.height);
    }

    _messageContextDismissButton.alpha = 0.0f;
    _messageContextReactionBar.alpha = 0.0f;
    _messageContextReactionBar.transform = CGAffineTransformMakeScale(0.80f, 0.80f);
    _messageContextTailLarge.alpha = 0.0f;
    _messageContextTailSmall.alpha = 0.0f;
    _messageContextPanel.alpha = 0.0f;
    _messageContextPanel.transform = CGAffineTransformMakeScale(0.82f, 0.82f);

    [MGAnimation springDuration:0.30 damping:0.78f velocity:0.40f animations:^{
        _messageContextDismissButton.alpha = 1.0f;
        _messageContextSnapshotView.frame = targetBubbleFrame;
        _messageContextReactionBar.alpha = 1.0f;
        _messageContextReactionBar.transform = CGAffineTransformIdentity;
        _messageContextTailLarge.alpha = 1.0f;
        _messageContextTailSmall.alpha = 1.0f;
        _messageContextPanel.alpha = 1.0f;
        _messageContextPanel.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)dismissMessageContextMenuKeepHidden:(BOOL)keepHidden {
    if (!_messageContextDismissButton) return;
    UIButton *dismissButton = [_messageContextDismissButton retain];
    MGMessageBubbleCell *sourceCell = [_messageContextSourceCell retain];
    UIView *panel = [_messageContextPanel retain];
    UIView *reactionBar = [_messageContextReactionBar retain];
    dismissButton.userInteractionEnabled = NO;
    [_messageContextDismissButton release];
    _messageContextDismissButton = nil;
    [_messageContextBlurView release];
    _messageContextBlurView = nil;
    [_messageContextScroll release];
    _messageContextScroll = nil;
    [_messageContextPanel release];
    _messageContextPanel = nil;
    [_messageContextReactionBar release];
    _messageContextReactionBar = nil;
    [_messageContextTailLarge release];
    _messageContextTailLarge = nil;
    [_messageContextTailSmall release];
    _messageContextTailSmall = nil;
    [_messageContextSnapshotView release];
    _messageContextSnapshotView = nil;
    [_messageContextSourceCell release];
    _messageContextSourceCell = nil;
    [_messageContextActions release];
    _messageContextActions = nil;
    [_messageContextReactionEmojis release];
    _messageContextReactionEmojis = nil;
    _messageContextReactionsExpanded = NO;
    [UIView animateWithDuration:0.16f delay:0.0f
                        options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        dismissButton.alpha = 0.0f;
        panel.transform = CGAffineTransformMakeScale(0.90f, 0.90f);
        reactionBar.transform = CGAffineTransformMakeScale(0.84f, 0.84f);
    } completion:^(BOOL finished) {
        (void)finished;
        if (!keepHidden) {
            sourceCell.contentView.alpha = 1.0f;
        }
        [panel release];
        [reactionBar release];
        [dismissButton removeFromSuperview];
        [dismissButton release];
        [sourceCell release];
    }];
}

- (void)dismissMessageContextMenu {
    [self dismissMessageContextMenuKeepHidden:NO];
}

- (void)dismissForwardSheet {
    if (!_forwardOverlay) return;
    UIView *ov = [_forwardOverlay retain];
    UIView *card = [[ov viewWithTag:7710] retain];
    [_forwardOverlay release];
    _forwardOverlay = nil;
    [_forwardDialogs release];
    _forwardDialogs = nil;
    [_forwardMsg release];
    _forwardMsg = nil;
    [UIView animateWithDuration:0.16f delay:0.0f
                        options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        ov.alpha = 0.0f;
        card.transform = CGAffineTransformMakeScale(0.94f, 0.94f);
    } completion:^(BOOL finished) {
        (void)finished;
        [card release];
        [ov removeFromSuperview];
        [ov release];
    }];
}

- (void)presentForwardSheetForMessage:(MGMessageItem *)msg {
    [self dismissForwardSheet];
    if (!msg) return;
    _forwardMsg = [msg retain];
    NSMutableArray *list = [NSMutableArray array];
    MGDialogItem *saved = [[[MGDialogItem alloc] init] autorelease];
    saved.peerId = [[MGSession shared] selfUserId];
    saved.peerType = 1;
    saved.title = MGLoc(@"Settings.SavedMessages");
    if (saved.peerId != 0) [list addObject:saved];
    for (MGDialogItem *d in [[MGSession shared] cachedDialogs]) {
        if (d.peerId != saved.peerId) [list addObject:d];
        if (list.count >= 30) break;
    }
    _forwardDialogs = [list copy];

    MGTheme *th = [MGTheme current];
    CGRect b = self.view.bounds;
    _forwardOverlay = [[UIView alloc] initWithFrame:b];
    _forwardOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.48f];
    _forwardOverlay.alpha = 0.0f;
    [self.view addSubview:_forwardOverlay];

    UIButton *bgBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    bgBtn.frame = b;
    [bgBtn addTarget:self action:@selector(dismissForwardSheet) forControlEvents:UIControlEventTouchUpInside];
    [_forwardOverlay addSubview:bgBtn];

    CGFloat cardW = MIN(310.0f, b.size.width - 36.0f);
    CGFloat headerH = 48.0f;
    CGFloat rowH = 50.0f;
    CGFloat cardH = MIN(b.size.height - 120.0f, headerH + (CGFloat)MAX(1, _forwardDialogs.count) * rowH);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(floorf((b.size.width - cardW) * 0.5f),
                                                            floorf((b.size.height - cardH) * 0.5f),
                                                            cardW, cardH)];
    card.backgroundColor = th.surfaceColor;
    card.layer.cornerRadius = 18.0f;
    card.layer.masksToBounds = YES;
    card.tag = 7710;
    card.transform = CGAffineTransformMakeScale(0.90f, 0.90f);
    [_forwardOverlay addSubview:card];

    UILabel *hdr = [[UILabel alloc] initWithFrame:CGRectMake(16.0f, 0.0f, cardW - 56.0f, headerH)];
    hdr.text = MGLoc(@"Chat.ForwardTo");
    hdr.font = [MGPlatform roundedFontOfSize:17.0f bold:YES];
    hdr.textColor = th.primaryTextColor;
    hdr.backgroundColor = [UIColor clearColor];
    [card addSubview:hdr];
    [hdr release];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    closeBtn.frame = CGRectMake(cardW - 44.0f, 4.0f, 40.0f, 40.0f);
    [MGIconCatalog applyIcon:MGIconClose size:18.0f color:th.secondaryTextColor toButton:closeBtn];
    [closeBtn addTarget:self action:@selector(dismissForwardSheet) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:closeBtn];

    UIScrollView *sv = [[UIScrollView alloc] initWithFrame:CGRectMake(0.0f, headerH, cardW, cardH - headerH)];
    sv.contentSize = CGSizeMake(cardW, (CGFloat)_forwardDialogs.count * rowH);
    [card addSubview:sv];
    for (NSUInteger i = 0; i < _forwardDialogs.count; ++i) {
        MGDialogItem *d = [_forwardDialogs objectAtIndex:i];
        CGFloat y = (CGFloat)i * rowH;
        UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(60.0f, y, cardW - 60.0f, 0.5f)];
        sep.backgroundColor = th.separatorColor;
        [sv addSubview:sep];
        [sep release];

        MGAvatarView *av = [[MGAvatarView alloc] initWithFrame:CGRectMake(14.0f, y + 7.0f, 36.0f, 36.0f)];
        [av configureWithPeerId:d.peerId title:d.title online:NO hasStory:NO];
        [sv addSubview:av];
        [av release];

        UIButton *row = [UIButton buttonWithType:UIButtonTypeCustom];
        row.frame = CGRectMake(0.0f, y, cardW, rowH);
        row.tag = (NSInteger)i;
        row.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        row.contentEdgeInsets = UIEdgeInsetsMake(0.0f, 60.0f, 0.0f, 16.0f);
        row.titleLabel.font = [MGPlatform systemFontOfSize:16.0f semibold:NO];
        row.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [row setTitleColor:th.primaryTextColor forState:UIControlStateNormal];
        [row setTitle:d.title forState:UIControlStateNormal];
        [row addTarget:self action:@selector(onForwardDialogTap:) forControlEvents:UIControlEventTouchUpInside];
        [MGAnimation attachHighlightAlphaToButton:row];
        [sv addSubview:row];
    }
    [sv release];
    [card release];

    [UIView animateWithDuration:0.20f animations:^{
        _forwardOverlay.alpha = 1.0f;
    }];
    [MGAnimation springDuration:0.34 damping:0.80f velocity:0.45f animations:^{
        card.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)onForwardDialogTap:(UIButton *)btn {
    NSInteger idx = btn.tag;
    if (idx < 0 || idx >= (NSInteger)_forwardDialogs.count) return;
    MGDialogItem *target = [[_forwardDialogs objectAtIndex:(NSUInteger)idx] retain];
    MGMessageItem *msg = [[_forwardMsg retain] autorelease];
    [self dismissForwardSheet];
    if (msg && target) {
        [[MGSession shared] forwardMessageId:msg.msgId fromDialog:_dialog toDialog:target completion:^(NSString *error) {
            if (error.length) [self showToastMessage:error];
            else [self showToastMessage:MGLoc(@"Chat.Forwarded")];
        }];
    }
    [target release];
}

- (void)onMessageContextMenuAction:(UIButton *)button {
    NSInteger index = button.tag;
    if (index < 0 || index >= (NSInteger)_messageContextActions.count) return;
    NSDictionary *spec = [[_messageContextActions objectAtIndex:(NSUInteger)index] retain];
    NSString *actionId = [[spec objectForKey:@"id"] retain];
    [spec release];
    MGMessageItem *msg = [[_actionMenuMsg retain] autorelease];
    BOOL isDelete = [actionId isEqualToString:@"delete"];
    UIImage *snapImg = isDelete ? [_messageContextSnapshotView.image retain] : nil;
    CGRect snapBox = isDelete && _messageContextSnapshotView ? [_messageContextSnapshotView convertRect:_messageContextSnapshotView.bounds toView:self.view] : CGRectZero;
    [self dismissMessageContextMenuKeepHidden:isDelete];
    [_actionMenuMsg release];
    _actionMenuMsg = nil;
    if (!msg) {
        [snapImg release];
        [actionId release];
        return;
    }

    if (isDelete) {
        [self disintegrateAndDeleteMessage:msg snapshotImage:snapImg atRect:snapBox];
        [snapImg release];
    } else if ([actionId isEqualToString:@"reply"]) {
        [self startReplyToMessage:msg];
    } else if ([actionId isEqualToString:@"edit"] && msg.text.length > 0) {
        [self startEditMessage:msg];
    } else if ([actionId isEqualToString:@"translate"] && msg.text.length > 0) {
        BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
        NSString *lang = [MGPlatform preferredLanguageCode];
        if (!lang.length) lang = @"en";
        [[MGSession shared] translateText:msg.text toLang:lang completion:^(NSString *translatedText, NSString *error) {
            if (error.length) {
                [MGAlertSheet showInfoTitle:MGLoc(@"Common.Error")
                                    message:error
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view];
            } else {
                NSString *body = translatedText.length ? translatedText : (ru ? @"Нет перевода" : @"No translation");
                [MGAlertSheet showInfoTitle:(ru ? @"Перевод" : @"Translation")
                                    message:body
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view];
            }
        }];
    } else if ([actionId isEqualToString:@"transcribe"] && msg.msgId > 0) {
        BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
        [[MGSession shared] transcribeAudioForDialog:_dialog messageId:msg.msgId completion:^(NSString *text, BOOL pending, int64_t transcriptionId, NSString *error) {
            (void)transcriptionId;
            if (error.length) {
                [MGAlertSheet showInfoTitle:MGLoc(@"Common.Error")
                                    message:error
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view];
            } else if (pending && !text.length) {
                [MGAlertSheet showInfoTitle:(ru ? @"Расшифровка" : @"Transcription")
                                    message:(ru ? @"Расшифровка выполняется..." : @"Pending...")
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view];
            } else {
                NSString *body = text.length ? text : (ru ? @"Пусто" : @"Empty");
                if (pending) {
                    body = [NSString stringWithFormat:@"%@\n\n(%@)", body, (ru ? @"выполняется..." : @"pending...")];
                }
                [MGAlertSheet showInfoTitle:(ru ? @"Расшифровка" : @"Transcription")
                                    message:body
                                    okTitle:MGLoc(@"Common.OK")
                                     inView:self.view];
            }
        }];
    } else if ([actionId isEqualToString:@"copy"] && msg.text.length > 0) {
        [UIPasteboard generalPasteboard].string = msg.text;
        [self showToastMessage:MGLoc(@"Bot.Copied")];
    } else if ([actionId isEqualToString:@"copy_image"]) {
        UIImage *img = [[MGSession shared] cachedFullPhotoImageForMessage:msg];
        if (!img) {
            NSString *p = [[MGSession shared] cachedPhotoPathForMessage:msg];
            if (p.length) img = [UIImage imageWithContentsOfFile:p];
        }
        if (img) {
            [UIPasteboard generalPasteboard].image = img;
            [self showToastMessage:MGLoc(@"Bot.Copied")];
        }
    } else if ([actionId isEqualToString:@"save"]) {
        UIImage *img = [[MGSession shared] cachedFullPhotoImageForMessage:msg];
        if (!img) {
            NSString *p = [[MGSession shared] cachedPhotoPathForMessage:msg];
            if (p.length) img = [UIImage imageWithContentsOfFile:p];
        }
        if (img) {
            UIImageWriteToSavedPhotosAlbum(img, nil, NULL, NULL);
            [self showToastMessage:MGLoc(@"Chat.SavedToGallery")];
        }
    } else if ([actionId isEqualToString:@"forward"]) {
        [self presentForwardSheetForMessage:msg];
    } else if ([actionId isEqualToString:@"pin"] || [actionId isEqualToString:@"unpin"]) {
        BOOL unpin = [actionId isEqualToString:@"unpin"];
        _pinnedBarDismissed = NO;
        [[MGSession shared] pinMessageId:msg.msgId inDialog:_dialog unpin:unpin completion:^(NSString *error) {
            if (error.length) [self showToastMessage:error];
            else [self refreshPinnedMessages];
        }];
    }
    [actionId release];
}

- (void)playStandaloneReactionAnimationForEmoji:(NSString *)emoji message:(MGMessageItem *)msg {
    if (!emoji.length || !msg) return;
    MGMessageBubbleCell *cell = [self visibleCellForMessageId:msg.msgId];
    CGPoint center = CGPointMake(self.view.bounds.size.width * 0.5f, self.view.bounds.size.height * 0.5f);
    if (cell) {
        CGRect br = [cell.bubbleView convertRect:cell.bubbleView.bounds toView:self.view];
        center = CGPointMake(msg.outgoing ? (br.origin.x + 28.0f) : (CGRectGetMaxX(br) - 28.0f),
                             CGRectGetMaxY(br) - 18.0f);
    }
    UIView *host = [[UIView alloc] initWithFrame:CGRectMake(center.x - 84.0f, center.y - 84.0f, 168.0f, 168.0f)];
    host.userInteractionEnabled = NO;
    host.backgroundColor = [UIColor clearColor];
    [self.view addSubview:host];

    BOOL hasLottie = NO;
    NSData *aroundData = [[MGSession shared] reactionTgsDataForEmoji:emoji kind:3];
    if (aroundData.length > 0) {
        MGLottieView *aroundView = [[MGLottieView alloc] initWithFrame:host.bounds];
        aroundView.loopCount = 1;
        if ([aroundView loadTGSData:aroundData cacheKey:[NSString stringWithFormat:@"rx3_%@", emoji]]) {
            [host addSubview:aroundView];
            [aroundView play];
            hasLottie = YES;
        }
        [aroundView release];
    }

    NSData *centerData = [[MGSession shared] reactionTgsDataForEmoji:emoji kind:4];
    if (centerData.length > 0) {
        MGLottieView *centerView = [[MGLottieView alloc] initWithFrame:CGRectMake(44.0f, 44.0f, 80.0f, 80.0f)];
        centerView.loopCount = 1;
        if ([centerView loadTGSData:centerData cacheKey:[NSString stringWithFormat:@"rx4_%@", emoji]]) {
            centerView.completion = ^(BOOL finished) {
                (void)finished;
                [UIView animateWithDuration:0.18f animations:^{
                    host.alpha = 0.0f;
                } completion:^(BOOL fin) {
                    (void)fin;
                    [host removeFromSuperview];
                    [host release];
                }];
            };
            [host addSubview:centerView];
            [centerView play];
            [centerView release];
            return;
        }
        [centerView release];
    }

    /* Fallback if .tgs is still downloading: Apple Color Emoji burst + CAEmitterLayer particles */
    NSArray *runs = MGEmojiInlineRuns(emoji);
    UIImage *eImg = runs.count ? [[runs objectAtIndex:0] objectForKey:@"image"] : nil;
    if (eImg) {
        if (!hasLottie) {
            CAEmitterLayer *emitter = [CAEmitterLayer layer];
            emitter.emitterPosition = CGPointMake(84.0f, 84.0f);
            emitter.emitterShape = kCAEmitterLayerCircle;
            emitter.emitterSize = CGSizeMake(14.0f, 14.0f);
            emitter.renderMode = kCAEmitterLayerAdditive;
            CAEmitterCell *ec = [CAEmitterCell emitterCell];
            ec.contents = (id)eImg.CGImage;
            ec.birthRate = 28.0f;
            ec.lifetime = 0.55f;
            ec.velocity = 135.0f;
            ec.velocityRange = 45.0f;
            ec.scale = 0.16f;
            ec.scaleSpeed = -0.22f;
            ec.alphaSpeed = -1.6f;
            ec.emissionRange = (CGFloat)(M_PI * 2.0);
            emitter.emitterCells = [NSArray arrayWithObject:ec];
            [host.layer addSublayer:emitter];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.14 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                emitter.birthRate = 0.0f;
            });
        }
        UIImageView *iv = [[UIImageView alloc] initWithImage:eImg];
        iv.frame = CGRectMake(54.0f, 54.0f, 60.0f, 60.0f);
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.transform = CGAffineTransformMakeScale(0.25f, 0.25f);
        [host addSubview:iv];
        [MGAnimation springDuration:0.36 damping:0.58f velocity:0.6f animations:^{
            iv.transform = CGAffineTransformMakeScale(1.15f, 1.15f);
        } completion:^(BOOL fin) {
            (void)fin;
            [UIView animateWithDuration:0.24f delay:0.18f options:0 animations:^{
                iv.transform = CGAffineTransformMakeScale(0.35f, 0.35f);
                host.alpha = 0.0f;
            } completion:^(BOOL fin2) {
                (void)fin2;
                [iv release];
                [host removeFromSuperview];
                [host release];
            }];
        }];
    } else {
        [host removeFromSuperview];
        [host release];
    }
}

- (void)triggerReactionEmoji:(NSString *)emoji forMessage:(MGMessageItem *)msg {
    if (!msg || !emoji.length || msg.msgId <= 0) return;
    NSString *norm = [[MGSession shared] normalizeReactionKey:emoji];
    BOOL wasChosen = NO;
    for (NSDictionary *r in [msg reactionItems]) {
        NSString *k = [[MGSession shared] normalizeReactionKey:[r objectForKey:@"key"]];
        if ([k isEqualToString:norm] && [[r objectForKey:@"chosen"] boolValue]) {
            wasChosen = YES;
            break;
        }
    }
    if (!wasChosen) {
        [self playStandaloneReactionAnimationForEmoji:norm message:msg];
    } else {
        [MGPlatform triggerSelectionHaptic];
    }
    /* Force immediate visual update for both adding and removing reactions. */
    msg.cachedLayoutWidth = 0.0f;
    [[MGSession shared] sendReaction:norm toDialog:_dialog messageId:msg.msgId completion:^(NSString *error) {
        if (error.length) [self showToastMessage:error];
    }];
}

- (void)onMessageContextQuickReaction:(UIButton *)button {
    NSInteger index = button.tag - 100;
    if (index < 0 || index >= (NSInteger)_messageContextReactionEmojis.count) return;
    NSString *emoji = [[_messageContextReactionEmojis objectAtIndex:(NSUInteger)index] retain];
    MGMessageItem *msg = [[_actionMenuMsg retain] autorelease];
    [self dismissMessageContextMenu];
    [_actionMenuMsg release];
    _actionMenuMsg = nil;
    if (msg) {
        [self triggerReactionEmoji:emoji forMessage:msg];
    }
    [emoji release];
}

- (void)messageCell:(MGMessageBubbleCell *)cell didTapReactionKey:(NSString *)key forMessage:(MGMessageItem *)msg {
    (void)cell;
    [self triggerReactionEmoji:key forMessage:msg];
}

- (void)dismissReactionPreviewOverlay {
    if (!_reactionPreviewOverlay) return;
    UIButton *ov = [_reactionPreviewOverlay retain];
    UIView *stickerHost = [[ov viewWithTag:9101] retain];
    UIView *card = [[ov viewWithTag:9102] retain];
    UIView *pillClone = [[ov viewWithTag:9103] retain];
    ov.userInteractionEnabled = NO;
    [_reactionPreviewOverlay release];
    _reactionPreviewOverlay = nil;
    [UIView animateWithDuration:0.16f delay:0.0f
                        options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        ov.alpha = 0.0f;
        stickerHost.transform = CGAffineTransformMakeScale(0.55f, 0.55f);
        card.transform = CGAffineTransformMakeScale(0.90f, 0.90f);
        pillClone.transform = CGAffineTransformMakeScale(0.86f, 0.86f);
    } completion:^(BOOL finished) {
        (void)finished;
        [stickerHost release];
        [card release];
        [pillClone release];
        [ov removeFromSuperview];
        [ov release];
    }];
}

- (NSString *)formattedReactionTime:(int32_t)ts {
    if (ts <= 0) return @"";
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    NSDate *dt = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)ts];
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSUInteger units = NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay;
    NSDateComponents *a = [cal components:units fromDate:dt];
    NSDateComponents *today = [cal components:units fromDate:[NSDate date]];
    NSDateComponents *yest = [cal components:units fromDate:[NSDate dateWithTimeIntervalSinceNow:-86400.0]];
    static NSDateFormatter *sTimeFmt = nil, *sDateFmt = nil;
    if (!sTimeFmt) {
        sTimeFmt = [[NSDateFormatter alloc] init];
        sTimeFmt.locale = [NSLocale currentLocale];
        sTimeFmt.dateFormat = @"HH:mm:ss";
        sDateFmt = [[NSDateFormatter alloc] init];
        sDateFmt.locale = [NSLocale currentLocale];
        sDateFmt.dateFormat = @"d MMM";
    }
    NSString *tstr = [sTimeFmt stringFromDate:dt];
    if (a.year == today.year && a.month == today.month && a.day == today.day) {
        return ru ? [NSString stringWithFormat:@"♡ сегодня в %@", tstr] : [NSString stringWithFormat:@"♡ today at %@", tstr];
    }
    if (a.year == yest.year && a.month == yest.month && a.day == yest.day) {
        return ru ? [NSString stringWithFormat:@"♡ вчера в %@", tstr] : [NSString stringWithFormat:@"♡ yesterday at %@", tstr];
    }
    return ru
        ? [NSString stringWithFormat:@"♡ %@ в %@", [sDateFmt stringFromDate:dt], tstr]
        : [NSString stringWithFormat:@"♡ %@ at %@", [sDateFmt stringFromDate:dt], tstr];
}

- (void)messageCell:(MGMessageBubbleCell *)cell didLongPressReactionEntry:(NSDictionary *)entry pillButton:(UIButton *)pillButton forMessage:(MGMessageItem *)msg {
    (void)cell;
    if (!entry || !msg) return;
    [self dismissReactionPreviewOverlay];

    NSString *key = [entry objectForKey:@"key"];
    NSString *display = [entry objectForKey:@"display"];
    NSInteger cnt = [[entry objectForKey:@"count"] integerValue];
    NSArray *reactors = [entry objectForKey:@"reactors"];

    MGTheme *th = [MGTheme current];
    BOOL isDark = th.isDark;
    CGRect bounds = self.view.bounds;

    _reactionPreviewOverlay = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _reactionPreviewOverlay.frame = bounds;
    _reactionPreviewOverlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    UIView *blur = MGCreateBlurView(YES, bounds, NO);
    if (blur) {
        blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [_reactionPreviewOverlay addSubview:blur];
        [blur release];
        _reactionPreviewOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.42f];
    } else {
        _reactionPreviewOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.68f];
    }
    [_reactionPreviewOverlay addTarget:self action:@selector(dismissReactionPreviewOverlay) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_reactionPreviewOverlay];

    CGRect pillRect = pillButton
        ? [pillButton convertRect:pillButton.bounds toView:self.view]
        : CGRectMake(floorf((bounds.size.width - 70.0f) * 0.5f), floorf(bounds.size.height * 0.55f), 70.0f, 28.0f);

    NSUInteger rowCnt = reactors.count > 0 ? MIN((NSUInteger)6, reactors.count) : 1;
    CGFloat cardW = MIN(264.0f, bounds.size.width - 36.0f);
    CGFloat rowH = 44.0f;
    CGFloat cardH = 12.0f + (CGFloat)rowCnt * rowH;
    CGFloat stickerSize = 84.0f;

    CGFloat cardX = MAX(16.0f, MIN(pillRect.origin.x, bounds.size.width - 16.0f - cardW));
    CGFloat cardY = pillRect.origin.y - 10.0f - cardH;
    CGFloat topMin = [MGPlatform safeAreaInsetsForView:self.view].top + stickerSize + 20.0f;
    if (cardY < topMin) cardY = topMin;
    if (cardY + cardH > bounds.size.height - 56.0f) cardY = bounds.size.height - 56.0f - cardH;
    CGFloat stickerY = cardY - stickerSize - 10.0f;
    CGFloat stickerX = cardX + floorf((cardW - stickerSize) * 0.5f);

    /* Large animated .tgs reaction sticker above card (like @image-5.png) */
    UIView *stickerHost = [[UIView alloc] initWithFrame:CGRectMake(stickerX, stickerY, stickerSize, stickerSize)];
    stickerHost.userInteractionEnabled = NO;
    stickerHost.backgroundColor = [UIColor clearColor];
    NSData *tgsData = [[MGSession shared] reactionTgsDataForEmoji:key kind:4];
    if (!tgsData.length) tgsData = [[MGSession shared] reactionTgsDataForEmoji:key kind:0];
    BOOL loadedTgs = NO;
    if (tgsData.length > 0) {
        MGLottieView *lv = [[MGLottieView alloc] initWithFrame:stickerHost.bounds];
        lv.loopCount = 0;
        if ([lv loadTGSData:tgsData cacheKey:[NSString stringWithFormat:@"rxp_%@", key]]) {
            [lv play];
            [stickerHost addSubview:lv];
            loadedTgs = YES;
        }
        [lv release];
    }
    if (!loadedTgs) {
        NSArray *runs = MGEmojiInlineRuns(display);
        UIImage *eImg = runs.count ? [[runs objectAtIndex:0] objectForKey:@"image"] : nil;
        UIImageView *iv = [[UIImageView alloc] initWithImage:eImg];
        iv.frame = stickerHost.bounds;
        iv.contentMode = UIViewContentModeScaleAspectFit;
        [stickerHost addSubview:iv];
        [iv release];
    }
    stickerHost.tag = 9101;
    [_reactionPreviewOverlay addSubview:stickerHost];

    /* Frosted card listing reactors with timestamps */
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(cardX, cardY, cardW, cardH)];
    card.backgroundColor = isDark
        ? [UIColor colorWithWhite:0.16f alpha:0.92f]
        : [UIColor colorWithWhite:0.18f alpha:0.88f];
    card.layer.cornerRadius = 14.0f;
    card.layer.masksToBounds = YES;
    card.userInteractionEnabled = NO;
    card.tag = 9102;
    [_reactionPreviewOverlay addSubview:card];

    if (reactors.count > 0) {
        for (NSUInteger i = 0; i < rowCnt; ++i) {
            NSDictionary *rr = [reactors objectAtIndex:i];
            int64_t rpid = [[rr objectForKey:@"peerId"] longLongValue];
            int32_t rdate = [[rr objectForKey:@"date"] intValue];
            NSString *rtitle = MGReactorDisplayTitle(rpid);
            CGFloat ry = 6.0f + (CGFloat)i * rowH;

            MGAvatarView *av = [[MGAvatarView alloc] initWithFrame:CGRectMake(12.0f, ry + 7.0f, 30.0f, 30.0f)];
            [av configureWithPeerId:rpid title:rtitle online:NO hasStory:NO];
            [card addSubview:av];
            [av release];

            UILabel *nl = [[UILabel alloc] initWithFrame:CGRectMake(52.0f, ry + 5.0f, cardW - 64.0f, 18.0f)];
            nl.text = rtitle;
            nl.font = [MGPlatform systemFontOfSize:14.5f semibold:YES];
            nl.textColor = [UIColor whiteColor];
            nl.backgroundColor = [UIColor clearColor];
            [card addSubview:nl];
            [nl release];

            UILabel *tl = [[UILabel alloc] initWithFrame:CGRectMake(52.0f, ry + 23.0f, cardW - 64.0f, 15.0f)];
            tl.text = [self formattedReactionTime:rdate];
            tl.font = [MGPlatform systemFontOfSize:12.0f bold:NO];
            tl.textColor = [UIColor colorWithWhite:1.0f alpha:0.62f];
            tl.backgroundColor = [UIColor clearColor];
            [card addSubview:tl];
            [tl release];
        }
    } else {
        UILabel *cl = [[UILabel alloc] initWithFrame:CGRectMake(14.0f, 6.0f, cardW - 28.0f, rowH)];
        BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
        cl.text = ru ? [NSString stringWithFormat:@"Реакций: %ld", (long)cnt] : [NSString stringWithFormat:@"Reactions: %ld", (long)cnt];
        cl.font = [MGPlatform systemFontOfSize:15.0f semibold:YES];
        cl.textColor = [UIColor whiteColor];
        cl.textAlignment = NSTextAlignmentCenter;
        cl.backgroundColor = [UIColor clearColor];
        [card addSubview:cl];
        [cl release];
    }

    /* Highlighted reaction pill snapshot right below the card */
    UIView *pillClone = [[UIView alloc] initWithFrame:CGRectMake(cardX, CGRectGetMaxY(card.frame) + 8.0f,
                                                                 MAX(54.0f, pillRect.size.width), 28.0f)];
    pillClone.backgroundColor = th.accentColor;
    pillClone.layer.cornerRadius = 14.0f;
    pillClone.userInteractionEnabled = NO;
    NSArray *runs = MGEmojiInlineRuns(display);
    UIImage *eImg = runs.count ? [[runs objectAtIndex:0] objectForKey:@"image"] : nil;
    UIImageView *piv = [[UIImageView alloc] initWithImage:eImg];
    piv.frame = CGRectMake(8.0f, 5.0f, 18.0f, 18.0f);
    piv.contentMode = UIViewContentModeScaleAspectFit;
    [pillClone addSubview:piv];
    [piv release];
    if (cnt <= 3 && reactors.count > 0 && reactors.count <= 3) {
        NSUInteger avCnt = MIN((NSUInteger)3, reactors.count);
        for (NSUInteger ai = 0; ai < avCnt; ++ai) {
            int64_t rpid = [[[reactors objectAtIndex:ai] objectForKey:@"peerId"] longLongValue];
            NSString *rt = MGReactorDisplayTitle(rpid);
            MGAvatarView *av = [[MGAvatarView alloc] initWithFrame:CGRectMake(31.0f + (CGFloat)ai * 13.0f, 5.0f, 18.0f, 18.0f)];
            av.layer.cornerRadius = 9.0f;
            av.layer.masksToBounds = YES;
            av.layer.borderWidth = 1.2f;
            av.layer.borderColor = th.accentColor.CGColor;
            [av configureWithPeerId:rpid title:rt online:NO hasStory:NO];
            [pillClone addSubview:av];
            [av release];
        }
    } else {
        UILabel *pcl = [[UILabel alloc] initWithFrame:CGRectMake(30.0f, 0.0f, pillClone.bounds.size.width - 36.0f, 28.0f)];
        pcl.text = [NSString stringWithFormat:@"%ld", (long)cnt];
        pcl.font = [MGPlatform systemFontOfSize:12.0f semibold:YES];
        pcl.textColor = [UIColor whiteColor];
        pcl.backgroundColor = [UIColor clearColor];
        [pillClone addSubview:pcl];
        [pcl release];
    }
    pillClone.tag = 9103;
    [_reactionPreviewOverlay addSubview:pillClone];

    _reactionPreviewOverlay.alpha = 0.0f;
    stickerHost.transform = CGAffineTransformMakeScale(0.35f, 0.35f);
    card.transform = CGAffineTransformMakeScale(0.90f, 0.90f);
    pillClone.transform = CGAffineTransformMakeScale(0.60f, 0.60f);
    [MGAnimation springDuration:0.30 damping:0.76f velocity:0.4f animations:^{
        _reactionPreviewOverlay.alpha = 1.0f;
        stickerHost.transform = CGAffineTransformIdentity;
        card.transform = CGAffineTransformIdentity;
        pillClone.transform = CGAffineTransformIdentity;
    } completion:nil];
    [stickerHost release];
    [card release];
    [pillClone release];
}

- (void)disintegrateAndDeleteMessage:(MGMessageItem *)msg snapshotImage:(UIImage *)snapOverride atRect:(CGRect)boxOverride {
    if (!msg) return;
    if (_playingVoiceMsgId == msg.msgId) [self stopVoicePlayback];
    if (_playingRoundMsgId == msg.msgId) [self stopRoundPlayback];

    CGRect box = boxOverride;
    UIImage *snap = snapOverride;
    MGMessageBubbleCell *cell = nil;

    NSUInteger idx = NSNotFound;
    for (NSUInteger i = 0; i < _messages.count; ++i) {
        if (((MGMessageItem *)[_messages objectAtIndex:i]).msgId == msg.msgId) {
            idx = i;
            break;
        }
    }
    if (idx != NSNotFound) {
        NSIndexPath *ip = [NSIndexPath indexPathForRow:(NSInteger)idx inSection:0];
        cell = (MGMessageBubbleCell *)[_tableView cellForRowAtIndexPath:ip];
    }

    if (!snap && [cell isKindOfClass:[MGMessageBubbleCell class]]) {
        snap = [cell snapshotForDisintegrationWithOutFrame:&box inView:self.view];
    }
    if (cell) {
        cell.contentView.alpha = 0.0f;
    }

    if (snap && snap.CGImage && box.size.width > 8.0f && box.size.height > 8.0f) {
        UIView *fxLayerHost = [[[UIView alloc] initWithFrame:self.view.bounds] autorelease];
        fxLayerHost.userInteractionEnabled = NO;
        [self.view addSubview:fxLayerHost];

        CGFloat scale = snap.scale;
        if (scale < 1.0f) scale = 1.0f;
        int cols = 10;
        int rows = 6;
        CGFloat tileW = box.size.width / (CGFloat)cols;
        CGFloat tileH = box.size.height / (CGFloat)rows;
        CGImageRef srcCG = snap.CGImage;

        for (int r = 0; r < rows; ++r) {
            for (int c = 0; c < cols; ++c) {
                CGRect pxRect = CGRectMake((CGFloat)c * tileW * scale, (CGFloat)r * tileH * scale,
                                           tileW * scale, tileH * scale);
                CGImageRef shardImg = CGImageCreateWithImageInRect(srcCG, pxRect);
                if (!shardImg) continue;

                CALayer *shard = [CALayer layer];
                shard.frame = CGRectMake(box.origin.x + (CGFloat)c * tileW,
                                         box.origin.y + (CGFloat)r * tileH,
                                         tileW, tileH);
                shard.contents = (id)shardImg;
                CGImageRelease(shardImg);
                [fxLayerHost.layer addSublayer:shard];

                double delay = ((double)c / (double)cols) * 0.16 + ((double)(rows - 1 - r) / (double)rows) * 0.08 + ((double)(arc4random_uniform(40)) / 1000.0);
                CGFloat dx = (CGFloat)((int)arc4random_uniform(46) - 12);
                CGFloat dy = -(CGFloat)(18 + (int)arc4random_uniform(48));
                CGFloat rot = ((CGFloat)((int)arc4random_uniform(140) - 70)) * ((CGFloat)M_PI / 180.0f);

                CABasicAnimation *posAnim = [CABasicAnimation animationWithKeyPath:@"position"];
                posAnim.fromValue = [NSValue valueWithCGPoint:shard.position];
                posAnim.toValue = [NSValue valueWithCGPoint:CGPointMake(shard.position.x + dx, shard.position.y + dy)];

                CABasicAnimation *opAnim = [CABasicAnimation animationWithKeyPath:@"opacity"];
                opAnim.fromValue = [NSNumber numberWithFloat:1.0f];
                opAnim.toValue = [NSNumber numberWithFloat:0.0f];

                CABasicAnimation *scAnim = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
                scAnim.fromValue = [NSNumber numberWithFloat:1.0f];
                scAnim.toValue = [NSNumber numberWithFloat:0.15f];

                CABasicAnimation *rotAnim = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
                rotAnim.fromValue = [NSNumber numberWithFloat:0.0f];
                rotAnim.toValue = [NSNumber numberWithFloat:rot];

                CAAnimationGroup *grp = [CAAnimationGroup animation];
                grp.animations = [NSArray arrayWithObjects:posAnim, opAnim, scAnim, rotAnim, nil];
                grp.duration = 0.52;
                grp.beginTime = CACurrentMediaTime() + delay;
                grp.fillMode = kCAFillModeForwards;
                grp.removedOnCompletion = NO;
                grp.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
                [shard addAnimation:grp forKey:@"dust"];
            }
        }

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.82 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [fxLayerHost removeFromSuperview];
        });
    }

    int32_t targetMsgId = msg.msgId;
    MGMessageItem *delCopy = [msg retain];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSUInteger curIdx = NSNotFound;
        for (NSUInteger i = 0; i < _messages.count; ++i) {
            if (((MGMessageItem *)[_messages objectAtIndex:i]).msgId == targetMsgId) {
                curIdx = i;
                break;
            }
        }
        if (curIdx != NSNotFound) {
            NSMutableArray *next = [NSMutableArray arrayWithArray:_messages];
            [next removeObjectAtIndex:curIdx];
            [_messages release];
            _messages = [next copy];
            NSIndexPath *curIp = [NSIndexPath indexPathForRow:(NSInteger)curIdx inSection:0];
            [_tableView beginUpdates];
            [_tableView deleteRowsAtIndexPaths:[NSArray arrayWithObject:curIp] withRowAnimation:UITableViewRowAnimationFade];
            [_tableView endUpdates];
            [self invalidateRowOrigins];
            [self updateInitialLoadingState];
        }
        [[MGSession shared] deleteMessage:delCopy inDialog:_dialog revoke:YES completion:nil];
        [delCopy release];
    });
}

- (void)disintegrateAndDeleteMessage:(MGMessageItem *)msg {
    [self disintegrateAndDeleteMessage:msg snapshotImage:nil atRect:CGRectZero];
}

- (void)playVideoAtPath:(NSString *)path title:(NSString *)title subtitle:(NSString *)subtitle loop:(BOOL)loop muted:(BOOL)muted audioOnly:(BOOL)audioOnly {
    if (!path.length) return;
    [MGVideoPlayerView presentInView:self.view
                                path:path
                               title:title
                            subtitle:subtitle
                                loop:loop
                               muted:muted
                           audioOnly:audioOnly
                        shareHandler:^(NSString *fp) {
        [self presentShareForPath:fp];
    }];
}

- (void)presentPreviewForPath:(NSString *)path {
    if (!path.length) return;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [self presentShareForPath:path];
        return;
    }
    [_docInteraction release];
    _docInteraction = [[UIDocumentInteractionController interactionControllerWithURL:[NSURL fileURLWithPath:path]] retain];
    _docInteraction.delegate = self;
    if (![_docInteraction presentPreviewAnimated:YES]) {
        [self presentShareForPath:path];
    }
}

- (UIViewController *)documentInteractionControllerViewControllerForPreview:(UIDocumentInteractionController *)controller {
    (void)controller;
    return self;
}

- (void)presentShareForPath:(NSString *)path {
    if (!path) return;
    [_docInteraction release];
    _docInteraction = [[UIDocumentInteractionController interactionControllerWithURL:[NSURL fileURLWithPath:path]] retain];
    _docInteraction.delegate = self;
    if (![_docInteraction presentOptionsMenuFromRect:self.view.bounds inView:self.view animated:YES]) {
        [_docInteraction presentOpenInMenuFromRect:self.view.bounds inView:self.view animated:YES];
    }
}

- (void)showMediaOverlayAtPath:(NSString *)path {
    UIImage *first = [UIImage imageWithContentsOfFile:path];
    if (!first) return;
    [self showImageOverlay:first];

    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageSourceRef src = CGImageSourceCreateWithURL((CFURLRef)url, NULL);
    if (!src) return;
    size_t count = CGImageSourceGetCount(src);
    if (count < 2) { CFRelease(src); return; }
    if (count > 32) count = 32;
    NSMutableArray *frames = [NSMutableArray arrayWithCapacity:count];
    NSTimeInterval total = 0.0;
    NSDictionary *thumbOpts = [NSDictionary dictionaryWithObjectsAndKeys:
                               [NSNumber numberWithBool:YES], (id)kCGImageSourceCreateThumbnailFromImageAlways,
                               [NSNumber numberWithInt:360], (id)kCGImageSourceThumbnailMaxPixelSize, nil];
    size_t i;
    for (i = 0; i < count; ++i) {
        CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, i, (CFDictionaryRef)thumbOpts);
        if (!cg) cg = CGImageSourceCreateImageAtIndex(src, i, NULL);
        if (!cg) continue;
        UIImage *frame = [UIImage imageWithCGImage:cg];
        CGImageRelease(cg);
        [frames addObject:frame];
        NSTimeInterval delay = 0.0;
        CFDictionaryRef props = CGImageSourceCopyPropertiesAtIndex(src, i, NULL);
        if (props) {
            CFDictionaryRef gif = CFDictionaryGetValue(props, kCGImagePropertyGIFDictionary);
            if (gif) {
                CFNumberRef num = CFDictionaryGetValue(gif, kCGImagePropertyGIFUnclampedDelayTime);
                if (!num) num = CFDictionaryGetValue(gif, kCGImagePropertyGIFDelayTime);
                if (num) CFNumberGetValue(num, kCFNumberDoubleType, &delay);
            }
            CFRelease(props);
        }
        if (delay <= 0.01) delay = 0.08;
        total += delay;
    }
    CFRelease(src);
    if (frames.count > 1) {
        _photoOverlayImg.animationImages = frames;
        _photoOverlayImg.animationDuration = MAX(0.1, total);
        _photoOverlayImg.animationRepeatCount = 0;
        [_photoOverlayImg startAnimating];
    }
}

- (void)applyPhotoTransform {
    CGAffineTransform t = CGAffineTransformIdentity;
    t = CGAffineTransformTranslate(t, _photoPan.x, _photoPan.y);
    t = CGAffineTransformRotate(t, _photoRotation);
    t = CGAffineTransformScale(t, _photoScale, _photoScale);
    _photoOverlayImg.transform = t;
}

- (void)onPhotoPinch:(UIPinchGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateChanged || gr.state == UIGestureRecognizerStateEnded) {
        _photoScale = MAX(0.6f, MIN(5.0f, _photoScale * gr.scale));
        gr.scale = 1.0f;
        [self applyPhotoTransform];
        if (gr.state == UIGestureRecognizerStateEnded && _photoScale < 1.0f) {
            _photoScale = 1.0f;
            _photoPan = CGPointZero;
            [UIView animateWithDuration:0.20 animations:^{
                [self applyPhotoTransform];
            }];
        }
    }
}

- (void)onPhotoRotate:(UIRotationGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateChanged || gr.state == UIGestureRecognizerStateEnded) {
        _photoRotation += gr.rotation;
        gr.rotation = 0.0f;
        [self applyPhotoTransform];
    }
}

- (void)onPhotoPan:(UIPanGestureRecognizer *)gr {
    CGPoint tr = [gr translationInView:_photoOverlay];
    if (_photoScale > 1.05f || fabsf((float)_photoRotation) > 0.05f) {
        if (gr.state == UIGestureRecognizerStateChanged) {
            _photoPan = CGPointMake(_photoPan.x + tr.x, _photoPan.y + tr.y);
            [gr setTranslation:CGPointZero inView:_photoOverlay];
            [self applyPhotoTransform];
        }
        return;
    }
    if (gr.state == UIGestureRecognizerStateChanged) {
        _photoOverlayImg.transform = CGAffineTransformMakeTranslation(0.0f, tr.y);
        CGFloat p = MIN(1.0f, (CGFloat)fabs(tr.y) / 220.0f);
        _photoOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.96f * (1.0f - p * 0.6f)];
    } else if (gr.state == UIGestureRecognizerStateEnded || gr.state == UIGestureRecognizerStateCancelled) {
        if (fabs(tr.y) > 100.0) {
            [self onClosePhotoOverlay];
        } else {
            [UIView animateWithDuration:0.20 animations:^{
                _photoOverlayImg.transform = CGAffineTransformIdentity;
                _photoOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.96f];
            }];
        }
    }
}

- (void)onPhotoDoubleTap:(UITapGestureRecognizer *)gr {
    (void)gr;
    if (_photoScale > 1.2f || fabsf((float)_photoRotation) > 0.05f) {
        _photoScale = 1.0f;
        _photoRotation = 0.0f;
        _photoPan = CGPointZero;
    } else {
        _photoScale = 2.5f;
    }
    [UIView animateWithDuration:0.24 animations:^{
        [self applyPhotoTransform];
    }];
}

- (void)onPhotoSingleTap:(UITapGestureRecognizer *)gr {
    (void)gr;
    UIView *closeBtn = [_photoOverlay viewWithTag:201];
    UIView *saveBtn = [_photoOverlay viewWithTag:202];
    BOOL hide = (closeBtn.alpha > 0.5f);
    if (_photoScale <= 1.05f && fabsf((float)_photoRotation) < 0.05f) {
        [self onClosePhotoOverlay];
        return;
    }
    [UIView animateWithDuration:0.18 animations:^{
        closeBtn.alpha = hide ? 0.0f : 1.0f;
        saveBtn.alpha = hide ? 0.0f : 1.0f;
    }];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (_photoOverlay && [gestureRecognizer.view isEqual:_photoOverlay] && [otherGestureRecognizer.view isEqual:_photoOverlay]) {
        if ([gestureRecognizer isKindOfClass:[UITapGestureRecognizer class]] ||
            [otherGestureRecognizer isKindOfClass:[UITapGestureRecognizer class]]) {
            return NO;
        }
        return YES;
    }
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (_photoOverlay && gestureRecognizer.view == _photoOverlay) {
        if ([touch.view isKindOfClass:[UIControl class]]) return NO;
    }
    return YES;
}

- (void)showImageOverlay:(UIImage *)img {
    if (!img) return;

    [_photoOverlay removeFromSuperview];
    [_photoOverlay release];
    [_photoOverlayImg release];

    _photoScale = 1.0f;
    _photoRotation = 0.0f;
    _photoPan = CGPointZero;

    CGRect b = self.view.bounds;
    CGFloat topY = [MGPlatform topBarOriginYForView:self.view];
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self.view];

    _photoOverlay = [[UIView alloc] initWithFrame:b];
    _photoOverlay.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.96f];
    _photoOverlay.alpha = 0.0f;

    _photoOverlayImg = [[UIImageView alloc] initWithFrame:b];
    _photoOverlayImg.contentMode = UIViewContentModeScaleAspectFit;
    _photoOverlayImg.image = img;
    [_photoOverlay addSubview:_photoOverlayImg];

    UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(onPhotoPinch:)];
    pinch.delegate = self;
    [_photoOverlay addGestureRecognizer:pinch];

    UIRotationGestureRecognizer *rot = [[UIRotationGestureRecognizer alloc] initWithTarget:self action:@selector(onPhotoRotate:)];
    rot.delegate = self;
    [_photoOverlay addGestureRecognizer:rot];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPhotoPan:)];
    pan.delegate = self;
    [_photoOverlay addGestureRecognizer:pan];

    UITapGestureRecognizer *dbl = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onPhotoDoubleTap:)];
    dbl.numberOfTapsRequired = 2;
    dbl.delegate = self;
    [_photoOverlay addGestureRecognizer:dbl];

    UITapGestureRecognizer *sgl = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onPhotoSingleTap:)];
    sgl.numberOfTapsRequired = 1;
    sgl.delegate = self;
    [sgl requireGestureRecognizerToFail:dbl];
    [_photoOverlay addGestureRecognizer:sgl];

    [pinch release];
    [rot release];
    [pan release];
    [dbl release];
    [sgl release];

    CGFloat barH = (b.size.width <= 320.0f) ? 42.0f : 44.0f;
    CGFloat side = (b.size.width <= 320.0f) ? 10.0f : 14.0f;

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    closeBtn.frame = CGRectMake(side, topY, barH, barH);
    closeBtn.tag = 201;
    closeBtn.backgroundColor = [UIColor colorWithWhite:0.12f alpha:0.42f];
    closeBtn.layer.cornerRadius = barH * 0.5f;
    closeBtn.layer.borderWidth = 0.7f;
    closeBtn.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.20f].CGColor;
    [MGIconCatalog applyIcon:MGIconBack size:20.0f color:[UIColor whiteColor] toButton:closeBtn];
    [closeBtn addTarget:self action:@selector(onClosePhotoOverlay) forControlEvents:UIControlEventTouchUpInside];
    [_photoOverlay addSubview:closeBtn];

    UIButton *saveBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    saveBtn.frame = CGRectMake(b.size.width - 114.0f, b.size.height - MAX(safe.bottom, 16.0f) - 48.0f, 100.0f, 36.0f);
    saveBtn.tag = 202;
    saveBtn.backgroundColor = [UIColor colorWithWhite:0.12f alpha:0.42f];
    saveBtn.layer.cornerRadius = 18.0f;
    saveBtn.layer.borderWidth = 0.7f;
    saveBtn.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.20f].CGColor;
    [saveBtn setTitle:MGLoc(@"Common.Save") forState:UIControlStateNormal];
    [saveBtn setTitleColor:[UIColor colorWithWhite:1.0f alpha:0.92f] forState:UIControlStateNormal];
    saveBtn.titleLabel.font = [MGPlatform systemFontOfSize:14.0f semibold:YES];
    [saveBtn addTarget:self action:@selector(onSavePhotoOverlay) forControlEvents:UIControlEventTouchUpInside];
    [_photoOverlay addSubview:saveBtn];

    [self.view addSubview:_photoOverlay];
    [UIView animateWithDuration:0.20 animations:^{
        _photoOverlay.alpha = 1.0f;
    }];
}

- (void)onSavePhotoOverlay {
    if (_photoOverlayImg.image) {
        UIImageWriteToSavedPhotosAlbum(_photoOverlayImg.image, nil, NULL, NULL);
        [MGPlatform triggerSelectionHaptic];
        UIButton *saveBtn = (UIButton *)[_photoOverlay viewWithTag:202];
        [saveBtn setTitle:MGLoc(@"Common.Done") forState:UIControlStateNormal];
    }
}

- (void)onClosePhotoOverlay {
    [UIView animateWithDuration:0.18 animations:^{
        _photoOverlay.alpha = 0.0f;
    } completion:^(BOOL finished) {
        (void)finished;
        [_photoOverlay removeFromSuperview];
        [_photoOverlay release];
        _photoOverlay = nil;
        [_photoOverlayImg release];
        _photoOverlayImg = nil;
    }];
}

- (void)onBack {
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)onOpenProfile {
    MGProfileViewController *vc = [[MGProfileViewController alloc] initWithDialog:_dialog];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}

- (void)bringModalOverlaysToFront {
    if (_messageContextDismissButton && _messageContextDismissButton.superview == self.view) {
        [self.view bringSubviewToFront:_messageContextDismissButton];
    }
    if (_forwardOverlay && _forwardOverlay.superview == self.view) {
        [self.view bringSubviewToFront:_forwardOverlay];
    }
    if (_reactionPreviewOverlay && _reactionPreviewOverlay.superview == self.view) {
        [self.view bringSubviewToFront:_reactionPreviewOverlay];
    }
    if (_photoOverlay && _photoOverlay.superview == self.view) {
        [self.view bringSubviewToFront:_photoOverlay];
    }
    NSArray *subs = [NSArray arrayWithArray:self.view.subviews];
    for (UIView *sv in subs) {
        if ([sv isKindOfClass:[MGAttachmentSheet class]] ||
            [sv isKindOfClass:[MGMediaViewerView class]] ||
            [sv isKindOfClass:[MGVideoPlayerView class]] ||
            [sv isKindOfClass:[MGAlertSheet class]]) {
            [self.view bringSubviewToFront:sv];
        }
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    UIEdgeInsets safe = [MGPlatform safeAreaInsetsForView:self.view];
    mg_ui_metrics m = [MGPlatform metricsForWidth:b.size.width];

    _wallpaperView.frame = b;
    if (!CGSizeEqualToSize(_wallpaperView.image.size, b.size)) {
        _wallpaperView.image = [MGBubbleCache currentWallpaperImageForSize:b.size];
    }

    CGFloat topY = [MGPlatform topBarOriginYForView:self.view];
    BOOL compact = (b.size.width <= 320.0f);
    CGFloat barH = compact ? 40.0f : 44.0f;
    CGFloat side = 8.0f;
    CGFloat pillY = topY;
    /* Remove any legacy solid 7.6.1 nav bar backing */
    UIView *oldNavBg = [self.view viewWithTag:9977];
    if (oldNavBg) [oldNavBg removeFromSuperview];
    UIView *oldNavSep = [self.view viewWithTag:9978];
    if (oldNavSep) [oldNavSep removeFromSuperview];

    if (_pinnedBar && !_pinnedBar.hidden) [self.view bringSubviewToFront:_pinnedBar];
    if (_musicMiniBar && !_musicMiniBar.hidden) [self.view bringSubviewToFront:_musicMiniBar];
    [self.view bringSubviewToFront:_backPill];
    [self.view bringSubviewToFront:_titlePill];
    [self.view bringSubviewToFront:_avatarPill];

    _backPill.pillShape = YES;
    _backPill.cornerRadius = barH * 0.5f;
    _backPill.backgroundColor = [UIColor clearColor];
    _backPill.frame = CGRectMake(side, pillY, barH, barH);
    _backButton.frame = _backPill.bounds;

    _avatarPill.pillShape = YES;
    _avatarPill.cornerRadius = barH * 0.5f;
    _avatarPill.backgroundColor = [UIColor clearColor];
    _avatarPill.frame = CGRectMake(b.size.width - side - barH, pillY, barH, barH);
    CGRect avFrame = _avatarPill.bounds;
    _avatarView.frame = avFrame;
    _avatarView.layer.cornerRadius = avFrame.size.width * 0.5f;
    _avatarView.layer.masksToBounds = YES;
    UIView *avBtn = [_avatarPill.contentView viewWithTag:99];
    avBtn.frame = _avatarPill.bounds;

    BOOL hasPinnedBar = (_pinnedBar && !_pinnedBar.hidden);
    CGFloat pinnedH = 50.0f;
    CGFloat headerBottom = pillY + barH;
    if (hasPinnedBar) {
        CGFloat pinY = headerBottom + 6.0f;
        CGFloat pinW = b.size.width - side * 2.0f;
        _pinnedBar.pillShape = NO;
        _pinnedBar.cornerRadius = 18.0f;
        _pinnedBar.backgroundColor = [UIColor clearColor];
        _pinnedBar.frame = CGRectMake(side, pinY, pinW, pinnedH);
        CGFloat stripeH = pinnedH - 20.0f;
        _pinnedStripe.frame = CGRectMake(12.0f, 10.0f, 2.5f, stripeH);
        CGFloat textX = 22.0f;
        if (!_pinnedThumb.hidden) {
            CGFloat thumbSz = 34.0f;
            _pinnedThumb.frame = CGRectMake(20.0f, floorf((pinnedH - thumbSz) * 0.5f), thumbSz, thumbSz);
            _pinnedThumb.layer.cornerRadius = 5.0f;
            textX = 20.0f + thumbSz + 8.0f;
        }
        CGFloat closeSz = 34.0f;
        _pinnedCloseBtn.frame = CGRectMake(pinW - closeSz - 6.0f, floorf((pinnedH - closeSz) * 0.5f), closeSz, closeSz);
        CGFloat textW = MAX(40.0f, pinW - textX - closeSz - 10.0f);
        _pinnedTitleLabel.font = [MGPlatform systemFontOfSize:13.5f semibold:YES];
        _pinnedBodyLabel.font = [MGPlatform systemFontOfSize:13.0f bold:NO];
        _pinnedTitleLabel.frame = CGRectMake(textX, 7.0f, textW, 18.0f);
        _pinnedBodyLabel.frame = CGRectMake(textX, 25.0f, textW, 18.0f);
        _pinnedTapBtn.frame = CGRectMake(0.0f, 0.0f, pinW - closeSz - 6.0f, pinnedH);
        headerBottom = pinY + pinnedH;
    }

    BOOL hasMusicBar = (_musicMiniBar && !_musicMiniBar.hidden);
    CGFloat musicH = 40.0f;
    if (hasMusicBar) {
        CGFloat my = headerBottom + 6.0f;
        _musicMiniBar.frame = CGRectMake(side, my, b.size.width - side * 2.0f, musicH);
        headerBottom = my + musicH;
    }

    _dateHeaderView.frame = CGRectMake(0.0f, headerBottom + 2.0f, b.size.width, 30.0f);
    if (!_datePillVisible) {
        _dateHeaderView.alpha = 0.0f;
        _dateHeaderView.hidden = YES;
    }
    CGSize dsz = [_datePillLabel.text sizeWithFont:_datePillLabel.font];
    CGFloat dw = ceilf(dsz.width) + 16.0f;
    _datePillBg.frame = CGRectMake(floorf((b.size.width - dw) * 0.5f), 4.0f, dw, 22.0f);
    _datePillLabel.frame = _datePillBg.bounds;

    {
        CGSize isz = [_initialLabel.text sizeWithFont:_initialLabel.font];
        CGFloat ipw = MAX(140.0f, isz.width + 48.0f);
        _initialLoadingPill.frame = CGRectMake((b.size.width - ipw) * 0.5f, (b.size.height - 34.0f) * 0.5f, ipw, 34.0f);
        _initialSpinner.center = CGPointMake(19.0f, 17.0f);
        _initialLabel.frame = CGRectMake(34.0f, 0.0f, isz.width + 10.0f, 34.0f);
    }

    CGFloat titleX = side + barH + 8.0f;
    CGFloat titleW = MAX(60.0f, b.size.width - titleX * 2.0f);
    _titlePill.pillShape = YES;
    _titlePill.cornerRadius = barH * 0.5f;
    _titlePill.backgroundColor = [UIColor clearColor];
    _titlePill.frame = CGRectMake(titleX, pillY, titleW, barH);
    [_titlePill layoutIfNeeded];
    _titlePill.contentView.frame = _titlePill.bounds;
    _headerTap.frame = _titlePill.bounds;
    CGFloat titlePt = compact ? 15.5f : 17.0f;
    CGFloat statusPt = compact ? 11.5f : 12.0f;
    if (fabsf((float)(_titleLabel.font.pointSize - titlePt)) > 0.05f) {
        _titleLabel.font = [MGPlatform systemFontOfSize:titlePt semibold:YES];
    }
    if (fabsf((float)(_statusLabel.font.pointSize - statusPt)) > 0.05f) {
        _statusLabel.font = [MGPlatform systemFontOfSize:statusPt bold:NO];
    }
    BOOL hasStatusText = (_statusLabel.text.length > 0 && !_isSavedMessages);
    _statusLabel.hidden = !hasStatusText;
    BOOL showMute = (_dialog.muted && !_isSavedMessages);
    BOOL showVer = (_dialog.verified || _dialog.peerId == 3768126556LL || [[_dialog.username lowercaseString] isEqualToString:@"muragram_tg"]) && !_isSavedMessages;
    _titleMuteIcon.hidden = !showMute;
    _titleVerifiedBg.hidden = !showVer;
    _titleVerifiedFg.hidden = !showVer;
    CGFloat iconsW = (showVer ? 17.0f : 0.0f) + (showMute ? 16.0f : 0.0f);
    CGFloat maxLblW = MAX(40.0f, titleW - 22.0f - iconsW);
    CGSize tSz = [_titleLabel.text sizeWithFont:_titleLabel.font];
    BOOL overflows = (tSz.width > maxLblW);
    CGFloat titleH = _statusLabel.hidden ? (barH - 4.0f) : (compact ? 19.0f : 21.0f);
    CGFloat statusH = compact ? 13.0f : 15.0f;
    CGFloat titleY = _statusLabel.hidden ? 2.0f : floorf((barH - (titleH + statusH)) * 0.5f);
    if (titleY < 2.0f) titleY = 2.0f;
    if (overflows) {
        _titleLabel.textAlignment = NSTextAlignmentLeft;
        _titleLabel.frame = CGRectMake(11.0f, titleY, maxLblW, titleH);
        if (!_titleFadeMask) {
            _titleFadeMask = [[CAGradientLayer layer] retain];
            _titleFadeMask.startPoint = CGPointMake(0.0f, 0.5f);
            _titleFadeMask.endPoint = CGPointMake(1.0f, 0.5f);
            _titleFadeMask.colors = [NSArray arrayWithObjects:
                                     (id)[UIColor blackColor].CGColor,
                                     (id)[UIColor blackColor].CGColor,
                                     (id)[UIColor clearColor].CGColor, nil];
        }
        _titleFadeMask.frame = _titleLabel.bounds;
        CGFloat fadeStart = MAX(0.55f, (maxLblW - 18.0f) / MAX(1.0f, maxLblW));
        _titleFadeMask.locations = [NSArray arrayWithObjects:
                                    [NSNumber numberWithFloat:0.0f],
                                    [NSNumber numberWithFloat:(float)fadeStart],
                                    [NSNumber numberWithFloat:1.0f], nil];
        _titleLabel.layer.mask = _titleFadeMask;
        CGFloat ix = CGRectGetMaxX(_titleLabel.frame) + 2.0f;
        if (showVer) {
            CGRect vr = CGRectMake(ix, titleY + (titleH - 15.0f) * 0.5f, 15.0f, 15.0f);
            _titleVerifiedBg.frame = vr;
            _titleVerifiedFg.frame = vr;
            ix += 17.0f;
        }
        if (showMute) {
            _titleMuteIcon.frame = CGRectMake(ix, titleY + (titleH - 13.0f) * 0.5f, 13.0f, 13.0f);
        }
    } else {
        _titleLabel.layer.mask = nil;
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        CGFloat totalW = tSz.width + iconsW;
        CGFloat startX = floorf((titleW - totalW) * 0.5f);
        if (startX < 10.0f) startX = 10.0f;
        _titleLabel.frame = CGRectMake(startX, titleY, ceilf(tSz.width) + 2.0f, titleH);
        CGFloat ix = CGRectGetMaxX(_titleLabel.frame) + 3.0f;
        if (showVer) {
            CGRect vr = CGRectMake(ix, titleY + (titleH - 15.0f) * 0.5f, 15.0f, 15.0f);
            _titleVerifiedBg.frame = vr;
            _titleVerifiedFg.frame = vr;
            ix += 17.0f;
        }
        if (showMute) {
            _titleMuteIcon.frame = CGRectMake(ix, titleY + (titleH - 13.0f) * 0.5f, 13.0f, 13.0f);
        }
    }
    if (!_statusLabel.hidden) {
        CGFloat statusY = MIN(barH - statusH - 2.0f, titleY + titleH);
        _statusLabel.frame = CGRectMake(12.0f, statusY, MAX(40.0f, titleW - 24.0f), statusH);
    }

    /* Floating Telegram-iOS 13.5 Liquid Glass composer */
    CGFloat extraPanelH = (_keyboardHeight > 0.0f) ? _keyboardHeight
        : ((_emojiPanelHeight > 0.0f) ? _emojiPanelHeight : _botKeyboardHeight);
    CGFloat bottomSpace = (extraPanelH > 0.0f) ? extraPanelH : safe.bottom;
    CGFloat bottomGap = (extraPanelH > 0.0f) ? 4.0f : 6.0f;
    CGFloat compH = 45.0f;
    CGFloat yComp = b.size.height - bottomSpace - compH - bottomGap;

    /* Remove any legacy solid 7.6.1 composer bar backing */
    UIView *oldCompBg = [self.view viewWithTag:9975];
    if (oldCompBg) [oldCompBg removeFromSuperview];
    UIView *oldCompSep = [self.view viewWithTag:9976];
    if (oldCompSep) [oldCompSep removeFromSuperview];

    [self.view bringSubviewToFront:_attachPill];
    [self.view bringSubviewToFront:_composerGlass];
    if (_replyGlass) [self.view bringSubviewToFront:_replyGlass];
    if (_readOnlyBar) [self.view bringSubviewToFront:_readOnlyBar];
    [self bringModalOverlaysToFront];

    CGFloat fieldH = 40.0f;
    CGFloat fieldY = yComp + floorf((compH - fieldH) * 0.5f);
    CGFloat compX = side + 40.0f + 6.0f;
    CGFloat compW = MAX(80.0f, b.size.width - compX - side);

    BOOL replyVisible = (_replyGlass && !_replyGlass.hidden && (_replyingToMsg || _editingMsg));
    CGFloat replyOffset = 0.0f;
    if (replyVisible) {
        CGFloat rH = 45.0f;
        CGFloat rGap = 6.0f;
        CGFloat rY = yComp - rGap - rH;
        CGFloat rW = b.size.width - side * 2.0f;
        replyOffset = rH + rGap;
        _replyGlass.pillShape = NO;
        _replyGlass.cornerRadius = 18.0f;
        _replyGlass.backgroundColor = [UIColor clearColor];
        _replyGlass.frame = CGRectMake(side, rY, rW, rH);
        _replyGlassBar.frame = CGRectMake(12.0f, 8.0f, 2.5f, rH - 16.0f);
        CGFloat cancelSz = 32.0f;
        _replyGlassCancel.frame = CGRectMake(rW - cancelSz - 6.0f, floorf((rH - cancelSz) * 0.5f), cancelSz, cancelSz);
        CGFloat textX = 21.0f;
        CGFloat textW = MAX(40.0f, rW - textX - cancelSz - 12.0f);
        _replyGlassAuthor.frame = CGRectMake(textX, 6.0f, textW, 17.0f);
        _replyGlassText.frame = CGRectMake(textX, 23.0f, textW, 16.0f);
    }

    _attachPill.pillShape = YES;
    _attachPill.cornerRadius = 20.0f;
    _attachPill.backgroundColor = [UIColor clearColor];
    _attachPill.frame = CGRectMake(side, fieldY, 40.0f, 40.0f);
    _attachButton.frame = _attachPill.bounds;

    _composerGlass.pillShape = YES;
    _composerGlass.cornerRadius = 20.0f;
    _composerGlass.backgroundColor = [UIColor clearColor];
    _composerGlass.layer.borderWidth = 0.0f;
    _composerGlass.layer.borderColor = NULL;
    _composerGlass.layer.masksToBounds = NO;
    _composerGlass.frame = CGRectMake(compX, fieldY, compW, fieldH);
    CGFloat sendSz = 32.0f;
    CGFloat sendX = compW - sendSz - 4.0f;
    _sendButton.frame = CGRectMake(sendX, floorf((fieldH - sendSz) * 0.5f), sendSz, sendSz);
    _sendButton.layer.cornerRadius = sendSz * 0.5f;
    CGFloat actionSz = 32.0f;
    CGFloat actionY = floorf((fieldH - actionSz) * 0.5f);
    CGFloat emojiX = sendX - 2.0f - actionSz;
    _emojiButton.frame = CGRectMake(emojiX, actionY, actionSz, actionSz);
    CGFloat inputRight = emojiX - 2.0f;
    if (!_botToggleBtn.hidden) {
        CGFloat botX = emojiX - 2.0f - actionSz;
        _botToggleBtn.frame = CGRectMake(botX, actionY, actionSz, actionSz);
        inputRight = botX - 2.0f;
    }
    _inputField.frame = CGRectMake(14.0f, 0.0f, MAX(20.0f, inputRight - 14.0f), fieldH);

    if (_emptyGreetingCard && !_emptyGreetingCard.hidden) {
        CGFloat cardW = MIN(260.0f, b.size.width - 40.0f);
        CGFloat textW = cardW - 28.0f;
        CGSize tSz = [_emptyTitleLabel.text sizeWithFont:_emptyTitleLabel.font
                                       constrainedToSize:CGSizeMake(textW, 80.0f)
                                           lineBreakMode:NSLineBreakByWordWrapping];
        CGSize sSz = [_emptySubtitleLabel.text sizeWithFont:_emptySubtitleLabel.font
                                          constrainedToSize:CGSizeMake(textW, 80.0f)
                                              lineBreakMode:NSLineBreakByWordWrapping];
        BOOL isBot = [_dialog.statusText isEqualToString:@"bot"];
        CGFloat actionH = isBot ? 38.0f : 114.0f;
        CGFloat cardH = 16.0f + ceilf(tSz.height) + 6.0f + ceilf(sSz.height) + 12.0f + actionH + 16.0f;
        CGFloat areaTop = headerBottom + 10.0f;
        CGFloat areaBot = yComp - 10.0f;
        CGFloat cardY = areaTop + floorf(((areaBot - areaTop) - cardH) * 0.5f);
        if (cardY < areaTop) cardY = areaTop;
        _emptyGreetingCard.frame = CGRectMake(floorf((b.size.width - cardW) * 0.5f), cardY, cardW, cardH);
        _emptyTitleLabel.frame = CGRectMake(14.0f, 16.0f, textW, ceilf(tSz.height) + 1.0f);
        _emptySubtitleLabel.frame = CGRectMake(14.0f, CGRectGetMaxY(_emptyTitleLabel.frame) + 6.0f, textW, ceilf(sSz.height) + 1.0f);
        if (isBot) {
            _emptyStartButton.frame = CGRectMake(floorf((cardW - 150.0f) * 0.5f),
                                                 CGRectGetMaxY(_emptySubtitleLabel.frame) + 12.0f,
                                                 150.0f, 38.0f);
        } else {
            _emptyStickerButton.frame = CGRectMake(floorf((cardW - 114.0f) * 0.5f),
                                                   CGRectGetMaxY(_emptySubtitleLabel.frame) + 12.0f,
                                                   114.0f, 114.0f);
        }
    }

    if (_botKeyboardPanel) {
        CGFloat bph = _botKeyboardHeight;
        _botKeyboardPanel.frame = CGRectMake(0.0f, b.size.height - bph, b.size.width, bph);
        UIView *bline = [_botKeyboardPanel viewWithTag:950];
        bline.frame = CGRectMake(0.0f, 0.0f, b.size.width, 0.5f);
        _botKeyboardScroll.frame = CGRectMake(0.0f, 0.5f, b.size.width, MAX(0.0f, bph - 0.5f));
    }

    if (_readOnlyBar) {
        _readOnlyBar.pillShape = YES;
        _readOnlyBar.cornerRadius = compH * 0.5f;
        _readOnlyBar.backgroundColor = [UIColor clearColor];
        _readOnlyBar.frame = CGRectMake(side, yComp, b.size.width - side * 2.0f, compH);
        _readOnlyButton.frame = _readOnlyBar.bounds;
    }

    CGFloat sdSize = (b.size.width <= 320.0f) ? 38.0f : 40.0f;
    CGFloat sdGap = (b.size.width <= 320.0f) ? 12.0f : 20.0f;
    CGFloat compTop = yComp - replyOffset;
    _scrollDownPill.frame = CGRectMake(b.size.width - side - sdSize, compTop - sdSize - sdGap, sdSize, sdSize);
    _scrollDownPill.cornerRadius = sdSize * 0.5f;
    _scrollDownButton.frame = _scrollDownPill.bounds;
    [self updateScrollDownButton];

    CGFloat oldBottom = _tableView.contentInset.bottom;
    _suppressScrollTracking = YES;
    _tableView.frame = b;
    CGFloat botInsetExtra = replyOffset;
    CGFloat topInsetBase = headerBottom + 34.0f;
    UIEdgeInsets inset = UIEdgeInsetsMake(topInsetBase, 0.0f, bottomSpace + compH + bottomGap + botInsetExtra + 8.0f, 0.0f);
    _tableView.contentInset = inset;
    _tableView.scrollIndicatorInsets = inset;

    CGFloat delta = inset.bottom - oldBottom;
    if (oldBottom > 0.5f && fabsf((float)delta) > 0.5f && _messages.count > 0 && !_tableView.isDragging) {
        CGFloat minY = -inset.top;
        CGFloat maxY = [self trueBottomMaxOffsetY];
        CGFloat targetY = _isAtBottom
            ? maxY
            : MAX(minY, MIN(maxY, _tableView.contentOffset.y + delta));
        _tableView.contentOffset = CGPointMake(_tableView.contentOffset.x, targetY);
        [_tableView layoutIfNeeded];
        if (_smoothScrollLink) _smoothScrollToY = maxY;
    }
    _suppressScrollTracking = NO;

    if (_photoOverlay) {
        _photoOverlay.frame = b;
        _photoOverlayImg.frame = b;
    }

    if (_emojiPanel) {
        CGFloat ph = _emojiPanelHeight;
        _emojiPanel.frame = CGRectMake(0.0f, b.size.height - ph, b.size.width, ph);
        if (ph > 0.0f) {
            [self.view bringSubviewToFront:_emojiPanel];
            [self.view bringSubviewToFront:_attachPill];
            [self.view bringSubviewToFront:_composerGlass];
            if (_replyGlass) [self.view bringSubviewToFront:_replyGlass];
            [self bringModalOverlaysToFront];
        }
    }
    (void)m;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return (NSInteger)_messages.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    MGMessageItem *msg = [_messages objectAtIndex:(NSUInteger)indexPath.row];
    if (msg.service.length > 0) {
        return [MGServiceMessageCell heightForMessage:msg width:tableView.bounds.size.width isBroadcast:_isBroadcastChannel];
    }
    return [MGMessageBubbleCell heightForMessage:msg width:tableView.bounds.size.width isGroupChat:(_isGroupChat && !_isBroadcastChannel)];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MGMessageItem *msg = [_messages objectAtIndex:(NSUInteger)indexPath.row];
    if (msg.service.length > 0) {
        static NSString *sid = @"MGServiceCell";
        MGServiceMessageCell *scell = (MGServiceMessageCell *)[tableView dequeueReusableCellWithIdentifier:sid];
        if (!scell) {
            scell = [[[MGServiceMessageCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:sid] autorelease];
        }
        scell.contentView.alpha = 1.0f;
        scell.contentView.transform = CGAffineTransformIdentity;
        [scell configureWithMessage:msg width:tableView.bounds.size.width isBroadcast:_isBroadcastChannel];
        return scell;
    }
    static NSString *cid = @"MGBubbleCell";
    MGMessageBubbleCell *cell = (MGMessageBubbleCell *)[tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[[MGMessageBubbleCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
    }
    cell.delegate = self;
    if (_pendingAppearMsgIds.count > 0) {
        NSNumber *msgKey = [NSNumber numberWithInt:msg.msgId];
        if (![_pendingAppearMsgIds containsObject:msgKey]) {
            cell.contentView.alpha = 1.0f;
            cell.contentView.transform = CGAffineTransformIdentity;
        }
    } else if (cell.contentView.alpha != 1.0f || !CGAffineTransformIsIdentity(cell.contentView.transform)) {
        cell.contentView.alpha = 1.0f;
        cell.contentView.transform = CGAffineTransformIdentity;
    }
    BOOL suppressDownloads = (_deferMessagesReload || tableView.isDragging || tableView.isDecelerating);
    cell.suppressMediaDownloads = suppressDownloads;
    [cell configureWithMessage:msg width:tableView.bounds.size.width forceOutgoing:_isSavedMessages isGroupChat:(_isGroupChat && !_isBroadcastChannel)];
    cell.suppressMediaDownloads = NO;
    if (msg.mediaType == 6 && msg.msgId == _playingVoiceMsgId && _voicePlayer) {
        double dur = _voicePlayer.duration;
        double cur = _voicePlayer.currentTime;
        float prog = (dur > 0.05) ? (float)(cur / dur) : 0.0f;
        [cell setVoicePlaying:_voicePlayer.isPlaying downloading:NO progress:prog elapsed:(int32_t)cur];
    } else if (msg.mediaType == 6 && msg.docId != 0 && msg.docId == _downloadingVoiceDocId) {
        [cell setVoicePlaying:NO downloading:YES progress:0.0f elapsed:-1];
    } else if (msg.mediaType == 8 && msg.msgId == _playingRoundMsgId && _roundPlayerLayer) {
        [self attachRoundLayerToCell:cell msg:msg];
        for (UIView *sv in cell.bubbleView.subviews) {
            if ([sv isKindOfClass:[UIImageView class]] && sv != cell.photoView && sv.frame.size.width == 46.0f) {
                sv.hidden = YES;
            }
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)_messages.count) return;
    if (_pendingAppearMsgIds.count == 0) return;
    MGMessageItem *msg = [_messages objectAtIndex:(NSUInteger)indexPath.row];
    NSNumber *key = [NSNumber numberWithInt:msg.msgId];
    if ([_pendingAppearMsgIds containsObject:key]) {
        [_pendingAppearMsgIds removeObject:key];
        [cell.contentView.layer removeAllAnimations];
        CGFloat dy = 22.0f;
        CGFloat dx = msg.outgoing ? -8.0f : 0.0f;
        cell.contentView.alpha = 0.0f;
        cell.contentView.transform = MGIsReduceMotionEnabled()
            ? CGAffineTransformIdentity
            : CGAffineTransformTranslate(CGAffineTransformMakeScale(0.92f, 0.92f), dx, dy);
        [MGAnimation springDuration:0.30 damping:0.84f velocity:0.40f animations:^{
            cell.contentView.alpha = 1.0f;
            cell.contentView.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
}

@end

#pragma mark - File picker (iTunes File Sharing / Inbox)

@implementation MGFilePickerController
@synthesize onPick = _onPick, onPickRawMedia = _onPickRawMedia, onPickSystemFiles = _onPickSystemFiles;

- (void)dealloc {
    [_filePaths release];
    [_onPick release];
    [_onPickRawMedia release];
    [_onPickSystemFiles release];
    [super dealloc];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MGLoc(@"Attach.File");
    self.navigationItem.leftBarButtonItem = [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                                          target:self
                                                                                          action:@selector(onCancel)] autorelease];
    [self reloadFiles];
}

- (void)onCancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)reloadFiles {
    NSMutableArray *out = [NSMutableArray array];
    NSArray *dirs = [NSArray arrayWithObjects:
                     [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/Files"],
                     [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"],
                     [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/Inbox"], nil];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *dir in dirs) {
        NSArray *names = [fm contentsOfDirectoryAtPath:dir error:NULL];
        for (NSString *n in names) {
            if ([n hasPrefix:@"."]) continue;
            NSString *full = [dir stringByAppendingPathComponent:n];
            BOOL isDir = NO;
            if ([fm fileExistsAtPath:full isDirectory:&isDir] && !isDir) [out addObject:full];
        }
    }
    NSArray *sorted = [out sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSDictionary *aa = [fm attributesOfItemAtPath:a error:NULL];
        NSDictionary *ab = [fm attributesOfItemAtPath:b error:NULL];
        NSDate *da = [aa objectForKey:NSFileModificationDate];
        NSDate *db = [ab objectForKey:NSFileModificationDate];
        if (da && db) return [db compare:da];
        return [[a lastPathComponent] caseInsensitiveCompare:[b lastPathComponent]];
    }];
    [_filePaths release];
    _filePaths = [sorted retain];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    if (section == 0) {
        return NSClassFromString(@"UIDocumentPickerViewController") ? 2 : 1;
    }
    return _filePaths.count ? (NSInteger)_filePaths.count : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView;
    if (section == 0) return nil;
    return MGLoc(@"Attach.LocalFilesHeader");
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        static NSString *aid = @"MGFileActCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:aid];
        if (!cell) {
            cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:aid] autorelease];
        }
        MGTheme *th = [MGTheme current];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        if (indexPath.row == 0) {
            cell.textLabel.text = MGLoc(@"Attach.RawMediaTitle");
            cell.detailTextLabel.text = MGLoc(@"Attach.RawMediaSubtitle");
            cell.imageView.image = [MGIconCatalog coloredIcon:MGIconWallpaper size:22.0f color:th.accentColor];
        } else {
            cell.textLabel.text = MGLoc(@"Attach.SystemFilesTitle");
            cell.detailTextLabel.text = MGLoc(@"Attach.SystemFilesSubtitle");
            cell.imageView.image = [MGIconCatalog coloredIcon:MGIconFolder size:22.0f color:th.accentColor];
        }
        return cell;
    }
    static NSString *cid = @"MGFileCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid] autorelease];
    }
    if (_filePaths.count == 0) {
        cell.textLabel.text = MGLoc(@"Attach.NoFiles");
        cell.detailTextLabel.text = MGLoc(@"Attach.NoFilesHint");
        cell.imageView.image = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    NSString *path = [_filePaths objectAtIndex:(NSUInteger)indexPath.row];
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    long long size = [[attrs objectForKey:NSFileSize] longLongValue];
    cell.textLabel.text = [path lastPathComponent];
    if (size < 1024) cell.detailTextLabel.text = [NSString stringWithFormat:@"%lld B", size];
    else if (size < 1024 * 1024) cell.detailTextLabel.text = [NSString stringWithFormat:@"%.1f KB", size / 1024.0];
    else cell.detailTextLabel.text = [NSString stringWithFormat:@"%.1f MB", size / (1024.0 * 1024.0)];
    cell.imageView.image = [MGIconCatalog coloredIcon:MGIconFileDocument size:22.0f color:[MGTheme current].accentColor];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            void (^fn)(void) = _onPickRawMedia;
            if (fn) fn();
        } else {
            void (^fn)(void) = _onPickSystemFiles;
            if (fn) fn();
        }
        return;
    }
    if (_filePaths.count == 0) return;
    NSString *path = [_filePaths objectAtIndex:(NSUInteger)indexPath.row];
    void (^pick)(NSString *) = _onPick;
    if (pick) pick(path);
}

@end
