#include "mg_version_gate.h"
#include "mg_crypto.h"
#include "mg_credentials.h"
#include "mg_random.h"

#include <ctype.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static pthread_mutex_t g_gate_mu = PTHREAD_MUTEX_INITIALIZER;
static int g_gate_inited = 0;
static mg_gate_state g_gate_state = MG_GATE_PENDING;
static char g_server_ver[32] = {0};
static char g_local_ver[32] = {0};
static int g_is_offline = 0;
static uint8_t g_gate_nonce[16] = {0};
static uint8_t g_gate_seal[MG_SHA256_LEN] = {0};

static void compute_gate_seal(mg_gate_state st, const char *sver, const uint8_t nonce[16], uint8_t out[MG_SHA256_LEN]) {
    uint8_t key[32];
    size_t klen = 0;
    uint8_t msg[96];
    size_t pos = 0;
    uint64_t salt = mg_gate_build_salt();
    size_t sv_len = sver ? strlen(sver) : 0;

    memset(key, 0, sizeof(key));
    mg_sealed_gate_key(key, sizeof(key), &klen);
    if (klen == 0) klen = sizeof(key);

    memset(msg, 0, sizeof(msg));
    msg[pos++] = (uint8_t)st;
    memcpy(msg + pos, &salt, sizeof(salt)); pos += sizeof(salt);
    memcpy(msg + pos, nonce, 16); pos += 16;
    if (sv_len > 31) sv_len = 31;
    memcpy(msg + pos, sver ? sver : "", sv_len); pos += sv_len;

    mg_hmac_sha256(key, klen, msg, pos, out);
    mg_secure_zero(key, sizeof(key));
    mg_secure_zero(msg, sizeof(msg));
}

static void seal_state_locked(mg_gate_state st, const char *sver) {
    g_gate_state = st;
    snprintf(g_server_ver, sizeof(g_server_ver), "%s", sver ? sver : "");
    mg_random_bytes(g_gate_nonce, sizeof(g_gate_nonce));
    compute_gate_seal(g_gate_state, g_server_ver, g_gate_nonce, g_gate_seal);
}

static int verify_seal_locked(void) {
    uint8_t expected[MG_SHA256_LEN];
    uint8_t diff = 0;
    size_t i;
    if (!g_gate_inited) return 0;
    if (g_gate_state != MG_GATE_ALLOWED && g_gate_state != MG_GATE_BYPASSED) return 0;
    compute_gate_seal(g_gate_state, g_server_ver, g_gate_nonce, expected);
    for (i = 0; i < MG_SHA256_LEN; ++i) {
        diff |= (uint8_t)(expected[i] ^ g_gate_seal[i]);
    }
    mg_secure_zero(expected, sizeof(expected));
    return (diff == 0) ? 1 : 0;
}

static void hex_encode(const uint8_t *in, size_t len, char *out, size_t cap) {
    static const char hx[] = "0123456789abcdef";
    size_t i;
    if (!out || cap == 0) return;
    for (i = 0; i < len && (i * 2u + 2u) < cap; ++i) {
        out[i * 2u] = hx[(in[i] >> 4) & 0x0fu];
        out[i * 2u + 1u] = hx[in[i] & 0x0fu];
    }
    out[(i * 2u < cap) ? (i * 2u) : (cap - 1u)] = '\0';
}

static int hex_decode_32(const char *hex, uint8_t out[32]) {
    size_t i;
    if (!hex || strlen(hex) != 64u) return 0;
    for (i = 0; i < 32u; ++i) {
        unsigned int hi = 0, lo = 0;
        char c1 = hex[i * 2u], c2 = hex[i * 2u + 1u];
        if (c1 >= '0' && c1 <= '9') hi = (unsigned int)(c1 - '0');
        else if (c1 >= 'a' && c1 <= 'f') hi = (unsigned int)(c1 - 'a' + 10);
        else if (c1 >= 'A' && c1 <= 'F') hi = (unsigned int)(c1 - 'A' + 10);
        else return 0;
        if (c2 >= '0' && c2 <= '9') lo = (unsigned int)(c2 - '0');
        else if (c2 >= 'a' && c2 <= 'f') lo = (unsigned int)(c2 - 'a' + 10);
        else if (c2 >= 'A' && c2 <= 'F') lo = (unsigned int)(c2 - 'A' + 10);
        else return 0;
        out[i] = (uint8_t)((hi << 4) | lo);
    }
    return 1;
}

static void compute_persist_mac(const char *kind_ver, uint8_t out[MG_SHA256_LEN]) {
    uint8_t key[32];
    size_t klen = 0;
    uint8_t msg[96];
    size_t pos = 0;
    const char *tag = "mg.gate.persist.v1:";
    size_t tlen = strlen(tag);
    size_t kvlen = kind_ver ? strlen(kind_ver) : 0;

    memset(key, 0, sizeof(key));
    mg_sealed_gate_key(key, sizeof(key), &klen);
    if (klen == 0) klen = sizeof(key);
    if (kvlen > 48) kvlen = 48;
    memcpy(msg + pos, tag, tlen); pos += tlen;
    memcpy(msg + pos, kind_ver ? kind_ver : "", kvlen); pos += kvlen;
    mg_hmac_sha256(key, klen, msg, pos, out);
    mg_secure_zero(key, sizeof(key));
}

static void persist_lock(mg_store *store, mg_gate_state st, const char *sver) {
    char kv[64];
    uint8_t mac[MG_SHA256_LEN];
    char hex[65];
    char full[140];
    if (!store) return;
    if (st == MG_GATE_ALLOWED) {
        mg_store_set_kv(store, "mg.gate.lock", "");
        return;
    }
    snprintf(kv, sizeof(kv), "%c:%s", (st == MG_GATE_MAINTENANCE) ? 'M' : 'U', sver ? sver : "");
    compute_persist_mac(kv, mac);
    hex_encode(mac, MG_SHA256_LEN, hex, sizeof(hex));
    snprintf(full, sizeof(full), "%s|%s", kv, hex);
    mg_store_set_kv(store, "mg.gate.lock", full);
    mg_secure_zero(mac, sizeof(mac));
}

static int parse_semver(const char *s, int parts[4], int *out_count) {
    int n = 0;
    const char *p = s;
    parts[0] = parts[1] = parts[2] = parts[3] = 0;
    if (!s || !s[0]) return 0;
    while (*p && n < 4) {
        int val = 0;
        int digits = 0;
        while (*p >= '0' && *p <= '9') {
            if (digits < 6) val = val * 10 + (*p - '0');
            digits++;
            p++;
        }
        if (digits == 0) return 0;
        parts[n++] = val;
        if (*p == '.') {
            p++;
            if (!*p) return 0;
        } else if (*p == '\0') {
            break;
        } else {
            return 0;
        }
    }
    if (*p != '\0') return 0;
    if (out_count) *out_count = n;
    return n > 0;
}

static int compare_semver(const char *a, const char *b) {
    int pa[4], pb[4], na = 0, nb = 0, i;
    if (!parse_semver(a, pa, &na) || !parse_semver(b, pb, &nb)) return -99;
    for (i = 0; i < 4; ++i) {
        if (pa[i] < pb[i]) return -1;
        if (pa[i] > pb[i]) return 1;
    }
    return 0;
}

void mg_version_gate_get_local_version(char *out_ver, size_t cap) {
    size_t len = 0;
    if (!out_ver || cap == 0) return;
    mg_sealed_app_version((uint8_t *)out_ver, cap, &len);
    if (len == 0 || !out_ver[0]) snprintf(out_ver, cap, "1.0.0");
}

void mg_version_gate_get_check_url(int use_http_fallback, char *out_url, size_t cap) {
    size_t len = 0;
    if (!out_url || cap == 0) return;
    if (use_http_fallback) mg_sealed_ver_url_http((uint8_t *)out_url, cap, &len);
    else mg_sealed_ver_url_https((uint8_t *)out_url, cap, &len);
}

void mg_version_gate_get_update_url(int use_http_fallback, char *out_url, size_t cap) {
    size_t len = 0;
    if (!out_url || cap == 0) return;
    if (use_http_fallback) mg_sealed_update_url_http((uint8_t *)out_url, cap, &len);
    else mg_sealed_update_url_https((uint8_t *)out_url, cap, &len);
}

void mg_version_gate_init(mg_store *store, const char *bundle_version) {
    char sealed_ver[32] = {0};
    char persisted[160] = {0};
    int plist_tampered = 0;

    pthread_mutex_lock(&g_gate_mu);
    mg_version_gate_get_local_version(sealed_ver, sizeof(sealed_ver));
    snprintf(g_local_ver, sizeof(g_local_ver), "%s", sealed_ver);
    if (bundle_version && bundle_version[0] && strcmp(bundle_version, sealed_ver) != 0) {
        plist_tampered = 1;
    }

    g_gate_inited = 1;
    g_is_offline = 0;
    if (plist_tampered) {
        seal_state_locked(MG_GATE_UPDATE_REQUIRED, "99.0.0");
        pthread_mutex_unlock(&g_gate_mu);
        return;
    }
    seal_state_locked(MG_GATE_PENDING, "");

    if (store && mg_store_get_kv(store, "mg.gate.lock", persisted, sizeof(persisted)) == MG_OK && persisted[0]) {
        char *bar = strchr(persisted, '|');
        if (bar && strlen(bar + 1) == 64u) {
            uint8_t got_mac[32], exp_mac[32];
            *bar = '\0';
            if (hex_decode_32(bar + 1, got_mac)) {
                uint8_t diff = 0;
                size_t i;
                compute_persist_mac(persisted, exp_mac);
                for (i = 0; i < 32u; ++i) diff |= (uint8_t)(got_mac[i] ^ exp_mac[i]);
                mg_secure_zero(exp_mac, sizeof(exp_mac));
                if (diff == 0) {
                    if (persisted[0] == 'M' && persisted[1] == ':') {
                        seal_state_locked(MG_GATE_MAINTENANCE, "m");
                    } else if (persisted[0] == 'U' && persisted[1] == ':') {
                        const char *sver = persisted + 2;
                        /* If app was updated to >= locked version, clear stale lock */
                        if (compare_semver(sver, g_local_ver) > 0) {
                            seal_state_locked(MG_GATE_UPDATE_REQUIRED, sver);
                        } else {
                            mg_store_set_kv(store, "mg.gate.lock", "");
                        }
                    }
                }
            }
        }
    }
    pthread_mutex_unlock(&g_gate_mu);
}

static int verify_server_hmac(const char *token, const char *sig_hex) {
    uint8_t got[32];
    uint8_t exp[MG_SHA256_LEN];
    uint8_t key[32];
    size_t klen = 0;
    uint8_t msg[96];
    size_t pos = 0;
    const char *tag = "mg.ver.v1:";
    size_t tlen = strlen(tag);
    size_t tok_len = token ? strlen(token) : 0;
    uint8_t diff = 0;
    size_t i;

    if (!token || !sig_hex || !hex_decode_32(sig_hex, got)) return 0;
    memset(key, 0, sizeof(key));
    mg_sealed_gate_key(key, sizeof(key), &klen);
    if (klen == 0) klen = sizeof(key);
    if (tok_len > 32u) tok_len = 32u;
    memcpy(msg + pos, tag, tlen); pos += tlen;
    memcpy(msg + pos, token, tok_len); pos += tok_len;
    mg_hmac_sha256(key, klen, msg, pos, exp);
    for (i = 0; i < 32u; ++i) diff |= (uint8_t)(got[i] ^ exp[i]);
    mg_secure_zero(key, sizeof(key));
    mg_secure_zero(exp, sizeof(exp));
    mg_secure_zero(msg, sizeof(msg));
    return (diff == 0) ? 1 : 0;
}

mg_status mg_version_gate_apply_response(mg_store *store,
                                         const char *body,
                                         size_t body_len,
                                         const char *bundle_version,
                                         mg_gate_state *out_state,
                                         char *out_server_ver,
                                         size_t ver_cap) {
    char buf[192];
    size_t start = 0, end = 0, copy_len = 0;
    char *pipe = NULL;
    char token[64];
    int cmp;
    mg_gate_state next_state = MG_GATE_PENDING;

    if (out_server_ver && ver_cap) out_server_ver[0] = '\0';
    if (!body || body_len == 0) return MG_E_FORMAT;

    copy_len = (body_len < sizeof(buf) - 1u) ? body_len : (sizeof(buf) - 1u);
    memcpy(buf, body, copy_len);
    buf[copy_len] = '\0';

    /* Reject HTML / XML / captive portal responses */
    if (strchr(buf, '<') || strchr(buf, '>') || strstr(buf, "html") || strstr(buf, "HTML")) {
        return MG_E_FORMAT;
    }

    while (start < copy_len && (unsigned char)buf[start] <= ' ') start++;
    end = copy_len;
    while (end > start && (unsigned char)buf[end - 1] <= ' ') end--;
    if (end <= start) return MG_E_FORMAT;
    buf[end] = '\0';

    /* Support optional "token|hmac_hex" format without breaking plain "1.0.0" / "m".
       If '|' is present, verify HMAC-SHA256("mg.ver.v1:" + token, gate_key). */
    pipe = strchr(buf + start, '|');
    if (pipe) {
        const char *sig_hex = pipe + 1;
        *pipe = '\0';
        if (!verify_server_hmac(buf + start, sig_hex)) {
            return MG_E_SECURITY;
        }
    }
    snprintf(token, sizeof(token), "%s", buf + start);
    if (!token[0] || strlen(token) > 24u) return MG_E_FORMAT;

    pthread_mutex_lock(&g_gate_mu);
    {
        char sealed_ver[32] = {0};
        mg_version_gate_get_local_version(sealed_ver, sizeof(sealed_ver));
        snprintf(g_local_ver, sizeof(g_local_ver), "%s", sealed_ver);
        g_gate_inited = 1;
        if (bundle_version && bundle_version[0] && strcmp(bundle_version, sealed_ver) != 0) {
            g_is_offline = 0;
            seal_state_locked(MG_GATE_UPDATE_REQUIRED, "99.0.0");
            if (out_state) *out_state = MG_GATE_UPDATE_REQUIRED;
            if (out_server_ver && ver_cap) snprintf(out_server_ver, ver_cap, "%s", g_server_ver);
            pthread_mutex_unlock(&g_gate_mu);
            return MG_OK;
        }
    }
    g_is_offline = 0;

    if (strcmp(token, "m") == 0 || strcmp(token, "M") == 0) {
        next_state = MG_GATE_MAINTENANCE;
        seal_state_locked(next_state, "m");
        persist_lock(store, next_state, "m");
    } else {
        cmp = compare_semver(token, g_local_ver);
        if (cmp == -99) {
            pthread_mutex_unlock(&g_gate_mu);
            return MG_E_FORMAT;
        }
        if (cmp > 0) {
            /* If user explicitly bypassed for this process run on this exact version, keep bypass */
            if (g_gate_state == MG_GATE_BYPASSED && strcmp(g_server_ver, token) == 0 && verify_seal_locked()) {
                next_state = MG_GATE_BYPASSED;
            } else {
                next_state = MG_GATE_UPDATE_REQUIRED;
                seal_state_locked(next_state, token);
            }
            persist_lock(store, MG_GATE_UPDATE_REQUIRED, token);
        } else {
            next_state = MG_GATE_ALLOWED;
            seal_state_locked(next_state, token);
            persist_lock(store, MG_GATE_ALLOWED, token);
        }
    }

    if (out_state) *out_state = next_state;
    if (out_server_ver && ver_cap) snprintf(out_server_ver, ver_cap, "%s", g_server_ver);
    pthread_mutex_unlock(&g_gate_mu);
    return MG_OK;
}

int mg_version_gate_activate_bypass(void) {
    int ok = 0;
    pthread_mutex_lock(&g_gate_mu);
    if (g_gate_inited && (g_gate_state == MG_GATE_UPDATE_REQUIRED || g_gate_state == MG_GATE_MAINTENANCE)) {
        char sv[32];
        snprintf(sv, sizeof(sv), "%s", g_server_ver);
        seal_state_locked(MG_GATE_BYPASSED, sv);
        ok = 1;
    }
    pthread_mutex_unlock(&g_gate_mu);
    return ok;
}

void mg_version_gate_clear_persisted(mg_store *store) {
    pthread_mutex_lock(&g_gate_mu);
    if (store) mg_store_set_kv(store, "mg.gate.lock", "");
    if (g_gate_inited && g_gate_state != MG_GATE_ALLOWED && g_gate_state != MG_GATE_BYPASSED) {
        /* Keep blocking state in memory if already blocked; otherwise reset to pending */
    }
    pthread_mutex_unlock(&g_gate_mu);
}

mg_gate_state mg_version_gate_state(void) {
    mg_gate_state s;
    pthread_mutex_lock(&g_gate_mu);
    s = g_gate_state;
    pthread_mutex_unlock(&g_gate_mu);
    return s;
}

void mg_version_gate_server_version(char *out_ver, size_t cap) {
    if (!out_ver || cap == 0) return;
    pthread_mutex_lock(&g_gate_mu);
    snprintf(out_ver, cap, "%s", g_server_ver);
    pthread_mutex_unlock(&g_gate_mu);
}

int mg_version_gate_is_mtproto_allowed(void) {
    int allowed;
    pthread_mutex_lock(&g_gate_mu);
    allowed = verify_seal_locked();
    pthread_mutex_unlock(&g_gate_mu);
    return allowed;
}

void mg_version_gate_set_offline(int offline) {
    pthread_mutex_lock(&g_gate_mu);
    g_is_offline = offline ? 1 : 0;
    pthread_mutex_unlock(&g_gate_mu);
}

int mg_version_gate_is_offline(void) {
    int off;
    pthread_mutex_lock(&g_gate_mu);
    off = g_is_offline;
    pthread_mutex_unlock(&g_gate_mu);
    return off;
}
