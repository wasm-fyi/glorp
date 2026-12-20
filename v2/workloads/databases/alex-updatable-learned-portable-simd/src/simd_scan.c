#include <stdint.h>
#include <wasm_simd128.h>

/* SIMD128 accelerated 4-slot gapped-key match & threshold scan in wasm64 */
int32_t simd_scan_keys_8(const int64_t *keys, const uint64_t *bitmap, int32_t start, int32_t cap, int64_t target) {
    v128_t v_target = wasm_i64x2_splat(target);
    int32_t i = start;
    while (i + 2 <= cap) {
        int32_t w0 = i >> 6;
        int32_t b0 = i & 63;
        uint64_t occ0 = (bitmap[w0] >> b0) & 1ULL;
        int32_t i1 = i + 1;
        uint64_t occ1 = (bitmap[i1 >> 6] >> (i1 & 63)) & 1ULL;
        if (occ0 && occ1) {
            v128_t v_keys = wasm_v128_load(keys + i);
            v128_t v_eq = wasm_i64x2_eq(v_keys, v_target);
            int32_t mask = wasm_i64x2_bitmask(v_eq);
            if (mask & 1) return i;
            if (mask & 2) return i + 1;
            v128_t v_gt = wasm_i64x2_gt(v_keys, v_target);
            if (wasm_i64x2_bitmask(v_gt) != 0) break;
        } else {
            if (occ0) {
                if (keys[i] == target) return i;
                if (keys[i] > target) break;
            }
            if (occ1) {
                if (keys[i1] == target) return i1;
                if (keys[i1] > target) break;
            }
        }
        i += 2;
    }
    while (i < cap) {
        if ((bitmap[i >> 6] >> (i & 63)) & 1ULL) {
            if (keys[i] == target) return i;
            if (keys[i] > target) break;
        }
        i++;
    }
    return -1;
}
