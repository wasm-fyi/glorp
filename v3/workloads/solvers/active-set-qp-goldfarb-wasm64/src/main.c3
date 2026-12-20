module main;
import mem;
import goldfarb_idnani;
import mpc_problems;

goldfarb_idnani::QpProblem g_prob;
goldfarb_idnani::QpSolution g_sol;

fn ulong quantize_f64(double v) {
    long q = (long)(v >= 0.0 ? (v * 1e6 + 0.5) : (v * 1e6 - 0.5));
    return (ulong)q;
}

fn ulong hash_solution(ulong h, goldfarb_idnani::QpProblem* p, goldfarb_idnani::QpSolution* s) {
    h = (h ^ (ulong)s.status) * 1099511628211UL;
    h = (h ^ (ulong)s.active_count) * 1099511628211UL;
    h = (h ^ (ulong)s.iterations) * 1099511628211UL;
    h = (h ^ (ulong)s.drops) * 1099511628211UL;
    h = (h ^ quantize_f64(s.obj_val)) * 1099511628211UL;
    for (uint i = 0; i < p.n; i++) {
        h = (h ^ quantize_f64(s.x[i])) * 1099511628211UL;
    }
    for (uint k = 0; k < s.active_count; k++) {
        h = (h ^ (ulong)s.active[k]) * 1099511628211UL;
        h = (h ^ quantize_f64(s.u[k])) * 1099511628211UL;
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong hash = 14695981039346656037UL;
    uint solved_ok = 0;

    // 1. Sweep 8 double-integrator MPC horizons with varying target & actuator limits
    for (uint k = 0; k < 8; k++) {
        double target = 2.0 + 0.65 * (double)k;
        double u_max = 1.4 + 0.25 * (double)(k & 3);
        mpc_problems::build_mpc_double_integrator(&g_prob, target, u_max);
        goldfarb_idnani::solve_qp(&g_prob, &g_sol);
        if (g_sol.status != goldfarb_idnani::QP_OPTIMAL ||
            g_sol.max_primal_viol > 1e-7 || g_sol.max_stat_res > 1e-7) {
            return 0xBAD00001UL | (ulong)k;
        }
        solved_ok++;
        hash = hash_solution(hash, &g_prob, &g_sol);
    }

    // 2. Sweep 6 4-tank MIMO process control QPs with equality & polyhedral constraints
    for (uint k = 0; k < 6; k++) {
        mpc_problems::build_mimo_four_tank_qp(&g_prob, k);
        goldfarb_idnani::solve_qp(&g_prob, &g_sol);
        if (g_sol.status != goldfarb_idnani::QP_OPTIMAL ||
            g_sol.max_primal_viol > 1e-7 || g_sol.max_stat_res > 1e-7) {
            return 0xBAD00010UL | (ulong)k;
        }
        solved_ok++;
        hash = hash_solution(hash, &g_prob, &g_sol);
    }

    // 3. Sweep 6 portfolio/allocation QPs across risk-aversion sweep
    for (uint k = 0; k < 6; k++) {
        double ra = 1.5 + 0.8 * (double)k;
        mpc_problems::build_allocation_qp(&g_prob, ra);
        goldfarb_idnani::solve_qp(&g_prob, &g_sol);
        if (g_sol.status != goldfarb_idnani::QP_OPTIMAL ||
            g_sol.max_primal_viol > 1e-7 || g_sol.max_stat_res > 1e-7) {
            return 0xBAD00020UL | (ulong)k;
        }
        solved_ok++;
        hash = hash_solution(hash, &g_prob, &g_sol);
    }

    // 4. Verify infeasibility detection
    mpc_problems::build_infeasible_qp(&g_prob);
    goldfarb_idnani::solve_qp(&g_prob, &g_sol);
    if (g_sol.status != goldfarb_idnani::QP_INFEASIBLE) {
        return 0xBAD000FFUL;
    }

    hash = (hash ^ (ulong)solved_ok) * 1099511628211UL;
    return hash;
}
