#include <stdint.h>
#include <wasm_simd128.h>

float rabitq_sqrtf(float x) {
    return __builtin_sqrtf(x);
}

/*
 * Compute bitwise popcount of (code_a AND code_b) and total popcount of code_b
 * over 16 bytes (128 bits) using Wasm 3.0 relaxed-SIMD nibble swizzle LUT +
 * i32x4_relaxed_dot_i8x16_i7x16_add.
 * All swizzle indices are strictly masked to [0..15] -> 100% deterministic!
 */
int32_t rabitq_and_popcnt16_simd(const uint8_t *a, const uint8_t *b) {
    const v128_t lut = wasm_i8x16_const(0, 1, 1, 2, 1, 2, 2, 3, 1, 2, 2, 3, 2, 3, 3, 4);
    const v128_t ones = wasm_i8x16_splat(1);
    const v128_t mask0f = wasm_i8x16_splat(0x0F);

    v128_t va = wasm_v128_load(a);
    v128_t vb = wasm_v128_load(b);
    v128_t x = wasm_v128_and(va, vb);

    v128_t lo = wasm_v128_and(x, mask0f);
    v128_t hi = wasm_v128_and(wasm_u8x16_shr(x, 4), mask0f);

    v128_t cnt_lo = wasm_i8x16_relaxed_swizzle(lut, lo);
    v128_t cnt_hi = wasm_i8x16_relaxed_swizzle(lut, hi);
    v128_t sum_bytes = wasm_i8x16_add(cnt_lo, cnt_hi);

    v128_t acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(sum_bytes, ones, wasm_i32x4_splat(0));
    return wasm_i32x4_extract_lane(acc, 0) +
           wasm_i32x4_extract_lane(acc, 1) +
           wasm_i32x4_extract_lane(acc, 2) +
           wasm_i32x4_extract_lane(acc, 3);
}

/*
 * Asymmetric 4-bit RaBitQ inner product between 4 binary query bit-planes (each 16 bytes)
 * and a 1-bit database vector code (16 bytes):
 *   sum_{b=0..3} (1 << b) * popcnt(q_plane[b] & db_code)
 */
int32_t rabitq_asym_ip_simd(const uint8_t *q_planes_64, const uint8_t *db_code_16) {
    const v128_t lut = wasm_i8x16_const(0, 1, 1, 2, 1, 2, 2, 3, 1, 2, 2, 3, 2, 3, 3, 4);
    const v128_t ones = wasm_i8x16_splat(1);
    const v128_t mask0f = wasm_i8x16_splat(0x0F);

    v128_t vdb = wasm_v128_load(db_code_16);
    int32_t total = 0;

    for (int bit = 0; bit < 4; bit++) {
        v128_t vq = wasm_v128_load(q_planes_64 + bit * 16);
        v128_t x = wasm_v128_and(vq, vdb);
        v128_t lo = wasm_v128_and(x, mask0f);
        v128_t hi = wasm_v128_and(wasm_u8x16_shr(x, 4), mask0f);
        v128_t cnt = wasm_i8x16_add(
            wasm_i8x16_relaxed_swizzle(lut, lo),
            wasm_i8x16_relaxed_swizzle(lut, hi));
        v128_t acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(cnt, ones, wasm_i32x4_splat(0));
        int32_t p = wasm_i32x4_extract_lane(acc, 0) +
                    wasm_i32x4_extract_lane(acc, 1) +
                    wasm_i32x4_extract_lane(acc, 2) +
                    wasm_i32x4_extract_lane(acc, 3);
        total += (p << bit);
    }
    return total;
}

/*
 * Fast 4-bit quantized dot product between 4-bit query and 4-bit DB refinement nibbles
 * (64 packed bytes = 128 nibbles) using relaxed_swizzle + relaxed_laneselect.
 */
uint32_t rabitq_digest_simd(const uint8_t *buf, int32_t len) {
    const v128_t lut = wasm_i8x16_const(5, 11, 17, 23, 31, 37, 43, 53, 59, 67, 73, 79, 89, 97, 107, 113);
    const v128_t wt = wasm_i8x16_const(1, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 53, 61);
    const v128_t mask0f = wasm_i8x16_splat(0x0F);
    const v128_t zero = wasm_i32x4_splat(0);
    v128_t acc = wasm_i32x4_splat(0x31415927);

    int32_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(buf + i);
        v128_t lo = wasm_v128_and(v, mask0f);
        v128_t hi = wasm_v128_and(wasm_u8x16_shr(v, 4), mask0f);
        v128_t s = wasm_i8x16_add(
            wasm_i8x16_relaxed_swizzle(lut, lo),
            wasm_i8x16_relaxed_swizzle(lut, hi));
        v128_t nz = wasm_i32x4_eq(v, zero);
        v128_t sel = wasm_i8x16_relaxed_laneselect(lo, s, nz);
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(sel, wt, acc);
    }

    uint32_t h = (uint32_t)wasm_i32x4_extract_lane(acc, 0) +
                 (uint32_t)wasm_i32x4_extract_lane(acc, 1) * 5u +
                 (uint32_t)wasm_i32x4_extract_lane(acc, 2) * 11u +
                 (uint32_t)wasm_i32x4_extract_lane(acc, 3) * 17u;
    for (; i < len; i++) {
        h = h * 16777619u ^ (uint32_t)buf[i];
    }
    return h;
}
