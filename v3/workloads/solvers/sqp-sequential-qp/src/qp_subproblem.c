#include "sqp.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

double sqp_dot(int32_t n, const double *a, const double *b) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; i++) {
        sum += a[i] * b[i];
    }
    return sum;
}

/* Vectorized max absolute value using relaxed_max + relaxed_laneselect */
static double vec_max_abs(int32_t n, const double *v) {
    v128_t vmax = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t x = wasm_f64x2_abs(wasm_v128_load(&v[i]));
        vmax = wasm_f64x2_relaxed_max(vmax, x);
    }
    double m = wasm_f64x2_extract_lane(vmax, 0);
    double m1 = wasm_f64x2_extract_lane(vmax, 1);
    if (m1 > m) m = m1;
    for (; i < n; i++) {
        double ax = fabs(v[i]);
        if (ax > m) m = ax;
    }
    return m;
}

/* Dense symmetric/general linear solve K * sol = rhs with partial pivoting.
 * Returns 1 on success, 0 if numerically singular. */
static int32_t solve_linear_system(int32_t dim, double *K_in, double *rhs_in, double *sol_out) {
    enum { MAX_K = SQP_MAX_N + 1 + SQP_MAX_QP_CON };
    if (dim <= 0 || dim > MAX_K) return 0;

    static double A[MAX_K][MAX_K + 1];
    for (int32_t r = 0; r < dim; r++) {
        for (int32_t c = 0; c < dim; c++) {
            A[r][c] = K_in[r * dim + c];
        }
        A[r][dim] = rhs_in[r];
    }

    for (int32_t col = 0; col < dim; col++) {
        int32_t piv = col;
        double best = fabs(A[col][col]);
        for (int32_t r = col + 1; r < dim; r++) {
            double v = fabs(A[r][col]);
            if (v > best) {
                best = v;
                piv = r;
            }
        }
        if (best < 1e-13) return 0;
        if (piv != col) {
            for (int32_t c = col; c <= dim; c++) {
                double tmp = A[col][c];
                A[col][c] = A[piv][c];
                A[piv][c] = tmp;
            }
        }
        double inv = 1.0 / A[col][col];
        for (int32_t r = col + 1; r < dim; r++) {
            double factor = A[r][col] * inv;
            if (factor == 0.0) continue;
            A[r][col] = 0.0;
            for (int32_t c = col + 1; c <= dim; c++) {
                A[r][c] -= factor * A[col][c];
            }
        }
    }

    for (int32_t r = dim - 1; r >= 0; r--) {
        double s = A[r][dim];
        for (int32_t c = r + 1; c < dim; c++) {
            s -= A[r][c] * sol_out[c];
        }
        sol_out[r] = s / A[r][r];
    }
    return 1;
}

/* Core active-set solver on unified constraint system:
 *   min 0.5 * x^T H x + g^T x
 *   s.t. A[k] . x >= rhs[k]  for k = 0..n_con-1
 *   where the first n_eq constraints are equalities (always active in working set).
 * Assumes x0 is already feasible for all constraints! */
static int32_t active_set_core(
    int32_t nvar,
    int32_t n_eq,
    int32_t n_con,
    const double *H,
    const double *g,
    const double *A,   /* [n_con * nvar] */
    const double *rhs, /* [n_con] */
    double *x,         /* [nvar] input feasible, output optimal */
    double *lam,       /* [n_con] output multipliers */
    int32_t *pivots_out
) {
    enum { MAX_V = SQP_MAX_N + 1, MAX_C = SQP_MAX_QP_CON + 2 };
    uint8_t in_w[MAX_C];
    int32_t w_idx[MAX_C];
    int32_t nw = 0;

    memset(in_w, 0, (size_t)n_con);
    memset(lam, 0, (size_t)n_con * sizeof(double));

    for (int32_t k = 0; k < n_eq; k++) {
        in_w[k] = 1;
        w_idx[nw++] = k;
    }

    double K[(MAX_V + MAX_C) * (MAX_V + MAX_C)];
    double krhs[MAX_V + MAX_C];
    double ksol[MAX_V + MAX_C];
    double p[MAX_V];
    double grad_cur[MAX_V];

    const int32_t max_pivots = 4 * (nvar + n_con + 8);
    int32_t piv_count = 0;

    for (int32_t iter = 0; iter < max_pivots; iter++) {
        /* Compute gradient at current iterate: H * x + g */
        for (int32_t i = 0; i < nvar; i++) {
            grad_cur[i] = g[i] + sqp_dot(nvar, &H[i * nvar], x);
        }

        /* Assemble KKT matrix for current working set W:
         * [ H     -A_W^T ] [ p   ]   [ -grad_cur ]
         * [ A_W    0     ] [ lam ] = [  0        ]
         * Note sign: grad_cur + H p - A_W^T lam = 0 => H p = -grad_cur + A_W^T lam */
        int32_t kdim = nvar + nw;
        memset(K, 0, (size_t)(kdim * kdim) * sizeof(double));
        for (int32_t r = 0; r < nvar; r++) {
            for (int32_t c = 0; c < nvar; c++) {
                K[r * kdim + c] = H[r * nvar + c];
            }
            krhs[r] = -grad_cur[r];
        }
        for (int32_t wi = 0; wi < nw; wi++) {
            int32_t cid = w_idx[wi];
            const double *row = &A[cid * nvar];
            for (int32_t c = 0; c < nvar; c++) {
                K[c * kdim + (nvar + wi)] = -row[c];
                K[(nvar + wi) * kdim + c] = row[c];
            }
            krhs[nvar + wi] = 0.0;
        }

        if (!solve_linear_system(kdim, K, krhs, ksol)) {
            /* Working set became linearly dependent: drop most recent inequality if any */
            if (nw > n_eq) {
                int32_t dropped = w_idx[--nw];
                in_w[dropped] = 0;
                continue;
            }
            *pivots_out += piv_count;
            return 0;
        }

        for (int32_t i = 0; i < nvar; i++) p[i] = ksol[i];

        double p_norm = vec_max_abs(nvar, p);
        if (p_norm < 1e-11) {
            /* Stationary point on W: check inequality multipliers */
            int32_t worst_wi = -1;
            double worst_lam = -1e-10;
            for (int32_t wi = n_eq; wi < nw; wi++) {
                double lv = ksol[nvar + wi];
                if (lv < worst_lam) {
                    worst_lam = lv;
                    worst_wi = wi;
                }
            }
            if (worst_wi < 0) {
                /* Optimal! Record multipliers */
                for (int32_t wi = 0; wi < nw; wi++) {
                    lam[w_idx[wi]] = ksol[nvar + wi];
                }
                *pivots_out += piv_count;
                return 1;
            }
            /* Drop inequality constraint with most negative multiplier */
            int32_t cid_drop = w_idx[worst_wi];
            in_w[cid_drop] = 0;
            for (int32_t wi = worst_wi; wi + 1 < nw; wi++) {
                w_idx[wi] = w_idx[wi + 1];
            }
            nw--;
            piv_count++;
        } else {
            /* Compute maximum feasible step alpha in [0, 1] along direction p */
            double alpha = 1.0;
            int32_t blocking = -1;
            for (int32_t k = n_eq; k < n_con; k++) {
                if (in_w[k]) continue;
                const double *row = &A[k * nvar];
                double ap = sqp_dot(nvar, row, p);
                if (ap < -1e-12) {
                    double slack = sqp_dot(nvar, row, x) - rhs[k];
                    if (slack < 0.0) slack = 0.0;
                    double ratio = -slack / ap;
                    if (ratio < alpha) {
                        alpha = ratio;
                        blocking = k;
                    }
                }
            }
            for (int32_t i = 0; i < nvar; i++) {
                x[i] += alpha * p[i];
            }
            if (blocking >= 0) {
                /* Only add if it keeps working-set size within nvar */
                if (nw < nvar) {
                    in_w[blocking] = 1;
                    w_idx[nw++] = blocking;
                    piv_count++;
                } else {
                    break;
                }
            }
        }
    }

    *pivots_out += piv_count;
    return 1;
}

/* Build unified constraint matrix A * d >= rhs from SQP linearization */
static void build_qp_constraints(
    int32_t n,
    int32_t m_eq,
    int32_t m_total,
    const double *J,
    const double *c,
    const double *dl,
    const double *du,
    double *A_out,
    double *rhs_out
) {
    int32_t n_con = m_total + 2 * n;
    memset(A_out, 0, (size_t)(n_con * n) * sizeof(double));
    for (int32_t k = 0; k < m_total; k++) {
        for (int32_t j = 0; j < n; j++) {
            A_out[k * n + j] = J[k * n + j];
        }
        rhs_out[k] = -c[k];
    }
    (void)m_eq;
    for (int32_t j = 0; j < n; j++) {
        int32_t rl = m_total + j;
        A_out[rl * n + j] = 1.0;
        rhs_out[rl] = dl[j];

        int32_t ru = m_total + n + j;
        A_out[ru * n + j] = -1.0;
        rhs_out[ru] = -du[j];
    }
}

/* Find initial feasible point for A * d >= rhs via Phase-I single-slack QP */
static int32_t find_feasible_start(
    int32_t n,
    int32_t m_eq,
    int32_t n_con,
    const double *A,
    const double *rhs,
    double *d_out,
    int32_t *pivots_out
) {
    /* First try minimum-norm equality projection: d_eq solves [I, A_eq^T; A_eq, 0] */
    memset(d_out, 0, (size_t)n * sizeof(double));
    if (m_eq > 0) {
        int32_t dim = n + m_eq;
        double K[(SQP_MAX_N + SQP_MAX_M) * (SQP_MAX_N + SQP_MAX_M)];
        double krhs[SQP_MAX_N + SQP_MAX_M];
        double ksol[SQP_MAX_N + SQP_MAX_M];
        memset(K, 0, (size_t)(dim * dim) * sizeof(double));
        memset(krhs, 0, (size_t)dim * sizeof(double));
        for (int32_t i = 0; i < n; i++) K[i * dim + i] = 1.0;
        for (int32_t k = 0; k < m_eq; k++) {
            for (int32_t j = 0; j < n; j++) {
                K[j * dim + (n + k)] = A[k * n + j];
                K[(n + k) * dim + j] = A[k * n + j];
            }
            krhs[n + k] = rhs[k];
        }
        if (!solve_linear_system(dim, K, krhs, ksol)) {
            return 0;
        }
        for (int32_t j = 0; j < n; j++) d_out[j] = ksol[j];
    }

    /* Check if d_out already satisfies all inequalities */
    double max_viol = 0.0;
    for (int32_t k = m_eq; k < n_con; k++) {
        double v = rhs[k] - sqp_dot(n, &A[k * n], d_out);
        if (v > max_viol) max_viol = v;
    }
    if (max_viol <= 1e-10) {
        return 1;
    }

    /* Phase-I QP with augmented variable x = [d_0..d_{n-1}, theta]:
     * min 0.5 * 1e-6 * (||d||^2 + theta^2) + theta
     * s.t. A_eq d = rhs_eq, A_ineq d + theta >= rhs_ineq, theta >= 0 */
    int32_t nvar = n + 1;
    int32_t ncon_p1 = n_con + 1;
    double H1[(SQP_MAX_N + 1) * (SQP_MAX_N + 1)];
    double g1[SQP_MAX_N + 1];
    double A1[(SQP_MAX_QP_CON + 1) * (SQP_MAX_N + 1)];
    double rhs1[SQP_MAX_QP_CON + 1];
    double x1[SQP_MAX_N + 1];
    double lam1[SQP_MAX_QP_CON + 1];

    memset(H1, 0, sizeof(H1));
    for (int32_t i = 0; i < nvar; i++) {
        H1[i * nvar + i] = 1e-6;
        g1[i] = 0.0;
    }
    g1[n] = 1.0;

    memset(A1, 0, sizeof(A1));
    for (int32_t k = 0; k < m_eq; k++) {
        for (int32_t j = 0; j < n; j++) A1[k * nvar + j] = A[k * n + j];
        rhs1[k] = rhs[k];
    }
    for (int32_t k = m_eq; k < n_con; k++) {
        for (int32_t j = 0; j < n; j++) A1[k * nvar + j] = A[k * n + j];
        A1[k * nvar + n] = 1.0;
        rhs1[k] = rhs[k];
    }
    A1[n_con * nvar + n] = 1.0;
    rhs1[n_con] = 0.0;

    for (int32_t j = 0; j < n; j++) x1[j] = d_out[j];
    x1[n] = max_viol + 1e-3;

    if (!active_set_core(nvar, m_eq, ncon_p1, H1, g1, A1, rhs1, x1, lam1, pivots_out)) {
        return 0;
    }
    if (x1[n] > 1e-7) {
        return 0;
    }
    for (int32_t j = 0; j < n; j++) d_out[j] = x1[j];
    return 1;
}

int32_t qp_solve_active_set(
    int32_t n,
    int32_t m_eq,
    int32_t m_total,
    const double *H,
    const double *g,
    const double *J,
    const double *c,
    const double *dl,
    const double *du,
    double *d_out,
    double *lam_out,
    int32_t *pivots_out
) {
    int32_t n_con = m_total + 2 * n;
    double A[SQP_MAX_QP_CON * SQP_MAX_N];
    double rhs[SQP_MAX_QP_CON];
    double lam_all[SQP_MAX_QP_CON];

    build_qp_constraints(n, m_eq, m_total, J, c, dl, du, A, rhs);
    if (!find_feasible_start(n, m_eq, n_con, A, rhs, d_out, pivots_out)) {
        return 0;
    }
    if (!active_set_core(n, m_eq, n_con, H, g, A, rhs, d_out, lam_all, pivots_out)) {
        return 0;
    }
    for (int32_t k = 0; k < m_total; k++) {
        lam_out[k] = lam_all[k];
    }
    return 1;
}

/* Elastic trust-region penalty fallback: solves damped penalized least-squares KKT
 * when linearized constraints are inconsistent, guaranteeing a descent direction for phi_1. */
int32_t qp_solve_elastic(
    int32_t n,
    int32_t m_eq,
    int32_t m_total,
    const double *H,
    const double *g,
    const double *J,
    const double *c,
    const double *dl,
    const double *du,
    double penalty_rho,
    double *d_out,
    double *lam_out,
    int32_t *pivots_out
) {
    /* Solve regularized quadratic approximation of violated constraints:
     * min 0.5 d^T (H + rho * sum_{viol} j_k j_k^T) d + (g + rho * sum_{viol} c_k j_k)^T d
     * s.t. dl <= d <= du */
    double H_el[SQP_MAX_N * SQP_MAX_N];
    double g_el[SQP_MAX_N];
    memcpy(H_el, H, (size_t)(n * n) * sizeof(double));
    memcpy(g_el, g, (size_t)n * sizeof(double));

    for (int32_t k = 0; k < m_total; k++) {
        int32_t active = (k < m_eq) || (c[k] < 0.0);
        if (!active) continue;
        const double *jk = &J[k * n];
        for (int32_t r = 0; r < n; r++) {
            g_el[r] += penalty_rho * c[k] * jk[r];
            for (int32_t col = 0; col < n; col++) {
                H_el[r * n + col] += penalty_rho * jk[r] * jk[col];
            }
        }
    }

    int32_t n_con = 2 * n;
    double A_box[2 * SQP_MAX_N * SQP_MAX_N];
    double rhs_box[2 * SQP_MAX_N];
    double lam_box[2 * SQP_MAX_N];
    memset(A_box, 0, (size_t)(n_con * n) * sizeof(double));
    for (int32_t j = 0; j < n; j++) {
        A_box[j * n + j] = 1.0;
        rhs_box[j] = dl[j];
        A_box[(n + j) * n + j] = -1.0;
        rhs_box[n + j] = -du[j];
        d_out[j] = 0.0;
        if (d_out[j] < dl[j]) d_out[j] = dl[j];
        if (d_out[j] > du[j]) d_out[j] = du[j];
    }

    active_set_core(n, 0, n_con, H_el, g_el, A_box, rhs_box, d_out, lam_box, pivots_out);
    for (int32_t k = 0; k < m_total; k++) {
        if (k < m_eq) {
            lam_out[k] = -penalty_rho * (c[k] + sqp_dot(n, &J[k * n], d_out));
        } else {
            double lin = c[k] + sqp_dot(n, &J[k * n], d_out);
            lam_out[k] = (lin < 0.0) ? (-penalty_rho * lin) : 0.0;
        }
    }
    return 1;
}
