#include "MGMP4Demuxer.h"

#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/mman.h>
#include <sys/stat.h>

#define MG_FOURCC(a, b, c, d) \
    (((uint32_t)(a) << 24) | ((uint32_t)(b) << 16) | ((uint32_t)(c) << 8) | (uint32_t)(d))

enum {
    MG_BOX_MOOV = MG_FOURCC('m', 'o', 'o', 'v'),
    MG_BOX_TRAK = MG_FOURCC('t', 'r', 'a', 'k'),
    MG_BOX_MDIA = MG_FOURCC('m', 'd', 'i', 'a'),
    MG_BOX_MINF = MG_FOURCC('m', 'i', 'n', 'f'),
    MG_BOX_STBL = MG_FOURCC('s', 't', 'b', 'l'),
    MG_BOX_STSD = MG_FOURCC('s', 't', 's', 'd'),
    MG_BOX_STTS = MG_FOURCC('s', 't', 't', 's'),
    MG_BOX_CTTS = MG_FOURCC('c', 't', 't', 's'),
    MG_BOX_STSC = MG_FOURCC('s', 't', 's', 'c'),
    MG_BOX_STSZ = MG_FOURCC('s', 't', 's', 'z'),
    MG_BOX_STCO = MG_FOURCC('s', 't', 'c', 'o'),
    MG_BOX_CO64 = MG_FOURCC('c', 'o', '6', '4'),
    MG_BOX_STSS = MG_FOURCC('s', 't', 's', 's'),
    MG_BOX_HDLR = MG_FOURCC('h', 'd', 'l', 'r'),
    MG_BOX_MDHD = MG_FOURCC('m', 'd', 'h', 'd'),
    MG_BOX_TKHD = MG_FOURCC('t', 'k', 'h', 'd'),
    MG_BOX_HVCC = MG_FOURCC('h', 'v', 'c', 'C'),
    MG_BOX_HVC1 = MG_FOURCC('h', 'v', 'c', '1'),
    MG_BOX_HEV1 = MG_FOURCC('h', 'e', 'v', '1'),
    MG_BOX_EDTS = MG_FOURCC('e', 'd', 't', 's'),
    MG_BOX_ELST = MG_FOURCC('e', 'l', 's', 't')
};

static uint32_t mg_rb32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static uint64_t mg_rb64(const uint8_t *p) {
    return ((uint64_t)mg_rb32(p) << 32) | (uint64_t)mg_rb32(p + 4);
}

static uint16_t mg_rb16(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
}

typedef struct {
    uint32_t type;
    const uint8_t *payload;
    size_t len;
} MGMP4Box;

/* Iterates the boxes that start at p.  Returns 0 when done, 1 when a box was
 * produced.  Malformed boxes stop the iteration. */
static int mg_box_next(const uint8_t *p, size_t len, size_t *off, MGMP4Box *out) {
    while (*off + 8 <= len) {
        size_t o = *off;
        uint64_t size = mg_rb32(p + o);
        uint32_t type = mg_rb32(p + o + 4);
        size_t hdr = 8;
        if (size == 1) {
            if (o + 16 > len) return 0;
            size = mg_rb64(p + o + 8);
            hdr = 16;
        } else if (size == 0) {
            size = len - o;
        }
        if (size < hdr || size > len - o) return 0;
        out->type = type;
        out->payload = p + o + hdr;
        out->len = (size_t)size - hdr;
        *off = o + (size_t)size;
        return 1;
    }
    return 0;
}

static int mg_find_child(const uint8_t *p, size_t len, uint32_t type, MGMP4Box *out) {
    size_t off = 0;
    MGMP4Box b;
    while (mg_box_next(p, len, &off, &b)) {
        if (b.type == type) {
            if (out) *out = b;
            return 1;
        }
    }
    return 0;
}

static int mg_read_hdlr(const uint8_t *p, size_t len, uint32_t *handler) {
    if (len < 12) return 0;
    *handler = mg_rb32(p + 8);
    return 1;
}

static uint32_t mg_read_mdhd_timescale(const uint8_t *p, size_t len) {
    if (len < 4) return 0;
    uint8_t version = p[0];
    if (version == 1) {
        if (len < 24) return 0;
        return mg_rb32(p + 20);
    }
    if (len < 16) return 0;
    return mg_rb32(p + 12);
}

static double mg_read_tkhd_rotation(const uint8_t *p, size_t len) {
    if (len < 4) return 0.0;
    uint8_t version = p[0];
    size_t matrixOff = (version == 1) ? 52 : 40;
    if (len < matrixOff + 36) return 0.0;
    const uint8_t *m = p + matrixOff;
    /* 16.16 fixed point for the first two rows. */
    double a = (double)(int32_t)mg_rb32(m) / 65536.0;
    double b = (double)(int32_t)mg_rb32(m + 4) / 65536.0;
    double angle = atan2(b, a);
    /* Snap to the nearest quarter turn. */
    double quarter = angle / (M_PI / 2.0);
    double snapped = floor(quarter + 0.5) * (M_PI / 2.0);
    return snapped;
}

static double mg_read_elst_offset(const uint8_t *p, size_t len, uint32_t timescale) {
    if (len < 8 || timescale == 0) return 0.0;
    uint8_t version = p[0];
    uint32_t entries = mg_rb32(p + 4);
    if (entries == 0) return 0.0;
    if (version == 1) {
        if (len < 8 + 20) return 0.0;
        int64_t mediaTime = (int64_t)mg_rb64(p + 8 + 8);
        if (mediaTime > 0) return (double)mediaTime / (double)timescale;
    } else {
        if (len < 8 + 12) return 0.0;
        int32_t mediaTime = (int32_t)mg_rb32(p + 8 + 4);
        if (mediaTime > 0) return (double)mediaTime / (double)timescale;
    }
    return 0.0;
}

static int mg_parse_stsd(const uint8_t *p, size_t len, MGMP4Track *track) {    if (len < 8) return 0;
    size_t count = mg_rb32(p + 4);
    size_t off = 8;
    for (size_t i = 0; i < count; ++i) {
        if (off + 8 > len) return 0;
        uint32_t entrySize = mg_rb32(p + off);
        uint32_t format = mg_rb32(p + off + 4);
        if (entrySize < 8 || (size_t)entrySize > len - off) return 0;
        size_t entryLen = (size_t)entrySize;
        const uint8_t *entry = p + off;

        if (format == MG_BOX_HVC1 || format == MG_BOX_HEV1) {
            if (entryLen >= 8 + 28) {
                uint16_t w = mg_rb16(entry + 8 + 24);
                uint16_t h = mg_rb16(entry + 8 + 26);
                if (w) track->width = w;
                if (h) track->height = h;
            }
            if (entryLen > 86) {
                MGMP4Box hvcc;
                if (mg_find_child(entry + 86, entryLen - 86, MG_BOX_HVCC, &hvcc)) {
                    uint8_t *copy = (uint8_t *)malloc(hvcc.len);
                    if (copy) {
                        memcpy(copy, hvcc.payload, hvcc.len);
                        track->hvcc = copy;
                        track->hvcc_len = hvcc.len;
                    }
                }
            }
            if (track->hvcc && track->hvcc_len >= 23) {
                track->nal_length_size = (uint32_t)((track->hvcc[21] & 0x03) + 1);
            } else {
                track->nal_length_size = 4;
            }
            return 1;
        }
        off += entryLen;
    }
    return 0;
}

static int mg_parse_stsz(const uint8_t *p, size_t len, uint32_t *count,
                         uint32_t **sizes, uint32_t *uniform) {
    if (len < 12) return 0;
    uint32_t sampleSize = mg_rb32(p + 4);
    uint32_t n = mg_rb32(p + 8);
    if (n > 10000000u) return 0;
    *count = n;
    *uniform = sampleSize;
    if (sampleSize != 0) {
        *sizes = NULL;
        return 1;
    }
    if ((size_t)n * 4 > len - 12) return 0;
    uint32_t *table = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    if (!table) return 0;
    for (uint32_t i = 0; i < n; ++i) table[i] = mg_rb32(p + 12 + (size_t)i * 4);
    *sizes = table;
    return 1;
}

static int mg_parse_stco(const uint8_t *p, size_t len, int is64,
                         uint32_t *count, uint64_t **offsets) {
    if (len < 8) return 0;
    uint32_t n = mg_rb32(p + 4);
    if ((size_t)n * (is64 ? 8 : 4) > len - 8) return 0;
    uint64_t *table = (uint64_t *)malloc((size_t)n * sizeof(uint64_t));
    if (!table) return 0;
    for (uint32_t i = 0; i < n; ++i) {
        table[i] = is64 ? mg_rb64(p + 8 + (size_t)i * 8) : (uint64_t)mg_rb32(p + 8 + (size_t)i * 4);
    }
    *count = n;
    *offsets = table;
    return 1;
}

static int mg_parse_stsc(const uint8_t *p, size_t len, uint32_t *count,
                         uint32_t **firstChunk, uint32_t **perChunk) {
    if (len < 8) return 0;
    uint32_t n = mg_rb32(p + 4);
    if ((size_t)n * 12 > len - 8) return 0;
    uint32_t *fc = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    uint32_t *pc = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    if (!fc || !pc) {
        free(fc); free(pc);
        return 0;
    }
    for (uint32_t i = 0; i < n; ++i) {
        fc[i] = mg_rb32(p + 8 + (size_t)i * 12);
        pc[i] = mg_rb32(p + 8 + (size_t)i * 12 + 4);
    }
    *count = n;
    *firstChunk = fc;
    *perChunk = pc;
    return 1;
}

static int mg_build_samples(MGMP4Track *track, const MGMP4Box *stts, const MGMP4Box *ctts,
                            const MGMP4Box *stscBox, const MGMP4Box *stcoBox,
                            const MGMP4Box *co64Box, const MGMP4Box *stssBox,
                            const MGMP4Box *stszBox) {
    uint32_t sampleCount = 0;
    uint32_t *sizes = NULL;
    uint32_t uniform = 0;
    if (!mg_parse_stsz(stszBox->payload, stszBox->len, &sampleCount, &sizes, &uniform)) return 0;
    if (sampleCount == 0) {
        free(sizes);
        return 0;
    }

    uint32_t chunkCount = 0;
    uint64_t *chunkOffsets = NULL;
    if (stcoBox) {
        if (!mg_parse_stco(stcoBox->payload, stcoBox->len, 0, &chunkCount, &chunkOffsets)) {
            free(sizes);
            return 0;
        }
    } else if (co64Box) {
        if (!mg_parse_stco(co64Box->payload, co64Box->len, 1, &chunkCount, &chunkOffsets)) {
            free(sizes);
            return 0;
        }
    } else {
        free(sizes);
        return 0;
    }

    uint32_t stscCount = 0;
    uint32_t *firstChunk = NULL;
    uint32_t *perChunk = NULL;
    if (!mg_parse_stsc(stscBox->payload, stscBox->len, &stscCount, &firstChunk, &perChunk)) {
        free(sizes); free(chunkOffsets);
        return 0;
    }

    MGMP4Sample *samples = (MGMP4Sample *)calloc(sampleCount, sizeof(MGMP4Sample));
    if (!samples) {
        free(sizes); free(chunkOffsets); free(firstChunk); free(perChunk);
        return 0;
    }

    /* Samples per chunk lookup. */
    uint32_t *chunkSamples = (uint32_t *)calloc(chunkCount, sizeof(uint32_t));
    if (!chunkSamples) {
        free(samples); free(sizes); free(chunkOffsets); free(firstChunk); free(perChunk);
        return 0;
    }
    for (uint32_t sc = 0; sc < stscCount; ++sc) {
        uint32_t from = firstChunk[sc];
        uint32_t to = (sc + 1 < stscCount) ? firstChunk[sc + 1] : chunkCount + 1;
        if (from == 0) from = 1;
        if (to > chunkCount + 1) to = chunkCount + 1;
        for (uint32_t c = from; c < to; ++c) chunkSamples[c - 1] = perChunk[sc];
    }

    /* Walk chunks and lay samples out. */
    uint32_t sampleIndex = 0;
    for (uint32_t c = 0; c < chunkCount && sampleIndex < sampleCount; ++c) {
        uint64_t off = chunkOffsets[c];
        uint32_t n = chunkSamples[c];
        for (uint32_t k = 0; k < n && sampleIndex < sampleCount; ++k) {
            uint32_t sz = uniform ? uniform : sizes[sampleIndex];
            samples[sampleIndex].offset = off;
            samples[sampleIndex].size = sz;
            off += sz;
            sampleIndex++;
        }
    }

    /* Decode timestamps from stts. */
    int ok = (sampleIndex == sampleCount);
    if (ok && stts->len >= 8) {
        uint32_t n = mg_rb32(stts->payload + 4);
        if ((size_t)n * 8 > stts->len - 8) {
            ok = 0;
        } else {
            uint64_t t = 0;
            uint32_t si = 0;
            for (uint32_t i = 0; i < n && ok; ++i) {
                uint32_t count = mg_rb32(stts->payload + 8 + (size_t)i * 8);
                uint32_t delta = mg_rb32(stts->payload + 8 + (size_t)i * 8 + 4);
                for (uint32_t k = 0; k < count; ++k) {
                    if (si >= sampleCount) { ok = 0; break; }
                    samples[si].dts = (int64_t)t;
                    samples[si].cts = (int64_t)t;
                    t += delta;
                    si++;
                }
            }
            if (si != sampleCount) ok = 0;
        }
    } else if (ok) {
        ok = 0;
    }

    /* Composition offsets from ctts. */
    if (ok && ctts && ctts->len >= 8) {
        uint8_t version = ctts->payload[0];
        uint32_t n = mg_rb32(ctts->payload + 4);
        if ((size_t)n * 8 > ctts->len - 8) {
            ok = 0;
        } else {
            uint32_t si = 0;
            for (uint32_t i = 0; i < n && ok; ++i) {
                uint32_t count = mg_rb32(ctts->payload + 8 + (size_t)i * 8);
                uint32_t raw = mg_rb32(ctts->payload + 8 + (size_t)i * 8 + 4);
                int32_t offset = (version == 1) ? (int32_t)raw : (int32_t)(raw & 0x7fffffffu);
                for (uint32_t k = 0; k < count; ++k) {
                    if (si >= sampleCount) { ok = 0; break; }
                    samples[si].cts = samples[si].dts + offset;
                    si++;
                }
            }
            if (si > sampleCount) ok = 0;
        }
    }

    /* Sync samples. */
    if (ok) {
        if (stssBox && stssBox->len >= 8) {
            uint32_t n = mg_rb32(stssBox->payload + 4);
            if ((size_t)n * 4 > stssBox->len - 8) {
                ok = 0;
            } else {
                for (uint32_t i = 0; i < n; ++i) {
                    uint32_t idx = mg_rb32(stssBox->payload + 8 + (size_t)i * 4);
                    if (idx >= 1 && idx <= sampleCount) samples[idx - 1].keyframe = 1;
                }
            }
        } else {
            for (uint32_t i = 0; i < sampleCount; ++i) samples[i].keyframe = 1;
        }
    }

    free(sizes);
    free(chunkOffsets);
    free(firstChunk);
    free(perChunk);
    free(chunkSamples);

    if (!ok) {
        free(samples);
        return 0;
    }
    track->samples = samples;
    track->sample_count = sampleCount;
    return 1;
}

static int mg_parse_trak(const uint8_t *trak, size_t trakLen, MGMP4Track *out) {
    MGMP4Box mdia, minf, stbl, hdlrBox, mdhdBox, tkhdBox;
    if (!mg_find_child(trak, trakLen, MG_BOX_MDIA, &mdia)) return 0;
    if (!mg_find_child(mdia.payload, mdia.len, MG_BOX_HDLR, &hdlrBox)) return 0;
    uint32_t handler = 0;
    if (!mg_read_hdlr(hdlrBox.payload, hdlrBox.len, &handler)) return 0;
    if (handler != MG_FOURCC('v', 'i', 'd', 'e')) return 0;
    if (!mg_find_child(mdia.payload, mdia.len, MG_BOX_MINF, &minf)) return 0;
    if (!mg_find_child(minf.payload, minf.len, MG_BOX_STBL, &stbl)) return 0;

    MGMP4Track track;
    memset(&track, 0, sizeof(track));

    if (mg_find_child(mdia.payload, mdia.len, MG_BOX_MDHD, &mdhdBox)) {
        track.timescale = mg_read_mdhd_timescale(mdhdBox.payload, mdhdBox.len);
    }
    if (track.timescale == 0) track.timescale = 1000;

    MGMP4Box edtsBox, elstBox;
    if (mg_find_child(trak, trakLen, MG_BOX_EDTS, &edtsBox) &&
        mg_find_child(edtsBox.payload, edtsBox.len, MG_BOX_ELST, &elstBox)) {
        track.start_offset = mg_read_elst_offset(elstBox.payload, elstBox.len, track.timescale);
    }

    if (mg_find_child(trak, trakLen, MG_BOX_TKHD, &tkhdBox)) {
        track.rotation = mg_read_tkhd_rotation(tkhdBox.payload, tkhdBox.len);
    }

    MGMP4Box stsdBox;
    if (!mg_find_child(stbl.payload, stbl.len, MG_BOX_STSD, &stsdBox)) return 0;
    if (!mg_parse_stsd(stsdBox.payload, stsdBox.len, &track)) return 0;

    MGMP4Box sttsBox, cttsBox, stscBox, stcoBox, co64Box, stssBox, stszBox;
    if (!mg_find_child(stbl.payload, stbl.len, MG_BOX_STTS, &sttsBox)) {
        free(track.hvcc);
        return 0;
    }
    int haveCtts = mg_find_child(stbl.payload, stbl.len, MG_BOX_CTTS, &cttsBox);
    if (!mg_find_child(stbl.payload, stbl.len, MG_BOX_STSC, &stscBox) ||
        !mg_find_child(stbl.payload, stbl.len, MG_BOX_STSZ, &stszBox)) {
        free(track.hvcc);
        return 0;
    }
    int haveStco = mg_find_child(stbl.payload, stbl.len, MG_BOX_STCO, &stcoBox);
    int haveCo64 = !haveStco && mg_find_child(stbl.payload, stbl.len, MG_BOX_CO64, &co64Box);
    int haveStss = mg_find_child(stbl.payload, stbl.len, MG_BOX_STSS, &stssBox);
    if (!haveStco && !haveCo64) {
        free(track.hvcc);
        return 0;
    }

    if (!mg_build_samples(&track, &sttsBox, haveCtts ? &cttsBox : NULL, &stscBox,
                          haveStco ? &stcoBox : NULL, haveCo64 ? &co64Box : NULL,
                          haveStss ? &stssBox : NULL, &stszBox)) {
        free(track.hvcc);
        return 0;
    }

    *out = track;
    return 1;
}

int mg_mp4_open(const char *path, MGMP4Track *out) {
    if (!path || !out) return -1;
    memset(out, 0, sizeof(*out));

    int fd = open(path, O_RDONLY);
    if (fd < 0) return -1;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0) {
        close(fd);
        return -1;
    }
    void *map = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map == MAP_FAILED) return -1;

    const uint8_t *base = (const uint8_t *)map;
    size_t total = (size_t)st.st_size;

    MGMP4Box moov;
    if (!mg_find_child(base, total, MG_BOX_MOOV, &moov)) {
        munmap(map, total);
        return -1;
    }

    size_t off = 0;
    MGMP4Box b;
    while (mg_box_next(moov.payload, moov.len, &off, &b)) {
        if (b.type != MG_BOX_TRAK) continue;
        MGMP4Track track;
        if (!mg_parse_trak(b.payload, b.len, &track)) continue;
        *out = track;
        out->map = map;
        out->map_size = total;
        return 0;
    }

    munmap(map, total);
    return -1;
}

void mg_mp4_close(MGMP4Track *track) {
    if (!track) return;
    free(track->hvcc);
    free(track->samples);
    if (track->map && track->map_size) {
        munmap(track->map, track->map_size);
    }
    memset(track, 0, sizeof(*track));
}

const uint8_t *mg_mp4_sample_data(const MGMP4Track *track, const MGMP4Sample *sample) {
    if (!track || !sample || !track->map) return NULL;
    uint64_t off = sample->offset;
    if (off + sample->size > track->map_size) return NULL;
    return (const uint8_t *)track->map + off;
}

uint32_t mg_mp4_start_index(const MGMP4Track *track, double seconds) {
    if (!track || !track->samples || track->sample_count == 0) return 0;
    double ts = track->timescale ? (double)track->timescale : 1000.0;
    double target = (seconds + track->start_offset) * ts;
    uint32_t best = 0;
    int have = 0;
    for (uint32_t i = 0; i < track->sample_count; ++i) {
        const MGMP4Sample *s = &track->samples[i];
        if (!s->keyframe) continue;
        if ((double)s->cts <= target + 0.001) {
            best = i;
            have = 1;
        } else {
            break;
        }
    }
    if (have) return best;
    /* First keyframe in the file (target before the first sync sample). */
    for (uint32_t i = 0; i < track->sample_count; ++i) {
        if (track->samples[i].keyframe) return i;
    }
    return 0;
}
