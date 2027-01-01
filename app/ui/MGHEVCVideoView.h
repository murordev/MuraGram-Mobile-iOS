#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>

/*
 * Software H.265/HEVC video renderer for devices whose hardware decoder
 * cannot handle the stream (Apple A6 / iOS 10).  Audio and master clock
 * come from the supplied AVPlayer; frames are decoded with FFmpeg
 * (libavcodec HEVC) on a low-priority queue and composited into a CALayer.
 * When a hardware-playable H.264 cache is available (or finishes encoding
 * via VideoToolbox/AVAssetWriter), players can switch straight to AVPlayer.
 */
@interface MGHEVCVideoView : UIView

/* YES when the file is a locally stored MP4/MOV with an HEVC sample table that
 * the bundled software HEVC decoder can consume.  Does not touch AVFoundation. */
+ (BOOL)canSoftwareDecodeFileAtPath:(NSString *)path;

/* Returns a cached hardware-decodable H.264 MP4 path for an HEVC file if one
 * has already been generated, or nil otherwise. */
+ (NSString *)cachedH264PathForHEVCPath:(NSString *)path;

- (id)initWithPath:(NSString *)path;

/* Inspects the asset and starts the decode pipeline.  Returns NO when the
 * file has no usable HEVC video track. */
- (BOOL)startWithClockPlayer:(AVPlayer *)player;

- (void)stop;
- (void)setPaused:(BOOL)paused;
- (void)setFillMode:(BOOL)fill;
- (UIImage *)currentFrameImage;

@property (nonatomic, copy) void (^onFailure)(void);
@property (nonatomic, copy) void (^onFirstFrame)(void);
@property (nonatomic, copy) void (^onH264CacheReady)(NSString *h264Path);

@end
