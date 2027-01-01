#include "mg_random.h"
#include "mg_endian.h"

#include <Security/SecRandom.h>

mg_status mg_random_bytes(void *out, size_t len) {
    if (!out && len > 0) return MG_E_ARG;
    if (len == 0) return MG_OK;
    if (SecRandomCopyBytes(kSecRandomDefault, len, (uint8_t *)out) != 0) return MG_E_CRYPTO;
    return MG_OK;
}

mg_status mg_random_u64(uint64_t *out) {
    uint8_t buf[8];
    mg_status s;
    if (!out) return MG_E_ARG;
    s = mg_random_bytes(buf, sizeof(buf));
    if (s != MG_OK) return s;
    *out = mg_get_u64le(buf);
    return MG_OK;
}
