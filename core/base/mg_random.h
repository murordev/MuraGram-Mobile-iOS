#ifndef MG_RANDOM_H
#define MG_RANDOM_H

#include <stddef.h>
#include <stdint.h>

#include "mg_status.h"

mg_status mg_random_bytes(void *out, size_t len);
mg_status mg_random_u64(uint64_t *out);

#endif
