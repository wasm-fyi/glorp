#include <wasm_simd128.h>
#include <stdint.h>

// Counts cells with degree == 1 (dead ends) and accumulates degree histogram [0..4]
// using 128-bit SIMD popcount / lane comparisons on packed wall-passage masks.
void simd_maze_metrics(const uint8_t *masks, int count, int *out_deadends, int *out_edges2) {
    v128_t ones = wasm_i8x16_splat(1);
    v128_t two = wasm_i8x16_splat(2);
    v128_t four = wasm_i8x16_splat(4);
    v128_t eight = wasm_i8x16_splat(8);

    int deadends = 0;
    int deg2_sum = 0;
    int i = 0;
    for (; i + 15 < count; i += 16) {
        v128_t m = wasm_v128_load(masks + i);
        v128_t b0 = wasm_v128_and(m, ones);
        v128_t b1 = wasm_v128_and(wasm_u8x16_shr(m, 1), ones);
        v128_t b2 = wasm_v128_and(wasm_u8x16_shr(m, 2), ones);
        v128_t b3 = wasm_v128_and(wasm_u8x16_shr(m, 3), ones);
        v128_t deg = wasm_i8x16_add(wasm_i8x16_add(b0, b1), wasm_i8x16_add(b2, b3));

        v128_t is_dead = wasm_v128_and(wasm_i8x16_eq(deg, ones), ones);
        // Horizontal sum via u16x8 / u32x4 widening
        v128_t dead16 = wasm_u16x8_extadd_pairwise_u8x16(is_dead);
        v128_t dead32 = wasm_u32x4_extadd_pairwise_u16x8(dead16);
        deadends += wasm_i32x4_extract_lane(dead32, 0) + wasm_i32x4_extract_lane(dead32, 1)
                  + wasm_i32x4_extract_lane(dead32, 2) + wasm_i32x4_extract_lane(dead32, 3);

        v128_t deg16 = wasm_u16x8_extadd_pairwise_u8x16(deg);
        v128_t deg32 = wasm_u32x4_extadd_pairwise_u16x8(deg16);
        deg2_sum += wasm_i32x4_extract_lane(deg32, 0) + wasm_i32x4_extract_lane(deg32, 1)
                  + wasm_i32x4_extract_lane(deg32, 2) + wasm_i32x4_extract_lane(deg32, 3);
    }
    for (; i < count; i++) {
        uint8_t m = masks[i] & 0x0F;
        int d = ((m >> 0) & 1) + ((m >> 1) & 1) + ((m >> 2) & 1) + ((m >> 3) & 1);
        if (d == 1) deadends++;
        deg2_sum += d;
    }
    (void)two; (void)four; (void)eight;
    *out_deadends = deadends;
    *out_edges2 = deg2_sum;
}
