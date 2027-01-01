#ifndef MG_BYTES_H
#define MG_BYTES_H

#include <stddef.h>
#include <stdint.h>

#include "mg_status.h"

typedef struct mg_slice {
    const uint8_t *data;
    size_t len;
} mg_slice;

typedef struct mg_reader {
    const uint8_t *data;
    size_t len;
    size_t pos;
} mg_reader;

typedef struct mg_writer {
    uint8_t *data;
    size_t len;
    size_t cap;
    size_t max_cap;
    int fixed;
} mg_writer;

void mg_reader_init(mg_reader *r, const void *data, size_t len);
size_t mg_reader_left(const mg_reader *r);
mg_status mg_read_bytes(mg_reader *r, void *out, size_t n);
mg_status mg_read_slice(mg_reader *r, size_t n, mg_slice *out);
mg_status mg_read_u32le(mg_reader *r, uint32_t *out);
mg_status mg_read_i32le(mg_reader *r, int32_t *out);
mg_status mg_read_u64le(mg_reader *r, uint64_t *out);
mg_status mg_read_i64le(mg_reader *r, int64_t *out);
mg_status mg_read_f64le(mg_reader *r, double *out);

void mg_writer_init(mg_writer *w, size_t initial_cap, size_t max_cap);
void mg_writer_init_fixed(mg_writer *w, uint8_t *buf, size_t cap);
void mg_writer_free(mg_writer *w);
void mg_writer_reset(mg_writer *w);
mg_status mg_writer_reserve(mg_writer *w, size_t extra);
mg_status mg_write_bytes(mg_writer *w, const void *data, size_t len);
mg_status mg_write_u8(mg_writer *w, uint8_t v);
mg_status mg_write_u32le(mg_writer *w, uint32_t v);
mg_status mg_write_i32le(mg_writer *w, int32_t v);
mg_status mg_write_u64le(mg_writer *w, uint64_t v);
mg_status mg_write_i64le(mg_writer *w, int64_t v);
mg_status mg_write_f64le(mg_writer *w, double v);
mg_status mg_write_u32be(mg_writer *w, uint32_t v);

void mg_secure_zero(void *ptr, size_t len);
int mg_ct_equal(const void *a, const void *b, size_t len);

#endif
