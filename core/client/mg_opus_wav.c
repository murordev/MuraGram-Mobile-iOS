#include "mg_opus_wav.h"
#include "opusfile/opusfile.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void put_u32le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)((v >> 16) & 0xffu);
    p[3] = (uint8_t)((v >> 24) & 0xffu);
}

static void put_u16le(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
}

int mg_decode_ogg_opus_to_wav(const char *ogg_path, const char *wav_path) {
    int err = 0;
    OggOpusFile *of;
    int ch;
    FILE *fp;
    char tmp_path[1024];
    uint8_t hdr[44];
    opus_int16 pcm[5760 * 2];
    uint32_t data_bytes = 0;

    if (!ogg_path || !ogg_path[0] || !wav_path || !wav_path[0]) return -1;
    of = op_open_file(ogg_path, &err);
    if (!of || err != 0) {
        if (of) op_free(of);
        return -1;
    }

    ch = op_channel_count(of, -1);
    if (ch < 1) ch = 1;
    if (ch > 2) ch = 2;

    snprintf(tmp_path, sizeof(tmp_path), "%s.part", wav_path);
    fp = fopen(tmp_path, "wb");
    if (!fp) {
        op_free(of);
        return -1;
    }

    memset(hdr, 0, sizeof(hdr));
    memcpy(hdr + 0, "RIFF", 4);
    memcpy(hdr + 8, "WAVE", 4);
    memcpy(hdr + 12, "fmt ", 4);
    put_u32le(hdr + 16, 16u);
    put_u16le(hdr + 20, 1u);
    put_u16le(hdr + 22, (uint16_t)ch);
    put_u32le(hdr + 24, 48000u);
    put_u32le(hdr + 28, (uint32_t)(48000 * ch * 2));
    put_u16le(hdr + 32, (uint16_t)(ch * 2));
    put_u16le(hdr + 34, 16u);
    memcpy(hdr + 36, "data", 4);
    if (fwrite(hdr, 1, sizeof(hdr), fp) != sizeof(hdr)) {
        fclose(fp);
        remove(tmp_path);
        op_free(of);
        return -1;
    }

    for (;;) {
        int nsamples = (ch == 2)
            ? op_read_stereo(of, pcm, (int)(sizeof(pcm) / sizeof(pcm[0])))
            : op_read(of, pcm, (int)(sizeof(pcm) / sizeof(pcm[0])), NULL);
        if (nsamples <= 0) break;
        size_t nbytes = (size_t)nsamples * (size_t)ch * 2u;
        if (fwrite(pcm, 1, nbytes, fp) != nbytes) {
            fclose(fp);
            remove(tmp_path);
            op_free(of);
            return -1;
        }
        data_bytes += (uint32_t)nbytes;
    }

    op_free(of);
    if (data_bytes == 0) {
        fclose(fp);
        remove(tmp_path);
        return -1;
    }

    put_u32le(hdr + 4, 36u + data_bytes);
    put_u32le(hdr + 40, data_bytes);
    fseek(fp, 0, SEEK_SET);
    fwrite(hdr, 1, sizeof(hdr), fp);
    fclose(fp);

    if (rename(tmp_path, wav_path) != 0) {
        remove(tmp_path);
        return -1;
    }
    return 0;
}
