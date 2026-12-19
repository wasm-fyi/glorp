#include "tutte.h"
#include "glorp_shim.h"

#define CACHE_CAP 2048u  /* power of two */
#define CACHE_MASK (CACHE_CAP - 1u)
#define POOL_CAP_I64 131072u /* 1 MiB coefficient pool */

typedef struct {
    bool occupied;
    CanonKey key;
    uint8_t max_x;
    uint8_t max_y;
    uint32_t pool_offset;
} CacheSlot;

typedef struct {
    CacheSlot *table;
    int64_t *pool;
    uint32_t pool_used;
    TutteStats stats;
} TutteCtx;

void mg_init(MultiGraph *g, uint8_t n) {
    if (n > MAX_TUTTE_N) n = MAX_TUTTE_N;
    g->n = n;
    g->loops = 0;
    g->total_edges = 0;
    for (uint8_t i = 0; i < MAX_TUTTE_N; i++) {
        for (uint8_t j = 0; j < MAX_TUTTE_N; j++) {
            g->adj[i][j] = 0;
        }
    }
}

void mg_add_edge(MultiGraph *g, uint8_t u, uint8_t v) {
    if (u >= g->n || v >= g->n) return;
    if (u == v) {
        g->adj[u][u]++;
        g->loops++;
    } else {
        g->adj[u][v]++;
        g->adj[v][u]++;
    }
    g->total_edges++;
}

static bool key_equal(const CanonKey *a, const CanonKey *b) {
    if (a->hash != b->hash || a->n != b->n || a->len != b->len) return false;
    for (uint32_t i = 0; i < a->len; i++) {
        if (a->packed[i] != b->packed[i]) return false;
    }
    return true;
}

static bool cache_lookup(TutteCtx *ctx, const CanonKey *key, TuttePoly *out) {
    uint32_t idx = (uint32_t)(key->hash & CACHE_MASK);
    for (uint32_t probe = 0; probe < 16; probe++) {
        CacheSlot *s = &ctx->table[(idx + probe) & CACHE_MASK];
        if (!s->occupied) break;
        if (key_equal(&s->key, key)) {
            ctx->stats.cache_hits++;
            poly_zero(out);
            out->max_x = s->max_x;
            out->max_y = s->max_y;
            uint32_t off = s->pool_offset;
            for (uint32_t ix = 0; ix <= s->max_x; ix++) {
                for (uint32_t jy = 0; jy <= s->max_y; jy++) {
                    out->c[ix][jy] = ctx->pool[off++];
                }
            }
            return true;
        }
    }
    ctx->stats.cache_misses++;
    return false;
}

static void cache_insert(TutteCtx *ctx, const CanonKey *key, const TuttePoly *poly) {
    uint32_t need = ((uint32_t)poly->max_x + 1u) * ((uint32_t)poly->max_y + 1u);
    if (ctx->pool_used + need > POOL_CAP_I64) return;
    uint32_t off = ctx->pool_used;
    for (uint32_t ix = 0; ix <= poly->max_x; ix++) {
        for (uint32_t jy = 0; jy <= poly->max_y; jy++) {
            ctx->pool[ctx->pool_used++] = poly->c[ix][jy];
        }
    }

    uint32_t idx = (uint32_t)(key->hash & CACHE_MASK);
    for (uint32_t probe = 0; probe < 16; probe++) {
        CacheSlot *s = &ctx->table[(idx + probe) & CACHE_MASK];
        if (!s->occupied) {
            s->occupied = true;
            s->key = *key;
            s->max_x = poly->max_x;
            s->max_y = poly->max_y;
            s->pool_offset = off;
            return;
        }
    }
    CacheSlot *s = &ctx->table[idx];
    s->occupied = true;
    s->key = *key;
    s->max_x = poly->max_x;
    s->max_y = poly->max_y;
    s->pool_offset = off;
}

/* Contract edge between u and v (merging v into u, removing edges between u and v) */
static void mg_contract_pair(const MultiGraph *src, uint8_t u, uint8_t v, MultiGraph *dst) {
    if (u > v) { uint8_t t = u; u = v; v = t; }
    uint8_t n = src->n;
    mg_init(dst, n - 1);

    uint8_t map[MAX_TUTTE_N];
    uint8_t next_id = 0;
    for (uint8_t i = 0; i < n; i++) {
        if (i == v) {
            map[i] = map[u];
        } else {
            map[i] = next_id++;
        }
    }

    for (uint8_t i = 0; i < n; i++) {
        uint8_t mi = map[i];
        /* self-loops */
        if (src->adj[i][i] > 0) {
            dst->adj[mi][mi] += src->adj[i][i];
            dst->loops += src->adj[i][i];
            dst->total_edges += src->adj[i][i];
        }
        for (uint8_t j = i + 1; j < n; j++) {
            uint8_t cnt = src->adj[i][j];
            if (cnt == 0) continue;
            if ((i == u && j == v) || (i == v && j == u)) continue; /* contracted edge(s) */
            uint8_t mj = map[j];
            if (mi == mj) {
                dst->adj[mi][mi] += cnt;
                dst->loops += cnt;
            } else {
                dst->adj[mi][mj] += cnt;
                dst->adj[mj][mi] += cnt;
            }
            dst->total_edges += cnt;
        }
    }
}

/* Tarjan lowlink bridge finder on multigraph (ignores multiplicity > 1 for bridges) */
typedef struct {
    const MultiGraph *g;
    uint8_t timer;
    uint8_t disc[MAX_TUTTE_N];
    uint8_t low[MAX_TUTTE_N];
    bool visited[MAX_TUTTE_N];
    bool has_bridge;
    uint8_t br_u;
    uint8_t br_v;
} BridgeState;

static void bridge_dfs(BridgeState *bs, uint8_t u, int8_t parent) {
    bs->visited[u] = true;
    bs->disc[u] = bs->low[u] = ++bs->timer;
    uint8_t n = bs->g->n;
    for (uint8_t v = 0; v < n; v++) {
        if (u == v || bs->g->adj[u][v] == 0) continue;
        if ((int8_t)v == parent) continue;
        if (bs->visited[v]) {
            if (bs->disc[v] < bs->low[u]) bs->low[u] = bs->disc[v];
        } else {
            bridge_dfs(bs, v, (int8_t)u);
            if (bs->low[v] < bs->low[u]) bs->low[u] = bs->low[v];
            if (bs->low[v] > bs->disc[u] && bs->g->adj[u][v] == 1) {
                bs->has_bridge = true;
                bs->br_u = u;
                bs->br_v = v;
            }
        }
    }
}

static bool find_any_bridge(const MultiGraph *g, uint8_t *out_u, uint8_t *out_v) {
    BridgeState bs;
    bs.g = g;
    bs.timer = 0;
    bs.has_bridge = false;
    for (uint8_t i = 0; i < g->n; i++) bs.visited[i] = false;
    for (uint8_t i = 0; i < g->n; i++) {
        if (!bs.visited[i]) {
            bridge_dfs(&bs, i, -1);
            if (bs.has_bridge) {
                *out_u = bs.br_u;
                *out_v = bs.br_v;
                return true;
            }
        }
    }
    return false;
}

static void solve_recursive(TutteCtx *ctx, const MultiGraph *g_in, TuttePoly *out) {
    ctx->stats.recursive_calls++;

    MultiGraph *g = (MultiGraph *)glorp_malloc(sizeof(MultiGraph));
    *g = *g_in;

    /* 1. Peel all self-loops */
    uint32_t loop_exp = 0;
    for (uint8_t i = 0; i < g->n; i++) {
        if (g->adj[i][i] > 0) {
            loop_exp += g->adj[i][i];
            g->total_edges -= g->adj[i][i];
            g->adj[i][i] = 0;
        }
    }
    g->loops = 0;
    ctx->stats.loops_peeled += loop_exp;

    /* 2. Peel all bridges by contracting them and accumulating x_exp */
    uint32_t bridge_exp = 0;
    uint8_t bu = 0, bv = 0;
    while (g->n > 1 && find_any_bridge(g, &bu, &bv)) {
        MultiGraph *next_g = (MultiGraph *)glorp_malloc(sizeof(MultiGraph));
        mg_contract_pair(g, bu, bv, next_g);
        *g = *next_g;
        glorp_free(next_g);
        bridge_exp++;
        /* Contraction cannot create self-loops for a bridge, but keep clean */
    }
    ctx->stats.bridges_peeled += bridge_exp;

    /* Base case: no edges left */
    if (g->total_edges == 0) {
        TuttePoly *unit = (TuttePoly *)glorp_malloc(sizeof(TuttePoly));
        poly_one(unit);
        poly_shift_xy(out, unit, bridge_exp, loop_exp);
        glorp_free(unit);
        glorp_free(g);
        return;
    }

    /* 3. Split connected components if disconnected (ignoring isolated vertices) */
    uint8_t comp_id[MAX_TUTTE_N];
    for (uint8_t i = 0; i < g->n; i++) comp_id[i] = 0xFF;
    uint8_t num_comps = 0;
    uint8_t comp_verts[MAX_TUTTE_N][MAX_TUTTE_N];
    uint8_t comp_sizes[MAX_TUTTE_N];

    for (uint8_t s = 0; s < g->n; s++) {
        if (comp_id[s] != 0xFF) continue;
        uint8_t q[MAX_TUTTE_N];
        uint8_t qh = 0, qt = 0;
        q[qt++] = s;
        comp_id[s] = num_comps;
        uint8_t sz = 0;
        while (qh < qt) {
            uint8_t u = q[qh++];
            comp_verts[num_comps][sz++] = u;
            for (uint8_t v = 0; v < g->n; v++) {
                if (u != v && g->adj[u][v] > 0 && comp_id[v] == 0xFF) {
                    comp_id[v] = num_comps;
                    q[qt++] = v;
                }
            }
        }
        if (sz > 1) {
            comp_sizes[num_comps] = sz;
            num_comps++;
        } else {
            comp_id[s] = 0xFE; /* isolated vertex */
        }
    }

    if (num_comps > 1 || (num_comps == 1 && comp_sizes[0] < g->n)) {
        if (num_comps > 1) ctx->stats.components_split++;
        TuttePoly *prod = (TuttePoly *)glorp_malloc(sizeof(TuttePoly));
        TuttePoly *sub_poly = (TuttePoly *)glorp_malloc(sizeof(TuttePoly));
        TuttePoly *tmp = (TuttePoly *)glorp_malloc(sizeof(TuttePoly));
        poly_one(prod);

        for (uint8_t c = 0; c < num_comps; c++) {
            MultiGraph *cg = (MultiGraph *)glorp_malloc(sizeof(MultiGraph));
            uint8_t csz = comp_sizes[c];
            mg_init(cg, csz);
            for (uint8_t i = 0; i < csz; i++) {
                uint8_t oi = comp_verts[c][i];
                for (uint8_t j = i + 1; j < csz; j++) {
                    uint8_t oj = comp_verts[c][j];
                    uint8_t cnt = g->adj[oi][oj];
                    for (uint8_t k = 0; k < cnt; k++) mg_add_edge(cg, i, j);
                }
            }
            solve_recursive(ctx, cg, sub_poly);
            glorp_free(cg);
            poly_mul(tmp, prod, sub_poly);
            poly_copy(prod, tmp);
        }

        poly_shift_xy(out, prod, bridge_exp, loop_exp);
        glorp_free(tmp);
        glorp_free(sub_poly);
        glorp_free(prod);
        glorp_free(g);
        return;
    }

    /* 4. Canonicalize connected reduced graph and check isomorphism memo table */
    CanonKey key;
    mg_canonicalize(g, &key);
    TuttePoly *cached_poly = (TuttePoly *)glorp_malloc(sizeof(TuttePoly));
    if (cache_lookup(ctx, &key, cached_poly)) {
        poly_shift_xy(out, cached_poly, bridge_exp, loop_exp);
        glorp_free(cached_poly);
        glorp_free(g);
        return;
    }
    glorp_free(cached_poly);

    /* 5. Pick branching edge/bundle:
          Prefer highest-multiplicity parallel bundle first, otherwise edge with highest endpoint degree sum */
    uint8_t best_u = 0, best_v = 0;
    uint8_t best_mult = 0;
    uint32_t best_score = 0;
    uint8_t deg[MAX_TUTTE_N];
    for (uint8_t i = 0; i < g->n; i++) {
        uint8_t d = 0;
        for (uint8_t j = 0; j < g->n; j++) d += g->adj[i][j];
        deg[i] = d;
    }
    for (uint8_t i = 0; i < g->n; i++) {
        for (uint8_t j = i + 1; j < g->n; j++) {
            uint8_t m = g->adj[i][j];
            if (m == 0) continue;
            uint32_t sc = ((uint32_t)m << 16) + (uint32_t)deg[i] + (uint32_t)deg[j];
            if (sc > best_score) {
                best_score = sc;
                best_u = i;
                best_v = j;
                best_mult = m;
            }
        }
    }

    TuttePoly *local_res = (TuttePoly *)glorp_malloc(sizeof(TuttePoly));
    poly_zero(local_res);

    if (best_mult >= 2) {
        /* Parallel-edge bundle identity:
           T(G) = (y + y^2 + ... + y^(k-1)) * T(G / B) + T(G \ (k-1 edges)) */
        ctx->stats.parallel_bundles++;
        MultiGraph *g_con = (MultiGraph *)glorp_malloc(sizeof(MultiGraph));
        mg_contract_pair(g, best_u, best_v, g_con);
        TuttePoly *p_con = (TuttePoly *)glorp_malloc(sizeof(TuttePoly));
        solve_recursive(ctx, g_con, p_con);
        glorp_free(g_con);
        poly_add_y_sum_mul(local_res, p_con, best_mult);
        glorp_free(p_con);

        MultiGraph *g_del = (MultiGraph *)glorp_malloc(sizeof(MultiGraph));
        *g_del = *g;
        g_del->adj[best_u][best_v] = 1;
        g_del->adj[best_v][best_u] = 1;
        g_del->total_edges -= (uint16_t)(best_mult - 1u);
        TuttePoly *p_del = (TuttePoly *)glorp_malloc(sizeof(TuttePoly));
        solve_recursive(ctx, g_del, p_del);
        glorp_free(g_del);
        poly_add_inplace(local_res, p_del);
        glorp_free(p_del);
    } else {
        /* Standard deletion-contraction: T(G) = T(G / e) + T(G \ e) */
        MultiGraph *g_con = (MultiGraph *)glorp_malloc(sizeof(MultiGraph));
        mg_contract_pair(g, best_u, best_v, g_con);
        TuttePoly *p_con = (TuttePoly *)glorp_malloc(sizeof(TuttePoly));
        solve_recursive(ctx, g_con, p_con);
        glorp_free(g_con);

        MultiGraph *g_del = (MultiGraph *)glorp_malloc(sizeof(MultiGraph));
        *g_del = *g;
        g_del->adj[best_u][best_v]--;
        g_del->adj[best_v][best_u]--;
        g_del->total_edges--;
        TuttePoly *p_del = (TuttePoly *)glorp_malloc(sizeof(TuttePoly));
        solve_recursive(ctx, g_del, p_del);
        glorp_free(g_del);

        poly_add(local_res, p_con, p_del);
        glorp_free(p_con);
        glorp_free(p_del);
    }

    cache_insert(ctx, &key, local_res);
    poly_shift_xy(out, local_res, bridge_exp, loop_exp);
    glorp_free(local_res);
    glorp_free(g);
}

void tutte_solve(const MultiGraph *g, TuttePoly *out_poly, TutteStats *out_stats) {
    TutteCtx ctx;
    ctx.table = (CacheSlot *)glorp_calloc(CACHE_CAP, sizeof(CacheSlot));
    ctx.pool = (int64_t *)glorp_malloc(POOL_CAP_I64 * sizeof(int64_t));
    ctx.pool_used = 0;
    ctx.stats.cache_hits = 0;
    ctx.stats.cache_misses = 0;
    ctx.stats.recursive_calls = 0;
    ctx.stats.bridges_peeled = 0;
    ctx.stats.loops_peeled = 0;
    ctx.stats.components_split = 0;
    ctx.stats.parallel_bundles = 0;

    solve_recursive(&ctx, g, out_poly);

    *out_stats = ctx.stats;
    glorp_free(ctx.pool);
    glorp_free(ctx.table);
}
