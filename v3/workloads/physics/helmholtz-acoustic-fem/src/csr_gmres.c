#include "helmholtz.h"

static void csr_matvec(const ComplexCSR *csr, const c64 *x, c64 *y) {
    int n = csr->n;
    for (int r = 0; r < n; r++) {
        c64 sum = c_make(0.0, 0.0);
        int start = csr->row_ptr[r];
        int end = csr->row_ptr[r + 1];
        for (int idx = start; idx < end; idx++) {
            sum = c_add(sum, c_mul(csr->A_val[idx], x[csr->col_idx[idx]]));
        }
        y[r] = sum;
    }
}

int csr_compute_ilu0(ComplexCSR *csr) {
    int n = csr->n;
    for (int i = 0; i < csr->nnz; i++) {
        csr->ilu_val[i] = csr->A_val[i];
    }

    int *col_map = (int *)glorp_malloc(sizeof(int) * (size_t)n);
    for (int i = 0; i < n; i++) col_map[i] = -1;

    int singular_count = 0;
    for (int i = 0; i < n; i++) {
        int r_start = csr->row_ptr[i];
        int r_end = csr->row_ptr[i + 1];
        int d_idx = csr->diag_idx[i];
        for (int p = r_start; p < r_end; p++) col_map[csr->col_idx[p]] = p;

        for (int p = r_start; p < d_idx; p++) {
            int k = csr->col_idx[p];
            c64 diag_k = csr->ilu_val[csr->diag_idx[k]];
            if (c_abs(diag_k) < 1e-14) {
                diag_k = c_make(1e-6, 1e-6);
                singular_count++;
            }
            c64 mult = c_div(csr->ilu_val[p], diag_k);
            csr->ilu_val[p] = mult;

            int k_end = csr->row_ptr[k + 1];
            for (int q = csr->diag_idx[k] + 1; q < k_end; q++) {
                int j = csr->col_idx[q];
                int ij = col_map[j];
                if (ij >= 0) {
                    csr->ilu_val[ij] = c_sub(csr->ilu_val[ij], c_mul(mult, csr->ilu_val[q]));
                }
            }
        }

        if (c_abs(csr->ilu_val[d_idx]) < 1e-14) {
            csr->ilu_val[d_idx] = c_make(1e-6, 1e-6);
            singular_count++;
        }

        for (int p = r_start; p < r_end; p++) col_map[csr->col_idx[p]] = -1;
    }

    glorp_free(col_map);
    return singular_count;
}

static void ilu0_apply(const ComplexCSR *csr, const c64 *rhs, c64 *z) {
    int n = csr->n;
    for (int i = 0; i < n; i++) {
        c64 sum = rhs[i];
        int r_start = csr->row_ptr[i];
        int d_idx = csr->diag_idx[i];
        for (int p = r_start; p < d_idx; p++) {
            sum = c_sub(sum, c_mul(csr->ilu_val[p], z[csr->col_idx[p]]));
        }
        z[i] = sum;
    }
    for (int i = n - 1; i >= 0; i--) {
        c64 sum = z[i];
        int d_idx = csr->diag_idx[i];
        int r_end = csr->row_ptr[i + 1];
        for (int p = d_idx + 1; p < r_end; p++) {
            sum = c_sub(sum, c_mul(csr->ilu_val[p], z[csr->col_idx[p]]));
        }
        z[i] = c_div(sum, csr->ilu_val[d_idx]);
    }
}

static c64 vec_cdot(const c64 *a, const c64 *b, int n) {
    double sr = 0.0, si = 0.0;
    for (int i = 0; i < n; i++) {
        /* conj(a) * b */
        sr += a[i].re * b[i].re + a[i].im * b[i].im;
        si += a[i].re * b[i].im - a[i].im * b[i].re;
    }
    return c_make(sr, si);
}

static double vec_norm2(const c64 *a, int n) {
    double s = 0.0;
    for (int i = 0; i < n; i++) s += c_abs2(a[i]);
    return sqrt(s);
}

int gmres_solve_complex(
    ComplexCSR *csr,
    const c64 *rhs,
    c64 *x_sol,
    int restart_m,
    int max_restarts,
    double tol,
    double *out_rel_res
) {
    int n = csr->n;
    for (int i = 0; i < n; i++) x_sol[i] = c_make(0.0, 0.0);

    double b_norm = vec_norm2(rhs, n);
    if (b_norm < 1e-24) { *out_rel_res = 0.0; return 0; }

    c64 *r = (c64 *)glorp_malloc(sizeof(c64) * (size_t)n);
    c64 *z = (c64 *)glorp_malloc(sizeof(c64) * (size_t)n);
    c64 *w = (c64 *)glorp_malloc(sizeof(c64) * (size_t)n);
    c64 *V = (c64 *)glorp_malloc(sizeof(c64) * (size_t)(restart_m + 1) * (size_t)n);
    c64 *H = (c64 *)glorp_malloc(sizeof(c64) * (size_t)(restart_m + 1) * (size_t)restart_m);
    c64 *cs = (c64 *)glorp_malloc(sizeof(c64) * (size_t)restart_m);
    double *sn = (double *)glorp_malloc(sizeof(double) * (size_t)restart_m);
    c64 *g = (c64 *)glorp_malloc(sizeof(c64) * (size_t)(restart_m + 1));
    c64 *y_coef = (c64 *)glorp_malloc(sizeof(c64) * (size_t)restart_m);

    int total_iters = 0;
    double rel_res = 1.0;

    for (int cycle = 0; cycle < max_restarts; cycle++) {
        csr_matvec(csr, x_sol, w);
        for (int i = 0; i < n; i++) r[i] = c_sub(rhs[i], w[i]);
        double beta = vec_norm2(r, n);
        rel_res = beta / b_norm;
        if (rel_res <= tol) break;

        double inv_beta = 1.0 / beta;
        for (int i = 0; i < n; i++) {
            V[i] = c_make(r[i].re * inv_beta, r[i].im * inv_beta);
        }
        for (int i = 0; i <= restart_m; i++) g[i] = c_make(0.0, 0.0);
        g[0] = c_make(beta, 0.0);

        int m_done = 0;
        for (int j = 0; j < restart_m; j++) {
            total_iters++;
            /* Right-preconditioned GMRES: z = M^-1 V_j, w = A z */
            ilu0_apply(csr, &V[j * n], z);
            csr_matvec(csr, z, w);

            for (int i = 0; i <= j; i++) {
                c64 hij = vec_cdot(&V[i * n], w, n);
                H[i * restart_m + j] = hij;
                for (int k = 0; k < n; k++) {
                    w[k] = c_sub(w[k], c_mul(hij, V[i * n + k]));
                }
            }
            double h_next = vec_norm2(w, n);
            H[(j + 1) * restart_m + j] = c_make(h_next, 0.0);

            int status = helmholtz_guarded_solve_check(h_next, 1e-13, c_abs(g[j]) / b_norm);
            if (status == 0 && h_next > 1e-13) {
                double inv_h = 1.0 / h_next;
                for (int k = 0; k < n; k++) {
                    V[(j + 1) * n + k] = c_make(w[k].re * inv_h, w[k].im * inv_h);
                }
            } else {
                for (int k = 0; k < n; k++) {
                    V[(j + 1) * n + k] = c_make(0.0, 0.0);
                }
            }

            /* Apply previous complex Givens rotations: [conj(c), s; -s, c] */
            for (int i = 0; i < j; i++) {
                c64 h0 = H[i * restart_m + j];
                c64 h1 = H[(i + 1) * restart_m + j];
                H[i * restart_m + j] = c_add(c_mul(c_conj(cs[i]), h0), c_make(sn[i] * h1.re, sn[i] * h1.im));
                H[(i + 1) * restart_m + j] = c_add(c_make(-sn[i] * h0.re, -sn[i] * h0.im), c_mul(cs[i], h1));
            }

            /* Compute new Givens rotation eliminating H[j+1, j] (real >= 0) */
            c64 hjj = H[j * restart_m + j];
            double r_len = sqrt(c_abs2(hjj) + h_next * h_next);
            if (r_len < 1e-24) r_len = 1e-24;
            cs[j] = c_make(hjj.re / r_len, hjj.im / r_len);
            sn[j] = h_next / r_len;

            H[j * restart_m + j] = c_make(r_len, 0.0);
            H[(j + 1) * restart_m + j] = c_make(0.0, 0.0);

            c64 gj = g[j];
            g[j] = c_mul(c_conj(cs[j]), gj);
            g[j + 1] = c_make(-sn[j] * gj.re, -sn[j] * gj.im);

            m_done = j + 1;
            rel_res = c_abs(g[j + 1]) / b_norm;
            if (rel_res <= tol || status == 1) break;
        }

        /* Back-substitution on upper triangular H[0..m_done-1, 0..m_done-1] */
        for (int i = m_done - 1; i >= 0; i--) {
            c64 sum = g[i];
            for (int k = i + 1; k < m_done; k++) {
                sum = c_sub(sum, c_mul(H[i * restart_m + k], y_coef[k]));
            }
            c64 diag = H[i * restart_m + i];
            if (c_abs(diag) < 1e-18) diag = c_make(1e-18, 0.0);
            y_coef[i] = c_div(sum, diag);
        }

        /* Combine w = V * y_coef, then apply right preconditioner z = M^-1 w, x_sol += z */
        for (int k = 0; k < n; k++) w[k] = c_make(0.0, 0.0);
        for (int j = 0; j < m_done; j++) {
            c64 yj = y_coef[j];
            for (int k = 0; k < n; k++) {
                w[k] = c_add(w[k], c_mul(yj, V[j * n + k]));
            }
        }
        ilu0_apply(csr, w, z);
        for (int k = 0; k < n; k++) {
            x_sol[k] = c_add(x_sol[k], z[k]);
        }

        if (rel_res <= tol) break;
    }

    /* Final true residual check */
    csr_matvec(csr, x_sol, w);
    for (int i = 0; i < n; i++) r[i] = c_sub(rhs[i], w[i]);
    rel_res = vec_norm2(r, n) / b_norm;

    glorp_free(y_coef);
    glorp_free(g);
    glorp_free(sn);
    glorp_free(cs);
    glorp_free(H);
    glorp_free(V);
    glorp_free(w);
    glorp_free(z);
    glorp_free(r);

    *out_rel_res = rel_res;
    return total_iters;
}
