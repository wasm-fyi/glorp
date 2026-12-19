#include "cauchy_gko.hpp"

#include <math.h>

namespace glorp_cauchy {

namespace {

static inline double fabs_d(double v) { return v < 0.0 ? -v : v; }

static void simd_accum_scaled(double *dst, const double *src, double scale, int32_t start, int32_t end) {
    v128_t vs = wasm_f64x2_splat(scale);
    int32_t i = start;
    for (; i + 2 <= end; i += 2) {
        v128_t vd = wasm_v128_load(dst + i);
        v128_t vx = wasm_v128_load(src + i);
        wasm_v128_store(dst + i, wasm_f64x2_add(vd, wasm_f64x2_mul(vs, vx)));
    }
    for (; i < end; ++i) {
        dst[i] += scale * src[i];
    }
}

static void simd_sub_scaled(double *dst, const double *factor, double g_pivot, int32_t start, int32_t end) {
    v128_t vg = wasm_f64x2_splat(g_pivot);
    int32_t i = start;
    for (; i + 2 <= end; i += 2) {
        v128_t vd = wasm_v128_load(dst + i);
        v128_t vf = wasm_v128_load(factor + i);
        wasm_v128_store(dst + i, wasm_f64x2_sub(vd, wasm_f64x2_mul(vf, vg)));
    }
    for (; i < end; ++i) {
        dst[i] -= factor[i] * g_pivot;
    }
}

} // namespace

void build_interleaved_cauchy(CauchySystem &sys, int32_t n) {
    sys.n = n;
    sys.alpha = 1;
    sys.x.alloc(static_cast<size_t>(n));
    sys.y.alloc(static_cast<size_t>(n));
    sys.G.alloc(static_cast<size_t>(n));
    sys.B.alloc(static_cast<size_t>(n));

    for (int32_t i = 0; i < n; ++i) {
        double fi = static_cast<double>(i);
        // Alternating well-separated nodes on [-1, 1] -> well-conditioned Cauchy matrix
        sys.x[i] = -1.0 + (2.0 * fi + 0.35) / static_cast<double>(n);
        sys.y[i] = -1.0 + (2.0 * fi + 1.35) / static_cast<double>(n);
        sys.G[i] = 1.0 + 0.25 * sin(0.17 * fi);
        sys.B[i] = 1.0 + 0.20 * cos(0.23 * fi);
    }
}

void build_displacement_cauchy_like(CauchySystem &sys, int32_t n, int32_t alpha) {
    sys.n = n;
    sys.alpha = alpha;
    sys.x.alloc(static_cast<size_t>(n));
    sys.y.alloc(static_cast<size_t>(n));
    sys.G.alloc(static_cast<size_t>(alpha) * n);
    sys.B.alloc(static_cast<size_t>(alpha) * n);

    for (int32_t i = 0; i < n; ++i) {
        double fi = static_cast<double>(i);
        // Interleaved trigonometric / rational Chebyshev-like points
        sys.x[i] = (2.0 * fi + 0.25) / static_cast<double>(n);
        sys.y[i] = (2.0 * fi + 1.25) / static_cast<double>(n);
    }

    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    for (int32_t r = 0; r < alpha; ++r) {
        for (int32_t i = 0; i < n; ++i) {
            double p1 = static_cast<double>(glorp_splitmix64(&rng) & 0xFFFFFFULL) / 16777216.0;
            double p2 = static_cast<double>(glorp_splitmix64(&rng) & 0xFFFFFFULL) / 16777216.0;
            double scale = 1.0 / static_cast<double>(1 + r);
            sys.G[static_cast<size_t>(r) * n + i] = scale * (0.6 * (p1 - 0.5) + sin(0.11 * (r + 1) * i));
            sys.B[static_cast<size_t>(r) * n + i] = scale * (0.6 * (p2 - 0.5) + cos(0.13 * (r + 1) * i));
        }
    }
    // Strengthen rank-0 term so diagonal/near-diagonal entries stay well-conditioned
    for (int32_t i = 0; i < n; ++i) {
        sys.G[i] = 1.5 + 0.25 * sin(0.09 * i);
        sys.B[i] = 1.5 + 0.25 * cos(0.11 * i);
    }
}

void gko_factor_lu(const CauchySystem &sys, CauchyLU &lu) {
    const int32_t n = sys.n;
    const int32_t alpha = sys.alpha;
    lu.n = n;
    lu.ok = false;
    lu.perm.alloc(static_cast<size_t>(n));
    lu.L.alloc(static_cast<size_t>(n) * n);
    lu.U.alloc(static_cast<size_t>(n) * n);

    Array<double> wx(static_cast<size_t>(n));
    Array<double> wy(static_cast<size_t>(n));
    Array<double> wG(static_cast<size_t>(alpha) * n);
    Array<double> wB(static_cast<size_t>(alpha) * n);
    Array<double> col_k(static_cast<size_t>(n));
    Array<double> row_k(static_cast<size_t>(n));
    Array<double> u_scaled(static_cast<size_t>(n));
    Array<double> l_col(static_cast<size_t>(n));

    memcpy(wx.data(), sys.x.data(), static_cast<size_t>(n) * sizeof(double));
    memcpy(wy.data(), sys.y.data(), static_cast<size_t>(n) * sizeof(double));
    memcpy(wG.data(), sys.G.data(), static_cast<size_t>(alpha) * n * sizeof(double));
    memcpy(wB.data(), sys.B.data(), static_cast<size_t>(alpha) * n * sizeof(double));

    for (int32_t i = 0; i < n; ++i) {
        lu.perm[i] = i;
        lu.L[static_cast<size_t>(i) * n + i] = 1.0;
    }

    double max_u = 0.0;
    double max_init = 0.0;

    for (int32_t k = 0; k < n; ++k) {
        // 1. Reconstruct active column k: col_k[i] = (sum_r G[r, i] * B[r, k]) / (x[i] - y[k])
        for (int32_t i = k; i < n; ++i) col_k[i] = 0.0;
        for (int32_t r = 0; r < alpha; ++r) {
            const double *gr = wG.data() + static_cast<size_t>(r) * n;
            double brk = wB[static_cast<size_t>(r) * n + k];
            simd_accum_scaled(col_k.data(), gr, brk, k, n);
        }
        double yk = wy[k];
        int32_t piv = k;
        double best_abs = -1.0;
        for (int32_t i = k; i < n; ++i) {
            double v = col_k[i] / (wx[i] - yk);
            col_k[i] = v;
            double av = fabs_d(v);
            if (k == 0 && av > max_init) max_init = av;
            if (av > best_abs) {
                best_abs = av;
                piv = i;
            }
        }

        if (!(best_abs > 1e-15)) {
            return;
        }

        // 2. Partial pivoting: swap row k and row piv
        if (piv != k) {
            int32_t tp = lu.perm[k];
            lu.perm[k] = lu.perm[piv];
            lu.perm[piv] = tp;

            double tx = wx[k];
            wx[k] = wx[piv];
            wx[piv] = tx;

            double tc = col_k[k];
            col_k[k] = col_k[piv];
            col_k[piv] = tc;

            for (int32_t r = 0; r < alpha; ++r) {
                size_t base = static_cast<size_t>(r) * n;
                double tg = wG[base + k];
                wG[base + k] = wG[base + piv];
                wG[base + piv] = tg;
            }

            // Swap already-computed columns 0..k-1 of L
            double *Lk = lu.L.data() + static_cast<size_t>(k) * n;
            double *Lp = lu.L.data() + static_cast<size_t>(piv) * n;
            for (int32_t j = 0; j < k; ++j) {
                double tl = Lk[j];
                Lk[j] = Lp[j];
                Lp[j] = tl;
            }
        }

        double ukk = col_k[k];
        lu.U[static_cast<size_t>(k) * n + k] = ukk;
        if (fabs_d(ukk) > max_u) max_u = fabs_d(ukk);

        double inv_ukk = 1.0 / ukk;
        for (int32_t i = k + 1; i < n; ++i) {
            double lik = col_k[i] * inv_ukk;
            l_col[i] = lik;
            lu.L[static_cast<size_t>(i) * n + k] = lik;
        }

        if (k + 1 >= n) break;

        // 3. Reconstruct active row k of U: row_k[j] = (sum_r G[r, k] * B[r, j]) / (x[k] - y[j])
        for (int32_t j = k + 1; j < n; ++j) row_k[j] = 0.0;
        for (int32_t r = 0; r < alpha; ++r) {
            const double *br = wB.data() + static_cast<size_t>(r) * n;
            double grk = wG[static_cast<size_t>(r) * n + k];
            simd_accum_scaled(row_k.data(), br, grk, k + 1, n);
        }
        double xk = wx[k];
        double *Uk = lu.U.data() + static_cast<size_t>(k) * n;
        for (int32_t j = k + 1; j < n; ++j) {
            double ukj = row_k[j] / (xk - wy[j]);
            Uk[j] = ukj;
            u_scaled[j] = ukj * inv_ukk;
            if (fabs_d(ukj) > max_u) max_u = fabs_d(ukj);
        }

        // 4. O(n * alpha) GKO displacement generator update using SIMD128:
        //    G[r, i] -= L[i, k] * G[r, k]
        //    B[r, j] -= (U[k, j] / U[k, k]) * B[r, k]
        for (int32_t r = 0; r < alpha; ++r) {
            double *gr = wG.data() + static_cast<size_t>(r) * n;
            double *br = wB.data() + static_cast<size_t>(r) * n;
            simd_sub_scaled(gr, l_col.data(), gr[k], k + 1, n);
            simd_sub_scaled(br, u_scaled.data(), br[k], k + 1, n);
        }
    }

    lu.pivot_growth = (max_init > 0.0) ? (max_u / max_init) : 1.0;
    lu.ok = true;
}

void gko_solve(const CauchyLU &lu, const double *b, double *z) {
    const int32_t n = lu.n;
    Array<double> y(static_cast<size_t>(n));

    // Apply row permutation: y_i = b[perm[i]]
    for (int32_t i = 0; i < n; ++i) {
        y[i] = b[lu.perm[i]];
    }

    // Forward substitution: L * y_tmp = P * b (unit diagonal)
    for (int32_t i = 0; i < n; ++i) {
        const double *Li = lu.L.data() + static_cast<size_t>(i) * n;
        v128_t acc = wasm_f64x2_splat(0.0);
        int32_t j = 0;
        for (; j + 2 <= i; j += 2) {
            v128_t vl = wasm_v128_load(Li + j);
            v128_t vy = wasm_v128_load(y.data() + j);
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(vl, vy));
        }
        double s = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        for (; j < i; ++j) s += Li[j] * y[j];
        y[i] -= s;
    }

    // Backward substitution: U * z = y
    for (int32_t i = n - 1; i >= 0; --i) {
        const double *Ui = lu.U.data() + static_cast<size_t>(i) * n;
        double s = y[i];
        int32_t j = i + 1;
        v128_t acc = wasm_f64x2_splat(0.0);
        for (; j + 2 <= n; j += 2) {
            v128_t vu = wasm_v128_load(Ui + j);
            v128_t vz = wasm_v128_load(z + j);
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(vu, vz));
        }
        s -= wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        for (; j < n; ++j) s -= Ui[j] * z[j];
        z[i] = s / Ui[i];
    }
}

double verify_cauchy_residual(const CauchySystem &sys, const double *z, const double *b) {
    const int32_t n = sys.n;
    const int32_t alpha = sys.alpha;
    double max_res = 0.0;
    double max_b = 1e-12;

    for (int32_t i = 0; i < n; ++i) {
        double ab = fabs_d(b[i]);
        if (ab > max_b) max_b = ab;

        double cz = 0.0;
        double xi = sys.x[i];
        for (int32_t j = 0; j < n; ++j) {
            double num = 0.0;
            for (int32_t r = 0; r < alpha; ++r) {
                num += sys.G[static_cast<size_t>(r) * n + i] * sys.B[static_cast<size_t>(r) * n + j];
            }
            cz += (num / (xi - sys.y[j])) * z[j];
        }
        double err = fabs_d(cz - b[i]);
        if (err > max_res) max_res = err;
    }
    return max_res / max_b;
}

} // namespace glorp_cauchy
