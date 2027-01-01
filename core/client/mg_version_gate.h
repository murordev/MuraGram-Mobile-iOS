#ifndef MG_VERSION_GATE_H
#define MG_VERSION_GATE_H

#include <stddef.h>
#include <stdint.h>

#include "mg_status.h"
#include "mg_store.h"

typedef enum mg_gate_state {
    MG_GATE_PENDING = 0,         /* Not checked yet or offline -> read-only, MTProto blocked */
    MG_GATE_ALLOWED = 1,         /* Server version matches or older -> MTProto allowed */
    MG_GATE_MAINTENANCE = 2,     /* Server returned 'm' -> disabled until server restores */
    MG_GATE_UPDATE_REQUIRED = 3, /* Server has newer version -> update screen */
    MG_GATE_BYPASSED = 4         /* User explicitly skipped until next app launch */
} mg_gate_state;

/* Initializes gate process state and loads any HMAC-signed lock from store. */
void mg_version_gate_init(mg_store *store, const char *bundle_version);

/* Re-reads URLs from sealed per-build table (caller should mg_secure_zero after use). */
void mg_version_gate_get_check_url(int use_http_fallback, char *out_url, size_t cap);
void mg_version_gate_get_update_url(int use_http_fallback, char *out_url, size_t cap);
void mg_version_gate_get_local_version(char *out_ver, size_t cap);

/* Evaluates server response ("1.0.0", "m", "1.0.1", etc.).
   Returns MG_OK on valid recognized response, MG_E_FORMAT if response looks like HTML/captive portal. */
mg_status mg_version_gate_apply_response(mg_store *store,
                                         const char *body,
                                         size_t body_len,
                                         const char *bundle_version,
                                         mg_gate_state *out_state,
                                         char *out_server_ver,
                                         size_t ver_cap);

/* Activates in-memory bypass for the current process lifetime (only from UPDATE_REQUIRED). */
int mg_version_gate_activate_bypass(void);

/* Clears persisted lock (called during data wipe). */
void mg_version_gate_clear_persisted(mg_store *store);

/* Current verified gate state & server version string. */
mg_gate_state mg_version_gate_state(void);
void mg_version_gate_server_version(char *out_ver, size_t cap);

/* Cryptographically verified gate check used by C99 MTProto / RPC layer.
   Returns 1 ONLY if state is ALLOWED or BYPASSED and HMAC seal + version seal verify. */
int mg_version_gate_is_mtproto_allowed(void);

/* Marks offline/read-only state (does not clear an existing persisted block). */
void mg_version_gate_set_offline(int offline);
int mg_version_gate_is_offline(void);

#endif
