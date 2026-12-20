#include "glorp_shim.h"
#include "sobol_simd.hpp"
#include "cholesky.hpp"
#include "var_engine.hpp"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

using namespace glorp::qmc;

static inline uint64_t hash_quantized(uint64_t seed, double v, double scale) {
    double s = v * scale;
    if (s > 9.0e17) s = 9.0e17;
    if (s < -9.0e17) s = -9.0e17;
    int64_t q = static_cast<int64_t>(s >= 0.0 ? s + 0.5 : s - 0.5);
    return XXH64(&q, sizeof(q), seed);
}

static uint64_t verify_kat(const SobolTable &sobol) {
    // 1. Verify Cholesky decomposition accuracy on both Normal and Crisis regimes
    CholeskyMatrix chol;
    build_asset_correlation(false, chol);
    if (!factorize_cholesky(chol) || chol.max_recon_err > 1.0e-10) {
        return 0xDEAD0011ULL;
    }

    // 2. Verify Sobol + SIMD Box-Muller + Cholesky empirical mean & unit variance
    uint32_t state[SOBOL_DIMS];
    memset(state, 0, sizeof(state));
    sobol_step_gray(sobol, 1u, state);

    alignas(16) float z_buf[NUM_ASSETS * 4];
    alignas(16) float x_buf[NUM_ASSETS * 4];
    double sum_x0 = 0.0, sum_x0_sq = 0.0, sum_x0_x1 = 0.0;
    const int N_CHK = 4096;
    for (int p = 0; p < N_CHK; p += 4) {
        uint32_t idx = static_cast<uint32_t>(p + 1);
        sobol_box_muller_4x(sobol, idx, state, z_buf);
        correlate_normals_4x(chol, z_buf, x_buf);
        for (int k = 0; k < 4; k++) {
            double x0 = static_cast<double>(x_buf[0 * 4 + k]);
            double x1 = static_cast<double>(x_buf[1 * 4 + k]);
            sum_x0 += x0;
            sum_x0_sq += x0 * x0;
            sum_x0_x1 += x0 * x1;
        }
        sobol_step_gray(sobol, idx + 1u, state);
        sobol_step_gray(sobol, idx + 2u, state);
        sobol_step_gray(sobol, idx + 3u, state);
        if (p + 4 < N_CHK) sobol_step_gray(sobol, idx + 4u, state);
    }
    double mean0 = sum_x0 / N_CHK;
    double var0 = sum_x0_sq / N_CHK - mean0 * mean0;
    double cov01 = sum_x0_x1 / N_CHK;
    if (fabs(mean0) > 0.03) return 0xDEAD0012ULL;
    if (fabs(var0 - 1.0) > 0.05) return 0xDEAD0013ULL;
    if (fabs(cov01 - chol.corr[0][1]) > 0.05) return 0xDEAD0014ULL;

    // 3. Linear single-asset Gaussian VaR sanity check against analytical Phi^-1(0.99) = 2.326348
    PortfolioBook lin_book;
    memset(&lin_book, 0, sizeof(lin_book));
    lin_book.linear_only = true;
    lin_book.delta[0] = 10000000.0f; // $10M US equity
    lin_book.vol_annual[0] = 0.20f;   // 20% annual vol
    VarMetrics vm = run_sobol_var_simulation(sobol, chol, lin_book, 8192, 10);
    double sigma_10d = 10000000.0 * 0.20 * sqrt(10.0 / 252.0);
    double exact_var99 = 2.326348 * sigma_10d;
    if (fabs(vm.var_99 - exact_var99) / exact_var99 > 0.025) {
        return 0xDEAD0015ULL;
    }
    if (vm.cvar_99 < vm.var_99 || vm.var_99 < vm.var_95 || vm.var_95 <= 0.0) {
        return 0xDEAD0016ULL;
    }
    if (fabs(vm.comp_var_sum - vm.cvar_99) / vm.cvar_99 > 0.03) {
        return 0xDEAD0017ULL;
    }

    return 0;
}

static PortfolioBook make_book(int kind) {
    PortfolioBook b;
    memset(&b, 0, sizeof(b));
    static constexpr float BASE_VOL[NUM_ASSETS] = {
        0.18f, 0.24f, 0.20f, 0.25f,
        0.012f, 0.016f, 0.022f,
        0.008f, 0.024f,
        0.085f, 0.105f, 0.095f,
        0.34f, 0.16f, 0.26f,
        0.65f
    };
    for (int i = 0; i < NUM_ASSETS; i++) b.vol_annual[i] = BASE_VOL[i];

    if (kind == 0) {
        // Institutional 60/40 Multi-Asset Endowment Book
        b.linear_only = false;
        float d[NUM_ASSETS] = {
            35.0e6f, 18.0e6f, 15.0e6f, 12.0e6f,
            25.0e6f, 40.0e6f, 18.0e6f,
            22.0e6f, 10.0e6f,
            -8.0e6f, 6.0e6f, -4.0e6f,
            4.0e6f, 9.0e6f, 3.0e6f,
            -2.5e6f
        };
        float g[NUM_ASSETS] = {
            -120.0e6f, -80.0e6f, -45.0e6f, -35.0e6f,
            45.0e6f, 110.0e6f, 80.0e6f,
            -30.0e6f, -40.0e6f,
            0.0f, 0.0f, 0.0f,
            15.0e6f, 25.0e6f, 0.0f,
            12.0e6f
        };
        for (int i = 0; i < NUM_ASSETS; i++) {
            b.delta[i] = d[i];
            b.gamma[i] = g[i];
            b.cross_vega[i] = (i < 4) ? -18.0e6f : 0.0f;
        }
    } else if (kind == 1) {
        // Leveraged Macro / Rates / FX Relative-Value Book
        b.linear_only = false;
        float d[NUM_ASSETS] = {
            14.0e6f, -10.0e6f, 18.0e6f, -12.0e6f,
            -140.0e6f, 165.0e6f, -60.0e6f,
            30.0e6f, -22.0e6f,
            35.0e6f, -42.0e6f, 24.0e6f,
            18.0e6f, -15.0e6f, 12.0e6f,
            1.8e6f
        };
        for (int i = 0; i < NUM_ASSETS; i++) {
            b.delta[i] = d[i];
            b.gamma[i] = (i >= 4 && i <= 6) ? 220.0e6f : -25.0e6f;
            b.cross_vega[i] = (i >= 9 && i <= 11) ? 14.0e6f : 0.0f;
        }
    } else {
        // Short-Gamma Dispersion & Tail-Convexity Options Desk
        b.linear_only = false;
        float d[NUM_ASSETS] = {
            8.0e6f, 12.0e6f, -6.0e6f, 5.0e6f,
            15.0e6f, 20.0e6f, 10.0e6f,
            12.0e6f, 16.0e6f,
            -10.0e6f, 8.0e6f, 5.0e6f,
            -12.0e6f, 14.0e6f, 8.0e6f,
            -6.5e6f
        };
        for (int i = 0; i < NUM_ASSETS; i++) {
            b.delta[i] = d[i];
            b.gamma[i] = (i < 4) ? -420.0e6f : -85.0e6f;
            b.cross_vega[i] = (i < 4) ? -65.0e6f : -10.0e6f;
        }
    }
    return b;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    SobolTable sobol;
    init_sobol_table(sobol);

    uint64_t kat_err = verify_kat(sobol);
    if (kat_err != 0) {
        return kat_err;
    }

    uint64_t h = glorp_fnv1a64_init();

    for (int regime = 0; regime < 2; regime++) {
        CholeskyMatrix chol;
        build_asset_correlation(regime == 1, chol);
        if (!factorize_cholesky(chol)) {
            return 0xDEAD0002ULL;
        }

        for (int b_idx = 0; b_idx < 3; b_idx++) {
            PortfolioBook book = make_book(b_idx);
            int horizon = (b_idx == 2) ? 1 : 10;
            // 16,384 4-lane Sobol QMC paths per book-regime
            VarMetrics vm = run_sobol_var_simulation(sobol, chol, book, 16384, horizon);

            h = hash_quantized(h, vm.var_95, 1.0);
            h = hash_quantized(h, vm.var_99, 1.0);
            h = hash_quantized(h, vm.cvar_95, 1.0);
            h = hash_quantized(h, vm.cvar_99, 1.0);
            h = hash_quantized(h, vm.mean_pnl, 1.0);
            h = hash_quantized(h, vm.std_pnl, 1.0);
            for (int a = 0; a < NUM_ASSETS; a++) {
                h = hash_quantized(h, vm.comp_var[a], 1.0);
            }
        }
    }

    return h;
}
