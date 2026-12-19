#include "lsm.hpp"
#include <math.h>
#include <string.h>

namespace lsm {

QrWorkspace g_qr_ws = {};

// Evaluate immediate intrinsic payoff for one path at a given time step.
static inline double compute_payoff(const ContractSpec &spec, const double *spot_t) {
    const int d = spec.n_assets;
    if (spec.payoff == PayoffKind::MaxCall) {
        double m = spot_t[0];
        for (int a = 1; a < d; ++a) {
            if (spot_t[a] > m) m = spot_t[a];
        }
        double p = m - spec.strike;
        return p > 0.0 ? p : 0.0;
    } else if (spec.payoff == PayoffKind::MinPut) {
        double m = spot_t[0];
        for (int a = 1; a < d; ++a) {
            if (spot_t[a] < m) m = spot_t[a];
        }
        double p = spec.strike - m;
        return p > 0.0 ? p : 0.0;
    } else {
        double sum = 0.0;
        for (int a = 0; a < d; ++a) sum += spot_t[a];
        double avg = sum / static_cast<double>(d);
        double p = avg - spec.strike;
        return p > 0.0 ? p : 0.0;
    }
}

// Broadie-Glasserman / Longstaff-Schwartz multi-asset weighted Laguerre polynomial basis (p = 10):
// Uses top-2 sorted normalized asset prices x1 = S_(1)/K, x2 = S_(2)/K, and basket mean xb:
//   phi[0..3]: exp(-x1/2) * { L0(x1), L1(x1), L2(x1), L3(x1) }
//   phi[4..6]: exp(-x2/2) * { L0(x2), L1(x2), L2(x2) }
//   phi[7..9]: x1*x2*exp(-(x1+x2)/4), xb*exp(-xb/2), xb^2*exp(-xb/2)
void build_laguerre_basis_row(
    int d,
    const double *spot_t,
    double inv_strike,
    double out_phi[N_BASIS]
) {
    // Extract top-2 order statistics (and sum for basket average)
    double s1 = -1e300;
    double s2 = -1e300;
    double sum = 0.0;
    for (int a = 0; a < d; ++a) {
        double v = spot_t[a];
        sum += v;
        if (v > s1) {
            s2 = s1;
            s1 = v;
        } else if (v > s2) {
            s2 = v;
        }
    }

    double x1 = s1 * inv_strike;
    double x2 = s2 * inv_strike;
    double xb = (sum / static_cast<double>(d)) * inv_strike;

    // Vectorized exponential weights exp(-x1/2) and exp(-x2/2) via relaxed-SIMD
    v128_t w12 = exp_f64x2_relaxed(wasm_f64x2_make(-0.5 * x1, -0.5 * x2));
    double w1 = wasm_f64x2_extract_lane(w12, 0);
    double w2 = wasm_f64x2_extract_lane(w12, 1);

    v128_t wcb = exp_f64x2_relaxed(wasm_f64x2_make(-0.25 * (x1 + x2), -0.5 * xb));
    double wc = wasm_f64x2_extract_lane(wcb, 0);
    double wb = wasm_f64x2_extract_lane(wcb, 1);

    // Weighted Laguerre polynomials for x1:
    // L0 = 1
    // L1 = 1 - x
    // L2 = 1 - 2x + 0.5 x^2
    // L3 = 1 - 3x + 1.5 x^2 - (1/6) x^3
    double x1_2 = x1 * x1;
    double x1_3 = x1_2 * x1;
    out_phi[0] = w1;
    out_phi[1] = w1 * (1.0 - x1);
    out_phi[2] = w1 * (1.0 - 2.0 * x1 + 0.5 * x1_2);
    out_phi[3] = w1 * (1.0 - 3.0 * x1 + 1.5 * x1_2 - (1.0 / 6.0) * x1_3);

    double x2_2 = x2 * x2;
    out_phi[4] = w2;
    out_phi[5] = w2 * (1.0 - x2);
    out_phi[6] = w2 * (1.0 - 2.0 * x2 + 0.5 * x2_2);

    out_phi[7] = wc * x1 * x2;
    out_phi[8] = wb * xb;
    out_phi[9] = wb * xb * xb;
}

// Assemble column-major design matrix X and discounted target vector y for all ITM paths at `step`.
int assemble_itm_design(
    const ContractSpec &spec,
    const double *paths,
    int step,
    const double *cashflow,
    double df_step,
    QrWorkspace &ws
) {
    const int d = spec.n_assets;
    const int N = spec.n_paths;
    const double inv_k = 1.0 / spec.strike;
    double spot_t[MAX_ASSETS];
    double phi[N_BASIS];

    int m = 0;
    for (int p = 0; p < N; ++p) {
        for (int a = 0; a < d; ++a) {
            spot_t[a] = paths[static_cast<size_t>((step * d + a) * N + p)];
        }
        double intr = compute_payoff(spec, spot_t);
        if (intr > 0.0) {
            ws.itm_idx[m] = p;
            ws.intr[m] = intr;
            ws.y[m] = cashflow[p] * df_step;
            ++m;
        }
    }

    if (m == 0) {
        ws.cur_n = 0;
        return 0;
    }

    // Fill column-major design matrix X[col * m + row]
    for (int row = 0; row < m; ++row) {
        int p = ws.itm_idx[row];
        for (int a = 0; a < d; ++a) {
            spot_t[a] = paths[static_cast<size_t>((step * d + a) * N + p)];
        }
        build_laguerre_basis_row(d, spot_t, inv_k, phi);
        for (int c = 0; c < N_BASIS; ++c) {
            ws.X[static_cast<size_t>(c) * static_cast<size_t>(m) + static_cast<size_t>(row)] = phi[c];
        }
    }

    // Preserve pristine copy via bulk-memory `memcpy` for Ridge fallback if QR throws `$singular_pivot`
    const size_t x_bytes = static_cast<size_t>(N_BASIS) * static_cast<size_t>(m) * sizeof(double);
    const size_t y_bytes = static_cast<size_t>(m) * sizeof(double);
    memcpy(ws.X_orig, ws.X, x_bytes);
    memcpy(ws.y_orig, ws.y, y_bytes);
    ws.cur_n = m;
    ws.cur_p = N_BASIS;
    return m;
}

// Relaxed-SIMD dot product of two contiguous f64 arrays.
static inline double dot_f64x2_relaxed(const double *a, const double *b, int n) {
    v128_t acc0 = wasm_f64x2_splat(0.0);
    v128_t acc1 = wasm_f64x2_splat(0.0);
    int i = 0;
    for (; i + 3 < n; i += 4) {
        acc0 = wasm_f64x2_relaxed_madd(wasm_v128_load(a + i), wasm_v128_load(b + i), acc0);
        acc1 = wasm_f64x2_relaxed_madd(wasm_v128_load(a + i + 2), wasm_v128_load(b + i + 2), acc1);
    }
    v128_t acc = wasm_f64x2_add(acc0, acc1);
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; ++i) {
        sum += a[i] * b[i];
    }
    return sum;
}

// Relaxed-SIMD axpy: dst[i] -= alpha * v[i] (Householder reflector update).
static inline void axpy_neg_f64x2_relaxed(double *dst, const double *v, double alpha, int n) {
    v128_t va = wasm_f64x2_splat(alpha);
    int i = 0;
    for (; i + 3 < n; i += 4) {
        v128_t d0 = wasm_v128_load(dst + i);
        v128_t d1 = wasm_v128_load(dst + i + 2);
        d0 = wasm_f64x2_relaxed_nmadd(va, wasm_v128_load(v + i), d0);
        d1 = wasm_f64x2_relaxed_nmadd(va, wasm_v128_load(v + i + 2), d1);
        wasm_v128_store(dst + i, d0);
        wasm_v128_store(dst + i + 2, d1);
    }
    for (; i < n; ++i) {
        dst[i] -= alpha * v[i];
    }
}

double eval_continuation_simd(const double phi[N_BASIS], const double beta[N_BASIS]) {
    v128_t acc = wasm_f64x2_splat(0.0);
    for (int i = 0; i < N_BASIS; i += 2) {
        acc = wasm_f64x2_relaxed_madd(wasm_v128_load(phi + i), wasm_v128_load(beta + i), acc);
    }
    return wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
}

} // namespace lsm

using namespace lsm;

// ---------------------------------------------------------------------------
// Exported Householder QR solver executed inside Wasm 3.0 `try_table` guard.
// Throws Wasm 3.0 `$singular_pivot(col)` if underdetermined or pivot norm < tol.
// ---------------------------------------------------------------------------
extern "C" int32_t cpp_qr_factor_step(int32_t n_itm, int32_t n_basis) {
    if (n_itm < n_basis + 6) {
        // Underdetermined or too few ITM observations -> unwind via Wasm 3.0 exception!
        wat_throw_singular(-1);
    }

    const int m = static_cast<int>(n_itm);
    const int p = static_cast<int>(n_basis);
    double *X = g_qr_ws.X;
    double *y = g_qr_ws.y;
    const double tol = g_qr_ws.pivot_tol;

    // Householder QR factorization in-place on column-major X[col * m + row]
    for (int k = 0; k < p; ++k) {
        double *xk = X + static_cast<size_t>(k) * static_cast<size_t>(m) + k;
        const int len = m - k;

        double norm_sq = dot_f64x2_relaxed(xk, xk, len);
        double norm = sqrt(norm_sq);
        if (!(norm > tol)) {
            // Rank-deficient / ill-conditioned column pivot -> throw Wasm 3.0 exception!
            wat_throw_singular(k);
        }

        double x0 = xk[0];
        double r_kk = (x0 >= 0.0) ? -norm : norm;
        double v0 = x0 - r_kk;
        double v_norm_sq = norm_sq - x0 * x0 + v0 * v0;
        if (!(v_norm_sq > 1e-28)) {
            wat_throw_singular(k);
        }

        double tau = 2.0 / v_norm_sq;
        xk[0] = v0; // xk[0..len-1] now holds Householder vector v

        // Reflect trailing columns j = k+1 .. p-1 using relaxed-SIMD
        for (int j = k + 1; j < p; ++j) {
            double *xj = X + static_cast<size_t>(j) * static_cast<size_t>(m) + k;
            double dot = dot_f64x2_relaxed(xk, xj, len);
            axpy_neg_f64x2_relaxed(xj, xk, tau * dot, len);
        }

        // Reflect RHS vector y[k..m-1]
        double *yk = y + k;
        double ydot = dot_f64x2_relaxed(xk, yk, len);
        axpy_neg_f64x2_relaxed(yk, xk, tau * ydot, len);

        // Store diagonal R_kk
        xk[0] = r_kk;
    }

    // Back-substitution for upper-triangular R * beta = (Q^T y)[0..p-1]
    double *beta = g_qr_ws.beta;
    for (int k = p - 1; k >= 0; --k) {
        double sum = y[k];
        for (int j = k + 1; j < p; ++j) {
            sum -= X[static_cast<size_t>(j) * static_cast<size_t>(m) + static_cast<size_t>(k)] * beta[j];
        }
        double diag = X[static_cast<size_t>(k) * static_cast<size_t>(m) + static_cast<size_t>(k)];
        if (fabs(diag) < tol) {
            wat_throw_singular(k);
        }
        beta[k] = sum / diag;
    }

    return 0;
}

// ---------------------------------------------------------------------------
// Exported Tikhonov Ridge fallback invoked when `try_table` catches `$singular_pivot`.
// Solves (X^T X + lambda * I) beta = X^T y via Cholesky factorization.
// ---------------------------------------------------------------------------
extern "C" int32_t cpp_ridge_fallback(int32_t n_itm, int32_t n_basis, int32_t failed_col) {
    const int m = static_cast<int>(n_itm);
    const int p = static_cast<int>(n_basis);
    const double *X = g_qr_ws.X_orig;
    const double *y = g_qr_ws.y_orig;
    double *beta = g_qr_ws.beta;

    memset(beta, 0, sizeof(double) * static_cast<size_t>(p));
    if (m <= 0) return 1;

    // Adaptive regularization ridge penalty based on sample count & failed column
    const double ridge = (failed_col < 0) ? 1e-2 : 1e-4;
    double G[N_BASIS][N_BASIS];
    double rhs[N_BASIS];
    double L[N_BASIS][N_BASIS];

    for (int i = 0; i < p; ++i) {
        const double *xi = X + static_cast<size_t>(i) * static_cast<size_t>(m);
        rhs[i] = dot_f64x2_relaxed(xi, y, m);
        for (int j = 0; j <= i; ++j) {
            const double *xj = X + static_cast<size_t>(j) * static_cast<size_t>(m);
            double v = dot_f64x2_relaxed(xi, xj, m);
            if (i == j) v += ridge * static_cast<double>(m > 0 ? m : 1);
            G[i][j] = v;
            G[j][i] = v;
        }
    }

    // Cholesky solve L * L^T * beta = rhs
    memset(L, 0, sizeof(L));
    for (int i = 0; i < p; ++i) {
        for (int j = 0; j <= i; ++j) {
            double s = G[i][j];
            for (int k = 0; k < j; ++k) s -= L[i][k] * L[j][k];
            if (i == j) {
                L[i][j] = sqrt(s > 1e-18 ? s : 1e-18);
            } else {
                L[i][j] = s / L[j][j];
            }
        }
    }

    double z[N_BASIS];
    for (int i = 0; i < p; ++i) {
        double s = rhs[i];
        for (int k = 0; k < i; ++k) s -= L[i][k] * z[k];
        z[i] = s / L[i][i];
    }
    for (int i = p - 1; i >= 0; --i) {
        double s = z[i];
        for (int k = i + 1; k < p; ++k) s -= L[k][i] * beta[k];
        beta[i] = s / L[i][i];
    }

    return 1; // Signal to caller that exception-caught Ridge fallback was used
}
