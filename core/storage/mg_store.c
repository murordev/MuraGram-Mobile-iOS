#include "mg_store.h"
#include "mg_crypto.h"
#include "mg_endian.h"
#include "mg_random.h"

#include <pthread.h>
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define MG_SESSION_MAGIC 0x4d475331u /* "MGS1" */

struct mg_store {
    sqlite3 *db;
    pthread_mutex_t mu;
    int tx_depth;
    char session_path[512];
    uint8_t device_key[32];
};

static mg_status init_schema(sqlite3 *db) {
    static const char *pragmas =
        "PRAGMA journal_mode=WAL;"
        "PRAGMA synchronous=NORMAL;"
        "PRAGMA journal_size_limit=1048576;"
        "PRAGMA temp_store=MEMORY;"
        "PRAGMA cache_size=-2000;";
    static const char *ddl =
        "CREATE TABLE IF NOT EXISTS dialogs ("
        "  peer_id INTEGER PRIMARY KEY,"
        "  peer_type INTEGER NOT NULL,"
        "  access_hash INTEGER NOT NULL DEFAULT 0,"
        "  title TEXT NOT NULL,"
        "  username TEXT NOT NULL DEFAULT '',"
        "  phone TEXT NOT NULL DEFAULT '',"
        "  status_text TEXT NOT NULL DEFAULT '',"
        "  preview TEXT NOT NULL DEFAULT '',"
        "  date INTEGER NOT NULL DEFAULT 0,"
        "  unread_count INTEGER NOT NULL DEFAULT 0,"
        "  top_msg_id INTEGER NOT NULL DEFAULT 0,"
        "  pinned INTEGER NOT NULL DEFAULT 0,"
        "  muted INTEGER NOT NULL DEFAULT 0,"
        "  verified INTEGER NOT NULL DEFAULT 0,"
        "  online INTEGER NOT NULL DEFAULT 0,"
        "  is_megagroup INTEGER NOT NULL DEFAULT 0,"
        "  is_broadcast INTEGER NOT NULL DEFAULT 0,"
        "  is_member INTEGER NOT NULL DEFAULT 0,"
        "  last_outgoing INTEGER NOT NULL DEFAULT 0,"
        "  participants_count INTEGER NOT NULL DEFAULT 0,"
        "  last_sender TEXT NOT NULL DEFAULT '',"
        "  avatar_photo_id INTEGER NOT NULL DEFAULT 0,"
        "  avatar_dc_id INTEGER NOT NULL DEFAULT 0,"
        "  read_outbox_max_id INTEGER NOT NULL DEFAULT 0,"
        "  folder_id INTEGER NOT NULL DEFAULT 0"
        ");"
        "CREATE INDEX IF NOT EXISTS idx_dialogs_order ON dialogs(pinned DESC, date DESC);"
        "CREATE TABLE IF NOT EXISTS messages ("
        "  peer_id INTEGER NOT NULL,"
        "  msg_id INTEGER NOT NULL,"
        "  from_id INTEGER NOT NULL DEFAULT 0,"
        "  sender_name TEXT NOT NULL DEFAULT '',"
        "  text TEXT NOT NULL DEFAULT '',"
        "  date INTEGER NOT NULL DEFAULT 0,"
        "  outgoing INTEGER NOT NULL DEFAULT 0,"
        "  read_outbox INTEGER NOT NULL DEFAULT 0,"
        "  reply_to_msg_id INTEGER NOT NULL DEFAULT 0,"
        "  reply_preview TEXT NOT NULL DEFAULT '',"
        "  media_type INTEGER NOT NULL DEFAULT 0,"
        "  photo_id INTEGER NOT NULL DEFAULT 0,"
        "  photo_access_hash INTEGER NOT NULL DEFAULT 0,"
        "  photo_dc_id INTEGER NOT NULL DEFAULT 0,"
        "  photo_file_ref BLOB,"
        "  photo_thumb_type TEXT NOT NULL DEFAULT '',"
        "  photo_w INTEGER NOT NULL DEFAULT 0,"
        "  photo_h INTEGER NOT NULL DEFAULT 0,"
        "  doc_id INTEGER NOT NULL DEFAULT 0,"
        "  doc_access_hash INTEGER NOT NULL DEFAULT 0,"
        "  doc_dc_id INTEGER NOT NULL DEFAULT 0,"
        "  doc_file_ref BLOB,"
        "  doc_size INTEGER NOT NULL DEFAULT 0,"
        "  doc_mime TEXT NOT NULL DEFAULT '',"
        "  doc_file_name TEXT NOT NULL DEFAULT '',"
        "  doc_w INTEGER NOT NULL DEFAULT 0,"
        "  doc_h INTEGER NOT NULL DEFAULT 0,"
        "  doc_duration INTEGER NOT NULL DEFAULT 0,"
        "  doc_thumb_type TEXT NOT NULL DEFAULT '',"
        "  doc_is_sticker INTEGER NOT NULL DEFAULT 0,"
        "  doc_is_gif INTEGER NOT NULL DEFAULT 0,"
        "  doc_is_voice INTEGER NOT NULL DEFAULT 0,"
        "  doc_is_round INTEGER NOT NULL DEFAULT 0,"
        "  doc_sticker_alt TEXT NOT NULL DEFAULT '',"
        "  entities TEXT NOT NULL DEFAULT '',"
        "  grouped_id INTEGER NOT NULL DEFAULT 0,"
        "  reply_markup TEXT NOT NULL DEFAULT '',"
        "  doc_waveform BLOB,"
        "  media_unread INTEGER NOT NULL DEFAULT 0,"
        "  fwd_from_id INTEGER NOT NULL DEFAULT 0,"
        "  fwd_from_type INTEGER NOT NULL DEFAULT 0,"
        "  fwd_channel_post INTEGER NOT NULL DEFAULT 0,"
        "  fwd_from_name TEXT NOT NULL DEFAULT '',"
        "  stripped_thumb BLOB,"
        "  reactions TEXT NOT NULL DEFAULT '',"
        "  service TEXT NOT NULL DEFAULT '',"
        "  PRIMARY KEY (peer_id, msg_id)"
        ");"
        "CREATE TABLE IF NOT EXISTS kv ("
        "  k TEXT PRIMARY KEY,"
        "  v TEXT NOT NULL"
        ");"
        "CREATE TABLE IF NOT EXISTS peer_photos ("
        "  peer_id INTEGER PRIMARY KEY,"
        "  peer_type INTEGER NOT NULL DEFAULT 1,"
        "  access_hash INTEGER NOT NULL DEFAULT 0,"
        "  photo_id INTEGER NOT NULL DEFAULT 0,"
        "  dc_id INTEGER NOT NULL DEFAULT 0"
        ");";

    if (sqlite3_exec(db, pragmas, NULL, NULL, NULL) != SQLITE_OK) return MG_E_IO;
    if (sqlite3_exec(db, ddl, NULL, NULL, NULL) != SQLITE_OK) return MG_E_IO;
    /* Lightweight idempotent migrations for existing installs */
    sqlite3_exec(db, "ALTER TABLE dialogs ADD COLUMN phone TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE dialogs ADD COLUMN status_text TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE dialogs ADD COLUMN is_megagroup INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE dialogs ADD COLUMN is_broadcast INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE dialogs ADD COLUMN is_member INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE dialogs ADD COLUMN last_outgoing INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE dialogs ADD COLUMN participants_count INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE dialogs ADD COLUMN last_sender TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE dialogs ADD COLUMN avatar_photo_id INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE dialogs ADD COLUMN avatar_dc_id INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE dialogs ADD COLUMN read_outbox_max_id INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE dialogs ADD COLUMN folder_id INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN media_type INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN photo_id INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN photo_access_hash INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN photo_dc_id INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN photo_file_ref BLOB;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN photo_thumb_type TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN photo_w INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN photo_h INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_id INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_access_hash INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_dc_id INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_file_ref BLOB;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_size INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_mime TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_file_name TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_w INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_h INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_duration INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_thumb_type TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_is_sticker INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_is_gif INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_is_voice INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_is_round INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_sticker_alt TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN entities TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN grouped_id INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN reply_markup TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN doc_waveform BLOB;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN media_unread INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN fwd_from_id INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN fwd_from_type INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN fwd_channel_post INTEGER NOT NULL DEFAULT 0;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN fwd_from_name TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN stripped_thumb BLOB;", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN reactions TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "ALTER TABLE messages ADD COLUMN service TEXT NOT NULL DEFAULT '';", NULL, NULL, NULL);
    sqlite3_exec(db, "CREATE INDEX IF NOT EXISTS idx_messages_peer_date ON messages(peer_id, date DESC);", NULL, NULL, NULL);
    sqlite3_exec(db, "CREATE INDEX IF NOT EXISTS idx_messages_peer_msg_id ON messages(peer_id, msg_id DESC);", NULL, NULL, NULL);
    sqlite3_exec(db, "CREATE INDEX IF NOT EXISTS idx_dialogs_pinned_date ON dialogs(pinned DESC, date DESC);", NULL, NULL, NULL);
    sqlite3_exec(db, "DELETE FROM messages WHERE msg_id <= 0 OR date <= 0 OR (media_type = 0 AND text = '' AND fwd_from_name = '' AND reply_to_msg_id = 0 AND service = '');", NULL, NULL, NULL);
    return MG_OK;
}

mg_store *mg_store_open(const char *db_path, const char *session_path, const uint8_t device_key[32]) {
    mg_store *s;
    pthread_mutexattr_t attr;
    if (!db_path || !session_path || !device_key) return NULL;
    s = (mg_store *)calloc(1, sizeof(*s));
    if (!s) return NULL;
    pthread_mutexattr_init(&attr);
    pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&s->mu, &attr);
    pthread_mutexattr_destroy(&attr);
    snprintf(s->session_path, sizeof(s->session_path), "%s", session_path);
    memcpy(s->device_key, device_key, 32u);
    if (sqlite3_open_v2(db_path, &s->db,
                        SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
                        NULL) != SQLITE_OK) {
        if (s->db) sqlite3_close(s->db);
        pthread_mutex_destroy(&s->mu);
        free(s);
        return NULL;
    }
    sqlite3_busy_timeout(s->db, 3000);
    chmod(db_path, 0600);
    if (init_schema(s->db) != MG_OK) {
        sqlite3_close(s->db);
        pthread_mutex_destroy(&s->mu);
        free(s);
        return NULL;
    }
    return s;
}

void mg_store_close(mg_store *s) {
    if (!s) return;
    pthread_mutex_lock(&s->mu);
    if (s->db) {
        sqlite3_close(s->db);
        s->db = NULL;
    }
    pthread_mutex_unlock(&s->mu);
    pthread_mutex_destroy(&s->mu);
    mg_secure_zero(s->device_key, sizeof(s->device_key));
    free(s);
}

mg_status mg_store_save_session(mg_store *s, const mg_session_blob *blob) {
    uint8_t header[16];
    uint8_t *ct;
    uint8_t tag[MG_POLY1305_TAG_LEN];
    FILE *f;
    mg_status st;

    if (!s || !blob) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    mg_put_u32le(header, MG_SESSION_MAGIC);
    st = mg_random_bytes(header + 4u, MG_CHACHA_NONCE_LEN);
    if (st != MG_OK) { pthread_mutex_unlock(&s->mu); return st; }

    ct = (uint8_t *)malloc(sizeof(*blob));
    if (!ct) { pthread_mutex_unlock(&s->mu); return MG_E_NOMEM; }
    st = mg_chacha20poly1305_seal(s->device_key, header + 4u,
                                  header, 4u,
                                  (const uint8_t *)blob, sizeof(*blob),
                                  ct, tag);
    if (st != MG_OK) { free(ct); pthread_mutex_unlock(&s->mu); return st; }

    f = fopen(s->session_path, "wb");
    if (!f) { free(ct); pthread_mutex_unlock(&s->mu); return MG_E_IO; }
    if (fwrite(header, 1, sizeof(header), f) != sizeof(header) ||
        fwrite(ct, 1, sizeof(*blob), f) != sizeof(*blob) ||
        fwrite(tag, 1, sizeof(tag), f) != sizeof(tag)) {
        fclose(f);
        free(ct);
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    fclose(f);
    chmod(s->session_path, 0600);
    mg_secure_zero(ct, sizeof(*blob));
    mg_secure_zero(header, sizeof(header));
    mg_secure_zero(tag, sizeof(tag));
    free(ct);
    pthread_mutex_unlock(&s->mu);
    return MG_OK;
}

mg_status mg_store_load_session(mg_store *s, mg_session_blob *out_blob) {
    uint8_t header[16], tag[MG_POLY1305_TAG_LEN];
    uint8_t *ct;
    FILE *f;
    mg_status st;

    if (!s || !out_blob) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    f = fopen(s->session_path, "rb");
    if (!f) { pthread_mutex_unlock(&s->mu); return MG_E_NOTFOUND; }
    ct = (uint8_t *)malloc(sizeof(*out_blob));
    if (!ct) { fclose(f); pthread_mutex_unlock(&s->mu); return MG_E_NOMEM; }

    if (fread(header, 1, sizeof(header), f) != sizeof(header) ||
        fread(ct, 1, sizeof(*out_blob), f) != sizeof(*out_blob) ||
        fread(tag, 1, sizeof(tag), f) != sizeof(tag)) {
        fclose(f);
        free(ct);
        pthread_mutex_unlock(&s->mu);
        return MG_E_FORMAT;
    }
    fclose(f);
    if (mg_get_u32le(header) != MG_SESSION_MAGIC) {
        free(ct);
        pthread_mutex_unlock(&s->mu);
        return MG_E_FORMAT;
    }
    st = mg_chacha20poly1305_open(s->device_key, header + 4u,
                                  header, 4u,
                                  ct, sizeof(*out_blob),
                                  (uint8_t *)out_blob, tag);
    free(ct);
    pthread_mutex_unlock(&s->mu);
    return st;
}

mg_status mg_store_clear_session(mg_store *s) {
    if (!s) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    remove(s->session_path);
    pthread_mutex_unlock(&s->mu);
    return MG_OK;
}

mg_status mg_store_clear_dialogs(mg_store *s) {
    int rc;
    if (!s || !s->db) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    rc = sqlite3_exec(s->db, "DELETE FROM dialogs;", NULL, NULL, NULL);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_OK) ? MG_OK : MG_E_IO;
}

mg_status mg_store_clear_cache(mg_store *s) {
    int rc;
    if (!s || !s->db) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    rc = sqlite3_exec(s->db, "DELETE FROM dialogs; DELETE FROM messages;", NULL, NULL, NULL);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_OK) ? MG_OK : MG_E_IO;
}

mg_status mg_store_begin(mg_store *s) {
    if (!s || !s->db) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_exec(s->db, "BEGIN IMMEDIATE;", NULL, NULL, NULL) == SQLITE_OK) {
        s->tx_depth++;
        return MG_OK;
    }
    pthread_mutex_unlock(&s->mu);
    return MG_E_IO;
}

mg_status mg_store_commit(mg_store *s) {
    int rc;
    if (!s || !s->db) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    rc = sqlite3_exec(s->db, "COMMIT;", NULL, NULL, NULL);
    if (s->tx_depth > 0) {
        s->tx_depth--;
        pthread_mutex_unlock(&s->mu);
    }
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_OK) ? MG_OK : MG_E_IO;
}

mg_status mg_store_upsert_dialog(mg_store *s, const mg_dialog_record *d) {
    static const char *sql =
        "INSERT OR REPLACE INTO dialogs "
        "(peer_id, peer_type, access_hash, title, username, phone, status_text, preview, date, unread_count, top_msg_id, pinned, muted, verified, online, is_megagroup, is_broadcast, is_member, last_outgoing, participants_count, last_sender, avatar_photo_id, avatar_dc_id, read_outbox_max_id, folder_id) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db || !d) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int64(stmt, 1, d->peer_id);
    sqlite3_bind_int(stmt, 2, d->peer_type);
    sqlite3_bind_int64(stmt, 3, d->access_hash);
    sqlite3_bind_text(stmt, 4, d->title, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 5, d->username, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 6, d->phone, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 7, d->status_text, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 8, d->preview, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int(stmt, 9, d->date);
    sqlite3_bind_int(stmt, 10, d->unread_count);
    sqlite3_bind_int(stmt, 11, d->top_msg_id);
    sqlite3_bind_int(stmt, 12, d->pinned);
    sqlite3_bind_int(stmt, 13, d->muted);
    sqlite3_bind_int(stmt, 14, d->verified);
    sqlite3_bind_int(stmt, 15, d->online);
    sqlite3_bind_int(stmt, 16, d->is_megagroup);
    sqlite3_bind_int(stmt, 17, d->is_broadcast);
    sqlite3_bind_int(stmt, 18, d->is_member);
    sqlite3_bind_int(stmt, 19, d->last_outgoing);
    sqlite3_bind_int(stmt, 20, d->participants_count);
    sqlite3_bind_text(stmt, 21, d->last_sender, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(stmt, 22, d->avatar_photo_id);
    sqlite3_bind_int(stmt, 23, d->avatar_dc_id);
    sqlite3_bind_int(stmt, 24, d->read_outbox_max_id);
    sqlite3_bind_int(stmt, 25, d->folder_id);
    rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_DONE) ? MG_OK : MG_E_IO;
}

mg_status mg_store_get_dialog(mg_store *s, int64_t peer_id, mg_dialog_record *out_d) {
    static const char *sql =
        "SELECT peer_id, peer_type, access_hash, title, username, phone, status_text, preview, date, unread_count, top_msg_id, pinned, muted, verified, online, is_megagroup, is_broadcast, is_member, last_outgoing, participants_count, last_sender, avatar_photo_id, avatar_dc_id, read_outbox_max_id, folder_id "
        "FROM dialogs WHERE peer_id = ? LIMIT 1;";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db || !out_d) return MG_E_ARG;
    memset(out_d, 0, sizeof(*out_d));
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int64(stmt, 1, peer_id);
    rc = sqlite3_step(stmt);
    if (rc == SQLITE_ROW) {
        const unsigned char *t;
        out_d->peer_id = sqlite3_column_int64(stmt, 0);
        out_d->peer_type = (uint8_t)sqlite3_column_int(stmt, 1);
        out_d->access_hash = sqlite3_column_int64(stmt, 2);
        t = sqlite3_column_text(stmt, 3); if (t) snprintf(out_d->title, sizeof(out_d->title), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 4); if (t) snprintf(out_d->username, sizeof(out_d->username), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 5); if (t) snprintf(out_d->phone, sizeof(out_d->phone), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 6); if (t) snprintf(out_d->status_text, sizeof(out_d->status_text), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 7); if (t) snprintf(out_d->preview, sizeof(out_d->preview), "%s", (const char *)t);
        out_d->date = sqlite3_column_int(stmt, 8);
        out_d->unread_count = sqlite3_column_int(stmt, 9);
        out_d->top_msg_id = sqlite3_column_int(stmt, 10);
        out_d->pinned = (uint8_t)sqlite3_column_int(stmt, 11);
        out_d->muted = (uint8_t)sqlite3_column_int(stmt, 12);
        out_d->verified = (uint8_t)sqlite3_column_int(stmt, 13);
        out_d->online = (uint8_t)sqlite3_column_int(stmt, 14);
        out_d->is_megagroup = (uint8_t)sqlite3_column_int(stmt, 15);
        out_d->is_broadcast = (uint8_t)sqlite3_column_int(stmt, 16);
        out_d->is_member = (uint8_t)sqlite3_column_int(stmt, 17);
        out_d->last_outgoing = (uint8_t)sqlite3_column_int(stmt, 18);
        out_d->participants_count = sqlite3_column_int(stmt, 19);
        t = sqlite3_column_text(stmt, 20); if (t) snprintf(out_d->last_sender, sizeof(out_d->last_sender), "%s", (const char *)t);
        out_d->avatar_photo_id = sqlite3_column_int64(stmt, 21);
        out_d->avatar_dc_id = sqlite3_column_int(stmt, 22);
        out_d->read_outbox_max_id = sqlite3_column_int(stmt, 23);
        out_d->folder_id = sqlite3_column_int(stmt, 24);
        sqlite3_finalize(stmt);
        pthread_mutex_unlock(&s->mu);
        return MG_OK;
    }
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return MG_E_NOTFOUND;
}

mg_status mg_store_list_dialogs(mg_store *s, mg_dialog_record *out_items, size_t max_items, size_t *out_count) {
    static const char *sql =
        "SELECT peer_id, peer_type, access_hash, title, username, phone, status_text, preview, date, unread_count, top_msg_id, pinned, muted, verified, online, is_megagroup, is_broadcast, is_member, last_outgoing, participants_count, last_sender, avatar_photo_id, avatar_dc_id, read_outbox_max_id, folder_id "
        "FROM dialogs ORDER BY pinned DESC, date DESC LIMIT ?;";
    sqlite3_stmt *stmt = NULL;
    size_t count = 0;
    if (out_count) *out_count = 0;
    if (!s || !s->db || !out_items || max_items == 0) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int(stmt, 1, (int)max_items);
    while (sqlite3_step(stmt) == SQLITE_ROW && count < max_items) {
        mg_dialog_record *d = &out_items[count++];
        const unsigned char *t;
        memset(d, 0, sizeof(*d));
        d->peer_id = sqlite3_column_int64(stmt, 0);
        d->peer_type = (uint8_t)sqlite3_column_int(stmt, 1);
        d->access_hash = sqlite3_column_int64(stmt, 2);
        t = sqlite3_column_text(stmt, 3);
        if (t) snprintf(d->title, sizeof(d->title), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 4);
        if (t) snprintf(d->username, sizeof(d->username), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 5);
        if (t) snprintf(d->phone, sizeof(d->phone), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 6);
        if (t) snprintf(d->status_text, sizeof(d->status_text), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 7);
        if (t) snprintf(d->preview, sizeof(d->preview), "%s", (const char *)t);
        d->date = sqlite3_column_int(stmt, 8);
        d->unread_count = sqlite3_column_int(stmt, 9);
        d->top_msg_id = sqlite3_column_int(stmt, 10);
        d->pinned = (uint8_t)sqlite3_column_int(stmt, 11);
        d->muted = (uint8_t)sqlite3_column_int(stmt, 12);
        d->verified = (uint8_t)sqlite3_column_int(stmt, 13);
        d->online = (uint8_t)sqlite3_column_int(stmt, 14);
        d->is_megagroup = (uint8_t)sqlite3_column_int(stmt, 15);
        d->is_broadcast = (uint8_t)sqlite3_column_int(stmt, 16);
        d->is_member = (uint8_t)sqlite3_column_int(stmt, 17);
        d->last_outgoing = (uint8_t)sqlite3_column_int(stmt, 18);
        d->participants_count = sqlite3_column_int(stmt, 19);
        t = sqlite3_column_text(stmt, 20);
        if (t) snprintf(d->last_sender, sizeof(d->last_sender), "%s", (const char *)t);
        d->avatar_photo_id = sqlite3_column_int64(stmt, 21);
        d->avatar_dc_id = sqlite3_column_int(stmt, 22);
        d->read_outbox_max_id = sqlite3_column_int(stmt, 23);
        d->folder_id = sqlite3_column_int(stmt, 24);
    }
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    if (out_count) *out_count = count;
    return MG_OK;
}

mg_status mg_store_delete_dialog(mg_store *s, int64_t peer_id) {
    static const char *sql = "DELETE FROM dialogs WHERE peer_id = ?;";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db || peer_id == 0) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int64(stmt, 1, peer_id);
    rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_DONE) ? MG_OK : MG_E_IO;
}

mg_status mg_store_upsert_message(mg_store *s, const mg_message_record *m) {
    static const char *sql =
        "INSERT OR REPLACE INTO messages "
        "(peer_id, msg_id, from_id, sender_name, text, date, outgoing, read_outbox, reply_to_msg_id, reply_preview, "
        " media_type, photo_id, photo_access_hash, photo_dc_id, photo_file_ref, photo_thumb_type, photo_w, photo_h, "
        " doc_id, doc_access_hash, doc_dc_id, doc_file_ref, doc_size, doc_mime, doc_file_name, doc_w, doc_h, "
        " doc_duration, doc_thumb_type, doc_is_sticker, doc_is_gif, doc_is_voice, doc_is_round, doc_sticker_alt, entities, grouped_id, reply_markup, doc_waveform, media_unread, "
        " fwd_from_id, fwd_from_type, fwd_channel_post, fwd_from_name, stripped_thumb, reactions, service) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db || !m) return MG_E_ARG;
    if (m->msg_id <= 0 || m->date <= 0) return MG_OK;
    if (m->media_type == 0 && m->text[0] == '\0' && m->fwd_from_name[0] == '\0' && m->reply_to_msg_id == 0 && m->service[0] == '\0') {
        return MG_OK;
    }
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int64(stmt, 1, m->peer_id);
    sqlite3_bind_int(stmt, 2, m->msg_id);
    sqlite3_bind_int64(stmt, 3, m->from_id);
    sqlite3_bind_text(stmt, 4, m->sender_name, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 5, m->text, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int(stmt, 6, m->date);
    sqlite3_bind_int(stmt, 7, m->outgoing);
    sqlite3_bind_int(stmt, 8, m->read_outbox);
    sqlite3_bind_int(stmt, 9, m->reply_to_msg_id);
    sqlite3_bind_text(stmt, 10, m->reply_preview, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int(stmt, 11, m->media_type);
    sqlite3_bind_int64(stmt, 12, m->photo_id);
    sqlite3_bind_int64(stmt, 13, m->photo_access_hash);
    sqlite3_bind_int(stmt, 14, m->photo_dc_id);
    if (m->photo_file_ref_len > 0) sqlite3_bind_blob(stmt, 15, m->photo_file_ref, m->photo_file_ref_len, SQLITE_TRANSIENT);
    else sqlite3_bind_null(stmt, 15);
    sqlite3_bind_text(stmt, 16, m->photo_thumb_type, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int(stmt, 17, m->photo_w);
    sqlite3_bind_int(stmt, 18, m->photo_h);
    sqlite3_bind_int64(stmt, 19, m->doc_id);
    sqlite3_bind_int64(stmt, 20, m->doc_access_hash);
    sqlite3_bind_int(stmt, 21, m->doc_dc_id);
    if (m->doc_file_ref_len > 0) sqlite3_bind_blob(stmt, 22, m->doc_file_ref, m->doc_file_ref_len, SQLITE_TRANSIENT);
    else sqlite3_bind_null(stmt, 22);
    sqlite3_bind_int(stmt, 23, m->doc_size);
    sqlite3_bind_text(stmt, 24, m->doc_mime, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 25, m->doc_file_name, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int(stmt, 26, m->doc_w);
    sqlite3_bind_int(stmt, 27, m->doc_h);
    sqlite3_bind_int(stmt, 28, m->doc_duration);
    sqlite3_bind_text(stmt, 29, m->doc_thumb_type, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int(stmt, 30, m->doc_is_sticker);
    sqlite3_bind_int(stmt, 31, m->doc_is_gif);
    sqlite3_bind_int(stmt, 32, m->doc_is_voice);
    sqlite3_bind_int(stmt, 33, m->doc_is_round);
    sqlite3_bind_text(stmt, 34, m->doc_sticker_alt, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 35, m->entities, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(stmt, 36, m->grouped_id);
    sqlite3_bind_text(stmt, 37, m->reply_markup, -1, SQLITE_TRANSIENT);
    if (m->doc_waveform_len > 0) sqlite3_bind_blob(stmt, 38, m->doc_waveform, m->doc_waveform_len, SQLITE_TRANSIENT);
    else sqlite3_bind_null(stmt, 38);
    sqlite3_bind_int(stmt, 39, m->media_unread);
    sqlite3_bind_int64(stmt, 40, m->fwd_from_id);
    sqlite3_bind_int(stmt, 41, m->fwd_from_type);
    sqlite3_bind_int(stmt, 42, m->fwd_channel_post);
    sqlite3_bind_text(stmt, 43, m->fwd_from_name, -1, SQLITE_TRANSIENT);
    if (m->stripped_thumb_len > 0) sqlite3_bind_blob(stmt, 44, m->stripped_thumb, m->stripped_thumb_len, SQLITE_TRANSIENT);
    else sqlite3_bind_null(stmt, 44);
    sqlite3_bind_text(stmt, 45, m->reactions, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 46, m->service, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_DONE) ? MG_OK : MG_E_IO;
}

mg_status mg_store_list_messages(mg_store *s, int64_t peer_id, mg_message_record *out_items, size_t max_items, size_t *out_count) {
    static const char *sql =
        "SELECT peer_id, msg_id, from_id, sender_name, text, date, outgoing, read_outbox, reply_to_msg_id, reply_preview, "
        "       media_type, photo_id, photo_access_hash, photo_dc_id, photo_file_ref, photo_thumb_type, photo_w, photo_h, "
        "       doc_id, doc_access_hash, doc_dc_id, doc_file_ref, doc_size, doc_mime, doc_file_name, doc_w, doc_h, "
        "       doc_duration, doc_thumb_type, doc_is_sticker, doc_is_gif, doc_is_voice, doc_is_round, doc_sticker_alt, entities, grouped_id, reply_markup, doc_waveform, media_unread, "
        "       fwd_from_id, fwd_from_type, fwd_channel_post, fwd_from_name, stripped_thumb, reactions, service "
        "FROM (SELECT peer_id, msg_id, from_id, sender_name, text, date, outgoing, read_outbox, reply_to_msg_id, reply_preview, "
        "             media_type, photo_id, photo_access_hash, photo_dc_id, photo_file_ref, photo_thumb_type, photo_w, photo_h, "
        "             doc_id, doc_access_hash, doc_dc_id, doc_file_ref, doc_size, doc_mime, doc_file_name, doc_w, doc_h, "
        "             doc_duration, doc_thumb_type, doc_is_sticker, doc_is_gif, doc_is_voice, doc_is_round, doc_sticker_alt, entities, grouped_id, reply_markup, doc_waveform, media_unread, "
        "             fwd_from_id, fwd_from_type, fwd_channel_post, fwd_from_name, stripped_thumb, reactions, service "
        "      FROM messages WHERE peer_id = ? "
        "        AND NOT (media_type = 0 AND text = '' AND fwd_from_name = '' AND reply_to_msg_id = 0 AND service = '') "
        "      ORDER BY msg_id DESC LIMIT ?) "
        "ORDER BY msg_id ASC;";
    sqlite3_stmt *stmt = NULL;
    size_t count = 0;
    if (out_count) *out_count = 0;
    if (!s || !s->db || !out_items || max_items == 0) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int64(stmt, 1, peer_id);
    sqlite3_bind_int(stmt, 2, (int)max_items);
    while (sqlite3_step(stmt) == SQLITE_ROW && count < max_items) {
        mg_message_record *m = &out_items[count++];
        const unsigned char *t;
        const void *blob;
        int blen;
        memset(m, 0, sizeof(*m));
        m->peer_id = sqlite3_column_int64(stmt, 0);
        m->msg_id = sqlite3_column_int(stmt, 1);
        m->from_id = sqlite3_column_int64(stmt, 2);
        t = sqlite3_column_text(stmt, 3);
        if (t) snprintf(m->sender_name, sizeof(m->sender_name), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 4);
        if (t) snprintf(m->text, sizeof(m->text), "%s", (const char *)t);
        m->date = sqlite3_column_int(stmt, 5);
        m->outgoing = (uint8_t)sqlite3_column_int(stmt, 6);
        m->read_outbox = (uint8_t)sqlite3_column_int(stmt, 7);
        m->reply_to_msg_id = sqlite3_column_int(stmt, 8);
        t = sqlite3_column_text(stmt, 9);
        if (t) snprintf(m->reply_preview, sizeof(m->reply_preview), "%s", (const char *)t);
        m->media_type = (uint8_t)sqlite3_column_int(stmt, 10);
        m->photo_id = sqlite3_column_int64(stmt, 11);
        m->photo_access_hash = sqlite3_column_int64(stmt, 12);
        m->photo_dc_id = sqlite3_column_int(stmt, 13);
        blob = sqlite3_column_blob(stmt, 14);
        blen = sqlite3_column_bytes(stmt, 14);
        if (blob && blen > 0 && blen <= (int)sizeof(m->photo_file_ref)) {
            memcpy(m->photo_file_ref, blob, (size_t)blen);
            m->photo_file_ref_len = (uint8_t)blen;
        }
        t = sqlite3_column_text(stmt, 15);
        if (t) snprintf(m->photo_thumb_type, sizeof(m->photo_thumb_type), "%s", (const char *)t);
        m->photo_w = sqlite3_column_int(stmt, 16);
        m->photo_h = sqlite3_column_int(stmt, 17);
        m->doc_id = sqlite3_column_int64(stmt, 18);
        m->doc_access_hash = sqlite3_column_int64(stmt, 19);
        m->doc_dc_id = sqlite3_column_int(stmt, 20);
        blob = sqlite3_column_blob(stmt, 21);
        blen = sqlite3_column_bytes(stmt, 21);
        if (blob && blen > 0 && blen <= (int)sizeof(m->doc_file_ref)) {
            memcpy(m->doc_file_ref, blob, (size_t)blen);
            m->doc_file_ref_len = (uint8_t)blen;
        }
        m->doc_size = sqlite3_column_int(stmt, 22);
        t = sqlite3_column_text(stmt, 23);
        if (t) snprintf(m->doc_mime, sizeof(m->doc_mime), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 24);
        if (t) snprintf(m->doc_file_name, sizeof(m->doc_file_name), "%s", (const char *)t);
        m->doc_w = sqlite3_column_int(stmt, 25);
        m->doc_h = sqlite3_column_int(stmt, 26);
        m->doc_duration = sqlite3_column_int(stmt, 27);
        t = sqlite3_column_text(stmt, 28);
        if (t) snprintf(m->doc_thumb_type, sizeof(m->doc_thumb_type), "%s", (const char *)t);
        m->doc_is_sticker = (uint8_t)sqlite3_column_int(stmt, 29);
        m->doc_is_gif = (uint8_t)sqlite3_column_int(stmt, 30);
        m->doc_is_voice = (uint8_t)sqlite3_column_int(stmt, 31);
        m->doc_is_round = (uint8_t)sqlite3_column_int(stmt, 32);
        t = sqlite3_column_text(stmt, 33);
        if (t) snprintf(m->doc_sticker_alt, sizeof(m->doc_sticker_alt), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 34);
        if (t) snprintf(m->entities, sizeof(m->entities), "%s", (const char *)t);
        m->grouped_id = sqlite3_column_int64(stmt, 35);
        t = sqlite3_column_text(stmt, 36);
        if (t) snprintf(m->reply_markup, sizeof(m->reply_markup), "%s", (const char *)t);
        blob = sqlite3_column_blob(stmt, 37);
        blen = sqlite3_column_bytes(stmt, 37);
        if (blob && blen > 0 && blen <= (int)sizeof(m->doc_waveform)) {
            memcpy(m->doc_waveform, blob, (size_t)blen);
            m->doc_waveform_len = (uint8_t)blen;
        }
        m->media_unread = (uint8_t)sqlite3_column_int(stmt, 38);
        m->fwd_from_id = sqlite3_column_int64(stmt, 39);
        m->fwd_from_type = (uint8_t)sqlite3_column_int(stmt, 40);
        m->fwd_channel_post = sqlite3_column_int(stmt, 41);
        t = sqlite3_column_text(stmt, 42);
        if (t) snprintf(m->fwd_from_name, sizeof(m->fwd_from_name), "%s", (const char *)t);
        blob = sqlite3_column_blob(stmt, 43);
        blen = sqlite3_column_bytes(stmt, 43);
        if (blob && blen > 0 && blen <= (int)sizeof(m->stripped_thumb)) {
            memcpy(m->stripped_thumb, blob, (size_t)blen);
            m->stripped_thumb_len = (uint8_t)blen;
        }
        t = sqlite3_column_text(stmt, 44);
        if (t) snprintf(m->reactions, sizeof(m->reactions), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 45);
        if (t) snprintf(m->service, sizeof(m->service), "%s", (const char *)t);
    }
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    if (out_count) *out_count = count;
    return MG_OK;
}

mg_status mg_store_list_media_messages(mg_store *s, mg_message_record *out_items, size_t max_items, size_t *out_count) {
    static const char *sql =
        "SELECT peer_id, msg_id, from_id, sender_name, text, date, outgoing, read_outbox, reply_to_msg_id, reply_preview, "
        "       media_type, photo_id, photo_access_hash, photo_dc_id, photo_file_ref, photo_thumb_type, photo_w, photo_h, "
        "       doc_id, doc_access_hash, doc_dc_id, doc_file_ref, doc_size, doc_mime, doc_file_name, doc_w, doc_h, "
        "       doc_duration, doc_thumb_type, doc_is_sticker, doc_is_gif, doc_is_voice, doc_is_round, doc_sticker_alt, entities, grouped_id, reply_markup, doc_waveform, media_unread, "
        "       fwd_from_id, fwd_from_type, fwd_channel_post, fwd_from_name, stripped_thumb, reactions, service "
        "FROM messages WHERE media_type >= 2 ORDER BY date DESC LIMIT ?;";
    sqlite3_stmt *stmt = NULL;
    size_t count = 0;
    if (out_count) *out_count = 0;
    if (!s || !s->db || !out_items || max_items == 0) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int(stmt, 1, (int)max_items);
    while (sqlite3_step(stmt) == SQLITE_ROW && count < max_items) {
        mg_message_record *m = &out_items[count++];
        const unsigned char *t;
        const void *blob;
        int blen;
        memset(m, 0, sizeof(*m));
        m->peer_id = sqlite3_column_int64(stmt, 0);
        m->msg_id = sqlite3_column_int(stmt, 1);
        m->from_id = sqlite3_column_int64(stmt, 2);
        t = sqlite3_column_text(stmt, 3);
        if (t) snprintf(m->sender_name, sizeof(m->sender_name), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 4);
        if (t) snprintf(m->text, sizeof(m->text), "%s", (const char *)t);
        m->date = sqlite3_column_int(stmt, 5);
        m->outgoing = (uint8_t)sqlite3_column_int(stmt, 6);
        m->read_outbox = (uint8_t)sqlite3_column_int(stmt, 7);
        m->reply_to_msg_id = sqlite3_column_int(stmt, 8);
        t = sqlite3_column_text(stmt, 9);
        if (t) snprintf(m->reply_preview, sizeof(m->reply_preview), "%s", (const char *)t);
        m->media_type = (uint8_t)sqlite3_column_int(stmt, 10);
        m->photo_id = sqlite3_column_int64(stmt, 11);
        m->photo_access_hash = sqlite3_column_int64(stmt, 12);
        m->photo_dc_id = sqlite3_column_int(stmt, 13);
        blob = sqlite3_column_blob(stmt, 14);
        blen = sqlite3_column_bytes(stmt, 14);
        if (blob && blen > 0 && blen <= (int)sizeof(m->photo_file_ref)) {
            memcpy(m->photo_file_ref, blob, (size_t)blen);
            m->photo_file_ref_len = (uint8_t)blen;
        }
        t = sqlite3_column_text(stmt, 15);
        if (t) snprintf(m->photo_thumb_type, sizeof(m->photo_thumb_type), "%s", (const char *)t);
        m->photo_w = sqlite3_column_int(stmt, 16);
        m->photo_h = sqlite3_column_int(stmt, 17);
        m->doc_id = sqlite3_column_int64(stmt, 18);
        m->doc_access_hash = sqlite3_column_int64(stmt, 19);
        m->doc_dc_id = sqlite3_column_int(stmt, 20);
        blob = sqlite3_column_blob(stmt, 21);
        blen = sqlite3_column_bytes(stmt, 21);
        if (blob && blen > 0 && blen <= (int)sizeof(m->doc_file_ref)) {
            memcpy(m->doc_file_ref, blob, (size_t)blen);
            m->doc_file_ref_len = (uint8_t)blen;
        }
        m->doc_size = sqlite3_column_int(stmt, 22);
        t = sqlite3_column_text(stmt, 23);
        if (t) snprintf(m->doc_mime, sizeof(m->doc_mime), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 24);
        if (t) snprintf(m->doc_file_name, sizeof(m->doc_file_name), "%s", (const char *)t);
        m->doc_w = sqlite3_column_int(stmt, 25);
        m->doc_h = sqlite3_column_int(stmt, 26);
        m->doc_duration = sqlite3_column_int(stmt, 27);
        t = sqlite3_column_text(stmt, 28);
        if (t) snprintf(m->doc_thumb_type, sizeof(m->doc_thumb_type), "%s", (const char *)t);
        m->doc_is_sticker = (uint8_t)sqlite3_column_int(stmt, 29);
        m->doc_is_gif = (uint8_t)sqlite3_column_int(stmt, 30);
        m->doc_is_voice = (uint8_t)sqlite3_column_int(stmt, 31);
        m->doc_is_round = (uint8_t)sqlite3_column_int(stmt, 32);
        t = sqlite3_column_text(stmt, 33);
        if (t) snprintf(m->doc_sticker_alt, sizeof(m->doc_sticker_alt), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 34);
        if (t) snprintf(m->entities, sizeof(m->entities), "%s", (const char *)t);
        m->grouped_id = sqlite3_column_int64(stmt, 35);
        t = sqlite3_column_text(stmt, 36);
        if (t) snprintf(m->reply_markup, sizeof(m->reply_markup), "%s", (const char *)t);
        blob = sqlite3_column_blob(stmt, 37);
        blen = sqlite3_column_bytes(stmt, 37);
        if (blob && blen > 0 && blen <= (int)sizeof(m->doc_waveform)) {
            memcpy(m->doc_waveform, blob, (size_t)blen);
            m->doc_waveform_len = (uint8_t)blen;
        }
        m->media_unread = (uint8_t)sqlite3_column_int(stmt, 38);
        m->fwd_from_id = sqlite3_column_int64(stmt, 39);
        m->fwd_from_type = (uint8_t)sqlite3_column_int(stmt, 40);
        m->fwd_channel_post = sqlite3_column_int(stmt, 41);
        t = sqlite3_column_text(stmt, 42);
        if (t) snprintf(m->fwd_from_name, sizeof(m->fwd_from_name), "%s", (const char *)t);
        blob = sqlite3_column_blob(stmt, 43);
        blen = sqlite3_column_bytes(stmt, 43);
        if (blob && blen > 0 && blen <= (int)sizeof(m->stripped_thumb)) {
            memcpy(m->stripped_thumb, blob, (size_t)blen);
            m->stripped_thumb_len = (uint8_t)blen;
        }
        t = sqlite3_column_text(stmt, 44);
        if (t) snprintf(m->reactions, sizeof(m->reactions), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 45);
        if (t) snprintf(m->service, sizeof(m->service), "%s", (const char *)t);
    }
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    if (out_count) *out_count = count;
    return MG_OK;
}

mg_status mg_store_list_recent_text_messages(mg_store *s, mg_message_record *out_items, size_t max_items, size_t *out_count) {
    static const char *sql =
        "SELECT peer_id, msg_id, from_id, sender_name, text, date, outgoing "
        "FROM messages WHERE text != '' ORDER BY date DESC LIMIT ?;";
    sqlite3_stmt *stmt = NULL;
    size_t count = 0;
    if (out_count) *out_count = 0;
    if (!s || !s->db || !out_items || max_items == 0) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int(stmt, 1, (int)max_items);
    while (sqlite3_step(stmt) == SQLITE_ROW && count < max_items) {
        mg_message_record *m = &out_items[count++];
        const unsigned char *t;
        memset(m, 0, sizeof(*m));
        m->peer_id = sqlite3_column_int64(stmt, 0);
        m->msg_id = sqlite3_column_int(stmt, 1);
        m->from_id = sqlite3_column_int64(stmt, 2);
        t = sqlite3_column_text(stmt, 3);
        if (t) snprintf(m->sender_name, sizeof(m->sender_name), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 4);
        if (t) snprintf(m->text, sizeof(m->text), "%s", (const char *)t);
        m->date = sqlite3_column_int(stmt, 5);
        m->outgoing = (uint8_t)sqlite3_column_int(stmt, 6);
    }
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    if (out_count) *out_count = count;
    return MG_OK;
}

mg_status mg_store_get_message(mg_store *s, int64_t peer_id, int32_t msg_id, mg_message_record *out_m) {
    static const char *sql =
        "SELECT peer_id, msg_id, from_id, sender_name, text, date, outgoing, media_type, doc_file_name, reactions, service "
        "FROM messages WHERE peer_id = ? AND msg_id = ? LIMIT 1;";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db || !out_m || peer_id == 0 || msg_id <= 0) return MG_E_ARG;
    memset(out_m, 0, sizeof(*out_m));
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int64(stmt, 1, peer_id);
    sqlite3_bind_int(stmt, 2, msg_id);
    rc = sqlite3_step(stmt);
    if (rc == SQLITE_ROW) {
        const unsigned char *t;
        out_m->peer_id = sqlite3_column_int64(stmt, 0);
        out_m->msg_id = sqlite3_column_int(stmt, 1);
        out_m->from_id = sqlite3_column_int64(stmt, 2);
        t = sqlite3_column_text(stmt, 3);
        if (t) snprintf(out_m->sender_name, sizeof(out_m->sender_name), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 4);
        if (t) snprintf(out_m->text, sizeof(out_m->text), "%s", (const char *)t);
        out_m->date = sqlite3_column_int(stmt, 5);
        out_m->outgoing = (uint8_t)sqlite3_column_int(stmt, 6);
        out_m->media_type = (uint8_t)sqlite3_column_int(stmt, 7);
        t = sqlite3_column_text(stmt, 8);
        if (t) snprintf(out_m->doc_file_name, sizeof(out_m->doc_file_name), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 9);
        if (t) snprintf(out_m->reactions, sizeof(out_m->reactions), "%s", (const char *)t);
        t = sqlite3_column_text(stmt, 10);
        if (t) snprintf(out_m->service, sizeof(out_m->service), "%s", (const char *)t);
        sqlite3_finalize(stmt);
        pthread_mutex_unlock(&s->mu);
        return MG_OK;
    }
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return MG_E_NOTFOUND;
}

mg_status mg_store_upsert_peer_photo(mg_store *s, int64_t peer_id, uint8_t peer_type, int64_t access_hash, int64_t photo_id, int32_t dc_id) {
    static const char *sql =
        "INSERT OR REPLACE INTO peer_photos (peer_id, peer_type, access_hash, photo_id, dc_id) VALUES (?, ?, ?, ?, ?);";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db || peer_id == 0 || photo_id == 0) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int64(stmt, 1, peer_id);
    sqlite3_bind_int(stmt, 2, peer_type);
    sqlite3_bind_int64(stmt, 3, access_hash);
    sqlite3_bind_int64(stmt, 4, photo_id);
    sqlite3_bind_int(stmt, 5, dc_id);
    rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_DONE) ? MG_OK : MG_E_IO;
}

mg_status mg_store_get_peer_photo(mg_store *s, int64_t peer_id, uint8_t *out_peer_type, int64_t *out_access_hash, int64_t *out_photo_id, int32_t *out_dc_id) {
    static const char *sql = "SELECT peer_type, access_hash, photo_id, dc_id FROM peer_photos WHERE peer_id = ? LIMIT 1;";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db || peer_id == 0) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int64(stmt, 1, peer_id);
    rc = sqlite3_step(stmt);
    if (rc == SQLITE_ROW) {
        if (out_peer_type) *out_peer_type = (uint8_t)sqlite3_column_int(stmt, 0);
        if (out_access_hash) *out_access_hash = sqlite3_column_int64(stmt, 1);
        if (out_photo_id) *out_photo_id = sqlite3_column_int64(stmt, 2);
        if (out_dc_id) *out_dc_id = sqlite3_column_int(stmt, 3);
        sqlite3_finalize(stmt);
        pthread_mutex_unlock(&s->mu);
        return MG_OK;
    }
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return MG_E_NOTFOUND;
}

mg_status mg_store_delete_message(mg_store *s, int64_t peer_id, int32_t msg_id) {
    static const char *sql = "DELETE FROM messages WHERE peer_id = ? AND msg_id = ?;";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int64(stmt, 1, peer_id);
    sqlite3_bind_int(stmt, 2, msg_id);
    rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_DONE) ? MG_OK : MG_E_IO;
}

mg_status mg_store_delete_msg_any_peer(mg_store *s, int32_t msg_id) {
    static const char *sql = "DELETE FROM messages WHERE msg_id = ?;";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int(stmt, 1, msg_id);
    rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_DONE) ? MG_OK : MG_E_IO;
}

mg_status mg_store_mark_read_outbox(mg_store *s, int64_t peer_id, int32_t max_id) {
    static const char *sql = "UPDATE messages SET read_outbox = 1 WHERE peer_id = ? AND outgoing = 1 AND msg_id <= ?;";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int64(stmt, 1, peer_id);
    sqlite3_bind_int(stmt, 2, max_id);
    rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_DONE) ? MG_OK : MG_E_IO;
}

mg_status mg_store_mark_media_read(mg_store *s, int64_t peer_id, int32_t msg_id) {
    static const char *sql_peer = "UPDATE messages SET media_unread = 0 WHERE peer_id = ? AND msg_id = ?;";
    static const char *sql_any = "UPDATE messages SET media_unread = 0 WHERE msg_id = ?;";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db || msg_id <= 0) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, peer_id != 0 ? sql_peer : sql_any, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    if (peer_id != 0) {
        sqlite3_bind_int64(stmt, 1, peer_id);
        sqlite3_bind_int(stmt, 2, msg_id);
    } else {
        sqlite3_bind_int(stmt, 1, msg_id);
    }
    rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_DONE) ? MG_OK : MG_E_IO;
}

mg_status mg_store_update_reactions(mg_store *s, int64_t peer_id, int32_t msg_id, const char *reactions) {
    static const char *sql_peer = "UPDATE messages SET reactions = ? WHERE peer_id = ? AND msg_id = ?;";
    static const char *sql_any = "UPDATE messages SET reactions = ? WHERE msg_id = ?;";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db || msg_id <= 0) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, peer_id != 0 ? sql_peer : sql_any, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_text(stmt, 1, reactions ? reactions : "", -1, SQLITE_TRANSIENT);
    if (peer_id != 0) {
        sqlite3_bind_int64(stmt, 2, peer_id);
        sqlite3_bind_int(stmt, 3, msg_id);
    } else {
        sqlite3_bind_int(stmt, 2, msg_id);
    }
    rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_DONE) ? MG_OK : MG_E_IO;
}

mg_status mg_store_mark_read_inbox(mg_store *s, int64_t peer_id, int32_t unread_count) {
    static const char *sql = "UPDATE dialogs SET unread_count = ? WHERE peer_id = ?;";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_int(stmt, 1, unread_count);
    sqlite3_bind_int64(stmt, 2, peer_id);
    rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_DONE) ? MG_OK : MG_E_IO;
}

mg_status mg_store_set_kv(mg_store *s, const char *key, const char *val) {
    static const char *sql = "INSERT OR REPLACE INTO kv (k, v) VALUES (?, ?);";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db || !key || !val) return MG_E_ARG;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 2, val, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return (rc == SQLITE_DONE) ? MG_OK : MG_E_IO;
}

mg_status mg_store_get_kv(mg_store *s, const char *key, char *out_val, size_t cap) {
    static const char *sql = "SELECT v FROM kv WHERE k = ?;";
    sqlite3_stmt *stmt = NULL;
    int rc;
    if (!s || !s->db || !key || !out_val || cap == 0) return MG_E_ARG;
    out_val[0] = 0;
    pthread_mutex_lock(&s->mu);
    if (sqlite3_prepare_v2(s->db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&s->mu);
        return MG_E_IO;
    }
    sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(stmt);
    if (rc == SQLITE_ROW) {
        const unsigned char *t = sqlite3_column_text(stmt, 0);
        if (t) snprintf(out_val, cap, "%s", (const char *)t);
        sqlite3_finalize(stmt);
        pthread_mutex_unlock(&s->mu);
        return MG_OK;
    }
    sqlite3_finalize(stmt);
    pthread_mutex_unlock(&s->mu);
    return MG_E_NOTFOUND;
}
