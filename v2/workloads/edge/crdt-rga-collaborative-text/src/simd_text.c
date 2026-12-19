#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

uint64_t simd_hash_text(const uint8_t *buf, size_t len, uint64_t seed) {
    v128_t acc = wasm_i64x2_splat((int64_t)seed);
    v128_t mul = wasm_i64x2_make(0x9E3779B97F4A7C15LL, 0xBF58476D1CE4E5B9LL);
    size_t i = 0;
    while (i + 16 <= len) {
        v128_t chunk = wasm_v128_load((const void *)(buf + i));
        v128_t lo = wasm_u64x2_extend_low_u32x4(wasm_u32x4_extend_low_u16x8(wasm_u16x8_extend_low_u8x16(chunk)));
        v128_t hi = wasm_u64x2_extend_high_u32x4(wasm_u32x4_extend_high_u16x8(wasm_u16x8_extend_high_u8x16(chunk)));
        acc = wasm_v128_xor(acc, wasm_i64x2_add(lo, hi));
        acc = wasm_i64x2_mul(acc, mul);
        i += 16;
    }
    uint64_t h = (uint64_t)wasm_i64x2_extract_lane(acc, 0) ^ (uint64_t)wasm_i64x2_extract_lane(acc, 1);
    while (i < len) {
        h ^= (uint64_t)buf[i];
        h *= 1099511628211ULL;
        i++;
    }
    return h;
}
