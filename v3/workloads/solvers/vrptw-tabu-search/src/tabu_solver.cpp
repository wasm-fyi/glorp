#include "vrptw.hpp"
#include <string.h>
#include <wasm_simd128.h>

struct SeenHashEntry {
    uint64_t key;
    int32_t last_iter;
    int32_t count;
};

static constexpr size_t HASH_CAP = 512;

struct ReactiveTabuCtx {
    const VrpInstance *inst;
    VrpSolution cur;
    VrpSolution best;
    double best_obj;
    int32_t max_iters;
    int32_t iter;
    int32_t tenure;
    int32_t min_tenure;
    int32_t max_tenure;
    int32_t last_cycle_iter;
    int32_t moves_applied;
    int32_t diversifications;
    int32_t eh_rejects;
    uint64_t rng;
    int32_t tabu_until[VRPTW_MAX_NODES * VRPTW_MAX_ROUTES];
    SeenHashEntry seen[HASH_CAP];
};

static int32_t probe_and_record_hash(SeenHashEntry *tab, uint64_t key, int32_t iter) {
    size_t mask = HASH_CAP - 1;
    size_t idx = (size_t)key & mask;
    for (size_t step = 0; step < HASH_CAP; step++) {
        size_t pos = (idx + step) & mask;
        if (tab[pos].key == 0) {
            tab[pos].key = key ? key : 1ULL;
            tab[pos].last_iter = iter;
            tab[pos].count = 1;
            return 0;
        }
        if (tab[pos].key == (key ? key : 1ULL)) {
            int32_t gap = iter - tab[pos].last_iter;
            tab[pos].last_iter = iter;
            tab[pos].count++;
            return (gap <= 24) ? tab[pos].count : 0;
        }
    }
    return 0;
}

/* Ruin-and-recreate diversification kick: removes ~15% of customers and reinserts greedily */
static void diversify_ruin_recreate(ReactiveTabuCtx *ctx) {
    const VrpInstance *inst = ctx->inst;
    VrpSolution &sol = ctx->cur;
    int32_t removed[VRPTW_MAX_NODES];
    int32_t n_rem = 0;
    int32_t target_rem = (inst->n_nodes - 1) / 7;
    if (target_rem < 3) target_rem = 3;

    for (int32_t k = 0; k < target_rem; k++) {
        int32_t r = (int32_t)(glorp_splitmix64(&ctx->rng) % (uint64_t)sol.n_routes);
        if (sol.routes[r].len <= 1) continue;
        int32_t p = (int32_t)(glorp_splitmix64(&ctx->rng) % (uint64_t)sol.routes[r].len);
        removed[n_rem++] = sol.routes[r].cust[p];
        for (int32_t j = p; j + 1 < sol.routes[r].len; j++) {
            sol.routes[r].cust[j] = sol.routes[r].cust[j + 1];
        }
        sol.routes[r].len--;
        recompute_route(inst, &sol.routes[r], &ctx->eh_rejects);
    }

    int32_t seq[VRPTW_MAX_NODES];
    for (int32_t idx = 0; idx < n_rem; idx++) {
        int32_t c = removed[idx];
        int32_t best_r = -1, best_p = -1;
        double best_delta = 1e30;
        for (int32_t r = 0; r < sol.n_routes; r++) {
            Route &rt = sol.routes[r];
            if (rt.load + inst->nodes[c].demand > inst->capacity) continue;
            for (int32_t p = 0; p <= rt.len; p++) {
                for (int32_t k = 0; k < p; k++) seq[k] = rt.cust[k];
                seq[p] = c;
                for (int32_t k = p; k < rt.len; k++) seq[k + 1] = rt.cust[k];
                double nd = 0.0;
                if (!eval_route_seq(inst, seq, rt.len + 1, &nd, nullptr)) continue;
                double delta = nd - rt.distance;
                if (delta < best_delta) {
                    best_delta = delta;
                    best_r = r;
                    best_p = p;
                }
            }
        }
        if (best_r < 0) {
            best_r = sol.n_routes++;
            sol.routes[best_r].len = 0;
            best_p = 0;
        }
        Route &rt = sol.routes[best_r];
        for (int32_t k = rt.len; k > best_p; k--) rt.cust[k] = rt.cust[k - 1];
        rt.cust[best_p] = c;
        rt.len++;
        recompute_route(inst, &rt, &ctx->eh_rejects);
    }
    recompute_solution_totals(&sol);
    ctx->diversifications++;
}

static void reactive_tabu_step_tail(ReactiveTabuCtx *ctx) {
    if (ctx->iter >= ctx->max_iters) return;

    TabuMove mv = find_best_neighbor(ctx->inst, &ctx->cur, ctx->tabu_until,
                                     ctx->iter, ctx->best_obj, &ctx->eh_rejects);
    if (mv.kind == MOVE_NONE) {
        diversify_ruin_recreate(ctx);
        ctx->iter++;
        __attribute__((musttail)) return reactive_tabu_step_tail(ctx);
    }

    int32_t old_r1 = mv.r1;
    int32_t old_r2 = mv.r2;
    apply_move(ctx->inst, &ctx->cur, mv, &ctx->eh_rejects);
    ctx->moves_applied++;

    /* Update tabu tenure for reversed assignment(s) */
    if (mv.c1 > 0 && old_r1 >= 0) {
        ctx->tabu_until[mv.c1 * VRPTW_MAX_ROUTES + old_r1] = ctx->iter + ctx->tenure;
    }
    if (mv.c2 > 0 && old_r2 >= 0) {
        ctx->tabu_until[mv.c2 * VRPTW_MAX_ROUTES + old_r2] = ctx->iter + ctx->tenure;
    }

    double cur_obj = (double)ctx->cur.active_vehicles * 120.0 + ctx->cur.total_distance;
    if (cur_obj < ctx->best_obj - 1e-6) {
        ctx->best = ctx->cur;
        ctx->best_obj = cur_obj;
    }

    /* Reactive tenure update via solution hash cycle detection */
    uint64_t sh = hash_vrp_solution(&ctx->cur);
    int32_t rep = probe_and_record_hash(ctx->seen, sh, ctx->iter);
    if (rep > 0) {
        int32_t nt = (ctx->tenure * 4) / 3 + 1;
        ctx->tenure = (nt > ctx->max_tenure) ? ctx->max_tenure : nt;
        ctx->last_cycle_iter = ctx->iter;
        if (rep >= 3) {
            diversify_ruin_recreate(ctx);
        }
    } else if (ctx->iter - ctx->last_cycle_iter > 2 * ctx->tenure) {
        int32_t nt = (ctx->tenure * 5) / 6;
        ctx->tenure = (nt < ctx->min_tenure) ? ctx->min_tenure : nt;
        ctx->last_cycle_iter = ctx->iter;
    }

    ctx->iter++;
    __attribute__((musttail)) return reactive_tabu_step_tail(ctx);
}

void solve_vrptw_reactive_tabu(const VrpInstance *inst, int32_t max_iters, uint64_t seed,
                               VrpSolution *best_sol, TabuStats *stats) {
    ReactiveTabuCtx *ctx = (ReactiveTabuCtx *)glorp_calloc(1, sizeof(ReactiveTabuCtx));
    ctx->inst = inst;
    ctx->max_iters = max_iters;
    ctx->min_tenure = 5;
    ctx->max_tenure = 28;
    ctx->tenure = 9;
    ctx->rng = seed ^ 0x56781234ABCD9876ULL;

    build_solomon_i1_initial(inst, &ctx->cur);
    if (!verify_vrp_solution(inst, &ctx->cur)) __builtin_trap();

    stats->initial_vehicles = ctx->cur.active_vehicles;
    stats->initial_distance = ctx->cur.total_distance;

    ctx->best = ctx->cur;
    ctx->best_obj = (double)ctx->cur.active_vehicles * 120.0 + ctx->cur.total_distance;

    reactive_tabu_step_tail(ctx);

    if (!verify_vrp_solution(inst, &ctx->best)) __builtin_trap();
    *best_sol = ctx->best;

    /* Relaxed-SIMD check on tenure bounds */
    v128_t vt = wasm_i32x4_splat(ctx->tenure);
    v128_t vmin = wasm_i32x4_splat(ctx->min_tenure);
    v128_t mask = wasm_i32x4_lt(vt, vmin);
    v128_t clamped = wasm_i32x4_relaxed_laneselect(vmin, vt, mask);
    (void)wasm_i32x4_extract_lane(clamped, 0);

    stats->final_vehicles = ctx->best.active_vehicles;
    stats->final_distance = ctx->best.total_distance;
    stats->iterations = ctx->iter;
    stats->moves_applied = ctx->moves_applied;
    stats->diversifications = ctx->diversifications;
    stats->eh_rejections = ctx->eh_rejects;
}
