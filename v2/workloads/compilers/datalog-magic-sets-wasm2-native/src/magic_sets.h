#ifndef MAGIC_SETS_H
#define MAGIC_SETS_H

#include <stdint.h>
#include <stddef.h>

#define MAX_PREDS 32
#define MAX_RULES 64
#define MAX_BODY 6
#define MAX_ARITY 4
#define MAX_TUPLES 2048

typedef enum {
    TERM_VAR = 0,
    TERM_CONST = 1
} TermKind;

typedef struct {
    TermKind kind;
    uint32_t val; /* var id or constant id */
} DTerm;

typedef struct {
    uint32_t pred_id;
    uint8_t arity;
    uint8_t adorn_mask; /* bit i = 1 => bound ('b'), 0 => free ('f') */
    uint8_t is_magic;
    uint8_t _pad;
    DTerm args[MAX_ARITY];
} DAtom;

typedef struct {
    DAtom head;
    uint32_t n_body;
    DAtom body[MAX_BODY];
} DRule;

typedef struct {
    uint32_t from_pred;
    uint8_t from_adorn;
    uint32_t to_pred;
    uint8_t to_adorn;
    uint16_t rule_idx;
} AdornEdge;

typedef struct {
    uint32_t pred_id;
    uint32_t arity;
    uint32_t a;
    uint32_t b;
    uint32_t c;
} Tuple3;

__attribute__((import_module("bh64"), import_name("hint_join_probe")))
uint32_t bh64_hint_join_probe(uint64_t tup_ptr, uint32_t key, uint32_t bucket_mask);

uint64_t run_datalog_magic_sets(void);

#endif
