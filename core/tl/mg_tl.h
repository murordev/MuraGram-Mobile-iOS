#ifndef MG_TL_H
#define MG_TL_H

#include <stddef.h>
#include <stdint.h>

#include "mg_arena.h"
#include "mg_bytes.h"
#include "mg_status.h"
#include "mg_tl_schema.h"

typedef enum mg_tl_vkind {
    MG_TL_V_I32 = 1,
    MG_TL_V_I64,
    MG_TL_V_F64,
    MG_TL_V_BYTES,
    MG_TL_V_TRUE,
    MG_TL_V_OBJ,
    MG_TL_V_VEC
} mg_tl_vkind;

typedef struct mg_tl_value mg_tl_value;

struct mg_tl_value {
    uint8_t kind;
    union {
        int32_t i32;
        int64_t i64;
        double f64;
        struct {
            const uint8_t *data;
            uint32_t len;
        } bytes;
        struct {
            const mg_tl_ctor *ctor;
            mg_tl_value **fields;
        } obj;
        struct {
            uint32_t count;
            mg_tl_value **items;
        } vec;
    } u;
};

typedef struct mg_tl_limits {
    uint32_t max_depth;
    uint32_t max_values;
    uint32_t max_inflate;
    int borrow_bytes;
} mg_tl_limits;

extern const mg_tl_limits mg_tl_default_limits;

typedef struct mg_tl_error {
    const char *ctor;
    const char *field;
} mg_tl_error;

const mg_tl_ctor *mg_tl_find_ctor(uint32_t id);
const mg_tl_ctor *mg_tl_find_ctor_by_name(const char *name);
const mg_tl_field *mg_tl_ctor_fields(const mg_tl_ctor *ctor);
int mg_tl_field_index(const mg_tl_ctor *ctor, const char *name);
const char *mg_tl_result_type_name(const mg_tl_ctor *ctor);

mg_status mg_tl_decode(mg_arena *arena, const mg_tl_limits *limits, uint16_t type_ref,
                       const uint8_t *data, size_t len, size_t *consumed, mg_tl_value **out);
mg_status mg_tl_decode_all(mg_arena *arena, const mg_tl_limits *limits, uint16_t type_ref,
                           const uint8_t *data, size_t len, mg_tl_value **out);
mg_status mg_tl_unpack_gzip(const uint8_t *data, size_t len, mg_writer *out);
mg_status mg_tl_encode(const mg_tl_value *value, mg_writer *w, mg_tl_error *error);
mg_status mg_tl_result_ref(const mg_tl_value *request, uint16_t *ref);

mg_tl_value *mg_tl_new_i32(mg_arena *a, int32_t v);
mg_tl_value *mg_tl_new_i64(mg_arena *a, int64_t v);
mg_tl_value *mg_tl_new_f64(mg_arena *a, double v);
mg_tl_value *mg_tl_new_bytes(mg_arena *a, const void *data, size_t len);
mg_tl_value *mg_tl_new_str(mg_arena *a, const char *s);
mg_tl_value *mg_tl_new_vec(mg_arena *a, uint32_t count);
mg_tl_value *mg_tl_new_obj(mg_arena *a, const char *ctor_name);
mg_tl_value *mg_tl_new_obj_ctor(mg_arena *a, const mg_tl_ctor *ctor);
mg_status mg_tl_vec_set(mg_tl_value *vec, uint32_t index, mg_tl_value *item);

mg_status mg_tl_set(mg_tl_value *obj, const char *field, mg_tl_value *value);
mg_status mg_tl_set_i32(mg_arena *a, mg_tl_value *obj, const char *field, int32_t v);
mg_status mg_tl_set_i64(mg_arena *a, mg_tl_value *obj, const char *field, int64_t v);
mg_status mg_tl_set_f64(mg_arena *a, mg_tl_value *obj, const char *field, double v);
mg_status mg_tl_set_bytes(mg_arena *a, mg_tl_value *obj, const char *field, const void *data, size_t len);
mg_status mg_tl_set_str(mg_arena *a, mg_tl_value *obj, const char *field, const char *s);
mg_status mg_tl_set_flag(mg_tl_value *obj, const char *field);
mg_status mg_tl_clear(mg_tl_value *obj, const char *field);
mg_status mg_tl_set_i64_vec(mg_arena *a, mg_tl_value *obj, const char *field, const int64_t *v, uint32_t count);
mg_status mg_tl_set_i32_vec(mg_arena *a, mg_tl_value *obj, const char *field, const int32_t *v, uint32_t count);

const mg_tl_value *mg_tl_get(const mg_tl_value *obj, const char *field);
uint32_t mg_tl_id(const mg_tl_value *obj);
int mg_tl_is(const mg_tl_value *obj, uint32_t id);
int mg_tl_has(const mg_tl_value *obj, const char *field);
mg_status mg_tl_get_i32(const mg_tl_value *obj, const char *field, int32_t *out);
mg_status mg_tl_get_i64(const mg_tl_value *obj, const char *field, int64_t *out);
mg_status mg_tl_get_f64(const mg_tl_value *obj, const char *field, double *out);
mg_status mg_tl_get_bytes(const mg_tl_value *obj, const char *field, const uint8_t **data, size_t *len);
mg_status mg_tl_get_obj(const mg_tl_value *obj, const char *field, const mg_tl_value **out);
mg_status mg_tl_get_vec(const mg_tl_value *obj, const char *field, const mg_tl_value **out);

#endif
