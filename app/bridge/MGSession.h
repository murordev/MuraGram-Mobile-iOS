#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

extern NSString *const MGSessionAuthDidChangeNotification;
extern NSString *const MGSessionDialogsDidChangeNotification;
extern NSString *const MGSessionMessagesDidChangeNotification;
extern NSString *const MGSessionContactsDidChangeNotification;
extern NSString *const MGSessionPhotoDidDownloadNotification;
extern NSString *const MGSessionAvatarDidDownloadNotification;
extern NSString *const MGSessionDocumentDidDownloadNotification;
extern NSString *const MGSessionDocumentProgressNotification;
extern NSString *const MGSessionTypingNotification;
extern NSString *const MGSessionReactionsDidLoadNotification;
extern NSString *const MGSessionCustomEmojiDidLoadNotification;
extern NSString *const MGSessionStickerSetsDidUpdateNotification;
extern NSString *const MGSessionSavedGifsDidUpdateNotification;
extern NSString *const MGSessionVersionGateDidChangeNotification;

typedef enum MGVersionGateState {
    MGVersionGatePending = 0,
    MGVersionGateAllowed = 1,
    MGVersionGateMaintenance = 2,
    MGVersionGateUpdateRequired = 3,
    MGVersionGateBypassed = 4
} MGVersionGateState;

@interface MGDialogItem : NSObject
@property (nonatomic, assign) int64_t peerId;
@property (nonatomic, assign) uint8_t peerType;
@property (nonatomic, assign) int64_t accessHash;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *phone;
@property (nonatomic, copy) NSString *statusText;
@property (nonatomic, copy) NSString *preview;
@property (nonatomic, assign) int32_t date;
@property (nonatomic, copy) NSString *formattedTime;
@property (nonatomic, assign) int32_t unreadCount;
@property (nonatomic, assign) int32_t topMsgId;
@property (nonatomic, assign) BOOL pinned;
@property (nonatomic, assign) BOOL muted;
@property (nonatomic, assign) BOOL verified;
@property (nonatomic, assign) BOOL online;
@property (nonatomic, assign) BOOL isMegagroup;
@property (nonatomic, assign) BOOL isBroadcast;
@property (nonatomic, assign) BOOL isMember;
@property (nonatomic, assign) BOOL lastOutgoing;
@property (nonatomic, assign) int32_t participantsCount;
@property (nonatomic, copy) NSString *lastSenderName;
@property (nonatomic, assign) int64_t avatarPhotoId;
@property (nonatomic, assign) int32_t avatarDcId;
@property (nonatomic, assign) int32_t folderId;
- (BOOL)isGroupChat;
- (BOOL)isBroadcastChannel;
@end

@interface MGBotButtonItem : NSObject
@property (nonatomic, copy) NSString *kind;
@property (nonatomic, assign) NSInteger style;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *payload;
@property (nonatomic, retain) NSData *callbackData;
@end

@interface MGBotCallbackAnswer : NSObject
@property (nonatomic, assign) BOOL alert;
@property (nonatomic, assign) BOOL hasUrl;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSString *url;
@end

@interface MGMessageItem : NSObject
@property (nonatomic, assign) int64_t peerId;
@property (nonatomic, assign) int32_t msgId;
@property (nonatomic, assign) int64_t fromId;
@property (nonatomic, copy) NSString *senderName;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, assign) int32_t date;
@property (nonatomic, copy) NSString *formattedTime;
@property (nonatomic, assign) BOOL outgoing;
@property (nonatomic, assign) BOOL readOutbox;
@property (nonatomic, assign) BOOL mediaUnread;
@property (nonatomic, assign) BOOL roundExpanded;
@property (nonatomic, assign) BOOL roundPlaying;
@property (nonatomic, assign) int32_t replyToMsgId;
@property (nonatomic, copy) NSString *replyAuthor;
@property (nonatomic, copy) NSString *replyPreview;
@property (nonatomic, assign) uint8_t mediaType;
@property (nonatomic, assign) int64_t photoId;
@property (nonatomic, assign) int64_t photoAccessHash;
@property (nonatomic, assign) int32_t photoDcId;
@property (nonatomic, retain) NSData *photoFileRef;
@property (nonatomic, copy) NSString *photoThumbType;
@property (nonatomic, assign) int32_t photoW;
@property (nonatomic, assign) int32_t photoH;
@property (nonatomic, assign) int64_t docId;
@property (nonatomic, assign) int64_t docAccessHash;
@property (nonatomic, assign) int32_t docDcId;
@property (nonatomic, retain) NSData *docFileRef;
@property (nonatomic, assign) int32_t docSize;
@property (nonatomic, copy) NSString *docMime;
@property (nonatomic, copy) NSString *docFileName;
@property (nonatomic, assign) int32_t docW;
@property (nonatomic, assign) int32_t docH;
@property (nonatomic, assign) int32_t docDuration;
@property (nonatomic, copy) NSString *docThumbType;
@property (nonatomic, assign) BOOL docIsSticker;
@property (nonatomic, assign) BOOL docIsGif;
@property (nonatomic, assign) BOOL docIsVoice;
@property (nonatomic, assign) BOOL docIsRound;
@property (nonatomic, copy) NSString *docStickerAlt;
@property (nonatomic, retain) NSData *docWaveform;
@property (nonatomic, retain) NSData *strippedThumb;
@property (nonatomic, copy) NSString *entities;
@property (nonatomic, assign) int64_t groupedId;
@property (nonatomic, retain) NSArray *albumItems;
@property (nonatomic, retain) NSAttributedString *cachedAttrText;
@property (nonatomic, copy) NSString *cachedAttrSource;
@property (nonatomic, assign) BOOL cachedAttrOutgoing;
@property (nonatomic, assign) BOOL cachedBodyPlain;
@property (nonatomic, retain) NSArray *cachedLinks;
@property (nonatomic, assign) BOOL thumbFailed;
@property (nonatomic, assign) CGFloat cachedLayoutWidth;
@property (nonatomic, assign) CGFloat cachedRowHeight;
@property (nonatomic, assign) CGFloat cachedBubbleWidth;
@property (nonatomic, assign) CGFloat cachedBubbleHeight;
@property (nonatomic, assign) CGSize cachedTextSize;
@property (nonatomic, assign) CGSize cachedPhotoSize;
@property (nonatomic, assign) BOOL cachedInlineMeta;
@property (nonatomic, assign) BOOL hasTail;
@property (nonatomic, assign) BOOL mergeTop;
@property (nonatomic, assign) BOOL mergeBottom;
@property (nonatomic, assign) BOOL showSenderName;
@property (nonatomic, assign) int64_t fwdFromId;
@property (nonatomic, assign) uint8_t fwdFromType;
@property (nonatomic, assign) int32_t fwdChannelPost;
@property (nonatomic, copy) NSString *fwdFromName;
@property (nonatomic, assign) BOOL showDateHeader;
@property (nonatomic, copy) NSString *dateHeaderText;
@property (nonatomic, copy) NSString *replyMarkup;
@property (nonatomic, retain) NSArray *parsedMarkupRows;
@property (nonatomic, assign) CGFloat cachedInlineMarkupHeight;
@property (nonatomic, copy) NSString *reactions;
@property (nonatomic, copy) NSString *service;
@property (nonatomic, retain) NSArray *parsedReactions;
@property (nonatomic, assign) CGFloat cachedReactionsHeight;
- (BOOL)hasInlineMarkup;
- (BOOL)hasReplyKeyboard;
- (BOOL)isReplyKeyboardHide;
- (uint32_t)replyMarkupFlags;
- (NSString *)replyMarkupPlaceholder;
- (NSArray *)markupRows;
- (NSArray *)reactionItems;
@end

@interface MGPeerFullInfo : NSObject
@property (nonatomic, assign) int64_t peerId;
@property (nonatomic, assign) uint8_t peerType;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *phone;
@property (nonatomic, copy) NSString *bio;
@property (nonatomic, copy) NSString *statusText;
@property (nonatomic, assign) int32_t membersCount;
@property (nonatomic, assign) int32_t commonChatsCount;
@property (nonatomic, assign) int32_t onlineCount;
@property (nonatomic, assign) BOOL verified;
@property (nonatomic, assign) BOOL online;
@property (nonatomic, assign) BOOL isBot;
@property (nonatomic, assign) BOOL isChannel;
@property (nonatomic, assign) BOOL isMegagroup;
@property (nonatomic, assign) BOOL isBroadcast;
@property (nonatomic, assign) BOOL isMember;
@property (nonatomic, assign) int32_t pinnedMsgId;
@property (nonatomic, assign) int32_t dcId;
@property (nonatomic, assign) BOOL isContact;
@property (nonatomic, assign) int32_t birthdayDay;
@property (nonatomic, assign) int32_t birthdayMonth;
@property (nonatomic, assign) int32_t birthdayYear;
@property (nonatomic, assign) int32_t stargiftsCount;
@property (nonatomic, assign) int64_t personalChannelId;
@property (nonatomic, assign) int64_t personalChannelAccessHash;
@property (nonatomic, assign) int32_t personalChannelMsgId;
@property (nonatomic, assign) int32_t personalChannelMembers;
@property (nonatomic, assign) int32_t personalChannelDate;
@property (nonatomic, copy) NSString *personalChannelTitle;
@property (nonatomic, copy) NSString *personalChannelUsername;
@property (nonatomic, copy) NSString *personalChannelPreview;
@property (nonatomic, retain) MGMessageItem *savedMusic;
@end

@interface MGStarGiftItem : NSObject
@property (nonatomic, assign) int64_t giftId;
@property (nonatomic, assign) int64_t savedId;
@property (nonatomic, assign) int32_t giftNum;
@property (nonatomic, assign) BOOL isUnique;
@property (nonatomic, assign) BOOL pinned;
@property (nonatomic, copy) NSString *modelName;
@property (nonatomic, copy) NSString *patternName;
@property (nonatomic, copy) NSString *backdropName;
@property (nonatomic, assign) int32_t backdropCenterColor;
@property (nonatomic, assign) int32_t backdropEdgeColor;
@property (nonatomic, assign) int32_t backdropPatternColor;
@property (nonatomic, assign) int64_t valueAmount;
@property (nonatomic, copy) NSString *valueCurrency;
@property (nonatomic, assign) int64_t stars;
@property (nonatomic, assign) int64_t convertStars;
@property (nonatomic, assign) int32_t date;
@property (nonatomic, assign) int64_t fromId;
@property (nonatomic, assign) uint8_t fromType;
@property (nonatomic, copy) NSString *fromName;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) BOOL limited;
@property (nonatomic, assign) BOOL nameHidden;
@property (nonatomic, assign) int32_t availabilityRemains;
@property (nonatomic, assign) int32_t availabilityTotal;
@property (nonatomic, retain) MGMessageItem *stickerDoc;
@property (nonatomic, retain) MGMessageItem *patternDoc;
@end

@interface MGDeviceSessionItem : NSObject
@property (nonatomic, assign) int64_t hashId;
@property (nonatomic, copy) NSString *deviceModel;
@property (nonatomic, copy) NSString *platform;
@property (nonatomic, copy) NSString *systemVersion;
@property (nonatomic, copy) NSString *appName;
@property (nonatomic, copy) NSString *appVersion;
@property (nonatomic, copy) NSString *ip;
@property (nonatomic, copy) NSString *country;
@property (nonatomic, assign) int32_t dateActive;
@property (nonatomic, copy) NSString *formattedActive;
@property (nonatomic, assign) BOOL isCurrent;
@end

@interface MGCallLogItem : NSObject
@property (nonatomic, assign) int64_t peerId;
@property (nonatomic, assign) uint8_t peerType;
@property (nonatomic, assign) int64_t accessHash;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) int32_t date;
@property (nonatomic, assign) int32_t duration;
@property (nonatomic, assign) BOOL outgoing;
@property (nonatomic, assign) BOOL video;
@property (nonatomic, assign) BOOL missed;
@property (nonatomic, retain) NSArray *messageIds;
@end

@interface MGStickerSetItem : NSObject
@property (nonatomic, assign) int64_t setId;
@property (nonatomic, assign) int64_t accessHash;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *shortName;
@property (nonatomic, assign) int32_t count;
@property (nonatomic, assign) BOOL animated;
@end

@interface MGSearchMessageHit : NSObject
@property (nonatomic, retain) MGDialogItem *dialog;
@property (nonatomic, retain) MGMessageItem *message;
@end

@interface MGGlobalSearchResult : NSObject
@property (nonatomic, retain) NSArray *localDialogs;
@property (nonatomic, retain) NSArray *globalPeers;
@property (nonatomic, retain) NSArray *messages;
@end

typedef enum MGStorageCategory {
    MGStorageCategoryPhotos = 0,
    MGStorageCategoryVideos = 1,
    MGStorageCategoryAudio = 2,
    MGStorageCategoryStickers = 3,
    MGStorageCategoryFiles = 4,
    MGStorageCategoryOther = 5
} MGStorageCategory;

@interface MGSession : NSObject

+ (MGSession *)shared;
+ (NSString *)formatStatusCode:(NSString *)rawStatus;
+ (NSString *)formatParticipantCount:(int32_t)count broadcast:(BOOL)broadcast;

- (BOOL)hasEmbeddedCredentials;
- (BOOL)isAuthorized;
- (int64_t)selfUserId;
- (NSString *)selfDisplayName;
- (NSString *)selfUsername;
- (NSString *)selfPhone;

/* Version gate & update management */
- (NSString *)connectionStatusText;
- (MGVersionGateState)versionGateState;
- (NSString *)gateServerVersion;
- (NSString *)localAppVersion;
- (BOOL)isOfflineReadOnly;
- (BOOL)isVersionGateBypassed;
- (void)checkAppVersionWithCompletion:(void (^)(MGVersionGateState state, NSString *serverVersion, BOOL offline))completion;
- (void)skipVersionGateForCurrentLaunch;
- (void)destroyAllLocalDataWithCompletion:(void (^)(void))completion;
- (void)downloadUpdateIPAWithProgress:(void (^)(float progress, int64_t received, int64_t total))progress
                           completion:(void (^)(NSString *filePath, NSString *error))completion;
- (void)cancelUpdateDownload;
- (NSString *)downloadedUpdatePath;
- (BOOL)openDownloadedUpdateInInstallerError:(NSString **)outError;
- (NSURL *)githubReleasesURL;

- (void)logout;

- (void)sendCodeToPhone:(NSString *)phone completion:(void (^)(NSString *phoneCodeHash, NSString *error))completion;
- (int32_t)lastSentCodeLength;
- (void)signInWithPhone:(NSString *)phone hash:(NSString *)hash code:(NSString *)code
             completion:(void (^)(BOOL need2FA, NSString *error))completion;
- (void)pollQrLoginWithCompletion:(void (^)(NSString *loginUrl, int32_t expires, BOOL loggedIn, BOOL need2FA, NSString *error))completion;
- (void)checkPassword:(NSString *)password completion:(void (^)(NSString *error))completion;

- (NSArray *)cachedDialogs;
- (void)syncDialogsWithCompletion:(void (^)(NSString *error))completion;

- (NSArray *)cachedMessagesForPeer:(int64_t)peerId;
- (NSArray *)cachedRecentStickers;
- (NSArray *)stickerPanelItems;
- (void)loadStickerDocsIfNeeded;
- (void)syncHistoryForDialog:(MGDialogItem *)dialog completion:(void (^)(NSString *error))completion;
- (void)loadOlderMessagesForDialog:(MGDialogItem *)dialog offsetId:(int32_t)offsetId
                        completion:(void (^)(BOOL hasMore, NSString *error))completion;
- (void)loadHistoryAroundMessageId:(int32_t)msgId forDialog:(MGDialogItem *)dialog
                        completion:(void (^)(NSString *error))completion;
- (void)loadPinnedMessagesForDialog:(MGDialogItem *)dialog
                         completion:(void (^)(NSArray *messages, NSString *error))completion;
- (void)loadSharedMediaForDialog:(MGDialogItem *)dialog filterKind:(int)filterKind query:(NSString *)query
                        offsetId:(int32_t)offsetId limit:(int32_t)limit
                      completion:(void (^)(NSArray *messages, int32_t totalCount, NSString *error))completion;
- (void)pinMessageId:(int32_t)msgId inDialog:(MGDialogItem *)dialog unpin:(BOOL)unpin
          completion:(void (^)(NSString *error))completion;
- (MGDialogItem *)peerDialogForId:(int64_t)peerId peerType:(uint8_t)peerType fallbackTitle:(NSString *)title;
- (void)loadFullInfoForDialog:(MGDialogItem *)dialog completion:(void (^)(MGPeerFullInfo *info, NSString *error))completion;
- (void)loadSavedStarGiftsForDialog:(MGDialogItem *)dialog offset:(NSString *)offset limit:(int32_t)limit
                         completion:(void (^)(NSArray *gifts, int32_t totalCount, NSString *nextOffset, NSString *error))completion;
- (void)addContactForDialog:(MGDialogItem *)dialog completion:(void (^)(NSString *error))completion;
- (void)updateContactForDialog:(MGDialogItem *)dialog firstName:(NSString *)firstName lastName:(NSString *)lastName
                    completion:(void (^)(NSString *error))completion;
- (void)deleteContactForDialog:(MGDialogItem *)dialog completion:(void (^)(NSString *error))completion;
- (void)loadSavedMusicForDialog:(MGDialogItem *)dialog offset:(int32_t)offset limit:(int32_t)limit
                     completion:(void (^)(NSArray *tracks, int32_t totalCount, NSString *error))completion;
- (void)saveMusicMessage:(MGMessageItem *)msg unsave:(BOOL)unsave completion:(void (^)(NSString *error))completion;
- (BOOL)isSavedMusicDocId:(int64_t)docId;
- (void)sendMessage:(NSString *)text toDialog:(MGDialogItem *)dialog replyTo:(int32_t)replyToId
          completion:(void (^)(NSString *error))completion;
- (void)sendReaction:(NSString *)emoticon toDialog:(MGDialogItem *)dialog messageId:(int32_t)msgId
          completion:(void (^)(NSString *error))completion;
- (NSArray *)recentReactions;
- (NSString *)normalizeReactionKey:(NSString *)emoji;
- (void)preloadReactionsTgs;
- (NSData *)reactionTgsDataForEmoji:(NSString *)emoji kind:(NSInteger)kind; /* 0=select, 1=appear, 2=activate, 3=around, 4=center */
- (UIImage *)cachedCustomEmojiImageForDocId:(int64_t)docId size:(CGFloat)size;
- (void)requestCustomEmojiImagesForDocIds:(NSArray *)docIds size:(CGFloat)size;
- (NSData *)cachedTgsDataForMessage:(MGMessageItem *)msg;
- (void)forwardMessageId:(int32_t)msgId fromDialog:(MGDialogItem *)fromDialog toDialog:(MGDialogItem *)toDialog
              completion:(void (^)(NSString *error))completion;
- (void)sendPhotoData:(NSData *)jpegData caption:(NSString *)caption toDialog:(MGDialogItem *)dialog
           completion:(void (^)(NSString *error))completion;

- (void)setMuted:(BOOL)muted forDialog:(MGDialogItem *)dialog
      completion:(void (^)(NSString *error))completion;
- (void)leaveDialog:(MGDialogItem *)dialog completion:(void (^)(NSString *error))completion;
- (void)resolveTelegramLink:(NSString *)urlOrUsername
                 completion:(void (^)(MGDialogItem *dialog, int32_t targetMsgId, NSString *error))completion;

- (NSString *)cachedPhotoPathForMessage:(MGMessageItem *)msg;
- (BOOL)isPhotoCachedForMessage:(MGMessageItem *)msg;
- (UIImage *)cachedFullPhotoImageForMessage:(MGMessageItem *)msg;
- (void)cacheFullPhotoImage:(UIImage *)image forPhotoId:(int64_t)photoId;
- (void)setMediaDecodeSuspended:(BOOL)suspended;
- (UIImage *)cachedPhotoImageForMessage:(MGMessageItem *)msg size:(CGSize)size hasCaption:(BOOL)hasCaption;
- (UIImage *)cachedTileImageForMessage:(MGMessageItem *)msg size:(CGSize)size;
- (void)downloadPhotoForMessage:(MGMessageItem *)msg completion:(void (^)(NSString *filePath))completion;
- (void)downloadGridTileForMessage:(MGMessageItem *)msg;

- (void)calculateStorageUsageWithCompletion:(void (^)(NSArray *categoryBytes, uint64_t totalBytes))completion;
- (void)clearStorageCategories:(NSArray *)categories completion:(void (^)(uint64_t freedBytes))completion;
- (NSUInteger)keepMediaOption;
- (void)setKeepMediaOption:(NSUInteger)option;
+ (NSString *)formatByteCount:(uint64_t)bytes;

- (NSString *)cachedThumbPathForMessage:(MGMessageItem *)msg;
+ (UIImage *)decodeImageAtPath:(NSString *)path;
- (UIImage *)cachedThumbImageForMessage:(MGMessageItem *)msg size:(CGSize)size hasCaption:(BOOL)hasCaption;
- (UIImage *)cachedPanelThumbForMessage:(MGMessageItem *)msg size:(CGSize)size isBlur:(BOOL *)outIsBlur;
- (BOOL)hasDiskThumbForMessage:(MGMessageItem *)msg;
- (void)downloadThumbForMessage:(MGMessageItem *)msg completion:(void (^)(NSString *filePath))completion;
- (NSString *)cachedDocumentPathForMessage:(MGMessageItem *)msg;
- (NSString *)documentFileNameForMessage:(MGMessageItem *)msg;
- (BOOL)isDocumentCachedForMessage:(MGMessageItem *)msg;
- (BOOL)isDocumentDownloading:(int64_t)docId;
- (void)documentStateForMessage:(MGMessageItem *)msg
                     downloading:(BOOL *)outDl
                          cached:(BOOL *)outCached
                        progress:(float *)outProg
                        received:(int64_t *)outRec;
- (float)downloadProgressForDocument:(int64_t)docId;
- (int64_t)downloadedBytesForDocument:(int64_t)docId;
- (void)downloadDocumentForMessage:(MGMessageItem *)msg completion:(void (^)(NSString *filePath))completion;
- (void)downloadDocumentForMessage:(MGMessageItem *)msg
               completionWithError:(void (^)(NSString *filePath, NSString *error))completion;
- (void)sendDocumentAtPath:(NSString *)path fileName:(NSString *)fileName mimeType:(NSString *)mime
                 mediaKind:(uint8_t)mediaKind width:(int32_t)width height:(int32_t)height
                  duration:(int32_t)duration caption:(NSString *)caption
                  toDialog:(MGDialogItem *)dialog completion:(void (^)(NSString *error))completion;
- (void)sendExistingDocument:(MGMessageItem *)msg caption:(NSString *)caption toDialog:(MGDialogItem *)dialog
                  completion:(void (^)(NSString *error))completion;
- (void)sendBotCallbackForMessage:(MGMessageItem *)msg data:(NSData *)data isGame:(BOOL)isGame
                       completion:(void (^)(MGBotCallbackAnswer *answer, NSString *error))completion;
- (void)startBotForDialog:(MGDialogItem *)dialog startParam:(NSString *)startParam
               completion:(void (^)(NSString *error))completion;
- (void)loadGreetingStickerWithCompletion:(void (^)(MGMessageItem *sticker))completion;
- (NSArray *)searchLocalMessagesForQuery:(NSString *)query;
- (void)searchGlobalWithQuery:(NSString *)query
                   completion:(void (^)(MGGlobalSearchResult *result, NSString *error))completion;
- (void)deleteMessage:(MGMessageItem *)msg inDialog:(MGDialogItem *)dialog revoke:(BOOL)revoke
           completion:(void (^)(NSString *error))completion;
- (void)prepareVoiceWavForMessage:(MGMessageItem *)msg
                       completion:(void (^)(NSString *wavPath, NSString *error))completion;
- (void)markMediaReadForMessage:(MGMessageItem *)msg inDialog:(MGDialogItem *)dialog;
- (void)sendOnlineStatusOffline:(BOOL)offline;
- (void)sendTyping:(uint8_t)typingKind forDialog:(MGDialogItem *)dialog;

- (NSArray *)cachedDialogFilters;
- (void)syncDialogFiltersWithCompletion:(void (^)(NSArray *filters, NSString *error))completion;
- (void)setFolderId:(int32_t)folderId forDialog:(MGDialogItem *)dialog completion:(void (^)(NSString *error))completion;

- (NSString *)avatarCachePathForPeer:(int64_t)peerId;
- (UIImage *)cachedAvatarImageForPeer:(int64_t)peerId size:(CGSize)size;
- (void)ensureAvatarForPeer:(int64_t)peerId;
- (MGDialogItem *)memDialogForPeer:(int64_t)peerId;

- (NSArray *)cachedContacts;
- (void)syncContactsWithCompletion:(void (^)(NSArray *contacts, NSString *error))completion;

- (NSArray *)cachedAuthorizations;
- (void)loadAuthorizationsWithCompletion:(void (^)(NSArray *sessions, NSString *error))completion;
- (void)resetAuthorizationHash:(int64_t)hashId completion:(void (^)(NSString *error))completion;

- (void)markReadForDialog:(MGDialogItem *)dialog maxMsgId:(int32_t)maxId;
- (void)syncUpdatesNow;
- (void)syncChatThemes;

/* Task H: Calls, Profile/Username, Blocked, Notify, Privacy, TTL, Dialog actions, Filters, Stickers */
- (NSArray *)cachedCallLog;
- (void)syncCallLogWithCompletion:(void (^)(NSArray *calls, NSString *error))completion;
- (void)deleteCallMessages:(NSArray *)msgIds inDialog:(MGDialogItem *)dialog revoke:(BOOL)revoke completion:(void (^)(NSString *error))completion;
- (void)deleteAllCallHistoryRevoke:(BOOL)revoke completion:(void (^)(NSString *error))completion;

- (void)updateProfileFirstName:(NSString *)firstName lastName:(NSString *)lastName bio:(NSString *)bio completion:(void (^)(NSString *error))completion;
- (void)checkUsername:(NSString *)username completion:(void (^)(BOOL available, NSString *error))completion;
- (void)updateUsername:(NSString *)username completion:(void (^)(NSString *error))completion;

- (void)loadBlockedPeersWithCompletion:(void (^)(NSArray *peers, NSString *error))completion;
- (void)blockPeer:(MGDialogItem *)peer completion:(void (^)(NSString *error))completion;
- (void)unblockPeer:(MGDialogItem *)peer completion:(void (^)(NSString *error))completion;

- (void)loadNotifySettingsWithCompletion:(void (^)(NSDictionary *settings, NSString *error))completion;
- (void)updateNotifySettingsForCategory:(NSInteger)category muted:(BOOL)muted completion:(void (^)(NSString *error))completion;
- (void)resetNotifySettingsWithCompletion:(void (^)(NSString *error))completion;
- (void)setContactSignUpNotification:(BOOL)enabled completion:(void (^)(NSString *error))completion;

- (void)loadPrivacyRuleForKey:(NSInteger)keyKind completion:(void (^)(NSInteger ruleKind, NSString *error))completion;
- (void)setPrivacyRuleForKey:(NSInteger)keyKind ruleKind:(NSInteger)ruleKind completion:(void (^)(NSString *error))completion;
- (void)loadGlobalPrivacyWithCompletion:(void (^)(BOOL archiveAndMute, int32_t accountTTLDays, int32_t historyTTLPeriod, NSString *error))completion;
- (void)setGlobalPrivacyArchiveAndMute:(BOOL)archiveAndMute completion:(void (^)(NSString *error))completion;
- (void)setAccountTTL:(int32_t)days completion:(void (^)(NSString *error))completion;
- (void)setDefaultHistoryTTL:(int32_t)period completion:(void (^)(NSString *error))completion;

- (void)toggleDialogPin:(MGDialogItem *)dialog pinned:(BOOL)pinned completion:(void (^)(NSString *error))completion;
- (void)markDialogUnread:(MGDialogItem *)dialog unread:(BOOL)unread completion:(void (^)(NSString *error))completion;
- (void)createGroupWithTitle:(NSString *)title
                    dialogs:(NSArray *)dialogs
                 completion:(void (^)(int64_t peerId, NSString *error))completion;
- (void)createChannelWithTitle:(NSString *)title
                         about:(NSString *)about
                    completion:(void (^)(int64_t peerId, NSString *error))completion;
- (void)deleteDialogHistory:(MGDialogItem *)dialog revoke:(BOOL)revoke completion:(void (^)(NSString *error))completion;

- (void)loadStickerSetsWithCompletion:(void (^)(NSArray *sets, NSString *error))completion;
- (void)loadStickerDocsForSet:(MGStickerSetItem *)setItem completion:(void (^)(NSArray *docs, NSString *error))completion;
- (void)loadSavedGifsWithCompletion:(void (^)(NSArray *gifs, NSString *error))completion;
- (void)uninstallStickerSet:(MGStickerSetItem *)setItem completion:(void (^)(NSString *error))completion;
- (void)updateDialogFilterId:(int32_t)filterId title:(NSString *)title completion:(void (^)(NSString *error))completion;

- (void)resendCodeToPhone:(NSString *)phone hash:(NSString *)hash
               completion:(void (^)(NSString *phoneCodeHash, NSString *error))completion;
- (void)editMessageId:(int32_t)msgId text:(NSString *)text inDialog:(MGDialogItem *)dialog
           completion:(void (^)(NSString *error))completion;
- (void)joinChannelForDialog:(MGDialogItem *)dialog
                  completion:(void (^)(NSString *error))completion;
- (void)loadContentSettingsWithCompletion:(void (^)(BOOL sensitiveEnabled, BOOL canChange, NSString *error))completion;
- (void)setSensitiveContentEnabled:(BOOL)enabled
                        completion:(void (^)(NSString *error))completion;
- (void)saveDraft:(NSString *)text forDialog:(MGDialogItem *)dialog replyToMsgId:(int32_t)replyToMsgId
       completion:(void (^)(NSString *error))completion;
- (NSString *)draftForDialog:(MGDialogItem *)dialog;
- (void)translateText:(NSString *)text toLang:(NSString *)toLang
           completion:(void (^)(NSString *translatedText, NSString *error))completion;
- (void)transcribeAudioForDialog:(MGDialogItem *)dialog messageId:(int32_t)msgId
                      completion:(void (^)(NSString *text, BOOL pending, int64_t transcriptionId, NSString *error))completion;
- (void)uploadProfilePhotoData:(NSData *)jpegData completion:(void (^)(NSString *error))completion;
- (void)sendVoteOptions:(NSArray *)options forDialog:(MGDialogItem *)dialog messageId:(int32_t)msgId
             completion:(void (^)(NSString *error))completion;
- (void)importContacts:(NSArray *)contacts completion:(void (^)(NSArray *imported, NSString *error))completion;
- (void)sendAlbumPhotoDatas:(NSArray *)photoDatas caption:(NSString *)caption toDialog:(MGDialogItem *)dialog
                    replyTo:(int32_t)replyToId completion:(void (^)(NSString *error))completion;

@end
