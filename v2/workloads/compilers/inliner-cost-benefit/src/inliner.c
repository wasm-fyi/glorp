#include "inliner.h"
#include "glorp_shim.h"
#include <string.h>

#define MAX_HEAP_EDGES 256
#define CALL_OVERHEAD  3

typedef struct {
    int16_t caller;
    int16_t callee;
    int16_t inst_id;
    int32_t score;
    int32_t est_bloat;
    int32_t est_pruned;
    uint32_t seq;
} CallEdge;

typedef struct {
    int size;
    CallEdge items[MAX_HEAP_EDGES];
} EdgeHeap;

static void heap_push(EdgeHeap *h, CallEdge e) {
    if (h->size >= MAX_HEAP_EDGES) return;
    int i = h->size++;
    h->items[i] = e;
    while (i > 0) {
        int p = (i - 1) >> 1;
        if (h->items[p].score > h->items[i].score ||
            (h->items[p].score == h->items[i].score && h->items[p].seq < h->items[i].seq)) {
            break;
        }
        CallEdge tmp = h->items[p];
        h->items[p] = h->items[i];
        h->items[i] = tmp;
        i = p;
    }
}

static CallEdge heap_pop(EdgeHeap *h) {
    CallEdge top = h->items[0];
    h->items[0] = h->items[--h->size];
    int i = 0;
    while (1) {
        int l = (i << 1) + 1;
        int r = l + 1;
        int best = i;
        if (l < h->size) {
            if (h->items[l].score > h->items[best].score ||
                (h->items[l].score == h->items[best].score && h->items[l].seq < h->items[best].seq)) {
                best = l;
            }
        }
        if (r < h->size) {
            if (h->items[r].score > h->items[best].score ||
                (h->items[r].score == h->items[best].score && h->items[r].seq < h->items[best].seq)) {
                best = r;
            }
        }
        if (best == i) break;
        CallEdge tmp = h->items[i];
        h->items[i] = h->items[best];
        h->items[best] = tmp;
        i = best;
    }
    return top;
}

static void collect_const_vals(const Function *f, bool *is_const, int32_t *cval) {
    memset(is_const, 0, sizeof(bool) * MAX_VALS);
    memset(cval, 0, sizeof(int32_t) * MAX_VALS);
    for (int b = 0; b < f->n_blocks; b++) {
        if (!f->blocks[b].alive) continue;
        for (int i = 0; i < f->blocks[b].n_insts; i++) {
            const Inst *ins = &f->insts[f->blocks[b].insts[i]];
            if (ins->op == OP_CONST && ins->dst >= 0) {
                is_const[ins->dst] = true;
                cval[ins->dst] = ins->imm0 + (int32_t)ins->imm8;
            }
        }
    }
}

/* Detects whether callee can reach target_fn in the call graph (recursion guard). */
static bool cg_can_reach(const Module *m, int start_fn, int target_fn) {
    bool vis[MAX_FUNCS];
    int q[MAX_FUNCS];
    memset(vis, 0, sizeof(vis));
    int qh = 0, qt = 0;
    q[qt++] = start_fn;
    vis[start_fn] = true;
    while (qh < qt) {
        int u = q[qh++];
        const Function *fu = &m->funcs[u];
        if (!fu->alive) continue;
        for (int b = 0; b < fu->n_blocks; b++) {
            if (!fu->blocks[b].alive) continue;
            for (int i = 0; i < fu->blocks[b].n_insts; i++) {
                const Inst *ins = &fu->insts[fu->blocks[b].insts[i]];
                if (ins->op == OP_CALL) {
                    int v = ins->imm0;
                    if (v == target_fn) return true;
                    if (v >= 0 && v < m->n_funcs && !vis[v]) {
                        vis[v] = true;
                        q[qt++] = v;
                    }
                }
            }
        }
    }
    return false;
}

static int count_callers(const Module *m, int callee) {
    int cnt = 0;
    for (int f = 0; f < m->n_funcs; f++) {
        const Function *fn = &m->funcs[f];
        if (!fn->alive) continue;
        for (int b = 0; b < fn->n_blocks; b++) {
            if (!fn->blocks[b].alive) continue;
            for (int i = 0; i < fn->blocks[b].n_insts; i++) {
                const Inst *ins = &fn->insts[fn->blocks[b].insts[i]];
                if (ins->op == OP_CALL && ins->imm0 == callee) cnt++;
            }
        }
    }
    return cnt;
}

/* Simulates specialization of callee with constant args to score dead-branch elimination & bloat. */
static void score_call_edge(const Module *m, int caller_id, int inst_id,
                            const bool *caller_const, const int32_t *caller_cval,
                            double size_weight, CallEdge *out) {
    const Function *caller = &m->funcs[caller_id];
    const Inst *call = &caller->insts[inst_id];
    int callee_id = call->imm0;
    const Function *callee = &m->funcs[callee_id];

    out->caller = (int16_t)caller_id;
    out->callee = (int16_t)callee_id;
    out->inst_id = (int16_t)inst_id;

    int raw_size = fn_live_inst_count(callee);

    /* Abstract constant propagation over callee specialized to call-site args */
    bool c_known[MAX_VALS];
    int32_t c_val[MAX_VALS];
    memset(c_known, 0, sizeof(c_known));
    memset(c_val, 0, sizeof(c_val));

    int16_t arg_srcs[MAX_ARGS] = { call->op0, call->op1, call->op2, call->op3 };
    int const_arg_cnt = 0;
    for (int a = 0; a < call->imm1 && a < MAX_ARGS; a++) {
        if (arg_srcs[a] >= 0 && caller_const[arg_srcs[a]]) {
            const_arg_cnt++;
        }
    }

    bool reach[MAX_BLOCKS];
    memset(reach, 0, sizeof(reach));
    int q[MAX_BLOCKS];
    int qh = 0, qt = 0;
    if (callee->n_blocks > 0 && callee->blocks[0].alive) {
        reach[0] = true;
        q[qt++] = 0;
    }

    int folded_insts = 0;
    int reachable_insts = 0;
    while (qh < qt) {
        int b = q[qh++];
        const Block *B = &callee->blocks[b];
        int s0 = B->succ0;
        int s1 = B->succ1;
        for (int i = 0; i < B->n_insts; i++) {
            const Inst *ins = &callee->insts[B->insts[i]];
            if (ins->op == OP_NOP) continue;
            reachable_insts++;
            if (ins->op == OP_CONST && ins->dst >= 0) {
                c_known[ins->dst] = true;
                c_val[ins->dst] = ins->imm0 + (int32_t)ins->imm8;
            } else if (ins->op == OP_ARG && ins->dst >= 0) {
                int idx = ins->imm0;
                if (idx >= 0 && idx < call->imm1 && idx < MAX_ARGS &&
                    arg_srcs[idx] >= 0 && caller_const[arg_srcs[idx]]) {
                    c_known[ins->dst] = true;
                    c_val[ins->dst] = caller_cval[arg_srcs[idx]];
                    folded_insts++;
                }
            } else if (ins->op >= OP_ADD && ins->op <= OP_SEQ && ins->dst >= 0) {
                if (ins->op0 >= 0 && c_known[ins->op0] && ins->op1 >= 0 && c_known[ins->op1]) {
                    int32_t v0 = c_val[ins->op0], v1 = c_val[ins->op1], r = 0;
                    switch (ins->op) {
                        case OP_ADD: r = v0 + v1; break;
                        case OP_SUB: r = v0 - v1; break;
                        case OP_MUL: r = v0 * v1; break;
                        case OP_AND: r = v0 & v1; break;
                        case OP_OR:  r = v0 | v1; break;
                        case OP_XOR: r = v0 ^ v1; break;
                        case OP_SHL: r = v0 << (v1 & 31); break;
                        case OP_SHR: r = v0 >> (v1 & 31); break;
                        case OP_SLT: r = (v0 < v1) ? 1 : 0; break;
                        case OP_SEQ: r = (v0 == v1) ? 1 : 0; break;
                    }
                    c_known[ins->dst] = true;
                    c_val[ins->dst] = r;
                    folded_insts++;
                }
            } else if (ins->op == OP_BRCOND && ins->op0 >= 0 && c_known[ins->op0]) {
                int taken = (c_val[ins->op0] != 0) ? ins->imm0 : ins->imm1;
                s0 = taken;
                s1 = -1;
                folded_insts++;
            }
        }
        if (s0 >= 0 && callee->blocks[s0].alive && !reach[s0]) {
            reach[s0] = true;
            q[qt++] = s0;
        }
        if (s1 >= 0 && callee->blocks[s1].alive && !reach[s1]) {
            reach[s1] = true;
            q[qt++] = s1;
        }
    }

    int pruned_insts = raw_size - reachable_insts;
    int specialized_size = reachable_insts - folded_insts;
    if (specialized_size < 1) specialized_size = 1;

    int callers = count_callers(m, callee_id);
    int single_caller = (!callee->exported && callers == 1) ? 1 : 0;
    int net_bloat = specialized_size - CALL_OVERHEAD - (single_caller ? raw_size : 0);

    double freq = (double)(call->imm2 > 0 ? call->imm2 : 1);
    double spec_bonus = (double)const_arg_cnt * 18.0 + (double)(folded_insts + pruned_insts) * 9.5;
    double call_saving = freq * 14.0 + (single_caller ? 45.0 : 0.0);
    double bloat_penalty = (net_bloat > 0) ? ((double)net_bloat * size_weight) : ((double)net_bloat * 4.0);
    double fscore = call_saving + spec_bonus - bloat_penalty;

    /* Explicit saturating float-to-int (Wasm 2.0 nontrapping-fptoint) */
    out->score = __builtin_wasm_trunc_saturate_s_i32_f64(fscore * 10.0);
    out->est_bloat = net_bloat;
    out->est_pruned = pruned_insts + folded_insts;
}

static void replace_phi_pred(Function *f, int blk, int old_pred, int new_pred) {
    if (blk < 0 || !f->blocks[blk].alive) return;
    Block *B = &f->blocks[blk];
    for (int i = 0; i < B->n_insts; i++) {
        Inst *ins = &f->insts[B->insts[i]];
        if (ins->op != OP_PHI) continue;
        if (ins->imm0 == old_pred) ins->imm0 = new_pred;
        if (ins->imm1 == old_pred) ins->imm1 = new_pred;
    }
}

static void substitute_val(Function *f, int16_t old_v, int16_t new_v) {
    for (int b = 0; b < f->n_blocks; b++) {
        if (!f->blocks[b].alive) continue;
        for (int i = 0; i < f->blocks[b].n_insts; i++) {
            Inst *ins = &f->insts[f->blocks[b].insts[i]];
            if (ins->op0 == old_v) ins->op0 = new_v;
            if (ins->op1 == old_v) ins->op1 = new_v;
            if (ins->op2 == old_v) ins->op2 = new_v;
            if (ins->op3 == old_v) ins->op3 = new_v;
        }
    }
}

static bool inline_call_site(Module *m, int caller_id, int call_inst_id) {
    Function *caller = &m->funcs[caller_id];
    Inst call_copy = caller->insts[call_inst_id];
    if (call_copy.op != OP_CALL) return false;

    int callee_id = call_copy.imm0;
    const Function *callee = &m->funcs[callee_id];
    if (!callee->alive) return false;

    if (caller->n_blocks + callee->n_blocks + 4 >= MAX_BLOCKS) return false;
    if (caller->n_insts + callee->n_insts + 16 >= MAX_INSTS) return false;
    if (caller->n_vals + callee->n_vals + 8 >= MAX_VALS) return false;

    /* Find block & index of call_inst_id */
    int call_blk = -1, call_pos = -1;
    for (int b = 0; b < caller->n_blocks && call_blk < 0; b++) {
        if (!caller->blocks[b].alive) continue;
        for (int i = 0; i < caller->blocks[b].n_insts; i++) {
            if (caller->blocks[b].insts[i] == call_inst_id) {
                call_blk = b;
                call_pos = i;
                break;
            }
        }
    }
    if (call_blk < 0) return false;

    /* Split call_blk at call_pos into call_blk + cont_blk */
    int cont_blk = fn_new_block(caller);
    Block *CB = &caller->blocks[call_blk];
    Block *KB = &caller->blocks[cont_blk];
    KB->succ0 = CB->succ0;
    KB->succ1 = CB->succ1;
    for (int i = call_pos + 1; i < CB->n_insts; i++) {
        KB->insts[KB->n_insts++] = CB->insts[i];
    }
    CB->n_insts = (uint16_t)call_pos;
    caller->insts[call_inst_id].op = OP_NOP;

    replace_phi_pred(caller, KB->succ0, call_blk, cont_blk);
    replace_phi_pred(caller, KB->succ1, call_blk, cont_blk);

    /* Allocate block & value remapping tables for callee */
    int16_t blk_map[MAX_BLOCKS];
    int16_t val_map[MAX_VALS];
    for (int b = 0; b < callee->n_blocks; b++) {
        blk_map[b] = callee->blocks[b].alive ? (int16_t)fn_new_block(caller) : -1;
    }
    for (int v = 0; v < callee->n_vals; v++) {
        val_map[v] = (int16_t)fn_new_val(caller);
    }

    int16_t arg_srcs[MAX_ARGS] = { call_copy.op0, call_copy.op1, call_copy.op2, call_copy.op3 };
    int ret_blks[16];
    int16_t ret_vals[16];
    int n_rets = 0;

    for (int b = 0; b < callee->n_blocks; b++) {
        if (!callee->blocks[b].alive) continue;
        int dst_b = blk_map[b];
        const Block *SB = &callee->blocks[b];
        for (int i = 0; i < SB->n_insts; i++) {
            const Inst *sins = &callee->insts[SB->insts[i]];
            if (sins->op == OP_NOP) continue;
            if (sins->op == OP_ARG) {
                int idx = sins->imm0;
                int16_t av = (idx >= 0 && idx < call_copy.imm1 && idx < MAX_ARGS && arg_srcs[idx] >= 0)
                             ? arg_srcs[idx] : 0;
                val_map[sins->dst] = av;
                continue;
            }
            if (sins->op == OP_RET) {
                if (n_rets < 16) {
                    ret_blks[n_rets] = dst_b;
                    ret_vals[n_rets] = (sins->op0 >= 0) ? val_map[sins->op0] : 0;
                    n_rets++;
                }
                fn_emit(caller, dst_b, OP_BR, -1, -1, -1, -1, -1, cont_blk, -1, 0, 0);
                continue;
            }
            int16_t d = (sins->dst >= 0) ? val_map[sins->dst] : -1;
            int16_t o0 = (sins->op0 >= 0) ? val_map[sins->op0] : -1;
            int16_t o1 = (sins->op1 >= 0) ? val_map[sins->op1] : -1;
            int16_t o2 = (sins->op2 >= 0) ? val_map[sins->op2] : -1;
            int16_t o3 = (sins->op3 >= 0) ? val_map[sins->op3] : -1;
            int32_t i0 = sins->imm0;
            int32_t i1 = sins->imm1;
            if (sins->op == OP_BR) {
                i0 = blk_map[sins->imm0];
            } else if (sins->op == OP_BRCOND) {
                i0 = blk_map[sins->imm0];
                i1 = blk_map[sins->imm1];
            } else if (sins->op == OP_PHI) {
                i0 = blk_map[sins->imm0];
                i1 = blk_map[sins->imm1];
            }
            fn_emit(caller, dst_b, sins->op, d, o0, o1, o2, o3, i0, i1, sins->imm2, sins->imm8);
        }
    }

    /* Connect call_blk -> cloned callee entry */
    fn_emit(caller, call_blk, OP_BR, -1, -1, -1, -1, -1, blk_map[0], -1, 0, 0);

    /* Wire callee return value(s) into call_copy.dst */
    if (call_copy.dst >= 0) {
        if (n_rets == 1) {
            substitute_val(caller, call_copy.dst, ret_vals[0]);
        } else if (n_rets >= 2) {
            int cur_b = ret_blks[0];
            int16_t cur_v = ret_vals[0];
            for (int r = 1; r < n_rets; r++) {
                if (r < n_rets - 1) {
                    int mb = fn_new_block(caller);
                    int16_t mv = (int16_t)fn_new_val(caller);
                    /* Redirect cur_b and ret_blks[r] from cont_blk to mb */
                    Block *B0 = &caller->blocks[cur_b];
                    caller->insts[B0->insts[B0->n_insts - 1]].imm0 = mb;
                    Block *B1 = &caller->blocks[ret_blks[r]];
                    caller->insts[B1->insts[B1->n_insts - 1]].imm0 = mb;
                    fn_emit(caller, mb, OP_PHI, mv, cur_v, ret_vals[r], -1, -1, cur_b, ret_blks[r], 0, 0);
                    fn_emit(caller, mb, OP_BR, -1, -1, -1, -1, -1, cont_blk, -1, 0, 0);
                    cur_b = mb;
                    cur_v = mv;
                } else {
                    int phi_id = (int)caller->n_insts++;
                    Inst *pins = &caller->insts[phi_id];
                    memset(pins, 0, sizeof(*pins));
                    pins->op = OP_PHI;
                    pins->dst = call_copy.dst;
                    pins->op0 = cur_v;
                    pins->op1 = ret_vals[r];
                    pins->op2 = -1;
                    pins->op3 = -1;
                    pins->imm0 = cur_b;
                    pins->imm1 = ret_blks[r];
                    for (int k = KB->n_insts; k > 0; k--) {
                        KB->insts[k] = KB->insts[k - 1];
                    }
                    KB->insts[0] = (int16_t)phi_id;
                    KB->n_insts++;
                }
            }
        }
    }

    fn_recompute_succs(caller);
    fn_simplify_constants(caller);
    return true;
}

static int module_code_size(const Module *m) {
    int tot = 0;
    for (int f = 0; f < m->n_funcs; f++) {
        if (m->funcs[f].alive) tot += fn_live_inst_count(&m->funcs[f]);
    }
    return tot;
}

void run_inliner(Module *m, int max_growth_budget, double size_weight, InlinerStats *stats) {
    memset(stats, 0, sizeof(*stats));
    stats->initial_code_size = module_code_size(m);

    EdgeHeap heap;
    heap.size = 0;
    uint32_t seq = 0;

    bool c_known[MAX_VALS];
    int32_t c_val[MAX_VALS];

    for (int f = 0; f < m->n_funcs; f++) {
        const Function *fn = &m->funcs[f];
        if (!fn->alive) continue;
        collect_const_vals(fn, c_known, c_val);
        for (int b = 0; b < fn->n_blocks; b++) {
            if (!fn->blocks[b].alive) continue;
            for (int i = 0; i < fn->blocks[b].n_insts; i++) {
                int iid = fn->blocks[b].insts[i];
                if (fn->insts[iid].op == OP_CALL) {
                    CallEdge e;
                    score_call_edge(m, f, iid, c_known, c_val, size_weight, &e);
                    e.seq = seq++;
                    heap_push(&heap, e);
                }
            }
        }
    }

    int current_growth = 0;
    while (heap.size > 0) {
        CallEdge e = heap_pop(&heap);
        Function *caller = &m->funcs[e.caller];
        Function *callee = &m->funcs[e.callee];
        if (!caller->alive || !callee->alive) continue;
        if (caller->insts[e.inst_id].op != OP_CALL || caller->insts[e.inst_id].imm0 != e.callee) {
            continue;
        }

        if (e.caller == e.callee || cg_can_reach(m, e.callee, e.caller)) {
            stats->total_rejected_rec++;
            continue;
        }

        /* Re-score with fresh constant info */
        collect_const_vals(caller, c_known, c_val);
        score_call_edge(m, e.caller, e.inst_id, c_known, c_val, size_weight, &e);

        if (e.score <= 0 || current_growth + e.est_bloat > max_growth_budget) {
            stats->total_rejected_bloat++;
            continue;
        }

        int before_insts = fn_live_inst_count(caller);
        if (!inline_call_site(m, e.caller, e.inst_id)) continue;

        stats->total_inlined++;
        stats->total_dead_branches_pruned += e.est_pruned;

        /* Remove single-caller non-exported callee if dead */
        if (!callee->exported && count_callers(m, e.callee) == 0) {
            callee->alive = false;
        }
        current_growth = module_code_size(m) - stats->initial_code_size;
        (void)before_insts;

        /* Re-enqueue any newly exposed call sites in caller */
        collect_const_vals(caller, c_known, c_val);
        for (int b = 0; b < caller->n_blocks; b++) {
            if (!caller->blocks[b].alive) continue;
            for (int i = 0; i < caller->blocks[b].n_insts; i++) {
                int iid = caller->blocks[b].insts[i];
                if (caller->insts[iid].op == OP_CALL) {
                    CallEdge ne;
                    score_call_edge(m, e.caller, iid, c_known, c_val, size_weight, &ne);
                    ne.seq = seq++;
                    heap_push(&heap, ne);
                }
            }
        }
    }

    stats->final_code_size = module_code_size(m);
}
