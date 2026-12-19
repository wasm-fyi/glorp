#include "amg_types.hpp"

#include <math.h>

namespace glorp_amg {

double vec_dot_simd(const double *a, const double *b, int32_t n) {
    v128_t acc0 = wasm_f64x2_splat(0.0);
    v128_t acc1 = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t a0 = wasm_v128_load(a + i);
        v128_t b0 = wasm_v128_load(b + i);
        v128_t a1 = wasm_v128_load(a + i + 2);
        v128_t b1 = wasm_v128_load(b + i + 2);
        acc0 = wasm_f64x2_add(acc0, wasm_f64x2_mul(a0, b0));
        acc1 = wasm_f64x2_add(acc1, wasm_f64x2_mul(a1, b1));
    }
    acc0 = wasm_f64x2_add(acc0, acc1);
    for (; i + 2 <= n; i += 2) {
        v128_t a0 = wasm_v128_load(a + i);
        v128_t b0 = wasm_v128_load(b + i);
        acc0 = wasm_f64x2_add(acc0, wasm_f64x2_mul(a0, b0));
    }
    double sum = wasm_f64x2_extract_lane(acc0, 0) + wasm_f64x2_extract_lane(acc0, 1);
    for (; i < n; ++i) {
        sum += a[i] * b[i];
    }
    return sum;
}

void vec_axpy_simd(double *y, double alpha, const double *x, int32_t n) {
    v128_t va = wasm_f64x2_splat(alpha);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t y0 = wasm_v128_load(y + i);
        v128_t x0 = wasm_v128_load(x + i);
        v128_t y1 = wasm_v128_load(y + i + 2);
        v128_t x1 = wasm_v128_load(x + i + 2);
        wasm_v128_store(y + i, wasm_f64x2_add(y0, wasm_f64x2_mul(va, x0)));
        wasm_v128_store(y + i + 2, wasm_f64x2_add(y1, wasm_f64x2_mul(va, x1)));
    }
    for (; i + 2 <= n; i += 2) {
        v128_t y0 = wasm_v128_load(y + i);
        v128_t x0 = wasm_v128_load(x + i);
        wasm_v128_store(y + i, wasm_f64x2_add(y0, wasm_f64x2_mul(va, x0)));
    }
    for (; i < n; ++i) {
        y[i] += alpha * x[i];
    }
}

void vec_xpay_simd(double *y, double beta, const double *x, int32_t n) {
    v128_t vb = wasm_f64x2_splat(beta);
    int32_t i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t y0 = wasm_v128_load(y + i);
        v128_t x0 = wasm_v128_load(x + i);
        wasm_v128_store(y + i, wasm_f64x2_add(x0, wasm_f64x2_mul(vb, y0)));
    }
    for (; i < n; ++i) {
        y[i] = x[i] + beta * y[i];
    }
}

void csr_matvec_simd(const CsrMatrix &A, const double *x, double *y) {
    const int32_t n = A.n_rows;
    const int32_t *rp = A.row_ptr.data();
    const int32_t *ci = A.col_idx.data();
    const double *val = A.val.data();

    for (int32_t i = 0; i < n; ++i) {
        int32_t k = rp[i];
        int32_t end = rp[i + 1];
        v128_t acc = wasm_f64x2_splat(0.0);
        for (; k + 2 <= end; k += 2) {
            v128_t a2 = wasm_v128_load(val + k);
            v128_t x2 = wasm_f64x2_make(x[ci[k]], x[ci[k + 1]]);
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(a2, x2));
        }
        double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        for (; k < end; ++k) {
            sum += val[k] * x[ci[k]];
        }
        y[i] = sum;
    }
}

namespace {

static void sgs_forward(const CsrMatrix &A, const double *b, double *x) {
    const int32_t n = A.n_rows;
    const int32_t *rp = A.row_ptr.data();
    const int32_t *ci = A.col_idx.data();
    const double *val = A.val.data();
    const double *diag = A.diag.data();

    for (int32_t i = 0; i < n; ++i) {
        double sum = b[i];
        int32_t k = rp[i];
        int32_t end = rp[i + 1];
        for (; k < end; ++k) {
            int32_t j = ci[k];
            if (j != i) sum -= val[k] * x[j];
        }
        x[i] = sum / diag[i];
    }
}

static void sgs_backward(const CsrMatrix &A, const double *b, double *x) {
    const int32_t n = A.n_rows;
    const int32_t *rp = A.row_ptr.data();
    const int32_t *ci = A.col_idx.data();
    const double *val = A.val.data();
    const double *diag = A.diag.data();

    for (int32_t i = n - 1; i >= 0; --i) {
        double sum = b[i];
        int32_t k = rp[i];
        int32_t end = rp[i + 1];
        for (; k < end; ++k) {
            int32_t j = ci[k];
            if (j != i) sum -= val[k] * x[j];
        }
        x[i] = sum / diag[i];
    }
}

static void solve_dense_cholesky(const double *L, int32_t n, const double *b, double *x) {
    // Forward solve: L y = b (stored in x)
    for (int32_t i = 0; i < n; ++i) {
        const double *row = L + static_cast<size_t>(i) * n;
        double s = b[i] - vec_dot_simd(row, x, i);
        x[i] = s / row[i];
    }
    // Backward solve: L^T x = y
    for (int32_t i = n - 1; i >= 0; --i) {
        double s = x[i];
        for (int32_t k = i + 1; k < n; ++k) {
            s -= L[static_cast<size_t>(k) * n + i] * x[k];
        }
        x[i] = s / L[static_cast<size_t>(i) * n + i];
    }
}

static void v_cycle(AmgHierarchy &H, int32_t lvl, double *x, const double *b) {
    AmgLevel &L = H.levels[lvl];
    const int32_t n = L.A.n_rows;

    if (lvl == H.num_levels - 1) {
        if (H.coarse_ok && H.coarse_n == n) {
            solve_dense_cholesky(H.coarse_chol.data(), n, b, x);
        } else {
            for (int sweep = 0; sweep < 8; ++sweep) {
                sgs_forward(L.A, b, x);
                sgs_backward(L.A, b, x);
            }
        }
        return;
    }

    // Pre-smooth (forward Gauss-Seidel)
    sgs_forward(L.A, b, x);

    // Compute residual r = b - A * x
    csr_matvec_simd(L.A, x, L.work_r.data());
    for (int32_t i = 0; i < n; ++i) {
        L.work_r[i] = b[i] - L.work_r[i];
    }

    // Restrict: b_c = R * r
    AmgLevel &Lc = H.levels[lvl + 1];
    csr_matvec_simd(L.R, L.work_r.data(), Lc.work_b.data());
    Lc.work_x.zero();

    // Coarse grid solve
    v_cycle(H, lvl + 1, Lc.work_x.data(), Lc.work_b.data());

    // Prolongate & correct: x += P * x_c
    csr_matvec_simd(L.P, Lc.work_x.data(), L.work_r.data());
    vec_axpy_simd(x, 1.0, L.work_r.data(), n);

    // Post-smooth (backward Gauss-Seidel for symmetric preconditioner)
    sgs_backward(L.A, b, x);
}

} // namespace

SolveReport solve_amg_pcg(AmgHierarchy &H, const double *b, double *x, int32_t max_iters, double tol) {
    SolveReport rep;
    const CsrMatrix &A = H.levels[0].A;
    const int32_t n = A.n_rows;

    for (int32_t lv = 0; lv < H.num_levels; ++lv) {
        rep.total_nnz += static_cast<uint64_t>(H.levels[lv].A.nnz);
    }

    Buf<double> r(static_cast<size_t>(n));
    Buf<double> z(static_cast<size_t>(n));
    Buf<double> p(static_cast<size_t>(n));
    Buf<double> Ap(static_cast<size_t>(n));

    memset(x, 0, static_cast<size_t>(n) * sizeof(double));
    memcpy(r.data(), b, static_cast<size_t>(n) * sizeof(double));

    double b_norm = sqrt(vec_dot_simd(b, b, n));
    if (b_norm < 1e-30) b_norm = 1.0;
    rep.init_res = b_norm;

    z.zero();
    v_cycle(H, 0, z.data(), r.data());
    memcpy(p.data(), z.data(), static_cast<size_t>(n) * sizeof(double));
    double rz_old = vec_dot_simd(r.data(), z.data(), n);

    int32_t it = 0;
    double r_norm = b_norm;
    for (; it < max_iters; ++it) {
        csr_matvec_simd(A, p.data(), Ap.data());
        double pAp = vec_dot_simd(p.data(), Ap.data(), n);
        if (pAp <= 1e-30) break;

        double alpha = rz_old / pAp;
        vec_axpy_simd(x, alpha, p.data(), n);
        vec_axpy_simd(r.data(), -alpha, Ap.data(), n);

        r_norm = sqrt(vec_dot_simd(r.data(), r.data(), n));
        if (r_norm / b_norm <= tol) {
            ++it;
            break;
        }

        z.zero();
        v_cycle(H, 0, z.data(), r.data());
        double rz_new = vec_dot_simd(r.data(), z.data(), n);
        double beta = (rz_old != 0.0) ? (rz_new / rz_old) : 0.0;
        vec_xpay_simd(p.data(), beta, z.data(), n);
        rz_old = rz_new;
    }

    // Recompute true residual ||b - A x||_2 and A-energy norm sqrt(x^T A x)
    csr_matvec_simd(A, x, Ap.data());
    double true_r2 = 0.0;
    for (int32_t i = 0; i < n; ++i) {
        double d = b[i] - Ap[i];
        true_r2 += d * d;
    }
    rep.iterations = it;
    rep.final_res = sqrt(true_r2);
    rep.rel_res = rep.final_res / b_norm;
    double e2 = vec_dot_simd(x, Ap.data(), n);
    rep.energy_norm = (e2 > 0.0) ? sqrt(e2) : 0.0;
    return rep;
}

} // namespace glorp_amg
