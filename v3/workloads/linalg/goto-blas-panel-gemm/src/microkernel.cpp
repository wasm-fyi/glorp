#include "gemm.hpp"
#include <wasm_simd128.h>

namespace glorp_blas {

void microkernel_4x4_f64_relaxed(
    size_t kc,
    double alpha,
    const double *__restrict__ a_panel,
    const double *__restrict__ b_panel,
    double *__restrict__ C,
    size_t ldc,
    size_t mr_eff,
    size_t nr_eff
) {
    // 4x4 accumulator stored as 8 f64x2 vectors (2 vectors per row of C)
    v128_t c0_lo = wasm_f64x2_splat(0.0);
    v128_t c0_hi = wasm_f64x2_splat(0.0);
    v128_t c1_lo = wasm_f64x2_splat(0.0);
    v128_t c1_hi = wasm_f64x2_splat(0.0);
    v128_t c2_lo = wasm_f64x2_splat(0.0);
    v128_t c2_hi = wasm_f64x2_splat(0.0);
    v128_t c3_lo = wasm_f64x2_splat(0.0);
    v128_t c3_hi = wasm_f64x2_splat(0.0);

    for (size_t p = 0; p < kc; p++) {
        const v128_t b_lo = wasm_v128_load(b_panel);
        const v128_t b_hi = wasm_v128_load(b_panel + 2);

        const v128_t a0 = wasm_f64x2_splat(a_panel[0]);
        const v128_t a1 = wasm_f64x2_splat(a_panel[1]);
        const v128_t a2 = wasm_f64x2_splat(a_panel[2]);
        const v128_t a3 = wasm_f64x2_splat(a_panel[3]);

        c0_lo = wasm_f64x2_relaxed_madd(a0, b_lo, c0_lo);
        c0_hi = wasm_f64x2_relaxed_madd(a0, b_hi, c0_hi);

        c1_lo = wasm_f64x2_relaxed_madd(a1, b_lo, c1_lo);
        c1_hi = wasm_f64x2_relaxed_madd(a1, b_hi, c1_hi);

        c2_lo = wasm_f64x2_relaxed_madd(a2, b_lo, c2_lo);
        c2_hi = wasm_f64x2_relaxed_madd(a2, b_hi, c2_hi);

        c3_lo = wasm_f64x2_relaxed_madd(a3, b_lo, c3_lo);
        c3_hi = wasm_f64x2_relaxed_madd(a3, b_hi, c3_hi);

        a_panel += 4;
        b_panel += 4;
    }

    const v128_t alpha_v = wasm_f64x2_splat(alpha);
    c0_lo = wasm_f64x2_mul(c0_lo, alpha_v);
    c0_hi = wasm_f64x2_mul(c0_hi, alpha_v);
    c1_lo = wasm_f64x2_mul(c1_lo, alpha_v);
    c1_hi = wasm_f64x2_mul(c1_hi, alpha_v);
    c2_lo = wasm_f64x2_mul(c2_lo, alpha_v);
    c2_hi = wasm_f64x2_mul(c2_hi, alpha_v);
    c3_lo = wasm_f64x2_mul(c3_lo, alpha_v);
    c3_hi = wasm_f64x2_mul(c3_hi, alpha_v);

    if (mr_eff == 4 && nr_eff == 4) {
        wasm_v128_store(C + 0 * ldc + 0, wasm_f64x2_add(wasm_v128_load(C + 0 * ldc + 0), c0_lo));
        wasm_v128_store(C + 0 * ldc + 2, wasm_f64x2_add(wasm_v128_load(C + 0 * ldc + 2), c0_hi));
        wasm_v128_store(C + 1 * ldc + 0, wasm_f64x2_add(wasm_v128_load(C + 1 * ldc + 0), c1_lo));
        wasm_v128_store(C + 1 * ldc + 2, wasm_f64x2_add(wasm_v128_load(C + 1 * ldc + 2), c1_hi));
        wasm_v128_store(C + 2 * ldc + 0, wasm_f64x2_add(wasm_v128_load(C + 2 * ldc + 0), c2_lo));
        wasm_v128_store(C + 2 * ldc + 2, wasm_f64x2_add(wasm_v128_load(C + 2 * ldc + 2), c2_hi));
        wasm_v128_store(C + 3 * ldc + 0, wasm_f64x2_add(wasm_v128_load(C + 3 * ldc + 0), c3_lo));
        wasm_v128_store(C + 3 * ldc + 2, wasm_f64x2_add(wasm_v128_load(C + 3 * ldc + 2), c3_hi));
    } else {
        alignas(16) double tmp[4][4];
        wasm_v128_store(&tmp[0][0], c0_lo);
        wasm_v128_store(&tmp[0][2], c0_hi);
        wasm_v128_store(&tmp[1][0], c1_lo);
        wasm_v128_store(&tmp[1][2], c1_hi);
        wasm_v128_store(&tmp[2][0], c2_lo);
        wasm_v128_store(&tmp[2][2], c2_hi);
        wasm_v128_store(&tmp[3][0], c3_lo);
        wasm_v128_store(&tmp[3][2], c3_hi);
        for (size_t i = 0; i < mr_eff; i++) {
            for (size_t j = 0; j < nr_eff; j++) {
                C[i * ldc + j] += tmp[i][j];
            }
        }
    }
}

void microkernel_4x4_f32_relaxed(
    size_t kc,
    float alpha,
    const float *__restrict__ a_panel,
    const float *__restrict__ b_panel,
    float *__restrict__ C,
    size_t ldc,
    size_t mr_eff,
    size_t nr_eff
) {
    v128_t c0 = wasm_f32x4_splat(0.0f);
    v128_t c1 = wasm_f32x4_splat(0.0f);
    v128_t c2 = wasm_f32x4_splat(0.0f);
    v128_t c3 = wasm_f32x4_splat(0.0f);

    for (size_t p = 0; p < kc; p++) {
        const v128_t bv = wasm_v128_load(b_panel);
        c0 = wasm_f32x4_relaxed_madd(wasm_f32x4_splat(a_panel[0]), bv, c0);
        c1 = wasm_f32x4_relaxed_madd(wasm_f32x4_splat(a_panel[1]), bv, c1);
        c2 = wasm_f32x4_relaxed_madd(wasm_f32x4_splat(a_panel[2]), bv, c2);
        c3 = wasm_f32x4_relaxed_madd(wasm_f32x4_splat(a_panel[3]), bv, c3);
        a_panel += 4;
        b_panel += 4;
    }

    const v128_t av = wasm_f32x4_splat(alpha);
    c0 = wasm_f32x4_mul(c0, av);
    c1 = wasm_f32x4_mul(c1, av);
    c2 = wasm_f32x4_mul(c2, av);
    c3 = wasm_f32x4_mul(c3, av);

    if (mr_eff == 4 && nr_eff == 4) {
        wasm_v128_store(C + 0 * ldc, wasm_f32x4_add(wasm_v128_load(C + 0 * ldc), c0));
        wasm_v128_store(C + 1 * ldc, wasm_f32x4_add(wasm_v128_load(C + 1 * ldc), c1));
        wasm_v128_store(C + 2 * ldc, wasm_f32x4_add(wasm_v128_load(C + 2 * ldc), c2));
        wasm_v128_store(C + 3 * ldc, wasm_f32x4_add(wasm_v128_load(C + 3 * ldc), c3));
    } else {
        alignas(16) float tmp[4][4];
        wasm_v128_store(&tmp[0][0], c0);
        wasm_v128_store(&tmp[1][0], c1);
        wasm_v128_store(&tmp[2][0], c2);
        wasm_v128_store(&tmp[3][0], c3);
        for (size_t i = 0; i < mr_eff; i++) {
            for (size_t j = 0; j < nr_eff; j++) {
                C[i * ldc + j] += tmp[i][j];
            }
        }
    }
}

} // namespace glorp_blas
