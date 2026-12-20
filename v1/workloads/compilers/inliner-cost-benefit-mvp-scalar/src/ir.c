#include "ir.h"
#include "glorp_shim.h"
#include <string.h>

void mod_init(Module *m) {
    memset(m, 0, sizeof(*m));
}

int mod_new_func(Module *m, uint8_t n_args, bool exported) {
    if (m->n_funcs >= MAX_FUNCS) return -1;
    int id = (int)m->n_funcs++;
    Function *f = &m->funcs[id];
    memset(f, 0, sizeof(*f));
    f->alive = true;
    f->exported = exported;
    f->n_args = n_args;
    return id;
}

int fn_new_block(Function *f) {
    if (f->n_blocks >= MAX_BLOCKS) return -1;
    int b = (int)f->n_blocks++;
    f->blocks[b].alive = true;
    f->blocks[b].n_insts = 0;
    f->blocks[b].succ0 = -1;
    f->blocks[b].succ1 = -1;
    return b;
}

int fn_new_val(Function *f) {
    if (f->n_vals >= MAX_VALS) return -1;
    return (int)f->n_vals++;
}

int fn_emit(Function *f, int blk, uint8_t op, int16_t dst,
            int16_t op0, int16_t op1, int16_t op2, int16_t op3,
            int32_t imm0, int32_t imm1, int32_t imm2, int8_t imm8) {
    if (f->n_insts >= MAX_INSTS) return -1;
    Block *B = &f->blocks[blk];
    if (B->n_insts >= MAX_BLK_INSTS) return -1;
    int id = (int)f->n_insts++;
    Inst *ins = &f->insts[id];
    ins->op = op;
    ins->imm8 = imm8;
    ins->dst = dst;
    ins->op0 = op0;
    ins->op1 = op1;
    ins->op2 = op2;
    ins->op3 = op3;
    ins->imm0 = imm0;
    ins->imm1 = imm1;
    ins->imm2 = imm2;
    B->insts[B->n_insts++] = (int16_t)id;
    if (op == OP_BR) {
        B->succ0 = (int16_t)imm0;
        B->succ1 = -1;
    } else if (op == OP_BRCOND) {
        B->succ0 = (int16_t)imm0;
        B->succ1 = (int16_t)imm1;
    } else if (op == OP_RET) {
        B->succ0 = -1;
        B->succ1 = -1;
    }
    return id;
}

int fn_live_inst_count(const Function *f) {
    int count = 0;
    for (int b = 0; b < f->n_blocks; b++) {
        if (!f->blocks[b].alive) continue;
        for (int i = 0; i < f->blocks[b].n_insts; i++) {
            uint8_t op = f->insts[f->blocks[b].insts[i]].op;
            if (op != OP_NOP) count++;
        }
    }
    return count;
}

void fn_recompute_succs(Function *f) {
    for (int b = 0; b < f->n_blocks; b++) {
        Block *B = &f->blocks[b];
        B->succ0 = -1;
        B->succ1 = -1;
        if (!B->alive || B->n_insts == 0) continue;
        const Inst *term = &f->insts[B->insts[B->n_insts - 1]];
        if (term->op == OP_BR) {
            B->succ0 = (int16_t)term->imm0;
        } else if (term->op == OP_BRCOND) {
            B->succ0 = (int16_t)term->imm0;
            B->succ1 = (int16_t)term->imm1;
        }
    }
}

void fn_simplify_constants(Function *f) {
    bool is_const[MAX_VALS];
    int32_t cval[MAX_VALS];

    for (int pass = 0; pass < 3; pass++) {
        memset(is_const, 0, sizeof(is_const));
        memset(cval, 0, sizeof(cval));

        /* Reachability from block 0 */
        bool reach[MAX_BLOCKS];
        memset(reach, 0, sizeof(reach));
        int queue[MAX_BLOCKS];
        int qh = 0, qt = 0;
        if (f->n_blocks > 0 && f->blocks[0].alive) {
            reach[0] = true;
            queue[qt++] = 0;
        }
        while (qh < qt) {
            int b = queue[qh++];
            const Block *B = &f->blocks[b];
            for (int i = 0; i < B->n_insts; i++) {
                Inst *ins = &f->insts[B->insts[i]];
                if (ins->op == OP_CONST && ins->dst >= 0) {
                    is_const[ins->dst] = true;
                    /* Exercise sign-ext: imm8 biases constant offset */
                    cval[ins->dst] = ins->imm0 + (int32_t)ins->imm8;
                } else if (ins->op >= OP_ADD && ins->op <= OP_SELECT && ins->dst >= 0) {
                    bool k0 = (ins->op0 >= 0) && is_const[ins->op0];
                    bool k1 = (ins->op1 >= 0) && is_const[ins->op1];
                    bool k2 = (ins->op2 >= 0) && is_const[ins->op2];
                    int32_t v0 = k0 ? cval[ins->op0] : 0;
                    int32_t v1 = k1 ? cval[ins->op1] : 0;
                    int32_t v2 = k2 ? cval[ins->op2] : 0;
                    bool folded = false;
                    int32_t res = 0;
                    if (k0 && k1) {
                        folded = true;
                        switch (ins->op) {
                            case OP_ADD: res = v0 + v1; break;
                            case OP_SUB: res = v0 - v1; break;
                            case OP_MUL: res = v0 * v1; break;
                            case OP_AND: res = v0 & v1; break;
                            case OP_OR:  res = v0 | v1; break;
                            case OP_XOR: res = v0 ^ v1; break;
                            case OP_SHL: res = v0 << (v1 & 31); break;
                            case OP_SHR: res = v0 >> (v1 & 31); break;
                            case OP_SLT: res = (v0 < v1) ? 1 : 0; break;
                            case OP_SEQ: res = (v0 == v1) ? 1 : 0; break;
                            case OP_SELECT:
                                if (k2) res = v0 ? v1 : v2;
                                else folded = false;
                                break;
                            default: folded = false; break;
                        }
                    } else if (ins->op == OP_SELECT && k0) {
                        if (v0 != 0 && k1) { folded = true; res = v1; }
                        else if (v0 == 0 && k2) { folded = true; res = v2; }
                    }
                    if (folded) {
                        ins->op = OP_CONST;
                        ins->imm0 = res;
                        ins->imm8 = 0;
                        ins->op0 = -1;
                        ins->op1 = -1;
                        ins->op2 = -1;
                        is_const[ins->dst] = true;
                        cval[ins->dst] = res;
                    }
                } else if (ins->op == OP_PHI && ins->dst >= 0) {
                    bool a0 = (ins->imm0 >= 0 && ins->imm0 < MAX_BLOCKS && reach[ins->imm0]);
                    bool a1 = (ins->imm1 >= 0 && ins->imm1 < MAX_BLOCKS && reach[ins->imm1]);
                    if (a0 && !a1 && ins->op0 >= 0 && is_const[ins->op0]) {
                        is_const[ins->dst] = true;
                        cval[ins->dst] = cval[ins->op0];
                    } else if (a1 && !a0 && ins->op1 >= 0 && is_const[ins->op1]) {
                        is_const[ins->dst] = true;
                        cval[ins->dst] = cval[ins->op1];
                    }
                } else if (ins->op == OP_BRCOND && ins->op0 >= 0 && is_const[ins->op0]) {
                    int target = (cval[ins->op0] != 0) ? ins->imm0 : ins->imm1;
                    ins->op = OP_BR;
                    ins->op0 = -1;
                    ins->imm0 = target;
                    ins->imm1 = -1;
                }
            }
            fn_recompute_succs(f);
            if (B->succ0 >= 0 && f->blocks[B->succ0].alive && !reach[B->succ0]) {
                reach[B->succ0] = true;
                queue[qt++] = B->succ0;
            }
            if (B->succ1 >= 0 && f->blocks[B->succ1].alive && !reach[B->succ1]) {
                reach[B->succ1] = true;
                queue[qt++] = B->succ1;
            }
        }

        for (int b = 0; b < f->n_blocks; b++) {
            if (!reach[b]) f->blocks[b].alive = false;
        }
    }
}

int32_t mod_eval(const Module *m, int fn_id, const int32_t *args, int argc, int depth) {
    if (depth > 32 || fn_id < 0 || fn_id >= m->n_funcs) return -0x7FFFFFFF;
    const Function *f = &m->funcs[fn_id];
    int32_t vals[MAX_VALS];
    memset(vals, 0, (size_t)f->n_vals * sizeof(int32_t));

    int cur = 0;
    int prev = -1;
    int steps = 0;
    while (cur >= 0 && steps < 1024) {
        steps++;
        const Block *B = &f->blocks[cur];
        if (!B->alive) return -0x7FFFFFFE;
        int next_blk = -1;
        for (int i = 0; i < B->n_insts; i++) {
            const Inst *ins = &f->insts[B->insts[i]];
            int32_t v0 = (ins->op0 >= 0) ? vals[ins->op0] : 0;
            int32_t v1 = (ins->op1 >= 0) ? vals[ins->op1] : 0;
            int32_t v2 = (ins->op2 >= 0) ? vals[ins->op2] : 0;
            int32_t v3 = (ins->op3 >= 0) ? vals[ins->op3] : 0;
            switch (ins->op) {
                case OP_NOP: break;
                case OP_CONST: vals[ins->dst] = ins->imm0 + (int32_t)ins->imm8; break;
                case OP_ARG: vals[ins->dst] = (ins->imm0 < argc) ? args[ins->imm0] : 0; break;
                case OP_ADD: vals[ins->dst] = v0 + v1; break;
                case OP_SUB: vals[ins->dst] = v0 - v1; break;
                case OP_MUL: vals[ins->dst] = v0 * v1; break;
                case OP_AND: vals[ins->dst] = v0 & v1; break;
                case OP_OR:  vals[ins->dst] = v0 | v1; break;
                case OP_XOR: vals[ins->dst] = v0 ^ v1; break;
                case OP_SHL: vals[ins->dst] = v0 << (v1 & 31); break;
                case OP_SHR: vals[ins->dst] = v0 >> (v1 & 31); break;
                case OP_SLT: vals[ins->dst] = (v0 < v1) ? 1 : 0; break;
                case OP_SEQ: vals[ins->dst] = (v0 == v1) ? 1 : 0; break;
                case OP_SELECT: vals[ins->dst] = (v0 != 0) ? v1 : v2; break;
                case OP_PHI: vals[ins->dst] = (prev == ins->imm0) ? v0 : v1; break;
                case OP_CALL: {
                    int32_t sub_args[MAX_ARGS] = { v0, v1, v2, v3 };
                    vals[ins->dst] = mod_eval(m, ins->imm0, sub_args, ins->imm1, depth + 1);
                    break;
                }
                case OP_BR:
                    next_blk = ins->imm0;
                    i = B->n_insts;
                    break;
                case OP_BRCOND:
                    next_blk = (v0 != 0) ? ins->imm0 : ins->imm1;
                    i = B->n_insts;
                    break;
                case OP_RET:
                    return v0;
            }
        }
        prev = cur;
        cur = next_blk;
    }
    return -0x7FFFFFFD;
}
