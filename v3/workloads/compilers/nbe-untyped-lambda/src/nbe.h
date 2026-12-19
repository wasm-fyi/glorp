#ifndef NBE_H
#define NBE_H

#include <stdint.h>
#include <stddef.h>

/* Flat AST node representation shared with WasmGC module (16 bytes per node) */
enum {
    TM_VAR = 0, /* data0 = de Bruijn index */
    TM_LAM = 1, /* data0 = body node idx */
    TM_APP = 2  /* data0 = fn node idx, data1 = arg node idx */
};

typedef struct {
    uint32_t tag;
    uint32_t data0;
    uint32_t data1;
    uint32_t pad;
} FlatTerm;

typedef struct {
    FlatTerm *nodes;
    uint32_t count;
    uint32_t cap;
} TermArena;

void term_arena_init(TermArena *a, uint32_t cap);
int32_t parse_lambda_term(TermArena *a, const char *src, const char *const *free_vars, uint32_t free_count);
int terms_alpha_equal(const FlatTerm *a_nodes, int32_t a_idx, const FlatTerm *b_nodes, int32_t b_idx);
uint64_t hash_normal_form(const FlatTerm *nodes, int32_t idx);

/* Implemented in src/gc_nbe.wat */
extern int32_t gc_nbe_normalize(
    const FlatTerm *in_nodes,
    int32_t root_idx,
    int32_t free_depth,
    FlatTerm *out_nodes,
    int32_t max_out,
    int32_t *out_count
);

#endif
