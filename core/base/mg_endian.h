#ifndef MG_ENDIAN_H
#define MG_ENDIAN_H

#include <stdint.h>

static inline uint16_t mg_get_u16le(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static inline uint32_t mg_get_u32le(const uint8_t *p) {
    return (uint32_t)p[0]
         | ((uint32_t)p[1] << 8)
         | ((uint32_t)p[2] << 16)
         | ((uint32_t)p[3] << 24);
}

static inline int32_t mg_get_i32le(const uint8_t *p) {
    return (int32_t)mg_get_u32le(p);
}

static inline uint64_t mg_get_u64le(const uint8_t *p) {
    return (uint64_t)mg_get_u32le(p) | ((uint64_t)mg_get_u32le(p + 4) << 32);
}

static inline int64_t mg_get_i64le(const uint8_t *p) {
    return (int64_t)mg_get_u64le(p);
}

static inline uint32_t mg_get_u32be(const uint8_t *p) {
    return ((uint32_t)p[0] << 24)
         | ((uint32_t)p[1] << 16)
         | ((uint32_t)p[2] << 8)
         | (uint32_t)p[3];
}

static inline uint64_t mg_get_u64be(const uint8_t *p) {
    return ((uint64_t)mg_get_u32be(p) << 32) | (uint64_t)mg_get_u32be(p + 4);
}

static inline void mg_put_u16le(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
}

static inline void mg_put_u32le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)((v >> 16) & 0xffu);
    p[3] = (uint8_t)((v >> 24) & 0xffu);
}

static inline void mg_put_u64le(uint8_t *p, uint64_t v) {
    mg_put_u32le(p, (uint32_t)(v & 0xffffffffu));
    mg_put_u32le(p + 4, (uint32_t)(v >> 32));
}

static inline void mg_put_u32be(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)((v >> 24) & 0xffu);
    p[1] = (uint8_t)((v >> 16) & 0xffu);
    p[2] = (uint8_t)((v >> 8) & 0xffu);
    p[3] = (uint8_t)(v & 0xffu);
}

static inline void mg_put_u64be(uint8_t *p, uint64_t v) {
    mg_put_u32be(p, (uint32_t)(v >> 32));
    mg_put_u32be(p + 4, (uint32_t)(v & 0xffffffffu));
}

#endif
