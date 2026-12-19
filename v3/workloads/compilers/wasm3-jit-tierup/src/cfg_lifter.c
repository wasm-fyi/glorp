#include "wasm_ir.h"
#include "glorp_shim.h"
#include <string.h>

static uint32_t cfg_new_block(WasmCFG *cfg, uint32_t start_ins) {
    if (cfg->num_blocks >= cfg->cap_blocks) {
        uint32_t ncap = cfg->cap_blocks ? cfg->cap_blocks * 2 : 16;
        WasmBasicBlock *nb = (WasmBasicBlock *)glorp_realloc(cfg->blocks, ncap * sizeof(WasmBasicBlock));
        if (!nb) return 0;
        cfg->blocks = nb;
        cfg->cap_blocks = ncap;
    }
    uint32_t id = cfg->num_blocks++;
    WasmBasicBlock *bb = &cfg->blocks[id];
    memset(bb, 0, sizeof(*bb));
    bb->id = id;
    bb->start_ins = start_ins;
    bb->end_ins = start_ins;
    bb->rpo_num = -1;
    bb->idom = -1;
    return id;
}

static void cfg_add_edge(WasmCFG *cfg, uint32_t from, uint32_t to) {
    if (from >= cfg->num_blocks || to >= cfg->num_blocks) return;
    WasmBasicBlock *a = &cfg->blocks[from];
    WasmBasicBlock *b = &cfg->blocks[to];
    for (uint8_t i = 0; i < a->num_succs; i++) {
        if (a->succs[i] == to) return;
    }
    if (a->num_succs < MAX_BB_EDGES) a->succs[a->num_succs++] = to;
    if (b->num_preds < MAX_BB_EDGES) b->preds[b->num_preds++] = from;
}

typedef struct {
    uint8_t  kind;         /* OP_BLOCK, OP_LOOP, OP_IF, or 0 for function */
    uint32_t header_bb;    /* loop header or if header */
    uint32_t exit_bb;      /* merge/exit block */
    uint32_t else_bb;      /* for OP_IF */
    uint32_t open_ins;
    uint8_t  has_else;
} CtrlFrame;

/* Iterative DFS to compute Reverse Post-Order */
static void compute_rpo(WasmCFG *cfg) {
    uint32_t n = cfg->num_blocks;
    if (n == 0) return;
    uint8_t *vis = (uint8_t *)glorp_calloc(n, 1);
    uint32_t *stk_bb = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    uint8_t *stk_it = (uint8_t *)glorp_malloc(n);
    uint32_t *post = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    uint32_t sp = 0, np = 0;

    vis[0] = 1;
    stk_bb[sp] = 0;
    stk_it[sp] = 0;
    sp++;

    while (sp > 0) {
        uint32_t u = stk_bb[sp - 1];
        uint8_t it = stk_it[sp - 1];
        if (it < cfg->blocks[u].num_succs) {
            stk_it[sp - 1] = it + 1;
            uint32_t v = cfg->blocks[u].succs[it];
            if (v < n && !vis[v]) {
                vis[v] = 1;
                stk_bb[sp] = v;
                stk_it[sp] = 0;
                sp++;
            }
        } else {
            post[np++] = u;
            sp--;
        }
    }

    cfg->rpo_order = (uint32_t *)glorp_malloc(np * sizeof(uint32_t));
    cfg->num_rpo = np;
    for (uint32_t i = 0; i < np; i++) {
        uint32_t bb = post[np - 1 - i];
        cfg->rpo_order[i] = bb;
        cfg->blocks[bb].rpo_num = (int32_t)i;
    }
}

/* Cooper-Harvey-Kennedy iterative Dominator Tree */
static int32_t dom_intersect(const WasmCFG *cfg, int32_t b1, int32_t b2) {
    int32_t f1 = b1, f2 = b2;
    int32_t guard = 0;
    while (f1 != f2 && guard++ < 512) {
        while (f1 != f2 && cfg->blocks[f1].rpo_num > cfg->blocks[f2].rpo_num) {
            f1 = cfg->blocks[f1].idom;
            if (f1 < 0) return 0;
        }
        while (f1 != f2 && cfg->blocks[f2].rpo_num > cfg->blocks[f1].rpo_num) {
            f2 = cfg->blocks[f2].idom;
            if (f2 < 0) return 0;
        }
    }
    return f1;
}

static void compute_dominators(WasmCFG *cfg) {
    if (cfg->num_rpo == 0) return;
    cfg->blocks[0].idom = 0;
    bool changed = true;
    int iter = 0;
    while (changed && iter++ < 64) {
        changed = false;
        for (uint32_t idx = 1; idx < cfg->num_rpo; idx++) {
            uint32_t b = cfg->rpo_order[idx];
            WasmBasicBlock *bb = &cfg->blocks[b];
            int32_t new_idom = -1;
            for (uint8_t p = 0; p < bb->num_preds; p++) {
                uint32_t pred = bb->preds[p];
                if (cfg->blocks[pred].idom != -1) {
                    if (new_idom == -1) new_idom = (int32_t)pred;
                    else new_idom = dom_intersect(cfg, (int32_t)pred, new_idom);
                }
            }
            if (new_idom != -1 && bb->idom != new_idom) {
                bb->idom = new_idom;
                changed = true;
            }
        }
    }
}

static bool dominates(const WasmCFG *cfg, uint32_t a, uint32_t b) {
    int32_t cur = (int32_t)b;
    int guard = 0;
    while (cur >= 0 && guard++ < 256) {
        if ((uint32_t)cur == a) return true;
        if (cur == cfg->blocks[cur].idom) break;
        cur = cfg->blocks[cur].idom;
    }
    return false;
}

/* Natural loop discovery from back-edges (u -> h where h dominates u) */
static void compute_loops(WasmCFG *cfg) {
    uint32_t n = cfg->num_blocks;
    if (n == 0) return;
    uint32_t *work = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    uint8_t *in_loop = (uint8_t *)glorp_malloc(n);

    for (uint32_t u = 0; u < n; u++) {
        if (cfg->blocks[u].rpo_num < 0) continue;
        for (uint8_t s = 0; s < cfg->blocks[u].num_succs; s++) {
            uint32_t h = cfg->blocks[u].succs[s];
            if (dominates(cfg, h, u)) {
                cfg->num_backedges++;
                if (!cfg->blocks[h].is_loop_header) {
                    cfg->blocks[h].is_loop_header = 1;
                    cfg->num_loops++;
                }
                memset(in_loop, 0, n);
                in_loop[h] = 1;
                uint32_t wp = 0;
                if (!in_loop[u]) {
                    in_loop[u] = 1;
                    work[wp++] = u;
                }
                while (wp > 0) {
                    uint32_t x = work[--wp];
                    for (uint8_t p = 0; p < cfg->blocks[x].num_preds; p++) {
                        uint32_t pr = cfg->blocks[x].preds[p];
                        if (!in_loop[pr]) {
                            in_loop[pr] = 1;
                            work[wp++] = pr;
                        }
                    }
                }
                for (uint32_t b = 0; b < n; b++) {
                    if (in_loop[b]) {
                        cfg->blocks[b].loop_depth++;
                        if (cfg->blocks[b].loop_depth > cfg->max_loop_depth) {
                            cfg->max_loop_depth = cfg->blocks[b].loop_depth;
                        }
                    }
                }
            }
        }
    }
}

/* Check if instruction index i is in provable tail position for function f */
static bool is_tail_position(const WasmFunc *f, uint32_t i) {
    uint32_t j = i + 1;
    while (j < f->num_ins) {
        uint8_t op = f->ins[j].opcode;
        if (op == OP_NOP) { j++; continue; }
        if (op == OP_RETURN) return true;
        if (op == OP_END) {
            /* If every remaining instruction up to function end is END/NOP, we are in tail position */
            uint32_t k = j;
            bool all_ends = true;
            while (k < f->num_ins) {
                uint8_t kop = f->ins[k].opcode;
                if (kop != OP_END && kop != OP_NOP) { all_ends = false; break; }
                k++;
            }
            if (all_ends) return true;
            return false;
        }
        return false;
    }
    return false;
}

static void lift_func_cfg(const WasmModule *mod, WasmFunc *f, RecompileStats *st) {
    WasmCFG *cfg = &f->cfg;
    memset(cfg, 0, sizeof(*cfg));

    CtrlFrame cstack[64];
    uint32_t csp = 0;

    uint32_t entry = cfg_new_block(cfg, 0);
    uint32_t func_exit = cfg_new_block(cfg, f->num_ins);

    cstack[csp].kind = 0;
    cstack[csp].header_bb = entry;
    cstack[csp].exit_bb = func_exit;
    cstack[csp].else_bb = func_exit;
    cstack[csp].open_ins = 0;
    cstack[csp].has_else = 0;
    csp++;

    uint32_t cur = entry;
    bool cur_terminated = false;

    const FuncType *ftype = (f->type_idx < mod->num_types) ? &mod->types[f->type_idx] : NULL;

    for (uint32_t i = 0; i < f->num_ins; i++) {
        WasmInstr *ins = &f->ins[i];
        uint8_t op = ins->opcode;

        /* Tag tail-call candidates statically */
        if ((op == OP_CALL || op == OP_CALL_INDIRECT) && ftype && is_tail_position(f, i)) {
            uint32_t callee_tidx = 0xFFFFFFFFu;
            if (op == OP_CALL && (uint32_t)ins->imm0 < mod->num_funcs) {
                callee_tidx = mod->funcs[(uint32_t)ins->imm0].type_idx;
            } else if (op == OP_CALL_INDIRECT) {
                callee_tidx = (uint32_t)ins->imm0;
            }
            if (callee_tidx < mod->num_types) {
                const FuncType *ct = &mod->types[callee_tidx];
                if (ct->num_results == ftype->num_results &&
                    (ct->num_results == 0 || ct->results[0] == ftype->results[0])) {
                    ins->flags |= 1u; /* tail_candidate */
                }
            }
        }

        if (op == OP_BLOCK) {
            uint32_t body_bb = cfg_new_block(cfg, i + 1);
            uint32_t exit_bb = cfg_new_block(cfg, i + 1);
            cfg->blocks[cur].end_ins = i + 1;
            if (!cur_terminated) cfg_add_edge(cfg, cur, body_bb);
            if (csp < 64) {
                cstack[csp++] = (CtrlFrame){OP_BLOCK, body_bb, exit_bb, exit_bb, i, 0};
            }
            cur = body_bb;
            cur_terminated = false;
        } else if (op == OP_LOOP) {
            uint32_t hdr_bb = cfg_new_block(cfg, i + 1);
            uint32_t exit_bb = cfg_new_block(cfg, i + 1);
            cfg->blocks[cur].end_ins = i + 1;
            if (!cur_terminated) cfg_add_edge(cfg, cur, hdr_bb);
            if (csp < 64) {
                cstack[csp++] = (CtrlFrame){OP_LOOP, hdr_bb, exit_bb, exit_bb, i, 0};
            }
            cur = hdr_bb;
            cur_terminated = false;
        } else if (op == OP_IF) {
            uint32_t then_bb = cfg_new_block(cfg, i + 1);
            uint32_t else_bb = cfg_new_block(cfg, i + 1);
            uint32_t exit_bb = cfg_new_block(cfg, i + 1);
            cfg->blocks[cur].end_ins = i + 1;
            if (!cur_terminated) {
                cfg_add_edge(cfg, cur, then_bb);
                cfg_add_edge(cfg, cur, else_bb);
            }
            if (csp < 64) {
                cstack[csp++] = (CtrlFrame){OP_IF, cur, exit_bb, else_bb, i, 0};
            }
            cur = then_bb;
            cur_terminated = false;
        } else if (op == OP_ELSE) {
            if (csp > 1 && cstack[csp - 1].kind == OP_IF) {
                cfg->blocks[cur].end_ins = i + 1;
                if (!cur_terminated) cfg_add_edge(cfg, cur, cstack[csp - 1].exit_bb);
                cstack[csp - 1].has_else = 1;
                cur = cstack[csp - 1].else_bb;
                cfg->blocks[cur].start_ins = i + 1;
                cur_terminated = false;
            }
        } else if (op == OP_END) {
            if (csp > 0) {
                CtrlFrame fr = cstack[--csp];
                cfg->blocks[cur].end_ins = i + 1;
                if (!cur_terminated) cfg_add_edge(cfg, cur, fr.exit_bb);
                if (fr.kind == OP_IF && !fr.has_else) {
                    cfg_add_edge(cfg, fr.else_bb, fr.exit_bb);
                }
                cur = fr.exit_bb;
                cfg->blocks[cur].start_ins = i + 1;
                cur_terminated = false;
            }
        } else if (op == OP_BR) {
            uint32_t depth = (uint32_t)ins->imm0;
            cfg->blocks[cur].end_ins = i + 1;
            if (depth < csp) {
                CtrlFrame *t = &cstack[csp - 1 - depth];
                uint32_t target = (t->kind == OP_LOOP) ? t->header_bb : t->exit_bb;
                if (t->kind == OP_LOOP) ins->flags |= 2u; /* loop backedge */
                if (!cur_terminated) cfg_add_edge(cfg, cur, target);
            }
            cur_terminated = true;
        } else if (op == OP_BR_IF) {
            uint32_t depth = (uint32_t)ins->imm0;
            uint32_t fall_bb = cfg_new_block(cfg, i + 1);
            cfg->blocks[cur].end_ins = i + 1;
            if (!cur_terminated) {
                if (depth < csp) {
                    CtrlFrame *t = &cstack[csp - 1 - depth];
                    uint32_t target = (t->kind == OP_LOOP) ? t->header_bb : t->exit_bb;
                    if (t->kind == OP_LOOP) ins->flags |= 2u;
                    cfg_add_edge(cfg, cur, target);
                }
                cfg_add_edge(cfg, cur, fall_bb);
            }
            cur = fall_bb;
            cur_terminated = false;
        } else if (op == OP_BR_TABLE) {
            cfg->blocks[cur].end_ins = i + 1;
            if (!cur_terminated && ins->br_targets) {
                for (uint32_t k = 0; k <= ins->imm1; k++) {
                    uint32_t depth = ins->br_targets[k];
                    if (depth < csp) {
                        CtrlFrame *t = &cstack[csp - 1 - depth];
                        uint32_t target = (t->kind == OP_LOOP) ? t->header_bb : t->exit_bb;
                        cfg_add_edge(cfg, cur, target);
                    }
                }
            }
            cur_terminated = true;
        } else if (op == OP_RETURN || op == OP_RETURN_CALL || op == OP_RETURN_CALL_INDIRECT) {
            cfg->blocks[cur].end_ins = i + 1;
            if (!cur_terminated) cfg_add_edge(cfg, cur, func_exit);
            cur_terminated = true;
        } else if (op == OP_UNREACHABLE) {
            cfg->blocks[cur].end_ins = i + 1;
            cfg->blocks[cur].ends_in_trap = 1;
            cur_terminated = true;
        }
    }

    compute_rpo(cfg);
    compute_dominators(cfg);
    compute_loops(cfg);

    st->cfg_blocks += cfg->num_blocks;
    st->cfg_loops += cfg->num_loops;
}

void cfg_lift_module(WasmModule *mod, RecompileStats *st) {
    for (uint32_t i = 0; i < mod->num_funcs; i++) {
        lift_func_cfg(mod, &mod->funcs[i], st);
    }
}
