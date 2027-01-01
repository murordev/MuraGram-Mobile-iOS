#include "mg_tl.h"

#include <stdlib.h>
#include <string.h>
#include <zlib.h>

#define TL_VECTOR_ID 0x1cb5c415u
#define TL_GZIP_ID   0x3072cfa1u
#define ENC_MAX_DEPTH 96u

const mg_tl_limits mg_tl_default_limits = { 64u, 400000u, 16u * 1024u * 1024u, 0 };
static const mg_tl_value tl_true_value = { MG_TL_V_TRUE, { 0 } };

static const mg_tl_type *type_at(uint16_t ref) {
    return ref < mg_tl_type_count ? &mg_tl_types[ref] : NULL;
}

static int is_any_type(uint16_t type_name) {
    return type_name == mg_tl_types[MG_TL_REF_ANY].arg;
}

const mg_tl_ctor *mg_tl_find_ctor(uint32_t id) {
    uint32_t lo = 0, hi = mg_tl_ctor_count;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2u;
        uint32_t cur = mg_tl_ctors[mid].id;
        if (cur == id) return &mg_tl_ctors[mid];
        if (cur < id) lo = mid + 1u;
        else hi = mid;
    }
    return NULL;
}

const mg_tl_ctor *mg_tl_find_ctor_by_name(const char *name) {
    uint32_t lo = 0, hi = mg_tl_ctor_count;
    if (!name) return NULL;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2u;
        const mg_tl_ctor *c = &mg_tl_ctors[mg_tl_ctors_by_name[mid]];
        int cmp = strcmp(c->name, name);
        if (cmp == 0) return c;
        if (cmp < 0) lo = mid + 1u;
        else hi = mid;
    }
    return NULL;
}

const mg_tl_field *mg_tl_ctor_fields(const mg_tl_ctor *ctor) {
    return &mg_tl_fields[ctor->first_field];
}

int mg_tl_field_index(const mg_tl_ctor *ctor, const char *name) {
    const mg_tl_field *f;
    unsigned i;
    if (!ctor || !name) return -1;
    f = mg_tl_ctor_fields(ctor);
    for (i = 0; i < ctor->field_count; ++i) {
        if (strcmp(f[i].name, name) == 0) return (int)i;
    }
    return -1;
}

const char *mg_tl_result_type_name(const mg_tl_ctor *ctor) {
    if (!ctor || type_at(ctor->result)->kind != MG_TL_K_OBJECT) return NULL;
    return mg_tl_type_names[ctor->type_name];
}

typedef struct dctx {
    mg_arena *arena;
    mg_tl_limits limits;
    uint32_t values;
    int in_gzip;
} dctx;

static mg_tl_value *dnew(dctx *d, uint8_t kind) {
    mg_tl_value *v;
    if (d->values >= d->limits.max_values) return NULL;
    v = (mg_tl_value *)mg_arena_calloc(d->arena, 1u, sizeof(*v));
    if (!v) return NULL;
    d->values++;
    v->kind = kind;
    return v;
}

static mg_status read_tl_string(mg_reader *r, const uint8_t **data, uint32_t *len) {
    uint8_t first = 0;
    uint32_t n = 0, total = 0;
    mg_slice sl;
    mg_status s = mg_read_bytes(r, &first, 1u);
    if (s != MG_OK) return s;
    if (first < 254u) {
        n = first;
        total = 1u + n;
    } else if (first == 254u) {
        uint8_t b[3];
        s = mg_read_bytes(r, b, 3u);
        if (s != MG_OK) return s;
        n = (uint32_t)b[0] | ((uint32_t)b[1] << 8) | ((uint32_t)b[2] << 16);
        total = 4u + n;
    } else {
        return MG_E_FORMAT;
    }
    s = mg_read_slice(r, n, &sl);
    if (s != MG_OK) return s;
    *data = n ? sl.data : (const uint8_t *)"";
    *len = n;
    if (total % 4u) {
        mg_slice pad;
        s = mg_read_slice(r, 4u - (total % 4u), &pad);
        if (s != MG_OK) return s;
    }
    return MG_OK;
}

static mg_status inflate_tl_string(mg_reader *r, mg_writer *out) {
    const uint8_t *packed = NULL;
    uint32_t packed_len = 0;
    uint8_t chunk[4096];
    z_stream zs;
    size_t mark = out->len;
    int zr;
    mg_status s = read_tl_string(r, &packed, &packed_len);
    if (s != MG_OK) return s;

    memset(&zs, 0, sizeof(zs));
    zr = inflateInit2(&zs, 15 + 32);
    if (zr != Z_OK) return zr == Z_MEM_ERROR ? MG_E_NOMEM : MG_E_FORMAT;

    zs.next_in = (Bytef *)(uintptr_t)packed;
    zs.avail_in = packed_len;
    do {
        size_t got;
        zs.next_out = chunk;
        zs.avail_out = sizeof(chunk);
        zr = inflate(&zs, Z_NO_FLUSH);
        got = sizeof(chunk) - zs.avail_out;
        if (zr != Z_OK && zr != Z_STREAM_END) {
            s = zr == Z_MEM_ERROR ? MG_E_NOMEM : MG_E_FORMAT;
            break;
        }
        s = mg_write_bytes(out, chunk, got);
        if (s != MG_OK) break;
        if (zr == Z_OK && zs.avail_in == 0 && zs.avail_out != 0) {
            s = MG_E_TRUNCATED;
            break;
        }
    } while (zr != Z_STREAM_END);

    if (s == MG_OK && zs.avail_in != 0) s = MG_E_FORMAT;
    inflateEnd(&zs);
    if (s != MG_OK) out->len = mark;
    return s;
}

mg_status mg_tl_unpack_gzip(const uint8_t *data, size_t len, mg_writer *out) {
    mg_reader r;
    uint32_t id = 0;
    size_t mark;
    mg_status s;
    if (!data || !out) return MG_E_ARG;
    if (len < 4u) return MG_E_TRUNCATED;
    mg_reader_init(&r, data, len);
    s = mg_read_u32le(&r, &id);
    if (s != MG_OK) return s;
    if (id != TL_GZIP_ID) return MG_E_FORMAT;
    mark = out->len;
    s = inflate_tl_string(&r, out);
    if (s == MG_OK && mg_reader_left(&r) != 0) s = MG_E_FORMAT;
    if (s != MG_OK) out->len = mark;
    return s;
}

static mg_status dec_type(dctx *d, mg_reader *r, uint16_t ref, uint32_t depth, mg_tl_value **out);

static mg_status dec_gzip(dctx *d, mg_reader *r, uint16_t ref, uint32_t depth, mg_tl_value **out) {
    mg_writer plain;
    mg_reader inner;
    dctx sub;
    uint8_t *kept;
    size_t len;
    mg_status s;
    if (d->in_gzip) return MG_E_FORMAT;
    mg_writer_init(&plain, 1024u, d->limits.max_inflate);
    s = inflate_tl_string(r, &plain);
    if (s != MG_OK) {
        mg_writer_free(&plain);
        return s;
    }
    len = plain.len;
    kept = (uint8_t *)mg_arena_alloc(d->arena, len ? len : 1u, 1u);
    if (!kept) {
        mg_writer_free(&plain);
        return MG_E_LIMIT;
    }
    if (len) memcpy(kept, plain.data, len);
    mg_writer_free(&plain);
    mg_reader_init(&inner, kept, len);
    sub = *d;
    sub.in_gzip = 1;
    s = dec_type(&sub, &inner, ref, depth, out);
    d->values = sub.values;
    if (s != MG_OK) return s == MG_E_TRUNCATED ? MG_E_FORMAT : s;
    if (mg_reader_left(&inner) != 0) return MG_E_FORMAT;
    return MG_OK;
}

static mg_status dec_fields(dctx *d, mg_reader *r, const mg_tl_ctor *ctor, uint32_t depth, mg_tl_value **out) {
    mg_tl_value *v = dnew(d, MG_TL_V_OBJ);
    const mg_tl_field *f = mg_tl_ctor_fields(ctor);
    unsigned i;
    if (!v) return MG_E_LIMIT;
    v->u.obj.ctor = ctor;
    v->u.obj.fields = NULL;
    if (ctor->field_count) {
        v->u.obj.fields = (mg_tl_value **)mg_arena_calloc(d->arena, ctor->field_count, sizeof(mg_tl_value *));
        if (!v->u.obj.fields) return MG_E_LIMIT;
    }
    for (i = 0; i < ctor->field_count; ++i) {
        const mg_tl_type *t = type_at(f[i].type);
        mg_status s;
        if (f[i].flags_field != MG_TL_NO_FLAGS) {
            const mg_tl_value *fv = v->u.obj.fields[f[i].flags_field];
            if (!fv || !((uint32_t)fv->u.i32 & (1u << f[i].flag_bit))) continue;
            if (t->kind == MG_TL_K_TRUE) {
                v->u.obj.fields[i] = (mg_tl_value *)(uintptr_t)&tl_true_value;
                continue;
            }
        }
        s = dec_type(d, r, f[i].type, depth + 1u, &v->u.obj.fields[i]);
        if (s != MG_OK) return s;
    }
    *out = v;
    return MG_OK;
}

static mg_status dec_bytes_value(dctx *d, mg_reader *r, size_t fixed, mg_tl_value **out) {
    const uint8_t *p = NULL;
    uint32_t n = 0;
    mg_tl_value *v;
    mg_status s;
    if (fixed) {
        mg_slice sl;
        s = mg_read_slice(r, fixed, &sl);
        if (s != MG_OK) return s;
        p = sl.data;
        n = (uint32_t)fixed;
    } else {
        s = read_tl_string(r, &p, &n);
        if (s != MG_OK) return s;
    }
    v = dnew(d, MG_TL_V_BYTES);
    if (!v) return MG_E_LIMIT;
    if (d->limits.borrow_bytes && !d->in_gzip) {
        v->u.bytes.data = p;
    } else {
        uint8_t *copy = (uint8_t *)mg_arena_alloc(d->arena, (size_t)n + 1u, 1u);
        if (!copy) return MG_E_LIMIT;
        if (n) memcpy(copy, p, n);
        copy[n] = 0;
        v->u.bytes.data = copy;
    }
    v->u.bytes.len = n;
    *out = v;
    return MG_OK;
}

static mg_status dec_object(dctx *d, mg_reader *r, const mg_tl_type *t, uint32_t depth, mg_tl_value **out) {
    const mg_tl_ctor *ctor;
    int any = is_any_type(t->arg);
    if (t->bare) {
        int32_t ci = mg_tl_bare_ctor[t->arg];
        if (ci < 0) return MG_E_UNSUPPORTED;
        ctor = &mg_tl_ctors[ci];
    } else {
        uint32_t id = 0;
        mg_status s = mg_read_u32le(r, &id);
        if (s != MG_OK) return s;
        if (id == TL_GZIP_ID) return dec_gzip(d, r, (uint16_t)(t - mg_tl_types), depth, out);
        ctor = mg_tl_find_ctor(id);
        if (!ctor) return MG_E_UNSUPPORTED;
        if (!any && (ctor->is_function || ctor->type_name != t->arg)) return MG_E_FORMAT;
    }
    return dec_fields(d, r, ctor, depth, out);
}

static mg_status dec_type(dctx *d, mg_reader *r, uint16_t ref, uint32_t depth, mg_tl_value **out) {
    const mg_tl_type *t = type_at(ref);
    mg_tl_value *v;
    mg_status s;
    if (!t) return MG_E_ARG;
    if (depth > d->limits.max_depth) return MG_E_LIMIT;
    switch (t->kind) {
    case MG_TL_K_INT:
    case MG_TL_K_FLAGS: {
        int32_t x = 0;
        s = mg_read_i32le(r, &x);
        if (s != MG_OK) return s;
        v = dnew(d, MG_TL_V_I32);
        if (!v) return MG_E_LIMIT;
        v->u.i32 = x;
        *out = v;
        return MG_OK;
    }
    case MG_TL_K_LONG: {
        int64_t x = 0;
        s = mg_read_i64le(r, &x);
        if (s != MG_OK) return s;
        v = dnew(d, MG_TL_V_I64);
        if (!v) return MG_E_LIMIT;
        v->u.i64 = x;
        *out = v;
        return MG_OK;
    }
    case MG_TL_K_DOUBLE: {
        double f = 0.0;
        s = mg_read_f64le(r, &f);
        if (s != MG_OK) return s;
        v = dnew(d, MG_TL_V_F64);
        if (!v) return MG_E_LIMIT;
        v->u.f64 = f;
        *out = v;
        return MG_OK;
    }
    case MG_TL_K_INT128: return dec_bytes_value(d, r, 16u, out);
    case MG_TL_K_INT256: return dec_bytes_value(d, r, 32u, out);
    case MG_TL_K_STRING:
    case MG_TL_K_BYTES:  return dec_bytes_value(d, r, 0u, out);
    case MG_TL_K_TRUE:
        *out = (mg_tl_value *)(uintptr_t)&tl_true_value;
        return MG_OK;
    case MG_TL_K_OBJECT:
        return dec_object(d, r, t, depth, out);
    case MG_TL_K_GENERIC:
        return dec_object(d, r, &mg_tl_types[MG_TL_REF_ANY], depth, out);
    case MG_TL_K_VECTOR: {
        uint32_t count = 0, i;
        if (!t->bare) {
            uint32_t id = 0;
            s = mg_read_u32le(r, &id);
            if (s != MG_OK) return s;
            if (id == TL_GZIP_ID) return dec_gzip(d, r, ref, depth, out);
            if (id != TL_VECTOR_ID) return MG_E_FORMAT;
        }
        s = mg_read_u32le(r, &count);
        if (s != MG_OK) return s;
        if (count > mg_reader_left(r) / 4u) return MG_E_FORMAT;
        v = dnew(d, MG_TL_V_VEC);
        if (!v) return MG_E_LIMIT;
        v->u.vec.count = count;
        v->u.vec.items = NULL;
        if (count) {
            v->u.vec.items = (mg_tl_value **)mg_arena_calloc(d->arena, count, sizeof(mg_tl_value *));
            if (!v->u.vec.items) return MG_E_LIMIT;
        }
        for (i = 0; i < count; ++i) {
            s = dec_type(d, r, t->arg, depth + 1u, &v->u.vec.items[i]);
            if (s != MG_OK) return s;
        }
        *out = v;
        return MG_OK;
    }
    }
    return MG_E_UNSUPPORTED;
}

mg_status mg_tl_decode(mg_arena *arena, const mg_tl_limits *limits, uint16_t type_ref,
                       const uint8_t *data, size_t len, size_t *consumed, mg_tl_value **out) {
    dctx d;
    mg_reader r;
    mg_status s;
    if (out) *out = NULL;
    if (consumed) *consumed = 0;
    if (!arena || !out || (len && !data)) return MG_E_ARG;
    d.arena = arena;
    d.limits = limits ? *limits : mg_tl_default_limits;
    d.values = 0;
    d.in_gzip = 0;
    mg_reader_init(&r, data, len);
    s = dec_type(&d, &r, type_ref, 0u, out);
    if (s != MG_OK) {
        *out = NULL;
        return s;
    }
    if (consumed) *consumed = r.pos;
    return MG_OK;
}

mg_status mg_tl_decode_all(mg_arena *arena, const mg_tl_limits *limits, uint16_t type_ref,
                           const uint8_t *data, size_t len, mg_tl_value **out) {
    size_t used = 0;
    mg_status s = mg_tl_decode(arena, limits, type_ref, data, len, &used, out);
    if (s != MG_OK) return s;
    if (used != len) {
        *out = NULL;
        return MG_E_FORMAT;
    }
    return MG_OK;
}

static mg_status write_tl_string(mg_writer *w, const uint8_t *data, size_t len) {
    static const uint8_t zeros[4] = { 0, 0, 0, 0 };
    size_t total;
    mg_status s;
    if (len >= 0x1000000u) return MG_E_LIMIT;
    if (len < 254u) {
        s = mg_write_u8(w, (uint8_t)len);
        total = 1u + len;
    } else {
        uint8_t h[4];
        h[0] = 254u;
        h[1] = (uint8_t)len;
        h[2] = (uint8_t)(len >> 8);
        h[3] = (uint8_t)(len >> 16);
        s = mg_write_bytes(w, h, 4u);
        total = 4u + len;
    }
    if (s != MG_OK) return s;
    if (len > 0) {
        s = mg_write_bytes(w, data, len);
        if (s != MG_OK) return s;
    }
    if (total % 4u) return mg_write_bytes(w, zeros, 4u - (total % 4u));
    return MG_OK;
}

static mg_status fail_at(mg_tl_error *err, const mg_tl_ctor *ctor, const char *field, mg_status s) {
    if (err) {
        err->ctor = ctor ? ctor->name : NULL;
        err->field = field;
    }
    return s;
}

static mg_status enc_type(mg_writer *w, const mg_tl_value *v, uint16_t ref, uint32_t depth,
                          const mg_tl_ctor *owner, const char *field, mg_tl_error *err);

static mg_status enc_object(mg_writer *w, const mg_tl_value *v, int boxed, uint32_t depth, mg_tl_error *err) {
    const mg_tl_ctor *ctor = v->u.obj.ctor;
    const mg_tl_field *f = mg_tl_ctor_fields(ctor);
    unsigned i, j;
    mg_status s;
    if (depth > ENC_MAX_DEPTH) return fail_at(err, ctor, NULL, MG_E_LIMIT);
    if (boxed) {
        s = mg_write_u32le(w, ctor->id);
        if (s != MG_OK) return s;
    }
    for (i = 0; i < ctor->field_count; ++i) {
        const mg_tl_type *t = type_at(f[i].type);
        const mg_tl_value *fv = v->u.obj.fields[i];
        if (t->kind == MG_TL_K_FLAGS) {
            uint32_t word = 0;
            for (j = 0; j < ctor->field_count; ++j) {
                if (f[j].flags_field == i && v->u.obj.fields[j]) word |= (1u << f[j].flag_bit);
            }
            s = mg_write_u32le(w, word);
            if (s != MG_OK) return s;
            continue;
        }
        if (!fv) {
            if (f[i].flags_field != MG_TL_NO_FLAGS || t->kind == MG_TL_K_TRUE) continue;
            return fail_at(err, ctor, f[i].name, MG_E_ARG);
        }
        if (t->kind == MG_TL_K_TRUE) continue;
        s = enc_type(w, fv, f[i].type, depth + 1u, ctor, f[i].name, err);
        if (s != MG_OK) return s;
    }
    return MG_OK;
}

static int value_fits(const mg_tl_type *t, const mg_tl_value *v) {
    switch (t->kind) {
    case MG_TL_K_INT:
    case MG_TL_K_FLAGS:   return v->kind == MG_TL_V_I32;
    case MG_TL_K_LONG:    return v->kind == MG_TL_V_I64;
    case MG_TL_K_DOUBLE:  return v->kind == MG_TL_V_F64;
    case MG_TL_K_INT128:  return v->kind == MG_TL_V_BYTES && v->u.bytes.len == 16u;
    case MG_TL_K_INT256:  return v->kind == MG_TL_V_BYTES && v->u.bytes.len == 32u;
    case MG_TL_K_STRING:
    case MG_TL_K_BYTES:   return v->kind == MG_TL_V_BYTES;
    case MG_TL_K_TRUE:    return v->kind == MG_TL_V_TRUE;
    case MG_TL_K_OBJECT:
        if (v->kind != MG_TL_V_OBJ) return 0;
        if (is_any_type(t->arg)) return 1;
        return !v->u.obj.ctor->is_function && v->u.obj.ctor->type_name == t->arg;
    case MG_TL_K_VECTOR:  return v->kind == MG_TL_V_VEC;
    case MG_TL_K_GENERIC: return v->kind == MG_TL_V_OBJ;
    }
    return 0;
}

static mg_status enc_type(mg_writer *w, const mg_tl_value *v, uint16_t ref, uint32_t depth,
                          const mg_tl_ctor *owner, const char *field, mg_tl_error *err) {
    const mg_tl_type *t = type_at(ref);
    mg_status s;
    if (!t || !v) return fail_at(err, owner, field, MG_E_ARG);
    if (depth > ENC_MAX_DEPTH) return fail_at(err, owner, field, MG_E_LIMIT);
    if (!value_fits(t, v)) return fail_at(err, owner, field, MG_E_ARG);
    switch (t->kind) {
    case MG_TL_K_INT:
    case MG_TL_K_FLAGS:   return mg_write_i32le(w, v->u.i32);
    case MG_TL_K_LONG:    return mg_write_i64le(w, v->u.i64);
    case MG_TL_K_DOUBLE:  return mg_write_f64le(w, v->u.f64);
    case MG_TL_K_INT128:
    case MG_TL_K_INT256:  return mg_write_bytes(w, v->u.bytes.data, v->u.bytes.len);
    case MG_TL_K_STRING:
    case MG_TL_K_BYTES:   return write_tl_string(w, v->u.bytes.data, v->u.bytes.len);
    case MG_TL_K_TRUE:    return MG_OK;
    case MG_TL_K_OBJECT:  return enc_object(w, v, !t->bare, depth, err);
    case MG_TL_K_GENERIC: return enc_object(w, v, 1, depth, err);
    case MG_TL_K_VECTOR: {
        uint32_t i;
        if (!t->bare) {
            s = mg_write_u32le(w, TL_VECTOR_ID);
            if (s != MG_OK) return s;
        }
        s = mg_write_u32le(w, v->u.vec.count);
        if (s != MG_OK) return s;
        for (i = 0; i < v->u.vec.count; ++i) {
            if (!v->u.vec.items[i]) return fail_at(err, owner, field, MG_E_ARG);
            s = enc_type(w, v->u.vec.items[i], t->arg, depth + 1u, owner, field, err);
            if (s != MG_OK) return s;
        }
        return MG_OK;
    }
    }
    return MG_E_UNSUPPORTED;
}

mg_status mg_tl_encode(const mg_tl_value *value, mg_writer *w, mg_tl_error *error) {
    if (error) { error->ctor = NULL; error->field = NULL; }
    if (!value || !w || value->kind != MG_TL_V_OBJ || !value->u.obj.ctor) return MG_E_ARG;
    return enc_object(w, value, 1, 0u, error);
}

mg_status mg_tl_result_ref(const mg_tl_value *request, uint16_t *ref) {
    if (!request || !ref || request->kind != MG_TL_V_OBJ || !request->u.obj.ctor) return MG_E_ARG;
    *ref = request->u.obj.ctor->result;
    return MG_OK;
}

mg_tl_value *mg_tl_new_i32(mg_arena *a, int32_t v) {
    mg_tl_value *x = (mg_tl_value *)mg_arena_calloc(a, 1u, sizeof(*x));
    if (!x) return NULL;
    x->kind = MG_TL_V_I32;
    x->u.i32 = v;
    return x;
}

mg_tl_value *mg_tl_new_i64(mg_arena *a, int64_t v) {
    mg_tl_value *x = (mg_tl_value *)mg_arena_calloc(a, 1u, sizeof(*x));
    if (!x) return NULL;
    x->kind = MG_TL_V_I64;
    x->u.i64 = v;
    return x;
}

mg_tl_value *mg_tl_new_f64(mg_arena *a, double v) {
    mg_tl_value *x = (mg_tl_value *)mg_arena_calloc(a, 1u, sizeof(*x));
    if (!x) return NULL;
    x->kind = MG_TL_V_F64;
    x->u.f64 = v;
    return x;
}

mg_tl_value *mg_tl_new_bytes(mg_arena *a, const void *data, size_t len) {
    mg_tl_value *x;
    uint8_t *copy;
    if (!a || (len && !data) || len >= 0x1000000u) return NULL;
    x = (mg_tl_value *)mg_arena_calloc(a, 1u, sizeof(*x));
    copy = (uint8_t *)mg_arena_alloc(a, len + 1u, 1u);
    if (!x || !copy) return NULL;
    if (len) memcpy(copy, data, len);
    copy[len] = 0;
    x->kind = MG_TL_V_BYTES;
    x->u.bytes.data = copy;
    x->u.bytes.len = (uint32_t)len;
    return x;
}

mg_tl_value *mg_tl_new_str(mg_arena *a, const char *s) {
    return mg_tl_new_bytes(a, s ? s : "", s ? strlen(s) : 0u);
}

mg_tl_value *mg_tl_new_vec(mg_arena *a, uint32_t count) {
    mg_tl_value *x = (mg_tl_value *)mg_arena_calloc(a, 1u, sizeof(*x));
    if (!x) return NULL;
    x->kind = MG_TL_V_VEC;
    x->u.vec.count = count;
    if (count) {
        x->u.vec.items = (mg_tl_value **)mg_arena_calloc(a, count, sizeof(mg_tl_value *));
        if (!x->u.vec.items) return NULL;
    }
    return x;
}

mg_tl_value *mg_tl_new_obj_ctor(mg_arena *a, const mg_tl_ctor *ctor) {
    mg_tl_value *x;
    if (!a || !ctor) return NULL;
    x = (mg_tl_value *)mg_arena_calloc(a, 1u, sizeof(*x));
    if (!x) return NULL;
    x->kind = MG_TL_V_OBJ;
    x->u.obj.ctor = ctor;
    if (ctor->field_count) {
        x->u.obj.fields = (mg_tl_value **)mg_arena_calloc(a, ctor->field_count, sizeof(mg_tl_value *));
        if (!x->u.obj.fields) return NULL;
    }
    return x;
}

mg_tl_value *mg_tl_new_obj(mg_arena *a, const char *ctor_name) {
    return mg_tl_new_obj_ctor(a, mg_tl_find_ctor_by_name(ctor_name));
}

mg_status mg_tl_vec_set(mg_tl_value *vec, uint32_t index, mg_tl_value *item) {
    if (!vec || vec->kind != MG_TL_V_VEC || index >= vec->u.vec.count || !item) return MG_E_ARG;
    vec->u.vec.items[index] = item;
    return MG_OK;
}

mg_status mg_tl_set(mg_tl_value *obj, const char *field, mg_tl_value *value) {
    int idx;
    if (!obj || obj->kind != MG_TL_V_OBJ || !obj->u.obj.ctor || !field) return MG_E_ARG;
    idx = mg_tl_field_index(obj->u.obj.ctor, field);
    if (idx < 0) return MG_E_NOTFOUND;
    obj->u.obj.fields[idx] = value;
    return MG_OK;
}

mg_status mg_tl_set_i32(mg_arena *a, mg_tl_value *obj, const char *field, int32_t v) {
    mg_tl_value *x = mg_tl_new_i32(a, v);
    return x ? mg_tl_set(obj, field, x) : MG_E_NOMEM;
}

mg_status mg_tl_set_i64(mg_arena *a, mg_tl_value *obj, const char *field, int64_t v) {
    mg_tl_value *x = mg_tl_new_i64(a, v);
    return x ? mg_tl_set(obj, field, x) : MG_E_NOMEM;
}

mg_status mg_tl_set_f64(mg_arena *a, mg_tl_value *obj, const char *field, double v) {
    mg_tl_value *x = mg_tl_new_f64(a, v);
    return x ? mg_tl_set(obj, field, x) : MG_E_NOMEM;
}

mg_status mg_tl_set_bytes(mg_arena *a, mg_tl_value *obj, const char *field, const void *data, size_t len) {
    mg_tl_value *x = mg_tl_new_bytes(a, data, len);
    return x ? mg_tl_set(obj, field, x) : MG_E_NOMEM;
}

mg_status mg_tl_set_str(mg_arena *a, mg_tl_value *obj, const char *field, const char *s) {
    mg_tl_value *x = mg_tl_new_str(a, s);
    return x ? mg_tl_set(obj, field, x) : MG_E_NOMEM;
}

mg_status mg_tl_set_flag(mg_tl_value *obj, const char *field) {
    return mg_tl_set(obj, field, (mg_tl_value *)(uintptr_t)&tl_true_value);
}

mg_status mg_tl_clear(mg_tl_value *obj, const char *field) {
    return mg_tl_set(obj, field, NULL);
}

mg_status mg_tl_set_i64_vec(mg_arena *a, mg_tl_value *obj, const char *field, const int64_t *v, uint32_t count) {
    mg_tl_value *vec = mg_tl_new_vec(a, count);
    uint32_t i;
    if (!vec) return MG_E_NOMEM;
    for (i = 0; i < count; ++i) {
        mg_tl_value *it = mg_tl_new_i64(a, v[i]);
        if (!it) return MG_E_NOMEM;
        mg_tl_vec_set(vec, i, it);
    }
    return mg_tl_set(obj, field, vec);
}

mg_status mg_tl_set_i32_vec(mg_arena *a, mg_tl_value *obj, const char *field, const int32_t *v, uint32_t count) {
    mg_tl_value *vec = mg_tl_new_vec(a, count);
    uint32_t i;
    if (!vec) return MG_E_NOMEM;
    for (i = 0; i < count; ++i) {
        mg_tl_value *it = mg_tl_new_i32(a, v[i]);
        if (!it) return MG_E_NOMEM;
        mg_tl_vec_set(vec, i, it);
    }
    return mg_tl_set(obj, field, vec);
}

const mg_tl_value *mg_tl_get(const mg_tl_value *obj, const char *field) {
    int idx;
    if (!obj || obj->kind != MG_TL_V_OBJ || !obj->u.obj.ctor || !field) return NULL;
    idx = mg_tl_field_index(obj->u.obj.ctor, field);
    return idx >= 0 ? obj->u.obj.fields[idx] : NULL;
}

uint32_t mg_tl_id(const mg_tl_value *obj) {
    return (obj && obj->kind == MG_TL_V_OBJ && obj->u.obj.ctor) ? obj->u.obj.ctor->id : 0u;
}

int mg_tl_is(const mg_tl_value *obj, uint32_t id) {
    return mg_tl_id(obj) == id;
}

int mg_tl_has(const mg_tl_value *obj, const char *field) {
    return mg_tl_get(obj, field) != NULL;
}

mg_status mg_tl_get_i32(const mg_tl_value *obj, const char *field, int32_t *out) {
    const mg_tl_value *v = mg_tl_get(obj, field);
    if (!v || v->kind != MG_TL_V_I32 || !out) return MG_E_NOTFOUND;
    *out = v->u.i32;
    return MG_OK;
}

mg_status mg_tl_get_i64(const mg_tl_value *obj, const char *field, int64_t *out) {
    const mg_tl_value *v = mg_tl_get(obj, field);
    if (!v || v->kind != MG_TL_V_I64 || !out) return MG_E_NOTFOUND;
    *out = v->u.i64;
    return MG_OK;
}

mg_status mg_tl_get_f64(const mg_tl_value *obj, const char *field, double *out) {
    const mg_tl_value *v = mg_tl_get(obj, field);
    if (!v || v->kind != MG_TL_V_F64 || !out) return MG_E_NOTFOUND;
    *out = v->u.f64;
    return MG_OK;
}

mg_status mg_tl_get_bytes(const mg_tl_value *obj, const char *field, const uint8_t **data, size_t *len) {
    const mg_tl_value *v = mg_tl_get(obj, field);
    if (!v || v->kind != MG_TL_V_BYTES || !data || !len) return MG_E_NOTFOUND;
    *data = v->u.bytes.data;
    *len = v->u.bytes.len;
    return MG_OK;
}

mg_status mg_tl_get_obj(const mg_tl_value *obj, const char *field, const mg_tl_value **out) {
    const mg_tl_value *v = mg_tl_get(obj, field);
    if (!v || v->kind != MG_TL_V_OBJ || !out) return MG_E_NOTFOUND;
    *out = v;
    return MG_OK;
}

mg_status mg_tl_get_vec(const mg_tl_value *obj, const char *field, const mg_tl_value **out) {
    const mg_tl_value *v = mg_tl_get(obj, field);
    if (!v || v->kind != MG_TL_V_VEC || !out) return MG_E_NOTFOUND;
    *out = v;
    return MG_OK;
}
