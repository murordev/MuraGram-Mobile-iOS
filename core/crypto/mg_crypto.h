#ifndef MG_CRYPTO_H
#define MG_CRYPTO_H

#include <stddef.h>
#include <stdint.h>

#include "mg_bytes.h"
#include "mg_status.h"

#define MG_SHA1_LEN 20
#define MG_SHA256_LEN 32
#define MG_SHA512_LEN 64
#define MG_MD5_LEN 16

#define MG_CHACHA_KEY_LEN 32
#define MG_CHACHA_NONCE_LEN 12
#define MG_POLY1305_TAG_LEN 16

mg_status mg_sha1(const mg_slice *parts, size_t count, uint8_t out[MG_SHA1_LEN]);
mg_status mg_sha256(const mg_slice *parts, size_t count, uint8_t out[MG_SHA256_LEN]);
mg_status mg_sha512(const mg_slice *parts, size_t count, uint8_t out[MG_SHA512_LEN]);
mg_status mg_md5(const mg_slice *parts, size_t count, uint8_t out[MG_MD5_LEN]);

mg_status mg_sha1_one(const void *data, size_t len, uint8_t out[MG_SHA1_LEN]);
mg_status mg_sha256_one(const void *data, size_t len, uint8_t out[MG_SHA256_LEN]);
mg_status mg_sha512_one(const void *data, size_t len, uint8_t out[MG_SHA512_LEN]);

mg_status mg_hmac_sha256(const uint8_t *key, size_t key_len, const uint8_t *data, size_t data_len, uint8_t out[MG_SHA256_LEN]);
mg_status mg_pbkdf2_sha512(const uint8_t *password, size_t password_len,
                           const uint8_t *salt, size_t salt_len,
                           uint32_t iterations, uint8_t *out, size_t out_len);

/* AES-256-IGE (Telegram MTProto 2.0 packet cipher). len must be a multiple of 16. */
mg_status mg_aes_ige(const uint8_t key[32], const uint8_t iv[32], int encrypt,
                     const uint8_t *in, uint8_t *out, size_t len);

/* AES-128/256-CTR (MTProto transport obfuscation). key_len must be 16 or 32. */
typedef struct mg_aes_ctr mg_aes_ctr;
mg_aes_ctr *mg_aes_ctr_new(const uint8_t *key, size_t key_len, const uint8_t iv[16]);
mg_status mg_aes_ctr_apply(mg_aes_ctr *ctr, const uint8_t *in, uint8_t *out, size_t len);
void mg_aes_ctr_free(mg_aes_ctr *ctr);

/* ChaCha20-Poly1305 AEAD (RFC 8439) for local session sealing */
mg_status mg_chacha20poly1305_seal(const uint8_t key[MG_CHACHA_KEY_LEN], const uint8_t nonce[MG_CHACHA_NONCE_LEN],
                                   const uint8_t *ad, size_t ad_len, const uint8_t *in, size_t len,
                                   uint8_t *out, uint8_t tag[MG_POLY1305_TAG_LEN]);
mg_status mg_chacha20poly1305_open(const uint8_t key[MG_CHACHA_KEY_LEN], const uint8_t nonce[MG_CHACHA_NONCE_LEN],
                                   const uint8_t *ad, size_t ad_len, const uint8_t *in, size_t len,
                                   uint8_t *out, const uint8_t tag[MG_POLY1305_TAG_LEN]);

/* Big-integer arithmetic for MTProto DH (2048-bit), RSA (2048-bit), and 2FA SRP */
typedef struct mg_bn mg_bn;

mg_bn *mg_bn_from_bin(const uint8_t *be, size_t len);
mg_bn *mg_bn_from_u64(uint64_t value);
void mg_bn_free(mg_bn *bn);
size_t mg_bn_bits(const mg_bn *bn);
size_t mg_bn_bytes(const mg_bn *bn);
int mg_bn_cmp(const mg_bn *a, const mg_bn *b);
int mg_bn_is_zero(const mg_bn *bn);
mg_status mg_bn_to_bin_padded(const mg_bn *bn, uint8_t *out, size_t len);
mg_status mg_bn_to_bin(const mg_bn *bn, uint8_t *out, size_t cap, size_t *len);
mg_bn *mg_bn_add(const mg_bn *a, const mg_bn *b);
mg_bn *mg_bn_sub(const mg_bn *a, const mg_bn *b);
mg_bn *mg_bn_mul(const mg_bn *a, const mg_bn *b);
mg_bn *mg_bn_mod(const mg_bn *a, const mg_bn *m);
mg_bn *mg_bn_mod_add(const mg_bn *a, const mg_bn *b, const mg_bn *m);
mg_bn *mg_bn_mod_sub(const mg_bn *a, const mg_bn *b, const mg_bn *m);
mg_bn *mg_bn_mod_mul(const mg_bn *a, const mg_bn *b, const mg_bn *m);
mg_bn *mg_bn_mod_exp(const mg_bn *base, const mg_bn *exp, const mg_bn *m);

/* Raw textbook RSA public operation: out = in^e mod n (both n_len bytes big-endian) */
mg_status mg_rsa_public_raw(const uint8_t *n, size_t n_len, uint32_t e,
                            const uint8_t *in, size_t in_len, uint8_t *out);

#endif
