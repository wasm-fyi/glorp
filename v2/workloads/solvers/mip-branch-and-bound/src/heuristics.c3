module heuristics;

import mem;
import mip_types;
import dual_simplex;
import presolve_probe;

fn void record_incumbent(mip_types::MipWorkspace* ws, double* cand_x, double obj) {
    if (!ws.has_incumbent || obj < ws.best_obj - 1.0e-7) {
        ws.has_incumbent = 1;
        ws.best_obj = obj;
        for (int j = 0; j < ws.prob.n_vars; j++) {
            ws.best_x[j] = (double)mem::round_i64(cand_x[j]);
        }
        ws.stats.incumbent_updates++;
    }
}

// Local 1-flip and 2-flip polishing on a feasible 0-1 solution
fn void local_search_polish(mip_types::MipWorkspace* ws, double* x, double* cur_obj) {
    mip_types::MipProblem* prob = &ws.prob;
    int nv = prob.n_vars;
    int improved = 1;
    int passes = 0;

    while (improved && passes < 4) {
        improved = 0;
        passes++;
        // 1-flip improving moves
        for (int j = 0; j < nv; j++) {
            if (ws.root_lb[j] == ws.root_ub[j]) continue;
            double old_v = x[j];
            double new_v = 1.0 - old_v;
            double delta = prob.obj[j] * (new_v - old_v);
            if (delta >= -1.0e-7) continue;

            x[j] = new_v;
            double test_obj = 0.0;
            if (presolve_probe::verify_integer_solution(prob, x, &test_obj)) {
                *cur_obj = test_obj;
                improved = 1;
            } else {
                x[j] = old_v;
            }
        }

        // 2-flip swap moves (flip one 1->0 and one 0->1)
        for (int j = 0; j < nv; j++) {
            if (ws.root_lb[j] == ws.root_ub[j]) continue;
            for (int k = j + 1; k < nv; k++) {
                if (ws.root_lb[k] == ws.root_ub[k]) continue;
                double oj = x[j];
                double ok = x[k];
                double nj = 1.0 - oj;
                double nk = 1.0 - ok;
                double delta = prob.obj[j] * (nj - oj) + prob.obj[k] * (nk - ok);
                if (delta >= -1.0e-7) continue;

                x[j] = nj;
                x[k] = nk;
                double test_obj = 0.0;
                if (presolve_probe::verify_integer_solution(prob, x, &test_obj)) {
                    *cur_obj = test_obj;
                    improved = 1;
                } else {
                    x[j] = oj;
                    x[k] = ok;
                }
            }
        }
    }
}

// Feasibility Pump Heuristic (Fischetti-Glover-Lodi, with Objective Feasibility Pump blending):
// Alternates between:
//   1. Rounding current LP solution x* -> binary target x_tilde
//   2. Checking feasibility; if infeasible, solving L1-distance projection LP:
//        min sum_{j: x_tilde[j]=0} (alpha * 1 + (1-alpha) * c_norm[j]) x_j
//          + sum_{j: x_tilde[j]=1} (alpha * (-1) + (1-alpha) * c_norm[j]) x_j
//   3. Detecting cycles (x_tilde == prev_tilde) and applying deterministic flip perturbation
fn void run_feasibility_pump(
    mip_types::MipWorkspace* ws,
    double* root_lp_x,
    int max_pump_iters
) {
    mip_types::MipProblem* prob = &ws.prob;
    mip_types::DualSimplex* flp = &ws.probe_lp;
    int nv = prob.n_vars;
    int nc = prob.n_cons;

    // Compute max |c_j| for Objective Feasibility Pump normalization
    double c_norm = 1.0;
    for (int j = 0; j < nv; j++) {
        double a = mem::abs_f64(prob.obj[j]);
        if (a > c_norm) c_norm = a;
    }

    double[mip_types::MAX_VARS] x_lp;
    double[mip_types::MAX_VARS] cand;
    for (int j = 0; j < nv; j++) {
        x_lp[j] = root_lp_x[j];
        ws.fp_prev[j] = 2; // sentinel
    }

    double alpha = 0.85; // weight on L1 integrality distance vs original objective

    for (int it = 0; it < max_pump_iters; it++) {
        ws.stats.fp_iterations++;

        // 1. Round LP solution to binary target respecting root bounds
        int same_as_prev = 1;
        for (int j = 0; j < nv; j++) {
            char t = (x_lp[j] >= 0.5) ? 1 : 0;
            if (t < ws.root_lb[j]) t = ws.root_lb[j];
            if (t > ws.root_ub[j]) t = ws.root_ub[j];
            ws.fp_target[j] = t;
            cand[j] = (double)t;
            if (t != ws.fp_prev[j]) same_as_prev = 0;
        }

        // Check if rounded vector is feasible!
        double obj = 0.0;
        if (presolve_probe::verify_integer_solution(prob, &cand[0], &obj)) {
            ws.stats.fp_solutions++;
            local_search_polish(ws, &cand[0], &obj);
            record_incumbent(ws, &cand[0], obj);
            // Try tightening alpha toward original objective for a better solution
            alpha *= 0.65;
            if (alpha < 0.15) break;
        }

        // 2. Cycle breaking perturbation if target repeated
        if (same_as_prev) {
            // Flip the 3 free variables with largest fractional distance |x_lp[j] - target[j]|
            // plus deterministic RNG perturbation
            int flips = 0;
            for (int f = 0; f < 4; f++) {
                int best_j = -1;
                double best_score = -1.0;
                for (int j = 0; j < nv; j++) {
                    if (ws.root_lb[j] == ws.root_ub[j]) continue;
                    double frac = mem::abs_f64(x_lp[j] - (double)ws.fp_target[j]);
                    ulong r = mem::splitmix64(&ws.rng_state);
                    double jitter = (double)(r & 0xFFFF) / 65536.0 * 0.35;
                    double sc = frac + jitter;
                    if (sc > best_score) {
                        best_score = sc;
                        best_j = j;
                    }
                }
                if (best_j >= 0) {
                    ws.fp_target[best_j] = (char)(1 - ws.fp_target[best_j]);
                    flips++;
                }
            }
            if (flips == 0) break;
        }

        for (int j = 0; j < nv; j++) {
            ws.fp_prev[j] = ws.fp_target[j];
        }

        // 3. Build L1-projection LP with Objective Feasibility Pump blending
        dual_simplex::lp_load_problem(flp, prob);
        for (int j = 0; j < nv; j++) {
            flp.lb[j] = (double)ws.root_lb[j];
            flp.ub[j] = (double)ws.root_ub[j];
            double dist_coeff = (ws.fp_target[j] == 0) ? 1.0 : -1.0;
            flp.work_obj[j] = alpha * dist_coeff + (1.0 - alpha) * (prob.obj[j] / c_norm);
        }
        for (int i = 0; i < nc; i++) {
            flp.work_obj[nv + i] = 0.0;
        }

        dual_simplex::lp_init_dual_feasible_basis(flp, prob);
        flp.total_pivots = 0;
        int status = dual_simplex::lp_solve_dual(flp, prob, 250);
        ws.stats.total_lp_pivots += flp.total_pivots;
        flp.total_pivots = 0;

        if (status != mip_types::LP_OPTIMAL) {
            break;
        }

        int all_int = 1;
        for (int j = 0; j < nv; j++) {
            x_lp[j] = flp.x[j];
            cand[j] = flp.x[j];
            double frac = mem::abs_f64(x_lp[j] - (double)mem::round_i64(x_lp[j]));
            if (frac > mip_types::INT_TOL) all_int = 0;
        }

        if (all_int) {
            double exact_obj = 0.0;
            if (presolve_probe::verify_integer_solution(prob, &cand[0], &exact_obj)) {
                ws.stats.fp_solutions++;
                local_search_polish(ws, &cand[0], &exact_obj);
                record_incumbent(ws, &cand[0], exact_obj);
            }
            alpha *= 0.65;
            if (alpha < 0.15) break;
        } else {
            alpha = mem::min_f64(0.98, alpha + 0.02);
        }
    }
}
