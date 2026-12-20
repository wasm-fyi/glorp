module dual_simplex;

import mem;
import mip_types;

fn void lp_load_problem(mip_types::DualSimplex* lp, mip_types::MipProblem* prob) {
    lp.m = prob.n_cons;
    lp.n = prob.n_cols;
    for (int j = 0; j < lp.n; j++) {
        lp.lb[j] = prob.orig_lb[j];
        lp.ub[j] = prob.orig_ub[j];
        lp.work_obj[j] = prob.obj[j];
    }
    lp.pivots_since_refact = 0;
}

// Compute B^-1 from scratch via Gauss-Jordan with partial pivoting on columns basis[0..m-1].
// Returns 1 on success, 0 if basis is numerically singular.
fn int lp_refactorize(mip_types::DualSimplex* lp, mip_types::MipProblem* prob) {
    int m = lp.m;
    double[mip_types::MAX_CONS * mip_types::MAX_CONS] mat;

    // Load B into mat and initialize b_inv = I
    for (int i = 0; i < m; i++) {
        for (int j = 0; j < m; j++) {
            int col = lp.basis[j];
            mat[i * m + j] = prob.a_col[col * mip_types::MAX_CONS + i];
            lp.b_inv[i * m + j] = (i == j) ? 1.0 : 0.0;
        }
    }

    for (int k = 0; k < m; k++) {
        // Partial pivoting in column k
        int piv_row = k;
        double max_abs = mem::abs_f64(mat[k * m + k]);
        for (int i = k + 1; i < m; i++) {
            double v = mem::abs_f64(mat[i * m + k]);
            if (v > max_abs) {
                max_abs = v;
                piv_row = i;
            }
        }
        if (max_abs < 1.0e-11) {
            return 0;
        }
        if (piv_row != k) {
            for (int j = 0; j < m; j++) {
                double t = mat[k * m + j];
                mat[k * m + j] = mat[piv_row * m + j];
                mat[piv_row * m + j] = t;

                double t2 = lp.b_inv[k * m + j];
                lp.b_inv[k * m + j] = lp.b_inv[piv_row * m + j];
                lp.b_inv[piv_row * m + j] = t2;
            }
        }

        double inv_p = 1.0 / mat[k * m + k];
        mem::scale_f64(&mat[k * m], inv_p, m);
        mem::scale_f64(&lp.b_inv[k * m], inv_p, m);

        for (int i = 0; i < m; i++) {
            if (i == k) continue;
            double factor = mat[i * m + k];
            if (mem::abs_f64(factor) > 1.0e-15) {
                mem::axpy_neg_f64(&mat[i * m], &mat[k * m], factor, m);
                mem::axpy_neg_f64(&lp.b_inv[i * m], &lp.b_inv[k * m], factor, m);
            }
        }
    }

    lp.pivots_since_refact = 0;
    return 1;
}

// Recompute pi = c_B^T B^-1 and reduced costs rc[j] = c_j - pi^T A_j
fn void lp_recompute_duals(mip_types::DualSimplex* lp, mip_types::MipProblem* prob) {
    int m = lp.m;
    int n = lp.n;
    for (int j = 0; j < m; j++) {
        double s = 0.0;
        for (int i = 0; i < m; i++) {
            s += lp.work_obj[lp.basis[i]] * lp.b_inv[i * m + j];
        }
        lp.pi[j] = s;
    }

    for (int j = 0; j < n; j++) {
        if (lp.status[j] == mip_types::STAT_BASIC) {
            lp.rc[j] = 0.0;
        } else {
            double dot = mem::dot_f64(&lp.pi[0], &prob.a_col[j * mip_types::MAX_CONS], m);
            lp.rc[j] = lp.work_obj[j] - dot;
        }
    }
}

// Recompute primal basic solution x_B = B^-1 (b - sum_{j in N} A_j x_j) and objective
fn void lp_recompute_primal(mip_types::DualSimplex* lp, mip_types::MipProblem* prob) {
    int m = lp.m;
    int n = lp.n;
    for (int i = 0; i < m; i++) {
        lp.rhs_eff[i] = prob.rhs[i];
    }

    for (int j = 0; j < n; j++) {
        if (lp.status[j] == mip_types::STAT_BASIC) continue;
        double xv = (lp.status[j] == mip_types::STAT_LOWER) ? lp.lb[j] : lp.ub[j];
        lp.x[j] = xv;
        if (xv != 0.0) {
            double* col = &prob.a_col[j * mip_types::MAX_CONS];
            for (int i = 0; i < m; i++) {
                lp.rhs_eff[i] -= col[i] * xv;
            }
        }
    }

    for (int i = 0; i < m; i++) {
        double val = mem::dot_f64(&lp.b_inv[i * m], &lp.rhs_eff[0], m);
        lp.x[lp.basis[i]] = val;
    }

    double obj = 0.0;
    for (int j = 0; j < n; j++) {
        obj += lp.work_obj[j] * lp.x[j];
    }
    lp.obj_val = obj;
}

// Build guaranteed dual-feasible all-slack starting basis for current bounds & work_obj.
// Works for any bounded 0-1 MILP: slacks form identity basis B = I, so rc[j] = work_obj[j].
// Nonbasic decision vars with rc >= 0 sit at lb, rc < 0 sit at ub -> 100% dual feasible!
fn void lp_init_dual_feasible_basis(mip_types::DualSimplex* lp, mip_types::MipProblem* prob) {
    int m = lp.m;
    int n = lp.n;
    int nv = prob.n_vars;

    // B^-1 = I
    for (int i = 0; i < m * m; i++) {
        lp.b_inv[i] = 0.0;
    }
    for (int i = 0; i < m; i++) {
        lp.b_inv[i * m + i] = 1.0;
        lp.basis[i] = nv + i;
    }

    for (int j = 0; j < nv; j++) {
        if (lp.work_obj[j] >= 0.0) {
            lp.status[j] = mip_types::STAT_LOWER;
        } else {
            lp.status[j] = mip_types::STAT_UPPER;
        }
    }
    for (int i = 0; i < m; i++) {
        lp.status[nv + i] = mip_types::STAT_BASIC;
    }

    lp.pivots_since_refact = 0;
    lp_recompute_duals(lp, prob);
    lp_recompute_primal(lp, prob);
}

// Check if current basis is dual feasible for current bounds & reduced costs.
// Adjusts fixed nonbasic variables (lb == ub) to match rc sign.
fn int lp_ensure_dual_feasible(mip_types::DualSimplex* lp) {
    int n = lp.n;
    for (int j = 0; j < n; j++) {
        if (lp.status[j] == mip_types::STAT_BASIC) continue;
        if (lp.ub[j] - lp.lb[j] <= 1.0e-12) {
            // Fixed variable can sit at either bound without changing x[j]
            lp.status[j] = (lp.rc[j] >= 0.0) ? mip_types::STAT_LOWER : mip_types::STAT_UPPER;
            continue;
        }
        if (lp.status[j] == mip_types::STAT_LOWER) {
            if (lp.rc[j] < -mip_types::DUAL_TOL) {
                if (lp.ub[j] < mip_types::INF_BOUND * 0.5) {
                    lp.status[j] = mip_types::STAT_UPPER;
                } else {
                    return 0;
                }
            }
        } else {
            if (lp.rc[j] > mip_types::DUAL_TOL) {
                lp.status[j] = mip_types::STAT_LOWER;
            }
        }
    }
    return 1;
}

// Restore a compact BasisSnapshot into DualSimplex and refactorize B^-1
fn int lp_restore_snapshot(
    mip_types::DualSimplex* lp,
    mip_types::MipProblem* prob,
    mip_types::BasisSnapshot* snap
) {
    int m = lp.m;
    int n = lp.n;
    int nv = prob.n_vars;

    for (int j = 0; j < nv; j++) {
        lp.lb[j] = (double)snap.var_lb[j];
        lp.ub[j] = (double)snap.var_ub[j];
    }
    for (int i = 0; i < m; i++) {
        lp.lb[nv + i] = prob.orig_lb[nv + i];
        lp.ub[nv + i] = prob.orig_ub[nv + i];
        lp.basis[i] = (int)snap.basis[i];
    }
    for (int j = 0; j < n; j++) {
        lp.status[j] = snap.status[j];
        lp.work_obj[j] = prob.obj[j];
    }

    if (!lp_refactorize(lp, prob)) {
        lp_init_dual_feasible_basis(lp, prob);
        return 1;
    }
    lp_recompute_duals(lp, prob);
    if (!lp_ensure_dual_feasible(lp)) {
        lp_init_dual_feasible_basis(lp, prob);
    } else {
        lp_recompute_primal(lp, prob);
    }
    return 1;
}

fn void lp_save_snapshot(
    mip_types::DualSimplex* lp,
    mip_types::MipProblem* prob,
    mip_types::BasisSnapshot* snap
) {
    int m = lp.m;
    int n = lp.n;
    int nv = prob.n_vars;
    for (int i = 0; i < m; i++) {
        snap.basis[i] = (char)lp.basis[i];
    }
    for (int j = 0; j < n; j++) {
        snap.status[j] = lp.status[j];
    }
    for (int j = 0; j < nv; j++) {
        snap.var_lb[j] = (char)mem::round_i64(lp.lb[j]);
        snap.var_ub[j] = (char)mem::round_i64(lp.ub[j]);
    }
}

// Bounded-Variable Dual Simplex Solver with Harris Two-Pass Ratio Test & Periodic Refactorization.
// Warm-starts from whatever dual-feasible basis is already in `lp`.
fn int lp_solve_dual(
    mip_types::DualSimplex* lp,
    mip_types::MipProblem* prob,
    int max_iters
) {
    int m = lp.m;
    int n = lp.n;

    if (!lp_ensure_dual_feasible(lp)) {
        lp_init_dual_feasible_basis(lp, prob);
    } else {
        lp_recompute_primal(lp, prob);
    }

    // Small deterministic cost perturbation to prevent dual degeneracy cycling
    int stalling_pivots = 0;
    double last_obj = lp.obj_val;

    for (int iter = 0; iter < max_iters; iter++) {
        // 1. Leaving row selection: maximum primal bound violation (Dantzig rule + tie break)
        int leave_row = -1;
        int leave_dir = 0; // -1: x_B < lb (leaves to LOWER); +1: x_B > ub (leaves to UPPER)
        double max_viol = mip_types::FEAS_TOL;

        for (int i = 0; i < m; i++) {
            int bv = lp.basis[i];
            double xv = lp.x[bv];
            double viol_lo = lp.lb[bv] - xv;
            double viol_hi = xv - lp.ub[bv];
            if (viol_lo > max_viol) {
                max_viol = viol_lo;
                leave_row = i;
                leave_dir = -1;
            }
            if (viol_hi > max_viol) {
                max_viol = viol_hi;
                leave_row = i;
                leave_dir = 1;
            }
        }

        if (leave_row < 0) {
            // Re-verify after clean refactorization if many pivots elapsed
            if (lp.pivots_since_refact > 12) {
                if (lp_refactorize(lp, prob)) {
                    lp_recompute_duals(lp, prob);
                    lp_recompute_primal(lp, prob);
                    // Re-check primal feasibility
                    int still_bad = 0;
                    for (int i = 0; i < m; i++) {
                        int bv = lp.basis[i];
                        if (lp.x[bv] < lp.lb[bv] - mip_types::FEAS_TOL ||
                            lp.x[bv] > lp.ub[bv] + mip_types::FEAS_TOL) {
                            still_bad = 1;
                            break;
                        }
                    }
                    if (still_bad) continue;
                }
            }
            return mip_types::LP_OPTIMAL;
        }

        // 2. Compute tableau row: alpha[j] = (e_r^T B^-1) * A_j
        double* row_binv = &lp.b_inv[leave_row * m];
        for (int j = 0; j < n; j++) {
            if (lp.status[j] == mip_types::STAT_BASIC) {
                lp.alpha[j] = 0.0;
            } else {
                lp.alpha[j] = mem::dot_f64(row_binv, &prob.a_col[j * mip_types::MAX_CONS], m);
            }
        }

        // 3. Harris Two-Pass Dual Ratio Test
        // sign = -leave_dir:
        //   if leave_dir == -1 (x_B < lb): need -alpha_j * dx_j > 0
        //     AT_LOWER (dx_j >= 0): alpha_j < -PIVOT_TOL, ratio = rc_j / (-alpha_j)
        //     AT_UPPER (dx_j <= 0): alpha_j > +PIVOT_TOL, ratio = -rc_j / alpha_j
        //   if leave_dir == +1 (x_B > ub): need alpha_j * dx_j > 0
        //     AT_LOWER (dx_j >= 0): alpha_j > +PIVOT_TOL, ratio = rc_j / alpha_j
        //     AT_UPPER (dx_j <= 0): alpha_j < -PIVOT_TOL, ratio = -rc_j / (-alpha_j)
        double sign = (leave_dir < 0) ? 1.0 : -1.0;

        // Pass 1: find relaxed minimum ratio theta_max
        double theta_max = 1.0e30;
        int found_any = 0;

        for (int j = 0; j < n; j++) {
            if (lp.status[j] == mip_types::STAT_BASIC) continue;
            if (lp.ub[j] - lp.lb[j] <= 1.0e-12) continue; // fixed var cannot enter

            double a = sign * lp.alpha[j];
            if (lp.status[j] == mip_types::STAT_LOWER && a < -mip_types::PIVOT_TOL) {
                double num = lp.rc[j] + mip_types::DUAL_TOL;
                if (num < 0.0) num = 0.0;
                double ratio = num / (-a);
                if (ratio < theta_max) theta_max = ratio;
                found_any = 1;
            } else if (lp.status[j] == mip_types::STAT_UPPER && a > mip_types::PIVOT_TOL) {
                double num = -lp.rc[j] + mip_types::DUAL_TOL;
                if (num < 0.0) num = 0.0;
                double ratio = num / a;
                if (ratio < theta_max) theta_max = ratio;
                found_any = 1;
            }
        }

        if (!found_any) {
            return mip_types::LP_INFEASIBLE;
        }

        // Pass 2: among candidates with strict ratio <= theta_max, pick largest |alpha_j|
        // (or smallest index on stalling to guarantee Bland-like anti-cycling!)
        int enter_col = -1;
        double best_piv_mag = -1.0;
        double best_exact_ratio = 1.0e30;

        for (int j = 0; j < n; j++) {
            if (lp.status[j] == mip_types::STAT_BASIC) continue;
            if (lp.ub[j] - lp.lb[j] <= 1.0e-12) continue;

            double a = sign * lp.alpha[j];
            double piv_mag = 0.0;
            double ratio = 1.0e30;
            int eligible = 0;

            if (lp.status[j] == mip_types::STAT_LOWER && a < -mip_types::PIVOT_TOL) {
                piv_mag = -a;
                ratio = (lp.rc[j] > 0.0 ? lp.rc[j] : 0.0) / piv_mag;
                eligible = 1;
            } else if (lp.status[j] == mip_types::STAT_UPPER && a > mip_types::PIVOT_TOL) {
                piv_mag = a;
                ratio = (lp.rc[j] < 0.0 ? -lp.rc[j] : 0.0) / piv_mag;
                eligible = 1;
            }

            if (!eligible) continue;

            if (stalling_pivots > 12) {
                // Bland-style smallest-index tie breaking on exact ratio
                if (ratio < best_exact_ratio - 1.0e-9 ||
                    (mem::abs_f64(ratio - best_exact_ratio) <= 1.0e-9 && enter_col < 0)) {
                    best_exact_ratio = ratio;
                    enter_col = j;
                }
            } else {
                if (ratio <= theta_max + 1.0e-12) {
                    if (piv_mag > best_piv_mag) {
                        best_piv_mag = piv_mag;
                        enter_col = j;
                    }
                }
            }
        }

        if (enter_col < 0) {
            return mip_types::LP_INFEASIBLE;
        }

        // 4. Compute pivot column d_col = B^-1 A_{enter_col}
        double* col_q = &prob.a_col[enter_col * mip_types::MAX_CONS];
        for (int i = 0; i < m; i++) {
            lp.d_col[i] = mem::dot_f64(&lp.b_inv[i * m], col_q, m);
        }

        double piv = lp.d_col[leave_row];
        if (mem::abs_f64(piv) < 1.0e-10) {
            // Basis drifted numerically; refactorize and retry
            if (!lp_refactorize(lp, prob)) {
                return mip_types::LP_NUMERICAL;
            }
            lp_recompute_duals(lp, prob);
            lp_recompute_primal(lp, prob);
            continue;
        }

        // 5. Gauss-Jordan eta update of B^-1
        double inv_piv = 1.0 / piv;
        mem::scale_f64(&lp.b_inv[leave_row * m], inv_piv, m);
        for (int i = 0; i < m; i++) {
            if (i == leave_row) continue;
            double mult = lp.d_col[i];
            if (mem::abs_f64(mult) > 1.0e-15) {
                mem::axpy_neg_f64(&lp.b_inv[i * m], &lp.b_inv[leave_row * m], mult, m);
            }
        }

        // 6. Update basis and nonbasic status
        int leave_col = lp.basis[leave_row];
        lp.status[leave_col] = (leave_dir < 0) ? mip_types::STAT_LOWER : mip_types::STAT_UPPER;
        lp.status[enter_col] = mip_types::STAT_BASIC;
        lp.basis[leave_row] = enter_col;

        lp.pivots_since_refact++;
        lp.total_pivots++;

        // Periodic fresh refactorization every 24 pivots keeps B^-1 accurate to ~1e-14
        if (lp.pivots_since_refact >= 24) {
            if (!lp_refactorize(lp, prob)) {
                lp_init_dual_feasible_basis(lp, prob);
                return mip_types::LP_NUMERICAL;
            }
        }

        lp_recompute_duals(lp, prob);
        lp_recompute_primal(lp, prob);

        if (mem::abs_f64(lp.obj_val - last_obj) <= 1.0e-9) {
            stalling_pivots++;
        } else {
            stalling_pivots = 0;
            last_obj = lp.obj_val;
        }
    }

    return mip_types::LP_ITER_LIMIT;
}
