#ifndef TRAMPOLINE_H
#define TRAMPOLINE_H

#include <stdint.h>

#define VM_MAX_REGS   32
#define VM_MAX_CODE   256
#define VM_MAX_MEM    256
#define VM_MAX_FRAMES 32
#define VM_NUM_OPS    24

typedef enum {
    OP_HALT = 0,
    OP_LOAD_I,      // reg[a] = imm
    OP_LOAD_F,      // fregs[a] = fconsts[imm]
    OP_MOV,         // reg[a] = reg[b]
    OP_ADD_I,       // reg[a] = reg[b] + reg[c]
    OP_SUB_I,       // reg[a] = reg[b] - reg[c]
    OP_MUL_I,       // reg[a] = reg[b] * reg[c]
    OP_DIV_I,       // reg[a] = reg[b] / reg[c]
    OP_XOR_I,       // reg[a] = reg[b] ^ reg[c]
    OP_ADD_IMM,     // reg[a] += imm
    OP_ADD_F,       // fregs[a] = fregs[b] + fregs[c]
    OP_MUL_F,       // fregs[a] = fregs[b] * fregs[c]
    OP_DIV_F,       // fregs[a] = fregs[b] / fregs[c]
    OP_I2F,         // fregs[a] = (double)reg[b]
    OP_F2I_SAT,     // reg[a] = sat_f64_to_i32(fregs[b])
    OP_ARR_LD,      // reg[a] = mem[reg[b] + imm]
    OP_ARR_ST,      // mem[reg[b] + imm] = reg[a]
    OP_BR_LT,       // if (reg[a] < reg[b]) pc = imm
    OP_BR_GE,       // if (reg[a] >= reg[b]) pc = imm
    OP_JMP,         // pc = imm
    OP_CALL,        // push frame(ret_pc, reg[a]=arg), pc = imm
    OP_RET,         // pop frame, reg[0] = reg[a]
    OP_SUPER_FMA_F, // fused: fregs[a] = fregs[a] * fregs[b] + fconsts[imm]
    OP_SUPER_INC_LT // fused: reg[a] += 1; if (reg[a] < reg[b]) pc = imm
} TrampOp;

typedef struct {
    uint8_t op;
    uint8_t a;
    uint8_t b;
    uint8_t c;
    int32_t imm;
} BcInstr;

typedef struct {
    uint32_t ret_pc;
    int64_t  saved_r1;
    int64_t  saved_r2;
} CallSlot;

typedef struct TrampolineVM TrampolineVM;
typedef uint32_t (*OpHandler)(TrampolineVM* vm, BcInstr* ins);
typedef void (*InstrHook)(TrampolineVM* vm, BcInstr* ins);

struct TrampolineVM {
    BcInstr   code[VM_MAX_CODE];
    uint32_t  code_len;
    double    fconsts[64];
    int64_t   regs[VM_MAX_REGS];
    double    fregs[VM_MAX_REGS];
    int64_t   mem[VM_MAX_MEM];
    CallSlot  frames[VM_MAX_FRAMES];
    uint32_t  fp;
    uint32_t  pc;
    uint8_t   running;
    uint64_t  steps;
    uint64_t  op_hist[VM_NUM_OPS];
    uint64_t  branches_taken;
    uint64_t  sat_clamps;
    uint64_t  hook_events;
    OpHandler table[VM_NUM_OPS];
    InstrHook hook;
};

void vm_init_fast_table(TrampolineVM* vm);
void vm_patch_profiling_table(TrampolineVM* vm);
void vm_patch_opcode_handler(TrampolineVM* vm, uint8_t op, OpHandler fn);
void vm_set_hook(TrampolineVM* vm, InstrHook hk);
uint32_t vm_fuse_superinstructions(TrampolineVM* vm);
int64_t vm_execute(TrampolineVM* vm);

#endif
