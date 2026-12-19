#include <stdint.h>
#include <wasm_simd128.h>

/*
 * Wasm 3.0 relaxed-simd dual-radius SGR projection blend:
 *   u = x + ((w0 * (flt0 - (x << 4)) + w1 * (flt1 - (x << 4)) + (1 << 10)) >> 11)
 * Processed 4 pixels wide with relaxed_laneselect clamping to [0, 255].
 */
void sgr_blend_unit_relaxed(
    const uint8_t *src,
    int src_stride,
    const int32_t *flt0,
    const int32_t *flt1,
    uint8_t *dst,
    int dst_stride,
    int w0,
    int w1,
    int unit_size)
{
    const v128_t vw0 = wasm_i32x4_splat(w0);
    const v128_t vw1 = wasm_i32x4_splat(w1);
    const v128_t vround = wasm_i32x4_splat(1 << 10);
    const v128_t vzero = wasm_i32x4_splat(0);
    const v128_t vmax = wasm_i32x4_splat(255);

    for (int y = 0; y < unit_size; y++) {
        const uint8_t *srow = src + y * src_stride;
        const int32_t *f0row = flt0 + y * unit_size;
        const int32_t *f1row = flt1 + y * unit_size;
        uint8_t *drow = dst + y * dst_stride;

        for (int x = 0; x + 4 <= unit_size; x += 4) {
            v128_t vx = wasm_i32x4_make(
                (int32_t)srow[x],
                (int32_t)srow[x + 1],
                (int32_t)srow[x + 2],
                (int32_t)srow[x + 3]);
            v128_t vx_q4 = wasm_i32x4_shl(vx, 4);
            v128_t vf0 = wasm_v128_load(&f0row[x]);
            v128_t vf1 = wasm_v128_load(&f1row[x]);

            v128_t d0 = wasm_i32x4_sub(vf0, vx_q4);
            v128_t d1 = wasm_i32x4_sub(vf1, vx_q4);
            v128_t acc = wasm_i32x4_add(
                wasm_i32x4_add(wasm_i32x4_mul(vw0, d0), wasm_i32x4_mul(vw1, d1)),
                vround);
            v128_t u = wasm_i32x4_add(vx, wasm_i32x4_shr(acc, 11));

            /* Clamp to [0, 255] via relaxed_laneselect */
            u = wasm_i32x4_relaxed_laneselect(vzero, u, wasm_i32x4_lt(u, vzero));
            u = wasm_i32x4_relaxed_laneselect(vmax, u, wasm_i32x4_gt(u, vmax));

            drow[x]     = (uint8_t)wasm_i32x4_extract_lane(u, 0);
            drow[x + 1] = (uint8_t)wasm_i32x4_extract_lane(u, 1);
            drow[x + 2] = (uint8_t)wasm_i32x4_extract_lane(u, 2);
            drow[x + 3] = (uint8_t)wasm_i32x4_extract_lane(u, 3);
        }
    }
}

/*
 * Tail-recursive restoration unit SAD & SSE evaluator using Wasm 3.0 return_call.
 */
static uint64_t eval_unit_ssd_tail(
    const uint8_t *clean,
    const uint8_t *restored,
    int stride,
    int y,
    int height,
    int width,
    uint64_t acc_ssd)
{
    if (y >= height) {
        return acc_ssd;
    }
    const uint8_t *crow = clean + y * stride;
    const uint8_t *rrow = restored + y * stride;
    uint64_t row_ssd = 0;
    for (int x = 0; x < width; x++) {
        int32_t diff = (int32_t)crow[x] - (int32_t)rrow[x];
        row_ssd += (uint64_t)(diff * diff);
    }
    __attribute__((musttail))
    return eval_unit_ssd_tail(clean, restored, stride, y + 1, height, width, acc_ssd + row_ssd);
}

uint64_t sgr_eval_ssd_tail(
    const uint8_t *clean,
    const uint8_t *restored,
    int stride,
    int width,
    int height)
{
    return eval_unit_ssd_tail(clean, restored, stride, 0, height, width, 0);
}
