module main;

import mem;
import mip_types;
import presolve_probe;
import branch_and_bound;
import instances;

mip_types::MipWorkspace g_ws;

fn ulong hash_solution(ulong h, mip_types::MipWorkspace* ws) {
    h = mem::mix64(h, (ulong)ws.has_incumbent);
    h = mem::mix64(h, (ulong)ws.stats.optimal_proved);
    h = mem::mix64(h, (ulong)ws.stats.nodes_processed);
    h = mem::mix64(h, (ulong)ws.stats.nodes_pruned_bound);
    h = mem::mix64(h, (ulong)ws.stats.nodes_pruned_infeas);
    h = mem::mix64(h, (ulong)ws.stats.total_lp_pivots);
    h = mem::mix64(h, (ulong)ws.stats.strong_branch_probes);
    h = mem::mix64(h, (ulong)ws.stats.probe_fixings);
    h = mem::mix64(h, (ulong)ws.stats.rc_fixings);
    h = mem::mix64(h, (ulong)ws.stats.fp_solutions);

    if (ws.has_incumbent) {
        h = mem::mix64(h, (ulong)mem::round_i64(ws.best_obj * 1000.0));
        h = mem::mix64(h, (ulong)mem::round_i64(ws.best_bound * 1000.0));
        for (int j = 0; j < ws.prob.n_vars; j++) {
            h = mem::mix64(h, (ulong)mem::round_i64(ws.best_x[j]));
        }
    }
    return h;
}

fn ulong verify_incumbent_or_fail(mip_types::MipWorkspace* ws, ulong err_code) {
    if (!ws.has_incumbent) return err_code;
    double exact_obj = 0.0;
    if (!presolve_probe::verify_integer_solution(&ws.prob, &ws.best_x[0], &exact_obj)) {
        return err_code + 1;
    }
    if (mem::abs_f64(exact_obj - ws.best_obj) > 1.0e-4) {
        return err_code + 2;
    }
    if (ws.best_bound > ws.best_obj + 1.0e-4) {
        return err_code + 3;
    }
    return 0;
}

fn ulong benchmark() @export("benchmark") {
    g_ws = {};
    ulong h = 14695981039346656037;

    // 0. Exact analytical self-check: known optimal value is -35.0
    instances::build_selfcheck_knapsack(&g_ws.prob);
    branch_and_bound::solve_mip(&g_ws, 128);
    ulong err = verify_incumbent_or_fail(&g_ws, 0xDEAD0010);
    if (err != 0) return err;
    if (mem::round_i64(g_ws.best_obj) != -35) return 0xDEAD001F;
    h = hash_solution(h, &g_ws);

    // 1. Multidimensional 0-1 Knapsack (24 binary vars, 8 constraints)
    instances::build_mkp(&g_ws.prob);
    branch_and_bound::solve_mip(&g_ws, 450);
    err = verify_incumbent_or_fail(&g_ws, 0xDEAD0020);
    if (err != 0) return err;
    h = hash_solution(h, &g_ws);

    // 2. Facility Location Problem (30 binary vars, 30 constraints)
    instances::build_facility_location(&g_ws.prob);
    branch_and_bound::solve_mip(&g_ws, 350);
    err = verify_incumbent_or_fail(&g_ws, 0xDEAD0030);
    if (err != 0) return err;
    h = hash_solution(h, &g_ws);

    // 3. Weighted Set Covering / Crew Scheduling (26 binary vars, 16 constraints)
    instances::build_set_cover(&g_ws.prob);
    branch_and_bound::solve_mip(&g_ws, 400);
    err = verify_incumbent_or_fail(&g_ws, 0xDEAD0040);
    if (err != 0) return err;
    h = hash_solution(h, &g_ws);

    // 4. Generalized Assignment Problem (28 binary vars, 11 constraints)
    instances::build_gap(&g_ws.prob);
    branch_and_bound::solve_mip(&g_ws, 400);
    err = verify_incumbent_or_fail(&g_ws, 0xDEAD0050);
    if (err != 0) return err;
    h = hash_solution(h, &g_ws);

    // 5. Combinatorial Auction Winner Determination (26 binary vars, 18 constraints)
    instances::build_combinatorial_auction(&g_ws.prob);
    branch_and_bound::solve_mip(&g_ws, 400);
    err = verify_incumbent_or_fail(&g_ws, 0xDEAD0060);
    if (err != 0) return err;
    h = hash_solution(h, &g_ws);

    return h;
}
