#pragma once

#include <stdint.h>
#include <string.h>

static constexpr int MAX_FUNCS = 32;
static constexpr int MAX_FN_INSTS = 96;
static constexpr int MAX_FN_VALS = 128;

enum Opcode : uint8_t {
    OP_NOP = 0,
    OP_CONST,
    OP_ARG,
    OP_ADD,
    OP_SUB,
    OP_MUL,
    OP_XOR,
    OP_AND,
    OP_SHL,
    OP_SHR,
    OP_CALL, /* dst = call fn(op0, op1, op2, op3); imm0 = fn_id, imm1 = argc */
    OP_RET
};

struct Inst {
    uint8_t op;
    int8_t  imm8; /* signed constant tweak (exercises sign-extension) */
    int16_t dst;
    int16_t op0;
    int16_t op1;
    int16_t op2;
    int16_t op3;
    int32_t imm0;
    int32_t imm1;
};

struct Function {
    bool     alive;
    bool     is_outlined;
    uint8_t  n_args;
    uint16_t n_insts;
    uint16_t n_vals;
    Inst     insts[MAX_FN_INSTS];
};

struct Module {
    uint16_t n_funcs;
    Function funcs[MAX_FUNCS];
};

inline void mod_init(Module *m) {
    memset(m, 0, sizeof(*m));
}

inline int mod_new_func(Module *m, uint8_t n_args, bool is_outlined = false) {
    if (m->n_funcs >= MAX_FUNCS) return -1;
    int id = m->n_funcs++;
    memset(&m->funcs[id], 0, sizeof(Function));
    m->funcs[id].alive = true;
    m->funcs[id].is_outlined = is_outlined;
    m->funcs[id].n_args = n_args;
    return id;
}

inline int fn_new_val(Function *f) {
    if (f->n_vals >= MAX_FN_VALS) return -1;
    return f->n_vals++;
}

inline int fn_emit(Function *f, uint8_t op, int16_t dst,
                   int16_t op0, int16_t op1, int16_t op2, int16_t op3,
                   int32_t imm0, int32_t imm1 = 0, int8_t imm8 = 0) {
    if (f->n_insts >= MAX_FN_INSTS) return -1;
    int idx = f->n_insts++;
    f->insts[idx] = Inst{ op, imm8, dst, op0, op1, op2, op3, imm0, imm1 };
    return idx;
}

inline int mod_total_insts(const Module *m) {
    int tot = 0;
    for (int f = 0; f < m->n_funcs; f++) {
        if (!m->funcs[f].alive) continue;
        for (int i = 0; i < m->funcs[f].n_insts; i++) {
            if (m->funcs[f].insts[i].op != OP_NOP) tot++;
        }
    }
    return tot;
}

inline int32_t mod_eval_func(const Module *m, int fn_id, const int32_t *args, int argc, int depth = 0) {
    if (depth > 16 || fn_id < 0 || fn_id >= m->n_funcs) return -0x7FFFFFFF;
    const Function *f = &m->funcs[fn_id];
    int32_t vals[MAX_FN_VALS];
    memset(vals, 0, sizeof(vals));
    for (int i = 0; i < f->n_insts; i++) {
        const Inst &ins = f->insts[i];
        int32_t v0 = (ins.op0 >= 0) ? vals[ins.op0] : 0;
        int32_t v1 = (ins.op1 >= 0) ? vals[ins.op1] : 0;
        int32_t v2 = (ins.op2 >= 0) ? vals[ins.op2] : 0;
        int32_t v3 = (ins.op3 >= 0) ? vals[ins.op3] : 0;
        switch (ins.op) {
            case OP_NOP: break;
            case OP_CONST: vals[ins.dst] = ins.imm0 + (int32_t)ins.imm8; break;
            case OP_ARG:   vals[ins.dst] = (ins.imm0 < argc) ? args[ins.imm0] : 0; break;
            case OP_ADD:   vals[ins.dst] = v0 + v1; break;
            case OP_SUB:   vals[ins.dst] = v0 - v1; break;
            case OP_MUL:   vals[ins.dst] = v0 * v1; break;
            case OP_XOR:   vals[ins.dst] = v0 ^ v1; break;
            case OP_AND:   vals[ins.dst] = v0 & v1; break;
            case OP_SHL:   vals[ins.dst] = v0 << (v1 & 31); break;
            case OP_SHR:   vals[ins.dst] = v0 >> (v1 & 31); break;
            case OP_CALL: {
                int32_t sub[4] = { v0, v1, v2, v3 };
                vals[ins.dst] = mod_eval_func(m, ins.imm0, sub, ins.imm1, depth + 1);
                break;
            }
            case OP_RET:
                return v0;
        }
    }
    return -0x7FFFFFFE;
}
