#include "mg_status.h"

const char *mg_status_str(mg_status s) {
    switch (s) {
        case MG_OK: return "ok";
        case MG_E_ARG: return "invalid argument";
        case MG_E_NOMEM: return "out of memory";
        case MG_E_TRUNCATED: return "truncated input";
        case MG_E_FORMAT: return "invalid format";
        case MG_E_LIMIT: return "limit exceeded";
        case MG_E_NOTFOUND: return "not found";
        case MG_E_CRYPTO: return "crypto failure";
        case MG_E_SECURITY: return "security check failed";
        case MG_E_IO: return "io error";
        case MG_E_NET: return "network error";
        case MG_E_STATE: return "invalid state";
        case MG_E_TIMEOUT: return "timeout";
        case MG_E_UNSUPPORTED: return "unsupported";
        default: return "unknown error";
    }
}
