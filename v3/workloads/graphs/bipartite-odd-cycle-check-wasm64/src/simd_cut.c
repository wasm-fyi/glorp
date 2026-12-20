#include <stdint.h>
#include <wasm_simd128.h>

uint32_t simd_eval_cut_edges(const int32_t *edge_u, const int32_t *edge_v,
                              const int32_t *side, int32_t m) {
    v128_t acc = wasm_i32x4_splat(0);
    v128_t one = wasm_i32x4_splat(1);
    int32_t i = 0;
    for (; i + 3 < m; i += 4) {
        int32_t su0 = side[edge_u[i]];
        int32_t su1 = side[edge_u[i + 1]];
        int32_t su2 = side[edge_u[i + 2]];
        int32_t su3 = side[edge_u[i + 3]];
        int32_t sv0 = side[edge_v[i]];
        int32_t sv1 = side[edge_v[i + 1]];
        int32_t sv2 = side[edge_v[i + 2]];
        int32_t sv3 = side[edge_v[i + 3]];
        v128_t vu = wasm_i32x4_make(su0, su1, su2, su3);
        v128_t vv = wasm_i32x4_make(sv0, sv1, sv2, sv3);
        v128_t diff = wasm_v128_and(wasm_v128_xor(vu, vv), one);
        acc = wasm_i32x4_add(acc, diff);
    }
    uint32_t total = (uint32_t)wasm_i32x4_extract_lane(acc, 0) +
                     (uint32_t)wasm_i32x4_extract_lane(acc, 1) +
                     (uint32_t)wasm_i32x4_extract_lane(acc, 2) +
                     (uint32_t)wasm_i32x4_extract_lane(acc, 3);
    for (; i < m; i++) {
        total += (uint32_t)((side[edge_u[i]] ^ side[edge_v[i]]) & 1);
    }
    return total;
}

uint32_t simd_hash_partition(const int32_t *side, int32_t n) {
    v128_t acc = wasm_i32x4_splat(0);
    v128_t weights = wasm_i32x4_make(1, 3, 5, 7);
    int32_t i = 0;
    for (; i + 3 < n; i += 4) {
        v128_t vs = wasm_v128_load(side + i);
        v128_t idx = wasm_i32x4_splat(i + 1);
        acc = wasm_i32x4_add(acc, wasm_i32x4_mul(vs, wasm_i32x4_mul(weights, idx)));
    }
    uint32_t h = (uint32_t)wasm_i32x4_extract_lane(acc, 0) ^
                 ((uint32_t)wasm_i32x4_extract_lane(acc, 1) << 7) ^
                 ((uint32_t)wasm_i32x4_extract_lane(acc, 2) << 15) ^
                 ((uint32_t)wasm_i32x4_extract_lane(acc, 3) << 23);
    for (; i < n; i++) {
        h ^= (uint32_t)(side[i] * (i + 1) * 131);
    }
    return h;
}
