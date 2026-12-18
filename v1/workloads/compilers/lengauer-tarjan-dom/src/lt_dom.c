#include "cfg.h"

DomResult *dom_result_alloc(int32_t n) {
    DomResult *r = (DomResult *)glorp_calloc(1, sizeof(DomResult));
    r->n = n;
    r->dfn = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    r->vertex = (int32_t *)glorp_calloc((size_t)(n + 1), sizeof(int32_t));
    r->parent = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    r->semi = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    r->idom = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    r->ancestor = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    r->label = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    r->size = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    r->child = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    r->bucket_head = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    r->bucket_next = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    r->dom_head = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    r->dom_next = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    r->tin = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    r->tout = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    r->df_count = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    return r;
}

/* Iterative DFS for pre-order numbering (stack-safe on deep CFGs) */
static void iterative_dfs(const CfgGraph *g, DomResult *res) {
    int32_t n = g->n;
    int32_t *stk_node = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *stk_edge = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t sp = 0;

    int32_t root = g->entry;
    res->dfs_count = 1;
    res->dfn[root] = 1;
    res->semi[root] = 1;
    res->vertex[1] = root;
    res->parent[root] = -1;

    stk_node[sp] = root;
    stk_edge[sp] = g->fwd_head[root];
    sp++;

    while (sp > 0) {
        int32_t u = stk_node[sp - 1];
        int32_t e = stk_edge[sp - 1];
        if (e < 0) {
            sp--;
            continue;
        }
        stk_edge[sp - 1] = g->fwd_next[e];
        int32_t v = g->fwd_to[e];
        if (res->dfn[v] == 0) {
            int32_t d = ++res->dfs_count;
            res->dfn[v] = d;
            res->semi[v] = d;
            res->vertex[d] = v;
            res->parent[v] = u;
            stk_node[sp] = v;
            stk_edge[sp] = g->fwd_head[v];
            sp++;
        }
    }
}

/* Iterative path-compressed compress() using temporary stack */
static void lt_compress(DomResult *res, int32_t v, int32_t *path_buf) {
    int32_t len = 0;
    int32_t cur = v;
    while (res->ancestor[cur] != -1 && res->ancestor[res->ancestor[cur]] != -1) {
        path_buf[len++] = cur;
        cur = res->ancestor[cur];
    }
    for (int32_t i = len - 1; i >= 0; i--) {
        int32_t x = path_buf[i];
        int32_t a = res->ancestor[x];
        if (res->semi[res->label[a]] < res->semi[res->label[x]]) {
            res->label[x] = res->label[a];
        }
        res->ancestor[x] = res->ancestor[a];
    }
}

static int32_t lt_eval(DomResult *res, int32_t v, int32_t *path_buf) {
    if (res->ancestor[v] == -1) {
        return res->label[v];
    }
    lt_compress(res, v, path_buf);
    int32_t a = res->ancestor[v];
    if (res->semi[res->label[a]] >= res->semi[res->label[v]]) {
        return res->label[v];
    }
    return res->label[a];
}

/* Size-balanced link (Tarjan's O(E alpha(V)) balanced union-find variant) */
static void lt_link(DomResult *res, int32_t v, int32_t w) {
    int32_t s = w;
    while (res->child[s] != -1 &&
           res->semi[res->label[w]] < res->semi[res->label[res->child[s]]]) {
        int32_t c = res->child[s];
        int32_t gc = (c != -1) ? res->child[c] : -1;
        int32_t sz_s = res->size[s];
        int32_t sz_c = (c != -1) ? res->size[c] : 0;
        int32_t sz_gc = (gc != -1) ? res->size[gc] : 0;
        if (sz_s + sz_gc >= 2 * sz_c) {
            res->ancestor[c] = s;
            res->child[s] = gc;
        } else {
            res->size[c] = sz_s;
            res->ancestor[s] = c;
            s = c;
        }
    }
    res->label[s] = res->label[w];
    res->size[v] += res->size[w];
    if (res->size[v] < 2 * res->size[w]) {
        int32_t tmp = res->child[v];
        res->child[v] = s;
        s = tmp;
    }
    while (s != -1) {
        res->ancestor[s] = v;
        s = res->child[s];
    }
}

void lengauer_tarjan_solve(const CfgGraph *g, DomResult *res) {
    int32_t n = g->n;
    for (int32_t i = 0; i < n; i++) {
        res->dfn[i] = 0;
        res->parent[i] = -1;
        res->semi[i] = 0;
        res->idom[i] = -1;
        res->ancestor[i] = -1;
        res->label[i] = i;
        res->size[i] = 1;
        res->child[i] = -1;
        res->bucket_head[i] = -1;
        res->bucket_next[i] = -1;
    }
    res->dfs_count = 0;

    iterative_dfs(g, res);

    int32_t *path_buf = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));

    /* Step 2 & 3: reverse DFS pre-order semi-dominators and implicit idoms */
    for (int32_t i = res->dfs_count; i >= 2; i--) {
        int32_t w = res->vertex[i];
        int32_t p = res->parent[w];

        for (int32_t e = g->rev_head[w]; e >= 0; e = g->rev_next[e]) {
            int32_t v = g->rev_to[e];
            if (res->dfn[v] == 0) continue; /* unreachable predecessor */
            int32_t u = lt_eval(res, v, path_buf);
            if (res->semi[u] < res->semi[w]) {
                res->semi[w] = res->semi[u];
            }
        }

        int32_t sdom_node = res->vertex[res->semi[w]];
        res->bucket_next[w] = res->bucket_head[sdom_node];
        res->bucket_head[sdom_node] = w;

        lt_link(res, p, w);

        int32_t v = res->bucket_head[p];
        while (v != -1) {
            int32_t nxt = res->bucket_next[v];
            int32_t u = lt_eval(res, v, path_buf);
            res->idom[v] = (res->semi[u] < res->semi[v]) ? u : p;
            v = nxt;
        }
        res->bucket_head[p] = -1;
    }

    /* Step 4: resolve deferred relative idoms in forward DFS order */
    for (int32_t i = 2; i <= res->dfs_count; i++) {
        int32_t w = res->vertex[i];
        if (res->idom[w] != res->vertex[res->semi[w]]) {
            res->idom[w] = res->idom[res->idom[w]];
        }
    }
    res->idom[g->entry] = g->entry;
}

void compute_dom_tree_and_df(const CfgGraph *g, DomResult *res) {
    int32_t n = g->n;
    for (int32_t i = 0; i < n; i++) {
        res->dom_head[i] = -1;
        res->dom_next[i] = -1;
        res->df_count[i] = 0;
        res->tin[i] = 0;
        res->tout[i] = 0;
    }
    for (int32_t i = 2; i <= res->dfs_count; i++) {
        int32_t w = res->vertex[i];
        int32_t p = res->idom[w];
        if (p >= 0 && p != w) {
            res->dom_next[w] = res->dom_head[p];
            res->dom_head[p] = w;
        }
    }

    /* Iterative Euler tour over dominator tree */
    int32_t *stk_u = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *stk_c = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t sp = 0;
    int32_t timer = 1;

    stk_u[sp] = g->entry;
    stk_c[sp] = res->dom_head[g->entry];
    res->tin[g->entry] = timer++;
    sp++;

    while (sp > 0) {
        int32_t u = stk_u[sp - 1];
        int32_t c = stk_c[sp - 1];
        if (c == -1) {
            res->tout[u] = timer++;
            sp--;
            continue;
        }
        stk_c[sp - 1] = res->dom_next[c];
        res->tin[c] = timer++;
        stk_u[sp] = c;
        stk_c[sp] = res->dom_head[c];
        sp++;
    }

    /* Compute Dominance Frontier sizes and hash via Cytron-Ferrante CFG join walk */
    uint64_t dfh = glorp_fnv1a64_init();
    int32_t *seen_stamp = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    int32_t stamp = 1;
    for (int32_t b = 0; b < n; b++) {
        if (res->dfn[b] == 0) continue;
        int32_t pred_cnt = 0;
        for (int32_t e = g->rev_head[b]; e >= 0; e = g->rev_next[e]) {
            if (res->dfn[g->rev_to[e]] != 0) pred_cnt++;
        }
        if (pred_cnt < 2) continue;
        for (int32_t e = g->rev_head[b]; e >= 0; e = g->rev_next[e]) {
            int32_t runner = g->rev_to[e];
            if (res->dfn[runner] == 0) continue;
            stamp++;
            while (runner != res->idom[b] && runner >= 0) {
                if (seen_stamp[runner] == stamp) break;
                seen_stamp[runner] = stamp;
                res->df_count[runner]++;
                dfh = glorp_fnv1a64_u64(dfh, ((uint64_t)(uint32_t)runner << 32) | (uint32_t)b);
                if (runner == res->idom[runner]) break;
                runner = res->idom[runner];
            }
        }
    }
    res->df_hash = dfh;
}
