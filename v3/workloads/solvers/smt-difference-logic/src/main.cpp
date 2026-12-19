#include "idl_solver.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

static uint64_t run_incremental_idl_suite(uint64_t seed) {
    uint64_t rng = seed;
    uint64_t acc = 0x1D10000123456789ULL;

    for (int32_t inst = 0; inst < 6; inst++) {
        int32_t n = 48 + inst * 16;
        DiffLogicSolver<int64_t> solver;
        solver.init(n);

        /* Base chain + precedence DAG constraints */
        for (int32_t i = 1; i < n; i++) {
            int64_t w = 5 + (int64_t)(glorp_splitmix64(&rng) % 25);
            if (!solver.assert_diff(i, i - 1, w, i)) __builtin_trap();
            if (!solver.assert_diff(i - 1, i, -1, 1000 + i)) __builtin_trap();
        }

        /* Incremental push/assert/check/pop cycles with occasional negative cycles */
        int32_t sat_steps = 0, unsat_steps = 0;
        for (int32_t step = 0; step < 64; step++) {
            solver.push();
            bool ok = true;
            for (int32_t k = 0; k < 4; k++) {
                int32_t u = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
                int32_t v = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
                int64_t c = (int64_t)(glorp_splitmix64(&rng) % 40) - 14;
                if (!solver.assert_diff(u, v, c, 2000 + step * 4 + k)) {
                    ok = false;
                    if (!solver.verify_conflict_cycle()) __builtin_trap();
                    break;
                }
            }
            if (ok) {
                if (!solver.verify_model()) __builtin_trap();
                sat_steps++;
            } else {
                unsat_steps++;
                solver.pop();
                /* Keep solver consistent after conflict rollback */
                if (!solver.verify_model()) __builtin_trap();
                continue;
            }
            if ((step % 3) == 2) {
                solver.pop();
            }
        }

        if (!solver.verify_model()) __builtin_trap();
        uint64_t rec[5] = {
            (uint64_t)sat_steps,
            (uint64_t)unsat_steps,
            solver.stats_propagations(),
            solver.stats_conflicts(),
            XXH64(solver.potentials().data(), (size_t)n * sizeof(int64_t), acc)
        };
        acc = XXH64(rec, sizeof(rec), acc);
    }
    return acc;
}

static uint64_t run_rdl_timing_suite(uint64_t seed) {
    uint64_t rng = seed;
    uint64_t acc = 0x2D10000987654321ULL;

    for (int32_t inst = 0; inst < 4; inst++) {
        int32_t n = 40 + inst * 12;
        DiffLogicSolver<double> solver;
        solver.init(n);

        /* Setup timing constraints between clock domains (real-valued) */
        for (int32_t i = 1; i < n; i++) {
            double setup = 1.25 + 0.125 * (double)(glorp_splitmix64(&rng) % 16);
            if (!solver.assert_diff(i, 0, setup + 4.0 * (double)(i % 5), i)) __builtin_trap();
            if (!solver.assert_diff(0, i, -0.5, 500 + i)) __builtin_trap();
        }

        int32_t sat_cnt = 0, unsat_cnt = 0;
        for (int32_t step = 0; step < 48; step++) {
            solver.push();
            int32_t u = 1 + (int32_t)(glorp_splitmix64(&rng) % (uint64_t)(n - 1));
            int32_t v = 1 + (int32_t)(glorp_splitmix64(&rng) % (uint64_t)(n - 1));
            double slack = 0.25 * (double)((int32_t)(glorp_splitmix64(&rng) % 24) - 10);
            if (solver.assert_diff(u, v, slack, 1000 + step)) {
                if (!solver.verify_model()) __builtin_trap();
                sat_cnt++;
            } else {
                if (!solver.verify_conflict_cycle()) __builtin_trap();
                unsat_cnt++;
                solver.pop();
            }
        }
        uint64_t rec[4] = {
            (uint64_t)sat_cnt,
            (uint64_t)unsat_cnt,
            solver.stats_propagations(),
            solver.stats_conflicts()
        };
        acc = XXH64(rec, sizeof(rec), acc);
    }
    return acc;
}

static uint64_t run_jobshop_disjunctive_suite(void) {
    /* 4 jobs x 3 machines = 12 tasks + 1 source node 0 => 13 variables */
    const int32_t n_vars = 13;
    PodVec<DiffEdge<int64_t>> units;
    units.init(64);
    static const int32_t dur[4][3] = {
        { 4, 3, 5 },
        { 3, 5, 2 },
        { 5, 2, 4 },
        { 2, 4, 3 }
    };
    static const int32_t mach[4][3] = {
        { 0, 1, 2 },
        { 1, 2, 0 },
        { 2, 0, 1 },
        { 0, 2, 1 }
    };

    int32_t lid = 1;
    for (int32_t j = 0; j < 4; j++) {
        int32_t t0 = 1 + j * 3;
        /* t >= 0 => 0 - t <= 0 */
        units.push_back({ t0, 0, 0, lid++, -1 });
        /* precedence inside job j */
        for (int32_t s = 0; s < 2; s++) {
            int32_t u = t0 + s;
            int32_t v = t0 + s + 1;
            /* v >= u + dur => u - v <= -dur */
            units.push_back({ v, u, -dur[j][s], lid++, -1 });
        }
        /* makespan bound <= 20 => t_last - 0 <= 20 - dur */
        units.push_back({ 0, t0 + 2, 20 - dur[j][2], lid++, -1 });
    }

    PodVec<DiffClause> clauses;
    clauses.init(32);
    for (int32_t j1 = 0; j1 < 4; j1++) {
        for (int32_t j2 = j1 + 1; j2 < 4; j2++) {
            for (int32_t s1 = 0; s1 < 3; s1++) {
                for (int32_t s2 = 0; s2 < 3; s2++) {
                    if (mach[j1][s1] == mach[j2][s2]) {
                        int32_t u = 1 + j1 * 3 + s1;
                        int32_t v = 1 + j2 * 3 + s2;
                        /* Either u + dur1 <= v (u - v <= -dur1) OR v + dur2 <= u (v - u <= -dur2) */
                        clauses.push_back({ u, v, -dur[j1][s1], v, u, -dur[j2][s2] });
                    }
                }
            }
        }
    }

    SmtDisjResult res = solve_disjunctive_idl(n_vars, units.data(), units.size(), clauses.data(), clauses.size());
    if (!res.sat) __builtin_trap();

    uint64_t rec[3] = { res.decisions, res.conflicts, res.model_hash };
    return XXH64(rec, sizeof(rec), 0x40B5409011223344ULL);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h1 = run_incremental_idl_suite(0xA1B2C3D4E5F60718ULL);
    uint64_t h2 = run_rdl_timing_suite(0x9988776655443322ULL);
    uint64_t h3 = run_jobshop_disjunctive_suite();
    uint64_t out[3] = { h1, h2, h3 };
    return XXH64(out, sizeof(out), 0x5A7D1FF1061C0001ULL);
}
