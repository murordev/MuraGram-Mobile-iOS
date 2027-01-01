#ifndef MG_CLIENT_H
#define MG_CLIENT_H

#include <stddef.h>
#include <stdint.h>

#include "mg_mt_client.h"
#include "mg_status.h"
#include "mg_store.h"

typedef struct mg_client mg_client;

typedef struct mg_auth_code_info {
    char phone_code_hash[128];
    int32_t timeout;
    int32_t code_length; /* From auth.SentCodeType.length (usually 5 or 6); 0 if unknown */
} mg_auth_code_info;

typedef struct mg_peer_full_info {
    int64_t peer_id;
    uint8_t peer_type;
    char title[128];
    char username[64];
    char phone[32];
    char bio[512];
    char status_text[64];
    int32_t members_count;
    int32_t common_chats_count;
    int32_t online_count;
    uint8_t verified;
    uint8_t online;
    uint8_t is_bot;
    uint8_t is_channel;
    uint8_t is_megagroup;
    uint8_t is_broadcast;
    uint8_t is_member;
    int32_t pinned_msg_id;
    int32_t dc_id;
    uint8_t is_contact;
    int32_t birthday_day;
    int32_t birthday_month;
    int32_t birthday_year;
    int32_t stargifts_count;
    int64_t personal_channel_id;
    int64_t personal_channel_access_hash;
    int32_t personal_channel_msg_id;
    int32_t personal_channel_members;
    int32_t personal_channel_date;
    char personal_channel_title[128];
    char personal_channel_username[64];
    char personal_channel_preview[256];
    uint8_t has_saved_music;
    mg_message_record saved_music;
} mg_peer_full_info;

typedef struct mg_star_gift_record {
    int64_t gift_id;
    int64_t saved_id;
    int32_t gift_num;
    uint8_t is_unique;
    uint8_t pinned;
    int64_t stars;
    int64_t convert_stars;
    int32_t date;
    int64_t from_id;
    uint8_t from_type;
    char from_name[128];
    char message[256];
    char title[128];
    char model_name[96];
    char pattern_name[96];
    char backdrop_name[96];
    int32_t backdrop_center_color;
    int32_t backdrop_edge_color;
    int32_t backdrop_pattern_color;
    mg_message_record pattern_doc;
    int64_t value_amount;
    char value_currency[8];
    uint8_t limited;
    uint8_t name_hidden;
    int32_t availability_remains;
    int32_t availability_total;
    mg_message_record sticker_doc;
} mg_star_gift_record;

typedef struct mg_auth_device_info {
    int64_t hash;
    char device_model[64];
    char platform[32];
    char system_version[32];
    char app_name[48];
    char app_version[24];
    char ip[48];
    char country[64];
    int32_t date_active;
    uint8_t is_current;
} mg_auth_device_info;

typedef struct mg_call_log_record {
    int64_t peer_id;
    uint8_t peer_type;
    int64_t access_hash;
    char title[128];
    int32_t date;
    int32_t duration;
    uint8_t outgoing;
    uint8_t video;
    uint8_t missed;
    int32_t msg_ids[32];
    size_t msg_id_count;
} mg_call_log_record;

typedef struct mg_sticker_set_info {
    int64_t id;
    int64_t access_hash;
    char title[128];
    char short_name[64];
    int32_t count;
    uint8_t animated;
} mg_sticker_set_info;

typedef struct mg_input_contact {
    int64_t client_id;
    char phone[32];
    char first_name[128];
    char last_name[128];
} mg_input_contact;

typedef struct mg_update_events {
    int dialogs_dirty;
    int64_t changed_peers[32];
    size_t changed_peer_count;
    int64_t typing_peer_id;
    uint8_t typing_kind; /* 0=none,1=typing,2=voice,3=round,4=photo,5=video,6=cancel */
} mg_update_events;

mg_client *mg_client_new(mg_store *store,
                         int32_t api_id,
                         const char *api_hash,
                         const char *app_version,
                         const char *device_model,
                         const char *system_version,
                         const char *lang_code);
void mg_client_free(mg_client *cl);
void mg_client_disconnect_all(mg_client *cl);

int mg_client_is_authorized(const mg_client *cl);
const mg_session_blob *mg_client_session(const mg_client *cl);

mg_status mg_client_send_code(mg_client *cl, const char *phone, mg_auth_code_info *out_info, char *out_err, size_t err_cap);
mg_status mg_client_resend_code(mg_client *cl, const char *phone, const char *phone_code_hash,
                                mg_auth_code_info *out_info, char *out_err, size_t err_cap);
mg_status mg_client_sign_in(mg_client *cl, const char *phone, const char *phone_code_hash, const char *code,
                            int *out_need_2fa, char *out_err, size_t err_cap);
mg_status mg_client_export_login_token(mg_client *cl, char *out_url, size_t url_cap, int32_t *out_expires,
                                       int *out_logged_in, int *out_need_2fa, char *out_err, size_t err_cap);
mg_status mg_client_check_password(mg_client *cl, const char *password, char *out_err, size_t err_cap);

mg_status mg_client_sync_dialogs(mg_client *cl, int32_t limit, char *out_err, size_t err_cap);
mg_status mg_client_sync_dialogs_folder(mg_client *cl, int32_t folder_id, int32_t limit, char *out_err, size_t err_cap);
mg_status mg_client_sync_pinned_dialogs(mg_client *cl, int32_t folder_id, char *out_err, size_t err_cap);
mg_status mg_client_set_peer_folder(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash, int32_t folder_id, char *out_err, size_t err_cap);
mg_status mg_client_get_dialog_filters(mg_client *cl, char *out_json, size_t cap, char *out_err, size_t err_cap);
mg_status mg_client_sync_history(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                 int32_t limit, char *out_err, size_t err_cap);
mg_status mg_client_sync_history_offset(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                        int32_t limit, int32_t offset_id, int32_t *out_count,
                                        char *out_err, size_t err_cap);
mg_status mg_client_sync_history_around(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                        int32_t center_msg_id, int32_t limit, int32_t *out_count,
                                        char *out_err, size_t err_cap);
mg_status mg_client_get_pinned_messages(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                        mg_message_record *out_msgs, size_t max_msgs, size_t *out_count,
                                        char *out_err, size_t err_cap);
mg_status mg_client_update_pinned_message(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                          int32_t msg_id, int unpin, char *out_err, size_t err_cap);
mg_status mg_client_get_full_info(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                  mg_peer_full_info *out_info, char *out_err, size_t err_cap);
mg_status mg_client_get_saved_star_gifts(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                         const char *offset,
                                         mg_star_gift_record *out_gifts, size_t max_gifts,
                                         size_t *out_count, int32_t *out_total,
                                         char *out_next_offset, size_t next_cap,
                                         char *out_err, size_t err_cap);
mg_status mg_client_add_contact(mg_client *cl, int64_t user_id, int64_t access_hash,
                                const char *first_name, const char *last_name, const char *phone,
                                char *out_err, size_t err_cap);
mg_status mg_client_delete_contact(mg_client *cl, int64_t user_id, int64_t access_hash,
                                   char *out_err, size_t err_cap);
mg_status mg_client_get_saved_music(mg_client *cl, int64_t user_id, int64_t access_hash,
                                    int32_t offset, int32_t limit,
                                    mg_message_record *out_tracks, size_t max_tracks,
                                    size_t *out_count, int32_t *out_total,
                                    char *out_err, size_t err_cap);
mg_status mg_client_save_music(mg_client *cl, int64_t doc_id, int64_t access_hash,
                               const uint8_t *file_ref, size_t file_ref_len, int unsave,
                               char *out_err, size_t err_cap);
mg_status mg_client_load_sticker_docs(mg_client *cl, mg_message_record *out_items, size_t max_items,
                                      size_t *out_count, char *out_err, size_t err_cap);
mg_status mg_client_refresh_self(mg_client *cl, char *out_err, size_t err_cap);
mg_status mg_client_get_contacts(mg_client *cl, mg_dialog_record *out_contacts, size_t max_items,
                                 size_t *out_count, char *out_err, size_t err_cap);
mg_status mg_client_get_authorizations(mg_client *cl, mg_auth_device_info *out_items, size_t max_items,
                                       size_t *out_count, char *out_err, size_t err_cap);
mg_status mg_client_reset_authorization(mg_client *cl, int64_t hash, char *out_err, size_t err_cap);

mg_status mg_client_sync_updates(mg_client *cl, mg_update_events *out_ev);
mg_status mg_client_poll_updates(mg_client *cl, int timeout_ms, mg_update_events *out_ev);
mg_status mg_client_mark_read(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash, int32_t max_id);

typedef void (*mg_download_progress_cb)(int64_t received_bytes, void *ctx);

mg_status mg_client_download_photo(mg_client *cl, int64_t photo_id, int64_t access_hash, int32_t dc_id,
                                   const uint8_t *file_ref, size_t file_ref_len, const char *thumb_type,
                                   const char *out_file_path, char *out_err, size_t err_cap);
mg_status mg_client_download_photo_slot(mg_client *cl, int64_t photo_id, int64_t access_hash, int32_t dc_id,
                                        const uint8_t *file_ref, size_t file_ref_len, const char *thumb_type,
                                        int slot, const char *out_file_path, char *out_err, size_t err_cap);
mg_status mg_client_send_photo(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                               const uint8_t *jpeg_data, size_t jpeg_len, const char *caption,
                               mg_update_events *out_ev, char *out_err, size_t err_cap);
mg_status mg_client_download_document(mg_client *cl, int64_t doc_id, int64_t access_hash, int32_t dc_id,
                                      const uint8_t *file_ref, size_t file_ref_len, const char *thumb_type,
                                      const char *out_file_path, char *out_err, size_t err_cap);
mg_status mg_client_download_document_slot(mg_client *cl, int64_t doc_id, int64_t access_hash, int32_t dc_id,
                                           const uint8_t *file_ref, size_t file_ref_len, const char *thumb_type,
                                           int slot, const char *out_file_path, char *out_err, size_t err_cap);
mg_status mg_client_download_document_prog(mg_client *cl, int64_t doc_id, int64_t access_hash, int32_t dc_id,
                                           const uint8_t *file_ref, size_t file_ref_len, const char *thumb_type,
                                           int32_t expected_size, int use_video_pool,
                                           const char *out_file_path,
                                           mg_download_progress_cb prog_cb, void *prog_ctx,
                                           char *out_err, size_t err_cap);
mg_status mg_client_download_peer_photo(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                        int64_t photo_id, int32_t dc_id, const char *out_file_path,
                                        char *out_err, size_t err_cap);
mg_status mg_client_refresh_message_media(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                          int32_t msg_id, mg_message_record *out_rec,
                                          char *out_err, size_t err_cap);
mg_status mg_client_send_document(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                  const char *file_path, const char *file_name, const char *mime_type,
                                  const uint8_t *thumb_jpeg, size_t thumb_len,
                                  uint8_t media_kind, int32_t width, int32_t height, int32_t duration,
                                  const char *caption, mg_update_events *out_ev, char *out_err, size_t err_cap);
mg_status mg_client_send_existing_document(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                           int64_t doc_id, int64_t doc_access_hash, const uint8_t *file_ref,
                                           size_t file_ref_len, const char *caption,
                                           mg_update_events *out_ev, char *out_err, size_t err_cap);

mg_status mg_client_send_message(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                 const char *text, int32_t reply_to_msg_id, char *out_err, size_t err_cap);
mg_status mg_client_send_reaction(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                  int32_t msg_id, const char *emoticon, char *out_err, size_t err_cap);
typedef struct mg_reaction_doc_ref {
    int64_t doc_id;
    int64_t access_hash;
    int32_t dc_id;
    uint8_t file_ref[64];
    uint8_t file_ref_len;
} mg_reaction_doc_ref;

typedef struct mg_available_reaction_record {
    char emoticon[32];
    uint8_t inactive;
    uint8_t premium;
    mg_reaction_doc_ref appear_anim;
    mg_reaction_doc_ref select_anim;
    mg_reaction_doc_ref activate_anim;
    mg_reaction_doc_ref around_anim;
    mg_reaction_doc_ref center_icon;
} mg_available_reaction_record;

mg_status mg_client_get_available_reactions(mg_client *cl, mg_available_reaction_record *out_items,
                                            size_t max_items, size_t *out_count, char *out_err, size_t err_cap);
mg_status mg_client_forward_message(mg_client *cl,
                                    int64_t from_peer_id, uint8_t from_peer_type, int64_t from_access_hash,
                                    int32_t msg_id,
                                    int64_t to_peer_id, uint8_t to_peer_type, int64_t to_access_hash,
                                    char *out_err, size_t err_cap);

mg_status mg_client_set_dialog_muted(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                     int64_t access_hash, int muted, char *out_err, size_t err_cap);
mg_status mg_client_leave_dialog(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                 int64_t access_hash, char *out_err, size_t err_cap);
mg_status mg_client_resolve_username(mg_client *cl, const char *username,
                                     mg_dialog_record *out_dialog, char *out_err, size_t err_cap);
mg_status mg_client_join_invite(mg_client *cl, const char *invite_hash,
                                mg_dialog_record *out_dialog, char *out_err, size_t err_cap);

typedef struct mg_chat_theme_variant {
    uint8_t is_dark;
    uint32_t accent_color;
    uint32_t outbox_accent_color;
    uint8_t msg_color_count;
    uint32_t msg_colors[4];
    uint8_t wp_color_count;
    uint32_t wp_colors[4];
    int32_t wp_intensity;
    int64_t pattern_doc_id;
    int64_t pattern_access_hash;
    int32_t pattern_dc_id;
    uint8_t pattern_file_ref[128];
    size_t pattern_file_ref_len;
} mg_chat_theme_variant;

typedef struct mg_chat_theme_record {
    char emoticon[24];
    char title[64];
    char slug[64];
    mg_chat_theme_variant day;
    mg_chat_theme_variant night;
    uint8_t has_day;
    uint8_t has_night;
} mg_chat_theme_record;

mg_status mg_client_get_chat_themes(mg_client *cl, mg_chat_theme_record *out_themes,
                                    size_t max_themes, size_t *out_count,
                                    char *out_err, size_t err_cap);

typedef struct mg_bot_callback_answer {
    uint8_t alert;
    uint8_t has_url;
    char message[512];
    char url[512];
    int32_t cache_time;
} mg_bot_callback_answer;

mg_status mg_client_get_bot_callback_answer(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                            int32_t msg_id, const uint8_t *data, size_t data_len, uint8_t is_game,
                                            mg_bot_callback_answer *out_ans, char *out_err, size_t err_cap);
mg_status mg_client_start_bot(mg_client *cl, int64_t bot_id, int64_t bot_access_hash,
                              int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                              const char *start_param, char *out_err, size_t err_cap);
mg_status mg_client_load_greeting_stickers(mg_client *cl, mg_message_record *out_items, size_t max_items,
                                           size_t *out_count, char *out_err, size_t err_cap);
mg_status mg_client_search_global_peers(mg_client *cl, const char *query,
                                        mg_dialog_record *out_my_peers, size_t max_my, size_t *out_my_count,
                                        mg_dialog_record *out_global_peers, size_t max_global, size_t *out_global_count,
                                        char *out_err, size_t err_cap);
mg_status mg_client_search_global_messages(mg_client *cl, const char *query,
                                           mg_message_record *out_msgs, mg_dialog_record *out_dialogs,
                                           size_t max_msgs, size_t *out_count,
                                           char *out_err, size_t err_cap);
/* filter_kind: -1=text query, 0=PhotoVideo, 1=Document, 2=Url, 3=Music, 4=RoundVoice */
mg_status mg_client_search_peer_media(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                      int filter_kind, const char *query, int32_t offset_id, int32_t limit,
                                      mg_message_record *out_msgs, size_t max_msgs,
                                      size_t *out_count, int32_t *out_total_count,
                                      char *out_err, size_t err_cap);
mg_status mg_client_delete_messages(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                    const int32_t *msg_ids, size_t count, int revoke,
                                    char *out_err, size_t err_cap);
mg_status mg_client_read_message_contents(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                          int32_t msg_id, char *out_err, size_t err_cap);
mg_status mg_client_update_status(mg_client *cl, int offline);
mg_status mg_client_set_typing(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                               uint8_t typing_kind);

/* Task H: Call log, Profile/Username, Blocked, Notify, Privacy, TTL, Dialog actions, Filters, Stickers */
mg_status mg_client_get_call_log(mg_client *cl, mg_call_log_record *out_items, size_t max_items,
                                 size_t *out_count, char *out_err, size_t err_cap);
mg_status mg_client_delete_phone_call_history(mg_client *cl, int revoke, char *out_err, size_t err_cap);

mg_status mg_client_update_profile(mg_client *cl, const char *first_name, const char *last_name,
                                   const char *bio, char *out_err, size_t err_cap);
mg_status mg_client_check_username(mg_client *cl, const char *username, int *out_available,
                                   char *out_err, size_t err_cap);
mg_status mg_client_update_username(mg_client *cl, const char *username, char *out_err, size_t err_cap);

mg_status mg_client_get_blocked(mg_client *cl, mg_dialog_record *out_items, size_t max_items,
                                size_t *out_count, char *out_err, size_t err_cap);
mg_status mg_client_block_peer(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                               int unblock, char *out_err, size_t err_cap);

mg_status mg_client_get_notify_settings(mg_client *cl, int category /* 0=users,1=chats,2=broadcasts */,
                                        int *out_muted, char *out_err, size_t err_cap);
mg_status mg_client_update_notify_settings(mg_client *cl, int category, int muted,
                                           char *out_err, size_t err_cap);
mg_status mg_client_reset_notify_settings(mg_client *cl, char *out_err, size_t err_cap);
mg_status mg_client_get_contact_signup_notify(mg_client *cl, int *out_enabled,
                                              char *out_err, size_t err_cap);
mg_status mg_client_set_contact_signup_notify(mg_client *cl, int enabled,
                                              char *out_err, size_t err_cap);

mg_status mg_client_get_privacy(mg_client *cl, int key_kind,
                                int *out_rule_kind /* 0=everybody,1=contacts,2=nobody */,
                                char *out_err, size_t err_cap);
mg_status mg_client_set_privacy(mg_client *cl, int key_kind, int rule_kind,
                                char *out_err, size_t err_cap);
mg_status mg_client_get_global_privacy(mg_client *cl, int *out_archive_and_mute,
                                       char *out_err, size_t err_cap);
mg_status mg_client_set_global_privacy(mg_client *cl, int archive_and_mute,
                                       char *out_err, size_t err_cap);
mg_status mg_client_get_account_ttl(mg_client *cl, int32_t *out_days, char *out_err, size_t err_cap);
mg_status mg_client_set_account_ttl(mg_client *cl, int32_t days, char *out_err, size_t err_cap);
mg_status mg_client_get_default_history_ttl(mg_client *cl, int32_t *out_period,
                                            char *out_err, size_t err_cap);
mg_status mg_client_set_default_history_ttl(mg_client *cl, int32_t period,
                                            char *out_err, size_t err_cap);

mg_status mg_client_toggle_dialog_pin(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                      int64_t access_hash, int pinned, char *out_err, size_t err_cap);
mg_status mg_client_mark_dialog_unread(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                       int64_t access_hash, int unread, char *out_err, size_t err_cap);
mg_status mg_client_delete_history(mg_client *cl, int64_t peer_id, uint8_t peer_type,
                                   int64_t access_hash, int revoke, char *out_err, size_t err_cap);
mg_status mg_client_create_group(mg_client *cl, const int64_t *user_ids, const int64_t *access_hashes,
                                 int count, const char *title, int64_t *out_peer_id,
                                 char *out_err, size_t err_cap);
mg_status mg_client_create_channel(mg_client *cl, const char *title, const char *about,
                                   int64_t *out_peer_id, char *out_err, size_t err_cap);
mg_status mg_client_update_dialog_filter(mg_client *cl, int32_t filter_id, const char *title,
                                         char *out_err, size_t err_cap);

mg_status mg_client_get_all_sticker_sets(mg_client *cl, mg_sticker_set_info *out_items, size_t max_items,
                                         size_t *out_count, char *out_err, size_t err_cap);
mg_status mg_client_get_sticker_set_docs(mg_client *cl, int64_t set_id, int64_t access_hash,
                                         mg_message_record *out_items, size_t max_items,
                                         size_t *out_count, char *out_err, size_t err_cap);
mg_status mg_client_get_saved_gifs(mg_client *cl, mg_message_record *out_items, size_t max_items,
                                   size_t *out_count, char *out_err, size_t err_cap);
mg_status mg_client_get_custom_emoji_docs(mg_client *cl, const int64_t *doc_ids, size_t id_count,
                                          mg_message_record *out_items, size_t max_items,
                                          size_t *out_count, char *out_err, size_t err_cap);
mg_status mg_client_uninstall_sticker_set(mg_client *cl, int64_t set_id, int64_t access_hash,
                                          char *out_err, size_t err_cap);

mg_status mg_client_edit_message(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                 int32_t msg_id, const char *text, int no_webpage,
                                 char *out_err, size_t err_cap);
mg_status mg_client_join_channel(mg_client *cl, int64_t channel_id, int64_t access_hash,
                                 char *out_err, size_t err_cap);
mg_status mg_client_get_content_settings(mg_client *cl, int *out_sensitive_enabled, int *out_can_change,
                                         char *out_err, size_t err_cap);
mg_status mg_client_set_content_settings(mg_client *cl, int sensitive_enabled,
                                         char *out_err, size_t err_cap);
mg_status mg_client_save_draft(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                               const char *message, int32_t reply_to_msg_id,
                               char *out_err, size_t err_cap);
mg_status mg_client_clear_draft(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                char *out_err, size_t err_cap);
mg_status mg_client_translate_text(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                   int32_t msg_id, const char *text, const char *to_lang,
                                   char *out_text, size_t out_cap,
                                   char *out_err, size_t err_cap);
mg_status mg_client_transcribe_audio(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                     int32_t msg_id, char *out_text, size_t out_cap,
                                     int *out_pending, int64_t *out_transcription_id,
                                     char *out_err, size_t err_cap);
mg_status mg_client_upload_profile_photo(mg_client *cl, const uint8_t *jpeg_data, size_t jpeg_len,
                                         int64_t *out_photo_id, char *out_err, size_t err_cap);
mg_status mg_client_send_vote(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                              int32_t msg_id, const uint8_t *const *options, const size_t *option_lens,
                              size_t option_count, mg_update_events *out_ev,
                              char *out_err, size_t err_cap);
mg_status mg_client_import_contacts(mg_client *cl, const mg_input_contact *contacts, size_t count,
                                    mg_dialog_record *out_imported, size_t max_imported,
                                    size_t *out_imported_count, char *out_err, size_t err_cap);
mg_status mg_client_send_multi_media(mg_client *cl, int64_t peer_id, uint8_t peer_type, int64_t access_hash,
                                     const uint8_t *const *jpeg_datas, const size_t *jpeg_lens, size_t count,
                                     const char *caption, int32_t reply_to_msg_id,
                                     mg_update_events *out_ev, char *out_err, size_t err_cap);

void mg_client_logout(mg_client *cl);

#endif
