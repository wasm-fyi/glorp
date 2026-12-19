#include "kosaraju.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdlib.h>
#include <string.h>
#include <wasm_simd128.h>

DualCsrGraph build_dual_csr(uint32_t n, const DirEdge *edges, uint32_t m) {
    DualCsrGraph g;
    g.n = n;
    g.m = m;
    g.fhead = (uint32_t *)calloc((size_t)(n + 1), sizeof(uint32_t));
    g.rhead = (uint32_t *)calloc((size_t)(n + 1), sizeof(uint32_t));
    g.fto = (uint32_t *)malloc((size_t)(m > 0 ? m : 1) * sizeof(uint32_t));
    g.rto = (uint32_t *)malloc((size_t)(m > 0 ? m : 1) * sizeof(uint32_t));

    for (uint32_t i = 0; i < m; i++) {
        g.fhead[edges[i].u + 1]++;
        g.rhead[edges[i].v + 1]++;
    }
    for (uint32_t i = 1; i <= n; i++) {
        g.fhead[i] += g.fhead[i - 1];
        g.rhead[i] += g.rhead[i - 1];
    }

    uint32_t *fcur = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    uint32_t *rcur = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    memcpy(fcur, g.fhead, (size_t)n * sizeof(uint32_t));
    memcpy(rcur, g.rhead, (size_t)n * sizeof(uint32_t));

    for (uint32_t i = 0; i < m; i++) {
        uint32_t u = edges[i].u;
        uint32_t v = edges[i].v;
        g.fto[fcur[u]++] = v;
        g.rto[rcur[v]++] = u;
    }

    free(fcur);
    free(rcur);
    return g;
}

static uint32_t dfs_pass1_iter(
    const DualCsrGraph *g,
    uint32_t start,
    uint8_t *vis,
    uint32_t *stack_v,
    uint32_t *stack_e,
    uint32_t *finish_order,
    uint32_t finish_cnt
) {
    uint32_t sp = 0;
    vis[start] = 1;
    stack_v[sp] = start;
    stack_e[sp] = g->fhead[start];
    sp++;

    while (sp > 0) {
        uint32_t u = stack_v[sp - 1];
        uint32_t ei = stack_e[sp - 1];
        if (ei < g->fhead[u + 1]) {
            stack_e[sp - 1] = ei + 1;
            uint32_t v = g->fto[ei];
            if (!vis[v]) {
                vis[v] = 1;
                stack_v[sp] = v;
                stack_e[sp] = g->fhead[v];
                sp++;
            }
        } else {
            sp--;
            finish_order[finish_cnt++] = u;
        }
    }
    return finish_cnt;
}

static uint32_t tail_pass1_driver(
    const DualCsrGraph *g,
    uint32_t v,
    uint8_t *vis,
    uint32_t *stack_v,
    uint32_t *stack_e,
    uint32_t *finish_order,
    uint32_t finish_cnt
) {
    if (v >= g->n) return finish_cnt;
    if (!vis[v]) {
        finish_cnt = dfs_pass1_iter(g, v, vis, stack_v, stack_e, finish_order, finish_cnt);
    }
    __attribute__((musttail))
    return tail_pass1_driver(g, v + 1, vis, stack_v, stack_e, finish_order, finish_cnt);
}

static uint32_t dfs_pass2_iter(
    const DualCsrGraph *g,
    uint32_t start,
    uint32_t cid,
    uint32_t *comp,
    uint32_t *stack_v
) {
    uint32_t sp = 0;
    uint32_t size = 0;
    comp[start] = cid;
    stack_v[sp++] = start;

    while (sp > 0) {
        uint32_t u = stack_v[--sp];
        size++;
        for (uint32_t ei = g->rhead[u]; ei < g->rhead[u + 1]; ei++) {
            uint32_t v = g->rto[ei];
            if (comp[v] == UINT32_MAX) {
                comp[v] = cid;
                stack_v[sp++] = v;
            }
        }
    }
    return size;
}

static uint32_t simd_max_scc_size(const uint32_t *sizes, uint32_t k) {
    v128_t vmax = wasm_i32x4_splat(0);
    uint32_t i = 0;
    for (; i + 4 <= k; i += 4) {
        v128_t v = wasm_v128_load((const v128_t *)(sizes + i));
        v128_t gt = wasm_i32x4_gt(v, vmax);
        vmax = wasm_i32x4_relaxed_laneselect(v, vmax, gt);
    }
    uint32_t best = 0;
    uint32_t tmp[4];
    wasm_v128_store((v128_t *)tmp, vmax);
    for (int j = 0; j < 4; j++) {
        if (tmp[j] > best) best = tmp[j];
    }
    for (; i < k; i++) {
        if (sizes[i] > best) best = sizes[i];
    }
    return best;
}

KosarajuReport run_kosaraju_condense(const DualCsrGraph *g) {
    uint32_t n = g->n;
    uint8_t *vis = (uint8_t *)calloc((size_t)n, 1);
    uint32_t *stack_v = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    uint32_t *stack_e = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    uint32_t *finish_order = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));

    uint32_t fcnt = tail_pass1_driver(g, 0, vis, stack_v, stack_e, finish_order, 0);

    uint32_t *comp = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    for (uint32_t i = 0; i < n; i++) comp[i] = UINT32_MAX;
    uint32_t *comp_size = (uint32_t *)calloc((size_t)n, sizeof(uint32_t));

    uint32_t num_sccs = 0;
    for (uint32_t idx = fcnt; idx > 0; idx--) {
        uint32_t v = finish_order[idx - 1];
        if (comp[v] == UINT32_MAX) {
            comp_size[num_sccs] = dfs_pass2_iter(g, v, num_sccs, comp, stack_v);
            num_sccs++;
        }
    }

    // Group vertices by component ID for O(V+E) condensed DAG construction
    uint32_t *c_off = (uint32_t *)calloc((size_t)(num_sccs + 1), sizeof(uint32_t));
    for (uint32_t v = 0; v < n; v++) c_off[comp[v] + 1]++;
    for (uint32_t c = 1; c <= num_sccs; c++) c_off[c] += c_off[c - 1];

    uint32_t *c_cur = (uint32_t *)malloc((size_t)num_sccs * sizeof(uint32_t));
    memcpy(c_cur, c_off, (size_t)num_sccs * sizeof(uint32_t));
    uint32_t *c_verts = (uint32_t *)malloc((size_t)n * sizeof(uint32_t));
    for (uint32_t v = 0; v < n; v++) {
        c_verts[c_cur[comp[v]]++] = v;
    }

    uint32_t *last_seen = (uint32_t *)malloc((size_t)num_sccs * sizeof(uint32_t));
    for (uint32_t c = 0; c < num_sccs; c++) last_seen[c] = UINT32_MAX;

    uint32_t *cond_head = (uint32_t *)malloc((size_t)(num_sccs + 1) * sizeof(uint32_t));
    uint32_t *cond_to = (uint32_t *)malloc((size_t)(g->m > 0 ? g->m : 1) * sizeof(uint32_t));
    uint32_t *dp_chain = (uint32_t *)calloc((size_t)num_sccs, sizeof(uint32_t));
    uint64_t *dp_weight = (uint64_t *)calloc((size_t)num_sccs, sizeof(uint64_t));

    uint32_t cond_edges = 0;
    for (uint32_t cu = 0; cu < num_sccs; cu++) {
        cond_head[cu] = cond_edges;
        dp_weight[cu] += comp_size[cu];
        if (dp_chain[cu] == 0) dp_chain[cu] = 1;

        for (uint32_t vi = c_off[cu]; vi < c_off[cu + 1]; vi++) {
            uint32_t u = c_verts[vi];
            for (uint32_t ei = g->fhead[u]; ei < g->fhead[u + 1]; ei++) {
                uint32_t cv = comp[g->fto[ei]];
                if (cv != cu && last_seen[cv] != cu) {
                    // Kosaraju guarantees cu < cv in condensation DAG
                    if (cv < cu) __builtin_trap();
                    last_seen[cv] = cu;
                    cond_to[cond_edges++] = cv;
                    if (dp_chain[cu] + 1 > dp_chain[cv]) {
                        dp_chain[cv] = dp_chain[cu] + 1;
                    }
                    dp_weight[cv] += dp_weight[cu];
                }
            }
        }
    }
    cond_head[num_sccs] = cond_edges;

    uint32_t longest = 0;
    uint64_t reach_sum = 0;
    for (uint32_t c = 0; c < num_sccs; c++) {
        if (dp_chain[c] > longest) longest = dp_chain[c];
        reach_sum ^= dp_weight[c] * (c + 1);
    }

    uint32_t max_scc = simd_max_scc_size(comp_size, num_sccs);

    uint64_t digest = XXH64(comp, (size_t)n * sizeof(uint32_t), 0x9e3779b97f4a7c15ULL);
    digest = XXH64(cond_to, (size_t)cond_edges * sizeof(uint32_t), digest);
    digest = XXH64(dp_chain, (size_t)num_sccs * sizeof(uint32_t), digest);

    free(vis);
    free(stack_v);
    free(stack_e);
    free(finish_order);
    free(comp);
    free(comp_size);
    free(c_off);
    free(c_cur);
    free(c_verts);
    free(last_seen);
    free(cond_head);
    free(cond_to);
    free(dp_chain);
    free(dp_weight);

    return (KosarajuReport){
        .num_sccs = num_sccs,
        .cond_edges = cond_edges,
        .max_scc_size = max_scc,
        .longest_dag_chain = longest,
        .reach_checksum = reach_sum,
        .digest = digest,
    };
}
