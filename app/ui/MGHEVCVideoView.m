#import "MGHEVCVideoView.h"
#import <Accelerate/Accelerate.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <pthread.h>
#import <math.h>
#include <stdarg.h>

#include "libavcodec/avcodec.h"
#include "libavutil/frame.h"
#include "libavutil/mem.h"
#include "libavutil/pixfmt.h"
#include "MGMP4Demuxer.h"

#if defined(__arm__) && !defined(__aarch64__)
static const NSUInteger kMGHEVCMaxQueuedFrames = 4;
#else
static const NSUInteger kMGHEVCMaxQueuedFrames = 8;
#endif

static void MGHEVCDropMachThread(mach_port_t thr) {
    thread_precedence_policy_data_t prec;
    prec.importance = -15;
    thread_policy_set(thr, THREAD_PRECEDENCE_POLICY, (thread_policy_t)&prec, THREAD_PRECEDENCE_POLICY_COUNT);
}

static void MGHEVCDropThreadPriority(void) {
    [NSThread setThreadPriority:0.20];
    typedef int (*qos_fn_t)(int, int);
    static qos_fn_t fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fn = (qos_fn_t)dlsym(RTLD_DEFAULT, "pthread_set_qos_class_self_np");
    });
    if (fn) {
        /* QOS_CLASS_UTILITY = 0x11 */
        fn(0x11, 0);
    }
    mach_port_t selfPort = mach_thread_self();
    MGHEVCDropMachThread(selfPort);
    mach_port_deallocate(mach_task_self(), selfPort);
}

static void MGHEVCDropAVCodecWorkerPriorities(void) {
    thread_act_array_t threads = NULL;
    mach_msg_type_number_t count = 0;
    if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS) return;
    for (mach_msg_type_number_t i = 0; i < count; i++) {
        pthread_t pt = pthread_from_mach_thread_np(threads[i]);
        if (pt) {
            char name[64] = {0};
            if (pthread_getname_np(pt, name, sizeof(name)) == 0 && strncmp(name, "av:", 3) == 0) {
                MGHEVCDropMachThread(threads[i]);
            }
        }
        mach_port_deallocate(mach_task_self(), threads[i]);
    }
    vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(thread_t));
}

static void MGHEVCLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSLog(@"%@", msg);

    @try {
        NSArray *paths = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
        NSString *cacheDir = paths.count ? [paths objectAtIndex:0] : nil;
        if (cacheDir.length) {
            NSString *logPath = [cacheDir stringByAppendingPathComponent:@"mg_hevc.log"];
            NSFileManager *fm = [NSFileManager defaultManager];
            NSDictionary *attrs = [fm attributesOfItemAtPath:logPath error:NULL];
            if (attrs && [attrs fileSize] > 24 * 1024) {
                [fm removeItemAtPath:logPath error:NULL];
            }
            if (![fm fileExistsAtPath:logPath]) {
                [fm createFileAtPath:logPath contents:[NSData data] attributes:nil];
            }
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:logPath];
            if (fh) {
                [fh seekToEndOfFile];
                NSString *line = [NSString stringWithFormat:@"%.3f %@\n", [NSDate timeIntervalSinceReferenceDate], msg];
                NSData *d = [line dataUsingEncoding:NSUTF8StringEncoding];
                if (d) [fh writeData:d];
                [fh closeFile];
            }
        }
    } @catch (NSException *ex) {
        (void)ex;
    }
    [msg release];
}

#pragma mark - Pixel Buffer Pool

@interface MGHEVCPixelBuf : NSObject {
    @public
    void *_bytes;
    size_t _capacity;
    BOOL _inUse;
}
@end

@implementation MGHEVCPixelBuf
- (void)dealloc {
    free(_bytes);
    _bytes = NULL;
    [super dealloc];
}
@end

static void MGHEVCReleasePoolBuf(void *info, const void *data, size_t size) {
    (void)data; (void)size;
    MGHEVCPixelBuf *buf = (MGHEVCPixelBuf *)info;
    if (buf) {
        @synchronized(buf) {
            buf->_inUse = NO;
        }
        [buf release];
    }
}

#pragma mark - MP4 hvcC fallback

static uint32_t MGReadBE32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static uint64_t MGReadBE64(const uint8_t *p) {
    return ((uint64_t)MGReadBE32(p) << 32) | (uint64_t)MGReadBE32(p + 4);
}

static NSData *MGScanBoxesForHVCC(const uint8_t *p, size_t len) {
    size_t off = 0;
    while (off + 8 <= len) {
        uint64_t size = MGReadBE32(p + off);
        uint32_t type = MGReadBE32(p + off + 4);
        size_t hdr = 8;
        if (size == 1) {
            if (off + 16 > len) break;
            size = MGReadBE64(p + off + 8);
            hdr = 16;
        } else if (size == 0) {
            size = len - off;
        }
        if (size < hdr || size > len - off) break;

        const uint8_t *payload = p + off + hdr;
        size_t payloadLen = (size_t)size - hdr;

        if (type == 0x68766343) { /* hvcC */
            if (payloadLen >= 23) return [NSData dataWithBytes:payload length:payloadLen];
        } else if (type == 0x6D6F6F76 || type == 0x7472616B || type == 0x6D646961 ||
                   type == 0x6D696E66 || type == 0x7374626C) { /* moov trak mdia minf stbl */
            NSData *found = MGScanBoxesForHVCC(payload, payloadLen);
            if (found) return found;
        } else if (type == 0x73747364) { /* stsd */
            if (payloadLen >= 8) {
                const uint8_t *entry = payload + 8;
                size_t entriesLen = payloadLen - 8;
                size_t eoff = 0;
                while (eoff + 8 <= entriesLen) {
                    uint32_t esz = MGReadBE32(entry + eoff);
                    if (esz < 8 || esz > entriesLen - eoff) break;
                    if (esz > 86) {
                        NSData *found = MGScanBoxesForHVCC(entry + eoff + 8 + 78, esz - 8 - 78);
                        if (found) return found;
                    }
                    eoff += esz;
                }
            }
        }
        off += (size_t)size;
    }
    return nil;
}

static NSData *MGFindHVCCInMP4(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
    if (!data.length) return nil;
    return MGScanBoxesForHVCC((const uint8_t *)data.bytes, data.length);
}

static BOOL MGHEVCIsNonRefSample(const uint8_t *bytes, size_t total, NSInteger nalLenSize) {
    if (!bytes || total < (size_t)nalLenSize + 2) return NO;
    size_t off = 0;
    BOOL hasVCL = NO;
    BOOL hasRef = NO;
    while (off + (size_t)nalLenSize <= total) {
        uint32_t len = 0;
        for (NSInteger i = 0; i < nalLenSize; ++i) {
            len = (len << 8) | bytes[off + (size_t)i];
        }
        off += (size_t)nalLenSize;
        if (len == 0 || off + len > total) break;
        if (len >= 2) {
            uint8_t ntype = (bytes[off] >> 1) & 0x3f;
            if (ntype < 32) {
                hasVCL = YES;
                if (ntype != 0 && ntype != 2 && ntype != 4 && ntype != 6 && ntype != 8) {
                    hasRef = YES;
                    break;
                }
            }
        }
        off += len;
    }
    return hasVCL && !hasRef;
}

#pragma mark - Hardware H.264 Cache Helpers

static NSString *MGHEVCH264CacheDir(void) {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
    NSString *base = paths.count ? [paths objectAtIndex:0] : NSTemporaryDirectory();
    NSString *dir = [base stringByAppendingPathComponent:@"MGHEVCH264"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return dir;
}

static NSString *MGHEVCH264TargetPath(NSString *srcPath) {
    if (!srcPath.length) return nil;
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:srcPath error:NULL];
    unsigned long long fsize = attrs ? [attrs fileSize] : 0ULL;
    NSString *base = [[srcPath lastPathComponent] stringByDeletingPathExtension];
    if (!base.length) base = @"video";
    NSString *name = [NSString stringWithFormat:@"%@_%llu.mp4", base, fsize];
    return [MGHEVCH264CacheDir() stringByAppendingPathComponent:name];
}

static dispatch_queue_t MGHEVCTranscodeQueue(void) {
    static dispatch_queue_t q = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.muragram.hevc.h264cache", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

static NSMutableSet *MGHEVCActiveTranscodes(void) {
    static NSMutableSet *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [[NSMutableSet alloc] init];
    });
    return s;
}

#pragma mark - Frame

@interface MGHEVCVideoFrame : NSObject {
    double _pts;
    CGImageRef _image;
}
@property (nonatomic, assign) double pts;
@property (nonatomic, assign) CGImageRef image;
@end

@implementation MGHEVCVideoFrame
@synthesize pts = _pts;
@synthesize image = _image;
- (void)dealloc {
    if (_image) {
        CGImageRelease(_image);
        _image = NULL;
    }
    [super dealloc];
}
@end

#pragma mark - View

@interface MGHEVCVideoView () {
    NSString *_path;
    AVPlayer *_clockPlayer; /* not retained */
    CALayer *_imageLayer;

    dispatch_queue_t _decodeQueue;
    NSCondition *_cond;
    NSMutableArray *_frames;
    NSMutableArray *_pixelPool;
    uint8_t *_downY;
    uint8_t *_downCb;
    uint8_t *_downCr;
    size_t _downYCap;
    size_t _downCCap;

    CADisplayLink *_displayLink;
    NSUInteger _generation;
    BOOL _stopped;
    BOOL _paused;
    BOOL _failed;
    BOOL _hasPresented;
    BOOL _firstFrameNotified;
    BOOL _decodeFinished;
    BOOL _transcodeTriggered;
    double _lastPresentedPTS;
    double _lastDecodedPTS;
    double _lastClockTime;
    double _clockTime;
    double _startedAt;
    double _lastRestartAt;
    NSUInteger _decodedCount;
    NSUInteger _droppedCount;
    BOOL _fillMode;
    CGSize _videoNaturalSize;
    CGFloat _videoRotation;

    vImage_YpCbCrToARGB _yuvInfo;
    BOOL _yuvInfoReady;
    BOOL _fullRange;
    int _matrixCoef;
    NSInteger _nalLengthSize;
}
@end

@implementation MGHEVCVideoView

@synthesize onFailure = _onFailure;
@synthesize onFirstFrame = _onFirstFrame;
@synthesize onH264CacheReady = _onH264CacheReady;

+ (NSString *)cachedH264PathForHEVCPath:(NSString *)path {
    NSString *cand = MGHEVCH264TargetPath(path);
    if (!cand.length) return nil;
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:cand error:NULL];
    if (attrs && [attrs fileSize] > 1024) return cand;
    return nil;
}

+ (BOOL)canSoftwareDecodeFileAtPath:(NSString *)path {
    if (!path.length) return NO;
    MGMP4Track track;
    if (mg_mp4_open([path fileSystemRepresentation], &track) != 0) return NO;
    BOOL ok = (track.hvcc_len >= 23 && track.sample_count > 0 &&
               track.nal_length_size >= 1 && track.nal_length_size <= 4);
    mg_mp4_close(&track);
    return ok;
}

- (id)initWithPath:(NSString *)path {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _path = [path copy];
        _frames = [[NSMutableArray alloc] init];
        _pixelPool = [[NSMutableArray alloc] init];
        _cond = [[NSCondition alloc] init];
        _nalLengthSize = 4;
        _matrixCoef = 1;
        self.backgroundColor = [UIColor blackColor];
        self.userInteractionEnabled = NO;

        _imageLayer = [[CALayer layer] retain];
        _imageLayer.backgroundColor = [UIColor blackColor].CGColor;
        _imageLayer.contentsGravity = kCAGravityResizeAspect;
        _imageLayer.masksToBounds = YES;
        [self.layer addSublayer:_imageLayer];

        vImage_YpCbCrPixelRange range = { 16, 128, 235, 240, 255, 0, 255, 255 };
        vImage_Error e = vImageConvert_YpCbCrToARGB_GenerateConversion(kvImage_YpCbCrToARGBMatrix_ITU_R_709_2,
                                                                       &range, &_yuvInfo,
                                                                       kvImage420Yp8_Cb8_Cr8,
                                                                       kvImageARGB8888,
                                                                       kvImageNoFlags);
        _yuvInfoReady = (e == kvImageNoError);
    }
    return self;
}

- (void)dealloc {
    [self stop];
    if (_decodeQueue) {
        dispatch_release(_decodeQueue);
        _decodeQueue = NULL;
    }
    free(_downY); _downY = NULL;
    free(_downCb); _downCb = NULL;
    free(_downCr); _downCr = NULL;
    [_path release];
    [_imageLayer release];
    [_frames release];
    [_pixelPool release];
    [_cond release];
    [_onFailure release];
    [_onFirstFrame release];
    [_onH264CacheReady release];
    [super dealloc];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self updateImageLayerGeometry];
}

- (void)updateImageLayerGeometry {
    CGRect b = self.bounds;
    if (b.size.width < 1.0f || b.size.height < 1.0f) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_videoNaturalSize.width < 1.0f || _videoNaturalSize.height < 1.0f) {
        _imageLayer.transform = CATransform3DIdentity;
        _imageLayer.frame = b;
    } else {
        CGFloat w = _videoNaturalSize.width;
        CGFloat h = _videoNaturalSize.height;
        BOOL quarter = fabs(sin(_videoRotation)) > 0.7;
        CGFloat dispW = quarter ? h : w;
        CGFloat dispH = quarter ? w : h;
        CGFloat sx = b.size.width / dispW;
        CGFloat sy = b.size.height / dispH;
        CGFloat s = _fillMode ? MAX(sx, sy) : MIN(sx, sy);
        _imageLayer.bounds = CGRectMake(0.0f, 0.0f, w, h);
        _imageLayer.position = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
        _imageLayer.transform = CATransform3DConcat(CATransform3DMakeRotation(_videoRotation, 0.0f, 0.0f, 1.0f),
                                                    CATransform3DMakeScale(s, s, 1.0f));
    }
    [CATransaction commit];
}

- (void)setFillMode:(BOOL)fill {
    _fillMode = fill;
    [self updateImageLayerGeometry];
}

- (void)setPaused:(BOOL)paused {
    [_cond lock];
    _paused = paused;
    [_cond broadcast];
    [_cond unlock];
}

- (UIImage *)currentFrameImage {
    id contents = _imageLayer.contents;
    if (!contents) return nil;
    CGImageRef cg = (CGImageRef)contents;
    UIImageOrientation orient = UIImageOrientationUp;
    int q = ((int)llround(_videoRotation / (M_PI / 2.0))) & 3;
    if (q == 1) orient = UIImageOrientationRight;
    else if (q == 2) orient = UIImageOrientationDown;
    else if (q == 3) orient = UIImageOrientationLeft;
    return [UIImage imageWithCGImage:cg scale:1.0f orientation:orient];
}

- (void)configureColorConversionForFullRange:(BOOL)full matrix:(int)coef {
    vImage_YpCbCrPixelRange range = full
        ? (vImage_YpCbCrPixelRange){ 0, 128, 255, 255, 255, 0, 255, 255 }
        : (vImage_YpCbCrPixelRange){ 16, 128, 235, 240, 255, 0, 255, 255 };
    const vImage_YpCbCrToARGBMatrix *matrix = kvImage_YpCbCrToARGBMatrix_ITU_R_709_2;
    if (coef == 5 || coef == 6) {
        matrix = kvImage_YpCbCrToARGBMatrix_ITU_R_601_4;
    }
    vImage_Error e = vImageConvert_YpCbCrToARGB_GenerateConversion(matrix,
                                                                   &range, &_yuvInfo,
                                                                   kvImage420Yp8_Cb8_Cr8,
                                                                   kvImageARGB8888,
                                                                   kvImageNoFlags);
    _yuvInfoReady = (e == kvImageNoError);
}

- (MGHEVCPixelBuf *)acquirePixelBufWithSize:(size_t)bytesNeeded {
    for (MGHEVCPixelBuf *b in _pixelPool) {
        @synchronized(b) {
            if (!b->_inUse && b->_capacity >= bytesNeeded) {
                b->_inUse = YES;
                return [b retain];
            }
        }
    }
    MGHEVCPixelBuf *b = [[MGHEVCPixelBuf alloc] init];
    b->_bytes = malloc(bytesNeeded);
    if (!b->_bytes) {
        [b release];
        return nil;
    }
    b->_capacity = bytesNeeded;
    b->_inUse = YES;
    if (_pixelPool.count < (kMGHEVCMaxQueuedFrames + 4)) {
        [_pixelPool addObject:b];
    }
    return b;
}

#pragma mark - Public

- (BOOL)startWithClockPlayer:(AVPlayer *)player {
    if (!_path.length) return NO;
    if (_decodeQueue) return YES;
    _clockPlayer = player;

    NSURL *url = [NSURL fileURLWithPath:_path];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    NSArray *tracks = [asset tracksWithMediaType:AVMediaTypeVideo];
    AVAssetTrack *track = tracks.count > 0 ? [tracks objectAtIndex:0] : nil;

    if (track) {
        _videoNaturalSize = track.naturalSize;
        CGAffineTransform pt = track.preferredTransform;
        CGFloat angle = atan2(pt.b, pt.a);
        _videoRotation = roundf((float)(angle / (M_PI / 2.0))) * (CGFloat)(M_PI / 2.0);
    }

    MGMP4Track probe;
    BOOL haveProbe = (mg_mp4_open([_path fileSystemRepresentation], &probe) == 0);
    if (haveProbe) {
        if ((_videoNaturalSize.width < 1.0f || _videoNaturalSize.height < 1.0f) &&
            probe.width > 0 && probe.height > 0) {
            _videoNaturalSize = CGSizeMake((CGFloat)probe.width, (CGFloat)probe.height);
        }
        if (!track || (fabs(_videoRotation) < 0.01 && fabs((double)probe.rotation) > 0.01)) {
            _videoRotation = (CGFloat)probe.rotation;
        }
        mg_mp4_close(&probe);
    }

    BOOL hasHEVC = haveProbe;
    if (!hasHEVC && track) {
        for (id desc in track.formatDescriptions) {
            FourCharCode sub = CMFormatDescriptionGetMediaSubType((CMFormatDescriptionRef)desc);
            if (sub == 'hvc1' || sub == 'hev1') {
                hasHEVC = YES;
                break;
            }
        }
    }
    if (!hasHEVC) {
        MGHEVCLog(@"[MGHEVC] no HEVC track in %@", [_path lastPathComponent]);
        return NO;
    }
    [self updateImageLayerGeometry];

    if (track) {
        NSArray *descs = [track formatDescriptions];
        if (descs.count > 0) {
            CMFormatDescriptionRef fmt = (CMFormatDescriptionRef)[descs objectAtIndex:0];
            NSDictionary *ext = (NSDictionary *)CMFormatDescriptionGetExtensions(fmt);
            id full = [ext objectForKey:(id)kCMFormatDescriptionExtension_FullRangeVideo];
            if ([full respondsToSelector:@selector(boolValue)]) _fullRange = [full boolValue];
            FourCharCode codec = CMFormatDescriptionGetMediaSubType(fmt);
            MGHEVCLog(@"[MGHEVC] start %@ nat=%.0fx%.0f rot=%.0f codec=%c%c%c%c full=%d",
                      [_path lastPathComponent], _videoNaturalSize.width, _videoNaturalSize.height,
                      _videoRotation * 180.0 / M_PI,
                      (char)((codec >> 24) & 0xff), (char)((codec >> 16) & 0xff),
                      (char)((codec >> 8) & 0xff), (char)(codec & 0xff), (int)_fullRange);
        }
    } else {
        MGHEVCLog(@"[MGHEVC] start %@ (mp4-only) nat=%.0fx%.0f rot=%.0f",
                  [_path lastPathComponent], _videoNaturalSize.width, _videoNaturalSize.height,
                  _videoRotation * 180.0 / M_PI);
    }
    [self configureColorConversionForFullRange:_fullRange matrix:1];

    _decodeQueue = dispatch_queue_create("com.muragram.hevc.decode", DISPATCH_QUEUE_SERIAL);
    _displayLink = [[CADisplayLink displayLinkWithTarget:self selector:@selector(onDisplayTick:)] retain];
    _displayLink.frameInterval = 2;
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

    _startedAt = [NSDate timeIntervalSinceReferenceDate];
    _lastClockTime = 0.0;
    _clockTime = 0.0;
    _lastRestartAt = -100.0;
    _lastDecodedPTS = -1.0;
    _decodeFinished = NO;
    _paused = NO;

    [_cond lock];
    _generation++;
    NSUInteger gen = _generation;
    [_cond unlock];

    dispatch_async(_decodeQueue, ^{
        [self runSessionWithGeneration:gen startTime:0.0];
    });
    return YES;
}

- (void)stop {
    if (!_decodeQueue) return;
    [_cond lock];
    if (_stopped) { [_cond unlock]; return; }
    _stopped = YES;
    _generation++;
    [_frames removeAllObjects];
    [_cond broadcast];
    [_cond unlock];

    [_displayLink invalidate];
    [_displayLink release];
    _displayLink = nil;
    _clockPlayer = nil;
}

#pragma mark - Decode session

- (BOOL)isStaleGeneration:(NSUInteger)gen {
    [_cond lock];
    BOOL stale = (_stopped || gen != _generation);
    [_cond unlock];
    return stale;
}

- (void)reportFailure {
    [_cond lock];
    if (_failed || _stopped) { [_cond unlock]; return; }
    _failed = YES;
    [_cond broadcast];
    [_cond unlock];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.onFailure) self.onFailure();
    });
}

- (BOOL)waitForDecodeSpace:(NSUInteger)gen {
    [_cond lock];
    for (;;) {
        if (_stopped || gen != _generation) {
            [_cond unlock];
            return NO;
        }
        if (_paused && _hasPresented) {
            [_cond waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.08]];
            continue;
        }
        if (_frames.count >= kMGHEVCMaxQueuedFrames) {
            MGHEVCVideoFrame *last = [_frames lastObject];
            if (last && last.pts <= _clockTime + 0.08) {
                [_frames removeObjectAtIndex:0];
                _droppedCount++;
                break;
            }
            [_cond waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
            continue;
        }
        break;
    }
    [_cond unlock];
    return YES;
}

- (NSData *)extractHVCCFromTrack:(AVAssetTrack *)track {
    NSArray *descs = [track formatDescriptions];
    if (descs.count > 0) {
        CMFormatDescriptionRef fmt = (CMFormatDescriptionRef)[descs objectAtIndex:0];
        NSDictionary *ext = (NSDictionary *)CMFormatDescriptionGetExtensions(fmt);
        NSDictionary *atoms = [ext objectForKey:(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms];
        if ([atoms isKindOfClass:[NSDictionary class]]) {
            id h = [atoms objectForKey:@"hvcC"];
            if (![h isKindOfClass:[NSData class]]) h = [atoms objectForKey:@"hev1"];
            if ([h isKindOfClass:[NSData class]] && [h length] >= 23) return (NSData *)h;
        }
    }
    return MGFindHVCCInMP4(_path);
}

- (void)runSessionWithGeneration:(NSUInteger)gen startTime:(double)start {
    @autoreleasepool {
        MGHEVCDropThreadPriority();
        if ([self isStaleGeneration:gen]) return;

        MGMP4Track mp4;
        BOOL haveMP4 = (mg_mp4_open([_path fileSystemRepresentation], &mp4) == 0);

        AVURLAsset *asset = nil;
        AVAssetTrack *track = nil;
        NSTimeInterval duration = 0.0;
        NSData *fallbackHVCC = nil;
        if (!haveMP4) {
            asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:_path] options:nil];
            NSArray *tracks = [asset tracksWithMediaType:AVMediaTypeVideo];
            if (tracks.count == 0) {
                [self reportFailure];
                return;
            }
            track = [tracks objectAtIndex:0];
            duration = CMTimeGetSeconds(asset.duration);
            if (isnan(duration) || isinf(duration) || duration <= 0.0) duration = 0.0;
            fallbackHVCC = [self extractHVCCFromTrack:track];
        }

        const AVCodec *codec = avcodec_find_decoder(AV_CODEC_ID_HEVC);
        if (!codec) {
            if (haveMP4) mg_mp4_close(&mp4);
            MGHEVCLog(@"[MGHEVC] AV_CODEC_ID_HEVC missing");
            [self reportFailure];
            return;
        }

        AVCodecContext *ctx = avcodec_alloc_context3(codec);
        if (!ctx) {
            if (haveMP4) mg_mp4_close(&mp4);
            [self reportFailure];
            return;
        }
#if defined(__arm__) && !defined(__aarch64__)
        ctx->thread_count = 2;
        ctx->flags2 |= AV_CODEC_FLAG2_FAST;
        uint32_t pw = haveMP4 ? mp4.width : (uint32_t)_videoNaturalSize.width;
        uint32_t ph = haveMP4 ? mp4.height : (uint32_t)_videoNaturalSize.height;
        if ((uint64_t)pw * (uint64_t)ph >= 1000ULL * 1000ULL) {
            ctx->skip_loop_filter = AVDISCARD_ALL;
        }
#else
        ctx->thread_count = 2;
#endif
        ctx->thread_type = FF_THREAD_FRAME;

        const uint8_t *hvccBytes = haveMP4 ? mp4.hvcc : (const uint8_t *)fallbackHVCC.bytes;
        size_t hvccLen = haveMP4 ? mp4.hvcc_len : fallbackHVCC.length;
        if (hvccBytes && hvccLen >= 23) {
            _nalLengthSize = (NSInteger)((hvccBytes[21] & 0x03) + 1);
            ctx->extradata = (uint8_t *)av_mallocz(hvccLen + AV_INPUT_BUFFER_PADDING_SIZE);
            if (ctx->extradata) {
                memcpy(ctx->extradata, hvccBytes, hvccLen);
                ctx->extradata_size = (int)hvccLen;
            }
        }

        if (avcodec_open2(ctx, codec, NULL) < 0) {
            MGHEVCLog(@"[MGHEVC] avcodec_open2 failed");
            avcodec_free_context(&ctx);
            if (haveMP4) mg_mp4_close(&mp4);
            [self reportFailure];
            return;
        }
        MGHEVCDropAVCodecWorkerPriorities();

        AVPacket *pkt = av_packet_alloc();
        AVFrame *frm = av_frame_alloc();
        if (!pkt || !frm) {
            av_frame_free(&frm);
            av_packet_free(&pkt);
            avcodec_free_context(&ctx);
            if (haveMP4) mg_mp4_close(&mp4);
            [self reportFailure];
            return;
        }

        if (haveMP4) {
            BOOL sawSample = NO;
            double timescale = mp4.timescale ? (double)mp4.timescale : 1000.0;
            uint32_t idx = mg_mp4_start_index(&mp4, start);
            double sessStartWall = [NSDate timeIntervalSinceReferenceDate];

            [_cond lock];
            _decodedCount = 0;
            _droppedCount = 0;
            _decodeFinished = NO;
            [_cond unlock];

            MGHEVCLog(@"[MGHEVC] ffmpeg mp4: %ux%u rot=%.0f ts=%u samples=%u offset=%.3f start=%u (t=%.2f)",
                      mp4.width, mp4.height, mp4.rotation * 180.0 / M_PI,
                      mp4.timescale, mp4.sample_count, mp4.start_offset, idx, start);

#if defined(__arm__) && !defined(__aarch64__)
            BOOL alwaysSkipNonRef = ((uint64_t)mp4.width * (uint64_t)mp4.height >= 1000ULL * 1000ULL);
#else
            BOOL alwaysSkipNonRef = NO;
#endif

            for (uint32_t i = idx; i < mp4.sample_count; ++i) {
                if (![self waitForDecodeSpace:gen]) break;
                const MGMP4Sample *s = &mp4.samples[i];
                const uint8_t *bytes = mg_mp4_sample_data(&mp4, s);
                if (!bytes || s->size == 0) continue;

                double pts = (double)s->cts / timescale - mp4.start_offset;
                if (pts < 0.0) pts = 0.0;

                [_cond lock];
                double clk = _clockTime;
                BOOL hasPres = _hasPresented;
                [_cond unlock];

                if (hasPres && pts + 0.8 < clk) {
                    uint32_t kf = 0;
                    for (uint32_t k = i + 1; k < mp4.sample_count; ++k) {
                        if (!mp4.samples[k].keyframe) continue;
                        double kpts = (double)mp4.samples[k].cts / timescale - mp4.start_offset;
                        if (kpts <= clk + 0.05) kf = k;
                        else break;
                    }
                    if (kf > i) {
                        MGHEVCLog(@"[MGHEVC] keyframe catchup %u -> %u (pts=%.2f clk=%.2f)", i, kf, pts, clk);
                        avcodec_flush_buffers(ctx);
                        [_cond lock];
                        [_frames removeAllObjects];
                        [_cond broadcast];
                        [_cond unlock];
                        i = kf - 1;
                        continue;
                    }
                }

                BOOL skipNonRef = alwaysSkipNonRef || (hasPres && pts < clk + 0.05);
                if (skipNonRef && MGHEVCIsNonRefSample(bytes, s->size, _nalLengthSize)) {
                    continue;
                }

                av_packet_unref(pkt);
                if (av_new_packet(pkt, (int)s->size) < 0) continue;
                memcpy(pkt->data, bytes, s->size);
                pkt->pts = (int64_t)llround(pts * 1000000.0);
                pkt->dts = pkt->pts;

                int sendErr = avcodec_send_packet(ctx, pkt);
                if (sendErr >= 0) {
                    sawSample = YES;
                    [self drainFramesFromCodec:ctx frame:frm generation:gen];
                } else if (sendErr != AVERROR(EAGAIN)) {
                    char eb[64];
                    av_strerror(sendErr, eb, sizeof(eb));
                    MGHEVCLog(@"[MGHEVC] send_packet err=%s at %u", eb, i);
                }
            }

            if (![self isStaleGeneration:gen]) {
                avcodec_send_packet(ctx, NULL);
                [self drainFramesFromCodec:ctx frame:frm generation:gen];
            }

            double elapsed = MAX(0.001, [NSDate timeIntervalSinceReferenceDate] - sessStartWall);
            [_cond lock];
            _decodeFinished = YES;
            NSUInteger decN = _decodedCount;
            NSUInteger dropN = _droppedCount;
            [_cond unlock];
            MGHEVCLog(@"[MGHEVC] done: decoded=%lu dropped=%lu in %.2fs (%.1f fps)",
                      (unsigned long)decN, (unsigned long)dropN, elapsed, (double)decN / elapsed);

            av_frame_free(&frm);
            av_packet_free(&pkt);
            avcodec_free_context(&ctx);
            mg_mp4_close(&mp4);

            if (![self isStaleGeneration:gen]) {
                if (!sawSample) {
                    [self reportFailure];
                } else {
                    [self maybeScheduleH264Cache];
                }
            }
            return;
        }

        /* Fallback AVAssetReader path */
        NSError *error = nil;
        AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:&error];
        if (!reader) {
            MGHEVCLog(@"[MGHEVC] reader init failed: %@", error);
            av_frame_free(&frm);
            av_packet_free(&pkt);
            avcodec_free_context(&ctx);
            [self reportFailure];
            return;
        }
        if (start > 0.01 && duration > 0.0) {
            if (start >= duration) start = MAX(0.0, duration - 0.1);
            reader.timeRange = CMTimeRangeMake(CMTimeMakeWithSeconds(start, 600),
                                               CMTimeMakeWithSeconds(duration - start, 600));
        }

        AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
                                                                                   outputSettings:nil];
        output.alwaysCopiesSampleData = NO;
        if (![reader canAddOutput:output]) {
            av_frame_free(&frm);
            av_packet_free(&pkt);
            avcodec_free_context(&ctx);
            [self reportFailure];
            return;
        }
        [reader addOutput:output];
        if (![reader startReading]) {
            av_frame_free(&frm);
            av_packet_free(&pkt);
            avcodec_free_context(&ctx);
            [self reportFailure];
            return;
        }

        BOOL sawSample = NO;
        while (![self isStaleGeneration:gen]) {
            if (![self waitForDecodeSpace:gen]) break;
            CMSampleBufferRef sample = [output copyNextSampleBuffer];
            if (!sample) break;

            double pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample));
            if (isnan(pts) || isinf(pts) || pts < 0.0) pts = 0.0;

            CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
            if (block) {
                size_t total = CMBlockBufferGetDataLength(block);
                if (total > 0) {
                    av_packet_unref(pkt);
                    if (av_new_packet(pkt, (int)total) == 0) {
                        if (CMBlockBufferCopyDataBytes(block, 0, total, pkt->data) == kCMBlockBufferNoErr) {
                            pkt->pts = (int64_t)llround(pts * 1000000.0);
                            pkt->dts = pkt->pts;
                            if (avcodec_send_packet(ctx, pkt) >= 0) {
                                sawSample = YES;
                                [self drainFramesFromCodec:ctx frame:frm generation:gen];
                            }
                        }
                    }
                }
            }
            CFRelease(sample);
        }

        [reader cancelReading];
        if (![self isStaleGeneration:gen] && reader.status == AVAssetReaderStatusCompleted) {
            avcodec_send_packet(ctx, NULL);
            [self drainFramesFromCodec:ctx frame:frm generation:gen];
        }
        av_frame_free(&frm);
        av_packet_free(&pkt);
        avcodec_free_context(&ctx);

        if (![self isStaleGeneration:gen] && !sawSample) {
            [self reportFailure];
        }
    }
}

#pragma mark - Background Hardware H.264 Cache

- (void)maybeScheduleH264Cache {
#if defined(__arm__) && !defined(__aarch64__)
    if (!_path.length || _transcodeTriggered) return;
    if ([MGHEVCVideoView cachedH264PathForHEVCPath:_path]) return;
    _transcodeTriggered = YES;

    NSString *srcPath = [_path copy];
    NSString *dstPath = [MGHEVCH264TargetPath(srcPath) copy];
    if (!dstPath.length) {
        [srcPath release];
        [dstPath release];
        return;
    }

    __block MGHEVCVideoView *weakSelf = self;
    dispatch_async(MGHEVCTranscodeQueue(), ^{
        @autoreleasepool {
            MGHEVCDropThreadPriority();
            NSMutableSet *active = MGHEVCActiveTranscodes();
            @synchronized(active) {
                if ([active containsObject:dstPath] || [MGHEVCVideoView cachedH264PathForHEVCPath:srcPath]) {
                    if ([MGHEVCVideoView cachedH264PathForHEVCPath:srcPath]) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (!weakSelf->_stopped && weakSelf.onH264CacheReady) {
                                weakSelf.onH264CacheReady(dstPath);
                            }
                        });
                    }
                    [srcPath release];
                    [dstPath release];
                    return;
                }
                [active addObject:dstPath];
            }

            BOOL ok = [MGHEVCVideoView transcodeHEVCAtPath:srcPath toH264MP4:dstPath];

            @synchronized(active) {
                [active removeObject:dstPath];
            }
            if (ok) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!weakSelf->_stopped && weakSelf.onH264CacheReady) {
                        weakSelf.onH264CacheReady(dstPath);
                    }
                });
            }
            [srcPath release];
            [dstPath release];
        }
    });
#endif
}

+ (BOOL)transcodeHEVCAtPath:(NSString *)srcPath toH264MP4:(NSString *)dstPath {
    MGMP4Track mp4;
    if (mg_mp4_open([srcPath fileSystemRepresentation], &mp4) != 0) return NO;

    const AVCodec *codec = avcodec_find_decoder(AV_CODEC_ID_HEVC);
    AVCodecContext *ctx = codec ? avcodec_alloc_context3(codec) : NULL;
    if (!ctx) {
        mg_mp4_close(&mp4);
        return NO;
    }
    ctx->thread_count = 2;
    ctx->thread_type = FF_THREAD_FRAME;
    ctx->flags2 |= AV_CODEC_FLAG2_FAST;
    if ((uint64_t)mp4.width * (uint64_t)mp4.height >= 1000ULL * 1000ULL) {
        ctx->skip_loop_filter = AVDISCARD_ALL;
    }
    if (mp4.hvcc && mp4.hvcc_len >= 23) {
        ctx->extradata = (uint8_t *)av_mallocz(mp4.hvcc_len + AV_INPUT_BUFFER_PADDING_SIZE);
        if (ctx->extradata) {
            memcpy(ctx->extradata, mp4.hvcc, mp4.hvcc_len);
            ctx->extradata_size = (int)mp4.hvcc_len;
        }
    }
    if (avcodec_open2(ctx, codec, NULL) < 0) {
        avcodec_free_context(&ctx);
        mg_mp4_close(&mp4);
        return NO;
    }
    MGHEVCDropAVCodecWorkerPriorities();

    NSString *tmpPath = [dstPath stringByAppendingString:@".tmp.mp4"];
    [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:NULL];

    int outW = (int)mp4.width;
    int outH = (int)mp4.height;
    if (outW >= 960 || outH >= 1400) {
        outW = (outW / 2) & ~1;
        outH = (outH / 2) & ~1;
    }
    if (outW < 16 || outH < 16) {
        avcodec_free_context(&ctx);
        mg_mp4_close(&mp4);
        return NO;
    }

    NSError *err = nil;
    AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:[NSURL fileURLWithPath:tmpPath]
                                                      fileType:AVFileTypeMPEG4
                                                         error:&err];
    if (!writer) {
        avcodec_free_context(&ctx);
        mg_mp4_close(&mp4);
        return NO;
    }

    NSDictionary *vidSettings = [NSDictionary dictionaryWithObjectsAndKeys:
                                 AVVideoCodecH264, AVVideoCodecKey,
                                 [NSNumber numberWithInt:outW], AVVideoWidthKey,
                                 [NSNumber numberWithInt:outH], AVVideoHeightKey,
                                 nil];
    AVAssetWriterInput *vidIn = [[AVAssetWriterInput alloc] initWithMediaType:AVMediaTypeVideo
                                                               outputSettings:vidSettings];
    vidIn.expectsMediaDataInRealTime = NO;
    if (fabs(mp4.rotation) > 0.01) {
        vidIn.transform = CGAffineTransformMakeRotation((CGFloat)mp4.rotation);
    }

    NSDictionary *pbAttrs = [NSDictionary dictionaryWithObjectsAndKeys:
                             [NSNumber numberWithUnsignedInt:kCVPixelFormatType_32BGRA], (id)kCVPixelBufferPixelFormatTypeKey,
                             [NSNumber numberWithInt:outW], (id)kCVPixelBufferWidthKey,
                             [NSNumber numberWithInt:outH], (id)kCVPixelBufferHeightKey,
                             nil];
    AVAssetWriterInputPixelBufferAdaptor *adaptor =
        [[AVAssetWriterInputPixelBufferAdaptor alloc] initWithAssetWriterInput:vidIn
                                                   sourcePixelBufferAttributes:pbAttrs];

    if (![writer canAddInput:vidIn]) {
        [adaptor release]; [vidIn release]; [writer release];
        avcodec_free_context(&ctx);
        mg_mp4_close(&mp4);
        return NO;
    }
    [writer addInput:vidIn];

    /* Passthrough AAC audio from original file */
    AVURLAsset *srcAsset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:srcPath] options:nil];
    NSArray *audTracks = [srcAsset tracksWithMediaType:AVMediaTypeAudio];
    AVAssetReader *audReader = nil;
    AVAssetReaderTrackOutput *audOut = nil;
    AVAssetWriterInput *audIn = nil;
    if (audTracks.count > 0) {
        audReader = [[AVAssetReader alloc] initWithAsset:srcAsset error:NULL];
        AVAssetTrack *at = [audTracks objectAtIndex:0];
        audOut = [[AVAssetReaderTrackOutput alloc] initWithTrack:at outputSettings:nil];
        audOut.alwaysCopiesSampleData = NO;
        audIn = [[AVAssetWriterInput alloc] initWithMediaType:AVMediaTypeAudio outputSettings:nil];
        audIn.expectsMediaDataInRealTime = NO;
        if (audReader && [audReader canAddOutput:audOut] && [writer canAddInput:audIn]) {
            [audReader addOutput:audOut];
            [writer addInput:audIn];
        } else {
            [audReader release]; audReader = nil;
            [audOut release]; audOut = nil;
            [audIn release]; audIn = nil;
        }
    }

    if (![writer startWriting]) {
        [audIn release]; [audOut release]; [audReader release];
        [adaptor release]; [vidIn release]; [writer release];
        avcodec_free_context(&ctx);
        mg_mp4_close(&mp4);
        return NO;
    }
    [writer startSessionAtSourceTime:kCMTimeZero];
    if (audReader) [audReader startReading];

    __block vImage_YpCbCrToARGB yuvInfo;
    vImage_YpCbCrPixelRange range = { 16, 128, 235, 240, 255, 0, 255, 255 };
    vImageConvert_YpCbCrToARGB_GenerateConversion(kvImage_YpCbCrToARGBMatrix_ITU_R_709_2,
                                                  &range, &yuvInfo,
                                                  kvImage420Yp8_Cb8_Cr8, kvImageARGB8888, kvImageNoFlags);
    __block BOOL curFR = NO;
    __block int curMC = 1;

    uint8_t *dy = (uint8_t *)malloc((size_t)outW * (size_t)outH);
    uint8_t *dcb = (uint8_t *)malloc((size_t)(outW / 2) * (size_t)(outH / 2));
    uint8_t *dcr = (uint8_t *)malloc((size_t)(outW / 2) * (size_t)(outH / 2));

    AVPacket *pkt = av_packet_alloc();
    AVFrame *frm = av_frame_alloc();
    double timescale = mp4.timescale ? (double)mp4.timescale : 1000.0;
    BOOL skipNonRef = ((uint64_t)mp4.width * (uint64_t)mp4.height >= 1000ULL * 1000ULL);
    __block int64_t lastPtsUS = -1;
    __block int writtenFrames = 0;

    void (^appendFrame)(AVFrame *) = ^(AVFrame *f) {
        if (!f->data[0] || !f->data[1] || !f->data[2]) return;
        if (writer.status != AVAssetWriterStatusWriting) return;
        int64_t ptsUS = (f->pts != AV_NOPTS_VALUE) ? (int64_t)f->pts : 0;
        if (ptsUS <= lastPtsUS) ptsUS = lastPtsUS + 1000;
        lastPtsUS = ptsUS;

        BOOL fr = (f->color_range == AVCOL_RANGE_JPEG || f->format == AV_PIX_FMT_YUVJ420P);
        int mc = (f->colorspace == AVCOL_SPC_BT470BG || f->colorspace == AVCOL_SPC_SMPTE170M) ? 5 : 1;
        if (fr != curFR || mc != curMC) {
            curFR = fr; curMC = mc;
            vImage_YpCbCrPixelRange r = fr
                ? (vImage_YpCbCrPixelRange){ 0, 128, 255, 255, 255, 0, 255, 255 }
                : (vImage_YpCbCrPixelRange){ 16, 128, 235, 240, 255, 0, 255, 255 };
            const vImage_YpCbCrToARGBMatrix *m = (mc == 5)
                ? kvImage_YpCbCrToARGBMatrix_ITU_R_601_4
                : kvImage_YpCbCrToARGBMatrix_ITU_R_709_2;
            vImageConvert_YpCbCrToARGB_GenerateConversion(m, &r, &yuvInfo,
                                                          kvImage420Yp8_Cb8_Cr8, kvImageARGB8888, kvImageNoFlags);
        }

        const uint8_t *yp = f->data[0], *cbp = f->data[1], *crp = f->data[2];
        int ys = f->linesize[0], cbs = f->linesize[1], crs = f->linesize[2];
        if (f->width != outW || f->height != outH) {
            if (!dy || !dcb || !dcr) return;
            for (int row = 0; row < outH; ++row) {
                const uint8_t *r0 = yp + (size_t)(row * 2) * ys;
                const uint8_t *r1 = r0 + ys;
                uint8_t *dst = dy + (size_t)row * outW;
                for (int x = 0; x < outW; ++x) {
                    int sx = x * 2;
                    dst[x] = (uint8_t)(((uint32_t)r0[sx] + r0[sx + 1] + r1[sx] + r1[sx + 1] + 2) >> 2);
                }
            }
            int dcw = outW / 2, dch = outH / 2;
            for (int row = 0; row < dch; ++row) {
                const uint8_t *cbrow = cbp + (size_t)(row * 2) * cbs;
                const uint8_t *crrow = crp + (size_t)(row * 2) * crs;
                uint8_t *cbdst = dcb + (size_t)row * dcw;
                uint8_t *crdst = dcr + (size_t)row * dcw;
                for (int x = 0; x < dcw; ++x) {
                    int sx = x * 2;
                    cbdst[x] = (uint8_t)(((uint32_t)cbrow[sx] + cbrow[sx + 1] + 1) >> 1);
                    crdst[x] = (uint8_t)(((uint32_t)crrow[sx] + crrow[sx + 1] + 1) >> 1);
                }
            }
            yp = dy; cbp = dcb; crp = dcr;
            ys = outW; cbs = dcw; crs = dcw;
        }

        while (!vidIn.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting) {
            usleep(2000);
        }
        if (writer.status != AVAssetWriterStatusWriting || !adaptor.pixelBufferPool) return;
        CVPixelBufferRef pb = NULL;
        if (CVPixelBufferPoolCreatePixelBuffer(NULL, adaptor.pixelBufferPool, &pb) != kCVReturnSuccess || !pb) return;
        CVPixelBufferLockBaseAddress(pb, 0);
        void *base = CVPixelBufferGetBaseAddress(pb);
        size_t stride = CVPixelBufferGetBytesPerRow(pb);
        vImage_Buffer yb = { (void *)yp, (vImagePixelCount)outH, (vImagePixelCount)outW, (size_t)ys };
        vImage_Buffer cbb = { (void *)cbp, (vImagePixelCount)(outH / 2), (vImagePixelCount)(outW / 2), (size_t)cbs };
        vImage_Buffer crb = { (void *)crp, (vImagePixelCount)(outH / 2), (vImagePixelCount)(outW / 2), (size_t)crs };
        vImage_Buffer dst = { base, (vImagePixelCount)outH, (vImagePixelCount)outW, stride };
        const uint8_t permute[4] = { 3, 2, 1, 0 };
        vImage_Error ve = vImageConvert_420Yp8_Cb8_Cr8ToARGB8888(&yb, &cbb, &crb, &dst, &yuvInfo, permute, 255, kvImageNoFlags);
        CVPixelBufferUnlockBaseAddress(pb, 0);
        if (ve == kvImageNoError) {
            if ([adaptor appendPixelBuffer:pb withPresentationTime:CMTimeMake(ptsUS, 1000000)]) {
                writtenFrames++;
            }
        }
        CVPixelBufferRelease(pb);
    };

    for (uint32_t i = 0; i < mp4.sample_count && pkt && frm; ++i) {
        const MGMP4Sample *s = &mp4.samples[i];
        const uint8_t *bytes = mg_mp4_sample_data(&mp4, s);
        if (!bytes || s->size == 0) continue;
        if (skipNonRef && MGHEVCIsNonRefSample(bytes, s->size, (NSInteger)mp4.nal_length_size)) continue;
        double pts = (double)s->cts / timescale - mp4.start_offset;
        if (pts < 0.0) pts = 0.0;
        av_packet_unref(pkt);
        if (av_new_packet(pkt, (int)s->size) < 0) continue;
        memcpy(pkt->data, bytes, s->size);
        pkt->pts = (int64_t)llround(pts * 1000000.0);
        pkt->dts = pkt->pts;
        if (avcodec_send_packet(ctx, pkt) >= 0) {
            while (avcodec_receive_frame(ctx, frm) == 0) {
                appendFrame(frm);
                av_frame_unref(frm);
            }
        }
    }
    if (pkt && frm) {
        avcodec_send_packet(ctx, NULL);
        while (avcodec_receive_frame(ctx, frm) == 0) {
            appendFrame(frm);
            av_frame_unref(frm);
        }
    }
    [vidIn markAsFinished];

    if (audReader && audOut && audIn) {
        while (audReader.status == AVAssetReaderStatusReading && writer.status == AVAssetWriterStatusWriting) {
            while (!audIn.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting) {
                usleep(2000);
            }
            if (writer.status != AVAssetWriterStatusWriting) break;
            CMSampleBufferRef sb = [audOut copyNextSampleBuffer];
            if (!sb) break;
            [audIn appendSampleBuffer:sb];
            CFRelease(sb);
        }
        [audIn markAsFinished];
        [audReader cancelReading];
    }

    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)));
    dispatch_release(sem);

    BOOL success = (writer.status == AVAssetWriterStatusCompleted && writtenFrames > 0);
    if (success) {
        [[NSFileManager defaultManager] removeItemAtPath:dstPath error:NULL];
        success = [[NSFileManager defaultManager] moveItemAtPath:tmpPath toPath:dstPath error:NULL];
    }
    if (!success) {
        [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:NULL];
    }
    MGHEVCLog(@"[MGHEVC] h264 cache %s: frames=%d path=%@", success ? "READY" : "FAILED", writtenFrames, [dstPath lastPathComponent]);

    free(dy); free(dcb); free(dcr);
    av_frame_free(&frm);
    av_packet_free(&pkt);
    avcodec_free_context(&ctx);
    mg_mp4_close(&mp4);
    [audIn release]; [audOut release]; [audReader release];
    [adaptor release]; [vidIn release]; [writer release];
    return success;
}

- (void)drainFramesFromCodec:(AVCodecContext *)ctx
                       frame:(AVFrame *)frm
                  generation:(NSUInteger)gen {
    while (![self isStaleGeneration:gen]) {
        int r = avcodec_receive_frame(ctx, frm);
        if (r == AVERROR(EAGAIN) || r == AVERROR_EOF) break;
        if (r < 0) break;

        double pts = (frm->pts != AV_NOPTS_VALUE) ? ((double)frm->pts / 1000000.0) : 0.0;

        [_cond lock];
        _decodedCount++;
        _lastDecodedPTS = pts;
        NSUInteger decIdx = _decodedCount;
        [_cond unlock];

        int w = frm->width;
        int h = frm->height;
        int cw = (w + 1) / 2;
        int ch = (h + 1) / 2;
        if (w <= 0 || h <= 0 || !frm->data[0] || !frm->data[1] || !frm->data[2]) {
            av_frame_unref(frm);
            continue;
        }

        int yStride = frm->linesize[0];
        int cbStride = frm->linesize[1];
        int crStride = frm->linesize[2];
        const uint8_t *yp = frm->data[0];
        const uint8_t *cbp = frm->data[1];
        const uint8_t *crp = frm->data[2];

        int bpp = 8;
        if (frm->format == AV_PIX_FMT_YUV420P10LE) bpp = 10;
        else if (frm->format == AV_PIX_FMT_YUV420P12LE) bpp = 12;

        BOOL fr = (frm->color_range == AVCOL_RANGE_JPEG || frm->format == AV_PIX_FMT_YUVJ420P);
        int mc = (frm->colorspace == AVCOL_SPC_BT470BG || frm->colorspace == AVCOL_SPC_SMPTE170M) ? 5 : 1;
        if ((fr ? 1 : 0) != (_fullRange ? 1 : 0) || mc != _matrixCoef) {
            _fullRange = fr;
            _matrixCoef = mc;
            [self configureColorConversionForFullRange:_fullRange matrix:mc];
        }

        uint8_t *y8 = NULL, *cb8 = NULL, *cr8 = NULL;
        int y8s = yStride, cb8s = cbStride, cr8s = crStride;
        int outW = w, outH = h, outCW = cw, outCH = ch;

        if (bpp > 8) {
            int shift = bpp - 8;
            y8 = (uint8_t *)malloc((size_t)w * (size_t)h);
            cb8 = (uint8_t *)malloc((size_t)cw * (size_t)ch);
            cr8 = (uint8_t *)malloc((size_t)cw * (size_t)ch);
            if (!y8 || !cb8 || !cr8) {
                free(y8); free(cb8); free(cr8);
                av_frame_unref(frm);
                continue;
            }
            for (int row = 0; row < h; ++row) {
                const uint16_t *src = (const uint16_t *)(yp + (size_t)row * yStride);
                uint8_t *dst = y8 + (size_t)row * w;
                for (int x = 0; x < w; ++x) dst[x] = (uint8_t)(src[x] >> shift);
            }
            for (int row = 0; row < ch; ++row) {
                const uint16_t *src = (const uint16_t *)(cbp + (size_t)row * cbStride);
                uint8_t *dst = cb8 + (size_t)row * cw;
                for (int x = 0; x < cw; ++x) dst[x] = (uint8_t)(src[x] >> shift);
                src = (const uint16_t *)(crp + (size_t)row * crStride);
                dst = cr8 + (size_t)row * cw;
                for (int x = 0; x < cw; ++x) dst[x] = (uint8_t)(src[x] >> shift);
            }
            yp = y8; cbp = cb8; crp = cr8;
            y8s = w; cb8s = cw; cr8s = cw;
        }
#if defined(__arm__) && !defined(__aarch64__)
        else if (w >= 960 || h >= 1400) {
            int dw = (w / 2) & ~1;
            int dh = (h / 2) & ~1;
            int dcw = dw / 2;
            int dch = dh / 2;
            size_t yNeed = (size_t)dw * (size_t)dh;
            size_t cNeed = (size_t)dcw * (size_t)dch;
            if (_downYCap < yNeed) {
                free(_downY);
                _downY = (uint8_t *)malloc(yNeed);
                _downYCap = _downY ? yNeed : 0;
            }
            if (_downCCap < cNeed) {
                free(_downCb); free(_downCr);
                _downCb = (uint8_t *)malloc(cNeed);
                _downCr = (uint8_t *)malloc(cNeed);
                _downCCap = (_downCb && _downCr) ? cNeed : 0;
            }
            if (_downY && _downCb && _downCr) {
                for (int row = 0; row < dh; ++row) {
                    const uint8_t *r0 = yp + (size_t)(row * 2) * yStride;
                    const uint8_t *r1 = r0 + yStride;
                    uint8_t *dst = _downY + (size_t)row * dw;
                    for (int x = 0; x < dw; ++x) {
                        int sx = x * 2;
                        dst[x] = (uint8_t)(((uint32_t)r0[sx] + r0[sx + 1] + r1[sx] + r1[sx + 1] + 2) >> 2);
                    }
                }
                for (int row = 0; row < dch; ++row) {
                    const uint8_t *cbrow = cbp + (size_t)(row * 2) * cbStride;
                    const uint8_t *crrow = crp + (size_t)(row * 2) * crStride;
                    uint8_t *dcb = _downCb + (size_t)row * dcw;
                    uint8_t *dcr = _downCr + (size_t)row * dcw;
                    for (int x = 0; x < dcw; ++x) {
                        int sx = x * 2;
                        dcb[x] = (uint8_t)(((uint32_t)cbrow[sx] + cbrow[sx + 1] + 1) >> 1);
                        dcr[x] = (uint8_t)(((uint32_t)crrow[sx] + crrow[sx + 1] + 1) >> 1);
                    }
                }
                yp = _downY; cbp = _downCb; crp = _downCr;
                y8s = dw; cb8s = dcw; cr8s = dcw;
                outW = dw; outH = dh; outCW = dcw; outCH = dch;
            }
        }
#endif

        if (decIdx == 1) {
            MGHEVCLog(@"[MGHEVC] first pic: src=%dx%d out=%dx%d fmt=%d strides=%d/%d/%d bpp=%d pts=%.3f dt=%.2fs",
                      w, h, outW, outH, frm->format, yStride, cbStride, crStride, bpp, pts,
                      [NSDate timeIntervalSinceReferenceDate] - _startedAt);
        }

        if (fabs(_videoNaturalSize.width - (CGFloat)outW) > 1.0f ||
            fabs(_videoNaturalSize.height - (CGFloat)outH) > 1.0f) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (fabs(self->_videoNaturalSize.width - (CGFloat)outW) > 1.0f ||
                    fabs(self->_videoNaturalSize.height - (CGFloat)outH) > 1.0f) {
                    self->_videoNaturalSize = CGSizeMake((CGFloat)outW, (CGFloat)outH);
                    [self updateImageLayerGeometry];
                }
            });
        }

        size_t outRow = (size_t)outW * 4;
        size_t outBytes = outRow * (size_t)outH;
        MGHEVCPixelBuf *pixBuf = [self acquirePixelBufWithSize:outBytes];
        if (!pixBuf) {
            free(y8); free(cb8); free(cr8);
            av_frame_unref(frm);
            continue;
        }

        BOOL ok = NO;
        if (_yuvInfoReady) {
            vImage_Buffer yb = { (void *)yp, (vImagePixelCount)outH, (vImagePixelCount)outW, (size_t)y8s };
            vImage_Buffer cbb = { (void *)cbp, (vImagePixelCount)outCH, (vImagePixelCount)outCW, (size_t)cb8s };
            vImage_Buffer crb = { (void *)crp, (vImagePixelCount)outCH, (vImagePixelCount)outCW, (size_t)cr8s };
            vImage_Buffer dst = { pixBuf->_bytes, (vImagePixelCount)outH, (vImagePixelCount)outW, outRow };
            const uint8_t permute[4] = { 3, 2, 1, 0 };
            vImage_Error e = vImageConvert_420Yp8_Cb8_Cr8ToARGB8888(&yb, &cbb, &crb, &dst,
                                                                      &_yuvInfo, permute, 255,
                                                                      kvImageNoFlags);
            ok = (e == kvImageNoError);
        }

        free(y8); free(cb8); free(cr8);
        av_frame_unref(frm);
        if (!ok) {
            MGHEVCReleasePoolBuf(pixBuf, pixBuf->_bytes, outBytes);
            continue;
        }

        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGDataProviderRef dp = CGDataProviderCreateWithData(pixBuf, pixBuf->_bytes, outBytes, MGHEVCReleasePoolBuf);
        if (!dp) {
            CGColorSpaceRelease(cs);
            MGHEVCReleasePoolBuf(pixBuf, pixBuf->_bytes, outBytes);
            continue;
        }
        CGImageRef image = CGImageCreate((size_t)outW, (size_t)outH, 8, 32, outRow, cs,
                                         kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst,
                                         dp, NULL, false, kCGRenderingIntentDefault);
        CGDataProviderRelease(dp);
        CGColorSpaceRelease(cs);
        if (!image) continue;

        [_cond lock];
        while (!_stopped && gen == _generation && _frames.count >= kMGHEVCMaxQueuedFrames) {
            MGHEVCVideoFrame *last = [_frames lastObject];
            if (last && last.pts <= _clockTime + 0.08) {
                [_frames removeObjectAtIndex:0];
                _droppedCount++;
                break;
            }
            [_cond waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        if (_stopped || gen != _generation) {
            [_cond unlock];
            CGImageRelease(image);
            break;
        }
        MGHEVCVideoFrame *frame = [[MGHEVCVideoFrame alloc] init];
        frame.pts = pts;
        frame.image = image;
        [_frames addObject:frame];
        [frame release];
        [_cond unlock];
    }
}

#pragma mark - Display

- (void)onDisplayTick:(CADisplayLink *)link {
    (void)link;
    if (_stopped || !_clockPlayer) return;

    BOOL nowPaused = (_clockPlayer.rate == 0.0f);
    if (nowPaused != _paused) {
        [self setPaused:nowPaused];
    }
    if (nowPaused && _hasPresented) {
        return;
    }

    double t = CMTimeGetSeconds(_clockPlayer.currentTime);
    if (isnan(t) || isinf(t) || t < 0.0) return;

    [_cond lock];
    _clockTime = t;
    BOOL decFinished = _decodeFinished;
    [_cond unlock];

    BOOL seekBackward = (_lastClockTime >= 0.0 && t + 0.5 < _lastClockTime);
    BOOL seekForwardAfterEnd = (decFinished && _lastClockTime >= 0.0 && t > _lastClockTime + 1.2);
    if (seekBackward || seekForwardAfterEnd) {
        double now = [NSDate timeIntervalSinceReferenceDate];
        if (now - _lastRestartAt > 0.4) {
            _lastRestartAt = now;
            [self restartAtTime:t];
        }
    }
    _lastClockTime = t;

    if (!nowPaused || !_hasPresented) {
        [self presentAtTime:t];
    }

    if (!_hasPresented && !_failed) {
        double now = [NSDate timeIntervalSinceReferenceDate];
        if (now - _startedAt > 25.0) {
            MGHEVCLog(@"[MGHEVC] no frames decoded after 25s");
            [self reportFailure];
        }
    }
}

- (void)restartAtTime:(double)t {
    [_cond lock];
    _generation++;
    NSUInteger gen = _generation;
    [_frames removeAllObjects];
    _lastPresentedPTS = -1.0;
    _lastDecodedPTS = -1.0;
    _decodeFinished = NO;
    _startedAt = [NSDate timeIntervalSinceReferenceDate];
    [_cond broadcast];
    [_cond unlock];

    MGHEVCLog(@"[MGHEVC] restart at %.2f", t);
    dispatch_async(_decodeQueue, ^{
        [self runSessionWithGeneration:gen startTime:t];
    });
}

- (void)presentAtTime:(double)t {
    MGHEVCVideoFrame *chosen = nil;
    NSUInteger chosenIndex = NSNotFound;

    [_cond lock];
    for (NSUInteger i = 0; i < _frames.count; ++i) {
        MGHEVCVideoFrame *f = [_frames objectAtIndex:i];
        if (f.pts <= t + 0.12 || (!_hasPresented && i == 0)) {
            chosen = [f retain];
            chosenIndex = i;
        } else {
            break;
        }
    }
    if (chosenIndex != NSNotFound) {
        [_frames removeObjectsInRange:NSMakeRange(0, chosenIndex + 1)];
    }
    [_cond broadcast];
    [_cond unlock];

    if (chosen) {
        _imageLayer.contents = (id)chosen.image;
        _hasPresented = YES;
        _lastPresentedPTS = chosen.pts;
        if (!_firstFrameNotified) {
            _firstFrameNotified = YES;
            if (self.onFirstFrame) self.onFirstFrame();
        }
        [chosen release];
    }
}

@end
