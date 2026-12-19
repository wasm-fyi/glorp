#include "analyzer.h"
#include <string.h>

static AbsEnv env_bot(void) {
    AbsEnv e;
    e.reachable = false;
    for (int i = 0; i < MAX_VARS; i++) e.vars[i] = av_bot();
    return e;
}

static void env_join(AbsEnv *dst, const AbsEnv *src, int n_vars) {
    if (!src->reachable) return;
    if (!dst->reachable) {
        *dst = *src;
        return;
    }
    for (int i = 0; i < n_vars; i++) {
        dst->vars[i] = av_join(dst->vars[i], src->vars[i]);
    }
}

static bool env_equal(const AbsEnv *a, const AbsEnv *b, int n_vars) {
    if (a->reachable != b->reachable) return false;
    if (!a->reachable) return true;
    for (int i = 0; i < n_vars; i++) {
        if (!av_equal(a->vars[i], b->vars[i])) return false;
    }
    return true;
}

static AbsVal eval_cmp_abs(AbsVal a, AbsVal b, CmpKind cmp) {
    if (a.iv.is_bot || b.iv.is_bot) return av_bot();
    RefinedPair rp = av_refine_cmp(a, b, cmp);
    bool can_true = !rp.true_lhs.iv.is_bot;
    bool can_false = !rp.false_lhs.iv.is_bot;
    if (can_true && !can_false) return av_const(1);
    if (!can_true && can_false) return av_const(0);
    return av_reduce((AbsVal){ iv_range(0, 1), cg_top() });
}

/* Indirect transfer hooks (exercises Wasm reference-types call_indirect tables) */
static void xfer_add(const IRInst *ins, AbsEnv *e) {
    AbsVal a = e->vars[ins->op0], b = e->vars[ins->op1];
    e->vars[ins->dst] = av_reduce((AbsVal){ iv_add(a.iv, b.iv), cg_add(a.cg, b.cg) });
}
static void xfer_sub(const IRInst *ins, AbsEnv *e) {
    AbsVal a = e->vars[ins->op0], b = e->vars[ins->op1];
    e->vars[ins->dst] = av_reduce((AbsVal){ iv_sub(a.iv, b.iv), cg_sub(a.cg, b.cg) });
}
static void xfer_mul(const IRInst *ins, AbsEnv *e) {
    AbsVal a = e->vars[ins->op0], b = e->vars[ins->op1];
    e->vars[ins->dst] = av_reduce((AbsVal){ iv_mul(a.iv, b.iv), cg_mul(a.cg, b.cg) });
}
static void xfer_and(const IRInst *ins, AbsEnv *e) {
    AbsVal a = e->vars[ins->op0], b = e->vars[ins->op1];
    e->vars[ins->dst] = av_reduce((AbsVal){ iv_and(a.iv, b.iv), cg_and(a.cg, b.cg) });
}
static void xfer_shl(const IRInst *ins, AbsEnv *e) {
    AbsVal a = e->vars[ins->op0], b = e->vars[ins->op1];
    e->vars[ins->dst] = av_reduce((AbsVal){ iv_shl(a.iv, b.iv), cg_shl(a.cg, b.cg) });
}
static void xfer_shr(const IRInst *ins, AbsEnv *e) {
    AbsVal a = e->vars[ins->op0], b = e->vars[ins->op1];
    e->vars[ins->dst] = av_reduce((AbsVal){ iv_shr(a.iv, b.iv), cg_top() });
}

static const TransferHook arith_hooks[6] = {
    xfer_add, xfer_sub, xfer_mul, xfer_and, xfer_shl, xfer_shr
};

static void transfer_block(const IRCFG *c, int blk,
                           const AbsEnv edge_in[MAX_BLOCKS][MAX_BLOCKS],
                           AbsEnv *in_env,
                           AbsEnv *phi_state,
                           AbsEnv *out_true,
                           AbsEnv *out_false,
                           bool is_narrowing,
                           int visit_count) {
    const IRBlock *B = &c->blocks[blk];
    AbsEnv joined = env_bot();

    if (blk == 0) {
        joined.reachable = true;
        for (int i = 0; i < c->n_vars; i++) joined.vars[i] = av_top();
    } else {
        for (int p = 0; p < B->n_preds; p++) {
            int pred = B->preds[p];
            env_join(&joined, &edge_in[pred][blk], c->n_vars);
        }
    }

    *in_env = joined;

    *out_true = *in_env;
    *out_false = env_bot();
    if (!in_env->reachable) return;

    AbsEnv cur = *in_env;
    /* Track which var produced each condition for branch-guard refinement */
    int16_t cmp_lhs[MAX_VARS];
    int16_t cmp_rhs[MAX_VARS];
    int8_t  cmp_kind[MAX_VARS];
    uint8_t cond_tag[MAX_VARS]; /* 0=none, 1=cmp, 2=bitmask_eq */
    int32_t bm_mask[MAX_VARS];
    int32_t bm_rem[MAX_VARS];
    memset(cond_tag, 0, sizeof(cond_tag));

    for (int i = 0; i < B->n_insts; i++) {
        const IRInst *ins = &c->insts[B->insts[i]];
        switch (ins->op) {
            case IR_NOP: break;
            case IR_CONST:
                cur.vars[ins->dst] = av_const(ins->imm0);
                break;
            case IR_PARAM:
                cur.vars[ins->dst] = av_reduce((AbsVal){ iv_range(ins->imm1, ins->imm2), cg_top() });
                break;
            case IR_PHI: {
                int p0 = ins->imm0, p1 = ins->imm1;
                AbsVal v0 = (p0 >= 0 && edge_in[p0][blk].reachable) ? edge_in[p0][blk].vars[ins->op0] : av_bot();
                AbsVal v1 = (p1 >= 0 && edge_in[p1][blk].reachable) ? edge_in[p1][blk].vars[ins->op1] : av_bot();
                AbsVal merged = av_join(v0, v1);
                AbsVal prev_p = phi_state->vars[ins->dst];
                if (is_narrowing) cur.vars[ins->dst] = av_narrow(prev_p, merged);
                else if (B->is_loop_header && visit_count > 2) cur.vars[ins->dst] = av_widen(prev_p, merged, c->thresholds, c->n_thresh);
                else cur.vars[ins->dst] = merged;
                phi_state->vars[ins->dst] = cur.vars[ins->dst];
                break;
            }
            case IR_ADD:
            case IR_SUB:
            case IR_MUL:
            case IR_AND:
            case IR_SHL:
            case IR_SHR:
                arith_hooks[ins->op - IR_ADD](ins, &cur);
                break;
            case IR_CMP:
                cur.vars[ins->dst] = eval_cmp_abs(cur.vars[ins->op0], cur.vars[ins->op1], (CmpKind)ins->imm0);
                cond_tag[ins->dst] = 1;
                cmp_lhs[ins->dst] = ins->op0;
                cmp_rhs[ins->dst] = ins->op1;
                cmp_kind[ins->dst] = (int8_t)ins->imm0;
                break;
            case IR_BITMASK_EQ:
                cur.vars[ins->dst] = av_reduce((AbsVal){ iv_range(0, 1), cg_top() });
                cond_tag[ins->dst] = 2;
                cmp_lhs[ins->dst] = ins->op0;
                bm_mask[ins->dst] = ins->imm0;
                bm_rem[ins->dst] = ins->imm1;
                break;
            case IR_BOUNDS_CHECK:
                break;
            case IR_BR:
                *out_true = cur;
                *out_false = env_bot();
                return;
            case IR_BRCOND: {
                AbsVal cv = cur.vars[ins->op0];
                *out_true = cur;
                *out_false = cur;
                if (cv.iv.is_bot || (cv.iv.lo == 0 && cv.iv.hi == 0)) {
                    out_true->reachable = false;
                }
                if (cv.iv.is_bot || (cv.iv.lo >= 1 && cv.iv.hi >= 1)) {
                    out_false->reachable = false;
                }
                if (cond_tag[ins->op0] == 1) {
                    int16_t lv = cmp_lhs[ins->op0];
                    int16_t rv = cmp_rhs[ins->op0];
                    CmpKind ck = (CmpKind)cmp_kind[ins->op0];
                    RefinedPair rp = av_refine_cmp(cur.vars[lv], cur.vars[rv], ck);
                    if (rp.true_lhs.iv.is_bot) out_true->reachable = false;
                    else out_true->vars[lv] = rp.true_lhs;
                    if (rp.false_lhs.iv.is_bot) out_false->reachable = false;
                    else out_false->vars[lv] = rp.false_lhs;

                    /* Symmetric refinement on rhs when comparing two variables */
                    CmpKind inv = (ck == CMP_LT) ? CMP_GT : (ck == CMP_LE) ? CMP_GE :
                                  (ck == CMP_GT) ? CMP_LT : (ck == CMP_GE) ? CMP_LE : ck;
                    RefinedPair rp2 = av_refine_cmp(cur.vars[rv], cur.vars[lv], inv);
                    if (rp2.true_lhs.iv.is_bot) out_true->reachable = false;
                    else out_true->vars[rv] = rp2.true_lhs;
                    if (rp2.false_lhs.iv.is_bot) out_false->reachable = false;
                    else out_false->vars[rv] = rp2.false_lhs;
                } else if (cond_tag[ins->op0] == 2) {
                    int16_t lv = cmp_lhs[ins->op0];
                    AbsVal refT = av_refine_bitmask_eq(cur.vars[lv], (uint64_t)bm_mask[ins->op0], bm_rem[ins->op0], true);
                    if (refT.iv.is_bot) out_true->reachable = false;
                    else out_true->vars[lv] = refT;
                }
                return;
            }
            case IR_RET:
                *out_true = cur;
                *out_false = env_bot();
                return;
        }
    }
    *out_true = cur;
}

AnalysisStats analyze_and_elim_bounds(IRCFG *c, AbsEnv *out_envs) {
    AnalysisStats st;
    memset(&st, 0, sizeof(st));

    static AbsEnv edge_in[MAX_BLOCKS][MAX_BLOCKS];
    static AbsEnv blk_in[MAX_BLOCKS];
    static AbsEnv phi_state[MAX_BLOCKS];
    static int visits[MAX_BLOCKS];

    for (int i = 0; i < MAX_BLOCKS; i++) {
        blk_in[i] = env_bot();
        phi_state[i] = env_bot();
        visits[i] = 0;
        for (int j = 0; j < MAX_BLOCKS; j++) {
            edge_in[i][j] = env_bot();
        }
    }

    /* Phase 1: Ascending fixpoint with delayed threshold widening */
    for (int iter = 0; iter < 16; iter++) {
        bool changed = false;
        st.widen_iters++;
        for (int idx = 0; idx < c->rpo_len; idx++) {
            int b = c->rpo_order[idx];
            visits[b]++;
            AbsEnv prev_in = blk_in[b];
            AbsEnv prev_phi = phi_state[b];
            AbsEnv outT, outF;
            transfer_block(c, b, edge_in, &blk_in[b], &phi_state[b], &outT, &outF, false, visits[b]);
            if (!env_equal(&prev_in, &blk_in[b], c->n_vars)) changed = true;
            for (int v = 0; v < c->n_vars; v++) {
                if (!av_equal(prev_phi.vars[v], phi_state[b].vars[v])) { changed = true; break; }
            }

            int s0 = c->blocks[b].succ0;
            int s1 = c->blocks[b].succ1;
            if (s0 >= 0 && !env_equal(&edge_in[b][s0], &outT, c->n_vars)) {
                edge_in[b][s0] = outT;
                changed = true;
            }
            if (s1 >= 0 && !env_equal(&edge_in[b][s1], &outF, c->n_vars)) {
                edge_in[b][s1] = outF;
                changed = true;
            }
        }
        if (!changed) break;
    }

    /* Phase 2: Descending narrowing pass to recover tight finite loop bounds */
    for (int iter = 0; iter < 4; iter++) {
        st.narrow_iters++;
        for (int idx = 0; idx < c->rpo_len; idx++) {
            int b = c->rpo_order[idx];
            AbsEnv outT, outF;
            transfer_block(c, b, edge_in, &blk_in[b], &phi_state[b], &outT, &outF, true, visits[b]);
            int s0 = c->blocks[b].succ0;
            int s1 = c->blocks[b].succ1;
            if (s0 >= 0) edge_in[b][s0] = outT;
            if (s1 >= 0) edge_in[b][s1] = outF;
        }
    }

    /* Phase 3: Evaluate bounds checks in each block using final abstract environments */
    for (int b = 0; b < c->n_blocks; b++) {
        out_envs[b] = blk_in[b];
        if (!blk_in[b].reachable) continue;

        /* Re-run block locally to get exact point-of-check abstract values */
        AbsEnv cur = blk_in[b];
        const IRBlock *B = &c->blocks[b];
        for (int i = 0; i < B->n_insts; i++) {
            IRInst *ins = &c->insts[B->insts[i]];
            if (ins->op == IR_CONST) {
                cur.vars[ins->dst] = av_const(ins->imm0);
            } else if (ins->op == IR_PARAM) {
                cur.vars[ins->dst] = av_reduce((AbsVal){ iv_range(ins->imm1, ins->imm2), cg_top() });
            } else if (ins->op == IR_PHI) {
                int p0 = ins->imm0, p1 = ins->imm1;
                AbsVal v0 = (p0 >= 0 && edge_in[p0][b].reachable) ? edge_in[p0][b].vars[ins->op0] : av_bot();
                AbsVal v1 = (p1 >= 0 && edge_in[p1][b].reachable) ? edge_in[p1][b].vars[ins->op1] : av_bot();
                cur.vars[ins->dst] = av_join(v0, v1);
            } else if (ins->op >= IR_ADD && ins->op <= IR_SHR) {
                arith_hooks[ins->op - IR_ADD](ins, &cur);
            } else if (ins->op == IR_BOUNDS_CHECK) {
                st.total_checks++;
                AbsVal idx_v = cur.vars[ins->op0];
                AbsVal len_v = cur.vars[ins->op1];
                if (!idx_v.iv.is_bot && !len_v.iv.is_bot &&
                    idx_v.iv.lo >= 0 && idx_v.iv.hi < len_v.iv.lo) {
                    ins->eliminated = true;
                    st.eliminated_checks++;
                    if (idx_v.cg.mod != 0 && (idx_v.cg.mod % 4 == 0)) {
                        st.aligned4_proofs++;
                    }
                } else {
                    ins->eliminated = false;
                    st.retained_checks++;
                }
            }
        }
    }

    return st;
}
