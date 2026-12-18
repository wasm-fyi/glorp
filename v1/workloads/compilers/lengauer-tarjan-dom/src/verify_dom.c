#include "cfg.h"

/*
 * Independent Cooper-Harvey-Kennedy iterative dominator solver used to
 * verify Lengauer-Tarjan `idom` on medium synthetic CFGs.
 */
static int32_t chk_intersect(const int32_t *idom, const int32_t *rpo_num, int32_t b1, int32_t b2) {
    int32_t f1 = b1;
    int32_t f2 = b2;
    while (f1 != f2) {
        while (rpo_num[f1] > rpo_num[f2]) f1 = idom[f1];
        while (rpo_num[f2] > rpo_num[f1]) f2 = idom[f2];
    }
    return f1;
}

void verify_against_iterative_chk(const CfgGraph *g, const DomResult *lt) {
    int32_t n = g->n;
    int32_t *vis = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    int32_t *stk_u = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *stk_e = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *po = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *rpo = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *rpo_num = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *idom = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));

    for (int32_t i = 0; i < n; i++) {
        rpo_num[i] = -1;
        idom[i] = -1;
    }

    int32_t sp = 0, po_len = 0;
    vis[g->entry] = 1;
    stk_u[sp] = g->entry;
    stk_e[sp] = g->fwd_head[g->entry];
    sp++;

    while (sp > 0) {
        int32_t u = stk_u[sp - 1];
        int32_t e = stk_e[sp - 1];
        if (e < 0) {
            po[po_len++] = u;
            sp--;
            continue;
        }
        stk_e[sp - 1] = g->fwd_next[e];
        int32_t v = g->fwd_to[e];
        if (!vis[v]) {
            vis[v] = 1;
            stk_u[sp] = v;
            stk_e[sp] = g->fwd_head[v];
            sp++;
        }
    }

    if (po_len != lt->dfs_count) __builtin_trap();

    for (int32_t i = 0; i < po_len; i++) {
        int32_t u = po[po_len - 1 - i];
        rpo[i] = u;
        rpo_num[u] = i;
    }

    idom[g->entry] = g->entry;
    bool changed = true;
    while (changed) {
        changed = false;
        for (int32_t idx = 1; idx < po_len; idx++) {
            int32_t b = rpo[idx];
            int32_t new_idom = -1;
            for (int32_t e = g->rev_head[b]; e >= 0; e = g->rev_next[e]) {
                int32_t p = g->rev_to[e];
                if (rpo_num[p] >= 0 && idom[p] != -1) {
                    if (new_idom == -1) new_idom = p;
                    else new_idom = chk_intersect(idom, rpo_num, p, new_idom);
                }
            }
            if (new_idom != -1 && idom[b] != new_idom) {
                idom[b] = new_idom;
                changed = true;
            }
        }
    }

    for (int32_t i = 0; i < n; i++) {
        if (idom[i] != lt->idom[i]) __builtin_trap();
    }
}
