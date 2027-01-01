#ifndef MG_MT_CLIENT_H
#define MG_MT_CLIENT_H

#include <stdint.h>

#include "mg_arena.h"
#include "mg_mt_msg.h"
#include "mg_mt_transport.h"
#include "mg_status.h"
#include "mg_tl.h"

typedef struct mg_mt_dc_endpoint {
    int16_t dc_id;
    char host[64];
    uint16_t port;
} mg_mt_dc_endpoint;

typedef struct mg_mt_rpc_error {
    int32_t error_code;
    char error_message[128];
} mg_mt_rpc_error;

typedef struct mg_mt_client mg_mt_client;
typedef void (*mg_mt_update_cb)(void *ctx, const mg_tl_value *updates);

mg_mt_client *mg_mt_client_new(int32_t api_id, const char *app_version,
                               const char *device_model, const char *system_version,
                               const char *lang_code);
void mg_mt_client_free(mg_mt_client *c);

void mg_mt_client_set_update_callback(mg_mt_client *c, mg_mt_update_cb cb, void *ctx);
void mg_mt_client_set_dc(mg_mt_client *c, int16_t dc_id, const char *host, uint16_t port, int is_test);
void mg_mt_client_set_auth_key(mg_mt_client *c, const uint8_t auth_key[MG_MT_AUTH_KEY_LEN], uint64_t salt, int64_t time_offset);
int mg_mt_client_has_auth_key(const mg_mt_client *c);
void mg_mt_client_get_auth_state(const mg_mt_client *c, uint8_t out_key[MG_MT_AUTH_KEY_LEN],
                                 uint64_t *out_salt, int64_t *out_time_offset, int16_t *out_dc_id);

mg_status mg_mt_client_connect(mg_mt_client *c);
void mg_mt_client_disconnect(mg_mt_client *c);
int mg_mt_client_is_connected(const mg_mt_client *c);
mg_status mg_mt_client_poll(mg_mt_client *c, mg_arena *arena, int timeout_ms);
mg_status mg_mt_client_ping(mg_mt_client *c);

/* Sends a TL function wrapped in invokeWithLayer(initConnection(...)) on first call,
   unpacks containers/gzip/salts, and returns decoded result inside caller's arena. */
mg_status mg_mt_client_rpc(mg_mt_client *c,
                           mg_arena *arena,
                           const mg_tl_value *request,
                           mg_tl_value **out_result,
                           mg_mt_rpc_error *out_error);

/* Returns default Telegram production DC table (DC 1..5). */
const mg_mt_dc_endpoint *mg_mt_default_dcs(size_t *count);

#endif
