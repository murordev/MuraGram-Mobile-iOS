#include "mg_client.h"
#include "mg_arena.h"
#include "mg_crypto.h"
#include "mg_random.h"
#include "mg_tl.h"
#include "mg_tl_ids.h"
#include "mg_version_gate.h"

#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

struct mg_client {
    mg_store *store;
    mg_mt_client *mt;
    mg_mt_client *media_mt[6];
    mg_mt_client *video_mt[2][6];
    mg_mt_client *thumb_mt[4][6];
    pthread_mutex_t rpc_mu;
    pthread_mutex_t media_mu;
    pthread_mutex_t slot_mu[7][6];
    int32_t api_id_enc;
    int32_t api_id_mask;
    uint8_t api_hash_enc[64];
    uint8_t api_hash_mask[64];
    size_t api_hash_len;
    mg_session_blob session;
    int authorized;

    int32_t pts;
    int32_t qts;
    int32_t upd_date;
    int32_t seq;
    int64_t last_ping_ts;
    int need_diff;
    int64_t flood_until_ts;
    int64_t media_flood_until_ts;
    mg_update_events *active_events;
    mg_update_events pending_events;
};

static int parse_flood_wait_seconds(const mg_mt_rpc_error *err) {
    const char *msg;
    const char *p;
    int secs = 0;
    if (!err || err->error_code != 420 || !err->error_message[0]) return 0;
    msg = err->error_message;
    p = strstr(msg, "FLOOD_WAIT_");
    if (p) {
        secs = atoi(p + 11);
    } else if ((p = strstr(msg, "FLOOD_PREMIUM_WAIT_")) != NULL) {
        secs = atoi(p + 19);
    }
    if (secs < 1) secs = 3;
    if (secs > 3600) secs = 3600;
    return secs;
}

static void record_flood_wait(int64_t *slot_ts, const mg_mt_rpc_error *err) {
    int secs = parse_flood_wait_seconds(err);
    int64_t until;
    if (secs <= 0 || !slot_ts) return;
    until = (int64_t)time(NULL) + (int64_t)secs;
    if (until > *slot_ts) *slot_ts = until;
}

static int is_background_flood_blocked(const mg_client *cl, const mg_tl_value *req) {
    int64_t now;
    const char *name;
    if (!cl || !req || !req->u.obj.ctor || !req->u.obj.ctor->name) return 0;
    now = (int64_t)time(NULL);
    if (now >= cl->flood_until_ts) return 0;
    name = req->u.obj.ctor->name;
    /* Let critical user actions (auth, sendMessage, logout) still try; block noisy background syncs. */
    if (strncmp(name, "messages.get", 12) == 0 ||
        strncmp(name, "updates.get", 11) == 0 ||
        strncmp(name, "account.updateStatus", 20) == 0 ||
        strncmp(name, "account.getAuthorizations", 25) == 0 ||
        strncmp(name, "contacts.getContacts", 20) == 0) {
        return 1;
    }
    return 0;
}

static void copy_tl_str(const mg_tl_value *obj, const char *field, char *dst, size_t cap) {
    const uint8_t *p = NULL;
    size_t len = 0;
    if (!dst || cap == 0) return;
    dst[0] = 0;
    if (mg_tl_get_bytes(obj, field, &p, &len) == MG_OK && p) {
        size_t cp = len < cap - 1u ? len : cap - 1u;
        memcpy(dst, p, cp);
        dst[cp] = 0;
    }
}

static void extract_username_any(const mg_tl_value *obj, char *dst, size_t cap);
static void extract_user_status(const mg_tl_value *u, char *out_status, size_t cap, uint8_t *out_online);
static void extract_message_preview(const mg_tl_value *m, char *out, size_t cap);
static int64_t extract_peer_id(const mg_tl_value *peer, uint8_t *out_type);
static void process_updates_tree(mg_client *cl, const mg_tl_value *upd, mg_update_events *ev);

static void format_user_title(const mg_tl_value *u, char *dst, size_t cap) {
    char fn[64], ln[64], uname[64], phone[32];
    if (!u || !dst || cap == 0) return;
    dst[0] = 0;
    copy_tl_str(u, "first_name", fn, sizeof(fn));
    copy_tl_str(u, "last_name", ln, sizeof(ln));
    extract_username_any(u, uname, sizeof(uname));
    copy_tl_str(u, "phone", phone, sizeof(phone));
    if (fn[0] && ln[0]) snprintf(dst, cap, "%s %s", fn, ln);
    else if (fn[0]) snprintf(dst, cap, "%s", fn);
    else if (ln[0]) snprintf(dst, cap, "%s", ln);
    else if (uname[0]) snprintf(dst, cap, "@%s", uname);
    else if (phone[0]) snprintf(dst, cap, "+%s", phone);
    else if (mg_tl_has(u, "deleted")) snprintf(dst, cap, "Deleted Account");
}

static void extract_avatar_photo(const mg_tl_value *obj, mg_dialog_record *d) {
    const mg_tl_value *photo = NULL;
    int64_t pid = 0;
    int32_t dc = 0;
    if (!obj || !d) return;
    if (mg_tl_get_obj(obj, "photo", &photo) != MG_OK || !photo || !photo->u.obj.ctor) return;
    if (strcmp(photo->u.obj.ctor->name, "userProfilePhoto") != 0 &&
        strcmp(photo->u.obj.ctor->name, "chatPhoto") != 0) return;
    if (mg_tl_get_i64(photo, "photo_id", &pid) == MG_OK && pid != 0) d->avatar_photo_id = pid;
    if (mg_tl_get_i32(photo, "dc_id", &dc) == MG_OK && dc > 0) d->avatar_dc_id = dc;
}

static void dialog_apply_user(const mg_tl_value *u, mg_dialog_record *d, int is_self) {
    char t[128];
    int64_t ah = 0;
    if (!u || !d) return;
    format_user_title(u, t, sizeof(t));
    if (t[0] && !is_self) snprintf(d->title, sizeof(d->title), "%s", t);
    extract_username_any(u, d->username, sizeof(d->username));
    copy_tl_str(u, "phone", d->phone, sizeof(d->phone));
    if (mg_tl_get_i64(u, "access_hash", &ah) == MG_OK && ah != 0) d->access_hash = ah;
    d->verified = mg_tl_has(u, "verified") ? 1u : 0u;
    extract_avatar_photo(u, d);
    if (!is_self) {
        extract_user_status(u, d->status_text, sizeof(d->status_text), &d->online);
    }
}

static void dialog_apply_chat(const mg_tl_value *ch, mg_dialog_record *d) {
    int64_t ah = 0;
    int32_t pcnt = 0;
    if (!ch || !d) return;
    copy_tl_str(ch, "title", d->title, sizeof(d->title));
    extract_username_any(ch, d->username, sizeof(d->username));
    if (mg_tl_get_i64(ch, "access_hash", &ah) == MG_OK && ah != 0) d->access_hash = ah;
    d->verified = mg_tl_has(ch, "verified") ? 1u : 0u;
    d->is_broadcast = mg_tl_has(ch, "broadcast") ? 1u : 0u;
    d->is_megagroup = mg_tl_has(ch, "megagroup") ? 1u : 0u;
    d->is_member = mg_tl_has(ch, "left") ? 0u : 1u;
    extract_avatar_photo(ch, d);
    if (mg_tl_get_i32(ch, "participants_count", &pcnt) == MG_OK && pcnt > 0) {
        d->participants_count = pcnt;
    }
    /* Groups and channels get their subtitle from participants_count. */
    d->status_text[0] = 0;
    d->online = 0;
}

static void sender_name_from_peer(const mg_tl_value *m, const mg_tl_value *users,
                                  const mg_tl_value *chats, char *out, size_t cap) {
    const mg_tl_value *from_peer = NULL;
    uint8_t ft = 0;
    int64_t pid = 0;
    uint32_t j;
    if (!out || cap == 0) return;
    out[0] = 0;
    if (mg_tl_get_obj(m, "from_id", &from_peer) != MG_OK || !from_peer) return;
    pid = extract_peer_id(from_peer, &ft);
    if (pid == 0) return;
    if (ft == 1 && users) {
        for (j = 0; j < users->u.vec.count; ++j) {
            int64_t uid = 0;
            const mg_tl_value *u = users->u.vec.items[j];
            if (mg_tl_get_i64(u, "id", &uid) == MG_OK && uid == pid) {
                char fn[64], ln[64], uname[64];
                copy_tl_str(u, "first_name", fn, sizeof(fn));
                copy_tl_str(u, "last_name", ln, sizeof(ln));
                if (fn[0] || ln[0]) {
                    snprintf(out, cap, "%s%s%s", fn, ln[0] ? " " : "", ln);
                } else {
                    extract_username_any(u, uname, sizeof(uname));
                    if (uname[0]) snprintf(out, cap, "@%s", uname);
                }
                return;
            }
        }
    } else if (chats) {
        for (j = 0; j < chats->u.vec.count; ++j) {
            int64_t cid = 0;
            const mg_tl_value *ch = chats->u.vec.items[j];
            if (mg_tl_get_i64(ch, "id", &cid) == MG_OK && cid == pid) {
                copy_tl_str(ch, "title", out, cap);
                return;
            }
        }
    }
}

static void dialog_apply_last_message(const mg_tl_value *m, const mg_tl_value *users,
                                      const mg_tl_value *chats, mg_dialog_record *d) {
    if (!m || !d) return;
    extract_message_preview(m, d->preview, sizeof(d->preview));
    mg_tl_get_i32(m, "date", &d->date);
    d->last_outgoing = mg_tl_has(m, "out") ? 1u : 0u;
    d->last_sender[0] = 0;
    if (!d->last_outgoing) {
        sender_name_from_peer(m, users, chats, d->last_sender, sizeof(d->last_sender));
    }
}

static void update_dialog_from_entities(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                        const mg_tl_value *users, const mg_tl_value *chats) {
    mg_dialog_record d;
    uint32_t j;
    int found = 0;
    if (!cl || !cl->store || peer_id == 0) return;
    if (mg_store_get_dialog(cl->store, peer_id, &d) != MG_OK) {
        memset(&d, 0, sizeof(d));
        d.peer_id = peer_id;
        d.peer_type = peer_type;
    }
    if (peer_id == cl->session.self_user_id) {
        snprintf(d.title, sizeof(d.title), "Saved Messages");
        found = 1;
    }
    if (peer_type == 1 && users) {
        for (j = 0; j < users->u.vec.count; ++j) {
            int64_t uid = 0;
            const mg_tl_value *u = users->u.vec.items[j];
            if (mg_tl_get_i64(u, "id", &uid) == MG_OK && uid == peer_id) {
                dialog_apply_user(u, &d, peer_id == cl->session.self_user_id);
                found = 1;
                break;
            }
        }
    } else if (chats) {
        for (j = 0; j < chats->u.vec.count; ++j) {
            int64_t cid = 0;
            const mg_tl_value *ch = chats->u.vec.items[j];
            if (mg_tl_get_i64(ch, "id", &cid) == MG_OK && cid == peer_id) {
                dialog_apply_chat(ch, &d);
                found = 1;
                break;
            }
        }
    }
    if (found && d.title[0]) {
        mg_store_upsert_dialog(cl->store, &d);
    }
}

static mg_tl_value *build_input_peer(mg_arena *a, int64_t peer_id, uint8_t peer_type, int64_t access_hash) {
    mg_tl_value *p;
    if (peer_type == 3) {
        p = mg_tl_new_obj(a, "inputPeerChannel");
        if (p) {
            mg_tl_set_i64(a, p, "channel_id", peer_id);
            mg_tl_set_i64(a, p, "access_hash", access_hash);
        }
    } else if (peer_type == 2) {
        p = mg_tl_new_obj(a, "inputPeerChat");
        if (p) mg_tl_set_i64(a, p, "chat_id", peer_id);
    } else {
        p = mg_tl_new_obj(a, "inputPeerUser");
        if (p) {
            mg_tl_set_i64(a, p, "user_id", peer_id);
            mg_tl_set_i64(a, p, "access_hash", access_hash);
        }
    }
    return p;
}

static void load_upd_state(mg_client *cl) {
    char buf[32];
    if (!cl || !cl->store) return;
    if (mg_store_get_kv(cl->store, "upd_pts", buf, sizeof(buf)) == MG_OK) cl->pts = atoi(buf);
    if (mg_store_get_kv(cl->store, "upd_qts", buf, sizeof(buf)) == MG_OK) cl->qts = atoi(buf);
    if (mg_store_get_kv(cl->store, "upd_date", buf, sizeof(buf)) == MG_OK) cl->upd_date = atoi(buf);
    if (mg_store_get_kv(cl->store, "upd_seq", buf, sizeof(buf)) == MG_OK) cl->seq = atoi(buf);
}

static void save_upd_state(mg_client *cl) {
    char buf[32];
    if (!cl || !cl->store) return;
    snprintf(buf, sizeof(buf), "%d", (int)cl->pts);  mg_store_set_kv(cl->store, "upd_pts", buf);
    snprintf(buf, sizeof(buf), "%d", (int)cl->qts);  mg_store_set_kv(cl->store, "upd_qts", buf);
    snprintf(buf, sizeof(buf), "%d", (int)cl->upd_date); mg_store_set_kv(cl->store, "upd_date", buf);
    snprintf(buf, sizeof(buf), "%d", (int)cl->seq);  mg_store_set_kv(cl->store, "upd_seq", buf);
}

static void events_add_peer(mg_update_events *ev, int64_t peer_id) {
    size_t i;
    if (!ev || peer_id == 0) return;
    ev->dialogs_dirty = 1;
    for (i = 0; i < ev->changed_peer_count; ++i) {
        if (ev->changed_peers[i] == peer_id) return;
    }
    if (ev->changed_peer_count < 32u) {
        ev->changed_peers[ev->changed_peer_count++] = peer_id;
    }
}

static void on_mt_updates_cb(void *ctx, const mg_tl_value *updates);

static void client_seal_credentials(mg_client *cl, int32_t api_id, const char *api_hash) {
    uint64_t r = 0;
    size_t len = api_hash ? strlen(api_hash) : 0u;
    size_t i;
    if (len >= sizeof(cl->api_hash_enc)) len = sizeof(cl->api_hash_enc) - 1u;
    mg_random_u64(&r);
    cl->api_id_mask = (int32_t)(r & 0x7fffffffu);
    cl->api_id_enc = api_id ^ cl->api_id_mask;
    mg_random_bytes(cl->api_hash_mask, sizeof(cl->api_hash_mask));
    memset(cl->api_hash_enc, 0, sizeof(cl->api_hash_enc));
    for (i = 0; i < len; ++i) {
        cl->api_hash_enc[i] = (uint8_t)api_hash[i] ^ cl->api_hash_mask[i];
    }
    cl->api_hash_len = len;
}

static void client_unseal_credentials(const mg_client *cl, int32_t *out_api_id, char *out_hash, size_t hash_cap) {
    size_t i;
    if (out_api_id) *out_api_id = cl ? (cl->api_id_enc ^ cl->api_id_mask) : 0;
    if (out_hash && hash_cap > 0) {
        size_t lim = (cl && cl->api_hash_len < hash_cap - 1u) ? cl->api_hash_len : (hash_cap - 1u);
        for (i = 0; cl && i < lim; ++i) {
            out_hash[i] = (char)(cl->api_hash_enc[i] ^ cl->api_hash_mask[i]);
        }
        out_hash[cl ? lim : 0u] = '\0';
    }
}

mg_client *mg_client_new(mg_store *store,
                         int32_t api_id,
                         const char *api_hash,
                         const char *app_version,
                         const char *device_model,
                         const char *system_version,
                         const char *lang_code) {
    pthread_mutexattr_t attr;
    mg_client *cl = (mg_client *)calloc(1, sizeof(*cl));
    if (!cl) return NULL;
    pthread_mutexattr_init(&attr);
    pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&cl->rpc_mu, &attr);
    pthread_mutexattr_destroy(&attr);
    pthread_mutex_init(&cl->media_mu, NULL);
    {
        int si, di;
        for (si = 0; si < 7; ++si) {
            for (di = 0; di < 6; ++di) pthread_mutex_init(&cl->slot_mu[si][di], NULL);
        }
    }
    cl->store = store;
    client_seal_credentials(cl, api_id, api_hash);
    cl->mt = mg_mt_client_new(api_id, app_version, device_model, system_version, lang_code);
    if (!cl->mt) {
        pthread_mutex_destroy(&cl->rpc_mu);
        pthread_mutex_destroy(&cl->media_mu);
        free(cl);
        return NULL;
    }
    mg_mt_client_set_update_callback(cl->mt, on_mt_updates_cb, cl);
    if (store && mg_store_load_session(store, &cl->session) == MG_OK) {
        if (cl->session.dc_id >= 1 && cl->session.dc_id <= 5) {
            mg_mt_client_set_dc(cl->mt, cl->session.dc_id, NULL, 443, 0);
            mg_mt_client_set_auth_key(cl->mt, cl->session.auth_key, cl->session.salt, cl->session.time_offset);
            cl->authorized = (cl->session.self_user_id != 0);
            if (cl->authorized) {
                /* Authorized session never sends api_hash — wipe sealed copy immediately. */
                mg_secure_zero(cl->api_hash_enc, sizeof(cl->api_hash_enc));
                mg_secure_zero(cl->api_hash_mask, sizeof(cl->api_hash_mask));
                cl->api_hash_len = 0;
            }
        }
        load_upd_state(cl);
    } else {
        cl->session.dc_id = 2;
    }
    return cl;
}

void mg_client_free(mg_client *cl) {
    int i, k;
    if (!cl) return;
    if (cl->mt) mg_mt_client_free(cl->mt);
    for (i = 0; i < 6; ++i) {
        if (cl->media_mt[i]) {
            mg_mt_client_free(cl->media_mt[i]);
            cl->media_mt[i] = NULL;
        }
        for (k = 0; k < 2; ++k) {
            if (cl->video_mt[k][i]) {
                mg_mt_client_free(cl->video_mt[k][i]);
                cl->video_mt[k][i] = NULL;
            }
        }
        for (k = 0; k < 4; ++k) {
            if (cl->thumb_mt[k][i]) {
                mg_mt_client_free(cl->thumb_mt[k][i]);
                cl->thumb_mt[k][i] = NULL;
            }
        }
    }
    for (i = 0; i < 7; ++i) {
        for (k = 0; k < 6; ++k) pthread_mutex_destroy(&cl->slot_mu[i][k]);
    }
    pthread_mutex_destroy(&cl->rpc_mu);
    pthread_mutex_destroy(&cl->media_mu);
    mg_secure_zero(cl->api_hash_enc, sizeof(cl->api_hash_enc));
    mg_secure_zero(cl->api_hash_mask, sizeof(cl->api_hash_mask));
    cl->api_id_enc = 0;
    cl->api_id_mask = 0;
    cl->api_hash_len = 0;
    mg_secure_zero(&cl->session, sizeof(cl->session));
    free(cl);
}

int mg_client_is_authorized(const mg_client *cl) {
    return cl && cl->authorized;
}

const mg_session_blob *mg_client_session(const mg_client *cl) {
    return cl ? &cl->session : NULL;
}

static void save_mt_state(mg_client *cl) {
    if (!cl || !cl->store) return;
    mg_mt_client_get_auth_state(cl->mt, cl->session.auth_key, &cl->session.salt,
                                &cl->session.time_offset, &cl->session.dc_id);
    mg_store_save_session(cl->store, &cl->session);
}

static int gate_allow_mtproto(mg_mt_rpc_error *err, char *out_err, size_t err_cap) {
    if (mg_version_gate_is_mtproto_allowed()) return 1;
    if (err) {
        memset(err, 0, sizeof(*err));
        err->error_code = 426;
        snprintf(err->error_message, sizeof(err->error_message), "VERSION_GATE_BLOCKED");
    }
    if (out_err && err_cap) {
        snprintf(out_err, err_cap, "VERSION_GATE_BLOCKED");
    }
    return 0;
}

static mg_status rpc_with_migrate(mg_client *cl, mg_arena *arena, const mg_tl_value *req,
                                  mg_tl_value **res, mg_mt_rpc_error *err) {
    mg_status s;
    if (!gate_allow_mtproto(err, NULL, 0)) {
        return MG_E_STATE;
    }
    pthread_mutex_lock(&cl->rpc_mu);
    if (is_background_flood_blocked(cl, req)) {
        if (err) {
            int64_t left = cl->flood_until_ts - (int64_t)time(NULL);
            if (left < 1) left = 1;
            memset(err, 0, sizeof(*err));
            err->error_code = 420;
            snprintf(err->error_message, sizeof(err->error_message), "FLOOD_WAIT_%lld", (long long)left);
        }
        pthread_mutex_unlock(&cl->rpc_mu);
        return MG_E_NET;
    }
    s = mg_mt_client_rpc(cl->mt, arena, req, res, err);
    if (s == MG_E_NET && err && err->error_code == 420) {
        record_flood_wait(&cl->flood_until_ts, err);
        pthread_mutex_unlock(&cl->rpc_mu);
        return s;
    }
    if (s == MG_E_NET && err && err->error_code == 303) {
        const char *msg = err->error_message;
        const char *prefixes[] = { "PHONE_MIGRATE_", "NETWORK_MIGRATE_", "USER_MIGRATE_" };
        size_t i;
        for (i = 0; i < 3u; ++i) {
            size_t plen = strlen(prefixes[i]);
            if (strncmp(msg, prefixes[i], plen) == 0) {
                int16_t new_dc = (int16_t)atoi(msg + plen);
                if (new_dc >= 1 && new_dc <= 5) {
                    mg_mt_client_set_dc(cl->mt, new_dc, NULL, 443, 0);
                    s = mg_mt_client_rpc(cl->mt, arena, req, res, err);
                    if (s == MG_E_NET && err && err->error_code == 420) {
                        record_flood_wait(&cl->flood_until_ts, err);
                    }
                    if (s == MG_OK) save_mt_state(cl);
                    pthread_mutex_unlock(&cl->rpc_mu);
                    return s;
                }
            }
        }
    }
    if (s == MG_OK) save_mt_state(cl);
    pthread_mutex_unlock(&cl->rpc_mu);
    return s;
}

static int32_t extract_sent_code_length(const mg_tl_value *res) {
    const mg_tl_value *ctype = NULL;
    int32_t len = 0;
    if (!res) return 0;
    if (mg_tl_get_obj(res, "type", &ctype) == MG_OK && ctype) {
        if (mg_tl_get_i32(ctype, "length", &len) == MG_OK && len >= 4 && len <= 8) {
            return len;
        }
    }
    return 0;
}

mg_status mg_client_send_code(mg_client *cl, const char *phone, mg_auth_code_info *out_info, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *settings, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !phone || !out_info) return MG_E_ARG;
    memset(out_info, 0, sizeof(*out_info));

    mg_arena_init(&a, 4096u, 256u * 1024u);
    req = mg_tl_new_obj(&a, "auth.sendCode");
    settings = mg_tl_new_obj(&a, "codeSettings");
    if (!req || !settings) { mg_arena_free(&a); return MG_E_NOMEM; }
    {
        int32_t aid = 0;
        char ahash[64];
        client_unseal_credentials(cl, &aid, ahash, sizeof(ahash));
        mg_tl_set_str(&a, req, "phone_number", phone);
        mg_tl_set_i32(&a, req, "api_id", aid);
        mg_tl_set_str(&a, req, "api_hash", ahash);
        mg_secure_zero(ahash, sizeof(ahash));
        aid = 0;
    }
    mg_tl_set(req, "settings", settings);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        copy_tl_str(res, "phone_code_hash", out_info->phone_code_hash, sizeof(out_info->phone_code_hash));
        mg_tl_get_i32(res, "timeout", &out_info->timeout);
        out_info->code_length = extract_sent_code_length(res);
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free_secure(&a);
    return s;
}

mg_status mg_client_resend_code(mg_client *cl, const char *phone, const char *phone_code_hash,
                                mg_auth_code_info *out_info, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (out_info) memset(out_info, 0, sizeof(*out_info));
    if (!cl || !phone || !phone[0] || !phone_code_hash || !phone_code_hash[0]) return MG_E_ARG;

    mg_arena_init(&a, 4096u, 256u * 1024u);
    req = mg_tl_new_obj(&a, "auth.resendCode");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_str(&a, req, "phone_number", phone);
    mg_tl_set_str(&a, req, "phone_code_hash", phone_code_hash);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res && out_info) {
        copy_tl_str(res, "phone_code_hash", out_info->phone_code_hash, sizeof(out_info->phone_code_hash));
        mg_tl_get_i32(res, "timeout", &out_info->timeout);
        out_info->code_length = extract_sent_code_length(res);
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

static void handle_auth_result(mg_client *cl, const mg_tl_value *res) {
    const mg_tl_value *user = NULL;
    if (mg_tl_get_obj(res, "user", &user) == MG_OK && user) {
        mg_tl_get_i64(user, "id", &cl->session.self_user_id);
        copy_tl_str(user, "first_name", cl->session.self_first_name, sizeof(cl->session.self_first_name));
        copy_tl_str(user, "last_name", cl->session.self_last_name, sizeof(cl->session.self_last_name));
        copy_tl_str(user, "username", cl->session.self_username, sizeof(cl->session.self_username));
        copy_tl_str(user, "phone", cl->session.self_phone, sizeof(cl->session.self_phone));
        cl->authorized = 1;
        /* Once authorized, api_hash is never needed again — wipe from RAM immediately. */
        mg_secure_zero(cl->api_hash_enc, sizeof(cl->api_hash_enc));
        mg_secure_zero(cl->api_hash_mask, sizeof(cl->api_hash_mask));
        cl->api_hash_len = 0;
        save_mt_state(cl);
    }
}

mg_status mg_client_sign_in(mg_client *cl, const char *phone, const char *phone_code_hash, const char *code,
                            int *out_need_2fa, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_need_2fa) *out_need_2fa = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !phone || !phone_code_hash || !code) return MG_E_ARG;

    mg_arena_init(&a, 4096u, 256u * 1024u);
    req = mg_tl_new_obj(&a, "auth.signIn");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_str(&a, req, "phone_number", phone);
    mg_tl_set_str(&a, req, "phone_code_hash", phone_code_hash);
    mg_tl_set_str(&a, req, "phone_code", code);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        handle_auth_result(cl, res);
    } else {
        if (strcmp(err.error_message, "SESSION_PASSWORD_NEEDED") == 0 && out_need_2fa) {
            *out_need_2fa = 1;
        }
        if (out_err && err_cap) {
            snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
        }
    }
    mg_arena_free_secure(&a);
    return s;
}

static void encode_base64url(const uint8_t *in, size_t len, char *out, size_t cap) {
    static const char tbl[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    size_t i = 0, pos = 0;
    if (!out || cap == 0) return;
    while (i < len && pos + 5u < cap) {
        size_t left = len - i;
        uint32_t a = in[i++];
        uint32_t b = (i < len) ? in[i++] : 0u;
        uint32_t c = (i < len) ? in[i++] : 0u;
        uint32_t triple = (a << 16) | (b << 8) | c;
        out[pos++] = tbl[(triple >> 18) & 0x3fu];
        out[pos++] = tbl[(triple >> 12) & 0x3fu];
        if (left > 1u) out[pos++] = tbl[(triple >> 6) & 0x3fu];
        if (left > 2u) out[pos++] = tbl[triple & 0x3fu];
    }
    out[pos] = '\0';
}

mg_status mg_client_export_login_token(mg_client *cl, char *out_url, size_t url_cap, int32_t *out_expires,
                                       int *out_logged_in, int *out_need_2fa, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *vec, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_url && url_cap) out_url[0] = '\0';
    if (out_expires) *out_expires = 0;
    if (out_logged_in) *out_logged_in = 0;
    if (out_need_2fa) *out_need_2fa = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl) return MG_E_ARG;

    mg_arena_init(&a, 4096u, 256u * 1024u);
    req = mg_tl_new_obj(&a, "auth.exportLoginToken");
    vec = mg_tl_new_vec(&a, 0u);
    if (!req || !vec) { mg_arena_free(&a); return MG_E_NOMEM; }
    {
        int32_t aid = 0;
        char ahash[64];
        client_unseal_credentials(cl, &aid, ahash, sizeof(ahash));
        mg_tl_set_i32(&a, req, "api_id", aid);
        mg_tl_set_str(&a, req, "api_hash", ahash);
        mg_secure_zero(ahash, sizeof(ahash));
        aid = 0;
    }
    mg_tl_set(req, "except_ids", vec);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        if (mg_tl_is(res, MG_TL_ID_auth_loginTokenMigrateTo)) {
            int32_t dc_id = 0;
            const uint8_t *tok = NULL;
            size_t tok_len = 0;
            if (mg_tl_get_i32(res, "dc_id", &dc_id) == MG_OK &&
                mg_tl_get_bytes(res, "token", &tok, &tok_len) == MG_OK &&
                dc_id >= 1 && dc_id <= 5) {
                mg_tl_value *imp = mg_tl_new_obj(&a, "auth.importLoginToken");
                if (imp) {
                    mg_tl_set_bytes(&a, imp, "token", tok, tok_len);
                    mg_mt_client_set_dc(cl->mt, (int16_t)dc_id, NULL, 443, 0);
                    res = NULL;
                    s = rpc_with_migrate(cl, &a, imp, &res, &err);
                }
            }
        }
        if (s == MG_OK && res) {
            if (mg_tl_is(res, MG_TL_ID_auth_loginTokenSuccess)) {
                const mg_tl_value *auth = NULL;
                if (mg_tl_get_obj(res, "authorization", &auth) == MG_OK && auth) {
                    handle_auth_result(cl, auth);
                    if (out_logged_in) *out_logged_in = cl->authorized ? 1 : 0;
                }
            } else if (mg_tl_is(res, MG_TL_ID_auth_loginToken)) {
                const uint8_t *tok = NULL;
                size_t tok_len = 0;
                int32_t exp = 0;
                char b64[512];
                mg_tl_get_i32(res, "expires", &exp);
                if (out_expires) *out_expires = exp;
                if (mg_tl_get_bytes(res, "token", &tok, &tok_len) == MG_OK && tok && out_url && url_cap > 0) {
                    encode_base64url(tok, tok_len, b64, sizeof(b64));
                    snprintf(out_url, url_cap, "tg://login?token=%s", b64);
                }
            }
        }
    }

    if (s != MG_OK) {
        if (strcmp(err.error_message, "SESSION_PASSWORD_NEEDED") == 0 && out_need_2fa) {
            *out_need_2fa = 1;
        }
        if (out_err && err_cap) {
            snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
        }
    }

    mg_arena_free_secure(&a);
    return s;
}

static void sha256_salted(const uint8_t *data, size_t data_len,
                          const uint8_t *salt, size_t salt_len,
                          uint8_t out[MG_SHA256_LEN]) {
    mg_slice parts[3];
    parts[0].data = salt;     parts[0].len = salt_len;
    parts[1].data = data;     parts[1].len = data_len;
    parts[2].data = salt;     parts[2].len = salt_len;
    mg_sha256(parts, 3u, out);
}

mg_status mg_client_check_password(mg_client *cl, const char *password, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *get_pw, *pw_res = NULL;
    const mg_tl_value *algo = NULL;
    mg_mt_rpc_error err;
    const uint8_t *salt1 = NULL, *salt2 = NULL, *p_bytes = NULL, *b_bytes = NULL;
    size_t s1_len = 0, s2_len = 0, p_len = 0, b_len = 0;
    int32_t g_val = 0;
    int64_t srp_id = 0;
    uint8_t ph1[32], pbkdf[64], ph2[32], x_buf[32];
    uint8_t p_pad[256], g_pad[256], a_pad[256], b_pad[256], s_pad[256];
    uint8_t a_rand[256], k_hash[32], u_hash[32], K_hash[32], m1[32];
    uint8_t hp[32], hg[32], hpg[32], hs1[32], hs2[32];
    mg_bn *bn_p = NULL, *bn_g = NULL, *bn_x = NULL, *bn_k = NULL, *bn_v = NULL;
    mg_bn *bn_a = NULL, *bn_A = NULL, *bn_B = NULL, *bn_u = NULL;
    mg_bn *bn_kv = NULL, *bn_base = NULL, *bn_ux = NULL, *bn_exp = NULL, *bn_S = NULL;
    mg_slice parts[6];
    size_t i;
    mg_status s;

    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !password) return MG_E_ARG;

    mg_arena_init(&a, 8192u, 512u * 1024u);
    get_pw = mg_tl_new_obj(&a, "account.getPassword");
    if (!get_pw) { mg_arena_free(&a); return MG_E_NOMEM; }
    s = rpc_with_migrate(cl, &a, get_pw, &pw_res, &err);
    if (s != MG_OK || !pw_res) {
        if (out_err && err_cap) snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
        mg_arena_free(&a);
        return s;
    }

    if (mg_tl_get_obj(pw_res, "current_algo", &algo) != MG_OK ||
        mg_tl_get_i64(pw_res, "srp_id", &srp_id) != MG_OK ||
        mg_tl_get_bytes(pw_res, "srp_B", &b_bytes, &b_len) != MG_OK ||
        mg_tl_get_bytes(algo, "salt1", &salt1, &s1_len) != MG_OK ||
        mg_tl_get_bytes(algo, "salt2", &salt2, &s2_len) != MG_OK ||
        mg_tl_get_i32(algo, "g", &g_val) != MG_OK ||
        mg_tl_get_bytes(algo, "p", &p_bytes, &p_len) != MG_OK || p_len != 256u || b_len == 0 || b_len > 256u) {
        if (out_err && err_cap) snprintf(out_err, err_cap, "Unsupported 2FA SRP parameters");
        mg_arena_free(&a);
        return MG_E_UNSUPPORTED;
    }

    sha256_salted((const uint8_t *)password, strlen(password), salt1, s1_len, ph1);
    sha256_salted(ph1, sizeof(ph1), salt2, s2_len, x_buf);
    mg_pbkdf2_sha512(x_buf, sizeof(x_buf), salt1, s1_len, 100000u, pbkdf, sizeof(pbkdf));
    sha256_salted(pbkdf, sizeof(pbkdf), salt2, s2_len, ph2);

    memset(p_pad, 0, sizeof(p_pad));
    memcpy(p_pad, p_bytes, 256u);
    memset(g_pad, 0, sizeof(g_pad));
    g_pad[252] = (uint8_t)((uint32_t)g_val >> 24);
    g_pad[253] = (uint8_t)((uint32_t)g_val >> 16);
    g_pad[254] = (uint8_t)((uint32_t)g_val >> 8);
    g_pad[255] = (uint8_t)((uint32_t)g_val);
    memset(b_pad, 0, sizeof(b_pad));
    memcpy(b_pad + (256u - b_len), b_bytes, b_len);

    parts[0].data = p_pad; parts[0].len = 256u;
    parts[1].data = g_pad; parts[1].len = 256u;
    mg_sha256(parts, 2u, k_hash);

    mg_random_bytes(a_rand, sizeof(a_rand));
    bn_p = mg_bn_from_bin(p_pad, 256u);
    bn_g = mg_bn_from_u64((uint64_t)g_val);
    bn_x = mg_bn_from_bin(ph2, sizeof(ph2));
    bn_k = mg_bn_from_bin(k_hash, sizeof(k_hash));
    bn_a = mg_bn_from_bin(a_rand, sizeof(a_rand));
    bn_B = mg_bn_from_bin(b_pad, 256u);

    bn_v = mg_bn_mod_exp(bn_g, bn_x, bn_p);
    bn_A = mg_bn_mod_exp(bn_g, bn_a, bn_p);
    mg_bn_to_bin_padded(bn_A, a_pad, 256u);

    parts[0].data = a_pad; parts[0].len = 256u;
    parts[1].data = b_pad; parts[1].len = 256u;
    mg_sha256(parts, 2u, u_hash);
    bn_u = mg_bn_from_bin(u_hash, sizeof(u_hash));

    bn_kv = mg_bn_mod_mul(bn_k, bn_v, bn_p);
    bn_base = mg_bn_mod_sub(bn_B, bn_kv, bn_p);
    bn_ux = mg_bn_mul(bn_u, bn_x);
    bn_exp = mg_bn_add(bn_a, bn_ux);
    bn_S = mg_bn_mod_exp(bn_base, bn_exp, bn_p);
    mg_bn_to_bin_padded(bn_S, s_pad, 256u);

    mg_sha256_one(s_pad, 256u, K_hash);
    mg_sha256_one(p_pad, 256u, hp);
    mg_sha256_one(g_pad, 256u, hg);
    for (i = 0; i < 32u; ++i) hpg[i] = hp[i] ^ hg[i];
    mg_sha256_one(salt1, s1_len, hs1);
    mg_sha256_one(salt2, s2_len, hs2);

    parts[0].data = hpg;    parts[0].len = 32u;
    parts[1].data = hs1;    parts[1].len = 32u;
    parts[2].data = hs2;    parts[2].len = 32u;
    parts[3].data = a_pad;  parts[3].len = 256u;
    parts[4].data = b_pad;  parts[4].len = 256u;
    parts[5].data = K_hash; parts[5].len = 32u;
    mg_sha256(parts, 6u, m1);

    mg_bn_free(bn_p); mg_bn_free(bn_g); mg_bn_free(bn_x); mg_bn_free(bn_k); mg_bn_free(bn_v);
    mg_bn_free(bn_a); mg_bn_free(bn_A); mg_bn_free(bn_B); mg_bn_free(bn_u);
    mg_bn_free(bn_kv); mg_bn_free(bn_base); mg_bn_free(bn_ux); mg_bn_free(bn_exp); mg_bn_free(bn_S);
    mg_secure_zero(ph1, sizeof(ph1));
    mg_secure_zero(pbkdf, sizeof(pbkdf));
    mg_secure_zero(ph2, sizeof(ph2));
    mg_secure_zero(x_buf, sizeof(x_buf));
    mg_secure_zero(a_rand, sizeof(a_rand));
    mg_secure_zero(s_pad, sizeof(s_pad));
    mg_secure_zero(K_hash, sizeof(K_hash));

    {
        mg_tl_value *chk = mg_tl_new_obj(&a, "auth.checkPassword");
        mg_tl_value *srp = mg_tl_new_obj(&a, "inputCheckPasswordSRP");
        mg_tl_value *res = NULL;
        if (!chk || !srp) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_set_i64(&a, srp, "srp_id", srp_id);
        mg_tl_set_bytes(&a, srp, "A", a_pad, 256u);
        mg_tl_set_bytes(&a, srp, "M1", m1, 32u);
        mg_tl_set(chk, "password", srp);
        s = rpc_with_migrate(cl, &a, chk, &res, &err);
        if (s == MG_OK && res) {
            handle_auth_result(cl, res);
        } else if (out_err && err_cap) {
            snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
        }
    }

    mg_arena_free_secure(&a);
    return s;
}

static void extract_username_any(const mg_tl_value *obj, char *dst, size_t cap) {
    const mg_tl_value *vec = NULL;
    if (!dst || cap == 0) return;
    dst[0] = 0;
    copy_tl_str(obj, "username", dst, cap);
    if (dst[0]) return;
    if (mg_tl_get_vec(obj, "usernames", &vec) == MG_OK && vec && vec->u.vec.count > 0) {
        uint32_t i;
        for (i = 0; i < vec->u.vec.count; ++i) {
            const mg_tl_value *un = vec->u.vec.items[i];
            if (mg_tl_has(un, "active")) {
                copy_tl_str(un, "username", dst, cap);
                if (dst[0]) return;
            }
        }
        copy_tl_str(vec->u.vec.items[0], "username", dst, cap);
    }
}

static void extract_user_status(const mg_tl_value *u, char *out_status, size_t cap, uint8_t *out_online) {
    const mg_tl_value *st = NULL;
    if (out_online) *out_online = 0u;
    if (out_status && cap) out_status[0] = '\0';
    if (!u) return;
    if (mg_tl_has(u, "bot")) {
        if (out_status && cap) snprintf(out_status, cap, "bot");
        return;
    }
    if (mg_tl_get_obj(u, "status", &st) != MG_OK || !st || !st->u.obj.ctor) return;
    {
        const char *cname = st->u.obj.ctor->name;
        if (strcmp(cname, "userStatusOnline") == 0) {
            int32_t exp = 0;
            mg_tl_get_i32(st, "expires", &exp);
            if (exp > 0) {
                if (out_online) *out_online = ((int64_t)time(NULL) < (int64_t)exp) ? 1u : 0u;
                if (out_status && cap) snprintf(out_status, cap, "online:%d", (int)exp);
            } else {
                if (out_online) *out_online = 1u;
                if (out_status && cap) snprintf(out_status, cap, "online");
            }
        } else if (strcmp(cname, "userStatusRecently") == 0) {
            if (out_status && cap) snprintf(out_status, cap, "recently");
        } else if (strcmp(cname, "userStatusLastWeek") == 0) {
            if (out_status && cap) snprintf(out_status, cap, "within a week");
        } else if (strcmp(cname, "userStatusLastMonth") == 0) {
            if (out_status && cap) snprintf(out_status, cap, "within a month");
        } else if (strcmp(cname, "userStatusOffline") == 0) {
            int32_t was = 0;
            if (mg_tl_get_i32(st, "was_online", &was) == MG_OK && was > 0 && out_status && cap) {
                snprintf(out_status, cap, "seen:%d", (int)was);
            }
        }
    }
}

static void extract_message_preview(const mg_tl_value *m, char *out, size_t cap);
static int64_t extract_peer_id(const mg_tl_value *peer, uint8_t *out_type);

static void extract_photo_from_message(const mg_tl_value *m, mg_message_record *rec) {
    const mg_tl_value *media = NULL, *photo = NULL, *sizes = NULL;
    const uint8_t *fref = NULL;
    size_t flen = 0;
    uint32_t i;
    int32_t best_w = 0, best_h = 0;
    char best_type[8] = {0};

    if (!m || !rec) return;
    if (mg_tl_get_obj(m, "media", &media) != MG_OK || !media || !media->u.obj.ctor) return;
    if (strcmp(media->u.obj.ctor->name, "messageMediaPhoto") != 0) return;
    if (mg_tl_get_obj(media, "photo", &photo) != MG_OK || !photo) return;
    if (mg_tl_get_i64(photo, "id", &rec->photo_id) != MG_OK || rec->photo_id == 0) return;

    mg_tl_get_i64(photo, "access_hash", &rec->photo_access_hash);
    mg_tl_get_i32(photo, "dc_id", &rec->photo_dc_id);
    if (mg_tl_get_bytes(photo, "file_reference", &fref, &flen) == MG_OK && fref && flen <= sizeof(rec->photo_file_ref)) {
        memcpy(rec->photo_file_ref, fref, flen);
        rec->photo_file_ref_len = (uint8_t)flen;
    }

    if (mg_tl_get_vec(photo, "sizes", &sizes) == MG_OK && sizes) {
        for (i = 0; i < sizes->u.vec.count; ++i) {
            const mg_tl_value *sz = sizes->u.vec.items[i];
            char tstr[8] = {0};
            int32_t w = 0, h = 0;
            if (!sz || !sz->u.obj.ctor) continue;
            if (strcmp(sz->u.obj.ctor->name, "photoStrippedSize") == 0) {
                const uint8_t *sb = NULL;
                size_t slen = 0;
                if (mg_tl_get_bytes(sz, "bytes", &sb, &slen) == MG_OK && sb && slen >= 3 && slen <= sizeof(rec->stripped_thumb)) {
                    memcpy(rec->stripped_thumb, sb, slen);
                    rec->stripped_thumb_len = (uint8_t)slen;
                }
                continue;
            }
            if (strcmp(sz->u.obj.ctor->name, "photoSize") != 0 &&
                strcmp(sz->u.obj.ctor->name, "photoSizeProgressive") != 0 &&
                strcmp(sz->u.obj.ctor->name, "photoCachedSize") != 0) continue;
            copy_tl_str(sz, "type", tstr, sizeof(tstr));
            mg_tl_get_i32(sz, "w", &w);
            mg_tl_get_i32(sz, "h", &h);
            if (!tstr[0]) continue;
            if (strcmp(tstr, "x") == 0) {
                snprintf(best_type, sizeof(best_type), "%s", tstr);
                best_w = w; best_h = h;
            } else if (strcmp(best_type, "x") != 0 &&
                       (strcmp(tstr, "y") == 0 || strcmp(tstr, "m") == 0 || best_type[0] == 0)) {
                snprintf(best_type, sizeof(best_type), "%s", tstr);
                best_w = w; best_h = h;
            }
        }
    }
    if (!best_type[0]) snprintf(best_type, sizeof(best_type), "x");
    rec->media_type = 1u;
    snprintf(rec->photo_thumb_type, sizeof(rec->photo_thumb_type), "%s", best_type);
    rec->photo_w = best_w > 0 ? best_w : 640;
    rec->photo_h = best_h > 0 ? best_h : 480;
}

static void pick_document_thumb(const mg_tl_value *doc, mg_message_record *rec) {
    const mg_tl_value *thumbs = NULL;
    uint32_t i;
    int32_t best_w = 0, best_h = 0;
    char best_type[8] = {0};
    if (!doc || !rec) return;
    if (mg_tl_get_vec(doc, "thumbs", &thumbs) != MG_OK || !thumbs) return;
    for (i = 0; i < thumbs->u.vec.count; ++i) {
        const mg_tl_value *sz = thumbs->u.vec.items[i];
        char tstr[8] = {0};
        int32_t w = 0, h = 0;
        if (!sz || !sz->u.obj.ctor) continue;
        if (strcmp(sz->u.obj.ctor->name, "photoStrippedSize") == 0) {
            const uint8_t *sb = NULL;
            size_t slen = 0;
            if (mg_tl_get_bytes(sz, "bytes", &sb, &slen) == MG_OK && sb && slen >= 3 && slen <= sizeof(rec->stripped_thumb)) {
                memcpy(rec->stripped_thumb, sb, slen);
                rec->stripped_thumb_len = (uint8_t)slen;
            }
            continue;
        }
        if (strcmp(sz->u.obj.ctor->name, "photoSize") != 0 &&
            strcmp(sz->u.obj.ctor->name, "photoSizeProgressive") != 0 &&
            strcmp(sz->u.obj.ctor->name, "photoCachedSize") != 0) continue;
        copy_tl_str(sz, "type", tstr, sizeof(tstr));
        mg_tl_get_i32(sz, "w", &w);
        mg_tl_get_i32(sz, "h", &h);
        if (!tstr[0]) continue;
        if (strcmp(tstr, "m") == 0) {
            snprintf(best_type, sizeof(best_type), "%s", tstr);
            best_w = w; best_h = h;
        } else if (strcmp(best_type, "m") != 0 &&
                   (best_type[0] == 0 || (w > 0 && w <= 400 && w > best_w) || (best_w == 0 && w > best_w))) {
            snprintf(best_type, sizeof(best_type), "%s", tstr);
            best_w = w; best_h = h;
        }
    }
    if (best_type[0]) {
        snprintf(rec->doc_thumb_type, sizeof(rec->doc_thumb_type), "%s", best_type);
        rec->doc_w = best_w > 0 ? best_w : rec->doc_w;
        rec->doc_h = best_h > 0 ? best_h : rec->doc_h;
    }
}

static void extract_document_object(const mg_tl_value *doc, int is_round, int is_voice, int is_video_media,
                                    mg_message_record *rec) {
    const mg_tl_value *attrs = NULL;
    const uint8_t *fref = NULL;
    size_t flen = 0;
    uint32_t i;
    int has_sticker = 0, has_animated = 0, has_video = 0, has_voice_attr = 0;

    if (!doc || !rec) return;
    if (mg_tl_get_i64(doc, "id", &rec->doc_id) != MG_OK || rec->doc_id == 0) return;

    mg_tl_get_i64(doc, "access_hash", &rec->doc_access_hash);
    mg_tl_get_i32(doc, "dc_id", &rec->doc_dc_id);
    {
        int64_t dsize = 0;
        if (mg_tl_get_i64(doc, "size", &dsize) == MG_OK) {
            rec->doc_size = (int32_t)(dsize > 2147483647LL ? 2147483647LL : dsize);
        }
    }
    copy_tl_str(doc, "mime_type", rec->doc_mime, sizeof(rec->doc_mime));
    if (mg_tl_get_bytes(doc, "file_reference", &fref, &flen) == MG_OK && fref && flen <= sizeof(rec->doc_file_ref)) {
        memcpy(rec->doc_file_ref, fref, flen);
        rec->doc_file_ref_len = (uint8_t)flen;
    }
    pick_document_thumb(doc, rec);

    if (mg_tl_get_vec(doc, "attributes", &attrs) == MG_OK && attrs) {
        for (i = 0; i < attrs->u.vec.count; ++i) {
            const mg_tl_value *attr = attrs->u.vec.items[i];
            const char *name;
            if (!attr || !attr->u.obj.ctor) continue;
            name = attr->u.obj.ctor->name;
            if (strcmp(name, "documentAttributeSticker") == 0) {
                has_sticker = 1;
                copy_tl_str(attr, "alt", rec->doc_sticker_alt, sizeof(rec->doc_sticker_alt));
            } else if (strcmp(name, "documentAttributeAnimated") == 0) {
                has_animated = 1;
            } else if (strcmp(name, "documentAttributeVideo") == 0) {
                double dur = 0.0;
                int32_t w = 0, h = 0;
                has_video = 1;
                if (mg_tl_has(attr, "round_message")) is_round = 1;
                mg_tl_get_f64(attr, "duration", &dur);
                mg_tl_get_i32(attr, "w", &w);
                mg_tl_get_i32(attr, "h", &h);
                rec->doc_duration = (int32_t)(dur + 0.5);
                if (w > 0) rec->doc_w = w;
                if (h > 0) rec->doc_h = h;
            } else if (strcmp(name, "documentAttributeAudio") == 0) {
                int32_t dur = 0;
                const uint8_t *wf = NULL;
                size_t wlen = 0;
                char a_title[128] = {0}, a_perf[128] = {0};
                if (mg_tl_has(attr, "voice")) { has_voice_attr = 1; is_voice = 1; }
                mg_tl_get_i32(attr, "duration", &dur);
                if (dur > 0) rec->doc_duration = dur;
                copy_tl_str(attr, "title", a_title, sizeof(a_title));
                copy_tl_str(attr, "performer", a_perf, sizeof(a_perf));
                if (!is_voice && (a_title[0] || a_perf[0])) {
                    if (!rec->text[0]) {
                        snprintf(rec->text, sizeof(rec->text), "%s\t%s", a_perf, a_title);
                    }
                    if (!rec->doc_file_name[0] && a_title[0]) {
                        snprintf(rec->doc_file_name, sizeof(rec->doc_file_name), "%s", a_title);
                    }
                }
                if (mg_tl_get_bytes(attr, "waveform", &wf, &wlen) == MG_OK && wf && wlen > 0) {
                    if (wlen > sizeof(rec->doc_waveform)) wlen = sizeof(rec->doc_waveform);
                    memcpy(rec->doc_waveform, wf, wlen);
                    rec->doc_waveform_len = (uint8_t)wlen;
                }
            } else if (strcmp(name, "documentAttributeFilename") == 0) {
                copy_tl_str(attr, "file_name", rec->doc_file_name, sizeof(rec->doc_file_name));
            } else if (strcmp(name, "documentAttributeImageSize") == 0) {
                int32_t w = 0, h = 0;
                mg_tl_get_i32(attr, "w", &w);
                mg_tl_get_i32(attr, "h", &h);
                if (w > 0) rec->doc_w = w;
                if (h > 0) rec->doc_h = h;
            }
        }
    }

    rec->doc_is_sticker = has_sticker ? 1u : 0u;
    rec->doc_is_gif = has_animated ? 1u : 0u;
    rec->doc_is_voice = is_voice ? 1u : 0u;
    rec->doc_is_round = is_round ? 1u : 0u;

    if (has_sticker) {
        rec->media_type = 4u;
        if (!rec->doc_file_name[0]) snprintf(rec->doc_file_name, sizeof(rec->doc_file_name), "sticker.webp");
        if (!rec->doc_w || !rec->doc_h) { rec->doc_w = 160; rec->doc_h = 160; }
    } else if (has_animated || (rec->doc_mime[0] && strncmp(rec->doc_mime, "image/gif", 9) == 0)) {
        rec->media_type = 5u;
        if (!rec->doc_file_name[0]) snprintf(rec->doc_file_name, sizeof(rec->doc_file_name), "animation.gif");
    } else if (is_voice || has_voice_attr) {
        rec->media_type = 6u;
        if (!rec->doc_file_name[0]) snprintf(rec->doc_file_name, sizeof(rec->doc_file_name), "voice.ogg");
    } else if (has_video || is_video_media) {
        rec->media_type = is_round ? 8u : 2u;
        if (!rec->doc_file_name[0]) snprintf(rec->doc_file_name, sizeof(rec->doc_file_name), "video.mp4");
    } else if (rec->doc_mime[0] && strncmp(rec->doc_mime, "audio/", 6) == 0) {
        rec->media_type = 7u;
        if (!rec->doc_file_name[0]) snprintf(rec->doc_file_name, sizeof(rec->doc_file_name), "audio.mp3");
    } else {
        rec->media_type = 3u;
        if (!rec->doc_file_name[0]) snprintf(rec->doc_file_name, sizeof(rec->doc_file_name), "file");
    }
}

static void extract_document_from_message(const mg_tl_value *m, mg_message_record *rec) {
    const mg_tl_value *media = NULL, *doc = NULL;
    int is_round = 0, is_voice = 0, is_video_media = 0;
    if (!m || !rec) return;
    if (mg_tl_get_obj(m, "media", &media) != MG_OK || !media || !media->u.obj.ctor) return;
    if (strcmp(media->u.obj.ctor->name, "messageMediaDocument") != 0) return;
    is_round = mg_tl_has(media, "round") ? 1 : 0;
    is_voice = mg_tl_has(media, "voice") ? 1 : 0;
    is_video_media = mg_tl_has(media, "video") ? 1 : 0;
    if (mg_tl_get_obj(media, "document", &doc) != MG_OK || !doc) {
        const mg_tl_value *alt = NULL;
        if (mg_tl_get_vec(media, "alt_documents", &alt) == MG_OK && alt && alt->u.vec.count > 0) {
            doc = alt->u.vec.items[0];
        }
    }
    extract_document_object(doc, is_round, is_voice, is_video_media, rec);
}

static void extract_entities_from_message(const mg_tl_value *m, char *out, size_t cap) {
    const mg_tl_value *ents = NULL;
    size_t pos = 0;
    uint32_t i;
    if (!m || !out || cap == 0) return;
    out[0] = 0;
    if (mg_tl_get_vec(m, "entities", &ents) != MG_OK || !ents) return;
    for (i = 0; i < ents->u.vec.count; ++i) {
        const mg_tl_value *e = ents->u.vec.items[i];
        const char *name;
        int32_t off = 0, len = 0;
        char kind = 0;
        char extra[256] = {0};
        int n;
        if (!e || !e->u.obj.ctor) continue;
        name = e->u.obj.ctor->name;
        if (mg_tl_get_i32(e, "offset", &off) != MG_OK ||
            mg_tl_get_i32(e, "length", &len) != MG_OK || len <= 0 || off < 0) continue;
        if (strcmp(name, "messageEntityBold") == 0) kind = 'b';
        else if (strcmp(name, "messageEntityItalic") == 0) kind = 'i';
        else if (strcmp(name, "messageEntityCode") == 0 || strcmp(name, "messageEntityPre") == 0) kind = 'c';
        else if (strcmp(name, "messageEntityStrike") == 0) kind = 's';
        else if (strcmp(name, "messageEntityUnderline") == 0) kind = 'u';
        else if (strcmp(name, "messageEntityBlockquote") == 0) kind = 'q';
        else if (strcmp(name, "messageEntityUrl") == 0) kind = 'l';
        else if (strcmp(name, "messageEntityTextUrl") == 0) {
            kind = 't';
            copy_tl_str(e, "url", extra, sizeof(extra));
        } else if (strcmp(name, "messageEntityMention") == 0) kind = 'm';
        else if (strcmp(name, "messageEntityEmail") == 0) kind = 'e';
        else if (strcmp(name, "messageEntityHashtag") == 0) kind = 'h';
        else if (strcmp(name, "messageEntityCustomEmoji") == 0) {
            int64_t doc_id = 0;
            if (mg_tl_get_i64(e, "document_id", &doc_id) == MG_OK && doc_id != 0) {
                kind = 'x';
                snprintf(extra, sizeof(extra), "%lld", (long long)doc_id);
            }
        }
        if (!kind) continue;
        for (size_t k = 0; extra[k]; ++k) {
            if (extra[k] == '\t' || extra[k] == '\n' || extra[k] == '\r') extra[k] = ' ';
        }
        n = snprintf(out + pos, cap - pos, "%c\t%d\t%d\t%s\n", kind, (int)off, (int)len, extra);
        if (n <= 0 || (size_t)n >= cap - pos) break;
        pos += (size_t)n;
    }
}

static void strip_fe0f_utf8(const char *in, char *out, size_t cap) {
    size_t j = 0;
    const unsigned char *s = (const unsigned char *)in;
    if (!out || cap == 0) return;
    out[0] = '\0';
    if (!s) return;
    while (*s && j + 1 < cap) {
        if (s[0] == 0xEF && s[1] == 0xB8 && s[2] == 0x8F) {
            s += 3;
            continue;
        }
        out[j++] = (char)*s++;
    }
    out[j] = '\0';
}

static void extract_reactions_from_tl(const mg_tl_value *reactions_obj, char *out, size_t cap) {
    const mg_tl_value *results = NULL, *recent = NULL;
    uint32_t i, j;
    size_t pos = 0;
    if (!out || cap == 0) return;
    out[0] = '\0';
    if (!reactions_obj) return;
    if (mg_tl_get_vec(reactions_obj, "results", &results) != MG_OK || !results) return;
    mg_tl_get_vec(reactions_obj, "recent_reactions", &recent);

    for (i = 0; i < results->u.vec.count; ++i) {
        const mg_tl_value *rc = results->u.vec.items[i];
        const mg_tl_value *rx = NULL;
        int32_t count = 0;
        int chosen = 0;
        char raw_key[64] = {0};
        char key[64] = {0};
        char peers_buf[256] = {0};
        size_t ppos = 0;
        int peer_added = 0;
        uint32_t rid;
        int n;
        if (!rc) continue;
        mg_tl_get_i32(rc, "count", &count);
        if (count <= 0) continue;
        chosen = mg_tl_has(rc, "chosen_order") ? 1 : 0;
        if (mg_tl_get_obj(rc, "reaction", &rx) != MG_OK || !rx) continue;
        rid = mg_tl_id(rx);
        if (rid == MG_TL_ID_reactionEmoji) {
            copy_tl_str(rx, "emoticon", raw_key, sizeof(raw_key));
            strip_fe0f_utf8(raw_key, key, sizeof(key));
        } else if (rid == MG_TL_ID_reactionCustomEmoji) {
            int64_t doc_id = 0;
            if (mg_tl_get_i64(rx, "document_id", &doc_id) == MG_OK && doc_id != 0) {
                snprintf(key, sizeof(key), "c:%lld", (long long)doc_id);
            }
        } else if (rid == MG_TL_ID_reactionPaid) {
            snprintf(key, sizeof(key), "\xe2\xad\x90");
        }
        if (!key[0]) continue;
        for (size_t k = 0; key[k]; ++k) {
            if (key[k] == '\t' || key[k] == '\n' || key[k] == '\r') key[k] = ' ';
        }

        if (recent) {
            for (j = 0; j < recent->u.vec.count && peer_added < 6; ++j) {
                const mg_tl_value *pr = recent->u.vec.items[j];
                const mg_tl_value *ppeer = NULL, *prx = NULL;
                int64_t rpid = 0;
                int32_t rdate = 0;
                char rkey[64] = {0}, rraw[64] = {0};
                uint32_t prid;
                if (!pr) continue;
                if (mg_tl_get_obj(pr, "reaction", &prx) != MG_OK || !prx) continue;
                prid = mg_tl_id(prx);
                if (prid == MG_TL_ID_reactionEmoji) {
                    copy_tl_str(prx, "emoticon", rraw, sizeof(rraw));
                    strip_fe0f_utf8(rraw, rkey, sizeof(rkey));
                } else if (prid == MG_TL_ID_reactionCustomEmoji) {
                    int64_t did = 0;
                    if (mg_tl_get_i64(prx, "document_id", &did) == MG_OK && did != 0) {
                        snprintf(rkey, sizeof(rkey), "c:%lld", (long long)did);
                    }
                } else if (prid == MG_TL_ID_reactionPaid) {
                    snprintf(rkey, sizeof(rkey), "\xe2\xad\x90");
                }
                if (strcmp(rkey, key) != 0) continue;
                if (mg_tl_get_obj(pr, "peer_id", &ppeer) == MG_OK && ppeer) {
                    rpid = extract_peer_id(ppeer, NULL);
                }
                mg_tl_get_i32(pr, "date", &rdate);
                if (rpid != 0) {
                    int pn = snprintf(peers_buf + ppos, sizeof(peers_buf) - ppos, "%s%lld:%d",
                                      peer_added ? "," : "", (long long)rpid, (int)rdate);
                    if (pn > 0 && (size_t)pn < sizeof(peers_buf) - ppos) {
                        ppos += (size_t)pn;
                        peer_added++;
                    }
                }
            }
        }

        n = snprintf(out + pos, cap - pos, "%s\t%d\t%d\t%s\n", key, (int)count, chosen, peers_buf);
        if (n <= 0 || (size_t)n >= cap - pos) break;
        pos += (size_t)n;
    }
}

static void sanitize_markup_str(char *s) {
    size_t k;
    if (!s) return;
    for (k = 0; s[k]; ++k) {
        unsigned char c = (unsigned char)s[k];
        if (c == '\n' || c == '\r' || c == '\t' || c == 0x1E || c == 0x1F) s[k] = ' ';
    }
}

static void extract_reply_markup_from_message(const mg_tl_value *m, char *out, size_t cap) {
    const mg_tl_value *rm = NULL, *rows = NULL;
    const char *cname;
    char kind_ch = 0;
    uint32_t flags = 0;
    char placeholder[128] = {0};
    size_t pos = 0;
    int n;
    uint32_t r;

    if (!m || !out || cap == 0) return;
    out[0] = '\0';
    if (mg_tl_get_obj(m, "reply_markup", &rm) != MG_OK || !rm || !rm->u.obj.ctor) return;
    cname = rm->u.obj.ctor->name;

    if (strcmp(cname, "replyInlineMarkup") == 0) {
        kind_ch = 'I';
    } else if (strcmp(cname, "replyKeyboardMarkup") == 0) {
        kind_ch = 'K';
        if (mg_tl_has(rm, "resize")) flags |= 1u;
        if (mg_tl_has(rm, "single_use")) flags |= 2u;
        if (mg_tl_has(rm, "selective")) flags |= 4u;
        if (mg_tl_has(rm, "persistent")) flags |= 8u;
        copy_tl_str(rm, "placeholder", placeholder, sizeof(placeholder));
        sanitize_markup_str(placeholder);
    } else if (strcmp(cname, "replyKeyboardHide") == 0) {
        kind_ch = 'H';
        if (mg_tl_has(rm, "selective")) flags |= 4u;
    } else if (strcmp(cname, "replyKeyboardForceReply") == 0) {
        kind_ch = 'F';
        if (mg_tl_has(rm, "single_use")) flags |= 2u;
        if (mg_tl_has(rm, "selective")) flags |= 4u;
        copy_tl_str(rm, "placeholder", placeholder, sizeof(placeholder));
        sanitize_markup_str(placeholder);
    } else {
        return;
    }

    n = snprintf(out + pos, cap - pos, "%c\t%u\t%s\n", kind_ch, (unsigned)flags, placeholder);
    if (n <= 0 || (size_t)n >= cap - pos) { out[0] = '\0'; return; }
    pos += (size_t)n;

    if (kind_ch != 'I' && kind_ch != 'K') return;
    if (mg_tl_get_vec(rm, "rows", &rows) != MG_OK || !rows) return;

    for (r = 0; r < rows->u.vec.count; ++r) {
        const mg_tl_value *row = rows->u.vec.items[r];
        const mg_tl_value *btns = NULL;
        uint32_t b;
        int row_has_btn = 0;
        if (!row || mg_tl_get_vec(row, "buttons", &btns) != MG_OK || !btns) continue;

        for (b = 0; b < btns->u.vec.count; ++b) {
            const mg_tl_value *btn = btns->u.vec.items[b];
            const mg_tl_value *btype = NULL, *bstyle = NULL;
            char text[128] = {0};
            char payload[512] = {0};
            char bkind = 't';
            char style_ch = '0';
            const char *tname;
            if (!btn) continue;

            copy_tl_str(btn, "text", text, sizeof(text));
            sanitize_markup_str(text);
            if (mg_tl_get_obj(btn, "style", &bstyle) == MG_OK && bstyle) {
                if (mg_tl_has(bstyle, "bg_primary")) style_ch = '1';
                else if (mg_tl_has(bstyle, "bg_danger")) style_ch = '2';
                else if (mg_tl_has(bstyle, "bg_success")) style_ch = '3';
            }

            if (mg_tl_get_obj(btn, "type", &btype) == MG_OK && btype && btype->u.obj.ctor) {
                tname = btype->u.obj.ctor->name;
                if (strcmp(tname, "inlineButtonTypeCallback") == 0) {
                    const uint8_t *cb = NULL;
                    size_t cblen = 0, k;
                    bkind = 'c';
                    if (mg_tl_get_bytes(btype, "data", &cb, &cblen) == MG_OK && cb && cblen > 0) {
                        size_t max_b = (sizeof(payload) - 1u) / 2u;
                        if (cblen > max_b) cblen = max_b;
                        for (k = 0; k < cblen; ++k) {
                            snprintf(payload + k * 2u, 3u, "%02x", (unsigned)cb[k]);
                        }
                    }
                } else if (strcmp(tname, "inlineButtonTypeUrl") == 0) {
                    bkind = 'u';
                    copy_tl_str(btype, "url", payload, sizeof(payload));
                } else if (strcmp(tname, "inlineButtonTypeWebView") == 0 ||
                           strcmp(tname, "buttonTypeSimpleWebView") == 0) {
                    bkind = 'w';
                    copy_tl_str(btype, "url", payload, sizeof(payload));
                } else if (strcmp(tname, "inlineButtonTypeUrlAuth") == 0) {
                    bkind = 'a';
                    copy_tl_str(btype, "url", payload, sizeof(payload));
                } else if (strcmp(tname, "inlineButtonTypeSwitchInline") == 0) {
                    char q[384] = {0};
                    bkind = 's';
                    copy_tl_str(btype, "query", q, sizeof(q));
                    snprintf(payload, sizeof(payload), "%d:%s", mg_tl_has(btype, "same_peer") ? 1 : 0, q);
                } else if (strcmp(tname, "inlineButtonTypeCopy") == 0) {
                    bkind = 'y';
                    copy_tl_str(btype, "copy_text", payload, sizeof(payload));
                } else if (strcmp(tname, "inlineButtonTypeUserProfile") == 0) {
                    int64_t uid = 0;
                    bkind = 'p';
                    if (mg_tl_get_i64(btype, "user_id", &uid) == MG_OK && uid != 0) {
                        snprintf(payload, sizeof(payload), "%lld", (long long)uid);
                    }
                } else if (strcmp(tname, "inlineButtonTypeBuy") == 0) {
                    bkind = 'b';
                } else if (strcmp(tname, "inlineButtonTypeGame") == 0) {
                    bkind = 'm';
                } else if (strcmp(tname, "inlineButtonTypeDisabled") == 0) {
                    bkind = 'x';
                } else if (strcmp(tname, "buttonTypeRequestPhone") == 0) {
                    bkind = 'h';
                } else if (strcmp(tname, "buttonTypeRequestGeoLocation") == 0) {
                    bkind = 'g';
                } else if (strcmp(tname, "buttonTypeRequestPoll") == 0) {
                    bkind = 'l';
                } else if (strcmp(tname, "buttonTypeRequestPeer") == 0) {
                    bkind = 'r';
                } else {
                    bkind = 't';
                }
            }
            sanitize_markup_str(payload);
            n = snprintf(out + pos, cap - pos, "%s%c\x1E%c\x1E%s\x1E%s",
                         row_has_btn ? "\x1F" : "", bkind, style_ch, text, payload);
            if (n <= 0 || (size_t)n >= cap - pos) break;
            pos += (size_t)n;
            row_has_btn = 1;
        }
        if (row_has_btn && pos + 2u < cap) {
            out[pos++] = '\n';
            out[pos] = '\0';
        }
    }
}

static void cache_user_peer_photos(mg_client *cl, const mg_tl_value *users) {
    uint32_t j;
    if (!cl || !cl->store || !users) return;
    for (j = 0; j < users->u.vec.count; ++j) {
        const mg_tl_value *u = users->u.vec.items[j];
        int64_t uid = 0;
        mg_dialog_record tmp;
        if (!u || mg_tl_get_i64(u, "id", &uid) != MG_OK || uid == 0) continue;
        memset(&tmp, 0, sizeof(tmp));
        dialog_apply_user(u, &tmp, 0);
        if (tmp.avatar_photo_id != 0 || tmp.access_hash != 0) {
            mg_store_upsert_peer_photo(cl->store, uid, 1u, tmp.access_hash, tmp.avatar_photo_id, tmp.avatar_dc_id);
        }
    }
}

static void cache_chat_peer_photos(mg_client *cl, const mg_tl_value *chats) {
    uint32_t j;
    if (!cl || !cl->store || !chats) return;
    for (j = 0; j < chats->u.vec.count; ++j) {
        const mg_tl_value *ch = chats->u.vec.items[j];
        int64_t cid = 0;
        mg_dialog_record tmp;
        if (!ch || mg_tl_get_i64(ch, "id", &cid) != MG_OK || cid == 0) continue;
        memset(&tmp, 0, sizeof(tmp));
        dialog_apply_chat(ch, &tmp);
        if (tmp.avatar_photo_id != 0 || tmp.access_hash != 0) {
            uint8_t pt = (ch->u.obj.ctor && strstr(ch->u.obj.ctor->name, "channel")) ? 3u : 2u;
            mg_store_upsert_peer_photo(cl->store, cid, pt, tmp.access_hash, tmp.avatar_photo_id, tmp.avatar_dc_id);
        }
    }
}

static void fill_reply_preview_from_store(mg_store *store, int64_t peer_id, int32_t reply_id, char *out, size_t cap) {
    mg_message_record orig;
    const char *body = "";
    if (!store || !out || cap == 0 || reply_id <= 0) return;
    if (mg_store_get_message(store, peer_id, reply_id, &orig) != MG_OK) return;
    if (orig.text[0]) {
        body = orig.text;
    } else if (orig.media_type == 1) body = "[Photo]";
    else if (orig.media_type == 2) body = "[Video]";
    else if (orig.media_type == 4) body = "[Sticker]";
    else if (orig.media_type == 5) body = "[GIF]";
    else if (orig.media_type == 6) body = "[Voice message]";
    else if (orig.media_type == 7) body = "[Audio]";
    else if (orig.media_type == 8) body = "[Video message]";
    else if (orig.media_type == 3) body = orig.doc_file_name[0] ? orig.doc_file_name : "[File]";
    if (orig.sender_name[0]) {
        snprintf(out, cap, "%s\t%s", orig.sender_name, body);
    } else if (orig.outgoing) {
        snprintf(out, cap, "\x01SELF\t%s", body);
    } else {
        mg_dialog_record d;
        if (mg_store_get_dialog(store, peer_id, &d) == MG_OK && d.title[0]) {
            snprintf(out, cap, "%s\t%s", d.title, body);
        } else {
            snprintf(out, cap, "%s", body);
        }
    }
}

/* Service messages: the action's semantic kind and parameters, tab-separated.
   User lists use 0x1e between names so commas inside names stay intact. */
static void service_append(char *out, size_t cap, const char *value) {
    size_t n, i;
    if (!out || cap == 0) return;
    n = strlen(out);
    if (n + 1 >= cap) return;
    out[n++] = '\t';
    if (value) {
        for (i = 0; value[i] && n + 1 < cap; ++i) {
            char c = value[i];
            if (c == '\t' || c == '\n' || c == '\r') c = ' ';
            out[n++] = c;
        }
    }
    out[n] = 0;
}

static void service_user_name(const mg_tl_value *users, int64_t uid, char *out, size_t cap) {
    uint32_t i;
    if (!out || cap == 0) return;
    out[0] = 0;
    if (users && users->kind == MG_TL_V_VEC) {
        for (i = 0; i < users->u.vec.count; ++i) {
            const mg_tl_value *u = users->u.vec.items[i];
            int64_t id = 0;
            if (u && mg_tl_get_i64(u, "id", &id) == MG_OK && id == uid) {
                format_user_title(u, out, cap);
                break;
            }
        }
    }
    if (!out[0]) snprintf(out, cap, "%lld", (long long)uid);
}

static void service_append_users(const mg_tl_value *users, const mg_tl_value *vec, char *out, size_t cap) {
    char names[600];
    size_t used = 0;
    uint32_t i;
    names[0] = 0;
    if (vec && vec->kind == MG_TL_V_VEC) {
        for (i = 0; i < vec->u.vec.count; ++i) {
            const mg_tl_value *item = vec->u.vec.items[i];
            char nm[160];
            size_t len;
            if (!item || item->kind != MG_TL_V_I64) continue;
            service_user_name(users, item->u.i64, nm, sizeof(nm));
            if (!nm[0]) continue;
            len = strlen(nm);
            if (used + (used > 0 ? 1u : 0u) + len + 1u >= sizeof(names)) break;
            if (used > 0) names[used++] = '\x1e';
            memcpy(names + used, nm, len);
            used += len;
            names[used] = 0;
        }
    }
    service_append(out, cap, names);
}

static void extract_service_from_message(mg_client *cl, const mg_tl_value *m,
                                         const mg_tl_value *users, const mg_tl_value *chats,
                                         mg_message_record *rec) {
    const mg_tl_value *action = NULL;
    const mg_tl_value *vec = NULL;
    const char *ctor;
    int64_t i64 = 0;
    int32_t i32 = 0;
    (void)cl;
    if (!m || !rec) return;
    if (mg_tl_get_obj(m, "action", &action) != MG_OK || !action || !action->u.obj.ctor) return;
    ctor = action->u.obj.ctor->name;
    rec->service[0] = 0;

    if (strcmp(ctor, "messageActionChatCreate") == 0) {
        char title[256];
        copy_tl_str(action, "title", title, sizeof(title));
        snprintf(rec->service, sizeof(rec->service), "chat_create");
        service_append(rec->service, sizeof(rec->service), title);
    } else if (strcmp(ctor, "messageActionChannelCreate") == 0) {
        char title[256];
        copy_tl_str(action, "title", title, sizeof(title));
        snprintf(rec->service, sizeof(rec->service), "channel_create");
        service_append(rec->service, sizeof(rec->service), title);
    } else if (strcmp(ctor, "messageActionChatEditTitle") == 0) {
        char title[256];
        copy_tl_str(action, "title", title, sizeof(title));
        snprintf(rec->service, sizeof(rec->service), "chat_title");
        service_append(rec->service, sizeof(rec->service), title);
    } else if (strcmp(ctor, "messageActionChatEditPhoto") == 0) {
        snprintf(rec->service, sizeof(rec->service), "chat_photo");
    } else if (strcmp(ctor, "messageActionChatDeletePhoto") == 0) {
        snprintf(rec->service, sizeof(rec->service), "chat_photo_remove");
    } else if (strcmp(ctor, "messageActionChatAddUser") == 0) {
        uint32_t count = 0;
        if (mg_tl_get_vec(action, "users", &vec) == MG_OK && vec) count = vec->u.vec.count;
        if (count > 0 && vec->u.vec.items[0] && vec->u.vec.items[0]->kind == MG_TL_V_I64 &&
            vec->u.vec.items[0]->u.i64 == rec->from_id) {
            snprintf(rec->service, sizeof(rec->service), "chat_join");
        } else {
            snprintf(rec->service, sizeof(rec->service), "chat_add");
            service_append_users(users, vec, rec->service, sizeof(rec->service));
        }
    } else if (strcmp(ctor, "messageActionChatDeleteUser") == 0) {
        char nm[160];
        mg_tl_get_i64(action, "user_id", &i64);
        if (i64 == rec->from_id) {
            snprintf(rec->service, sizeof(rec->service), "chat_leave");
        } else {
            service_user_name(users, i64, nm, sizeof(nm));
            snprintf(rec->service, sizeof(rec->service), "chat_remove");
            service_append(rec->service, sizeof(rec->service), nm);
        }
    } else if (strcmp(ctor, "messageActionChatJoinedByLink") == 0) {
        snprintf(rec->service, sizeof(rec->service), "chat_joined_link");
    } else if (strcmp(ctor, "messageActionChatJoinedByRequest") == 0) {
        snprintf(rec->service, sizeof(rec->service), "chat_joined_request");
    } else if (strcmp(ctor, "messageActionChatMigrateTo") == 0) {
        mg_tl_get_i64(action, "channel_id", &i64);
        snprintf(rec->service, sizeof(rec->service), "chat_migrate_to\t%lld", (long long)i64);
    } else if (strcmp(ctor, "messageActionChannelMigrateFrom") == 0) {
        char title[256];
        copy_tl_str(action, "title", title, sizeof(title));
        mg_tl_get_i64(action, "chat_id", &i64);
        snprintf(rec->service, sizeof(rec->service), "channel_migrate_from\t%lld", (long long)i64);
        service_append(rec->service, sizeof(rec->service), title);
    } else if (strcmp(ctor, "messageActionPinMessage") == 0) {
        snprintf(rec->service, sizeof(rec->service), "pin");
        service_append(rec->service, sizeof(rec->service), rec->reply_preview);
    } else if (strcmp(ctor, "messageActionHistoryClear") == 0) {
        snprintf(rec->service, sizeof(rec->service), "history_clear");
    } else if (strcmp(ctor, "messageActionScreenshotTaken") == 0) {
        snprintf(rec->service, sizeof(rec->service), "screenshot");
    } else if (strcmp(ctor, "messageActionCustomAction") == 0) {
        char text[256];
        copy_tl_str(action, "message", text, sizeof(text));
        snprintf(rec->service, sizeof(rec->service), "custom");
        service_append(rec->service, sizeof(rec->service), text);
    } else if (strcmp(ctor, "messageActionGameScore") == 0) {
        mg_tl_get_i32(action, "score", &i32);
        snprintf(rec->service, sizeof(rec->service), "game\t%d", (int)i32);
    } else if (strcmp(ctor, "messageActionPhoneCall") == 0) {
        const mg_tl_value *reason = NULL;
        int missed = 0;
        mg_tl_get_i32(action, "duration", &i32);
        if (mg_tl_get_obj(action, "reason", &reason) == MG_OK && reason && reason->u.obj.ctor &&
            strcmp(reason->u.obj.ctor->name, "phoneCallDiscardReasonMissed") == 0) {
            missed = 1;
        }
        snprintf(rec->service, sizeof(rec->service), "call\t%d\t%d\t%d\t%d",
                 (int)i32, mg_tl_has(action, "video") ? 1 : 0, missed, rec->outgoing ? 1 : 0);
    } else if (strcmp(ctor, "messageActionSetMessagesTTL") == 0) {
        mg_tl_get_i32(action, "period", &i32);
        snprintf(rec->service, sizeof(rec->service), "ttl\t%d", (int)i32);
    } else if (strcmp(ctor, "messageActionSetChatTheme") == 0) {
        snprintf(rec->service, sizeof(rec->service), "theme");
    } else if (strcmp(ctor, "messageActionSetChatWallPaper") == 0) {
        snprintf(rec->service, sizeof(rec->service), "wallpaper");
    } else if (strcmp(ctor, "messageActionGroupCall") == 0) {
        mg_tl_get_i32(action, "duration", &i32);
        snprintf(rec->service, sizeof(rec->service), "group_call\t%d", (int)i32);
    } else if (strcmp(ctor, "messageActionInviteToGroupCall") == 0) {
        snprintf(rec->service, sizeof(rec->service), "invite_call");
        if (mg_tl_get_vec(action, "users", &vec) == MG_OK) {
            service_append_users(users, vec, rec->service, sizeof(rec->service));
        }
    } else if (strcmp(ctor, "messageActionGroupCallScheduled") == 0) {
        mg_tl_get_i32(action, "schedule_date", &i32);
        snprintf(rec->service, sizeof(rec->service), "call_scheduled\t%d", (int)i32);
    } else if (strcmp(ctor, "messageActionBoostApply") == 0) {
        mg_tl_get_i32(action, "boosts", &i32);
        snprintf(rec->service, sizeof(rec->service), "boost\t%d", (int)i32);
    } else if (strcmp(ctor, "messageActionGiveawayLaunch") == 0) {
        snprintf(rec->service, sizeof(rec->service), "giveaway_launch");
    } else if (strcmp(ctor, "messageActionGiveawayResults") == 0) {
        int32_t winners = 0, unclaimed = 0;
        mg_tl_get_i32(action, "winners_count", &winners);
        mg_tl_get_i32(action, "unclaimed_count", &unclaimed);
        snprintf(rec->service, sizeof(rec->service), "giveaway_results\t%d\t%d", (int)winners, (int)unclaimed);
    } else if (strcmp(ctor, "messageActionGiftPremium") == 0) {
        mg_tl_get_i32(action, "days", &i32);
        snprintf(rec->service, sizeof(rec->service), "gift_premium\t%d", (int)i32);
    } else if (strcmp(ctor, "messageActionGiftCode") == 0) {
        mg_tl_get_i32(action, "days", &i32);
        snprintf(rec->service, sizeof(rec->service), "gift_code\t%d", (int)i32);
    } else if (strcmp(ctor, "messageActionGiftStars") == 0) {
        mg_tl_get_i64(action, "stars", &i64);
        snprintf(rec->service, sizeof(rec->service), "gift_stars\t%lld", (long long)i64);
    } else if (strcmp(ctor, "messageActionGiftTon") == 0) {
        snprintf(rec->service, sizeof(rec->service), "gift_ton");
    } else if (strcmp(ctor, "messageActionTopicCreate") == 0) {
        char title[256];
        copy_tl_str(action, "title", title, sizeof(title));
        snprintf(rec->service, sizeof(rec->service), "topic_create");
        service_append(rec->service, sizeof(rec->service), title);
    } else if (strcmp(ctor, "messageActionTopicEdit") == 0) {
        char title[256];
        copy_tl_str(action, "title", title, sizeof(title));
        snprintf(rec->service, sizeof(rec->service), "topic_edit");
        service_append(rec->service, sizeof(rec->service), title);
    } else if (strcmp(ctor, "messageActionSuggestProfilePhoto") == 0) {
        snprintf(rec->service, sizeof(rec->service), "suggest_photo");
    } else if (strcmp(ctor, "messageActionContactSignUp") == 0) {
        snprintf(rec->service, sizeof(rec->service), "contact_signup");
    } else if (strcmp(ctor, "messageActionSecureValuesSent") == 0 ||
               strcmp(ctor, "messageActionSecureValuesSentMe") == 0) {
        snprintf(rec->service, sizeof(rec->service), "secure_values");
    } else if (strcmp(ctor, "messageActionBotAllowed") == 0) {
        char domain[128];
        copy_tl_str(action, "domain", domain, sizeof(domain));
        snprintf(rec->service, sizeof(rec->service), "bot_allowed");
        service_append(rec->service, sizeof(rec->service), domain);
    } else if (strcmp(ctor, "messageActionPaymentSent") == 0 ||
               strcmp(ctor, "messageActionPaymentSentMe") == 0) {
        char currency[16];
        copy_tl_str(action, "currency", currency, sizeof(currency));
        mg_tl_get_i64(action, "total_amount", &i64);
        snprintf(rec->service, sizeof(rec->service), "payment\t%s\t%lld", currency, (long long)i64);
    } else if (strcmp(ctor, "messageActionPaidMessagesPrice") == 0) {
        mg_tl_get_i64(action, "stars", &i64);
        snprintf(rec->service, sizeof(rec->service), "paid_price\t%lld", (long long)i64);
    } else if (strcmp(ctor, "messageActionPaidMessagesRefunded") == 0) {
        mg_tl_get_i32(action, "count", &i32);
        mg_tl_get_i64(action, "stars", &i64);
        snprintf(rec->service, sizeof(rec->service), "paid_refund\t%d\t%lld", (int)i32, (long long)i64);
    } else if (strcmp(ctor, "messageActionStarGift") == 0 ||
               strcmp(ctor, "messageActionStarGiftUnique") == 0 ||
               strcmp(ctor, "messageActionStarGiftPurchaseOffer") == 0) {
        snprintf(rec->service, sizeof(rec->service), "stargift");
    } else if (strcmp(ctor, "messageActionNoForwardsToggle") == 0) {
        snprintf(rec->service, sizeof(rec->service), "no_forwards\t%d",
                 mg_tl_has(action, "new_value") ? 1 : 0);
    } else if (strcmp(ctor, "messageActionChangeCreator") == 0 ||
               strcmp(ctor, "messageActionNewCreatorPending") == 0) {
        snprintf(rec->service, sizeof(rec->service), "creator");
    } else if (strcmp(ctor, "messageActionPollAppendAnswer") == 0 ||
               strcmp(ctor, "messageActionPollDeleteAnswer") == 0) {
        snprintf(rec->service, sizeof(rec->service), "poll");
    } else if (strcmp(ctor, "messageActionTodoCompletions") == 0 ||
               strcmp(ctor, "messageActionTodoAppendTasks") == 0) {
        snprintf(rec->service, sizeof(rec->service), "todo");
    } else if (strcmp(ctor, "messageActionManagedBotCreated") == 0) {
        snprintf(rec->service, sizeof(rec->service), "bot_created");
    } else if (strcmp(ctor, "messageActionChangeCommunity") == 0 ||
               strcmp(ctor, "messageActionChatJoinedViaCommunity") == 0) {
        snprintf(rec->service, sizeof(rec->service), "community");
    } else if (strcmp(ctor, "messageActionSuggestedPostApproval") == 0 ||
               strcmp(ctor, "messageActionSuggestedPostSuccess") == 0 ||
               strcmp(ctor, "messageActionSuggestedPostRefund") == 0) {
        snprintf(rec->service, sizeof(rec->service), "suggested_post");
    } else {
        snprintf(rec->service, sizeof(rec->service), "%s", ctor);
    }
    (void)chats;
}

static void store_tl_message_record(mg_client *cl, int64_t peer_id, const mg_tl_value *m,
                                    const mg_tl_value *users, const mg_tl_value *chats,
                                    mg_message_record *out_rec) {
    const mg_tl_value *from_peer = NULL, *reply_to = NULL, *fwd = NULL, *rx_obj = NULL;
    mg_message_record rec;
    uint8_t ft = 0;
    uint32_t j;
    if (!m || !m->u.obj.ctor || strcmp(m->u.obj.ctor->name, "messageEmpty") == 0) {
        if (out_rec) memset(out_rec, 0, sizeof(*out_rec));
        return;
    }
    memset(&rec, 0, sizeof(rec));
    rec.peer_id = peer_id;
    mg_tl_get_i32(m, "id", &rec.msg_id);
    mg_tl_get_i32(m, "date", &rec.date);
    if (rec.msg_id <= 0 || rec.date <= 0) {
        if (out_rec) memset(out_rec, 0, sizeof(*out_rec));
        return;
    }
    mg_tl_get_i64(m, "grouped_id", &rec.grouped_id);
    extract_message_preview(m, rec.text, sizeof(rec.text));
    extract_entities_from_message(m, rec.entities, sizeof(rec.entities));
    if (mg_tl_get_obj(m, "reactions", &rx_obj) == MG_OK && rx_obj) {
        extract_reactions_from_tl(rx_obj, rec.reactions, sizeof(rec.reactions));
    }
    extract_reply_markup_from_message(m, rec.reply_markup, sizeof(rec.reply_markup));
    extract_photo_from_message(m, &rec);
    if (rec.media_type == 0) extract_document_from_message(m, &rec);
    if (rec.media_type == 1 && rec.photo_id == 0) rec.media_type = 0;
    if (rec.media_type >= 2 && rec.doc_id == 0) rec.media_type = 0;
    if (rec.media_type != 0) {
        char cap_probe[2] = {0};
        copy_tl_str(m, "message", cap_probe, sizeof(cap_probe));
        if (!cap_probe[0]) rec.text[0] = '\0'; /* media bubble without a literal placeholder caption */
    }
    rec.outgoing = mg_tl_has(m, "out") ? 1u : 0u;
    rec.read_outbox = 0u;
    rec.media_unread = mg_tl_has(m, "media_unread") ? 1u : 0u;
    /* In Saved Messages, every message is always displayed as sent by self and read */
    if (peer_id == cl->session.self_user_id && peer_id != 0) {
        rec.outgoing = 1u;
        rec.read_outbox = 1u;
    } else if (rec.outgoing && rec.msg_id > 0 && cl->store) {
        mg_dialog_record kd;
        if (mg_store_get_dialog(cl->store, peer_id, &kd) == MG_OK &&
            kd.read_outbox_max_id > 0 && rec.msg_id <= kd.read_outbox_max_id) {
            rec.read_outbox = 1u;
        }
    }
    if (mg_tl_get_obj(m, "reply_to", &reply_to) == MG_OK && reply_to) {
        mg_tl_get_i32(reply_to, "reply_to_msg_id", &rec.reply_to_msg_id);
        copy_tl_str(reply_to, "quote_text", rec.reply_preview, sizeof(rec.reply_preview));
        if (!rec.reply_preview[0] && rec.reply_to_msg_id > 0 && cl->store) {
            fill_reply_preview_from_store(cl->store, peer_id, rec.reply_to_msg_id, rec.reply_preview, sizeof(rec.reply_preview));
        }
    }
    if (mg_tl_get_obj(m, "from_id", &from_peer) == MG_OK && from_peer) {
        rec.from_id = extract_peer_id(from_peer, &ft);
        if (ft == 1 && users) {
            for (j = 0; j < users->u.vec.count; ++j) {
                int64_t uid = 0;
                const mg_tl_value *u = users->u.vec.items[j];
                if (mg_tl_get_i64(u, "id", &uid) == MG_OK && uid == rec.from_id) {
                    char fn[64], ln[64];
                    copy_tl_str(u, "first_name", fn, sizeof(fn));
                    copy_tl_str(u, "last_name", ln, sizeof(ln));
                    snprintf(rec.sender_name, sizeof(rec.sender_name), "%s%s%s", fn, ln[0] ? " " : "", ln);
                    break;
                }
            }
        } else if (chats) {
            for (j = 0; j < chats->u.vec.count; ++j) {
                int64_t cid = 0;
                const mg_tl_value *ch = chats->u.vec.items[j];
                if (mg_tl_get_i64(ch, "id", &cid) == MG_OK && cid == rec.from_id) {
                    copy_tl_str(ch, "title", rec.sender_name, sizeof(rec.sender_name));
                    break;
                }
            }
        }
    }
    if (mg_tl_get_obj(m, "fwd_from", &fwd) == MG_OK && fwd) {
        const mg_tl_value *fp = NULL;
        uint8_t fft = 0;
        mg_tl_get_i32(fwd, "channel_post", &rec.fwd_channel_post);
        if (mg_tl_get_obj(fwd, "from_id", &fp) == MG_OK && fp) {
            rec.fwd_from_id = extract_peer_id(fp, &fft);
            rec.fwd_from_type = fft;
        } else if (mg_tl_get_obj(fwd, "saved_from_peer", &fp) == MG_OK && fp) {
            rec.fwd_from_id = extract_peer_id(fp, &fft);
            rec.fwd_from_type = fft;
        }
        if (rec.fwd_from_id != 0) {
            if (rec.fwd_from_type == 1 && users) {
                for (j = 0; j < users->u.vec.count; ++j) {
                    int64_t uid = 0;
                    const mg_tl_value *u = users->u.vec.items[j];
                    if (mg_tl_get_i64(u, "id", &uid) == MG_OK && uid == rec.fwd_from_id) {
                        format_user_title(u, rec.fwd_from_name, sizeof(rec.fwd_from_name));
                        break;
                    }
                }
            } else if (chats) {
                for (j = 0; j < chats->u.vec.count; ++j) {
                    int64_t cid = 0;
                    const mg_tl_value *ch = chats->u.vec.items[j];
                    if (mg_tl_get_i64(ch, "id", &cid) == MG_OK && cid == rec.fwd_from_id) {
                        copy_tl_str(ch, "title", rec.fwd_from_name, sizeof(rec.fwd_from_name));
                        break;
                    }
                }
            }
            if (!rec.fwd_from_name[0] && cl->store) {
                mg_dialog_record kd;
                if (mg_store_get_dialog(cl->store, rec.fwd_from_id, &kd) == MG_OK && kd.title[0]) {
                    snprintf(rec.fwd_from_name, sizeof(rec.fwd_from_name), "%s", kd.title);
                }
            }
        }
        if (!rec.fwd_from_name[0]) {
            copy_tl_str(fwd, "from_name", rec.fwd_from_name, sizeof(rec.fwd_from_name));
        }
        if (!rec.fwd_from_name[0]) {
            copy_tl_str(fwd, "saved_from_name", rec.fwd_from_name, sizeof(rec.fwd_from_name));
        }
        if (!rec.fwd_from_name[0] && rec.fwd_from_id != 0) {
            snprintf(rec.fwd_from_name, sizeof(rec.fwd_from_name), "Peer %lld", (long long)rec.fwd_from_id);
        }
    }
    extract_service_from_message(cl, m, users, chats, &rec);
    if (rec.service[0] != '\0') rec.text[0] = '\0';
    if (rec.media_type == 0 && rec.text[0] == '\0' && rec.fwd_from_name[0] == '\0' && rec.reply_to_msg_id == 0 && rec.service[0] == '\0') {
        if (out_rec) *out_rec = rec;
        return;
    }
    if (rec.msg_id > 0 && cl->store) mg_store_upsert_message(cl->store, &rec);
    if (out_rec) *out_rec = rec;
}

static void extract_message_preview(const mg_tl_value *m, char *out, size_t cap) {
    const mg_tl_value *media = NULL;
    if (!m || !out || cap == 0) return;
    copy_tl_str(m, "message", out, cap);
    if (out[0]) return;
    if (mg_tl_get_obj(m, "media", &media) == MG_OK && media && media->u.obj.ctor) {
        const char *cname = media->u.obj.ctor->name;
        if (strstr(cname, "Photo")) {
            snprintf(out, cap, "[Photo]");
        } else if (strcmp(cname, "messageMediaDocument") == 0) {
            const mg_tl_value *doc = NULL, *attrs = NULL;
            char mime[64] = {0};
            char fname[128] = {0};
            int sticker = 0, animated = 0, video = 0, voice = 0, round = 0;
            uint32_t i;
            if (mg_tl_get_obj(media, "document", &doc) != MG_OK || !doc) {
                const mg_tl_value *alt = NULL;
                if (mg_tl_get_vec(media, "alt_documents", &alt) == MG_OK && alt && alt->u.vec.count > 0) {
                    doc = alt->u.vec.items[0];
                }
            }
            if (doc) {
                copy_tl_str(doc, "mime_type", mime, sizeof(mime));
                if (mg_tl_get_vec(doc, "attributes", &attrs) == MG_OK && attrs) {
                    for (i = 0; i < attrs->u.vec.count; ++i) {
                        const mg_tl_value *a = attrs->u.vec.items[i];
                        const char *an;
                        if (!a || !a->u.obj.ctor) continue;
                        an = a->u.obj.ctor->name;
                        if (strcmp(an, "documentAttributeSticker") == 0) sticker = 1;
                        else if (strcmp(an, "documentAttributeAnimated") == 0) animated = 1;
                        else if (strcmp(an, "documentAttributeVideo") == 0) {
                            video = 1;
                            if (mg_tl_has(a, "round_message")) round = 1;
                        } else if (strcmp(an, "documentAttributeAudio") == 0) {
                            voice = mg_tl_has(a, "voice") ? 1 : 0;
                        } else if (strcmp(an, "documentAttributeFilename") == 0) {
                            copy_tl_str(a, "file_name", fname, sizeof(fname));
                        }
                    }
                }
            }
            if (sticker) snprintf(out, cap, "[Sticker]");
            else if (animated || strncmp(mime, "image/gif", 9) == 0) snprintf(out, cap, "[GIF]");
            else if (video) snprintf(out, cap, round ? "[Video message]" : "[Video]");
            else if (voice) snprintf(out, cap, "[Voice message]");
            else if (fname[0]) snprintf(out, cap, "%s", fname);
            else snprintf(out, cap, "[File]");
        } else if (strstr(cname, "Geo")) snprintf(out, cap, "[Location]");
        else if (strstr(cname, "Contact")) snprintf(out, cap, "[Contact]");
        else if (strstr(cname, "Poll")) snprintf(out, cap, "[Poll]");
        else snprintf(out, cap, "[Media]");
    } else if (mg_tl_has(m, "action")) {
        snprintf(out, cap, "[Service message]");
    }
}

static int64_t extract_peer_id(const mg_tl_value *peer, uint8_t *out_type) {
    int64_t id = 0;
    if (!peer) return 0;
    if (mg_tl_get_i64(peer, "user_id", &id) == MG_OK) { if (out_type) *out_type = 1; return id; }
    if (mg_tl_get_i64(peer, "chat_id", &id) == MG_OK) { if (out_type) *out_type = 2; return id; }
    if (mg_tl_get_i64(peer, "channel_id", &id) == MG_OK) { if (out_type) *out_type = 3; return id; }
    return 0;
}

mg_status mg_client_sync_dialogs(mg_client *cl, int32_t limit, char *out_err, size_t err_cap) {
    return mg_client_sync_dialogs_folder(cl, 0, limit, out_err, err_cap);
}

static int save_dialogs_from_response(mg_client *cl, const mg_tl_value *res, int32_t req_folder_id,
                                      int force_pinned, int32_t *out_next_date, int32_t *out_next_id,
                                      int64_t *out_next_peer_id, uint8_t *out_next_peer_type,
                                      int64_t *out_next_access) {
    const mg_tl_value *dialogs = NULL, *messages = NULL, *users = NULL, *chats = NULL;
    uint32_t i, j;
    int saved = 0;
    if (!cl || !cl->store || !res) return 0;
    mg_tl_get_vec(res, "dialogs", &dialogs);
    mg_tl_get_vec(res, "messages", &messages);
    mg_tl_get_vec(res, "users", &users);
    mg_tl_get_vec(res, "chats", &chats);
    if (!dialogs || dialogs->u.vec.count == 0) return 0;

    mg_store_begin(cl->store);
    for (i = 0; i < dialogs->u.vec.count; ++i) {
        const mg_tl_value *d = dialogs->u.vec.items[i];
        const mg_tl_value *peer = NULL, *notify = NULL;
        mg_dialog_record rec;
        int has_folder = 0;
        if (!d || !d->u.obj.ctor || strcmp(d->u.obj.ctor->name, "dialog") != 0) continue;
        memset(&rec, 0, sizeof(rec));
        if (mg_tl_get_obj(d, "peer", &peer) != MG_OK || !peer) continue;
        rec.peer_id = extract_peer_id(peer, &rec.peer_type);
        if (rec.peer_id == 0) continue;

        mg_tl_get_i32(d, "top_message", &rec.top_msg_id);
        mg_tl_get_i32(d, "unread_count", &rec.unread_count);
        mg_tl_get_i32(d, "read_outbox_max_id", &rec.read_outbox_max_id);
        has_folder = (mg_tl_get_i32(d, "folder_id", &rec.folder_id) == MG_OK);
        if (!has_folder) {
            rec.folder_id = (req_folder_id > 0) ? req_folder_id : 0;
        }
        /* Guard against accidentally archiving a main-list pinned dialog if the
           server omitted folder_id on a folder query response. */
        if (req_folder_id > 0 && !has_folder) {
            mg_dialog_record prev;
            if (mg_store_get_dialog(cl->store, rec.peer_id, &prev) == MG_OK &&
                prev.folder_id == 0 && prev.pinned) {
                continue;
            }
        }
        rec.pinned = (force_pinned || mg_tl_has(d, "pinned")) ? 1u : 0u;
        if (mg_tl_get_obj(d, "notify_settings", &notify) == MG_OK && notify) {
            int32_t mute_until = 0;
            if (mg_tl_get_i32(notify, "mute_until", &mute_until) == MG_OK && mute_until > 0) {
                rec.muted = 1u;
            }
        }

        if (rec.peer_type == 1 && rec.peer_id == cl->session.self_user_id) {
            snprintf(rec.title, sizeof(rec.title), "Saved Messages");
        }

        if (rec.peer_type == 1 && users) {
            for (j = 0; j < users->u.vec.count; ++j) {
                int64_t id = 0;
                const mg_tl_value *u = users->u.vec.items[j];
                if (mg_tl_get_i64(u, "id", &id) == MG_OK && id == rec.peer_id) {
                    dialog_apply_user(u, &rec, rec.peer_id == cl->session.self_user_id);
                    break;
                }
            }
        } else if (chats) {
            for (j = 0; j < chats->u.vec.count; ++j) {
                int64_t id = 0;
                const mg_tl_value *ch = chats->u.vec.items[j];
                if (mg_tl_get_i64(ch, "id", &id) == MG_OK && id == rec.peer_id) {
                    dialog_apply_chat(ch, &rec);
                    break;
                }
            }
        }

        if (messages) {
            for (j = 0; j < messages->u.vec.count; ++j) {
                int32_t mid = 0;
                const mg_tl_value *m = messages->u.vec.items[j];
                if (mg_tl_get_i32(m, "id", &mid) == MG_OK && mid == rec.top_msg_id) {
                    const mg_tl_value *mp = NULL;
                    uint8_t mpt = 0;
                    int64_t mpid = 0;
                    if (mg_tl_get_obj(m, "peer_id", &mp) == MG_OK && mp) {
                        mpid = extract_peer_id(mp, &mpt);
                        if (mpid != rec.peer_id || mpt != rec.peer_type) continue;
                    }
                    dialog_apply_last_message(m, users, chats, &rec);
                    break;
                }
            }
        }
        if (rec.title[0] == 0) snprintf(rec.title, sizeof(rec.title), "Peer %lld", (long long)rec.peer_id);
        mg_store_upsert_dialog(cl->store, &rec);
        if (rec.read_outbox_max_id > 0) {
            mg_store_mark_read_outbox(cl->store, rec.peer_id, rec.read_outbox_max_id);
        }
        saved++;

        if (rec.date > 0) {
            if (out_next_date) *out_next_date = rec.date;
            if (out_next_id) *out_next_id = rec.top_msg_id;
            if (out_next_peer_id) *out_next_peer_id = rec.peer_id;
            if (out_next_peer_type) *out_next_peer_type = rec.peer_type;
            if (out_next_access) *out_next_access = rec.access_hash;
        }
    }
    mg_store_commit(cl->store);
    return saved;
}

mg_status mg_client_sync_pinned_dialogs(mg_client *cl, int32_t folder_id, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 8192u, 2u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.getPinnedDialogs");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i32(&a, req, "folder_id", folder_id);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        save_dialogs_from_response(cl, res, folder_id, 1, NULL, NULL, NULL, NULL, NULL);
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_sync_dialogs_folder(mg_client *cl, int32_t folder_id, int32_t limit, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *offset_peer, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s = MG_OK;
    int32_t target = (limit > 0) ? limit : 800;
    int32_t total_saved = 0;
    int32_t off_date = 0, off_id = 0;
    int64_t off_peer_id = 0, off_access = 0;
    uint8_t off_peer_type = 0;
    int page;

    if (out_err && err_cap) out_err[0] = 0;
    if (!cl) return MG_E_ARG;
    if (target > 1200) target = 1200;

    mg_arena_init(&a, 16384u, 4u * 1024u * 1024u);

    for (page = 0; page < 12 && total_saved < target; ++page) {
        int32_t batch_limit = target - total_saved;
        if (batch_limit > 100) batch_limit = 100;

        mg_arena_reset(&a);
        req = mg_tl_new_obj(&a, "messages.getDialogs");
        offset_peer = (page == 0 || off_peer_id == 0)
            ? mg_tl_new_obj(&a, "inputPeerEmpty")
            : build_input_peer(&a, off_peer_id, off_peer_type, off_access);
        if (!req || !offset_peer) { s = MG_E_NOMEM; break; }
        /* Always explicitly set folder_id (even for 0!) so Telegram separates
           main list vs archive instead of mixing folders, matching Telegram-iOS. */
        if (folder_id >= 0) {
            mg_tl_set_i32(&a, req, "folder_id", folder_id);
        }
        if (folder_id > 0) {
            mg_tl_set_flag(req, "exclude_pinned");
        }
        mg_tl_set_i32(&a, req, "offset_date", off_date);
        mg_tl_set_i32(&a, req, "offset_id", off_id);
        mg_tl_set(req, "offset_peer", offset_peer);
        mg_tl_set_i32(&a, req, "limit", batch_limit);
        mg_tl_set_i64(&a, req, "hash", 0);

        res = NULL;
        s = rpc_with_migrate(cl, &a, req, &res, &err);
        if (s != MG_OK || !res) {
            if (page > 0) s = MG_OK;
            break;
        }
        if (res->u.obj.ctor && strcmp(res->u.obj.ctor->name, "messages.dialogsNotModified") == 0) {
            break;
        }

        int32_t next_date = off_date, next_id = off_id;
        int64_t next_peer_id = 0, next_access = 0;
        uint8_t next_peer_type = 0;
        int saved = save_dialogs_from_response(cl, res, folder_id, 0,
                                               &next_date, &next_id,
                                               &next_peer_id, &next_peer_type,
                                               &next_access);
        if (saved == 0) break;
        total_saved += saved;

        if (!res->u.obj.ctor || strcmp(res->u.obj.ctor->name, "messages.dialogsSlice") != 0) {
            break;
        }
        if (next_peer_id == 0 ||
            (next_date == off_date && next_id == off_id && next_peer_id == off_peer_id)) {
            break;
        }
        off_date = next_date;
        off_id = next_id;
        off_peer_id = next_peer_id;
        off_peer_type = next_peer_type;
        off_access = next_access;
    }

    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }

    mg_arena_free(&a);
    return s;
}

mg_status mg_client_sync_history_offset(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                        int32_t limit, int32_t offset_id, int32_t *out_count,
                                        char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *peer, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl) return MG_E_ARG;

    mg_arena_init(&a, 16384u, 4u * 1024u * 1024u);
    if (offset_id == 0 && cl->store) {
        mg_tl_value *pd_req = mg_tl_new_obj(&a, "messages.getPeerDialogs");
        mg_tl_value *idp = mg_tl_new_obj(&a, "inputDialogPeer");
        mg_tl_value *p2 = build_input_peer(&a, peer_id, peer_type, access_hash);
        mg_tl_value *pvec = mg_tl_new_vec(&a, 1u);
        mg_tl_value *pd_res = NULL;
        if (pd_req && idp && p2 && pvec) {
            mg_tl_set(idp, "peer", p2);
            mg_tl_vec_set(pvec, 0u, idp);
            mg_tl_set(pd_req, "peers", pvec);
            if (rpc_with_migrate(cl, &a, pd_req, &pd_res, &err) == MG_OK && pd_res) {
                const mg_tl_value *dlgs = NULL;
                if (mg_tl_get_vec(pd_res, "dialogs", &dlgs) == MG_OK && dlgs && dlgs->u.vec.count > 0) {
                    int32_t romax = 0;
                    mg_dialog_record kd;
                    if (mg_tl_get_i32(dlgs->u.vec.items[0], "read_outbox_max_id", &romax) == MG_OK && romax > 0) {
                        if (mg_store_get_dialog(cl->store, peer_id, &kd) == MG_OK) {
                            if (romax > kd.read_outbox_max_id) {
                                kd.read_outbox_max_id = romax;
                                mg_store_upsert_dialog(cl->store, &kd);
                            }
                        }
                        mg_store_mark_read_outbox(cl->store, peer_id, romax);
                    }
                }
            }
        }
        mg_arena_reset(&a);
    }
    req = mg_tl_new_obj(&a, "messages.getHistory");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !peer) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", peer);
    mg_tl_set_i32(&a, req, "offset_id", offset_id > 0 ? offset_id : 0);
    mg_tl_set_i32(&a, req, "offset_date", 0);
    mg_tl_set_i32(&a, req, "add_offset", 0);
    mg_tl_set_i32(&a, req, "limit", limit > 0 ? limit : 50);
    mg_tl_set_i32(&a, req, "max_id", 0);
    mg_tl_set_i32(&a, req, "min_id", 0);
    mg_tl_set_i64(&a, req, "hash", 0);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *messages = NULL, *users = NULL, *chats = NULL;
        uint32_t i;
        mg_tl_get_vec(res, "users", &users);
        mg_tl_get_vec(res, "chats", &chats);
        if (mg_tl_get_vec(res, "messages", &messages) == MG_OK && messages && cl->store) {
            if (out_count) *out_count = (int32_t)messages->u.vec.count;
            mg_store_begin(cl->store);
            update_dialog_from_entities(cl, peer_id, peer_type, users, chats);
            cache_user_peer_photos(cl, users);
            cache_chat_peer_photos(cl, chats);
            /* Store oldest-to-newest so replies can resolve earlier messages in the same batch */
            for (i = messages->u.vec.count; i > 0; --i) {
                store_tl_message_record(cl, peer_id, messages->u.vec.items[i - 1], users, chats, NULL);
            }
            mg_store_commit(cl->store);
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_sync_history(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                 int32_t limit, char *out_err, size_t err_cap) {
    return mg_client_sync_history_offset(cl, peer_id, peer_type, access_hash, limit, 0, NULL, out_err, err_cap);
}

mg_status mg_client_sync_history_around(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                        int32_t center_msg_id, int32_t limit, int32_t *out_count,
                                        char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    int32_t lim = limit > 0 ? limit : 40;
    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || peer_id == 0 || center_msg_id <= 0) return MG_E_ARG;
    if (access_hash == 0 && cl->store) {
        mg_dialog_record kd;
        if (mg_store_get_dialog(cl->store, peer_id, &kd) == MG_OK) access_hash = kd.access_hash;
    }

    mg_arena_init(&a, 16384u, 2u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.getHistory");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !peer) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", peer);
    mg_tl_set_i32(&a, req, "offset_id", center_msg_id);
    mg_tl_set_i32(&a, req, "offset_date", 0);
    mg_tl_set_i32(&a, req, "add_offset", -(lim / 2));
    mg_tl_set_i32(&a, req, "limit", lim);
    mg_tl_set_i32(&a, req, "max_id", 0);
    mg_tl_set_i32(&a, req, "min_id", 0);
    mg_tl_set_i64(&a, req, "hash", 0);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *messages = NULL, *users = NULL, *chats = NULL;
        uint32_t i;
        mg_tl_get_vec(res, "users", &users);
        mg_tl_get_vec(res, "chats", &chats);
        if (mg_tl_get_vec(res, "messages", &messages) == MG_OK && messages && cl->store) {
            if (out_count) *out_count = (int32_t)messages->u.vec.count;
            mg_store_begin(cl->store);
            update_dialog_from_entities(cl, peer_id, peer_type, users, chats);
            cache_user_peer_photos(cl, users);
            cache_chat_peer_photos(cl, chats);
            for (i = messages->u.vec.count; i > 0; --i) {
                store_tl_message_record(cl, peer_id, messages->u.vec.items[i - 1], users, chats, NULL);
            }
            mg_store_commit(cl->store);
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_pinned_messages(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                        mg_message_record *out_msgs, size_t max_msgs, size_t *out_count,
                                        char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *flt = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t count = 0;

    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || peer_id == 0 || !out_msgs || max_msgs == 0) return MG_E_ARG;
    if (access_hash == 0 && cl->store) {
        mg_dialog_record kd;
        if (mg_store_get_dialog(cl->store, peer_id, &kd) == MG_OK) access_hash = kd.access_hash;
    }

    mg_arena_init(&a, 16384u, 2u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.search");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    flt = mg_tl_new_obj(&a, "inputMessagesFilterPinned");
    if (!req || !peer || !flt) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", peer);
    mg_tl_set_str(&a, req, "q", "");
    mg_tl_set(req, "filter", flt);
    mg_tl_set_i32(&a, req, "min_date", 0);
    mg_tl_set_i32(&a, req, "max_date", 0);
    mg_tl_set_i32(&a, req, "offset_id", 0);
    mg_tl_set_i32(&a, req, "add_offset", 0);
    mg_tl_set_i32(&a, req, "limit", (int32_t)(max_msgs > 20u ? 20u : max_msgs));
    mg_tl_set_i32(&a, req, "max_id", 0);
    mg_tl_set_i32(&a, req, "min_id", 0);
    mg_tl_set_i64(&a, req, "hash", 0);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *messages = NULL, *users = NULL, *chats = NULL;
        uint32_t i;
        mg_tl_get_vec(res, "users", &users);
        mg_tl_get_vec(res, "chats", &chats);
        if (mg_tl_get_vec(res, "messages", &messages) == MG_OK && messages) {
            if (cl->store) {
                mg_store_begin(cl->store);
                cache_user_peer_photos(cl, users);
                cache_chat_peer_photos(cl, chats);
            }
            for (i = 0; i < messages->u.vec.count && count < max_msgs; ++i) {
                mg_message_record rec;
                store_tl_message_record(cl, peer_id, messages->u.vec.items[i], users, chats, &rec);
                if (rec.msg_id > 0) out_msgs[count++] = rec;
            }
            if (cl->store) mg_store_commit(cl->store);
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_update_pinned_message(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                          int32_t msg_id, int unpin, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || peer_id == 0 || msg_id <= 0) return MG_E_ARG;
    if (access_hash == 0 && cl->store) {
        mg_dialog_record kd;
        if (mg_store_get_dialog(cl->store, peer_id, &kd) == MG_OK) access_hash = kd.access_hash;
    }

    mg_arena_init(&a, 4096u, 65536u);
    req = mg_tl_new_obj(&a, "messages.updatePinnedMessage");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !peer) { mg_arena_free(&a); return MG_E_NOMEM; }
    if (unpin) mg_tl_set_flag(req, "unpin");
    mg_tl_set(req, "peer", peer);
    mg_tl_set_i32(&a, req, "id", msg_id);
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_full_info(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                  mg_peer_full_info *out_info, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    mg_dialog_record cached_d;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !out_info) return MG_E_ARG;
    memset(out_info, 0, sizeof(*out_info));
    out_info->peer_id = peer_id;
    out_info->peer_type = peer_type;

    if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &cached_d) == MG_OK) {
        access_hash = cached_d.access_hash;
    }
    if (access_hash == 0 && (peer_type == 1 || peer_type == 3) && peer_id != cl->session.self_user_id) {
        mg_client_sync_dialogs(cl, 80, NULL, 0);
        if (cl->store && mg_store_get_dialog(cl->store, peer_id, &cached_d) == MG_OK) {
            access_hash = cached_d.access_hash;
        }
    }

    mg_arena_init(&a, 8192u, 1024u * 1024u);
    if (peer_type == 3) {
        mg_tl_value *ch = mg_tl_new_obj(&a, "inputChannel");
        req = mg_tl_new_obj(&a, "channels.getFullChannel");
        if (req && ch) {
            mg_tl_set_i64(&a, ch, "channel_id", peer_id);
            mg_tl_set_i64(&a, ch, "access_hash", access_hash);
            mg_tl_set(req, "channel", ch);
        }
    } else if (peer_type == 2) {
        req = mg_tl_new_obj(&a, "messages.getFullChat");
        if (req) mg_tl_set_i64(&a, req, "chat_id", peer_id);
    } else {
        mg_tl_value *iu = (peer_id == cl->session.self_user_id)
            ? mg_tl_new_obj(&a, "inputUserSelf")
            : mg_tl_new_obj(&a, "inputUser");
        req = mg_tl_new_obj(&a, "users.getFullUser");
        if (req && iu) {
            if (peer_id != cl->session.self_user_id) {
                mg_tl_set_i64(&a, iu, "user_id", peer_id);
                mg_tl_set_i64(&a, iu, "access_hash", access_hash);
            }
            mg_tl_set(req, "id", iu);
        }
    }
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        if (peer_type == 1) {
            const mg_tl_value *fu = NULL, *users = NULL, *chats = NULL;
            mg_tl_get_vec(res, "chats", &chats);
            if (mg_tl_get_obj(res, "full_user", &fu) == MG_OK && fu) {
                const mg_tl_value *bd = NULL, *sm = NULL;
                copy_tl_str(fu, "about", out_info->bio, sizeof(out_info->bio));
                mg_tl_get_i32(fu, "common_chats_count", &out_info->common_chats_count);
                mg_tl_get_i32(fu, "pinned_msg_id", &out_info->pinned_msg_id);
                mg_tl_get_i32(fu, "stargifts_count", &out_info->stargifts_count);
                mg_tl_get_i64(fu, "personal_channel_id", &out_info->personal_channel_id);
                mg_tl_get_i32(fu, "personal_channel_message", &out_info->personal_channel_msg_id);
                if (mg_tl_get_obj(fu, "birthday", &bd) == MG_OK && bd) {
                    mg_tl_get_i32(bd, "day", &out_info->birthday_day);
                    mg_tl_get_i32(bd, "month", &out_info->birthday_month);
                    mg_tl_get_i32(bd, "year", &out_info->birthday_year);
                }
                if (mg_tl_get_obj(fu, "saved_music", &sm) == MG_OK && sm) {
                    extract_document_object(sm, 0, 0, 0, &out_info->saved_music);
                    if (out_info->saved_music.doc_id != 0) {
                        out_info->has_saved_music = 1u;
                    }
                }
            }
            if (chats && out_info->personal_channel_id != 0) {
                uint32_t j;
                cache_chat_peer_photos(cl, chats);
                for (j = 0; j < chats->u.vec.count; ++j) {
                    int64_t cid = 0;
                    const mg_tl_value *ch = chats->u.vec.items[j];
                    if (mg_tl_get_i64(ch, "id", &cid) == MG_OK && cid == out_info->personal_channel_id) {
                        copy_tl_str(ch, "title", out_info->personal_channel_title, sizeof(out_info->personal_channel_title));
                        extract_username_any(ch, out_info->personal_channel_username, sizeof(out_info->personal_channel_username));
                        mg_tl_get_i64(ch, "access_hash", &out_info->personal_channel_access_hash);
                        mg_tl_get_i32(ch, "participants_count", &out_info->personal_channel_members);
                        break;
                    }
                }
            }
            if (mg_tl_get_vec(res, "users", &users) == MG_OK && users) {
                uint32_t j;
                update_dialog_from_entities(cl, peer_id, 1u, users, NULL);
                cache_user_peer_photos(cl, users);
                for (j = 0; j < users->u.vec.count; ++j) {
                    int64_t uid = 0;
                    const mg_tl_value *u = users->u.vec.items[j];
                    if (mg_tl_get_i64(u, "id", &uid) == MG_OK && uid == peer_id) {
                        const mg_tl_value *up = NULL;
                        format_user_title(u, out_info->title, sizeof(out_info->title));
                        extract_username_any(u, out_info->username, sizeof(out_info->username));
                        copy_tl_str(u, "phone", out_info->phone, sizeof(out_info->phone));
                        out_info->verified = mg_tl_has(u, "verified") ? 1u : 0u;
                        out_info->is_bot = mg_tl_has(u, "bot") ? 1u : 0u;
                        out_info->is_contact = (mg_tl_has(u, "contact") || mg_tl_has(u, "mutual_contact")) ? 1u : 0u;
                        if (mg_tl_get_obj(u, "photo", &up) == MG_OK && up) {
                            mg_tl_get_i32(up, "dc_id", &out_info->dc_id);
                        }
                        if (out_info->dc_id <= 0 && cached_d.avatar_dc_id > 0) out_info->dc_id = cached_d.avatar_dc_id;
                        extract_user_status(u, out_info->status_text, sizeof(out_info->status_text), &out_info->online);
                        break;
                    }
                }
            }
            if (out_info->personal_channel_id != 0 && out_info->personal_channel_msg_id > 0) {
                mg_tl_value *cm_req = NULL, *ich = NULL, *ivec = NULL, *imid = NULL, *cm_res = NULL;
                mg_arena_reset(&a);
                cm_req = mg_tl_new_obj(&a, "channels.getMessages");
                ich = mg_tl_new_obj(&a, "inputChannel");
                ivec = mg_tl_new_vec(&a, 1u);
                imid = mg_tl_new_obj(&a, "inputMessageID");
                if (cm_req && ich && ivec && imid) {
                    mg_tl_set_i64(&a, ich, "channel_id", out_info->personal_channel_id);
                    mg_tl_set_i64(&a, ich, "access_hash", out_info->personal_channel_access_hash);
                    mg_tl_set_i32(&a, imid, "id", out_info->personal_channel_msg_id);
                    mg_tl_vec_set(ivec, 0u, imid);
                    mg_tl_set(cm_req, "channel", ich);
                    mg_tl_set(cm_req, "id", ivec);
                    if (rpc_with_migrate(cl, &a, cm_req, &cm_res, &err) == MG_OK && cm_res) {
                        const mg_tl_value *msgs = NULL;
                        if (mg_tl_get_vec(cm_res, "messages", &msgs) == MG_OK && msgs && msgs->u.vec.count > 0) {
                            const mg_tl_value *pm = msgs->u.vec.items[0];
                            mg_tl_get_i32(pm, "date", &out_info->personal_channel_date);
                            extract_message_preview(pm, out_info->personal_channel_preview, sizeof(out_info->personal_channel_preview));
                        }
                    }
                }
            }
        } else {
            const mg_tl_value *fc = NULL, *chats = NULL;
            if (mg_tl_get_obj(res, "full_chat", &fc) == MG_OK && fc) {
                copy_tl_str(fc, "about", out_info->bio, sizeof(out_info->bio));
                mg_tl_get_i32(fc, "participants_count", &out_info->members_count);
                mg_tl_get_i32(fc, "online_count", &out_info->online_count);
                mg_tl_get_i32(fc, "pinned_msg_id", &out_info->pinned_msg_id);
                mg_tl_get_i32(fc, "stargifts_count", &out_info->stargifts_count);
            }
            if (mg_tl_get_vec(res, "chats", &chats) == MG_OK && chats) {
                uint32_t j;
                update_dialog_from_entities(cl, peer_id, peer_type, NULL, chats);
                cache_chat_peer_photos(cl, chats);
                for (j = 0; j < chats->u.vec.count; ++j) {
                    int64_t cid = 0;
                    const mg_tl_value *ch = chats->u.vec.items[j];
                    if (mg_tl_get_i64(ch, "id", &cid) == MG_OK && cid == peer_id) {
                        const mg_tl_value *cp = NULL;
                        copy_tl_str(ch, "title", out_info->title, sizeof(out_info->title));
                        extract_username_any(ch, out_info->username, sizeof(out_info->username));
                        out_info->verified = mg_tl_has(ch, "verified") ? 1u : 0u;
                        out_info->is_broadcast = mg_tl_has(ch, "broadcast") ? 1u : 0u;
                        out_info->is_megagroup = mg_tl_has(ch, "megagroup") ? 1u : 0u;
                        out_info->is_channel = (out_info->is_broadcast || out_info->is_megagroup) ? 1u : 0u;
                        out_info->is_member = mg_tl_has(ch, "left") ? 0u : 1u;
                        if (mg_tl_get_obj(ch, "photo", &cp) == MG_OK && cp) {
                            mg_tl_get_i32(cp, "dc_id", &out_info->dc_id);
                        }
                        if (out_info->dc_id <= 0 && cached_d.avatar_dc_id > 0) out_info->dc_id = cached_d.avatar_dc_id;
                        if (out_info->members_count <= 0) {
                            mg_tl_get_i32(ch, "participants_count", &out_info->members_count);
                        }
                        out_info->status_text[0] = 0;
                        break;
                    }
                }
            }
        }
        if (peer_id == 3768126556LL || strcasecmp(out_info->username, "MuraGram_tg") == 0) {
            out_info->verified = 1u;
        }
    } else if (peer_type == 1) {
        /* Fallback to users.getUsers if getFullUser failed (e.g. min user or missing access_hash) */
        mg_tl_value *gu_req = mg_tl_new_obj(&a, "users.getUsers");
        mg_tl_value *vec = mg_tl_new_vec(&a, 1u);
        mg_tl_value *iu = mg_tl_new_obj(&a, "inputUser");
        mg_tl_value *gu_res = NULL;
        if (gu_req && vec && iu) {
            mg_tl_set_i64(&a, iu, "user_id", peer_id);
            mg_tl_set_i64(&a, iu, "access_hash", access_hash);
            mg_tl_vec_set(vec, 0u, iu);
            mg_tl_set(gu_req, "id", vec);
            if (rpc_with_migrate(cl, &a, gu_req, &gu_res, &err) == MG_OK && gu_res && gu_res->kind == MG_TL_V_VEC && gu_res->u.vec.count > 0) {
                const mg_tl_value *u = gu_res->u.vec.items[0];
                update_dialog_from_entities(cl, peer_id, 1u, gu_res, NULL);
                format_user_title(u, out_info->title, sizeof(out_info->title));
                extract_username_any(u, out_info->username, sizeof(out_info->username));
                copy_tl_str(u, "phone", out_info->phone, sizeof(out_info->phone));
                out_info->verified = mg_tl_has(u, "verified") ? 1u : 0u;
                out_info->is_bot = mg_tl_has(u, "bot") ? 1u : 0u;
                extract_user_status(u, out_info->status_text, sizeof(out_info->status_text), &out_info->online);
                s = MG_OK;
            }
        }
    }
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }

    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_saved_star_gifts(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                         const char *offset,
                                         mg_star_gift_record *out_gifts, size_t max_gifts,
                                         size_t *out_count, int32_t *out_total,
                                         char *out_next_offset, size_t next_cap,
                                         char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t count = 0;

    if (out_count) *out_count = 0;
    if (out_total) *out_total = 0;
    if (out_next_offset && next_cap) out_next_offset[0] = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || peer_id == 0 || !out_gifts || max_gifts == 0) return MG_E_ARG;
    if (access_hash == 0 && cl->store) {
        mg_dialog_record kd;
        if (mg_store_get_dialog(cl->store, peer_id, &kd) == MG_OK) access_hash = kd.access_hash;
    }

    mg_arena_init(&a, 16384u, 2u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "payments.getSavedStarGifts");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !peer) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", peer);
    mg_tl_set_str(&a, req, "offset", (offset && offset[0]) ? offset : "");
    mg_tl_set_i32(&a, req, "limit", (int32_t)(max_gifts > 60u ? 60u : max_gifts));

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *gifts = NULL, *users = NULL, *chats = NULL;
        int32_t total = 0;
        uint32_t i, j;
        mg_tl_get_i32(res, "count", &total);
        if (out_next_offset && next_cap) copy_tl_str(res, "next_offset", out_next_offset, next_cap);
        mg_tl_get_vec(res, "users", &users);
        mg_tl_get_vec(res, "chats", &chats);
        if (cl->store) {
            mg_store_begin(cl->store);
            cache_user_peer_photos(cl, users);
            cache_chat_peer_photos(cl, chats);
            mg_store_commit(cl->store);
        }
        if (mg_tl_get_vec(res, "gifts", &gifts) == MG_OK && gifts) {
            if (total <= 0) total = (int32_t)gifts->u.vec.count;
            for (i = 0; i < gifts->u.vec.count && count < max_gifts; ++i) {
                const mg_tl_value *sg = gifts->u.vec.items[i];
                const mg_tl_value *from_p = NULL, *gobj = NULL, *mobj = NULL, *st_doc = NULL;
                mg_star_gift_record *rec = &out_gifts[count];
                if (!sg) continue;
                memset(rec, 0, sizeof(*rec));
                mg_tl_get_i32(sg, "date", &rec->date);
                mg_tl_get_i64(sg, "saved_id", &rec->saved_id);
                mg_tl_get_i32(sg, "gift_num", &rec->gift_num);
                mg_tl_get_i64(sg, "convert_stars", &rec->convert_stars);
                rec->name_hidden = mg_tl_has(sg, "name_hidden") ? 1u : 0u;
                rec->pinned = mg_tl_has(sg, "pinned_to_top") ? 1u : 0u;
                if (mg_tl_get_obj(sg, "message", &mobj) == MG_OK && mobj) {
                    copy_tl_str(mobj, "text", rec->message, sizeof(rec->message));
                }
                if (mg_tl_get_obj(sg, "from_id", &from_p) == MG_OK && from_p) {
                    rec->from_id = extract_peer_id(from_p, &rec->from_type);
                    if (rec->from_type == 1 && users) {
                        for (j = 0; j < users->u.vec.count; ++j) {
                            int64_t uid = 0;
                            const mg_tl_value *u = users->u.vec.items[j];
                            if (mg_tl_get_i64(u, "id", &uid) == MG_OK && uid == rec->from_id) {
                                format_user_title(u, rec->from_name, sizeof(rec->from_name));
                                break;
                            }
                        }
                    } else if (chats) {
                        for (j = 0; j < chats->u.vec.count; ++j) {
                            int64_t cid = 0;
                            const mg_tl_value *ch = chats->u.vec.items[j];
                            if (mg_tl_get_i64(ch, "id", &cid) == MG_OK && cid == rec->from_id) {
                                copy_tl_str(ch, "title", rec->from_name, sizeof(rec->from_name));
                                break;
                            }
                        }
                    }
                }
                if (mg_tl_get_obj(sg, "gift", &gobj) == MG_OK && gobj) {
                    rec->is_unique = mg_tl_is(gobj, MG_TL_ID_starGiftUnique) ? 1u : 0u;
                    mg_tl_get_i64(gobj, "id", &rec->gift_id);
                    if (rec->is_unique) {
                        const mg_tl_value *attrs = NULL;
                        /* On starGiftUnique, the collectible number and artwork
                           live on the unique gift / its model attribute, not on
                           the ordinary StarGift sticker field. */
                        mg_tl_get_i32(gobj, "num", &rec->gift_num);
                        mg_tl_get_i64(gobj, "value_amount", &rec->value_amount);
                        copy_tl_str(gobj, "value_currency", rec->value_currency, sizeof(rec->value_currency));
                        if (mg_tl_get_vec(gobj, "attributes", &attrs) == MG_OK && attrs) {
                            uint32_t ai;
                            for (ai = 0; ai < attrs->u.vec.count; ++ai) {
                                const mg_tl_value *attr = attrs->u.vec.items[ai];
                                const mg_tl_value *model_doc = NULL;
                                if (!attr) continue;
                                if (mg_tl_is(attr, MG_TL_ID_starGiftAttributeModel)) {
                                    copy_tl_str(attr, "name", rec->model_name, sizeof(rec->model_name));
                                    if (mg_tl_get_obj(attr, "document", &model_doc) == MG_OK && model_doc) {
                                        extract_document_object(model_doc, 0, 0, 0, &rec->sticker_doc);
                                    }
                                } else if (mg_tl_is(attr, MG_TL_ID_starGiftAttributePattern)) {
                                    copy_tl_str(attr, "name", rec->pattern_name, sizeof(rec->pattern_name));
                                    if (mg_tl_get_obj(attr, "document", &model_doc) == MG_OK && model_doc) {
                                        extract_document_object(model_doc, 0, 0, 0, &rec->pattern_doc);
                                    }
                                } else if (mg_tl_is(attr, MG_TL_ID_starGiftAttributeBackdrop)) {
                                    copy_tl_str(attr, "name", rec->backdrop_name, sizeof(rec->backdrop_name));
                                    mg_tl_get_i32(attr, "center_color", &rec->backdrop_center_color);
                                    mg_tl_get_i32(attr, "edge_color", &rec->backdrop_edge_color);
                                    mg_tl_get_i32(attr, "pattern_color", &rec->backdrop_pattern_color);
                                }
                            }
                        }
                    }
                    mg_tl_get_i64(gobj, "stars", &rec->stars);
                    if (rec->convert_stars <= 0) mg_tl_get_i64(gobj, "convert_stars", &rec->convert_stars);
                    copy_tl_str(gobj, "title", rec->title, sizeof(rec->title));
                    rec->limited = mg_tl_has(gobj, "limited") ? 1u : 0u;
                    mg_tl_get_i32(gobj, "availability_remains", &rec->availability_remains);
                    mg_tl_get_i32(gobj, "availability_total", &rec->availability_total);
                    if (mg_tl_get_obj(gobj, "sticker", &st_doc) == MG_OK && st_doc) {
                        extract_document_object(st_doc, 0, 0, 0, &rec->sticker_doc);
                    }
                    if (rec->is_unique && rec->sticker_doc.doc_id == 0 &&
                        mg_tl_get_obj(gobj, "document", &st_doc) == MG_OK && st_doc) {
                        extract_document_object(st_doc, 0, 0, 0, &rec->sticker_doc);
                    }
                }
                if (rec->gift_id != 0 || rec->sticker_doc.doc_id != 0) {
                    count++;
                }
            }
        }
        if (out_total) *out_total = total;
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }

    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_add_contact(mg_client *cl, int64_t user_id, int64_t access_hash,
                                const char *first_name, const char *last_name, const char *phone,
                                char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *iu = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || user_id == 0) return MG_E_ARG;
    if (access_hash == 0 && cl->store) {
        mg_dialog_record kd;
        if (mg_store_get_dialog(cl->store, user_id, &kd) == MG_OK) access_hash = kd.access_hash;
    }
    mg_arena_init(&a, 4096u, 65536u);
    req = mg_tl_new_obj(&a, "contacts.addContact");
    iu = mg_tl_new_obj(&a, "inputUser");
    if (!req || !iu) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, iu, "user_id", user_id);
    mg_tl_set_i64(&a, iu, "access_hash", access_hash);
    mg_tl_set(req, "id", iu);
    mg_tl_set_str(&a, req, "first_name", (first_name && first_name[0]) ? first_name : "User");
    mg_tl_set_str(&a, req, "last_name", last_name ? last_name : "");
    mg_tl_set_str(&a, req, "phone", phone ? phone : "");
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_delete_contact(mg_client *cl, int64_t user_id, int64_t access_hash,
                                   char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *vec = NULL, *iu = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || user_id == 0) return MG_E_ARG;
    if (access_hash == 0 && cl->store) {
        mg_dialog_record kd;
        if (mg_store_get_dialog(cl->store, user_id, &kd) == MG_OK) access_hash = kd.access_hash;
    }
    mg_arena_init(&a, 4096u, 65536u);
    req = mg_tl_new_obj(&a, "contacts.deleteContacts");
    vec = mg_tl_new_vec(&a, 1u);
    iu = mg_tl_new_obj(&a, "inputUser");
    if (!req || !vec || !iu) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, iu, "user_id", user_id);
    mg_tl_set_i64(&a, iu, "access_hash", access_hash);
    mg_tl_vec_set(vec, 0u, iu);
    mg_tl_set(req, "id", vec);
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_saved_music(mg_client *cl, int64_t user_id, int64_t access_hash,
                                    int32_t offset, int32_t limit,
                                    mg_message_record *out_tracks, size_t max_tracks,
                                    size_t *out_count, int32_t *out_total,
                                    char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *iu = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t count = 0;
    int32_t lim = (limit > 0 && limit <= 100) ? limit : 50;

    if (out_count) *out_count = 0;
    if (out_total) *out_total = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || user_id == 0 || !out_tracks || max_tracks == 0) return MG_E_ARG;
    if (access_hash == 0 && cl->store) {
        mg_dialog_record kd;
        if (mg_store_get_dialog(cl->store, user_id, &kd) == MG_OK) access_hash = kd.access_hash;
    }

    mg_arena_init(&a, 16384u, 2u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "users.getSavedMusic");
    iu = (user_id == cl->session.self_user_id)
        ? mg_tl_new_obj(&a, "inputUserSelf")
        : mg_tl_new_obj(&a, "inputUser");
    if (!req || !iu) { mg_arena_free(&a); return MG_E_NOMEM; }
    if (user_id != cl->session.self_user_id) {
        mg_tl_set_i64(&a, iu, "user_id", user_id);
        mg_tl_set_i64(&a, iu, "access_hash", access_hash);
    }
    mg_tl_set(req, "id", iu);
    mg_tl_set_i32(&a, req, "offset", offset > 0 ? offset : 0);
    mg_tl_set_i32(&a, req, "limit", (int32_t)(lim > (int32_t)max_tracks ? (int32_t)max_tracks : lim));
    mg_tl_set_i64(&a, req, "hash", 0);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *docs = NULL;
        int32_t total = 0;
        uint32_t i;
        mg_tl_get_i32(res, "count", &total);
        if (mg_tl_get_vec(res, "documents", &docs) == MG_OK && docs) {
            if (total <= 0) total = (int32_t)docs->u.vec.count;
            for (i = 0; i < docs->u.vec.count && count < max_tracks; ++i) {
                mg_message_record rec;
                memset(&rec, 0, sizeof(rec));
                rec.peer_id = user_id;
                rec.msg_id = (int32_t)(i + 1);
                extract_document_object(docs->u.vec.items[i], 0, 0, 0, &rec);
                if (rec.doc_id != 0) {
                    rec.media_type = 7u;
                    out_tracks[count++] = rec;
                }
            }
        }
        if (out_total) *out_total = total;
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_save_music(mg_client *cl, int64_t doc_id, int64_t access_hash,
                               const uint8_t *file_ref, size_t file_ref_len, int unsave,
                               char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *idoc = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || doc_id == 0) return MG_E_ARG;

    mg_arena_init(&a, 4096u, 65536u);
    req = mg_tl_new_obj(&a, "account.saveMusic");
    idoc = mg_tl_new_obj(&a, "inputDocument");
    if (!req || !idoc) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, idoc, "id", doc_id);
    mg_tl_set_i64(&a, idoc, "access_hash", access_hash);
    mg_tl_set_bytes(&a, idoc, "file_reference",
                    file_ref ? file_ref : (const uint8_t *)"",
                    file_ref ? file_ref_len : 0u);
    if (unsave) mg_tl_set_flag(req, "unsave");
    mg_tl_set(req, "id", idoc);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_load_sticker_docs(mg_client *cl, mg_message_record *out_items, size_t max_items,
                                      size_t *out_count, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    mg_tl_value *req, *res = NULL;
    mg_status s;
    int64_t set_ids[8];
    int64_t set_hashes[8];
    int set_total = 0;
    size_t count = 0;
    uint32_t i;

    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !out_items || max_items == 0) return MG_E_ARG;

    mg_arena_init(&a, 16384u, 4u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.getAllStickers");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, req, "hash", 0);
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *sets = NULL;
        if (mg_tl_get_vec(res, "sets", &sets) == MG_OK && sets) {
            for (i = 0; i < sets->u.vec.count && set_total < 8; ++i) {
                const mg_tl_value *set = sets->u.vec.items[i];
                int64_t sid = 0, shash = 0;
                if (!set) continue;
                if (mg_tl_has(set, "masks")) continue;
                if (mg_tl_get_i64(set, "id", &sid) != MG_OK || sid == 0) continue;
                mg_tl_get_i64(set, "access_hash", &shash);
                set_ids[set_total] = sid;
                set_hashes[set_total] = shash;
                set_total++;
            }
        }
    }

    for (i = 0; i < (uint32_t)set_total && count < max_items; ++i) {
        const mg_tl_value *set = NULL, *docs = NULL;
        mg_tl_value *iset;
        uint32_t j;
        mg_arena_reset(&a);
        req = mg_tl_new_obj(&a, "messages.getStickerSet");
        iset = mg_tl_new_obj(&a, "inputStickerSetID");
        if (!req || !iset) { s = MG_E_NOMEM; break; }
        mg_tl_set_i64(&a, iset, "id", set_ids[i]);
        mg_tl_set_i64(&a, iset, "access_hash", set_hashes[i]);
        mg_tl_set(req, "stickerset", iset);
        mg_tl_set_i32(&a, req, "hash", 0);
        res = NULL;
        s = rpc_with_migrate(cl, &a, req, &res, &err);
        if (s != MG_OK || !res) { s = MG_OK; continue; }
        if (mg_tl_get_obj(res, "set", &set) == MG_OK && set && mg_tl_has(set, "masks")) {
            continue;
        }
        if (mg_tl_get_vec(res, "documents", &docs) != MG_OK || !docs) continue;
        for (j = 0; j < docs->u.vec.count && count < max_items; ++j) {
            mg_message_record rec;
            const mg_tl_value *doc = docs->u.vec.items[j];
            memset(&rec, 0, sizeof(rec));
            extract_document_object(doc, 0, 0, 0, &rec);
            if (rec.media_type != 4u || rec.doc_id == 0) continue;
            out_items[count++] = rec;
        }
    }

    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return count > 0 ? MG_OK : s;
}

mg_status mg_client_refresh_self(mg_client *cl, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *iu, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl) return MG_E_ARG;

    mg_arena_init(&a, 4096u, 512u * 1024u);
    req = mg_tl_new_obj(&a, "users.getFullUser");
    iu = mg_tl_new_obj(&a, "inputUserSelf");
    if (!req || !iu) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "id", iu);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *users = NULL;
        if (mg_tl_get_vec(res, "users", &users) == MG_OK && users && users->u.vec.count > 0) {
            const mg_tl_value *u = users->u.vec.items[0];
            mg_tl_get_i64(u, "id", &cl->session.self_user_id);
            copy_tl_str(u, "first_name", cl->session.self_first_name, sizeof(cl->session.self_first_name));
            copy_tl_str(u, "last_name", cl->session.self_last_name, sizeof(cl->session.self_last_name));
            extract_username_any(u, cl->session.self_username, sizeof(cl->session.self_username));
            copy_tl_str(u, "phone", cl->session.self_phone, sizeof(cl->session.self_phone));
            save_mt_state(cl);
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

static void process_updates_tree(mg_client *cl, const mg_tl_value *upd, mg_update_events *ev);

static void upsert_dialog_from_message(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                       const mg_message_record *rec, const char *preview_override,
                                       const mg_tl_value *users, const mg_tl_value *chats,
                                       int bump_unread, mg_update_events *ev);

static int utf8_utf16_units_range(const char *s, size_t start, size_t end) {
    int units = 0;
    size_t i = start;
    while (i < end) {
        unsigned char c = (unsigned char)s[i];
        uint32_t cp = 0;
        size_t adv = 1;
        if (c < 0x80u) { cp = c; adv = 1; }
        else if ((c & 0xE0u) == 0xC0u && i + 1 < end) { cp = ((uint32_t)(c & 0x1Fu) << 6) | (s[i+1] & 0x3Fu); adv = 2; }
        else if ((c & 0xF0u) == 0xE0u && i + 2 < end) { cp = ((uint32_t)(c & 0x0Fu) << 12) | ((uint32_t)(s[i+1] & 0x3Fu) << 6) | (s[i+2] & 0x3Fu); adv = 3; }
        else if ((c & 0xF8u) == 0xF0u && i + 3 < end) { cp = ((uint32_t)(c & 0x07u) << 18) | ((uint32_t)(s[i+1] & 0x3Fu) << 12) | ((uint32_t)(s[i+2] & 0x3Fu) << 6) | (s[i+3] & 0x3Fu); adv = 4; }
        units += (cp >= 0x10000u) ? 2 : 1;
        i += adv;
    }
    return units;
}

static mg_tl_value *parse_markdown_for_send(mg_arena *a, const char *raw,
                                            char *clean_out, size_t clean_cap,
                                            char *ent_out, size_t ent_cap) {
    mg_tl_value *ents[32];
    int nents = 0;
    size_t ri = 0, rlen = strlen(raw), co = 0, eo = 0;
    int32_t utf16_pos = 0;
    clean_out[0] = 0;
    if (ent_out && ent_cap) ent_out[0] = 0;

    while (ri < rlen && co + 1 < clean_cap) {
        const char *ctor = NULL;
        char kind = 0;
        size_t dlen = 0;
        const char *end = NULL;
        char url[256] = {0};

        if (ri + 4 < rlen && strncmp(raw + ri, "**", 2) == 0) {
            end = strstr(raw + ri + 2, "**");
            if (end && end > raw + ri + 2) { ctor = "messageEntityBold"; kind = 'b'; dlen = 2; }
        } else if (ri + 4 < rlen && strncmp(raw + ri, "__", 2) == 0) {
            end = strstr(raw + ri + 2, "__");
            if (end && end > raw + ri + 2) { ctor = "messageEntityItalic"; kind = 'i'; dlen = 2; }
        } else if (ri + 4 < rlen && strncmp(raw + ri, "~~", 2) == 0) {
            end = strstr(raw + ri + 2, "~~");
            if (end && end > raw + ri + 2) { ctor = "messageEntityStrike"; kind = 's'; dlen = 2; }
        } else if (raw[ri] == '`' && ri + 2 < rlen) {
            end = strchr(raw + ri + 1, '`');
            if (end && end > raw + ri + 1) { ctor = "messageEntityCode"; kind = 'c'; dlen = 1; }
        } else if (raw[ri] == '[') {
            const char *rb = strstr(raw + ri + 1, "](");
            if (rb && rb > raw + ri + 1) {
                const char *rp = strchr(rb + 2, ')');
                if (rp && rp > rb + 2 && (size_t)(rp - (rb + 2)) < sizeof(url)) {
                    memcpy(url, rb + 2, (size_t)(rp - (rb + 2)));
                    url[rp - (rb + 2)] = 0;
                    ctor = "messageEntityTextUrl";
                    kind = 't';
                    end = rb;
                    dlen = 1;
                }
            }
        }

        if (ctor && end && nents < 32) {
            size_t inner_start = ri + dlen;
            size_t inner_bytes = (size_t)(end - (raw + inner_start));
            int32_t u16_len = utf8_utf16_units_range(raw, inner_start, inner_start + inner_bytes);
            if (co + inner_bytes < clean_cap) {
                mg_tl_value *ent = mg_tl_new_obj(a, ctor);
                if (ent) {
                    mg_tl_set_i32(a, ent, "offset", utf16_pos);
                    mg_tl_set_i32(a, ent, "length", u16_len);
                    if (kind == 't') mg_tl_set_str(a, ent, "url", url);
                    ents[nents++] = ent;
                }
                if (ent_out && ent_cap && eo < ent_cap) {
                    int n = snprintf(ent_out + eo, ent_cap - eo, "%c\t%d\t%d\t%s\n",
                                     kind, (int)utf16_pos, (int)u16_len, url);
                    if (n > 0 && (size_t)n < ent_cap - eo) eo += (size_t)n;
                }
                memcpy(clean_out + co, raw + inner_start, inner_bytes);
                co += inner_bytes;
                utf16_pos += u16_len;
                ri = (kind == 't') ? (size_t)(strchr(end + 2, ')') - raw + 1) : (inner_start + inner_bytes + dlen);
                continue;
            }
        }

        {
            unsigned char c = (unsigned char)raw[ri];
            size_t adv = 1;
            if ((c & 0xE0u) == 0xC0u && ri + 1 < rlen) adv = 2;
            else if ((c & 0xF0u) == 0xE0u && ri + 2 < rlen) adv = 3;
            else if ((c & 0xF8u) == 0xF0u && ri + 3 < rlen) adv = 4;
            if (co + adv >= clean_cap) break;
            memcpy(clean_out + co, raw + ri, adv);
            utf16_pos += utf8_utf16_units_range(raw, ri, ri + adv);
            co += adv;
            ri += adv;
        }
    }
    clean_out[co] = 0;

    if (nents == 0) return NULL;
    {
        mg_tl_value *vec = mg_tl_new_vec(a, (uint32_t)nents);
        int i;
        if (!vec) return NULL;
        for (i = 0; i < nents; ++i) mg_tl_vec_set(vec, (uint32_t)i, ents[i]);
        return vec;
    }
}

mg_status mg_client_send_message(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                 const char *text, int32_t reply_to_msg_id, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *peer, *ents = NULL, *res = NULL;
    mg_mt_rpc_error err;
    uint64_t rand_id = 0;
    mg_status s;
    mg_dialog_record known;
    char clean_text[1024];
    char ent_str[1024];
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !text || !text[0]) return MG_E_ARG;

    /* Broadcast channels are read-only for regular subscribers. */
    if (peer_type == 3 && cl->store && mg_store_get_dialog(cl->store, peer_id, &known) == MG_OK) {
        if (known.is_broadcast) {
            if (out_err && err_cap) snprintf(out_err, err_cap, "Channel is read-only");
            return MG_E_STATE;
        }
    }

    mg_random_u64(&rand_id);
    mg_arena_init(&a, 4096u, 256u * 1024u);
    ents = parse_markdown_for_send(&a, text, clean_text, sizeof(clean_text), ent_str, sizeof(ent_str));
    req = mg_tl_new_obj(&a, "messages.sendMessage");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !peer) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", peer);
    mg_tl_set_str(&a, req, "message", clean_text[0] ? clean_text : text);
    mg_tl_set_i64(&a, req, "random_id", (int64_t)rand_id);
    if (ents) mg_tl_set(req, "entities", ents);
    if (reply_to_msg_id > 0) {
        mg_tl_value *r = mg_tl_new_obj(&a, "inputReplyToMessage");
        if (r) {
            mg_tl_set_i32(&a, r, "reply_to_msg_id", reply_to_msg_id);
            mg_tl_set(req, "reply_to", r);
        }
    }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        uint32_t rid = mg_tl_id(res);
        if (rid == MG_TL_ID_updateShortSentMessage) {
            mg_message_record rec;
            memset(&rec, 0, sizeof(rec));
            rec.peer_id = peer_id;
            mg_tl_get_i32(res, "id", &rec.msg_id);
            mg_tl_get_i32(res, "date", &rec.date);
            snprintf(rec.text, sizeof(rec.text), "%s", clean_text[0] ? clean_text : text);
            snprintf(rec.entities, sizeof(rec.entities), "%s", ent_str);
            rec.outgoing = 1u;
            rec.read_outbox = (peer_id == cl->session.self_user_id) ? 1u : 0u;
            rec.reply_to_msg_id = reply_to_msg_id;
            if (reply_to_msg_id > 0 && cl->store) {
                fill_reply_preview_from_store(cl->store, peer_id, reply_to_msg_id, rec.reply_preview, sizeof(rec.reply_preview));
            }
            if (rec.msg_id > 0 && cl->store) {
                mg_store_upsert_message(cl->store, &rec);
                upsert_dialog_from_message(cl, peer_id, peer_type, &rec, NULL, NULL, NULL, 0, &cl->pending_events);
            }
            process_updates_tree(cl, res, &cl->pending_events);
        } else {
            process_updates_tree(cl, res, &cl->pending_events);
        }
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

static mg_tl_value *build_tl_reaction(mg_arena *a, const char *key) {
    mg_tl_value *reaction = NULL;
    if (!a || !key || !key[0]) return NULL;
    if (strncmp(key, "c:", 2) == 0) {
        int64_t doc_id = strtoll(key + 2, NULL, 10);
        reaction = mg_tl_new_obj(a, "reactionCustomEmoji");
        if (reaction) mg_tl_set_i64(a, reaction, "document_id", doc_id);
        return reaction;
    }
    if (strcmp(key, "\xe2\xad\x90") == 0) {
        return mg_tl_new_obj(a, "reactionPaid");
    }
    reaction = mg_tl_new_obj(a, "reactionEmoji");
    if (reaction) mg_tl_set_str(a, reaction, "emoticon", key);
    return reaction;
}

static size_t parse_reaction_entries(const char *str, char keys[16][64], int32_t counts[16], uint8_t chosen[16]) {
    size_t n = 0;
    const char *p = str;
    if (!str) return 0;
    while (*p && n < 16) {
        const char *eol = strchr(p, '\n');
        size_t len = eol ? (size_t)(eol - p) : strlen(p);
        if (len > 0) {
            char line[128];
            char *t1, *t2, *t3;
            if (len >= sizeof(line)) len = sizeof(line) - 1;
            memcpy(line, p, len);
            line[len] = '\0';
            t1 = strchr(line, '\t');
            t2 = t1 ? strchr(t1 + 1, '\t') : NULL;
            t3 = t2 ? strchr(t2 + 1, '\t') : NULL;
            if (t3) *t3 = '\0';
            if (t1 && t2) {
                *t1 = '\0';
                *t2 = '\0';
                if (line[0]) {
                    snprintf(keys[n], 64, "%s", line);
                    counts[n] = (int32_t)atoi(t1 + 1);
                    chosen[n] = (uint8_t)(atoi(t2 + 1) != 0 ? 1 : 0);
                    n++;
                }
            }
        }
        if (!eol) break;
        p = eol + 1;
    }
    return n;
}

static mg_status send_reaction_vec(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                   int32_t msg_id, const char (*keys)[64], size_t count,
                                   char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *peer, *reaction_vec, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t i;
    mg_arena_init(&a, 2048u, 64u * 1024u);
    req = mg_tl_new_obj(&a, "messages.sendReaction");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    reaction_vec = mg_tl_new_vec(&a, (uint32_t)count);
    if (!req || !peer || !reaction_vec) {
        mg_arena_free(&a);
        return MG_E_NOMEM;
    }
    mg_tl_set_flag(req, "add_to_recent");
    mg_tl_set(req, "peer", peer);
    mg_tl_set_i32(&a, req, "msg_id", msg_id);
    for (i = 0; i < count; ++i) {
        mg_tl_value *r = build_tl_reaction(&a, keys[i]);
        if (!r) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_vec_set(reaction_vec, (uint32_t)i, r);
    }
    mg_tl_set(req, "reaction", reaction_vec);
    memset(&err, 0, sizeof(err));
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) process_updates_tree(cl, res, NULL);
    else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_send_reaction(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                  int32_t msg_id, const char *emoticon, char *out_err, size_t err_cap) {
    mg_message_record rec;
    char norm_emoji[64];
    char keys[16][64];
    int32_t counts[16];
    uint8_t chosen[16];
    char send_keys[16][64];
    size_t n = 0, send_n = 0, i;
    int found_idx = -1, removing = 0;
    mg_status s;
    char errbuf[128] = {0};

    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || peer_id == 0 || msg_id <= 0 || !emoticon || !emoticon[0]) return MG_E_ARG;

    strip_fe0f_utf8(emoticon, norm_emoji, sizeof(norm_emoji));
    if (!norm_emoji[0]) return MG_E_ARG;

    memset(&rec, 0, sizeof(rec));
    if (cl->store && mg_store_get_message(cl->store, peer_id, msg_id, &rec) == MG_OK && rec.reactions[0]) {
        n = parse_reaction_entries(rec.reactions, keys, counts, chosen);
    }
    for (i = 0; i < n; ++i) {
        char norm_existing[64];
        strip_fe0f_utf8(keys[i], norm_existing, sizeof(norm_existing));
        if (strcmp(norm_existing, norm_emoji) == 0) {
            found_idx = (int)i;
            if (chosen[i]) removing = 1;
        }
        if (chosen[i] && (int)i != found_idx) {
            snprintf(send_keys[send_n++], 64, "%s", norm_existing);
        }
    }
    if (!removing && send_n < 16) {
        snprintf(send_keys[send_n++], 64, "%s", norm_emoji);
    }

    s = send_reaction_vec(cl, peer_id, peer_type, access_hash, msg_id,
                          (const char (*)[64])send_keys, send_n, errbuf, sizeof(errbuf));
    if (s != MG_OK && !removing && send_n > 1 && strstr(errbuf, "TOO_MANY") != NULL) {
        /* Non-premium or 1-reaction-limit chat: replace previous reaction with the newly chosen one */
        snprintf(send_keys[0], 64, "%s", norm_emoji);
        send_n = 1;
        errbuf[0] = '\0';
        s = send_reaction_vec(cl, peer_id, peer_type, access_hash, msg_id,
                              (const char (*)[64])send_keys, send_n, errbuf, sizeof(errbuf));
    }
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", errbuf);
    }
    return s;
}

static void extract_reaction_doc_ref(const mg_tl_value *doc, mg_reaction_doc_ref *out) {
    const uint8_t *fref = NULL;
    size_t flen = 0;
    if (!out) return;
    memset(out, 0, sizeof(*out));
    if (!doc) return;
    mg_tl_get_i64(doc, "id", &out->doc_id);
    mg_tl_get_i64(doc, "access_hash", &out->access_hash);
    mg_tl_get_i32(doc, "dc_id", &out->dc_id);
    if (mg_tl_get_bytes(doc, "file_reference", &fref, &flen) == MG_OK && fref && flen > 0) {
        if (flen > sizeof(out->file_ref)) flen = sizeof(out->file_ref);
        memcpy(out->file_ref, fref, flen);
        out->file_ref_len = (uint8_t)flen;
    }
}

mg_status mg_client_get_available_reactions(mg_client *cl, mg_available_reaction_record *out_items,
                                            size_t max_items, size_t *out_count, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *res = NULL;
    const mg_tl_value *list = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    uint32_t i;
    size_t count = 0;
    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || !out_items || max_items == 0) return MG_E_ARG;

    mg_arena_init(&a, 8192u, 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.getAvailableReactions");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i32(&a, req, "hash", 0);

    memset(&err, 0, sizeof(err));
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res && mg_tl_get_vec(res, "reactions", &list) == MG_OK && list) {
        for (i = 0; i < list->u.vec.count && count < max_items; ++i) {
            const mg_tl_value *ar = list->u.vec.items[i];
            const mg_tl_value *doc = NULL;
            char raw[32] = {0};
            mg_available_reaction_record *rec = &out_items[count];
            if (!ar) continue;
            memset(rec, 0, sizeof(*rec));
            copy_tl_str(ar, "reaction", raw, sizeof(raw));
            strip_fe0f_utf8(raw, rec->emoticon, sizeof(rec->emoticon));
            if (!rec->emoticon[0]) continue;
            rec->inactive = mg_tl_has(ar, "inactive") ? 1u : 0u;
            rec->premium = mg_tl_has(ar, "premium") ? 1u : 0u;
            if (mg_tl_get_obj(ar, "appear_animation", &doc) == MG_OK) extract_reaction_doc_ref(doc, &rec->appear_anim);
            doc = NULL;
            if (mg_tl_get_obj(ar, "select_animation", &doc) == MG_OK) extract_reaction_doc_ref(doc, &rec->select_anim);
            doc = NULL;
            if (mg_tl_get_obj(ar, "activate_animation", &doc) == MG_OK) extract_reaction_doc_ref(doc, &rec->activate_anim);
            doc = NULL;
            if (mg_tl_get_obj(ar, "around_animation", &doc) == MG_OK) extract_reaction_doc_ref(doc, &rec->around_anim);
            doc = NULL;
            if (mg_tl_get_obj(ar, "center_icon", &doc) == MG_OK) extract_reaction_doc_ref(doc, &rec->center_icon);
            count++;
        }
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_forward_message(mg_client *cl,
                                    int64_t from_peer_id, uint8_t from_peer_type, int64_t from_access_hash,
                                    int32_t msg_id,
                                    int64_t to_peer_id, uint8_t to_peer_type, int64_t to_access_hash,
                                    char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *from_peer, *to_peer, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    uint64_t rand_u = 0;
    int64_t rand_i64;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || from_peer_id == 0 || to_peer_id == 0 || msg_id <= 0) return MG_E_ARG;

    mg_random_u64(&rand_u);
    rand_i64 = (int64_t)rand_u;

    mg_arena_init(&a, 2048u, 64u * 1024u);
    req = mg_tl_new_obj(&a, "messages.forwardMessages");
    from_peer = build_input_peer(&a, from_peer_id, from_peer_type, from_access_hash);
    to_peer = build_input_peer(&a, to_peer_id, to_peer_type, to_access_hash);
    if (!req || !from_peer || !to_peer) {
        mg_arena_free(&a);
        return MG_E_NOMEM;
    }
    mg_tl_set(req, "from_peer", from_peer);
    mg_tl_set_i32_vec(&a, req, "id", &msg_id, 1u);
    mg_tl_set_i64_vec(&a, req, "random_id", &rand_i64, 1u);
    mg_tl_set(req, "to_peer", to_peer);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) process_updates_tree(cl, res, NULL);
    else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_set_dialog_muted(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                     int64_t access_hash, int muted, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *notify_peer = NULL, *settings = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    mg_dialog_record d;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || peer_id == 0) return MG_E_ARG;

    if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        access_hash = d.access_hash;
    }
    mg_arena_init(&a, 4096u, 128u * 1024u);
    req = mg_tl_new_obj(&a, "account.updateNotifySettings");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    notify_peer = mg_tl_new_obj(&a, "inputNotifyPeer");
    settings = mg_tl_new_obj(&a, "inputPeerNotifySettings");
    if (!req || !peer || !notify_peer || !settings) {
        mg_arena_free(&a);
        return MG_E_NOMEM;
    }
    mg_tl_set(notify_peer, "peer", peer);
    mg_tl_set_i32(&a, settings, "mute_until", muted ? 2147483647 : 0);
    mg_tl_set(req, "peer", notify_peer);
    mg_tl_set(req, "settings", settings);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        d.muted = muted ? 1u : 0u;
        mg_store_upsert_dialog(cl->store, &d);
    }
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_leave_dialog(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                 int64_t access_hash, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    mg_dialog_record d;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || peer_id == 0) return MG_E_ARG;
    if (peer_type == 1) return MG_E_ARG;

    if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        access_hash = d.access_hash;
    }
    mg_arena_init(&a, 4096u, 128u * 1024u);
    if (peer_type == 3) {
        mg_tl_value *ch = mg_tl_new_obj(&a, "inputChannel");
        req = mg_tl_new_obj(&a, "channels.leaveChannel");
        if (req && ch) {
            mg_tl_set_i64(&a, ch, "channel_id", peer_id);
            mg_tl_set_i64(&a, ch, "access_hash", access_hash);
            mg_tl_set(req, "channel", ch);
        }
    } else if (peer_type == 2) {
        mg_tl_value *iu = mg_tl_new_obj(&a, "inputUserSelf");
        req = mg_tl_new_obj(&a, "messages.deleteChatUser");
        if (req && iu) {
            mg_tl_set_i64(&a, req, "chat_id", peer_id);
            mg_tl_set(req, "user_id", iu);
        }
    }
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK) {
        /* Apply server updates first: leaving a channel can emit updateChannel,
           which would otherwise re-create the dialog we just removed. */
        if (res) process_updates_tree(cl, res, NULL);
        if (cl->store) mg_store_delete_dialog(cl->store, peer_id);
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_set_peer_folder(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                    int32_t folder_id, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *fp_vec = NULL, *fp = NULL, *p = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    mg_dialog_record d;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || peer_id == 0) return MG_E_ARG;

    if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        access_hash = d.access_hash;
    }
    mg_arena_init(&a, 4096u, 128u * 1024u);
    req = mg_tl_new_obj(&a, "folders.editPeerFolders");
    fp_vec = mg_tl_new_vec(&a, 1u);
    fp = mg_tl_new_obj(&a, "inputFolderPeer");
    p = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !fp_vec || !fp || !p) { mg_arena_free(&a); return MG_E_NOMEM; }

    mg_tl_set(fp, "peer", p);
    mg_tl_set_i32(&a, fp, "folder_id", folder_id);
    mg_tl_vec_set(fp_vec, 0u, fp);
    mg_tl_set(req, "folder_peers", fp_vec);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK) {
        if (cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
            d.folder_id = folder_id;
            mg_store_upsert_dialog(cl->store, &d);
        }
        if (res) process_updates_tree(cl, res, NULL);
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_resolve_username(mg_client *cl, const char *username,
                                     mg_dialog_record *out_dialog, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    const char *uname = username;
    if (out_err && err_cap) out_err[0] = 0;
    if (out_dialog) memset(out_dialog, 0, sizeof(*out_dialog));
    if (!cl || !cl->authorized || !username || !username[0]) return MG_E_ARG;
    if (uname[0] == '@') uname++;

    mg_arena_init(&a, 8192u, 1024u * 1024u);
    req = mg_tl_new_obj(&a, "contacts.resolveUsername");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_str(&a, req, "username", uname);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *peer = NULL, *users = NULL, *chats = NULL;
        uint8_t pt = 0;
        int64_t pid = 0;
        mg_tl_get_vec(res, "users", &users);
        mg_tl_get_vec(res, "chats", &chats);
        if (mg_tl_get_obj(res, "peer", &peer) == MG_OK && peer) {
            pid = extract_peer_id(peer, &pt);
        }
        if (pid != 0) {
            mg_dialog_record rec;
            memset(&rec, 0, sizeof(rec));
            if (cl->store) mg_store_get_dialog(cl->store, pid, &rec);
            rec.peer_id = pid;
            rec.peer_type = pt;
            if (pt == 1 && users) {
                uint32_t j;
                for (j = 0; j < users->u.vec.count; ++j) {
                    int64_t uid = 0;
                    const mg_tl_value *u = users->u.vec.items[j];
                    if (mg_tl_get_i64(u, "id", &uid) == MG_OK && uid == pid) {
                        dialog_apply_user(u, &rec, pid == cl->session.self_user_id);
                        break;
                    }
                }
            } else if (chats) {
                uint32_t j;
                for (j = 0; j < chats->u.vec.count; ++j) {
                    int64_t cid = 0;
                    const mg_tl_value *ch = chats->u.vec.items[j];
                    if (mg_tl_get_i64(ch, "id", &cid) == MG_OK && cid == pid) {
                        dialog_apply_chat(ch, &rec);
                        break;
                    }
                }
            }
            if (!rec.title[0]) snprintf(rec.title, sizeof(rec.title), "@%s", uname);
            if (cl->store) mg_store_upsert_dialog(cl->store, &rec);
            if (out_dialog) *out_dialog = rec;
        } else {
            s = MG_E_NOTFOUND;
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_join_invite(mg_client *cl, const char *invite_hash,
                                mg_dialog_record *out_dialog, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (out_dialog) memset(out_dialog, 0, sizeof(*out_dialog));
    if (!cl || !cl->authorized || !invite_hash || !invite_hash[0]) return MG_E_ARG;

    mg_arena_init(&a, 8192u, 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.checkChatInvite");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_str(&a, req, "hash", invite_hash);
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res && res->u.obj.ctor) {
        const char *cname = res->u.obj.ctor->name;
        const mg_tl_value *ch = NULL;
        if (strcmp(cname, "chatInviteAlready") == 0 && mg_tl_get_obj(res, "chat", &ch) == MG_OK && ch) {
            mg_dialog_record rec;
            int64_t cid = 0;
            memset(&rec, 0, sizeof(rec));
            mg_tl_get_i64(ch, "id", &cid);
            rec.peer_id = cid;
            rec.peer_type = (mg_tl_has(ch, "broadcast") || mg_tl_has(ch, "megagroup") ||
                             (ch->u.obj.ctor && strcmp(ch->u.obj.ctor->name, "channel") == 0)) ? 3u : 2u;
            dialog_apply_chat(ch, &rec);
            if (cl->store && rec.peer_id != 0) mg_store_upsert_dialog(cl->store, &rec);
            if (out_dialog) *out_dialog = rec;
            mg_arena_free(&a);
            return MG_OK;
        }
    }

    mg_arena_reset(&a);
    req = mg_tl_new_obj(&a, "messages.importChatInvite");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_str(&a, req, "hash", invite_hash);
    res = NULL;
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *chats = NULL;
        if (mg_tl_get_vec(res, "chats", &chats) == MG_OK && chats && chats->u.vec.count > 0) {
            const mg_tl_value *ch = chats->u.vec.items[0];
            mg_dialog_record rec;
            int64_t cid = 0;
            memset(&rec, 0, sizeof(rec));
            mg_tl_get_i64(ch, "id", &cid);
            rec.peer_id = cid;
            rec.peer_type = (mg_tl_has(ch, "broadcast") || mg_tl_has(ch, "megagroup") ||
                             (ch->u.obj.ctor && strcmp(ch->u.obj.ctor->name, "channel") == 0)) ? 3u : 2u;
            dialog_apply_chat(ch, &rec);
            if (cl->store && rec.peer_id != 0) mg_store_upsert_dialog(cl->store, &rec);
            if (out_dialog) *out_dialog = rec;
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

static void upsert_dialog_from_message(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                       const mg_message_record *rec, const char *preview_override,
                                       const mg_tl_value *users, const mg_tl_value *chats,
                                       int bump_unread, mg_update_events *ev) {
    mg_dialog_record d;
    uint32_t j;
    int has_cached = 0;
    if (!cl || !cl->store || !rec || peer_id == 0) return;
    has_cached = (mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK);
    if (!has_cached) {
        memset(&d, 0, sizeof(d));
        d.peer_id = peer_id;
        d.peer_type = peer_type;
    }
    if (peer_id == cl->session.self_user_id) {
        snprintf(d.title, sizeof(d.title), "Saved Messages");
    } else if (peer_type == 1 && users) {
        for (j = 0; j < users->u.vec.count; ++j) {
            int64_t uid = 0;
            const mg_tl_value *u = users->u.vec.items[j];
            if (mg_tl_get_i64(u, "id", &uid) == MG_OK && uid == peer_id) {
                dialog_apply_user(u, &d, 0);
                break;
            }
        }
    } else if (chats) {
        for (j = 0; j < chats->u.vec.count; ++j) {
            int64_t cid = 0;
            const mg_tl_value *ch = chats->u.vec.items[j];
            if (mg_tl_get_i64(ch, "id", &cid) == MG_OK && cid == peer_id) {
                dialog_apply_chat(ch, &d);
                break;
            }
        }
    }
    if (d.title[0] == '\0') snprintf(d.title, sizeof(d.title), "Peer %lld", (long long)peer_id);

    if (rec->date >= d.date) {
        d.date = rec->date;
        d.top_msg_id = rec->msg_id;
        if (preview_override && preview_override[0]) {
            snprintf(d.preview, sizeof(d.preview), "%s", preview_override);
        } else if (rec->media_type == 1 && rec->text[0] == '\0') {
            snprintf(d.preview, sizeof(d.preview), "[Photo]");
        } else if (rec->media_type >= 2 && rec->text[0] == '\0') {
            const char *label = "[File]";
            switch (rec->media_type) {
                case 2: label = "[Video]"; break;
                case 3: label = "[File]"; break;
                case 4: label = "[Sticker]"; break;
                case 5: label = "[GIF]"; break;
                case 6: label = "[Voice message]"; break;
                case 7: label = "[Audio]"; break;
                case 8: label = "[Video message]"; break;
                default: break;
            }
            snprintf(d.preview, sizeof(d.preview), "%s", label);
        } else {
            snprintf(d.preview, sizeof(d.preview), "%s", rec->text);
        }
        d.last_outgoing = rec->outgoing ? 1u : 0u;
        d.last_sender[0] = 0;
        if (!rec->outgoing && rec->sender_name[0]) {
            snprintf(d.last_sender, sizeof(d.last_sender), "%s", rec->sender_name);
        }
    }
    if (bump_unread && !rec->outgoing) d.unread_count += 1;
    mg_store_upsert_dialog(cl->store, &d);
    events_add_peer(ev, peer_id);
}

static void process_single_update(mg_client *cl, const mg_tl_value *u,
                                  const mg_tl_value *users, const mg_tl_value *chats,
                                  mg_update_events *ev) {
    uint32_t id;
    int32_t pts = 0;
    if (!cl || !u) return;
    id = mg_tl_id(u);

    if (mg_tl_get_i32(u, "pts", &pts) == MG_OK && pts > cl->pts) {
        cl->pts = pts;
    }

    if (id == MG_TL_ID_updateNewMessage || id == MG_TL_ID_updateNewChannelMessage ||
        id == MG_TL_ID_updateEditMessage || id == MG_TL_ID_updateEditChannelMessage) {
        const mg_tl_value *msg = NULL, *mp = NULL;
        int is_edit = (id == MG_TL_ID_updateEditMessage || id == MG_TL_ID_updateEditChannelMessage);
        if (mg_tl_get_obj(u, "message", &msg) == MG_OK && msg) {
            uint8_t pt = 1;
            int64_t pid = 0;
            mg_message_record rec;
            if (mg_tl_get_obj(msg, "peer_id", &mp) == MG_OK && mp) {
                pid = extract_peer_id(mp, &pt);
            }
            if (pid != 0) {
                store_tl_message_record(cl, pid, msg, users, chats, &rec);
                upsert_dialog_from_message(cl, pid, pt, &rec, NULL, users, chats, !is_edit, ev);
                if (!is_edit && !rec.outgoing && ev && ev->typing_kind == 0) {
                    ev->typing_peer_id = pid;
                    ev->typing_kind = 6u;
                }
            }
        }
    } else if (id == MG_TL_ID_updateDeleteMessages || id == MG_TL_ID_updateDeleteChannelMessages) {
        const mg_tl_value *msgs = NULL;
        int64_t ch_id = 0;
        uint32_t i;
        mg_tl_get_i64(u, "channel_id", &ch_id);
        if (mg_tl_get_vec(u, "messages", &msgs) == MG_OK && msgs && cl->store) {
            for (i = 0; i < msgs->u.vec.count; ++i) {
                int32_t mid = msgs->u.vec.items[i]->u.i32;
                if (ch_id != 0) mg_store_delete_message(cl->store, ch_id, mid);
                else mg_store_delete_msg_any_peer(cl->store, mid);
            }
            if (ch_id != 0) events_add_peer(ev, ch_id);
            else if (ev) ev->dialogs_dirty = 1;
        }
    } else if (id == MG_TL_ID_updateReadMessagesContents || id == MG_TL_ID_updateChannelReadMessagesContents) {
        const mg_tl_value *msgs = NULL;
        int64_t ch_id = 0;
        uint32_t i;
        mg_tl_get_i64(u, "channel_id", &ch_id);
        if (mg_tl_get_vec(u, "messages", &msgs) == MG_OK && msgs && cl->store) {
            for (i = 0; i < msgs->u.vec.count; ++i) {
                int32_t mid = msgs->u.vec.items[i]->u.i32;
                mg_store_mark_media_read(cl->store, ch_id, mid);
            }
            if (ch_id != 0) events_add_peer(ev, ch_id);
            else if (ev) ev->dialogs_dirty = 1;
        }
    } else if (id == MG_TL_ID_updateReadHistoryOutbox || id == MG_TL_ID_updateReadChannelOutbox) {
        int32_t max_id = 0;
        int64_t pid = 0;
        const mg_tl_value *peer = NULL;
        mg_tl_get_i32(u, "max_id", &max_id);
        if (mg_tl_get_obj(u, "peer", &peer) == MG_OK && peer) pid = extract_peer_id(peer, NULL);
        else mg_tl_get_i64(u, "channel_id", &pid);
        if (pid != 0 && max_id > 0 && cl->store) {
            mg_dialog_record kd;
            if (mg_store_get_dialog(cl->store, pid, &kd) == MG_OK && max_id > kd.read_outbox_max_id) {
                kd.read_outbox_max_id = max_id;
                mg_store_upsert_dialog(cl->store, &kd);
            }
            mg_store_mark_read_outbox(cl->store, pid, max_id);
            events_add_peer(ev, pid);
        }
    } else if (id == MG_TL_ID_updateReadHistoryInbox || id == MG_TL_ID_updateReadChannelInbox) {
        int32_t unread = 0;
        int64_t pid = 0;
        const mg_tl_value *peer = NULL;
        mg_tl_get_i32(u, "still_unread_count", &unread);
        if (mg_tl_get_obj(u, "peer", &peer) == MG_OK && peer) pid = extract_peer_id(peer, NULL);
        else mg_tl_get_i64(u, "channel_id", &pid);
        if (pid != 0 && cl->store) {
            mg_store_mark_read_inbox(cl->store, pid, unread);
            events_add_peer(ev, pid);
        }
    } else if (id == MG_TL_ID_updateUserStatus) {
        int64_t uid = 0;
        if (mg_tl_get_i64(u, "user_id", &uid) == MG_OK && uid != 0 && cl->store) {
            mg_dialog_record d;
            if (mg_store_get_dialog(cl->store, uid, &d) == MG_OK) {
                extract_user_status(u, d.status_text, sizeof(d.status_text), &d.online);
                mg_store_upsert_dialog(cl->store, &d);
                events_add_peer(ev, uid);
            }
        }
    } else if (id == MG_TL_ID_updateUserTyping || id == MG_TL_ID_updateChatUserTyping || id == MG_TL_ID_updateChannelUserTyping) {
        int64_t pid = 0;
        const mg_tl_value *act = NULL;
        if (id == MG_TL_ID_updateUserTyping) mg_tl_get_i64(u, "user_id", &pid);
        else if (id == MG_TL_ID_updateChatUserTyping) mg_tl_get_i64(u, "chat_id", &pid);
        else mg_tl_get_i64(u, "channel_id", &pid);
        if (pid != 0 && ev && mg_tl_get_obj(u, "action", &act) == MG_OK && act && act->u.obj.ctor) {
            const char *an = act->u.obj.ctor->name;
            uint8_t tk = 1u;
            if (strcmp(an, "sendMessageCancelAction") == 0) tk = 6u;
            else if (strcmp(an, "sendMessageRecordAudioAction") == 0 || strcmp(an, "sendMessageUploadAudioAction") == 0) tk = 2u;
            else if (strcmp(an, "sendMessageRecordRoundAction") == 0 || strcmp(an, "sendMessageUploadRoundAction") == 0) tk = 3u;
            else if (strcmp(an, "sendMessageUploadPhotoAction") == 0) tk = 4u;
            else if (strcmp(an, "sendMessageUploadVideoAction") == 0 || strcmp(an, "sendMessageRecordVideoAction") == 0) tk = 5u;
            ev->typing_peer_id = pid;
            ev->typing_kind = tk;
        }
    } else if (id == MG_TL_ID_updateFolderPeers) {
        const mg_tl_value *fps = NULL;
        uint32_t i;
        if (mg_tl_get_vec(u, "folder_peers", &fps) == MG_OK && fps && cl->store) {
            for (i = 0; i < fps->u.vec.count; ++i) {
                const mg_tl_value *fp = fps->u.vec.items[i];
                const mg_tl_value *peer = NULL;
                int32_t f_id = 0;
                int64_t pid = 0;
                if (!fp) continue;
                mg_tl_get_i32(fp, "folder_id", &f_id);
                if (mg_tl_get_obj(fp, "peer", &peer) == MG_OK && peer) {
                    pid = extract_peer_id(peer, NULL);
                }
                if (pid != 0) {
                    mg_dialog_record kd;
                    if (mg_store_get_dialog(cl->store, pid, &kd) == MG_OK) {
                        kd.folder_id = f_id;
                        mg_store_upsert_dialog(cl->store, &kd);
                    }
                    events_add_peer(ev, pid);
                }
            }
            if (ev) ev->dialogs_dirty = 1;
        }
    } else if (id == MG_TL_ID_updateMessageReactions) {
        int64_t pid = 0;
        int32_t mid = 0;
        const mg_tl_value *peer = NULL, *rx_obj = NULL;
        char rxbuf[1024] = {0};
        if (mg_tl_get_obj(u, "peer", &peer) == MG_OK && peer) pid = extract_peer_id(peer, NULL);
        mg_tl_get_i32(u, "msg_id", &mid);
        if (mg_tl_get_obj(u, "reactions", &rx_obj) == MG_OK && rx_obj) {
            extract_reactions_from_tl(rx_obj, rxbuf, sizeof(rxbuf));
        }
        if (mid > 0 && cl->store) {
            mg_store_update_reactions(cl->store, pid, mid, rxbuf);
            if (pid != 0) events_add_peer(ev, pid);
        }
    } else if (id == MG_TL_ID_updatePinnedMessages || id == MG_TL_ID_updatePinnedChannelMessages) {
        int64_t pid = 0;
        const mg_tl_value *peer = NULL;
        if (mg_tl_get_obj(u, "peer", &peer) == MG_OK && peer) pid = extract_peer_id(peer, NULL);
        else mg_tl_get_i64(u, "channel_id", &pid);
        if (pid != 0) events_add_peer(ev, pid);
    } else if (id == MG_TL_ID_updateMessagePoll || id == MG_TL_ID_updateMessagePollVote) {
        int64_t pid = 0;
        const mg_tl_value *peer = NULL;
        if (mg_tl_get_obj(u, "peer", &peer) == MG_OK && peer) pid = extract_peer_id(peer, NULL);
        if (pid != 0) events_add_peer(ev, pid);
        else if (ev) ev->dialogs_dirty = 1;
    } else if (id == MG_TL_ID_updateChannel || id == MG_TL_ID_updateChannelTooLong) {
        int64_t cid = 0;
        if (mg_tl_get_i64(u, "channel_id", &cid) == MG_OK && cid != 0) {
            if (chats) {
                update_dialog_from_entities(cl, cid, 3u, NULL, chats);
                events_add_peer(ev, cid);
            } else {
                cl->need_diff = 1;
            }
        }
    }
}

static void process_updates_tree(mg_client *cl, const mg_tl_value *upd, mg_update_events *ev) {
    uint32_t id;
    if (!cl || !upd) return;
    id = mg_tl_id(upd);

    if (id == MG_TL_ID_updatesTooLong) {
        cl->need_diff = 1;
        return;
    }

    if (id == MG_TL_ID_updateShortMessage) {
        mg_message_record rec;
        const mg_tl_value *reply_to = NULL;
        int64_t uid = 0;
        int32_t pts = 0;
        memset(&rec, 0, sizeof(rec));
        mg_tl_get_i64(upd, "user_id", &uid);
        mg_tl_get_i32(upd, "id", &rec.msg_id);
        mg_tl_get_i32(upd, "date", &rec.date);
        mg_tl_get_i32(upd, "pts", &pts);
        if (pts > cl->pts) cl->pts = pts;
        copy_tl_str(upd, "message", rec.text, sizeof(rec.text));
        extract_entities_from_message(upd, rec.entities, sizeof(rec.entities));
        rec.peer_id = uid;
        rec.outgoing = mg_tl_has(upd, "out") ? 1u : 0u;
        rec.read_outbox = 0u;
        if (uid == cl->session.self_user_id && uid != 0) {
            rec.outgoing = 1u;
            rec.read_outbox = 1u;
        }
        if (mg_tl_get_obj(upd, "reply_to", &reply_to) == MG_OK && reply_to) {
            mg_tl_get_i32(reply_to, "reply_to_msg_id", &rec.reply_to_msg_id);
            copy_tl_str(reply_to, "quote_text", rec.reply_preview, sizeof(rec.reply_preview));
            if (!rec.reply_preview[0] && rec.reply_to_msg_id > 0 && cl->store) {
                fill_reply_preview_from_store(cl->store, rec.peer_id, rec.reply_to_msg_id, rec.reply_preview, sizeof(rec.reply_preview));
            }
        }
        if (rec.peer_id != 0 && rec.msg_id > 0 && cl->store) {
            mg_dialog_record existing;
            mg_store_upsert_message(cl->store, &rec);
            upsert_dialog_from_message(cl, rec.peer_id, 1u, &rec, NULL, NULL, NULL, 1, ev);
            if (mg_store_get_dialog(cl->store, rec.peer_id, &existing) != MG_OK ||
                strncmp(existing.title, "Peer ", 5) == 0 || existing.access_hash == 0) {
                cl->need_diff = 1;
            }
        }
        save_upd_state(cl);
        return;
    }

    if (id == MG_TL_ID_updateShortChatMessage) {
        mg_message_record rec;
        const mg_tl_value *reply_to = NULL;
        int64_t cid = 0, fid = 0;
        int32_t pts = 0;
        memset(&rec, 0, sizeof(rec));
        mg_tl_get_i64(upd, "chat_id", &cid);
        mg_tl_get_i64(upd, "from_id", &fid);
        mg_tl_get_i32(upd, "id", &rec.msg_id);
        mg_tl_get_i32(upd, "date", &rec.date);
        mg_tl_get_i32(upd, "pts", &pts);
        if (pts > cl->pts) cl->pts = pts;
        copy_tl_str(upd, "message", rec.text, sizeof(rec.text));
        extract_entities_from_message(upd, rec.entities, sizeof(rec.entities));
        rec.peer_id = cid;
        rec.from_id = fid;
        rec.outgoing = mg_tl_has(upd, "out") ? 1u : 0u;
        if (mg_tl_get_obj(upd, "reply_to", &reply_to) == MG_OK && reply_to) {
            mg_tl_get_i32(reply_to, "reply_to_msg_id", &rec.reply_to_msg_id);
            copy_tl_str(reply_to, "quote_text", rec.reply_preview, sizeof(rec.reply_preview));
            if (!rec.reply_preview[0] && rec.reply_to_msg_id > 0 && cl->store) {
                fill_reply_preview_from_store(cl->store, rec.peer_id, rec.reply_to_msg_id, rec.reply_preview, sizeof(rec.reply_preview));
            }
        }
        if (rec.peer_id != 0 && rec.msg_id > 0 && cl->store) {
            mg_store_upsert_message(cl->store, &rec);
            upsert_dialog_from_message(cl, rec.peer_id, 2u, &rec, NULL, NULL, NULL, 1, ev);
        }
        save_upd_state(cl);
        return;
    }

    if (id == MG_TL_ID_updateShort) {
        const mg_tl_value *inner = NULL;
        if (mg_tl_get_obj(upd, "update", &inner) == MG_OK && inner) {
            process_single_update(cl, inner, NULL, NULL, ev);
            save_upd_state(cl);
        }
        return;
    }

    if (id == MG_TL_ID_updates || id == MG_TL_ID_updatesCombined) {
        const mg_tl_value *list = NULL, *users = NULL, *chats = NULL;
        int32_t seq = 0, date = 0;
        uint32_t i;
        mg_tl_get_vec(upd, "updates", &list);
        mg_tl_get_vec(upd, "users", &users);
        mg_tl_get_vec(upd, "chats", &chats);
        if (mg_tl_get_i32(upd, "seq", &seq) == MG_OK && seq > cl->seq) cl->seq = seq;
        if (mg_tl_get_i32(upd, "date", &date) == MG_OK && date > cl->upd_date) cl->upd_date = date;
        if (list && cl->store) {
            mg_store_begin(cl->store);
            cache_user_peer_photos(cl, users);
            for (i = 0; i < list->u.vec.count; ++i) {
                process_single_update(cl, list->u.vec.items[i], users, chats, ev);
            }
            mg_store_commit(cl->store);
            save_upd_state(cl);
        }
        return;
    }

    if (id == MG_TL_ID_updateShortSentMessage) {
        int32_t pts = 0;
        if (mg_tl_get_i32(upd, "pts", &pts) == MG_OK && pts > cl->pts) {
            cl->pts = pts;
            save_upd_state(cl);
        }
    }
}

static void merge_pending_events(mg_client *cl, mg_update_events *out_ev) {
    size_t i;
    if (!cl || !out_ev) return;
    if (cl->pending_events.dialogs_dirty) out_ev->dialogs_dirty = 1;
    for (i = 0; i < cl->pending_events.changed_peer_count; ++i) {
        events_add_peer(out_ev, cl->pending_events.changed_peers[i]);
    }
    if (cl->pending_events.typing_peer_id != 0 && cl->pending_events.typing_kind != 0 && out_ev->typing_kind == 0) {
        out_ev->typing_peer_id = cl->pending_events.typing_peer_id;
        out_ev->typing_kind = cl->pending_events.typing_kind;
    }
    memset(&cl->pending_events, 0, sizeof(cl->pending_events));
}

static void on_mt_updates_cb(void *ctx, const mg_tl_value *updates) {
    mg_client *cl = (mg_client *)ctx;
    if (!cl || !updates) return;
    process_updates_tree(cl, updates, cl->active_events ? cl->active_events : &cl->pending_events);
}

mg_status mg_client_sync_updates(mg_client *cl, mg_update_events *out_ev) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_ev) memset(out_ev, 0, sizeof(*out_ev));
    if (!cl || !cl->authorized) return MG_E_STATE;
    if (!gate_allow_mtproto(NULL, NULL, 0)) return MG_E_STATE;

    mg_arena_init(&a, 8192u, 2u * 1024u * 1024u);
    cl->active_events = out_ev;

    if (cl->pts <= 0) {
        req = mg_tl_new_obj(&a, "updates.getState");
        if (!req) { cl->active_events = NULL; mg_arena_free(&a); return MG_E_NOMEM; }
        s = rpc_with_migrate(cl, &a, req, &res, &err);
        if (s == MG_OK && res) {
            mg_tl_get_i32(res, "pts", &cl->pts);
            mg_tl_get_i32(res, "qts", &cl->qts);
            mg_tl_get_i32(res, "date", &cl->upd_date);
            mg_tl_get_i32(res, "seq", &cl->seq);
            save_upd_state(cl);
        }
        cl->need_diff = 0;
    } else {
        req = mg_tl_new_obj(&a, "updates.getDifference");
        if (!req) { cl->active_events = NULL; mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_set_i32(&a, req, "pts", cl->pts);
        mg_tl_set_i32(&a, req, "date", cl->upd_date > 0 ? cl->upd_date : (int32_t)time(NULL));
        mg_tl_set_i32(&a, req, "qts", cl->qts);
        s = rpc_with_migrate(cl, &a, req, &res, &err);
        if (s == MG_OK && res) {
            uint32_t rid = mg_tl_id(res);
            if (rid == MG_TL_ID_updates_difference || rid == MG_TL_ID_updates_differenceSlice) {
                const mg_tl_value *msgs = NULL, *other = NULL, *users = NULL, *chats = NULL, *st = NULL;
                uint32_t i;
                mg_tl_get_vec(res, "new_messages", &msgs);
                mg_tl_get_vec(res, "other_updates", &other);
                mg_tl_get_vec(res, "users", &users);
                mg_tl_get_vec(res, "chats", &chats);

                if (cl->store) {
                    mg_store_begin(cl->store);
                    cache_user_peer_photos(cl, users);
                }
                if (msgs) {
                    for (i = 0; i < msgs->u.vec.count; ++i) {
                        const mg_tl_value *m = msgs->u.vec.items[i];
                        const mg_tl_value *mp = NULL;
                        uint8_t pt = 1;
                        int64_t pid = 0;
                        mg_message_record rec;
                        if (mg_tl_get_obj(m, "peer_id", &mp) == MG_OK && mp) {
                            pid = extract_peer_id(mp, &pt);
                        }
                        if (pid != 0) {
                            store_tl_message_record(cl, pid, m, users, chats, &rec);
                            upsert_dialog_from_message(cl, pid, pt, &rec, NULL, users, chats, 1, out_ev);
                        }
                    }
                }
                if (other) {
                    for (i = 0; i < other->u.vec.count; ++i) {
                        process_single_update(cl, other->u.vec.items[i], users, chats, out_ev);
                    }
                }
                if (cl->store) mg_store_commit(cl->store);

                if (mg_tl_get_obj(res, "state", &st) == MG_OK && st) {
                    mg_tl_get_i32(st, "pts", &cl->pts);
                    mg_tl_get_i32(st, "qts", &cl->qts);
                    mg_tl_get_i32(st, "date", &cl->upd_date);
                    mg_tl_get_i32(st, "seq", &cl->seq);
                } else if (mg_tl_get_obj(res, "intermediate_state", &st) == MG_OK && st) {
                    mg_tl_get_i32(st, "pts", &cl->pts);
                    mg_tl_get_i32(st, "qts", &cl->qts);
                    mg_tl_get_i32(st, "date", &cl->upd_date);
                    mg_tl_get_i32(st, "seq", &cl->seq);
                }
                save_upd_state(cl);
            } else if (rid == MG_TL_ID_updates_differenceTooLong) {
                mg_tl_get_i32(res, "pts", &cl->pts);
                save_upd_state(cl);
                if (out_ev) out_ev->dialogs_dirty = 1;
            }
            cl->need_diff = 0;
        }
    }

    cl->active_events = NULL;
    merge_pending_events(cl, out_ev);
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_dialog_filters(mg_client *cl, char *out_json, size_t cap, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (out_json && cap) out_json[0] = 0;
    if (!cl || !cl->authorized || !out_json || cap < 8) return MG_E_ARG;

    mg_arena_init(&a, 8192u, 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.getDialogFilters");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *filters = NULL;
        uint32_t i;
        size_t off = 0;
        off += snprintf(out_json + off, cap > off ? cap - off : 0, "[");
        if (mg_tl_get_vec(res, "filters", &filters) == MG_OK && filters) {
            int first = 1;
            for (i = 0; i < filters->u.vec.count; ++i) {
                const mg_tl_value *f = filters->u.vec.items[i];
                int32_t fid = 0;
                char title_str[128] = {0};
                char emo_str[16] = {0};
                const mg_tl_value *t_obj = NULL;
                const mg_tl_value *inc_peers = NULL, *exc_peers = NULL, *pin_peers = NULL;
                uint32_t pi;
                uint8_t flags_contacts = 0, flags_non_contacts = 0, flags_groups = 0, flags_broadcasts = 0, flags_bots = 0;
                uint8_t flags_exclude_muted = 0, flags_exclude_read = 0, flags_exclude_archived = 0;

                if (!f || !f->u.obj.ctor) continue;
                if (strcmp(f->u.obj.ctor->name, "dialogFilterDefault") == 0) continue;
                mg_tl_get_i32(f, "id", &fid);
                if (mg_tl_get_obj(f, "title", &t_obj) == MG_OK && t_obj) {
                    copy_tl_str(t_obj, "text", title_str, sizeof(title_str));
                }
                copy_tl_str(f, "emoticon", emo_str, sizeof(emo_str));
                {
                    size_t k;
                    for (k = 0; title_str[k]; ++k) {
                        if (title_str[k] == '"' || title_str[k] == '\\' || (unsigned char)title_str[k] < 0x20) title_str[k] = ' ';
                    }
                    for (k = 0; emo_str[k]; ++k) {
                        if (emo_str[k] == '"' || emo_str[k] == '\\' || (unsigned char)emo_str[k] < 0x20) emo_str[k] = ' ';
                    }
                }
                flags_contacts = mg_tl_has(f, "contacts") ? 1 : 0;
                flags_non_contacts = mg_tl_has(f, "non_contacts") ? 1 : 0;
                flags_groups = mg_tl_has(f, "groups") ? 1 : 0;
                flags_broadcasts = mg_tl_has(f, "broadcasts") ? 1 : 0;
                flags_bots = mg_tl_has(f, "bots") ? 1 : 0;
                flags_exclude_muted = mg_tl_has(f, "exclude_muted") ? 1 : 0;
                flags_exclude_read = mg_tl_has(f, "exclude_read") ? 1 : 0;
                flags_exclude_archived = mg_tl_has(f, "exclude_archived") ? 1 : 0;

                if (!first && off < cap) off += snprintf(out_json + off, cap - off, ",");
                first = 0;
                off += snprintf(out_json + off, cap > off ? cap - off : 0,
                                "{\"id\":%d,\"title\":\"%s\",\"emoticon\":\"%s\",\"contacts\":%d,\"non_contacts\":%d,\"groups\":%d,\"broadcasts\":%d,\"bots\":%d,\"exclude_muted\":%d,\"exclude_read\":%d,\"exclude_archived\":%d,\"include\":[",
                                (int)fid, title_str, emo_str,
                                (int)flags_contacts, (int)flags_non_contacts, (int)flags_groups, (int)flags_broadcasts, (int)flags_bots,
                                (int)flags_exclude_muted, (int)flags_exclude_read, (int)flags_exclude_archived);

                if (mg_tl_get_vec(f, "include_peers", &inc_peers) == MG_OK && inc_peers) {
                    int pfirst = 1;
                    for (pi = 0; pi < inc_peers->u.vec.count; ++pi) {
                        int64_t pid = extract_peer_id(inc_peers->u.vec.items[pi], NULL);
                        if (pid != 0) {
                            if (!pfirst && off < cap) off += snprintf(out_json + off, cap - off, ",");
                            pfirst = 0;
                            off += snprintf(out_json + off, cap > off ? cap - off : 0, "%lld", (long long)pid);
                        }
                    }
                }
                if (mg_tl_get_vec(f, "pinned_peers", &pin_peers) == MG_OK && pin_peers) {
                    for (pi = 0; pi < pin_peers->u.vec.count; ++pi) {
                        int64_t pid = extract_peer_id(pin_peers->u.vec.items[pi], NULL);
                        if (pid != 0) {
                            off += snprintf(out_json + off, cap > off ? cap - off : 0, ",%lld", (long long)pid);
                        }
                    }
                }
                off += snprintf(out_json + off, cap > off ? cap - off : 0, "],\"exclude\":[");
                if (mg_tl_get_vec(f, "exclude_peers", &exc_peers) == MG_OK && exc_peers) {
                    int pfirst = 1;
                    for (pi = 0; pi < exc_peers->u.vec.count; ++pi) {
                        int64_t pid = extract_peer_id(exc_peers->u.vec.items[pi], NULL);
                        if (pid != 0) {
                            if (!pfirst && off < cap) off += snprintf(out_json + off, cap - off, ",");
                            pfirst = 0;
                            off += snprintf(out_json + off, cap > off ? cap - off : 0, "%lld", (long long)pid);
                        }
                    }
                }
                off += snprintf(out_json + off, cap > off ? cap - off : 0, "]}");
            }
        }
        off += snprintf(out_json + off, cap > off ? cap - off : 0, "]");
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_poll_updates(mg_client *cl, int timeout_ms, mg_update_events *out_ev) {
    mg_arena a;
    mg_status s;
    int64_t now;
    if (out_ev) memset(out_ev, 0, sizeof(*out_ev));
    if (!cl || !cl->authorized) return MG_E_STATE;
    if (!gate_allow_mtproto(NULL, NULL, 0)) return MG_E_STATE;

    pthread_mutex_lock(&cl->rpc_mu);
    now = (int64_t)time(NULL);
    if (now < cl->flood_until_ts) {
        pthread_mutex_unlock(&cl->rpc_mu);
        return MG_OK;
    }
    if (!mg_mt_client_is_connected(cl->mt)) {
        s = mg_mt_client_connect(cl->mt);
        if (s != MG_OK) { pthread_mutex_unlock(&cl->rpc_mu); return s; }
        cl->last_ping_ts = now;
        s = mg_client_sync_updates(cl, out_ev);
        pthread_mutex_unlock(&cl->rpc_mu);
        return s;
    }

    mg_arena_init(&a, 4096u, 1024u * 1024u);
    cl->active_events = out_ev;
    merge_pending_events(cl, out_ev);
    s = mg_mt_client_poll(cl->mt, &a, timeout_ms);
    cl->active_events = NULL;
    mg_arena_free(&a);

    if (s == MG_E_NET) {
        if (mg_mt_client_connect(cl->mt) == MG_OK) {
            cl->last_ping_ts = now;
            s = mg_client_sync_updates(cl, out_ev);
            merge_pending_events(cl, out_ev);
            pthread_mutex_unlock(&cl->rpc_mu);
            return s;
        }
        pthread_mutex_unlock(&cl->rpc_mu);
        return s;
    }
    if (cl->need_diff) {
        s = mg_client_sync_updates(cl, out_ev);
        merge_pending_events(cl, out_ev);
        pthread_mutex_unlock(&cl->rpc_mu);
        return s;
    }
    if (now - cl->last_ping_ts >= 25) {
        cl->last_ping_ts = now;
        mg_mt_client_ping(cl->mt);
    }
    pthread_mutex_unlock(&cl->rpc_mu);
    return s;
}

mg_status mg_client_mark_read(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash, int32_t max_id) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (!cl || !cl->authorized || peer_id == 0) return MG_E_ARG;
    if (cl->store) mg_store_mark_read_inbox(cl->store, peer_id, 0);

    mg_arena_init(&a, 2048u, 128u * 1024u);
    if (peer_type == 3) {
        mg_tl_value *ch = mg_tl_new_obj(&a, "inputChannel");
        req = mg_tl_new_obj(&a, "channels.readHistory");
        if (req && ch) {
            mg_tl_set_i64(&a, ch, "channel_id", peer_id);
            mg_tl_set_i64(&a, ch, "access_hash", access_hash);
            mg_tl_set(req, "channel", ch);
            mg_tl_set_i32(&a, req, "max_id", max_id > 0 ? max_id : 0);
        }
    } else {
        mg_tl_value *peer = build_input_peer(&a, peer_id, peer_type, access_hash);
        req = mg_tl_new_obj(&a, "messages.readHistory");
        if (req && peer) {
            mg_tl_set(req, "peer", peer);
            mg_tl_set_i32(&a, req, "max_id", max_id > 0 ? max_id : 0);
        }
    }
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_contacts(mg_client *cl, mg_dialog_record *out_contacts, size_t max_items,
                                 size_t *out_count, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !out_contacts || max_items == 0) return MG_E_ARG;

    mg_arena_init(&a, 16384u, 2u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "contacts.getContacts");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, req, "hash", 0);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *users = NULL;
        size_t count = 0;
        uint32_t i;
        if (mg_tl_get_vec(res, "users", &users) == MG_OK && users) {
            for (i = 0; i < users->u.vec.count && count < max_items; ++i) {
                const mg_tl_value *u = users->u.vec.items[i];
                mg_dialog_record *d = &out_contacts[count];
                int64_t uid = 0;
                if (mg_tl_get_i64(u, "id", &uid) != MG_OK || uid == 0) continue;
                if (uid == cl->session.self_user_id) continue;
                memset(d, 0, sizeof(*d));
                d->peer_id = uid;
                d->peer_type = 1u;
                mg_tl_get_i64(u, "access_hash", &d->access_hash);
                format_user_title(u, d->title, sizeof(d->title));
                if (!d->title[0]) snprintf(d->title, sizeof(d->title), "User %lld", (long long)uid);
                extract_username_any(u, d->username, sizeof(d->username));
                copy_tl_str(u, "phone", d->phone, sizeof(d->phone));
                d->verified = mg_tl_has(u, "verified") ? 1u : 0u;
                extract_avatar_photo(u, d);
                extract_user_status(u, d->status_text, sizeof(d->status_text), &d->online);
                if (cl->store) {
                    mg_dialog_record existing;
                    if (mg_store_get_dialog(cl->store, uid, &existing) == MG_OK) {
                        snprintf(existing.title, sizeof(existing.title), "%s", d->title);
                        snprintf(existing.username, sizeof(existing.username), "%s", d->username);
                        snprintf(existing.phone, sizeof(existing.phone), "%s", d->phone);
                        if (d->access_hash != 0) existing.access_hash = d->access_hash;
                        existing.verified = d->verified;
                        snprintf(existing.status_text, sizeof(existing.status_text), "%s", d->status_text);
                        existing.online = d->online;
                        existing.avatar_photo_id = d->avatar_photo_id;
                        existing.avatar_dc_id = d->avatar_dc_id;
                        mg_store_upsert_dialog(cl->store, &existing);
                    }
                }
                count++;
            }
        }
        if (out_count) *out_count = count;
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_authorizations(mg_client *cl, mg_auth_device_info *out_items, size_t max_items,
                                       size_t *out_count, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !out_items || max_items == 0) return MG_E_ARG;

    mg_arena_init(&a, 8192u, 1024u * 1024u);
    req = mg_tl_new_obj(&a, "account.getAuthorizations");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *auths = NULL;
        size_t count = 0;
        uint32_t i;
        if (mg_tl_get_vec(res, "authorizations", &auths) == MG_OK && auths) {
            for (i = 0; i < auths->u.vec.count && count < max_items; ++i) {
                const mg_tl_value *au = auths->u.vec.items[i];
                mg_auth_device_info *it = &out_items[count++];
                memset(it, 0, sizeof(*it));
                mg_tl_get_i64(au, "hash", &it->hash);
                copy_tl_str(au, "device_model", it->device_model, sizeof(it->device_model));
                copy_tl_str(au, "platform", it->platform, sizeof(it->platform));
                copy_tl_str(au, "system_version", it->system_version, sizeof(it->system_version));
                copy_tl_str(au, "app_name", it->app_name, sizeof(it->app_name));
                copy_tl_str(au, "app_version", it->app_version, sizeof(it->app_version));
                copy_tl_str(au, "ip", it->ip, sizeof(it->ip));
                copy_tl_str(au, "country", it->country, sizeof(it->country));
                mg_tl_get_i32(au, "date_active", &it->date_active);
                it->is_current = mg_tl_has(au, "current") ? 1u : 0u;
            }
        }
        if (out_count) *out_count = count;
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_reset_authorization(mg_client *cl, int64_t hash, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || hash == 0) return MG_E_ARG;

    mg_arena_init(&a, 2048u, 128u * 1024u);
    req = mg_tl_new_obj(&a, "account.resetAuthorization");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, req, "hash", hash);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

static mg_status ensure_media_mt_slot(mg_client *cl, int32_t dc_id, int slot,
                                      mg_mt_client **out_mt, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    mg_status s = MG_OK;
    int32_t target_dc;
    mg_mt_client **slot_ptr;

    if (!cl || !out_mt) return MG_E_ARG;
    if (!gate_allow_mtproto(NULL, out_err, err_cap)) return MG_E_STATE;
    target_dc = (dc_id >= 1 && dc_id <= 5) ? dc_id : cl->session.dc_id;
    if (target_dc < 1 || target_dc > 5) target_dc = 2;

    pthread_mutex_lock(&cl->media_mu);
    if (slot == 1) slot_ptr = &cl->video_mt[0][target_dc];
    else if (slot == 2) slot_ptr = &cl->video_mt[1][target_dc];
    else if (slot >= 3 && slot <= 6) slot_ptr = &cl->thumb_mt[slot - 3][target_dc];
    else slot_ptr = &cl->media_mt[target_dc];

    if (*slot_ptr) {
        *out_mt = *slot_ptr;
        pthread_mutex_unlock(&cl->media_mu);
        return MG_OK;
    }

    if (target_dc == cl->session.dc_id) {
        mg_mt_client *m = mg_mt_client_new((cl->api_id_enc ^ cl->api_id_mask), "1.0.0", "iPhone", "iOS", "en");
        if (!m) { pthread_mutex_unlock(&cl->media_mu); return MG_E_NOMEM; }
        mg_mt_client_set_dc(m, (int16_t)target_dc, NULL, 443, 0);
        mg_mt_client_set_auth_key(m, cl->session.auth_key, cl->session.salt, cl->session.time_offset);
        *slot_ptr = m;
        *out_mt = m;
        pthread_mutex_unlock(&cl->media_mu);
        return MG_OK;
    }

    /* Foreign DC: export/import once into media_mt[target_dc], then clone auth_key for video slots */
    if (slot != 0 && cl->media_mt[target_dc]) {
        uint8_t key[MG_MT_AUTH_KEY_LEN];
        uint64_t salt = 0;
        int64_t toff = 0;
        int16_t did = 0;
        mg_mt_client *m;
        mg_mt_client_get_auth_state(cl->media_mt[target_dc], key, &salt, &toff, &did);
        m = mg_mt_client_new((cl->api_id_enc ^ cl->api_id_mask), "1.0.0", "iPhone", "iOS", "en");
        if (!m) { mg_secure_zero(key, sizeof(key)); pthread_mutex_unlock(&cl->media_mu); return MG_E_NOMEM; }
        mg_mt_client_set_dc(m, (int16_t)target_dc, NULL, 443, 0);
        mg_mt_client_set_auth_key(m, key, salt, toff);
        mg_secure_zero(key, sizeof(key));
        *slot_ptr = m;
        *out_mt = m;
        pthread_mutex_unlock(&cl->media_mu);
        return MG_OK;
    }

    mg_arena_init(&a, 8192u, 512u * 1024u);
    {
        mg_tl_value *exp_req = mg_tl_new_obj(&a, "auth.exportAuthorization");
        mg_tl_value *exp_res = NULL;
        int64_t exp_id = 0;
        const uint8_t *exp_bytes = NULL;
        size_t exp_len = 0;
        mg_mt_client *dl_mt = NULL;

        if (!exp_req) { mg_arena_free(&a); pthread_mutex_unlock(&cl->media_mu); return MG_E_NOMEM; }
        mg_tl_set_i32(&a, exp_req, "dc_id", target_dc);
        s = rpc_with_migrate(cl, &a, exp_req, &exp_res, &err);
        if (s != MG_OK || !exp_res ||
            mg_tl_get_i64(exp_res, "id", &exp_id) != MG_OK ||
            mg_tl_get_bytes(exp_res, "bytes", &exp_bytes, &exp_len) != MG_OK) {
            if (out_err && err_cap) snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
            mg_arena_free(&a);
            pthread_mutex_unlock(&cl->media_mu);
            return s != MG_OK ? s : MG_E_NET;
        }
        dl_mt = mg_mt_client_new((cl->api_id_enc ^ cl->api_id_mask), "1.0.0", "iPhone", "iOS", "en");
        if (!dl_mt) { mg_arena_free(&a); pthread_mutex_unlock(&cl->media_mu); return MG_E_NOMEM; }
        mg_mt_client_set_dc(dl_mt, (int16_t)target_dc, NULL, 443, 0);
        {
            mg_tl_value *imp_req = mg_tl_new_obj(&a, "auth.importAuthorization");
            mg_tl_value *imp_res = NULL;
            if (!imp_req) { mg_mt_client_free(dl_mt); mg_arena_free(&a); pthread_mutex_unlock(&cl->media_mu); return MG_E_NOMEM; }
            mg_tl_set_i64(&a, imp_req, "id", exp_id);
            mg_tl_set_bytes(&a, imp_req, "bytes", exp_bytes, exp_len);
            s = mg_mt_client_rpc(dl_mt, &a, imp_req, &imp_res, &err);
            if (s != MG_OK) {
                if (out_err && err_cap) snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
                mg_mt_client_free(dl_mt);
                mg_arena_free(&a);
                pthread_mutex_unlock(&cl->media_mu);
                return s;
            }
        }
        cl->media_mt[target_dc] = dl_mt;
        if (slot != 0) {
            uint8_t key[MG_MT_AUTH_KEY_LEN];
            uint64_t salt = 0;
            int64_t toff = 0;
            int16_t did = 0;
            mg_mt_client *m2;
            mg_mt_client_get_auth_state(dl_mt, key, &salt, &toff, &did);
            m2 = mg_mt_client_new((cl->api_id_enc ^ cl->api_id_mask), "1.0.0", "iPhone", "iOS", "en");
            if (m2) {
                mg_mt_client_set_dc(m2, (int16_t)target_dc, NULL, 443, 0);
                mg_mt_client_set_auth_key(m2, key, salt, toff);
                *slot_ptr = m2;
                *out_mt = m2;
            } else {
                *out_mt = dl_mt;
            }
            mg_secure_zero(key, sizeof(key));
        } else {
            *out_mt = dl_mt;
        }
    }
    mg_arena_free(&a);
    pthread_mutex_unlock(&cl->media_mu);
    return MG_OK;
}

typedef struct mg_dl_shared {
    mg_client *cl;
    uint8_t loc_kind;
    int64_t id;
    int64_t access_hash;
    const uint8_t *file_ref;
    size_t file_ref_len;
    const char *thumb_type;
    int64_t peer_id;
    uint8_t peer_type;
    int32_t dc_id;
    int fd;
    int32_t chunk_limit;
    int64_t max_bytes;
    int64_t next_offset;
    int64_t total_written;
    int done;
    mg_status status;
    char err_msg[128];
    pthread_mutex_t mu;
    mg_download_progress_cb prog_cb;
    void *prog_ctx;
} mg_dl_shared;

static mg_tl_value *build_dl_loc(mg_arena *a, const mg_dl_shared *sh) {
    mg_tl_value *loc = NULL;
    if (sh->loc_kind == 2) {
        mg_tl_value *peer;
        loc = mg_tl_new_obj(a, "inputPeerPhotoFileLocation");
        peer = build_input_peer(a, sh->peer_id, sh->peer_type, sh->access_hash);
        if (!loc || !peer) return NULL;
        mg_tl_set_flag(loc, "big");
        mg_tl_set(loc, "peer", peer);
        mg_tl_set_i64(a, loc, "photo_id", sh->id);
    } else if (sh->loc_kind == 1) {
        loc = mg_tl_new_obj(a, "inputDocumentFileLocation");
        if (!loc) return NULL;
        mg_tl_set_i64(a, loc, "id", sh->id);
        mg_tl_set_i64(a, loc, "access_hash", sh->access_hash);
        mg_tl_set_bytes(a, loc, "file_reference", sh->file_ref ? sh->file_ref : (const uint8_t *)"", sh->file_ref_len);
        mg_tl_set_str(a, loc, "thumb_size", (sh->thumb_type && sh->thumb_type[0]) ? sh->thumb_type : "");
    } else {
        loc = mg_tl_new_obj(a, "inputPhotoFileLocation");
        if (!loc) return NULL;
        mg_tl_set_i64(a, loc, "id", sh->id);
        mg_tl_set_i64(a, loc, "access_hash", sh->access_hash);
        mg_tl_set_bytes(a, loc, "file_reference", sh->file_ref ? sh->file_ref : (const uint8_t *)"", sh->file_ref_len);
        mg_tl_set_str(a, loc, "thumb_size", (sh->thumb_type && sh->thumb_type[0]) ? sh->thumb_type : "x");
    }
    return loc;
}

typedef struct mg_dl_worker_arg {
    mg_dl_shared *sh;
    int slot;
} mg_dl_worker_arg;

static void *dl_worker_fn(void *argp) {
    mg_dl_worker_arg *wa = (mg_dl_worker_arg *)argp;
    mg_dl_shared *sh = wa->sh;
    mg_mt_client *dl_mt = NULL;
    mg_arena a;
    mg_status s;
    char lerr[128] = {0};

    s = ensure_media_mt_slot(sh->cl, sh->dc_id, wa->slot, &dl_mt, lerr, sizeof(lerr));
    if (s != MG_OK || !dl_mt) {
        pthread_mutex_lock(&sh->mu);
        if (sh->status == MG_OK) {
            sh->status = s != MG_OK ? s : MG_E_NET;
            snprintf(sh->err_msg, sizeof(sh->err_msg), "%s", lerr[0] ? lerr : mg_status_str(sh->status));
        }
        sh->done = 1;
        pthread_mutex_unlock(&sh->mu);
        return NULL;
    }

    mg_arena_init(&a, 16384u, 2u * 1024u * 1024u);
    for (;;) {
        int64_t my_off = 0;
        mg_tl_value *req, *loc, *res = NULL;
        mg_mt_rpc_error rpc_err;
        const uint8_t *bytes = NULL;
        size_t blen = 0;

        pthread_mutex_lock(&sh->mu);
        if (sh->done || sh->status != MG_OK || (sh->max_bytes > 0 && sh->next_offset >= sh->max_bytes)) {
            pthread_mutex_unlock(&sh->mu);
            break;
        }
        my_off = sh->next_offset;
        sh->next_offset += sh->chunk_limit;
        pthread_mutex_unlock(&sh->mu);

        mg_arena_reset(&a);
        req = mg_tl_new_obj(&a, "upload.getFile");
        loc = build_dl_loc(&a, sh);
        if (!req || !loc) {
            pthread_mutex_lock(&sh->mu);
            if (sh->status == MG_OK) sh->status = MG_E_NOMEM;
            sh->done = 1;
            pthread_mutex_unlock(&sh->mu);
            break;
        }
        mg_tl_set(req, "location", loc);
        mg_tl_set_i64(&a, req, "offset", my_off);
        mg_tl_set_i32(&a, req, "limit", sh->chunk_limit);

        memset(&rpc_err, 0, sizeof(rpc_err));
    int64_t now_dl = (int64_t)time(NULL);
    if (now_dl < sh->cl->media_flood_until_ts) {
        int64_t wait_s = sh->cl->media_flood_until_ts - now_dl;
        if (wait_s <= 6) {
            sleep((unsigned int)wait_s);
        } else {
            s = MG_E_NET;
            memset(&rpc_err, 0, sizeof(rpc_err));
            rpc_err.error_code = 420;
            snprintf(rpc_err.error_message, sizeof(rpc_err.error_message), "FLOOD_WAIT_%lld", (long long)wait_s);
            pthread_mutex_lock(&sh->mu);
            if (sh->status == MG_OK) {
                sh->status = s;
                snprintf(sh->err_msg, sizeof(sh->err_msg), "%s", rpc_err.error_message);
            }
            sh->done = 1;
            pthread_mutex_unlock(&sh->mu);
            break;
        }
    }
    {
        int mslot = (wa->slot >= 0 && wa->slot < 7) ? wa->slot : 0;
        int mdc = (sh->dc_id >= 1 && sh->dc_id <= 5) ? sh->dc_id : 2;
        if (!gate_allow_mtproto(&rpc_err, NULL, 0)) {
            pthread_mutex_lock(&sh->mu);
            if (sh->status == MG_OK) {
                sh->status = MG_E_STATE;
                snprintf(sh->err_msg, sizeof(sh->err_msg), "VERSION_GATE_BLOCKED");
            }
            sh->done = 1;
            pthread_mutex_unlock(&sh->mu);
            break;
        }
        pthread_mutex_lock(&sh->cl->slot_mu[mslot][mdc]);
        s = mg_mt_client_rpc(dl_mt, &a, req, &res, &rpc_err);
        pthread_mutex_unlock(&sh->cl->slot_mu[mslot][mdc]);
        if (s == MG_E_NET && rpc_err.error_code == 420) {
            int fsecs = parse_flood_wait_seconds(&rpc_err);
            record_flood_wait(&sh->cl->media_flood_until_ts, &rpc_err);
            if (fsecs > 0 && fsecs <= 6) {
                sleep((unsigned int)fsecs);
                pthread_mutex_lock(&sh->cl->slot_mu[mslot][mdc]);
                memset(&rpc_err, 0, sizeof(rpc_err));
                s = mg_mt_client_rpc(dl_mt, &a, req, &res, &rpc_err);
                pthread_mutex_unlock(&sh->cl->slot_mu[mslot][mdc]);
                if (s == MG_E_NET && rpc_err.error_code == 420) {
                    record_flood_wait(&sh->cl->media_flood_until_ts, &rpc_err);
                }
            }
        }
    }
        if (s != MG_OK || !res || mg_tl_get_bytes(res, "bytes", &bytes, &blen) != MG_OK) {
            pthread_mutex_lock(&sh->mu);
            if (sh->status == MG_OK) {
                sh->status = (s == MG_OK) ? MG_E_FORMAT : s;
                snprintf(sh->err_msg, sizeof(sh->err_msg), "%s",
                         rpc_err.error_message[0] ? rpc_err.error_message : mg_status_str(sh->status));
            }
            sh->done = 1;
            pthread_mutex_unlock(&sh->mu);
            break;
        }
        if (blen > 0) {
            size_t wrote = 0;
            while (wrote < blen) {
                ssize_t w = pwrite(sh->fd, bytes + wrote, blen - wrote, (off_t)(my_off + (int64_t)wrote));
                if (w <= 0) break;
                wrote += (size_t)w;
            }
            if (wrote != blen) {
                pthread_mutex_lock(&sh->mu);
                if (sh->status == MG_OK) sh->status = MG_E_IO;
                sh->done = 1;
                pthread_mutex_unlock(&sh->mu);
                break;
            }
        }
        pthread_mutex_lock(&sh->mu);
        sh->total_written += (int64_t)blen;
        if ((int32_t)blen < sh->chunk_limit) sh->done = 1;
        if (sh->prog_cb) sh->prog_cb(sh->total_written, sh->prog_ctx);
        pthread_mutex_unlock(&sh->mu);
        if ((int32_t)blen < sh->chunk_limit) break;
    }
    mg_arena_free(&a);
    return NULL;
}

static mg_status download_file_internal(mg_client *cl, uint8_t loc_kind, int64_t id, int64_t access_hash,
                                        const uint8_t *file_ref, size_t file_ref_len, const char *thumb_type,
                                        int64_t peer_id, uint8_t peer_type, int32_t dc_id,
                                        int32_t expected_size, int use_video_pool,
                                        const char *out_file_path, int64_t max_bytes,
                                        mg_download_progress_cb prog_cb, void *prog_ctx,
                                        char *out_err, size_t err_cap) {
    mg_mt_client *dl_mt = NULL;
    mg_arena a;
    mg_mt_rpc_error err;
    mg_status s = MG_OK;
    int fd = -1;
    char part_path[1024];
    mg_dl_shared sh;
    int migrate_tries = 0;
    int first_slot = (use_video_pool >= 3 && use_video_pool <= 6) ? use_video_pool : (use_video_pool ? 1 : 0);

    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || id == 0 || !out_file_path) return MG_E_ARG;
    if (!gate_allow_mtproto(NULL, out_err, err_cap)) return MG_E_STATE;

    snprintf(part_path, sizeof(part_path), "%s.part", out_file_path);

    memset(&sh, 0, sizeof(sh));
    sh.cl = cl;
    sh.loc_kind = loc_kind;
    sh.id = id;
    sh.access_hash = access_hash;
    sh.file_ref = file_ref;
    sh.file_ref_len = file_ref_len;
    sh.thumb_type = thumb_type;
    sh.peer_id = peer_id;
    sh.peer_type = peer_type;
    sh.dc_id = (dc_id >= 1 && dc_id <= 5) ? dc_id : cl->session.dc_id;
    sh.chunk_limit = 524288;
    sh.max_bytes = max_bytes;
    sh.status = MG_OK;
    sh.prog_cb = prog_cb;
    sh.prog_ctx = prog_ctx;
    pthread_mutex_init(&sh.mu, NULL);

    s = ensure_media_mt_slot(cl, sh.dc_id, first_slot, &dl_mt, out_err, err_cap);
    if (s != MG_OK || !dl_mt) {
        pthread_mutex_destroy(&sh.mu);
        return s != MG_OK ? s : MG_E_NET;
    }

    fd = open(part_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        pthread_mutex_destroy(&sh.mu);
        return MG_E_IO;
    }
    sh.fd = fd;

    /* Fetch first 512KB chunk synchronously on slot 0/1 to resolve any FILE_MIGRATE_ before spawning parallel worker */
    mg_arena_init(&a, 16384u, 2u * 1024u * 1024u);
    for (;;) {
        mg_tl_value *req, *loc, *res = NULL;
        const uint8_t *bytes = NULL;
        size_t blen = 0;

        mg_arena_reset(&a);
        req = mg_tl_new_obj(&a, "upload.getFile");
        loc = build_dl_loc(&a, &sh);
        if (!req || !loc) { s = MG_E_NOMEM; break; }
        mg_tl_set(req, "location", loc);
        mg_tl_set_i64(&a, req, "offset", 0);
        mg_tl_set_i32(&a, req, "limit", sh.chunk_limit);

        memset(&err, 0, sizeof(err));
        {
            int mslot = (first_slot >= 0 && first_slot < 7) ? first_slot : 0;
            int mdc = (sh.dc_id >= 1 && sh.dc_id <= 5) ? sh.dc_id : 2;
            pthread_mutex_lock(&cl->slot_mu[mslot][mdc]);
            s = mg_mt_client_rpc(dl_mt, &a, req, &res, &err);
            pthread_mutex_unlock(&cl->slot_mu[mslot][mdc]);
        }
        if (s != MG_OK && err.error_code == 303 &&
            strncmp(err.error_message, "FILE_MIGRATE_", 13) == 0 && migrate_tries < 3) {
            int32_t new_dc = atoi(err.error_message + 13);
            if (new_dc >= 1 && new_dc <= 5) {
                migrate_tries++;
                sh.dc_id = new_dc;
                s = ensure_media_mt_slot(cl, sh.dc_id, first_slot, &dl_mt, out_err, err_cap);
                if (s == MG_OK && dl_mt) continue;
            }
        }
        if (s != MG_OK || !res || mg_tl_get_bytes(res, "bytes", &bytes, &blen) != MG_OK) {
            if (out_err && err_cap) snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
            if (s == MG_OK) s = MG_E_FORMAT;
            sh.status = s;
            break;
        }
        if (blen > 0) {
            size_t wrote = 0;
            while (wrote < blen) {
                ssize_t w = pwrite(fd, bytes + wrote, blen - wrote, (off_t)wrote);
                if (w <= 0) break;
                wrote += (size_t)w;
            }
            if (wrote != blen) { s = MG_E_IO; sh.status = s; break; }
        }
        sh.next_offset = sh.chunk_limit;
        sh.total_written = (int64_t)blen;
        if (prog_cb) prog_cb(sh.total_written, prog_ctx);
        if ((int32_t)blen < sh.chunk_limit || (max_bytes > 0 && sh.total_written >= max_bytes)) {
            sh.done = 1;
        }
        break;
    }
    mg_arena_free(&a);

    if (sh.status == MG_OK && !sh.done) {
        if (use_video_pool == 1 && loc_kind == 1 && expected_size > 1024 * 1024) {
            pthread_t t2;
            mg_dl_worker_arg w1 = { &sh, 1 };
            mg_dl_worker_arg w2 = { &sh, 2 };
            if (pthread_create(&t2, NULL, dl_worker_fn, &w2) == 0) {
                dl_worker_fn(&w1);
                pthread_join(t2, NULL);
            } else {
                dl_worker_fn(&w1);
            }
        } else {
            mg_dl_worker_arg w0 = { &sh, first_slot };
            dl_worker_fn(&w0);
        }
        s = sh.status;
        if (s != MG_OK && out_err && err_cap && !out_err[0] && sh.err_msg[0]) {
            snprintf(out_err, err_cap, "%s", sh.err_msg);
        }
    }

    close(fd);
    pthread_mutex_destroy(&sh.mu);
    if (s == MG_OK) {
        if (rename(part_path, out_file_path) != 0) {
            remove(part_path);
            s = MG_E_IO;
        }
    } else {
        remove(part_path);
    }
    return s;
}

mg_status mg_client_refresh_message_media(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                          int32_t msg_id, mg_message_record *out_rec,
                                          char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    mg_tl_value *req = NULL, *vec = NULL, *imid = NULL, *res = NULL;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || msg_id <= 0) return MG_E_ARG;

    mg_arena_init(&a, 16384u, 2u * 1024u * 1024u);
    vec = mg_tl_new_vec(&a, 1u);
    imid = mg_tl_new_obj(&a, "inputMessageID");
    if (!vec || !imid) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i32(&a, imid, "id", msg_id);
    mg_tl_vec_set(vec, 0u, imid);

    if (peer_type == 3) {
        mg_tl_value *ch = mg_tl_new_obj(&a, "inputChannel");
        req = mg_tl_new_obj(&a, "channels.getMessages");
        if (!req || !ch) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_set_i64(&a, ch, "channel_id", peer_id);
        mg_tl_set_i64(&a, ch, "access_hash", access_hash);
        mg_tl_set(req, "channel", ch);
        mg_tl_set(req, "id", vec);
    } else {
        req = mg_tl_new_obj(&a, "messages.getMessages");
        if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_set(req, "id", vec);
    }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *messages = NULL, *users = NULL, *chats = NULL;
        uint32_t i;
        mg_tl_get_vec(res, "users", &users);
        mg_tl_get_vec(res, "chats", &chats);
        if (mg_tl_get_vec(res, "messages", &messages) == MG_OK && messages) {
            for (i = 0; i < messages->u.vec.count; ++i) {
                int32_t mid = 0;
                const mg_tl_value *m = messages->u.vec.items[i];
                if (mg_tl_get_i32(m, "id", &mid) == MG_OK && mid == msg_id) {
                    store_tl_message_record(cl, peer_id, m, users, chats, out_rec);
                    break;
                }
            }
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_download_photo(mg_client *cl, int64_t photo_id, int64_t access_hash, int32_t dc_id,
                                   const uint8_t *file_ref, size_t file_ref_len, const char *thumb_type,
                                   const char *out_file_path, char *out_err, size_t err_cap) {
    return download_file_internal(cl, 0, photo_id, access_hash, file_ref, file_ref_len, thumb_type,
                                  0, 0, dc_id, 0, 0, out_file_path, 4 * 1024 * 1024,
                                  NULL, NULL, out_err, err_cap);
}

mg_status mg_client_download_photo_slot(mg_client *cl, int64_t photo_id, int64_t access_hash, int32_t dc_id,
                                        const uint8_t *file_ref, size_t file_ref_len, const char *thumb_type,
                                        int slot, const char *out_file_path, char *out_err, size_t err_cap) {
    return download_file_internal(cl, 0, photo_id, access_hash, file_ref, file_ref_len, thumb_type,
                                  0, 0, dc_id, 0, slot, out_file_path, 4 * 1024 * 1024,
                                  NULL, NULL, out_err, err_cap);
}

mg_status mg_client_download_document(mg_client *cl, int64_t doc_id, int64_t access_hash, int32_t dc_id,
                                      const uint8_t *file_ref, size_t file_ref_len, const char *thumb_type,
                                      const char *out_file_path, char *out_err, size_t err_cap) {
    return download_file_internal(cl, 1, doc_id, access_hash, file_ref, file_ref_len, thumb_type,
                                  0, 0, dc_id, 0, 0, out_file_path, 0,
                                  NULL, NULL, out_err, err_cap);
}

mg_status mg_client_download_document_slot(mg_client *cl, int64_t doc_id, int64_t access_hash, int32_t dc_id,
                                           const uint8_t *file_ref, size_t file_ref_len, const char *thumb_type,
                                           int slot, const char *out_file_path, char *out_err, size_t err_cap) {
    return download_file_internal(cl, 1, doc_id, access_hash, file_ref, file_ref_len, thumb_type,
                                  0, 0, dc_id, 0, slot, out_file_path, 0,
                                  NULL, NULL, out_err, err_cap);
}

mg_status mg_client_download_document_prog(mg_client *cl, int64_t doc_id, int64_t access_hash, int32_t dc_id,
                                           const uint8_t *file_ref, size_t file_ref_len, const char *thumb_type,
                                           int32_t expected_size, int use_video_pool,
                                           const char *out_file_path,
                                           mg_download_progress_cb prog_cb, void *prog_ctx,
                                           char *out_err, size_t err_cap) {
    return download_file_internal(cl, 1, doc_id, access_hash, file_ref, file_ref_len, thumb_type,
                                  0, 0, dc_id, expected_size, use_video_pool, out_file_path, 0,
                                  prog_cb, prog_ctx, out_err, err_cap);
}

mg_status mg_client_download_peer_photo(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                        int64_t photo_id, int32_t dc_id, const char *out_file_path,
                                        char *out_err, size_t err_cap) {
    return download_file_internal(cl, 2, photo_id, access_hash, NULL, 0, NULL,
                                  peer_id, peer_type, dc_id, 0, 0, out_file_path, 0,
                                  NULL, NULL, out_err, err_cap);
}

#define MG_BIG_FILE_THRESHOLD (10u * 1024u * 1024u)
#define MG_BIG_FILE_PART_SIZE (512u * 1024u)

static mg_tl_value *build_input_file(mg_arena *a, uint64_t file_id, int32_t parts, const char *name, int is_big) {
    mg_tl_value *ifile = mg_tl_new_obj(a, is_big ? "inputFileBig" : "inputFile");
    if (!ifile) return NULL;
    mg_tl_set_i64(a, ifile, "id", (int64_t)file_id);
    mg_tl_set_i32(a, ifile, "parts", parts);
    mg_tl_set_str(a, ifile, "name", (name && name[0]) ? name : "file");
    if (!is_big) {
        mg_tl_set_str(a, ifile, "md5_checksum", "");
    }
    return ifile;
}

static mg_status upload_file_bytes(mg_client *cl, mg_arena *out_arena,
                                   const uint8_t *data, size_t len, const char *name,
                                   mg_tl_value **out_input_file,
                                   char *out_err, size_t err_cap) {
    mg_arena part_a;
    mg_mt_rpc_error err;
    uint64_t file_id = 0;
    int is_big;
    size_t part_sz, total_parts_sz;
    int32_t total_parts, part_idx;
    mg_status s = MG_OK;

    if (out_input_file) *out_input_file = NULL;
    if (!cl || !out_arena || !data || len == 0 || !out_input_file) return MG_E_ARG;

    is_big = (len > (size_t)MG_BIG_FILE_THRESHOLD) ? 1 : 0;
    part_sz = is_big ? (size_t)MG_BIG_FILE_PART_SIZE : ((len > (size_t)MG_BIG_FILE_PART_SIZE) ? (size_t)MG_BIG_FILE_PART_SIZE : 65536u);
    total_parts_sz = (len + part_sz - 1u) / part_sz;
    if (total_parts_sz == 0 || (is_big && total_parts_sz > 4000u) || (!is_big && total_parts_sz > 3000u)) {
        if (out_err && err_cap) snprintf(out_err, err_cap, "File too large");
        return MG_E_ARG;
    }
    total_parts = (int32_t)total_parts_sz;

    mg_random_u64(&file_id);
    mg_arena_init(&part_a, 16384u, 2u * 1024u * 1024u);
    for (part_idx = 0; part_idx < total_parts; ++part_idx) {
        size_t off = (size_t)part_idx * part_sz;
        size_t take = len - off;
        mg_tl_value *req, *res = NULL;
        if (take > part_sz) take = part_sz;
        mg_arena_reset(&part_a);
        req = mg_tl_new_obj(&part_a, is_big ? "upload.saveBigFilePart" : "upload.saveFilePart");
        if (!req) { s = MG_E_NOMEM; break; }
        mg_tl_set_i64(&part_a, req, "file_id", (int64_t)file_id);
        mg_tl_set_i32(&part_a, req, "file_part", part_idx);
        if (is_big) mg_tl_set_i32(&part_a, req, "file_total_parts", total_parts);
        mg_tl_set_bytes(&part_a, req, "bytes", data + off, take);
        memset(&err, 0, sizeof(err));
        s = rpc_with_migrate(cl, &part_a, req, &res, &err);
        if (s != MG_OK) {
            if (out_err && err_cap) snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
            break;
        }
    }
    mg_arena_free(&part_a);

    if (s == MG_OK) {
        *out_input_file = build_input_file(out_arena, file_id, total_parts, name, is_big);
        if (!*out_input_file) return MG_E_NOMEM;
    }
    return s;
}

static mg_status upload_file_path(mg_client *cl, mg_arena *out_arena,
                                  const char *file_path, const char *name,
                                  mg_tl_value **out_input_file,
                                  char *out_err, size_t err_cap) {
    mg_arena part_a;
    mg_mt_rpc_error err;
    uint64_t file_id = 0;
    const size_t part_sz = (size_t)MG_BIG_FILE_PART_SIZE;
    struct stat st_buf;
    int64_t file_size = 0, total_parts_64 = 0;
    int is_big = 0;
    int32_t total_parts, part_idx;
    mg_status s = MG_OK;
    FILE *fp = NULL;

    if (out_input_file) *out_input_file = NULL;
    if (!cl || !out_arena || !file_path || !file_path[0] || !out_input_file) return MG_E_ARG;

    fp = fopen(file_path, "rb");
    if (!fp) return MG_E_IO;
    if (fstat(fileno(fp), &st_buf) != 0) { fclose(fp); return MG_E_IO; }
    file_size = (int64_t)st_buf.st_size;
    if (file_size <= 0) { fclose(fp); return MG_E_ARG; }

    is_big = (file_size > (int64_t)MG_BIG_FILE_THRESHOLD) ? 1 : 0;
    total_parts_64 = (file_size + (int64_t)part_sz - 1) / (int64_t)part_sz;
    if (total_parts_64 <= 0 || (is_big && total_parts_64 > 4000) || (!is_big && total_parts_64 > 3000)) {
        fclose(fp);
        if (out_err && err_cap) snprintf(out_err, err_cap, "File too large");
        return MG_E_ARG;
    }
    total_parts = (int32_t)total_parts_64;

    mg_random_u64(&file_id);
    mg_arena_init(&part_a, 16384u, 3u * 1024u * 1024u);
    for (part_idx = 0; part_idx < total_parts; ++part_idx) {
        mg_tl_value *req, *res = NULL;
        uint8_t *buf;
        size_t got;
        mg_arena_reset(&part_a);
        req = mg_tl_new_obj(&part_a, is_big ? "upload.saveBigFilePart" : "upload.saveFilePart");
        if (!req) { s = MG_E_NOMEM; break; }
        buf = (uint8_t *)mg_arena_alloc(&part_a, part_sz, 1u);
        if (!buf) { s = MG_E_NOMEM; break; }
        got = fread(buf, 1, part_sz, fp);
        if (got == 0) { s = MG_E_IO; break; }
        mg_tl_set_i64(&part_a, req, "file_id", (int64_t)file_id);
        mg_tl_set_i32(&part_a, req, "file_part", part_idx);
        if (is_big) mg_tl_set_i32(&part_a, req, "file_total_parts", total_parts);
        mg_tl_set_bytes(&part_a, req, "bytes", buf, got);
        memset(&err, 0, sizeof(err));
        s = rpc_with_migrate(cl, &part_a, req, &res, &err);
        if (s != MG_OK) {
            if (out_err && err_cap) snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
            break;
        }
    }
    fclose(fp);
    mg_arena_free(&part_a);

    if (s == MG_OK) {
        *out_input_file = build_input_file(out_arena, file_id, total_parts, name, is_big);
        if (!*out_input_file) return MG_E_NOMEM;
    }
    return s;
}

mg_status mg_client_send_photo(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                               const uint8_t *jpeg_data, size_t jpeg_len, const char *caption,
                               mg_update_events *out_ev, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    uint64_t rand_id = 0;
    mg_tl_value *ifile = NULL;
    mg_status s = MG_OK;

    if (out_ev) memset(out_ev, 0, sizeof(*out_ev));
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !jpeg_data || jpeg_len == 0) return MG_E_ARG;

    mg_random_u64(&rand_id);
    mg_arena_init(&a, 16384u, 512u * 1024u);
    s = upload_file_bytes(cl, &a, jpeg_data, jpeg_len, "photo.jpg", &ifile, out_err, err_cap);

    if (s == MG_OK && ifile) {
        mg_tl_value *req, *peer, *media, *res = NULL;
        req = mg_tl_new_obj(&a, "messages.sendMedia");
        peer = build_input_peer(&a, peer_id, peer_type, access_hash);
        media = mg_tl_new_obj(&a, "inputMediaUploadedPhoto");
        if (!req || !peer || !media) {
            mg_arena_free(&a);
            return MG_E_NOMEM;
        }
        mg_tl_set(media, "file", ifile);
        mg_tl_set(req, "peer", peer);
        mg_tl_set(req, "media", media);
        mg_tl_set_str(&a, req, "message", caption ? caption : "");
        mg_tl_set_i64(&a, req, "random_id", (int64_t)rand_id);

        memset(&err, 0, sizeof(err));
        cl->active_events = out_ev;
        s = rpc_with_migrate(cl, &a, req, &res, &err);
        if (s == MG_OK && res) {
            process_updates_tree(cl, res, out_ev);
        } else if (s != MG_OK && out_err && err_cap) {
            snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
        }
        cl->active_events = NULL;
    }

    mg_arena_free(&a);
    return s;
}

mg_status mg_client_send_document(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                  const char *file_path, const char *file_name, const char *mime_type,
                                  const uint8_t *thumb_jpeg, size_t thumb_len,
                                  uint8_t media_kind, int32_t width, int32_t height, int32_t duration,
                                  const char *caption, mg_update_events *out_ev, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    uint64_t rand_id = 0;
    mg_tl_value *ifile = NULL, *tfile = NULL;
    mg_status s = MG_OK;

    if (out_ev) memset(out_ev, 0, sizeof(*out_ev));
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !file_path || !file_path[0]) return MG_E_ARG;

    mg_random_u64(&rand_id);
    mg_arena_init(&a, 16384u, 1024u * 1024u);
    s = upload_file_path(cl, &a, file_path, (file_name && file_name[0]) ? file_name : "file",
                         &ifile, out_err, err_cap);

    if (s == MG_OK && thumb_jpeg && thumb_len > 0 && thumb_len <= (size_t)MG_BIG_FILE_PART_SIZE) {
        s = upload_file_bytes(cl, &a, thumb_jpeg, thumb_len, "thumb.jpg", &tfile, out_err, err_cap);
    }

    if (s == MG_OK && ifile) {
        mg_tl_value *req, *peer, *media, *attrs, *res = NULL;
        uint32_t attr_count = 1, ai = 0;
        if (media_kind == 2) attr_count++;
        if (media_kind == 5) attr_count++;
        if (media_kind == 4) attr_count++;
        req = mg_tl_new_obj(&a, "messages.sendMedia");
        peer = build_input_peer(&a, peer_id, peer_type, access_hash);
        media = mg_tl_new_obj(&a, "inputMediaUploadedDocument");
        attrs = mg_tl_new_vec(&a, attr_count);
        if (!req || !peer || !media || !attrs) { mg_arena_free(&a); return MG_E_NOMEM; }

        {
            mg_tl_value *fa = mg_tl_new_obj(&a, "documentAttributeFilename");
            if (!fa) { mg_arena_free(&a); return MG_E_NOMEM; }
            mg_tl_set_str(&a, fa, "file_name", (file_name && file_name[0]) ? file_name : "file");
            mg_tl_vec_set(attrs, ai++, fa);
        }
        if (media_kind == 2) {
            mg_tl_value *va = mg_tl_new_obj(&a, "documentAttributeVideo");
            if (!va) { mg_arena_free(&a); return MG_E_NOMEM; }
            mg_tl_set_f64(&a, va, "duration", (double)duration);
            mg_tl_set_i32(&a, va, "w", width > 0 ? width : 640);
            mg_tl_set_i32(&a, va, "h", height > 0 ? height : 480);
            mg_tl_set_flag(va, "supports_streaming");
            mg_tl_vec_set(attrs, ai++, va);
        } else if (media_kind == 5) {
            mg_tl_value *aa = mg_tl_new_obj(&a, "documentAttributeAnimated");
            if (!aa) { mg_arena_free(&a); return MG_E_NOMEM; }
            mg_tl_vec_set(attrs, ai++, aa);
        } else if (media_kind == 4) {
            mg_tl_value *sa = mg_tl_new_obj(&a, "documentAttributeSticker");
            mg_tl_value *set = mg_tl_new_obj(&a, "inputStickerSetEmpty");
            if (!sa || !set) { mg_arena_free(&a); return MG_E_NOMEM; }
            mg_tl_set_str(&a, sa, "alt", "🙂");
            mg_tl_set(sa, "stickerset", set);
            mg_tl_vec_set(attrs, ai++, sa);
        }

        mg_tl_set(media, "file", ifile);
        if (tfile) mg_tl_set(media, "thumb", tfile);
        mg_tl_set_str(&a, media, "mime_type", (mime_type && mime_type[0]) ? mime_type : "application/octet-stream");
        mg_tl_set(media, "attributes", attrs);
        if (media_kind == 3) mg_tl_set_flag(media, "force_file");
        mg_tl_set(req, "peer", peer);
        mg_tl_set(req, "media", media);
        mg_tl_set_str(&a, req, "message", caption ? caption : "");
        mg_tl_set_i64(&a, req, "random_id", (int64_t)rand_id);

        memset(&err, 0, sizeof(err));
        cl->active_events = out_ev;
        s = rpc_with_migrate(cl, &a, req, &res, &err);
        if (s == MG_OK && res) {
            process_updates_tree(cl, res, out_ev);
        } else if (s != MG_OK && out_err && err_cap) {
            snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
        }
        cl->active_events = NULL;
    }

    mg_arena_free(&a);
    return s;
}

mg_status mg_client_send_existing_document(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                           int64_t doc_id, int64_t doc_access_hash, const uint8_t *file_ref,
                                           size_t file_ref_len, const char *caption,
                                           mg_update_events *out_ev, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    uint64_t rand_id = 0;
    mg_status s = MG_OK;
    mg_tl_value *req, *peer, *media, *idoc, *res = NULL;

    if (out_ev) memset(out_ev, 0, sizeof(*out_ev));
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || doc_id == 0) return MG_E_ARG;

    mg_random_u64(&rand_id);
    mg_arena_init(&a, 16384u, 512u * 1024u);
    req = mg_tl_new_obj(&a, "messages.sendMedia");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    media = mg_tl_new_obj(&a, "inputMediaDocument");
    idoc = mg_tl_new_obj(&a, "inputDocument");
    if (!req || !peer || !media || !idoc) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, idoc, "id", doc_id);
    mg_tl_set_i64(&a, idoc, "access_hash", doc_access_hash);
    mg_tl_set_bytes(&a, idoc, "file_reference", file_ref ? file_ref : (const uint8_t *)"", file_ref_len);
    mg_tl_set(media, "id", idoc);
    mg_tl_set(req, "peer", peer);
    mg_tl_set(req, "media", media);
    mg_tl_set_str(&a, req, "message", caption ? caption : "");
    mg_tl_set_i64(&a, req, "random_id", (int64_t)rand_id);

    cl->active_events = out_ev;
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        process_updates_tree(cl, res, out_ev);
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    cl->active_events = NULL;
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_chat_themes(mg_client *cl, mg_chat_theme_record *out_themes,
                                    size_t max_themes, size_t *out_count,
                                    char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    const mg_tl_value *themes_vec = NULL;
    size_t count = 0;

    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || !out_themes || max_themes == 0) return MG_E_ARG;

    mg_arena_init(&a, 16384u, 2048u * 1024u);
    req = mg_tl_new_obj(&a, "account.getChatThemes");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, req, "hash", 0);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res && mg_tl_get_vec(res, "themes", &themes_vec) == MG_OK && themes_vec) {
        uint32_t i;
        for (i = 0; i < themes_vec->u.vec.count && count < max_themes; ++i) {
            const mg_tl_value *th = themes_vec->u.vec.items[i];
            const mg_tl_value *settings_vec = NULL;
            mg_chat_theme_record rec;
            memset(&rec, 0, sizeof(rec));
            copy_tl_str(th, "emoticon", rec.emoticon, sizeof(rec.emoticon));
            copy_tl_str(th, "title", rec.title, sizeof(rec.title));
            copy_tl_str(th, "slug", rec.slug, sizeof(rec.slug));
            if (!rec.emoticon[0]) continue;

            if (mg_tl_get_vec(th, "settings", &settings_vec) == MG_OK && settings_vec) {
                uint32_t j;
                for (j = 0; j < settings_vec->u.vec.count; ++j) {
                    const mg_tl_value *ts = settings_vec->u.vec.items[j];
                    const mg_tl_value *base = NULL, *mcols = NULL, *wp = NULL;
                    int32_t acc = 0, out_acc = 0;
                    uint8_t is_dark = 0;
                    mg_chat_theme_variant v;
                    memset(&v, 0, sizeof(v));

                    if (mg_tl_get_obj(ts, "base_theme", &base) == MG_OK && base && base->u.obj.ctor) {
                        const char *bn = base->u.obj.ctor->name;
                        if (strcmp(bn, "baseThemeNight") == 0 || strcmp(bn, "baseThemeTinted") == 0) {
                            is_dark = 1;
                        }
                    }
                    v.is_dark = is_dark;
                    if (mg_tl_get_i32(ts, "accent_color", &acc) == MG_OK) {
                        v.accent_color = (uint32_t)acc & 0xFFFFFFu;
                    }
                    if (mg_tl_get_i32(ts, "outbox_accent_color", &out_acc) == MG_OK) {
                        v.outbox_accent_color = (uint32_t)out_acc & 0xFFFFFFu;
                    }
                    if (mg_tl_get_vec(ts, "message_colors", &mcols) == MG_OK && mcols) {
                        uint32_t k;
                        for (k = 0; k < mcols->u.vec.count && v.msg_color_count < 4; ++k) {
                            const mg_tl_value *cv = mcols->u.vec.items[k];
                            if (cv && cv->kind == MG_TL_V_I32) {
                                v.msg_colors[v.msg_color_count++] = (uint32_t)cv->u.i32 & 0xFFFFFFu;
                            }
                        }
                    }
                    if (mg_tl_get_obj(ts, "wallpaper", &wp) == MG_OK && wp) {
                        const mg_tl_value *wps = NULL, *doc = NULL;
                        if (mg_tl_get_obj(wp, "settings", &wps) == MG_OK && wps) {
                            int32_t c1 = 0, c2 = 0, c3 = 0, c4 = 0, inten = 50;
                            if (mg_tl_get_i32(wps, "background_color", &c1) == MG_OK) {
                                v.wp_colors[v.wp_color_count++] = (uint32_t)c1 & 0xFFFFFFu;
                            }
                            if (mg_tl_get_i32(wps, "second_background_color", &c2) == MG_OK) {
                                v.wp_colors[v.wp_color_count++] = (uint32_t)c2 & 0xFFFFFFu;
                            }
                            if (mg_tl_get_i32(wps, "third_background_color", &c3) == MG_OK) {
                                v.wp_colors[v.wp_color_count++] = (uint32_t)c3 & 0xFFFFFFu;
                            }
                            if (mg_tl_get_i32(wps, "fourth_background_color", &c4) == MG_OK) {
                                v.wp_colors[v.wp_color_count++] = (uint32_t)c4 & 0xFFFFFFu;
                            }
                            if (mg_tl_get_i32(wps, "intensity", &inten) == MG_OK) {
                                v.wp_intensity = inten;
                            } else {
                                v.wp_intensity = 50;
                            }
                        }
                        if (mg_tl_get_obj(wp, "document", &doc) == MG_OK && doc) {
                            const uint8_t *fref = NULL;
                            size_t flen = 0;
                            mg_tl_get_i64(doc, "id", &v.pattern_doc_id);
                            mg_tl_get_i64(doc, "access_hash", &v.pattern_access_hash);
                            mg_tl_get_i32(doc, "dc_id", &v.pattern_dc_id);
                            if (mg_tl_get_bytes(doc, "file_reference", &fref, &flen) == MG_OK &&
                                fref && flen <= sizeof(v.pattern_file_ref)) {
                                memcpy(v.pattern_file_ref, fref, flen);
                                v.pattern_file_ref_len = flen;
                            }
                        }
                    }
                    if (is_dark) {
                        rec.night = v;
                        rec.has_night = 1;
                    } else {
                        rec.day = v;
                        rec.has_day = 1;
                    }
                }
            }
            out_themes[count++] = rec;
        }
        if (out_count) *out_count = count;
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_bot_callback_answer(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                            int32_t msg_id, const uint8_t *data, size_t data_len, uint8_t is_game,
                                            mg_bot_callback_answer *out_ans, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_ans) memset(out_ans, 0, sizeof(*out_ans));
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || peer_id == 0 || msg_id <= 0) return MG_E_ARG;

    mg_arena_init(&a, 8192u, 256u * 1024u);
    req = mg_tl_new_obj(&a, "messages.getBotCallbackAnswer");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !peer) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", peer);
    mg_tl_set_i32(&a, req, "msg_id", msg_id);
    if (is_game) mg_tl_set_flag(req, "game");
    if (data && data_len > 0) mg_tl_set_bytes(&a, req, "data", data, data_len);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res && out_ans) {
        out_ans->alert = mg_tl_has(res, "alert") ? 1u : 0u;
        out_ans->has_url = mg_tl_has(res, "has_url") ? 1u : 0u;
        copy_tl_str(res, "message", out_ans->message, sizeof(out_ans->message));
        copy_tl_str(res, "url", out_ans->url, sizeof(out_ans->url));
        mg_tl_get_i32(res, "cache_time", &out_ans->cache_time);
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_start_bot(mg_client *cl, int64_t bot_id, int64_t bot_access_hash,
                              int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                              const char *start_param, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *bot = NULL, *peer = NULL, *res = NULL;
    mg_mt_rpc_error err;
    uint64_t rand_id = 0;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || bot_id == 0 || peer_id == 0) return MG_E_ARG;

    mg_random_u64(&rand_id);
    mg_arena_init(&a, 4096u, 256u * 1024u);
    req = mg_tl_new_obj(&a, "messages.startBot");
    bot = mg_tl_new_obj(&a, "inputUser");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !bot || !peer) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, bot, "user_id", bot_id);
    mg_tl_set_i64(&a, bot, "access_hash", bot_access_hash);
    mg_tl_set(req, "bot", bot);
    mg_tl_set(req, "peer", peer);
    mg_tl_set_i64(&a, req, "random_id", (int64_t)rand_id);
    mg_tl_set_str(&a, req, "start_param", start_param ? start_param : "");

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        process_updates_tree(cl, res, NULL);
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_load_greeting_stickers(mg_client *cl, mg_message_record *out_items, size_t max_items,
                                           size_t *out_count, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    mg_tl_value *req = NULL, *res = NULL;
    mg_status s;
    size_t count = 0;
    const char *emoticons[2] = { "\xF0\x9F\x91\x8B\xE2\xAD\x90\xEF\xB8\x8F", "\xF0\x9F\x91\x8B" };
    int attempt;

    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || !out_items || max_items == 0) return MG_E_ARG;

    mg_arena_init(&a, 16384u, 2048u * 1024u);
    for (attempt = 0; attempt < 2 && count == 0; ++attempt) {
        const mg_tl_value *docs = NULL;
        uint32_t j;
        mg_arena_reset(&a);
        req = mg_tl_new_obj(&a, "messages.getStickers");
        if (!req) { s = MG_E_NOMEM; break; }
        mg_tl_set_str(&a, req, "emoticon", emoticons[attempt]);
        mg_tl_set_i64(&a, req, "hash", 0);
        res = NULL;
        s = rpc_with_migrate(cl, &a, req, &res, &err);
        if (s != MG_OK || !res) continue;
        if (mg_tl_get_vec(res, "stickers", &docs) != MG_OK || !docs) continue;
        for (j = 0; j < docs->u.vec.count && count < max_items; ++j) {
            mg_message_record rec;
            const mg_tl_value *doc = docs->u.vec.items[j];
            memset(&rec, 0, sizeof(rec));
            extract_document_object(doc, 0, 0, 0, &rec);
            if (rec.doc_id == 0) continue;
            rec.media_type = 4u;
            rec.doc_is_sticker = 1u;
            out_items[count++] = rec;
        }
    }

    if (count == 0 && s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return count > 0 ? MG_OK : s;
}

static int fill_dialog_from_peer_entities(mg_client *cl, const mg_tl_value *peer,
                                          const mg_tl_value *users, const mg_tl_value *chats,
                                          mg_dialog_record *out_d) {
    uint8_t pt = 0;
    int64_t pid = extract_peer_id(peer, &pt);
    uint32_t j;
    if (pid == 0 || !out_d) return 0;
    memset(out_d, 0, sizeof(*out_d));
    if (cl && cl->store) mg_store_get_dialog(cl->store, pid, out_d);
    out_d->peer_id = pid;
    out_d->peer_type = pt;
    if (pt == 1 && users) {
        for (j = 0; j < users->u.vec.count; ++j) {
            int64_t uid = 0;
            const mg_tl_value *u = users->u.vec.items[j];
            if (mg_tl_get_i64(u, "id", &uid) == MG_OK && uid == pid) {
                dialog_apply_user(u, out_d, cl ? (pid == cl->session.self_user_id) : 0);
                if (!out_d->preview[0]) {
                    if (out_d->username[0]) snprintf(out_d->preview, sizeof(out_d->preview), "@%s", out_d->username);
                    else if (out_d->status_text[0]) snprintf(out_d->preview, sizeof(out_d->preview), "%s", out_d->status_text);
                }
                return 1;
            }
        }
    } else if (chats) {
        for (j = 0; j < chats->u.vec.count; ++j) {
            int64_t cid = 0;
            const mg_tl_value *ch = chats->u.vec.items[j];
            if (mg_tl_get_i64(ch, "id", &cid) == MG_OK && cid == pid) {
                dialog_apply_chat(ch, out_d);
                if (!out_d->preview[0]) {
                    if (out_d->username[0]) snprintf(out_d->preview, sizeof(out_d->preview), "@%s", out_d->username);
                    else if (out_d->is_broadcast) snprintf(out_d->preview, sizeof(out_d->preview), "Channel");
                    else snprintf(out_d->preview, sizeof(out_d->preview), "Group");
                }
                return 1;
            }
        }
    }
    return 0;
}

mg_status mg_client_search_global_peers(mg_client *cl, const char *query,
                                        mg_dialog_record *out_my_peers, size_t max_my, size_t *out_my_count,
                                        mg_dialog_record *out_global_peers, size_t max_global, size_t *out_global_count,
                                        char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    const char *q = query;
    size_t my_cnt = 0, gl_cnt = 0;

    if (out_my_count) *out_my_count = 0;
    if (out_global_count) *out_global_count = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || !query) return MG_E_ARG;
    while (*q == ' ' || *q == '@') q++;
    if (!q[0]) return MG_OK;

    mg_arena_init(&a, 8192u, 1024u * 1024u);
    req = mg_tl_new_obj(&a, "contacts.search");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_str(&a, req, "q", q);
    mg_tl_set_i32(&a, req, "limit", 20);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *my_res = NULL, *gl_res = NULL, *users = NULL, *chats = NULL;
        uint32_t i;
        mg_tl_get_vec(res, "users", &users);
        mg_tl_get_vec(res, "chats", &chats);
        if (mg_tl_get_vec(res, "my_results", &my_res) == MG_OK && my_res && out_my_peers) {
            for (i = 0; i < my_res->u.vec.count && my_cnt < max_my; ++i) {
                mg_dialog_record d;
                if (fill_dialog_from_peer_entities(cl, my_res->u.vec.items[i], users, chats, &d)) {
                    out_my_peers[my_cnt++] = d;
                }
            }
        }
        if (mg_tl_get_vec(res, "results", &gl_res) == MG_OK && gl_res && out_global_peers) {
            for (i = 0; i < gl_res->u.vec.count && gl_cnt < max_global; ++i) {
                mg_dialog_record d;
                if (fill_dialog_from_peer_entities(cl, gl_res->u.vec.items[i], users, chats, &d)) {
                    size_t k;
                    int dup = 0;
                    for (k = 0; k < my_cnt; ++k) {
                        if (out_my_peers[k].peer_id == d.peer_id) { dup = 1; break; }
                    }
                    if (!dup) out_global_peers[gl_cnt++] = d;
                }
            }
        }
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }

    if (out_my_count) *out_my_count = my_cnt;
    if (out_global_count) *out_global_count = gl_cnt;
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_search_global_messages(mg_client *cl, const char *query,
                                           mg_message_record *out_msgs, mg_dialog_record *out_dialogs,
                                           size_t max_msgs, size_t *out_count,
                                           char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *flt = NULL, *offp = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t count = 0;

    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || !query || !query[0] || !out_msgs || max_msgs == 0) return MG_E_ARG;

    mg_arena_init(&a, 16384u, 2048u * 1024u);
    req = mg_tl_new_obj(&a, "messages.searchGlobal");
    flt = mg_tl_new_obj(&a, "inputMessagesFilterEmpty");
    offp = mg_tl_new_obj(&a, "inputPeerEmpty");
    if (!req || !flt || !offp) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_str(&a, req, "q", query);
    mg_tl_set(req, "filter", flt);
    mg_tl_set_i32(&a, req, "min_date", 0);
    mg_tl_set_i32(&a, req, "max_date", 0);
    mg_tl_set_i32(&a, req, "offset_rate", 0);
    mg_tl_set(req, "offset_peer", offp);
    mg_tl_set_i32(&a, req, "offset_id", 0);
    mg_tl_set_i32(&a, req, "limit", (int32_t)(max_msgs > 30u ? 30u : max_msgs));

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *msgs = NULL, *users = NULL, *chats = NULL;
        uint32_t i;
        mg_tl_get_vec(res, "users", &users);
        mg_tl_get_vec(res, "chats", &chats);
        if (mg_tl_get_vec(res, "messages", &msgs) == MG_OK && msgs) {
            for (i = 0; i < msgs->u.vec.count && count < max_msgs; ++i) {
                const mg_tl_value *m = msgs->u.vec.items[i];
                const mg_tl_value *mp = NULL;
                int64_t pid = 0;
                uint8_t pt = 1;
                mg_message_record rec;
                mg_dialog_record dlg;
                if (!m || mg_tl_get_obj(m, "peer_id", &mp) != MG_OK || !mp) continue;
                pid = extract_peer_id(mp, &pt);
                if (pid == 0) continue;

                memset(&rec, 0, sizeof(rec));
                rec.peer_id = pid;
                mg_tl_get_i32(m, "id", &rec.msg_id);
                mg_tl_get_i32(m, "date", &rec.date);
                extract_message_preview(m, rec.text, sizeof(rec.text));
                rec.outgoing = mg_tl_has(m, "out") ? 1u : 0u;

                memset(&dlg, 0, sizeof(dlg));
                fill_dialog_from_peer_entities(cl, mp, users, chats, &dlg);
                if (!dlg.title[0]) {
                    snprintf(dlg.title, sizeof(dlg.title), "Chat %lld", (long long)pid);
                    dlg.peer_id = pid;
                    dlg.peer_type = pt;
                }
                out_msgs[count] = rec;
                if (out_dialogs) out_dialogs[count] = dlg;
                count++;
            }
        }
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }

    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_search_peer_media(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                      int filter_kind, const char *query, int32_t offset_id, int32_t limit,
                                      mg_message_record *out_msgs, size_t max_msgs,
                                      size_t *out_count, int32_t *out_total_count,
                                      char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *flt = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t count = 0;
    const char *flt_name = "inputMessagesFilterEmpty";
    int32_t lim = limit > 0 ? limit : 60;

    if (out_count) *out_count = 0;
    if (out_total_count) *out_total_count = 0;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || peer_id == 0 || !out_msgs || max_msgs == 0) return MG_E_ARG;
    if (access_hash == 0 && cl->store) {
        mg_dialog_record kd;
        if (mg_store_get_dialog(cl->store, peer_id, &kd) == MG_OK) access_hash = kd.access_hash;
    }

    switch (filter_kind) {
        case 0: flt_name = "inputMessagesFilterPhotoVideo"; break;
        case 1: flt_name = "inputMessagesFilterDocument"; break;
        case 2: flt_name = "inputMessagesFilterUrl"; break;
        case 3: flt_name = "inputMessagesFilterMusic"; break;
        case 4: flt_name = "inputMessagesFilterRoundVoice"; break;
        default: flt_name = "inputMessagesFilterEmpty"; break;
    }

    mg_arena_init(&a, 16384u, 2u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.search");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    flt = mg_tl_new_obj(&a, flt_name);
    if (!req || !peer || !flt) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", peer);
    mg_tl_set_str(&a, req, "q", (query && query[0]) ? query : "");
    mg_tl_set(req, "filter", flt);
    mg_tl_set_i32(&a, req, "min_date", 0);
    mg_tl_set_i32(&a, req, "max_date", 0);
    mg_tl_set_i32(&a, req, "offset_id", offset_id > 0 ? offset_id : 0);
    mg_tl_set_i32(&a, req, "add_offset", 0);
    mg_tl_set_i32(&a, req, "limit", (int32_t)(lim > (int32_t)max_msgs ? (int32_t)max_msgs : lim));
    mg_tl_set_i32(&a, req, "max_id", 0);
    mg_tl_set_i32(&a, req, "min_id", 0);
    mg_tl_set_i64(&a, req, "hash", 0);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *messages = NULL, *users = NULL, *chats = NULL;
        int32_t total = 0;
        uint32_t i;
        mg_tl_get_vec(res, "users", &users);
        mg_tl_get_vec(res, "chats", &chats);
        mg_tl_get_i32(res, "count", &total);
        if (mg_tl_get_vec(res, "messages", &messages) == MG_OK && messages) {
            if (total <= 0) total = (int32_t)messages->u.vec.count;
            if (cl->store) {
                mg_store_begin(cl->store);
                cache_user_peer_photos(cl, users);
                cache_chat_peer_photos(cl, chats);
            }
            for (i = 0; i < messages->u.vec.count && count < max_msgs; ++i) {
                mg_message_record rec;
                store_tl_message_record(cl, peer_id, messages->u.vec.items[i], users, chats, &rec);
                if (rec.msg_id > 0) out_msgs[count++] = rec;
            }
            if (cl->store) mg_store_commit(cl->store);
        }
        if (out_total_count) *out_total_count = total;
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }

    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_delete_messages(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                    const int32_t *msg_ids, size_t count, int revoke,
                                    char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t i;

    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || !msg_ids || count == 0) return MG_E_ARG;

    mg_arena_init(&a, 4096u, 128u * 1024u);
    if (peer_type == 3) {
        mg_tl_value *ch = mg_tl_new_obj(&a, "inputChannel");
        req = mg_tl_new_obj(&a, "channels.deleteMessages");
        if (!req || !ch) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_set_i64(&a, ch, "channel_id", peer_id);
        mg_tl_set_i64(&a, ch, "access_hash", access_hash);
        mg_tl_set(req, "channel", ch);
    } else {
        req = mg_tl_new_obj(&a, "messages.deleteMessages");
        if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
        if (revoke) mg_tl_set_flag(req, "revoke");
    }
    mg_tl_set_i32_vec(&a, req, "id", msg_ids, (uint32_t)count);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK) {
        if (cl->store) {
            for (i = 0; i < count; ++i) {
                if (peer_id != 0) mg_store_delete_message(cl->store, peer_id, msg_ids[i]);
                else mg_store_delete_msg_any_peer(cl->store, msg_ids[i]);
            }
        }
        if (res) process_updates_tree(cl, res, &cl->pending_events);
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_read_message_contents(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                          int32_t msg_id, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (out_err && err_cap) out_err[0] = 0;
    if (!cl || !cl->authorized || msg_id <= 0) return MG_E_ARG;

    mg_arena_init(&a, 4096u, 128u * 1024u);
    if (peer_type == 3) {
        mg_tl_value *ch = mg_tl_new_obj(&a, "inputChannel");
        req = mg_tl_new_obj(&a, "channels.readMessageContents");
        if (!req || !ch) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_set_i64(&a, ch, "channel_id", peer_id);
        mg_tl_set_i64(&a, ch, "access_hash", access_hash);
        mg_tl_set(req, "channel", ch);
    } else {
        req = mg_tl_new_obj(&a, "messages.readMessageContents");
        if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    }
    mg_tl_set_i32_vec(&a, req, "id", &msg_id, 1u);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (cl->store) mg_store_mark_media_read(cl->store, peer_id, msg_id);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_update_status(mg_client *cl, int offline) {
    mg_arena a;
    mg_tl_value *req = NULL, *b = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    if (!cl || !cl->authorized) return MG_E_ARG;
    mg_arena_init(&a, 1024u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "account.updateStatus");
    b = mg_tl_new_obj(&a, offline ? "boolTrue" : "boolFalse");
    if (!req || !b) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "offline", b);
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_set_typing(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                               uint8_t typing_kind) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *act = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    const char *act_name = "sendMessageTypingAction";
    if (!cl || !cl->authorized || peer_id == 0) return MG_E_ARG;
    if (typing_kind == 6u || typing_kind == 0u) act_name = "sendMessageCancelAction";
    else if (typing_kind == 2u) act_name = "sendMessageRecordAudioAction";
    else if (typing_kind == 3u) act_name = "sendMessageRecordRoundAction";

    mg_arena_init(&a, 2048u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "messages.setTyping");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    act = mg_tl_new_obj(&a, act_name);
    if (!req || !peer || !act) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", peer);
    mg_tl_set(req, "action", act);
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    mg_arena_free(&a);
    return s;
}

static mg_tl_value *build_input_notify_category(mg_arena *a, int category) {
    const char *cname = "inputNotifyUsers";
    if (category == 1) cname = "inputNotifyChats";
    else if (category == 2) cname = "inputNotifyBroadcasts";
    return mg_tl_new_obj(a, cname);
}

static mg_tl_value *build_input_privacy_key(mg_arena *a, int key_kind) {
    const char *cname = "inputPrivacyKeyStatusTimestamp";
    switch (key_kind) {
        case 0: cname = "inputPrivacyKeyStatusTimestamp"; break;
        case 1: cname = "inputPrivacyKeyProfilePhoto"; break;
        case 2: cname = "inputPrivacyKeyPhoneNumber"; break;
        case 3: cname = "inputPrivacyKeyForwards"; break;
        case 4: cname = "inputPrivacyKeyPhoneCall"; break;
        case 5: cname = "inputPrivacyKeyChatInvite"; break;
        case 6: cname = "inputPrivacyKeyAbout"; break;
        case 7: cname = "inputPrivacyKeyAddedByPhone"; break;
        case 8: cname = "inputPrivacyKeyPhoneP2P"; break;
        case 9: cname = "inputPrivacyKeyVoiceMessages"; break;
        case 10: cname = "inputPrivacyKeyBirthday"; break;
        case 11: cname = "inputPrivacyKeySavedMusic"; break;
        case 12: cname = "inputPrivacyKeyStarGiftsAutoSave"; break;
        default: cname = "inputPrivacyKeyStatusTimestamp"; break;
    }
    return mg_tl_new_obj(a, cname);
}

static int tl_is_bool_true(const mg_tl_value *v) {
    return (v && mg_tl_id(v) == MG_TL_ID_boolTrue) ? 1 : 0;
}

static void find_peer_title_and_hash(const mg_tl_value *users, const mg_tl_value *chats,
                                     int64_t peer_id, uint8_t peer_type,
                                     char *out_title, size_t title_cap, int64_t *out_ah) {
    uint32_t i;
    if (out_title && title_cap) out_title[0] = '\0';
    if (out_ah) *out_ah = 0;
    if (peer_id == 0) return;
    if (peer_type == 1 && users) {
        for (i = 0; i < users->u.vec.count; ++i) {
            int64_t uid = 0;
            const mg_tl_value *u = users->u.vec.items[i];
            if (mg_tl_get_i64(u, "id", &uid) == MG_OK && uid == peer_id) {
                if (out_title && title_cap) format_user_title(u, out_title, title_cap);
                if (out_ah) mg_tl_get_i64(u, "access_hash", out_ah);
                return;
            }
        }
    } else if (chats) {
        for (i = 0; i < chats->u.vec.count; ++i) {
            int64_t cid = 0;
            const mg_tl_value *ch = chats->u.vec.items[i];
            if (mg_tl_get_i64(ch, "id", &cid) == MG_OK && cid == peer_id) {
                if (out_title && title_cap) copy_tl_str(ch, "title", out_title, title_cap);
                if (out_ah) mg_tl_get_i64(ch, "access_hash", out_ah);
                return;
            }
        }
    }
}

mg_status mg_client_get_call_log(mg_client *cl, mg_call_log_record *out_items, size_t max_items,
                                 size_t *out_count, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *flt = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t count = 0;

    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || !out_items || max_items == 0) return MG_E_ARG;

    mg_arena_init(&a, 16384u, 2u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.search");
    peer = mg_tl_new_obj(&a, "inputPeerEmpty");
    flt = mg_tl_new_obj(&a, "inputMessagesFilterPhoneCalls");
    if (!req || !peer || !flt) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", peer);
    mg_tl_set_str(&a, req, "q", "");
    mg_tl_set(req, "filter", flt);
    mg_tl_set_i32(&a, req, "min_date", 0);
    mg_tl_set_i32(&a, req, "max_date", 0);
    mg_tl_set_i32(&a, req, "offset_id", 0);
    mg_tl_set_i32(&a, req, "add_offset", 0);
    mg_tl_set_i32(&a, req, "limit", 100);
    mg_tl_set_i32(&a, req, "max_id", 0);
    mg_tl_set_i32(&a, req, "min_id", 0);
    mg_tl_set_i64(&a, req, "hash", 0);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *messages = NULL, *users = NULL, *chats = NULL;
        uint32_t i;
        mg_tl_get_vec(res, "users", &users);
        mg_tl_get_vec(res, "chats", &chats);
        if (mg_tl_get_vec(res, "messages", &messages) == MG_OK && messages) {
            for (i = 0; i < messages->u.vec.count; ++i) {
                const mg_tl_value *m = messages->u.vec.items[i];
                const mg_tl_value *action = NULL, *mp = NULL, *reason = NULL;
                int32_t msg_id = 0, date = 0, duration = 0;
                int64_t pid = 0, ah = 0;
                uint8_t pt = 1u, outgoing = 0u, video = 0u, missed = 0u;
                char title[128];
                mg_call_log_record *rec = NULL;

                if (!m) continue;
                if (mg_tl_get_obj(m, "action", &action) != MG_OK || !action ||
                    mg_tl_id(action) != MG_TL_ID_messageActionPhoneCall) {
                    continue;
                }
                if (mg_tl_get_obj(m, "peer_id", &mp) != MG_OK || !mp) continue;
                pid = extract_peer_id(mp, &pt);
                if (pid == 0) continue;

                mg_tl_get_i32(m, "id", &msg_id);
                mg_tl_get_i32(m, "date", &date);
                outgoing = mg_tl_has(m, "out") ? 1u : 0u;
                mg_tl_get_i32(action, "duration", &duration);
                video = mg_tl_has(action, "video") ? 1u : 0u;
                if (mg_tl_get_obj(action, "reason", &reason) == MG_OK && reason) {
                    uint32_t rid = mg_tl_id(reason);
                    if (rid == MG_TL_ID_phoneCallDiscardReasonMissed ||
                        rid == MG_TL_ID_phoneCallDiscardReasonBusy) {
                        missed = 1u;
                    }
                }
                if (duration == 0 && !outgoing) missed = 1u;

                /* Group consecutive calls with same peer & direction/missed status */
                if (count > 0) {
                    mg_call_log_record *prev = &out_items[count - 1];
                    if (prev->peer_id == pid && prev->outgoing == outgoing && prev->missed == missed &&
                        prev->video == video && prev->msg_id_count < 32u) {
                        if (msg_id > 0) prev->msg_ids[prev->msg_id_count++] = msg_id;
                        continue;
                    }
                }
                if (count >= max_items) continue;

                rec = &out_items[count++];
                memset(rec, 0, sizeof(*rec));
                rec->peer_id = pid;
                rec->peer_type = pt;
                find_peer_title_and_hash(users, chats, pid, pt, title, sizeof(title), &ah);
                rec->access_hash = ah;
                if (title[0]) snprintf(rec->title, sizeof(rec->title), "%s", title);
                else if (cl->store) {
                    mg_dialog_record kd;
                    if (mg_store_get_dialog(cl->store, pid, &kd) == MG_OK) {
                        if (kd.title[0]) snprintf(rec->title, sizeof(rec->title), "%s", kd.title);
                        if (rec->access_hash == 0) rec->access_hash = kd.access_hash;
                    }
                }
                if (!rec->title[0]) snprintf(rec->title, sizeof(rec->title), "User %lld", (long long)pid);
                rec->date = date;
                rec->duration = duration;
                rec->outgoing = outgoing;
                rec->video = video;
                rec->missed = missed;
                if (msg_id > 0) {
                    rec->msg_ids[0] = msg_id;
                    rec->msg_id_count = 1u;
                }
            }
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }

    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_delete_phone_call_history(mg_client *cl, int revoke, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    mg_status s = MG_OK;
    int iter;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 2048u, 64u * 1024u);
    for (iter = 0; iter < 50; ++iter) {
        mg_tl_value *req = NULL, *res = NULL;
        int32_t offset = 0;
        mg_arena_reset(&a);
        req = mg_tl_new_obj(&a, "messages.deletePhoneCallHistory");
        if (!req) { s = MG_E_NOMEM; break; }
        if (revoke) mg_tl_set_flag(req, "revoke");
        s = rpc_with_migrate(cl, &a, req, &res, &err);
        if (s != MG_OK) break;
        if (res && mg_tl_get_i32(res, "offset", &offset) == MG_OK && offset > 0) {
            continue;
        }
        break;
    }

    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_update_profile(mg_client *cl, const char *first_name, const char *last_name,
                                   const char *bio, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 2048u, 64u * 1024u);
    req = mg_tl_new_obj(&a, "account.updateProfile");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    if (first_name) mg_tl_set_str(&a, req, "first_name", first_name);
    if (last_name) mg_tl_set_str(&a, req, "last_name", last_name);
    if (bio) mg_tl_set_str(&a, req, "about", bio);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK) {
        if (first_name) snprintf(cl->session.self_first_name, sizeof(cl->session.self_first_name), "%s", first_name);
        if (last_name) snprintf(cl->session.self_last_name, sizeof(cl->session.self_last_name), "%s", last_name);
        save_mt_state(cl);
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_check_username(mg_client *cl, const char *username, int *out_available,
                                   char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_available) *out_available = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || !username) return MG_E_ARG;

    mg_arena_init(&a, 1024u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "account.checkUsername");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_str(&a, req, "username", username);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK) {
        if (out_available) *out_available = tl_is_bool_true(res);
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_update_username(mg_client *cl, const char *username, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || !username) return MG_E_ARG;

    mg_arena_init(&a, 1024u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "account.updateUsername");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_str(&a, req, "username", username);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK) {
        snprintf(cl->session.self_username, sizeof(cl->session.self_username), "%s", username);
        save_mt_state(cl);
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_blocked(mg_client *cl, mg_dialog_record *out_items, size_t max_items,
                                size_t *out_count, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t count = 0;

    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || !out_items || max_items == 0) return MG_E_ARG;

    mg_arena_init(&a, 8192u, 1024u * 1024u);
    req = mg_tl_new_obj(&a, "contacts.getBlocked");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i32(&a, req, "offset", 0);
    mg_tl_set_i32(&a, req, "limit", (int32_t)(max_items > 100u ? 100u : max_items));

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *blocked = NULL, *users = NULL, *chats = NULL;
        uint32_t i;
        mg_tl_get_vec(res, "users", &users);
        mg_tl_get_vec(res, "chats", &chats);
        if (mg_tl_get_vec(res, "blocked", &blocked) == MG_OK && blocked) {
            for (i = 0; i < blocked->u.vec.count && count < max_items; ++i) {
                const mg_tl_value *pb = blocked->u.vec.items[i];
                const mg_tl_value *peer = NULL;
                mg_dialog_record d;
                if (!pb || mg_tl_get_obj(pb, "peer_id", &peer) != MG_OK || !peer) continue;
                if (fill_dialog_from_peer_entities(cl, peer, users, chats, &d)) {
                    out_items[count++] = d;
                }
            }
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_block_peer(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                               int unblock, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || peer_id == 0) return MG_E_ARG;
    if (access_hash == 0 && cl->store) {
        mg_dialog_record d;
        if (mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) access_hash = d.access_hash;
    }

    mg_arena_init(&a, 2048u, 64u * 1024u);
    req = mg_tl_new_obj(&a, unblock ? "contacts.unblock" : "contacts.block");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !peer) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "id", peer);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_notify_settings(mg_client *cl, int category, int *out_muted,
                                        char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *np = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_muted) *out_muted = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 2048u, 64u * 1024u);
    req = mg_tl_new_obj(&a, "account.getNotifySettings");
    np = build_input_notify_category(&a, category);
    if (!req || !np) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", np);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        int32_t mute_until = 0;
        if (mg_tl_get_i32(res, "mute_until", &mute_until) == MG_OK) {
            if (out_muted) *out_muted = (mute_until > (int32_t)time(NULL)) ? 1 : 0;
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_update_notify_settings(mg_client *cl, int category, int muted,
                                           char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *np = NULL, *settings = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 2048u, 64u * 1024u);
    req = mg_tl_new_obj(&a, "account.updateNotifySettings");
    np = build_input_notify_category(&a, category);
    settings = mg_tl_new_obj(&a, "inputPeerNotifySettings");
    if (!req || !np || !settings) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i32(&a, settings, "mute_until", muted ? 2147483647 : 0);
    mg_tl_set(req, "peer", np);
    mg_tl_set(req, "settings", settings);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_reset_notify_settings(mg_client *cl, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 1024u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "account.resetNotifySettings");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_contact_signup_notify(mg_client *cl, int *out_enabled,
                                              char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_enabled) *out_enabled = 1;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 1024u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "account.getContactSignUpNotification");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        /* TL returns silent Bool: boolTrue means silent (disabled), boolFalse means enabled */
        if (out_enabled) *out_enabled = tl_is_bool_true(res) ? 0 : 1;
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_set_contact_signup_notify(mg_client *cl, int enabled,
                                              char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *silent = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 1024u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "account.setContactSignUpNotification");
    silent = mg_tl_new_obj(&a, enabled ? "boolFalse" : "boolTrue");
    if (!req || !silent) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "silent", silent);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_privacy(mg_client *cl, int key_kind, int *out_rule_kind,
                                char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *key = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_rule_kind) *out_rule_kind = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 4096u, 256u * 1024u);
    req = mg_tl_new_obj(&a, "account.getPrivacy");
    key = build_input_privacy_key(&a, key_kind);
    if (!req || !key) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "key", key);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *rules = NULL;
        int rule = 2; /* default nobody if disallowAll or empty */
        uint32_t i;
        if (mg_tl_get_vec(res, "rules", &rules) == MG_OK && rules) {
            for (i = 0; i < rules->u.vec.count; ++i) {
                uint32_t rid = mg_tl_id(rules->u.vec.items[i]);
                if (rid == MG_TL_ID_privacyValueAllowAll) { rule = 0; break; }
                if (rid == MG_TL_ID_privacyValueAllowContacts) { rule = 1; break; }
                if (rid == MG_TL_ID_privacyValueDisallowAll) { rule = 2; break; }
            }
        }
        if (out_rule_kind) *out_rule_kind = rule;
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_set_privacy(mg_client *cl, int key_kind, int rule_kind,
                                char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *key = NULL, *vec = NULL, *rule = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    const char *rname = "inputPrivacyValueAllowAll";

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    if (rule_kind == 1) rname = "inputPrivacyValueAllowContacts";
    else if (rule_kind == 2) rname = "inputPrivacyValueDisallowAll";

    mg_arena_init(&a, 4096u, 256u * 1024u);
    req = mg_tl_new_obj(&a, "account.setPrivacy");
    key = build_input_privacy_key(&a, key_kind);
    vec = mg_tl_new_vec(&a, 1u);
    rule = mg_tl_new_obj(&a, rname);
    if (!req || !key || !vec || !rule) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_vec_set(vec, 0u, rule);
    mg_tl_set(req, "key", key);
    mg_tl_set(req, "rules", vec);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_global_privacy(mg_client *cl, int *out_archive_and_mute,
                                       char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_archive_and_mute) *out_archive_and_mute = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 2048u, 64u * 1024u);
    req = mg_tl_new_obj(&a, "account.getGlobalPrivacySettings");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        if (out_archive_and_mute) {
            *out_archive_and_mute = mg_tl_has(res, "archive_and_mute_new_noncontact_peers") ? 1 : 0;
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_set_global_privacy(mg_client *cl, int archive_and_mute,
                                       char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *settings = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 2048u, 64u * 1024u);
    req = mg_tl_new_obj(&a, "account.setGlobalPrivacySettings");
    settings = mg_tl_new_obj(&a, "globalPrivacySettings");
    if (!req || !settings) { mg_arena_free(&a); return MG_E_NOMEM; }
    if (archive_and_mute) {
        mg_tl_set_flag(settings, "archive_and_mute_new_noncontact_peers");
    }
    mg_tl_set(req, "settings", settings);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_account_ttl(mg_client *cl, int32_t *out_days, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_days) *out_days = 180;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 1024u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "account.getAccountTTL");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        int32_t days = 180;
        if (mg_tl_get_i32(res, "days", &days) == MG_OK && out_days) *out_days = days;
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_set_account_ttl(mg_client *cl, int32_t days, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *ttl = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || days <= 0) return MG_E_ARG;

    mg_arena_init(&a, 1024u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "account.setAccountTTL");
    ttl = mg_tl_new_obj(&a, "accountDaysTTL");
    if (!req || !ttl) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i32(&a, ttl, "days", days);
    mg_tl_set(req, "ttl", ttl);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_default_history_ttl(mg_client *cl, int32_t *out_period,
                                            char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_period) *out_period = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 1024u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "messages.getDefaultHistoryTTL");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        int32_t period = 0;
        if (mg_tl_get_i32(res, "period", &period) == MG_OK && out_period) *out_period = period;
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_set_default_history_ttl(mg_client *cl, int32_t period,
                                            char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || period < 0) return MG_E_ARG;

    mg_arena_init(&a, 1024u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "messages.setDefaultHistoryTTL");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i32(&a, req, "period", period);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_toggle_dialog_pin(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                      int64_t access_hash, int pinned, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *dp = NULL, *p = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    mg_dialog_record d;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || peer_id == 0) return MG_E_ARG;
    if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        access_hash = d.access_hash;
    }

    mg_arena_init(&a, 2048u, 64u * 1024u);
    req = mg_tl_new_obj(&a, "messages.toggleDialogPin");
    dp = mg_tl_new_obj(&a, "inputDialogPeer");
    p = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !dp || !p) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(dp, "peer", p);
    mg_tl_set(req, "peer", dp);
    if (pinned) mg_tl_set_flag(req, "pinned");

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        d.pinned = pinned ? 1u : 0u;
        mg_store_upsert_dialog(cl->store, &d);
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_mark_dialog_unread(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                       int64_t access_hash, int unread, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *dp = NULL, *p = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    mg_dialog_record d;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || peer_id == 0) return MG_E_ARG;
    if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        access_hash = d.access_hash;
    }

    mg_arena_init(&a, 2048u, 64u * 1024u);
    req = mg_tl_new_obj(&a, "messages.markDialogUnread");
    dp = mg_tl_new_obj(&a, "inputDialogPeer");
    p = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !dp || !p) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(dp, "peer", p);
    mg_tl_set(req, "peer", dp);
    if (unread) mg_tl_set_flag(req, "unread");

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && cl->store) {
        mg_store_mark_read_inbox(cl->store, peer_id, unread ? 1 : 0);
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_delete_history(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                   int64_t access_hash, int revoke, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    mg_status s = MG_OK;
    mg_dialog_record d;
    int iter;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || peer_id == 0) return MG_E_ARG;
    if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        access_hash = d.access_hash;
    }

    mg_arena_init(&a, 2048u, 64u * 1024u);
    for (iter = 0; iter < 50; ++iter) {
        mg_tl_value *req = NULL, *p = NULL, *res = NULL;
        int32_t offset = 0;
        mg_arena_reset(&a);
        req = mg_tl_new_obj(&a, "messages.deleteHistory");
        p = build_input_peer(&a, peer_id, peer_type, access_hash);
        if (!req || !p) { s = MG_E_NOMEM; break; }
        mg_tl_set(req, "peer", p);
        mg_tl_set_i32(&a, req, "max_id", 0);
        if (revoke) mg_tl_set_flag(req, "revoke");
        s = rpc_with_migrate(cl, &a, req, &res, &err);
        if (s != MG_OK) break;
        if (res && mg_tl_get_i32(res, "offset", &offset) == MG_OK && offset > 0) {
            continue;
        }
        break;
    }

    if (s == MG_OK) {
        if (cl->store) mg_store_delete_dialog(cl->store, peer_id);
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

/* Extract the peer id of the first chat/channel in a create* Updates response. */
static int64_t extract_created_peer(const mg_tl_value *res, int *out_type) {
    const mg_tl_value *chats = NULL;
    const mg_tl_value *c = NULL;
    int64_t id = 0;
    int32_t id32 = 0;
    if (out_type) *out_type = 0;
    if (!res) return 0;
    /* Updates carries chats as a vector field. */
    if (mg_tl_get_vec(res, "chats", &chats) != MG_OK || !chats || chats->u.vec.count == 0) return 0;
    c = chats->u.vec.items[0];
    if (!c) return 0;
    if (mg_tl_get_i64(c, "id", &id) != MG_OK) {
        if (mg_tl_get_i32(c, "id", &id32) == MG_OK) id = (int64_t)id32;
        else return 0;
    }
    if (mg_tl_is(c, MG_TL_ID_channel)) {
        if (out_type) *out_type = 3;
    } else if (mg_tl_is(c, MG_TL_ID_chat)) {
        if (out_type) *out_type = 2;
    } else {
        if (out_type) *out_type = 2;
    }
    return id;
}

mg_status mg_client_create_group(mg_client *cl, const int64_t *user_ids, const int64_t *access_hashes,
                                 int count, const char *title, int64_t *out_peer_id,
                                 char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *vec = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    int i;

    if (out_peer_id) *out_peer_id = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || count <= 0 || !user_ids || !title || !title[0]) return MG_E_ARG;

    mg_arena_init(&a, 4096u, 65536u);
    req = mg_tl_new_obj(&a, "messages.createChat");
    vec = mg_tl_new_vec(&a, (uint32_t)count);
    if (!req || !vec) { mg_arena_free(&a); return MG_E_NOMEM; }
    for (i = 0; i < count; ++i) {
        mg_tl_value *iu = mg_tl_new_obj(&a, "inputUser");
        if (!iu) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_set_i64(&a, iu, "user_id", user_ids[i]);
        mg_tl_set_i64(&a, iu, "access_hash", access_hashes ? access_hashes[i] : 0);
        mg_tl_vec_set(vec, (uint32_t)i, iu);
    }
    mg_tl_set(req, "users", vec);
    mg_tl_set_str(&a, req, "title", title);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK) {
        int64_t pid = extract_created_peer(res, NULL);
        if (pid > 0) {
            if (out_peer_id) *out_peer_id = pid;
            if (res) process_updates_tree(cl, res, NULL);
        } else {
            s = MG_E_STATE;
        }
    }
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_create_channel(mg_client *cl, const char *title, const char *about,
                                   int64_t *out_peer_id, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_peer_id) *out_peer_id = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || !title || !title[0]) return MG_E_ARG;

    mg_arena_init(&a, 4096u, 65536u);
    req = mg_tl_new_obj(&a, "channels.createChannel");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_flag(req, "broadcast");
    mg_tl_set_str(&a, req, "title", title);
    mg_tl_set_str(&a, req, "about", about ? about : "");

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK) {
        int64_t pid = extract_created_peer(res, NULL);
        if (pid > 0) {
            if (out_peer_id) *out_peer_id = pid;
            if (res) process_updates_tree(cl, res, NULL);
        } else {
            s = MG_E_STATE;
        }
    }
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

static void copy_tl_flag_if_set(const mg_tl_value *src, mg_tl_value *dst, const char *field) {
    if (src && dst && field && mg_tl_has(src, field)) {
        mg_tl_set_flag(dst, field);
    }
}

static mg_tl_value *clone_input_peer_vec(mg_arena *a, const mg_tl_value *vec) {
    mg_tl_value *out;
    uint32_t i, n;
    if (!a) return NULL;
    n = (vec && vec->kind == MG_TL_V_VEC) ? vec->u.vec.count : 0u;
    out = mg_tl_new_vec(a, n);
    if (!out) return NULL;
    for (i = 0; i < n; ++i) {
        const mg_tl_value *it = vec->u.vec.items[i];
        mg_tl_value *cp = NULL;
        if (it && it->kind == MG_TL_V_OBJ && it->u.obj.ctor) {
            const char *cname = it->u.obj.ctor->name;
            if (strcmp(cname, "inputPeerSelf") == 0) {
                cp = mg_tl_new_obj(a, "inputPeerSelf");
            } else if (strcmp(cname, "inputPeerChat") == 0) {
                int64_t cid = 0;
                mg_tl_get_i64(it, "chat_id", &cid);
                cp = mg_tl_new_obj(a, "inputPeerChat");
                if (cp) mg_tl_set_i64(a, cp, "chat_id", cid);
            } else if (strcmp(cname, "inputPeerUser") == 0) {
                int64_t uid = 0, ah = 0;
                mg_tl_get_i64(it, "user_id", &uid);
                mg_tl_get_i64(it, "access_hash", &ah);
                cp = mg_tl_new_obj(a, "inputPeerUser");
                if (cp) {
                    mg_tl_set_i64(a, cp, "user_id", uid);
                    mg_tl_set_i64(a, cp, "access_hash", ah);
                }
            } else if (strcmp(cname, "inputPeerChannel") == 0) {
                int64_t cid = 0, ah = 0;
                mg_tl_get_i64(it, "channel_id", &cid);
                mg_tl_get_i64(it, "access_hash", &ah);
                cp = mg_tl_new_obj(a, "inputPeerChannel");
                if (cp) {
                    mg_tl_set_i64(a, cp, "channel_id", cid);
                    mg_tl_set_i64(a, cp, "access_hash", ah);
                }
            } else if (strcmp(cname, "inputPeerEmpty") == 0) {
                cp = mg_tl_new_obj(a, "inputPeerEmpty");
            }
        }
        if (!cp) cp = mg_tl_new_obj(a, "inputPeerEmpty");
        if (!cp) return NULL;
        mg_tl_vec_set(out, i, cp);
    }
    return out;
}

static mg_tl_value *clone_text_with_entities(mg_arena *a, const mg_tl_value *src, const char *new_text) {
    mg_tl_value *tw = mg_tl_new_obj(a, "textWithEntities");
    mg_tl_value *ents = NULL;
    if (!tw) return NULL;
    mg_tl_set_str(a, tw, "text", new_text ? new_text : "");
    /* When renaming, existing entity offsets may no longer match; start with empty vector. */
    (void)src;
    ents = mg_tl_new_vec(a, 0u);
    if (!ents) return NULL;
    mg_tl_set(tw, "entities", ents);
    return tw;
}

mg_status mg_client_update_dialog_filter(mg_client *cl, int32_t filter_id, const char *title,
                                         char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    const mg_tl_value *existing = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || filter_id <= 0) return MG_E_ARG;

    mg_arena_init(&a, 8192u, 512u * 1024u);

    if (title && title[0]) {
        /* Fetch existing filters so renaming preserves flags, emoticon, color, and peer lists. */
        mg_tl_value *greq = mg_tl_new_obj(&a, "messages.getDialogFilters");
        mg_tl_value *gres = NULL;
        mg_mt_rpc_error gerr;
        if (greq && rpc_with_migrate(cl, &a, greq, &gres, &gerr) == MG_OK && gres) {
            const mg_tl_value *filters = NULL;
            if (mg_tl_get_vec(gres, "filters", &filters) == MG_OK && filters) {
                uint32_t i;
                for (i = 0; i < filters->u.vec.count; ++i) {
                    const mg_tl_value *f = filters->u.vec.items[i];
                    int32_t fid = 0;
                    if (!f || !f->u.obj.ctor) continue;
                    if (strcmp(f->u.obj.ctor->name, "dialogFilter") != 0 &&
                        strcmp(f->u.obj.ctor->name, "dialogFilterChatlist") != 0) continue;
                    if (mg_tl_get_i32(f, "id", &fid) == MG_OK && fid == filter_id) {
                        existing = f;
                        break;
                    }
                }
            }
        }
    }

    req = mg_tl_new_obj(&a, "messages.updateDialogFilter");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i32(&a, req, "id", filter_id);
    if (title && title[0]) {
        int is_chatlist = (existing && existing->u.obj.ctor &&
                           strcmp(existing->u.obj.ctor->name, "dialogFilterChatlist") == 0);
        mg_tl_value *df = mg_tl_new_obj(&a, is_chatlist ? "dialogFilterChatlist" : "dialogFilter");
        const mg_tl_value *old_title = NULL, *old_pin = NULL, *old_inc = NULL, *old_exc = NULL;
        mg_tl_value *tw = NULL, *pin = NULL, *inc = NULL, *exc = NULL;
        if (!df) { mg_arena_free(&a); return MG_E_NOMEM; }
        if (existing) {
            mg_tl_get_obj(existing, "title", &old_title);
            mg_tl_get_vec(existing, "pinned_peers", &old_pin);
            mg_tl_get_vec(existing, "include_peers", &old_inc);
            mg_tl_get_vec(existing, "exclude_peers", &old_exc);
            if (is_chatlist) {
                copy_tl_flag_if_set(existing, df, "has_my_invites");
            } else {
                copy_tl_flag_if_set(existing, df, "contacts");
                copy_tl_flag_if_set(existing, df, "non_contacts");
                copy_tl_flag_if_set(existing, df, "groups");
                copy_tl_flag_if_set(existing, df, "broadcasts");
                copy_tl_flag_if_set(existing, df, "bots");
                copy_tl_flag_if_set(existing, df, "exclude_muted");
                copy_tl_flag_if_set(existing, df, "exclude_read");
                copy_tl_flag_if_set(existing, df, "exclude_archived");
            }
            copy_tl_flag_if_set(existing, df, "title_noanimate");
            if (mg_tl_has(existing, "emoticon")) {
                char emo[32];
                copy_tl_str(existing, "emoticon", emo, sizeof(emo));
                if (emo[0]) mg_tl_set_str(&a, df, "emoticon", emo);
            }
            if (mg_tl_has(existing, "color")) {
                int32_t color = 0;
                if (mg_tl_get_i32(existing, "color", &color) == MG_OK) {
                    mg_tl_set_i32(&a, df, "color", color);
                }
            }
        }
        tw = clone_text_with_entities(&a, old_title, title);
        pin = clone_input_peer_vec(&a, old_pin);
        inc = clone_input_peer_vec(&a, old_inc);
        if (!is_chatlist) exc = clone_input_peer_vec(&a, old_exc);
        if (!tw || !pin || !inc || (!is_chatlist && !exc)) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_set_i32(&a, df, "id", filter_id);
        mg_tl_set(df, "title", tw);
        mg_tl_set(df, "pinned_peers", pin);
        mg_tl_set(df, "include_peers", inc);
        if (!is_chatlist) mg_tl_set(df, "exclude_peers", exc);
        mg_tl_set(req, "filter", df);
    }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_all_sticker_sets(mg_client *cl, mg_sticker_set_info *out_items, size_t max_items,
                                         size_t *out_count, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t count = 0;

    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || !out_items || max_items == 0) return MG_E_ARG;

    mg_arena_init(&a, 16384u, 2u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.getAllStickers");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, req, "hash", 0);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *sets = NULL;
        uint32_t i;
        if (mg_tl_get_vec(res, "sets", &sets) == MG_OK && sets) {
            for (i = 0; i < sets->u.vec.count && count < max_items; ++i) {
                const mg_tl_value *st = sets->u.vec.items[i];
                mg_sticker_set_info *it = &out_items[count];
                if (!st) continue;
                if (mg_tl_has(st, "masks")) continue;
                memset(it, 0, sizeof(*it));
                mg_tl_get_i64(st, "id", &it->id);
                if (it->id == 0) continue;
                mg_tl_get_i64(st, "access_hash", &it->access_hash);
                copy_tl_str(st, "title", it->title, sizeof(it->title));
                copy_tl_str(st, "short_name", it->short_name, sizeof(it->short_name));
                mg_tl_get_i32(st, "count", &it->count);
                it->animated = mg_tl_has(st, "emojis") ? 1u : 0u;
                count++;
            }
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_sticker_set_docs(mg_client *cl, int64_t set_id, int64_t access_hash,
                                         mg_message_record *out_items, size_t max_items,
                                         size_t *out_count, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *iset = NULL, *res = NULL;
    const mg_tl_value *set = NULL, *docs = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t count = 0;
    uint32_t j;

    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || set_id == 0 || !out_items || max_items == 0) return MG_E_ARG;

    mg_arena_init(&a, 16384u, 4u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.getStickerSet");
    iset = mg_tl_new_obj(&a, "inputStickerSetID");
    if (!req || !iset) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, iset, "id", set_id);
    mg_tl_set_i64(&a, iset, "access_hash", access_hash);
    mg_tl_set(req, "stickerset", iset);
    mg_tl_set_i32(&a, req, "hash", 0);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        if (!(mg_tl_get_obj(res, "set", &set) == MG_OK && set && mg_tl_has(set, "masks"))) {
            if (mg_tl_get_vec(res, "documents", &docs) == MG_OK && docs) {
                for (j = 0; j < docs->u.vec.count && count < max_items; ++j) {
                    mg_message_record rec;
                    const mg_tl_value *doc = docs->u.vec.items[j];
                    memset(&rec, 0, sizeof(rec));
                    extract_document_object(doc, 0, 0, 0, &rec);
                    if (rec.media_type != 4u || rec.doc_id == 0) continue;
                    out_items[count++] = rec;
                }
            }
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return count > 0 ? MG_OK : s;
}

mg_status mg_client_get_saved_gifs(mg_client *cl, mg_message_record *out_items, size_t max_items,
                                   size_t *out_count, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    const mg_tl_value *gifs = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t count = 0;
    uint32_t j;

    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || !out_items || max_items == 0) return MG_E_ARG;

    mg_arena_init(&a, 16384u, 4u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.getSavedGifs");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, req, "hash", 0);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        if (mg_tl_get_vec(res, "gifs", &gifs) == MG_OK && gifs) {
            for (j = 0; j < gifs->u.vec.count && count < max_items; ++j) {
                mg_message_record rec;
                const mg_tl_value *doc = gifs->u.vec.items[j];
                memset(&rec, 0, sizeof(rec));
                extract_document_object(doc, 0, 0, 0, &rec);
                if (rec.doc_id == 0) continue;
                rec.media_type = 5u;
                rec.doc_is_gif = 1u;
                out_items[count++] = rec;
            }
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return count > 0 ? MG_OK : s;
}

mg_status mg_client_get_custom_emoji_docs(mg_client *cl, const int64_t *doc_ids, size_t id_count,
                                          mg_message_record *out_items, size_t max_items,
                                          size_t *out_count, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *vec = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    size_t count = 0;
    size_t n_req = id_count;
    size_t i;

    if (out_count) *out_count = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || !doc_ids || id_count == 0 || !out_items || max_items == 0) return MG_E_ARG;
    if (n_req > 64u) n_req = 64u;

    mg_arena_init(&a, 16384u, 2u * 1024u * 1024u);
    req = mg_tl_new_obj(&a, "messages.getCustomEmojiDocuments");
    vec = mg_tl_new_vec(&a, (uint32_t)n_req);
    if (!req || !vec) { mg_arena_free(&a); return MG_E_NOMEM; }
    for (i = 0; i < n_req; ++i) {
        mg_tl_value *v = mg_tl_new_i64(&a, doc_ids[i]);
        if (!v) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_vec_set(vec, (uint32_t)i, v);
    }
    mg_tl_set(req, "document_id", vec);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res && res->kind == MG_TL_V_VEC) {
        uint32_t j;
        for (j = 0; j < res->u.vec.count && count < max_items; ++j) {
            mg_message_record rec;
            const mg_tl_value *doc = res->u.vec.items[j];
            memset(&rec, 0, sizeof(rec));
            extract_document_object(doc, 0, 0, 0, &rec);
            if (rec.doc_id == 0) continue;
            out_items[count++] = rec;
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    if (out_count) *out_count = count;
    mg_arena_free(&a);
    return count > 0 ? MG_OK : s;
}

mg_status mg_client_uninstall_sticker_set(mg_client *cl, int64_t set_id, int64_t access_hash,
                                          char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *iset = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || set_id == 0) return MG_E_ARG;

    mg_arena_init(&a, 2048u, 64u * 1024u);
    req = mg_tl_new_obj(&a, "messages.uninstallStickerSet");
    iset = mg_tl_new_obj(&a, "inputStickerSetID");
    if (!req || !iset) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, iset, "id", set_id);
    mg_tl_set_i64(&a, iset, "access_hash", access_hash);
    mg_tl_set(req, "stickerset", iset);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_edit_message(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                 int32_t msg_id, const char *text, int no_webpage,
                                 char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *ents = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    mg_dialog_record d;
    char clean_text[2048];
    char ent_str[1024];

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || peer_id == 0 || msg_id <= 0 || !text || !text[0]) return MG_E_ARG;

    if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        access_hash = d.access_hash;
    }

    mg_arena_init(&a, 4096u, 256u * 1024u);
    clean_text[0] = '\0';
    ent_str[0] = '\0';
    ents = parse_markdown_for_send(&a, text, clean_text, sizeof(clean_text), ent_str, sizeof(ent_str));
    req = mg_tl_new_obj(&a, "messages.editMessage");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !peer) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", peer);
    mg_tl_set_i32(&a, req, "id", msg_id);
    mg_tl_set_str(&a, req, "message", clean_text[0] ? clean_text : text);
    if (no_webpage) mg_tl_set_flag(req, "no_webpage");
    if (ents) mg_tl_set(req, "entities", ents);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK) {
        if (res) process_updates_tree(cl, res, &cl->pending_events);
        if (cl->store) {
            mg_message_record rec;
            if (mg_store_get_message(cl->store, peer_id, msg_id, &rec) == MG_OK) {
                snprintf(rec.text, sizeof(rec.text), "%s", clean_text[0] ? clean_text : text);
                snprintf(rec.entities, sizeof(rec.entities), "%s", ent_str);
                mg_store_upsert_message(cl->store, &rec);
                if (mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK && d.top_msg_id == msg_id) {
                    snprintf(d.preview, sizeof(d.preview), "%s", rec.text);
                    mg_store_upsert_dialog(cl->store, &d);
                }
            }
            events_add_peer(&cl->pending_events, peer_id);
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_join_channel(mg_client *cl, int64_t channel_id, int64_t access_hash,
                                 char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *ch = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    mg_dialog_record d;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || channel_id == 0) return MG_E_ARG;

    memset(&d, 0, sizeof(d));
    if (cl->store && mg_store_get_dialog(cl->store, channel_id, &d) == MG_OK) {
        if (access_hash == 0) access_hash = d.access_hash;
    }

    mg_arena_init(&a, 4096u, 256u * 1024u);
    req = mg_tl_new_obj(&a, "channels.joinChannel");
    ch = mg_tl_new_obj(&a, "inputChannel");
    if (!req || !ch) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_i64(&a, ch, "channel_id", channel_id);
    mg_tl_set_i64(&a, ch, "access_hash", access_hash);
    mg_tl_set(req, "channel", ch);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK) {
        if (res && mg_tl_id(res) == MG_TL_ID_messages_chatInviteJoinResultOk) {
            const mg_tl_value *upd = NULL;
            if (mg_tl_get_obj(res, "updates", &upd) == MG_OK && upd) {
                process_updates_tree(cl, upd, &cl->pending_events);
            }
        }
        if (cl->store) {
            if (mg_store_get_dialog(cl->store, channel_id, &d) == MG_OK) {
                d.is_member = 1u;
                mg_store_upsert_dialog(cl->store, &d);
            }
            events_add_peer(&cl->pending_events, channel_id);
        }
    } else if (out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_get_content_settings(mg_client *cl, int *out_sensitive_enabled, int *out_can_change,
                                         char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_sensitive_enabled) *out_sensitive_enabled = 0;
    if (out_can_change) *out_can_change = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 1024u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "account.getContentSettings");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        if (out_sensitive_enabled) *out_sensitive_enabled = mg_tl_has(res, "sensitive_enabled") ? 1 : 0;
        if (out_can_change) *out_can_change = mg_tl_has(res, "sensitive_can_change") ? 1 : 0;
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_set_content_settings(mg_client *cl, int sensitive_enabled,
                                         char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized) return MG_E_ARG;

    mg_arena_init(&a, 1024u, 32u * 1024u);
    req = mg_tl_new_obj(&a, "account.setContentSettings");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    if (sensitive_enabled) mg_tl_set_flag(req, "sensitive_enabled");

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_save_draft(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                               const char *message, int32_t reply_to_msg_id,
                               char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    mg_dialog_record d;
    char kv_key[64];
    const char *msg = message ? message : "";

    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || peer_id == 0) return MG_E_ARG;

    /* Persist locally immediately so drafts are visible offline. */
    if (cl->store) {
        snprintf(kv_key, sizeof(kv_key), "draft:%lld", (long long)peer_id);
        mg_store_set_kv(cl->store, kv_key, msg);
    }

    if (!cl->authorized) return MG_E_STATE;

    if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        access_hash = d.access_hash;
    }

    mg_arena_init(&a, 4096u, 128u * 1024u);
    req = mg_tl_new_obj(&a, "messages.saveDraft");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !peer) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", peer);
    mg_tl_set_str(&a, req, "message", msg);
    if (reply_to_msg_id > 0 && msg[0]) {
        mg_tl_value *r = mg_tl_new_obj(&a, "inputReplyToMessage");
        if (r) {
            mg_tl_set_i32(&a, r, "reply_to_msg_id", reply_to_msg_id);
            mg_tl_set(req, "reply_to", r);
        }
    }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_clear_draft(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                char *out_err, size_t err_cap) {
    return mg_client_save_draft(cl, peer_id, peer_type, access_hash, "", 0, out_err, err_cap);
}

mg_status mg_client_translate_text(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                   int32_t msg_id, const char *text, const char *to_lang,
                                   char *out_text, size_t out_cap,
                                   char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    mg_dialog_record d;

    if (out_text && out_cap) out_text[0] = '\0';
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || !to_lang || !to_lang[0]) return MG_E_ARG;
    if ((peer_id == 0 || msg_id <= 0) && (!text || !text[0])) return MG_E_ARG;

    mg_arena_init(&a, 4096u, 256u * 1024u);
    req = mg_tl_new_obj(&a, "messages.translateText");
    if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set_str(&a, req, "to_lang", to_lang);

    if (peer_id != 0 && msg_id > 0) {
        mg_tl_value *peer = NULL;
        int32_t ids[1];
        if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
            access_hash = d.access_hash;
        }
        peer = build_input_peer(&a, peer_id, peer_type, access_hash);
        if (!peer) { mg_arena_free(&a); return MG_E_NOMEM; }
        ids[0] = msg_id;
        mg_tl_set(req, "peer", peer);
        mg_tl_set_i32_vec(&a, req, "id", ids, 1u);
    } else {
        mg_tl_value *vec = mg_tl_new_vec(&a, 1u);
        mg_tl_value *tw = mg_tl_new_obj(&a, "textWithEntities");
        mg_tl_value *ents = mg_tl_new_vec(&a, 0u);
        if (!vec || !tw || !ents) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_set_str(&a, tw, "text", text);
        mg_tl_set(tw, "entities", ents);
        mg_tl_vec_set(vec, 0u, tw);
        mg_tl_set(req, "text", vec);
    }

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *items = NULL;
        if (mg_tl_get_vec(res, "result", &items) == MG_OK && items && items->u.vec.count > 0) {
            const mg_tl_value *first = items->u.vec.items[0];
            if (first && out_text && out_cap) {
                copy_tl_str(first, "text", out_text, out_cap);
            }
        }
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_transcribe_audio(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                     int32_t msg_id, char *out_text, size_t out_cap,
                                     int *out_pending, int64_t *out_transcription_id,
                                     char *out_err, size_t err_cap) {
    mg_arena a;
    mg_tl_value *req = NULL, *peer = NULL, *res = NULL;
    mg_mt_rpc_error err;
    mg_status s;
    mg_dialog_record d;

    if (out_text && out_cap) out_text[0] = '\0';
    if (out_pending) *out_pending = 0;
    if (out_transcription_id) *out_transcription_id = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || peer_id == 0 || msg_id <= 0) return MG_E_ARG;

    if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        access_hash = d.access_hash;
    }

    mg_arena_init(&a, 2048u, 128u * 1024u);
    req = mg_tl_new_obj(&a, "messages.transcribeAudio");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    if (!req || !peer) { mg_arena_free(&a); return MG_E_NOMEM; }
    mg_tl_set(req, "peer", peer);
    mg_tl_set_i32(&a, req, "msg_id", msg_id);

    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        if (out_text && out_cap) copy_tl_str(res, "text", out_text, out_cap);
        if (out_pending) *out_pending = mg_tl_has(res, "pending") ? 1 : 0;
        if (out_transcription_id) {
            int64_t tid = 0;
            if (mg_tl_get_i64(res, "transcription_id", &tid) == MG_OK) *out_transcription_id = tid;
        }
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_upload_profile_photo(mg_client *cl, const uint8_t *jpeg_data, size_t jpeg_len,
                                         int64_t *out_photo_id, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    mg_tl_value *ifile = NULL, *req = NULL, *res = NULL;
    mg_status s;

    if (out_photo_id) *out_photo_id = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || !jpeg_data || jpeg_len == 0) return MG_E_ARG;

    mg_arena_init(&a, 8192u, 256u * 1024u);
    s = upload_file_bytes(cl, &a, jpeg_data, jpeg_len, "profile.jpg", &ifile, out_err, err_cap);
    if (s == MG_OK && ifile) {
        req = mg_tl_new_obj(&a, "photos.uploadProfilePhoto");
        if (!req) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_set(req, "file", ifile);
        memset(&err, 0, sizeof(err));
        s = rpc_with_migrate(cl, &a, req, &res, &err);
        if (s == MG_OK && res) {
            const mg_tl_value *photo_obj = NULL, *users = NULL;
            int64_t photo_id = 0, access_hash = 0;
            int32_t dc_id = 0;

            if (mg_tl_get_obj(res, "photo", &photo_obj) == MG_OK && photo_obj) {
                mg_tl_get_i64(photo_obj, "id", &photo_id);
                mg_tl_get_i32(photo_obj, "dc_id", &dc_id);
            }
            if (mg_tl_get_vec(res, "users", &users) == MG_OK && users) {
                uint32_t i;
                cache_user_peer_photos(cl, users);
                for (i = 0; i < users->u.vec.count; ++i) {
                    const mg_tl_value *u = users->u.vec.items[i];
                    int64_t uid = 0;
                    if (!u || mg_tl_get_i64(u, "id", &uid) != MG_OK || uid == 0) continue;
                    if (cl->session.self_user_id == 0 || uid == cl->session.self_user_id) {
                        mg_dialog_record tmp;
                        memset(&tmp, 0, sizeof(tmp));
                        dialog_apply_user(u, &tmp, 1);
                        cl->session.self_user_id = uid;
                        copy_tl_str(u, "first_name", cl->session.self_first_name, sizeof(cl->session.self_first_name));
                        copy_tl_str(u, "last_name", cl->session.self_last_name, sizeof(cl->session.self_last_name));
                        extract_username_any(u, cl->session.self_username, sizeof(cl->session.self_username));
                        copy_tl_str(u, "phone", cl->session.self_phone, sizeof(cl->session.self_phone));
                        save_mt_state(cl);
                        if (tmp.avatar_photo_id != 0) photo_id = tmp.avatar_photo_id;
                        if (tmp.avatar_dc_id > 0) dc_id = tmp.avatar_dc_id;
                        if (tmp.access_hash != 0) access_hash = tmp.access_hash;
                        break;
                    }
                }
            }
            if (cl->store && cl->session.self_user_id != 0 && photo_id != 0) {
                mg_dialog_record self_d;
                mg_store_upsert_peer_photo(cl->store, cl->session.self_user_id, 1u,
                                           access_hash, photo_id, dc_id);
                if (mg_store_get_dialog(cl->store, cl->session.self_user_id, &self_d) == MG_OK) {
                    self_d.avatar_photo_id = photo_id;
                    if (dc_id > 0) self_d.avatar_dc_id = dc_id;
                    if (access_hash != 0) self_d.access_hash = access_hash;
                    mg_store_upsert_dialog(cl->store, &self_d);
                }
            }
            if (out_photo_id) *out_photo_id = photo_id;
        } else if (s != MG_OK && out_err && err_cap) {
            snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
        }
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_send_vote(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                              int32_t msg_id, const uint8_t *const *options, const size_t *option_lens,
                              size_t option_count, mg_update_events *out_ev,
                              char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    mg_tl_value *req = NULL, *peer = NULL, *opts_vec = NULL, *res = NULL;
    mg_dialog_record d;
    mg_status s;
    size_t i;

    if (out_ev) memset(out_ev, 0, sizeof(*out_ev));
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || peer_id == 0 || msg_id <= 0) return MG_E_ARG;
    if (option_count > 0u && (!options || !option_lens)) return MG_E_ARG;

    if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        access_hash = d.access_hash;
    }

    mg_arena_init(&a, 4096u, 128u * 1024u);
    req = mg_tl_new_obj(&a, "messages.sendVote");
    peer = build_input_peer(&a, peer_id, peer_type, access_hash);
    opts_vec = mg_tl_new_vec(&a, (uint32_t)option_count);
    if (!req || !peer || !opts_vec) { mg_arena_free(&a); return MG_E_NOMEM; }

    for (i = 0; i < option_count; ++i) {
        mg_tl_value *opt = mg_tl_new_bytes(&a,
                                           options[i] ? options[i] : (const uint8_t *)"",
                                           option_lens[i]);
        if (!opt) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_vec_set(opts_vec, (uint32_t)i, opt);
    }

    mg_tl_set(req, "peer", peer);
    mg_tl_set_i32(&a, req, "msg_id", msg_id);
    mg_tl_set(req, "options", opts_vec);

    memset(&err, 0, sizeof(err));
    cl->active_events = out_ev;
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        process_updates_tree(cl, res, out_ev);
        events_add_peer(out_ev, peer_id);
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    cl->active_events = NULL;
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_import_contacts(mg_client *cl, const mg_input_contact *contacts, size_t count,
                                    mg_dialog_record *out_imported, size_t max_imported,
                                    size_t *out_imported_count, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    mg_tl_value *req = NULL, *vec = NULL, *res = NULL;
    mg_status s;
    size_t i, out_n = 0;

    if (out_imported_count) *out_imported_count = 0;
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || !contacts || count == 0) return MG_E_ARG;

    mg_arena_init(&a, 8192u, 512u * 1024u);
    req = mg_tl_new_obj(&a, "contacts.importContacts");
    vec = mg_tl_new_vec(&a, (uint32_t)count);
    if (!req || !vec) { mg_arena_free(&a); return MG_E_NOMEM; }

    for (i = 0; i < count; ++i) {
        mg_tl_value *ic = mg_tl_new_obj(&a, "inputPhoneContact");
        int64_t cid = contacts[i].client_id != 0 ? contacts[i].client_id : (int64_t)(i + 1u);
        if (!ic) { mg_arena_free(&a); return MG_E_NOMEM; }
        mg_tl_set_i64(&a, ic, "client_id", cid);
        mg_tl_set_str(&a, ic, "phone", contacts[i].phone);
        mg_tl_set_str(&a, ic, "first_name", contacts[i].first_name[0] ? contacts[i].first_name : "Contact");
        mg_tl_set_str(&a, ic, "last_name", contacts[i].last_name);
        mg_tl_vec_set(vec, (uint32_t)i, ic);
    }
    mg_tl_set(req, "contacts", vec);

    memset(&err, 0, sizeof(err));
    s = rpc_with_migrate(cl, &a, req, &res, &err);
    if (s == MG_OK && res) {
        const mg_tl_value *users = NULL;
        if (mg_tl_get_vec(res, "users", &users) == MG_OK && users) {
            uint32_t ui;
            cache_user_peer_photos(cl, users);
            for (ui = 0; ui < users->u.vec.count; ++ui) {
                const mg_tl_value *u = users->u.vec.items[ui];
                int64_t uid = 0;
                mg_dialog_record d;
                if (!u || mg_tl_get_i64(u, "id", &uid) != MG_OK || uid == 0) continue;
                if (uid == cl->session.self_user_id) continue;
                memset(&d, 0, sizeof(d));
                d.peer_id = uid;
                d.peer_type = 1u;
                dialog_apply_user(u, &d, 0);
                if (!d.title[0]) snprintf(d.title, sizeof(d.title), "User %lld", (long long)uid);
                if (cl->store) {
                    mg_dialog_record existing;
                    if (mg_store_get_dialog(cl->store, uid, &existing) == MG_OK) {
                        snprintf(existing.title, sizeof(existing.title), "%s", d.title);
                        snprintf(existing.username, sizeof(existing.username), "%s", d.username);
                        snprintf(existing.phone, sizeof(existing.phone), "%s", d.phone);
                        if (d.access_hash != 0) existing.access_hash = d.access_hash;
                        existing.verified = d.verified;
                        snprintf(existing.status_text, sizeof(existing.status_text), "%s", d.status_text);
                        existing.online = d.online;
                        if (d.avatar_photo_id != 0) existing.avatar_photo_id = d.avatar_photo_id;
                        if (d.avatar_dc_id > 0) existing.avatar_dc_id = d.avatar_dc_id;
                        mg_store_upsert_dialog(cl->store, &existing);
                    }
                }
                if (out_imported && out_n < max_imported) {
                    out_imported[out_n++] = d;
                }
            }
        }
        if (out_imported_count) *out_imported_count = out_n;
    } else if (s != MG_OK && out_err && err_cap) {
        snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
    }
    mg_arena_free(&a);
    return s;
}

mg_status mg_client_send_multi_media(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                     const uint8_t *const *jpeg_datas, const size_t *jpeg_lens, size_t count,
                                     const char *caption, int32_t reply_to_msg_id,
                                     mg_update_events *out_ev, char *out_err, size_t err_cap) {
    mg_arena a;
    mg_mt_rpc_error err;
    mg_tl_value *req = NULL, *peer = NULL, *multi_vec = NULL, *res = NULL;
    mg_dialog_record d;
    mg_status s = MG_OK;
    size_t i;

    if (out_ev) memset(out_ev, 0, sizeof(*out_ev));
    if (out_err && err_cap) out_err[0] = '\0';
    if (!cl || !cl->authorized || peer_id == 0 || !jpeg_datas || !jpeg_lens || count == 0 || count > 10u) {
        return MG_E_ARG;
    }
    for (i = 0; i < count; ++i) {
        if (!jpeg_datas[i] || jpeg_lens[i] == 0) return MG_E_ARG;
    }

    if (access_hash == 0 && cl->store && mg_store_get_dialog(cl->store, peer_id, &d) == MG_OK) {
        access_hash = d.access_hash;
    }

    mg_arena_init(&a, 16384u, 512u * 1024u);
    multi_vec = mg_tl_new_vec(&a, (uint32_t)count);
    if (!multi_vec) { mg_arena_free(&a); return MG_E_NOMEM; }

    for (i = 0; i < count; ++i) {
        char fname[32];
        mg_tl_value *ifile = NULL, *media = NULL, *single = NULL;
        uint64_t rand_id = 0;
        snprintf(fname, sizeof(fname), "photo_%u.jpg", (unsigned)(i + 1u));
        s = upload_file_bytes(cl, &a, jpeg_datas[i], jpeg_lens[i], fname, &ifile, out_err, err_cap);
        if (s != MG_OK || !ifile) {
            if (s == MG_OK) s = MG_E_NOMEM;
            break;
        }
        media = mg_tl_new_obj(&a, "inputMediaUploadedPhoto");
        single = mg_tl_new_obj(&a, "inputSingleMedia");
        if (!media || !single) { s = MG_E_NOMEM; break; }
        mg_tl_set(media, "file", ifile);
        mg_random_u64(&rand_id);
        mg_tl_set(single, "media", media);
        mg_tl_set_i64(&a, single, "random_id", (int64_t)rand_id);
        if (i == 0 && caption && caption[0]) {
            char clean_cap[1024];
            mg_tl_value *ents = parse_markdown_for_send(&a, caption, clean_cap, sizeof(clean_cap), NULL, 0);
            mg_tl_set_str(&a, single, "message", clean_cap[0] ? clean_cap : caption);
            if (ents) mg_tl_set(single, "entities", ents);
        } else {
            mg_tl_set_str(&a, single, "message", "");
        }
        mg_tl_vec_set(multi_vec, (uint32_t)i, single);
    }

    if (s == MG_OK) {
        req = mg_tl_new_obj(&a, "messages.sendMultiMedia");
        peer = build_input_peer(&a, peer_id, peer_type, access_hash);
        if (!req || !peer) {
            mg_arena_free(&a);
            return MG_E_NOMEM;
        }
        mg_tl_set(req, "peer", peer);
        mg_tl_set(req, "multi_media", multi_vec);
        if (reply_to_msg_id > 0) {
            mg_tl_value *r = mg_tl_new_obj(&a, "inputReplyToMessage");
            if (r) {
                mg_tl_set_i32(&a, r, "reply_to_msg_id", reply_to_msg_id);
                mg_tl_set(req, "reply_to", r);
            }
        }
        memset(&err, 0, sizeof(err));
        cl->active_events = out_ev;
        s = rpc_with_migrate(cl, &a, req, &res, &err);
        if (s == MG_OK && res) {
            process_updates_tree(cl, res, out_ev);
            events_add_peer(out_ev, peer_id);
        } else if (s != MG_OK && out_err && err_cap) {
            snprintf(out_err, err_cap, "%s", err.error_message[0] ? err.error_message : mg_status_str(s));
        }
        cl->active_events = NULL;
    }

    mg_arena_free(&a);
    return s;
}

void mg_client_disconnect_all(mg_client *cl) {
    int i, k;
    if (!cl) return;
    if (cl->mt) {
        mg_mt_client_disconnect(cl->mt);
    }
    pthread_mutex_lock(&cl->media_mu);
    for (i = 0; i < 6; ++i) {
        if (cl->media_mt[i]) mg_mt_client_disconnect(cl->media_mt[i]);
        for (k = 0; k < 2; ++k) {
            if (cl->video_mt[k][i]) mg_mt_client_disconnect(cl->video_mt[k][i]);
        }
        for (k = 0; k < 4; ++k) {
            if (cl->thumb_mt[k][i]) mg_mt_client_disconnect(cl->thumb_mt[k][i]);
        }
    }
    pthread_mutex_unlock(&cl->media_mu);
}

void mg_client_logout(mg_client *cl) {
    int i;
    if (!cl) return;
    /* Best-effort remote logout only if already connected and allowed by version gate;
       ignore errors so local logout always finishes. */
    if (cl->authorized && cl->mt && mg_mt_client_is_connected(cl->mt) && mg_version_gate_is_mtproto_allowed()) {
        mg_arena a;
        mg_tl_value *req = NULL, *res = NULL;
        mg_mt_rpc_error err;
        mg_arena_init(&a, 1024u, 32u * 1024u);
        req = mg_tl_new_obj(&a, "auth.logOut");
        if (req) {
            pthread_mutex_lock(&cl->rpc_mu);
            (void)mg_mt_client_rpc(cl->mt, &a, req, &res, &err);
            pthread_mutex_unlock(&cl->rpc_mu);
        }
        mg_arena_free(&a);
    }
    cl->authorized = 0;
    cl->pts = cl->qts = cl->upd_date = cl->seq = 0;
    memset(&cl->session, 0, sizeof(cl->session));
    cl->session.dc_id = 2;
    if (cl->mt) mg_mt_client_disconnect(cl->mt);
    for (i = 0; i < 6; ++i) {
        int k;
        if (cl->media_mt[i]) {
            mg_mt_client_free(cl->media_mt[i]);
            cl->media_mt[i] = NULL;
        }
        for (k = 0; k < 2; ++k) {
            if (cl->video_mt[k][i]) {
                mg_mt_client_free(cl->video_mt[k][i]);
                cl->video_mt[k][i] = NULL;
            }
        }
        for (k = 0; k < 4; ++k) {
            if (cl->thumb_mt[k][i]) {
                mg_mt_client_free(cl->thumb_mt[k][i]);
                cl->thumb_mt[k][i] = NULL;
            }
        }
    }
    if (cl->store) mg_store_clear_session(cl->store);
}
