#import "MGSession.h"
#import "MGPlatform.h"
#import "MGTheme.h"
#import "MGBubbleCache.h"
#import "MGEmojiLabel.h"
#import "MGLottieView.h"
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <Security/Security.h>
#include <objc/message.h>
#include <sys/stat.h>

#include "mg_client.h"
#include "mg_credentials.h"
#include "mg_opus_wav.h"
#include "mg_random.h"
#include "mg_store.h"
#include "mg_version_gate.h"
#include "webp/decode.h"

NSString *const MGSessionAuthDidChangeNotification = @"MGSessionAuthDidChangeNotification";
NSString *const MGSessionDialogsDidChangeNotification = @"MGSessionDialogsDidChangeNotification";
NSString *const MGSessionMessagesDidChangeNotification = @"MGSessionMessagesDidChangeNotification";
NSString *const MGSessionContactsDidChangeNotification = @"MGSessionContactsDidChangeNotification";
NSString *const MGSessionPhotoDidDownloadNotification = @"MGSessionPhotoDidDownloadNotification";
NSString *const MGSessionAvatarDidDownloadNotification = @"MGSessionAvatarDidDownloadNotification";
NSString *const MGSessionDocumentDidDownloadNotification = @"MGSessionDocumentDidDownloadNotification";
NSString *const MGSessionDocumentProgressNotification = @"MGSessionDocumentProgressNotification";
NSString *const MGSessionTypingNotification = @"MGSessionTypingNotification";
NSString *const MGSessionReactionsDidLoadNotification = @"MGSessionReactionsDidLoadNotification";
NSString *const MGSessionCustomEmojiDidLoadNotification = @"MGSessionCustomEmojiDidLoadNotification";
NSString *const MGSessionStickerSetsDidUpdateNotification = @"MGSessionStickerSetsDidUpdateNotification";
NSString *const MGSessionSavedGifsDidUpdateNotification = @"MGSessionSavedGifsDidUpdateNotification";
NSString *const MGSessionVersionGateDidChangeNotification = @"MGSessionVersionGateDidChangeNotification";

static UIImage *MGDownscaleForThumb(UIImage *img, CGFloat maxDim) {
    if (!img) return nil;
    CGSize sz = img.size;
    if (sz.width <= 0.0f || sz.height <= 0.0f) return nil;
    CGFloat scale = MIN(1.0f, maxDim / MAX(sz.width, sz.height));
    CGSize out = CGSizeMake(floorf(sz.width * scale), floorf(sz.height * scale));
    UIGraphicsBeginImageContextWithOptions(out, YES, 1.0f);
    [img drawInRect:CGRectMake(0.0f, 0.0f, out.width, out.height)];
    UIImage *scaled = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return scaled;
}

static NSData *MGThumbJPEGForUpload(NSString *path, uint8_t mediaKind) {
    if (!path.length) return nil;
    UIImage *img = nil;
    if (mediaKind == 2) {
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
        if (!asset) return nil;
        AVAssetImageGenerator *gen = [[AVAssetImageGenerator alloc] initWithAsset:asset];
        gen.appliesPreferredTrackTransform = YES;
        gen.maximumSize = CGSizeMake(320.0f, 320.0f);
        NSError *err = nil;
        CGImageRef cg = [gen copyCGImageAtTime:CMTimeMake(1, 2) actualTime:NULL error:&err];
        if (!cg && [asset duration].value > 0) {
            cg = [gen copyCGImageAtTime:kCMTimeZero actualTime:NULL error:NULL];
        }
        [gen release];
        if (cg) {
            img = [UIImage imageWithCGImage:cg];
            CGImageRelease(cg);
        }
    } else {
        CGImageSourceRef src = CGImageSourceCreateWithURL((CFURLRef)[NSURL fileURLWithPath:path], NULL);
        if (src) {
            CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (CFDictionaryRef)[NSDictionary dictionaryWithObjectsAndKeys:
                [NSNumber numberWithBool:YES], (id)kCGImageSourceCreateThumbnailFromImageAlways,
                [NSNumber numberWithInt:320], (id)kCGImageSourceThumbnailMaxPixelSize, nil]);
            if (!cg) cg = CGImageSourceCreateImageAtIndex(src, 0, NULL);
            CFRelease(src);
            if (cg) {
                img = [UIImage imageWithCGImage:cg];
                CGImageRelease(cg);
            }
        }
    }
    if (!img) return nil;
    UIImage *scaled = MGDownscaleForThumb(img, 320.0f);
    if (!scaled) scaled = img;
    return UIImageJPEGRepresentation(scaled, 0.72f);
}

static NSString *MGFormatTimestamp(int32_t ts) {
    if (ts <= 0) return @"";
    time_t tt = (time_t)ts;
    struct tm tmv;
    if (!localtime_r(&tt, &tmv)) return @"";
    return [NSString stringWithFormat:@"%02d:%02d", tmv.tm_hour, tmv.tm_min];
}

static NSString *MGFormatFullDate(int32_t ts) {
    if (ts <= 0) return @"";
    static NSDateFormatter *fullFmt = nil;
    if (!fullFmt) {
        fullFmt = [[NSDateFormatter alloc] init];
        [fullFmt setDateStyle:NSDateFormatterShortStyle];
        [fullFmt setTimeStyle:NSDateFormatterShortStyle];
    }
    return [fullFmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)ts]];
}

@implementation MGDialogItem
@synthesize peerId = _peerId, peerType = _peerType, accessHash = _accessHash;
@synthesize title = _title, username = _username, phone = _phone, statusText = _statusText;
@synthesize preview = _preview, date = _date, formattedTime = _formattedTime;
@synthesize unreadCount = _unreadCount, topMsgId = _topMsgId;
@synthesize pinned = _pinned, muted = _muted, verified = _verified, online = _online;
@synthesize isMegagroup = _isMegagroup, isBroadcast = _isBroadcast, isMember = _isMember;
@synthesize lastOutgoing = _lastOutgoing, participantsCount = _participantsCount;
@synthesize lastSenderName = _lastSenderName;
@synthesize avatarPhotoId = _avatarPhotoId, avatarDcId = _avatarDcId, folderId = _folderId;

- (void)dealloc {
    [_title release];
    [_username release];
    [_phone release];
    [_statusText release];
    [_preview release];
    [_formattedTime release];
    [_lastSenderName release];
    [super dealloc];
}

- (BOOL)isGroupChat {
    return self.peerType == 2 || (self.peerType == 3 && self.isMegagroup);
}

- (BOOL)isBroadcastChannel {
    return self.peerType == 3 && self.isBroadcast;
}
@end

@implementation MGBotButtonItem
@synthesize kind = _kind, style = _style, text = _text, payload = _payload, callbackData = _callbackData;
- (void)dealloc {
    [_kind release];
    [_text release];
    [_payload release];
    [_callbackData release];
    [super dealloc];
}
@end

@implementation MGBotCallbackAnswer
@synthesize alert = _alert, hasUrl = _hasUrl, message = _message, url = _url;
- (void)dealloc {
    [_message release];
    [_url release];
    [super dealloc];
}
@end

static NSData *MGDataFromHexString(NSString *hex) {
    if (!hex.length || (hex.length % 2) != 0) return nil;
    NSUInteger len = hex.length / 2;
    NSMutableData *data = [NSMutableData dataWithCapacity:len];
    for (NSUInteger i = 0; i < len; ++i) {
        unichar c1 = [hex characterAtIndex:i * 2];
        unichar c2 = [hex characterAtIndex:i * 2 + 1];
        unsigned int v1 = (c1 >= '0' && c1 <= '9') ? (c1 - '0') : ((c1 >= 'a' && c1 <= 'f') ? (c1 - 'a' + 10) : ((c1 >= 'A' && c1 <= 'F') ? (c1 - 'A' + 10) : 0));
        unsigned int v2 = (c2 >= '0' && c2 <= '9') ? (c2 - '0') : ((c2 >= 'a' && c2 <= 'f') ? (c2 - 'a' + 10) : ((c2 >= 'A' && c2 <= 'F') ? (c2 - 'A' + 10) : 0));
        uint8_t byte = (uint8_t)((v1 << 4) | v2);
        [data appendBytes:&byte length:1];
    }
    return data;
}

@implementation MGMessageItem
@synthesize peerId = _peerId, msgId = _msgId, fromId = _fromId;
@synthesize senderName = _senderName, text = _text, date = _date, formattedTime = _formattedTime;
@synthesize outgoing = _outgoing, readOutbox = _readOutbox, mediaUnread = _mediaUnread, roundExpanded = _roundExpanded, roundPlaying = _roundPlaying;
@synthesize replyToMsgId = _replyToMsgId, replyAuthor = _replyAuthor, replyPreview = _replyPreview;
@synthesize mediaType = _mediaType, photoId = _photoId, photoAccessHash = _photoAccessHash, photoDcId = _photoDcId;
@synthesize photoFileRef = _photoFileRef, photoThumbType = _photoThumbType, photoW = _photoW, photoH = _photoH;
@synthesize docId = _docId, docAccessHash = _docAccessHash, docDcId = _docDcId, docFileRef = _docFileRef;
@synthesize docSize = _docSize, docMime = _docMime, docFileName = _docFileName;
@synthesize docW = _docW, docH = _docH, docDuration = _docDuration, docThumbType = _docThumbType;
@synthesize docIsSticker = _docIsSticker, docIsGif = _docIsGif, docIsVoice = _docIsVoice, docIsRound = _docIsRound;
@synthesize docStickerAlt = _docStickerAlt, docWaveform = _docWaveform, strippedThumb = _strippedThumb, thumbFailed = _thumbFailed;
@synthesize entities = _entities, cachedAttrText = _cachedAttrText, cachedAttrSource = _cachedAttrSource, cachedAttrOutgoing = _cachedAttrOutgoing, cachedBodyPlain = _cachedBodyPlain, cachedLinks = _cachedLinks;
@synthesize groupedId = _groupedId, albumItems = _albumItems;
@synthesize cachedLayoutWidth = _cachedLayoutWidth, cachedRowHeight = _cachedRowHeight;
@synthesize cachedBubbleWidth = _cachedBubbleWidth, cachedBubbleHeight = _cachedBubbleHeight;
@synthesize cachedTextSize = _cachedTextSize, cachedPhotoSize = _cachedPhotoSize, cachedInlineMeta = _cachedInlineMeta;
@synthesize showSenderName = _showSenderName, hasTail = _hasTail;
@synthesize mergeTop = _mergeTop, mergeBottom = _mergeBottom;
@synthesize fwdFromId = _fwdFromId, fwdFromType = _fwdFromType, fwdChannelPost = _fwdChannelPost, fwdFromName = _fwdFromName;
@synthesize showDateHeader = _showDateHeader, dateHeaderText = _dateHeaderText;
@synthesize replyMarkup = _replyMarkup, parsedMarkupRows = _parsedMarkupRows, cachedInlineMarkupHeight = _cachedInlineMarkupHeight;
@synthesize reactions = _reactions, parsedReactions = _parsedReactions, cachedReactionsHeight = _cachedReactionsHeight;

- (void)dealloc {
    [_senderName release];
    [_text release];
    [_formattedTime release];
    [_replyAuthor release];
    [_replyPreview release];
    [_fwdFromName release];
    [_dateHeaderText release];
    [_photoFileRef release];
    [_photoThumbType release];
    [_docFileRef release];
    [_docMime release];
    [_docFileName release];
    [_docThumbType release];
    [_docStickerAlt release];
    [_docWaveform release];
    [_strippedThumb release];
    [_entities release];
    [_albumItems release];
    [_cachedAttrText release];
    [_cachedAttrSource release];
    [_cachedLinks release];
    [_replyMarkup release];
    [_parsedMarkupRows release];
    [_reactions release];
    [_parsedReactions release];
    [super dealloc];
}

- (BOOL)hasInlineMarkup {
    return [self.replyMarkup hasPrefix:@"I\t"] && self.markupRows.count > 0;
}

- (BOOL)hasReplyKeyboard {
    return [self.replyMarkup hasPrefix:@"K\t"] && self.markupRows.count > 0;
}

- (BOOL)isReplyKeyboardHide {
    return [self.replyMarkup hasPrefix:@"H\t"];
}

- (uint32_t)replyMarkupFlags {
    if (!self.replyMarkup.length) return 0;
    NSRange nl = [self.replyMarkup rangeOfString:@"\n"];
    NSString *hdr = (nl.location != NSNotFound) ? [self.replyMarkup substringToIndex:nl.location] : self.replyMarkup;
    NSArray *cols = [hdr componentsSeparatedByString:@"\t"];
    return (cols.count > 1) ? (uint32_t)[[cols objectAtIndex:1] integerValue] : 0;
}

- (NSString *)replyMarkupPlaceholder {
    if (!self.replyMarkup.length) return @"";
    NSRange nl = [self.replyMarkup rangeOfString:@"\n"];
    NSString *hdr = (nl.location != NSNotFound) ? [self.replyMarkup substringToIndex:nl.location] : self.replyMarkup;
    NSArray *cols = [hdr componentsSeparatedByString:@"\t"];
    return (cols.count > 2) ? [cols objectAtIndex:2] : @"";
}

- (NSArray *)markupRows {
    if (_parsedMarkupRows) return _parsedMarkupRows;
    if (!self.replyMarkup.length) return [NSArray array];
    NSArray *lines = [self.replyMarkup componentsSeparatedByString:@"\n"];
    if (lines.count < 2) {
        _parsedMarkupRows = [[NSArray alloc] init];
        return _parsedMarkupRows;
    }
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:lines.count - 1];
    NSString *rowSep = [NSString stringWithFormat:@"%c", 0x1F];
    NSString *colSep = [NSString stringWithFormat:@"%c", 0x1E];
    for (NSUInteger i = 1; i < lines.count; ++i) {
        NSString *ln = [lines objectAtIndex:i];
        if (!ln.length) continue;
        NSArray *btnStrs = [ln componentsSeparatedByString:rowSep];
        NSMutableArray *row = [NSMutableArray arrayWithCapacity:btnStrs.count];
        for (NSString *bs in btnStrs) {
            NSArray *parts = [bs componentsSeparatedByString:colSep];
            if (parts.count < 3) continue;
            MGBotButtonItem *item = [[MGBotButtonItem alloc] init];
            item.kind = [parts objectAtIndex:0];
            item.style = [[parts objectAtIndex:1] integerValue];
            item.text = [parts objectAtIndex:2];
            item.payload = (parts.count > 3) ? [parts objectAtIndex:3] : @"";
            if ([item.kind isEqualToString:@"c"] && item.payload.length > 0) {
                item.callbackData = MGDataFromHexString(item.payload);
            }
            [row addObject:item];
            [item release];
        }
        if (row.count > 0) [rows addObject:row];
    }
    _parsedMarkupRows = [rows copy];
    return _parsedMarkupRows;
}

- (NSArray *)reactionItems {
    if (_parsedReactions) return _parsedReactions;
    if (!self.reactions.length) {
        _parsedReactions = [[NSArray alloc] init];
        return _parsedReactions;
    }
    NSArray *lines = [self.reactions componentsSeparatedByString:@"\n"];
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:lines.count];
    for (NSString *ln in lines) {
        if (!ln.length) continue;
        NSArray *parts = [ln componentsSeparatedByString:@"\t"];
        if (parts.count < 3) continue;
        NSString *key = [parts objectAtIndex:0];
        NSInteger cnt = [[parts objectAtIndex:1] integerValue];
        BOOL chosen = ([[parts objectAtIndex:2] integerValue] != 0);
        if (!key.length || cnt <= 0) continue;
        NSMutableArray *reactors = [NSMutableArray array];
        if (parts.count >= 4 && [[parts objectAtIndex:3] length] > 0) {
            NSArray *pairs = [[parts objectAtIndex:3] componentsSeparatedByString:@","];
            for (NSString *pr in pairs) {
                NSArray *kv = [pr componentsSeparatedByString:@":"];
                if (kv.count >= 1) {
                    int64_t pid = [[kv objectAtIndex:0] longLongValue];
                    int32_t dt = (kv.count >= 2) ? [[kv objectAtIndex:1] intValue] : 0;
                    if (pid != 0) {
                        [reactors addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                             [NSNumber numberWithLongLong:pid], @"peerId",
                                             [NSNumber numberWithInt:dt], @"date", nil]];
                    }
                }
            }
        }
        NSString *display = [key hasPrefix:@"c:"] ? @"✨" : key;
        [arr addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                        key, @"key",
                        display, @"display",
                        [NSNumber numberWithInteger:cnt], @"count",
                        [NSNumber numberWithBool:chosen], @"chosen",
                        reactors, @"reactors", nil]];
    }
    _parsedReactions = [arr copy];
    return _parsedReactions;
}
@end

@implementation MGPeerFullInfo
@synthesize peerId = _peerId, peerType = _peerType, title = _title, username = _username;
@synthesize phone = _phone, bio = _bio, statusText = _statusText;
@synthesize membersCount = _membersCount, commonChatsCount = _commonChatsCount;
@synthesize onlineCount = _onlineCount;
@synthesize verified = _verified, online = _online, isBot = _isBot, isChannel = _isChannel;
@synthesize isMegagroup = _isMegagroup, isBroadcast = _isBroadcast, isMember = _isMember, pinnedMsgId = _pinnedMsgId;
@synthesize dcId = _dcId, isContact = _isContact;
@synthesize birthdayDay = _birthdayDay, birthdayMonth = _birthdayMonth, birthdayYear = _birthdayYear;
@synthesize stargiftsCount = _stargiftsCount;
@synthesize personalChannelId = _personalChannelId, personalChannelAccessHash = _personalChannelAccessHash;
@synthesize personalChannelMsgId = _personalChannelMsgId, personalChannelMembers = _personalChannelMembers;
@synthesize personalChannelDate = _personalChannelDate;
@synthesize personalChannelTitle = _personalChannelTitle, personalChannelUsername = _personalChannelUsername, personalChannelPreview = _personalChannelPreview;
@synthesize savedMusic = _savedMusic;

- (void)dealloc {
    [_title release];
    [_username release];
    [_phone release];
    [_bio release];
    [_statusText release];
    [_personalChannelTitle release];
    [_personalChannelUsername release];
    [_personalChannelPreview release];
    [_savedMusic release];
    [super dealloc];
}
@end

@implementation MGStarGiftItem
@synthesize giftId = _giftId, savedId = _savedId, giftNum = _giftNum, isUnique = _isUnique;
@synthesize pinned = _pinned;
@synthesize modelName = _modelName, patternName = _patternName, backdropName = _backdropName;
@synthesize backdropCenterColor = _backdropCenterColor, backdropEdgeColor = _backdropEdgeColor;
@synthesize backdropPatternColor = _backdropPatternColor;
@synthesize valueAmount = _valueAmount, valueCurrency = _valueCurrency;
@synthesize stars = _stars, convertStars = _convertStars;
@synthesize date = _date, fromId = _fromId, fromType = _fromType, fromName = _fromName;
@synthesize message = _message, title = _title, limited = _limited, nameHidden = _nameHidden;
@synthesize availabilityRemains = _availabilityRemains, availabilityTotal = _availabilityTotal;
@synthesize stickerDoc = _stickerDoc;
@synthesize patternDoc = _patternDoc;

- (void)dealloc {
    [_fromName release];
    [_modelName release];
    [_patternName release];
    [_backdropName release];
    [_valueCurrency release];
    [_message release];
    [_title release];
    [_stickerDoc release];
    [_patternDoc release];
    [super dealloc];
}
@end

@implementation MGDeviceSessionItem
@synthesize hashId = _hashId, deviceModel = _deviceModel, platform = _platform, systemVersion = _systemVersion;
@synthesize appName = _appName, appVersion = _appVersion, ip = _ip, country = _country;
@synthesize dateActive = _dateActive, formattedActive = _formattedActive, isCurrent = _isCurrent;

- (void)dealloc {
    [_deviceModel release];
    [_platform release];
    [_systemVersion release];
    [_appName release];
    [_appVersion release];
    [_ip release];
    [_country release];
    [_formattedActive release];
    [super dealloc];
}
@end

@implementation MGCallLogItem
@synthesize peerId = _peerId, peerType = _peerType, accessHash = _accessHash, title = _title;
@synthesize date = _date, duration = _duration, outgoing = _outgoing, video = _video, missed = _missed;
@synthesize messageIds = _messageIds;

- (void)dealloc {
    [_title release];
    [_messageIds release];
    [super dealloc];
}
@end

@implementation MGStickerSetItem
@synthesize setId = _setId, accessHash = _accessHash, title = _title, shortName = _shortName;
@synthesize count = _count, animated = _animated;

- (void)dealloc {
    [_title release];
    [_shortName release];
    [super dealloc];
}
@end

@implementation MGSearchMessageHit
@synthesize dialog = _dialog, message = _message;
- (void)dealloc {
    [_dialog release];
    [_message release];
    [super dealloc];
}
@end

@implementation MGGlobalSearchResult
@synthesize localDialogs = _localDialogs, globalPeers = _globalPeers, messages = _messages;
- (void)dealloc {
    [_localDialogs release];
    [_globalPeers release];
    [_messages release];
    [super dealloc];
}
@end

@interface MGSession () {
    dispatch_queue_t _queue;
    dispatch_queue_t _mediaQueue;
    dispatch_queue_t _videoQueue;
    dispatch_queue_t _decodeQueue;
    dispatch_queue_t _dialogCacheQueue;
    BOOL _dialogsReloadScheduled;
    BOOL _dialogsReloadDirty;
    NSUInteger _dialogsCacheEpoch;
    dispatch_queue_t _thumbQueues[4];
    NSUInteger _thumbQueueIdx;
    BOOL _mediaDecodeSuspended;
    dispatch_source_t _pollTimer;
    BOOL _pollInFlight;
    BOOL _appBackgrounded;

    mg_store *_store;
    mg_client *_client;
    int32_t _localMsgSeq;
    NSArray *_dialogsMemCache;
    NSMutableDictionary *_dialogsMemCacheByPeer;
    NSMutableDictionary *_messagesMemCache;
    NSArray *_contactsMemCache;
    NSArray *_authMemCache;
    NSArray *_callLogMemCache;
    NSCache *_photoImageCache;
    NSCache *_fullPhotoMemCache;
    NSMutableSet *_downloadingPhotos;
    NSMutableSet *_cachedPhotoIds;
    NSCache *_avatarImageCache;
    NSMutableSet *_downloadingAvatars;
    NSMutableSet *_downloadingThumbs;
    NSMutableSet *_downloadingDocs;
    NSMutableDictionary *_docProgressById;
    NSMutableDictionary *_docReceivedById;
    NSMutableSet *_cachedDocIds;
    NSMutableSet *_savedMusicDocIds;
    NSMutableSet *_decodingImageKeys;
    NSMutableSet *_missingDiskPaths;
    NSMutableDictionary *_photoPathCache;
    NSMutableDictionary *_thumbPathCache;
    NSMutableDictionary *_docPathCache;
    NSMutableDictionary *_docNameCache;
    NSMutableDictionary *_stickerTgsMemCache;
    NSMutableSet *_avatarReadyPeers;
    NSString *_avatarsDir;
    NSString *_photosDir;
    NSString *_thumbsDir;
    NSString *_videosCacheDir;
    NSString *_audioCacheDir;
    NSString *_stickersCacheDir;
    NSString *_filesCacheDir;
    NSString *_docsDir;
    NSString *_legacyDocsDir;
    NSString *_oldCachesDir;
    NSArray *_stickerDocsCache;
    BOOL _loadingStickerDocs;
    NSArray *_greetingStickersCache;
    BOOL _loadingGreetingStickers;
    NSString *_reactionsCacheDir;
    NSString *_customEmojiCacheDir;
    NSString *_panelCacheDir;
    NSMutableDictionary *_reactionSpecs; /* normalizedEmoji -> NSDictionary */
    NSMutableDictionary *_reactionTgsMemCache;
    NSCache *_customEmojiImageCache;
    NSMutableSet *_loadingCustomEmojiIds;
    NSMutableSet *_failedCustomEmojiIds;
    BOOL _loadingReactions;
    BOOL _loadedReactions;
    BOOL _stickerSetsSynced;
    BOOL _savedGifsSynced;
    CFAbsoluteTime _lastOnlinePingAt;
    CFAbsoluteTime _lastDialogsSyncAt;
    BOOL _dialogsSyncInFlight;
    CFAbsoluteTime _lastAuthsLoadAt;
    NSUInteger _pollErrorStreak;
    CFAbsoluteTime _pollBackoffUntilAt;
    BOOL _versionCheckInFlight;
    CFAbsoluteTime _lastVersionCheckAt;
    int32_t _lastSentCodeLength;
    id _updateConn;
    NSFileHandle *_updateFileHandle;
    NSString *_updatePartPath;
    NSString *_updateFinalPath;
    int64_t _updateExpectedBytes;
    int64_t _updateReceivedBytes;
    BOOL _updateUsedHttpFallback;
    void (^_updateProgressBlock)(float, int64_t, int64_t);
    void (^_updateCompletionBlock)(NSString *, NSString *);
}
- (void)handleDocProgress:(NSDictionary *)info;
- (void)postVersionGateChanged;
- (void)finishUpdateDownloadWithPath:(NSString *)path error:(NSString *)error;
- (void)startUpdateDownloadUsingHttpFallback:(BOOL)useHttp;
@end

static MGSession *sSharedSession = nil;

@implementation MGSession

+ (MGSession *)shared {
    if (!sSharedSession) {
        sSharedSession = [[MGSession alloc] init];
    }
    return sSharedSession;
}

+ (NSString *)formatLastSeenTimestamp:(int32_t)ts {
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSTimeInterval diff = now - (NSTimeInterval)ts;
    if (diff < 60.0) {
        return ru ? @"был(а) только что" : @"last seen just now";
    }
    if (diff < 3600.0) {
        int mins = (int)(diff / 60.0);
        if (mins < 1) mins = 1;
        return [NSString stringWithFormat:(ru ? @"был(а) %d мин. назад" : @"last seen %d min ago"), mins];
    }
    NSDate *dt = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)ts];
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDateComponents *dcNow = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:[NSDate date]];
    NSDateComponents *dcDt = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:dt];
    NSString *hhmm = MGFormatTimestamp(ts);
    if (dcNow.year == dcDt.year && dcNow.month == dcDt.month && dcNow.day == dcDt.day) {
        return [NSString stringWithFormat:(ru ? @"был(а) сегодня в %@" : @"last seen today at %@"), hhmm];
    }
    NSDate *yest = [[NSDate date] dateByAddingTimeInterval:-86400.0];
    NSDateComponents *dcYest = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:yest];
    if (dcYest.year == dcDt.year && dcYest.month == dcDt.month && dcYest.day == dcDt.day) {
        return [NSString stringWithFormat:(ru ? @"был(а) вчера в %@" : @"last seen yesterday at %@"), hhmm];
    }
    time_t tt = (time_t)ts;
    struct tm tmv;
    char dateBuf[16] = {0};
    if (localtime_r(&tt, &tmv)) {
        snprintf(dateBuf, sizeof(dateBuf), "%02d.%02d.%04d", tmv.tm_mday, tmv.tm_mon + 1, tmv.tm_year + 1900);
    }
    return [NSString stringWithFormat:(ru ? @"был(а) %@" : @"last seen %@"), [NSString stringWithUTF8String:dateBuf]];
}

+ (NSString *)formatStatusCode:(NSString *)rawStatus {
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    if (!rawStatus.length) return @"";
    if ([rawStatus isEqualToString:@"online"]) return MGLoc(@"Status.Online");
    if ([rawStatus hasPrefix:@"online:"]) {
        int32_t exp = (int32_t)[[rawStatus substringFromIndex:7] intValue];
        if (exp <= 0 || (int64_t)time(NULL) < (int64_t)exp) {
            return MGLoc(@"Status.Online");
        }
        return [self formatLastSeenTimestamp:exp];
    }
    if ([rawStatus isEqualToString:@"recently"]) return MGLoc(@"Status.Recently");
    if ([rawStatus isEqualToString:@"within a week"]) return ru ? @"был(а) на этой неделе" : @"last seen within a week";
    if ([rawStatus isEqualToString:@"within a month"]) return ru ? @"был(а) в этом месяце" : @"last seen within a month";
    if ([rawStatus isEqualToString:@"bot"]) return ru ? @"бот" : @"bot";
    if ([rawStatus hasPrefix:@"seen:"]) {
        int32_t ts = (int32_t)[[rawStatus substringFromIndex:5] intValue];
        if (ts > 0) {
            return [self formatLastSeenTimestamp:ts];
        }
        return MGLoc(@"Status.Recently");
    }
    if ([rawStatus hasPrefix:@"subs:"]) {
        int32_t cnt = (int32_t)[[rawStatus substringFromIndex:5] intValue];
        return [self formatParticipantCount:cnt broadcast:YES];
    }
    if ([rawStatus hasPrefix:@"members:"]) {
        int32_t cnt = (int32_t)[[rawStatus substringFromIndex:8] intValue];
        return [self formatParticipantCount:cnt broadcast:NO];
    }
    return rawStatus;
}

+ (NSString *)formatParticipantCount:(int32_t)count broadcast:(BOOL)broadcast {
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    if (count <= 0) return broadcast ? MGLoc(@"Peer.Channel") : MGLoc(@"Peer.Group");

    NSNumberFormatter *fmt = [[[NSNumberFormatter alloc] init] autorelease];
    [fmt setNumberStyle:NSNumberFormatterDecimalStyle];
    [fmt setGroupingSeparator:(ru ? @"\u00a0" : @",")];
    NSString *num = [fmt stringFromNumber:[NSNumber numberWithInt:(int)count]];
    if (!num.length) num = [NSString stringWithFormat:@"%d", (int)count];

    if (ru) {
        int m100 = (int)(count % 100);
        int m10 = (int)(count % 10);
        NSString *form;
        if (m100 >= 11 && m100 <= 14) form = broadcast ? @"подписчиков" : @"участников";
        else if (m10 == 1) form = broadcast ? @"подписчик" : @"участник";
        else if (m10 >= 2 && m10 <= 4) form = broadcast ? @"подписчика" : @"участника";
        else form = broadcast ? @"подписчиков" : @"участников";
        return [NSString stringWithFormat:@"%@ %@", num, form];
    }
    return [NSString stringWithFormat:@"%@ %@", num,
            broadcast ? (count == 1 ? @"subscriber" : @"subscribers")
                      : (count == 1 ? @"member" : @"members")];
}

static NSString *const kMGKeychainService = @"dev.muror.muragram.mobile.keystore";
static NSString *const kMGKeychainAccount = @"device.master.key.v1";

static NSData *MGKeychainLoadDeviceKey(void) {
    NSDictionary *query = [NSDictionary dictionaryWithObjectsAndKeys:
                           (id)kSecClassGenericPassword, (id)kSecClass,
                           kMGKeychainService, (id)kSecAttrService,
                           kMGKeychainAccount, (id)kSecAttrAccount,
                           [NSNumber numberWithBool:YES], (id)kSecReturnData,
                           (id)kSecMatchLimitOne, (id)kSecMatchLimit,
                           nil];
    CFTypeRef result = NULL;
    OSStatus st = SecItemCopyMatching((CFDictionaryRef)query, &result);
    if (st == errSecSuccess && result && CFGetTypeID(result) == CFDataGetTypeID()) {
        NSData *out = [(NSData *)result copy];
        CFRelease(result);
        return [out autorelease];
    }
    if (result) CFRelease(result);
    return nil;
}

static BOOL MGKeychainSaveDeviceKey(NSData *keyData) {
    if (keyData.length != 32) return NO;
    NSDictionary *delQuery = [NSDictionary dictionaryWithObjectsAndKeys:
                              (id)kSecClassGenericPassword, (id)kSecClass,
                              kMGKeychainService, (id)kSecAttrService,
                              kMGKeychainAccount, (id)kSecAttrAccount,
                              nil];
    SecItemDelete((CFDictionaryRef)delQuery);
    NSDictionary *addQuery = [NSDictionary dictionaryWithObjectsAndKeys:
                              (id)kSecClassGenericPassword, (id)kSecClass,
                              kMGKeychainService, (id)kSecAttrService,
                              kMGKeychainAccount, (id)kSecAttrAccount,
                              keyData, (id)kSecValueData,
                              (id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, (id)kSecAttrAccessible,
                              nil];
    return (SecItemAdd((CFDictionaryRef)addQuery, NULL) == errSecSuccess);
}

static void MGExcludePathFromBackup(NSString *path) {
    if (!path.length) return;
    NSURL *u = [NSURL fileURLWithPath:path];
    if ([u respondsToSelector:@selector(setResourceValue:forKey:error:)]) {
        [u setResourceValue:[NSNumber numberWithBool:YES] forKey:NSURLIsExcludedFromBackupKey error:NULL];
    }
}

- (void)loadOrCreateDeviceKey:(uint8_t[32])outKey {
    /* 1. Primary: hardware-backed iOS Keychain (ThisDeviceOnly, never backed up). */
    NSData *kc = MGKeychainLoadDeviceKey();
    if (kc.length == 32) {
        memcpy(outKey, kc.bytes, 32);
        return;
    }

    /* 2. One-time migration from legacy on-disk device.key -> Keychain, then shred file. */
    NSString *keyPath = [[MGPlatform appSupportDirectory] stringByAppendingPathComponent:@"device.key"];
    NSData *existing = [NSData dataWithContentsOfFile:keyPath];
    if (existing.length == 32) {
        memcpy(outKey, existing.bytes, 32);
        if (MGKeychainSaveDeviceKey(existing)) {
            uint8_t zeros[32];
            memset(zeros, 0, sizeof(zeros));
            [[NSData dataWithBytes:zeros length:sizeof(zeros)] writeToFile:keyPath atomically:NO];
            [[NSFileManager defaultManager] removeItemAtPath:keyPath error:NULL];
        } else {
            MGExcludePathFromBackup(keyPath);
        }
        return;
    }

    /* 3. Fresh CSPRNG key saved directly in Keychain. */
    mg_random_bytes(outKey, 32);
    NSData *d = [NSData dataWithBytes:outKey length:32];
    if (!MGKeychainSaveDeviceKey(d)) {
        [d writeToFile:keyPath atomically:YES];
        chmod(keyPath.fileSystemRepresentation, 0600);
        MGExcludePathFromBackup(keyPath);
    }
}

- (id)init {
    self = [super init];
    if (self) {
        _queue = dispatch_queue_create("dev.muror.muragram.session", DISPATCH_QUEUE_SERIAL);
        _mediaQueue = dispatch_queue_create("dev.muror.muragram.media", DISPATCH_QUEUE_SERIAL);
        _videoQueue = dispatch_queue_create("dev.muror.muragram.video", DISPATCH_QUEUE_SERIAL);
        _decodeQueue = dispatch_queue_create("dev.muror.muragram.decode", DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(_decodeQueue, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0));
        _dialogCacheQueue = dispatch_queue_create("dev.muror.muragram.dialogcache", DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(_dialogCacheQueue, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0));
        for (int ti = 0; ti < 4; ++ti) {
            char qname[64];
            snprintf(qname, sizeof(qname), "dev.muror.muragram.thumb.%d", ti);
            _thumbQueues[ti] = dispatch_queue_create(qname, DISPATCH_QUEUE_SERIAL);
            dispatch_set_target_queue(_thumbQueues[ti], dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0));
        }
        _localMsgSeq = 1000;
        BOOL lowTier = ([MGPlatform deviceTier] == MG_TIER_LOW);
        _messagesMemCache = [[NSMutableDictionary alloc] init];
        _photoImageCache = [[NSCache alloc] init];
        _photoImageCache.countLimit = lowTier ? 48 : 84;
        _fullPhotoMemCache = [[NSCache alloc] init];
        _fullPhotoMemCache.countLimit = lowTier ? 8 : 16;
        _downloadingPhotos = [[NSMutableSet alloc] init];
        _cachedPhotoIds = [[NSMutableSet alloc] init];
        _avatarImageCache = [[NSCache alloc] init];
        _avatarImageCache.countLimit = lowTier ? 120 : 200;
        _downloadingAvatars = [[NSMutableSet alloc] init];
        _downloadingThumbs = [[NSMutableSet alloc] init];
        _downloadingDocs = [[NSMutableSet alloc] init];
        _docProgressById = [[NSMutableDictionary alloc] init];
        _docReceivedById = [[NSMutableDictionary alloc] init];
        _cachedDocIds = [[NSMutableSet alloc] init];
        _savedMusicDocIds = [[NSMutableSet alloc] init];
        _decodingImageKeys = [[NSMutableSet alloc] init];
        _missingDiskPaths = [[NSMutableSet alloc] init];
        _photoPathCache = [[NSMutableDictionary alloc] init];
        _thumbPathCache = [[NSMutableDictionary alloc] init];
        _docPathCache = [[NSMutableDictionary alloc] init];
        _docNameCache = [[NSMutableDictionary alloc] init];
        _stickerTgsMemCache = [[NSMutableDictionary alloc] init];
        _avatarReadyPeers = [[NSMutableSet alloc] init];

        NSString *caches = [MGPlatform cachesDirectory];
        NSString *appSup = [MGPlatform appSupportDirectory];
        NSString *mediaRoot = [appSup stringByAppendingPathComponent:@"MediaCache"];
        NSFileManager *fm = [NSFileManager defaultManager];
        _oldCachesDir = [caches retain];
        _avatarsDir = [[mediaRoot stringByAppendingPathComponent:@"avatars"] retain];
        _photosDir = [[mediaRoot stringByAppendingPathComponent:@"photos"] retain];
        _thumbsDir = [[mediaRoot stringByAppendingPathComponent:@"thumbs"] retain];
        _videosCacheDir = [[mediaRoot stringByAppendingPathComponent:@"videos"] retain];
        _audioCacheDir = [[mediaRoot stringByAppendingPathComponent:@"audio"] retain];
        _stickersCacheDir = [[mediaRoot stringByAppendingPathComponent:@"stickers"] retain];
        _panelCacheDir = [[mediaRoot stringByAppendingPathComponent:@"panel_catalog"] retain];
        _reactionsCacheDir = [[mediaRoot stringByAppendingPathComponent:@"reactions"] retain];
        _customEmojiCacheDir = [[mediaRoot stringByAppendingPathComponent:@"custom_emoji"] retain];
        _reactionSpecs = [[NSMutableDictionary alloc] init];
        _reactionTgsMemCache = [[NSMutableDictionary alloc] init];
        _customEmojiImageCache = [[NSCache alloc] init];
        [_customEmojiImageCache setCountLimit:lowTier ? 96 : 180];
        _loadingCustomEmojiIds = [[NSMutableSet alloc] init];
        _failedCustomEmojiIds = [[NSMutableSet alloc] init];
        _filesCacheDir = [[mediaRoot stringByAppendingPathComponent:@"files"] retain];
        _docsDir = [[[MGPlatform documentsDirectory] stringByAppendingPathComponent:@"Files"] retain];
        _legacyDocsDir = [[caches stringByAppendingPathComponent:@"documents"] retain];
        [fm createDirectoryAtPath:_avatarsDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_photosDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_thumbsDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_videosCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_reactionsCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_customEmojiCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_audioCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_stickersCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_panelCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_filesCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_docsDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_legacyDocsDir withIntermediateDirectories:YES attributes:nil error:NULL];

        [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"mg.preview_mode"];

        NSString *dir = [MGPlatform appSupportDirectory];
        NSString *dbPath = [dir stringByAppendingPathComponent:@"muragram.db"];
        NSString *sessPath = [dir stringByAppendingPathComponent:@"session.bin"];
        uint8_t dkey[32];
        [self loadOrCreateDeviceKey:dkey];

        _store = mg_store_open(dbPath.fileSystemRepresentation, sessPath.fileSystemRepresentation, dkey);
        mg_secure_zero(dkey, sizeof(dkey));
        MGExcludePathFromBackup(dbPath);
        MGExcludePathFromBackup(sessPath);
        MGExcludePathFromBackup(mediaRoot);

        NSString *bundleVer = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        mg_version_gate_init(_store, bundleVer ? [bundleVer UTF8String] : NULL);

        [self rebuildClientLocked];
        if (![self isAuthorized]) {
            if (_store) mg_store_clear_cache(_store);
        } else {
            [self reloadDialogsMemCache];
            BOOL hasLegacyDemo = NO;
            for (MGDialogItem *d in _dialogsMemCache) {
                if ((d.peerId >= 200101 && d.peerId <= 200104) || [d.title isEqualToString:@"Alice Design"]) {
                    hasLegacyDemo = YES;
                    break;
                }
            }
            if (hasLegacyDemo && _store) {
                mg_store_clear_cache(_store);
                [_dialogsMemCache release];
                _dialogsMemCache = [[NSArray alloc] init];
                [_dialogsMemCacheByPeer release];
                _dialogsMemCacheByPeer = [[NSMutableDictionary alloc] init];
            }
        }
        [self reloadDialogsMemCache];
        [self startLivePolling];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onAppBecomeActive)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onAppDidEnterBg)
                                                     name:UIApplicationDidEnterBackgroundNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onAppDidEnterBg)
                                                     name:UIApplicationWillTerminateNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onMemoryWarning)
                                                     name:UIApplicationDidReceiveMemoryWarningNotification
                                                   object:nil];
        [self enforceKeepMediaPolicyIfNeeded];
        [self checkAppVersionWithCompletion:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_pollTimer) {
        dispatch_source_cancel(_pollTimer);
        dispatch_release(_pollTimer);
        _pollTimer = NULL;
    }
    if (_client) mg_client_free(_client);
    if (_store) mg_store_close(_store);
    if (_queue) dispatch_release(_queue);
    if (_mediaQueue) dispatch_release(_mediaQueue);
    if (_videoQueue) dispatch_release(_videoQueue);
    if (_decodeQueue) dispatch_release(_decodeQueue);
    if (_dialogCacheQueue) dispatch_release(_dialogCacheQueue);
    for (int ti = 0; ti < 4; ++ti) {
        if (_thumbQueues[ti]) dispatch_release(_thumbQueues[ti]);
    }
    [_dialogsMemCache release];
    [_dialogsMemCacheByPeer release];
    [_messagesMemCache release];
    [_contactsMemCache release];
    [_authMemCache release];
    [_callLogMemCache release];
    [_photoImageCache release];
    [_fullPhotoMemCache release];
    [_downloadingPhotos release];
    [_cachedPhotoIds release];
    [_avatarImageCache release];
    [_downloadingAvatars release];
    [_downloadingThumbs release];
    [_downloadingDocs release];
    [_docProgressById release];
    [_docReceivedById release];
    [_cachedDocIds release];
    [_savedMusicDocIds release];
    [_decodingImageKeys release];
    [_missingDiskPaths release];
    [_photoPathCache release];
    [_thumbPathCache release];
    [_docPathCache release];
    [_docNameCache release];
    [_stickerTgsMemCache release];
    [_avatarReadyPeers release];
    [_avatarsDir release];
    [_photosDir release];
    [_thumbsDir release];
    [_videosCacheDir release];
    [_audioCacheDir release];
    [_stickersCacheDir release];
    [_panelCacheDir release];
    [_reactionsCacheDir release];
    [_customEmojiCacheDir release];
    [_reactionSpecs release];
    [_reactionTgsMemCache release];
    [_customEmojiImageCache release];
    [_loadingCustomEmojiIds release];
    [_failedCustomEmojiIds release];
    [_filesCacheDir release];
    [_docsDir release];
    [_legacyDocsDir release];
    [_oldCachesDir release];
    [_stickerDocsCache release];
    [_greetingStickersCache release];
    [_updateConn cancel];
    [_updateConn release];
    [_updateFileHandle closeFile];
    [_updateFileHandle release];
    [_updatePartPath release];
    [_updateFinalPath release];
    [_updateProgressBlock release];
    [_updateCompletionBlock release];
    [super dealloc];
}

- (void)onAppBecomeActive {
    _appBackgrounded = NO;
    [self checkAppVersionWithCompletion:nil];
    if (mg_version_gate_is_mtproto_allowed() && [self isAuthorized]) {
        [self sendOnlineStatusOffline:NO];
        [self syncUpdatesNow];
    }
}

- (void)onMemoryWarning {
    MGEmojiClearCache();
    [_photoImageCache removeAllObjects];
    [_fullPhotoMemCache removeAllObjects];
    [_avatarImageCache removeAllObjects];
    [_stickerTgsMemCache removeAllObjects];
    [_reactionTgsMemCache removeAllObjects];
    [_customEmojiImageCache removeAllObjects];
    [_photoPathCache removeAllObjects];
    [_thumbPathCache removeAllObjects];
    [_docPathCache removeAllObjects];
    [_missingDiskPaths removeAllObjects];
}

- (NSUInteger)keepMediaOption {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"mg.keep_media_opt"];
    if (!v) return 2; /* 2 = Forever by default so cache is never unexpectedly lost */
    NSInteger opt = [v integerValue];
    if (opt < 0 || opt > 2) return 2;
    return (NSUInteger)opt;
}

- (void)setKeepMediaOption:(NSUInteger)option {
    [[NSUserDefaults standardUserDefaults] setInteger:(NSInteger)option forKey:@"mg.keep_media_opt"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self enforceKeepMediaPolicyIfNeeded];
}

- (void)enforceKeepMediaPolicyIfNeeded {
    NSUInteger opt = [self keepMediaOption];
    if (opt >= 2) return;
    NSTimeInterval maxAge = (opt == 0) ? (7.0 * 86400.0) : (30.0 * 86400.0);
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-maxAge];
    NSArray *dirs = [NSArray arrayWithObjects:_photosDir, _videosCacheDir, _audioCacheDir, _stickersCacheDir, _filesCacheDir, _thumbsDir, nil];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *dir in dirs) {
            NSArray *items = [fm contentsOfDirectoryAtPath:dir error:NULL];
            for (NSString *name in items) {
                NSString *full = [dir stringByAppendingPathComponent:name];
                NSDictionary *attrs = [fm attributesOfItemAtPath:full error:NULL];
                NSDate *mod = [attrs objectForKey:NSFileModificationDate];
                if (mod && [mod compare:cutoff] == NSOrderedAscending) {
                    [fm removeItemAtPath:full error:NULL];
                }
            }
        }
    });
}

- (void)onAppDidEnterBg {
    _appBackgrounded = YES;
    if (![self isAuthorized]) return;
    __block UIBackgroundTaskIdentifier bgTask = UIBackgroundTaskInvalid;
    bgTask = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{
        if (bgTask != UIBackgroundTaskInvalid) {
            [[UIApplication sharedApplication] endBackgroundTask:bgTask];
            bgTask = UIBackgroundTaskInvalid;
        }
    }];
    dispatch_async(_queue, ^{
        if (_client && mg_client_is_authorized(_client)) {
            mg_client_update_status(_client, 1);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            _lastOnlinePingAt = 0.0;
            if (bgTask != UIBackgroundTaskInvalid) {
                [[UIApplication sharedApplication] endBackgroundTask:bgTask];
                bgTask = UIBackgroundTaskInvalid;
            }
        });
    });
}

- (void)startLivePolling {
    if (_pollTimer) return;
    _pollTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    if (!_pollTimer) return;
    dispatch_source_set_timer(_pollTimer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                              (uint64_t)(0.25 * NSEC_PER_SEC),
                              (uint64_t)(0.05 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(_pollTimer, ^{
        if (_appBackgrounded) return;
        CFAbsoluteTime nowAt = CFAbsoluteTimeGetCurrent();
        mg_gate_state gst = mg_version_gate_state();
        if (gst == MG_GATE_PENDING || mg_version_gate_is_offline()) {
            if (!_versionCheckInFlight && (nowAt - _lastVersionCheckAt) >= 12.0) {
                [self checkAppVersionWithCompletion:nil];
            }
            return;
        }
        if (!mg_version_gate_is_mtproto_allowed()) {
            return;
        }
        if (_pollInFlight || ![self isAuthorized]) return;
        if (nowAt < _pollBackoffUntilAt) return;
        if (nowAt - _lastOnlinePingAt >= 210.0) {
            _lastOnlinePingAt = nowAt;
            [self sendOnlineStatusOffline:NO];
        }
        _pollInFlight = YES;
        dispatch_async(_queue, ^{
            mg_update_events ev;
            memset(&ev, 0, sizeof(ev));
            mg_status pst = MG_OK;
            if (_client && mg_client_is_authorized(_client)) {
                pst = mg_client_poll_updates(_client, 0, &ev);
                if (pst == MG_OK && (ev.dialogs_dirty || ev.changed_peer_count > 0 || ev.typing_kind != 0)) {
                    [self handleUpdateEvents:&ev];
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                _pollInFlight = NO;
                if (pst == MG_OK) {
                    _pollErrorStreak = 0;
                    _pollBackoffUntilAt = 0.0;
                } else {
                    if (_pollErrorStreak < 5) _pollErrorStreak++;
                    NSTimeInterval delay = MIN(15.0, (NSTimeInterval)(1 << _pollErrorStreak));
                    _pollBackoffUntilAt = CFAbsoluteTimeGetCurrent() + delay;
                }
            });
        });
    });
    dispatch_resume(_pollTimer);
}

- (void)handleUpdateEvents:(const mg_update_events *)ev {
    if (!ev) return;
    mg_update_events copy = *ev;
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL dialogsChanged = (copy.dialogs_dirty || copy.changed_peer_count > 0);
        if (copy.changed_peer_count > 0) {
            for (size_t i = 0; i < copy.changed_peer_count; ++i) {
                NSNumber *key = [NSNumber numberWithLongLong:copy.changed_peers[i]];
                [_messagesMemCache removeObjectForKey:key];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                    object:key];
            }
        } else if (copy.dialogs_dirty) {
            [_messagesMemCache removeAllObjects];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                object:nil];
        }
        if (dialogsChanged) {
            [self reloadDialogsMemCacheAsync];
        }
        if (copy.typing_peer_id != 0 && copy.typing_kind != 0) {
            NSDictionary *info = [NSDictionary dictionaryWithObject:[NSNumber numberWithUnsignedChar:copy.typing_kind] forKey:@"kind"];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionTypingNotification
                                                                object:[NSNumber numberWithLongLong:copy.typing_peer_id]
                                                              userInfo:info];
        }
    });
}

- (void)syncUpdatesNow {
    if (![self isAuthorized] || !mg_version_gate_is_mtproto_allowed()) return;
    dispatch_async(_queue, ^{
        if (!mg_version_gate_is_mtproto_allowed()) return;
        mg_update_events ev;
        memset(&ev, 0, sizeof(ev));
        if (_client && mg_client_is_authorized(_client)) {
            static BOOL sDidSyncThemes = NO;
            if (!sDidSyncThemes) {
                sDidSyncThemes = YES;
                [self syncChatThemes];
            }
            if (mg_client_sync_updates(_client, &ev) == MG_OK &&
                (ev.dialogs_dirty || ev.changed_peer_count > 0 || ev.typing_kind != 0)) {
                [self handleUpdateEvents:&ev];
            }
        }
    });
}

- (BOOL)hasEmbeddedCredentials {
    return mg_credentials_has_embedded() ? YES : NO;
}

- (void)rebuildClientLocked {
    if (_client) {
        mg_client_free(_client);
        _client = NULL;
    }
    NSString *sysVer = [NSString stringWithFormat:@"iOS %@", [[UIDevice currentDevice] systemVersion]];
    NSString *devModel = [[UIDevice currentDevice] model];
    NSString *lang = [MGPlatform preferredLanguageCode];
    int32_t aid = 0;
    char hashBuf[64];
    char verBuf[32];
    memset(hashBuf, 0, sizeof(hashBuf));
    memset(verBuf, 0, sizeof(verBuf));
    mg_credentials_read(&aid, hashBuf, sizeof(hashBuf));
    mg_version_gate_get_local_version(verBuf, sizeof(verBuf));
    _client = mg_client_new(_store,
                            aid,
                            hashBuf,
                            verBuf[0] ? verBuf : "1.0.0",
                            [devModel UTF8String],
                            [sysVer UTF8String],
                            [lang UTF8String]);
    mg_secure_zero(hashBuf, sizeof(hashBuf));
    aid = 0;
}

- (BOOL)isAuthorized {
    return _client && mg_client_is_authorized(_client);
}

- (int64_t)selfUserId {
    const mg_session_blob *sb = _client ? mg_client_session(_client) : NULL;
    return sb ? sb->self_user_id : 0;
}

- (NSString *)selfDisplayName {
    const mg_session_blob *sb = _client ? mg_client_session(_client) : NULL;
    if (!sb) return @"MuraGram";
    NSString *fn = [NSString stringWithUTF8String:sb->self_first_name];
    NSString *ln = [NSString stringWithUTF8String:sb->self_last_name];
    if (fn.length && ln.length) return [NSString stringWithFormat:@"%@ %@", fn, ln];
    if (fn.length) return fn;
    return @"MuraGram";
}

- (NSString *)selfUsername {
    const mg_session_blob *sb = _client ? mg_client_session(_client) : NULL;
    return (sb && sb->self_username[0]) ? [NSString stringWithUTF8String:sb->self_username] : @"";
}

- (NSString *)selfPhone {
    const mg_session_blob *sb = _client ? mg_client_session(_client) : NULL;
    return (sb && sb->self_phone[0]) ? [NSString stringWithUTF8String:sb->self_phone] : @"";
}

- (void)logout {
    dispatch_sync(_queue, ^{
        if (_client) mg_client_logout(_client);
        if (_store) mg_store_clear_cache(_store);
        [self rebuildClientLocked];
    });
    _dialogsCacheEpoch++;
    [_dialogsMemCache release];
    _dialogsMemCache = nil;
    [_dialogsMemCacheByPeer release];
    _dialogsMemCacheByPeer = nil;
    [_messagesMemCache removeAllObjects];
    [_contactsMemCache release];
    _contactsMemCache = nil;
    [_authMemCache release];
    _authMemCache = nil;
    _lastAuthsLoadAt = 0.0;
    [_savedMusicDocIds removeAllObjects];
    [_photoImageCache removeAllObjects];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionAuthDidChangeNotification object:nil];
}

#pragma mark - Version Gate & Update Downloader

static BOOL MGIsTLSError(NSError *error) {
    if (!error) return NO;
    if (![error.domain isEqualToString:NSURLErrorDomain]) return NO;
    NSInteger c = error.code;
    return (c == NSURLErrorSecureConnectionFailed ||
            c == NSURLErrorServerCertificateHasBadDate ||
            c == NSURLErrorServerCertificateUntrusted ||
            c == NSURLErrorServerCertificateHasUnknownRoot ||
            c == NSURLErrorServerCertificateNotYetValid ||
            c == NSURLErrorClientCertificateRejected ||
            c == NSURLErrorClientCertificateRequired ||
            c == NSURLErrorCannotLoadFromNetwork ||
            c == -1200 || c == -1201 || c == -1202 || c == -1203 || c == -1204);
}

/* Resolve NSURLConnection / NSMutableURLRequest / NSHTTPURLResponse dynamically at runtime
   because iPhoneOS 9.3 SDK binds them to CFNetwork.framework while iOS 5-6 define them in
   Foundation.framework (causing immediate dyld crash on iOS 6 launch). */
static Class MGHTTPURLResponseClass(void) { return NSClassFromString(@"NSHTTPURLResponse"); }
static Class MGMutableURLRequestClass(void) { return NSClassFromString(@"NSMutableURLRequest"); }
static Class MGURLConnectionClass(void) { return NSClassFromString(@"NSURLConnection"); }

static NSURLRequest *MGBuildGateRequest(const char *rawUrl, NSTimeInterval timeout) {
    if (!rawUrl || !rawUrl[0]) return nil;
    NSString *base = [NSString stringWithUTF8String:rawUrl];
    long long nonce = (long long)[[NSDate date] timeIntervalSince1970];
    NSString *sep = ([base rangeOfString:@"?"].location == NSNotFound) ? @"?" : @"&";
    NSString *full = [NSString stringWithFormat:@"%@%@t=%lld", base, sep, nonce];
    NSURL *url = [NSURL URLWithString:full];
    Class reqCls = MGMutableURLRequestClass();
    if (!url || !reqCls) return nil;
    typedef id (*ReqFn)(id, SEL, NSURL *, NSUInteger, NSTimeInterval);
    SEL sel = NSSelectorFromString(@"requestWithURL:cachePolicy:timeoutInterval:");
    id req = ((ReqFn)objc_msgSend)(reqCls, sel, url, (NSUInteger)NSURLRequestReloadIgnoringLocalAndRemoteCacheData, timeout);
    SEL hdrSel = NSSelectorFromString(@"setValue:forHTTPHeaderField:");
    if (req && [req respondsToSelector:hdrSel]) {
        ((void (*)(id, SEL, NSString *, NSString *))objc_msgSend)(req, hdrSel, @"no-cache", @"Cache-Control");
        ((void (*)(id, SEL, NSString *, NSString *))objc_msgSend)(req, hdrSel, @"no-cache", @"Pragma");
    }
    return req;
}

static NSData *MGSyncHTTPRequest(NSURLRequest *req, NSURLResponse **outResp, NSError **outErr) {
    Class connCls = MGURLConnectionClass();
    SEL sel = NSSelectorFromString(@"sendSynchronousRequest:returningResponse:error:");
    if (!req || !connCls || ![connCls respondsToSelector:sel]) return nil;
    typedef NSData *(*SyncFn)(id, SEL, NSURLRequest *, NSURLResponse **, NSError **);
    return ((SyncFn)objc_msgSend)(connCls, sel, req, outResp, outErr);
}

- (MGVersionGateState)versionGateState {
    return (MGVersionGateState)mg_version_gate_state();
}

- (NSString *)gateServerVersion {
    char buf[32] = {0};
    mg_version_gate_server_version(buf, sizeof(buf));
    return [NSString stringWithUTF8String:buf];
}

- (NSString *)localAppVersion {
    char buf[32] = {0};
    mg_version_gate_get_local_version(buf, sizeof(buf));
    return [NSString stringWithUTF8String:buf];
}

- (BOOL)isOfflineReadOnly {
    return (mg_version_gate_is_offline() != 0);
}

- (BOOL)isVersionGateBypassed {
    return (mg_version_gate_state() == MG_GATE_BYPASSED);
}

static NSString *MGSessionLocOr(NSString *key, NSString *fallback) {
    NSString *v = MGLoc(key);
    return (v.length && ![v isEqualToString:key]) ? v : fallback;
}

- (NSString *)connectionStatusText {
    mg_gate_state st = mg_version_gate_state();
    if (mg_version_gate_is_offline()) {
        return MGSessionLocOr(@"Gate.StatusOffline", @"Offline (Read-Only)");
    }
    if (st == MG_GATE_PENDING) {
        return MGSessionLocOr(@"Gate.StatusChecking", @"Checking version...");
    }
    if (st == MG_GATE_MAINTENANCE) {
        return MGSessionLocOr(@"Gate.StatusMaintenance", @"Temporarily disabled");
    }
    if (st == MG_GATE_UPDATE_REQUIRED) {
        return MGSessionLocOr(@"Gate.StatusUpdateRequired", @"Update required");
    }
    if (st == MG_GATE_BYPASSED) {
        return MGSessionLocOr(@"Gate.StatusBypassed", @"Outdated version");
    }
    return nil;
}

- (void)postVersionGateChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionVersionGateDidChangeNotification object:nil];
    });
}

- (void)checkAppVersionWithCompletion:(void (^)(MGVersionGateState state, NSString *serverVersion, BOOL offline))completion {
    void (^cb)(MGVersionGateState, NSString *, BOOL) = [[completion copy] autorelease];
    if (_versionCheckInFlight) {
        if (cb) {
            cb([self versionGateState], [self gateServerVersion], [self isOfflineReadOnly]);
        }
        return;
    }
    _versionCheckInFlight = YES;
    _lastVersionCheckAt = CFAbsoluteTimeGetCurrent();

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        char urlBuf[256] = {0};
        NSData *respData = nil;
        NSURLResponse *urlResp = nil;
        NSError *netErr = nil;

        mg_version_gate_get_check_url(0, urlBuf, sizeof(urlBuf));
        NSURLRequest *req = MGBuildGateRequest(urlBuf, 8.0);
        mg_secure_zero(urlBuf, sizeof(urlBuf));
        if (req) {
            respData = MGSyncHTTPRequest(req, &urlResp, &netErr);
        }

        /* On legacy iOS 5-8, Let's Encrypt ECDSA TLS 1.2 fails SecureTransport;
           fall back to plain HTTP ONLY for TLS/SSL errors. */
        if ((!respData || netErr) && MGIsTLSError(netErr)) {
            char httpBuf[256] = {0};
            mg_version_gate_get_check_url(1, httpBuf, sizeof(httpBuf));
            NSURLRequest *hreq = MGBuildGateRequest(httpBuf, 8.0);
            mg_secure_zero(httpBuf, sizeof(httpBuf));
            if (hreq) {
                urlResp = nil;
                netErr = nil;
                respData = MGSyncHTTPRequest(hreq, &urlResp, &netErr);
            }
        }

        NSInteger httpStatus = 200;
        Class httpRespCls = MGHTTPURLResponseClass();
        if (httpRespCls && [urlResp isKindOfClass:httpRespCls]) {
            httpStatus = [(id)urlResp statusCode];
        }

        NSData *respCopy = [respData retain];
        NSError *errCopy = [netErr retain];
        dispatch_async(_queue, ^{
            mg_gate_state prevState = mg_version_gate_state();
            BOOL prevOffline = (mg_version_gate_is_offline() != 0);
            mg_gate_state newState = prevState;
            BOOL isOffline = NO;
            char sverBuf[32] = {0};

            if (respCopy && !errCopy && httpStatus >= 200 && httpStatus < 300) {
                NSString *bundleVer = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
                mg_status ast = mg_version_gate_apply_response(_store,
                                                               (const char *)respCopy.bytes,
                                                               respCopy.length,
                                                               bundleVer ? [bundleVer UTF8String] : NULL,
                                                               &newState,
                                                               sverBuf,
                                                               sizeof(sverBuf));
                if (ast != MG_OK) {
                    /* Captive portal / HTML / invalid signature -> treat as offline read-only */
                    isOffline = YES;
                    mg_version_gate_set_offline(1);
                    newState = mg_version_gate_state();
                    mg_version_gate_server_version(sverBuf, sizeof(sverBuf));
                }
            } else {
                isOffline = YES;
                mg_version_gate_set_offline(1);
                newState = mg_version_gate_state();
                mg_version_gate_server_version(sverBuf, sizeof(sverBuf));
            }
            [respCopy release];
            [errCopy release];

            if (!mg_version_gate_is_mtproto_allowed() && _client) {
                mg_client_disconnect_all(_client);
            }

            NSString *sverStr = [NSString stringWithUTF8String:sverBuf];
            dispatch_async(dispatch_get_main_queue(), ^{
                _versionCheckInFlight = NO;
                BOOL becameAllowed = (prevState != MG_GATE_ALLOWED && prevState != MG_GATE_BYPASSED &&
                                      (newState == MG_GATE_ALLOWED || newState == MG_GATE_BYPASSED));
                if (prevState != newState || prevOffline != isOffline) {
                    [self postVersionGateChanged];
                }
                if (becameAllowed && [self isAuthorized]) {
                    [self sendOnlineStatusOffline:NO];
                    [self syncUpdatesNow];
                    [self syncDialogsWithCompletion:nil];
                }
                if (cb) {
                    cb((MGVersionGateState)newState, sverStr, isOffline);
                }
            });
        });
    });
}

- (void)skipVersionGateForCurrentLaunch {
    if (mg_version_gate_activate_bypass()) {
        [self postVersionGateChanged];
        if ([self isAuthorized]) {
            [self sendOnlineStatusOffline:NO];
            [self syncUpdatesNow];
            [self syncDialogsWithCompletion:nil];
        }
    }
}

- (void)destroyAllLocalDataWithCompletion:(void (^)(void))completion {
    void (^cb)(void) = [[completion copy] autorelease];
    [self cancelUpdateDownload];

    dispatch_async(_queue, ^{
        if (_client) {
            mg_client_disconnect_all(_client);
            mg_client_logout(_client);
        }
        if (_store) {
            mg_version_gate_clear_persisted(_store);
            mg_store_clear_session(_store);
            mg_store_clear_cache(_store);
            mg_store_close(_store);
            _store = NULL;
        }
        if (_client) {
            mg_client_free(_client);
            _client = NULL;
        }

        /* Remove Keychain device master key */
        NSDictionary *delQuery = [NSDictionary dictionaryWithObjectsAndKeys:
                                  (id)kSecClassGenericPassword, (id)kSecClass,
                                  kMGKeychainService, (id)kSecAttrService,
                                  kMGKeychainAccount, (id)kSecAttrAccount,
                                  nil];
        SecItemDelete((CFDictionaryRef)delQuery);

        /* Wipe SQLite DB, session file, media caches, documents, legacy caches */
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *appSup = [MGPlatform appSupportDirectory];
        NSString *docs = [MGPlatform documentsDirectory];
        NSString *caches = [MGPlatform cachesDirectory];
        NSArray *paths = [NSArray arrayWithObjects:
                          [appSup stringByAppendingPathComponent:@"muragram.db"],
                          [appSup stringByAppendingPathComponent:@"muragram.db-wal"],
                          [appSup stringByAppendingPathComponent:@"muragram.db-shm"],
                          [appSup stringByAppendingPathComponent:@"session.bin"],
                          [appSup stringByAppendingPathComponent:@"device.key"],
                          [appSup stringByAppendingPathComponent:@"MediaCache"],
                          [docs stringByAppendingPathComponent:@"Files"],
                          [docs stringByAppendingPathComponent:@"Updates"],
                          [caches stringByAppendingPathComponent:@"documents"],
                          nil];
        for (NSString *p in paths) {
            [fm removeItemAtPath:p error:NULL];
        }

        /* Clear NSUserDefaults */
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        if (bid.length) {
            [[NSUserDefaults standardUserDefaults] removePersistentDomainForName:bid];
            [[NSUserDefaults standardUserDefaults] synchronize];
        }

        /* Re-create clean directories, fresh device key & empty store */
        [fm createDirectoryAtPath:_avatarsDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_photosDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_thumbsDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_videosCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_reactionsCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_customEmojiCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_audioCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_stickersCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_panelCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_filesCacheDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_docsDir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:_legacyDocsDir withIntermediateDirectories:YES attributes:nil error:NULL];

        NSString *dbPath = [appSup stringByAppendingPathComponent:@"muragram.db"];
        NSString *sessPath = [appSup stringByAppendingPathComponent:@"session.bin"];
        uint8_t dkey[32];
        [self loadOrCreateDeviceKey:dkey];
        _store = mg_store_open(dbPath.fileSystemRepresentation, sessPath.fileSystemRepresentation, dkey);
        mg_secure_zero(dkey, sizeof(dkey));
        MGExcludePathFromBackup(dbPath);
        MGExcludePathFromBackup(sessPath);
        [self rebuildClientLocked];

        dispatch_async(dispatch_get_main_queue(), ^{
            _dialogsCacheEpoch++;
            [_dialogsMemCache release];
            _dialogsMemCache = [[NSArray alloc] init];
            [_dialogsMemCacheByPeer release];
            _dialogsMemCacheByPeer = [[NSMutableDictionary alloc] init];
            [_messagesMemCache removeAllObjects];
            [_contactsMemCache release];
            _contactsMemCache = nil;
            [_authMemCache release];
            _authMemCache = nil;
            [_callLogMemCache release];
            _callLogMemCache = nil;
            [_savedMusicDocIds removeAllObjects];
            [_photoImageCache removeAllObjects];
            [_fullPhotoMemCache removeAllObjects];
            [_avatarImageCache removeAllObjects];
            [_stickerTgsMemCache removeAllObjects];
            [_reactionTgsMemCache removeAllObjects];
            [_customEmojiImageCache removeAllObjects];
            [_photoPathCache removeAllObjects];
            [_thumbPathCache removeAllObjects];
            [_docPathCache removeAllObjects];
            [_missingDiskPaths removeAllObjects];
            MGEmojiClearCache();
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionAuthDidChangeNotification object:nil];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionDialogsDidChangeNotification object:nil];
            if (cb) cb();
        });
    });
}

- (NSString *)updatesDirectoryPath {
    NSString *dir = [[MGPlatform documentsDirectory] stringByAppendingPathComponent:@"Updates"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return dir;
}

- (NSString *)downloadedUpdatePath {
    NSString *p = [[self updatesDirectoryPath] stringByAppendingPathComponent:@"MuraGram-update.ipa"];
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:p error:NULL];
    unsigned long long sz = [attrs fileSize];
    if (sz > 64 * 1024) return p;
    return nil;
}

- (void)cancelUpdateDownload {
    if (_updateConn) {
        [_updateConn cancel];
        [_updateConn release];
        _updateConn = nil;
    }
    if (_updateFileHandle) {
        [_updateFileHandle closeFile];
        [_updateFileHandle release];
        _updateFileHandle = nil;
    }
    if (_updatePartPath.length) {
        [[NSFileManager defaultManager] removeItemAtPath:_updatePartPath error:NULL];
    }
    [_updatePartPath release];
    _updatePartPath = nil;
    [_updateFinalPath release];
    _updateFinalPath = nil;
    [_updateProgressBlock release];
    _updateProgressBlock = nil;
    [_updateCompletionBlock release];
    _updateCompletionBlock = nil;
}

- (void)startUpdateDownloadUsingHttpFallback:(BOOL)useHttp {
    char urlBuf[256] = {0};
    mg_version_gate_get_update_url(useHttp ? 1 : 0, urlBuf, sizeof(urlBuf));
    NSURLRequest *req = MGBuildGateRequest(urlBuf, 30.0);
    mg_secure_zero(urlBuf, sizeof(urlBuf));
    if (!req) {
        [self finishUpdateDownloadWithPath:nil error:@"Invalid update URL"];
        return;
    }
    _updateUsedHttpFallback = useHttp;
    _updateExpectedBytes = 0;
    _updateReceivedBytes = 0;
    if (_updateFileHandle) {
        [_updateFileHandle closeFile];
        [_updateFileHandle release];
        _updateFileHandle = nil;
    }
    if (_updatePartPath.length) {
        [[NSFileManager defaultManager] removeItemAtPath:_updatePartPath error:NULL];
    }
    Class connCls = MGURLConnectionClass();
    if (!connCls) {
        [self finishUpdateDownloadWithPath:nil error:@"Networking unavailable"];
        return;
    }
    typedef id (*InitConnFn)(id, SEL, NSURLRequest *, id, BOOL);
    SEL initSel = NSSelectorFromString(@"initWithRequest:delegate:startImmediately:");
    _updateConn = ((InitConnFn)objc_msgSend)([connCls alloc], initSel, req, self, NO);
    SEL schedSel = NSSelectorFromString(@"scheduleInRunLoop:forMode:");
    if ([_updateConn respondsToSelector:schedSel]) {
        ((void (*)(id, SEL, NSRunLoop *, NSString *))objc_msgSend)(_updateConn, schedSel, [NSRunLoop mainRunLoop], NSRunLoopCommonModes);
    }
    [_updateConn start];
}

- (void)downloadUpdateIPAWithProgress:(void (^)(float progress, int64_t received, int64_t total))progress
                           completion:(void (^)(NSString *filePath, NSString *error))completion {
    [self cancelUpdateDownload];
    NSString *dir = [self updatesDirectoryPath];
    _updateFinalPath = [[dir stringByAppendingPathComponent:@"MuraGram-update.ipa"] retain];
    _updatePartPath = [[dir stringByAppendingPathComponent:@"MuraGram-update.ipa.part"] retain];
    _updateProgressBlock = [progress copy];
    _updateCompletionBlock = [completion copy];
    [self startUpdateDownloadUsingHttpFallback:NO];
}

- (void)finishUpdateDownloadWithPath:(NSString *)path error:(NSString *)error {
    void (^cb)(NSString *, NSString *) = [_updateCompletionBlock retain];
    if (_updateConn) {
        [_updateConn release];
        _updateConn = nil;
    }
    if (_updateFileHandle) {
        [_updateFileHandle closeFile];
        [_updateFileHandle release];
        _updateFileHandle = nil;
    }
    if (error && _updatePartPath.length) {
        [[NSFileManager defaultManager] removeItemAtPath:_updatePartPath error:NULL];
    }
    [_updatePartPath release];
    _updatePartPath = nil;
    [_updateFinalPath release];
    _updateFinalPath = nil;
    [_updateProgressBlock release];
    _updateProgressBlock = nil;
    [_updateCompletionBlock release];
    _updateCompletionBlock = nil;
    if (cb) {
        cb(path, error);
        [cb release];
    }
}

- (void)connection:(id)connection didReceiveResponse:(NSURLResponse *)response {
    if (connection != _updateConn) return;
    Class httpRespCls = MGHTTPURLResponseClass();
    if (httpRespCls && [response isKindOfClass:httpRespCls]) {
        NSInteger code = [(id)response statusCode];
        if (code < 200 || code >= 300) {
            [connection cancel];
            [self finishUpdateDownloadWithPath:nil error:[NSString stringWithFormat:@"HTTP %ld", (long)code]];
            return;
        }
    }
    _updateExpectedBytes = [response expectedContentLength];
    _updateReceivedBytes = 0;
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:_updatePartPath error:NULL];
    [fm createFileAtPath:_updatePartPath contents:nil attributes:nil];
    _updateFileHandle = [[NSFileHandle fileHandleForWritingAtPath:_updatePartPath] retain];
    if (!_updateFileHandle) {
        [connection cancel];
        [self finishUpdateDownloadWithPath:nil error:@"Cannot create update file"];
    }
}

- (void)connection:(id)connection didReceiveData:(NSData *)data {
    if (connection != _updateConn || !data.length) return;
    if (_updateFileHandle) {
        @try {
            [_updateFileHandle writeData:data];
        } @catch (NSException *ex) {
            (void)ex;
            [connection cancel];
            [self finishUpdateDownloadWithPath:nil error:@"Disk write error"];
            return;
        }
    }
    _updateReceivedBytes += (int64_t)data.length;
    if (_updateProgressBlock) {
        float prog = (_updateExpectedBytes > 0) ? (float)((double)_updateReceivedBytes / (double)_updateExpectedBytes) : 0.0f;
        if (prog > 1.0f) prog = 1.0f;
        _updateProgressBlock(prog, _updateReceivedBytes, _updateExpectedBytes);
    }
}

- (void)connection:(id)connection didFailWithError:(NSError *)error {
    if (connection != _updateConn) return;
    if (!_updateUsedHttpFallback && MGIsTLSError(error)) {
        [_updateConn release];
        _updateConn = nil;
        [self startUpdateDownloadUsingHttpFallback:YES];
        return;
    }
    [self finishUpdateDownloadWithPath:nil error:(error.localizedDescription.length ? error.localizedDescription : @"Download failed")];
}

- (void)connectionDidFinishLoading:(id)connection {
    if (connection != _updateConn) return;
    if (_updateFileHandle) {
        [_updateFileHandle closeFile];
        [_updateFileHandle release];
        _updateFileHandle = nil;
    }
    /* Sanity-check IPA is a ZIP archive ("PK\x03\x04") and non-trivial in size. */
    NSFileHandle *rh = [NSFileHandle fileHandleForReadingAtPath:_updatePartPath];
    NSData *magic = [rh readDataOfLength:4];
    [rh closeFile];
    const uint8_t *mb = (const uint8_t *)magic.bytes;
    BOOL isZip = (magic.length == 4 && mb[0] == 'P' && mb[1] == 'K' && mb[2] == 0x03 && mb[3] == 0x04);
    if (!isZip || _updateReceivedBytes < 64 * 1024) {
        [self finishUpdateDownloadWithPath:nil error:@"Downloaded file is not a valid IPA"];
        return;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:_updateFinalPath error:NULL];
    NSError *mvErr = nil;
    if (![fm moveItemAtPath:_updatePartPath toPath:_updateFinalPath error:&mvErr]) {
        [self finishUpdateDownloadWithPath:nil error:(mvErr.localizedDescription.length ? mvErr.localizedDescription : @"Failed to save update")];
        return;
    }
    NSString *donePath = [[_updateFinalPath copy] autorelease];
    [self finishUpdateDownloadWithPath:donePath error:nil];
}

- (NSURL *)githubReleasesURL {
    return [NSURL URLWithString:@"https://github.com/murordev/MuraGram-Mobile-iOS/releases"];
}

- (BOOL)openDownloadedUpdateInInstallerError:(NSString **)outError {
    NSString *path = [self downloadedUpdatePath];
    if (!path.length) {
        if (outError) *outError = @"Update file not found";
        return NO;
    }
    UIApplication *app = [UIApplication sharedApplication];

    NSURL *fileUrl = [NSURL fileURLWithPath:path];
    NSString *encodedFile = [(NSString *)CFURLCreateStringByAddingPercentEscapes(NULL,
                                                                                  (CFStringRef)fileUrl.absoluteString,
                                                                                  NULL,
                                                                                  (CFStringRef)@"!*'();:@&=+$,/?%#[]",
                                                                                  kCFStringEncodingUTF8) autorelease];
    NSString *encodedPath = [path stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];

    /* 1. TrollStore direct install with local file URL. */
    if (encodedFile.length) {
        NSURL *tsUrl = [NSURL URLWithString:[NSString stringWithFormat:@"apple-magnifier://install?url=%@", encodedFile]];
        if (tsUrl && [app canOpenURL:tsUrl]) {
            [app openURL:tsUrl];
            return YES;
        }
    }

    /* 2. Jailbreak / local file managers: Filza, iFile (iOS 5-9), Santander. */
    if (encodedPath.length) {
        NSArray *fmSchemes = [NSArray arrayWithObjects:
                              [NSString stringWithFormat:@"filza://view%@", encodedPath],
                              [NSString stringWithFormat:@"ifile://file://%@", encodedPath],
                              [NSString stringWithFormat:@"santander://%@", encodedPath],
                              nil];
        for (NSString *raw in fmSchemes) {
            NSURL *u = [NSURL URLWithString:raw];
            if (u && [app canOpenURL:u]) {
                [app openURL:u];
                return YES;
            }
        }
    }

    /* 3. Sideload installers with direct remote IPA URL: AltStore, SideStore, Feather, Scarlet. */
    char urlBuf[256] = {0};
    mg_version_gate_get_update_url(0, urlBuf, sizeof(urlBuf));
    NSString *remoteStr = urlBuf[0] ? [NSString stringWithUTF8String:urlBuf] : @"https://murordev.alwaysdata.net/update.ipa";
    mg_secure_zero(urlBuf, sizeof(urlBuf));
    NSString *encodedRemote = [(NSString *)CFURLCreateStringByAddingPercentEscapes(NULL,
                                                                                    (CFStringRef)remoteStr,
                                                                                    NULL,
                                                                                    (CFStringRef)@"!*'();:@&=+$,/?%#[]",
                                                                                    kCFStringEncodingUTF8) autorelease];
    if (encodedRemote.length) {
        NSArray *instSchemes = [NSArray arrayWithObjects:
                                [NSString stringWithFormat:@"altstore://install?url=%@", encodedRemote],
                                [NSString stringWithFormat:@"sidestore://install?url=%@", encodedRemote],
                                [NSString stringWithFormat:@"feather://install/%@", encodedRemote],
                                [NSString stringWithFormat:@"scarlet://install=%@", encodedRemote],
                                nil];
        for (NSString *raw in instSchemes) {
            NSURL *u = [NSURL URLWithString:raw];
            if (u && [app canOpenURL:u]) {
                [app openURL:u];
                return YES;
            }
        }
    }

    /* No supported installer / file manager found -> let UI direct user to GitHub Releases. */
    if (outError) *outError = nil;
    return NO;
}

- (void)completeRealAuthLocked {
    if (_store) mg_store_clear_cache(_store);
    mg_client_refresh_self(_client, NULL, 0);
    mg_update_events ev;
    mg_client_sync_updates(_client, &ev);
    dispatch_async(dispatch_get_main_queue(), ^{
        _dialogsCacheEpoch++;
        [_dialogsMemCache release];
        _dialogsMemCache = [[NSArray alloc] init];
        [_dialogsMemCacheByPeer release];
        _dialogsMemCacheByPeer = [[NSMutableDictionary alloc] init];
        [_messagesMemCache removeAllObjects];
        [_contactsMemCache release];
        _contactsMemCache = nil;
        [_authMemCache release];
        _authMemCache = nil;
        [_savedMusicDocIds removeAllObjects];
        [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionAuthDidChangeNotification object:nil];
        [self syncDialogsWithCompletion:nil];
        [self syncContactsWithCompletion:nil];
    });
}

- (int32_t)lastSentCodeLength {
    return _lastSentCodeLength;
}

- (void)sendCodeToPhone:(NSString *)phone completion:(void (^)(NSString *phoneCodeHash, NSString *error))completion {
    NSString *phoneCopy = [[phone copy] autorelease];
    void (^cb)(NSString *, NSString *) = [[completion copy] autorelease];
    dispatch_async(_queue, ^{
        if (!_client || ![self hasEmbeddedCredentials]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb(nil, MGLoc(@"Auth.ApiMissing"));
            });
            return;
        }
        mg_auth_code_info info;
        char err[128] = {0};
        mg_status st = mg_client_send_code(_client, [phoneCopy UTF8String], &info, err, sizeof(err));
        int32_t codeLen = (st == MG_OK) ? info.code_length : 0;
        NSString *hash = (st == MG_OK) ? [NSString stringWithUTF8String:info.phone_code_hash] : nil;
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) _lastSentCodeLength = codeLen;
            if (cb) cb(hash, errStr);
        });
    });
}

- (void)pollQrLoginWithCompletion:(void (^)(NSString *loginUrl, int32_t expires, BOOL loggedIn, BOOL need2FA, NSString *error))completion {
    void (^cb)(NSString *, int32_t, BOOL, BOOL, NSString *) = [[completion copy] autorelease];
    dispatch_async(_queue, ^{
        if (!_client || ![self hasEmbeddedCredentials]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb(nil, 0, NO, NO, MGLoc(@"Auth.ApiMissing"));
            });
            return;
        }
        char url[512] = {0};
        char err[128] = {0};
        int32_t exp = 0;
        int logged = 0, need2fa = 0;
        mg_status st = mg_client_export_login_token(_client, url, sizeof(url), &exp, &logged, &need2fa, err, sizeof(err));
        NSString *urlStr = url[0] ? [NSString stringWithUTF8String:url] : nil;
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        if (logged) {
            [self completeRealAuthLocked];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(urlStr, exp, logged ? YES : NO, need2fa ? YES : NO, errStr);
        });
    });
}

- (void)signInWithPhone:(NSString *)phone hash:(NSString *)hash code:(NSString *)code
             completion:(void (^)(BOOL need2FA, NSString *error))completion {
    NSString *p = [[phone copy] autorelease];
    NSString *h = [[hash copy] autorelease];
    NSString *c = [[code copy] autorelease];
    void (^cb)(BOOL, NSString *) = [[completion copy] autorelease];
    dispatch_async(_queue, ^{
        int need2fa = 0;
        char err[128] = {0};
        mg_status st = mg_client_sign_in(_client, [p UTF8String], [h UTF8String], [c UTF8String], &need2fa, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        if (st == MG_OK) {
            [self completeRealAuthLocked];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(need2fa ? YES : NO, errStr);
        });
    });
}

- (void)checkPassword:(NSString *)password completion:(void (^)(NSString *error))completion {
    NSString *pw = [[password copy] autorelease];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_check_password(_client, [pw UTF8String], err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        if (st == MG_OK) {
            [self completeRealAuthLocked];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (MGDialogItem *)dialogItemFromRecord:(const mg_dialog_record *)r {
    MGDialogItem *it = [[MGDialogItem alloc] init];
    it.peerId = r->peer_id;
    it.peerType = r->peer_type;
    it.accessHash = r->access_hash;
    it.title = [NSString stringWithUTF8String:r->title];
    it.username = [NSString stringWithUTF8String:r->username];
    it.phone = [NSString stringWithUTF8String:r->phone];
    BOOL legacyBroadcast = (r->peer_type == 3 && strncmp(r->status_text, "subs:", 5) == 0);
    BOOL legacyMegagroup = (r->peer_type == 3 && strncmp(r->status_text, "members:", 8) == 0);
    it.isMegagroup = (r->is_megagroup != 0) || legacyMegagroup;
    it.isBroadcast = (r->is_broadcast != 0) || legacyBroadcast;
    it.isMember = (r->is_member != 0) || (r->peer_type != 3);
    it.lastOutgoing = r->last_outgoing != 0;
    it.participantsCount = r->participants_count;
    it.lastSenderName = [NSString stringWithUTF8String:r->last_sender];
    it.avatarPhotoId = r->avatar_photo_id;
    it.avatarDcId = r->avatar_dc_id;
    it.folderId = r->folder_id;
    NSString *rawStatus = [NSString stringWithUTF8String:r->status_text];
    if (r->peer_type == 2 || r->peer_type == 3) {
        if (r->participants_count > 0) {
            it.statusText = [MGSession formatParticipantCount:r->participants_count
                                                    broadcast:it.isBroadcast];
        } else if ([rawStatus hasPrefix:@"subs:"] || [rawStatus hasPrefix:@"members:"]) {
            it.statusText = [MGSession formatStatusCode:rawStatus];
        } else {
            it.statusText = [MGSession formatParticipantCount:0 broadcast:it.isBroadcast];
        }
    } else {
        it.statusText = [MGSession formatStatusCode:rawStatus];
    }
    it.preview = [NSString stringWithUTF8String:r->preview];
    it.date = r->date;
    it.formattedTime = MGFormatTimestamp(r->date);
    it.unreadCount = r->unread_count;
    it.topMsgId = r->top_msg_id;
    it.pinned = r->pinned != 0;
    it.muted = r->muted != 0;
    it.verified = (r->verified != 0) || (r->peer_id == 3768126556LL) || ([[it.username lowercaseString] isEqualToString:@"muragram_tg"]);
    BOOL onl = (r->online != 0);
    if (onl && [rawStatus hasPrefix:@"online:"]) {
        int32_t exp = (int32_t)[[rawStatus substringFromIndex:7] intValue];
        if (exp > 0 && (int64_t)time(NULL) >= (int64_t)exp) onl = NO;
    }
    it.online = onl;
    return [it autorelease];
}

- (void)buildDialogsMemCacheArray:(NSArray **)outArr byPeer:(NSMutableDictionary **)outByPeer {
    if (outArr) *outArr = nil;
    if (outByPeer) *outByPeer = nil;
    if (!_store) {
        if (outArr) *outArr = [[NSArray alloc] init];
        if (outByPeer) *outByPeer = [[NSMutableDictionary alloc] init];
        return;
    }
    mg_dialog_record *recs = (mg_dialog_record *)calloc(1024, sizeof(mg_dialog_record));
    if (!recs) return;
    size_t count = 0;
    mg_store_list_dialogs(_store, recs, 1024, &count);
    NSMutableArray *arr = [[NSMutableArray alloc] initWithCapacity:count];
    NSMutableDictionary *byPeer = [[NSMutableDictionary alloc] initWithCapacity:count];
    for (size_t i = 0; i < count; ++i) {
        MGDialogItem *item = [self dialogItemFromRecord:&recs[i]];
        if (!item) continue;
        [arr addObject:item];
        if (item.peerId != 0) {
            [byPeer setObject:item forKey:[NSNumber numberWithLongLong:item.peerId]];
        }
    }
    free(recs);
    if (outArr) *outArr = arr; else [arr release];
    if (outByPeer) *outByPeer = byPeer; else [byPeer release];
}

- (void)reloadDialogsMemCache {
    _dialogsCacheEpoch++;
    NSArray *arr = nil;
    NSMutableDictionary *byPeer = nil;
    [self buildDialogsMemCacheArray:&arr byPeer:&byPeer];
    if (!arr) return;
    [_dialogsMemCache release];
    _dialogsMemCache = arr;
    [_dialogsMemCacheByPeer release];
    _dialogsMemCacheByPeer = byPeer;
}

/* Rebuilds the dialog list off the main thread and posts MGSessionDialogsDidChangeNotification
   once the fresh snapshot is installed. Coalesces bursts of update events. */
- (void)reloadDialogsMemCacheAsync {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self reloadDialogsMemCacheAsync]; });
        return;
    }
    if (_dialogsReloadScheduled) {
        _dialogsReloadDirty = YES;
        return;
    }
    _dialogsReloadScheduled = YES;
    _dialogsReloadDirty = NO;
    NSUInteger epoch = _dialogsCacheEpoch;
    __block MGSession *blockSelf = self;
    dispatch_async(_dialogCacheQueue, ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSArray *arr = nil;
        NSMutableDictionary *byPeer = nil;
        [blockSelf buildDialogsMemCacheArray:&arr byPeer:&byPeer];
        dispatch_async(dispatch_get_main_queue(), ^{
            _dialogsReloadScheduled = NO;
            BOOL applied = NO;
            if (arr && epoch == _dialogsCacheEpoch) {
                [_dialogsMemCache release];
                _dialogsMemCache = arr;
                [_dialogsMemCacheByPeer release];
                _dialogsMemCacheByPeer = byPeer;
                applied = YES;
            } else {
                [arr release];
                [byPeer release];
            }
            if (_dialogsReloadDirty) {
                _dialogsReloadDirty = NO;
                [self reloadDialogsMemCacheAsync];
            }
            if (applied) {
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionDialogsDidChangeNotification object:nil];
            }
        });
        [pool drain];
    });
}

- (NSArray *)cachedDialogs {
    if (!_dialogsMemCache) [self reloadDialogsMemCache];
    return _dialogsMemCache ? _dialogsMemCache : [NSArray array];
}

- (void)syncDialogsWithCompletion:(void (^)(NSString *error))completion {
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!mg_version_gate_is_mtproto_allowed()) {
        if (cb) cb(nil);
        return;
    }
    CFAbsoluteTime nowAt = CFAbsoluteTimeGetCurrent();
    /* Coalesce rapid/repeated full dialog syncs (prevents FLOOD_WAIT bursts). */
    if (_dialogsSyncInFlight || (completion == nil && _dialogsMemCache.count > 0 && (nowAt - _lastDialogsSyncAt) < 12.0)) {
        if (cb) cb(nil);
        return;
    }
    _dialogsSyncInFlight = YES;
    _lastDialogsSyncAt = nowAt;
    dispatch_async(_queue, ^{
        char err[128] = {0};
        /* Sync archived dialogs FIRST (folder_id = 1), then main list (folder_id = 0)
           and explicitly refresh pinned dialogs so main-list pinned chats are never
           stuck or overwritten with folder_id = 1. */
        mg_client_sync_dialogs_folder(_client, 1, 200, NULL, 0);
        mg_client_sync_pinned_dialogs(_client, 1, NULL, 0);
        mg_status st = mg_client_sync_dialogs(_client, 300, err, sizeof(err));
        if (st == MG_OK) {
            mg_client_sync_pinned_dialogs(_client, 0, NULL, 0);
            mg_update_events ev;
            mg_client_sync_updates(_client, &ev);
        }
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        dispatch_async(dispatch_get_main_queue(), ^{
            _dialogsSyncInFlight = NO;
            if (st == MG_OK) {
                [self reloadDialogsMemCacheAsync];
            }
            if (cb) cb(errStr);
        });
    });
}

- (MGMessageItem *)messageItemFromRecord:(const mg_message_record *)r isSaved:(BOOL)isSaved {
    MGMessageItem *m = [[[MGMessageItem alloc] init] autorelease];
    m.peerId = r->peer_id;
    m.msgId = r->msg_id;
    m.fromId = r->from_id;
    m.senderName = [NSString stringWithUTF8String:r->sender_name];
    m.text = [NSString stringWithUTF8String:r->text];
    m.date = r->date;
    m.formattedTime = MGFormatTimestamp(r->date);
    m.outgoing = isSaved ? YES : (r->outgoing != 0);
    m.readOutbox = isSaved ? YES : (r->read_outbox != 0);
    m.mediaUnread = (r->media_unread != 0);
    m.replyToMsgId = r->reply_to_msg_id;
    NSString *rp = [NSString stringWithUTF8String:r->reply_preview];
    NSRange tab = [rp rangeOfString:@"\t"];
    if (tab.location != NSNotFound) {
        NSString *rawAuth = [rp substringToIndex:tab.location];
        if ([rawAuth isEqualToString:@"\x01SELF"]) {
            m.replyAuthor = MGLoc(@"Common.You");
        } else {
            m.replyAuthor = rawAuth;
        }
        m.replyPreview = [rp substringFromIndex:tab.location + 1];
    } else {
        m.replyAuthor = @"";
        m.replyPreview = rp;
    }
    m.mediaType = r->media_type;
    m.photoId = r->photo_id;
    m.photoAccessHash = r->photo_access_hash;
    m.photoDcId = r->photo_dc_id;
    if (r->photo_file_ref_len > 0) {
        m.photoFileRef = [NSData dataWithBytes:r->photo_file_ref length:r->photo_file_ref_len];
    }
    m.photoThumbType = r->photo_thumb_type[0] ? [NSString stringWithUTF8String:r->photo_thumb_type] : @"x";
    m.photoW = r->photo_w;
    m.photoH = r->photo_h;
    m.docId = r->doc_id;
    m.docAccessHash = r->doc_access_hash;
    m.docDcId = r->doc_dc_id;
    if (r->doc_file_ref_len > 0) {
        m.docFileRef = [NSData dataWithBytes:r->doc_file_ref length:r->doc_file_ref_len];
    }
    m.docSize = r->doc_size;
    m.docMime = r->doc_mime[0] ? [NSString stringWithUTF8String:r->doc_mime] : @"";
    m.docFileName = r->doc_file_name[0] ? [NSString stringWithUTF8String:r->doc_file_name] : @"";
    m.docW = r->doc_w;
    m.docH = r->doc_h;
    m.docDuration = r->doc_duration;
    m.docThumbType = r->doc_thumb_type[0] ? [NSString stringWithUTF8String:r->doc_thumb_type] : @"";
    m.docIsSticker = r->doc_is_sticker != 0;
    m.docIsGif = r->doc_is_gif != 0;
    m.docIsVoice = r->doc_is_voice != 0;
    m.docIsRound = r->doc_is_round != 0;
    m.docStickerAlt = r->doc_sticker_alt[0] ? [NSString stringWithUTF8String:r->doc_sticker_alt] : @"";
    if (r->doc_waveform_len > 0) {
        m.docWaveform = [NSData dataWithBytes:r->doc_waveform length:r->doc_waveform_len];
    }
    if (r->stripped_thumb_len > 0) {
        m.strippedThumb = [NSData dataWithBytes:r->stripped_thumb length:r->stripped_thumb_len];
    }
    m.entities = r->entities[0] ? [NSString stringWithUTF8String:r->entities] : @"";
    m.groupedId = r->grouped_id;
    m.fwdFromId = r->fwd_from_id;
    m.fwdFromType = r->fwd_from_type;
    m.fwdChannelPost = r->fwd_channel_post;
    m.fwdFromName = r->fwd_from_name[0] ? [NSString stringWithUTF8String:r->fwd_from_name] : @"";
    m.replyMarkup = r->reply_markup[0] ? [NSString stringWithUTF8String:r->reply_markup] : @"";
    m.reactions = r->reactions[0] ? [NSString stringWithUTF8String:r->reactions] : @"";
    m.service = r->service[0] ? [NSString stringWithUTF8String:r->service] : @"";
    return m;
}

- (NSArray *)loadMessagesFromStoreForPeer:(int64_t)peerId {
    if (!_store) return [NSArray array];
    mg_message_record *recs = (mg_message_record *)calloc(512, sizeof(mg_message_record));
    if (!recs) return [NSArray array];
    size_t count = 0;
    mg_store_list_messages(_store, peerId, recs, 512, &count);
    int64_t selfUid = [self selfUserId];
    BOOL isSaved = (selfUid != 0 && peerId == selfUid);
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; ++i) {
        MGMessageItem *item = [self messageItemFromRecord:&recs[i] isSaved:isSaved];
        BOOL hasValidMedia = (item.mediaType == 1 && item.photoId != 0) ||
                             (item.mediaType >= 2 && item.mediaType <= 8 && item.docId != 0);
        BOOL hasContent = hasValidMedia || item.text.length > 0 || item.fwdFromName.length > 0 ||
                          item.replyToMsgId > 0 || item.replyPreview.length > 0 || item.service.length > 0;
        if (!hasContent) continue;
        [arr addObject:item];
    }
    free(recs);
    return arr;
}

- (NSArray *)cachedRecentStickers {
    if (!_store) return [NSArray array];
    mg_message_record *recs = (mg_message_record *)calloc(256, sizeof(mg_message_record));
    if (!recs) return [NSArray array];
    size_t count = 0;
    mg_store_list_media_messages(_store, recs, 256, &count);
    NSMutableArray *arr = [NSMutableArray array];
    for (size_t i = 0; i < count && arr.count < 24; ++i) {
        if (recs[i].media_type != 4 && recs[i].media_type != 5) continue;
        if (recs[i].doc_id == 0) continue;
        [arr addObject:[self messageItemFromRecord:&recs[i] isSaved:NO]];
    }
    free(recs);
    return arr;
}

- (NSArray *)stickerPanelItems {
    if (_stickerDocsCache.count) return _stickerDocsCache;
    return [self cachedRecentStickers];
}

- (void)loadStickerDocsIfNeeded {
    if (_loadingStickerDocs || _stickerDocsCache.count > 0 || !_client) return;
    _loadingStickerDocs = YES;
    dispatch_async(_queue, ^{
        mg_message_record *recs = (mg_message_record *)calloc(120, sizeof(mg_message_record));
        size_t count = 0;
        char err[128] = {0};
        NSMutableArray *arr = [NSMutableArray array];
        if (recs) {
            mg_client_load_sticker_docs(_client, recs, 120, &count, err, sizeof(err));
            for (size_t i = 0; i < count; ++i) {
                if (recs[i].doc_id == 0) continue;
                [arr addObject:[self messageItemFromRecord:&recs[i] isSaved:NO]];
            }
            free(recs);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            _loadingStickerDocs = NO;
            if (arr.count > 0) {
                [_stickerDocsCache release];
                _stickerDocsCache = [arr retain];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionDocumentDidDownloadNotification object:nil];
            }
        });
    });
}

- (NSArray *)cachedMessagesForPeer:(int64_t)peerId {
    NSNumber *key = [NSNumber numberWithLongLong:peerId];
    NSArray *mem = [_messagesMemCache objectForKey:key];
    if (mem) return mem;
    NSArray *loaded = [self loadMessagesFromStoreForPeer:peerId];
    if (loaded) [_messagesMemCache setObject:loaded forKey:key];
    return loaded ? loaded : [NSArray array];
}

- (void)syncHistoryForDialog:(MGDialogItem *)dialog completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(nil);
        });
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_sync_history(_client, d.peerId, d.peerType, d.accessHash, 50, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        int64_t pid = d.peerId;
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [self reloadDialogsMemCacheAsync];
                [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)loadOlderMessagesForDialog:(MGDialogItem *)dialog offsetId:(int32_t)offsetId
                        completion:(void (^)(BOOL hasMore, NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(BOOL, NSString *) = [[completion copy] autorelease];
    if (!d) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(NO, @"Missing dialog");
        });
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        int32_t got = 0;
        mg_status st = mg_client_sync_history_offset(_client, d.peerId, d.peerType, d.accessHash, 50, offsetId, &got, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        int64_t pid = d.peerId;
        BOOL hasMore = (st == MG_OK && got >= 50);
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
            }
            if (cb) cb(hasMore, errStr);
        });
    });
}

- (void)loadHistoryAroundMessageId:(int32_t)msgId forDialog:(MGDialogItem *)dialog
                        completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d || msgId <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(@"Missing dialog");
        });
        [d release];
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        int32_t got = 0;
        mg_status st = mg_client_sync_history_around(_client, d.peerId, d.peerType, d.accessHash, msgId, 40, &got, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        int64_t pid = d.peerId;
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)loadPinnedMessagesForDialog:(MGDialogItem *)dialog
                         completion:(void (^)(NSArray *messages, NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSArray *, NSString *) = [[completion copy] autorelease];
    if (!d) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb([NSArray array], nil);
        });
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_message_record *recs = (mg_message_record *)calloc(20, sizeof(mg_message_record));
        size_t cnt = 0;
        mg_status st = MG_E_NOMEM;
        if (recs) {
            st = mg_client_get_pinned_messages(_client, d.peerId, d.peerType, d.accessHash, recs, 20, &cnt, err, sizeof(err));
        }
        int64_t selfUid = [self selfUserId];
        BOOL isSaved = (d.peerId == selfUid && selfUid != 0);
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:cnt];
        if (st == MG_OK && recs) {
            for (size_t i = 0; i < cnt; ++i) {
                MGMessageItem *it = [self messageItemFromRecord:&recs[i] isSaved:isSaved];
                if (it) [items addObject:it];
            }
        }
        if (recs) free(recs);
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(items, errStr);
        });
    });
}

- (void)pinMessageId:(int32_t)msgId inDialog:(MGDialogItem *)dialog unpin:(BOOL)unpin
          completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d || msgId <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(@"Invalid message");
        });
        [d release];
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_update_pinned_message(_client, d.peerId, d.peerType, d.accessHash, msgId, unpin ? 1 : 0, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (MGDialogItem *)peerDialogForId:(int64_t)peerId peerType:(uint8_t)peerType fallbackTitle:(NSString *)title {
    if (peerId == 0) return nil;
    MGDialogItem *existing = [self memDialogForPeer:peerId];
    if (existing) return existing;
    MGDialogItem *d = [[[MGDialogItem alloc] init] autorelease];
    d.peerId = peerId;
    d.peerType = peerType > 0 ? peerType : 1;
    d.title = title.length ? title : [NSString stringWithFormat:@"%lld", (long long)peerId];
    if (_store) {
        mg_dialog_record rec;
        if (mg_store_get_dialog(_store, peerId, &rec) == MG_OK) {
            d.peerType = rec.peer_type;
            d.accessHash = rec.access_hash;
            if (rec.title[0]) d.title = [NSString stringWithUTF8String:rec.title];
            d.username = [NSString stringWithUTF8String:rec.username];
            d.avatarPhotoId = rec.avatar_photo_id;
            d.avatarDcId = rec.avatar_dc_id;
            d.verified = rec.verified != 0;
            d.isMegagroup = rec.is_megagroup != 0;
            d.isBroadcast = rec.is_broadcast != 0;
            return d;
        }
        uint8_t pt = 0;
        int64_t ah = 0, pid = 0;
        int32_t dc = 0;
        if (mg_store_get_peer_photo(_store, peerId, &pt, &ah, &pid, &dc) == MG_OK) {
            if (pt > 0) d.peerType = pt;
            d.accessHash = ah;
            d.avatarPhotoId = pid;
            d.avatarDcId = dc;
            if (d.peerType == 3) d.isBroadcast = YES;
        }
    }
    return d;
}

- (void)loadSharedMediaForDialog:(MGDialogItem *)dialog filterKind:(int)filterKind query:(NSString *)query
                        offsetId:(int32_t)offsetId limit:(int32_t)limit
                      completion:(void (^)(NSArray *messages, int32_t totalCount, NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    NSString *q = [[query copy] autorelease];
    void (^cb)(NSArray *, int32_t, NSString *) = [[completion copy] autorelease];
    if (!d || d.peerId == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb([NSArray array], 0, @"Missing dialog");
        });
        [d release];
        return;
    }
    int32_t lim = limit > 0 ? limit : 60;
    if (lim > 100) lim = 100;
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_message_record *recs = (mg_message_record *)calloc((size_t)lim, sizeof(mg_message_record));
        size_t cnt = 0;
        int32_t total = 0;
        mg_status st = MG_E_NOMEM;
        if (recs) {
            st = mg_client_search_peer_media(_client, d.peerId, d.peerType, d.accessHash,
                                             filterKind, q.length ? [q UTF8String] : "",
                                             offsetId, lim, recs, (size_t)lim, &cnt, &total,
                                             err, sizeof(err));
        }
        int64_t selfUid = [self selfUserId];
        BOOL isSaved = (d.peerId == selfUid && selfUid != 0);
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:cnt];
        if (st == MG_OK && recs) {
            for (size_t i = 0; i < cnt; ++i) {
                MGMessageItem *it = [self messageItemFromRecord:&recs[i] isSaved:isSaved];
                if (it) [items addObject:it];
            }
        }
        if (recs) free(recs);
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(items, total, errStr);
        });
    });
}

- (void)loadFullInfoForDialog:(MGDialogItem *)dialog completion:(void (^)(MGPeerFullInfo *info, NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(MGPeerFullInfo *, NSString *) = [[completion copy] autorelease];
    if (!d) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(nil, @"Missing dialog");
        });
        return;
    }
    dispatch_async(_queue, ^{
        mg_peer_full_info raw;
        char err[128] = {0};
        mg_status st = mg_client_get_full_info(_client, d.peerId, d.peerType, d.accessHash, &raw, err, sizeof(err));
        MGPeerFullInfo *res = nil;
        if (st == MG_OK) {
            res = [[MGPeerFullInfo alloc] init];
            res.peerId = raw.peer_id;
            res.peerType = raw.peer_type;
            res.title = raw.title[0] ? [NSString stringWithUTF8String:raw.title] : d.title;
            res.username = [NSString stringWithUTF8String:raw.username];
            res.phone = [NSString stringWithUTF8String:raw.phone];
            res.bio = [NSString stringWithUTF8String:raw.bio];
            res.statusText = [MGSession formatStatusCode:[NSString stringWithUTF8String:raw.status_text]];
            res.membersCount = raw.members_count;
            res.commonChatsCount = raw.common_chats_count;
            res.onlineCount = raw.online_count;
            res.verified = raw.verified != 0;
            res.online = raw.online != 0;
            res.isBot = raw.is_bot != 0;
            res.isChannel = raw.is_channel != 0;
            res.isMegagroup = raw.is_megagroup != 0;
            res.isBroadcast = raw.is_broadcast != 0;
            res.isMember = raw.is_member != 0;
            res.pinnedMsgId = raw.pinned_msg_id;
            res.dcId = raw.dc_id;
            res.isContact = raw.is_contact != 0;
            res.birthdayDay = raw.birthday_day;
            res.birthdayMonth = raw.birthday_month;
            res.birthdayYear = raw.birthday_year;
            res.stargiftsCount = raw.stargifts_count;
            res.personalChannelId = raw.personal_channel_id;
            res.personalChannelAccessHash = raw.personal_channel_access_hash;
            res.personalChannelMsgId = raw.personal_channel_msg_id;
            res.personalChannelMembers = raw.personal_channel_members;
            res.personalChannelDate = raw.personal_channel_date;
            if (raw.personal_channel_title[0]) res.personalChannelTitle = [NSString stringWithUTF8String:raw.personal_channel_title];
            if (raw.personal_channel_username[0]) res.personalChannelUsername = [NSString stringWithUTF8String:raw.personal_channel_username];
            if (raw.personal_channel_preview[0]) res.personalChannelPreview = [NSString stringWithUTF8String:raw.personal_channel_preview];
            if (raw.has_saved_music && raw.saved_music.doc_id != 0) {
                res.savedMusic = [self messageItemFromRecord:&raw.saved_music isSaved:NO];
            }
        }
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (res) {
                [self reloadDialogsMemCacheAsync];
            }
            if (cb) cb([res autorelease], errStr);
        });
    });
}

- (void)loadSavedStarGiftsForDialog:(MGDialogItem *)dialog offset:(NSString *)offset limit:(int32_t)limit
                         completion:(void (^)(NSArray *gifts, int32_t totalCount, NSString *nextOffset, NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    NSString *offStr = [[offset copy] autorelease];
    void (^cb)(NSArray *, int32_t, NSString *, NSString *) = [[completion copy] autorelease];
    if (!d || d.peerId == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb([NSArray array], 0, @"", @"Missing dialog");
        });
        [d release];
        return;
    }
    int32_t lim = (limit > 0 && limit <= 60) ? limit : 60;
    dispatch_async(_queue, ^{
        char err[128] = {0};
        char nextBuf[128] = {0};
        mg_star_gift_record *recs = (mg_star_gift_record *)calloc((size_t)lim, sizeof(mg_star_gift_record));
        size_t cnt = 0;
        int32_t total = 0;
        mg_status st = MG_E_NOMEM;
        if (recs) {
            st = mg_client_get_saved_star_gifts(_client, d.peerId, d.peerType, d.accessHash,
                                                offStr.length ? [offStr UTF8String] : "",
                                                recs, (size_t)lim, &cnt, &total,
                                                nextBuf, sizeof(nextBuf), err, sizeof(err));
        }
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:cnt];
        if (st == MG_OK && recs) {
            for (size_t i = 0; i < cnt; ++i) {
                MGStarGiftItem *gi = [[MGStarGiftItem alloc] init];
                gi.giftId = recs[i].gift_id;
                gi.savedId = recs[i].saved_id;
                gi.giftNum = recs[i].gift_num;
                gi.isUnique = recs[i].is_unique != 0;
                gi.pinned = recs[i].pinned != 0;
                if (recs[i].model_name[0]) gi.modelName = [NSString stringWithUTF8String:recs[i].model_name];
                if (recs[i].pattern_name[0]) gi.patternName = [NSString stringWithUTF8String:recs[i].pattern_name];
                if (recs[i].backdrop_name[0]) gi.backdropName = [NSString stringWithUTF8String:recs[i].backdrop_name];
                gi.backdropCenterColor = recs[i].backdrop_center_color;
                gi.backdropEdgeColor = recs[i].backdrop_edge_color;
                gi.backdropPatternColor = recs[i].backdrop_pattern_color;
                gi.valueAmount = recs[i].value_amount;
                if (recs[i].value_currency[0]) gi.valueCurrency = [NSString stringWithUTF8String:recs[i].value_currency];
                gi.stars = recs[i].stars;
                gi.convertStars = recs[i].convert_stars;
                gi.date = recs[i].date;
                gi.fromId = recs[i].from_id;
                gi.fromType = recs[i].from_type;
                if (recs[i].from_name[0]) gi.fromName = [NSString stringWithUTF8String:recs[i].from_name];
                if (recs[i].message[0]) gi.message = [NSString stringWithUTF8String:recs[i].message];
                if (recs[i].title[0]) gi.title = [NSString stringWithUTF8String:recs[i].title];
                gi.limited = recs[i].limited != 0;
                gi.nameHidden = recs[i].name_hidden != 0;
                gi.availabilityRemains = recs[i].availability_remains;
                gi.availabilityTotal = recs[i].availability_total;
                if (recs[i].sticker_doc.doc_id != 0) {
                    gi.stickerDoc = [self messageItemFromRecord:&recs[i].sticker_doc isSaved:NO];
                }
                if (recs[i].pattern_doc.doc_id != 0) {
                    gi.patternDoc = [self messageItemFromRecord:&recs[i].pattern_doc isSaved:NO];
                }
                [items addObject:gi];
                [gi release];
            }
        }
        if (recs) free(recs);
        NSString *nextStr = nextBuf[0] ? [NSString stringWithUTF8String:nextBuf] : @"";
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(items, total, nextStr, errStr);
        });
    });
}

- (void)addContactForDialog:(MGDialogItem *)dialog completion:(void (^)(NSString *error))completion {
    NSString *first = dialog.title.length ? dialog.title : @"User";
    [self updateContactForDialog:dialog firstName:first lastName:@"" completion:completion];
}

- (void)updateContactForDialog:(MGDialogItem *)dialog firstName:(NSString *)firstName lastName:(NSString *)lastName
                    completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    NSString *fn = [[firstName copy] autorelease];
    NSString *ln = [[lastName copy] autorelease];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d || d.peerId == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(@"Missing user");
        });
        [d release];
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        NSString *useFirst = fn.length ? fn : @"User";
        NSString *useLast = ln.length ? ln : @"";
        mg_status st = mg_client_add_contact(_client, d.peerId, d.accessHash,
                                             [useFirst UTF8String], [useLast UTF8String],
                                             d.phone.length ? [d.phone UTF8String] : "",
                                             err, sizeof(err));
        if (st == MG_OK && _store) {
            mg_dialog_record kd;
            if (mg_store_get_dialog(_store, d.peerId, &kd) == MG_OK) {
                if (useLast.length) snprintf(kd.title, sizeof(kd.title), "%s %s", [useFirst UTF8String], [useLast UTF8String]);
                else snprintf(kd.title, sizeof(kd.title), "%s", [useFirst UTF8String]);
                mg_store_upsert_dialog(_store, &kd);
            }
        }
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [self reloadDialogsMemCacheAsync];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)deleteContactForDialog:(MGDialogItem *)dialog completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d || d.peerId == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(@"Missing user");
        });
        [d release];
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_delete_contact(_client, d.peerId, d.accessHash, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (void)loadSavedMusicForDialog:(MGDialogItem *)dialog offset:(int32_t)offset limit:(int32_t)limit
                     completion:(void (^)(NSArray *tracks, int32_t totalCount, NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSArray *, int32_t, NSString *) = [[completion copy] autorelease];
    if (!d || d.peerId == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb([NSArray array], 0, @"Missing user");
        });
        [d release];
        return;
    }
    int32_t lim = (limit > 0 && limit <= 100) ? limit : 50;
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_message_record *recs = (mg_message_record *)calloc((size_t)lim, sizeof(mg_message_record));
        size_t cnt = 0;
        int32_t total = 0;
        mg_status st = MG_E_NOMEM;
        if (recs) {
            st = mg_client_get_saved_music(_client, d.peerId, d.accessHash, offset, lim,
                                           recs, (size_t)lim, &cnt, &total, err, sizeof(err));
        }
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:cnt];
        if (st == MG_OK && recs) {
            for (size_t i = 0; i < cnt; ++i) {
                MGMessageItem *it = [self messageItemFromRecord:&recs[i] isSaved:NO];
                if (it) [items addObject:it];
            }
        }
        if (recs) free(recs);
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        BOOL isSelf = (d.peerId == [self selfUserId]);
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK && isSelf) {
                if (offset == 0) [_savedMusicDocIds removeAllObjects];
                for (MGMessageItem *it in items) {
                    if (it.docId != 0) {
                        [_savedMusicDocIds addObject:[NSNumber numberWithLongLong:it.docId]];
                    }
                }
            }
            if (cb) cb(items, total, errStr);
        });
    });
}

- (BOOL)isSavedMusicDocId:(int64_t)docId {
    if (docId == 0) return NO;
    return [_savedMusicDocIds containsObject:[NSNumber numberWithLongLong:docId]];
}

- (void)saveMusicMessage:(MGMessageItem *)msg unsave:(BOOL)unsave completion:(void (^)(NSString *error))completion {
    MGMessageItem *m = [msg retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!m || m.docId == 0) {
        [m release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(@"Empty document");
        });
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        const uint8_t *fref = (const uint8_t *)m.docFileRef.bytes;
        size_t flen = m.docFileRef.length;
        mg_status st = mg_client_save_music(_client, m.docId, m.docAccessHash,
                                            fref, flen, unsave ? 1 : 0, err, sizeof(err));
        if (st != MG_OK && strstr(err, "FILE_REFERENCE")) {
            if ([self refreshFileRefForMessageLocked:m]) {
                fref = (const uint8_t *)m.docFileRef.bytes;
                flen = m.docFileRef.length;
                st = mg_client_save_music(_client, m.docId, m.docAccessHash,
                                            fref, flen, unsave ? 1 : 0, err, sizeof(err));
            }
        }
        int64_t docId = m.docId;
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        [m release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK && docId != 0) {
                NSNumber *key = [NSNumber numberWithLongLong:docId];
                if (unsave) {
                    [_savedMusicDocIds removeObject:key];
                } else {
                    [_savedMusicDocIds addObject:key];
                }
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)sendMessage:(NSString *)text toDialog:(MGDialogItem *)dialog replyTo:(int32_t)replyToId
          completion:(void (^)(NSString *error))completion {
    NSString *t = [[text copy] autorelease];
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!t.length || !d) {
        [d release];
        if (cb) cb(@"Empty message");
        return;
    }

    dispatch_async(_queue, ^{
        int32_t tempId = 2000000000 + (++_localMsgSeq);
        mg_message_record m;
        memset(&m, 0, sizeof(m));
        m.peer_id = d.peerId;
        m.msg_id = tempId;
        snprintf(m.text, sizeof(m.text), "%s", [t UTF8String]);
        m.date = (int32_t)[[NSDate date] timeIntervalSince1970];
        m.outgoing = 1;
        m.read_outbox = (d.peerId == [self selfUserId]) ? 1 : 0;
        m.reply_to_msg_id = replyToId;
        if (replyToId > 0 && _store) {
            mg_message_record orig;
            if (mg_store_get_message(_store, d.peerId, replyToId, &orig) == MG_OK) {
                const char *body = orig.text[0] ? orig.text : (orig.media_type == 1 ? "[Photo]" : (orig.media_type == 2 ? "[Video]" : (orig.media_type == 6 ? "[Voice message]" : (orig.media_type == 8 ? "[Video message]" : (orig.doc_file_name[0] ? orig.doc_file_name : "[Media]")))));
                if (orig.sender_name[0]) snprintf(m.reply_preview, sizeof(m.reply_preview), "%s\t%s", orig.sender_name, body);
                else if (orig.outgoing) snprintf(m.reply_preview, sizeof(m.reply_preview), "\x01SELF\t%s", body);
                else snprintf(m.reply_preview, sizeof(m.reply_preview), "%s\t%s", [d.title UTF8String], body);
            }
        }
        if (_store) mg_store_upsert_message(_store, &m);

        mg_dialog_record dr;
        memset(&dr, 0, sizeof(dr));
        dr.peer_id = d.peerId;
        dr.peer_type = d.peerType;
        dr.access_hash = d.accessHash;
        snprintf(dr.title, sizeof(dr.title), "%s", [d.title UTF8String]);
        snprintf(dr.username, sizeof(dr.username), "%s", [d.username UTF8String]);
        snprintf(dr.phone, sizeof(dr.phone), "%s", [d.phone UTF8String]);
        snprintf(dr.preview, sizeof(dr.preview), "%s", [t UTF8String]);
        dr.date = m.date;
        dr.top_msg_id = m.msg_id;
        dr.pinned = d.pinned ? 1 : 0;
        dr.muted = d.muted ? 1 : 0;
        dr.verified = d.verified ? 1 : 0;
        dr.online = d.online ? 1 : 0;
        dr.is_megagroup = d.isMegagroup ? 1 : 0;
        dr.is_broadcast = d.isBroadcast ? 1 : 0;
        dr.is_member = d.isMember ? 1 : 0;
        dr.participants_count = d.participantsCount;
        dr.last_outgoing = 1;
        dr.avatar_photo_id = d.avatarPhotoId;
        dr.avatar_dc_id = d.avatarDcId;
        dr.folder_id = d.folderId;
        if (_store) mg_store_upsert_dialog(_store, &dr);

        int64_t pid = d.peerId;
        dispatch_async(dispatch_get_main_queue(), ^{
            [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
            [self reloadDialogsMemCacheAsync];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                object:[NSNumber numberWithLongLong:pid]];
        });

        char err[128] = {0};
        mg_status st = mg_client_send_message(_client, d.peerId, d.peerType, d.accessHash, [t UTF8String], replyToId, err, sizeof(err));
        if (st == MG_OK && _store) {
            mg_store_delete_message(_store, pid, tempId);
        }
        mg_update_events ev;
        memset(&ev, 0, sizeof(ev));
        if (_client && mg_client_is_authorized(_client)) {
            mg_client_poll_updates(_client, 0, &ev);
        }
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
            for (size_t i = 0; i < ev.changed_peer_count; ++i) {
                int64_t cp = ev.changed_peers[i];
                if (cp != pid) {
                    NSNumber *ck = [NSNumber numberWithLongLong:cp];
                    [_messagesMemCache removeObjectForKey:ck];
                    [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                        object:ck];
                }
            }
            [self reloadDialogsMemCacheAsync];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                object:[NSNumber numberWithLongLong:pid]];
            if (cb) cb(errStr);
        });
    });
}

- (NSString *)normalizeReactionKey:(NSString *)emoji {
    if (!emoji.length) return @"";
    if ([emoji hasPrefix:@"c:"]) return emoji;
    return [emoji stringByReplacingOccurrencesOfString:@"\uFE0F" withString:@""];
}

- (NSArray *)recentReactions {
    NSArray *defaults = [NSArray arrayWithObjects:@"❤", @"👍", @"👎", @"🔥", @"🥰", @"👏", @"😁", nil];
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:@"mg.recentReactions"];
    if (!saved.count) return defaults;
    NSMutableArray *merged = [NSMutableArray array];
    for (id item in saved) {
        if ([item isKindOfClass:[NSString class]] && [item length] > 0 && ![item hasPrefix:@"c:"]) {
            NSString *norm = [self normalizeReactionKey:item];
            if (norm.length && ![merged containsObject:norm]) [merged addObject:norm];
            if (merged.count >= 7) break;
        }
    }
    for (NSString *d in defaults) {
        if (merged.count >= 7) break;
        if (![merged containsObject:d]) [merged addObject:d];
    }
    return merged;
}

- (void)recordRecentReaction:(NSString *)emoji {
    NSString *norm = [self normalizeReactionKey:emoji];
    if (!norm.length || [norm hasPrefix:@"c:"]) return;
    NSMutableArray *arr = [NSMutableArray arrayWithObject:norm];
    for (NSString *prev in [self recentReactions]) {
        if (![prev isEqualToString:norm]) [arr addObject:prev];
        if (arr.count >= 12) break;
    }
    [[NSUserDefaults standardUserDefaults] setObject:arr forKey:@"mg.recentReactions"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)sendReaction:(NSString *)emoticon toDialog:(MGDialogItem *)dialog messageId:(int32_t)msgId
          completion:(void (^)(NSString *error))completion {
    NSString *emoji = [[self normalizeReactionKey:emoticon] copy];
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [completion copy];
    if (!emoji.length || !d || msgId <= 0) {
        [emoji release];
        [d release];
        [cb release];
        if (completion) completion(@"Invalid reaction");
        return;
    }

    /* Record recent reaction and optimistically update in-memory cache */
    [self recordRecentReaction:emoji];
    int64_t selfUid = [self selfUserId];
    int32_t nowTs = (int32_t)[[NSDate date] timeIntervalSince1970];
    NSNumber *peerKey = [NSNumber numberWithLongLong:d.peerId];
    NSArray *cachedList = [_messagesMemCache objectForKey:peerKey];
    NSString *prevRx = nil;
    NSString *optimisticRx = nil;
    for (MGMessageItem *item in cachedList) {
        if (item.msgId == msgId) {
            prevRx = [item.reactions copy];
            NSMutableArray *entries = [NSMutableArray array];
            BOOL found = NO;
            for (NSDictionary *r in [item reactionItems]) {
                NSString *k = [self normalizeReactionKey:[r objectForKey:@"key"]];
                NSInteger cnt = [[r objectForKey:@"count"] integerValue];
                BOOL chosen = [[r objectForKey:@"chosen"] boolValue];
                NSMutableArray *reactors = [NSMutableArray arrayWithArray:[r objectForKey:@"reactors"]];
                if ([k isEqualToString:emoji]) {
                    found = YES;
                    if (chosen) {
                        cnt -= 1;
                        chosen = NO;
                        for (NSInteger ri = (NSInteger)reactors.count - 1; ri >= 0; --ri) {
                            if ([[[reactors objectAtIndex:(NSUInteger)ri] objectForKey:@"peerId"] longLongValue] == selfUid) {
                                [reactors removeObjectAtIndex:(NSUInteger)ri];
                            }
                        }
                    } else {
                        cnt += 1;
                        chosen = YES;
                        if (selfUid != 0) {
                            [reactors insertObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                                    [NSNumber numberWithLongLong:selfUid], @"peerId",
                                                    [NSNumber numberWithInt:nowTs], @"date", nil]
                                           atIndex:0];
                        }
                    }
                }
                if (cnt > 0) {
                    NSMutableArray *pstrs = [NSMutableArray array];
                    for (NSDictionary *rr in reactors) {
                        [pstrs addObject:[NSString stringWithFormat:@"%lld:%d",
                                          [[rr objectForKey:@"peerId"] longLongValue],
                                          [[rr objectForKey:@"date"] intValue]]];
                        if (pstrs.count >= 6) break;
                    }
                    [entries addObject:[NSString stringWithFormat:@"%@\t%ld\t%d\t%@",
                                        k, (long)cnt, chosen ? 1 : 0, [pstrs componentsJoinedByString:@","]]];
                }
            }
            if (!found) {
                NSString *pstr = (selfUid != 0) ? [NSString stringWithFormat:@"%lld:%d", (long long)selfUid, (int)nowTs] : @"";
                [entries addObject:[NSString stringWithFormat:@"%@\t1\t1\t%@", emoji, pstr]];
            }
            item.reactions = entries.count ? [[entries componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"] : @"";
            item.parsedReactions = nil;
            item.cachedLayoutWidth = 0.0f;
            optimisticRx = [item.reactions copy];
            break;
        }
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                        object:peerKey];

    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_send_reaction(_client, d.peerId, d.peerType, d.accessHash,
                                               msgId, [emoji UTF8String], err, sizeof(err));
        if (st == MG_OK && _store && optimisticRx != nil) {
            mg_message_record curRec;
            memset(&curRec, 0, sizeof(curRec));
            if (mg_store_get_message(_store, d.peerId, msgId, &curRec) == MG_OK) {
                NSString *prevCmp = prevRx ? prevRx : @"";
                NSString *curCmp = curRec.reactions[0] ? [NSString stringWithUTF8String:curRec.reactions] : @"";
                if ([curCmp isEqualToString:prevCmp]) {
                    mg_store_update_reactions(_store, d.peerId, msgId, [optimisticRx UTF8String]);
                }
            }
        }
        NSString *error = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        int64_t peerId = d.peerId;
        [prevRx release];
        [optimisticRx release];
        [emoji release];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:peerId]];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                object:[NSNumber numberWithLongLong:peerId]];
            if (cb) cb(error);
            [cb release];
        });
    });
}

static NSDictionary *MGDictFromDocRef(const mg_reaction_doc_ref *ref) {
    if (!ref || ref->doc_id == 0) return nil;
    NSData *fref = (ref->file_ref_len > 0)
        ? [NSData dataWithBytes:ref->file_ref length:ref->file_ref_len]
        : [NSData data];
    return [NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithLongLong:ref->doc_id], @"id",
            [NSNumber numberWithLongLong:ref->access_hash], @"hash",
            [NSNumber numberWithInt:ref->dc_id], @"dc",
            fref, @"ref", nil];
}

- (void)downloadReactionDocRef:(NSDictionary *)ref {
    if (!ref) return;
    int64_t docId = [[ref objectForKey:@"id"] longLongValue];
    if (docId == 0) return;
    NSString *path = [_reactionsCacheDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld.tgs", (long long)docId]];
    if ([[NSFileManager defaultManager] fileExistsAtPath:path]) return;

    int64_t hash = [[ref objectForKey:@"hash"] longLongValue];
    int32_t dc = [[ref objectForKey:@"dc"] intValue];
    NSData *fref = [ref objectForKey:@"ref"];
    NSDictionary *refCopy = [ref retain];
    dispatch_async(_thumbQueues[1], ^{
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
            char err[128] = {0};
            const uint8_t *rb = fref.length ? (const uint8_t *)fref.bytes : NULL;
            mg_status st = mg_client_download_document_slot(_client, docId, hash, dc, rb, fref.length,
                                                            NULL, 1, [path UTF8String], err, sizeof(err));
            if (st == MG_OK) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionReactionsDidLoadNotification object:nil];
                });
            }
        }
        [refCopy release];
    });
}

- (void)preloadReactionsTgs {
    if (_loadingReactions || _loadedReactions) return;
    _loadingReactions = YES;
    dispatch_async(_queue, ^{
        mg_available_reaction_record *recs = (mg_available_reaction_record *)calloc(64, sizeof(mg_available_reaction_record));
        size_t count = 0;
        char err[128] = {0};
        mg_status st = MG_E_ARG;
        if (recs) {
            st = mg_client_get_available_reactions(_client, recs, 64, &count, err, sizeof(err));
        }
        NSMutableDictionary *parsed = [NSMutableDictionary dictionaryWithCapacity:count];
        NSMutableArray *priorityDocs = [NSMutableArray array];
        if (st == MG_OK && count > 0) {
            for (size_t i = 0; i < count; ++i) {
                mg_available_reaction_record *r = &recs[i];
                if (r->inactive || !r->emoticon[0]) continue;
                NSString *em = [self normalizeReactionKey:[NSString stringWithUTF8String:r->emoticon]];
                if (!em.length) continue;
                NSMutableDictionary *entry = [NSMutableDictionary dictionary];
                NSDictionary *d0 = MGDictFromDocRef(&r->select_anim);
                NSDictionary *d1 = MGDictFromDocRef(&r->appear_anim);
                NSDictionary *d2 = MGDictFromDocRef(&r->activate_anim);
                NSDictionary *d3 = MGDictFromDocRef(&r->around_anim);
                NSDictionary *d4 = MGDictFromDocRef(&r->center_icon);
                if (d0) [entry setObject:d0 forKey:@"0"];
                if (d1) [entry setObject:d1 forKey:@"1"];
                if (d2) [entry setObject:d2 forKey:@"2"];
                if (d3) [entry setObject:d3 forKey:@"3"];
                if (d4) [entry setObject:d4 forKey:@"4"];
                [parsed setObject:entry forKey:em];
                if (i < 16) {
                    if (d0) [priorityDocs addObject:d0];
                    if (d2) [priorityDocs addObject:d2];
                    if (d3) [priorityDocs addObject:d3];
                    if (d4) [priorityDocs addObject:d4];
                }
            }
        }
        if (recs) free(recs);
        dispatch_async(dispatch_get_main_queue(), ^{
            _loadingReactions = NO;
            if (parsed.count > 0) {
                _loadedReactions = YES;
                [_reactionSpecs addEntriesFromDictionary:parsed];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionReactionsDidLoadNotification object:nil];
                for (NSDictionary *docRef in priorityDocs) {
                    [self downloadReactionDocRef:docRef];
                }
            }
        });
    });
}

- (NSData *)reactionTgsDataForEmoji:(NSString *)emoji kind:(NSInteger)kind {
    NSString *norm = [self normalizeReactionKey:emoji];
    if (!norm.length) return nil;
    if (!_loadedReactions && !_loadingReactions) [self preloadReactionsTgs];
    NSDictionary *spec = [_reactionSpecs objectForKey:norm];
    if (!spec) return nil;
    NSString *kStr = [NSString stringWithFormat:@"%ld", (long)kind];
    NSDictionary *docRef = [spec objectForKey:kStr];
    if (!docRef && kind == 4) docRef = [spec objectForKey:@"2"]; /* fallback center -> activate */
    if (!docRef && kind == 0) docRef = [spec objectForKey:@"1"]; /* fallback select -> appear */
    if (!docRef) return nil;

    int64_t docId = [[docRef objectForKey:@"id"] longLongValue];
    if (docId == 0) return nil;
    NSNumber *memKey = [NSNumber numberWithLongLong:docId];
    NSData *mem = [_reactionTgsMemCache objectForKey:memKey];
    if (mem) return mem;

    NSString *path = [_reactionsCacheDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld.tgs", (long long)docId]];
    NSData *disk = [NSData dataWithContentsOfFile:path];
    if (disk.length > 0) {
        if (_reactionTgsMemCache.count > 96) [_reactionTgsMemCache removeAllObjects];
        [_reactionTgsMemCache setObject:disk forKey:memKey];
        return disk;
    }
    [self downloadReactionDocRef:docRef];
    return nil;
}

- (NSString *)customEmojiDiskPathForDocId:(int64_t)docId {
    return [_customEmojiCacheDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld.png", (long long)docId]];
}

static UIImage *MGScaleCustomEmojiImage(UIImage *src, CGFloat size) {
    if (!src || size < 4.0f) return nil;
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1.0f) scale = 1.0f;
    CGSize target = CGSizeMake(size, size);
    UIGraphicsBeginImageContextWithOptions(target, NO, scale);
    CGSize isz = src.size;
    if (isz.width > 0.0f && isz.height > 0.0f) {
        CGFloat r = MIN(size / isz.width, size / isz.height);
        CGFloat dw = isz.width * r;
        CGFloat dh = isz.height * r;
        [src drawInRect:CGRectMake((size - dw) * 0.5f, (size - dh) * 0.5f, dw, dh)];
    } else {
        [src drawInRect:CGRectMake(0.0f, 0.0f, size, size)];
    }
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

- (UIImage *)cachedCustomEmojiImageForDocId:(int64_t)docId size:(CGFloat)size {
    if (docId == 0) return nil;
    NSNumber *key = [NSNumber numberWithLongLong:docId];
    UIImage *hit = [_customEmojiImageCache objectForKey:key];
    if (hit) return hit;

    if (![_loadingCustomEmojiIds containsObject:key] && ![_failedCustomEmojiIds containsObject:key]) {
        NSString *diskPng = [self customEmojiDiskPathForDocId:docId];
        if ([[NSFileManager defaultManager] fileExistsAtPath:diskPng]) {
            [_loadingCustomEmojiIds addObject:key];
            CGFloat reqSz = (size > 8.0f) ? size : 20.0f;
            dispatch_async(_decodeQueue, ^{
                UIImage *loaded = [UIImage imageWithContentsOfFile:diskPng];
                UIImage *scaled = loaded ? MGScaleCustomEmojiImage(loaded, reqSz) : nil;
                if (scaled) [_customEmojiImageCache setObject:scaled forKey:key];
                dispatch_async(dispatch_get_main_queue(), ^{
                    [_loadingCustomEmojiIds removeObject:key];
                    if (scaled) {
                        [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionCustomEmojiDidLoadNotification
                                                                            object:[NSSet setWithObject:key]];
                    } else {
                        [_failedCustomEmojiIds addObject:key];
                    }
                });
            });
        }
    }
    return nil;
}

- (void)requestCustomEmojiImagesForDocIds:(NSArray *)docIds size:(CGFloat)size {
    if (!docIds.count || ![self isAuthorized] || !_client) return;
    NSMutableArray *toFetch = [NSMutableArray array];
    for (NSNumber *n in docIds) {
        if (![n isKindOfClass:[NSNumber class]]) continue;
        int64_t did = n.longLongValue;
        if (did == 0) continue;
        if ([_customEmojiImageCache objectForKey:n]) continue;
        if ([_loadingCustomEmojiIds containsObject:n]) continue;
        if ([_failedCustomEmojiIds containsObject:n]) continue;
        NSString *diskPng = [self customEmojiDiskPathForDocId:did];
        if ([[NSFileManager defaultManager] fileExistsAtPath:diskPng]) {
            [self cachedCustomEmojiImageForDocId:did size:size];
            continue;
        }
        [_loadingCustomEmojiIds addObject:n];
        [toFetch addObject:n];
        if (toFetch.count >= 48) break;
    }
    if (toFetch.count == 0) return;

    CGFloat reqSz = (size > 8.0f) ? size : 20.0f;
    dispatch_async(_queue, ^{
        int64_t rawIds[64];
        size_t nIds = 0;
        for (NSNumber *n in toFetch) {
            if (nIds < 64) rawIds[nIds++] = n.longLongValue;
        }
        mg_message_record *recs = (mg_message_record *)calloc(64, sizeof(mg_message_record));
        size_t got = 0;
        char err[128] = {0};
        NSMutableArray *docs = [NSMutableArray array];
        if (recs) {
            if (mg_client_get_custom_emoji_docs(_client, rawIds, nIds, recs, 64, &got, err, sizeof(err)) == MG_OK) {
                for (size_t i = 0; i < got; ++i) {
                    if (recs[i].doc_id != 0) [docs addObject:[self messageItemFromRecord:&recs[i] isSaved:NO]];
                }
            }
            free(recs);
        }

        NSMutableSet *succeeded = [NSMutableSet set];
        NSMutableSet *failed = [NSMutableSet set];
        NSMutableSet *returnedIds = [NSMutableSet set];
        NSFileManager *fm = [NSFileManager defaultManager];

        for (MGMessageItem *m in docs) {
            NSNumber *key = [NSNumber numberWithLongLong:m.docId];
            [returnedIds addObject:key];
            NSString *mime = m.docMime ? [m.docMime lowercaseString] : @"";
            NSString *tmpPath = [_customEmojiCacheDir stringByAppendingPathComponent:
                                 [NSString stringWithFormat:@"tmp_%lld", (long long)m.docId]];
            NSString *pngPath = [self customEmojiDiskPathForDocId:m.docId];
            const uint8_t *fref = (const uint8_t *)m.docFileRef.bytes;
            size_t flen = m.docFileRef.length;
            char derr[128] = {0};
            UIImage *decoded = nil;

            /* 1. Try fast small thumb first (works for WebP, TGS, and WEBM custom emojis!) */
            NSMutableArray *thumbTypes = [NSMutableArray array];
            if (m.docThumbType.length) [thumbTypes addObject:m.docThumbType];
            for (NSString *t in [NSArray arrayWithObjects:@"s", @"m", @"x", @"a", nil]) {
                if (![thumbTypes containsObject:t]) [thumbTypes addObject:t];
            }
            for (NSString *t in thumbTypes) {
                mg_status st = mg_client_download_document_slot(_client, m.docId, m.docAccessHash, m.docDcId,
                                                                fref, flen, [t UTF8String], 2,
                                                                [tmpPath UTF8String], derr, sizeof(derr));
                if (st == MG_OK && [fm fileExistsAtPath:tmpPath]) {
                    UIImage *raw = MGLoadImageAtPath(tmpPath);
                    if (raw) {
                        decoded = raw;
                        break;
                    }
                    [fm removeItemAtPath:tmpPath error:NULL];
                }
            }

            /* 2. Fallback: download full document (TGS Lottie or WebP static) */
            if (!decoded && ([mime isEqualToString:@"application/x-tgsticker"] ||
                             [mime isEqualToString:@"image/webp"] ||
                             [mime isEqualToString:@"image/png"])) {
                mg_status st = mg_client_download_document_slot(_client, m.docId, m.docAccessHash, m.docDcId,
                                                                fref, flen, "", 2,
                                                                [tmpPath UTF8String], derr, sizeof(derr));
                if (st == MG_OK && [fm fileExistsAtPath:tmpPath]) {
                    if ([mime isEqualToString:@"application/x-tgsticker"]) {
                        NSData *tgs = [NSData dataWithContentsOfFile:tmpPath];
                        if (tgs.length > 0) {
                            decoded = [MGLottieView renderFirstFrameFromTGSData:tgs
                                                                          size:MAX(22.0f, reqSz)
                                                                      cacheKey:[NSString stringWithFormat:@"ce_%lld", (long long)m.docId]];
                        }
                    } else {
                        decoded = MGLoadImageAtPath(tmpPath);
                    }
                }
            }
            [fm removeItemAtPath:tmpPath error:NULL];

            if (decoded) {
                UIImage *scaled = MGScaleCustomEmojiImage(decoded, reqSz);
                if (scaled) {
                    NSData *png = UIImagePNGRepresentation(scaled);
                    if (png.length > 0) [png writeToFile:pngPath atomically:YES];
                    [_customEmojiImageCache setObject:scaled forKey:key];
                    [succeeded addObject:key];
                    continue;
                }
            }
            [failed addObject:key];
        }

        for (NSNumber *n in toFetch) {
            if (![returnedIds containsObject:n]) [failed addObject:n];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            for (NSNumber *n in toFetch) [_loadingCustomEmojiIds removeObject:n];
            [_failedCustomEmojiIds unionSet:failed];
            if (succeeded.count > 0) {
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionCustomEmojiDidLoadNotification
                                                                    object:succeeded];
            }
        });
    });
}

- (NSData *)cachedTgsDataForMessage:(MGMessageItem *)msg {
    if (!msg || msg.docId == 0) return nil;
    NSString *mime = msg.docMime ? [msg.docMime lowercaseString] : @"";
    if (![mime isEqualToString:@"application/x-tgsticker"] &&
        ![[msg.docFileName lowercaseString] hasSuffix:@".tgs"]) {
        return nil;
    }
    NSString *path = [self cachedDocumentPathForMessage:msg];
    if (!path.length) return nil;
    NSData *mem = [_stickerTgsMemCache objectForKey:path];
    if (mem) return mem;
    if ([_missingDiskPaths containsObject:path]) return nil;
    NSData *disk = [NSData dataWithContentsOfFile:path];
    if (disk.length > 0) {
        NSUInteger lim = ([MGPlatform deviceTier] == MG_TIER_LOW) ? 8 : 16;
        if (_stickerTgsMemCache.count >= lim) [_stickerTgsMemCache removeAllObjects];
        [_stickerTgsMemCache setObject:disk forKey:path];
        [_missingDiskPaths removeObject:path];
        return disk;
    }
    [_missingDiskPaths addObject:path];
    return nil;
}

- (void)forwardMessageId:(int32_t)msgId fromDialog:(MGDialogItem *)fromDialog toDialog:(MGDialogItem *)toDialog
              completion:(void (^)(NSString *error))completion {
    MGDialogItem *fromD = [fromDialog retain];
    MGDialogItem *toD = [toDialog retain];
    void (^cb)(NSString *) = [completion copy];
    if (!fromD || !toD || msgId <= 0) {
        [fromD release];
        [toD release];
        [cb release];
        if (completion) completion(@"Invalid forward parameters");
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_forward_message(_client,
                                                 fromD.peerId, fromD.peerType, fromD.accessHash,
                                                 msgId,
                                                 toD.peerId, toD.peerType, toD.accessHash,
                                                 err, sizeof(err));
        NSString *error = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        int64_t toPeerId = toD.peerId;
        [fromD release];
        [toD release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:toPeerId]];
                [self reloadDialogsMemCacheAsync];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                    object:[NSNumber numberWithLongLong:toPeerId]];
            }
            if (cb) cb(error);
            [cb release];
        });
    });
}

- (void)sendPhotoData:(NSData *)jpegData caption:(NSString *)caption toDialog:(MGDialogItem *)dialog
           completion:(void (^)(NSString *error))completion {
    NSData *data = [jpegData retain];
    NSString *cap = [[caption copy] autorelease];
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!data.length || !d) {
        [data release];
        [d release];
        if (cb) cb(@"Empty photo");
        return;
    }

    dispatch_async(_queue, ^{
        int32_t tempId = 2000000000 + (++_localMsgSeq);
        NSString *tempPhotoPath = [_photosDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld.jpg", (long long)tempId]];
        [data writeToFile:tempPhotoPath atomically:YES];
        UIImage *probeImg = [UIImage imageWithData:data];
        mg_message_record m;
        memset(&m, 0, sizeof(m));
        m.peer_id = d.peerId;
        m.msg_id = tempId;
        m.from_id = [self selfUserId];
        snprintf(m.text, sizeof(m.text), "%s", cap.length ? [cap UTF8String] : "");
        m.date = (int32_t)[[NSDate date] timeIntervalSince1970];
        m.outgoing = 1;
        m.read_outbox = (d.peerId == [self selfUserId]) ? 1 : 0;
        m.media_type = 1;
        m.photo_id = tempId;
        snprintf(m.photo_thumb_type, sizeof(m.photo_thumb_type), "x");
        if (probeImg) {
            m.photo_w = (int32_t)probeImg.size.width;
            m.photo_h = (int32_t)probeImg.size.height;
        }
        if (_store) mg_store_upsert_message(_store, &m);
        int64_t pid = d.peerId;
        dispatch_async(dispatch_get_main_queue(), ^{
            [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                object:[NSNumber numberWithLongLong:pid]];
        });

        char err[128] = {0};
        mg_update_events ev;
        memset(&ev, 0, sizeof(ev));
        mg_status st = mg_client_send_photo(_client,
                                            d.peerId,
                                            d.peerType,
                                            d.accessHash,
                                            (const uint8_t *)data.bytes,
                                            data.length,
                                            cap.length ? [cap UTF8String] : "",
                                            &ev,
                                            err,
                                            sizeof(err));
        if (_store) mg_store_delete_message(_store, pid, tempId);
        [[NSFileManager defaultManager] removeItemAtPath:tempPhotoPath error:NULL];
        if (st == MG_OK && ev.changed_peer_count == 0) {
            /* Fallback refresh in case server returned updateShortSentMessage without full photo object */
            mg_client_sync_history(_client, d.peerId, d.peerType, d.accessHash, 15, NULL, 0);
        }
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        [data release];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
            [self reloadDialogsMemCacheAsync];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                object:[NSNumber numberWithLongLong:pid]];
            if (cb) cb(errStr);
        });
    });
}

static void MGWebPReleaseData(void *info, const void *data, size_t size) {
    (void)info; (void)size;
    WebPFree((void *)data);
}

static UIImage *MGLoadImageAtPath(NSString *path) {
    if (!path.length) return nil;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length > 12) {
        const uint8_t *b = (const uint8_t *)data.bytes;
        if (b[0] == 'R' && b[1] == 'I' && b[2] == 'F' && b[3] == 'F' &&
            b[8] == 'W' && b[9] == 'E' && b[10] == 'B' && b[11] == 'P') {
            int w = 0, h = 0;
            uint8_t *rgba = WebPDecodeRGBA(b, data.length, &w, &h);
            if (!rgba || w <= 0 || h <= 0) {
                if (rgba) WebPFree(rgba);
                return nil;
            }
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGDataProviderRef prov = CGDataProviderCreateWithData(NULL, rgba, (size_t)w * (size_t)h * 4u, MGWebPReleaseData);
            CGImageRef cg = CGImageCreate((size_t)w, (size_t)h, 8, 32, (size_t)w * 4u, cs,
                                          kCGBitmapByteOrderDefault | kCGImageAlphaLast,
                                          prov, NULL, false, kCGRenderingIntentDefault);
            CGDataProviderRelease(prov);
            CGColorSpaceRelease(cs);
            if (!cg) return nil;
            UIImage *img = [UIImage imageWithCGImage:cg];
            CGImageRelease(cg);
            return img;
        }
    }
    return data.length ? [UIImage imageWithData:data] : nil;
}

static UIImage *MGRenderRoundedImageFromPath(NSString *path, CGSize size, CGFloat topR, CGFloat botR, BOOL aspectFit) {
    if (!path.length || size.width < 4.0f || size.height < 4.0f) return nil;
    UIImage *raw = MGLoadImageAtPath(path);
    if (!raw) return nil;
    UIGraphicsBeginImageContextWithOptions(size, NO, [UIScreen mainScreen].scale);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGFloat w = size.width, h = size.height;
    if (!aspectFit) {
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, topR, 0.0f);
        CGContextAddLineToPoint(c, w - topR, 0.0f);
        CGContextAddArcToPoint(c, w, 0.0f, w, topR, topR);
        CGContextAddLineToPoint(c, w, h - botR);
        CGContextAddArcToPoint(c, w, h, w - botR, h, botR);
        CGContextAddLineToPoint(c, botR, h);
        CGContextAddArcToPoint(c, 0.0f, h, 0.0f, h - botR, botR);
        CGContextAddLineToPoint(c, 0.0f, topR);
        CGContextAddArcToPoint(c, 0.0f, 0.0f, topR, 0.0f, topR);
        CGContextClosePath(c);
        CGContextClip(c);
    }
    CGSize isz = raw.size;
    CGFloat sx = w / MAX(1.0f, isz.width);
    CGFloat sy = h / MAX(1.0f, isz.height);
    CGFloat sc = aspectFit ? MIN(sx, sy) : MAX(sx, sy);
    CGFloat dw = isz.width * sc;
    CGFloat dh = isz.height * sc;
    [raw drawInRect:CGRectMake((w - dw) * 0.5f, (h - dh) * 0.5f, dw, dh)];
    UIImage *rounded = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return rounded;
}

static UIImage *MGRenderCircleAvatarFromPath(NSString *path, CGSize size) {
    if (!path.length || size.width < 4.0f || size.height < 4.0f) return nil;
    UIImage *raw = [UIImage imageWithContentsOfFile:path];
    if (!raw) return nil;
    UIGraphicsBeginImageContextWithOptions(size, NO, [UIScreen mainScreen].scale);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect rect = CGRectMake(0.0f, 0.0f, size.width, size.height);
    CGContextAddEllipseInRect(c, rect);
    CGContextClip(c);
    CGSize isz = raw.size;
    CGFloat sc = MAX(size.width / MAX(1.0f, isz.width), size.height / MAX(1.0f, isz.height));
    CGFloat dw = isz.width * sc;
    CGFloat dh = isz.height * sc;
    [raw drawInRect:CGRectMake((size.width - dw) * 0.5f, (size.height - dh) * 0.5f, dw, dh)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

static UIImage *MGRenderStrippedBlur(NSData *stripped, CGSize size, CGFloat topR, CGFloat botR) {
    if (stripped.length < 4 || size.width < 4.0f || size.height < 4.0f) return nil;
    const uint8_t *src = (const uint8_t *)stripped.bytes;
    if (src[0] != 1) return nil;
    static const uint8_t kHeader[] = {
        0xff,0xd8,0xff,0xe0,0x00,0x10,0x4a,0x46,0x49,0x46,0x00,0x01,0x01,0x00,0x00,0x01,
        0x00,0x01,0x00,0x00,0xff,0xdb,0x00,0x43,0x00,0x28,0x1c,0x1e,0x23,0x1e,0x19,0x28,
        0x23,0x21,0x23,0x2d,0x2b,0x28,0x30,0x3c,0x64,0x41,0x3c,0x37,0x37,0x3c,0x7b,0x58,
        0x5d,0x49,0x64,0x91,0x80,0x99,0x96,0x8f,0x80,0x8c,0x8a,0xa0,0xb4,0xe6,0xc3,0xa0,
        0xaa,0xda,0xad,0x8a,0x8c,0xc8,0xff,0xcb,0xda,0xee,0xf5,0xff,0xff,0xff,0x9b,0xc1,
        0xff,0xff,0xff,0xfa,0xff,0xe6,0xfd,0xff,0xf8,0xff,0xdb,0x00,0x43,0x01,0x2b,0x2d,
        0x2d,0x3c,0x35,0x3c,0x76,0x41,0x41,0x76,0xf8,0xa5,0x8c,0xa5,0xf8,0xf8,0xf8,0xf8,
        0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,
        0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,
        0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xf8,0xff,
        0xc0,0x00,0x11,0x08,0x00,0x00,0x00,0x00,0x03,0x01,0x22,0x00,0x02,0x11,0x01,0x03,
        0x11,0x01,0xff,0xc4,0x00,0x1f,0x00,0x00,0x01,0x05,0x01,0x01,0x01,0x01,0x01,0x01,
        0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x01,0x02,0x03,0x04,0x05,0x06,0x07,0x08,
        0x09,0x0a,0x0b,0xff,0xc4,0x00,0xb5,0x10,0x00,0x02,0x01,0x03,0x03,0x02,0x04,0x03,
        0x05,0x05,0x04,0x04,0x00,0x00,0x01,0x7d,0x01,0x02,0x03,0x00,0x04,0x11,0x05,0x12,
        0x21,0x31,0x41,0x06,0x13,0x51,0x61,0x07,0x22,0x71,0x14,0x32,0x81,0x91,0xa1,0x08,
        0x23,0x42,0xb1,0xc1,0x15,0x52,0xd1,0xf0,0x24,0x33,0x62,0x72,0x82,0x09,0x0a,0x16,
        0x17,0x18,0x19,0x1a,0x25,0x26,0x27,0x28,0x29,0x2a,0x34,0x35,0x36,0x37,0x38,0x39,
        0x3a,0x43,0x44,0x45,0x46,0x47,0x48,0x49,0x4a,0x53,0x54,0x55,0x56,0x57,0x58,0x59,
        0x5a,0x63,0x64,0x65,0x66,0x67,0x68,0x69,0x6a,0x73,0x74,0x75,0x76,0x77,0x78,0x79,
        0x7a,0x83,0x84,0x85,0x86,0x87,0x88,0x89,0x8a,0x92,0x93,0x94,0x95,0x96,0x97,0x98,
        0x99,0x9a,0xa2,0xa3,0xa4,0xa5,0xa6,0xa7,0xa8,0xa9,0xaa,0xb2,0xb3,0xb4,0xb5,0xb6,
        0xb7,0xb8,0xb9,0xba,0xc2,0xc3,0xc4,0xc5,0xc6,0xc7,0xc8,0xc9,0xca,0xd2,0xd3,0xd4,
        0xd5,0xd6,0xd7,0xd8,0xd9,0xda,0xe1,0xe2,0xe3,0xe4,0xe5,0xe6,0xe7,0xe8,0xe9,0xea,
        0xf1,0xf2,0xf3,0xf4,0xf5,0xf6,0xf7,0xf8,0xf9,0xfa,0xff,0xc4,0x00,0x1f,0x01,0x00,
        0x03,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x00,0x00,0x00,0x00,0x00,0x00,
        0x01,0x02,0x03,0x04,0x05,0x06,0x07,0x08,0x09,0x0a,0x0b,0xff,0xc4,0x00,0xb5,0x11,
        0x00,0x02,0x01,0x02,0x04,0x04,0x03,0x04,0x07,0x05,0x04,0x04,0x00,0x01,0x02,0x77,
        0x00,0x01,0x02,0x03,0x11,0x04,0x05,0x21,0x31,0x06,0x12,0x41,0x51,0x07,0x61,0x71,
        0x13,0x22,0x32,0x81,0x08,0x14,0x42,0x91,0xa1,0xb1,0xc1,0x09,0x23,0x33,0x52,0xf0,
        0x15,0x62,0x72,0xd1,0x0a,0x16,0x24,0x34,0xe1,0x25,0xf1,0x17,0x18,0x19,0x1a,0x26,
        0x27,0x28,0x29,0x2a,0x35,0x36,0x37,0x38,0x39,0x3a,0x43,0x44,0x45,0x46,0x47,0x48,
        0x49,0x4a,0x53,0x54,0x55,0x56,0x57,0x58,0x59,0x5a,0x63,0x64,0x65,0x66,0x67,0x68,
        0x69,0x6a,0x73,0x74,0x75,0x76,0x77,0x78,0x79,0x7a,0x82,0x83,0x84,0x85,0x86,0x87,
        0x88,0x89,0x8a,0x92,0x93,0x94,0x95,0x96,0x97,0x98,0x99,0x9a,0xa2,0xa3,0xa4,0xa5,
        0xa6,0xa7,0xa8,0xa9,0xaa,0xb2,0xb3,0xb4,0xb5,0xb6,0xb7,0xb8,0xb9,0xba,0xc2,0xc3,
        0xc4,0xc5,0xc6,0xc7,0xc8,0xc9,0xca,0xd2,0xd3,0xd4,0xd5,0xd6,0xd7,0xd8,0xd9,0xda,
        0xe2,0xe3,0xe4,0xe5,0xe6,0xe7,0xe8,0xe9,0xea,0xf2,0xf3,0xf4,0xf5,0xf6,0xf7,0xf8,
        0xf9,0xfa,0xff,0xda,0x00,0x0c,0x03,0x01,0x00,0x02,0x11,0x03,0x11,0x00,0x3f,0x00
    };
    NSMutableData *jpg = [NSMutableData dataWithCapacity:sizeof(kHeader) + stripped.length];
    [jpg appendBytes:kHeader length:sizeof(kHeader)];
    [jpg appendBytes:src + 3 length:stripped.length - 3];
    const uint8_t eoi[2] = { 0xff, 0xd9 };
    [jpg appendBytes:eoi length:2];
    uint8_t *jb = (uint8_t *)jpg.mutableBytes;
    jb[164] = src[1]; /* height */
    jb[166] = src[2]; /* width */

    UIImage *raw = [UIImage imageWithData:jpg];
    if (!raw) return nil;
    UIGraphicsBeginImageContextWithOptions(size, NO, 1.0f);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    CGFloat w = size.width, h = size.height;
    if (topR > 0.0f || botR > 0.0f) {
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, topR, 0.0f);
        CGContextAddLineToPoint(c, w - topR, 0.0f);
        CGContextAddArcToPoint(c, w, 0.0f, w, topR, topR);
        CGContextAddLineToPoint(c, w, h - botR);
        CGContextAddArcToPoint(c, w, h, w - botR, h, botR);
        CGContextAddLineToPoint(c, botR, h);
        CGContextAddArcToPoint(c, 0.0f, h, 0.0f, h - botR, botR);
        CGContextAddLineToPoint(c, 0.0f, topR);
        CGContextAddArcToPoint(c, 0.0f, 0.0f, topR, 0.0f, topR);
        CGContextClosePath(c);
        CGContextClip(c);
    }
    CGSize isz = raw.size;
    CGFloat sc = MAX(w / MAX(1.0f, isz.width), h / MAX(1.0f, isz.height));
    CGFloat dw = isz.width * sc, dh = isz.height * sc;
    [raw drawInRect:CGRectMake((w - dw) * 0.5f, (h - dh) * 0.5f, dw, dh)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

- (NSString *)canonicalPhotoPathForMessage:(MGMessageItem *)msg {
    if (!msg || msg.mediaType != 1 || msg.photoId == 0) return nil;
    return [_photosDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld.jpg", (long long)msg.photoId]];
}

- (NSString *)cachedPhotoPathForMessage:(MGMessageItem *)msg {
    if (!msg || msg.mediaType != 1 || msg.photoId == 0) return nil;
    NSNumber *pidKey = [NSNumber numberWithLongLong:msg.photoId];
    NSString *cachedPath = [_photoPathCache objectForKey:pidKey];
    if (cachedPath) return cachedPath;

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *canon = [self canonicalPhotoPathForMessage:msg];
    NSString *resolved = nil;
    if (canon && [fm fileExistsAtPath:canon]) {
        resolved = canon;
    } else {
        NSString *thumb = msg.photoThumbType.length ? msg.photoThumbType : @"x";
        NSString *typed = [_photosDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld_%@.jpg", (long long)msg.photoId, thumb]];
        if ([fm fileExistsAtPath:typed]) {
            resolved = typed;
        } else if (_oldCachesDir.length) {
            NSString *oldDir = [_oldCachesDir stringByAppendingPathComponent:@"photos"];
            NSString *oldCanon = [oldDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld.jpg", (long long)msg.photoId]];
            NSString *oldTyped = [oldDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld_%@.jpg", (long long)msg.photoId, thumb]];
            if ([fm fileExistsAtPath:oldCanon]) resolved = oldCanon;
            else if ([fm fileExistsAtPath:oldTyped]) resolved = oldTyped;
        }
    }
    NSString *outPath = resolved ? resolved : canon;
    if (outPath) [_photoPathCache setObject:outPath forKey:pidKey];
    return outPath;
}

- (BOOL)isPhotoCachedForMessage:(MGMessageItem *)msg {
    if (!msg || msg.mediaType != 1 || msg.photoId == 0) return NO;
    NSNumber *key = [NSNumber numberWithLongLong:msg.photoId];
    if ([_cachedPhotoIds containsObject:key]) return YES;
    NSString *path = [self cachedPhotoPathForMessage:msg];
    if (path) {
        if ([_missingDiskPaths containsObject:path]) return NO;
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
        if (attrs && [attrs fileSize] > 64) {
            [_cachedPhotoIds addObject:key];
            [_missingDiskPaths removeObject:path];
            return YES;
        }
        [_missingDiskPaths addObject:path];
    }
    return NO;
}

- (UIImage *)cachedFullPhotoImageForMessage:(MGMessageItem *)msg {
    if (!msg || msg.mediaType != 1 || msg.photoId == 0) return nil;
    return [_fullPhotoMemCache objectForKey:[NSNumber numberWithLongLong:msg.photoId]];
}

- (void)cacheFullPhotoImage:(UIImage *)image forPhotoId:(int64_t)photoId {
    if (!image || photoId == 0) return;
    [_fullPhotoMemCache setObject:image forKey:[NSNumber numberWithLongLong:photoId]];
}

- (NSString *)cachedGridPhotoPathForMessage:(MGMessageItem *)msg {
    if (!msg || msg.mediaType != 1 || msg.photoId == 0) return nil;
    return [_thumbsDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld_gm.jpg", (long long)msg.photoId]];
}

- (void)setMediaDecodeSuspended:(BOOL)suspended {
    _mediaDecodeSuspended = suspended;
}

- (UIImage *)strippedBlurForMessage:(MGMessageItem *)msg size:(CGSize)size topR:(CGFloat)topR botR:(CGFloat)botR {
    if (!msg || msg.strippedThumb.length < 4) return nil;
    int64_t mid = (msg.mediaType == 1) ? msg.photoId : msg.docId;
    BOOL isPhoto = (msg.mediaType == 1);
    int kw = (int)size.width, kh = (int)size.height;
    int ktr = (int)topR, kbr = (int)botR;
    static BOOL sSbValid = NO, sSbPhoto = NO;
    static int64_t sSbMid = 0;
    static int sSbW = 0, sSbH = 0, sSbTR = 0, sSbBR = 0;
    static UIImage *sSbImg = nil;
    if (sSbValid && sSbPhoto == isPhoto && sSbMid == mid && sSbW == kw && sSbH == kh &&
        sSbTR == ktr && sSbBR == kbr && sSbImg) {
        return sSbImg;
    }
    NSString *key = [NSString stringWithFormat:@"sb_%c_%lld_%d_%d_%.0f_%.0f",
                     (isPhoto ? 'p' : 'd'), (long long)mid,
                     kw, kh, topR, botR];
    UIImage *hit = [_photoImageCache objectForKey:key];
    if (hit) {
        sSbValid = YES; sSbPhoto = isPhoto; sSbMid = mid; sSbW = kw; sSbH = kh;
        sSbTR = ktr; sSbBR = kbr;
        [sSbImg release];
        sSbImg = [hit retain];
        return hit;
    }
    if (_mediaDecodeSuspended) return nil;
    if ([_decodingImageKeys containsObject:key]) return nil;
    [_decodingImageKeys addObject:key];
    NSData *stripped = [msg.strippedThumb retain];
    dispatch_async(_decodeQueue, ^{
        UIImage *img = MGRenderStrippedBlur(stripped, size, topR, botR);
        if (img) [_photoImageCache setObject:img forKey:key];
        [stripped release];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_decodingImageKeys removeObject:key];
            if (img) {
                NSString *noteName = isPhoto ? MGSessionPhotoDidDownloadNotification : MGSessionDocumentDidDownloadNotification;
                [[NSNotificationCenter defaultCenter] postNotificationName:noteName
                                                                    object:[NSNumber numberWithLongLong:mid]];
            }
        });
    });
    return nil;
}

- (UIImage *)cachedTileImageForMessage:(MGMessageItem *)msg size:(CGSize)size {
    if (!msg || size.width < 4.0f || size.height < 4.0f) return nil;
    BOOL isPhoto = (msg.mediaType == 1 && msg.photoId != 0);
    if (!isPhoto && msg.docId == 0) return nil;
    int64_t mid = isPhoto ? msg.photoId : msg.docId;
    int kw = (int)size.width, kh = (int)size.height;
    static BOOL sTlValid = NO, sTlPhoto = NO;
    static int64_t sTlMid = 0;
    static int sTlW = 0, sTlH = 0;
    static UIImage *sTlImg = nil;
    if (sTlValid && sTlPhoto == isPhoto && sTlMid == mid && sTlW == kw && sTlH == kh && sTlImg) {
        return sTlImg;
    }
    NSString *key = [NSString stringWithFormat:@"tl_%c_%lld_%d_%d", isPhoto ? 'p' : 'd',
                     (long long)mid, kw, kh];
    UIImage *cached = [_photoImageCache objectForKey:key];
    if (cached) {
        sTlValid = YES; sTlPhoto = isPhoto; sTlMid = mid; sTlW = kw; sTlH = kh;
        [sTlImg release];
        sTlImg = [cached retain];
        return cached;
    }

    NSString *path = isPhoto ? [self cachedGridPhotoPathForMessage:msg] : [self cachedThumbPathForMessage:msg];
    NSString *fullPath = isPhoto ? [self cachedPhotoPathForMessage:msg] : nil;
    BOOL hasTile = (path && !([_missingDiskPaths containsObject:path]));
    BOOL hasFull = (fullPath && !([_missingDiskPaths containsObject:fullPath]));
    if (!_mediaDecodeSuspended && (hasTile || hasFull) && ![_decodingImageKeys containsObject:key]) {
        [_decodingImageKeys addObject:key];
        dispatch_async(_decodeQueue, ^{
            NSString *usePath = nil;
            if (path && [[NSFileManager defaultManager] fileExistsAtPath:path]) usePath = path;
            else if (fullPath && [[NSFileManager defaultManager] fileExistsAtPath:fullPath]) usePath = fullPath;
            UIImage *tile = usePath ? MGRenderRoundedImageFromPath(usePath, size, 2.0f, 2.0f, NO) : nil;
            if (tile) [_photoImageCache setObject:tile forKey:key];
            dispatch_async(dispatch_get_main_queue(), ^{
                [_decodingImageKeys removeObject:key];
                if (!usePath) {
                    if (path) [_missingDiskPaths addObject:path];
                    if (fullPath) [_missingDiskPaths addObject:fullPath];
                } else if (tile) {
                    NSString *noteName = isPhoto ? MGSessionPhotoDidDownloadNotification : MGSessionDocumentDidDownloadNotification;
                    [[NSNotificationCenter defaultCenter] postNotificationName:noteName
                                                                        object:[NSNumber numberWithLongLong:mid]];
                }
            });
        });
    }
    return [self strippedBlurForMessage:msg size:size topR:2.0f botR:2.0f];
}

- (UIImage *)cachedPhotoImageForMessage:(MGMessageItem *)msg size:(CGSize)size hasCaption:(BOOL)hasCaption {
    if (!msg || msg.mediaType != 1 || msg.photoId == 0 || size.width < 4.0f || size.height < 4.0f) return nil;
    int kw = (int)size.width, kh = (int)size.height;
    static BOOL sPcValid = NO;
    static int64_t sPcPhotoId = 0;
    static int sPcW = 0, sPcH = 0;
    static BOOL sPcCap = NO;
    static UIImage *sPcImg = nil;
    if (sPcValid && sPcPhotoId == msg.photoId && sPcW == kw && sPcH == kh &&
        sPcCap == hasCaption && sPcImg) {
        return sPcImg;
    }
    NSString *key = [NSString stringWithFormat:@"%lld_%d_%d_%d", (long long)msg.photoId, kw, kh, hasCaption ? 1 : 0];
    UIImage *cached = [_photoImageCache objectForKey:key];
    if (cached) {
        sPcValid = YES; sPcPhotoId = msg.photoId; sPcW = kw; sPcH = kh; sPcCap = hasCaption;
        [sPcImg release];
        sPcImg = [cached retain];
        return cached;
    }

    NSString *path = [self cachedPhotoPathForMessage:msg];
    CGFloat botR = hasCaption ? 4.0f : 15.0f;
    if (!_mediaDecodeSuspended && path && ![_missingDiskPaths containsObject:path] && ![_decodingImageKeys containsObject:key]) {
        [_decodingImageKeys addObject:key];
        int64_t pid = msg.photoId;
        dispatch_async(_decodeQueue, ^{
            BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:path];
            UIImage *rounded = exists ? MGRenderRoundedImageFromPath(path, size, 15.0f, botR, NO) : nil;
            if (rounded) [_photoImageCache setObject:rounded forKey:key];
            dispatch_async(dispatch_get_main_queue(), ^{
                [_decodingImageKeys removeObject:key];
                if (!exists) {
                    [_missingDiskPaths addObject:path];
                } else if (rounded) {
                    [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionPhotoDidDownloadNotification
                                                                        object:[NSNumber numberWithLongLong:pid]];
                }
            });
        });
    }
    return [self strippedBlurForMessage:msg size:size topR:15.0f botR:botR];
}

- (BOOL)refreshFileRefForMessageLocked:(MGMessageItem *)m {
    if (!_client || !_store || !m || m.peerId == 0 || m.msgId <= 0) return NO;
    mg_dialog_record d;
    memset(&d, 0, sizeof(d));
    if (mg_store_get_dialog(_store, m.peerId, &d) != MG_OK) return NO;
    mg_message_record fresh;
    memset(&fresh, 0, sizeof(fresh));
    if (mg_client_refresh_message_media(_client, m.peerId, d.peer_type, d.access_hash,
                                        m.msgId, &fresh, NULL, 0) != MG_OK) {
        return NO;
    }
    BOOL updated = NO;
    if (fresh.doc_id != 0 && fresh.doc_file_ref_len > 0) {
        m.docAccessHash = fresh.doc_access_hash;
        m.docDcId = fresh.doc_dc_id;
        m.docFileRef = [NSData dataWithBytes:fresh.doc_file_ref length:fresh.doc_file_ref_len];
        updated = YES;
    }
    if (fresh.photo_id != 0 && fresh.photo_file_ref_len > 0) {
        m.photoAccessHash = fresh.photo_access_hash;
        m.photoDcId = fresh.photo_dc_id;
        m.photoFileRef = [NSData dataWithBytes:fresh.photo_file_ref length:fresh.photo_file_ref_len];
        updated = YES;
    }
    return updated;
}

- (void)downloadGridTileForMessage:(MGMessageItem *)msg {
    if (!msg) return;
    if (msg.mediaType != 1) {
        if (!msg.thumbFailed) [self downloadThumbForMessage:msg completion:nil];
        return;
    }
    if (msg.photoId == 0) return;
    NSString *gridPath = [self cachedGridPhotoPathForMessage:msg];
    NSString *fullPath = [self cachedPhotoPathForMessage:msg];
    if ((gridPath && [[NSFileManager defaultManager] fileExistsAtPath:gridPath]) ||
        (fullPath && [[NSFileManager defaultManager] fileExistsAtPath:fullPath])) {
        return;
    }
    NSNumber *key = [NSNumber numberWithLongLong:(msg.photoId ^ 0x474dLL)];
    if ([_downloadingPhotos containsObject:key]) return;
    [_downloadingPhotos addObject:key];

    MGMessageItem *m = [msg retain];
    NSUInteger qSlot = (_thumbQueueIdx++) & 3u;
    int cSlot = (int)(3u + qSlot);
    dispatch_async(_thumbQueues[qSlot], ^{
        char err[128] = {0};
        const uint8_t *fref = (const uint8_t *)m.photoFileRef.bytes;
        size_t flen = m.photoFileRef.length;
        mg_status st = MG_E_IO;
        BOOL refreshedRef = NO;
        for (NSString *t in [NSArray arrayWithObjects:@"m", @"s", @"x", nil]) {
            st = mg_client_download_photo_slot(_client, m.photoId, m.photoAccessHash, m.photoDcId,
                                               fref, flen, [t UTF8String], cSlot,
                                               [gridPath UTF8String], err, sizeof(err));
            if (st != MG_OK && !refreshedRef && strstr(err, "FILE_REFERENCE")) {
                refreshedRef = YES;
                if ([self refreshFileRefForMessageLocked:m]) {
                    fref = (const uint8_t *)m.photoFileRef.bytes;
                    flen = m.photoFileRef.length;
                    st = mg_client_download_photo_slot(_client, m.photoId, m.photoAccessHash, m.photoDcId,
                                                       fref, flen, [t UTF8String], cSlot,
                                                       [gridPath UTF8String], err, sizeof(err));
                }
            }
            if (st != MG_OK) continue;
            NSData *probe = [NSData dataWithContentsOfFile:gridPath];
            const uint8_t *b = (const uint8_t *)probe.bytes;
            BOOL okImage = (probe.length > 8 &&
                            ((b[0] == 0xFF && b[1] == 0xD8) ||
                             (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47)));
            if (okImage) break;
            [[NSFileManager defaultManager] removeItemAtPath:gridPath error:NULL];
            st = MG_E_FORMAT;
        }
        int64_t pid = m.photoId;
        [m release];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_downloadingPhotos removeObject:key];
            if (st == MG_OK && gridPath) {
                [_missingDiskPaths removeObject:gridPath];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionPhotoDidDownloadNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
            }
        });
    });
}

- (void)downloadPhotoForMessage:(MGMessageItem *)msg completion:(void (^)(NSString *filePath))completion {
    MGMessageItem *m = [msg retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!m || m.mediaType != 1 || m.photoId == 0) {
        [m release];
        if (cb) cb(nil);
        return;
    }
    if ([self isPhotoCachedForMessage:m]) {
        NSString *existing = [self cachedPhotoPathForMessage:m];
        [m release];
        if (cb) cb(existing);
        return;
    }
    NSString *path = [self canonicalPhotoPathForMessage:m];
    NSNumber *key = [NSNumber numberWithLongLong:m.photoId];
    if ([_downloadingPhotos containsObject:key]) {
        [m release];
        return;
    }
    [_downloadingPhotos addObject:key];

    NSUInteger qSlot = (_thumbQueueIdx++) & 3u;
    int cSlot = (int)(3u + qSlot);
    dispatch_async(_thumbQueues[qSlot], ^{
        if (path && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
            int64_t pid = m.photoId;
            [m release];
            dispatch_async(dispatch_get_main_queue(), ^{
                [_downloadingPhotos removeObject:key];
                [_cachedPhotoIds addObject:key];
                [_photoPathCache removeObjectForKey:key];
                if (path) [_missingDiskPaths removeObject:path];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionPhotoDidDownloadNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
                if (cb) cb(path);
            });
            return;
        }
        char err[128] = {0};
        const uint8_t *fref = (const uint8_t *)m.photoFileRef.bytes;
        size_t flen = m.photoFileRef.length;
        NSMutableArray *types = [NSMutableArray array];
        if (m.photoThumbType.length) [types addObject:m.photoThumbType];
        for (NSString *t in [NSArray arrayWithObjects:@"x", @"y", @"w", @"m", @"s", @"a", @"c", nil]) {
            if (![types containsObject:t]) [types addObject:t];
        }
        mg_status st = MG_E_IO;
        BOOL refreshedRef = NO;
        for (NSString *t in types) {
            st = mg_client_download_photo_slot(_client,
                                               m.photoId,
                                               m.photoAccessHash,
                                               m.photoDcId,
                                               fref,
                                               flen,
                                               [t UTF8String],
                                               cSlot,
                                               [path UTF8String],
                                               err,
                                               sizeof(err));
            if (st != MG_OK && !refreshedRef && strstr(err, "FILE_REFERENCE")) {
                refreshedRef = YES;
                if ([self refreshFileRefForMessageLocked:m]) {
                    fref = (const uint8_t *)m.photoFileRef.bytes;
                    flen = m.photoFileRef.length;
                    st = mg_client_download_photo_slot(_client, m.photoId, m.photoAccessHash, m.photoDcId,
                                                       fref, flen, [t UTF8String], cSlot, [path UTF8String], err, sizeof(err));
                }
            }
            if (st != MG_OK) continue;
            NSData *probe = [NSData dataWithContentsOfFile:path];
            const uint8_t *b = (const uint8_t *)probe.bytes;
            BOOL okImage = (probe.length > 8 &&
                            ((b[0] == 0xFF && b[1] == 0xD8) ||
                             (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47)));
            if (okImage) break;
            [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
            st = MG_E_FORMAT;
        }
        int64_t pid = m.photoId;
        [m release];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_downloadingPhotos removeObject:key];
            if (st == MG_OK) {
                [_cachedPhotoIds addObject:key];
                [_photoPathCache removeObjectForKey:key];
                if (path) [_missingDiskPaths removeObject:path];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionPhotoDidDownloadNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
                if (cb) cb(path);
            } else {
                if (cb) cb(nil);
            }
        });
    });
}

- (NSString *)cachedThumbPathForMessage:(MGMessageItem *)msg {
    if (!msg || msg.docId == 0) return nil;
    NSNumber *didKey = [NSNumber numberWithLongLong:msg.docId];
    NSString *cached = [_thumbPathCache objectForKey:didKey];
    if (cached) return cached;
    NSString *thumb = msg.docThumbType.length ? msg.docThumbType : @"s";
    NSString *path = [_thumbsDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld_%@.jpg", (long long)msg.docId, thumb]];
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        /* Also check legacy / alternate thumb suffixes so disk cache survives across metadata reloads */
        NSString *alt = nil;
        NSArray *cands = [NSArray arrayWithObjects:@"s", @"m", @"x", @"a", nil];
        for (NSString *t in cands) {
            if ([t isEqualToString:thumb]) continue;
            NSString *p = [_thumbsDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld_%@.jpg", (long long)msg.docId, t]];
            if ([[NSFileManager defaultManager] fileExistsAtPath:p]) { alt = p; break; }
        }
        if (alt) path = alt;
    }
    if (path) {
        if (_thumbPathCache.count > 256) [_thumbPathCache removeAllObjects];
        [_thumbPathCache setObject:path forKey:didKey];
    }
    return path;
}

- (BOOL)hasDiskThumbForMessage:(MGMessageItem *)msg {
    NSString *path = [self cachedThumbPathForMessage:msg];
    if (!path.length || [_missingDiskPaths containsObject:path]) return NO;
    return [[NSFileManager defaultManager] fileExistsAtPath:path];
}

+ (UIImage *)decodeImageAtPath:(NSString *)path {
    return MGLoadImageAtPath(path);
}

static UIImage *MGRenderPanelThumbFromPath(NSString *path, CGSize size, BOOL isGif) {
    if (!path.length || size.width < 4.0f || size.height < 4.0f) return nil;
    UIImage *raw = nil;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data.length) return nil;
    if (data.length > 12) {
        const uint8_t *b = (const uint8_t *)data.bytes;
        if (b[0] == 'R' && b[1] == 'I' && b[2] == 'F' && b[3] == 'F' &&
            b[8] == 'W' && b[9] == 'E' && b[10] == 'B' && b[11] == 'P') {
            WebPDecoderConfig config;
            if (WebPInitDecoderConfig(&config)) {
                if (WebPGetFeatures(b, data.length, &config.input) == VP8_STATUS_OK &&
                    config.input.width > 0 && config.input.height > 0) {
                    CGFloat sc = [UIScreen mainScreen].scale;
                    if (sc < 1.0f) sc = 1.0f;
                    int targetW = (int)ceilf((float)(size.width * sc));
                    int targetH = (int)ceilf((float)(size.height * sc));
                    int origW = config.input.width;
                    int origH = config.input.height;
                    if (origW > targetW && origH > targetH && targetW > 8 && targetH > 8) {
                        float rx = (float)targetW / (float)origW;
                        float ry = (float)targetH / (float)origH;
                        float r = (rx < ry) ? rx : ry;
                        int sw = MAX(8, (int)(origW * r));
                        int sh = MAX(8, (int)(origH * r));
                        config.options.use_scaling = 1;
                        config.options.scaled_width = sw;
                        config.options.scaled_height = sh;
                    }
                    config.output.colorspace = MODE_RGBA;
                    if (WebPDecode(b, data.length, &config) == VP8_STATUS_OK) {
                        int dw = config.output.width;
                        int dh = config.output.height;
                        uint8_t *rgba = config.output.u.RGBA.rgba;
                        size_t bufSz = config.output.u.RGBA.size;
                        if (rgba && dw > 0 && dh > 0) {
                            /* Transfer ownership via WebPFreeDecBuffer? Copy tight buffer or retain? WebPData lives in config.output.
                               Copy only small scaled bitmap into CGDataProvider with free(), then free config buffer immediately. */
                            uint8_t *copy = (uint8_t *)malloc(bufSz);
                            if (copy) {
                                memcpy(copy, rgba, bufSz);
                                CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
                                CGDataProviderRef prov = CGDataProviderCreateWithData(NULL, copy, bufSz, (CGDataProviderReleaseDataCallback)free);
                                CGImageRef cg = CGImageCreate((size_t)dw, (size_t)dh, 8, 32, (size_t)config.output.u.RGBA.stride, cs,
                                                              kCGBitmapByteOrderDefault | kCGImageAlphaLast,
                                                              prov, NULL, false, kCGRenderingIntentDefault);
                                CGDataProviderRelease(prov);
                                CGColorSpaceRelease(cs);
                                if (cg) {
                                    raw = [UIImage imageWithCGImage:cg scale:sc orientation:UIImageOrientationUp];
                                    CGImageRelease(cg);
                                }
                            }
                        }
                    }
                    WebPFreeDecBuffer(&config.output);
                }
            }
        }
    }
    if (!raw) {
        /* ImageIO thumbnail decoding avoids allocating full-size backing store in RAM */
        CGFloat sc = [UIScreen mainScreen].scale;
        if (sc < 1.0f) sc = 1.0f;
        int maxPx = (int)ceilf((float)(MAX(size.width, size.height) * sc));
        if (maxPx < 32) maxPx = 32;
        CGImageSourceRef src = CGImageSourceCreateWithData((CFDataRef)data, NULL);
        if (src) {
            NSDictionary *opts = [NSDictionary dictionaryWithObjectsAndKeys:
                                  [NSNumber numberWithBool:YES], (id)kCGImageSourceCreateThumbnailFromImageAlways,
                                  [NSNumber numberWithBool:YES], (id)kCGImageSourceCreateThumbnailWithTransform,
                                  [NSNumber numberWithInt:maxPx], (id)kCGImageSourceThumbnailMaxPixelSize, nil];
            CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (CFDictionaryRef)opts);
            CFRelease(src);
            if (cg) {
                raw = [UIImage imageWithCGImage:cg scale:sc orientation:UIImageOrientationUp];
                CGImageRelease(cg);
            }
        }
        if (!raw) raw = [UIImage imageWithData:data];
    }
    if (!raw) return nil;
    if (!isGif) return raw; /* For stickers, scaled CGImage already fits without extra UIGraphics buffer */

    /* For GIF cells, render crisp aspect-fill thumbnail matching panel slot */
    UIGraphicsBeginImageContextWithOptions(size, YES, [UIScreen mainScreen].scale);
    CGSize isz = raw.size;
    CGFloat sc = MAX(size.width / MAX(1.0f, isz.width), size.height / MAX(1.0f, isz.height));
    CGFloat dw = isz.width * sc;
    CGFloat dh = isz.height * sc;
    [raw drawInRect:CGRectMake((size.width - dw) * 0.5f, (size.height - dh) * 0.5f, dw, dh)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out ? out : raw;
}

- (UIImage *)cachedPanelThumbForMessage:(MGMessageItem *)msg size:(CGSize)size isBlur:(BOOL *)outIsBlur {
    if (outIsBlur) *outIsBlur = NO;
    if (!msg || msg.docId == 0 || size.width < 4.0f || size.height < 4.0f) return nil;
    BOOL isGif = (msg.mediaType == 5 || msg.docIsGif);
    NSString *path = [self cachedThumbPathForMessage:msg];
    if (path && ![_missingDiskPaths containsObject:path] && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
        return MGRenderPanelThumbFromPath(path, size, isGif);
    }
    if (isGif && msg.strippedThumb.length >= 4) {
        UIImage *blur = MGRenderStrippedBlur(msg.strippedThumb, size, 8.0f, 8.0f);
        if (blur) {
            if (outIsBlur) *outIsBlur = YES;
            return blur;
        }
    }
    return nil;
}

- (UIImage *)cachedThumbImageForMessage:(MGMessageItem *)msg size:(CGSize)size hasCaption:(BOOL)hasCaption {
    if (!msg) return nil;
    if (msg.mediaType == 1) return [self cachedPhotoImageForMessage:msg size:size hasCaption:hasCaption];
    if (msg.docId == 0 || size.width < 4.0f || size.height < 4.0f) return nil;
    int kw = (int)size.width, kh = (int)size.height;
    static BOOL sDtValid = NO;
    static int64_t sDtDocId = 0;
    static int sDtW = 0, sDtH = 0;
    static BOOL sDtCap = NO;
    static UIImage *sDtImg = nil;
    if (sDtValid && sDtDocId == msg.docId && sDtW == kw && sDtH == kh &&
        sDtCap == hasCaption && sDtImg) {
        return sDtImg;
    }
    NSString *key = [NSString stringWithFormat:@"d_%lld_%d_%d_%d", (long long)msg.docId, kw, kh, hasCaption ? 1 : 0];
    UIImage *cached = [_photoImageCache objectForKey:key];
    if (cached) {
        sDtValid = YES; sDtDocId = msg.docId; sDtW = kw; sDtH = kh; sDtCap = hasCaption;
        [sDtImg release];
        sDtImg = [cached retain];
        return cached;
    }

    NSString *path = [self cachedThumbPathForMessage:msg];
    CGFloat botR = hasCaption ? 4.0f : 15.0f;
    BOOL isSticker = (msg.mediaType == 4);
    if (!_mediaDecodeSuspended && path && ![_missingDiskPaths containsObject:path] && ![_decodingImageKeys containsObject:key]) {
        [_decodingImageKeys addObject:key];
        int64_t did = msg.docId;
        dispatch_async(_decodeQueue, ^{
            BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:path];
            UIImage *out = exists ? MGRenderRoundedImageFromPath(path, size, 15.0f, botR, isSticker) : nil;
            if (out) [_photoImageCache setObject:out forKey:key];
            dispatch_async(dispatch_get_main_queue(), ^{
                [_decodingImageKeys removeObject:key];
                if (!exists) {
                    [_missingDiskPaths addObject:path];
                } else if (out) {
                    [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionDocumentDidDownloadNotification
                                                                        object:[NSNumber numberWithLongLong:did]];
                }
            });
        });
    }
    return isSticker ? nil : [self strippedBlurForMessage:msg size:size topR:15.0f botR:botR];
}

static UIImage *MGFirstFrameFromMediaFile(NSString *path) {
    if (!path.length) return nil;
    NSString *ext = [[path pathExtension] lowercaseString];
    if ([ext isEqualToString:@"mp4"] || [ext isEqualToString:@"mov"] ||
        [ext isEqualToString:@"m4v"] || [ext isEqualToString:@"3gp"]) {
        AVAsset *asset = [AVAsset assetWithURL:[NSURL fileURLWithPath:path]];
        if (!asset) return nil;
        AVAssetImageGenerator *gen = [[AVAssetImageGenerator alloc] initWithAsset:asset];
        gen.appliesPreferredTrackTransform = YES;
        gen.maximumSize = CGSizeMake(360.0f, 360.0f);
        if ([gen respondsToSelector:@selector(setRequestedTimeToleranceBefore:)]) {
            gen.requestedTimeToleranceBefore = kCMTimeZero;
            gen.requestedTimeToleranceAfter = kCMTimePositiveInfinity;
        }
        CGImageRef cg = [gen copyCGImageAtTime:CMTimeMake(0, 600) actualTime:NULL error:NULL];
        if (!cg) {
            cg = [gen copyCGImageAtTime:CMTimeMakeWithSeconds(0.1, 600) actualTime:NULL error:NULL];
        }
        if (!cg && [gen respondsToSelector:@selector(setRequestedTimeToleranceBefore:)]) {
            gen.requestedTimeToleranceBefore = kCMTimePositiveInfinity;
            cg = [gen copyCGImageAtTime:CMTimeMake(0, 600) actualTime:NULL error:NULL];
        }
        [gen release];
        if (!cg) return nil;
        UIImage *img = [UIImage imageWithCGImage:cg];
        CGImageRelease(cg);
        return img;
    }
    CGImageSourceRef src = CGImageSourceCreateWithURL((CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!src) return nil;
    NSDictionary *opts = [NSDictionary dictionaryWithObjectsAndKeys:
                          [NSNumber numberWithBool:YES], (id)kCGImageSourceCreateThumbnailFromImageAlways,
                          [NSNumber numberWithInt:360], (id)kCGImageSourceThumbnailMaxPixelSize, nil];
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (CFDictionaryRef)opts);
    CFRelease(src);
    if (!cg) return nil;
    UIImage *img = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return img;
}

- (void)downloadThumbForMessage:(MGMessageItem *)msg completion:(void (^)(NSString *filePath))completion {
    MGMessageItem *m = [msg retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!m || m.docId == 0) {
        [m release];
        if (cb) cb(nil);
        return;
    }
    NSString *path = [self cachedThumbPathForMessage:m];
    if (cb && path && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [m release];
        cb(path);
        return;
    }
    NSNumber *key = [NSNumber numberWithLongLong:m.docId];
    if ([_downloadingThumbs containsObject:key]) {
        [m release];
        return;
    }
    [_downloadingThumbs addObject:key];
    NSUInteger qSlot = (_thumbQueueIdx++) & 3u;
    int cSlot = (int)(3u + qSlot);
    dispatch_async(_thumbQueues[qSlot], ^{
        if (path && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
            int64_t did = m.docId;
            [m release];
            dispatch_async(dispatch_get_main_queue(), ^{
                [_downloadingThumbs removeObject:key];
                [_missingDiskPaths removeObject:path];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionDocumentDidDownloadNotification
                                                                    object:[NSNumber numberWithLongLong:did]];
                if (cb) cb(path);
            });
            return;
        }
        char err[128] = {0};
        const uint8_t *fref = (const uint8_t *)m.docFileRef.bytes;
        size_t flen = m.docFileRef.length;
        NSMutableArray *types = [NSMutableArray array];
        if (m.docThumbType.length) [types addObject:m.docThumbType];
        for (NSString *t in [NSArray arrayWithObjects:@"m", @"x", @"s", @"a", @"b", @"c", nil]) {
            if (![types containsObject:t]) [types addObject:t];
        }
        mg_status st = MG_E_IO;
        BOOL refreshedRef = NO;
        for (NSString *t in types) {
            st = mg_client_download_document_slot(_client, m.docId, m.docAccessHash, m.docDcId,
                                                  fref, flen, [t UTF8String], cSlot, [path UTF8String], err, sizeof(err));
            if (st != MG_OK && !refreshedRef && strstr(err, "FILE_REFERENCE")) {
                refreshedRef = YES;
                if ([self refreshFileRefForMessageLocked:m]) {
                    fref = (const uint8_t *)m.docFileRef.bytes;
                    flen = m.docFileRef.length;
                    st = mg_client_download_document_slot(_client, m.docId, m.docAccessHash, m.docDcId,
                                                          fref, flen, [t UTF8String], cSlot, [path UTF8String], err, sizeof(err));
                }
            }
            if (st != MG_OK) continue;
            NSData *probe = [NSData dataWithContentsOfFile:path];
            const uint8_t *b = (const uint8_t *)probe.bytes;
            BOOL okImage = (probe.length > 12 &&
                            ((b[0] == 0xFF && b[1] == 0xD8) ||
                             (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) ||
                             (b[0] == 'R' && b[1] == 'I' && b[2] == 'F' && b[3] == 'F' &&
                              b[8] == 'W' && b[9] == 'E' && b[10] == 'B' && b[11] == 'P')));
            if (okImage) break;
            [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
            st = MG_E_FORMAT;
        }
        int64_t did = m.docId;
        if (st != MG_OK && m.mediaType == 4) {
            NSString *mime = m.docMime ? [m.docMime lowercaseString] : @"";
            if (!mime.length || [mime isEqualToString:@"image/webp"]) {
                st = mg_client_download_document(_client, m.docId, m.docAccessHash, m.docDcId,
                                                 fref, flen, "", [path UTF8String], err, sizeof(err));
                if (st == MG_OK) {
                    NSData *probe = [NSData dataWithContentsOfFile:path];
                    const uint8_t *b = (const uint8_t *)probe.bytes;
                    BOOL okWebp = (probe.length > 12 &&
                                   b[0] == 'R' && b[1] == 'I' && b[2] == 'F' && b[3] == 'F' &&
                                   b[8] == 'W' && b[9] == 'E' && b[10] == 'B' && b[11] == 'P');
                    if (!okWebp) {
                        [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
                        st = MG_E_FORMAT;
                    }
                }
            } else if ([mime isEqualToString:@"application/x-tgsticker"]) {
                NSString *docPath = [self cachedDocumentPathForMessage:m];
                if (docPath && ![[NSFileManager defaultManager] fileExistsAtPath:docPath]) {
                    mg_client_download_document(_client, m.docId, m.docAccessHash, m.docDcId,
                                                fref, flen, "", [docPath UTF8String], err, sizeof(err));
                }
                if (docPath && [[NSFileManager defaultManager] fileExistsAtPath:docPath]) {
                    NSData *tgs = [NSData dataWithContentsOfFile:docPath];
                    UIImage *frame = tgs.length ? [MGLottieView renderFirstFrameFromTGSData:tgs
                                                                                      size:72.0f
                                                                                  cacheKey:[NSString stringWithFormat:@"stk_%lld", (long long)m.docId]] : nil;
                    NSData *png = frame ? UIImagePNGRepresentation(frame) : nil;
                    if (png.length && [png writeToFile:path atomically:YES]) {
                        st = MG_OK;
                    }
                }
            }
        }
        BOOL canFrame = (m.mediaType == 5 || m.mediaType == 8);
        if (st != MG_OK && canFrame) {
            NSString *docPath = [self cachedDocumentPathForMessage:m];
            if (docPath && ![[NSFileManager defaultManager] fileExistsAtPath:docPath]) {
                mg_client_download_document(_client, m.docId, m.docAccessHash, m.docDcId,
                                            fref, flen, "", [docPath UTF8String], err, sizeof(err));
            }
            if (docPath && [[NSFileManager defaultManager] fileExistsAtPath:docPath]) {
                UIImage *frame = MGFirstFrameFromMediaFile(docPath);
                NSData *jpg = frame ? UIImageJPEGRepresentation(frame, 0.84f) : nil;
                if (jpg.length && [jpg writeToFile:path atomically:YES]) {
                    st = MG_OK;
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [_downloadingThumbs removeObject:key];
            m.thumbFailed = (st != MG_OK);
            if (st == MG_OK) {
                if (path) [_missingDiskPaths removeObject:path];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionDocumentDidDownloadNotification
                                                                    object:[NSNumber numberWithLongLong:did]];
                if (cb) cb(path);
            } else if (cb) {
                cb(nil);
            }
            [m release];
        });
    });
}

static NSString *MGDocumentSafeFileName(NSString *raw) {
    if (!raw.length) return nil;
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:\n\r\t"];
    NSString *s = [[raw componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!s.length) return nil;
    if ([s isEqualToString:@"."] || [s isEqualToString:@".."]) s = [@"_" stringByAppendingString:s];
    if (s.length > 120) {
        NSString *ext = [s pathExtension];
        NSString *base = [s stringByDeletingPathExtension];
        NSUInteger keep = ext.length ? (120u - ext.length - 1u) : 120u;
        if (keep < 8u) keep = 8u;
        if (base.length > keep) base = [base substringToIndex:keep];
        s = ext.length ? [base stringByAppendingPathExtension:ext] : base;
    }
    return s;
}

- (NSString *)documentExtensionForMessage:(MGMessageItem *)msg {
    if (!msg) return @"dat";
    NSString *mime = msg.docMime ? [msg.docMime lowercaseString] : @"";
    NSString *ext = nil;
    if ([mime isEqualToString:@"video/mp4"] || [mime isEqualToString:@"video/x-mp4"]) ext = @"mp4";
    else if ([mime isEqualToString:@"video/quicktime"]) ext = @"mov";
    else if ([mime isEqualToString:@"video/x-m4v"]) ext = @"m4v";
    else if ([mime isEqualToString:@"video/3gpp"]) ext = @"3gp";
    else if ([mime isEqualToString:@"image/gif"]) ext = @"gif";
    else if ([mime isEqualToString:@"image/jpeg"]) ext = @"jpg";
    else if ([mime isEqualToString:@"image/png"]) ext = @"png";
    else if ([mime isEqualToString:@"audio/mpeg"]) ext = @"mp3";
    else if ([mime isEqualToString:@"audio/mp4"] || [mime isEqualToString:@"audio/aac"] || [mime isEqualToString:@"audio/x-m4a"]) ext = @"m4a";
    else if ([mime isEqualToString:@"audio/ogg"]) ext = @"ogg";
    else if ([mime isEqualToString:@"application/pdf"]) ext = @"pdf";
    else if ([mime isEqualToString:@"application/zip"]) ext = @"zip";
    else if ([mime isEqualToString:@"application/x-tgsticker"]) ext = @"tgs";

    if (!ext.length) {
        NSString *name = msg.docFileName.length ? msg.docFileName : @"file";
        ext = [[name pathExtension] lowercaseString];
    }
    if (!ext.length) {
        if (msg.docIsSticker) ext = @"webp";
        else if (msg.docIsGif) ext = @"mp4";
        else if (msg.mediaType == 1) ext = @"jpg";
        else if (msg.mediaType == 2 || msg.mediaType == 8) ext = @"mp4";
        else if (msg.mediaType == 6) ext = @"ogg";
        else if (msg.mediaType == 7) ext = @"mp3";
        else ext = @"dat";
    }
    return ext;
}

- (BOOL)documentBelongsInUserFiles:(MGMessageItem *)msg {
    return (msg && msg.mediaType == 3);
}

- (NSString *)documentDirectoryForMessage:(MGMessageItem *)msg {
    if (!msg) return _filesCacheDir;
    if (msg.mediaType == 2 || msg.mediaType == 5 || msg.mediaType == 8 || msg.docIsGif) return _videosCacheDir;
    if (msg.mediaType == 6 || msg.mediaType == 7) return _audioCacheDir;
    if (msg.mediaType == 4 || msg.docIsSticker) return _stickersCacheDir;
    return _filesCacheDir;
}

- (NSString *)documentFileNameForMessage:(MGMessageItem *)msg {
    if (!msg || msg.docId == 0) return nil;
    NSNumber *didKey = [NSNumber numberWithLongLong:msg.docId];
    NSString *cachedName = [_docNameCache objectForKey:didKey];
    if (cachedName.length) return cachedName;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSString *key = [NSString stringWithFormat:@"mg.docfn.%lld", (long long)msg.docId];
    NSString *saved = [ud stringForKey:key];
    if (saved.length) {
        [_docNameCache setObject:saved forKey:didKey];
        return saved;
    }

    NSString *name = msg.docFileName.length ? [msg.docFileName lastPathComponent] : nil;
    name = MGDocumentSafeFileName(name);
    NSString *ext = [self documentExtensionForMessage:msg];
    if (!name.length) {
        NSString *base = (msg.mediaType == 7) ? @"audio" : @"file";
        name = ext.length ? [base stringByAppendingPathExtension:ext] : base;
    } else if (![[name pathExtension] length] && ext.length) {
        name = [name stringByAppendingPathExtension:ext];
    }

    NSString *dir = [self documentDirectoryForMessage:msg];
    NSString *ownerPrefix = [self documentBelongsInUserFiles:msg] ? @"mg.docowner.files." : @"mg.docowner.cache.";
    NSString *candidate = name;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSInteger suffix = 2;
    for (;;) {
        NSString *ownerKey = [NSString stringWithFormat:@"%@%@", ownerPrefix, [candidate lowercaseString]];
        NSNumber *owner = [ud objectForKey:ownerKey];
        BOOL exists = [fm fileExistsAtPath:[dir stringByAppendingPathComponent:candidate]];
        if (owner && [owner longLongValue] == msg.docId) break;
        if (!owner && !exists) break;
        NSString *cbase = [name stringByDeletingPathExtension];
        NSString *cext = [name pathExtension];
        candidate = cext.length
            ? [NSString stringWithFormat:@"%@ (%ld).%@", cbase, (long)suffix, cext]
            : [NSString stringWithFormat:@"%@ (%ld)", cbase, (long)suffix];
        suffix++;
        if (suffix > 9999) break;
    }
    [ud setObject:candidate forKey:key];
    [ud setObject:[NSNumber numberWithLongLong:msg.docId]
           forKey:[NSString stringWithFormat:@"%@%@", ownerPrefix, [candidate lowercaseString]]];
    [_docNameCache setObject:candidate forKey:didKey];
    [ud synchronize];
    return candidate;
}

- (NSString *)cachedDocumentPathForMessage:(MGMessageItem *)msg {
    if (!msg || msg.docId == 0) return nil;
    NSNumber *didKey = [NSNumber numberWithLongLong:msg.docId];
    NSString *cachedPath = [_docPathCache objectForKey:didKey];
    if (cachedPath) return cachedPath;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [self documentDirectoryForMessage:msg];
    NSString *ext = [self documentExtensionForMessage:msg];
    NSString *rawName = [NSString stringWithFormat:@"%lld.%@", (long long)msg.docId, ext];
    BOOL humanName = (msg.mediaType == 3 || msg.mediaType == 7);
    NSString *name = humanName ? [self documentFileNameForMessage:msg] : rawName;
    if (!name.length) name = rawName;
    NSString *path = [dir stringByAppendingPathComponent:name];
    NSString *resolved = nil;
    NSDictionary *attrs = [fm attributesOfItemAtPath:path error:NULL];
    if (attrs && [attrs fileSize] > 0) {
        resolved = path;
    } else {
        /* Fallback to legacy Caches/documents or Documents/Files */
        NSArray *fallbacks = [NSArray arrayWithObjects:
                              [_legacyDocsDir stringByAppendingPathComponent:name],
                              [_legacyDocsDir stringByAppendingPathComponent:rawName],
                              [_docsDir stringByAppendingPathComponent:name],
                              [_docsDir stringByAppendingPathComponent:rawName],
                              nil];
        for (NSString *cand in fallbacks) {
            NSDictionary *ca = [fm attributesOfItemAtPath:cand error:NULL];
            if (ca && [ca fileSize] > 0) { resolved = cand; break; }
        }
    }
    NSString *outPath = resolved ? resolved : path;
    if (outPath) [_docPathCache setObject:outPath forKey:didKey];
    return outPath;
}

typedef struct {
    int64_t docId;
    int32_t totalBytes;
    int lastPct;
} MGDocProgCtx;

static void MGDocDownloadProgressCB(int64_t received, void *ctx) {
    MGDocProgCtx *p = (MGDocProgCtx *)ctx;
    if (!p) return;
    float frac = (p->totalBytes > 0) ? MIN(0.99f, (float)received / (float)p->totalBytes) : 0.5f;
    int pct = (int)(frac * 100.0f);
    if (pct == p->lastPct && pct > 0) return;
    p->lastPct = pct;
    int64_t did = p->docId;
    int32_t tot = p->totalBytes;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[MGSession shared] handleDocProgress:[NSDictionary dictionaryWithObjectsAndKeys:
                                               [NSNumber numberWithLongLong:did], @"docId",
                                               [NSNumber numberWithFloat:frac], @"progress",
                                               [NSNumber numberWithLongLong:received], @"received",
                                               [NSNumber numberWithInt:tot], @"total", nil]];
    });
}

- (void)handleDocProgress:(NSDictionary *)info {
    NSNumber *key = [info objectForKey:@"docId"];
    if (!key || ![_downloadingDocs containsObject:key]) return;
    NSNumber *prog = [info objectForKey:@"progress"];
    NSNumber *rec = [info objectForKey:@"received"];
    if (prog) [_docProgressById setObject:prog forKey:key];
    if (rec) [_docReceivedById setObject:rec forKey:key];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionDocumentProgressNotification
                                                        object:key
                                                      userInfo:info];
}

- (void)documentStateForMessage:(MGMessageItem *)msg
                     downloading:(BOOL *)outDl
                          cached:(BOOL *)outCached
                        progress:(float *)outProg
                        received:(int64_t *)outRec {
    BOOL dl = NO, cached = NO;
    float prog = 0.0f;
    int64_t rec = 0;
    if (msg && msg.docId != 0) {
        NSNumber *key = [NSNumber numberWithLongLong:msg.docId];
        dl = [_downloadingDocs containsObject:key];
        if (dl) {
            NSNumber *pv = [_docProgressById objectForKey:key];
            if (pv) prog = [pv floatValue];
            NSNumber *rv = [_docReceivedById objectForKey:key];
            if (rv) rec = [rv longLongValue];
        } else if ([_cachedDocIds containsObject:key]) {
            cached = YES;
        } else {
            NSString *path = [self cachedDocumentPathForMessage:msg];
            if (path && ![_missingDiskPaths containsObject:path]) {
                NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
                if (attrs && [attrs fileSize] > 0) {
                    cached = YES;
                    [_cachedDocIds addObject:key];
                    [_missingDiskPaths removeObject:path];
                } else {
                    [_missingDiskPaths addObject:path];
                }
            }
        }
    }
    if (outDl) *outDl = dl;
    if (outCached) *outCached = cached;
    if (outProg) *outProg = prog;
    if (outRec) *outRec = rec;
}

- (BOOL)isDocumentCachedForMessage:(MGMessageItem *)msg {
    if (!msg || msg.docId == 0) return NO;
    NSNumber *key = [NSNumber numberWithLongLong:msg.docId];
    if ([_cachedDocIds containsObject:key]) return YES;
    NSString *path = [self cachedDocumentPathForMessage:msg];
    if (path) {
        if ([_missingDiskPaths containsObject:path]) return NO;
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
        if (attrs && [attrs fileSize] > 0) {
            [_cachedDocIds addObject:key];
            [_missingDiskPaths removeObject:path];
            return YES;
        }
        [_missingDiskPaths addObject:path];
    }
    return NO;
}

- (BOOL)isDocumentDownloading:(int64_t)docId {
    if (docId == 0) return NO;
    return [_downloadingDocs containsObject:[NSNumber numberWithLongLong:docId]];
}

- (float)downloadProgressForDocument:(int64_t)docId {
    if (docId == 0) return 0.0f;
    NSNumber *v = [_docProgressById objectForKey:[NSNumber numberWithLongLong:docId]];
    return v ? [v floatValue] : 0.0f;
}

- (int64_t)downloadedBytesForDocument:(int64_t)docId {
    if (docId == 0) return 0;
    NSNumber *v = [_docReceivedById objectForKey:[NSNumber numberWithLongLong:docId]];
    return v ? [v longLongValue] : 0;
}

- (void)downloadDocumentForMessage:(MGMessageItem *)msg completion:(void (^)(NSString *filePath))completion {
    void (^cb)(NSString *) = [[completion copy] autorelease];
    [self downloadDocumentForMessage:msg completionWithError:^(NSString *filePath, NSString *error) {
        (void)error;
        if (cb) cb(filePath);
    }];
}

- (void)downloadDocumentForMessage:(MGMessageItem *)msg
               completionWithError:(void (^)(NSString *filePath, NSString *error))completion {
    MGMessageItem *m = [msg retain];
    void (^cb)(NSString *, NSString *) = [[completion copy] autorelease];
    if (!m || m.docId == 0) {
        [m release];
        if (cb) cb(nil, @"Empty document");
        return;
    }
    NSNumber *key = [NSNumber numberWithLongLong:m.docId];
    NSString *path = [self cachedDocumentPathForMessage:m];
    if (path && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [_cachedDocIds addObject:key];
        [m release];
        if (cb) cb(path, nil);
        return;
    }
    if ([_downloadingDocs containsObject:key]) {
        [m release];
        if (cb) cb(nil, nil);
        return;
    }
    [_downloadingDocs addObject:key];
    [_docProgressById setObject:[NSNumber numberWithFloat:0.01f] forKey:key];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionDocumentProgressNotification
                                                        object:key
                                                      userInfo:[NSDictionary dictionaryWithObject:[NSNumber numberWithFloat:0.01f] forKey:@"progress"]];
    dispatch_async(_videoQueue, ^{
        char err[128] = {0};
        const uint8_t *fref = (const uint8_t *)m.docFileRef.bytes;
        size_t flen = m.docFileRef.length;
        MGDocProgCtx pctx;
        pctx.docId = m.docId;
        pctx.totalBytes = m.docSize;
        pctx.lastPct = -1;
        mg_status st = mg_client_download_document_prog(_client, m.docId, m.docAccessHash, m.docDcId,
                                                        fref, flen, "", m.docSize, 1,
                                                        [path UTF8String], MGDocDownloadProgressCB, &pctx,
                                                        err, sizeof(err));
        if (st != MG_OK && strstr(err, "FILE_REFERENCE")) {
            if ([self refreshFileRefForMessageLocked:m]) {
                fref = (const uint8_t *)m.docFileRef.bytes;
                flen = m.docFileRef.length;
                pctx.lastPct = -1;
                st = mg_client_download_document_prog(_client, m.docId, m.docAccessHash, m.docDcId,
                                                      fref, flen, "", m.docSize, 1,
                                                      [path UTF8String], MGDocDownloadProgressCB, &pctx,
                                                      err, sizeof(err));
            }
        }
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        int64_t did = m.docId;
        [m release];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_downloadingDocs removeObject:key];
            [_docProgressById removeObjectForKey:key];
            [_docReceivedById removeObjectForKey:key];
            if (st == MG_OK) {
                [_cachedDocIds addObject:key];
                if (path) [_missingDiskPaths removeObject:path];
                [_stickerTgsMemCache removeObjectForKey:path];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionDocumentDidDownloadNotification
                                                                    object:[NSNumber numberWithLongLong:did]];
                if (cb) cb(path, nil);
            } else {
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionDocumentProgressNotification
                                                                    object:[NSNumber numberWithLongLong:did]];
                if (cb) cb(nil, errStr);
            }
        });
    });
}

- (void)sendDocumentAtPath:(NSString *)path fileName:(NSString *)fileName mimeType:(NSString *)mime
                 mediaKind:(uint8_t)mediaKind width:(int32_t)width height:(int32_t)height
                  duration:(int32_t)duration caption:(NSString *)caption
                  toDialog:(MGDialogItem *)dialog completion:(void (^)(NSString *error))completion {
    NSString *src = [[path copy] autorelease];
    NSString *name = [[fileName copy] autorelease];
    NSString *mimeStr = [[mime copy] autorelease];
    NSString *cap = [[caption copy] autorelease];
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!src.length || !d) {
        [d release];
        if (cb) cb(@"Empty file");
        return;
    }
    NSString *stable = [NSTemporaryDirectory() stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"mg_upload_%u_%@", (unsigned)arc4random(), name.length ? name : @"file"]];

    dispatch_async(_queue, ^{
        if (![[NSFileManager defaultManager] copyItemAtPath:src toPath:stable error:NULL]) {
            [d release];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb(@"Cannot read file");
            });
            return;
        }
        char err[128] = {0};
        mg_update_events ev;
        memset(&ev, 0, sizeof(ev));
        NSData *thumb = MGThumbJPEGForUpload(stable, mediaKind);
        NSDictionary *fattrs = [[NSFileManager defaultManager] attributesOfItemAtPath:stable error:NULL];
        int32_t fsize = (int32_t)MIN((unsigned long long)INT32_MAX, [fattrs fileSize]);
        int32_t tempId = 2000000000 + (++_localMsgSeq);
        NSString *tempThumbPath = thumb.length
            ? [_thumbsDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld_t.jpg", (long long)tempId]]
            : nil;
        if (tempThumbPath) [thumb writeToFile:tempThumbPath atomically:YES];
        {
            mg_message_record m;
            memset(&m, 0, sizeof(m));
            m.peer_id = d.peerId;
            m.msg_id = tempId;
            m.from_id = [self selfUserId];
            snprintf(m.text, sizeof(m.text), "%s", cap.length ? [cap UTF8String] : "");
            m.date = (int32_t)[[NSDate date] timeIntervalSince1970];
            m.outgoing = 1;
            m.read_outbox = (d.peerId == [self selfUserId]) ? 1 : 0;
            m.media_type = mediaKind ? mediaKind : 3;
            m.doc_id = tempId;
            m.doc_size = fsize;
            m.doc_w = width;
            m.doc_h = height;
            m.doc_duration = duration;
            if (name.length) snprintf(m.doc_file_name, sizeof(m.doc_file_name), "%s", [name UTF8String]);
            if (mimeStr.length) snprintf(m.doc_mime, sizeof(m.doc_mime), "%s", [mimeStr UTF8String]);
            if (thumb.length) snprintf(m.doc_thumb_type, sizeof(m.doc_thumb_type), "t");
            if (_store) mg_store_upsert_message(_store, &m);
        }
        int64_t pid = d.peerId;
        dispatch_async(dispatch_get_main_queue(), ^{
            [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                object:[NSNumber numberWithLongLong:pid]];
        });

        mg_status st = mg_client_send_document(_client, d.peerId, d.peerType, d.accessHash,
                                               [stable UTF8String],
                                               name.length ? [name UTF8String] : "file",
                                               mimeStr.length ? [mimeStr UTF8String] : "application/octet-stream",
                                               (const uint8_t *)thumb.bytes, (size_t)thumb.length,
                                               mediaKind, width, height, duration,
                                               cap.length ? [cap UTF8String] : "",
                                               &ev, err, sizeof(err));
        if (_store) mg_store_delete_message(_store, pid, tempId);
        if (tempThumbPath) [[NSFileManager defaultManager] removeItemAtPath:tempThumbPath error:NULL];
        if (st == MG_OK && ev.changed_peer_count == 0) {
            mg_client_sync_history(_client, d.peerId, d.peerType, d.accessHash, 15, NULL, 0);
        }
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        [[NSFileManager defaultManager] removeItemAtPath:stable error:NULL];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
            [self reloadDialogsMemCacheAsync];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                object:[NSNumber numberWithLongLong:pid]];
            if (cb) cb(errStr);
        });
    });
}

- (void)sendExistingDocument:(MGMessageItem *)msg caption:(NSString *)caption toDialog:(MGDialogItem *)dialog
                  completion:(void (^)(NSString *error))completion {
    MGMessageItem *m = [msg retain];
    NSString *cap = [[caption copy] autorelease];
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!m || m.docId == 0 || !d) {
        [m release];
        [d release];
        if (cb) cb(@"Empty document");
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_update_events ev;
        memset(&ev, 0, sizeof(ev));
        mg_status st = mg_client_send_existing_document(_client, d.peerId, d.peerType, d.accessHash,
                                                        m.docId, m.docAccessHash,
                                                        (const uint8_t *)m.docFileRef.bytes, m.docFileRef.length,
                                                        cap.length ? [cap UTF8String] : "",
                                                        &ev, err, sizeof(err));
        if (st == MG_OK && ev.changed_peer_count == 0) {
            mg_client_sync_history(_client, d.peerId, d.peerType, d.accessHash, 15, NULL, 0);
        }
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        int64_t pid = d.peerId;
        [m release];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
            [self reloadDialogsMemCacheAsync];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                object:[NSNumber numberWithLongLong:pid]];
            if (cb) cb(errStr);
        });
    });
}

- (void)resolveTelegramLink:(NSString *)urlOrUsername
                 completion:(void (^)(MGDialogItem *dialog, int32_t targetMsgId, NSString *error))completion {
    NSString *raw = [urlOrUsername stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    void (^cb)(MGDialogItem *, int32_t, NSString *) = [[completion copy] autorelease];
    if (!raw.length || !_client) {
        if (cb) cb(nil, 0, @"Invalid link");
        return;
    }

    NSString *username = nil;
    NSString *inviteHash = nil;
    int64_t privateChannelId = 0;
    int64_t directUserId = 0;
    int32_t targetMsgId = 0;
    NSString *lower = [raw lowercaseString];

    if ([raw hasPrefix:@"@"]) {
        username = [raw substringFromIndex:1];
    } else if ([lower hasPrefix:@"tg://"]) {
        NSURL *u = [NSURL URLWithString:raw];
        NSString *host = [u.host lowercaseString];
        NSArray *pairs = [u.query componentsSeparatedByString:@"&"];
        for (NSString *kv in pairs) {
            NSRange eq = [kv rangeOfString:@"="];
            if (eq.location == NSNotFound) continue;
            NSString *k = [[kv substringToIndex:eq.location] lowercaseString];
            NSString *v = [[kv substringFromIndex:eq.location + 1] stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
            if (([host isEqualToString:@"resolve"] || [host isEqualToString:@"msg_url"]) && [k isEqualToString:@"domain"]) username = v;
            else if ([host isEqualToString:@"join"] && [k isEqualToString:@"invite"]) inviteHash = v;
            else if ([k isEqualToString:@"post"] || [k isEqualToString:@"msg"]) targetMsgId = (int32_t)[v intValue];
            else if ([host isEqualToString:@"privatepost"] && [k isEqualToString:@"channel"]) privateChannelId = [v longLongValue];
            else if ([host isEqualToString:@"user"] && [k isEqualToString:@"id"]) directUserId = [v longLongValue];
        }
    } else {
        NSString *s = raw;
        if ([s rangeOfString:@"://"].location == NSNotFound) s = [@"https://" stringByAppendingString:s];
        NSURL *u = [NSURL URLWithString:s];
        NSString *path = u.path ? u.path : @"";
        if ([path hasPrefix:@"/"]) path = [path substringFromIndex:1];
        NSArray *comps = path.length ? [path componentsSeparatedByString:@"/"] : [NSArray array];
        if (comps.count > 0) {
            NSString *first = [comps objectAtIndex:0];
            if ([first hasPrefix:@"+"]) {
                inviteHash = [first substringFromIndex:1];
            } else if ([[first lowercaseString] isEqualToString:@"joinchat"] && comps.count > 1) {
                inviteHash = [comps objectAtIndex:1];
            } else if ([[first lowercaseString] isEqualToString:@"c"] && comps.count > 1) {
                privateChannelId = [[comps objectAtIndex:1] longLongValue];
                if (comps.count > 2) targetMsgId = (int32_t)[[comps objectAtIndex:2] intValue];
            } else if ([[first lowercaseString] isEqualToString:@"s"] && comps.count > 1) {
                username = [comps objectAtIndex:1];
                if (comps.count > 2) targetMsgId = (int32_t)[[comps objectAtIndex:2] intValue];
            } else {
                username = first;
                if (comps.count > 1) targetMsgId = (int32_t)[[comps objectAtIndex:1] intValue];
            }
        }
    }

    if (directUserId != 0) {
        MGDialogItem *d = [self memDialogForPeer:directUserId];
        if (!d) {
            for (MGDialogItem *it in [self cachedDialogs]) {
                if (it.peerId == directUserId) { d = it; break; }
            }
        }
        if (d) {
            if (cb) cb(d, targetMsgId, nil);
        } else {
            if (cb) cb(nil, 0, @"User chat not found");
        }
        return;
    }

    if (privateChannelId != 0) {
        for (MGDialogItem *d in [self cachedDialogs]) {
            if (d.peerId == privateChannelId) {
                if (cb) cb(d, targetMsgId, nil);
                return;
            }
        }
        if (cb) cb(nil, 0, @"Private chat not found in your dialogs");
        return;
    }

    if (username.length > 0) {
        NSString *ulow = [username lowercaseString];
        for (MGDialogItem *d in [self cachedDialogs]) {
            if (d.username.length && [[d.username lowercaseString] isEqualToString:ulow]) {
                if (cb) cb(d, targetMsgId, nil);
                return;
            }
        }
    }

    if (!username.length && !inviteHash.length) {
        if (cb) cb(nil, 0, @"Unsupported MuraGram link");
        return;
    }

    NSString *uCopy = [[username copy] autorelease];
    NSString *hCopy = [[inviteHash copy] autorelease];
    dispatch_async(_queue, ^{
        mg_dialog_record rec;
        char err[128] = {0};
        memset(&rec, 0, sizeof(rec));
        mg_status st = hCopy.length
            ? mg_client_join_invite(_client, [hCopy UTF8String], &rec, err, sizeof(err))
            : mg_client_resolve_username(_client, [uCopy UTF8String], &rec, err, sizeof(err));
        MGDialogItem *item = (st == MG_OK && rec.peer_id != 0) ? [[self dialogItemFromRecord:&rec] retain] : nil;
        NSString *errStr = (st == MG_OK && item) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Cannot open link");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (item) {
                [self reloadDialogsMemCacheAsync];
            }
            if (cb) cb([item autorelease], targetMsgId, errStr);
        });
    });
}

- (MGDialogItem *)memDialogForPeer:(int64_t)peerId {
    if (peerId == 0) return nil;
    if (_dialogsMemCacheByPeer) {
        return [_dialogsMemCacheByPeer objectForKey:[NSNumber numberWithLongLong:peerId]];
    }
    for (MGDialogItem *d in _dialogsMemCache) {
        if (d.peerId == peerId) return d;
    }
    return nil;
}

- (NSString *)avatarCachePathForPeer:(int64_t)peerId {
    if (peerId == 0) return nil;
    int64_t photoId = 0;
    MGDialogItem *md = [self memDialogForPeer:peerId];
    if (md) {
        photoId = md.avatarPhotoId;
    } else if (_store) {
        mg_dialog_record d;
        if (mg_store_get_dialog(_store, peerId, &d) == MG_OK && d.avatar_photo_id != 0) {
            photoId = d.avatar_photo_id;
        } else {
            mg_store_get_peer_photo(_store, peerId, NULL, NULL, &photoId, NULL);
        }
    }
    NSString *name = [NSString stringWithFormat:@"%lld_%lld.jpg", (long long)peerId, (long long)photoId];
    NSString *p = [_avatarsDir stringByAppendingPathComponent:name];
    if ([[NSFileManager defaultManager] fileExistsAtPath:p]) return p;
    if (_oldCachesDir.length) {
        NSString *oldP = [[_oldCachesDir stringByAppendingPathComponent:@"avatars"] stringByAppendingPathComponent:name];
        if ([[NSFileManager defaultManager] fileExistsAtPath:oldP]) return oldP;
    }
    return p;
}

- (UIImage *)cachedAvatarImageForPeer:(int64_t)peerId size:(CGSize)size {
    if (peerId == 0 || size.width < 4.0f || size.height < 4.0f) return nil;
    int64_t photoId = 0;
    MGDialogItem *md = [self memDialogForPeer:peerId];
    if (md) {
        photoId = md.avatarPhotoId;
        if (photoId == 0) return nil;
    } else if (_store) {
        mg_dialog_record d;
        if (mg_store_get_dialog(_store, peerId, &d) == MG_OK && d.avatar_photo_id != 0) {
            photoId = d.avatar_photo_id;
        } else {
            mg_store_get_peer_photo(_store, peerId, NULL, NULL, &photoId, NULL);
        }
        if (photoId == 0) return nil;
    }
    NSString *key = [NSString stringWithFormat:@"av_%lld_%lld_%d_%d", (long long)peerId, (long long)photoId, (int)size.width, (int)size.height];
    UIImage *cached = [_avatarImageCache objectForKey:key];
    if (cached) return cached;

    NSString *path = [_avatarsDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld_%lld.jpg", (long long)peerId, (long long)photoId]];
    if (!path || [_missingDiskPaths containsObject:path] || [_decodingImageKeys containsObject:key]) return nil;
    [_decodingImageKeys addObject:key];
    dispatch_async(_decodeQueue, ^{
        BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:path];
        UIImage *out = exists ? MGRenderCircleAvatarFromPath(path, size) : nil;
        if (out) [_avatarImageCache setObject:out forKey:key];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_decodingImageKeys removeObject:key];
            if (!exists) {
                [_missingDiskPaths addObject:path];
            } else if (out) {
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionAvatarDidDownloadNotification
                                                                    object:[NSNumber numberWithLongLong:peerId]];
            }
        });
    });
    return nil;
}

- (void)ensureAvatarForPeer:(int64_t)peerId {
    if (!_store || !_client || peerId == 0) return;
    int64_t photoId = 0;
    int32_t dcId = 0;
    uint8_t ptype = 0;
    int64_t pAccess = 0;
    MGDialogItem *md = [self memDialogForPeer:peerId];
    if (md && md.avatarPhotoId != 0) {
        photoId = md.avatarPhotoId;
        dcId = md.avatarDcId;
        ptype = md.peerType;
        pAccess = md.accessHash;
    } else {
        mg_dialog_record d;
        if (mg_store_get_dialog(_store, peerId, &d) == MG_OK && d.avatar_photo_id != 0) {
            photoId = d.avatar_photo_id;
            dcId = d.avatar_dc_id;
            ptype = d.peer_type;
            pAccess = d.access_hash;
        } else if (mg_store_get_peer_photo(_store, peerId, &ptype, &pAccess, &photoId, &dcId) != MG_OK) {
            return;
        }
    }
    if (photoId == 0) return;
    NSString *readyKey = [NSString stringWithFormat:@"%lld_%lld", (long long)peerId, (long long)photoId];
    if ([_avatarReadyPeers containsObject:readyKey]) return;
    NSNumber *dlKey = [NSNumber numberWithLongLong:peerId];
    if ([_downloadingAvatars containsObject:dlKey]) return;
    NSString *path = [_avatarsDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld_%lld.jpg", (long long)peerId, (long long)photoId]];
    [_downloadingAvatars addObject:dlKey];

    dispatch_async(_mediaQueue, ^{
        if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [_downloadingAvatars removeObject:dlKey];
                [_avatarReadyPeers addObject:readyKey];
                [_missingDiskPaths removeObject:path];
            });
            return;
        }
        char err[128] = {0};
        mg_status st = mg_client_download_peer_photo(_client, peerId, ptype, pAccess, photoId, dcId,
                                                     [path UTF8String], err, sizeof(err));
        int64_t pid = peerId;
        dispatch_async(dispatch_get_main_queue(), ^{
            [_downloadingAvatars removeObject:dlKey];
            if (st == MG_OK) {
                [_avatarReadyPeers addObject:readyKey];
                [_missingDiskPaths removeObject:path];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionAvatarDidDownloadNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
            }
        });
    });
}

- (NSArray *)cachedContacts {
    if (_contactsMemCache) return _contactsMemCache;
    NSMutableArray *users = [NSMutableArray array];
    int64_t selfUid = [self selfUserId];
    for (MGDialogItem *d in [self cachedDialogs]) {
        if (d.peerType == 1 && d.peerId != selfUid) [users addObject:d];
    }
    return users;
}

- (void)syncContactsWithCompletion:(void (^)(NSArray *contacts, NSString *error))completion {
    void (^cb)(NSArray *, NSString *) = [[completion copy] autorelease];
    dispatch_async(_queue, ^{
        mg_dialog_record *recs = (mg_dialog_record *)calloc(256, sizeof(mg_dialog_record));
        if (!recs) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb(nil, @"Out of memory");
            });
            return;
        }
        size_t count = 0;
        char err[128] = {0};
        mg_status st = mg_client_get_contacts(_client, recs, 256, &count, err, sizeof(err));
        NSMutableArray *arr = nil;
        if (st == MG_OK) {
            arr = [[NSMutableArray alloc] initWithCapacity:count];
            for (size_t i = 0; i < count; ++i) {
                [arr addObject:[self dialogItemFromRecord:&recs[i]]];
            }
            [arr sortUsingComparator:^NSComparisonResult(MGDialogItem *a, MGDialogItem *b) {
                if (a.online != b.online) return a.online ? NSOrderedAscending : NSOrderedDescending;
                return [a.title localizedCaseInsensitiveCompare:b.title];
            }];
        }
        free(recs);
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (arr) {
                [_contactsMemCache release];
                _contactsMemCache = arr;
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionContactsDidChangeNotification object:nil];
            }
            if (cb) cb([self cachedContacts], errStr);
        });
    });
}

- (NSArray *)cachedAuthorizations {
    return _authMemCache ? _authMemCache : [NSArray array];
}

- (void)loadAuthorizationsWithCompletion:(void (^)(NSArray *sessions, NSString *error))completion {
    void (^cb)(NSArray *, NSString *) = [[completion copy] autorelease];
    CFAbsoluteTime nowAt = CFAbsoluteTimeGetCurrent();
    if (_authMemCache.count > 0 && (nowAt - _lastAuthsLoadAt) < 45.0) {
        if (cb) cb(_authMemCache, nil);
        return;
    }
    _lastAuthsLoadAt = nowAt;
    dispatch_async(_queue, ^{
        mg_auth_device_info *items = (mg_auth_device_info *)calloc(64, sizeof(mg_auth_device_info));
        if (!items) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb(nil, @"Out of memory");
            });
            return;
        }
        size_t count = 0;
        char err[128] = {0};
        mg_status st = mg_client_get_authorizations(_client, items, 64, &count, err, sizeof(err));
        NSMutableArray *arr = nil;
        if (st == MG_OK) {
            arr = [[NSMutableArray alloc] initWithCapacity:count];
            for (size_t i = 0; i < count; ++i) {
                MGDeviceSessionItem *it = [[MGDeviceSessionItem alloc] init];
                it.hashId = items[i].hash;
                it.deviceModel = [NSString stringWithUTF8String:items[i].device_model];
                it.platform = [NSString stringWithUTF8String:items[i].platform];
                it.systemVersion = [NSString stringWithUTF8String:items[i].system_version];
                it.appName = [NSString stringWithUTF8String:items[i].app_name];
                it.appVersion = [NSString stringWithUTF8String:items[i].app_version];
                it.ip = [NSString stringWithUTF8String:items[i].ip];
                it.country = [NSString stringWithUTF8String:items[i].country];
                it.dateActive = items[i].date_active;
                it.formattedActive = MGFormatFullDate(items[i].date_active);
                it.isCurrent = items[i].is_current != 0;
                [arr addObject:it];
                [it release];
            }
        }
        free(items);
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (arr) {
                [_authMemCache release];
                _authMemCache = arr;
            }
            if (cb) cb([self cachedAuthorizations], errStr);
        });
    });
}

- (void)resetAuthorizationHash:(int64_t)hashId completion:(void (^)(NSString *error))completion {
    void (^cb)(NSString *) = [[completion copy] autorelease];
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_reset_authorization(_client, hashId, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [self loadAuthorizationsWithCompletion:^(NSArray *sessions, NSString *error) {
                    (void)sessions; (void)error;
                    if (cb) cb(nil);
                }];
            } else {
                if (cb) cb(errStr);
            }
        });
    });
}

- (void)setMuted:(BOOL)muted forDialog:(MGDialogItem *)dialog
      completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d) {
        if (cb) cb(@"Missing dialog");
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_set_dialog_muted(_client, d.peerId, d.peerType, d.accessHash,
                                                  muted ? 1 : 0, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [self reloadDialogsMemCacheAsync];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)leaveDialog:(MGDialogItem *)dialog completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d) {
        if (cb) cb(@"Missing dialog");
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_leave_dialog(_client, d.peerId, d.peerType, d.accessHash, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : [NSString stringWithUTF8String:err];
        int64_t pid = d.peerId;
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
                [self reloadDialogsMemCacheAsync];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)syncChatThemes {
    if (!_client || !mg_client_is_authorized(_client)) return;
    dispatch_async(_queue, ^{
        mg_chat_theme_record *recs = (mg_chat_theme_record *)calloc(32, sizeof(mg_chat_theme_record));
        if (!recs) return;
        size_t count = 0;
        char err[128] = {0};
        mg_status st = mg_client_get_chat_themes(_client, recs, 32, &count, err, sizeof(err));
        if (st == MG_OK && count > 0) {
            NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithCapacity:count];
            NSMutableArray *pendingPatterns = [NSMutableArray array];
            for (size_t i = 0; i < count; ++i) {
                NSString *em = [NSString stringWithUTF8String:recs[i].emoticon];
                if (!em.length) continue;
                NSMutableDictionary *entry = [NSMutableDictionary dictionary];

                void (^buildVariant)(mg_chat_theme_variant *, NSString *) = ^(mg_chat_theme_variant *v, NSString *key) {
                    NSMutableDictionary *vd = [NSMutableDictionary dictionary];
                    [vd setObject:[NSNumber numberWithUnsignedInt:v->accent_color] forKey:@"accent"];
                    if (v->outbox_accent_color != 0) {
                        [vd setObject:[NSNumber numberWithUnsignedInt:v->outbox_accent_color] forKey:@"outboxAccent"];
                    }
                    if (v->msg_color_count > 0) {
                        NSMutableArray *mc = [NSMutableArray array];
                        for (uint8_t k = 0; k < v->msg_color_count; ++k) [mc addObject:[NSNumber numberWithUnsignedInt:v->msg_colors[k]]];
                        [vd setObject:mc forKey:@"bubbles"];
                    }
                    if (v->wp_color_count > 0) {
                        NSMutableArray *wc = [NSMutableArray array];
                        for (uint8_t k = 0; k < v->wp_color_count; ++k) [wc addObject:[NSNumber numberWithUnsignedInt:v->wp_colors[k]]];
                        [vd setObject:wc forKey:@"wp"];
                    }
                    [vd setObject:[NSNumber numberWithInt:v->wp_intensity] forKey:@"intensity"];
                    if (v->pattern_doc_id != 0) {
                        [vd setObject:[NSNumber numberWithLongLong:v->pattern_doc_id] forKey:@"patternDocId"];
                        if (![MGBubbleCache patternImageForDocId:v->pattern_doc_id]) {
                            NSString *tgv = [_thumbsDir stringByAppendingPathComponent:[NSString stringWithFormat:@"pat_%lld.tgv", (long long)v->pattern_doc_id]];
                            if ([[NSFileManager defaultManager] fileExistsAtPath:tgv]) {
                                [MGBubbleCache rasterizeTGVFile:tgv toPatternDocId:v->pattern_doc_id];
                            } else {
                                NSData *fref = (v->pattern_file_ref_len > 0)
                                    ? [NSData dataWithBytes:v->pattern_file_ref length:v->pattern_file_ref_len]
                                    : [NSData data];
                                [pendingPatterns addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                                            [NSNumber numberWithLongLong:v->pattern_doc_id], @"id",
                                                            [NSNumber numberWithLongLong:v->pattern_access_hash], @"hash",
                                                            [NSNumber numberWithInt:v->pattern_dc_id], @"dc",
                                                            fref, @"ref",
                                                            tgv, @"path",
                                                            nil]];
                            }
                        }
                    }
                    [entry setObject:vd forKey:key];
                };

                if (recs[i].has_day) buildVariant(&recs[i].day, @"day");
                if (recs[i].has_night) buildVariant(&recs[i].night, @"night");
                [dict setObject:entry forKey:em];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [MGTheme updateServerEmojiThemes:dict];
            });
            if (pendingPatterns.count > 0) {
                NSArray *pats = [pendingPatterns copy];
                dispatch_async(_thumbQueues[3], ^{
                    for (NSDictionary *p in pats) {
                        int64_t docId = [[p objectForKey:@"id"] longLongValue];
                        int64_t hash = [[p objectForKey:@"hash"] longLongValue];
                        int32_t dc = [[p objectForKey:@"dc"] intValue];
                        NSData *fref = [p objectForKey:@"ref"];
                        NSString *tgv = [p objectForKey:@"path"];
                        if (![[NSFileManager defaultManager] fileExistsAtPath:tgv] && _client) {
                            char dlErr[128] = {0};
                            mg_client_download_document_slot(_client, docId, hash, dc,
                                                             fref.length ? (const uint8_t *)fref.bytes : NULL,
                                                             fref.length, "", 6, [tgv UTF8String],
                                                             dlErr, sizeof(dlErr));
                        }
                        if ([[NSFileManager defaultManager] fileExistsAtPath:tgv]) {
                            [MGBubbleCache rasterizeTGVFile:tgv toPatternDocId:docId];
                        }
                    }
                    [pats release];
                });
            }
        }
        free(recs);
    });
}

- (void)markReadForDialog:(MGDialogItem *)dialog maxMsgId:(int32_t)maxId {
    if (!dialog || dialog.peerId == 0) return;
    MGDialogItem *d = [dialog retain];
    dispatch_async(_queue, ^{
        mg_client_mark_read(_client, d.peerId, d.peerType, d.accessHash, maxId);
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self reloadDialogsMemCacheAsync];
        });
    });
}

- (void)sendBotCallbackForMessage:(MGMessageItem *)msg data:(NSData *)data isGame:(BOOL)isGame
                       completion:(void (^)(MGBotCallbackAnswer *answer, NSString *error))completion {
    MGMessageItem *m = [msg retain];
    NSData *d = [data retain];
    void (^cb)(MGBotCallbackAnswer *, NSString *) = [[completion copy] autorelease];
    if (!m || m.peerId == 0 || m.msgId <= 0 || !_client) {
        [m release];
        [d release];
        if (cb) cb(nil, @"Invalid message");
        return;
    }
    int64_t pid = m.peerId;
    int32_t mid = m.msgId;
    uint8_t pt = 1;
    int64_t ah = 0;
    for (MGDialogItem *dlg in [self cachedDialogs]) {
        if (dlg.peerId == pid) {
            pt = dlg.peerType;
            ah = dlg.accessHash;
            break;
        }
    }
    [m release];
    dispatch_async(_queue, ^{
        mg_bot_callback_answer ans;
        char err[128] = {0};
        memset(&ans, 0, sizeof(ans));
        mg_status st = mg_client_get_bot_callback_answer(_client, pid, pt, ah, mid,
                                                          (const uint8_t *)d.bytes, d.length,
                                                          isGame ? 1u : 0u, &ans, err, sizeof(err));
        [d release];
        MGBotCallbackAnswer *obj = nil;
        if (st == MG_OK) {
            obj = [[[MGBotCallbackAnswer alloc] init] autorelease];
            obj.alert = (ans.alert != 0);
            obj.hasUrl = (ans.has_url != 0);
            obj.message = ans.message[0] ? [NSString stringWithUTF8String:ans.message] : @"";
            obj.url = ans.url[0] ? [NSString stringWithUTF8String:ans.url] : @"";
        }
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Callback failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(obj, errStr);
        });
    });
}

- (void)startBotForDialog:(MGDialogItem *)dialog startParam:(NSString *)startParam
               completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    NSString *sp = [[startParam copy] autorelease];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d || d.peerId == 0 || !_client) {
        [d release];
        if (cb) cb(@"Missing bot");
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_start_bot(_client, d.peerId, d.accessHash,
                                           d.peerId, d.peerType, d.accessHash,
                                           sp.length ? [sp UTF8String] : "", err, sizeof(err));
        if (st == MG_OK) {
            mg_client_sync_history(_client, d.peerId, d.peerType, d.accessHash, 15, NULL, 0);
        }
        int64_t pid = d.peerId;
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Start failed");
        [d release];
        dispatch_async(dispatch_get_main_queue(), ^{
            [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
            [self reloadDialogsMemCacheAsync];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                object:[NSNumber numberWithLongLong:pid]];
            if (cb) cb(errStr);
        });
    });
}

- (void)loadGreetingStickerWithCompletion:(void (^)(MGMessageItem *sticker))completion {
    void (^cb)(MGMessageItem *) = [[completion copy] autorelease];
    if (_greetingStickersCache.count > 0) {
        NSUInteger idx = arc4random_uniform((u_int32_t)_greetingStickersCache.count);
        MGMessageItem *pick = [_greetingStickersCache objectAtIndex:idx];
        [self downloadThumbForMessage:pick completion:nil];
        if (cb) cb(pick);
        return;
    }
    if (!_client || _loadingGreetingStickers) {
        NSArray *fallback = [self stickerPanelItems];
        if (fallback.count > 0) {
            MGMessageItem *pick = [fallback objectAtIndex:arc4random_uniform((u_int32_t)fallback.count)];
            [self downloadThumbForMessage:pick completion:nil];
            if (cb) cb(pick);
        } else if (cb) {
            cb(nil);
        }
        return;
    }
    _loadingGreetingStickers = YES;
    dispatch_async(_queue, ^{
        mg_message_record *recs = (mg_message_record *)calloc(48, sizeof(mg_message_record));
        size_t count = 0;
        char err[128] = {0};
        NSMutableArray *all = [NSMutableArray array];
        NSMutableArray *withThumb = [NSMutableArray array];
        if (recs) {
            mg_client_load_greeting_stickers(_client, recs, 48, &count, err, sizeof(err));
            for (size_t i = 0; i < count; ++i) {
                if (recs[i].doc_id == 0) continue;
                MGMessageItem *it = [self messageItemFromRecord:&recs[i] isSaved:NO];
                [all addObject:it];
                if (it.docThumbType.length > 0 || [it.docMime isEqualToString:@"image/webp"]) {
                    [withThumb addObject:it];
                }
            }
            free(recs);
        }
        NSArray *chosen = withThumb.count > 0 ? withThumb : all;
        dispatch_async(dispatch_get_main_queue(), ^{
            _loadingGreetingStickers = NO;
            if (chosen.count > 0) {
                [_greetingStickersCache release];
                _greetingStickersCache = [chosen copy];
                NSUInteger idx = arc4random_uniform((u_int32_t)chosen.count);
                MGMessageItem *pick = [chosen objectAtIndex:idx];
                [self downloadThumbForMessage:pick completion:nil];
                if (cb) cb(pick);
            } else {
                NSArray *fallback = [self stickerPanelItems];
                if (fallback.count > 0) {
                    MGMessageItem *pick = [fallback objectAtIndex:arc4random_uniform((u_int32_t)fallback.count)];
                    [self downloadThumbForMessage:pick completion:nil];
                    if (cb) cb(pick);
                } else if (cb) {
                    cb(nil);
                }
            }
        });
    });
}

- (NSArray *)searchLocalMessagesForQuery:(NSString *)query {
    NSString *q = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!q.length || !_store) return [NSArray array];
    mg_message_record *recs = (mg_message_record *)calloc(600, sizeof(mg_message_record));
    if (!recs) return [NSArray array];
    size_t count = 0;
    mg_store_list_recent_text_messages(_store, recs, 600, &count);

    NSMutableDictionary *dlgMap = [NSMutableDictionary dictionary];
    for (MGDialogItem *d in [self cachedDialogs]) {
        [dlgMap setObject:d forKey:[NSNumber numberWithLongLong:d.peerId]];
    }

    int64_t selfUid = [self selfUserId];
    NSMutableArray *hits = [NSMutableArray array];
    for (size_t i = 0; i < count && hits.count < 30; ++i) {
        if (!recs[i].text[0]) continue;
        NSString *txt = [NSString stringWithUTF8String:recs[i].text];
        if (!txt.length) continue;
        if ([txt rangeOfString:q options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
        MGDialogItem *dlg = [dlgMap objectForKey:[NSNumber numberWithLongLong:recs[i].peer_id]];
        if (!dlg) continue;
        MGMessageItem *msg = [self messageItemFromRecord:&recs[i] isSaved:(selfUid != 0 && recs[i].peer_id == selfUid)];
        MGSearchMessageHit *hit = [[MGSearchMessageHit alloc] init];
        hit.dialog = dlg;
        hit.message = msg;
        [hits addObject:hit];
        [hit release];
    }
    free(recs);
    return hits;
}

- (void)searchGlobalWithQuery:(NSString *)query
                   completion:(void (^)(MGGlobalSearchResult *result, NSString *error))completion {
    NSString *q = [[query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] copy];
    void (^cb)(MGGlobalSearchResult *, NSString *) = [[completion copy] autorelease];
    if (!q.length || !_client || ![self isAuthorized]) {
        [q release];
        if (cb) cb(nil, nil);
        return;
    }
    int64_t selfUid = [self selfUserId];
    dispatch_async(_queue, ^{
        mg_dialog_record *myPeers = (mg_dialog_record *)calloc(24, sizeof(mg_dialog_record));
        mg_dialog_record *glPeers = (mg_dialog_record *)calloc(24, sizeof(mg_dialog_record));
        mg_message_record *msgRecs = (mg_message_record *)calloc(30, sizeof(mg_message_record));
        mg_dialog_record *msgDlgs = (mg_dialog_record *)calloc(30, sizeof(mg_dialog_record));
        size_t myCnt = 0, glCnt = 0, msgCnt = 0;
        char err1[128] = {0}, err2[128] = {0};

        if (myPeers && glPeers) {
            mg_client_search_global_peers(_client, [q UTF8String], myPeers, 24, &myCnt, glPeers, 24, &glCnt, err1, sizeof(err1));
        }
        if (msgRecs && msgDlgs) {
            mg_client_search_global_messages(_client, [q UTF8String], msgRecs, msgDlgs, 30, &msgCnt, err2, sizeof(err2));
        }

        NSMutableArray *localArr = [NSMutableArray arrayWithCapacity:myCnt];
        for (size_t i = 0; i < myCnt; ++i) {
            [localArr addObject:[self dialogItemFromRecord:&myPeers[i]]];
        }
        NSMutableArray *globalArr = [NSMutableArray arrayWithCapacity:glCnt];
        for (size_t i = 0; i < glCnt; ++i) {
            [globalArr addObject:[self dialogItemFromRecord:&glPeers[i]]];
        }
        NSMutableArray *msgArr = [NSMutableArray arrayWithCapacity:msgCnt];
        for (size_t i = 0; i < msgCnt; ++i) {
            MGSearchMessageHit *hit = [[MGSearchMessageHit alloc] init];
            hit.dialog = [self dialogItemFromRecord:&msgDlgs[i]];
            hit.message = [self messageItemFromRecord:&msgRecs[i] isSaved:(selfUid != 0 && msgRecs[i].peer_id == selfUid)];
            [msgArr addObject:hit];
            [hit release];
        }

        free(myPeers);
        free(glPeers);
        free(msgRecs);
        free(msgDlgs);
        [q release];

        MGGlobalSearchResult *resObj = [[MGGlobalSearchResult alloc] init];
        resObj.localDialogs = localArr;
        resObj.globalPeers = globalArr;
        resObj.messages = msgArr;
        NSString *errStr = err1[0] ? [NSString stringWithUTF8String:err1] : (err2[0] ? [NSString stringWithUTF8String:err2] : nil);

        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb([resObj autorelease], errStr);
        });
    });
}

- (void)deleteMessage:(MGMessageItem *)msg inDialog:(MGDialogItem *)dialog revoke:(BOOL)revoke
           completion:(void (^)(NSString *error))completion {
    MGMessageItem *m = [msg retain];
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!m || !d || !_client) {
        [m release];
        [d release];
        if (cb) cb(@"Invalid message");
        return;
    }
    NSMutableArray *idList = [NSMutableArray array];
    if (m.albumItems.count > 1) {
        for (MGMessageItem *sub in m.albumItems) {
            if (sub.msgId > 0) [idList addObject:[NSNumber numberWithInt:sub.msgId]];
        }
    } else if (m.msgId > 0) {
        [idList addObject:[NSNumber numberWithInt:m.msgId]];
    }
    int64_t pid = d.peerId;
    uint8_t pt = d.peerType;
    int64_t ah = d.accessHash;
    [m release];
    [d release];

    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = MG_OK;
        if (idList.count > 0) {
            int32_t ids[16];
            size_t cnt = 0;
            for (NSNumber *n in idList) {
                if (cnt < 16) ids[cnt++] = [n intValue];
            }
            st = mg_client_delete_messages(_client, pid, pt, ah, ids, cnt, revoke ? 1 : 0, err, sizeof(err));
        }
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Delete failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
            [self reloadDialogsMemCacheAsync];
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification object:[NSNumber numberWithLongLong:pid]];
            if (cb) cb(errStr);
        });
    });
}

- (void)prepareVoiceWavForMessage:(MGMessageItem *)msg
                       completion:(void (^)(NSString *wavPath, NSString *error))completion {
    MGMessageItem *m = [msg retain];
    void (^cb)(NSString *, NSString *) = [[completion copy] autorelease];
    if (!m || m.docId == 0) {
        [m release];
        if (cb) cb(nil, @"Empty voice message");
        return;
    }
    NSString *oggPath = [self cachedDocumentPathForMessage:m];
    NSString *wavPath = [oggPath stringByAppendingString:@".wav"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:wavPath]) {
        [m release];
        if (cb) cb(wavPath, nil);
        return;
    }

    void (^decodeBlock)(NSString *) = ^(NSString *srcPath) {
        if (!srcPath.length) {
            if (cb) cb(nil, @"Download failed");
            return;
        }
        dispatch_async(_decodeQueue, ^{
            int rc = mg_decode_ogg_opus_to_wav([srcPath UTF8String], [wavPath UTF8String]);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (rc == 0 && [[NSFileManager defaultManager] fileExistsAtPath:wavPath]) {
                    if (cb) cb(wavPath, nil);
                } else {
                    if (cb) cb(nil, @"Cannot decode voice audio");
                }
            });
        });
    };

    if ([self isDocumentCachedForMessage:m]) {
        [m release];
        decodeBlock(oggPath);
        return;
    }
    [self downloadDocumentForMessage:m completionWithError:^(NSString *filePath, NSString *error) {
        [m release];
        if (!filePath.length) {
            if (cb) cb(nil, error.length ? error : @"Download failed");
            return;
        }
        decodeBlock(filePath);
    }];
}

- (void)markMediaReadForMessage:(MGMessageItem *)msg inDialog:(MGDialogItem *)dialog {
    if (!msg || !dialog || msg.msgId <= 0 || !_client) return;
    msg.mediaUnread = NO;
    int64_t pid = dialog.peerId;
    uint8_t pt = dialog.peerType;
    int64_t ah = dialog.accessHash;
    int32_t mid = msg.msgId;
    dispatch_async(_queue, ^{
        mg_client_read_message_contents(_client, pid, pt, ah, mid, NULL, 0);
    });
}

- (void)sendOnlineStatusOffline:(BOOL)offline {
    if (![self isAuthorized] || !_client || !mg_version_gate_is_mtproto_allowed()) return;
    if (!offline) _lastOnlinePingAt = CFAbsoluteTimeGetCurrent();
    dispatch_async(_queue, ^{
        if (_client && mg_client_is_authorized(_client) && mg_version_gate_is_mtproto_allowed()) {
            mg_client_update_status(_client, offline ? 1 : 0);
        }
    });
}

- (NSArray *)cachedDialogFilters {
    NSData *data = [[NSUserDefaults standardUserDefaults] objectForKey:@"kMGDialogFiltersJSONKey"];
    if (!data.length) return nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    return [parsed isKindOfClass:[NSArray class]] ? parsed : nil;
}

- (void)syncDialogFiltersWithCompletion:(void (^)(NSArray *filters, NSString *error))completion {
    void (^cb)(NSArray *, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb([self cachedDialogFilters], nil);
        return;
    }
    dispatch_async(_queue, ^{
        char buf[65536] = {0};
        char err[128] = {0};
        mg_status st = mg_client_get_dialog_filters(_client, buf, sizeof(buf), err, sizeof(err));
        NSArray *result = nil;
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Filter sync error");
        if (st == MG_OK && buf[0]) {
            NSData *d = [NSData dataWithBytes:buf length:strlen(buf)];
            id parsed = [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL];
            if ([parsed isKindOfClass:[NSArray class]]) {
                result = parsed;
                [[NSUserDefaults standardUserDefaults] setObject:d forKey:@"kMGDialogFiltersJSONKey"];
                [[NSUserDefaults standardUserDefaults] synchronize];
            }
        }
        if (!result) result = [self cachedDialogFilters];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(result, errStr);
        });
    });
}

- (void)setFolderId:(int32_t)folderId forDialog:(MGDialogItem *)dialog completion:(void (^)(NSString *error))completion {
    if (!dialog || dialog.peerId == 0) {
        if (completion) completion(@"Invalid dialog");
        return;
    }
    int64_t pid = dialog.peerId;
    uint8_t pt = dialog.peerType;
    int64_t ah = dialog.accessHash;
    void (^cb)(NSString *) = [[completion copy] autorelease];
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_set_peer_folder(_client, pid, pt, ah, folderId, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Archive failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                dialog.folderId = folderId;
                [self reloadDialogsMemCacheAsync];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)sendTyping:(uint8_t)typingKind forDialog:(MGDialogItem *)dialog {
    if (![self isAuthorized] || !_client || !dialog || dialog.peerId == 0) return;
    int64_t pid = dialog.peerId;
    uint8_t pt = dialog.peerType;
    int64_t ah = dialog.accessHash;
    dispatch_async(_queue, ^{
        if (_client && mg_client_is_authorized(_client)) {
            mg_client_set_typing(_client, pid, pt, ah, typingKind);
        }
    });
}

static uint64_t MGDirectoryByteSize(NSString *dir) {
    if (!dir.length) return 0ULL;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *items = [fm subpathsOfDirectoryAtPath:dir error:NULL];
    uint64_t total = 0ULL;
    for (NSString *sub in items) {
        NSString *full = [dir stringByAppendingPathComponent:sub];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:NULL];
        if ([[attrs fileType] isEqualToString:NSFileTypeRegular]) {
            total += [attrs fileSize];
        }
    }
    return total;
}

static uint64_t MGClearDirectoryContents(NSString *dir) {
    if (!dir.length) return 0ULL;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *items = [fm contentsOfDirectoryAtPath:dir error:NULL];
    uint64_t freed = 0ULL;
    for (NSString *name in items) {
        NSString *full = [dir stringByAppendingPathComponent:name];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:NULL];
        if ([[attrs fileType] isEqualToString:NSFileTypeDirectory]) {
            freed += MGDirectoryByteSize(full);
        } else if (attrs) {
            freed += [attrs fileSize];
        }
        [fm removeItemAtPath:full error:NULL];
    }
    return freed;
}

+ (NSString *)formatByteCount:(uint64_t)bytes {
    BOOL ru = [[MGPlatform preferredLanguageCode] isEqualToString:@"ru"];
    if (bytes < 1024ULL) {
        return [NSString stringWithFormat:@"%llu %@", (unsigned long long)bytes, ru ? @"Б" : @"B"];
    }
    if (bytes < 1024ULL * 1024ULL) {
        return [NSString stringWithFormat:@"%.1f %@", (double)bytes / 1024.0, ru ? @"КБ" : @"KB"];
    }
    if (bytes < 1024ULL * 1024ULL * 1024ULL) {
        return [NSString stringWithFormat:@"%.1f %@", (double)bytes / (1024.0 * 1024.0), ru ? @"МБ" : @"MB"];
    }
    return [NSString stringWithFormat:@"%.2f %@", (double)bytes / (1024.0 * 1024.0 * 1024.0), ru ? @"ГБ" : @"GB"];
}

- (NSArray *)directoriesForStorageCategory:(MGStorageCategory)cat {
    switch (cat) {
        case MGStorageCategoryPhotos: {
            NSString *oldP = _oldCachesDir.length ? [_oldCachesDir stringByAppendingPathComponent:@"photos"] : nil;
            return oldP ? [NSArray arrayWithObjects:_photosDir, oldP, nil] : [NSArray arrayWithObject:_photosDir];
        }
        case MGStorageCategoryVideos:
            return [NSArray arrayWithObject:_videosCacheDir];
        case MGStorageCategoryAudio:
            return [NSArray arrayWithObject:_audioCacheDir];
        case MGStorageCategoryStickers:
            return [NSArray arrayWithObjects:_stickersCacheDir, _panelCacheDir, nil];
        case MGStorageCategoryFiles:
            return [NSArray arrayWithObjects:_filesCacheDir, _legacyDocsDir, nil];
        case MGStorageCategoryOther: {
            NSString *oldAv = _oldCachesDir.length ? [_oldCachesDir stringByAppendingPathComponent:@"avatars"] : nil;
            NSString *oldTh = _oldCachesDir.length ? [_oldCachesDir stringByAppendingPathComponent:@"media_thumbs"] : nil;
            NSMutableArray *a = [NSMutableArray arrayWithObjects:_avatarsDir, _thumbsDir, nil];
            if (oldAv) [a addObject:oldAv];
            if (oldTh) [a addObject:oldTh];
            return a;
        }
    }
    return [NSArray array];
}

- (void)calculateStorageUsageWithCompletion:(void (^)(NSArray *categoryBytes, uint64_t totalBytes))completion {
    void (^cb)(NSArray *, uint64_t) = [[completion copy] autorelease];
    NSMutableArray *dirGroups = [NSMutableArray arrayWithCapacity:6];
    for (int i = 0; i < 6; ++i) {
        [dirGroups addObject:[self directoriesForStorageCategory:(MGStorageCategory)i]];
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSMutableArray *vals = [NSMutableArray arrayWithCapacity:6];
        uint64_t total = 0ULL;
        for (NSArray *dirs in dirGroups) {
            uint64_t sz = 0ULL;
            for (NSString *d in dirs) sz += MGDirectoryByteSize(d);
            total += sz;
            [vals addObject:[NSNumber numberWithUnsignedLongLong:sz]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(vals, total);
        });
    });
}

- (void)clearStorageCategories:(NSArray *)categories completion:(void (^)(uint64_t freedBytes))completion {
    void (^cb)(uint64_t) = [[completion copy] autorelease];
    NSMutableArray *dirsToClear = [NSMutableArray array];
    BOOL clrPhotos = NO, clrDocs = NO, clrOther = NO;
    for (NSNumber *n in categories) {
        MGStorageCategory cat = (MGStorageCategory)[n integerValue];
        [dirsToClear addObjectsFromArray:[self directoriesForStorageCategory:cat]];
        if (cat == MGStorageCategoryPhotos) clrPhotos = YES;
        else if (cat == MGStorageCategoryOther) clrOther = YES;
        else clrDocs = YES;
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        uint64_t freed = 0ULL;
        for (NSString *d in dirsToClear) {
            freed += MGClearDirectoryContents(d);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (clrPhotos) {
                [_cachedPhotoIds removeAllObjects];
                [_fullPhotoMemCache removeAllObjects];
                [_photoImageCache removeAllObjects];
            }
            if (clrDocs) {
                [_cachedDocIds removeAllObjects];
                [_thumbPathCache removeAllObjects];
                [_stickerTgsMemCache removeAllObjects];
                _stickerSetsSynced = NO;
                _savedGifsSynced = NO;
            }
            if (clrOther) {
                [_avatarImageCache removeAllObjects];
                [_avatarReadyPeers removeAllObjects];
                [_photoImageCache removeAllObjects];
            }
            [_photoPathCache removeAllObjects];
            [_docPathCache removeAllObjects];
            [_missingDiskPaths removeAllObjects];
            if (cb) cb(freed);
        });
    });
}

#pragma mark - Task H: Call Log, Profile/Username, Blocked, Notify, Privacy, TTL, Dialog Actions, Stickers, Filters

- (NSArray *)cachedCallLog {
    return _callLogMemCache ? _callLogMemCache : [NSArray array];
}

- (void)syncCallLogWithCompletion:(void (^)(NSArray *calls, NSString *error))completion {
    void (^cb)(NSArray *, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb([self cachedCallLog], nil);
        return;
    }
    dispatch_async(_queue, ^{
        mg_call_log_record *recs = (mg_call_log_record *)calloc(100, sizeof(mg_call_log_record));
        if (!recs) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb([self cachedCallLog], @"Out of memory");
            });
            return;
        }
        size_t count = 0;
        char err[128] = {0};
        mg_status st = mg_client_get_call_log(_client, recs, 100, &count, err, sizeof(err));
        NSMutableArray *arr = nil;
        if (st == MG_OK) {
            arr = [[NSMutableArray alloc] initWithCapacity:count];
            for (size_t i = 0; i < count; ++i) {
                MGCallLogItem *it = [[MGCallLogItem alloc] init];
                it.peerId = recs[i].peer_id;
                it.peerType = recs[i].peer_type;
                it.accessHash = recs[i].access_hash;
                it.title = recs[i].title[0] ? [NSString stringWithUTF8String:recs[i].title] : @"";
                it.date = recs[i].date;
                it.duration = recs[i].duration;
                it.outgoing = (recs[i].outgoing != 0);
                it.video = (recs[i].video != 0);
                it.missed = (recs[i].missed != 0);
                NSMutableArray *mids = [NSMutableArray arrayWithCapacity:recs[i].msg_id_count];
                for (size_t k = 0; k < recs[i].msg_id_count; ++k) {
                    [mids addObject:[NSNumber numberWithInt:recs[i].msg_ids[k]]];
                }
                it.messageIds = mids;
                [arr addObject:it];
                [it release];
            }
        }
        free(recs);
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Failed to load call log");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (arr) {
                [_callLogMemCache release];
                _callLogMemCache = arr;
            }
            if (cb) cb([self cachedCallLog], errStr);
        });
    });
}

- (void)deleteCallMessages:(NSArray *)msgIds inDialog:(MGDialogItem *)dialog revoke:(BOOL)revoke completion:(void (^)(NSString *error))completion {
    NSArray *idsCopy = [[msgIds copy] autorelease];
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!idsCopy.count || !d) {
        [d release];
        if (cb) cb(nil);
        return;
    }
    if (![self isAuthorized] || !_client) {
        [d release];
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        size_t maxCnt = idsCopy.count;
        int32_t *rawIds = (int32_t *)calloc(maxCnt, sizeof(int32_t));
        size_t cnt = 0;
        if (rawIds) {
            for (NSNumber *n in idsCopy) {
                int32_t v = [n intValue];
                if (v > 0 && cnt < maxCnt) rawIds[cnt++] = v;
            }
        }
        mg_status st = (cnt > 0)
            ? mg_client_delete_messages(_client, d.peerId, d.peerType, d.accessHash, rawIds, cnt, revoke ? 1 : 0, err, sizeof(err))
            : MG_OK;
        if (rawIds) free(rawIds);
        int64_t pid = d.peerId;
        [d release];
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Delete failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)deleteAllCallHistoryRevoke:(BOOL)revoke completion:(void (^)(NSString *error))completion {
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        [_callLogMemCache release];
        _callLogMemCache = [[NSArray alloc] init];
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_delete_phone_call_history(_client, revoke ? 1 : 0, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Delete failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [_callLogMemCache release];
                _callLogMemCache = [[NSArray alloc] init];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)updateProfileFirstName:(NSString *)firstName lastName:(NSString *)lastName bio:(NSString *)bio completion:(void (^)(NSString *error))completion {
    NSString *fn = [[firstName copy] autorelease];
    NSString *ln = [[lastName copy] autorelease];
    NSString *ab = [[bio copy] autorelease];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        const char *cfn = fn ? [fn UTF8String] : NULL;
        const char *cln = ln ? [ln UTF8String] : NULL;
        const char *cab = ab ? [ab UTF8String] : NULL;
        mg_status st = mg_client_update_profile(_client, cfn, cln, cab, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Update failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionAuthDidChangeNotification object:nil];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)checkUsername:(NSString *)username completion:(void (^)(BOOL available, NSString *error))completion {
    NSString *u = [[username copy] autorelease];
    void (^cb)(BOOL, NSString *) = [[completion copy] autorelease];
    if (!u.length) {
        if (cb) cb(NO, nil);
        return;
    }
    if (![self isAuthorized] || !_client) {
        if (cb) cb(YES, nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        int avail = 0;
        mg_status st = mg_client_check_username(_client, [u UTF8String], &avail, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Check failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(avail != 0, errStr);
        });
    });
}

- (void)updateUsername:(NSString *)username completion:(void (^)(NSString *error))completion {
    NSString *u = [[username copy] autorelease];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_update_username(_client, u ? [u UTF8String] : "", err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Update failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionAuthDidChangeNotification object:nil];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)loadBlockedPeersWithCompletion:(void (^)(NSArray *peers, NSString *error))completion {
    void (^cb)(NSArray *, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb([NSArray array], nil);
        return;
    }
    dispatch_async(_queue, ^{
        mg_dialog_record *recs = (mg_dialog_record *)calloc(100, sizeof(mg_dialog_record));
        if (!recs) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb([NSArray array], @"Out of memory");
            });
            return;
        }
        size_t count = 0;
        char err[128] = {0};
        mg_status st = mg_client_get_blocked(_client, recs, 100, &count, err, sizeof(err));
        NSMutableArray *arr = [NSMutableArray arrayWithCapacity:count];
        if (st == MG_OK) {
            for (size_t i = 0; i < count; ++i) {
                MGDialogItem *it = [self dialogItemFromRecord:&recs[i]];
                if (it) [arr addObject:it];
            }
        }
        free(recs);
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Load failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(arr, errStr);
        });
    });
}

- (void)blockPeer:(MGDialogItem *)peer completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [peer retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d || d.peerId == 0) {
        [d release];
        if (cb) cb(@"Missing peer");
        return;
    }
    if (![self isAuthorized] || !_client) {
        [d release];
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_block_peer(_client, d.peerId, d.peerType, d.accessHash, 0, err, sizeof(err));
        [d release];
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Block failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (void)unblockPeer:(MGDialogItem *)peer completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [peer retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d || d.peerId == 0) {
        [d release];
        if (cb) cb(@"Missing peer");
        return;
    }
    if (![self isAuthorized] || !_client) {
        [d release];
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_block_peer(_client, d.peerId, d.peerType, d.accessHash, 1, err, sizeof(err));
        [d release];
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Unblock failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (void)loadNotifySettingsWithCompletion:(void (^)(NSDictionary *settings, NSString *error))completion {
    void (^cb)(NSDictionary *, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        NSDictionary *def = [NSDictionary dictionaryWithObjectsAndKeys:
                             [NSNumber numberWithBool:NO], @"usersMuted",
                             [NSNumber numberWithBool:NO], @"chatsMuted",
                             [NSNumber numberWithBool:NO], @"broadcastsMuted",
                             [NSNumber numberWithBool:YES], @"contactSignUp", nil];
        if (cb) cb(def, nil);
        return;
    }
    dispatch_async(_queue, ^{
        int uMuted = 0, cMuted = 0, bMuted = 0, signUp = 1;
        char err[128] = {0};
        mg_status st = mg_client_get_notify_settings(_client, 0, &uMuted, err, sizeof(err));
        if (st == MG_OK) mg_client_get_notify_settings(_client, 1, &cMuted, NULL, 0);
        if (st == MG_OK) mg_client_get_notify_settings(_client, 2, &bMuted, NULL, 0);
        if (st == MG_OK) mg_client_get_contact_signup_notify(_client, &signUp, NULL, 0);
        NSDictionary *dict = [NSDictionary dictionaryWithObjectsAndKeys:
                              [NSNumber numberWithBool:(uMuted != 0)], @"usersMuted",
                              [NSNumber numberWithBool:(cMuted != 0)], @"chatsMuted",
                              [NSNumber numberWithBool:(bMuted != 0)], @"broadcastsMuted",
                              [NSNumber numberWithBool:(signUp != 0)], @"contactSignUp", nil];
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Load failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(dict, errStr);
        });
    });
}

- (void)updateNotifySettingsForCategory:(NSInteger)category muted:(BOOL)muted completion:(void (^)(NSString *error))completion {
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_update_notify_settings(_client, (int)category, muted ? 1 : 0, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Update failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (void)resetNotifySettingsWithCompletion:(void (^)(NSString *error))completion {
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_reset_notify_settings(_client, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Reset failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (void)setContactSignUpNotification:(BOOL)enabled completion:(void (^)(NSString *error))completion {
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_set_contact_signup_notify(_client, enabled ? 1 : 0, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Update failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (void)loadPrivacyRuleForKey:(NSInteger)keyKind completion:(void (^)(NSInteger ruleKind, NSString *error))completion {
    void (^cb)(NSInteger, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(0, nil);
        return;
    }
    dispatch_async(_queue, ^{
        int rule = 0;
        char err[128] = {0};
        mg_status st = mg_client_get_privacy(_client, (int)keyKind, &rule, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Load failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb((NSInteger)rule, errStr);
        });
    });
}

- (void)setPrivacyRuleForKey:(NSInteger)keyKind ruleKind:(NSInteger)ruleKind completion:(void (^)(NSString *error))completion {
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_set_privacy(_client, (int)keyKind, (int)ruleKind, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Update failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (void)loadGlobalPrivacyWithCompletion:(void (^)(BOOL archiveAndMute, int32_t accountTTLDays, int32_t historyTTLPeriod, NSString *error))completion {
    void (^cb)(BOOL, int32_t, int32_t, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(NO, 180, 0, nil);
        return;
    }
    dispatch_async(_queue, ^{
        int arch = 0;
        int32_t accTTL = 180, histTTL = 0;
        char err[128] = {0};
        mg_status st = mg_client_get_global_privacy(_client, &arch, err, sizeof(err));
        if (st == MG_OK) mg_client_get_account_ttl(_client, &accTTL, NULL, 0);
        if (st == MG_OK) mg_client_get_default_history_ttl(_client, &histTTL, NULL, 0);
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Load failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(arch != 0, accTTL, histTTL, errStr);
        });
    });
}

- (void)setGlobalPrivacyArchiveAndMute:(BOOL)archiveAndMute completion:(void (^)(NSString *error))completion {
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_set_global_privacy(_client, archiveAndMute ? 1 : 0, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Update failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (void)setAccountTTL:(int32_t)days completion:(void (^)(NSString *error))completion {
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_set_account_ttl(_client, days, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Update failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (void)setDefaultHistoryTTL:(int32_t)period completion:(void (^)(NSString *error))completion {
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_set_default_history_ttl(_client, period, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Update failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (void)toggleDialogPin:(MGDialogItem *)dialog pinned:(BOOL)pinned completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d || d.peerId == 0) {
        [d release];
        if (cb) cb(@"Missing dialog");
        return;
    }
    if (![self isAuthorized] || !_client) {
        d.pinned = pinned;
        [d release];
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_toggle_dialog_pin(_client, d.peerId, d.peerType, d.accessHash, pinned ? 1 : 0, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Pin failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                d.pinned = pinned;
                [self reloadDialogsMemCacheAsync];
            }
            [d release];
            if (cb) cb(errStr);
        });
    });
}

- (void)markDialogUnread:(MGDialogItem *)dialog unread:(BOOL)unread completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d || d.peerId == 0) {
        [d release];
        if (cb) cb(@"Missing dialog");
        return;
    }
    if (![self isAuthorized] || !_client) {
        d.unreadCount = unread ? MAX(1, d.unreadCount) : 0;
        [d release];
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_mark_dialog_unread(_client, d.peerId, d.peerType, d.accessHash, unread ? 1 : 0, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Update failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                d.unreadCount = unread ? MAX(1, d.unreadCount) : 0;
                [self reloadDialogsMemCacheAsync];
            }
            [d release];
            if (cb) cb(errStr);
        });
    });
}

- (void)createGroupWithTitle:(NSString *)title
                     dialogs:(NSArray *)dialogs
                  completion:(void (^)(int64_t peerId, NSString *error))completion {
    NSString *t = [title copy];
    NSArray *members = [dialogs copy];
    void (^cb)(int64_t, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        [t release];
        [members release];
        if (cb) cb(0, @"Not authorized");
        return;
    }
    dispatch_async(_queue, ^{
        int n = (int)members.count;
        int64_t *ids = NULL;
        int64_t *hashes = NULL;
        if (n > 0) {
            ids = (int64_t *)calloc((size_t)n, sizeof(int64_t));
            hashes = (int64_t *)calloc((size_t)n, sizeof(int64_t));
        }
        int valid = 0;
        for (id obj in members) {
            if (![obj isKindOfClass:[MGDialogItem class]]) continue;
            MGDialogItem *d = (MGDialogItem *)obj;
            if (d.peerId == 0 || d.peerType != 1) continue;
            ids[valid] = d.peerId;
            hashes[valid] = d.accessHash;
            valid++;
        }
        int64_t peerId = 0;
        char err[160] = {0};
        mg_status st = (valid > 0 && t.length > 0)
            ? mg_client_create_group(_client, ids, hashes, valid, [t UTF8String], &peerId, err, sizeof(err))
            : MG_E_ARG;
        free(ids);
        free(hashes);
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Create group failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [self reloadDialogsMemCacheAsync];
                [self syncDialogsWithCompletion:^(NSString *syncErr) {
                    (void)syncErr;
                    if (cb) cb(peerId, errStr);
                }];
            } else if (cb) {
                cb(peerId, errStr);
            }
        });
        [members release];
        [t release];
    });
}

- (void)createChannelWithTitle:(NSString *)title
                         about:(NSString *)about
                    completion:(void (^)(int64_t peerId, NSString *error))completion {
    NSString *t = [title copy];
    NSString *a = [about copy];
    void (^cb)(int64_t, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        [t release];
        [a release];
        if (cb) cb(0, @"Not authorized");
        return;
    }
    dispatch_async(_queue, ^{
        int64_t peerId = 0;
        char err[160] = {0};
        mg_status st = (t.length > 0)
            ? mg_client_create_channel(_client, [t UTF8String], a ? [a UTF8String] : "", &peerId, err, sizeof(err))
            : MG_E_ARG;
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Create channel failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [self reloadDialogsMemCacheAsync];
                [self syncDialogsWithCompletion:^(NSString *syncErr) {
                    (void)syncErr;
                    if (cb) cb(peerId, errStr);
                }];
            } else if (cb) {
                cb(peerId, errStr);
            }
        });
        [a release];
        [t release];
    });
}

- (void)deleteDialogHistory:(MGDialogItem *)dialog revoke:(BOOL)revoke completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!d || d.peerId == 0) {
        [d release];
        if (cb) cb(@"Missing dialog");
        return;
    }
    if (![self isAuthorized] || !_client) {
        [d release];
        if (cb) cb(nil);
        return;
    }
    int64_t pid = d.peerId;
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_delete_history(_client, d.peerId, d.peerType, d.accessHash, revoke ? 1 : 0, err, sizeof(err));
        [d release];
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Delete failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
                [self reloadDialogsMemCacheAsync];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
            }
            if (cb) cb(errStr);
        });
    });
}

typedef struct {
    uint32_t magic;
    uint32_t struct_size;
    uint32_t count;
    int64_t saved_ts;
} MGPanelBinHeader;

static NSData *MGPanelReadRecords(NSString *path, uint32_t expectedMagic, uint32_t expectedStructSize,
                                  uint32_t *outCount, int64_t *outSavedTs) {
    if (outCount) *outCount = 0;
    if (outSavedTs) *outSavedTs = 0;
    if (!path.length) return nil;
    NSData *raw = [NSData dataWithContentsOfFile:path];
    if (raw.length < sizeof(MGPanelBinHeader)) return nil;
    MGPanelBinHeader hdr;
    memcpy(&hdr, raw.bytes, sizeof(hdr));
    if (hdr.magic != expectedMagic || hdr.struct_size != expectedStructSize || hdr.count == 0) return nil;
    size_t need = sizeof(MGPanelBinHeader) + (size_t)hdr.count * (size_t)expectedStructSize;
    if (raw.length < need) return nil;
    if (outCount) *outCount = hdr.count;
    if (outSavedTs) *outSavedTs = hdr.saved_ts;
    return [NSData dataWithBytes:((const uint8_t *)raw.bytes + sizeof(MGPanelBinHeader))
                          length:(size_t)hdr.count * (size_t)expectedStructSize];
}

static void MGPanelWriteRecords(NSString *path, uint32_t magic, uint32_t structSize,
                                const void *records, size_t count) {
    if (!path.length || !records || count == 0) return;
    MGPanelBinHeader hdr;
    hdr.magic = magic;
    hdr.struct_size = structSize;
    hdr.count = (uint32_t)count;
    hdr.saved_ts = (int64_t)time(NULL);
    NSMutableData *buf = [[NSMutableData alloc] initWithCapacity:sizeof(hdr) + count * (size_t)structSize];
    [buf appendBytes:&hdr length:sizeof(hdr)];
    [buf appendBytes:records length:count * (size_t)structSize];
    [buf writeToFile:path atomically:YES];
    [buf release];
}

- (NSArray *)stickerSetsFromRecords:(const mg_sticker_set_info *)recs count:(size_t)count {
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; ++i) {
        MGStickerSetItem *it = [[MGStickerSetItem alloc] init];
        it.setId = recs[i].id;
        it.accessHash = recs[i].access_hash;
        it.title = recs[i].title[0] ? [NSString stringWithUTF8String:recs[i].title] : @"";
        it.shortName = recs[i].short_name[0] ? [NSString stringWithUTF8String:recs[i].short_name] : @"";
        it.count = recs[i].count;
        it.animated = (recs[i].animated != 0);
        [arr addObject:it];
        [it release];
    }
    return arr;
}

- (NSArray *)messageItemsFromRecords:(const mg_message_record *)recs count:(size_t)count {
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; ++i) {
        if (recs[i].doc_id == 0) continue;
        [arr addObject:[self messageItemFromRecord:&recs[i] isSaved:NO]];
    }
    return arr;
}

- (void)loadStickerSetsWithCompletion:(void (^)(NSArray *sets, NSString *error))completion {
    void (^cb)(NSArray *, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb([NSArray array], nil);
        return;
    }
    NSString *cachePath = [_panelCacheDir stringByAppendingPathComponent:@"sets_catalog.bin"];
    dispatch_async(_decodeQueue, ^{
        uint32_t dCount = 0;
        int64_t savedTs = 0;
        NSData *diskData = MGPanelReadRecords(cachePath, 0x4D475353u, (uint32_t)sizeof(mg_sticker_set_info),
                                              &dCount, &savedTs);
        NSArray *diskSets = nil;
        if (diskData.length > 0 && dCount > 0) {
            diskSets = [self stickerSetsFromRecords:(const mg_sticker_set_info *)diskData.bytes count:(size_t)dCount];
        }
        BOOL hadDisk = (diskSets.count > 0);
        if (hadDisk) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb(diskSets, nil);
            });
        }
        int64_t nowTs = (int64_t)time(NULL);
        BOOL needNet = !hadDisk || (!_stickerSetsSynced && (nowTs - savedTs > 600));
        if (!needNet) return;

        dispatch_async(_queue, ^{
            mg_sticker_set_info *recs = (mg_sticker_set_info *)calloc(128, sizeof(mg_sticker_set_info));
            if (!recs) {
                if (!hadDisk) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (cb) cb([NSArray array], @"Out of memory");
                    });
                }
                return;
            }
            size_t count = 0;
            char err[128] = {0};
            mg_status st = mg_client_get_all_sticker_sets(_client, recs, 128, &count, err, sizeof(err));
            NSArray *netSets = (st == MG_OK) ? [self stickerSetsFromRecords:recs count:count] : [NSArray array];
            if (st == MG_OK && count > 0) {
                MGPanelWriteRecords(cachePath, 0x4D475353u, (uint32_t)sizeof(mg_sticker_set_info), recs, count);
                _stickerSetsSynced = YES;
            }
            free(recs);
            NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Load failed");
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!hadDisk) {
                    if (cb) cb(netSets, errStr);
                } else if (st == MG_OK && netSets.count > 0) {
                    BOOL changed = (netSets.count != diskSets.count);
                    if (!changed) {
                        for (NSUInteger i = 0; i < netSets.count; ++i) {
                            MGStickerSetItem *a = [netSets objectAtIndex:i];
                            MGStickerSetItem *b = [diskSets objectAtIndex:i];
                            if (a.setId != b.setId || a.count != b.count) { changed = YES; break; }
                        }
                    }
                    if (changed) {
                        [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionStickerSetsDidUpdateNotification
                                                                            object:netSets];
                    }
                }
            });
        });
    });
}

- (void)loadStickerDocsForSet:(MGStickerSetItem *)setItem completion:(void (^)(NSArray *docs, NSString *error))completion {
    MGStickerSetItem *s = [setItem retain];
    void (^cb)(NSArray *, NSString *) = [[completion copy] autorelease];
    if (!s || s.setId == 0 || ![self isAuthorized] || !_client) {
        [s release];
        if (cb) cb([NSArray array], nil);
        return;
    }
    NSString *packPath = [_panelCacheDir stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"pack_%lld.bin", (long long)s.setId]];
    dispatch_async(_decodeQueue, ^{
        uint32_t dCount = 0;
        int64_t savedTs = 0;
        NSData *diskData = MGPanelReadRecords(packPath, 0x4D47504Bu, (uint32_t)sizeof(mg_message_record),
                                              &dCount, &savedTs);
        if (diskData.length > 0 && dCount > 0 && (s.count <= 0 || (int32_t)dCount == s.count || (int32_t)dCount >= 120)) {
            NSArray *diskDocs = [self messageItemsFromRecords:(const mg_message_record *)diskData.bytes count:(size_t)dCount];
            if (diskDocs.count > 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (cb) cb(diskDocs, nil);
                    [s release];
                });
                return;
            }
        }
        dispatch_async(_queue, ^{
            mg_message_record *recs = (mg_message_record *)calloc(120, sizeof(mg_message_record));
            size_t count = 0;
            char err[128] = {0};
            NSArray *arr = [NSArray array];
            mg_status st = MG_E_NOMEM;
            if (recs) {
                st = mg_client_get_sticker_set_docs(_client, s.setId, s.accessHash, recs, 120, &count, err, sizeof(err));
                if (st == MG_OK && count > 0) {
                    MGPanelWriteRecords(packPath, 0x4D47504Bu, (uint32_t)sizeof(mg_message_record), recs, count);
                    arr = [self messageItemsFromRecords:recs count:count];
                }
                free(recs);
            }
            NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Load failed");
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb(arr, errStr);
                [s release];
            });
        });
    });
}

- (void)loadSavedGifsWithCompletion:(void (^)(NSArray *gifs, NSString *error))completion {
    void (^cb)(NSArray *, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb([NSArray array], nil);
        return;
    }
    NSString *gifPath = [_panelCacheDir stringByAppendingPathComponent:@"saved_gifs.bin"];
    dispatch_async(_decodeQueue, ^{
        uint32_t dCount = 0;
        int64_t savedTs = 0;
        NSData *diskData = MGPanelReadRecords(gifPath, 0x4D474746u, (uint32_t)sizeof(mg_message_record),
                                              &dCount, &savedTs);
        NSArray *diskGifs = nil;
        if (diskData.length > 0 && dCount > 0) {
            diskGifs = [self messageItemsFromRecords:(const mg_message_record *)diskData.bytes count:(size_t)dCount];
        }
        BOOL hadDisk = (diskGifs.count > 0);
        if (hadDisk) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb(diskGifs, nil);
            });
        }
        int64_t nowTs = (int64_t)time(NULL);
        BOOL needNet = !hadDisk || (!_savedGifsSynced && (nowTs - savedTs > 300));
        if (!needNet) return;

        dispatch_async(_queue, ^{
            mg_message_record *recs = (mg_message_record *)calloc(80, sizeof(mg_message_record));
            size_t count = 0;
            char err[128] = {0};
            NSArray *netGifs = [NSArray array];
            mg_status st = MG_E_NOMEM;
            if (recs) {
                st = mg_client_get_saved_gifs(_client, recs, 80, &count, err, sizeof(err));
                if (st == MG_OK) {
                    if (count > 0) {
                        MGPanelWriteRecords(gifPath, 0x4D474746u, (uint32_t)sizeof(mg_message_record), recs, count);
                        netGifs = [self messageItemsFromRecords:recs count:count];
                    } else {
                        [[NSFileManager defaultManager] removeItemAtPath:gifPath error:NULL];
                    }
                    _savedGifsSynced = YES;
                }
                free(recs);
            }
            NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Load failed");
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!hadDisk) {
                    if (cb) cb(netGifs, errStr);
                } else if (st == MG_OK) {
                    BOOL changed = (netGifs.count != diskGifs.count);
                    if (!changed) {
                        for (NSUInteger i = 0; i < netGifs.count; ++i) {
                            MGMessageItem *a = [netGifs objectAtIndex:i];
                            MGMessageItem *b = [diskGifs objectAtIndex:i];
                            if (a.docId != b.docId) { changed = YES; break; }
                        }
                    }
                    if (changed) {
                        [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionSavedGifsDidUpdateNotification
                                                                            object:netGifs];
                    }
                }
            });
        });
    });
}

- (void)uninstallStickerSet:(MGStickerSetItem *)setItem completion:(void (^)(NSString *error))completion {
    MGStickerSetItem *s = [setItem retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!s || s.setId == 0) {
        [s release];
        if (cb) cb(@"Missing sticker set");
        return;
    }
    if (![self isAuthorized] || !_client) {
        [s release];
        if (cb) cb(nil);
        return;
    }
    int64_t sid = s.setId;
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_uninstall_sticker_set(_client, s.setId, s.accessHash, err, sizeof(err));
        if (st == MG_OK) {
            NSString *packPath = [_panelCacheDir stringByAppendingPathComponent:
                                  [NSString stringWithFormat:@"pack_%lld.bin", (long long)sid]];
            NSString *catPath = [_panelCacheDir stringByAppendingPathComponent:@"sets_catalog.bin"];
            [[NSFileManager defaultManager] removeItemAtPath:packPath error:NULL];
            [[NSFileManager defaultManager] removeItemAtPath:catPath error:NULL];
            _stickerSetsSynced = NO;
        }
        [s release];
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Uninstall failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (void)updateDialogFilterId:(int32_t)filterId title:(NSString *)title completion:(void (^)(NSString *error))completion {
    NSString *t = [[title copy] autorelease];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(nil);
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_update_dialog_filter(_client, filterId, t ? [t UTF8String] : NULL, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Update failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [self syncDialogFiltersWithCompletion:^(NSArray *filters, NSString *ferr) {
                    (void)filters; (void)ferr;
                    if (cb) cb(nil);
                }];
            } else {
                if (cb) cb(errStr);
            }
        });
    });
}

- (void)resendCodeToPhone:(NSString *)phone hash:(NSString *)hash
               completion:(void (^)(NSString *phoneCodeHash, NSString *error))completion {
    NSString *p = [[phone copy] autorelease];
    NSString *h = [[hash copy] autorelease];
    void (^cb)(NSString *, NSString *) = [[completion copy] autorelease];
    dispatch_async(_queue, ^{
        if (!_client || !p.length || !h.length) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb(nil, @"Invalid arguments");
            });
            return;
        }
        mg_auth_code_info info;
        char err[128] = {0};
        mg_status st = mg_client_resend_code(_client, [p UTF8String], [h UTF8String], &info, err, sizeof(err));
        int32_t codeLen = (st == MG_OK) ? info.code_length : 0;
        NSString *newHash = (st == MG_OK && info.phone_code_hash[0]) ? [NSString stringWithUTF8String:info.phone_code_hash] : nil;
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Resend failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK && codeLen > 0) _lastSentCodeLength = codeLen;
            if (cb) cb(newHash, errStr);
        });
    });
}

- (void)editMessageId:(int32_t)msgId text:(NSString *)text inDialog:(MGDialogItem *)dialog
           completion:(void (^)(NSString *error))completion {
    NSString *t = [[text copy] autorelease];
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client || !d || msgId <= 0 || !t.length) {
        [d release];
        if (cb) cb(@"Invalid arguments");
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_edit_message(_client, d.peerId, d.peerType, d.accessHash,
                                              msgId, [t UTF8String], 0, err, sizeof(err));
        int64_t pid = d.peerId;
        [d release];
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Edit failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
                [self reloadDialogsMemCacheAsync];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)joinChannelForDialog:(MGDialogItem *)dialog
                  completion:(void (^)(NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client || !d || d.peerId == 0) {
        [d release];
        if (cb) cb(@"Invalid arguments");
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_join_channel(_client, d.peerId, d.accessHash, err, sizeof(err));
        int64_t pid = d.peerId;
        [d release];
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Join failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [self reloadDialogsMemCacheAsync];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)loadContentSettingsWithCompletion:(void (^)(BOOL sensitiveEnabled, BOOL canChange, NSString *error))completion {
    void (^cb)(BOOL, BOOL, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(NO, NO, nil);
        return;
    }
    dispatch_async(_queue, ^{
        int enabled = 0, canChange = 0;
        char err[128] = {0};
        mg_status st = mg_client_get_content_settings(_client, &enabled, &canChange, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Failed to load settings");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(enabled ? YES : NO, canChange ? YES : NO, errStr);
        });
    });
}

- (void)setSensitiveContentEnabled:(BOOL)enabled
                        completion:(void (^)(NSString *error))completion {
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client) {
        if (cb) cb(@"Not authorized");
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        mg_status st = mg_client_set_content_settings(_client, enabled ? 1 : 0, err, sizeof(err));
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Failed to update settings");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(errStr);
        });
    });
}

- (NSString *)draftForDialog:(MGDialogItem *)dialog {
    if (!dialog || !_store || dialog.peerId == 0) return @"";
    char key[64];
    char val[2048];
    snprintf(key, sizeof(key), "draft:%lld", (long long)dialog.peerId);
    val[0] = '\0';
    if (mg_store_get_kv(_store, key, val, sizeof(val)) == MG_OK && val[0]) {
        return [NSString stringWithUTF8String:val];
    }
    return @"";
}

- (void)saveDraft:(NSString *)text forDialog:(MGDialogItem *)dialog replyToMsgId:(int32_t)replyToMsgId
       completion:(void (^)(NSString *error))completion {
    NSString *t = [[text copy] autorelease];
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (!_client || !d || d.peerId == 0) {
        [d release];
        if (cb) cb(@"Invalid arguments");
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        const char *msg = t ? [t UTF8String] : "";
        mg_status st = mg_client_save_draft(_client, d.peerId, d.peerType, d.accessHash,
                                            msg, replyToMsgId, err, sizeof(err));
        [d release];
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Save draft failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionDialogsDidChangeNotification object:nil];
            if (cb) cb(errStr);
        });
    });
}

- (void)translateText:(NSString *)text toLang:(NSString *)toLang
           completion:(void (^)(NSString *translatedText, NSString *error))completion {
    NSString *t = [[text copy] autorelease];
    NSString *lang = [[toLang copy] autorelease];
    void (^cb)(NSString *, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client || !t.length || !lang.length) {
        if (cb) cb(nil, @"Invalid arguments");
        return;
    }
    dispatch_async(_queue, ^{
        char outBuf[4096] = {0};
        char err[128] = {0};
        mg_status st = mg_client_translate_text(_client, 0, 0, 0, 0, [t UTF8String], [lang UTF8String],
                                                outBuf, sizeof(outBuf), err, sizeof(err));
        NSString *result = (st == MG_OK && outBuf[0]) ? [NSString stringWithUTF8String:outBuf] : nil;
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Translation failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(result, errStr);
        });
    });
}

- (void)transcribeAudioForDialog:(MGDialogItem *)dialog messageId:(int32_t)msgId
                      completion:(void (^)(NSString *text, BOOL pending, int64_t transcriptionId, NSString *error))completion {
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *, BOOL, int64_t, NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client || !d || d.peerId == 0 || msgId <= 0) {
        [d release];
        if (cb) cb(nil, NO, 0, @"Invalid arguments");
        return;
    }
    dispatch_async(_queue, ^{
        char outBuf[4096] = {0};
        char err[128] = {0};
        int pending = 0;
        int64_t tid = 0;
        mg_status st = mg_client_transcribe_audio(_client, d.peerId, d.peerType, d.accessHash, msgId,
                                                  outBuf, sizeof(outBuf), &pending, &tid, err, sizeof(err));
        [d release];
        NSString *result = (st == MG_OK && outBuf[0]) ? [NSString stringWithUTF8String:outBuf] : nil;
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Transcription failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cb) cb(result, pending ? YES : NO, tid, errStr);
        });
    });
}

- (void)uploadProfilePhotoData:(NSData *)jpegData completion:(void (^)(NSString *error))completion {
    NSData *data = [jpegData retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client || !data.length) {
        [data release];
        if (cb) cb(@"Empty photo");
        return;
    }
    dispatch_async(_queue, ^{
        char err[128] = {0};
        int64_t photoId = 0;
        mg_status st = mg_client_upload_profile_photo(_client,
                                                      (const uint8_t *)data.bytes,
                                                      data.length,
                                                      &photoId,
                                                      err,
                                                      sizeof(err));
        int64_t selfUid = [self selfUserId];
        if (st == MG_OK && selfUid != 0 && photoId != 0) {
            NSString *avatarPath = [_avatarsDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld_%lld.jpg", (long long)selfUid, (long long)photoId]];
            [data writeToFile:avatarPath atomically:YES];
        }
        [data release];
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Upload failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                if (selfUid != 0 && photoId != 0) {
                    NSString *readyKey = [NSString stringWithFormat:@"%lld_%lld", (long long)selfUid, (long long)photoId];
                    NSString *avatarPath = [_avatarsDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld_%lld.jpg", (long long)selfUid, (long long)photoId]];
                    [_avatarReadyPeers addObject:readyKey];
                    [_missingDiskPaths removeObject:avatarPath];
                    MGDialogItem *selfDlg = [self memDialogForPeer:selfUid];
                    if (selfDlg) {
                        selfDlg.avatarPhotoId = photoId;
                    }
                }
                [_avatarImageCache removeAllObjects];
                [self reloadDialogsMemCacheAsync];
                if (selfUid != 0) {
                    [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionAvatarDidDownloadNotification
                                                                        object:[NSNumber numberWithLongLong:selfUid]];
                }
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionAuthDidChangeNotification object:nil];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)sendVoteOptions:(NSArray *)options forDialog:(MGDialogItem *)dialog messageId:(int32_t)msgId
             completion:(void (^)(NSString *error))completion {
    NSArray *optsCopy = [options copy];
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client || !d || d.peerId == 0 || msgId <= 0) {
        [optsCopy release];
        [d release];
        if (cb) cb(@"Invalid arguments");
        return;
    }
    dispatch_async(_queue, ^{
        size_t optCount = optsCopy.count;
        const uint8_t **ptrs = optCount ? (const uint8_t **)calloc(optCount, sizeof(const uint8_t *)) : NULL;
        size_t *lens = optCount ? (size_t *)calloc(optCount, sizeof(size_t)) : NULL;
        NSMutableArray *heldDatas = [[NSMutableArray alloc] initWithCapacity:optCount];
        size_t validCount = 0;

        if (optCount == 0 || (ptrs && lens)) {
            for (id item in optsCopy) {
                NSData *optData = nil;
                if ([item isKindOfClass:[NSData class]]) {
                    optData = (NSData *)item;
                } else if ([item isKindOfClass:[NSString class]]) {
                    optData = [(NSString *)item dataUsingEncoding:NSUTF8StringEncoding];
                }
                if (optData && optData.length > 0) {
                    [heldDatas addObject:optData];
                    ptrs[validCount] = (const uint8_t *)optData.bytes;
                    lens[validCount] = (size_t)optData.length;
                    validCount++;
                }
            }
        }

        char err[128] = {0};
        mg_update_events ev;
        memset(&ev, 0, sizeof(ev));
        mg_status st = (optCount > 0 && (!ptrs || !lens))
            ? MG_E_NOMEM
            : mg_client_send_vote(_client, d.peerId, d.peerType, d.accessHash, msgId,
                                  ptrs, lens, validCount, &ev, err, sizeof(err));
        free(ptrs);
        free(lens);
        [heldDatas release];
        int64_t pid = d.peerId;
        [optsCopy release];
        [d release];
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Vote failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
            }
            if (cb) cb(errStr);
        });
    });
}

- (void)importContacts:(NSArray *)contacts completion:(void (^)(NSArray *imported, NSString *error))completion {
    NSArray *listCopy = [contacts copy];
    void (^cb)(NSArray *, NSString *) = [[completion copy] autorelease];
    NSUInteger rawCount = listCopy.count;
    if (![self isAuthorized] || !_client || rawCount == 0) {
        [listCopy release];
        if (cb) cb([NSArray array], rawCount ? @"Not authorized" : nil);
        return;
    }
    dispatch_async(_queue, ^{
        size_t total = listCopy.count;
        mg_input_contact *inputs = (mg_input_contact *)calloc(total, sizeof(mg_input_contact));
        size_t inCount = 0;
        if (inputs) {
            for (id obj in listCopy) {
                if (![obj isKindOfClass:[NSDictionary class]]) continue;
                NSDictionary *dict = (NSDictionary *)obj;
                NSString *phone = [dict objectForKey:@"phone"];
                NSString *firstName = [dict objectForKey:@"firstName"];
                if (!firstName.length) firstName = [dict objectForKey:@"first_name"];
                NSString *lastName = [dict objectForKey:@"lastName"];
                if (!lastName.length) lastName = [dict objectForKey:@"last_name"];
                NSNumber *cidNum = [dict objectForKey:@"clientId"];
                if (!phone.length) continue;
                mg_input_contact *ic = &inputs[inCount];
                ic->client_id = cidNum ? [cidNum longLongValue] : (int64_t)(inCount + 1u);
                snprintf(ic->phone, sizeof(ic->phone), "%s", [phone UTF8String]);
                snprintf(ic->first_name, sizeof(ic->first_name), "%s", firstName.length ? [firstName UTF8String] : "Contact");
                snprintf(ic->last_name, sizeof(ic->last_name), "%s", lastName.length ? [lastName UTF8String] : "");
                inCount++;
            }
        }
        [listCopy release];

        if (!inputs || inCount == 0) {
            free(inputs);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb([NSArray array], inputs ? @"No valid contacts" : @"Out of memory");
            });
            return;
        }

        mg_dialog_record *impRecs = (mg_dialog_record *)calloc(inCount, sizeof(mg_dialog_record));
        size_t impCount = 0;
        char err[128] = {0};
        mg_status st = impRecs
            ? mg_client_import_contacts(_client, inputs, inCount, impRecs, inCount, &impCount, err, sizeof(err))
            : MG_E_NOMEM;
        free(inputs);

        NSMutableArray *impItems = [[NSMutableArray alloc] initWithCapacity:impCount];
        if (st == MG_OK && impRecs) {
            for (size_t i = 0; i < impCount; ++i) {
                MGDialogItem *it = [self dialogItemFromRecord:&impRecs[i]];
                if (it) [impItems addObject:it];
            }
        }
        free(impRecs);

        NSMutableArray *refreshedContacts = nil;
        if (st == MG_OK) {
            mg_dialog_record *allRecs = (mg_dialog_record *)calloc(256, sizeof(mg_dialog_record));
            if (allRecs) {
                size_t allCount = 0;
                if (mg_client_get_contacts(_client, allRecs, 256, &allCount, NULL, 0) == MG_OK) {
                    refreshedContacts = [[NSMutableArray alloc] initWithCapacity:allCount];
                    for (size_t i = 0; i < allCount; ++i) {
                        MGDialogItem *it = [self dialogItemFromRecord:&allRecs[i]];
                        if (it) [refreshedContacts addObject:it];
                    }
                    [refreshedContacts sortUsingComparator:^NSComparisonResult(MGDialogItem *a, MGDialogItem *b) {
                        if (a.online != b.online) return a.online ? NSOrderedAscending : NSOrderedDescending;
                        return [a.title localizedCaseInsensitiveCompare:b.title];
                    }];
                }
                free(allRecs);
            }
        }

        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Import contacts failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                if (refreshedContacts) {
                    [_contactsMemCache release];
                    _contactsMemCache = refreshedContacts;
                }
                [self reloadDialogsMemCacheAsync];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionContactsDidChangeNotification object:nil];
            } else {
                [refreshedContacts release];
            }
            if (cb) cb([impItems autorelease], errStr);
        });
    });
}

- (void)sendAlbumPhotoDatas:(NSArray *)photoDatas caption:(NSString *)caption toDialog:(MGDialogItem *)dialog
                    replyTo:(int32_t)replyToId completion:(void (^)(NSString *error))completion {
    NSArray *photosCopy = [photoDatas copy];
    NSString *cap = [[caption copy] autorelease];
    MGDialogItem *d = [dialog retain];
    void (^cb)(NSString *) = [[completion copy] autorelease];
    if (![self isAuthorized] || !_client || !d || d.peerId == 0 || !photosCopy.count || photosCopy.count > 10) {
        [photosCopy release];
        [d release];
        if (cb) cb(@"Invalid album");
        return;
    }

    dispatch_async(_queue, ^{
        size_t count = photosCopy.count;
        const uint8_t **ptrs = (const uint8_t **)calloc(count, sizeof(const uint8_t *));
        size_t *lens = (size_t *)calloc(count, sizeof(size_t));
        NSMutableArray *heldDatas = [[NSMutableArray alloc] initWithCapacity:count];
        size_t validCount = 0;

        if (ptrs && lens) {
            for (id item in photosCopy) {
                if ([item isKindOfClass:[NSData class]]) {
                    NSData *pd = (NSData *)item;
                    if (pd.length > 0) {
                        [heldDatas addObject:pd];
                        ptrs[validCount] = (const uint8_t *)pd.bytes;
                        lens[validCount] = (size_t)pd.length;
                        validCount++;
                    }
                }
            }
        }

        char err[128] = {0};
        mg_update_events ev;
        memset(&ev, 0, sizeof(ev));
        mg_status st;
        if (!ptrs || !lens) {
            st = MG_E_NOMEM;
        } else if (validCount == 0 || validCount > 10) {
            st = MG_E_ARG;
        } else {
            st = mg_client_send_multi_media(_client, d.peerId, d.peerType, d.accessHash,
                                            ptrs, lens, validCount,
                                            cap.length ? [cap UTF8String] : "",
                                            replyToId, &ev, err, sizeof(err));
        }

        free(ptrs);
        free(lens);
        [heldDatas release];
        if (st == MG_OK && ev.changed_peer_count == 0) {
            mg_client_sync_history(_client, d.peerId, d.peerType, d.accessHash, 15, NULL, 0);
        }
        int64_t pid = d.peerId;
        [photosCopy release];
        [d release];
        NSString *errStr = (st == MG_OK) ? nil : (err[0] ? [NSString stringWithUTF8String:err] : @"Album send failed");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st == MG_OK) {
                [_messagesMemCache removeObjectForKey:[NSNumber numberWithLongLong:pid]];
                [self reloadDialogsMemCacheAsync];
                [[NSNotificationCenter defaultCenter] postNotificationName:MGSessionMessagesDidChangeNotification
                                                                    object:[NSNumber numberWithLongLong:pid]];
            }
            if (cb) cb(errStr);
        });
    });
}

@end
