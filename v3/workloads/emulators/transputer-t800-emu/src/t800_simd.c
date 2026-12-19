#include <stdint.h>
#include <wasm_simd128.h>

/*
 * INMOS T800 2D Block Move Engine (move2dall / move2dnonzero / move2dzero)
 * accelerated with Wasm 3.0 relaxed-SIMD.
 */
void t800_move2d_simd(
    uint8_t *mem,
    uint32_t mem_mask,
    uint32_t src_addr,
    uint32_t dst_addr,
    uint32_t src_stride,
    uint32_t dst_stride,
    uint32_t width,
    uint32_t height,
    int32_t mode /* 0 = all, 1 = nonzero, 2 = zero */
) {
    v128_t v_zero = wasm_i8x16_splat(0);
    for (uint32_t y = 0; y < height; y++) {
        uint32_t s_row = src_addr + y * src_stride;
        uint32_t d_row = dst_addr + y * dst_stride;
        uint32_t x = 0;
        while (x + 16u <= width && ((s_row + x) & mem_mask) + 16u <= mem_mask + 1u &&
               ((d_row + x) & mem_mask) + 16u <= mem_mask + 1u) {
            v128_t sv = wasm_v128_load(mem + ((s_row + x) & mem_mask));
            if (mode == 0) {
                wasm_v128_store(mem + ((d_row + x) & mem_mask), sv);
            } else {
                v128_t dv = wasm_v128_load(mem + ((d_row + x) & mem_mask));
                v128_t eq0 = wasm_i8x16_eq(sv, v_zero);
                v128_t sel = (mode == 1)
                    ? wasm_i8x16_relaxed_laneselect(dv, sv, eq0)
                    : wasm_i8x16_relaxed_laneselect(sv, dv, eq0);
                wasm_v128_store(mem + ((d_row + x) & mem_mask), sel);
            }
            x += 16u;
        }
        while (x < width) {
            uint8_t b = mem[(s_row + x) & mem_mask];
            if (mode == 0 || (mode == 1 && b != 0) || (mode == 2 && b == 0)) {
                mem[(d_row + x) & mem_mask] = b;
            }
            x++;
        }
    }
}

/*
 * Parallel 4-channel readiness bitmask using i32x4.relaxed_laneselect.
 */
uint32_t t800_scan_channels_mask(const int32_t *chan_words4, int32_t not_proc_p) {
    v128_t ch = wasm_v128_load(chan_words4);
    v128_t np = wasm_i32x4_splat(not_proc_p);
    v128_t ready_mask = wasm_i32x4_ne(ch, np);
    v128_t ones = wasm_i32x4_make(1, 2, 4, 8);
    v128_t zeros = wasm_i32x4_splat(0);
    v128_t bits = wasm_i32x4_relaxed_laneselect(ones, zeros, ready_mask);
    return (uint32_t)(
        wasm_i32x4_extract_lane(bits, 0) |
        wasm_i32x4_extract_lane(bits, 1) |
        wasm_i32x4_extract_lane(bits, 2) |
        wasm_i32x4_extract_lane(bits, 3)
    );
}
