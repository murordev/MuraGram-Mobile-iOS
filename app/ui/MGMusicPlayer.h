#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@class MGMessageItem;

extern NSString *const MGMusicPlayerDidChangeNotification;
extern NSString *const MGMusicPlayerProgressNotification;

@interface MGMusicPlayer : NSObject

+ (MGMusicPlayer *)shared;

- (void)playTracks:(NSArray *)tracks startIndex:(NSUInteger)index playlistTitle:(NSString *)title;
- (void)togglePlayPause;
- (void)playNext;
- (void)playPrevious;
- (void)stop;
- (void)seekToFraction:(float)fraction;
- (void)setPlaybackRate:(float)rate;

- (void)presentFullPlayer;
- (void)collapseToMiniPlayer;

- (BOOL)isActive;
- (BOOL)isPlaying;
- (BOOL)isDownloading;
- (float)downloadProgress;
- (float)rate;
- (MGMessageItem *)currentTrack;
- (NSString *)currentTitle;
- (NSString *)currentArtist;
- (UIImage *)currentArtwork;
- (float)progress;
- (NSTimeInterval)currentTime;
- (NSTimeInterval)duration;
- (NSArray *)playlist;
- (NSUInteger)currentIndex;
- (NSString *)playlistTitle;

@end

@interface MGMusicMiniBar : UIView
@property (nonatomic, assign) BOOL embeddedInContainer;
- (void)refreshState;
@end
