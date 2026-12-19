#ifndef CLJ_VM_H
#define CLJ_VM_H

#include <stdint.h>
#include <stddef.h>

enum {
    OP_HALT        = 0,
    OP_CONST_INT   = 1,
    OP_LOAD_LOCAL  = 2,
    OP_STORE_LOCAL = 3,
    OP_ADD         = 4,
    OP_SUB         = 5,
    OP_MUL         = 6,
    OP_MOD         = 7,
    OP_EQ          = 8,
    OP_LT          = 9,
    OP_JMP         = 10,
    OP_JZ          = 11,
    OP_HAMT_EMPTY  = 12,
    OP_HAMT_ASSOC  = 13,
    OP_HAMT_DISSOC = 14,
    OP_HAMT_GET    = 15,
    OP_HAMT_COUNT  = 16,
    OP_PVEC_EMPTY  = 17,
    OP_PVEC_CONJ   = 18,
    OP_PVEC_ASSOC  = 19,
    OP_PVEC_NTH    = 20,
    OP_PVEC_COUNT  = 21,
    OP_RECUR       = 22,
    OP_DUP         = 23,
    OP_POP         = 24,
    OP_HASH_TOP    = 25
};

typedef struct {
    int32_t op;
    int32_t a;
    int32_t b;
} CljInsn;

typedef struct {
    CljInsn *code;
    uint32_t len;
    uint32_t cap;
    int32_t  next_local;
} CljBuilder;

typedef struct {
    const char *name;
    const char *sexpr;
    int64_t expected;
    int has_expected;
} CljProgramCase;

/* Compiler API (parses Clojure-style S-expressions into CljInsn bytecode) */
int clj_compile_sexpr(const char *src, CljBuilder *out);

/* Suite of real Clojure programs */
uint32_t clj_get_programs(CljProgramCase *cases, uint32_t max_cases);

/* WasmGC runtime entrypoints (from hamt_gc.wat) */
int64_t hamt_vm_exec(const CljInsn *code, int32_t code_len);
int64_t hamt_gc_snapshot_suite(int32_t n_keys);

#endif
