#include "lsm.hpp"
#include <math.h>
#include <string.h>

namespace lsm {

// Deterministic Xoshiro256** PRNG seeded via SplitMix64 (zero host imports, bit-exact)
struct Xoshiro256 {
    uint64_t s[4];

    static inline uint64_t rotl(uint64_t x, int k) {
        return (x << k) | (x >> (64 - k));
    }

    explicit Xoshiro256(uint64_t seed) {
        uint64_t st = seed;
        for (int i = 0; i < 4; ++i) {
            s[i] = glorp_splitmix64(&st);
        }
    }

    inline uint64_t next_u64() {
        const uint64_t result = rotl(s[1] * 5ULL, 7) * 9ULL;
        const uint64_t t = s[1] << 17;
        s[2] ^= s[0];
        s[3] ^= s[1];
        s[1] ^= s[2];
        s[0] ^= s[3];
        s[2] ^= t;
        s[3] = rotl(s[3], 45);
        return result;
    }

    // Open interval (0, 1) for safe Box-Muller log
    inline double next_open01() {
        return (static_cast<double>(next_u64() >> 11) + 0.5) * (1.0 / 9007199254740992.0);
    }
};

// Relaxed-SIMD vectorized exp(x) for 2 f64 lanes using Cody-Waite range reduction
// and degree-11 Horner minimax evaluation via `wasm_f64x2_relaxed_madd` / `nmadd`
// and saturating `wasm_i32x4_trunc_sat_f64x2_zero` (`nontrapping-fptoint`).
v128_t exp_f64x2_relaxed(v128_t x) {
    const v128_t lo_clamp = wasm_f64x2_splat(-700.0);
    const v128_t hi_clamp = wasm_f64x2_splat(700.0);
    v128_t xc = wasm_f64x2_relaxed_min(wasm_f64x2_relaxed_max(x, lo_clamp), hi_clamp);

    const v128_t inv_ln2 = wasm_f64x2_splat(1.4426950408889634);
    v128_t kf = wasm_f64x2_nearest(wasm_f64x2_mul(xc, inv_ln2));
    v128_t ki = wasm_i32x4_trunc_sat_f64x2_zero(kf);

    // Cody-Waite subtraction using relaxed_nmadd
    v128_t r = wasm_f64x2_relaxed_nmadd(kf, wasm_f64x2_splat(0.6931471803691238), xc);
    r = wasm_f64x2_relaxed_nmadd(kf, wasm_f64x2_splat(1.9082149292705877e-10), r);

    v128_t p = wasm_f64x2_splat(2.505210838544172e-8);
    p = wasm_f64x2_relaxed_madd(p, r, wasm_f64x2_splat(2.7557319223985893e-7));
    p = wasm_f64x2_relaxed_madd(p, r, wasm_f64x2_splat(2.755731922398589e-6));
    p = wasm_f64x2_relaxed_madd(p, r, wasm_f64x2_splat(2.48015873015873e-5));
    p = wasm_f64x2_relaxed_madd(p, r, wasm_f64x2_splat(1.984126984126984e-4));
    p = wasm_f64x2_relaxed_madd(p, r, wasm_f64x2_splat(1.388888888888889e-3));
    p = wasm_f64x2_relaxed_madd(p, r, wasm_f64x2_splat(8.333333333333333e-3));
    p = wasm_f64x2_relaxed_madd(p, r, wasm_f64x2_splat(0.041666666666666664));
    p = wasm_f64x2_relaxed_madd(p, r, wasm_f64x2_splat(0.16666666666666666));
    p = wasm_f64x2_relaxed_madd(p, r, wasm_f64x2_splat(0.5));
    p = wasm_f64x2_relaxed_madd(p, r, wasm_f64x2_splat(1.0));
    p = wasm_f64x2_relaxed_madd(p, r, wasm_f64x2_splat(1.0));

    int32_t k0 = wasm_i32x4_extract_lane(ki, 0);
    int32_t k1 = wasm_i32x4_extract_lane(ki, 1);
    int64_t s0 = static_cast<int64_t>(k0 + 1023) << 52;
    int64_t s1 = static_cast<int64_t>(k1 + 1023) << 52;
    v128_t scale = wasm_i64x2_make(s0, s1);
    return wasm_f64x2_mul(p, scale);
}

// Cholesky decomposition L * L^T = corr for symmetric positive-definite correlation matrix.
bool cholesky_factor(int d, const double corr[MAX_ASSETS][MAX_ASSETS], double L[MAX_ASSETS][MAX_ASSETS]) {
    memset(L, 0, sizeof(double) * MAX_ASSETS * MAX_ASSETS);
    for (int i = 0; i < d; ++i) {
        for (int j = 0; j <= i; ++j) {
            double sum = corr[i][j];
            for (int k = 0; k < j; ++k) {
                sum -= L[i][k] * L[j][k];
            }
            if (i == j) {
                if (sum <= 1e-14) return false;
                L[i][j] = sqrt(sum);
            } else {
                L[i][j] = sum / L[j][j];
            }
        }
    }
    return true;
}

// Deterministic polar Box-Muller Gaussian pair (avoids sin/cos trig discrepancies).
static inline void next_gauss_pair(Xoshiro256 &rng, double &z0, double &z1) {
    while (true) {
        double u1 = 2.0 * rng.next_open01() - 1.0;
        double u2 = 2.0 * rng.next_open01() - 1.0;
        double s = u1 * u1 + u2 * u2;
        if (s > 1e-15 && s < 1.0) {
            double f = sqrt(-2.0 * log(s) / s);
            z0 = u1 * f;
            z1 = u2 * f;
            return;
        }
    }
}

// Simulate antithetic correlated multi-asset GBM paths using relaxed-SIMD exp_f64x2.
// Layout: paths[(step * d + asset) * n_paths + p], step in [0..n_steps-1] representing t_1..t_M.
void simulate_correlated_gbm_paths(
    const ContractSpec &spec,
    const double L[MAX_ASSETS][MAX_ASSETS],
    uint64_t seed,
    double *paths
) {
    const int d = spec.n_assets;
    const int M = spec.n_steps;
    const int N = spec.n_paths;
    const int half_N = N / 2;
    const double dt = spec.maturity / static_cast<double>(M);
    const double sqrt_dt = sqrt(dt);

    double drift[MAX_ASSETS];
    double vol_sdt[MAX_ASSETS];
    for (int a = 0; a < d; ++a) {
        drift[a] = (spec.rate - spec.div[a] - 0.5 * spec.vol[a] * spec.vol[a]) * dt;
        vol_sdt[a] = spec.vol[a] * sqrt_dt;
    }

    Xoshiro256 rng(seed);

    // Scratch arrays for independent standard normals per time step & half-batch
    double cur_pos[MAX_ASSETS];
    double cur_neg[MAX_ASSETS];
    double eps[MAX_ASSETS];

    // Simulate pairs of antithetic paths (p, p + half_N) together in f64x2 SIMD lanes!
    for (int p = 0; p < half_N; ++p) {
        for (int a = 0; a < d; ++a) {
            cur_pos[a] = spec.s0[a];
            cur_neg[a] = spec.s0[a];
        }

        for (int step = 0; step < M; ++step) {
            // Draw d independent standard normals using polar Box-Muller
            int idx = 0;
            while (idx + 1 < d) {
                next_gauss_pair(rng, eps[idx], eps[idx + 1]);
                idx += 2;
            }
            if (idx < d) {
                double dummy = 0.0;
                next_gauss_pair(rng, eps[idx], dummy);
            }

            // Correlate via lower-triangular Cholesky L and evolve both (+Z, -Z) lanes via exp_f64x2_relaxed
            for (int a = 0; a < d; ++a) {
                double z_corr = 0.0;
                for (int k = 0; k <= a; ++k) {
                    z_corr += L[a][k] * eps[k];
                }
                double shock = vol_sdt[a] * z_corr;
                v128_t arg = wasm_f64x2_make(drift[a] + shock, drift[a] - shock);
                v128_t mult = exp_f64x2_relaxed(arg);
                v128_t prev = wasm_f64x2_make(cur_pos[a], cur_neg[a]);
                v128_t next = wasm_f64x2_mul(prev, mult);

                cur_pos[a] = wasm_f64x2_extract_lane(next, 0);
                cur_neg[a] = wasm_f64x2_extract_lane(next, 1);

                double *dst = paths + static_cast<size_t>((step * d + a) * N);
                dst[p] = cur_pos[a];
                dst[p + half_N] = cur_neg[a];
            }
        }
    }
}

} // namespace lsm
