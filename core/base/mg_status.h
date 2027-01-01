#ifndef MG_STATUS_H
#define MG_STATUS_H

typedef enum mg_status {
    MG_OK = 0,
    MG_E_ARG = -1,
    MG_E_NOMEM = -2,
    MG_E_TRUNCATED = -3,
    MG_E_FORMAT = -4,
    MG_E_LIMIT = -5,
    MG_E_NOTFOUND = -6,
    MG_E_CRYPTO = -7,
    MG_E_SECURITY = -8,
    MG_E_IO = -9,
    MG_E_NET = -10,
    MG_E_STATE = -11,
    MG_E_TIMEOUT = -12,
    MG_E_UNSUPPORTED = -13
} mg_status;

const char *mg_status_str(mg_status s);

#endif
