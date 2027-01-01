#include "mg_mt_handshake.h"
#include "mg_arena.h"
#include "mg_bytes.h"
#include "mg_crypto.h"
#include "mg_endian.h"
#include "mg_random.h"
#include "mg_tl.h"
#include "mg_tl_ids.h"

#include <stdlib.h>
#include <string.h>
#include <sys/time.h>

/* ---------------- 64-bit PQ Factorization (Brent's Pollard-rho) ---------------- */

static uint64_t mulmod64(uint64_t a, uint64_t b, uint64_t m) {
    uint64_t res = 0;
    a %= m;
    while (b > 0) {
        if (b & 1ull) {
            uint64_t diff = m - res;
            res = (a >= diff) ? (a - diff) : (res + a);
        }
        b >>= 1;
        if (b) {
            uint64_t diff = m - a;
            a = (a >= diff) ? (a - diff) : (a + a);
        }
    }
    return res;
}

static uint64_t gcd64(uint64_t a, uint64_t b) {
    while (b) {
        uint64_t t = a % b;
        a = b;
        b = t;
    }
    return a;
}

mg_status mg_mt_factor_pq(uint64_t pq, uint64_t *p_out, uint64_t *q_out) {
    uint64_t c;
    if (!p_out || !q_out || pq < 4ull) return MG_E_ARG;
    if ((pq & 1ull) == 0) {
        *p_out = 2ull;
        *q_out = pq >> 1;
        if (*p_out > *q_out) { uint64_t t = *p_out; *p_out = *q_out; *q_out = t; }
        return MG_OK;
    }
    for (c = 1ull; c < 64ull; ++c) {
        uint64_t y = 2ull + c, r = 1ull, q = 1ull, g = 1ull;
        uint64_t x = 0, ys = 0, m = 128ull;
        while (g == 1ull) {
            uint64_t k = 0;
            x = y;
            for (k = 0; k < r; ++k) y = (mulmod64(y, y, pq) + c) % pq;
            k = 0;
            while (k < r && g == 1ull) {
                uint64_t i, lim = (r - k < m) ? (r - k) : m;
                ys = y;
                for (i = 0; i < lim; ++i) {
                    uint64_t diff;
                    y = (mulmod64(y, y, pq) + c) % pq;
                    diff = (x > y) ? (x - y) : (y - x);
                    q = mulmod64(q, diff, pq);
                }
                g = gcd64(q, pq);
                k += m;
            }
            r <<= 1;
        }
        if (g == pq) {
            do {
                uint64_t diff;
                ys = (mulmod64(ys, ys, pq) + c) % pq;
                diff = (x > ys) ? (x - ys) : (ys - x);
                g = gcd64(diff, pq);
            } while (g == 1ull);
        }
        if (g > 1ull && g < pq) {
            uint64_t other = pq / g;
            if (g <= other) { *p_out = g; *q_out = other; }
            else { *p_out = other; *q_out = g; }
            return MG_OK;
        }
    }
    return MG_E_CRYPTO;
}

/* ---------------- Unencrypted MTProto Packet Helpers ---------------- */

static mg_status send_unencrypted(mg_mt_transport *t, int64_t msg_id, const uint8_t *body, size_t len) {
    mg_writer w;
    mg_status s;
    mg_writer_init(&w, len + 20u, 64u * 1024u);
    s = mg_write_u64le(&w, 0ull);
    if (s == MG_OK) s = mg_write_i64le(&w, msg_id);
    if (s == MG_OK) s = mg_write_u32le(&w, (uint32_t)len);
    if (s == MG_OK) s = mg_write_bytes(&w, body, len);
    if (s == MG_OK) s = mg_mt_transport_send(t, w.data, w.len);
    mg_writer_free(&w);
    return s;
}

static mg_status recv_unencrypted(mg_mt_transport *t, mg_writer *pkt, int64_t *out_msg_id,
                                  const uint8_t **out_body, size_t *out_len) {
    uint64_t auth_id;
    uint32_t blen;
    mg_status s = mg_mt_transport_recv(t, pkt, 15000);
    if (s != MG_OK) return s;
    if (pkt->len < 20u) return MG_E_TRUNCATED;
    auth_id = mg_get_u64le(pkt->data);
    if (auth_id != 0ull) return MG_E_SECURITY;
    if (out_msg_id) *out_msg_id = mg_get_i64le(pkt->data + 8u);
    blen = mg_get_u32le(pkt->data + 16u);
    if ((size_t)blen > pkt->len - 20u) return MG_E_FORMAT;
    *out_body = pkt->data + 20u;
    *out_len = blen;
    return MG_OK;
}

static size_t put_u64_be_trimmed(uint8_t out[8], uint64_t v) {
    uint8_t tmp[8];
    size_t i = 0;
    mg_put_u64be(tmp, v);
    while (i < 7u && tmp[i] == 0) i++;
    memcpy(out, tmp + i, 8u - i);
    return 8u - i;
}

static uint64_t read_be_u64(const uint8_t *data, size_t len) {
    uint64_t v = 0;
    size_t i;
    for (i = 0; i < len && i < 8u; ++i) v = (v << 8) | data[i];
    return v;
}

/* MTProto 2.0 RSA_PAD (aes-256-ige + sha256) */
static mg_status rsa_pad_encrypt(const mg_mt_rsa_key *key, const uint8_t *data, size_t data_len, uint8_t out[256]) {
    uint8_t data_with_pad[192];
    uint8_t data_pad_reversed[192];
    uint8_t temp_key[32], temp_key_xor[32];
    uint8_t sha[MG_SHA256_LEN];
    uint8_t aes_encrypted[192];
    uint8_t aes_iv[32];
    uint8_t aes_key_hash[MG_SHA256_LEN];
    uint8_t final_block[256];
    mg_slice parts[2];
    size_t i;
    mg_status s;

    if (!key || !data || data_len == 0 || data_len > 144u) return MG_E_ARG;

    for (;;) {
        memcpy(data_with_pad, data, data_len);
        s = mg_random_bytes(data_with_pad + data_len, sizeof(data_with_pad) - data_len);
        if (s != MG_OK) return s;

        for (i = 0; i < sizeof(data_with_pad); ++i) {
            data_pad_reversed[i] = data_with_pad[sizeof(data_with_pad) - 1u - i];
        }

        s = mg_random_bytes(temp_key, sizeof(temp_key));
        if (s != MG_OK) return s;

        parts[0].data = temp_key;
        parts[0].len = sizeof(temp_key);
        parts[1].data = data_with_pad;
        parts[1].len = sizeof(data_with_pad);
        s = mg_sha256(parts, 2u, sha);
        if (s != MG_OK) return s;

        memcpy(data_with_pad + 144u, data_with_pad + 144u, 48u); /* keep random pad */
        /* Put reversed? No: data_with_hash = data_pad_reversed[0..192] || sha[0..32] -> Wait: MTProto spec: */
        /* data_with_pad = data + random(192 - len); data_pad_reversed = reverse(data_with_pad);
           temp_key = random(32); data_with_hash = data_pad_reversed || sha256(temp_key || data_with_pad);
           aes_encrypted = AES256-IGE(data_with_hash, key=temp_key, iv=0);
           Wait: 192 + 32 = 224 bytes! And temp_key_xor = temp_key XOR sha256(aes_encrypted);
           key_aes_encrypted = temp_key_xor (32 bytes) || aes_encrypted (224 bytes) = 256 bytes! */
        {
            uint8_t data_with_hash[224];
            uint8_t enc_224[224];
            memcpy(data_with_hash, data_pad_reversed, 192u);
            memcpy(data_with_hash + 192u, sha, 32u);
            memset(aes_iv, 0, sizeof(aes_iv));
            s = mg_aes_ige(temp_key, aes_iv, 1, data_with_hash, enc_224, sizeof(data_with_hash));
            if (s != MG_OK) return s;
            s = mg_sha256_one(enc_224, sizeof(enc_224), aes_key_hash);
            if (s != MG_OK) return s;
            for (i = 0; i < 32u; ++i) temp_key_xor[i] = temp_key[i] ^ aes_key_hash[i];
            memcpy(final_block, temp_key_xor, 32u);
            memcpy(final_block + 32u, enc_224, 224u);
            mg_secure_zero(data_with_hash, sizeof(data_with_hash));
            mg_secure_zero(enc_224, sizeof(enc_224));
        }

        if (memcmp(final_block, key->n, 256u) < 0) break;
    }

    (void)aes_encrypted;
    s = mg_rsa_public_raw(key->n, key->n_len, key->e, final_block, 256u, out);
    mg_secure_zero(data_with_pad, sizeof(data_with_pad));
    mg_secure_zero(data_pad_reversed, sizeof(data_pad_reversed));
    mg_secure_zero(temp_key, sizeof(temp_key));
    mg_secure_zero(temp_key_xor, sizeof(temp_key_xor));
    mg_secure_zero(final_block, sizeof(final_block));
    return s;
}

mg_status mg_mt_perform_handshake(mg_mt_transport *transport,
                                  int16_t dc_id,
                                  int is_test,
                                  mg_mt_handshake_result *out) {
    mg_arena arena;
    mg_writer pkt;
    mg_writer req_buf;
    uint8_t nonce[16], server_nonce[16], new_nonce[32];
    const uint8_t *body = NULL;
    size_t body_len = 0;
    int64_t server_msg_id = 0;
    uint32_t counter = 1;
    const mg_mt_rsa_key *keys, *chosen_key = NULL;
    size_t key_count = 0, i;
    uint64_t pq = 0, p = 0, q = 0;
    uint8_t p_be[8], q_be[8];
    size_t p_len, q_len;
    mg_tl_value *res_pq = NULL, *srv_dh = NULL, *dh_inner = NULL, *dh_ans = NULL;
    uint8_t tmp_aes_key[32], tmp_aes_iv[32];
    mg_status s;

    if (!transport || !out) return MG_E_ARG;
    memset(out, 0, sizeof(*out));

    mg_arena_init(&arena, 8192u, 2u * 1024u * 1024u);
    mg_writer_init(&pkt, 4096u, 1024u * 1024u);
    mg_writer_init(&req_buf, 1024u, 64u * 1024u);

    s = mg_random_bytes(nonce, sizeof(nonce));
    if (s != MG_OK) goto done;

    /* 1. req_pq_multi */
    {
        mg_tl_value *req = mg_tl_new_obj(&arena, "req_pq_multi");
        if (!req) { s = MG_E_NOMEM; goto done; }
        mg_tl_set_bytes(&arena, req, "nonce", nonce, sizeof(nonce));
        mg_writer_reset(&req_buf);
        s = mg_tl_encode(req, &req_buf, NULL);
        if (s != MG_OK) goto done;
        s = send_unencrypted(transport, mg_mt_make_msg_id(0, &counter, 1), req_buf.data, req_buf.len);
        if (s != MG_OK) goto done;
    }

    s = recv_unencrypted(transport, &pkt, NULL, &body, &body_len);
    if (s != MG_OK) goto done;
    s = mg_tl_decode_all(&arena, NULL, MG_TL_REF_ANY, body, body_len, &res_pq);
    if (s != MG_OK || !mg_tl_is(res_pq, MG_TL_ID_resPQ)) { s = MG_E_FORMAT; goto done; }

    {
        const uint8_t *got_nonce = NULL, *got_sn = NULL, *pq_bytes = NULL;
        size_t nl = 0, snl = 0, pql = 0;
        const mg_tl_value *fps = NULL;
        if (mg_tl_get_bytes(res_pq, "nonce", &got_nonce, &nl) != MG_OK || nl != 16u ||
            memcmp(got_nonce, nonce, 16u) != 0) { s = MG_E_SECURITY; goto done; }
        if (mg_tl_get_bytes(res_pq, "server_nonce", &got_sn, &snl) != MG_OK || snl != 16u) { s = MG_E_FORMAT; goto done; }
        memcpy(server_nonce, got_sn, 16u);
        if (mg_tl_get_bytes(res_pq, "pq", &pq_bytes, &pql) != MG_OK || pql == 0 || pql > 8u) { s = MG_E_FORMAT; goto done; }
        pq = read_be_u64(pq_bytes, pql);
        s = mg_mt_factor_pq(pq, &p, &q);
        if (s != MG_OK) goto done;
        p_len = put_u64_be_trimmed(p_be, p);
        q_len = put_u64_be_trimmed(q_be, q);

        if (mg_tl_get_vec(res_pq, "server_public_key_fingerprints", &fps) != MG_OK) { s = MG_E_FORMAT; goto done; }
        keys = mg_mt_default_keys(is_test, &key_count);
        for (i = 0; i < fps->u.vec.count; ++i) {
            uint64_t fp = (uint64_t)fps->u.vec.items[i]->u.i64;
            chosen_key = mg_mt_find_key(keys, key_count, fp);
            if (chosen_key) break;
        }
        if (!chosen_key) { s = MG_E_SECURITY; goto done; }
    }

    /* 2. req_DH_params */
    s = mg_random_bytes(new_nonce, sizeof(new_nonce));
    if (s != MG_OK) goto done;
    {
        const uint8_t *pq_bytes = NULL;
        size_t pql = 0;
        uint8_t encrypted_data[256];
        mg_tl_value *inner = mg_tl_new_obj(&arena, "p_q_inner_data_dc");
        mg_tl_value *req = mg_tl_new_obj(&arena, "req_DH_params");
        if (!inner || !req) { s = MG_E_NOMEM; goto done; }
        mg_tl_get_bytes(res_pq, "pq", &pq_bytes, &pql);
        mg_tl_set_bytes(&arena, inner, "pq", pq_bytes, pql);
        mg_tl_set_bytes(&arena, inner, "p", p_be, p_len);
        mg_tl_set_bytes(&arena, inner, "q", q_be, q_len);
        mg_tl_set_bytes(&arena, inner, "nonce", nonce, 16u);
        mg_tl_set_bytes(&arena, inner, "server_nonce", server_nonce, 16u);
        mg_tl_set_bytes(&arena, inner, "new_nonce", new_nonce, 32u);
        mg_tl_set_i32(&arena, inner, "dc", (int32_t)dc_id);

        mg_writer_reset(&req_buf);
        s = mg_tl_encode(inner, &req_buf, NULL);
        if (s != MG_OK) goto done;
        s = rsa_pad_encrypt(chosen_key, req_buf.data, req_buf.len, encrypted_data);
        if (s != MG_OK) goto done;

        mg_tl_set_bytes(&arena, req, "nonce", nonce, 16u);
        mg_tl_set_bytes(&arena, req, "server_nonce", server_nonce, 16u);
        mg_tl_set_bytes(&arena, req, "p", p_be, p_len);
        mg_tl_set_bytes(&arena, req, "q", q_be, q_len);
        mg_tl_set_i64(&arena, req, "public_key_fingerprint", (int64_t)chosen_key->fingerprint);
        mg_tl_set_bytes(&arena, req, "encrypted_data", encrypted_data, sizeof(encrypted_data));

        mg_writer_reset(&req_buf);
        s = mg_tl_encode(req, &req_buf, NULL);
        if (s != MG_OK) goto done;
        s = send_unencrypted(transport, mg_mt_make_msg_id(0, &counter, 1), req_buf.data, req_buf.len);
        if (s != MG_OK) goto done;
    }

    s = recv_unencrypted(transport, &pkt, &server_msg_id, &body, &body_len);
    if (s != MG_OK) goto done;
    s = mg_tl_decode_all(&arena, NULL, MG_TL_REF_ANY, body, body_len, &srv_dh);
    if (s != MG_OK || !mg_tl_is(srv_dh, MG_TL_ID_server_DH_params_ok)) { s = MG_E_SECURITY; goto done; }

    /* Decrypt server_DH_inner_data */
    {
        const uint8_t *enc_ans = NULL, *got_n = NULL, *got_sn = NULL;
        size_t enc_len = 0, nl = 0, snl = 0;
        mg_slice parts[2];
        uint8_t h1[MG_SHA1_LEN], h2[MG_SHA1_LEN], h3[MG_SHA1_LEN];
        uint8_t *plain_dh;
        size_t inner_len = 0;

        if (mg_tl_get_bytes(srv_dh, "nonce", &got_n, &nl) != MG_OK || nl != 16u || memcmp(got_n, nonce, 16u) != 0) {
            s = MG_E_SECURITY; goto done;
        }
        if (mg_tl_get_bytes(srv_dh, "server_nonce", &got_sn, &snl) != MG_OK || snl != 16u || memcmp(got_sn, server_nonce, 16u) != 0) {
            s = MG_E_SECURITY; goto done;
        }
        if (mg_tl_get_bytes(srv_dh, "encrypted_answer", &enc_ans, &enc_len) != MG_OK || enc_len < 32u || (enc_len % 16u) != 0) {
            s = MG_E_FORMAT; goto done;
        }

        parts[0].data = new_nonce; parts[0].len = 32u;
        parts[1].data = server_nonce; parts[1].len = 16u;
        mg_sha1(parts, 2u, h1);

        parts[0].data = server_nonce; parts[0].len = 16u;
        parts[1].data = new_nonce; parts[1].len = 32u;
        mg_sha1(parts, 2u, h2);

        parts[0].data = new_nonce; parts[0].len = 32u;
        parts[1].data = new_nonce; parts[1].len = 32u;
        mg_sha1(parts, 2u, h3);

        memcpy(tmp_aes_key,      h1, 20u);
        memcpy(tmp_aes_key + 20, h2, 12u);
        memcpy(tmp_aes_iv,       h2 + 12, 8u);
        memcpy(tmp_aes_iv + 8,   h3, 20u);
        memcpy(tmp_aes_iv + 28,  new_nonce, 4u);

        plain_dh = (uint8_t *)mg_arena_alloc(&arena, enc_len, 1u);
        if (!plain_dh) { s = MG_E_NOMEM; goto done; }
        s = mg_aes_ige(tmp_aes_key, tmp_aes_iv, 0, enc_ans, plain_dh, enc_len);
        if (s != MG_OK) goto done;

        /* First 20 bytes are SHA1(answer); answer is TL-encoded server_DH_inner_data + padding */
        s = mg_tl_decode(&arena, NULL, MG_TL_REF_ANY, plain_dh + 20u, enc_len - 20u, &inner_len, &dh_inner);
        if (s != MG_OK || !mg_tl_is(dh_inner, MG_TL_ID_server_DH_inner_data)) { s = MG_E_SECURITY; goto done; }
        {
            uint8_t check[MG_SHA1_LEN];
            mg_sha1_one(plain_dh + 20u, inner_len, check);
            if (!mg_ct_equal(check, plain_dh, MG_SHA1_LEN)) { s = MG_E_SECURITY; goto done; }
        }
    }

    /* 3. Compute DH g_b, g_a^b mod p -> auth_key, send set_client_DH_params */
    {
        int32_t g = 0, server_time = 0;
        const uint8_t *dh_prime = NULL, *g_a_bytes = NULL;
        size_t p_sz = 0, ga_sz = 0;
        uint8_t b_bytes[256], g_b_bytes[256], auth_key[256];
        mg_bn *bn_p = NULL, *bn_g = NULL, *bn_ga = NULL, *bn_b = NULL, *bn_gb = NULL, *bn_key = NULL;
        mg_tl_value *cli_inner, *set_dh;
        uint8_t *enc_cli;
        size_t plain_len, pad_len, enc_len;
        struct timeval tv;

        mg_tl_get_i32(dh_inner, "g", &g);
        mg_tl_get_i32(dh_inner, "server_time", &server_time);
        if (mg_tl_get_bytes(dh_inner, "dh_prime", &dh_prime, &p_sz) != MG_OK || p_sz != 256u) { s = MG_E_SECURITY; goto done; }
        if (mg_tl_get_bytes(dh_inner, "g_a", &g_a_bytes, &ga_sz) != MG_OK || ga_sz == 0 || ga_sz > 256u) { s = MG_E_SECURITY; goto done; }

        gettimeofday(&tv, NULL);
        out->time_offset_sec = (int64_t)server_time - (int64_t)tv.tv_sec;

        s = mg_random_bytes(b_bytes, sizeof(b_bytes));
        if (s != MG_OK) goto done;

        bn_p = mg_bn_from_bin(dh_prime, p_sz);
        bn_g = mg_bn_from_u64((uint64_t)g);
        bn_ga = mg_bn_from_bin(g_a_bytes, ga_sz);
        bn_b = mg_bn_from_bin(b_bytes, sizeof(b_bytes));
        if (!bn_p || !bn_g || !bn_ga || !bn_b) {
            mg_bn_free(bn_p); mg_bn_free(bn_g); mg_bn_free(bn_ga); mg_bn_free(bn_b);
            s = MG_E_NOMEM; goto done;
        }
        bn_gb = mg_bn_mod_exp(bn_g, bn_b, bn_p);
        bn_key = mg_bn_mod_exp(bn_ga, bn_b, bn_p);
        if (!bn_gb || !bn_key ||
            mg_bn_to_bin_padded(bn_gb, g_b_bytes, 256u) != MG_OK ||
            mg_bn_to_bin_padded(bn_key, auth_key, 256u) != MG_OK) {
            mg_bn_free(bn_p); mg_bn_free(bn_g); mg_bn_free(bn_ga); mg_bn_free(bn_b);
            mg_bn_free(bn_gb); mg_bn_free(bn_key);
            s = MG_E_CRYPTO; goto done;
        }
        mg_bn_free(bn_p); mg_bn_free(bn_g); mg_bn_free(bn_ga); mg_bn_free(bn_b);
        mg_bn_free(bn_gb); mg_bn_free(bn_key);
        mg_secure_zero(b_bytes, sizeof(b_bytes));

        memcpy(out->auth_key, auth_key, 256u);
        out->auth_key_id = mg_mt_auth_key_id(auth_key);

        cli_inner = mg_tl_new_obj(&arena, "client_DH_inner_data");
        set_dh = mg_tl_new_obj(&arena, "set_client_DH_params");
        if (!cli_inner || !set_dh) { s = MG_E_NOMEM; goto done; }
        mg_tl_set_bytes(&arena, cli_inner, "nonce", nonce, 16u);
        mg_tl_set_bytes(&arena, cli_inner, "server_nonce", server_nonce, 16u);
        mg_tl_set_i64(&arena, cli_inner, "retry_id", 0);
        mg_tl_set_bytes(&arena, cli_inner, "g_b", g_b_bytes, 256u);

        mg_writer_reset(&req_buf);
        s = mg_tl_encode(cli_inner, &req_buf, NULL);
        if (s != MG_OK) goto done;

        plain_len = 20u + req_buf.len;
        pad_len = (16u - (plain_len % 16u)) % 16u;
        enc_len = plain_len + pad_len;
        enc_cli = (uint8_t *)mg_arena_alloc(&arena, enc_len * 2u, 1u);
        if (!enc_cli) { s = MG_E_NOMEM; goto done; }
        {
            uint8_t *plain_cli = enc_cli + enc_len;
            mg_sha1_one(req_buf.data, req_buf.len, plain_cli);
            memcpy(plain_cli + 20u, req_buf.data, req_buf.len);
            if (pad_len > 0) mg_random_bytes(plain_cli + plain_len, pad_len);
            s = mg_aes_ige(tmp_aes_key, tmp_aes_iv, 1, plain_cli, enc_cli, enc_len);
            if (s != MG_OK) goto done;
        }

        mg_tl_set_bytes(&arena, set_dh, "nonce", nonce, 16u);
        mg_tl_set_bytes(&arena, set_dh, "server_nonce", server_nonce, 16u);
        mg_tl_set_bytes(&arena, set_dh, "encrypted_data", enc_cli, enc_len);

        mg_writer_reset(&req_buf);
        s = mg_tl_encode(set_dh, &req_buf, NULL);
        if (s != MG_OK) goto done;
        s = send_unencrypted(transport, mg_mt_make_msg_id(out->time_offset_sec, &counter, 1), req_buf.data, req_buf.len);
        if (s != MG_OK) goto done;
    }

    s = recv_unencrypted(transport, &pkt, NULL, &body, &body_len);
    if (s != MG_OK) goto done;
    s = mg_tl_decode_all(&arena, NULL, MG_TL_REF_ANY, body, body_len, &dh_ans);
    if (s != MG_OK || !mg_tl_is(dh_ans, MG_TL_ID_dh_gen_ok)) { s = MG_E_SECURITY; goto done; }

    {
        uint8_t aux[MG_SHA1_LEN], exp_hash[MG_SHA1_LEN];
        const uint8_t *got_hash = NULL;
        size_t hl = 0;
        uint8_t buf[32 + 1 + 8];
        mg_sha1_one(out->auth_key, 256u, aux);
        memcpy(buf, new_nonce, 32u);
        buf[32] = 1u;
        memcpy(buf + 33u, aux, 8u);
        mg_sha1_one(buf, sizeof(buf), exp_hash);
        if (mg_tl_get_bytes(dh_ans, "new_nonce_hash1", &got_hash, &hl) != MG_OK || hl != 16u ||
            !mg_ct_equal(got_hash, exp_hash + 4u, 16u)) {
            s = MG_E_SECURITY;
            goto done;
        }
        out->server_salt = mg_get_u64le(new_nonce) ^ mg_get_u64le(server_nonce);
    }

done:
    mg_secure_zero(tmp_aes_key, sizeof(tmp_aes_key));
    mg_secure_zero(tmp_aes_iv, sizeof(tmp_aes_iv));
    mg_secure_zero(new_nonce, sizeof(new_nonce));
    mg_writer_free(&req_buf);
    mg_writer_free(&pkt);
    mg_arena_free(&arena);
    return s;
}
