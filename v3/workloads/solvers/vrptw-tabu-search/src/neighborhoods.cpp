#include "vrptw.hpp"
#include "xxhash.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

bool eval_route_seq(const VrpInstance *inst, const int32_t *seq, int32_t len,
                    double *dist_out, int32_t *load_out) {
    if (len == 0) {
        if (dist_out) *dist_out = 0.0;
        if (load_out) *load_out = 0;
        return true;
    }
    int32_t load = 0;
    double dist = 0.0;
    double t = 0.0;
    int32_t prev = 0;

    for (int32_t k = 0; k < len; k++) {
        int32_t c = seq[k];
        load += inst->nodes[c].demand;
        if (load > inst->capacity) return false;
        double d = inst->dist[prev * VRPTW_MAX_NODES + c];
        dist += d;
        double arr = t + d;
        if (arr > inst->nodes[c].due + 1e-7) return false;
        double start = (arr > inst->nodes[c].ready) ? arr : inst->nodes[c].ready;
        t = start + inst->nodes[c].service;
        prev = c;
    }

    double d_home = inst->dist[prev * VRPTW_MAX_NODES + 0];
    dist += d_home;
    if (t + d_home > inst->nodes[0].due + 1e-7) return false;

    if (dist_out) *dist_out = dist;
    if (load_out) *load_out = load;
    return true;
}

bool recompute_route(const VrpInstance *inst, Route *r, int32_t *eh_rejects) {
    if (r->len == 0) {
        r->load = 0;
        r->distance = 0.0;
        r->depot_return = 0.0;
        return true;
    }
    int32_t load = 0;
    double dist = 0.0;
    double t = 0.0;
    int32_t prev = 0;

    for (int32_t k = 0; k < r->len; k++) {
        int32_t c = r->cust[k];
        load += inst->nodes[c].demand;
        double d = inst->dist[prev * VRPTW_MAX_NODES + c];
        dist += d;
        double arr = t + d;
        double slack = vrp_eh_check_stop(load, inst->capacity, arr, inst->nodes[c].due, c);
        if (slack < 0.0) {
            if (eh_rejects) (*eh_rejects)++;
            return false;
        }
        double start = (arr > inst->nodes[c].ready) ? arr : inst->nodes[c].ready;
        r->start_time[k] = start;
        t = start + inst->nodes[c].service;
        prev = c;
    }
    double d_home = inst->dist[prev * VRPTW_MAX_NODES + 0];
    dist += d_home;
    double ret_time = t + d_home;
    if (vrp_eh_check_stop(load, inst->capacity, ret_time, inst->nodes[0].due, 0) < 0.0) {
        if (eh_rejects) (*eh_rejects)++;
        return false;
    }

    r->load = load;
    r->distance = dist;
    r->depot_return = ret_time;

    /* Backward push-forward slack computation:
     * push_slack[k] = max allowed delay at customer k without violating k..depot */
    double min_slack = inst->nodes[0].due - ret_time;
    for (int32_t k = r->len - 1; k >= 0; k--) {
        int32_t c = r->cust[k];
        double local_slack = inst->nodes[c].due - r->start_time[k];
        if (local_slack < min_slack) min_slack = local_slack;
        r->push_slack[k] = min_slack;
        if (k > 0) {
            double wait_k = r->start_time[k] - (r->start_time[k - 1] + inst->nodes[r->cust[k - 1]].service +
                                                inst->dist[r->cust[k - 1] * VRPTW_MAX_NODES + c]);
            if (wait_k > 0.0) min_slack += wait_k;
        }
    }
    return true;
}

void recompute_solution_totals(VrpSolution *sol) {
    double total_d = 0.0;
    int32_t active = 0;
    for (int32_t r = 0; r < sol->n_routes; r++) {
        if (sol->routes[r].len > 0) {
            active++;
            total_d += sol->routes[r].distance;
        }
    }
    sol->total_distance = total_d;
    sol->active_vehicles = active;
}

bool verify_vrp_solution(const VrpInstance *inst, const VrpSolution *sol) {
    uint8_t seen[VRPTW_MAX_NODES];
    memset(seen, 0, sizeof(seen));
    for (int32_t ri = 0; ri < sol->n_routes; ri++) {
        const Route &r = sol->routes[ri];
        if (r.len == 0) continue;
        double d_chk = 0.0;
        int32_t l_chk = 0;
        if (!eval_route_seq(inst, r.cust, r.len, &d_chk, &l_chk)) return false;
        for (int32_t k = 0; k < r.len; k++) {
            int32_t c = r.cust[k];
            if (c <= 0 || c >= inst->n_nodes || seen[c]) return false;
            seen[c] = 1;
        }
    }
    for (int32_t c = 1; c < inst->n_nodes; c++) {
        if (!seen[c]) return false;
    }
    return true;
}

uint64_t hash_vrp_solution(const VrpSolution *sol) {
    uint64_t h = 0x9E3779B97F4A7C15ULL;
    for (int32_t ri = 0; ri < sol->n_routes; ri++) {
        const Route &r = sol->routes[ri];
        if (r.len == 0) continue;
        h = XXH64(r.cust, (size_t)r.len * sizeof(int32_t), h ^ (uint64_t)(r.len * 131));
    }
    return h;
}

/* Relaxed-SIMD helper for objective improvement comparison */
static inline double route_cost(const VrpSolution *sol) {
    return (double)sol->active_vehicles * 120.0 + sol->total_distance;
}

static inline int32_t is_tabu(const int32_t *tabu_until, int32_t cust, int32_t route_id, int32_t iter) {
    return tabu_until[cust * VRPTW_MAX_ROUTES + route_id] > iter;
}

TabuMove find_best_neighbor(
    const VrpInstance *inst,
    const VrpSolution *sol,
    const int32_t *tabu_until,
    int32_t cur_iter,
    double best_obj,
    int32_t *eh_rejects
) {
    (void)eh_rejects;
    TabuMove best = { MOVE_NONE, -1, -1, -1, -1, -1, -1, 1e30 };
    double cur_obj = route_cost(sol);
    int32_t seq1[VRPTW_MAX_NODES], seq2[VRPTW_MAX_NODES];

    /* 1. Relocate (1-0) moves: move customer at (r1, p1) to (r2, p2) */
    for (int32_t r1 = 0; r1 < sol->n_routes; r1++) {
        const Route &rt1 = sol->routes[r1];
        if (rt1.len == 0) continue;
        for (int32_t p1 = 0; p1 < rt1.len; p1++) {
            int32_t c1 = rt1.cust[p1];
            /* Build r1 without c1 */
            int32_t len1_new = rt1.len - 1;
            for (int32_t k = 0; k < p1; k++) seq1[k] = rt1.cust[k];
            for (int32_t k = p1 + 1; k < rt1.len; k++) seq1[k - 1] = rt1.cust[k];
            double d1_new = 0.0;
            int32_t l1_new = 0;
            if (!eval_route_seq(inst, seq1, len1_new, &d1_new, &l1_new)) continue;
            double veh_delta1 = (len1_new == 0) ? -120.0 : 0.0;

            for (int32_t r2 = 0; r2 < sol->n_routes; r2++) {
                const Route &rt2 = sol->routes[r2];
                if (r1 == r2) {
                    /* Intra-route relocate */
                    for (int32_t p2 = 0; p2 <= len1_new; p2++) {
                        if (p2 == p1) continue;
                        for (int32_t k = 0; k < p2; k++) seq2[k] = seq1[k];
                        seq2[p2] = c1;
                        for (int32_t k = p2; k < len1_new; k++) seq2[k + 1] = seq1[k];
                        double d_intra = 0.0;
                        if (!eval_route_seq(inst, seq2, rt1.len, &d_intra, nullptr)) continue;
                        double delta = d_intra - rt1.distance;
                        if (delta < best.delta_cost) {
                            best = { MOVE_RELOCATE, r1, p1, r2, p2, c1, -1, delta };
                        }
                    }
                    continue;
                }
                if (rt2.len == 0) continue; /* don't waste moves onto empty routes unless freeing r1 */
                if (rt2.load + inst->nodes[c1].demand > inst->capacity) continue;

                double d2_base = rt2.distance;
                for (int32_t p2 = 0; p2 <= rt2.len; p2++) {
                    for (int32_t k = 0; k < p2; k++) seq2[k] = rt2.cust[k];
                    seq2[p2] = c1;
                    for (int32_t k = p2; k < rt2.len; k++) seq2[k + 1] = rt2.cust[k];
                    double d2_new = 0.0;
                    if (!eval_route_seq(inst, seq2, rt2.len + 1, &d2_new, nullptr)) continue;
                    double delta = (d1_new - rt1.distance) + (d2_new - d2_base) + veh_delta1;
                    int32_t tabu = is_tabu(tabu_until, c1, r2, cur_iter);
                    if (tabu && cur_obj + delta >= best_obj - 1e-6) continue;
                    if (delta < best.delta_cost) {
                        best = { MOVE_RELOCATE, r1, p1, r2, p2, c1, -1, delta };
                    }
                }
            }
        }
    }

    /* 2. Exchange (1-1) moves between routes r1 < r2 */
    for (int32_t r1 = 0; r1 < sol->n_routes; r1++) {
        const Route &rt1 = sol->routes[r1];
        if (rt1.len == 0) continue;
        for (int32_t r2 = r1 + 1; r2 < sol->n_routes; r2++) {
            const Route &rt2 = sol->routes[r2];
            if (rt2.len == 0) continue;
            for (int32_t p1 = 0; p1 < rt1.len; p1++) {
                int32_t c1 = rt1.cust[p1];
                for (int32_t p2 = 0; p2 < rt2.len; p2++) {
                    int32_t c2 = rt2.cust[p2];
                    if (rt1.load - inst->nodes[c1].demand + inst->nodes[c2].demand > inst->capacity) continue;
                    if (rt2.load - inst->nodes[c2].demand + inst->nodes[c1].demand > inst->capacity) continue;

                    memcpy(seq1, rt1.cust, (size_t)rt1.len * sizeof(int32_t));
                    memcpy(seq2, rt2.cust, (size_t)rt2.len * sizeof(int32_t));
                    seq1[p1] = c2;
                    seq2[p2] = c1;

                    double d1_new = 0.0, d2_new = 0.0;
                    if (!eval_route_seq(inst, seq1, rt1.len, &d1_new, nullptr)) continue;
                    if (!eval_route_seq(inst, seq2, rt2.len, &d2_new, nullptr)) continue;
                    double delta = (d1_new - rt1.distance) + (d2_new - rt2.distance);
                    int32_t tabu = is_tabu(tabu_until, c1, r2, cur_iter) || is_tabu(tabu_until, c2, r1, cur_iter);
                    if (tabu && cur_obj + delta >= best_obj - 1e-6) continue;
                    if (delta < best.delta_cost) {
                        best = { MOVE_EXCHANGE, r1, p1, r2, p2, c1, c2, delta };
                    }
                }
            }
        }
    }

    /* 3. 2-opt* Cross-Exchange: swap tails r1[p1..] and r2[p2..] */
    for (int32_t r1 = 0; r1 < sol->n_routes; r1++) {
        const Route &rt1 = sol->routes[r1];
        if (rt1.len < 2) continue;
        for (int32_t r2 = r1 + 1; r2 < sol->n_routes; r2++) {
            const Route &rt2 = sol->routes[r2];
            if (rt2.len < 2) continue;
            for (int32_t p1 = 1; p1 < rt1.len; p1++) {
                for (int32_t p2 = 1; p2 < rt2.len; p2++) {
                    int32_t len1 = p1 + (rt2.len - p2);
                    int32_t len2 = p2 + (rt1.len - p1);
                    if (len1 >= VRPTW_MAX_NODES || len2 >= VRPTW_MAX_NODES) continue;
                    for (int32_t k = 0; k < p1; k++) seq1[k] = rt1.cust[k];
                    for (int32_t k = p2; k < rt2.len; k++) seq1[p1 + (k - p2)] = rt2.cust[k];
                    for (int32_t k = 0; k < p2; k++) seq2[k] = rt2.cust[k];
                    for (int32_t k = p1; k < rt1.len; k++) seq2[p2 + (k - p1)] = rt1.cust[k];

                    double d1_new = 0.0, d2_new = 0.0;
                    if (!eval_route_seq(inst, seq1, len1, &d1_new, nullptr)) continue;
                    if (!eval_route_seq(inst, seq2, len2, &d2_new, nullptr)) continue;
                    double delta = (d1_new - rt1.distance) + (d2_new - rt2.distance);
                    int32_t c1 = rt1.cust[p1];
                    int32_t c2 = rt2.cust[p2];
                    int32_t tabu = is_tabu(tabu_until, c1, r2, cur_iter) || is_tabu(tabu_until, c2, r1, cur_iter);
                    if (tabu && cur_obj + delta >= best_obj - 1e-6) continue;
                    if (delta < best.delta_cost) {
                        best = { MOVE_CROSS2OPT, r1, p1, r2, p2, c1, c2, delta };
                    }
                }
            }
        }
    }

    /* Relaxed-SIMD sanity fold on best delta */
    v128_t vd = wasm_f64x2_splat(best.delta_cost);
    v128_t vz = wasm_f64x2_splat(1e29);
    v128_t vmin = wasm_f64x2_relaxed_min(vd, vz);
    best.delta_cost = wasm_f64x2_extract_lane(vmin, 0);
    return best;
}

void apply_move(const VrpInstance *inst, VrpSolution *sol, const TabuMove &mv, int32_t *eh_rejects) {
    if (mv.kind == MOVE_RELOCATE) {
        Route &rt1 = sol->routes[mv.r1];
        Route &rt2 = sol->routes[mv.r2];
        int32_t c = rt1.cust[mv.p1];
        for (int32_t k = mv.p1; k + 1 < rt1.len; k++) rt1.cust[k] = rt1.cust[k + 1];
        rt1.len--;
        for (int32_t k = rt2.len; k > mv.p2; k--) rt2.cust[k] = rt2.cust[k - 1];
        rt2.cust[mv.p2] = c;
        rt2.len++;
        if (!recompute_route(inst, &rt1, eh_rejects)) __builtin_trap();
        if (mv.r1 != mv.r2 && !recompute_route(inst, &rt2, eh_rejects)) __builtin_trap();
    } else if (mv.kind == MOVE_EXCHANGE) {
        Route &rt1 = sol->routes[mv.r1];
        Route &rt2 = sol->routes[mv.r2];
        int32_t tmp = rt1.cust[mv.p1];
        rt1.cust[mv.p1] = rt2.cust[mv.p2];
        rt2.cust[mv.p2] = tmp;
        if (!recompute_route(inst, &rt1, eh_rejects)) __builtin_trap();
        if (!recompute_route(inst, &rt2, eh_rejects)) __builtin_trap();
    } else if (mv.kind == MOVE_CROSS2OPT) {
        Route &rt1 = sol->routes[mv.r1];
        Route &rt2 = sol->routes[mv.r2];
        int32_t tmp1[VRPTW_MAX_NODES], tmp2[VRPTW_MAX_NODES];
        int32_t len1 = mv.p1 + (rt2.len - mv.p2);
        int32_t len2 = mv.p2 + (rt1.len - mv.p1);
        for (int32_t k = 0; k < mv.p1; k++) tmp1[k] = rt1.cust[k];
        for (int32_t k = mv.p2; k < rt2.len; k++) tmp1[mv.p1 + (k - mv.p2)] = rt2.cust[k];
        for (int32_t k = 0; k < mv.p2; k++) tmp2[k] = rt2.cust[k];
        for (int32_t k = mv.p1; k < rt1.len; k++) tmp2[mv.p2 + (k - mv.p1)] = rt1.cust[k];
        rt1.len = len1;
        rt2.len = len2;
        memcpy(rt1.cust, tmp1, (size_t)len1 * sizeof(int32_t));
        memcpy(rt2.cust, tmp2, (size_t)len2 * sizeof(int32_t));
        if (!recompute_route(inst, &rt1, eh_rejects)) __builtin_trap();
        if (!recompute_route(inst, &rt2, eh_rejects)) __builtin_trap();
    }
    recompute_solution_totals(sol);
}
