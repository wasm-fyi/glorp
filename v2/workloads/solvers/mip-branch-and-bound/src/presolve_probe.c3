module presolve_probe;

import mem;
import mip_types;

// Constraint propagation on 0-1 bounds:
// For each constraint sum_j a_ij x_j <= b_i (or == b_i):
//   Compute min_act = sum_{a_ij > 0} a_ij lb_j + sum_{a_ij < 0} a_ij ub_j
//   If min_act > b_i + tol -> INFEASIBLE (returns 0).
//   For each free binary var j (lb_j == 0, ub_j == 1):
//     If a_ij > 0 and min_act + a_ij > b_i + tol -> must fix ub_j = 0!
//     If a_ij < 0 and min_act - a_ij > b_i + tol -> must fix lb_j = 1!
//   For equality rows, also check max_act >= b_i and reverse propagation.
// Returns 1 if feasible, 0 if infeasibility detected.
fn int propagate_bounds(
    mip_types::MipProblem* prob,
    char* lb,
    char* ub,
    int* fix_count
) {
    int nv = prob.n_vars;
    int nc = prob.n_cons;
    int changed = 1;
    int rounds = 0;

    while (changed && rounds < 12) {
        changed = 0;
        rounds++;
        for (int i = 0; i < nc; i++) {
            double* row = &prob.a_row[i * mip_types::MAX_VARS];
            double rhs = prob.rhs[i];
            double min_act = 0.0;
            double max_act = 0.0;

            for (int j = 0; j < nv; j++) {
                double a = row[j];
                if (a > 0.0) {
                    min_act += a * (double)lb[j];
                    max_act += a * (double)ub[j];
                } else if (a < 0.0) {
                    min_act += a * (double)ub[j];
                    max_act += a * (double)lb[j];
                }
            }

            if (min_act > rhs + 1.0e-6) {
                return 0;
            }
            if (prob.is_eq[i] && max_act < rhs - 1.0e-6) {
                return 0;
            }

            // Tighten free binary variables for <= constraint
            for (int j = 0; j < nv; j++) {
                if (lb[j] == ub[j]) continue;
                double a = row[j];
                if (a > 1.0e-9) {
                    if (min_act + a > rhs + 1.0e-6) {
                        ub[j] = 0;
                        changed = 1;
                        if (fix_count != null) (*fix_count)++;
                    }
                } else if (a < -1.0e-9) {
                    if (min_act - a > rhs + 1.0e-6) {
                        lb[j] = 1;
                        changed = 1;
                        if (fix_count != null) (*fix_count)++;
                    }
                }
            }

            // Tighten free binary variables for == constraint (>= side)
            if (prob.is_eq[i]) {
                for (int j = 0; j < nv; j++) {
                    if (lb[j] == ub[j]) continue;
                    double a = row[j];
                    if (a > 1.0e-9) {
                        if (max_act - a < rhs - 1.0e-6) {
                            lb[j] = 1;
                            changed = 1;
                            if (fix_count != null) (*fix_count)++;
                        }
                    } else if (a < -1.0e-9) {
                        if (max_act + a < rhs - 1.0e-6) {
                            ub[j] = 0;
                            changed = 1;
                            if (fix_count != null) (*fix_count)++;
                        }
                    }
                }
            }
        }
    }
    return 1;
}

// Root Probing:
// Tentatively fix each free binary variable x_k = 0 and x_k = 1 and run bound propagation:
//   - If x_k = 0 is infeasible -> permanently fix x_k = 1
//   - If x_k = 1 is infeasible -> permanently fix x_k = 0
//   - If BOTH branches imply the same value for another variable x_j -> permanently fix x_j!
// Returns 1 if problem remains feasible, 0 if root infeasibility proved.
fn int root_probing(
    mip_types::MipWorkspace* ws,
    char* lb,
    char* ub
) {
    mip_types::MipProblem* prob = &ws.prob;
    int nv = prob.n_vars;

    if (!propagate_bounds(prob, lb, ub, &ws.stats.probe_fixings)) {
        return 0;
    }

    char[mip_types::MAX_VARS] lb0;
    char[mip_types::MAX_VARS] ub0;
    char[mip_types::MAX_VARS] lb1;
    char[mip_types::MAX_VARS] ub1;

    for (int k = 0; k < nv; k++) {
        if (lb[k] == ub[k]) continue;

        for (int j = 0; j < nv; j++) {
            lb0[j] = lb[j];
            ub0[j] = ub[j];
            lb1[j] = lb[j];
            ub1[j] = ub[j];
        }

        ub0[k] = 0;
        int ok0 = propagate_bounds(prob, &lb0[0], &ub0[0], null);

        lb1[k] = 1;
        int ok1 = propagate_bounds(prob, &lb1[0], &ub1[0], null);

        if (!ok0 && !ok1) {
            return 0;
        } else if (!ok0) {
            lb[k] = 1;
            ws.stats.probe_fixings++;
            if (!propagate_bounds(prob, lb, ub, &ws.stats.probe_fixings)) return 0;
        } else if (!ok1) {
            ub[k] = 0;
            ws.stats.probe_fixings++;
            if (!propagate_bounds(prob, lb, ub, &ws.stats.probe_fixings)) return 0;
        } else {
            // Common implied bounds across both branches
            int any_common = 0;
            for (int j = 0; j < nv; j++) {
                if (lb[j] == ub[j]) continue;
                if (lb0[j] == 1 && lb1[j] == 1) {
                    lb[j] = 1;
                    ws.stats.probe_fixings++;
                    any_common = 1;
                } else if (ub0[j] == 0 && ub1[j] == 0) {
                    ub[j] = 0;
                    ws.stats.probe_fixings++;
                    any_common = 1;
                }
            }
            if (any_common) {
                if (!propagate_bounds(prob, lb, ub, &ws.stats.probe_fixings)) return 0;
            }
        }
    }
    return 1;
}

// Reduced-Cost Fixing at any B&B node:
// If incumbent Z* exists and non-basic binary var j has Z_LP + |rc[j]| >= Z* - tol,
// then flipping x_j away from its current bound cannot improve upon Z*, so fix it!
fn int apply_reduced_cost_fixing(
    mip_types::MipWorkspace* ws,
    mip_types::DualSimplex* lp,
    char* node_lb,
    char* node_ub
) {
    if (!ws.has_incumbent) return 0;
    int nv = ws.prob.n_vars;
    double gap = ws.best_obj - lp.obj_val;
    if (gap <= 1.0e-7) return 0;

    int fixed = 0;
    for (int j = 0; j < nv; j++) {
        if (node_lb[j] == node_ub[j]) continue;
        if (lp.status[j] == mip_types::STAT_LOWER && lp.rc[j] > gap - 1.0e-6) {
            node_ub[j] = 0;
            lp.ub[j] = 0.0;
            fixed++;
            ws.stats.rc_fixings++;
        } else if (lp.status[j] == mip_types::STAT_UPPER && (-lp.rc[j]) > gap - 1.0e-6) {
            node_lb[j] = 1;
            lp.lb[j] = 1.0;
            fixed++;
            ws.stats.rc_fixings++;
        }
    }
    return fixed;
}

// Verify exact feasibility of a candidate binary vector x[0..n_vars-1]
// and compute its exact objective value. Returns 1 if feasible, 0 otherwise.
fn int verify_integer_solution(
    mip_types::MipProblem* prob,
    double* x,
    double* out_obj
) {
    int nv = prob.n_vars;
    int nc = prob.n_cons;
    for (int j = 0; j < nv; j++) {
        double v = x[j];
        if (v < -1.0e-5 || v > 1.0 + 1.0e-5) return 0;
        double r = (double)mem::round_i64(v);
        if (mem::abs_f64(v - r) > 1.0e-5) return 0;
    }

    for (int i = 0; i < nc; i++) {
        double* row = &prob.a_row[i * mip_types::MAX_VARS];
        double lhs = mem::dot_f64(row, x, nv);
        if (lhs > prob.rhs[i] + 1.0e-5) return 0;
        if (prob.is_eq[i] && lhs < prob.rhs[i] - 1.0e-5) return 0;
    }

    double obj = 0.0;
    for (int j = 0; j < nv; j++) {
        obj += prob.obj[j] * x[j];
    }
    *out_obj = obj;
    return 1;
}
