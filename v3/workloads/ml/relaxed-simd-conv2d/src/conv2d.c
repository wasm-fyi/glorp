#include "conv2d.h"
#include <wasm_simd128.h>

static inline uint32_t xorshift32(uint32_t *s) {
    uint32_t x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return x;
}

void conv_init_weights_and_input(ConvWorkspace *ws, uint32_t seed) {
    uint32_t rng = seed;

    // Input activations in [-96, 95]
    for (int i = 0; i < IMG_H * IMG_W * C_IN; i++) {
        int32_t r = (int32_t)(xorshift32(&rng) % 192u) - 96;
        ws->input[i] = (int8_t)r;
    }

    // Conv1 weights strictly in [0, 127] (i7x16 deterministic domain for relaxed dot)
    for (int i = 0; i < C_MID * KERNEL_SIZE * KERNEL_SIZE * C_IN; i++) {
        ws->w_conv1[i] = (int8_t)(xorshift32(&rng) & 0x7Fu);
    }

    for (int c = 0; c < C_MID; c++) {
        ws->b_conv1[c] = (int32_t)(xorshift32(&rng) % 512u) - 256;
    }

    // Depthwise Q15 weights strictly in [-16384, 16383] (avoids -32768*-32768 corner)
    for (int i = 0; i < KERNEL_SIZE * KERNEL_SIZE * C_MID; i++) {
        int32_t r = (int32_t)(xorshift32(&rng) & 0x7FFFu) - 16384;
        ws->w_dw[i] = (int16_t)r;
    }

    // Pointwise f32 weights as exact dyadic rationals in {-0.75, -0.5, -0.25, 0, 0.25, 0.5, 0.75}
    for (int i = 0; i < C_OUT * C_MID; i++) {
        int32_t q = (int32_t)(xorshift32(&rng) % 7u) - 3;
        ws->w_pw[i] = (float)q * 0.25f;
    }

    for (int c = 0; c < C_OUT; c++) {
        int32_t q = (int32_t)(xorshift32(&rng) % 17u) - 8;
        ws->b_pw[c] = (float)q * 0.5f;
        int32_t s = (int32_t)(xorshift32(&rng) % 4u) + 1;
        ws->res_scale[c] = (float)s * 0.25f;
    }
}

static inline int32_t hsum_i32x4(v128_t v) {
    return wasm_i32x4_extract_lane(v, 0) +
           wasm_i32x4_extract_lane(v, 1) +
           wasm_i32x4_extract_lane(v, 2) +
           wasm_i32x4_extract_lane(v, 3);
}

void conv2d_int8_3x3(ConvWorkspace *ws) {
    // 16-entry quantized nonlinear LUT (indices always in [0, 15])
    const v128_t lut_table = wasm_i8x16_const(
        0, 6, 13, 21, 30, 40, 51, 63,
        74, 84, 93, 101, 108, 114, 119, 123
    );
    const v128_t mask_0f = wasm_i8x16_splat(0x0F);
    const v128_t zero_i32 = wasm_i32x4_splat(0);
    const v128_t cap_i32 = wasm_i32x4_splat(4095);
    const v128_t zero_i8 = wasm_i8x16_splat(0);
    const v128_t floor_i8 = wasm_i8x16_splat(4);

    for (int y = 0; y < IMG_H; y++) {
        for (int x = 0; x < IMG_W; x++) {
            int32_t *out_px = &ws->act1[(y * IMG_W + x) * C_MID];

            for (int oc = 0; oc < C_MID; oc++) {
                v128_t acc = wasm_i32x4_splat(0);
                const int8_t *w_base = &ws->w_conv1[oc * KERNEL_SIZE * KERNEL_SIZE * C_IN];

                for (int ky = -1; ky <= 1; ky++) {
                    int iy = y + ky;
                    if (iy < 0 || iy >= IMG_H) continue;
                    for (int kx = -1; kx <= 1; kx++) {
                        int ix = x + kx;
                        if (ix < 0 || ix >= IMG_W) continue;

                        const int8_t *in_ptr = &ws->input[(iy * IMG_W + ix) * C_IN];
                        const int8_t *w_ptr = &w_base[((ky + 1) * KERNEL_SIZE + (kx + 1)) * C_IN];

                        v128_t va = wasm_v128_load(in_ptr);
                        v128_t vw = wasm_v128_load(w_ptr); // all lanes in [0, 127]
                        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(va, vw, acc);
                    }
                }
                out_px[oc] = hsum_i32x4(acc) + ws->b_conv1[oc];
            }

            // ReLU + clamp to [0, 4095] with relaxed laneselect and quantize to int8 + LUT
            int8_t *q8_px = &ws->act1_q8[(y * IMG_W + x) * C_MID];
            int16_t *dw_px = &ws->dw_in[(y * IMG_W + x) * C_MID];
            int8_t tmp_q8[16];

            for (int c = 0; c < C_MID; c += 4) {
                v128_t v = wasm_v128_load(&out_px[c]);
                v128_t pos_mask = wasm_i32x4_gt(v, zero_i32);
                v = wasm_i32x4_relaxed_laneselect(v, zero_i32, pos_mask);
                v128_t hi_mask = wasm_i32x4_gt(v, cap_i32);
                v = wasm_i32x4_relaxed_laneselect(cap_i32, v, hi_mask);
                wasm_v128_store(&out_px[c], v);

                // Scale [0, 4095] -> [0, 15] for LUT index and Q15 input
                v128_t shifted = wasm_i32x4_shr(v, 8);
                tmp_q8[c + 0] = (int8_t)wasm_i32x4_extract_lane(shifted, 0);
                tmp_q8[c + 1] = (int8_t)wasm_i32x4_extract_lane(shifted, 1);
                tmp_q8[c + 2] = (int8_t)wasm_i32x4_extract_lane(shifted, 2);
                tmp_q8[c + 3] = (int8_t)wasm_i32x4_extract_lane(shifted, 3);
            }

            v128_t idx_vec = wasm_v128_and(wasm_v128_load(tmp_q8), mask_0f);
            v128_t mapped = wasm_i8x16_relaxed_swizzle(lut_table, idx_vec);
            v128_t gate_mask = wasm_i8x16_gt(mapped, zero_i8);
            v128_t gated = wasm_i8x16_relaxed_laneselect(mapped, floor_i8, gate_mask);
            wasm_v128_store(q8_px, gated);

            // Channel-wise pairwise dot into Q15 input using relaxed i16x8 dot
            v128_t mix_w = wasm_i8x16_const(11, 9, 13, 7, 15, 5, 10, 12, 8, 14, 6, 11, 9, 13, 7, 12);
            v128_t dot16 = wasm_i16x8_relaxed_dot_i8x16_i7x16(gated, mix_w);
            v128_t ext_lo = wasm_i16x8_shl(wasm_i16x8_extend_low_i8x16(gated), 7);
            v128_t ext_hi = wasm_i16x8_shl(wasm_i16x8_extend_high_i8x16(gated), 7);
            v128_t d_lo = wasm_i16x8_add_sat(ext_lo, dot16);
            v128_t d_hi = wasm_i16x8_sub_sat(ext_hi, dot16);
            wasm_v128_store(&dw_px[0], d_lo);
            wasm_v128_store(&dw_px[8], d_hi);
        }
    }
}

void depthwise_conv2d_q15(ConvWorkspace *ws) {
    const v128_t zero_i16 = wasm_i16x8_splat(0);
    const v128_t min_safe = wasm_i16x8_splat(-32000);
    const v128_t max_safe = wasm_i16x8_splat(32000);

    for (int y = 0; y < IMG_H; y++) {
        for (int x = 0; x < IMG_W; x++) {
            v128_t acc0 = zero_i16;
            v128_t acc1 = zero_i16;

            for (int ky = -1; ky <= 1; ky++) {
                int iy = y + ky;
                if (iy < 0 || iy >= IMG_H) continue;
                for (int kx = -1; kx <= 1; kx++) {
                    int ix = x + kx;
                    if (ix < 0 || ix >= IMG_W) continue;

                    const int16_t *in_ptr = &ws->dw_in[(iy * IMG_W + ix) * C_MID];
                    const int16_t *w_ptr = &ws->w_dw[((ky + 1) * KERNEL_SIZE + (kx + 1)) * C_MID];

                    v128_t x0 = wasm_i16x8_max(min_safe, wasm_i16x8_min(max_safe, wasm_v128_load(&in_ptr[0])));
                    v128_t x1 = wasm_i16x8_max(min_safe, wasm_i16x8_min(max_safe, wasm_v128_load(&in_ptr[8])));
                    v128_t w0 = wasm_v128_load(&w_ptr[0]);
                    v128_t w1 = wasm_v128_load(&w_ptr[8]);

                    v128_t p0 = wasm_i16x8_relaxed_q15mulr(x0, w0);
                    v128_t p1 = wasm_i16x8_relaxed_q15mulr(x1, w1);

                    acc0 = wasm_i16x8_add_sat(acc0, p0);
                    acc1 = wasm_i16x8_add_sat(acc1, p1);
                }
            }

            // Leaky-ReLU: x > 0 ? x : (x >> 2) using i16x8 relaxed laneselect
            v128_t m0 = wasm_i16x8_gt(acc0, zero_i16);
            v128_t m1 = wasm_i16x8_gt(acc1, zero_i16);
            v128_t r0 = wasm_i16x8_relaxed_laneselect(acc0, wasm_i16x8_shr(acc0, 2), m0);
            v128_t r1 = wasm_i16x8_relaxed_laneselect(acc1, wasm_i16x8_shr(acc1, 2), m1);

            int16_t *out_ptr = &ws->dw_out[(y * IMG_W + x) * C_MID];
            wasm_v128_store(&out_ptr[0], r0);
            wasm_v128_store(&out_ptr[8], r1);

            // Convert to exact dyadic f32 (integer in [-64, 64] * 0.125f) for exact FMA head
            float *pw_ptr = &ws->pw_in[(y * IMG_W + x) * C_MID];
            for (int c = 0; c < C_MID; c++) {
                int32_t q = (int32_t)(out_ptr[c] >> 9);
                pw_ptr[c] = (float)q * 0.125f;
            }
        }
    }
}

void pointwise_fma_residual(ConvWorkspace *ws) {
    const v128_t v_floor = wasm_f32x4_splat(0.125f);
    const v128_t v_ceil = wasm_f32x4_splat(64.0f);
    const v128_t v_scale = wasm_f32x4_splat(32.0f);

    for (int y = 0; y < IMG_H; y++) {
        for (int x = 0; x < IMG_W; x++) {
            const float *in_px = &ws->pw_in[(y * IMG_W + x) * C_MID];
            int32_t *out_px = &ws->out_q[(y * IMG_W + x) * C_OUT];

            for (int oc = 0; oc < C_OUT; oc += 4) {
                v128_t acc = wasm_v128_load(&ws->b_pw[oc]);

                for (int ic = 0; ic < C_MID; ic++) {
                    v128_t vx = wasm_f32x4_splat(in_px[ic]);
                    v128_t vw = wasm_f32x4_make(
                        ws->w_pw[(oc + 0) * C_MID + ic],
                        ws->w_pw[(oc + 1) * C_MID + ic],
                        ws->w_pw[(oc + 2) * C_MID + ic],
                        ws->w_pw[(oc + 3) * C_MID + ic]
                    );
                    // Both vx (multiple of 2^-3) and vw (multiple of 2^-2) have exact product (multiple of 2^-5)
                    acc = wasm_f32x4_relaxed_madd(vx, vw, acc);
                }

                // Residual damping step via relaxed nmadd (exact dyadic)
                v128_t skip = wasm_v128_load(&in_px[oc]);
                v128_t rscale = wasm_v128_load(&ws->res_scale[oc]);
                acc = wasm_f32x4_relaxed_nmadd(skip, rscale, acc);

                // Clamped ReLU [0.125, 64.0] via relaxed_max and relaxed_min (strictly avoids +-0.0)
                acc = wasm_f32x4_relaxed_max(acc, v_floor);
                acc = wasm_f32x4_relaxed_min(acc, v_ceil);

                // Scale by 32.0 -> exact integer in [4, 2048], convert via relaxed_trunc
                v128_t scaled = wasm_f32x4_mul(acc, v_scale);
                v128_t q = wasm_i32x4_relaxed_trunc_f32x4(scaled);
                wasm_v128_store(&out_px[oc], q);
            }
        }
    }
}

uint32_t conv_pool_and_checksum(const ConvWorkspace *ws) {
    uint32_t h = 2166136261u;
    int32_t chan_sum[C_OUT];
    for (int c = 0; c < C_OUT; c++) chan_sum[c] = 0;

    for (int i = 0; i < IMG_H * IMG_W; i++) {
        const int32_t *oq = &ws->out_q[i * C_OUT];
        const int8_t *q8 = &ws->act1_q8[i * C_MID];
        const int16_t *dw = &ws->dw_out[i * C_MID];
        for (int c = 0; c < C_OUT; c++) {
            chan_sum[c] += oq[c];
            uint32_t mix = (uint32_t)oq[c] ^ ((uint32_t)(uint8_t)q8[c] << 16) ^ ((uint32_t)(uint16_t)dw[c] << 5);
            h = (h ^ mix) * 16777619u;
        }
    }

    int32_t best_c = 0;
    int32_t best_v = chan_sum[0];
    for (int c = 0; c < C_OUT; c++) {
        h = (h ^ (uint32_t)chan_sum[c]) * 16777619u;
        if (chan_sum[c] > best_v) {
            best_v = chan_sum[c];
            best_c = c;
        }
    }
    h = (h ^ (uint32_t)best_c) * 16777619u;
    return h;
}
