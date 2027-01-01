#ifndef MG_MT_HANDSHAKE_H
#define MG_MT_HANDSHAKE_H

#include <stdint.h>

#include "mg_mt_keys.h"
#include "mg_mt_msg.h"
#include "mg_mt_transport.h"
#include "mg_status.h"

typedef struct mg_mt_handshake_result {
    uint8_t auth_key[MG_MT_AUTH_KEY_LEN];
    uint64_t auth_key_id;
    uint64_t server_salt;
    int64_t time_offset_sec;
} mg_mt_handshake_result;

/* Factorizes 64-bit pq = p * q with p <= q using deterministic/Pollard-rho Brent's algorithm. */
mg_status mg_mt_factor_pq(uint64_t pq, uint64_t *p_out, uint64_t *q_out);

/* Performs the full MTProto 2.0 DH key exchange over an already-connected unencrypted transport. */
mg_status mg_mt_perform_handshake(mg_mt_transport *transport,
                                  int16_t dc_id,
                                  int is_test,
                                  mg_mt_handshake_result *out);

#endif
