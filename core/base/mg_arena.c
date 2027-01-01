#include "mg_arena.h"
#include "mg_bytes.h"

#include <stdlib.h>
#include <string.h>

struct mg_arena_block {
    mg_arena_block *next;
    size_t cap;
    size_t used;
    uint8_t data[1];
};

static size_t align_up(size_t v, size_t align) {
    size_t m = align ? (align - 1u) : 0u;
    if (v > SIZE_MAX - m) return SIZE_MAX;
    return (v + m) & ~m;
}

void mg_arena_init(mg_arena *a, size_t block_size, size_t max_bytes) {
    memset(a, 0, sizeof(*a));
    a->block_size = block_size ? block_size : 4096u;
    a->max_bytes = max_bytes ? max_bytes : (32u * 1024u * 1024u);
}

void mg_arena_reset(mg_arena *a) {
    mg_arena_block *b;
    if (!a) return;
    for (b = a->head; b; b = b->next) b->used = 0;
    a->current = a->head;
}

void mg_arena_free(mg_arena *a) {
    mg_arena_block *b;
    if (!a) return;
    b = a->head;
    while (b) {
        mg_arena_block *next = b->next;
        free(b);
        b = next;
    }
    memset(a, 0, sizeof(*a));
}

void mg_arena_free_secure(mg_arena *a) {
    mg_arena_block *b;
    if (!a) return;
    b = a->head;
    while (b) {
        mg_arena_block *next = b->next;
        if (b->cap > 0) mg_secure_zero(b->data, b->cap);
        free(b);
        b = next;
    }
    mg_secure_zero(a, sizeof(*a));
}

void *mg_arena_alloc(mg_arena *a, size_t size, size_t align) {
    mg_arena_block *b;
    size_t req_align = align ? align : sizeof(void *);
    size_t off, end;
    if (!a) return NULL;
    if (size == 0) size = 1;

    for (b = a->current; b; b = b->next) {
        off = align_up(b->used, req_align);
        if (off <= b->cap && size <= b->cap - off) {
            b->used = off + size;
            a->current = b;
            return b->data + off;
        }
    }

    {
        size_t chunk_cap = a->block_size;
        size_t need = size + req_align;
        mg_arena_block *nb;
        if (need > chunk_cap) chunk_cap = need;
        if (chunk_cap > a->max_bytes || a->total_allocated > a->max_bytes - chunk_cap) return NULL;
        nb = (mg_arena_block *)malloc(sizeof(mg_arena_block) + chunk_cap);
        if (!nb) return NULL;
        nb->next = NULL;
        nb->cap = chunk_cap;
        off = align_up(0, req_align);
        end = off + size;
        if (end > chunk_cap) {
            free(nb);
            return NULL;
        }
        nb->used = end;
        if (!a->head) {
            a->head = nb;
        } else {
            mg_arena_block *tail = a->head;
            while (tail->next) tail = tail->next;
            tail->next = nb;
        }
        a->current = nb;
        a->total_allocated += chunk_cap;
        return nb->data + off;
    }
}

void *mg_arena_calloc(mg_arena *a, size_t count, size_t size) {
    void *p;
    if (count > 0 && size > SIZE_MAX / count) return NULL;
    p = mg_arena_alloc(a, count * size, sizeof(void *));
    if (p) memset(p, 0, count * size);
    return p;
}

char *mg_arena_strdup(mg_arena *a, const char *s) {
    size_t len;
    char *copy;
    if (!s) return NULL;
    len = strlen(s);
    copy = (char *)mg_arena_alloc(a, len + 1u, 1u);
    if (!copy) return NULL;
    memcpy(copy, s, len + 1u);
    return copy;
}
