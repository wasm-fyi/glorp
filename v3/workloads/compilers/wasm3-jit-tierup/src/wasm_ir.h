#ifndef WASM3_JIT_TIERUP_IR_H
#define WASM3_JIT_TIERUP_IR_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

/* Wasm binary section IDs */
enum {
    SEC_CUSTOM   = 0,
    SEC_TYPE     = 1,
    SEC_IMPORT   = 2,
    SEC_FUNCTION = 3,
    SEC_TABLE    = 4,
    SEC_MEMORY   = 5,
    SEC_GLOBAL   = 6,
    SEC_EXPORT   = 7,
    SEC_START    = 8,
    SEC_ELEMENT  = 9,
    SEC_CODE     = 10,
    SEC_DATA     = 11
};

/* Wasm value types */
enum {
    VAL_VOID = 0x40,
    VAL_I32  = 0x7F,
    VAL_I64  = 0x7E,
    VAL_F32  = 0x7D,
    VAL_F64  = 0x7C
};

/* Wasm core + Wasm 3.0 opcodes */
enum {
    OP_UNREACHABLE          = 0x00,
    OP_NOP                  = 0x01,
    OP_BLOCK                = 0x02,
    OP_LOOP                 = 0x03,
    OP_IF                   = 0x04,
    OP_ELSE                 = 0x05,
    OP_END                  = 0x0B,
    OP_BR                   = 0x0C,
    OP_BR_IF                = 0x0D,
    OP_BR_TABLE             = 0x0E,
    OP_RETURN               = 0x0F,
    OP_CALL                 = 0x10,
    OP_CALL_INDIRECT        = 0x11,
    OP_RETURN_CALL          = 0x12, /* Wasm 3.0 tail-call */
    OP_RETURN_CALL_INDIRECT = 0x13, /* Wasm 3.0 tail-call */
    OP_DROP                 = 0x1A,
    OP_SELECT               = 0x1B,
    OP_LOCAL_GET            = 0x20,
    OP_LOCAL_SET            = 0x21,
    OP_LOCAL_TEE            = 0x22,
    OP_GLOBAL_GET           = 0x23,
    OP_GLOBAL_SET           = 0x24,
    OP_I32_LOAD             = 0x28,
    OP_I32_LOAD8_U          = 0x2D,
    OP_I32_STORE            = 0x36,
    OP_I32_STORE8           = 0x3A,
    OP_I32_CONST            = 0x41,
    OP_I64_CONST            = 0x42,
    OP_I32_EQZ              = 0x45,
    OP_I32_EQ               = 0x46,
    OP_I32_NE               = 0x47,
    OP_I32_LT_S             = 0x48,
    OP_I32_LT_U             = 0x49,
    OP_I32_GT_S             = 0x4A,
    OP_I32_GT_U             = 0x4B,
    OP_I32_LE_S             = 0x4C,
    OP_I32_GE_S             = 0x4E,
    OP_I32_GE_U             = 0x4F,
    OP_I32_ADD              = 0x6A,
    OP_I32_SUB              = 0x6B,
    OP_I32_MUL              = 0x6C,
    OP_I32_DIV_S            = 0x6D,
    OP_I32_REM_S            = 0x6F,
    OP_I32_AND              = 0x71,
    OP_I32_OR               = 0x72,
    OP_I32_XOR              = 0x73,
    OP_I32_SHL              = 0x74,
    OP_I32_SHR_S            = 0x75,
    OP_I32_SHR_U            = 0x76
};

/* Branch hint states */
enum {
    HINT_NONE     = -1,
    HINT_UNLIKELY = 0,
    HINT_LIKELY   = 1
};

/* Growable byte buffer */
typedef struct {
    uint8_t *data;
    uint32_t len;
    uint32_t cap;
} ByteBuf;

typedef struct {
    uint8_t params[8];
    uint8_t results[4];
    uint8_t num_params;
    uint8_t num_results;
} FuncType;

typedef struct {
    uint8_t  opcode;
    int8_t   branch_hint;     /* HINT_NONE, HINT_UNLIKELY, HINT_LIKELY */
    uint8_t  dead;            /* eliminated by DCE/peephole */
    uint8_t  flags;           /* bit 0: tail_candidate, bit 1: loop_backedge */
    int64_t  imm0;            /* primary immediate: const, local idx, label, func idx, blocktype */
    uint32_t imm1;            /* secondary immediate: mem offset, table idx, br_table count */
    uint32_t *br_targets;     /* for OP_BR_TABLE: count = imm1 + 1 (last is default) */
    uint32_t taken_cnt;       /* PGO profile: branch taken / call executed count */
    uint32_t not_taken_cnt;   /* PGO profile: branch not-taken count */
    uint32_t emitted_offset;  /* byte offset inside emitted function body */
} WasmInstr;

/* Extended constant expression (Wasm 3.0 extended-const) */
typedef struct {
    WasmInstr ops[12];
    uint8_t   count;
    uint8_t   is_extended;    /* 1 if uses i32.add/sub/mul arithmetic */
} ConstExpr;

typedef struct {
    uint8_t   val_type;
    uint8_t   is_mut;
    ConstExpr init;
    int32_t   eval_val;       /* cached compile-time value */
} WasmGlobal;

typedef struct {
    uint32_t  mem_idx;
    ConstExpr offset;
    uint8_t  *bytes;
    uint32_t  len;
} WasmDataSeg;

typedef struct {
    char     name[32];
    uint8_t  kind;            /* 0=func, 1=table, 2=mem, 3=global */
    uint32_t index;
} WasmExport;

/* Basic block in lifted CFG */
#define MAX_BB_EDGES 8
typedef struct {
    uint32_t id;
    uint32_t start_ins;       /* inclusive index into func->ins */
    uint32_t end_ins;         /* exclusive index into func->ins */
    uint32_t succs[MAX_BB_EDGES];
    uint32_t preds[MAX_BB_EDGES];
    uint8_t  num_succs;
    uint8_t  num_preds;
    uint8_t  is_loop_header;
    uint8_t  loop_depth;
    uint8_t  ends_in_trap;
    int32_t  rpo_num;
    int32_t  idom;
    int32_t  entry_stack;
    uint32_t exec_weight;
} WasmBasicBlock;

typedef struct {
    WasmBasicBlock *blocks;
    uint32_t num_blocks;
    uint32_t cap_blocks;
    uint32_t *rpo_order;
    uint32_t num_rpo;
    uint32_t num_loops;
    uint32_t num_backedges;
    uint32_t max_loop_depth;
} WasmCFG;

typedef struct {
    uint32_t   type_idx;
    uint8_t    local_types[32];
    uint32_t   num_extra_locals;
    WasmInstr *ins;
    uint32_t   num_ins;
    uint32_t   cap_ins;
    WasmCFG    cfg;
    uint32_t   pgo_calls;
} WasmFunc;

typedef struct {
    FuncType   *types;
    uint32_t    num_types;

    WasmFunc   *funcs;
    uint32_t    num_funcs;

    uint32_t    table_min;
    uint32_t    table_max;
    uint8_t     has_table;

    uint32_t    mem_min;
    uint32_t    mem_max;
    uint8_t     has_memory;

    WasmGlobal *globals;
    uint32_t    num_globals;

    WasmExport *exports;
    uint32_t    num_exports;

    uint32_t   *elem_funcs;
    uint32_t    num_elem_funcs;
    uint32_t    elem_offset;

    WasmDataSeg *data_segs;
    uint32_t     num_data_segs;
} WasmModule;

typedef struct {
    uint32_t func_idx;
    uint32_t byte_offset;
    uint8_t  hint;
} BranchHintRecord;

typedef struct {
    uint32_t funcs_decoded;
    uint32_t insns_decoded;
    uint32_t cfg_blocks;
    uint32_t cfg_loops;
    uint32_t pgo_steps;
    uint32_t tail_calls_direct;
    uint32_t tail_calls_indirect;
    uint32_t extended_consts;
    uint32_t branch_hints_likely;
    uint32_t branch_hints_unlikely;
    uint32_t peephole_folded;
    uint32_t dead_insns_removed;
    uint32_t validated_hints;
    uint32_t validated_tail_calls;
    uint32_t emitted_bytes;
} RecompileStats;

/* ByteBuf helpers */
void buf_init(ByteBuf *b, uint32_t initial_cap);
void buf_push(ByteBuf *b, uint8_t v);
void buf_append(ByteBuf *b, const uint8_t *src, uint32_t n);
void buf_uleb(ByteBuf *b, uint32_t v);
void buf_sleb(ByteBuf *b, int64_t v);
void buf_section(ByteBuf *dst, uint8_t sec_id, const ByteBuf *payload);

/* Corpus builder (src/corpus.c) */
#define NUM_CORPUS_MODULES 6
void corpus_build_module(uint32_t mod_id, uint32_t variant_seed, ByteBuf *out);

/* Decoder (src/decoder.c) */
bool wasm_decode_module(const uint8_t *bytes, uint32_t len, WasmModule *mod, RecompileStats *st);

/* CFG lifter & dominance analysis (src/cfg_lifter.c) */
void cfg_lift_module(WasmModule *mod, RecompileStats *st);

/* PGO profiler & Wasm 3.0 optimization passes (src/pgo_opt.c) */
void pgo_and_optimize_module(WasmModule *mod, uint32_t profile_seed, RecompileStats *st);

/* Wasm 3.0 binary re-emitter & structural verifier (src/emitter.c) */
bool wasm3_emit_module(const WasmModule *mod, ByteBuf *out, RecompileStats *st);
bool wasm3_verify_emitted(const uint8_t *bytes, uint32_t len, RecompileStats *st);

#endif /* WASM3_JIT_TIERUP_IR_H */
