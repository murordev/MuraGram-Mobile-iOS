#ifndef MG_MP4_DEMUXER_H
#define MG_MP4_DEMUXER_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MGMP4Sample {
    uint64_t offset;
    uint32_t size;
    int64_t dts;
    int64_t cts;
    int keyframe;
} MGMP4Sample;

typedef struct MGMP4Track {
    uint32_t timescale;
    uint32_t width;
    uint32_t height;
    double rotation;
    double start_offset; /* first edit's media_time, in seconds */
    uint32_t nal_length_size;
    uint8_t *hvcc;
    size_t hvcc_len;
    MGMP4Sample *samples;
    uint32_t sample_count;
    void *map;
    size_t map_size;
} MGMP4Track;

/* Opens a local MP4 file, finds the first HEVC video track and builds its
 * sample table.  Returns 0 on success. */
int mg_mp4_open(const char *path, MGMP4Track *out);

void mg_mp4_close(MGMP4Track *track);

/* Pointer to the compressed sample bytes (valid while the track is open). */
const uint8_t *mg_mp4_sample_data(const MGMP4Track *track, const MGMP4Sample *sample);

/* First keyframe sample index at or before the given presentation time. */
uint32_t mg_mp4_start_index(const MGMP4Track *track, double seconds);

#ifdef __cplusplus
}
#endif

#endif
