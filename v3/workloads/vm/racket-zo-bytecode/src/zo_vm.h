#ifndef ZO_VM_H
#define ZO_VM_H

#include <stdint.h>

/* Racket .zo-inspired bytecode opcodes */
typedef enum {
    ZOP_NOP = 0,
    ZOP_CONST_I64,      /* arg0: i64 */
    ZOP_LOCAL_REF,      /* arg0: slot */
    ZOP_LOCAL_SET,      /* arg0: slot */
    ZOP_DROP,
    ZOP_DUP,
    ZOP_ADD,
    ZOP_SUB,
    ZOP_MUL,
    ZOP_DIV,
    ZOP_MOD,
    ZOP_XOR,
    ZOP_LT,
    ZOP_EQ,
    ZOP_JMP,            /* arg0: target pc */
    ZOP_JZ,             /* arg0: target pc */
    ZOP_CALL,           /* arg0: chunk_id, arg1: argc */
    ZOP_TAIL_CALL,      /* arg0: chunk_id, arg1: argc */
    ZOP_RET,
    ZOP_WCM_SET,        /* arg0: mark key (with-continuation-mark) */
    ZOP_CCM_SUM,        /* arg0: mark key (continuation-mark-set->list weighted sum) */
    ZOP_CCM_LEN,        /* arg0: mark key (continuation-mark-set->list length) */
    ZOP_PROMPT,         /* arg0: tag_id, arg1: handler_id, extra: end_pc */
    ZOP_ABORT           /* arg0: tag_id (pops abort val from stack) */
} ZoOp;

typedef struct {
    uint8_t op;
    int32_t arg0;
    int32_t arg1;
    int64_t imm64;
} ZoInsn;

#define ZO_MAX_INSNS 2048
#define ZO_MAX_CHUNKS 32

typedef struct {
    int32_t start_pc;
    int32_t end_pc;
    int32_t n_params;
    int32_t n_locals;
} ZoChunk;

/* Imports from src/racket_rt.wat */
#define RK_IMPORT __attribute__((import_module("rk_rt")))
RK_IMPORT extern void rk_reset(void);
RK_IMPORT extern int32_t rk_push_frame(void);
RK_IMPORT extern void rk_pop_frame(int32_t fid);
RK_IMPORT extern void rk_set_mark(int32_t key, int64_t val);
RK_IMPORT extern int32_t rk_collect_marks(int32_t key, uint32_t out_ptr, int32_t max_n);
RK_IMPORT extern void rk_abort(int32_t tag, int64_t val);
RK_IMPORT extern int64_t rk_call_with_prompt(
    int32_t prompt_tag, int32_t handler_id,
    int32_t chunk_id, int32_t start_pc, int32_t end_pc, int32_t depth);
RK_IMPORT extern int32_t rk_stat_writes(void);
RK_IMPORT extern int32_t rk_stat_overwrites(void);
RK_IMPORT extern int32_t rk_stat_aborts(void);

void zo_init(void);
int32_t zo_build_programs(int32_t *out_entry_chunks);
int64_t zo_exec_range(int32_t chunk_id, int32_t start_pc, int32_t end_pc, int32_t depth);
int64_t zo_run_chunk(int32_t chunk_id, const int64_t *args, int32_t argc);
uint64_t zo_get_ops_count(void);
uint64_t zo_get_tail_calls_count(void);

#endif
