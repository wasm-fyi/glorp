#include <stdint.h>
#include <wasm_simd128.h>

int32_t simd_common_prefix(const uint8_t *a, const uint8_t *b, int32_t n) {
    int32_t i = 0;
    while (i + 16 <= n) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t eq = wasm_i8x16_eq(va, vb);
        int32_t mask = wasm_i8x16_bitmask(eq);
        if (mask != 0xFFFF) {
            int32_t diff = (~mask) & 0xFFFF;
            return i + __builtin_ctz((uint32_t)diff);
        }
        i += 16;
    }
    while (i < n && a[i] == b[i]) {
        i++;
    }
    return i;
}

int32_t simd_common_suffix(const uint8_t *a, int32_t la, const uint8_t *b, int32_t lb) {
    int32_t limit = la < lb ? la : lb;
    int32_t i = 0;
    while (i + 16 <= limit) {
        v128_t va = wasm_v128_load(a + la - i - 16);
        v128_t vb = wasm_v128_load(b + lb - i - 16);
        v128_t eq = wasm_i8x16_eq(va, vb);
        int32_t mask = wasm_i8x16_bitmask(eq);
        if (mask != 0xFFFF) {
            int32_t diff = (~mask) & 0xFFFF;
            return i + __builtin_clz((uint32_t)diff) - 16;
        }
        i += 16;
    }
    while (i < limit && a[la - 1 - i] == b[lb - 1 - i]) {
        i++;
    }
    return i;
}

uint64_t simd_hash_bytes(const uint8_t *buf, int32_t n, uint64_t seed) {
    v128_t acc = wasm_i32x4_splat((int32_t)(seed & 0xFFFFFFFFu));
    v128_t mul = wasm_i32x4_splat(0x01000193);
    int32_t i = 0;
    for (; i + 16 <= n; i += 16) {
        v128_t v = wasm_v128_load(buf + i);
        acc = wasm_v128_xor(acc, v);
        acc = wasm_i32x4_mul(acc, mul);
    }
    uint32_t lanes[4];
    wasm_v128_store(lanes, acc);
    uint64_t h = seed ^ ((uint64_t)lanes[0] | ((uint64_t)lanes[1] << 32));
    h *= 1099511628211ULL;
    h ^= ((uint64_t)lanes[2] | ((uint64_t)lanes[3] << 32));
    h *= 1099511628211ULL;
    for (; i < n; i++) {
        h ^= (uint64_t)buf[i];
        h *= 1099511628211ULL;
    }
    return h;
}
