#include "remez.hpp"
#include "glorp_shim.h"

#include <math.h>
#include <wasm_simd128.h>

namespace remez {

static constexpr int MAX_DEG = 14;
static constexpr int MAX_REF = MAX_DEG + 2;

double ref_exp(double x) { return exp(x); }
double ref_sin(double x) { return sin(x); }
double ref_log1p(double x) { return log(1.0 + x); }

// High-precision Taylor series for erf(x) on [0, 2.5], accurate to ~1e-15.
double ref_erf(double x) {
    const double two_over_sqrt_pi = 1.12837916709551257390;
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int k = 1; k < 48; ++k) {
        term *= -x2 / static_cast<double>(k);
        double add = term / static_cast<double>(2 * k + 1);
        sum += add;
        if (fabs(add) < 1e-16 * fabs(sum)) break;
    }
    return two_over_sqrt_pi * sum;
}

static inline double map_u_to_x(double u, double a, double b) {
    return 0.5 * (a + b) + 0.5 * (b - a) * u;
}

static double eval_cheb(const double* c, int deg, double u) {
    double b_k1 = 0.0;
    double b_k2 = 0.0;
    double two_u = 2.0 * u;
    for (int k = deg; k >= 1; --k) {
        double b_k = two_u * b_k1 - b_k2 + c[k];
        b_k2 = b_k1;
        b_k1 = b_k;
    }
    return u * b_k1 - b_k2 + c[0];
}

// Convert Chebyshev series sum_{k=0}^deg c_k T_k(u) into monomial basis sum_{k=0}^deg m_k u^k.
static void cheb_to_monomial(const double* c, int deg, double* m) {
    double t_prev[MAX_DEG + 1] = {};
    double t_curr[MAX_DEG + 1] = {};
    double t_next[MAX_DEG + 1] = {};
    for (int k = 0; k <= deg; ++k) m[k] = 0.0;

    t_prev[0] = 1.0;
    m[0] += c[0];
    if (deg == 0) return;

    t_curr[1] = 1.0;
    m[1] += c[1];

    for (int k = 2; k <= deg; ++k) {
        t_next[0] = -t_prev[0];
        for (int j = 1; j <= k; ++j) {
            t_next[j] = 2.0 * t_curr[j - 1] - t_prev[j];
        }
        for (int j = 0; j <= k; ++j) {
            m[j] += c[k] * t_next[j];
            t_prev[j] = t_curr[j];
            t_curr[j] = t_next[j];
            t_next[j] = 0.0;
        }
    }
}

// Solve (m x m) linear system A * sol = rhs using partial pivoting.
static bool solve_linear(int m, double A[MAX_REF][MAX_REF], double rhs[MAX_REF], double sol[MAX_REF]) {
    for (int col = 0; col < m; ++col) {
        int piv = col;
        double best = fabs(A[col][col]);
        for (int row = col + 1; row < m; ++row) {
            double v = fabs(A[row][col]);
            if (v > best) {
                best = v;
                piv = row;
            }
        }
        if (best < 1e-18) return false;
        if (piv != col) {
            for (int j = col; j < m; ++j) {
                double tmp = A[col][j];
                A[col][j] = A[piv][j];
                A[piv][j] = tmp;
            }
            double tr = rhs[col];
            rhs[col] = rhs[piv];
            rhs[piv] = tr;
        }
        double inv = 1.0 / A[col][col];
        for (int row = col + 1; row < m; ++row) {
            double f = A[row][col] * inv;
            if (f == 0.0) continue;
            for (int j = col; j < m; ++j) {
                A[row][j] -= f * A[col][j];
            }
            rhs[row] -= f * rhs[col];
        }
    }
    for (int row = m - 1; row >= 0; --row) {
        double s = rhs[row];
        for (int j = row + 1; j < m; ++j) {
            s -= A[row][j] * sol[j];
        }
        sol[row] = s / A[row][row];
    }
    return true;
}

static inline double eval_err(const RemezConfig& cfg, const double* cheb_c, double u) {
    double x = map_u_to_x(u, cfg.a, cfg.b);
    return cfg.fn(x) - eval_cheb(cheb_c, cfg.degree, u);
}

// Golden-section maximization of |r(u)| (with target sign sgn) on [lo, hi].
static double refine_extremum(
    const RemezConfig& cfg, const double* cheb_c, double lo, double hi, double sgn
) {
    const double phi = 0.6180339887498948482;
    double c = hi - phi * (hi - lo);
    double d = lo + phi * (hi - lo);
    double fc = sgn * eval_err(cfg, cheb_c, c);
    double fd = sgn * eval_err(cfg, cheb_c, d);
    for (int it = 0; it < 20; ++it) {
        if (fc < fd) {
            lo = c;
            c = d;
            fc = fd;
            d = lo + phi * (hi - lo);
            fd = sgn * eval_err(cfg, cheb_c, d);
        } else {
            hi = d;
            d = c;
            fd = fc;
            c = hi - phi * (hi - lo);
            fc = sgn * eval_err(cfg, cheb_c, c);
        }
    }
    double mid = 0.5 * (lo + hi);
    double fm = sgn * eval_err(cfg, cheb_c, mid);
    double fl = sgn * eval_err(cfg, cheb_c, lo);
    double fr = sgn * eval_err(cfg, cheb_c, hi);
    if (fl > fm && fl >= fr) return lo;
    if (fr > fm && fr >= fl) return hi;
    return mid;
}

RemezResult fit_minimax(const RemezConfig& cfg) {
    RemezResult res = {};
    res.degree = cfg.degree;
    res.a = cfg.a;
    res.b = cfg.b;

    const int n = cfg.degree;
    const int m = n + 2;

    double u_ref[MAX_REF] = {};
    const double pi = 3.14159265358979323846;
    for (int i = 0; i < m; ++i) {
        u_ref[i] = -cos((pi * static_cast<double>(i)) / static_cast<double>(m - 1));
    }

    double A[MAX_REF][MAX_REF];
    double rhs[MAX_REF];
    double sol[MAX_REF];

    for (int iter = 0; iter < cfg.max_iters; ++iter) {
        res.iters = iter + 1;

        for (int i = 0; i < m; ++i) {
            double u = u_ref[i];
            double t0 = 1.0;
            double t1 = u;
            A[i][0] = t0;
            if (n >= 1) A[i][1] = t1;
            for (int k = 2; k <= n; ++k) {
                double tk = 2.0 * u * t1 - t0;
                A[i][k] = tk;
                t0 = t1;
                t1 = tk;
            }
            A[i][n + 1] = (i & 1) ? -1.0 : 1.0;
            rhs[i] = cfg.fn(map_u_to_x(u, cfg.a, cfg.b));
        }

        if (!solve_linear(m, A, rhs, sol)) break;
        for (int k = 0; k <= n; ++k) res.cheb_coeffs[k] = sol[k];
        res.equiosc_err = fabs(sol[n + 1]);

        // Sample residual on fine grid to locate true extrema and check equioscillation.
        constexpr int GRID = 256;
        double grid_u[GRID + 1];
        double grid_r[GRID + 1];
        double max_abs = 0.0;
        int max_idx = 0;
        for (int j = 0; j <= GRID; ++j) {
            double u = -1.0 + 2.0 * (static_cast<double>(j) / static_cast<double>(GRID));
            grid_u[j] = u;
            double r = eval_err(cfg, res.cheb_coeffs, u);
            grid_r[j] = r;
            double ar = fabs(r);
            if (ar > max_abs) {
                max_abs = ar;
                max_idx = j;
            }
        }

        double min_ref = 1e300;
        for (int i = 0; i < m; ++i) {
            double ar = fabs(eval_err(cfg, res.cheb_coeffs, u_ref[i]));
            if (ar < min_ref) min_ref = ar;
        }
        res.max_err = max_abs;
        res.min_ref_err = min_ref;

        if (max_abs - min_ref <= cfg.tol * max_abs + 1e-15) {
            res.converged = true;
            break;
        }

        // Remez exchange: find bracketed extrema between midpoints of current reference set,
        // then ensure the global max |r| is exchanged in cleanly preserving alternation.
        double next_u[MAX_REF] = {};
        double next_r[MAX_REF] = {};
        double expected_sign = (sol[n + 1] >= 0.0) ? 1.0 : -1.0;

        // Collect all sign-alternating local extrema on the fine grid.
        double cand_u[GRID + 1];
        double cand_r[GRID + 1];
        int cand_cnt = 0;

        // Left boundary
        cand_u[cand_cnt] = -1.0;
        cand_r[cand_cnt] = grid_r[0];
        cand_cnt++;

        for (int j = 1; j < GRID; ++j) {
            double rl = grid_r[j - 1];
            double rc = grid_r[j];
            double rr = grid_r[j + 1];
            bool is_peak = (rc >= rl && rc >= rr && rc > 0.0) || (rc <= rl && rc <= rr && rc < 0.0);
            if (is_peak) {
                double sgn = (rc >= 0.0) ? 1.0 : -1.0;
                double u_opt = refine_extremum(cfg, res.cheb_coeffs, grid_u[j - 1], grid_u[j + 1], sgn);
                double r_opt = eval_err(cfg, res.cheb_coeffs, u_opt);
                if (cand_cnt > 0 && ((r_opt >= 0.0) == (cand_r[cand_cnt - 1] >= 0.0))) {
                    if (fabs(r_opt) > fabs(cand_r[cand_cnt - 1])) {
                        cand_u[cand_cnt - 1] = u_opt;
                        cand_r[cand_cnt - 1] = r_opt;
                    }
                } else {
                    cand_u[cand_cnt] = u_opt;
                    cand_r[cand_cnt] = r_opt;
                    cand_cnt++;
                }
            }
        }

        // Right boundary
        double r_end = grid_r[GRID];
        if (cand_cnt > 0 && ((r_end >= 0.0) == (cand_r[cand_cnt - 1] >= 0.0))) {
            if (fabs(r_end) > fabs(cand_r[cand_cnt - 1])) {
                cand_u[cand_cnt - 1] = 1.0;
                cand_r[cand_cnt - 1] = r_end;
            }
        } else {
            cand_u[cand_cnt] = 1.0;
            cand_r[cand_cnt] = r_end;
            cand_cnt++;
        }

        if (cand_cnt >= m) {
            // Trim weak boundary points if cand_cnt > m until exactly m alternating extrema remain.
            int start = 0;
            int end = cand_cnt - 1;
            while (end - start + 1 > m) {
                if (fabs(cand_r[start]) < fabs(cand_r[end])) {
                    start++;
                } else {
                    end--;
                }
            }
            for (int i = 0; i < m; ++i) {
                next_u[i] = cand_u[start + i];
                next_r[i] = cand_r[start + i];
            }
        } else {
            // Single-point exchange fallback: insert global maximum into existing reference set.
            double u_star = grid_u[max_idx];
            if (max_idx > 0 && max_idx < GRID) {
                double sgn = (grid_r[max_idx] >= 0.0) ? 1.0 : -1.0;
                u_star = refine_extremum(cfg, res.cheb_coeffs, grid_u[max_idx - 1], grid_u[max_idx + 1], sgn);
            }
            double r_star = eval_err(cfg, res.cheb_coeffs, u_star);
            for (int i = 0; i < m; ++i) {
                next_u[i] = u_ref[i];
                next_r[i] = eval_err(cfg, res.cheb_coeffs, u_ref[i]);
            }
            int pos = 0;
            while (pos < m && next_u[pos] < u_star) pos++;
            if (pos == 0) {
                if ((r_star >= 0.0) == (next_r[0] >= 0.0)) {
                    next_u[0] = u_star;
                } else {
                    for (int i = m - 1; i > 0; --i) next_u[i] = next_u[i - 1];
                    next_u[0] = u_star;
                }
            } else if (pos == m) {
                if ((r_star >= 0.0) == (next_r[m - 1] >= 0.0)) {
                    next_u[m - 1] = u_star;
                } else {
                    for (int i = 0; i < m - 1; ++i) next_u[i] = next_u[i + 1];
                    next_u[m - 1] = u_star;
                }
            } else {
                int replace_idx = ((r_star >= 0.0) == (next_r[pos - 1] >= 0.0)) ? (pos - 1) : pos;
                next_u[replace_idx] = u_star;
            }
        }
        (void)expected_sign;

        double max_shift = 0.0;
        for (int i = 0; i < m; ++i) {
            double d = fabs(next_u[i] - u_ref[i]);
            if (d > max_shift) max_shift = d;
            u_ref[i] = next_u[i];
        }
        if (max_shift < 1e-13 && iter > 2) {
            res.converged = true;
            break;
        }
    }

    for (int i = 0; i < m; ++i) res.ref_u[i] = u_ref[i];
    cheb_to_monomial(res.cheb_coeffs, n, res.mono_coeffs);

    // SIMD128 f64x2 Horner evaluation of monomial polynomial across 512 test points.
    constexpr int EVAL_N = 512;
    v128_t sum_sq = wasm_f64x2_splat(0.0);
    for (int j = 0; j < EVAL_N; j += 2) {
        double u0 = -1.0 + 2.0 * (static_cast<double>(j) + 0.5) / static_cast<double>(EVAL_N);
        double u1 = -1.0 + 2.0 * (static_cast<double>(j + 1) + 0.5) / static_cast<double>(EVAL_N);
        v128_t vu = wasm_f64x2_make(u0, u1);
        v128_t vacc = wasm_f64x2_splat(res.mono_coeffs[n]);
        for (int k = n - 1; k >= 0; --k) {
            vacc = wasm_f64x2_add(wasm_f64x2_mul(vacc, vu), wasm_f64x2_splat(res.mono_coeffs[k]));
        }
        double f0 = cfg.fn(map_u_to_x(u0, cfg.a, cfg.b));
        double f1 = cfg.fn(map_u_to_x(u1, cfg.a, cfg.b));
        v128_t vf = wasm_f64x2_make(f0, f1);
        v128_t diff = wasm_f64x2_sub(vf, vacc);
        sum_sq = wasm_f64x2_add(sum_sq, wasm_f64x2_mul(diff, diff));
    }
    double lane0 = wasm_f64x2_extract_lane(sum_sq, 0);
    double lane1 = wasm_f64x2_extract_lane(sum_sq, 1);
    res.simd_rms_err = sqrt((lane0 + lane1) / static_cast<double>(EVAL_N));

    return res;
}

} // namespace remez
