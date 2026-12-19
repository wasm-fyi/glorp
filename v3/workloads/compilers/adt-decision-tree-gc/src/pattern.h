#ifndef PATTERN_H
#define PATTERN_H

#include <stdint.h>
#include <stddef.h>

typedef enum {
    CTOR_LIT  = 0,  /* Lit(val), arity 0 (leaf int payload) */
    CTOR_VAR  = 1,  /* Var(id),  arity 0 */
    CTOR_NEG  = 2,  /* Neg(a),   arity 1 */
    CTOR_ADD  = 3,  /* Add(a,b), arity 2 */
    CTOR_MUL  = 4,  /* Mul(a,b), arity 2 */
    CTOR_LET  = 5,  /* Let(id,a,b), arity 2 sub-exprs + id */
    CTOR_CONS = 6,  /* Cons(h,t), arity 2 */
    CTOR_NIL  = 7   /* Nil, arity 0 */
} CtorTag;

typedef enum {
    PAT_WILD = 0,
    PAT_INT  = 1,
    PAT_CTOR = 2
} PatKind;

typedef struct Pat {
    PatKind kind;
    int32_t value;          /* literal value for PAT_INT, or ctor tag for PAT_CTOR */
    uint8_t arity;
    uint8_t _pad[3];
    struct Pat *subs[3];
} Pat;

typedef struct {
    uint32_t col;
    uint8_t depth;
    uint8_t path[6];        /* child field indices 0..2 from column root */
} Occurrence;

typedef struct {
    Pat **pats;             /* length = ncols */
    Occurrence *occs;       /* parallel occurrence descriptors */
    uint32_t action_id;
    uint32_t orig_arm;
} PatRow;

typedef struct {
    PatRow *rows;
    uint32_t nrows;
    uint32_t ncols;
} PatMatrix;

typedef enum {
    DT_FAIL = 0,
    DT_LEAF = 1,
    DT_CAST_TEST = 2,
    DT_SWITCH = 3
} DTKind;

typedef struct DTNode {
    DTKind kind;
    uint32_t action_id;
    Occurrence occ;
    uint32_t ctor_tag;
    uint8_t arity;
    uint32_t ncases;
    uint32_t *case_tags;
    struct DTNode **case_trees;
    struct DTNode *default_tree;
    uint32_t flat_idx;
} DTNode;

/* Flat binary decision tree node read by gc_eval.wat from linear memory (32 bytes each):
 *   word 0: kind (0=FAIL, 1=LEAF, 2=CAST_TEST, 3=SWITCH)
 *   word 1: action_id (for LEAF) or ctor_tag (for CAST_TEST) or ncases (for SWITCH)
 *   word 2: path_len (0..6)
 *   word 3: packed path bytes (p0 | p1<<8 | p2<<16 | p3<<24)
 *   word 4: path4_5 | (arity << 16)
 *   word 5: then_idx (or case_table_off for SWITCH)
 *   word 6: else_idx (default_idx)
 *   word 7: guard_val (for PAT_INT / Lit value match, -1 if wildcard)
 */
typedef struct {
    uint32_t kind;
    uint32_t tag_or_action;
    uint32_t path_len;
    uint32_t path_lo;
    uint32_t path_hi_arity;
    uint32_t then_or_cases;
    uint32_t else_idx;
    int32_t  lit_match;
} FlatDTNode;

/* Flat serialized ADT expression node read by gc_eval.wat (16 bytes each):
 *   word 0: ctor_tag (0..7)
 *   word 1: imm_val (literal int or var id)
 *   word 2: child0 node idx (-1 if none)
 *   word 3: child1 node idx (-1 if none)
 */
typedef struct {
    uint32_t ctor_tag;
    int32_t  imm_val;
    int32_t  child0;
    int32_t  child1;
} FlatExprNode;

__attribute__((import_module("gc_eval"), import_name("eval_dt_suite")))
uint64_t gc_eval_dt_suite(uint32_t flat_dt_ptr, uint32_t flat_dt_len,
                           uint32_t switch_cases_ptr,
                           uint32_t expr_nodes_ptr, uint32_t expr_roots_ptr,
                           uint32_t n_roots);

uint32_t compile_and_eval_adt_trees(void);

#endif
