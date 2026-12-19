#include <stdint.h>
#include <wasm_simd128.h>

// Evaluate Loop-Blinn implicit cubic f(k, l, m) = k^3 - l*m across 4 barycentric
// sample points using Wasm SIMD128 and return a 4-bit inside-coverage mask.
uint32_t simd_eval_klm4(const float k4[4], const float l4[4], const float m4[4]) {
    v128_t vk = wasm_v128_load(k4);
    v128_t vl = wasm_v128_load(l4);
    v128_t vm = wasm_v128_load(m4);

    v128_t vk2 = wasm_f32x4_mul(vk, vk);
    v128_t vk3 = wasm_f32x4_mul(vk2, vk);
    v128_t vlm = wasm_f32x4_mul(vl, vm);
    v128_t vf  = wasm_f32x4_sub(vk3, vlm);

    v128_t vzero = wasm_f32x4_splat(0.0f);
    v128_t vmask = wasm_f32x4_le(vf, vzero);
    return (uint32_t)wasm_i32x4_bitmask(vmask);
}
