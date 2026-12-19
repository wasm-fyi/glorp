#include <wasm_simd128.h>
#include <stdint.h>

uint32_t mv_bitmask_16(const uint8_t* ptr) {
    v128_t v = wasm_v128_load(ptr);
    return (uint32_t)wasm_i8x16_bitmask(v);
}

void mv_simd_decode_4(const uint8_t* in_ptr, const uint8_t* perm_ptr, uint32_t* out_ptr) {
    v128_t data = wasm_v128_load(in_ptr);
    v128_t perm = wasm_v128_load(perm_ptr);
    v128_t shuffled = wasm_i8x16_swizzle(data, perm);

    v128_t t = wasm_v128_and(shuffled, wasm_i32x4_const_splat(0x7F7F7F7F));
    v128_t even = wasm_v128_and(t, wasm_i32x4_const_splat(0x007F007F));
    v128_t odd = wasm_u32x4_shr(wasm_v128_and(t, wasm_i32x4_const_splat(0x7F007F00)), 1);
    v128_t pair = wasm_v128_or(even, odd);

    v128_t low14 = wasm_v128_and(pair, wasm_i32x4_const_splat(0x00003FFF));
    v128_t high14 = wasm_u32x4_shr(wasm_v128_and(pair, wasm_i32x4_const_splat(0x3FFF0000)), 2);
    v128_t vals = wasm_v128_or(low14, high14);

    wasm_v128_store(out_ptr, vals);
}
