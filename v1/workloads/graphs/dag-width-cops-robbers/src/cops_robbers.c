#include "cops_robbers.h"
#include "glorp_shim.h"
#include "xxhash.h"

#define MEMO_CAP 16384u
#define MEMO_MASK (MEMO_CAP - 1u)

enum {
    ST_EMPTY = 0,
    ST_ACTIVE = 1,
    ST_WIN = 2,
    ST_LOSS = 3
};

typedef struct {
    uint64_t cop_mask;
    uint64_t rob_mask;
    uint64_t best_next_cops;
    uint8_t status;
} MemoEntry;

typedef struct {
    const CfgDigraph *g;
    int k;
    int states_explored;
    int memo_hits;
    MemoEntry *table;
} GameCtx;

static uint64_t hash_state(uint64_t cop_mask, uint64_t rob_mask) {
    uint64_t pair[2] = { cop_mask, rob_mask };
    return XXH64(pair, sizeof(pair), 0x9e3779b97f4a7c15ULL);
}

static MemoEntry *memo_lookup(GameCtx *ctx, uint64_t cop_mask, uint64_t rob_mask) {
    uint32_t idx = (uint32_t)hash_state(cop_mask, rob_mask) & MEMO_MASK;
    for (uint32_t step = 0; step < MEMO_CAP; step++) {
        MemoEntry *e = &ctx->table[(idx + step) & MEMO_MASK];
        if (e->status == ST_EMPTY) {
            return NULL;
        }
        if (e->cop_mask == cop_mask && e->rob_mask == rob_mask) {
            return e;
        }
    }
    return NULL;
}

static MemoEntry *memo_insert(GameCtx *ctx, uint64_t cop_mask, uint64_t rob_mask, uint8_t status, uint64_t best_next) {
    uint32_t idx = (uint32_t)hash_state(cop_mask, rob_mask) & MEMO_MASK;
    for (uint32_t step = 0; step < MEMO_CAP; step++) {
        MemoEntry *e = &ctx->table[(idx + step) & MEMO_MASK];
        if (e->status == ST_EMPTY || (e->cop_mask == cop_mask && e->rob_mask == rob_mask)) {
            e->cop_mask = cop_mask;
            e->rob_mask = rob_mask;
            e->best_next_cops = best_next;
            e->status = status;
            return e;
        }
    }
    return NULL;
}

static inline int popcnt64(uint64_t x) {
    return __builtin_popcountll(x);
}

/* Compute the canonical robber-reachable component(s) and verify monotone transition. */
static uint8_t search_state(GameCtx *ctx, uint64_t cops, uint64_t rob, int depth) {
    if (rob == 0ULL) {
        return ST_WIN;
    }

    /* Drop cops that cannot be reached from `rob` and do not border `rob`:
     * lifting any cop u where no path exists in G \ (cops \ {u}) from `rob` outside `rob`
     * preserves monotonicity strictly. */
    uint64_t clean_cops = cops;
    uint64_t c_iter = cops;
    while (c_iter != 0ULL) {
        int u = __builtin_ctzll(c_iter);
        c_iter &= c_iter - 1ULL;
        uint64_t ubit = 1ULL << u;
        uint64_t keep = clean_cops & ~ubit;
        uint64_t allowed = ctx->g->all_mask & ~keep;
        uint64_t leak = cfg_reach_in(ctx->g, rob, allowed);
        if ((leak & ~rob) == 0ULL) {
            /* Safe monotone lift: robber cannot leave `rob` even without cop u */
            clean_cops = keep;
        }
    }
    cops = clean_cops;

    MemoEntry *cached = memo_lookup(ctx, cops, rob);
    if (cached != NULL) {
        if (cached->status == ST_ACTIVE) {
            return ST_LOSS;
        }
        ctx->memo_hits++;
        return cached->status;
    }

    if (depth > ctx->g->n * 2 + 4 || ctx->states_explored >= 12000) {
        return ST_LOSS;
    }

    MemoEntry *slot = memo_insert(ctx, cops, rob, ST_ACTIVE, 0ULL);
    ctx->states_explored++;

    int num_cops = popcnt64(cops);

    /* Rank candidate vertices in `rob` by (out_degree + in_degree inside rob) descending
     * so bottlenecks/SCC headers are explored first. */
    int cands[CFG_MAX_V];
    int scores[CFG_MAX_V];
    int nc = 0;
    uint64_t r_iter = rob;
    while (r_iter != 0ULL) {
        int v = __builtin_ctzll(r_iter);
        r_iter &= r_iter - 1ULL;
        int deg = popcnt64(ctx->g->out_adj[v] & rob) + popcnt64(ctx->g->in_adj[v] & rob);
        /* Give slight bonus to vertices receiving edges from outside or with self-loops/cycles */
        if ((ctx->g->out_adj[v] & ctx->g->in_adj[v] & rob) != 0ULL) {
            deg += 2;
        }
        cands[nc] = v;
        scores[nc] = deg;
        nc++;
    }
    for (int i = 1; i < nc; i++) {
        int cv = cands[i];
        int cs = scores[i];
        int j = i - 1;
        while (j >= 0 && scores[j] < cs) {
            cands[j + 1] = cands[j];
            scores[j + 1] = scores[j];
            j--;
        }
        cands[j + 1] = cv;
        scores[j + 1] = cs;
    }

    int limit = (nc > 10) ? 10 : nc;
    uint64_t comps[CFG_MAX_V];

    /* Option A: If fewer than k cops are active, place one new cop at v in `rob`. */
    if (num_cops < ctx->k) {
        for (int i = 0; i < limit; i++) {
            int v = cands[i];
            uint64_t next_cops = cops | (1ULL << v);
            uint64_t next_allowed = rob & ~(1ULL << v);
            int ncomp = cfg_weak_components(ctx->g, next_allowed, comps, CFG_MAX_V);
            uint8_t all_win = 1;
            for (int c = 0; c < ncomp; c++) {
                if (search_state(ctx, next_cops, comps[c], depth + 1) != ST_WIN) {
                    all_win = 0;
                    break;
                }
            }
            if (all_win) {
                if (slot != NULL) {
                    slot->status = ST_WIN;
                    slot->best_next_cops = next_cops;
                }
                return ST_WIN;
            }
        }
    }

    /* Option B: Monotone helicopter jump — lift 1 cop u in `cops` and land 1 cop v in `rob`
     * provided the robber cannot escape `rob` in G \ (cops \ {u}). */
    if (num_cops >= 1 && num_cops <= ctx->k) {
        uint64_t u_iter = cops;
        while (u_iter != 0ULL) {
            int u = __builtin_ctzll(u_iter);
            u_iter &= u_iter - 1ULL;
            uint64_t shared_cops = cops & ~(1ULL << u);
            uint64_t in_flight_allowed = ctx->g->all_mask & ~shared_cops;
            uint64_t flight_reach = cfg_reach_in(ctx->g, rob, in_flight_allowed);
            for (int i = 0; i < limit; i++) {
                int v = cands[i];
                uint64_t next_cops = shared_cops | (1ULL << v);
                uint64_t escaped = flight_reach & ~next_cops;
                if ((escaped & ~rob) != 0ULL) {
                    continue; /* Non-monotone recontamination */
                }
                uint64_t next_allowed = cfg_reach_in(ctx->g, escaped, ctx->g->all_mask & ~next_cops);
                int ncomp = cfg_weak_components(ctx->g, next_allowed, comps, CFG_MAX_V);
                uint8_t all_win = 1;
                for (int c = 0; c < ncomp; c++) {
                    if (search_state(ctx, next_cops, comps[c], depth + 1) != ST_WIN) {
                        all_win = 0;
                        break;
                    }
                }
                if (all_win) {
                    if (slot != NULL) {
                        slot->status = ST_WIN;
                        slot->best_next_cops = next_cops;
                    }
                    return ST_WIN;
                }
            }
        }
    }

    if (slot != NULL) {
        slot->status = ST_LOSS;
    }
    return ST_LOSS;
}

static void trace_strategy(GameCtx *ctx, uint64_t cops, uint64_t rob, int *nodes, uint64_t *h, int depth) {
    if (rob == 0ULL || depth > ctx->g->n * 2 + 4 || *nodes > 4096) {
        return;
    }
    uint64_t clean_cops = cops;
    uint64_t c_iter = cops;
    while (c_iter != 0ULL) {
        int u = __builtin_ctzll(c_iter);
        c_iter &= c_iter - 1ULL;
        uint64_t keep = clean_cops & ~(1ULL << u);
        uint64_t leak = cfg_reach_in(ctx->g, rob, ctx->g->all_mask & ~keep);
        if ((leak & ~rob) == 0ULL) {
            clean_cops = keep;
        }
    }
    MemoEntry *e = memo_lookup(ctx, clean_cops, rob);
    if (e == NULL || e->status != ST_WIN) {
        return;
    }
    (*nodes)++;
    uint64_t rec[3] = { clean_cops, rob, e->best_next_cops };
    *h = XXH64(rec, sizeof(rec), *h);

    uint64_t next_cops = e->best_next_cops;
    uint64_t shared = clean_cops & next_cops;
    uint64_t flight_reach = cfg_reach_in(ctx->g, rob, ctx->g->all_mask & ~shared);
    uint64_t next_allowed = cfg_reach_in(ctx->g, flight_reach & ~next_cops, ctx->g->all_mask & ~next_cops);

    uint64_t comps[CFG_MAX_V];
    int ncomp = cfg_weak_components(ctx->g, next_allowed, comps, CFG_MAX_V);
    for (int c = 0; c < ncomp; c++) {
        trace_strategy(ctx, next_cops, comps[c], nodes, h, depth + 1);
    }
}

DagWidthResult solve_dag_width(const CfgDigraph *g, int max_k) {
    MemoEntry *table = (MemoEntry *)glorp_malloc(sizeof(MemoEntry) * MEMO_CAP);
    DagWidthResult res = { max_k + 1, 0, 0, 0, 0ULL };
    if (table == NULL) {
        return res;
    }

    uint64_t init_comps[CFG_MAX_V];
    int init_n = cfg_weak_components(g, g->all_mask, init_comps, CFG_MAX_V);

    for (int k = 1; k <= max_k; k++) {
        for (uint32_t i = 0; i < MEMO_CAP; i++) {
            table[i].status = ST_EMPTY;
        }
        GameCtx ctx;
        ctx.g = g;
        ctx.k = k;
        ctx.states_explored = 0;
        ctx.memo_hits = 0;
        ctx.table = table;

        uint8_t ok = 1;
        for (int c = 0; c < init_n; c++) {
            if (search_state(&ctx, 0ULL, init_comps[c], 0) != ST_WIN) {
                ok = 0;
                break;
            }
        }
        res.states_explored += ctx.states_explored;
        res.memo_hits += ctx.memo_hits;
        if (ok) {
            res.dag_width = k;
            int snodes = 0;
            uint64_t sh = 0x517cc1b727220a95ULL;
            for (int c = 0; c < init_n; c++) {
                trace_strategy(&ctx, 0ULL, init_comps[c], &snodes, &sh, 0);
            }
            res.strategy_nodes = snodes;
            res.strategy_hash = sh;
            break;
        }
    }
    glorp_free(table);
    return res;
}
