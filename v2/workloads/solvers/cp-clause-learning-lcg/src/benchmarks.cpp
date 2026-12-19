#include "benchmarks.hpp"
#include "propagators.hpp"
#include "xxhash.h"

#define LCG_ASSERT(cond) do { if (!(cond)) __builtin_trap(); } while (0)

namespace lcg {

static uint64_t mix_u64(uint64_t h, uint64_t v) {
    h ^= v * 0x9e3779b97f4a7c15ULL;
    return ((h << 13) | (h >> 51)) * 0xbf58476d1ce4e5b9ULL;
}

/* =========================================================================
 * Instance 1: Resource-Constrained Project Scheduling Problem (RCPSP)
 * 14 activities, DAG precedence constraints, 2 renewable resources.
 * Solved to PROVEN OPTIMAL makespan via incremental bound tightening with
 * preserved CDCL nogoods!
 * ========================================================================= */
static uint64_t solve_rcpsp(BenchDigest &acc) {
    static constexpr uint32_t N = 14u;
    static constexpr int32_t HORIZON = 52;
    static constexpr int32_t CAP1 = 6;
    static constexpr int32_t CAP2 = 5;

    static const int32_t dur[N]  = { 3, 4, 2, 5, 3, 4, 3, 5, 2, 4, 3, 4, 3, 2 };
    static const int32_t dem1[N] = { 3, 2, 2, 4, 2, 3, 2, 3, 2, 3, 2, 3, 2, 2 };
    static const int32_t dem2[N] = { 1, 3, 2, 1, 3, 2, 2, 2, 3, 1, 2, 2, 3, 1 };

    struct Edge { uint32_t u, v; };
    static const Edge edges[] = {
        {0, 3}, {0, 4}, {1, 4}, {1, 5}, {2, 5}, {2, 6},
        {3, 7}, {4, 7}, {4, 8}, {5, 8}, {5, 9}, {6, 9},
        {7, 10}, {8, 10}, {8, 11}, {9, 11},
        {10, 12}, {11, 12}, {11, 13}, {12, 13}
    };
    static constexpr uint32_t NUM_EDGES = sizeof(edges) / sizeof(edges[0]);

    LcgSolver s;
    Vec<uint16_t> starts;
    Vec<int32_t> durs, d1, d2;
    for (uint32_t i = 0; i < N; i++) {
        starts.push(s.new_int_var(0, HORIZON - dur[i], false));
        durs.push(dur[i]);
        d1.push(dem1[i]);
        d2.push(dem2[i]);
    }
    uint16_t makespan = s.new_int_var(0, HORIZON, false);

    for (uint32_t e = 0; e < NUM_EDGES; e++) {
        post_precedence(s, starts[edges[e].u], dur[edges[e].u], starts[edges[e].v]);
    }
    for (uint32_t i = 0; i < N; i++) {
        post_precedence(s, starts[i], dur[i], makespan);
    }
    post_cumulative(s, starts, durs, d1, CAP1, HORIZON);
    post_cumulative(s, starts, durs, d2, CAP2, HORIZON);

    /* Branch-and-bound via incremental makespan UB tightening while keeping learned clauses! */
    int32_t best_mk = -1;
    int32_t best_starts[N];

    while (s.solve(80000u)) {
        best_mk = s.val(makespan);
        for (uint32_t i = 0; i < N; i++) {
            best_starts[i] = s.val(starts[i]);
        }
        /* Tighten makespan <= best_mk - 1 at root and resolve */
        s.cancel_to_root();
        if (!s.add_unit(s.le_lit(makespan, best_mk - 1))) {
            break;
        }
    }

    LCG_ASSERT(best_mk > 0);
    /* Strictly verify every precedence edge and both resource profiles at every time unit */
    for (uint32_t e = 0; e < NUM_EDGES; e++) {
        LCG_ASSERT(best_starts[edges[e].u] + dur[edges[e].u] <= best_starts[edges[e].v]);
    }
    for (uint32_t i = 0; i < N; i++) {
        LCG_ASSERT(best_starts[i] >= 0 && best_starts[i] + dur[i] <= best_mk);
    }
    for (int32_t t = 0; t < best_mk; t++) {
        int32_t u1 = 0, u2 = 0;
        for (uint32_t i = 0; i < N; i++) {
            if (best_starts[i] <= t && t < best_starts[i] + dur[i]) {
                u1 += dem1[i];
                u2 += dem2[i];
            }
        }
        LCG_ASSERT(u1 <= CAP1 && u2 <= CAP2);
    }

    acc.total_conflicts += s.stats().conflicts;
    acc.total_lazy_explanations += s.stats().lazy_explanations;
    acc.total_learned_clauses += s.stats().learned_clauses;

    uint64_t h = XXH64(best_starts, sizeof(best_starts), static_cast<uint64_t>(best_mk));
    return mix_u64(h, static_cast<uint64_t>(best_mk));
}

/* =========================================================================
 * Instance 2: Job-Shop Scheduling Problem (JSSP 4 jobs x 4 machines = 16 ops)
 * Uses ReifiedDiffPropagator for pairwise disjunctive machine constraints
 * and LinearLePropagator for job routing precedence. Proven optimal makespan!
 * ========================================================================= */
static uint64_t solve_jssp(BenchDigest &acc, uint32_t variant) {
    static constexpr uint32_t JOBS = 4u;
    static constexpr uint32_t MACHS = 4u;
    static constexpr int32_t HORIZON = 56;

    static const uint32_t mach_tbl[2][JOBS][MACHS] = {
        {
            {0, 1, 2, 3},
            {1, 2, 0, 3},
            {2, 0, 3, 1},
            {3, 1, 0, 2}
        },
        {
            {0, 2, 1, 3},
            {2, 1, 3, 0},
            {1, 3, 0, 2},
            {3, 0, 2, 1}
        }
    };
    static const int32_t dur_tbl[2][JOBS][MACHS] = {
        {
            {5, 4, 6, 3},
            {6, 3, 5, 4},
            {4, 7, 3, 5},
            {5, 6, 4, 4}
        },
        {
            {4, 6, 3, 5},
            {5, 4, 6, 3},
            {6, 5, 4, 4},
            {3, 7, 5, 4}
        }
    };

    LcgSolver s;
    uint16_t op_start[JOBS][MACHS];
    uint16_t makespan = s.new_int_var(0, HORIZON, false);

    for (uint32_t j = 0; j < JOBS; j++) {
        for (uint32_t o = 0; o < MACHS; o++) {
            op_start[j][o] = s.new_int_var(0, HORIZON - dur_tbl[variant][j][o], false);
        }
        /* Job routing precedence chain */
        for (uint32_t o = 0; o + 1u < MACHS; o++) {
            post_precedence(s, op_start[j][o], dur_tbl[variant][j][o], op_start[j][o + 1u]);
        }
        post_precedence(s, op_start[j][MACHS - 1u], dur_tbl[variant][j][MACHS - 1u], makespan);
    }

    /* Machine disjunctive constraints (pairwise ReifiedDiffPropagator + redundant Cumulative cap=1) */
    for (uint32_t m = 0; m < MACHS; m++) {
        Vec<uint16_t> m_vars;
        Vec<int32_t> m_durs;
        Vec<int32_t> m_dems;
        for (uint32_t j = 0; j < JOBS; j++) {
            for (uint32_t o = 0; o < MACHS; o++) {
                if (mach_tbl[variant][j][o] == m) {
                    m_vars.push(op_start[j][o]);
                    m_durs.push(dur_tbl[variant][j][o]);
                    m_dems.push(1);
                }
            }
        }
        for (uint32_t a = 0; a < m_vars.size(); a++) {
            for (uint32_t b = a + 1u; b < m_vars.size(); b++) {
                post_disjunctive(s, m_vars[a], m_durs[a], m_vars[b], m_durs[b]);
            }
        }
        post_cumulative(s, m_vars, m_durs, m_dems, 1, HORIZON);
    }

    int32_t best_mk = -1;
    int32_t best_sol[JOBS][MACHS];
    while (s.solve(80000u)) {
        best_mk = s.val(makespan);
        for (uint32_t j = 0; j < JOBS; j++) {
            for (uint32_t o = 0; o < MACHS; o++) {
                best_sol[j][o] = s.val(op_start[j][o]);
            }
        }
        s.cancel_to_root();
        if (!s.add_unit(s.le_lit(makespan, best_mk - 1))) {
            break;
        }
    }

    LCG_ASSERT(best_mk > 0);
    /* Verify job chains and machine non-overlap */
    for (uint32_t j = 0; j < JOBS; j++) {
        for (uint32_t o = 0; o + 1u < MACHS; o++) {
            LCG_ASSERT(best_sol[j][o] + dur_tbl[variant][j][o] <= best_sol[j][o + 1u]);
        }
        LCG_ASSERT(best_sol[j][MACHS - 1u] + dur_tbl[variant][j][MACHS - 1u] <= best_mk);
    }
    for (uint32_t m = 0; m < MACHS; m++) {
        for (uint32_t j1 = 0; j1 < JOBS; j1++) {
            for (uint32_t o1 = 0; o1 < MACHS; o1++) {
                if (mach_tbl[variant][j1][o1] != m) continue;
                for (uint32_t j2 = j1 + 1u; j2 < JOBS; j2++) {
                    for (uint32_t o2 = 0; o2 < MACHS; o2++) {
                        if (mach_tbl[variant][j2][o2] != m) continue;
                        int32_t s1 = best_sol[j1][o1], d1 = dur_tbl[variant][j1][o1];
                        int32_t s2 = best_sol[j2][o2], d2 = dur_tbl[variant][j2][o2];
                        LCG_ASSERT(s1 + d1 <= s2 || s2 + d2 <= s1);
                    }
                }
            }
        }
    }

    acc.total_conflicts += s.stats().conflicts;
    acc.total_lazy_explanations += s.stats().lazy_explanations;
    acc.total_learned_clauses += s.stats().learned_clauses;

    uint64_t h = XXH64(best_sol, sizeof(best_sol), static_cast<uint64_t>(best_mk) ^ variant);
    return mix_u64(h, static_cast<uint64_t>(best_mk));
}

/* =========================================================================
 * Instance 3: Weighted N-Queens Assignment (N = 8)
 * Combines AllDifferentPropagator (columns + both diagonals) with
 * ElementPropagator (cell cost matrix) and LinearLePropagator (total cost).
 * Proves minimum-cost valid 8-Queens placement!
 * ========================================================================= */
static uint64_t solve_weighted_nqueens(BenchDigest &acc) {
    static constexpr int32_t N = 8;
    static const int32_t cost_matrix[N][N] = {
        { 9, 4, 7, 2, 8, 5, 3, 6 },
        { 5, 8, 3, 6, 2, 9, 7, 4 },
        { 7, 2, 9, 4, 6, 3, 8, 5 },
        { 3, 6, 5, 9, 4, 8, 2, 7 },
        { 8, 5, 4, 7, 3, 6, 9, 2 },
        { 4, 9, 2, 8, 5, 7, 6, 3 },
        { 6, 3, 8, 5, 9, 2, 4, 7 },
        { 2, 7, 6, 3, 7, 4, 5, 9 }
    };

    LcgSolver s;
    Vec<uint16_t> q, d1, d2, costs;
    for (int32_t i = 0; i < N; i++) {
        uint16_t qi = s.new_int_var(0, N - 1, true);
        uint16_t d1i = s.new_int_var(i, i + N - 1, true);       /* q[i] + i */
        uint16_t d2i = s.new_int_var(-i, N - 1 - i, true);      /* q[i] - i */
        uint16_t ci = s.new_int_var(2, 9, false);
        q.push(qi);
        d1.push(d1i);
        d2.push(d2i);
        costs.push(ci);

        /* d1[i] == q[i] + i  (two linear inequalities) */
        post_precedence(s, qi, i, d1i);   /* q[i] + i <= d1[i] */
        post_precedence(s, d1i, -i, qi);  /* d1[i] - i <= q[i] */
        /* d2[i] == q[i] - i */
        post_precedence(s, qi, -i, d2i);
        post_precedence(s, d2i, i, qi);

        /* Element constraint: costs[i] == cost_matrix[i][q[i]] */
        Vec<int32_t> tbl;
        for (int32_t c = 0; c < N; c++) tbl.push(cost_matrix[i][c]);
        post_element(s, qi, ci, tbl);
    }

    post_all_different(s, q);
    post_all_different(s, d1);
    post_all_different(s, d2);

    uint16_t total_cost = s.new_int_var(16, 72, false);
    {
        Vec<uint16_t> lvars;
        Vec<int32_t> lcoeffs;
        for (int32_t i = 0; i < N; i++) {
            lvars.push(costs[static_cast<uint32_t>(i)]);
            lcoeffs.push(1);
        }
        lvars.push(total_cost);
        lcoeffs.push(-1);
        post_linear_le(s, lvars, lcoeffs, 0);
    }

    int32_t best_cost = -1;
    int32_t best_q[N];
    while (s.solve(80000u)) {
        best_cost = s.val(total_cost);
        for (int32_t i = 0; i < N; i++) {
            best_q[i] = s.val(q[static_cast<uint32_t>(i)]);
        }
        s.cancel_to_root();
        if (!s.add_unit(s.le_lit(total_cost, best_cost - 1))) {
            break;
        }
    }

    LCG_ASSERT(best_cost > 0);
    int32_t check_sum = 0;
    for (int32_t i = 0; i < N; i++) {
        LCG_ASSERT(best_q[i] >= 0 && best_q[i] < N);
        check_sum += cost_matrix[i][best_q[i]];
        for (int32_t j = i + 1; j < N; j++) {
            LCG_ASSERT(best_q[i] != best_q[j]);
            LCG_ASSERT(best_q[i] + i != best_q[j] + j);
            LCG_ASSERT(best_q[i] - i != best_q[j] - j);
        }
    }
    LCG_ASSERT(check_sum == best_cost);

    acc.total_conflicts += s.stats().conflicts;
    acc.total_lazy_explanations += s.stats().lazy_explanations;
    acc.total_learned_clauses += s.stats().learned_clauses;

    uint64_t h = XXH64(best_q, sizeof(best_q), static_cast<uint64_t>(best_cost));
    return mix_u64(h, static_cast<uint64_t>(best_cost));
}

/* =========================================================================
 * Instance 4: Structured Graph Coloring (15-node Mycielski-like + Cliques)
 * Proves K = 4 is SAT and K = 3 is UNSAT using AllDifferent cliques +
 * pairwise inequality + LinearLe color-sum balance cap!
 * ========================================================================= */
static uint64_t solve_graph_coloring(BenchDigest &acc, int32_t num_colors, bool expect_sat) {
    static constexpr uint32_t V = 15u;
    struct GEdge { uint32_t u, v; };
    static const GEdge edges[] = {
        /* 5-cycle base (0..4) + Mycielski shadow (5..9) + apex 10 (chromatic number = 4!) */
        {0,1}, {1,2}, {2,3}, {3,4}, {4,0},
        {5,1}, {5,4}, {6,0}, {6,2}, {7,1}, {7,3}, {8,2}, {8,4}, {9,3}, {9,0},
        {10,5}, {10,6}, {10,7}, {10,8}, {10,9},
        /* Coupled 4-clique extension (11..14) linked to base */
        {11,12}, {12,13}, {13,14}, {14,11}, {11,13}, {12,14},
        {11,0}, {12,2}, {13,4}, {14,10}, {11,6}, {13,8}
    };
    static constexpr uint32_t E = sizeof(edges) / sizeof(edges[0]);

    LcgSolver s;
    Vec<uint16_t> color;
    for (uint32_t i = 0; i < V; i++) {
        color.push(s.new_int_var(0, num_colors - 1, true));
    }

    /* Symmetry breaking on base edge & 4-clique */
    s.add_unit(s.le_lit(color[0], 0));
    s.add_unit(s.le_lit(color[1], 1));

    /* AllDifferent on the 4-clique (11, 12, 13, 14) */
    {
        Vec<uint16_t> clique;
        clique.push(color[11]); clique.push(color[12]);
        clique.push(color[13]); clique.push(color[14]);
        post_all_different(s, clique);
    }
    /* Pairwise edge inequalities via AllDifferent pairs */
    for (uint32_t e = 0; e < E; e++) {
        Vec<uint16_t> pair;
        pair.push(color[edges[e].u]);
        pair.push(color[edges[e].v]);
        post_all_different(s, pair);
    }

    /* Balance side-constraint: sum of colors <= 22 */
    {
        Vec<int32_t> ones;
        ones.resize(V, 1);
        post_linear_le(s, color, ones, 22);
    }

    bool sat = s.solve(80000u);
    LCG_ASSERT(sat == expect_sat);

    acc.total_conflicts += s.stats().conflicts;
    acc.total_lazy_explanations += s.stats().lazy_explanations;
    acc.total_learned_clauses += s.stats().learned_clauses;

    if (!sat) {
        return mix_u64(0x554e534154ULL, s.stats().conflicts ^ (s.stats().lazy_explanations << 16));
    }

    int32_t sol[V];
    int32_t sum_c = 0;
    for (uint32_t i = 0; i < V; i++) {
        sol[i] = s.val(color[i]);
        LCG_ASSERT(sol[i] >= 0 && sol[i] < num_colors);
        sum_c += sol[i];
    }
    LCG_ASSERT(sum_c <= 22);
    for (uint32_t e = 0; e < E; e++) {
        LCG_ASSERT(sol[edges[e].u] != sol[edges[e].v]);
    }
    return XXH64(sol, sizeof(sol), static_cast<uint64_t>(sum_c));
}

BenchDigest run_lcg_benchmark_suite() {
    BenchDigest acc{0xcbf29ce484222325ULL, 0, 0, 0};

    acc.hash = mix_u64(acc.hash, solve_rcpsp(acc));
    acc.hash = mix_u64(acc.hash, solve_jssp(acc, 0u));
    acc.hash = mix_u64(acc.hash, solve_jssp(acc, 1u));
    acc.hash = mix_u64(acc.hash, solve_weighted_nqueens(acc));
    acc.hash = mix_u64(acc.hash, solve_graph_coloring(acc, 4, true));
    acc.hash = mix_u64(acc.hash, solve_graph_coloring(acc, 3, false));

    /* Ensure LCG actually exercised conflict learning and lazy explanation generation */
    LCG_ASSERT(acc.total_conflicts > 20u);
    LCG_ASSERT(acc.total_lazy_explanations > 20u);
    LCG_ASSERT(acc.total_learned_clauses > 10u);

    acc.hash = mix_u64(acc.hash, acc.total_conflicts);
    acc.hash = mix_u64(acc.hash, acc.total_lazy_explanations);
    acc.hash = mix_u64(acc.hash, acc.total_learned_clauses);
    return acc;
}

} // namespace lcg
