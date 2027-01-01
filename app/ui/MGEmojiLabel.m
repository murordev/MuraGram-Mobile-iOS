#import "MGEmojiLabel.h"
#import <CoreText/CoreText.h>
#import <objc/runtime.h>

static NSString * const MGEmojiImageAttribute = @"MGInlineEmojiImage";

static NSCache *sMGEmojiPngCache = nil;

static NSCache *MGEmojiPngCache(void) {
    if (!sMGEmojiPngCache) {
        sMGEmojiPngCache = [[NSCache alloc] init];
        [sMGEmojiPngCache setCountLimit:96];
    }
    return sMGEmojiPngCache;
}

void MGEmojiClearCache(void) {
    [sMGEmojiPngCache removeAllObjects];
}

static UIImage *MGEmojiImage(NSString *sequence) {
    if (!sequence.length) return nil;
    NSCache *cache = MGEmojiPngCache();
    NSMutableArray *parts = [NSMutableArray array];
    NSUInteger i = 0;
    while (i < sequence.length) {
        unichar c = [sequence characterAtIndex:i++];
        unsigned int cp = c;
        if (c >= 0xd800 && c <= 0xdbff && i < sequence.length) {
            unichar low = [sequence characterAtIndex:i];
            if (low >= 0xdc00 && low <= 0xdfff) {
                ++i;
                cp = 0x10000u + (((unsigned int)c - 0xd800u) << 10) + ((unsigned int)low - 0xdc00u);
            }
        }
        [parts addObject:[NSString stringWithFormat:@"%x", cp]];
    }
    NSString *file = [parts componentsJoinedByString:@"-"];
    id cached = [cache objectForKey:file];
    if (cached == [NSNull null]) return nil;
    if (cached) return (UIImage *)cached;

    NSString *path = [[NSBundle mainBundle] pathForResource:file ofType:@"png" inDirectory:@"Emoji/72x72"];
    if (!path) {
        NSMutableArray *cleanParts = [NSMutableArray array];
        for (NSString *p in parts) {
            if ([p isEqualToString:@"fe0f"] || [p isEqualToString:@"200d"]) continue;
            [cleanParts addObject:p];
        }
        NSString *cleanFile = [cleanParts componentsJoinedByString:@"-"];
        path = [[NSBundle mainBundle] pathForResource:cleanFile ofType:@"png" inDirectory:@"Emoji/72x72"];
        if (!path && cleanParts.count > 0) {
            path = [[NSBundle mainBundle] pathForResource:[cleanParts objectAtIndex:0]
                                                    ofType:@"png" inDirectory:@"Emoji/72x72"];
        }
    }

    UIImage *source = path ? [UIImage imageWithContentsOfFile:path] : nil;
    if (!source.CGImage) {
        [cache setObject:[NSNull null] forKey:file];
        return nil;
    }
    CGFloat fontSize = 17.0f;
    CGFloat pxWidth = (CGFloat)CGImageGetWidth(source.CGImage);
    if (pxWidth < 1.0f) pxWidth = 64.0f;
    UIImage *image = [UIImage imageWithCGImage:source.CGImage scale:(pxWidth / fontSize)
                                   orientation:UIImageOrientationUp];
    if (image) [cache setObject:image forKey:file];
    return image;
}

UIImage *MGEmojiImageForSequence(NSString *sequence, CGFloat pointSize) {
    UIImage *base = MGEmojiImage(sequence);
    if (!base || !base.CGImage) return nil;
    CGFloat sz = MAX(10.0f, pointSize);
    CGFloat pxWidth = (CGFloat)CGImageGetWidth(base.CGImage);
    if (pxWidth < 1.0f) pxWidth = 72.0f;
    return [UIImage imageWithCGImage:base.CGImage scale:(pxWidth / sz) orientation:UIImageOrientationUp];
}

static unsigned int MGEmojiReadScalar(NSString *text, NSUInteger *index) {
    unichar high = [text characterAtIndex:*index];
    ++*index;
    if (high >= 0xd800 && high <= 0xdbff && *index < text.length) {
        unichar low = [text characterAtIndex:*index];
        if (low >= 0xdc00 && low <= 0xdfff) {
            ++*index;
            return 0x10000u + (((unsigned int)high - 0xd800u) << 10) + ((unsigned int)low - 0xdc00u);
        }
    }
    return high;
}

static BOOL MGEmojiIsBase(unsigned int cp) {
    return (cp >= 0x2000 && cp <= 0x3299) ||
           (cp >= 0x1f000 && cp <= 0x1faf9) ||
           (cp >= 0xe000 && cp <= 0xf8ff) ||
           cp == 0xa9 || cp == 0xae ||
           cp == 0x23 || cp == 0x2a || (cp >= 0x30 && cp <= 0x39);
}

static void MGEmojiConsumeExtenders(NSString *text, NSUInteger *index) {
    while (*index < text.length) {
        NSUInteger next = *index;
        unsigned int cp = MGEmojiReadScalar(text, &next);
        if (cp == 0xfe0f || (cp >= 0x1f3fb && cp <= 0x1f3ff) || cp == 0x20e3 ||
            (cp >= 0xe0020 && cp <= 0xe007f)) {
            *index = next;
        } else {
            break;
        }
    }
}

static BOOL MGTextMayContainEmojiFast(NSString *text) {
    NSUInteger len = text.length;
    if (!len) return NO;
    unichar buf[128];
    NSUInteger pos = 0;
    while (pos < len) {
        NSUInteger chunk = MIN(len - pos, (NSUInteger)128);
        [text getCharacters:buf range:NSMakeRange(pos, chunk)];
        for (NSUInteger k = 0; k < chunk; ++k) {
            unichar c = buf[k];
            if ((c >= 0xD800 && c <= 0xDFFF) || (c >= 0x203C && c <= 0x3299) ||
                c == 0x20E3 || c == 0xFE0F || c == 0x00A9 || c == 0x00AE) {
                return YES;
            }
        }
        pos += chunk;
    }
    return NO;
}

NSArray *MGEmojiInlineRuns(NSString *text) {
    static NSArray *sEmptyRuns = nil;
    if (!sEmptyRuns) sEmptyRuns = [[NSArray alloc] init];
    if (!MGTextMayContainEmojiFast(text)) return sEmptyRuns;
    NSMutableArray *runs = [NSMutableArray array];
    NSUInteger index = 0;
    while (index < text.length) {
        NSUInteger start = index;
        unsigned int first = MGEmojiReadScalar(text, &index);
        if (!MGEmojiIsBase(first)) continue;
        MGEmojiConsumeExtenders(text, &index);

        if (first >= 0x1f1e6 && first <= 0x1f1ff && index < text.length) {
            NSUInteger next = index;
            unsigned int regional = MGEmojiReadScalar(text, &next);
            if (regional >= 0x1f1e6 && regional <= 0x1f1ff) index = next;
        }
        while (index < text.length) {
            NSUInteger next = index;
            if (MGEmojiReadScalar(text, &next) != 0x200d || next >= text.length) break;
            index = next;
            unsigned int joined = MGEmojiReadScalar(text, &index);
            if (!MGEmojiIsBase(joined)) break;
            MGEmojiConsumeExtenders(text, &index);
        }

        NSRange range = NSMakeRange(start, index - start);
        UIImage *image = MGEmojiImage([text substringWithRange:range]);
        if (image) {
            [runs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                             [NSValue valueWithRange:range], @"range", image, @"image", nil]];
        }
    }
    return runs;
}

static CGFloat MGEmojiWidth(void *ref) { return [(UIImage *)ref size].width; }
static CGFloat MGEmojiAscent(void *ref) { return [(UIImage *)ref size].height * 0.88f; }
static CGFloat MGEmojiDescent(void *ref) { return [(UIImage *)ref size].height * 0.12f; }
static void MGEmojiRelease(void *ref) { [(id)ref release]; }

static void MGEmojiApplyParagraphStyle(NSMutableAttributedString *attr, NSTextAlignment alignment, NSLineBreakMode breakMode) {
    if (!attr.length) return;
    CTTextAlignment ctAlignment = kCTTextAlignmentLeft;
    if (alignment == NSTextAlignmentCenter) ctAlignment = kCTTextAlignmentCenter;
    else if (alignment == NSTextAlignmentRight) ctAlignment = kCTTextAlignmentRight;
    else if (alignment == NSTextAlignmentJustified) ctAlignment = kCTTextAlignmentJustified;
    CTLineBreakMode ctBreak = kCTLineBreakByWordWrapping;
    if (breakMode == NSLineBreakByCharWrapping) ctBreak = kCTLineBreakByCharWrapping;
    else if (breakMode == NSLineBreakByClipping) ctBreak = kCTLineBreakByClipping;
    else if (breakMode == NSLineBreakByTruncatingHead) ctBreak = kCTLineBreakByTruncatingHead;
    else if (breakMode == NSLineBreakByTruncatingTail) ctBreak = kCTLineBreakByTruncatingTail;
    else if (breakMode == NSLineBreakByTruncatingMiddle) ctBreak = kCTLineBreakByTruncatingMiddle;
    CTParagraphStyleSetting settings[] = {
        { kCTParagraphStyleSpecifierAlignment, sizeof(ctAlignment), &ctAlignment },
        { kCTParagraphStyleSpecifierLineBreakMode, sizeof(ctBreak), &ctBreak }
    };
    CTParagraphStyleRef paragraph = CTParagraphStyleCreate(settings, 2);
    if (paragraph) {
        [attr addAttribute:(NSString *)kCTParagraphStyleAttributeName value:(id)paragraph
                     range:NSMakeRange(0, attr.length)];
        CFRelease(paragraph);
    }
}

static void MGEmojiReplaceRunsInMutableAttributedString(NSMutableAttributedString *attr,
                                                       NSArray *rawRuns,
                                                       UIFont *defaultFont) {
    CGFloat fallbackSize = defaultFont ? defaultFont.pointSize : 17.0f;
    NSMutableArray *runs = [NSMutableArray arrayWithCapacity:rawRuns.count];
    for (NSDictionary *entry in rawRuns) {
        NSRange range = [[entry objectForKey:@"range"] rangeValue];
        if (NSMaxRange(range) > attr.length) continue;

        /* Skip ranges that already carry a CTRunDelegate or inline emoji image */
        if ([attr attribute:(NSString *)kCTRunDelegateAttributeName atIndex:range.location effectiveRange:NULL] != nil ||
            [attr attribute:MGEmojiImageAttribute atIndex:range.location effectiveRange:NULL] != nil) {
            continue;
        }

        CGFloat pointSize = fallbackSize;
        if (&NSFontAttributeName != NULL) {
            UIFont *rangeFont = [attr attribute:NSFontAttributeName atIndex:range.location effectiveRange:NULL];
            if (rangeFont) pointSize = rangeFont.pointSize;
        } else {
            CTFontRef ctFont = (CTFontRef)[attr attribute:(NSString *)kCTFontAttributeName atIndex:range.location effectiveRange:NULL];
            if (ctFont) pointSize = CTFontGetSize(ctFont);
        }

        CGFloat targetEmojiSize = MAX(14.0f, pointSize * 0.96f);
        UIImage *sourceImage = [entry objectForKey:@"image"];
        CGFloat pxWidth = (CGFloat)CGImageGetWidth(sourceImage.CGImage);
        if (pxWidth < 1.0f) pxWidth = 64.0f;
        UIImage *scaledImage = [UIImage imageWithCGImage:sourceImage.CGImage
                                                   scale:(pxWidth / targetEmojiSize)
                                             orientation:UIImageOrientationUp];
        [runs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                         [entry objectForKey:@"range"], @"range",
                         scaledImage ? scaledImage : sourceImage, @"image", nil]];
    }
    for (NSInteger i = (NSInteger)runs.count - 1; i >= 0; --i) {
        NSDictionary *entry = [runs objectAtIndex:(NSUInteger)i];
        NSRange range = [[entry objectForKey:@"range"] rangeValue];
        UIImage *image = [entry objectForKey:@"image"];
        CTRunDelegateCallbacks callbacks = { kCTRunDelegateVersion1, MGEmojiRelease,
            MGEmojiAscent, MGEmojiDescent, MGEmojiWidth };
        CTRunDelegateRef delegate = CTRunDelegateCreate(&callbacks, [image retain]);
        if (!delegate) continue;
        NSDictionary *existingAttrs = [attr attributesAtIndex:range.location effectiveRange:NULL];
        NSMutableDictionary *merged = existingAttrs
            ? [NSMutableDictionary dictionaryWithDictionary:existingAttrs]
            : [NSMutableDictionary dictionary];
        [merged setObject:image forKey:MGEmojiImageAttribute];
        [merged setObject:(id)delegate forKey:(NSString *)kCTRunDelegateAttributeName];
        NSAttributedString *rep = [[[NSAttributedString alloc] initWithString:@"\ufffc" attributes:merged] autorelease];
        [attr replaceCharactersInRange:range withAttributedString:rep];
        CFRelease(delegate);
    }
}

static NSAttributedString *MGEmojiAttributedFromExisting(NSAttributedString *existing,
                                                         UIFont *fallbackFont,
                                                         UIColor *fallbackColor,
                                                         NSTextAlignment alignment,
                                                         NSLineBreakMode breakMode) {
    NSString *plain = existing.string;
    if (!plain.length) return nil;
    if (!MGTextMayContainEmojiFast(plain)) return nil;
    NSArray *rawRuns = MGEmojiInlineRuns(plain);
    if (!rawRuns.count) return nil;

    NSMutableAttributedString *attr = [[[NSMutableAttributedString alloc] initWithAttributedString:existing] autorelease];
    UIFont *useFont = fallbackFont ? fallbackFont : [UIFont systemFontOfSize:17.0f];
    UIColor *useColor = fallbackColor ? fallbackColor : [UIColor blackColor];

    /* Ensure attributes without font/color get label defaults, and normalize paragraph style
       for CoreText rendering if no CT/NS paragraph style was explicitly set. */
    NSRange fullRange = NSMakeRange(0, attr.length);
    if (&NSFontAttributeName != NULL && &NSForegroundColorAttributeName != NULL) {
        NSMutableArray *missingFontRanges = [NSMutableArray array];
        NSMutableArray *missingColorRanges = [NSMutableArray array];
        [attr enumerateAttributesInRange:fullRange options:0 usingBlock:^(NSDictionary *attrs, NSRange range, BOOL *stop) {
            (void)stop;
            if (![attrs objectForKey:NSFontAttributeName] && ![attrs objectForKey:(NSString *)kCTFontAttributeName]) {
                [missingFontRanges addObject:[NSValue valueWithRange:range]];
            }
            if (![attrs objectForKey:NSForegroundColorAttributeName] && ![attrs objectForKey:(NSString *)kCTForegroundColorAttributeName]) {
                [missingColorRanges addObject:[NSValue valueWithRange:range]];
            }
        }];
        for (NSValue *v in missingFontRanges) {
            [attr addAttribute:NSFontAttributeName value:useFont range:[v rangeValue]];
        }
        for (NSValue *v in missingColorRanges) {
            [attr addAttribute:NSForegroundColorAttributeName value:useColor range:[v rangeValue]];
        }
    }

    if ([attr attribute:(NSString *)kCTParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] == nil) {
        BOOL hasNSPara = (&NSParagraphStyleAttributeName != NULL) &&
                         ([attr attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] != nil);
        if (!hasNSPara) {
            MGEmojiApplyParagraphStyle(attr, alignment, breakMode);
        }
    }

    NSUInteger prevDelegates = 0;
    for (NSDictionary *entry in rawRuns) {
        NSRange r = [[entry objectForKey:@"range"] rangeValue];
        if (r.location < attr.length &&
            [attr attribute:(NSString *)kCTRunDelegateAttributeName atIndex:r.location effectiveRange:NULL] != nil) {
            ++prevDelegates;
        }
    }
    if (prevDelegates == rawRuns.count) {
        return nil;
    }

    MGEmojiReplaceRunsInMutableAttributedString(attr, rawRuns, useFont);
    return attr;
}

static NSAttributedString *MGEmojiAttributedText(NSString *text, UIFont *font, UIColor *color,
                                                  NSTextAlignment alignment, NSLineBreakMode breakMode) {
    if (!text.length) return nil;
    if (!MGTextMayContainEmojiFast(text)) return nil;
    NSArray *rawRuns = MGEmojiInlineRuns(text);
    if (!rawRuns.count) return nil;

    UIFont *useFont = font ? font : [UIFont systemFontOfSize:17.0f];
    UIColor *useColor = color ? color : [UIColor blackColor];
    NSMutableAttributedString *attr = [[[NSMutableAttributedString alloc] initWithString:text] autorelease];
    if (&NSFontAttributeName != NULL && &NSForegroundColorAttributeName != NULL) {
        NSDictionary *base = [NSDictionary dictionaryWithObjectsAndKeys:
                              useFont, NSFontAttributeName,
                              useColor, NSForegroundColorAttributeName, nil];
        [attr addAttributes:base range:NSMakeRange(0, attr.length)];
    } else {
        CTFontRef ctFont = CTFontCreateWithName((CFStringRef)useFont.fontName, useFont.pointSize, NULL);
        if (ctFont) {
            [attr addAttribute:(NSString *)kCTFontAttributeName value:(id)ctFont
                         range:NSMakeRange(0, attr.length)];
            CFRelease(ctFont);
        }
        [attr addAttribute:(NSString *)kCTForegroundColorAttributeName value:(id)useColor.CGColor
                     range:NSMakeRange(0, attr.length)];
    }
    MGEmojiApplyParagraphStyle(attr, alignment, breakMode);
    MGEmojiReplaceRunsInMutableAttributedString(attr, rawRuns, useFont);
    return attr;
}

@interface UILabel (MGInlineEmoji)
- (void)mg_drawRect:(CGRect)rect;
- (void)mg_drawTextWithEmojiInRect:(CGRect)rect attributedText:(NSAttributedString *)attr;
@end

@implementation UILabel (MGInlineEmoji)
- (void)mg_drawRect:(CGRect)rect {
    if ([self respondsToSelector:@selector(attributedText)]) {
        NSAttributedString *existing = [(id)self performSelector:@selector(attributedText)];
        if (existing != nil) {
            NSAttributedString *emojiAttr = MGEmojiAttributedFromExisting(existing,
                                                                          self.font,
                                                                          self.textColor,
                                                                          self.textAlignment,
                                                                          self.lineBreakMode);
            if (emojiAttr) {
                [self mg_drawTextWithEmojiInRect:self.bounds attributedText:emojiAttr];
                return;
            }
            [self mg_drawRect:rect];
            return;
        }
    }
    NSAttributedString *attr = MGEmojiAttributedText(self.text, self.font, self.textColor,
                                                       self.textAlignment, self.lineBreakMode);
    if (!attr) {
        [self mg_drawRect:rect];
        return;
    }
    [self mg_drawTextWithEmojiInRect:self.bounds attributedText:attr];
}

- (void)mg_drawTextWithEmojiInRect:(CGRect)rect attributedText:(NSAttributedString *)attr {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    if (self.numberOfLines == 1) {
        CTLineRef line = CTLineCreateWithAttributedString((CFAttributedStringRef)attr);
        if (!line) {
            [self mg_drawRect:rect];
            return;
        }
        CGFloat ascent = 0.0f, descent = 0.0f, leading = 0.0f;
        double lineW = CTLineGetTypographicBounds(line, &ascent, &descent, &leading);
        CGFloat textH = ascent + descent;
        CGFloat flush = 0.0f;
        if (self.textAlignment == NSTextAlignmentCenter) flush = 0.5f;
        else if (self.textAlignment == NSTextAlignmentRight) flush = 1.0f;
        CGFloat penX = rect.origin.x;
        if (lineW <= (double)rect.size.width) {
            penX += (CGFloat)CTLineGetPenOffsetForFlush(line, flush, rect.size.width);
        }
        CGFloat topY = rect.origin.y + floorf((rect.size.height - textH) * 0.5f);
        CGFloat baselineUIKit = topY + ascent;
        CGFloat baselineCT = (rect.origin.y + rect.size.height) - baselineUIKit;

        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, 0.0f, rect.origin.y + rect.size.height);
        CGContextScaleCTM(ctx, 1.0f, -1.0f);
        CGContextSetTextPosition(ctx, penX, baselineCT);
        CTLineDraw(line, ctx);
        CGContextRestoreGState(ctx);

        CFArrayRef runs = CTLineGetGlyphRuns(line);
        for (CFIndex ri = 0; ri < CFArrayGetCount(runs); ++ri) {
            CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, ri);
            NSDictionary *attributes = (NSDictionary *)CTRunGetAttributes(run);
            UIImage *image = [attributes objectForKey:MGEmojiImageAttribute];
            if (!image) continue;
            CGFloat runAsc = 0.0f, runDesc = 0.0f;
            CGFloat width = (CGFloat)CTRunGetTypographicBounds(run, CFRangeMake(0, 0),
                                                                &runAsc, &runDesc, NULL);
            CGPoint runPoint = CGPointZero;
            CTRunGetPositions(run, CFRangeMake(0, 1), &runPoint);
            CGFloat x = penX + runPoint.x;
            CGFloat h = runAsc + runDesc;
            CGFloat y = baselineUIKit - runAsc;
            [image drawInRect:CGRectMake(x, y, width, h)];
        }
        CFRelease(line);
        return;
    }

    CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)attr);
    if (!setter) {
        [self mg_drawRect:rect];
        return;
    }
    CGFloat pathH = rect.size.height + 6.0f;
    CGPathRef path = CGPathCreateWithRect(CGRectMake(0.0f, 0.0f, rect.size.width, pathH), NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, NULL);
    if (frame) {
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, rect.origin.x, rect.origin.y + pathH);
        CGContextScaleCTM(ctx, 1.0f, -1.0f);
        CTFrameDraw(frame, ctx);
        CGContextRestoreGState(ctx);

        CFArrayRef lines = CTFrameGetLines(frame);
        CFIndex lineCount = CFArrayGetCount(lines);
        CGPoint originsBuf[64];
        CGPoint *origins = (lineCount <= 64) ? originsBuf : (CGPoint *)malloc((size_t)MAX(1, lineCount) * sizeof(CGPoint));
        CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), origins);
        for (CFIndex li = 0; li < lineCount; ++li) {
            CTLineRef line = (CTLineRef)CFArrayGetValueAtIndex(lines, li);
            CFArrayRef runs = CTLineGetGlyphRuns(line);
            for (CFIndex ri = 0; ri < CFArrayGetCount(runs); ++ri) {
                CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, ri);
                NSDictionary *attributes = (NSDictionary *)CTRunGetAttributes(run);
                UIImage *image = [attributes objectForKey:MGEmojiImageAttribute];
                if (!image) continue;
                CGFloat ascent = 0.0f, descent = 0.0f;
                CGFloat width = (CGFloat)CTRunGetTypographicBounds(run, CFRangeMake(0, 0),
                                                                    &ascent, &descent, NULL);
                CGPoint runPoint = CGPointZero;
                CTRunGetPositions(run, CFRangeMake(0, 1), &runPoint);
                CGFloat x = rect.origin.x + origins[li].x + runPoint.x;
                CGFloat baseline = origins[li].y;
                CGFloat h = ascent + descent;
                CGFloat y = rect.origin.y + pathH - (baseline - descent + h);
                [image drawInRect:CGRectMake(x, y, width, h)];
            }
        }
        if (origins != originsBuf) free(origins);
    }
    if (frame) CFRelease(frame);
    CGPathRelease(path);
    CFRelease(setter);
}

@end

@implementation MGEmojiLabel
- (void)drawTextInRect:(CGRect)rect {
    if ([self respondsToSelector:@selector(attributedText)]) {
        NSAttributedString *existing = [(id)self performSelector:@selector(attributedText)];
        if (existing != nil) {
            NSAttributedString *emojiAttr = MGEmojiAttributedFromExisting(existing,
                                                                          self.font,
                                                                          self.textColor,
                                                                          self.textAlignment,
                                                                          self.lineBreakMode);
            if (emojiAttr) {
                [self mg_drawTextWithEmojiInRect:rect attributedText:emojiAttr];
                return;
            }
            [super drawTextInRect:rect];
            return;
        }
    }
    NSAttributedString *attr = MGEmojiAttributedText(self.text, self.font, self.textColor,
                                                       self.textAlignment, self.lineBreakMode);
    if (attr) {
        [self mg_drawTextWithEmojiInRect:rect attributedText:attr];
    } else {
        [super drawTextInRect:rect];
    }
}
@end

static IMP sMGOriginalLabelDrawRectIMP = NULL;
static IMP sMGEmojiLabelDrawRectIMP = NULL;

void MGEmojiDrawUILabelWithEmoji(UILabel *label, CGRect rect) {
    if (!label) return;
    if (sMGEmojiLabelDrawRectIMP) {
        ((void (*)(id, SEL, CGRect))sMGEmojiLabelDrawRectIMP)(label, @selector(mg_drawRect:), rect);
    } else if ([label respondsToSelector:@selector(mg_drawRect:)]) {
        [label mg_drawRect:rect];
    } else {
        [label drawRect:rect];
    }
}

void MGEmojiDrawUILabelOriginal(UILabel *label, CGRect rect) {
    if (!label) return;
    if (sMGOriginalLabelDrawRectIMP) {
        ((void (*)(id, SEL, CGRect))sMGOriginalLabelDrawRectIMP)(label, @selector(drawRect:), rect);
    } else if ([label respondsToSelector:@selector(mg_drawRect:)]) {
        [label mg_drawRect:rect];
    } else {
        [label drawRect:rect];
    }
}

void MGEmojiInstallLabelRenderer(void) {
    static BOOL installed = NO;
    if (installed) return;
    installed = YES;
    Class labelClass = [UILabel class];
    SEL originalSelector = @selector(drawRect:);
    SEL replacementSelector = @selector(mg_drawRect:);
    Method original = class_getInstanceMethod(labelClass, originalSelector);
    Method replacement = class_getInstanceMethod(labelClass, replacementSelector);
    if (!original || !replacement) return;
    sMGOriginalLabelDrawRectIMP = method_getImplementation(original);
    sMGEmojiLabelDrawRectIMP = method_getImplementation(replacement);
    BOOL added = class_addMethod(labelClass, originalSelector,
                                 sMGEmojiLabelDrawRectIMP,
                                 method_getTypeEncoding(replacement));
    if (added) {
        class_replaceMethod(labelClass, replacementSelector,
                            method_getImplementation(original),
                            method_getTypeEncoding(original));
    } else {
        method_exchangeImplementations(original, replacement);
    }
}
