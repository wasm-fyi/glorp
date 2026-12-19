#include <stdint.h>
#include <wasm_simd128.h>

uint64_t simd_hash_bytes_u64(const uint8_t *p, int len) {
    uint64_t h = 14695981039346656037ULL ^ (uint64_t)len;
    v128_t acc = wasm_u64x2_make(h, h ^ 0x9e3779b97f4a7c15ULL);
    v128_t mul = wasm_u64x2_make(0xbf58476d1ce4e5b9ULL, 0x94d049bb133111ebULL);

    int i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(p + i);
        v128_t lo = wasm_u64x2_extend_low_u32x4(v);
        v128_t hi = wasm_u64x2_extend_high_u32x4(v);
        acc = wasm_v128_xor(acc, lo);
        acc = wasm_i64x2_mul(acc, mul);
        acc = wasm_v128_xor(acc, hi);
        acc = wasm_i64x2_add(acc, wasm_i64x2_shr(acc, 27));
    }

    uint64_t lanes[2];
    wasm_v128_store(lanes, acc);
    h = lanes[0] ^ (lanes[1] * 0x9e3779b97f4a7c15ULL);
    for (; i < len; i++) {
        h = (h ^ (uint64_t)p[i]) * 1099511628211ULL;
    }
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccdULL;
    h ^= h >> 33;
    return h;
}

int simd_bytes_eq(const uint8_t *a, const uint8_t *b, int len) {
    int i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t eq = wasm_i8x16_eq(va, vb);
        if (wasm_i8x16_bitmask(eq) != 0xFFFF) return 0;
    }
    for (; i < len; i++) {
        if (a[i] != b[i]) return 0;
    }
    return 1;
}
