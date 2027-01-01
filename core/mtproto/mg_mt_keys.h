#ifndef MG_MT_KEYS_H
#define MG_MT_KEYS_H

#include <stddef.h>
#include <stdint.h>

#include "mg_status.h"

typedef struct mg_mt_rsa_key {
    uint64_t fingerprint;
    const uint8_t *n;
    size_t n_len;
    uint32_t e;
} mg_mt_rsa_key;

const mg_mt_rsa_key *mg_mt_default_keys(int is_test, size_t *count);
mg_status mg_mt_rsa_fingerprint(const uint8_t *n, size_t n_len, uint32_t e, uint64_t *out);
const mg_mt_rsa_key *mg_mt_find_key(const mg_mt_rsa_key *keys, size_t count, uint64_t fingerprint);

#endif
