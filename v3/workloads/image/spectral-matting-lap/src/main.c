#include "matting.h"

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    /* 1. Synthesize 96x96 composite image, ground-truth matte, and scribble trimap */
    MattingProblem prob;
    matting_build_scene(&prob);

    /* 2. Assemble Levin et al. (2008) 3x3 local color-line Matting Laplacian in CSR format */
    CsrMatrix csr;
    matting_assemble_laplacian_csr(&prob, &csr, prob.rhs);

    /* 3. Solve (L + lambda * D_s) * alpha = lambda * b_s via tail-recursive Relaxed-SIMD PCG */
    PcgStats stats;
    memset(&stats, 0, sizeof(stats));
    matting_solve_pcg(&csr, prob.rhs, prob.alpha, &stats);

    /* 4. Evaluate matting Laplacian quadratic smoothness energy & ground-truth error metrics */
    stats.lap_energy = matting_eval_quadratic(&csr, prob.alpha, prob.trimap);

    double sad = 0.0;
    double mse = 0.0;
    for (int i = 0; i < MAT_N; i++) {
        double err = prob.alpha[i] - prob.gt_alpha[i];
        sad += fabs(err);
        mse += err * err;
    }
    stats.sad_error = sad;
    stats.mse_error = mse / (double)MAT_N;

    /* 5. Unmix foreground & background colors given recovered alpha matte */
    RgbImageD fg_est, bg_est;
    matting_unmix_fg_bg(&prob, &fg_est, &bg_est);

    /* 6. Quantize alpha matte + unmixed F/B via Relaxed SIMD and fold into deterministic FNV-1a64 */
    uint8_t *alpha_u8 = (uint8_t *)glorp_malloc(MAT_N);
    const v128_t v255 = wasm_f32x4_splat(255.0f);
    const v128_t vhalf = wasm_f32x4_splat(0.5f);
    const v128_t vlo = wasm_f32x4_splat(0.0f);

    for (int i = 0; i < MAT_N; i += 4) {
        v128_t vf = wasm_f32x4_make(
            (float)prob.alpha[i + 0],
            (float)prob.alpha[i + 1],
            (float)prob.alpha[i + 2],
            (float)prob.alpha[i + 3]
        );
        v128_t scaled = wasm_f32x4_relaxed_madd(vf, v255, vhalf);
        scaled = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(scaled, vlo), v255);
        v128_t qi = wasm_i32x4_relaxed_trunc_f32x4(scaled);
        alpha_u8[i + 0] = (uint8_t)wasm_i32x4_extract_lane(qi, 0);
        alpha_u8[i + 1] = (uint8_t)wasm_i32x4_extract_lane(qi, 1);
        alpha_u8[i + 2] = (uint8_t)wasm_i32x4_extract_lane(qi, 2);
        alpha_u8[i + 3] = (uint8_t)wasm_i32x4_extract_lane(qi, 3);
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, (uint64_t)csr.nnz);
    h = glorp_fnv1a64_u64(h, (uint64_t)prob.unknown_count);
    h = glorp_fnv1a64_u64(h, (uint64_t)stats.iterations);
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(stats.lap_energy * 10000.0 + 0.5));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(stats.sad_error * 1000.0 + 0.5));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(stats.mse_error * 1000000.0 + 0.5));
    h = glorp_fnv1a64_bytes(h, alpha_u8, MAT_N);

    /* Fold unmixed foreground/background estimates over the unknown matte band */
    for (int i = 0; i < MAT_N; i++) {
        if (prob.trimap[i] == TRIMAP_UNKNOWN) {
            uint32_t fr = (uint32_t)(fg_est.r[i] * 255.0 + 0.5);
            uint32_t fg = (uint32_t)(fg_est.g[i] * 255.0 + 0.5);
            uint32_t fb = (uint32_t)(fg_est.b[i] * 255.0 + 0.5);
            uint32_t br = (uint32_t)(bg_est.r[i] * 255.0 + 0.5);
            uint32_t bg = (uint32_t)(bg_est.g[i] * 255.0 + 0.5);
            uint32_t bb = (uint32_t)(bg_est.b[i] * 255.0 + 0.5);
            uint64_t pack = ((uint64_t)fr << 40) | ((uint64_t)fg << 32) | ((uint64_t)fb << 24)
                          | ((uint64_t)br << 16) | ((uint64_t)bg << 8)  | (uint64_t)bb;
            h = glorp_fnv1a64_u64(h, pack);
        }
    }

    return h;
}
