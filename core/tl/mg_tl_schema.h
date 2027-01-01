#ifndef MG_TL_SCHEMA_H
#define MG_TL_SCHEMA_H

#include <stdint.h>

typedef enum mg_tl_kind {
    MG_TL_K_INT,
    MG_TL_K_LONG,
    MG_TL_K_DOUBLE,
    MG_TL_K_INT128,
    MG_TL_K_INT256,
    MG_TL_K_STRING,
    MG_TL_K_BYTES,
    MG_TL_K_TRUE,
    MG_TL_K_FLAGS,
    MG_TL_K_OBJECT,
    MG_TL_K_VECTOR,
    MG_TL_K_GENERIC
} mg_tl_kind;

typedef struct mg_tl_type {
    uint8_t kind;
    uint8_t bare;
    uint16_t arg;
} mg_tl_type;

#define MG_TL_NO_FLAGS 255

typedef struct mg_tl_field {
    const char *name;
    uint16_t type;
    uint8_t flags_field;
    uint8_t flag_bit;
} mg_tl_field;

typedef struct mg_tl_ctor {
    uint32_t id;
    uint16_t result;
    uint16_t type_name;
    uint32_t first_field;
    uint8_t field_count;
    uint8_t is_function;
    const char *name;
} mg_tl_ctor;

#define MG_TL_REF_ANY 0

extern const uint32_t mg_tl_layer;
extern const char *const mg_tl_type_names[];
extern const uint32_t mg_tl_type_name_count;
extern const mg_tl_type mg_tl_types[];
extern const uint32_t mg_tl_type_count;
extern const int32_t mg_tl_bare_ctor[];
extern const mg_tl_field mg_tl_fields[];
extern const uint32_t mg_tl_field_count;
extern const mg_tl_ctor mg_tl_ctors[];
extern const uint32_t mg_tl_ctor_count;
extern const uint32_t mg_tl_ctors_by_name[];

#endif
