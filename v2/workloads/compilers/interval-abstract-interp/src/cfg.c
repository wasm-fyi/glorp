#include "cfg.h"
#include <string.h>

void cfg_init(IRCFG *c) {
    memset(c, 0, sizeof(*c));
    cfg_add_threshold(c, 0);
    cfg_add_threshold(c, 1);
    cfg_add_threshold(c, 4);
    cfg_add_threshold(c, 8);
    cfg_add_threshold(c, 16);
    cfg_add_threshold(c, 32);
    cfg_add_threshold(c, 64);
    cfg_add_threshold(c, 128);
}

int cfg_new_block(IRCFG *c) {
    if (c->n_blocks >= MAX_BLOCKS) return -1;
    int b = (int)c->n_blocks++;
    c->blocks[b].succ0 = -1;
    c->blocks[b].succ1 = -1;
    return b;
}

int cfg_new_var(IRCFG *c) {
    if (c->n_vars >= MAX_VARS) return -1;
    return (int)c->n_vars++;
}

int cfg_emit(IRCFG *c, int blk, uint8_t op, int16_t dst, int16_t op0, int16_t op1,
             int32_t imm0, int32_t imm1, int32_t imm2) {
    if (c->n_insts >= MAX_INSTS || c->blocks[blk].n_insts >= MAX_BLK_INSTS) return -1;
    int id = (int)c->n_insts++;
    IRInst *ins = &c->insts[id];
    ins->op = op;
    ins->eliminated = false;
    ins->dst = dst;
    ins->op0 = op0;
    ins->op1 = op1;
    ins->imm0 = imm0;
    ins->imm1 = imm1;
    ins->imm2 = imm2;
    if (op == IR_BOUNDS_CHECK) {
        ins->imm0 = c->n_checks++;
    }
    c->blocks[blk].insts[c->blocks[blk].n_insts++] = (int16_t)id;
    if (op == IR_BR) {
        c->blocks[blk].succ0 = (int16_t)imm0;
    } else if (op == IR_BRCOND) {
        c->blocks[blk].succ0 = (int16_t)imm0;
        c->blocks[blk].succ1 = (int16_t)imm1;
    }
    return id;
}

void cfg_add_threshold(IRCFG *c, int64_t t) {
    for (int i = 0; i < c->n_thresh; i++) {
        if (c->thresholds[i] == t) return;
    }
    if (c->n_thresh < MAX_THRESH) {
        c->thresholds[c->n_thresh++] = t;
    }
}

static void dfs_postorder(IRCFG *c, int u, uint8_t *state, int16_t *post, int *plen) {
    state[u] = 1; /* active */
    int s[2] = { c->blocks[u].succ0, c->blocks[u].succ1 };
    for (int i = 0; i < 2; i++) {
        int v = s[i];
        if (v < 0) continue;
        if (state[v] == 1) {
            c->blocks[v].is_loop_header = true;
        } else if (state[v] == 0) {
            dfs_postorder(c, v, state, post, plen);
        }
    }
    state[u] = 2; /* done */
    post[(*plen)++] = (int16_t)u;
}

void cfg_finalize(IRCFG *c) {
    /* Sort thresholds ascending */
    for (int i = 1; i < c->n_thresh; i++) {
        int64_t key = c->thresholds[i];
        int j = i - 1;
        while (j >= 0 && c->thresholds[j] > key) {
            c->thresholds[j + 1] = c->thresholds[j];
            j--;
        }
        c->thresholds[j + 1] = key;
    }

    for (int b = 0; b < c->n_blocks; b++) {
        c->blocks[b].n_preds = 0;
        c->blocks[b].is_loop_header = false;
    }
    for (int b = 0; b < c->n_blocks; b++) {
        int s0 = c->blocks[b].succ0;
        int s1 = c->blocks[b].succ1;
        if (s0 >= 0 && c->blocks[s0].n_preds < MAX_PREDS) {
            c->blocks[s0].preds[c->blocks[s0].n_preds++] = (int16_t)b;
        }
        if (s1 >= 0 && s1 != s0 && c->blocks[s1].n_preds < MAX_PREDS) {
            c->blocks[s1].preds[c->blocks[s1].n_preds++] = (int16_t)b;
        }
    }

    uint8_t state[MAX_BLOCKS];
    int16_t post[MAX_BLOCKS];
    int plen = 0;
    memset(state, 0, sizeof(state));
    if (c->n_blocks > 0) {
        dfs_postorder(c, 0, state, post, &plen);
    }
    c->rpo_len = (int16_t)plen;
    for (int i = 0; i < plen; i++) {
        c->rpo_order[i] = post[plen - 1 - i];
    }
}

EvalResult cfg_eval(const IRCFG *c, const int32_t *params, int n_params) {
    EvalResult res = { 0, 0, 0, 0 };
    int64_t vars[MAX_VARS];
    memset(vars, 0, sizeof(vars));

    int cur = 0, prev = -1, steps = 0;
    uint64_t acc = 0x9e3779b97f4a7c15ULL;
    while (cur >= 0 && steps < 4096) {
        steps++;
        const IRBlock *B = &c->blocks[cur];
        int next_blk = -1;
        for (int i = 0; i < B->n_insts; i++) {
            const IRInst *ins = &c->insts[B->insts[i]];
            int64_t v0 = (ins->op0 >= 0) ? vars[ins->op0] : 0;
            int64_t v1 = (ins->op1 >= 0) ? vars[ins->op1] : 0;
            switch (ins->op) {
                case IR_NOP: break;
                case IR_CONST: vars[ins->dst] = ins->imm0; break;
                case IR_PARAM:
                    vars[ins->dst] = (ins->imm0 < n_params) ? params[ins->imm0] : ins->imm1;
                    break;
                case IR_PHI:
                    vars[ins->dst] = (prev == ins->imm0) ? v0 : v1;
                    break;
                case IR_ADD: vars[ins->dst] = v0 + v1; break;
                case IR_SUB: vars[ins->dst] = v0 - v1; break;
                case IR_MUL: vars[ins->dst] = v0 * v1; break;
                case IR_AND: vars[ins->dst] = v0 & v1; break;
                case IR_SHL: vars[ins->dst] = v0 << (v1 & 31); break;
                case IR_SHR: vars[ins->dst] = v0 >> (v1 & 31); break;
                case IR_CMP: {
                    bool ok = false;
                    switch ((CmpKind)ins->imm0) {
                        case CMP_LT: ok = v0 < v1; break;
                        case CMP_LE: ok = v0 <= v1; break;
                        case CMP_EQ: ok = v0 == v1; break;
                        case CMP_NE: ok = v0 != v1; break;
                        case CMP_GE: ok = v0 >= v1; break;
                        case CMP_GT: ok = v0 > v1; break;
                    }
                    vars[ins->dst] = ok ? 1 : 0;
                    break;
                }
                case IR_BITMASK_EQ:
                    vars[ins->dst] = ((v0 & (int64_t)ins->imm0) == (int64_t)ins->imm1) ? 1 : 0;
                    break;
                case IR_BOUNDS_CHECK:
                    res.checks_run++;
                    acc = (acc ^ (uint64_t)(v0 * 131 + v1)) * 1099511628211ULL;
                    if (v0 < 0 || v0 >= v1) {
                        if (ins->eliminated) res.elim_violations++;
                        else res.retained_violations++;
                    }
                    break;
                case IR_BR:
                    next_blk = ins->imm0;
                    i = B->n_insts;
                    break;
                case IR_BRCOND:
                    next_blk = (v0 != 0) ? ins->imm0 : ins->imm1;
                    i = B->n_insts;
                    break;
                case IR_RET:
                    res.checksum = (int64_t)(acc ^ (uint64_t)v0);
                    return res;
            }
        }
        prev = cur;
        cur = next_blk;
    }
    res.checksum = (int64_t)acc;
    return res;
}
