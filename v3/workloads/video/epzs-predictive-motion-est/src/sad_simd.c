#include "epzs.h"
#include <wasm_simd128.h>

/*
 * Computes 16x16 Sum of Absolute Differences (SAD) using 128-bit SIMD and
 * Wasm 3.0 relaxed_laneselect for branchless |a - b| accumulation.
 */
uint32_t sad16x16_relaxed(const uint8_t *cur, int cur_stride, const uint8_t *ref, int ref_stride) {
    v128_t acc32 = wasm_i32x4_splat(0);

    for (int y = 0; y < 16; y++) {
        v128_t vc = wasm_v128_load(cur + y * cur_stride);
        v128_t vr = wasm_v128_load(ref + y * ref_stride);

        /* |vc - vr| via relaxed_laneselect(vc - vr, vr - vc, vc < vr) on u8x16 */
        v128_t lt = wasm_u8x16_lt(vc, vr);
        v128_t d1 = wasm_i8x16_sub(vc, vr);
        v128_t d2 = wasm_i8x16_sub(vr, vc);
        v128_t absdiff = wasm_i8x16_relaxed_laneselect(d2, d1, lt);

        /* Widen u8x16 -> u16x8 -> i32x4 horizontal sum */
        v128_t lo16 = wasm_u16x8_extend_low_u8x16(absdiff);
        v128_t hi16 = wasm_u16x8_extend_high_u8x16(absdiff);
        v128_t sum16 = wasm_i16x8_add(lo16, hi16);
        v128_t lo32 = wasm_u32x4_extend_low_u16x8(sum16);
        v128_t hi32 = wasm_u32x4_extend_high_u16x8(sum16);
        acc32 = wasm_i32x4_add(acc32, wasm_i32x4_add(lo32, hi32));
    }

    return (uint32_t)(
        wasm_i32x4_extract_lane(acc32, 0) +
        wasm_i32x4_extract_lane(acc32, 1) +
        wasm_i32x4_extract_lane(acc32, 2) +
        wasm_i32x4_extract_lane(acc32, 3));
}

/*
 * 4x4 Hadamard SATD over bilinear quarter-pel interpolated 16x16 prediction block.
 */
static inline uint32_t hadamard4x4_satd(const int16_t d[16]) {
    int32_t tmp[16];
    for (int i = 0; i < 4; i++) {
        int32_t a = d[i * 4 + 0];
        int32_t b = d[i * 4 + 1];
        int32_t c = d[i * 4 + 2];
        int32_t e = d[i * 4 + 3];
        int32_t t0 = a + b;
        int32_t t1 = a - b;
        int32_t t2 = c + e;
        int32_t t3 = c - e;
        tmp[i * 4 + 0] = t0 + t2;
        tmp[i * 4 + 1] = t1 + t3;
        tmp[i * 4 + 2] = t0 - t2;
        tmp[i * 4 + 3] = t1 - t3;
    }

    uint32_t satd = 0;
    for (int j = 0; j < 4; j++) {
        int32_t a = tmp[0 * 4 + j];
        int32_t b = tmp[1 * 4 + j];
        int32_t c = tmp[2 * 4 + j];
        int32_t e = tmp[3 * 4 + j];
        int32_t t0 = a + b;
        int32_t t1 = a - b;
        int32_t t2 = c + e;
        int32_t t3 = c - e;
        int32_t r0 = t0 + t2;
        int32_t r1 = t1 + t3;
        int32_t r2 = t0 - t2;
        int32_t r3 = t1 - t3;
        satd += (uint32_t)(r0 < 0 ? -r0 : r0);
        satd += (uint32_t)(r1 < 0 ? -r1 : r1);
        satd += (uint32_t)(r2 < 0 ? -r2 : r2);
        satd += (uint32_t)(r3 < 0 ? -r3 : r3);
    }
    return (satd + 2u) >> 2;
}

uint32_t satd16x16_qpel_relaxed(
    const uint8_t *cur, int cur_stride,
    const uint8_t *ref_base, int ref_stride,
    int qdx, int qdy)
{
    int ix = qdx >> 2;
    int iy = qdy >> 2;
    int fx = qdx & 3;
    int fy = qdy & 3;
    int wx0 = 4 - fx;
    int wx1 = fx;
    int wy0 = 4 - fy;
    int wy1 = fy;

    const uint8_t *ref = ref_base + iy * ref_stride + ix;
    int16_t pred_diff[16 * 16];

    for (int y = 0; y < 16; y++) {
        const uint8_t *crow = cur + y * cur_stride;
        const uint8_t *r0 = ref + y * ref_stride;
        const uint8_t *r1 = r0 + ref_stride;
        for (int x = 0; x < 16; x++) {
            int p = (r0[x] * wx0 * wy0 + r0[x + 1] * wx1 * wy0 +
                     r1[x] * wx0 * wy1 + r1[x + 1] * wx1 * wy1 + 8) >> 4;
            pred_diff[y * 16 + x] = (int16_t)((int)crow[x] - p);
        }
    }

    uint32_t total_satd = 0;
    for (int by = 0; by < 16; by += 4) {
        for (int bx = 0; bx < 16; bx += 4) {
            int16_t block[16];
            for (int r = 0; r < 4; r++) {
                for (int c = 0; c < 4; c++) {
                    block[r * 4 + c] = pred_diff[(by + r) * 16 + (bx + c)];
                }
            }
            total_satd += hadamard4x4_satd(block);
        }
    }
    return total_satd;
}
