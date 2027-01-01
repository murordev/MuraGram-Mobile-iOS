#include "mg_mt_msg.h"
#include "mg_crypto.h"
#include "mg_endian.h"
#include "mg_random.h"

#include <string.h>
#include <sys/time.h>

uint64_t mg_mt_auth_key_id(const uint8_t auth_key[MG_MT_AUTH_KEY_LEN]) {
    uint8_t digest[MG_SHA1_LEN];
    if (!auth_key) return 0;
    if (mg_sha1_one(auth_key, MG_MT_AUTH_KEY_LEN, digest) != MG_OK) return 0;
    return mg_get_u64le(digest + 12);
}

int64_t mg_mt_make_msg_id(int64_t time_offset_sec, uint32_t *counter, int is_client) {
    struct timeval tv;
    uint64_t sec, frac, id;
    gettimeofday(&tv, NULL);
    sec = (uint64_t)((int64_t)tv.tv_sec + time_offset_sec);
    frac = ((uint64_t)tv.tv_usec << 32) / 1000000ull;
    id = (sec << 32) | (frac & ~3ull);
    if (counter) {
        uint32_t c = (*counter)++;
        id = (id & ~0xffffull) | ((uint64_t)(c & 0x3fffu) << 2);
    }
    if (is_client) id &= ~3ull;
    return (int64_t)id;
}

static mg_status derive_mtproto2_kdf(const uint8_t auth_key[MG_MT_AUTH_KEY_LEN],
                                      const uint8_t msg_key[16],
                                      int from_client,
                                      uint8_t aes_key[32],
                                      uint8_t aes_iv[32]) {
    size_t x = from_client ? 0u : 8u;
    uint8_t sha_a[MG_SHA256_LEN], sha_b[MG_SHA256_LEN];
    mg_slice parts_a[2], parts_b[2];
    mg_status s;

    parts_a[0].data = msg_key;
    parts_a[0].len = 16u;
    parts_a[1].data = auth_key + x;
    parts_a[1].len = 36u;
    s = mg_sha256(parts_a, 2u, sha_a);
    if (s != MG_OK) return s;

    parts_b[0].data = auth_key + 40u + x;
    parts_b[0].len = 36u;
    parts_b[1].data = msg_key;
    parts_b[1].len = 16u;
    s = mg_sha256(parts_b, 2u, sha_b);
    if (s != MG_OK) return s;

    memcpy(aes_key,      sha_a,       8u);
    memcpy(aes_key + 8,  sha_b + 8,  16u);
    memcpy(aes_key + 24, sha_a + 24,  8u);

    memcpy(aes_iv,       sha_b,       8u);
    memcpy(aes_iv + 8,   sha_a + 8,  16u);
    memcpy(aes_iv + 24,  sha_b + 24,  8u);

    mg_secure_zero(sha_a, sizeof(sha_a));
    mg_secure_zero(sha_b, sizeof(sha_b));
    return MG_OK;
}

mg_status mg_mt_encrypt_packet(const uint8_t auth_key[MG_MT_AUTH_KEY_LEN],
                               const mg_mt_envelope *env,
                               mg_writer *out) {
    mg_writer plain;
    uint8_t pad[32];
    uint8_t msg_key_large[MG_SHA256_LEN];
    uint8_t msg_key[16];
    uint8_t aes_key[32], aes_iv[32];
    mg_slice mk_parts[2];
    size_t raw_len, pad_len;
    uint64_t key_id;
    mg_status s;

    if (!auth_key || !env || !out || (!env->body && env->body_len)) return MG_E_ARG;
    raw_len = 32u + env->body_len;
    pad_len = (16u - (raw_len % 16u)) % 16u;
    if (pad_len < 12u) pad_len += 16u;

    mg_writer_init(&plain, raw_len + pad_len, 8u * 1024u * 1024u);
    s = mg_write_u64le(&plain, env->salt);
    if (s == MG_OK) s = mg_write_u64le(&plain, env->session_id);
    if (s == MG_OK) s = mg_write_i64le(&plain, env->message_id);
    if (s == MG_OK) s = mg_write_i32le(&plain, env->seq_no);
    if (s == MG_OK) s = mg_write_u32le(&plain, (uint32_t)env->body_len);
    if (s == MG_OK && env->body_len > 0) s = mg_write_bytes(&plain, env->body, env->body_len);
    if (s == MG_OK) s = mg_random_bytes(pad, pad_len);
    if (s == MG_OK) s = mg_write_bytes(&plain, pad, pad_len);
    if (s != MG_OK) {
        mg_writer_free(&plain);
        return s;
    }

    mk_parts[0].data = auth_key + 88u;
    mk_parts[0].len = 32u;
    mk_parts[1].data = plain.data;
    mk_parts[1].len = plain.len;
    s = mg_sha256(mk_parts, 2u, msg_key_large);
    if (s != MG_OK) {
        mg_writer_free(&plain);
        return s;
    }
    memcpy(msg_key, msg_key_large + 8u, 16u);

    s = derive_mtproto2_kdf(auth_key, msg_key, 1, aes_key, aes_iv);
    if (s == MG_OK) {
        size_t start;
        key_id = mg_mt_auth_key_id(auth_key);
        s = mg_write_u64le(out, key_id);
        if (s == MG_OK) s = mg_write_bytes(out, msg_key, 16u);
        if (s == MG_OK) {
            start = out->len;
            s = mg_writer_reserve(out, plain.len);
            if (s == MG_OK) {
                s = mg_aes_ige(aes_key, aes_iv, 1, plain.data, out->data + start, plain.len);
                if (s == MG_OK) out->len += plain.len;
            }
        }
    }

    mg_secure_zero(aes_key, sizeof(aes_key));
    mg_secure_zero(aes_iv, sizeof(aes_iv));
    mg_secure_zero(msg_key_large, sizeof(msg_key_large));
    mg_writer_free(&plain);
    return s;
}

mg_status mg_mt_decrypt_packet(const uint8_t auth_key[MG_MT_AUTH_KEY_LEN],
                               const uint8_t *packet, size_t packet_len,
                               mg_writer *plain_storage,
                               mg_mt_envelope *out_env) {
    uint64_t expected_id, got_id;
    const uint8_t *msg_key;
    const uint8_t *enc;
    size_t enc_len;
    uint8_t aes_key[32], aes_iv[32];
    uint8_t msg_key_large[MG_SHA256_LEN];
    mg_slice mk_parts[2];
    uint32_t body_len = 0;
    mg_status s;

    if (!auth_key || !packet || !plain_storage || !out_env) return MG_E_ARG;
    if (packet_len < 24u + 32u) return MG_E_TRUNCATED;
    enc_len = packet_len - 24u;
    if ((enc_len % 16u) != 0) return MG_E_FORMAT;

    expected_id = mg_mt_auth_key_id(auth_key);
    got_id = mg_get_u64le(packet);
    if (got_id != expected_id) return MG_E_SECURITY;

    msg_key = packet + 8u;
    enc = packet + 24u;

    s = derive_mtproto2_kdf(auth_key, msg_key, 0, aes_key, aes_iv);
    if (s != MG_OK) return s;

    mg_writer_reset(plain_storage);
    s = mg_writer_reserve(plain_storage, enc_len);
    if (s == MG_OK) {
        s = mg_aes_ige(aes_key, aes_iv, 0, enc, plain_storage->data, enc_len);
        if (s == MG_OK) plain_storage->len = enc_len;
    }
    mg_secure_zero(aes_key, sizeof(aes_key));
    mg_secure_zero(aes_iv, sizeof(aes_iv));
    if (s != MG_OK) return s;

    /* Verify msg_key with x=8 (server -> client) */
    mk_parts[0].data = auth_key + 88u + 8u;
    mk_parts[0].len = 32u;
    mk_parts[1].data = plain_storage->data;
    mk_parts[1].len = enc_len;
    s = mg_sha256(mk_parts, 2u, msg_key_large);
    if (s != MG_OK) return s;
    if (!mg_ct_equal(msg_key, msg_key_large + 8u, 16u)) {
        mg_secure_zero(msg_key_large, sizeof(msg_key_large));
        return MG_E_SECURITY;
    }
    mg_secure_zero(msg_key_large, sizeof(msg_key_large));

    body_len = mg_get_u32le(plain_storage->data + 28u);
    if ((size_t)body_len > enc_len - 32u) return MG_E_FORMAT;
    {
        size_t pad_len = enc_len - 32u - (size_t)body_len;
        if (pad_len < 12u || pad_len > 1024u) return MG_E_SECURITY;
    }

    out_env->salt = mg_get_u64le(plain_storage->data + 0u);
    out_env->session_id = mg_get_u64le(plain_storage->data + 8u);
    out_env->message_id = mg_get_i64le(plain_storage->data + 16u);
    out_env->seq_no = mg_get_i32le(plain_storage->data + 24u);
    out_env->body = plain_storage->data + 32u;
    out_env->body_len = body_len;
    return MG_OK;
}
