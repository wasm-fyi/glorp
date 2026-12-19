#ifndef EXN_IR_H
#define EXN_IR_H

#include <stdint.h>
#include <stddef.h>

typedef enum {
    TAG_NONE = 0,
    TAG_IO = 1,
    TAG_BOUNDS = 2,
    TAG_DIV0 = 3,
    TAG_USER = 4,
    TAG_ALL = 255
} ExnTagKind;

typedef enum {
    HL_NOP = 0,
    HL_CONST,
    HL_ADD_ACC,
    HL_THROW,
    HL_RETHROW,
    HL_SEQ,
    HL_IF_NZ,
    HL_TRY
} HLKind;

typedef struct HLNode HLNode;

typedef struct {
    ExnTagKind tag;
    int rethrow_via_ref;
    HLNode *handler;
} HLCatch;

struct HLNode {
    HLKind kind;
    int32_t imm0;
    int32_t imm1;
    HLNode *a;
    HLNode *b;
    HLCatch catches[3];
    int num_catches;
    HLNode *finally_blk;
};

/* Lowered Wasm 3.0 bytecode ops executed by src/exn_runtime.wat */
typedef enum {
    WOP_NOP = 0,
    WOP_ACC_ADD = 1,     /* acc += arg0 */
    WOP_ACC_MUL = 2,     /* acc *= arg0 */
    WOP_THROW = 3,       /* throw tag=arg0, payload=arg1 */
    WOP_TRY_ENTER = 4,   /* enter try_table descriptor idx=arg0 */
    WOP_END = 5,
    WOP_RETHROW_LOG = 6  /* mark rethrow site */
} LoweredOp;

typedef struct {
    uint8_t op;
    uint8_t tag;
    int16_t flags;
    int32_t arg0;
    int32_t arg1;
} LoweredInsn;

typedef struct {
    ExnTagKind tag;
    uint8_t is_catch_ref;
    uint8_t is_catch_all;
    uint8_t pad;
    int32_t handler_pc;
    int32_t handler_len;
} CatchClause;

typedef struct {
    int32_t id;
    int32_t body_pc;
    int32_t body_len;
    int32_t finally_pc;
    int32_t finally_len;
    int32_t num_clauses;
    CatchClause clauses[4];
} LandingPad;

typedef struct {
    ExnTagKind kind;
    const char *wasm_name;
    uint8_t arity;
    uint8_t reg_slot;
} TagRegEntry;

typedef struct {
    TagRegEntry tags[8];
    int num_tags;
    LoweredInsn insns[512];
    int num_insns;
    LandingPad pads[64];
    int num_pads;
    uint8_t wasm_bytes[1024];
    int wasm_len;
} LoweredProgram;

void lower_hl_program(const HLNode *root, LoweredProgram *out);

/* Multi-memory + Wasm 3.0 try_table/throw/throw_ref executor in src/exn_runtime.wat */
extern void eh_mem_reset(void);
extern int32_t eh_exec_lowered(const LoweredInsn *insns, int32_t num_insns,
                               const LandingPad *pads, int32_t num_pads);
extern int32_t eh_trace_digest(void);

#endif
