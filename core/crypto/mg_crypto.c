#include "mg_crypto.h"
#include "mg_endian.h"

#include <CommonCrypto/CommonCrypto.h>
#include <CommonCrypto/CommonDigest.h>
#include <CommonCrypto/CommonHMAC.h>

#include <limits.h>
#include <stdlib.h>
#include <string.h>

/* ---------------- Digests & HMAC & PBKDF2 (CommonCrypto) ---------------- */

mg_status mg_sha1(const mg_slice *parts, size_t count, uint8_t out[MG_SHA1_LEN]) {
    CC_SHA1_CTX ctx;
    size_t i;
    if (!out || (count && !parts)) return MG_E_ARG;
    CC_SHA1_Init(&ctx);
    for (i = 0; i < count; ++i) {
        if (parts[i].len == 0) continue;
        if (!parts[i].data) return MG_E_ARG;
        CC_SHA1_Update(&ctx, parts[i].data, (CC_LONG)parts[i].len);
    }
    CC_SHA1_Final(out, &ctx);
    return MG_OK;
}

mg_status mg_sha256(const mg_slice *parts, size_t count, uint8_t out[MG_SHA256_LEN]) {
    CC_SHA256_CTX ctx;
    size_t i;
    if (!out || (count && !parts)) return MG_E_ARG;
    CC_SHA256_Init(&ctx);
    for (i = 0; i < count; ++i) {
        if (parts[i].len == 0) continue;
        if (!parts[i].data) return MG_E_ARG;
        CC_SHA256_Update(&ctx, parts[i].data, (CC_LONG)parts[i].len);
    }
    CC_SHA256_Final(out, &ctx);
    return MG_OK;
}

mg_status mg_sha512(const mg_slice *parts, size_t count, uint8_t out[MG_SHA512_LEN]) {
    CC_SHA512_CTX ctx;
    size_t i;
    if (!out || (count && !parts)) return MG_E_ARG;
    CC_SHA512_Init(&ctx);
    for (i = 0; i < count; ++i) {
        if (parts[i].len == 0) continue;
        if (!parts[i].data) return MG_E_ARG;
        CC_SHA512_Update(&ctx, parts[i].data, (CC_LONG)parts[i].len);
    }
    CC_SHA512_Final(out, &ctx);
    return MG_OK;
}

mg_status mg_md5(const mg_slice *parts, size_t count, uint8_t out[MG_MD5_LEN]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CC_MD5_CTX ctx;
    size_t i;
    if (!out || (count && !parts)) return MG_E_ARG;
    CC_MD5_Init(&ctx);
    for (i = 0; i < count; ++i) {
        if (parts[i].len == 0) continue;
        if (!parts[i].data) return MG_E_ARG;
        CC_MD5_Update(&ctx, parts[i].data, (CC_LONG)parts[i].len);
    }
    CC_MD5_Final(out, &ctx);
#pragma clang diagnostic pop
    return MG_OK;
}

mg_status mg_sha1_one(const void *data, size_t len, uint8_t out[MG_SHA1_LEN]) {
    mg_slice s;
    s.data = (const uint8_t *)data;
    s.len = len;
    return mg_sha1(&s, 1, out);
}

mg_status mg_sha256_one(const void *data, size_t len, uint8_t out[MG_SHA256_LEN]) {
    mg_slice s;
    s.data = (const uint8_t *)data;
    s.len = len;
    return mg_sha256(&s, 1, out);
}

mg_status mg_sha512_one(const void *data, size_t len, uint8_t out[MG_SHA512_LEN]) {
    mg_slice s;
    s.data = (const uint8_t *)data;
    s.len = len;
    return mg_sha512(&s, 1, out);
}

mg_status mg_hmac_sha256(const uint8_t *key, size_t key_len, const uint8_t *data, size_t data_len, uint8_t out[MG_SHA256_LEN]) {
    if (!out || (key_len && !key) || (data_len && !data)) return MG_E_ARG;
    CCHmac(kCCHmacAlgSHA256, key ? key : (const uint8_t *)"", key_len, data ? data : (const uint8_t *)"", data_len, out);
    return MG_OK;
}

mg_status mg_pbkdf2_sha512(const uint8_t *password, size_t password_len,
                           const uint8_t *salt, size_t salt_len,
                           uint32_t iterations, uint8_t *out, size_t out_len) {
    uint8_t u[MG_SHA512_LEN];
    uint8_t t[MG_SHA512_LEN];
    uint8_t *salt_buf;
    uint32_t block = 1;
    size_t offset = 0;

    if (!out || (password_len && !password) || (salt_len && !salt) || iterations == 0) return MG_E_ARG;
    if (salt_len > SIZE_MAX - 4u) return MG_E_LIMIT;
    salt_buf = (uint8_t *)malloc(salt_len + 4u);
    if (!salt_buf) return MG_E_NOMEM;
    if (salt_len > 0) memcpy(salt_buf, salt, salt_len);

    while (offset < out_len) {
        size_t take, i, j;
        mg_put_u32be(salt_buf + salt_len, block);
        CCHmac(kCCHmacAlgSHA512, password ? password : (const uint8_t *)"", password_len, salt_buf, salt_len + 4u, u);
        memcpy(t, u, MG_SHA512_LEN);
        for (i = 1; i < iterations; ++i) {
            CCHmac(kCCHmacAlgSHA512, password ? password : (const uint8_t *)"", password_len, u, MG_SHA512_LEN, u);
            for (j = 0; j < MG_SHA512_LEN; ++j) t[j] ^= u[j];
        }
        take = out_len - offset;
        if (take > MG_SHA512_LEN) take = MG_SHA512_LEN;
        memcpy(out + offset, t, take);
        offset += take;
        block++;
    }

    mg_secure_zero(u, sizeof(u));
    mg_secure_zero(t, sizeof(t));
    mg_secure_zero(salt_buf, salt_len + 4u);
    free(salt_buf);
    return MG_OK;
}

/* ---------------- AES-256-IGE & AES-CTR (via CommonCrypto ECB) ---------------- */

mg_status mg_aes_ige(const uint8_t key[32], const uint8_t iv[32], int encrypt,
                     const uint8_t *in, uint8_t *out, size_t len) {
    CCCryptorRef cryptor = NULL;
    CCCryptorStatus cs;
    uint8_t iv1[16], iv2[16];
    uint8_t blk[16], tmp[16];
    size_t i, j;

    if (!key || !iv || (len && (!in || !out)) || (len % 16u) != 0) return MG_E_ARG;
    if (len == 0) return MG_OK;

    cs = CCCryptorCreate(encrypt ? kCCEncrypt : kCCDecrypt,
                         kCCAlgorithmAES128,
                         kCCOptionECBMode,
                         key, 32, NULL, &cryptor);
    if (cs != kCCSuccess || !cryptor) return MG_E_CRYPTO;

    memcpy(iv1, iv, 16);
    memcpy(iv2, iv + 16, 16);

    for (i = 0; i < len; i += 16u) {
        size_t moved = 0;
        if (encrypt) {
            for (j = 0; j < 16u; ++j) blk[j] = in[i + j] ^ iv1[j];
            cs = CCCryptorUpdate(cryptor, blk, 16, tmp, 16, &moved);
            if (cs != kCCSuccess || moved != 16u) {
                CCCryptorRelease(cryptor);
                return MG_E_CRYPTO;
            }
            for (j = 0; j < 16u; ++j) tmp[j] ^= iv2[j];
            memcpy(iv2, in + i, 16);
            memcpy(iv1, tmp, 16);
            memcpy(out + i, tmp, 16);
        } else {
            memcpy(blk, in + i, 16);
            for (j = 0; j < 16u; ++j) tmp[j] = blk[j] ^ iv2[j];
            cs = CCCryptorUpdate(cryptor, tmp, 16, tmp, 16, &moved);
            if (cs != kCCSuccess || moved != 16u) {
                CCCryptorRelease(cryptor);
                return MG_E_CRYPTO;
            }
            for (j = 0; j < 16u; ++j) tmp[j] ^= iv1[j];
            memcpy(iv1, blk, 16);
            memcpy(iv2, tmp, 16);
            memcpy(out + i, tmp, 16);
        }
    }

    CCCryptorRelease(cryptor);
    mg_secure_zero(iv1, sizeof(iv1));
    mg_secure_zero(iv2, sizeof(iv2));
    mg_secure_zero(blk, sizeof(blk));
    mg_secure_zero(tmp, sizeof(tmp));
    return MG_OK;
}

struct mg_aes_ctr {
    CCCryptorRef cryptor;
    uint8_t iv[16];
    uint8_t ks[16];
    size_t used;
};

mg_aes_ctr *mg_aes_ctr_new(const uint8_t *key, size_t key_len, const uint8_t iv[16]) {
    mg_aes_ctr *c;
    if (!key || !iv || (key_len != 16u && key_len != 32u)) return NULL;
    c = (mg_aes_ctr *)calloc(1, sizeof(*c));
    if (!c) return NULL;
    if (CCCryptorCreate(kCCEncrypt, kCCAlgorithmAES128, kCCOptionECBMode, key, key_len, NULL, &c->cryptor) != kCCSuccess) {
        free(c);
        return NULL;
    }
    memcpy(c->iv, iv, 16);
    c->used = 16;
    return c;
}

static void ctr_inc_be(uint8_t iv[16]) {
    int i;
    for (i = 15; i >= 0; --i) {
        if (++iv[i] != 0) break;
    }
}

mg_status mg_aes_ctr_apply(mg_aes_ctr *ctr, const uint8_t *in, uint8_t *out, size_t len) {
    size_t i = 0;
    if (!ctr || (len && (!in || !out))) return MG_E_ARG;
    while (i < len) {
        if (ctr->used == 16u) {
            size_t moved = 0;
            if (CCCryptorUpdate(ctr->cryptor, ctr->iv, 16, ctr->ks, 16, &moved) != kCCSuccess || moved != 16u) {
                return MG_E_CRYPTO;
            }
            ctr_inc_be(ctr->iv);
            ctr->used = 0;
        }
        out[i] = in[i] ^ ctr->ks[ctr->used++];
        i++;
    }
    return MG_OK;
}

void mg_aes_ctr_free(mg_aes_ctr *ctr) {
    if (!ctr) return;
    if (ctr->cryptor) CCCryptorRelease(ctr->cryptor);
    mg_secure_zero(ctr, sizeof(*ctr));
    free(ctr);
}

/* ---------------- ChaCha20-Poly1305 (RFC 8439) ---------------- */

#define ROTL32(v, n) (((v) << (n)) | ((v) >> (32 - (n))))

static void chacha_qr(uint32_t *a, uint32_t *b, uint32_t *c, uint32_t *d) {
    *a += *b; *d ^= *a; *d = ROTL32(*d, 16);
    *c += *d; *b ^= *c; *b = ROTL32(*b, 12);
    *a += *b; *d ^= *a; *d = ROTL32(*d, 8);
    *c += *d; *b ^= *c; *b = ROTL32(*b, 7);
}

static void chacha_block(const uint8_t key[32], uint32_t counter, const uint8_t nonce[12], uint8_t out[64]) {
    static const uint32_t sigma[4] = { 0x61707865u, 0x3320646eu, 0x79622d32u, 0x6b206574u };
    uint32_t s[16], x[16];
    int i;

    for (i = 0; i < 4; ++i) s[i] = sigma[i];
    for (i = 0; i < 8; ++i) s[4 + i] = mg_get_u32le(key + (size_t)i * 4u);
    s[12] = counter;
    for (i = 0; i < 3; ++i) s[13 + i] = mg_get_u32le(nonce + (size_t)i * 4u);

    memcpy(x, s, sizeof(s));
    for (i = 0; i < 10; ++i) {
        chacha_qr(&x[0], &x[4], &x[8],  &x[12]);
        chacha_qr(&x[1], &x[5], &x[9],  &x[13]);
        chacha_qr(&x[2], &x[6], &x[10], &x[14]);
        chacha_qr(&x[3], &x[7], &x[11], &x[15]);
        chacha_qr(&x[0], &x[5], &x[10], &x[15]);
        chacha_qr(&x[1], &x[6], &x[11], &x[12]);
        chacha_qr(&x[2], &x[7], &x[8],  &x[13]);
        chacha_qr(&x[3], &x[4], &x[9],  &x[14]);
    }
    for (i = 0; i < 16; ++i) mg_put_u32le(out + (size_t)i * 4u, x[i] + s[i]);
    mg_secure_zero(x, sizeof(x));
    mg_secure_zero(s, sizeof(s));
}

static void chacha_xor(const uint8_t key[32], uint32_t counter, const uint8_t nonce[12],
                       const uint8_t *in, uint8_t *out, size_t len) {
    uint8_t blk[64];
    size_t off = 0;
    while (off < len) {
        size_t take = len - off;
        size_t i;
        if (take > 64u) take = 64u;
        chacha_block(key, counter++, nonce, blk);
        for (i = 0; i < take; ++i) out[off + i] = in[off + i] ^ blk[i];
        off += take;
    }
    mg_secure_zero(blk, sizeof(blk));
}

typedef struct poly1305_ctx {
    uint32_t r[5];
    uint32_t h[5];
    uint32_t pad[4];
    uint8_t buf[16];
    size_t leftover;
} poly1305_ctx;

static void poly1305_init(poly1305_ctx *st, const uint8_t key[32]) {
    memset(st, 0, sizeof(*st));
    st->r[0] = (mg_get_u32le(key + 0)) & 0x3ffffffu;
    st->r[1] = (mg_get_u32le(key + 3) >> 2) & 0x3ffff03u;
    st->r[2] = (mg_get_u32le(key + 6) >> 4) & 0x3ffc0ffu;
    st->r[3] = (mg_get_u32le(key + 9) >> 6) & 0x3f03fffu;
    st->r[4] = (mg_get_u32le(key + 12) >> 8) & 0x00fffffu;
    st->pad[0] = mg_get_u32le(key + 16);
    st->pad[1] = mg_get_u32le(key + 20);
    st->pad[2] = mg_get_u32le(key + 24);
    st->pad[3] = mg_get_u32le(key + 28);
}

static void poly1305_blocks(poly1305_ctx *st, const uint8_t *m, size_t bytes, uint32_t hibit) {
    uint32_t r0 = st->r[0], r1 = st->r[1], r2 = st->r[2], r3 = st->r[3], r4 = st->r[4];
    uint32_t s1 = r1 * 5u, s2 = r2 * 5u, s3 = r3 * 5u, s4 = r4 * 5u;
    uint32_t h0 = st->h[0], h1 = st->h[1], h2 = st->h[2], h3 = st->h[3], h4 = st->h[4];

    while (bytes >= 16u) {
        uint64_t d0, d1, d2, d3, d4;
        uint32_t c;
        h0 += (mg_get_u32le(m + 0)) & 0x3ffffffu;
        h1 += (mg_get_u32le(m + 3) >> 2) & 0x3ffffffu;
        h2 += (mg_get_u32le(m + 6) >> 4) & 0x3ffffffu;
        h3 += (mg_get_u32le(m + 9) >> 6) & 0x3ffffffu;
        h4 += (mg_get_u32le(m + 12) >> 8) | hibit;

        d0 = (uint64_t)h0 * r0 + (uint64_t)h1 * s4 + (uint64_t)h2 * s3 + (uint64_t)h3 * s2 + (uint64_t)h4 * s1;
        d1 = (uint64_t)h0 * r1 + (uint64_t)h1 * r0 + (uint64_t)h2 * s4 + (uint64_t)h3 * s3 + (uint64_t)h4 * s2;
        d2 = (uint64_t)h0 * r2 + (uint64_t)h1 * r1 + (uint64_t)h2 * r0 + (uint64_t)h3 * s4 + (uint64_t)h4 * s3;
        d3 = (uint64_t)h0 * r3 + (uint64_t)h1 * r2 + (uint64_t)h2 * r1 + (uint64_t)h3 * r0 + (uint64_t)h4 * s4;
        d4 = (uint64_t)h0 * r4 + (uint64_t)h1 * r3 + (uint64_t)h2 * r2 + (uint64_t)h3 * r1 + (uint64_t)h4 * r0;

        c = (uint32_t)(d0 >> 26); h0 = (uint32_t)d0 & 0x3ffffffu;
        d1 += c; c = (uint32_t)(d1 >> 26); h1 = (uint32_t)d1 & 0x3ffffffu;
        d2 += c; c = (uint32_t)(d2 >> 26); h2 = (uint32_t)d2 & 0x3ffffffu;
        d3 += c; c = (uint32_t)(d3 >> 26); h3 = (uint32_t)d3 & 0x3ffffffu;
        d4 += c; c = (uint32_t)(d4 >> 26); h4 = (uint32_t)d4 & 0x3ffffffu;
        h0 += c * 5u; c = h0 >> 26; h0 &= 0x3ffffffu;
        h1 += c;

        m += 16u;
        bytes -= 16u;
    }

    st->h[0] = h0; st->h[1] = h1; st->h[2] = h2; st->h[3] = h3; st->h[4] = h4;
}

static void poly1305_update(poly1305_ctx *st, const uint8_t *m, size_t bytes) {
    if (st->leftover) {
        size_t want = 16u - st->leftover;
        if (want > bytes) want = bytes;
        memcpy(st->buf + st->leftover, m, want);
        bytes -= want;
        m += want;
        st->leftover += want;
        if (st->leftover < 16u) return;
        poly1305_blocks(st, st->buf, 16u, (1u << 24));
        st->leftover = 0;
    }
    if (bytes >= 16u) {
        size_t want = bytes & ~(size_t)15u;
        poly1305_blocks(st, m, want, (1u << 24));
        m += want;
        bytes -= want;
    }
    if (bytes) {
        memcpy(st->buf + st->leftover, m, bytes);
        st->leftover += bytes;
    }
}

static void poly1305_finish(poly1305_ctx *st, uint8_t mac[16]) {
    uint32_t h0, h1, h2, h3, h4, c;
    uint32_t g0, g1, g2, g3, g4, mask;
    uint64_t f;

    if (st->leftover) {
        size_t i = st->leftover;
        st->buf[i++] = 1;
        while (i < 16u) st->buf[i++] = 0;
        poly1305_blocks(st, st->buf, 16u, 0);
    }

    h0 = st->h[0]; h1 = st->h[1]; h2 = st->h[2]; h3 = st->h[3]; h4 = st->h[4];
    c = h1 >> 26; h1 &= 0x3ffffffu; h2 += c;
    c = h2 >> 26; h2 &= 0x3ffffffu; h3 += c;
    c = h3 >> 26; h3 &= 0x3ffffffu; h4 += c;
    c = h4 >> 26; h4 &= 0x3ffffffu; h0 += c * 5u;
    c = h0 >> 26; h0 &= 0x3ffffffu; h1 += c;

    g0 = h0 + 5u; c = g0 >> 26; g0 &= 0x3ffffffu;
    g1 = h1 + c;  c = g1 >> 26; g1 &= 0x3ffffffu;
    g2 = h2 + c;  c = g2 >> 26; g2 &= 0x3ffffffu;
    g3 = h3 + c;  c = g3 >> 26; g3 &= 0x3ffffffu;
    g4 = h4 + c - (1u << 26);

    mask = (g4 >> 31) - 1u;
    g0 &= mask; g1 &= mask; g2 &= mask; g3 &= mask; g4 &= mask;
    mask = ~mask;
    h0 = (h0 & mask) | g0; h1 = (h1 & mask) | g1;
    h2 = (h2 & mask) | g2; h3 = (h3 & mask) | g3;
    h4 = (h4 & mask) | g4;

    h0 = (h0 | (h1 << 26)) & 0xffffffffu;
    h1 = ((h1 >> 6) | (h2 << 20)) & 0xffffffffu;
    h2 = ((h2 >> 12) | (h3 << 14)) & 0xffffffffu;
    h3 = ((h3 >> 18) | (h4 << 8)) & 0xffffffffu;

    f = (uint64_t)h0 + st->pad[0]; h0 = (uint32_t)f;
    f = (uint64_t)h1 + st->pad[1] + (f >> 32); h1 = (uint32_t)f;
    f = (uint64_t)h2 + st->pad[2] + (f >> 32); h2 = (uint32_t)f;
    f = (uint64_t)h3 + st->pad[3] + (f >> 32); h3 = (uint32_t)f;

    mg_put_u32le(mac + 0, h0);
    mg_put_u32le(mac + 4, h1);
    mg_put_u32le(mac + 8, h2);
    mg_put_u32le(mac + 12, h3);
    mg_secure_zero(st, sizeof(*st));
}

static void poly1305_aead_mac(const uint8_t poly_key[32], const uint8_t *ad, size_t ad_len,
                              const uint8_t *ct, size_t ct_len, uint8_t tag[16]) {
    static const uint8_t zeros[16] = {0};
    uint8_t lens[16];
    poly1305_ctx p;
    poly1305_init(&p, poly_key);
    if (ad_len > 0) {
        poly1305_update(&p, ad, ad_len);
        if (ad_len % 16u) poly1305_update(&p, zeros, 16u - (ad_len % 16u));
    }
    if (ct_len > 0) {
        poly1305_update(&p, ct, ct_len);
        if (ct_len % 16u) poly1305_update(&p, zeros, 16u - (ct_len % 16u));
    }
    mg_put_u64le(lens, (uint64_t)ad_len);
    mg_put_u64le(lens + 8, (uint64_t)ct_len);
    poly1305_update(&p, lens, 16u);
    poly1305_finish(&p, tag);
}

mg_status mg_chacha20poly1305_seal(const uint8_t key[MG_CHACHA_KEY_LEN], const uint8_t nonce[MG_CHACHA_NONCE_LEN],
                                   const uint8_t *ad, size_t ad_len, const uint8_t *in, size_t len,
                                   uint8_t *out, uint8_t tag[MG_POLY1305_TAG_LEN]) {
    uint8_t otk[64];
    if (!key || !nonce || !tag || (ad_len && !ad) || (len && (!in || !out))) return MG_E_ARG;
    chacha_block(key, 0, nonce, otk);
    if (len > 0) chacha_xor(key, 1, nonce, in, out, len);
    poly1305_aead_mac(otk, ad, ad_len, out, len, tag);
    mg_secure_zero(otk, sizeof(otk));
    return MG_OK;
}

mg_status mg_chacha20poly1305_open(const uint8_t key[MG_CHACHA_KEY_LEN], const uint8_t nonce[MG_CHACHA_NONCE_LEN],
                                   const uint8_t *ad, size_t ad_len, const uint8_t *in, size_t len,
                                   uint8_t *out, const uint8_t tag[MG_POLY1305_TAG_LEN]) {
    uint8_t otk[64], expected[16];
    if (!key || !nonce || !tag || (ad_len && !ad) || (len && (!in || !out))) return MG_E_ARG;
    chacha_block(key, 0, nonce, otk);
    poly1305_aead_mac(otk, ad, ad_len, in, len, expected);
    mg_secure_zero(otk, sizeof(otk));
    if (!mg_ct_equal(expected, tag, 16u)) {
        if (len > 0) mg_secure_zero(out, len);
        mg_secure_zero(expected, sizeof(expected));
        return MG_E_SECURITY;
    }
    if (len > 0) chacha_xor(key, 1, nonce, in, out, len);
    mg_secure_zero(expected, sizeof(expected));
    return MG_OK;
}

/* ---------------- Big Integer (unsigned base-2^32 little-endian limbs) ---------------- */

struct mg_bn {
    uint32_t *limbs;
    size_t len;
    size_t cap;
};

static mg_bn *bn_alloc(size_t cap) {
    mg_bn *b = (mg_bn *)calloc(1, sizeof(*b));
    if (!b) return NULL;
    if (cap > 0) {
        b->limbs = (uint32_t *)calloc(cap, sizeof(uint32_t));
        if (!b->limbs) {
            free(b);
            return NULL;
        }
        b->cap = cap;
    }
    return b;
}

static void bn_trim(mg_bn *b) {
    while (b->len > 0 && b->limbs[b->len - 1u] == 0) b->len--;
}

static mg_bn *bn_clone(const mg_bn *src) {
    mg_bn *b;
    if (!src) return NULL;
    b = bn_alloc(src->len ? src->len : 1u);
    if (!b) return NULL;
    if (src->len > 0) memcpy(b->limbs, src->limbs, src->len * sizeof(uint32_t));
    b->len = src->len;
    return b;
}

void mg_bn_free(mg_bn *bn) {
    if (!bn) return;
    if (bn->limbs) {
        mg_secure_zero(bn->limbs, bn->cap * sizeof(uint32_t));
        free(bn->limbs);
    }
    free(bn);
}

mg_bn *mg_bn_from_bin(const uint8_t *be, size_t len) {
    size_t limbs, i;
    mg_bn *b;
    if (!be && len > 0) return NULL;
    while (len > 0 && *be == 0) { be++; len--; }
    limbs = (len + 3u) / 4u;
    b = bn_alloc(limbs ? limbs : 1u);
    if (!b) return NULL;
    for (i = 0; i < len; ++i) {
        uint8_t byte = be[len - 1u - i];
        b->limbs[i / 4u] |= ((uint32_t)byte) << ((i % 4u) * 8u);
    }
    b->len = limbs;
    bn_trim(b);
    return b;
}

mg_bn *mg_bn_from_u64(uint64_t value) {
    mg_bn *b = bn_alloc(2u);
    if (!b) return NULL;
    b->limbs[0] = (uint32_t)(value & 0xffffffffu);
    b->limbs[1] = (uint32_t)(value >> 32);
    b->len = 2u;
    bn_trim(b);
    return b;
}

size_t mg_bn_bits(const mg_bn *bn) {
    uint32_t top;
    size_t bits;
    if (!bn || bn->len == 0) return 0;
    top = bn->limbs[bn->len - 1u];
    bits = (bn->len - 1u) * 32u;
    while (top) { bits++; top >>= 1; }
    return bits;
}

size_t mg_bn_bytes(const mg_bn *bn) {
    return (mg_bn_bits(bn) + 7u) / 8u;
}

int mg_bn_is_zero(const mg_bn *bn) {
    return !bn || bn->len == 0;
}

int mg_bn_cmp(const mg_bn *a, const mg_bn *b) {
    size_t al = a ? a->len : 0;
    size_t bl = b ? b->len : 0;
    size_t i;
    if (al < bl) return -1;
    if (al > bl) return 1;
    for (i = al; i > 0; --i) {
        uint32_t av = a->limbs[i - 1u];
        uint32_t bv = b->limbs[i - 1u];
        if (av < bv) return -1;
        if (av > bv) return 1;
    }
    return 0;
}

mg_status mg_bn_to_bin_padded(const mg_bn *bn, uint8_t *out, size_t len) {
    size_t need = mg_bn_bytes(bn);
    size_t i;
    if (!bn || !out) return MG_E_ARG;
    if (need > len) return MG_E_LIMIT;
    memset(out, 0, len);
    for (i = 0; i < need; ++i) {
        uint32_t w = bn->limbs[i / 4u];
        out[len - 1u - i] = (uint8_t)((w >> ((i % 4u) * 8u)) & 0xffu);
    }
    return MG_OK;
}

mg_status mg_bn_to_bin(const mg_bn *bn, uint8_t *out, size_t cap, size_t *len) {
    size_t need = mg_bn_bytes(bn);
    if (len) *len = need;
    if (need > cap) return MG_E_LIMIT;
    return mg_bn_to_bin_padded(bn, out, need);
}

mg_bn *mg_bn_add(const mg_bn *a, const mg_bn *b) {
    size_t max_len = (a->len > b->len ? a->len : b->len) + 1u;
    mg_bn *r = bn_alloc(max_len);
    uint64_t carry = 0;
    size_t i;
    if (!r) return NULL;
    for (i = 0; i < max_len - 1u; ++i) {
        uint64_t av = i < a->len ? a->limbs[i] : 0;
        uint64_t bv = i < b->len ? b->limbs[i] : 0;
        uint64_t sum = av + bv + carry;
        r->limbs[i] = (uint32_t)(sum & 0xffffffffu);
        carry = sum >> 32;
    }
    r->limbs[max_len - 1u] = (uint32_t)carry;
    r->len = max_len;
    bn_trim(r);
    return r;
}

mg_bn *mg_bn_sub(const mg_bn *a, const mg_bn *b) {
    mg_bn *r;
    int64_t borrow = 0;
    size_t i;
    if (!a || !b || mg_bn_cmp(a, b) < 0) return NULL;
    r = bn_alloc(a->len ? a->len : 1u);
    if (!r) return NULL;
    for (i = 0; i < a->len; ++i) {
        int64_t av = (int64_t)a->limbs[i];
        int64_t bv = i < b->len ? (int64_t)b->limbs[i] : 0;
        int64_t diff = av - bv - borrow;
        if (diff < 0) {
            diff += ((int64_t)1 << 32);
            borrow = 1;
        } else {
            borrow = 0;
        }
        r->limbs[i] = (uint32_t)diff;
    }
    r->len = a->len;
    bn_trim(r);
    return r;
}

mg_bn *mg_bn_mul(const mg_bn *a, const mg_bn *b) {
    mg_bn *r;
    size_t i, j;
    if (!a || !b) return NULL;
    if (a->len == 0 || b->len == 0) return bn_alloc(1u);
    r = bn_alloc(a->len + b->len);
    if (!r) return NULL;
    for (i = 0; i < a->len; ++i) {
        uint64_t carry = 0;
        for (j = 0; j < b->len; ++j) {
            uint64_t cur = (uint64_t)a->limbs[i] * (uint64_t)b->limbs[j] + r->limbs[i + j] + carry;
            r->limbs[i + j] = (uint32_t)(cur & 0xffffffffu);
            carry = cur >> 32;
        }
        r->limbs[i + b->len] += (uint32_t)carry;
    }
    r->len = a->len + b->len;
    bn_trim(r);
    return r;
}

/* Word-wise Knuth Algorithm D remainder: returns a mod m */
static mg_bn *bn_mod_knuth(const mg_bn *a, const mg_bn *m) {
    if (!a || !m || m->len == 0) return NULL;
    if (mg_bn_cmp(a, m) < 0) return bn_clone(a);

    if (m->len == 1u) {
        uint64_t rem = 0;
        uint32_t d = m->limbs[0];
        size_t i;
        for (i = a->len; i > 0; --i) {
            rem = ((rem << 32) | a->limbs[i - 1u]) % d;
        }
        return mg_bn_from_u64(rem);
    }

    {
        size_t n = m->len;
        size_t mlen = a->len;
        uint32_t shift = 0;
        uint32_t top = m->limbs[n - 1u];
        uint32_t *u = (uint32_t *)calloc(mlen + 1u, sizeof(uint32_t));
        uint32_t *v = (uint32_t *)calloc(n, sizeof(uint32_t));
        mg_bn *rem = NULL;
        size_t i, j;

        if (!u || !v) {
            free(u);
            free(v);
            return NULL;
        }

        while ((top & 0x80000000u) == 0) {
            top <<= 1;
            shift++;
        }

        if (shift > 0) {
            uint32_t carry = 0;
            for (i = 0; i < mlen; ++i) {
                uint32_t w = a->limbs[i];
                u[i] = (w << shift) | carry;
                carry = w >> (32u - shift);
            }
            u[mlen] = carry;
            carry = 0;
            for (i = 0; i < n; ++i) {
                uint32_t w = m->limbs[i];
                v[i] = (w << shift) | carry;
                carry = w >> (32u - shift);
            }
        } else {
            memcpy(u, a->limbs, mlen * sizeof(uint32_t));
            memcpy(v, m->limbs, n * sizeof(uint32_t));
        }

        for (j = mlen - n + 1u; j > 0; --j) {
            size_t jj = j - 1u;
            uint64_t u2 = ((uint64_t)u[jj + n] << 32) | u[jj + n - 1u];
            uint64_t qhat = u2 / v[n - 1u];
            uint64_t rhat = u2 % v[n - 1u];
            int64_t borrow = 0;

            if (qhat >= ((uint64_t)1 << 32)) {
                qhat = ((uint64_t)1 << 32) - 1u;
                rhat = u2 - qhat * v[n - 1u];
            }
            while (rhat < ((uint64_t)1 << 32) && qhat * v[n - 2u] > ((rhat << 32) | u[jj + n - 2u])) {
                qhat--;
                rhat += v[n - 1u];
            }

            for (i = 0; i < n; ++i) {
                uint64_t p = qhat * (uint64_t)v[i];
                int64_t sub = (int64_t)u[jj + i] - (int64_t)(uint32_t)(p & 0xffffffffu) - borrow;
                u[jj + i] = (uint32_t)sub;
                borrow = (int64_t)(p >> 32) - (sub >> 32);
            }
            {
                int64_t sub = (int64_t)u[jj + n] - borrow;
                u[jj + n] = (uint32_t)sub;
                if (sub < 0) {
                    uint64_t carry = 0;
                    for (i = 0; i < n; ++i) {
                        uint64_t sum = (uint64_t)u[jj + i] + (uint64_t)v[i] + carry;
                        u[jj + i] = (uint32_t)sum;
                        carry = sum >> 32;
                    }
                    u[jj + n] += (uint32_t)carry;
                }
            }
        }

        rem = bn_alloc(n);
        if (rem) {
            if (shift > 0) {
                uint32_t carry = 0;
                for (i = n; i > 0; --i) {
                    uint32_t w = u[i - 1u];
                    rem->limbs[i - 1u] = (w >> shift) | carry;
                    carry = w << (32u - shift);
                }
            } else {
                memcpy(rem->limbs, u, n * sizeof(uint32_t));
            }
            rem->len = n;
            bn_trim(rem);
        }

        mg_secure_zero(u, (mlen + 1u) * sizeof(uint32_t));
        mg_secure_zero(v, n * sizeof(uint32_t));
        free(u);
        free(v);
        return rem;
    }
}

mg_bn *mg_bn_mod(const mg_bn *a, const mg_bn *m) {
    return bn_mod_knuth(a, m);
}

mg_bn *mg_bn_mod_add(const mg_bn *a, const mg_bn *b, const mg_bn *m) {
    mg_bn *s = mg_bn_add(a, b);
    mg_bn *r;
    if (!s) return NULL;
    r = mg_bn_mod(s, m);
    mg_bn_free(s);
    return r;
}

mg_bn *mg_bn_mod_sub(const mg_bn *a, const mg_bn *b, const mg_bn *m) {
    mg_bn *am = mg_bn_mod(a, m);
    mg_bn *bm = mg_bn_mod(b, m);
    mg_bn *r = NULL;
    if (am && bm) {
        if (mg_bn_cmp(am, bm) >= 0) {
            r = mg_bn_sub(am, bm);
        } else {
            mg_bn *tmp = mg_bn_add(am, m);
            if (tmp) {
                r = mg_bn_sub(tmp, bm);
                mg_bn_free(tmp);
            }
        }
    }
    mg_bn_free(am);
    mg_bn_free(bm);
    return r;
}

mg_bn *mg_bn_mod_mul(const mg_bn *a, const mg_bn *b, const mg_bn *m) {
    mg_bn *p = mg_bn_mul(a, b);
    mg_bn *r;
    if (!p) return NULL;
    r = mg_bn_mod(p, m);
    mg_bn_free(p);
    return r;
}

mg_bn *mg_bn_mod_exp(const mg_bn *base, const mg_bn *exp, const mg_bn *m) {
    mg_bn *res, *cur;
    size_t bits, i;
    if (!base || !exp || !m || m->len == 0) return NULL;
    res = mg_bn_from_u64(1u);
    cur = mg_bn_mod(base, m);
    if (!res || !cur) {
        mg_bn_free(res);
        mg_bn_free(cur);
        return NULL;
    }
    bits = mg_bn_bits(exp);
    for (i = 0; i < bits; ++i) {
        if ((exp->limbs[i / 32u] >> (i % 32u)) & 1u) {
            mg_bn *next = mg_bn_mod_mul(res, cur, m);
            mg_bn_free(res);
            res = next;
            if (!res) break;
        }
        if (i + 1u < bits) {
            mg_bn *sq = mg_bn_mod_mul(cur, cur, m);
            mg_bn_free(cur);
            cur = sq;
            if (!cur) {
                mg_bn_free(res);
                res = NULL;
                break;
            }
        }
    }
    mg_bn_free(cur);
    return res;
}

mg_status mg_rsa_public_raw(const uint8_t *n, size_t n_len, uint32_t e,
                            const uint8_t *in, size_t in_len, uint8_t *out) {
    mg_bn *bn_n = NULL, *bn_e = NULL, *bn_in = NULL, *bn_out = NULL;
    mg_status s = MG_E_CRYPTO;
    if (!n || n_len == 0 || e == 0 || !in || in_len != n_len || !out) return MG_E_ARG;
    bn_n = mg_bn_from_bin(n, n_len);
    bn_e = mg_bn_from_u64(e);
    bn_in = mg_bn_from_bin(in, in_len);
    if (!bn_n || !bn_e || !bn_in) { s = MG_E_NOMEM; goto done; }
    if (mg_bn_cmp(bn_in, bn_n) >= 0) { s = MG_E_ARG; goto done; }
    bn_out = mg_bn_mod_exp(bn_in, bn_e, bn_n);
    if (!bn_out) goto done;
    s = mg_bn_to_bin_padded(bn_out, out, n_len);
done:
    mg_bn_free(bn_n);
    mg_bn_free(bn_e);
    mg_bn_free(bn_in);
    mg_bn_free(bn_out);
    return s;
}
