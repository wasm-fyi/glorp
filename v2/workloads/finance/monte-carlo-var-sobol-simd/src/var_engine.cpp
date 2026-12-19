#include "var_engine.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace glorp::qmc {

namespace {

// Deterministic radix-11 histogram + tail exact insertion/quicksort for finding VaR & CVaR
static void sort_doubles(double *arr, int lo, int hi) {
    if (lo >= hi) return;
    double pivot = arr[(lo + hi) >> 1];
    int i = lo;
    int j = hi;
    while (i <= j) {
        while (arr[i] < pivot) i++;
        while (arr[j] > pivot) j--;
        if (i <= j) {
            double tmp = arr[i];
            arr[i] = arr[j];
            arr[j] = tmp;
            i++;
            j--;
        }
    }
    if (lo < j) sort_doubles(arr, lo, j);
    if (i < hi) sort_doubles(arr, i, hi);
}

static void quickselect_k(double *arr, int n, int k) {
    int lo = 0;
    int hi = n - 1;
    while (lo < hi) {
        double pivot = arr[(lo + hi) >> 1];
        int i = lo;
        int j = hi;
        while (i <= j) {
            while (arr[i] < pivot) i++;
            while (arr[j] > pivot) j--;
            if (i <= j) {
                double tmp = arr[i];
                arr[i] = arr[j];
                arr[j] = tmp;
                i++;
                j--;
            }
        }
        if (j < k) lo = i;
        if (k < i) hi = j;
    }
}

} // namespace

VarMetrics run_sobol_var_simulation(
    const SobolTable &sobol,
    const CholeskyMatrix &chol,
    const PortfolioBook &book,
    int num_paths,
    int horizon_days) {

    VarMetrics res;
    memset(&res, 0, sizeof(VarMetrics));

    // Ensure num_paths is multiple of 4
    int n_paths = (num_paths + 3) & ~3;
    float *pnl_all = static_cast<float *>(glorp_malloc(static_cast<size_t>(n_paths) * sizeof(float)));
    // Store individual asset P&L contributions in chunks or compute component VaR on tail paths
    // Allocate compact per-path asset losses only for full Euler attribution (16 floats * n_paths = 1 MB for 16k)
    float *comp_all = static_cast<float *>(
        glorp_malloc(static_cast<size_t>(n_paths) * NUM_ASSETS * sizeof(float)));
    double *losses = static_cast<double *>(glorp_malloc(static_cast<size_t>(n_paths) * sizeof(double)));

    const float sqrt_dt = static_cast<float>(sqrt(static_cast<double>(horizon_days) / 252.0));
    alignas(16) float scale_vol[NUM_ASSETS];
    for (int i = 0; i < NUM_ASSETS; i++) {
        scale_vol[i] = book.vol_annual[i] * sqrt_dt;
    }

    uint32_t state[SOBOL_DIMS];
    memset(state, 0, sizeof(state));
    // Start at Sobol index 1 (skipping origin 0)
    sobol_step_gray(sobol, 1u, state);

    alignas(16) float z_buf[NUM_ASSETS * 4];
    alignas(16) float x_buf[NUM_ASSETS * 4];
    const v128_t v_half = wasm_f32x4_splat(0.5f);

    double sum_pnl = 0.0;
    double sum_pnl2 = 0.0;

    for (int p = 0; p < n_paths; p += 4) {
        uint32_t sobol_idx = static_cast<uint32_t>(p + 1);
        sobol_box_muller_4x(sobol, sobol_idx, state, z_buf);
        correlate_normals_4x(chol, z_buf, x_buf);

        v128_t v_vix_shock = wasm_f32x4_mul(
            wasm_v128_load(&x_buf[15 * 4]),
            wasm_f32x4_splat(scale_vol[15]));
        v128_t v_pnl = wasm_f32x4_splat(0.0f);

        for (int a = 0; a < NUM_ASSETS; a++) {
            v128_t v_ret = wasm_f32x4_mul(
                wasm_v128_load(&x_buf[a * 4]),
                wasm_f32x4_splat(scale_vol[a]));
            v128_t v_lin = wasm_f32x4_mul(wasm_f32x4_splat(book.delta[a]), v_ret);
            v128_t v_c = v_lin;
            if (!book.linear_only) {
                v128_t v_r2 = wasm_f32x4_mul(v_ret, v_ret);
                v128_t v_gam = wasm_f32x4_mul(
                    wasm_f32x4_mul(v_half, wasm_f32x4_splat(book.gamma[a])),
                    v_r2);
                v128_t v_xv = wasm_f32x4_mul(
                    wasm_f32x4_splat(book.cross_vega[a]),
                    wasm_f32x4_mul(v_ret, v_vix_shock));
                v_c = wasm_f32x4_add(v_lin, wasm_f32x4_add(v_gam, v_xv));
            }
            v_pnl = wasm_f32x4_add(v_pnl, v_c);

            // Store per-asset contribution for Euler Component VaR
            float c0 = wasm_f32x4_extract_lane(v_c, 0);
            float c1 = wasm_f32x4_extract_lane(v_c, 1);
            float c2 = wasm_f32x4_extract_lane(v_c, 2);
            float c3 = wasm_f32x4_extract_lane(v_c, 3);
            comp_all[(p + 0) * NUM_ASSETS + a] = c0;
            comp_all[(p + 1) * NUM_ASSETS + a] = c1;
            comp_all[(p + 2) * NUM_ASSETS + a] = c2;
            comp_all[(p + 3) * NUM_ASSETS + a] = c3;
        }

        wasm_v128_store(&pnl_all[p], v_pnl);

        for (int k = 0; k < 4; k++) {
            double val = static_cast<double>(pnl_all[p + k]);
            losses[p + k] = -val; // Positive loss = negative P&L
            sum_pnl += val;
            sum_pnl2 += val * val;
        }

        // Advance Sobol state by 4 steps to next batch
        sobol_step_gray(sobol, sobol_idx + 1u, state);
        sobol_step_gray(sobol, sobol_idx + 2u, state);
        sobol_step_gray(sobol, sobol_idx + 3u, state);
        if (p + 4 < n_paths) {
            sobol_step_gray(sobol, sobol_idx + 4u, state);
        }
    }

    double inv_n = 1.0 / static_cast<double>(n_paths);
    res.mean_pnl = sum_pnl * inv_n;
    double var_pnl = sum_pnl2 * inv_n - res.mean_pnl * res.mean_pnl;
    res.std_pnl = (var_pnl > 0.0) ? sqrt(var_pnl) : 0.0;

    // Partition losses for 95% and 99% VaR / CVaR (ascending loss order)
    int idx_95 = static_cast<int>(0.95 * static_cast<double>(n_paths));
    int idx_99 = static_cast<int>(0.99 * static_cast<double>(n_paths));
    if (idx_95 >= n_paths) idx_95 = n_paths - 1;
    if (idx_99 >= n_paths) idx_99 = n_paths - 1;

    quickselect_k(losses, n_paths, idx_95);
    res.var_95 = losses[idx_95];

    sort_doubles(losses, idx_95, n_paths - 1);
    res.var_99 = losses[idx_99];

    double tail95_sum = 0.0;
    int tail95_cnt = n_paths - idx_95;
    for (int i = idx_95; i < n_paths; i++) tail95_sum += losses[i];
    res.cvar_95 = tail95_sum / static_cast<double>(tail95_cnt);

    double tail99_sum = 0.0;
    int tail99_cnt = n_paths - idx_99;
    for (int i = idx_99; i < n_paths; i++) tail99_sum += losses[i];
    res.cvar_99 = tail99_sum / static_cast<double>(tail99_cnt);

    // Component CVaR / VaR Euler attribution over paths exceeding VaR_99
    double comp_sum[NUM_ASSETS];
    memset(comp_sum, 0, sizeof(comp_sum));
    int tail_hits = 0;
    double thresh = res.var_99 - 1.0e-6;
    for (int p = 0; p < n_paths; p++) {
        if (-static_cast<double>(pnl_all[p]) >= thresh) {
            tail_hits++;
            for (int a = 0; a < NUM_ASSETS; a++) {
                comp_sum[a] += -static_cast<double>(comp_all[p * NUM_ASSETS + a]);
            }
        }
    }
    if (tail_hits > 0) {
        double inv_h = 1.0 / static_cast<double>(tail_hits);
        for (int a = 0; a < NUM_ASSETS; a++) {
            res.comp_var[a] = comp_sum[a] * inv_h;
            res.comp_var_sum += res.comp_var[a];
        }
    }

    glorp_free(pnl_all);
    glorp_free(comp_all);
    glorp_free(losses);
    return res;
}

} // namespace glorp::qmc
