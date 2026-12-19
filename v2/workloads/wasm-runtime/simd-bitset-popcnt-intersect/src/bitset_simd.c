#include "bitset_simd.h"
#include <wasm_simd128.h>

static inline uint32_t hsum_u32x4(v128_t v) {
    v128_t hi = wasm_i32x4_shuffle(v, v, 2, 3, 0, 1);
    v = wasm_i32x4_add(v, hi);
    v128_t lo = wasm_i32x4_shuffle(v, v, 1, 0, 3, 2);
    v = wasm_i32x4_add(v, lo);
    return (uint32_t)wasm_i32x4_extract_lane(v, 0);
}

static inline v128_t popcnt_accumulate(v128_t acc, v128_t chunk) {
    v128_t pc = wasm_i8x16_popcnt(chunk);
    v128_t s16 = wasm_u16x8_extadd_pairwise_u8x16(pc);
    v128_t s32 = wasm_u32x4_extadd_pairwise_u16x8(s16);
    return wasm_i32x4_add(acc, s32);
}

uint32_t simd_bitset_popcnt(const uint8_t *buf, int32_t n_bytes) {
    v128_t acc = wasm_i32x4_splat(0);
    int32_t i = 0;
    for (; i + 16 <= n_bytes; i += 16) {
        v128_t v = wasm_v128_load(buf + i);
        acc = popcnt_accumulate(acc, v);
    }
    uint32_t total = hsum_u32x4(acc);
    for (; i < n_bytes; i++) {
        total += (uint32_t)__builtin_popcount((uint32_t)buf[i]);
    }
    return total;
}

uint32_t simd_bitset_and_popcnt(const uint8_t *a, const uint8_t *b, uint8_t *dst, int32_t n_bytes) {
    v128_t acc = wasm_i32x4_splat(0);
    int32_t i = 0;
    for (; i + 16 <= n_bytes; i += 16) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t vr = wasm_v128_and(va, vb);
        if (dst) wasm_v128_store(dst + i, vr);
        acc = popcnt_accumulate(acc, vr);
    }
    uint32_t total = hsum_u32x4(acc);
    for (; i < n_bytes; i++) {
        uint8_t r = a[i] & b[i];
        if (dst) dst[i] = r;
        total += (uint32_t)__builtin_popcount((uint32_t)r);
    }
    return total;
}

uint32_t simd_bitset_or_popcnt(const uint8_t *a, const uint8_t *b, uint8_t *dst, int32_t n_bytes) {
    v128_t acc = wasm_i32x4_splat(0);
    int32_t i = 0;
    for (; i + 16 <= n_bytes; i += 16) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t vr = wasm_v128_or(va, vb);
        if (dst) wasm_v128_store(dst + i, vr);
        acc = popcnt_accumulate(acc, vr);
    }
    uint32_t total = hsum_u32x4(acc);
    for (; i < n_bytes; i++) {
        uint8_t r = a[i] | b[i];
        if (dst) dst[i] = r;
        total += (uint32_t)__builtin_popcount((uint32_t)r);
    }
    return total;
}

uint32_t simd_bitset_xor_popcnt(const uint8_t *a, const uint8_t *b, uint8_t *dst, int32_t n_bytes) {
    v128_t acc = wasm_i32x4_splat(0);
    int32_t i = 0;
    for (; i + 16 <= n_bytes; i += 16) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t vr = wasm_v128_xor(va, vb);
        if (dst) wasm_v128_store(dst + i, vr);
        acc = popcnt_accumulate(acc, vr);
    }
    uint32_t total = hsum_u32x4(acc);
    for (; i < n_bytes; i++) {
        uint8_t r = a[i] ^ b[i];
        if (dst) dst[i] = r;
        total += (uint32_t)__builtin_popcount((uint32_t)r);
    }
    return total;
}

uint32_t simd_bitset_andnot_popcnt(const uint8_t *a, const uint8_t *b, uint8_t *dst, int32_t n_bytes) {
    v128_t acc = wasm_i32x4_splat(0);
    int32_t i = 0;
    for (; i + 16 <= n_bytes; i += 16) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t vr = wasm_v128_andnot(va, vb);
        if (dst) wasm_v128_store(dst + i, vr);
        acc = popcnt_accumulate(acc, vr);
    }
    uint32_t total = hsum_u32x4(acc);
    for (; i < n_bytes; i++) {
        uint8_t r = a[i] & (uint8_t)(~b[i]);
        if (dst) dst[i] = r;
        total += (uint32_t)__builtin_popcount((uint32_t)r);
    }
    return total;
}
