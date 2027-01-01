#ifndef MG_MT_MSG_H
#define MG_MT_MSG_H

#include <stddef.h>
#include <stdint.h>

#include "mg_bytes.h"
#include "mg_status.h"

#define MG_MT_AUTH_KEY_LEN 256

typedef struct mg_mt_envelope {
    uint64_t salt;
    uint64_t session_id;
    int64_t message_id;
    int32_t seq_no;
    const uint8_t *body;
    size_t body_len;
} mg_mt_envelope;

uint64_t mg_mt_auth_key_id(const uint8_t auth_key[MG_MT_AUTH_KEY_LEN]);
int64_t mg_mt_make_msg_id(int64_t time_offset_sec, uint32_t *counter, int is_client);

mg_status mg_mt_encrypt_packet(const uint8_t auth_key[MG_MT_AUTH_KEY_LEN],
                               const mg_mt_envelope *env,
                               mg_writer *out);

mg_status mg_mt_decrypt_packet(const uint8_t auth_key[MG_MT_AUTH_KEY_LEN],
                               const uint8_t *packet, size_t packet_len,
                               mg_writer *plain_storage,
                               mg_mt_envelope *out_env);

#endif
