#include <wasm_simd128.h>
#include <stdint.h>
#include <stddef.h>

/* Vectorized TAGE useful-bit aging: halves u bits (or clears MSB/LSB alternatingly)
 * across 16 entries at a time using Wasm SIMD128. */
void tage_age_u_simd(uint8_t *u_arr, size_t count, uint8_t mask) {
    v128_t vmask = wasm_i8x16_splat((int8_t)mask);
    size_t i = 0;
    for (; i + 16 <= count; i += 16) {
        v128_t v = wasm_v128_load(u_arr + i);
        v = wasm_u16x8_shr(v, 1); /* shift pairs, masked cleanly below */
        v = wasm_v128_and(v, vmask);
        wasm_v128_store(u_arr + i, v);
    }
    for (; i < count; i++) {
        u_arr[i] = (uint8_t)((u_arr[i] >> 1) & mask);
    }
}

/* SIMD128 digest over predictor counter/tag arrays */
uint64_t tage_simd_digest(const uint8_t *data, size_t len, uint32_t seed) {
    v128_t acc0 = wasm_i32x4_make((int32_t)0x9E3779B9u, (int32_t)0x85EBCA6Bu,
                                  (int32_t)0xC2B2AE35u, (int32_t)0x27D4EB2Fu);
    v128_t acc1 = wasm_i32x4_make((int32_t)0x165667B1u, (int32_t)0x243F6A88u,
                                  (int32_t)0x85A308D3u, (int32_t)0x13198A2Eu);
    v128_t vseed = wasm_i32x4_splat((int32_t)seed);
    v128_t mult = wasm_i32x4_make(0x01000193, 0x1B873593, 0x2C1B3C6D, 0x297A2D39);
    acc0 = wasm_v128_xor(acc0, vseed);
    acc1 = wasm_i32x4_add(acc1, vseed);

    size_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(data + i);
        v128_t x = wasm_v128_xor(acc0, v);
        acc0 = wasm_i32x4_add(wasm_i32x4_mul(x, mult), wasm_i32x4_shr(acc1, 7));
        acc1 = wasm_v128_xor(wasm_i32x4_shl(acc1, 5), acc0);
    }

    uint32_t l0 = (uint32_t)wasm_i32x4_extract_lane(acc0, 0) ^ (uint32_t)wasm_i32x4_extract_lane(acc1, 3);
    uint32_t l1 = (uint32_t)wasm_i32x4_extract_lane(acc0, 1) ^ (uint32_t)wasm_i32x4_extract_lane(acc1, 2);
    uint32_t l2 = (uint32_t)wasm_i32x4_extract_lane(acc0, 2) ^ (uint32_t)wasm_i32x4_extract_lane(acc1, 1);
    uint32_t l3 = (uint32_t)wasm_i32x4_extract_lane(acc0, 3) ^ (uint32_t)wasm_i32x4_extract_lane(acc1, 0);

    for (; i < len; i++) {
        l0 ^= (uint32_t)data[i];
        l0 *= 0x01000193u;
        l1 = (l1 << 5) ^ l0;
    }

    uint64_t hi = ((uint64_t)l0 << 32) | (uint64_t)l1;
    uint64_t lo = ((uint64_t)l2 << 32) | (uint64_t)l3;
    return hi ^ (lo * 0x9E3779B97F4A7C15ULL);
}
