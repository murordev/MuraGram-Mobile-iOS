#ifndef MG_MT_TRANSPORT_H
#define MG_MT_TRANSPORT_H

#include <stddef.h>
#include <stdint.h>

#include "mg_bytes.h"
#include "mg_status.h"

typedef struct mg_mt_transport mg_mt_transport;

mg_mt_transport *mg_mt_transport_new(void);
void mg_mt_transport_free(mg_mt_transport *t);

mg_status mg_mt_transport_connect(mg_mt_transport *t, const char *host, uint16_t port,
                                  int16_t dc_id, int obfuscated, int timeout_ms);
void mg_mt_transport_close(mg_mt_transport *t);
int mg_mt_transport_is_connected(const mg_mt_transport *t);

mg_status mg_mt_transport_send(mg_mt_transport *t, const uint8_t *payload, size_t len);
mg_status mg_mt_transport_recv(mg_mt_transport *t, mg_writer *out_payload, int timeout_ms);
int mg_mt_transport_has_data(mg_mt_transport *t, int timeout_ms);

#endif
