module goldfarb_idnani;
import mem;

const uint MAX_N = 40;
const uint MAX_M = 128;

const int QP_OPTIMAL = 0;
const int QP_INFEASIBLE = 1;
const int QP_NOT_PD = 2;
const int QP_MAX_ITER = 3;

struct QpProblem {
    uint n;
    uint m;
    uint m_eq;
    // Column-major G (n x n), a (n), column-major C (n x m), b (m)
    double[MAX_N * MAX_N] g;
    double[MAX_N] a;
    double[MAX_N * MAX_M] c;
    double[MAX_M] b;
}

struct QpSolution {
    int status;
    double[MAX_N] x;
    double[MAX_N] u;
    int[MAX_N] active;
    uint active_count;
    double obj_val;
    uint iterations;
    uint drops;
    double max_primal_viol;
    double max_stat_res;
}

struct SolverWork {
    // Column-major J = L^-T Q (n x n) and R (n x n)
    double[MAX_N * MAX_N] jmat;
    double[MAX_N * MAX_N] rmat;
    double[MAX_N * MAX_N] lmat;
    double[MAX_N] d;
    double[MAX_N] z;
    double[MAX_N] r;
    bool[MAX_M] in_active;
}

SolverWork g_work;

fn void reset_problem(QpProblem* prob, uint n, uint m, uint m_eq) {
    prob.n = n;
    prob.m = m;
    prob.m_eq = m_eq;
    mem::memset(&prob.g[0], 0, (usz)(n * n) * 8);
    mem::memset(&prob.a[0], 0, (usz)n * 8);
    mem::memset(&prob.c[0], 0, (usz)(n * m) * 8);
    mem::memset(&prob.b[0], 0, (usz)m * 8);
}

// Cholesky G = L * L^T (column-major storage: L[i + j * n])
fn bool cholesky_and_inv_t(QpProblem* prob, SolverWork* w) {
    uint n = prob.n;
    mem::memset(&w.lmat[0], 0, (usz)(n * n) * 8);
    mem::memset(&w.jmat[0], 0, (usz)(n * n) * 8);

    for (uint j = 0; j < n; j++) {
        double sum = prob.g[j + j * n];
        for (uint k = 0; k < j; k++) {
            double ljk = w.lmat[j + k * n];
            sum -= ljk * ljk;
        }
        if (sum <= 1e-14) return false;
        double diag = mem::sqrt_f64(sum);
        w.lmat[j + j * n] = diag;
        double inv_diag = 1.0 / diag;

        for (uint i = j + 1; i < n; i++) {
            double s = prob.g[i + j * n];
            for (uint k = 0; k < j; k++) {
                s -= w.lmat[i + k * n] * w.lmat[j + k * n];
            }
            w.lmat[i + j * n] = s * inv_diag;
        }
    }

    // Compute L^-1 row-by-row, store its transpose J = L^-T column-by-column
    // Since J_col_j = (L^-1)_row_j^T: solve L^T * col = e_j or forward-solve L * row = e_i
    for (uint col = 0; col < n; col++) {
        // Solve L * y = e_col -> y[i] is L^-1[i, col] = J[col, i]
        for (uint i = col; i < n; i++) {
            double s = (i == col) ? 1.0 : 0.0;
            for (uint k = col; k < i; k++) {
                s -= w.lmat[i + k * n] * w.jmat[col + k * n];
            }
            w.jmat[col + i * n] = s / w.lmat[i + i * n];
        }
    }
    return true;
}

fn void compute_d(SolverWork* w, uint n, double* n_plus) {
    // d = J^T * n_plus -> d[k] = dot(J[:, k], n_plus)
    for (uint k = 0; k < n; k++) {
        w.d[k] = mem::simd_dot(&w.jmat[k * n], n_plus, n);
    }
}

fn void solve_r_back(SolverWork* w, uint n, uint q) {
    // Solve R[0..q, 0..q] * r = d[0..q]
    for (int i = (int)q - 1; i >= 0; i--) {
        double s = w.d[i];
        for (uint k = (uint)i + 1; k < q; k++) {
            s -= w.rmat[(uint)i + k * n] * w.r[k];
        }
        double diag = w.rmat[(uint)i + (uint)i * n];
        w.r[i] = mem::abs_f64(diag) > 1e-15 ? (s / diag) : 0.0;
    }
}

fn void add_constraint_qr(SolverWork* w, uint n, uint* q_ptr) {
    uint q = *q_ptr;
    // Zero out d[q+1 .. n-1] via Givens rotations from bottom (n-1) up to q+1
    for (int k = (int)n - 1; k > (int)q; k--) {
        double a = w.d[k - 1];
        double b = w.d[k];
        if (mem::abs_f64(b) <= 1e-16) continue;
        double r = mem::hypot_f64(a, b);
        double c = a / r;
        double s = b / r;
        w.d[k - 1] = r;
        w.d[k] = 0.0;
        // Apply same rotation to columns k-1 and k of J
        mem::simd_givens_apply_cols(&w.jmat[(uint)(k - 1) * n], &w.jmat[(uint)k * n], c, s, n);
    }
    // Store d[0..q] into column q of R
    for (uint i = 0; i <= q; i++) {
        w.rmat[i + q * n] = w.d[i];
    }
    for (uint i = q + 1; i < n; i++) {
        w.rmat[i + q * n] = 0.0;
    }
    *q_ptr = q + 1;
}

fn void delete_constraint_qr(SolverWork* w, QpSolution* sol, uint n, uint l, uint* q_ptr) {
    uint q = *q_ptr;
    int dropped_id = sol.active[l];
    w.in_active[dropped_id] = false;

    // Shift active set, u, and columns of R left from l+1 .. q-1
    for (uint k = l; k + 1 < q; k++) {
        sol.active[k] = sol.active[k + 1];
        sol.u[k] = sol.u[k + 1];
        for (uint i = 0; i <= k + 1; i++) {
            w.rmat[i + k * n] = w.rmat[i + (k + 1) * n];
        }
    }
    *q_ptr = q - 1;
    uint new_q = *q_ptr;

    // Restore upper triangular R by zeroing subdiagonal R[k+1, k] for k = l .. new_q - 1
    for (uint k = l; k < new_q; k++) {
        double a = w.rmat[k + k * n];
        double b = w.rmat[(k + 1) + k * n];
        if (mem::abs_f64(b) <= 1e-16) {
            w.rmat[(k + 1) + k * n] = 0.0;
            continue;
        }
        double r = mem::hypot_f64(a, b);
        double c = a / r;
        double s = b / r;
        w.rmat[k + k * n] = r;
        w.rmat[(k + 1) + k * n] = 0.0;
        // Apply row rotation to remaining columns j = k+1 .. new_q-1 of R
        for (uint j = k + 1; j < new_q; j++) {
            double r0 = w.rmat[k + j * n];
            double r1 = w.rmat[(k + 1) + j * n];
            w.rmat[k + j * n] = c * r0 + s * r1;
            w.rmat[(k + 1) + j * n] = -s * r0 + c * r1;
        }
        // Apply matching column rotation to columns k and k+1 of J
        mem::simd_givens_apply_cols(&w.jmat[k * n], &w.jmat[(k + 1) * n], c, s, n);
    }
    sol.drops++;
}

fn void solve_qp(QpProblem* prob, QpSolution* sol) {
    uint n = prob.n;
    uint m = prob.m;
    SolverWork* w = &g_work;

    *sol = {};
    mem::memset(&w.rmat[0], 0, (usz)(n * n) * 8);
    mem::memset(&w.in_active[0], 0, (usz)m);

    if (!cholesky_and_inv_t(prob, w)) {
        sol.status = QP_NOT_PD;
        return;
    }

    // Unconstrained optimum: x = -G^-1 a = -J (J^T a)
    // First compute tmp = J^T * a stored in w.d
    compute_d(w, n, &prob.a[0]);
    for (uint i = 0; i < n; i++) sol.x[i] = 0.0;
    for (uint k = 0; k < n; k++) {
        mem::simd_axpy(&sol.x[0], -w.d[k], &w.jmat[k * n], n);
    }
    sol.obj_val = 0.5 * mem::simd_dot(&prob.a[0], &sol.x[0], n);

    uint q = 0;
    const double EPS = 1e-11;

    // Enforce equality constraints j = 0 .. m_eq - 1 first
    for (uint eq = 0; eq < prob.m_eq; eq++) {
        double* n_plus = &prob.c[eq * n];
        double s_eq = mem::simd_dot(n_plus, &sol.x[0], n) - prob.b[eq];
        compute_d(w, n, n_plus);
        for (uint i = 0; i < n; i++) w.z[i] = 0.0;
        for (uint k = q; k < n; k++) {
            mem::simd_axpy(&w.z[0], w.d[k], &w.jmat[k * n], n);
        }
        double z_norm2 = 0.0;
        for (uint k = q; k < n; k++) z_norm2 += w.d[k] * w.d[k];

        if (z_norm2 <= 1e-22) {
            if (mem::abs_f64(s_eq) > 1e-7) {
                sol.status = QP_INFEASIBLE;
                return;
            }
            continue;
        }
        if (q > 0) solve_r_back(w, n, q);
        double t2 = -s_eq / z_norm2;
        mem::simd_axpy(&sol.x[0], t2, &w.z[0], n);
        sol.obj_val += t2 * z_norm2 * (0.5 * t2);
        for (uint k = 0; k < q; k++) {
            sol.u[k] -= t2 * w.r[k];
        }
        add_constraint_qr(w, n, &q);
        sol.active[q - 1] = (int)eq;
        sol.u[q - 1] = t2;
        w.in_active[eq] = true;
        sol.iterations++;
    }

    // Main Goldfarb-Idnani dual active-set loop for inequality constraints
    uint max_iters = 512;
    while (sol.iterations < max_iters) {
        // Step 1: find most violated inactive inequality constraint
        int p = -1;
        double min_slack = -EPS;
        for (uint j = prob.m_eq; j < m; j++) {
            if (w.in_active[j]) continue;
            double* cj = &prob.c[j * n];
            double slack = mem::simd_dot(cj, &sol.x[0], n) - prob.b[j];
            if (slack < min_slack) {
                min_slack = slack;
                p = (int)j;
            }
        }
        if (p < 0) {
            sol.status = QP_OPTIMAL;
            sol.active_count = q;
            break;
        }

        double u_plus = 0.0;
        double* n_plus = &prob.c[(uint)p * n];

        // Inner loop until constraint p is added or problem is infeasible
        while (true) {
            sol.iterations++;
            if (sol.iterations >= max_iters) {
                sol.status = QP_MAX_ITER;
                sol.active_count = q;
                return;
            }

            compute_d(w, n, n_plus);
            for (uint i = 0; i < n; i++) w.z[i] = 0.0;
            for (uint k = q; k < n; k++) {
                mem::simd_axpy(&w.z[0], w.d[k], &w.jmat[k * n], n);
            }
            if (q > 0) solve_r_back(w, n, q);

            // Step 3: compute partial step t1 and full step t2
            double t1 = 1e300;
            int drop_idx = -1;
            for (uint k = 0; k < q; k++) {
                if ((uint)sol.active[k] < prob.m_eq) continue; // never drop equality constraints
                if (w.r[k] > 1e-13) {
                    double ratio = sol.u[k] / w.r[k];
                    if (ratio < t1) {
                        t1 = ratio;
                        drop_idx = (int)k;
                    }
                }
            }

            double z_norm2 = 0.0;
            for (uint k = q; k < n; k++) z_norm2 += w.d[k] * w.d[k];
            double cur_slack = mem::simd_dot(n_plus, &sol.x[0], n) - prob.b[(uint)p];
            double t2 = (z_norm2 > 1e-22) ? (-cur_slack / z_norm2) : 1e300;
            if (t2 < 0.0) t2 = 0.0;

            double t = t1 < t2 ? t1 : t2;
            if (t > 1e200) {
                sol.status = QP_INFEASIBLE;
                sol.active_count = q;
                return;
            }

            // Update dual multipliers (and primal x if z != 0)
            if (z_norm2 > 1e-22 && t > 0.0) {
                mem::simd_axpy(&sol.x[0], t, &w.z[0], n);
                sol.obj_val += t * z_norm2 * (0.5 * t + u_plus);
            }
            for (uint k = 0; k < q; k++) {
                sol.u[k] -= t * w.r[k];
            }
            u_plus += t;

            if (t2 <= t1 + 1e-14) {
                // Full step: add constraint p to active set
                add_constraint_qr(w, n, &q);
                sol.active[q - 1] = p;
                sol.u[q - 1] = u_plus;
                w.in_active[(uint)p] = true;
                break;
            } else {
                // Partial step: drop blocking constraint drop_idx and continue with p
                delete_constraint_qr(w, sol, n, (uint)drop_idx, &q);
            }
        }
    }

    // Compute exact KKT residuals
    double max_pv = 0.0;
    for (uint j = 0; j < m; j++) {
        double s = mem::simd_dot(&prob.c[j * n], &sol.x[0], n) - prob.b[j];
        if (j < prob.m_eq) {
            max_pv = mem::max_f64(max_pv, mem::abs_f64(s));
        } else if (s < 0.0) {
            max_pv = mem::max_f64(max_pv, -s);
        }
    }
    sol.max_primal_viol = max_pv;

    double max_sr = 0.0;
    for (uint i = 0; i < n; i++) {
        double grad = prob.a[i];
        for (uint j = 0; j < n; j++) {
            grad += prob.g[i + j * n] * sol.x[j];
        }
        for (uint k = 0; k < sol.active_count; k++) {
            uint cid = (uint)sol.active[k];
            grad -= prob.c[i + cid * n] * sol.u[k];
        }
        max_sr = mem::max_f64(max_sr, mem::abs_f64(grad));
    }
    sol.max_stat_res = max_sr;
}
