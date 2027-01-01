#ifndef MG_STORE_H
#define MG_STORE_H

#include <stddef.h>
#include <stdint.h>

#include "mg_mt_msg.h"
#include "mg_status.h"

typedef struct mg_store mg_store;

typedef struct mg_session_blob {
    int16_t dc_id;
    uint8_t auth_key[MG_MT_AUTH_KEY_LEN];
    uint64_t salt;
    int64_t time_offset;
    int64_t self_user_id;
    char self_first_name[128];
    char self_last_name[128];
    char self_username[64];
    char self_phone[32];
} mg_session_blob;

typedef struct mg_dialog_record {
    int64_t peer_id;
    uint8_t peer_type; /* 1=user, 2=chat, 3=channel */
    int64_t access_hash;
    char title[128];
    char username[64];
    char phone[32];
    char status_text[64];
    char preview[256];
    int32_t date;
    int32_t unread_count;
    int32_t top_msg_id;
    uint8_t pinned;
    uint8_t muted;
    uint8_t verified;
    uint8_t online;
    /* Group/channel metadata (peer_type 2 = basic group, 3 = channel/supergroup) */
    uint8_t is_megagroup;   /* channel with megagroup flag */
    uint8_t is_broadcast;   /* broadcast channel */
    uint8_t is_member;      /* 0 when the channel/group was left or kicked */
    uint8_t last_outgoing;  /* last top message was sent by us */
    int32_t participants_count;
    char last_sender[96];   /* author of the last top message in a group */
    /* Peer avatar (userProfilePhoto / chatPhoto). Profile photos have no access hash. */
    int64_t avatar_photo_id;
    int32_t avatar_dc_id;
    int32_t read_outbox_max_id;
    int32_t folder_id;
} mg_dialog_record;

typedef struct mg_message_record {
    int64_t peer_id;
    int32_t msg_id;
    int64_t from_id;
    char sender_name[128];
    char text[2048];
    int32_t date;
    uint8_t outgoing;
    uint8_t read_outbox;
    uint8_t media_unread;
    int32_t reply_to_msg_id;
    char reply_preview[128];
    uint8_t media_type; /* 0=none,1=photo,2=video,3=file,4=sticker,5=gif,6=voice,7=audio,8=round */
    int64_t photo_id;
    int64_t photo_access_hash;
    int32_t photo_dc_id;
    uint8_t photo_file_ref[64];
    uint8_t photo_file_ref_len;
    char photo_thumb_type[8];
    int32_t photo_w;
    int32_t photo_h;

    /* Documents: video, files, stickers, GIFs, voice/audio */
    int64_t doc_id;
    int64_t doc_access_hash;
    int32_t doc_dc_id;
    uint8_t doc_file_ref[64];
    uint8_t doc_file_ref_len;
    int32_t doc_size;
    char doc_mime[64];
    char doc_file_name[128];
    int32_t doc_w;
    int32_t doc_h;
    int32_t doc_duration;
    char doc_thumb_type[8];
    uint8_t doc_is_sticker;
    uint8_t doc_is_gif;
    uint8_t doc_is_voice;
    uint8_t doc_is_round;
    char doc_sticker_alt[16];
    char entities[1024];
    int64_t grouped_id;
    char reply_markup[2048];
    uint8_t doc_waveform[64];
    uint8_t doc_waveform_len;
    int64_t fwd_from_id;
    uint8_t fwd_from_type;
    int32_t fwd_channel_post;
    char fwd_from_name[128];
    uint8_t stripped_thumb[256];
    uint8_t stripped_thumb_len;
    char reactions[1024];
    /* Service messages (messageService actions): tab-separated
       action \t title/extra \t names/extra2 \t id \t value \t value2 . Empty for regular messages. */
    char service[1024];
} mg_message_record;

mg_store *mg_store_open(const char *db_path, const char *session_path, const uint8_t device_key[32]);
void mg_store_close(mg_store *s);

mg_status mg_store_save_session(mg_store *s, const mg_session_blob *blob);
mg_status mg_store_load_session(mg_store *s, mg_session_blob *out_blob);
mg_status mg_store_clear_session(mg_store *s);
mg_status mg_store_clear_dialogs(mg_store *s);
mg_status mg_store_clear_cache(mg_store *s);
mg_status mg_store_begin(mg_store *s);
mg_status mg_store_commit(mg_store *s);

mg_status mg_store_upsert_dialog(mg_store *s, const mg_dialog_record *d);
mg_status mg_store_get_dialog(mg_store *s, int64_t peer_id, mg_dialog_record *out_d);
mg_status mg_store_list_dialogs(mg_store *s, mg_dialog_record *out_items, size_t max_items, size_t *out_count);
mg_status mg_store_delete_dialog(mg_store *s, int64_t peer_id);

mg_status mg_store_upsert_message(mg_store *s, const mg_message_record *m);
mg_status mg_store_list_messages(mg_store *s, int64_t peer_id, mg_message_record *out_items, size_t max_items, size_t *out_count);
mg_status mg_store_list_media_messages(mg_store *s, mg_message_record *out_items, size_t max_items, size_t *out_count);
mg_status mg_store_list_recent_text_messages(mg_store *s, mg_message_record *out_items, size_t max_items, size_t *out_count);
mg_status mg_store_get_message(mg_store *s, int64_t peer_id, int32_t msg_id, mg_message_record *out_m);
mg_status mg_store_upsert_peer_photo(mg_store *s, int64_t peer_id, uint8_t peer_type, int64_t access_hash, int64_t photo_id, int32_t dc_id);
mg_status mg_store_get_peer_photo(mg_store *s, int64_t peer_id, uint8_t *out_peer_type, int64_t *out_access_hash, int64_t *out_photo_id, int32_t *out_dc_id);
mg_status mg_store_delete_message(mg_store *s, int64_t peer_id, int32_t msg_id);
mg_status mg_store_delete_msg_any_peer(mg_store *s, int32_t msg_id);
mg_status mg_store_mark_read_outbox(mg_store *s, int64_t peer_id, int32_t max_id);
mg_status mg_store_mark_read_inbox(mg_store *s, int64_t peer_id, int32_t unread_count);
mg_status mg_store_mark_media_read(mg_store *s, int64_t peer_id, int32_t msg_id);
mg_status mg_store_update_reactions(mg_store *s, int64_t peer_id, int32_t msg_id, const char *reactions);

mg_status mg_store_set_kv(mg_store *s, const char *key, const char *val);
mg_status mg_store_get_kv(mg_store *s, const char *key, char *out_val, size_t cap);

#endif
