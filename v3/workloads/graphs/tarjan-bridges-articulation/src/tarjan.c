#include "tarjan.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <wasm_simd128.h>

UndirectedGraph *build_undirected_graph(int32_t n, const UEdge *edges, int32_t m) {
    UndirectedGraph *g = (UndirectedGraph *)glorp_malloc(sizeof(UndirectedGraph));
    g->n = n;
    g->m = m;
    g->edges = edges;
    g->head = (int32_t *)glorp_malloc((size_t)(n + 1) * sizeof(int32_t));
    g->adj = (AdjItem *)glorp_malloc((size_t)(2 * m) * sizeof(AdjItem));

    int32_t *deg = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    for (int32_t i = 0; i < m; ++i) {
        deg[edges[i].u]++;
        deg[edges[i].v]++;
    }
    g->head[0] = 0;
    for (int32_t i = 0; i < n; ++i) g->head[i + 1] = g->head[i] + deg[i];
    int32_t *cur = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; ++i) cur[i] = g->head[i];
    for (int32_t i = 0; i < m; ++i) {
        int32_t u = edges[i].u;
        int32_t v = edges[i].v;
        g->adj[cur[u]++] = (AdjItem){v, i};
        g->adj[cur[v]++] = (AdjItem){u, i};
    }
    glorp_free(deg);
    glorp_free(cur);
    return g;
}

typedef struct {
    const UndirectedGraph *g;
    int32_t *tin;
    int32_t *low;
    int32_t *ebcc_id;
    int32_t *stk;
    uint8_t *is_art;
    uint8_t *is_bridge;
    int32_t timer;
    int32_t stk_top;
    int32_t ebcc_cnt;
} TarjanCtx;

static void dfs_tarjan(TarjanCtx *ctx, int32_t u, int32_t parent_eid) {
    ctx->tin[u] = ctx->low[u] = ++ctx->timer;
    ctx->stk[ctx->stk_top++] = u;

    int32_t children = 0;
    const UndirectedGraph *g = ctx->g;
    for (int32_t ei = g->head[u]; ei < g->head[u + 1]; ++ei) {
        int32_t v = g->adj[ei].to;
        int32_t eid = g->adj[ei].eid;
        if (eid == parent_eid) continue;
        if (ctx->tin[v] != 0) {
            if (ctx->tin[v] < ctx->low[u]) ctx->low[u] = ctx->tin[v];
        } else {
            children++;
            dfs_tarjan(ctx, v, eid);
            if (ctx->low[v] < ctx->low[u]) ctx->low[u] = ctx->low[v];
            if (ctx->low[v] > ctx->tin[u]) {
                ctx->is_bridge[eid] = 1;
            }
            if (parent_eid != -1 && ctx->low[v] >= ctx->tin[u]) {
                ctx->is_art[u] = 1;
            }
        }
    }
    if (parent_eid == -1 && children > 1) {
        ctx->is_art[u] = 1;
    }

    if (ctx->low[u] == ctx->tin[u]) {
        int32_t cid = ctx->ebcc_cnt++;
        while (ctx->stk_top > 0) {
            int32_t w = ctx->stk[--ctx->stk_top];
            ctx->ebcc_id[w] = cid;
            if (w == u) break;
        }
    }
}

__attribute__((noinline))
static uint64_t simd_digest_tail(const int32_t *tin, const int32_t *low, const int32_t *ebcc, int32_t i, int32_t n, uint64_t acc) {
    if (i + 3 >= n) {
        for (; i < n; ++i) {
            acc = glorp_fnv1a64_u64(acc, ((uint64_t)(uint32_t)tin[i] << 32) ^ (uint32_t)low[i] ^ ((uint64_t)(uint32_t)ebcc[i] << 17));
        }
        return acc;
    }
    v128_t vt = wasm_v128_load(&tin[i]);
    v128_t vl = wasm_v128_load(&low[i]);
    v128_t ve = wasm_v128_load(&ebcc[i]);
    v128_t mask = wasm_i32x4_eq(vt, vl);
    v128_t sel = wasm_i32x4_relaxed_laneselect(ve, vl, mask);
    v128_t mix = wasm_i32x4_add(wasm_i32x4_shl(sel, 3), vt);
    int32_t lanes[4];
    wasm_v128_store(lanes, mix);
    acc = XXH64(lanes, sizeof(lanes), acc);
    __attribute__((musttail)) return simd_digest_tail(tin, low, ebcc, i + 4, n, acc);
}

TarjanResult run_tarjan_bridges_art(const UndirectedGraph *g) {
    const int32_t n = g->n;
    const int32_t m = g->m;
    int32_t pad_n = (n + 3) & ~3;

    int32_t *tin = (int32_t *)glorp_calloc((size_t)pad_n, sizeof(int32_t));
    int32_t *low = (int32_t *)glorp_calloc((size_t)pad_n, sizeof(int32_t));
    int32_t *ebcc_id = (int32_t *)glorp_calloc((size_t)pad_n, sizeof(int32_t));
    int32_t *stk = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    uint8_t *is_art = (uint8_t *)glorp_calloc((size_t)n, 1);
    uint8_t *is_bridge = (uint8_t *)glorp_calloc((size_t)(m > 0 ? m : 1), 1);

    TarjanCtx ctx = {g, tin, low, ebcc_id, stk, is_art, is_bridge, 0, 0, 0};
    int32_t comps = 0;
    for (int32_t v = 0; v < n; ++v) {
        if (tin[v] == 0) {
            comps++;
            dfs_tarjan(&ctx, v, -1);
        }
    }

    int32_t bridges = 0;
    for (int32_t e = 0; e < m; ++e) {
        int32_t u = g->edges[e].u;
        int32_t v = g->edges[e].v;
        if (is_bridge[e]) {
            bridges++;
            if (ebcc_id[u] == ebcc_id[v]) __builtin_trap();
        } else {
            if (ebcc_id[u] != ebcc_id[v]) __builtin_trap();
        }
    }
    if (ctx.ebcc_cnt - bridges != comps) {
        __builtin_trap();
    }

    int32_t arts = 0;
    for (int32_t v = 0; v < n; ++v) {
        if (is_art[v]) arts++;
    }

    uint64_t h = simd_digest_tail(tin, low, ebcc_id, 0, n, 0x7461726a616e3330ULL);
    h = glorp_fnv1a64_u64(h, XXH64(is_art, (size_t)n, 0x1111ULL));
    h = glorp_fnv1a64_u64(h, XXH64(is_bridge, (size_t)(m > 0 ? m : 1), 0x2222ULL));
    h = glorp_fnv1a64_u64(h, (uint64_t)bridges);
    h = glorp_fnv1a64_u64(h, (uint64_t)arts);
    h = glorp_fnv1a64_u64(h, (uint64_t)ctx.ebcc_cnt);
    h = glorp_fnv1a64_u64(h, (uint64_t)comps);

    glorp_free(tin);
    glorp_free(low);
    glorp_free(ebcc_id);
    glorp_free(stk);
    glorp_free(is_art);
    glorp_free(is_bridge);

    return (TarjanResult){bridges, arts, ctx.ebcc_cnt, comps, h};
}
