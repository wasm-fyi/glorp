#include "interp_simd.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

/* ITU-T H.265 (HEVC) 8-tap luma interpolation filter coefficients */
static const int16_t HEVC_LUMA_TAPS[4][8] = {
    {  0,  0,   0, 64,  0,   0, 0,  0 }, /* 0/4 */
    { -1,  4, -10, 58, 17,  -5, 1,  0 }, /* 1/4 */
    { -1,  4, -11, 40, 40, -11, 4, -1 }, /* 2/4 */
    {  0,  1,  -5, 17, 58, -10, 4, -1 }, /* 3/4 */
};

/* ITU-T H.264 (AVC) 6-tap Wiener half-pel filter coefficients */
static const int16_t H264_6TAP[6] = { 1, -5, 20, 20, -5, 1 };

static inline uint8_t clamp_u8_i32(int32_t v) {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return (uint8_t)v;
}

void synthesize_luma_plane(uint8_t *plane, int stride, int w, int h, float shift_x, float shift_y) {
    for (int y = -8; y < h + 8; ++y) {
        int cy = y < 0 ? 0 : (y >= h ? h - 1 : y);
        for (int x = -8; x < w + 8; ++x) {
            int cx = x < 0 ? 0 : (x >= w ? w - 1 : x);
            float fx = (float)cx - shift_x;
            float fy = (float)cy - shift_y;

            float s = 128.0f
                + 48.0f * sinf(fx * 0.24f) * cosf(fy * 0.22f)
                + 30.0f * cosf(fx * 0.51f + fy * 0.37f)
                + 22.0f * sinf((fx * 0.13f - fy * 0.19f) * 2.1f);

            int gx = (int)floorf(fx);
            int gy = (int)floorf(fy);
            if (((gx >> 4) ^ (gy >> 4)) & 1) {
                s += 24.0f;
            } else {
                s -= 24.0f;
            }
            plane[y * stride + x] = clamp_u8_i32((int32_t)(s + 0.5f));
        }
    }
}

static inline v128_t load8_u8_as_i16x8(const uint8_t *p) {
    return wasm_u16x8_extend_low_u8x16(wasm_v128_load64_zero(p));
}

void hevc_interp_8tap_qpel_16x16(
    const uint8_t *ref_top_left,
    int ref_stride,
    int frac_x,
    int frac_y,
    uint8_t *dst_16x16,
    int16_t *strip_16x23
) {
    /* Pure integer-pel copy via bulk-memory memcpy */
    if (frac_x == 0 && frac_y == 0) {
        for (int y = 0; y < BLK_H; ++y) {
            memcpy(dst_16x16 + y * BLK_W, ref_top_left + y * ref_stride, BLK_W);
        }
        return;
    }

    const int16_t *cx = HEVC_LUMA_TAPS[frac_x];
    const int16_t *cy = HEVC_LUMA_TAPS[frac_y];

    /* Case 1: Horizontal-only 1D 8-tap FIR (shift=6, round=32) */
    if (frac_y == 0) {
        const v128_t c0 = wasm_i16x8_splat(cx[0]);
        const v128_t c1 = wasm_i16x8_splat(cx[1]);
        const v128_t c2 = wasm_i16x8_splat(cx[2]);
        const v128_t c3 = wasm_i16x8_splat(cx[3]);
        const v128_t c4 = wasm_i16x8_splat(cx[4]);
        const v128_t c5 = wasm_i16x8_splat(cx[5]);
        const v128_t c6 = wasm_i16x8_splat(cx[6]);
        const v128_t c7 = wasm_i16x8_splat(cx[7]);
        const v128_t rnd = wasm_i16x8_splat(32);

        for (int y = 0; y < BLK_H; ++y) {
            const uint8_t *src = ref_top_left + y * ref_stride;
            uint8_t *dst = dst_16x16 + y * BLK_W;
            v128_t out_lo = wasm_i16x8_splat(0);
            v128_t out_hi = wasm_i16x8_splat(0);

            for (int half = 0; half < 2; ++half) {
                const uint8_t *p = src + half * 8;
                v128_t sum = rnd;
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 3), c0));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 2), c1));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 1), c2));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 0), c3));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 1), c4));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 2), c5));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 3), c6));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 4), c7));
                v128_t shifted = wasm_i16x8_shr(sum, 6);
                if (half == 0) out_lo = shifted;
                else out_hi = shifted;
            }
            wasm_v128_store(dst, wasm_u8x16_narrow_i16x8(out_lo, out_hi));
        }
        return;
    }

    /* Case 2: Vertical-only 1D 8-tap FIR */
    if (frac_x == 0) {
        const v128_t c0 = wasm_i16x8_splat(cy[0]);
        const v128_t c1 = wasm_i16x8_splat(cy[1]);
        const v128_t c2 = wasm_i16x8_splat(cy[2]);
        const v128_t c3 = wasm_i16x8_splat(cy[3]);
        const v128_t c4 = wasm_i16x8_splat(cy[4]);
        const v128_t c5 = wasm_i16x8_splat(cy[5]);
        const v128_t c6 = wasm_i16x8_splat(cy[6]);
        const v128_t c7 = wasm_i16x8_splat(cy[7]);
        const v128_t rnd = wasm_i16x8_splat(32);

        for (int y = 0; y < BLK_H; ++y) {
            const uint8_t *src = ref_top_left + y * ref_stride;
            uint8_t *dst = dst_16x16 + y * BLK_W;
            v128_t out_lo = wasm_i16x8_splat(0);
            v128_t out_hi = wasm_i16x8_splat(0);

            for (int half = 0; half < 2; ++half) {
                const uint8_t *p = src + half * 8;
                v128_t sum = rnd;
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 3 * ref_stride), c0));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 2 * ref_stride), c1));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 1 * ref_stride), c2));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 0 * ref_stride), c3));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 1 * ref_stride), c4));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 2 * ref_stride), c5));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 3 * ref_stride), c6));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 4 * ref_stride), c7));
                v128_t shifted = wasm_i16x8_shr(sum, 6);
                if (half == 0) out_lo = shifted;
                else out_hi = shifted;
            }
            wasm_v128_store(dst, wasm_u8x16_narrow_i16x8(out_lo, out_hi));
        }
        return;
    }

    /* Case 3: Full 2D separable 8-tap FIR via 16-bit intermediate horizontal strip (23 rows x 16 cols) */
    const v128_t cx0 = wasm_i16x8_splat(cx[0]);
    const v128_t cx1 = wasm_i16x8_splat(cx[1]);
    const v128_t cx2 = wasm_i16x8_splat(cx[2]);
    const v128_t cx3 = wasm_i16x8_splat(cx[3]);
    const v128_t cx4 = wasm_i16x8_splat(cx[4]);
    const v128_t cx5 = wasm_i16x8_splat(cx[5]);
    const v128_t cx6 = wasm_i16x8_splat(cx[6]);
    const v128_t cx7 = wasm_i16x8_splat(cx[7]);

    for (int sy = -3; sy < BLK_H + 4; ++sy) {
        const uint8_t *src = ref_top_left + sy * ref_stride;
        int16_t *strip_row = strip_16x23 + (sy + 3) * BLK_W;
        for (int half = 0; half < 2; ++half) {
            const uint8_t *p = src + half * 8;
            v128_t sum = wasm_i16x8_mul(load8_u8_as_i16x8(p - 3), cx0);
            sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 2), cx1));
            sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 1), cx2));
            sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 0), cx3));
            sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 1), cx4));
            sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 2), cx5));
            sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 3), cx6));
            sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 4), cx7));
            /* Keep full 16-bit intermediate precision (range [-32*255, 96*255] fits cleanly in int16_t!) */
            wasm_v128_store(strip_row + half * 8, sum);
        }
    }

    /* Vertical 8-tap pass over 16-bit intermediate strip using 32-bit accumulators + saturating narrow */
    const v128_t cy01 = wasm_i32x4_splat(((uint32_t)(uint16_t)cy[1] << 16) | (uint16_t)cy[0]);
    const v128_t cy23 = wasm_i32x4_splat(((uint32_t)(uint16_t)cy[3] << 16) | (uint16_t)cy[2]);
    const v128_t cy45 = wasm_i32x4_splat(((uint32_t)(uint16_t)cy[5] << 16) | (uint16_t)cy[4]);
    const v128_t cy67 = wasm_i32x4_splat(((uint32_t)(uint16_t)cy[7] << 16) | (uint16_t)cy[6]);
    const v128_t rnd32 = wasm_i32x4_splat(2048);

    (void)cy01; (void)cy23; (void)cy45; (void)cy67;

    const v128_t vcy[8] = {
        wasm_i32x4_splat(cy[0]), wasm_i32x4_splat(cy[1]),
        wasm_i32x4_splat(cy[2]), wasm_i32x4_splat(cy[3]),
        wasm_i32x4_splat(cy[4]), wasm_i32x4_splat(cy[5]),
        wasm_i32x4_splat(cy[6]), wasm_i32x4_splat(cy[7]),
    };

    for (int y = 0; y < BLK_H; ++y) {
        const int16_t *s_base = strip_16x23 + y * BLK_W;
        uint8_t *dst = dst_16x16 + y * BLK_W;
        v128_t i16_pair[2];

        for (int half = 0; half < 2; ++half) {
            v128_t acc_lo = rnd32;
            v128_t acc_hi = rnd32;
            for (int t = 0; t < 8; ++t) {
                v128_t sv = wasm_v128_load(s_base + t * BLK_W + half * 8);
                v128_t sv_lo = wasm_i32x4_extend_low_i16x8(sv);
                v128_t sv_hi = wasm_i32x4_extend_high_i16x8(sv);
                acc_lo = wasm_i32x4_add(acc_lo, wasm_i32x4_mul(sv_lo, vcy[t]));
                acc_hi = wasm_i32x4_add(acc_hi, wasm_i32x4_mul(sv_hi, vcy[t]));
            }
            acc_lo = wasm_i32x4_shr(acc_lo, 12);
            acc_hi = wasm_i32x4_shr(acc_hi, 12);
            i16_pair[half] = wasm_i16x8_narrow_i32x4(acc_lo, acc_hi);
        }
        wasm_v128_store(dst, wasm_u8x16_narrow_i16x8(i16_pair[0], i16_pair[1]));
    }
}

/* H.264 6-tap Wiener half-pel + bilinear quarter-pel interpolation */
void h264_interp_6tap_qpel_16x16(
    const uint8_t *ref_top_left,
    int ref_stride,
    int frac_x,
    int frac_y,
    uint8_t *dst_16x16,
    int16_t *strip_16x21
) {
    uint8_t half_blk[BLK_H * BLK_W];
    int hx = (frac_x == 2) ? 1 : 0;
    int hy = (frac_y == 2) ? 1 : 0;

    if (frac_x == 1 || frac_x == 3) hx = 1;
    if (frac_y == 1 || frac_y == 3) hy = 1;

    /* Compute 6-tap half-pel reference at (hx, hy) if needed */
    if (hx == 0 && hy == 0) {
        for (int y = 0; y < BLK_H; ++y) {
            memcpy(dst_16x16 + y * BLK_W, ref_top_left + y * ref_stride, BLK_W);
        }
        return;
    }

    const v128_t c0 = wasm_i16x8_splat(H264_6TAP[0]);
    const v128_t c1 = wasm_i16x8_splat(H264_6TAP[1]);
    const v128_t c2 = wasm_i16x8_splat(H264_6TAP[2]);
    const v128_t c3 = wasm_i16x8_splat(H264_6TAP[3]);
    const v128_t c4 = wasm_i16x8_splat(H264_6TAP[4]);
    const v128_t c5 = wasm_i16x8_splat(H264_6TAP[5]);

    if (hy == 0) {
        /* Horizontal 6-tap half-pel */
        const v128_t rnd = wasm_i16x8_splat(16);
        for (int y = 0; y < BLK_H; ++y) {
            const uint8_t *src = ref_top_left + y * ref_stride;
            v128_t pair[2];
            for (int half = 0; half < 2; ++half) {
                const uint8_t *p = src + half * 8;
                v128_t sum = rnd;
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 2), c0));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 1), c1));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 0), c2));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 1), c3));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 2), c4));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 3), c5));
                pair[half] = wasm_i16x8_shr(sum, 5);
            }
            wasm_v128_store(half_blk + y * BLK_W, wasm_u8x16_narrow_i16x8(pair[0], pair[1]));
        }
        if (frac_x == 2) {
            memcpy(dst_16x16, half_blk, BLK_H * BLK_W);
        } else {
            int ox = (frac_x == 3) ? 1 : 0;
            for (int y = 0; y < BLK_H; ++y) {
                v128_t vh = wasm_v128_load(half_blk + y * BLK_W);
                v128_t vi = wasm_v128_load(ref_top_left + y * ref_stride + ox);
                wasm_v128_store(dst_16x16 + y * BLK_W, wasm_u8x16_avgr(vh, vi));
            }
        }
        return;
    }

    if (hx == 0) {
        /* Vertical 6-tap half-pel */
        const v128_t rnd = wasm_i16x8_splat(16);
        for (int y = 0; y < BLK_H; ++y) {
            const uint8_t *src = ref_top_left + y * ref_stride;
            v128_t pair[2];
            for (int half = 0; half < 2; ++half) {
                const uint8_t *p = src + half * 8;
                v128_t sum = rnd;
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 2 * ref_stride), c0));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 1 * ref_stride), c1));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 0 * ref_stride), c2));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 1 * ref_stride), c3));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 2 * ref_stride), c4));
                sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 3 * ref_stride), c5));
                pair[half] = wasm_i16x8_shr(sum, 5);
            }
            wasm_v128_store(half_blk + y * BLK_W, wasm_u8x16_narrow_i16x8(pair[0], pair[1]));
        }
        if (frac_y == 2) {
            memcpy(dst_16x16, half_blk, BLK_H * BLK_W);
        } else {
            int oy = (frac_y == 3) ? 1 : 0;
            for (int y = 0; y < BLK_H; ++y) {
                v128_t vh = wasm_v128_load(half_blk + y * BLK_W);
                v128_t vi = wasm_v128_load(ref_top_left + (y + oy) * ref_stride);
                wasm_v128_store(dst_16x16 + y * BLK_W, wasm_u8x16_avgr(vh, vi));
            }
        }
        return;
    }

    /* 2D separable 6-tap center half-pel j via 16-bit strip */
    for (int sy = -2; sy < BLK_H + 3; ++sy) {
        const uint8_t *src = ref_top_left + sy * ref_stride;
        int16_t *strip_row = strip_16x21 + (sy + 2) * BLK_W;
        for (int half = 0; half < 2; ++half) {
            const uint8_t *p = src + half * 8;
            v128_t sum = wasm_i16x8_mul(load8_u8_as_i16x8(p - 2), c0);
            sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p - 1), c1));
            sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 0), c2));
            sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 1), c3));
            sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 2), c4));
            sum = wasm_i16x8_add(sum, wasm_i16x8_mul(load8_u8_as_i16x8(p + 3), c5));
            wasm_v128_store(strip_row + half * 8, sum);
        }
    }
    const v128_t vc[6] = {
        wasm_i32x4_splat(H264_6TAP[0]), wasm_i32x4_splat(H264_6TAP[1]),
        wasm_i32x4_splat(H264_6TAP[2]), wasm_i32x4_splat(H264_6TAP[3]),
        wasm_i32x4_splat(H264_6TAP[4]), wasm_i32x4_splat(H264_6TAP[5]),
    };
    const v128_t rnd32 = wasm_i32x4_splat(512);
    for (int y = 0; y < BLK_H; ++y) {
        const int16_t *s_base = strip_16x21 + y * BLK_W;
        v128_t i16_pair[2];
        for (int half = 0; half < 2; ++half) {
            v128_t acc_lo = rnd32;
            v128_t acc_hi = rnd32;
            for (int t = 0; t < 6; ++t) {
                v128_t sv = wasm_v128_load(s_base + t * BLK_W + half * 8);
                acc_lo = wasm_i32x4_add(acc_lo, wasm_i32x4_mul(wasm_i32x4_extend_low_i16x8(sv), vc[t]));
                acc_hi = wasm_i32x4_add(acc_hi, wasm_i32x4_mul(wasm_i32x4_extend_high_i16x8(sv), vc[t]));
            }
            i16_pair[half] = wasm_i16x8_narrow_i32x4(wasm_i32x4_shr(acc_lo, 10), wasm_i32x4_shr(acc_hi, 10));
        }
        wasm_v128_store(half_blk + y * BLK_W, wasm_u8x16_narrow_i16x8(i16_pair[0], i16_pair[1]));
    }
    if (frac_x == 2 && frac_y == 2) {
        memcpy(dst_16x16, half_blk, BLK_H * BLK_W);
    } else {
        int ox = (frac_x == 3) ? 1 : 0;
        int oy = (frac_y == 3) ? 1 : 0;
        for (int y = 0; y < BLK_H; ++y) {
            v128_t vj = wasm_v128_load(half_blk + y * BLK_W);
            v128_t vi = wasm_v128_load(ref_top_left + (y + oy) * ref_stride + ox);
            wasm_v128_store(dst_16x16 + y * BLK_W, wasm_u8x16_avgr(vj, vi));
        }
    }
}

uint32_t sad_16x16_simd(const uint8_t *cur, int cur_stride, const uint8_t *pred_16x16) {
    v128_t acc = wasm_i32x4_splat(0);
    for (int y = 0; y < BLK_H; ++y) {
        v128_t vc = wasm_v128_load(cur + y * cur_stride);
        v128_t vp = wasm_v128_load(pred_16x16 + y * BLK_W);

        v128_t diff_lo = wasm_i16x8_abs(wasm_i16x8_sub(
            wasm_u16x8_extend_low_u8x16(vc),
            wasm_u16x8_extend_low_u8x16(vp)
        ));
        v128_t diff_hi = wasm_i16x8_abs(wasm_i16x8_sub(
            wasm_u16x8_extend_high_u8x16(vc),
            wasm_u16x8_extend_high_u8x16(vp)
        ));
        v128_t sum16 = wasm_i16x8_add(diff_lo, diff_hi);
        acc = wasm_i32x4_add(acc, wasm_u32x4_extend_low_u16x8(sum16));
        acc = wasm_i32x4_add(acc, wasm_u32x4_extend_high_u16x8(sum16));
    }
    int32_t lanes[4];
    wasm_v128_store(lanes, acc);
    return (uint32_t)(lanes[0] + lanes[1] + lanes[2] + lanes[3]);
}
