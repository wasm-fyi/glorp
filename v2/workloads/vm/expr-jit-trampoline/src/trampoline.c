#include "trampoline.h"
#include <string.h>

static uint32_t h_halt(TrampolineVM* vm, BcInstr* ins) {
    (void)ins;
    vm->running = 0;
    return vm->pc;
}

static uint32_t h_load_i(TrampolineVM* vm, BcInstr* ins) {
    vm->regs[ins->a] = (int64_t)ins->imm;
    return vm->pc + 1;
}

static uint32_t h_load_f(TrampolineVM* vm, BcInstr* ins) {
    vm->fregs[ins->a] = vm->fconsts[ins->imm & 63];
    return vm->pc + 1;
}

static uint32_t h_mov(TrampolineVM* vm, BcInstr* ins) {
    vm->regs[ins->a] = vm->regs[ins->b];
    return vm->pc + 1;
}

static uint32_t h_add_i(TrampolineVM* vm, BcInstr* ins) {
    vm->regs[ins->a] = vm->regs[ins->b] + vm->regs[ins->c];
    return vm->pc + 1;
}

static uint32_t h_sub_i(TrampolineVM* vm, BcInstr* ins) {
    vm->regs[ins->a] = vm->regs[ins->b] - vm->regs[ins->c];
    return vm->pc + 1;
}

static uint32_t h_mul_i(TrampolineVM* vm, BcInstr* ins) {
    vm->regs[ins->a] = vm->regs[ins->b] * vm->regs[ins->c];
    return vm->pc + 1;
}

static uint32_t h_div_i(TrampolineVM* vm, BcInstr* ins) {
    int64_t d = vm->regs[ins->c];
    vm->regs[ins->a] = (d != 0) ? (vm->regs[ins->b] / d) : 0;
    return vm->pc + 1;
}

static uint32_t h_xor_i(TrampolineVM* vm, BcInstr* ins) {
    vm->regs[ins->a] = vm->regs[ins->b] ^ vm->regs[ins->c];
    return vm->pc + 1;
}

static uint32_t h_add_imm(TrampolineVM* vm, BcInstr* ins) {
    vm->regs[ins->a] += (int64_t)ins->imm;
    return vm->pc + 1;
}

static uint32_t h_add_f(TrampolineVM* vm, BcInstr* ins) {
    vm->fregs[ins->a] = vm->fregs[ins->b] + vm->fregs[ins->c];
    return vm->pc + 1;
}

static uint32_t h_mul_f(TrampolineVM* vm, BcInstr* ins) {
    vm->fregs[ins->a] = vm->fregs[ins->b] * vm->fregs[ins->c];
    return vm->pc + 1;
}

static uint32_t h_div_f(TrampolineVM* vm, BcInstr* ins) {
    double d = vm->fregs[ins->c];
    vm->fregs[ins->a] = (d != 0.0) ? (vm->fregs[ins->b] / d) : 0.0;
    return vm->pc + 1;
}

static uint32_t h_i2f(TrampolineVM* vm, BcInstr* ins) {
    vm->fregs[ins->a] = (double)vm->regs[ins->b];
    return vm->pc + 1;
}

// Actively exercises saturating-float-to-int (i32.trunc_sat_f64_s)
static uint32_t h_f2i_sat(TrampolineVM* vm, BcInstr* ins) {
    double v = vm->fregs[ins->b];
    int32_t sat = (int32_t)v;
    vm->regs[ins->a] = (int64_t)sat;
    return vm->pc + 1;
}

static uint32_t h_arr_ld(TrampolineVM* vm, BcInstr* ins) {
    int64_t idx = (vm->regs[ins->b] + ins->imm) & (VM_MAX_MEM - 1);
    vm->regs[ins->a] = vm->mem[idx];
    return vm->pc + 1;
}

static uint32_t h_arr_st(TrampolineVM* vm, BcInstr* ins) {
    int64_t idx = (vm->regs[ins->b] + ins->imm) & (VM_MAX_MEM - 1);
    vm->mem[idx] = vm->regs[ins->a];
    return vm->pc + 1;
}

static uint32_t h_br_lt(TrampolineVM* vm, BcInstr* ins) {
    if (vm->regs[ins->a] < vm->regs[ins->b]) {
        return (uint32_t)ins->imm;
    }
    return vm->pc + 1;
}

static uint32_t h_br_ge(TrampolineVM* vm, BcInstr* ins) {
    if (vm->regs[ins->a] >= vm->regs[ins->b]) {
        return (uint32_t)ins->imm;
    }
    return vm->pc + 1;
}

static uint32_t h_jmp(TrampolineVM* vm, BcInstr* ins) {
    return (uint32_t)ins->imm;
}

static uint32_t h_call(TrampolineVM* vm, BcInstr* ins) {
    if (vm->fp < VM_MAX_FRAMES) {
        vm->frames[vm->fp].ret_pc = vm->pc + 1;
        vm->frames[vm->fp].saved_r1 = vm->regs[1];
        vm->frames[vm->fp].saved_r2 = vm->regs[2];
        vm->fp++;
        vm->regs[1] = vm->regs[ins->a];
        return (uint32_t)ins->imm;
    }
    vm->running = 0;
    return vm->pc + 1;
}

static uint32_t h_ret(TrampolineVM* vm, BcInstr* ins) {
    int64_t retv = vm->regs[ins->a];
    if (vm->fp == 0) {
        vm->regs[0] = retv;
        vm->running = 0;
        return vm->pc;
    }
    vm->fp--;
    vm->regs[1] = vm->frames[vm->fp].saved_r1;
    vm->regs[2] = vm->frames[vm->fp].saved_r2;
    vm->regs[0] = retv;
    return vm->frames[vm->fp].ret_pc;
}

static uint32_t h_super_fma_f(TrampolineVM* vm, BcInstr* ins) {
    vm->fregs[ins->a] = vm->fregs[ins->a] * vm->fregs[ins->b] + vm->fconsts[ins->imm & 63];
    return vm->pc + 1;
}

static uint32_t h_super_inc_lt(TrampolineVM* vm, BcInstr* ins) {
    vm->regs[ins->a] += 1;
    if (vm->regs[ins->a] < vm->regs[ins->b]) {
        return (uint32_t)ins->imm;
    }
    return vm->pc + 1;
}

// Instrumented profiling wrappers (patched dynamically into funcref table)
static uint32_t prof_add_i(TrampolineVM* vm, BcInstr* ins) {
    vm->op_hist[OP_ADD_I]++;
    if (vm->hook) vm->hook(vm, ins);
    return h_add_i(vm, ins);
}

static uint32_t prof_mul_i(TrampolineVM* vm, BcInstr* ins) {
    vm->op_hist[OP_MUL_I]++;
    if (vm->hook) vm->hook(vm, ins);
    return h_mul_i(vm, ins);
}

static uint32_t prof_f2i_sat(TrampolineVM* vm, BcInstr* ins) {
    vm->op_hist[OP_F2I_SAT]++;
    double v = vm->fregs[ins->b];
    if (v >= 2147483647.0 || v <= -2147483648.0) {
        vm->sat_clamps++;
    }
    return h_f2i_sat(vm, ins);
}

static uint32_t prof_br_lt(TrampolineVM* vm, BcInstr* ins) {
    vm->op_hist[OP_BR_LT]++;
    uint32_t next_pc = h_br_lt(vm, ins);
    if (next_pc != vm->pc + 1) vm->branches_taken++;
    return next_pc;
}

static uint32_t prof_call(TrampolineVM* vm, BcInstr* ins) {
    vm->op_hist[OP_CALL]++;
    if (vm->hook) vm->hook(vm, ins);
    return h_call(vm, ins);
}

static uint32_t prof_super_inc_lt(TrampolineVM* vm, BcInstr* ins) {
    vm->op_hist[OP_SUPER_INC_LT]++;
    uint32_t next_pc = h_super_inc_lt(vm, ins);
    if (next_pc != vm->pc + 1) vm->branches_taken++;
    return next_pc;
}

static void default_trace_hook(TrampolineVM* vm, BcInstr* ins) {
    (void)ins;
    vm->hook_events++;
}

void vm_init_fast_table(TrampolineVM* vm) {
    vm->table[OP_HALT]         = h_halt;
    vm->table[OP_LOAD_I]       = h_load_i;
    vm->table[OP_LOAD_F]       = h_load_f;
    vm->table[OP_MOV]          = h_mov;
    vm->table[OP_ADD_I]        = h_add_i;
    vm->table[OP_SUB_I]        = h_sub_i;
    vm->table[OP_MUL_I]        = h_mul_i;
    vm->table[OP_DIV_I]        = h_div_i;
    vm->table[OP_XOR_I]        = h_xor_i;
    vm->table[OP_ADD_IMM]      = h_add_imm;
    vm->table[OP_ADD_F]        = h_add_f;
    vm->table[OP_MUL_F]        = h_mul_f;
    vm->table[OP_DIV_F]        = h_div_f;
    vm->table[OP_I2F]          = h_i2f;
    vm->table[OP_F2I_SAT]      = h_f2i_sat;
    vm->table[OP_ARR_LD]       = h_arr_ld;
    vm->table[OP_ARR_ST]       = h_arr_st;
    vm->table[OP_BR_LT]        = h_br_lt;
    vm->table[OP_BR_GE]        = h_br_ge;
    vm->table[OP_JMP]          = h_jmp;
    vm->table[OP_CALL]         = h_call;
    vm->table[OP_RET]          = h_ret;
    vm->table[OP_SUPER_FMA_F]  = h_super_fma_f;
    vm->table[OP_SUPER_INC_LT] = h_super_inc_lt;
    vm->hook = NULL;
}

void vm_patch_profiling_table(TrampolineVM* vm) {
    vm->table[OP_ADD_I]        = prof_add_i;
    vm->table[OP_MUL_I]        = prof_mul_i;
    vm->table[OP_F2I_SAT]      = prof_f2i_sat;
    vm->table[OP_BR_LT]        = prof_br_lt;
    vm->table[OP_CALL]         = prof_call;
    vm->table[OP_SUPER_INC_LT] = prof_super_inc_lt;
    vm->hook = default_trace_hook;
}

void vm_patch_opcode_handler(TrampolineVM* vm, uint8_t op, OpHandler fn) {
    if (op < VM_NUM_OPS && fn != NULL) {
        vm->table[op] = fn;
    }
}

void vm_set_hook(TrampolineVM* vm, InstrHook hk) {
    vm->hook = hk;
}

// Peephole fusion rewriting (ADD_IMM r, 1; BR_LT r, bound, target) -> (SUPER_INC_LT r, bound, target)
uint32_t vm_fuse_superinstructions(TrampolineVM* vm) {
    uint32_t fused = 0;
    for (uint32_t i = 0; i + 1 < vm->code_len; ++i) {
        BcInstr* a = &vm->code[i];
        BcInstr* b = &vm->code[i + 1];
        if (a->op == OP_ADD_IMM && a->imm == 1 &&
            b->op == OP_BR_LT && b->a == a->a &&
            b->imm != (int32_t)(i + 1)) {
            a->op = OP_SUPER_INC_LT;
            a->b = b->b;
            a->imm = b->imm;
            // Turn second instruction into benign JMP-to-next / HALT? Keep as ADD_IMM 0 no-op!
            b->op = OP_ADD_IMM;
            b->a = 0;
            b->imm = 0;
            fused++;
        }
    }
    return fused;
}

int64_t vm_execute(TrampolineVM* vm) {
    vm->pc = 0;
    vm->fp = 0;
    vm->running = 1;
    while (vm->running && vm->pc < vm->code_len && vm->steps < 2000000ULL) {
        BcInstr* ins = &vm->code[vm->pc];
        OpHandler fn = vm->table[ins->op];
        vm->steps++;
        // Indirect funcref table call (reference-types call_indirect!)
        vm->pc = fn(vm, ins);
    }
    return vm->regs[0];
}
