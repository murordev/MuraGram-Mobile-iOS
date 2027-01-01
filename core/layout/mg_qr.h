#ifndef MG_QR_H
#define MG_QR_H

#include <stddef.h>
#include <stdint.h>

#include "mg_status.h"

#define MG_QR_MAX_VERSION 10
#define MG_QR_MAX_SIDE 57
#define MG_QR_MAX_MODULES (MG_QR_MAX_SIDE * MG_QR_MAX_SIDE)

mg_status mg_qr_encode(const uint8_t *data, size_t len, uint8_t *modules, size_t cap, int *side, int *mask_out);
mg_status mg_qr_encode_min_version(const uint8_t *data, size_t len, int min_version,
                                   uint8_t *modules, size_t cap, int *side, int *mask_out);

#endif
