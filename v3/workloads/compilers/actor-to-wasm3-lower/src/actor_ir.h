#ifndef ACTOR_IR_H
#define ACTOR_IR_H

#include <stdint.h>
#include <stddef.h>

#define MAX_ACTORS 16
#define MAX_BEHAVIORS 8
#define MAX_OPS_PER_BEHAVIOR 16
#define MAILBOX_CAP 16u

typedef enum {
    ACT_OP_NOP = 0,
    ACT_OP_SPAWN,      /* spawn(class_id, init_val) -> reg */
    ACT_OP_SEND,       /* send(target_id, msg_tag, payload_expr) */
    ACT_OP_BECOME,     /* become(next_behavior, state_delta) -> return_call */
    ACT_OP_ADD_STATE,  /* state += imm + msg_payload */
    ACT_OP_MUL_STATE,  /* state = state * imm + msg_tag */
    ACT_OP_FWD_NEXT,   /* send((self+1)%n, tag+1, state^msg) */
    ACT_OP_DONE        /* terminate behavior step */
} ActorOpKind;

typedef struct {
    ActorOpKind kind;
    uint32_t arg0;
    uint32_t arg1;
    uint32_t arg2;
} ActorOp;

typedef struct {
    uint32_t behavior_id;
    uint32_t op_count;
    ActorOp ops[MAX_OPS_PER_BEHAVIOR];
} ActorBehavior;

/* Assigned layout in isolated linear memory 1 */
typedef struct {
    uint32_t actor_id;
    uint32_t behavior_id;
    uint32_t state_mem1_off;
    uint32_t mailbox_mem1_off;
    uint32_t mailbox_cap;
    uint32_t mailbox_mask;
} ActorMemLayout;

/* Lowered Wasm3 bytecode descriptor */
typedef struct {
    uint8_t wasm_op;       /* 0x12 = return_call, 0x13 = return_call_indirect, 0x28 = i32.load, 0x36 = i32.store */
    uint8_t mem_index;     /* 1 for isolated actor memory */
    uint16_t target_idx;   /* behavior or actor slot */
    uint32_t mem_offset;   /* byte offset in memory 1 */
    uint32_t imm;
} LoweredWasm3Inst;

typedef struct {
    ActorBehavior behaviors[MAX_BEHAVIORS];
    uint32_t behavior_count;
    ActorMemLayout layouts[MAX_ACTORS];
    uint32_t actor_count;
    uint32_t mem1_bump;
    LoweredWasm3Inst code[256];
    uint32_t code_len;
    uint32_t total_messages;
    uint32_t tail_switches;
} ActorCompilerCtx;

/* Isolated multi-memory primitives implemented in actor_mem.wat */
__attribute__((import_module("actor_mem"), import_name("mm_reset")))
void mm_reset(uint32_t bytes);

__attribute__((import_module("actor_mem"), import_name("mm_write_u32")))
void mm_write_u32(uint32_t off, uint32_t val);

__attribute__((import_module("actor_mem"), import_name("mm_read_u32")))
uint32_t mm_read_u32(uint32_t off);

__attribute__((import_module("actor_mem"), import_name("mm_mailbox_push")))
uint32_t mm_mailbox_push(uint32_t mbox_off, uint32_t cap_mask, uint32_t tag, uint32_t payload);

__attribute__((import_module("actor_mem"), import_name("mm_mailbox_pop")))
uint64_t mm_mailbox_pop(uint32_t mbox_off, uint32_t cap_mask);

__attribute__((import_module("actor_mem"), import_name("mm_hash_region")))
uint32_t mm_hash_region(uint32_t start_off, uint32_t words);

uint32_t actor_compile_and_run(void);

#endif
