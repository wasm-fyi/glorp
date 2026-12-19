#include "vrptw.hpp"
#include <math.h>
#include <string.h>

static double u01(uint64_t *rng) {
    return (double)(glorp_splitmix64(rng) & 0xFFFFFFFFULL) / 4294967296.0;
}

void build_solomon_instance(int32_t kind, uint64_t seed, VrpInstance *inst) {
    memset(inst, 0, sizeof(*inst));
    uint64_t rng = seed;

    int32_t n_cust = 50;
    int32_t cap = 160;
    double horizon = 240.0;
    if (kind == 0) { /* C101-like clustered tight */
        n_cust = 48; cap = 160; horizon = 260.0;
    } else if (kind == 1) { /* R101-like random tight */
        n_cust = 52; cap = 150; horizon = 240.0;
    } else if (kind == 2) { /* RC101-like mixed */
        n_cust = 56; cap = 170; horizon = 250.0;
    } else { /* R201-like wide horizon */
        n_cust = 46; cap = 280; horizon = 380.0;
    }

    inst->n_nodes = 1 + n_cust;
    inst->capacity = cap;
    inst->nodes[0] = { 50.0, 50.0, 0, 0.0, horizon, 0.0 };

    static const double cx[5] = { 22.0, 78.0, 25.0, 76.0, 50.0 };
    static const double cy[5] = { 24.0, 26.0, 76.0, 74.0, 52.0 };

    for (int32_t i = 1; i <= n_cust; i++) {
        double x, y;
        if (kind == 0 || (kind == 2 && (i % 2 == 0))) {
            int32_t cl = i % 5;
            x = cx[cl] + (u01(&rng) - 0.5) * 18.0;
            y = cy[cl] + (u01(&rng) - 0.5) * 18.0;
        } else {
            x = 5.0 + u01(&rng) * 90.0;
            y = 5.0 + u01(&rng) * 90.0;
        }
        double dx0 = x - 50.0, dy0 = y - 50.0;
        double d0 = sqrt(dx0 * dx0 + dy0 * dy0);
        int32_t demand = 10 + (int32_t)(glorp_splitmix64(&rng) % 26);
        double service = 10.0;
        double max_start = horizon - d0 - service - 2.0;
        if (max_start < d0 + 4.0) max_start = d0 + 4.0;
        double center = d0 + 2.0 + u01(&rng) * (max_start - d0 - 2.0);
        double half_w = (kind == 3) ? (38.0 + u01(&rng) * 32.0) : (18.0 + u01(&rng) * 18.0);
        double e = center - half_w;
        double l = center + half_w;
        if (e < d0) e = d0;
        if (l > horizon - d0 - service) l = horizon - d0 - service;
        if (l < e + 4.0) l = e + 4.0;

        inst->nodes[i] = { x, y, demand, e, l, service };
    }

    for (int32_t i = 0; i < inst->n_nodes; i++) {
        for (int32_t j = 0; j < inst->n_nodes; j++) {
            if (i == j) {
                inst->dist[i * VRPTW_MAX_NODES + j] = 0.0;
            } else {
                double dx = inst->nodes[i].x - inst->nodes[j].x;
                double dy = inst->nodes[i].y - inst->nodes[j].y;
                inst->dist[i * VRPTW_MAX_NODES + j] = sqrt(dx * dx + dy * dy);
            }
        }
    }
}

void build_solomon_i1_initial(const VrpInstance *inst, VrpSolution *sol) {
    memset(sol, 0, sizeof(*sol));
    int32_t n = inst->n_nodes;
    uint8_t routed[VRPTW_MAX_NODES];
    memset(routed, 0, sizeof(routed));
    routed[0] = 1;
    int32_t remaining = n - 1;

    while (remaining > 0) {
        if (sol->n_routes >= VRPTW_MAX_ROUTES) __builtin_trap();
        /* Seed route with unrouted customer having earliest due time (or farthest from depot) */
        int32_t seed_c = -1;
        double best_due = 1e30;
        for (int32_t c = 1; c < n; c++) {
            if (!routed[c] && inst->nodes[c].due < best_due) {
                best_due = inst->nodes[c].due;
                seed_c = c;
            }
        }
        Route &r = sol->routes[sol->n_routes++];
        memset(&r, 0, sizeof(r));
        r.cust[0] = seed_c;
        r.len = 1;
        routed[seed_c] = 1;
        remaining--;
        recompute_route(inst, &r, nullptr);

        /* Greedily insert feasible unrouted customers using Solomon I1 metric */
        while (remaining > 0 && r.len < VRPTW_MAX_NODES - 2) {
            int32_t best_c = -1;
            int32_t best_pos = -1;
            double best_score = 1e30;
            int32_t seq[VRPTW_MAX_NODES];

            for (int32_t c = 1; c < n; c++) {
                if (routed[c]) continue;
                if (r.load + inst->nodes[c].demand > inst->capacity) continue;

                for (int32_t pos = 0; pos <= r.len; pos++) {
                    for (int32_t k = 0; k < pos; k++) seq[k] = r.cust[k];
                    seq[pos] = c;
                    for (int32_t k = pos; k < r.len; k++) seq[k + 1] = r.cust[k];

                    double nd = 0.0;
                    int32_t nload = 0;
                    if (!eval_route_seq(inst, seq, r.len + 1, &nd, &nload)) continue;
                    double delta_d = nd - r.distance;
                    double d0c = inst->dist[0 * VRPTW_MAX_NODES + c];
                    double score = delta_d - 0.8 * d0c;
                    if (score < best_score) {
                        best_score = score;
                        best_c = c;
                        best_pos = pos;
                    }
                }
            }
            if (best_c < 0) break;

            for (int32_t k = r.len; k > best_pos; k--) {
                r.cust[k] = r.cust[k - 1];
            }
            r.cust[best_pos] = best_c;
            r.len++;
            routed[best_c] = 1;
            remaining--;
            recompute_route(inst, &r, nullptr);
        }
    }
    recompute_solution_totals(sol);
}
