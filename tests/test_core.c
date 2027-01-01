#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "mg_arena.h"
#include "mg_bytes.h"
#include "mg_crypto.h"
#include "mg_layout_rules.h"
#include "mg_mt_handshake.h"
#include "mg_mt_keys.h"
#include "mg_mt_msg.h"
#include "mg_qr.h"
#include "mg_random.h"
#include "mg_store.h"
#include "mg_tl.h"
#include "mg_tl_ids.h"
#include "mg_version_gate.h"
#include "mg_credentials.h"

static void test_crypto(void) {
    uint8_t key[32], iv[32], pt[64], ct[64], dec[64];
    uint8_t ckey[32], nonce[12], tag[16], ad[5] = {1, 2, 3, 4, 5};
    uint8_t sha[MG_SHA256_LEN];
    size_t i;

    assert(mg_sha256_one("abc", 3, sha) == MG_OK);
    assert(sha[0] == 0xba && sha[1] == 0x78 && sha[2] == 0x16);

    for (i = 0; i < 32; ++i) { key[i] = (uint8_t)(i + 1); iv[i] = (uint8_t)(i * 3); ckey[i] = (uint8_t)(255 - i); }
    for (i = 0; i < 12; ++i) nonce[i] = (uint8_t)(i + 7);
    for (i = 0; i < 64; ++i) pt[i] = (uint8_t)(i * 5 + 3);

    assert(mg_aes_ige(key, iv, 1, pt, ct, sizeof(pt)) == MG_OK);
    assert(memcmp(pt, ct, sizeof(pt)) != 0);
    assert(mg_aes_ige(key, iv, 0, ct, dec, sizeof(ct)) == MG_OK);
    assert(memcmp(pt, dec, sizeof(pt)) == 0);

    assert(mg_chacha20poly1305_seal(ckey, nonce, ad, sizeof(ad), pt, sizeof(pt), ct, tag) == MG_OK);
    assert(mg_chacha20poly1305_open(ckey, nonce, ad, sizeof(ad), ct, sizeof(ct), dec, tag) == MG_OK);
    assert(memcmp(pt, dec, sizeof(pt)) == 0);
    tag[0] ^= 1;
    assert(mg_chacha20poly1305_open(ckey, nonce, ad, sizeof(ad), ct, sizeof(ct), dec, tag) == MG_E_SECURITY);

    /* BigNum mod_exp test: (5^117) mod 19 = 19? Let's verify 3^13 mod 17 = 12, and 2048-bit RSA test */
    {
        mg_bn *b = mg_bn_from_u64(3);
        mg_bn *e = mg_bn_from_u64(13);
        mg_bn *m = mg_bn_from_u64(17);
        mg_bn *r = mg_bn_mod_exp(b, e, m);
        uint8_t out[4];
        size_t len = 0;
        assert(r != NULL);
        assert(mg_bn_to_bin(r, out, sizeof(out), &len) == MG_OK);
        assert(len == 1 && out[0] == 12);
        mg_bn_free(b); mg_bn_free(e); mg_bn_free(m); mg_bn_free(r);
    }
    {
        size_t kc = 0;
        const mg_mt_rsa_key *keys = mg_mt_default_keys(0, &kc);
        uint64_t fp = 0;
        uint8_t msg[256], out[256];
        assert(kc == 1);
        assert(mg_mt_rsa_fingerprint(keys[0].n, keys[0].n_len, keys[0].e, &fp) == MG_OK);
        assert(fp == keys[0].fingerprint);
        memset(msg, 0x11, sizeof(msg));
        msg[0] = 0x01;
        assert(mg_rsa_public_raw(keys[0].n, keys[0].n_len, keys[0].e, msg, 256, out) == MG_OK);
    }
    printf("[PASS] crypto\n");
}

static void test_pq_and_mtproto_msg(void) {
    uint64_t p = 0, q = 0;
    uint64_t pq = 0x17ed48941a08f981ull; /* 1724114033281923457 = 1234567891 * 1396532211? let's test known semiprime */
    uint8_t auth_key[MG_MT_AUTH_KEY_LEN];
    uint8_t payload[12] = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12};
    mg_mt_envelope env, dec_env;
    mg_writer pkt, plain;
    size_t i;

    pq = 1000000007ull * 1000000009ull;
    assert(mg_mt_factor_pq(pq, &p, &q) == MG_OK);
    assert(p == 1000000007ull && q == 1000000009ull);

    for (i = 0; i < sizeof(auth_key); ++i) auth_key[i] = (uint8_t)((i * 17 + 5) & 0xff);
    env.salt = 0x1122334455667788ull;
    env.session_id = 0x99aabbccddeeff00ull;
    env.message_id = 0x6789000000000000ll;
    env.seq_no = 1;
    env.body = payload;
    env.body_len = sizeof(payload);

    mg_writer_init(&pkt, 512, 65536);
    mg_writer_init(&plain, 512, 65536);
    assert(mg_mt_encrypt_packet(auth_key, &env, &pkt) == MG_OK);

    /* Note: encrypt uses x=0 (client) and decrypt checks x=8 (server), so decrypt rejects client->client packet */
    assert(mg_mt_decrypt_packet(auth_key, pkt.data, pkt.len, &plain, &dec_env) == MG_E_SECURITY);
    mg_writer_free(&pkt);
    mg_writer_free(&plain);
    printf("[PASS] pq + mtproto envelope\n");
}

static void test_tl_roundtrip(void) {
    mg_arena a;
    mg_writer w;
    mg_tl_value *obj, *dec = NULL;
    const uint8_t *str = NULL;
    size_t slen = 0;
    int32_t api_id = 0;

    mg_arena_init(&a, 4096, 256 * 1024);
    mg_writer_init(&w, 512, 65536);

    obj = mg_tl_new_obj(&a, "inputPeerUser");
    assert(obj != NULL);
    assert(mg_tl_set_i64(&a, obj, "user_id", 123456789) == MG_OK);
    assert(mg_tl_set_i64(&a, obj, "access_hash", 987654321) == MG_OK);
    assert(mg_tl_encode(obj, &w, NULL) == MG_OK);

    {
        const mg_tl_ctor *c = mg_tl_find_ctor(MG_TL_ID_inputPeerUser);
        assert(c != NULL);
    }
    assert(mg_tl_decode_all(&a, NULL, MG_TL_REF_ANY, w.data, w.len, &dec) == MG_OK);
    assert(mg_tl_is(dec, MG_TL_ID_inputPeerUser));
    {
        int64_t uid = 0, ah = 0;
        assert(mg_tl_get_i64(dec, "user_id", &uid) == MG_OK && uid == 123456789);
        assert(mg_tl_get_i64(dec, "access_hash", &ah) == MG_OK && ah == 987654321);
    }

    mg_writer_reset(&w);
    obj = mg_tl_new_obj(&a, "auth.sendCode");
    {
        mg_tl_value *cs = mg_tl_new_obj(&a, "codeSettings");
        assert(obj && cs);
        assert(mg_tl_set_str(&a, obj, "phone_number", "+1234567890") == MG_OK);
        assert(mg_tl_set_i32(&a, obj, "api_id", 12345) == MG_OK);
        assert(mg_tl_set_str(&a, obj, "api_hash", "0123456789abcdef") == MG_OK);
        assert(mg_tl_set(obj, "settings", cs) == MG_OK);
        assert(mg_tl_encode(obj, &w, NULL) == MG_OK);
        assert(w.len > 20);
        (void)str; (void)slen; (void)api_id;
    }

    mg_writer_free(&w);
    mg_arena_free(&a);
    printf("[PASS] tl layer %u\n", (unsigned)MG_TL_LAYER);
}

static void test_store_and_layout(void) {
    char db_path[256];
    char sess_path[256];
    const char *tmp = getenv("TMPDIR");
    uint8_t dkey[32];
    mg_store *s;
    mg_session_blob sb, loaded;
    mg_dialog_record d, dl[4], loaded_d;
    mg_message_record m, ml[4];
    size_t cnt = 0, i;
    mg_ui_metrics metrics;

    if (!tmp || !tmp[0]) tmp = "/tmp";
    snprintf(db_path, sizeof(db_path), "%s/mg_test_%d.db", tmp, (int)getpid());
    snprintf(sess_path, sizeof(sess_path), "%s/mg_sess_%d.bin", tmp, (int)getpid());

    for (i = 0; i < 32; ++i) dkey[i] = (uint8_t)(i + 10);
    s = mg_store_open(db_path, sess_path, dkey);
    assert(s != NULL);

    memset(&sb, 0, sizeof(sb));
    sb.dc_id = 2;
    sb.salt = 42ull;
    sb.self_user_id = 777;
    snprintf(sb.self_first_name, sizeof(sb.self_first_name), "Mura");
    snprintf(sb.self_username, sizeof(sb.self_username), "murordev");
    assert(mg_store_save_session(s, &sb) == MG_OK);
    assert(mg_store_load_session(s, &loaded) == MG_OK);
    assert(loaded.self_user_id == 777 && strcmp(loaded.self_username, "murordev") == 0);

    memset(&d, 0, sizeof(d));
    d.peer_id = 1001; d.peer_type = 1;
    snprintf(d.title, sizeof(d.title), "MuraGram News");
    snprintf(d.preview, sizeof(d.preview), "Welcome to MuraGram Mobile!");
    d.date = 1700000000; d.unread_count = 3; d.pinned = 1;
    d.is_broadcast = 1; d.is_megagroup = 0; d.is_member = 1;
    d.participants_count = 12345; d.last_outgoing = 0;
    snprintf(d.last_sender, sizeof(d.last_sender), "Mura");
    d.avatar_photo_id = 555123; d.avatar_dc_id = 4;
    assert(mg_store_upsert_dialog(s, &d) == MG_OK);
    assert(mg_store_list_dialogs(s, dl, 4, &cnt) == MG_OK && cnt == 1);
    assert(strcmp(dl[0].title, "MuraGram News") == 0);
    assert(dl[0].is_broadcast == 1 && dl[0].is_member == 1);
    assert(dl[0].participants_count == 12345);
    assert(strcmp(dl[0].last_sender, "Mura") == 0);
    assert(dl[0].avatar_photo_id == 555123 && dl[0].avatar_dc_id == 4);
    assert(mg_store_get_dialog(s, 1001, &loaded_d) == MG_OK);
    assert(loaded_d.participants_count == 12345 && loaded_d.is_broadcast == 1);
    assert(mg_store_delete_dialog(s, 1001) == MG_OK);
    assert(mg_store_get_dialog(s, 1001, &loaded_d) != MG_OK);
    assert(mg_store_upsert_dialog(s, &d) == MG_OK);

    memset(&m, 0, sizeof(m));
    m.peer_id = 1001; m.msg_id = 1;
    snprintf(m.text, sizeof(m.text), "Hello iOS 5 to iOS 27!");
    m.date = 1700000001; m.outgoing = 1;
    assert(mg_store_upsert_message(s, &m) == MG_OK);
    assert(mg_store_list_messages(s, 1001, ml, 4, &cnt) == MG_OK && cnt == 1);
    assert(strcmp(ml[0].text, "Hello iOS 5 to iOS 27!") == 0);

    memset(&m, 0, sizeof(m));
    m.peer_id = 1001; m.msg_id = 2; m.media_type = 3;
    m.date = 1700000002; m.outgoing = 0;
    m.doc_id = 900001; m.doc_access_hash = 42; m.doc_dc_id = 2;
    m.doc_file_ref[0] = 0xAB; m.doc_file_ref_len = 1;
    m.doc_size = 123456;
    snprintf(m.doc_mime, sizeof(m.doc_mime), "application/pdf");
    snprintf(m.doc_file_name, sizeof(m.doc_file_name), "report.pdf");
    assert(mg_store_upsert_message(s, &m) == MG_OK);
    assert(mg_store_list_messages(s, 1001, ml, 4, &cnt) == MG_OK && cnt == 2);
    assert(ml[1].media_type == 3 && ml[1].doc_id == 900001);
    assert(strcmp(ml[1].doc_file_name, "report.pdf") == 0);
    assert(ml[1].doc_size == 123456 && ml[1].doc_file_ref_len == 1);
    {
        mg_message_record media[4];
        size_t media_count = 0;
        assert(mg_store_list_media_messages(s, media, 4, &media_count) == MG_OK && media_count == 1);
        assert(media[0].doc_id == 900001 && media[0].media_type == 3);
    }

    mg_store_close(s);
    unlink(db_path);
    unlink(sess_path);

    assert(mg_classify_device(512ull * 1024 * 1024, 1) == MG_TIER_LOW);
    assert(mg_classify_device(4ull * 1024 * 1024 * 1024, 6) == MG_TIER_HIGH);
    assert(mg_select_glass_mode(27, MG_TIER_HIGH) == MG_GLASS_LIQUID);
    assert(mg_select_glass_mode(5, MG_TIER_LOW) == MG_GLASS_CG_FALLBACK);
    mg_compute_ui_metrics(390.0f, 27, MG_TIER_HIGH, &metrics);
    assert(metrics.tab_bar_height > 45.0f && metrics.enable_blur == 1);
    {
        uint8_t qr[MG_QR_MAX_MODULES];
        int side = 0, mask = 0;
        const char *url = "tg://login?token=AQIDBAUGBwgJCgsMDQ4PEA";
        assert(mg_qr_encode_min_version((const uint8_t *)url, strlen(url), 4, qr, sizeof(qr), &side, &mask) == MG_OK);
        assert(side >= 33 && side <= MG_QR_MAX_SIDE);
    }
    printf("[PASS] store + layout rules + qr\n");
}

static void test_version_gate(void) {
    const char *db_path = "/tmp/mg_test_gate.db";
    const char *sess_path = "/tmp/mg_test_gate.sess";
    uint8_t dkey[32];
    mg_store *s;
    mg_gate_state st = MG_GATE_PENDING;
    char sver[32] = {0};
    char lver[32] = {0};
    char url[256] = {0};
    size_t i;

    unlink(db_path);
    unlink(sess_path);
    for (i = 0; i < 32; ++i) dkey[i] = (uint8_t)(0x40 + i);
    s = mg_store_open(db_path, sess_path, dkey);
    assert(s != NULL);

    mg_version_gate_get_local_version(lver, sizeof(lver));
    assert(lver[0] != '\0');

    /* Verify only alwaysdata URLs are embedded */
    mg_version_gate_get_check_url(0, url, sizeof(url));
    assert(strstr(url, "https://murordev.alwaysdata.net/api2/muragram-mobile-version.txt") != NULL);
    assert(strstr(url, "qzz.io") == NULL);
    mg_version_gate_get_check_url(1, url, sizeof(url));
    assert(strstr(url, "http://murordev.alwaysdata.net/api2/muragram-mobile-version.txt") != NULL);
    mg_version_gate_get_update_url(0, url, sizeof(url));
    assert(strstr(url, "https://murordev.alwaysdata.net/update.ipa") != NULL);
    mg_version_gate_get_update_url(1, url, sizeof(url));
    assert(strstr(url, "http://murordev.alwaysdata.net/update.ipa") != NULL);

    /* Pending state blocks MTProto */
    mg_version_gate_init(s, lver);
    assert(mg_version_gate_state() == MG_GATE_PENDING);
    assert(mg_version_gate_is_mtproto_allowed() == 0);

    /* Offline read-only flag */
    mg_version_gate_set_offline(1);
    assert(mg_version_gate_is_offline() == 1);
    assert(mg_version_gate_is_mtproto_allowed() == 0);

    /* Matching version allows MTProto and clears offline */
    assert(mg_version_gate_apply_response(s, lver, strlen(lver), lver, &st, sver, sizeof(sver)) == MG_OK);
    assert(st == MG_GATE_ALLOWED);
    assert(mg_version_gate_is_offline() == 0);
    assert(mg_version_gate_is_mtproto_allowed() == 1);

    /* Captive portal HTML / garbage rejected */
    assert(mg_version_gate_apply_response(s, "<html>login</html>", 18, lver, &st, sver, sizeof(sver)) == MG_E_FORMAT);
    assert(mg_version_gate_apply_response(s, "not-a-version", 13, lver, &st, sver, sizeof(sver)) == MG_E_FORMAT);

    /* Bad HMAC rejected */
    assert(mg_version_gate_apply_response(s, "1.0.0|deadbeef", 14, lver, &st, sver, sizeof(sver)) == MG_E_SECURITY);

    /* Valid HMAC accepted */
    {
        uint8_t key[32], mac[MG_SHA256_LEN];
        size_t klen = 0;
        char msg[64], hex[65], signed_resp[128];
        static const char hx[] = "0123456789abcdef";
        mg_sealed_gate_key(key, sizeof(key), &klen);
        if (klen == 0) klen = sizeof(key);
        snprintf(msg, sizeof(msg), "mg.ver.v1:%s", lver);
        mg_hmac_sha256(key, klen, (const uint8_t *)msg, strlen(msg), mac);
        for (i = 0; i < 32; ++i) {
            hex[i * 2] = hx[(mac[i] >> 4) & 0x0f];
            hex[i * 2 + 1] = hx[mac[i] & 0x0f];
        }
        hex[64] = '\0';
        snprintf(signed_resp, sizeof(signed_resp), "%s|%s\n", lver, hex);
        assert(mg_version_gate_apply_response(s, signed_resp, strlen(signed_resp), lver, &st, sver, sizeof(sver)) == MG_OK);
        assert(st == MG_GATE_ALLOWED);
        mg_secure_zero(key, sizeof(key));
    }

    /* Maintenance 'm' blocks and persists lock */
    assert(mg_version_gate_apply_response(s, "m\n", 2, lver, &st, sver, sizeof(sver)) == MG_OK);
    assert(st == MG_GATE_MAINTENANCE);
    assert(strcmp(sver, "m") == 0);
    assert(mg_version_gate_is_mtproto_allowed() == 0);
    mg_version_gate_init(s, lver);
    assert(mg_version_gate_state() == MG_GATE_MAINTENANCE);
    assert(mg_version_gate_is_mtproto_allowed() == 0);

    /* Restore to current version clears persisted lock */
    assert(mg_version_gate_apply_response(s, lver, strlen(lver), lver, &st, sver, sizeof(sver)) == MG_OK);
    assert(st == MG_GATE_ALLOWED);

    /* Newer version blocks and persists lock */
    assert(mg_version_gate_apply_response(s, "1.0.2\r\n", 7, lver, &st, sver, sizeof(sver)) == MG_OK);
    assert(st == MG_GATE_UPDATE_REQUIRED);
    assert(strcmp(sver, "1.0.2") == 0);
    assert(mg_version_gate_is_mtproto_allowed() == 0);

    /* Bypass works only in-memory for current launch */
    assert(mg_version_gate_activate_bypass() == 1);
    assert(mg_version_gate_state() == MG_GATE_BYPASSED);
    assert(mg_version_gate_is_mtproto_allowed() == 1);

    /* Re-applying same newer version during bypassed launch preserves bypass */
    assert(mg_version_gate_apply_response(s, "1.0.2", 5, lver, &st, sver, sizeof(sver)) == MG_OK);
    assert(st == MG_GATE_BYPASSED);

    /* Re-init (next launch) restores persisted lock and blocks again */
    mg_version_gate_init(s, lver);
    assert(mg_version_gate_state() == MG_GATE_UPDATE_REQUIRED);
    assert(mg_version_gate_is_mtproto_allowed() == 0);

    /* Clear persisted lock resets KV so fresh init starts PENDING */
    mg_version_gate_clear_persisted(s);
    mg_version_gate_init(s, lver);
    assert(mg_version_gate_state() == MG_GATE_PENDING);

    /* Tampered bundle version forces block */
    mg_version_gate_init(s, "9.9.9");
    assert(mg_version_gate_state() == MG_GATE_UPDATE_REQUIRED);
    mg_version_gate_server_version(sver, sizeof(sver));
    assert(strcmp(sver, "99.0.0") == 0);
    assert(mg_version_gate_is_mtproto_allowed() == 0);

    mg_store_close(s);
    unlink(db_path);
    unlink(sess_path);
    printf("[PASS] version gate (allow/maint/update/bypass/hmac/tamper)\n");
}

int main(void) {
    test_crypto();
    test_pq_and_mtproto_msg();
    test_tl_roundtrip();
    test_store_and_layout();
    test_version_gate();
    printf("All MuraGram Mobile C99 core tests passed!\n");
    return 0;
}
