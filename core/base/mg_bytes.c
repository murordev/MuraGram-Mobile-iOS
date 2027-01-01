#include "mg_bytes.h"
#include "mg_endian.h"

#include <stdlib.h>
#include <string.h>

void mg_reader_init(mg_reader *r, const void *data, size_t len) {
    r->data = (const uint8_t *)data;
    r->len = len;
    r->pos = 0;
}

size_t mg_reader_left(const mg_reader *r) {
    return (r && r->pos <= r->len) ? (r->len - r->pos) : 0;
}

mg_status mg_read_bytes(mg_reader *r, void *out, size_t n) {
    if (!r || (!out && n > 0)) return MG_E_ARG;
    if (n > mg_reader_left(r)) return MG_E_TRUNCATED;
    if (n > 0) memcpy(out, r->data + r->pos, n);
    r->pos += n;
    return MG_OK;
}

mg_status mg_read_slice(mg_reader *r, size_t n, mg_slice *out) {
    if (!r || !out) return MG_E_ARG;
    if (n > mg_reader_left(r)) return MG_E_TRUNCATED;
    out->data = r->data + r->pos;
    out->len = n;
    r->pos += n;
    return MG_OK;
}

mg_status mg_read_u32le(mg_reader *r, uint32_t *out) {
    uint8_t buf[4];
    mg_status s = mg_read_bytes(r, buf, 4);
    if (s != MG_OK) return s;
    *out = mg_get_u32le(buf);
    return MG_OK;
}

mg_status mg_read_i32le(mg_reader *r, int32_t *out) {
    uint32_t u = 0;
    mg_status s = mg_read_u32le(r, &u);
    if (s != MG_OK) return s;
    *out = (int32_t)u;
    return MG_OK;
}

mg_status mg_read_u64le(mg_reader *r, uint64_t *out) {
    uint8_t buf[8];
    mg_status s = mg_read_bytes(r, buf, 8);
    if (s != MG_OK) return s;
    *out = mg_get_u64le(buf);
    return MG_OK;
}

mg_status mg_read_i64le(mg_reader *r, int64_t *out) {
    uint64_t u = 0;
    mg_status s = mg_read_u64le(r, &u);
    if (s != MG_OK) return s;
    *out = (int64_t)u;
    return MG_OK;
}

mg_status mg_read_f64le(mg_reader *r, double *out) {
    uint64_t u = 0;
    mg_status s = mg_read_u64le(r, &u);
    if (s != MG_OK) return s;
    memcpy(out, &u, sizeof(double));
    return MG_OK;
}

void mg_writer_init(mg_writer *w, size_t initial_cap, size_t max_cap) {
    memset(w, 0, sizeof(*w));
    w->max_cap = max_cap ? max_cap : (64u * 1024u * 1024u);
    if (initial_cap > 0) {
        if (initial_cap > w->max_cap) initial_cap = w->max_cap;
        w->data = (uint8_t *)malloc(initial_cap);
        if (w->data) w->cap = initial_cap;
    }
}

void mg_writer_init_fixed(mg_writer *w, uint8_t *buf, size_t cap) {
    w->data = buf;
    w->len = 0;
    w->cap = cap;
    w->max_cap = cap;
    w->fixed = 1;
}

void mg_writer_free(mg_writer *w) {
    if (!w) return;
    if (!w->fixed && w->data) free(w->data);
    memset(w, 0, sizeof(*w));
}

void mg_writer_reset(mg_writer *w) {
    if (w) w->len = 0;
}

mg_status mg_writer_reserve(mg_writer *w, size_t extra) {
    size_t need, next;
    uint8_t *grown;
    if (!w) return MG_E_ARG;
    if (extra > SIZE_MAX - w->len) return MG_E_LIMIT;
    need = w->len + extra;
    if (need <= w->cap) return MG_OK;
    if (w->fixed || need > w->max_cap) return MG_E_LIMIT;
    next = w->cap ? w->cap : 256u;
    while (next < need) {
        if (next > w->max_cap / 2u) {
            next = w->max_cap;
            break;
        }
        next *= 2u;
    }
    if (next < need) return MG_E_LIMIT;
    grown = (uint8_t *)realloc(w->data, next);
    if (!grown) return MG_E_NOMEM;
    w->data = grown;
    w->cap = next;
    return MG_OK;
}

mg_status mg_write_bytes(mg_writer *w, const void *data, size_t len) {
    mg_status s;
    if (!w || (!data && len > 0)) return MG_E_ARG;
    s = mg_writer_reserve(w, len);
    if (s != MG_OK) return s;
    if (len > 0) memcpy(w->data + w->len, data, len);
    w->len += len;
    return MG_OK;
}

mg_status mg_write_u8(mg_writer *w, uint8_t v) {
    return mg_write_bytes(w, &v, 1);
}

mg_status mg_write_u32le(mg_writer *w, uint32_t v) {
    uint8_t b[4];
    mg_put_u32le(b, v);
    return mg_write_bytes(w, b, 4);
}

mg_status mg_write_i32le(mg_writer *w, int32_t v) {
    return mg_write_u32le(w, (uint32_t)v);
}

mg_status mg_write_u64le(mg_writer *w, uint64_t v) {
    uint8_t b[8];
    mg_put_u64le(b, v);
    return mg_write_bytes(w, b, 8);
}

mg_status mg_write_i64le(mg_writer *w, int64_t v) {
    return mg_write_u64le(w, (uint64_t)v);
}

mg_status mg_write_f64le(mg_writer *w, double v) {
    uint64_t u = 0;
    memcpy(&u, &v, sizeof(double));
    return mg_write_u64le(w, u);
}

mg_status mg_write_u32be(mg_writer *w, uint32_t v) {
    uint8_t b[4];
    mg_put_u32be(b, v);
    return mg_write_bytes(w, b, 4);
}

void mg_secure_zero(void *ptr, size_t len) {
    volatile uint8_t *p = (volatile uint8_t *)ptr;
    while (len--) *p++ = 0;
}

int mg_ct_equal(const void *a, const void *b, size_t len) {
    const uint8_t *pa = (const uint8_t *)a;
    const uint8_t *pb = (const uint8_t *)b;
    uint8_t diff = 0;
    size_t i;
    for (i = 0; i < len; ++i) diff |= (uint8_t)(pa[i] ^ pb[i]);
    return diff == 0;
}
