#include "spectral_dither.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

namespace bluenoise {

uint64_t evaluate_radial_spectrum(const BlueNoiseContext* ctx, uint16_t threshold_rank) {
    // 2D separable DFT on 64x64 binary slice (zero-mean) to inspect radial power spectrum
    float* row_re = static_cast<float*>(glorp_malloc(TILE_N * sizeof(float)));
    float* row_im = static_cast<float*>(glorp_malloc(TILE_N * sizeof(float)));
    float* cos_lut = static_cast<float*>(glorp_malloc(TILE_W * TILE_W * sizeof(float)));
    float* sin_lut = static_cast<float*>(glorp_malloc(TILE_W * TILE_W * sizeof(float)));

    constexpr float TWO_PI_OVER_N = 6.28318530717958647692f / static_cast<float>(TILE_W);
    for (int k = 0; k < TILE_W; ++k) {
        for (int n = 0; n < TILE_W; ++n) {
            float ang = TWO_PI_OVER_N * static_cast<float>(k * n);
            cos_lut[k * TILE_W + n] = cosf(ang);
            sin_lut[k * TILE_W + n] = -sinf(ang);
        }
    }

    float mean = static_cast<float>(threshold_rank) / static_cast<float>(TILE_N);
    float* x_zero_mean = static_cast<float*>(glorp_malloc(TILE_N * sizeof(float)));
    for (int i = 0; i < TILE_N; ++i) {
        float b = (ctx->rank[i] < threshold_rank) ? 1.0f : 0.0f;
        x_zero_mean[i] = b - mean;
    }

    // 1D DFT along X
    for (int y = 0; y < TILE_H; ++y) {
        const float* src = x_zero_mean + y * TILE_W;
        for (int kx = 0; kx < TILE_W; ++kx) {
            const float* c = cos_lut + kx * TILE_W;
            const float* s = sin_lut + kx * TILE_W;
            v128_t acc_re = wasm_f32x4_splat(0.0f);
            v128_t acc_im = wasm_f32x4_splat(0.0f);
            for (int x = 0; x < TILE_W; x += 4) {
                v128_t xv = wasm_v128_load(src + x);
                acc_re = wasm_f32x4_add(acc_re, wasm_f32x4_mul(xv, wasm_v128_load(c + x)));
                acc_im = wasm_f32x4_add(acc_im, wasm_f32x4_mul(xv, wasm_v128_load(s + x)));
            }
            float re = wasm_f32x4_extract_lane(acc_re, 0) + wasm_f32x4_extract_lane(acc_re, 1) +
                       wasm_f32x4_extract_lane(acc_re, 2) + wasm_f32x4_extract_lane(acc_re, 3);
            float im = wasm_f32x4_extract_lane(acc_im, 0) + wasm_f32x4_extract_lane(acc_im, 1) +
                       wasm_f32x4_extract_lane(acc_im, 2) + wasm_f32x4_extract_lane(acc_im, 3);
            row_re[y * TILE_W + kx] = re;
            row_im[y * TILE_W + kx] = im;
        }
    }

    float radial_sum[32] = {};
    uint32_t radial_cnt[32] = {};

    // 1D DFT along Y -> radial bin accumulation
    for (int ky = 0; ky < TILE_H; ++ky) {
        int sy = (ky <= TILE_H / 2) ? ky : (ky - TILE_H);
        const float* cy = cos_lut + ky * TILE_W;
        const float* sy_l = sin_lut + ky * TILE_W;
        for (int kx = 0; kx < TILE_W; ++kx) {
            int sx = (kx <= TILE_W / 2) ? kx : (kx - TILE_W);
            float re = 0.0f;
            float im = 0.0f;
            for (int y = 0; y < TILE_H; ++y) {
                float r = row_re[y * TILE_W + kx];
                float m = row_im[y * TILE_W + kx];
                float cv = cy[y];
                float sv = sy_l[y];
                re += r * cv - m * sv;
                im += r * sv + m * cv;
            }
            float pwr = (re * re + im * im) / static_cast<float>(TILE_N);
            int rad = static_cast<int>(sqrtf(static_cast<float>(sx * sx + sy * sy)) + 0.5f);
            if (rad > 0 && rad < 32) {
                radial_sum[rad] += pwr;
                radial_cnt[rad]++;
            }
        }
    }

    uint64_t h = glorp_fnv1a64_init();
    for (int r = 1; r < 32; ++r) {
        float avg_p = (radial_cnt[r] > 0) ? (radial_sum[r] / static_cast<float>(radial_cnt[r])) : 0.0f;
        int32_t q = static_cast<int32_t>(avg_p * 1024.0f);
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<uint32_t>(q)));
    }
    return h;
}

uint64_t dither_test_image(const BlueNoiseContext* ctx) {
    constexpr int IMG_W = 256;
    constexpr int IMG_H = 256;
    uint64_t h = glorp_fnv1a64_init();

    // Synthesize 256x256 radial + bilinear ramp image and dither using 64x64 blue-noise threshold
    const v128_t v255 = wasm_f32x4_splat(255.0f);
    const v128_t v0 = wasm_f32x4_splat(0.0f);

    for (int y = 0; y < IMG_H; ++y) {
        const uint8_t* t_row = ctx->dither8 + (y & (TILE_H - 1)) * TILE_W;
        float fy = (static_cast<float>(y) - 127.5f) / 128.0f;
        uint32_t row_bits = 0;
        for (int x = 0; x < IMG_W; x += 4) {
            v128_t fx = wasm_f32x4_make(
                (static_cast<float>(x + 0) - 127.5f) / 128.0f,
                (static_cast<float>(x + 1) - 127.5f) / 128.0f,
                (static_cast<float>(x + 2) - 127.5f) / 128.0f,
                (static_cast<float>(x + 3) - 127.5f) / 128.0f
            );
            v128_t r2 = wasm_f32x4_add(wasm_f32x4_mul(fx, fx), wasm_f32x4_splat(fy * fy));
            v128_t lum = wasm_f32x4_sub(wasm_f32x4_splat(1.0f), wasm_f32x4_mul(wasm_f32x4_sqrt(r2), wasm_f32x4_splat(0.75f)));
            lum = wasm_f32x4_max(v0, wasm_f32x4_min(v255, wasm_f32x4_mul(lum, v255)));
            v128_t q = wasm_i32x4_trunc_sat_f32x4(lum);

            int tx = x & (TILE_W - 1);
            v128_t thr = wasm_i32x4_make(
                static_cast<int32_t>(t_row[tx + 0]),
                static_cast<int32_t>(t_row[tx + 1]),
                static_cast<int32_t>(t_row[tx + 2]),
                static_cast<int32_t>(t_row[tx + 3])
            );
            v128_t cmp = wasm_i32x4_gt(q, thr);
            uint32_t mask = static_cast<uint32_t>(wasm_i32x4_bitmask(cmp));
            row_bits = (row_bits << 4) | mask;
            if ((x & 28) == 28) {
                h = glorp_fnv1a64_u64(h, row_bits);
                row_bits = 0;
            }
        }
    }
    return h;
}

} // namespace bluenoise
