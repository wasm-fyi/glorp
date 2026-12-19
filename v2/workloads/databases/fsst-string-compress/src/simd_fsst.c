#include <wasm_simd128.h>
#include <stdint.h>

void fsst_write_sym8(uint8_t* dst, uint64_t word) {
    *(uint64_t*)dst = word;
}

int32_t fsst_simd_memeq(const uint8_t* a, const uint8_t* b, uint32_t len) {
    uint32_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t eq = wasm_i8x16_eq(va, vb);
        if (wasm_i8x16_bitmask(eq) != 0xFFFF) {
            return 0;
        }
    }
    for (; i < len; i++) {
        if (a[i] != b[i]) return 0;
    }
    return 1;
}

uint64_t fsst_simd_fnv64(uint64_t h, const uint8_t* data, uint32_t len) {
    uint32_t i = 0;
    v128_t acc = wasm_i64x2_make(0, 0);
    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(data + i);
        acc = wasm_v128_xor(acc, v);
        acc = wasm_i64x2_add(acc, wasm_i64x2_shl(acc, 7));
    }
    uint64_t fold = (uint64_t)wasm_i64x2_extract_lane(acc, 0) ^
                    (uint64_t)wasm_i64x2_extract_lane(acc, 1);
    h = (h ^ fold) * 1099511628211ULL;
    for (; i < len; i++) {
        h = (h ^ (uint64_t)data[i]) * 1099511628211ULL;
    }
    return h;
}
