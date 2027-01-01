#ifndef MG_ARENA_H
#define MG_ARENA_H

#include <stddef.h>
#include <stdint.h>

typedef struct mg_arena_block mg_arena_block;

typedef struct mg_arena {
    mg_arena_block *head;
    mg_arena_block *current;
    size_t block_size;
    size_t total_allocated;
    size_t max_bytes;
} mg_arena;

void mg_arena_init(mg_arena *a, size_t block_size, size_t max_bytes);
void mg_arena_reset(mg_arena *a);
void mg_arena_free(mg_arena *a);
void mg_arena_free_secure(mg_arena *a);
void *mg_arena_alloc(mg_arena *a, size_t size, size_t align);
void *mg_arena_calloc(mg_arena *a, size_t count, size_t size);
char *mg_arena_strdup(mg_arena *a, const char *s);

#endif
