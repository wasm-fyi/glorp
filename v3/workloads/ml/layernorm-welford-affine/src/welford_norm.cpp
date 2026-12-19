#include "layernorm.hpp"
#include <math.h>
#include <wasm_simd128.h>

// Parallel 4-lane Welford online accumulator merged via Chan's exact pairwise formula
static void welford_stats_single_pass(const float *x, int32_t dim,
                                      float *out_mean, float *out_var) {
    v128_t mean_v = wasm_f32x4_splat(0.0f);
    v128_t m2_v = wasm_f32x4_splat(0.0f);
    int32_t count_lane = 0;

    int32_t i = 0;
    for (; i + 4 <= dim; i += 4) {
        count_lane += 1;
        v128_t vx = wasm_v128_load(&x[i]);
        v128_t delta = wasm_f32x4_sub(vx, mean_v);
        v128_t inv_n = wasm_f32x4_splat(1.0f / (float)count_lane);
        mean_v = wasm_f32x4_relaxed_madd(delta, inv_n, mean_v);
        v128_t delta2 = wasm_f32x4_sub(vx, mean_v);
        m2_v = wasm_f32x4_relaxed_madd(delta, delta2, m2_v);
    }

    // Chan's parallel merge of the 4 lanes
    float mean = 0.0f;
    float m2 = 0.0f;
    int32_t total_n = 0;
    if (count_lane > 0) {
        float ml[4], m2l[4];
        wasm_v128_store(ml, mean_v);
        wasm_v128_store(m2l, m2_v);

        // Merge (0,1) and (2,3), then merge pairs
        float n_a = (float)count_lane;
        float d01 = ml[1] - ml[0];
        float m01 = ml[0] + d01 * 0.5f;
        float m2_01 = m2l[0] + m2l[1] + d01 * d01 * (n_a * 0.5f);

        float d23 = ml[3] - ml[2];
        float m23 = ml[2] + d23 * 0.5f;
        float m2_23 = m2l[2] + m2l[3] + d23 * d23 * (n_a * 0.5f);

        float n_half = 2.0f * n_a;
        float d_all = m23 - m01;
        mean = m01 + d_all * 0.5f;
        m2 = m2_01 + m2_23 + d_all * d_all * (n_half * 0.5f);
        total_n = 4 * count_lane;
    }

    for (; i < dim; i++) {
        total_n += 1;
        float delta = x[i] - mean;
        mean += delta / (float)total_n;
        float delta2 = x[i] - mean;
        m2 += delta * delta2;
    }

    *out_mean = mean;
    *out_var = (total_n > 0) ? (m2 / (float)total_n) : 0.0f;
}

extern "C" int32_t ln_kernel_welford_row(int32_t row_idx, const float *x, float *y,
                                         const float *gamma, const float *beta,
                                         int32_t dim, float eps) {
    if (dim <= 0) {
        ln_throw_bad_row(row_idx);
    }

    float mean = 0.0f, var = 0.0f;
    welford_stats_single_pass(x, dim, &mean, &var);

    // Check degenerate NaN/flat row via Wasm 3.0 exception tag path
    if (!isfinite(var)) {
        ln_throw_bad_row(row_idx);
    }

    float inv_std = 1.0f / sqrtf(var + eps);
    v128_t v_mean = wasm_f32x4_splat(mean);
    v128_t v_inv = wasm_f32x4_splat(inv_std);

    int32_t i = 0;
    for (; i + 4 <= dim; i += 4) {
        v128_t vx = wasm_v128_load(&x[i]);
        v128_t vg = wasm_v128_load(&gamma[i]);
        v128_t vb = wasm_v128_load(&beta[i]);
        v128_t centered = wasm_f32x4_sub(vx, v_mean);
        v128_t normed = wasm_f32x4_mul(centered, v_inv);
        v128_t out_v = wasm_f32x4_relaxed_madd(normed, vg, vb);
        wasm_v128_store(&y[i], out_v);
    }
    for (; i < dim; i++) {
        float normed = (x[i] - mean) * inv_std;
        y[i] = normed * gamma[i] + beta[i];
    }
    return (var < 1e-12f) ? 1 : 0;
}

static uint64_t norm_rows_tail(const float *x, float *y,
                               const float *gamma, const float *beta,
                               int32_t row_idx, int32_t num_rows,
                               int32_t dim, float eps, uint64_t h) {
    if (row_idx >= num_rows) return h;

    const float *xr = &x[(size_t)row_idx * (size_t)dim];
    float *yr = &y[(size_t)row_idx * (size_t)dim];
    int32_t status = ln_run_checked_row(row_idx, xr, yr, gamma, beta, dim, eps);
    h = (h ^ (uint64_t)(uint32_t)status) * 1099511628211ULL;

    __attribute__((musttail))
    return norm_rows_tail(x, y, gamma, beta, row_idx + 1, num_rows, dim, eps, h);
}

void layernorm_welford_batch(const float *x, float *y,
                             const float *gamma, const float *beta,
                             int32_t num_rows, int32_t dim, float eps,
                             uint64_t *stats_hash) {
    *stats_hash = norm_rows_tail(x, y, gamma, beta, 0, num_rows, dim, eps, *stats_hash);
}
