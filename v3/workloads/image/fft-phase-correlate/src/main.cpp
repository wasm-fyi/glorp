#include "phase_corr.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <stdlib.h>

static float synth_feature_pattern(float x, float y) {
    float dx = x - 32.0f;
    float dy = y - 32.0f;
    float g1 = 135.0f * expf(-((dx - 6.0f) * (dx - 6.0f) + (dy + 4.0f) * (dy + 4.0f)) / 95.0f);
    float g2 = 95.0f * expf(-((dx + 9.0f) * (dx + 9.0f) + (dy - 7.0f) * (dy - 7.0f)) / 70.0f);
    float ridge = 45.0f * sinf(dx * 0.42f + 0.15f * dy) * cosf(dy * 0.37f - 0.12f * dx);
    float cross = (fabsf(dx + dy * 0.4f) < 2.2f && fabsf(dx) < 16.0f) ? 60.0f : 0.0f;
    float v = 35.0f + g1 + g2 + ridge + cross;
    if (v < 0.0f) v = 0.0f;
    if (v > 255.0f) v = 255.0f;
    return v;
}

static void generate_pair(float *ref_img, float *mov_img, float scale, float angle, float tx, float ty) {
    float cx = (float)PC_N * 0.5f;
    float cy = (float)PC_N * 0.5f;
    float ct = cosf(angle);
    float st = sinf(angle);

    for (int y = 0; y < PC_N; y++) {
        for (int x = 0; x < PC_N; x++) {
            size_t idx = (size_t)y * (size_t)PC_N + (size_t)x;
            ref_img[idx] = synth_feature_pattern((float)x, (float)y);

            float dx = ((float)x - tx - cx) / scale;
            float dy = ((float)y - ty - cy) / scale;
            float sx = cx + ct * dx + st * dy;
            float sy = cy - st * dx + ct * dy;
            mov_img[idx] = synth_feature_pattern(sx, sy);
        }
    }
}

static inline uint64_t quant_i64(float v, float scale) {
    double s = (double)v * (double)scale;
    int64_t qi = (int64_t)(s >= 0.0 ? (s + 0.5) : (s - 0.5));
    return (uint64_t)qi;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    kiss_fft_cfg fwd = kiss_fft_alloc(PC_N, 0, nullptr, nullptr);
    kiss_fft_cfg inv = kiss_fft_alloc(PC_N, 1, nullptr, nullptr);

    float *img_ref = (float *)malloc(PC_PIX * sizeof(float));
    float *img_mov = (float *)malloc(PC_PIX * sizeof(float));

    uint64_t checksum = glorp_fnv1a64_init();

    /* Case 1: Pure sub-pixel translation phase correlation */
    generate_pair(img_ref, img_mov, 1.0f, 0.0f, 9.35f, -6.65f);
    PhaseShiftResult sh = phase_correlate_2d(fwd, inv, img_ref, img_mov, PC_N, PC_N);
    checksum = glorp_fnv1a64_u64(checksum, quant_i64(sh.dx, 100.0f));
    checksum = glorp_fnv1a64_u64(checksum, quant_i64(sh.dy, 100.0f));
    checksum = glorp_fnv1a64_u64(checksum, quant_i64(sh.psr, 100.0f));

    /* Case 2: Log-polar Fourier-Mellin rotation + scale + translation registration */
    generate_pair(img_ref, img_mov, 1.15f, 0.32f, 4.25f, -3.40f);
    SimilarityTransform sim = register_fourier_mellin(fwd, inv, img_ref, img_mov, PC_N, PC_N);
    checksum = glorp_fnv1a64_u64(checksum, quant_i64(sim.scale, 1000.0f));
    checksum = glorp_fnv1a64_u64(checksum, quant_i64(sim.angle_rad, 1000.0f));
    checksum = glorp_fnv1a64_u64(checksum, quant_i64(sim.dx, 100.0f));
    checksum = glorp_fnv1a64_u64(checksum, quant_i64(sim.dy, 100.0f));
    checksum = glorp_fnv1a64_u64(checksum, quant_i64(sim.psr_rot, 100.0f));
    checksum = glorp_fnv1a64_u64(checksum, quant_i64(sim.psr_trans, 100.0f));

    free(img_ref);
    free(img_mov);
    free(fwd);
    free(inv);

    return checksum;
}
