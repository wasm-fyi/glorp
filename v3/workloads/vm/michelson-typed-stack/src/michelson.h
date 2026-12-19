#ifndef MICHELSON_H
#define MICHELSON_H

#include <stdint.h>
#include <stddef.h>

typedef enum {
    TY_INT = 1,
    TY_MUTEZ = 2,
    TY_PAIR = 3,
    TY_MAP = 4,
    TY_LAMBDA = 5
} MichTypeKind;

typedef struct {
    uint8_t kind;
    uint8_t car_kind;
    uint8_t cdr_kind;
    uint8_t pad;
} MichType;

typedef enum {
    MOP_DUP = 0,
    MOP_SWAP = 1,
    MOP_DROP = 2,
    MOP_PAIR = 3,
    MOP_UNPAIR = 4,
    MOP_CAR = 5,
    MOP_CDR = 6,
    MOP_ADD_MUTEZ = 7,
    MOP_SUB_MUTEZ = 8,
    MOP_MUL_MUTEZ = 9,
    MOP_DIP = 10,
    MOP_MAP_UPDATE = 11,
    MOP_MAP_GET = 12,
    MOP_EXEC_LAMBDA = 13,
    MOP_FAILWITH = 14,
    MOP_PUSH_INT = 100,
    MOP_PUSH_MUTEZ = 101,
    MOP_PUSH_EMPTY_MAP = 102,
    MOP_PUSH_LAMBDA = 103
} MichOpcode;

typedef struct {
    int32_t op;
    int32_t arg;
    int64_t imm;
} MichInsn;

typedef struct {
    MichInsn insns[96];
    int32_t len;
} MichProgram;

/* WasmGC + Exceptions engine imports */
void mich_gc_reset(void);
void mich_push_int(int64_t v);
void mich_push_mutez(int64_t amt);
void mich_push_empty_map(void);
void mich_push_lambda(int32_t lam_id, int64_t cap_val);
int32_t mich_exec_op(int32_t op_code, int32_t arg);
int64_t mich_peek_digest(void);
int64_t mich_get_stat(int32_t which);

/* Typechecker & contract suite */
uint32_t mich_typecheck(const MichProgram *prog);
void mich_build_contract(int32_t id, uint32_t seed, MichProgram *out);
uint64_t mich_run_contract(int32_t id, uint32_t seed);

#endif
