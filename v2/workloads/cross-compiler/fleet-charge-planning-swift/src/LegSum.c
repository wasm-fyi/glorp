#include <wasm_simd128.h>

int sum_four_legs(const void *legs) {
    const v128_t costs = wasm_v128_load(legs);
    const v128_t pairs = wasm_i32x4_add(costs, wasm_i32x4_shuffle(costs, costs, 2, 3, 0, 1));
    return wasm_i32x4_extract_lane(pairs, 0) + wasm_i32x4_extract_lane(pairs, 1);
}
