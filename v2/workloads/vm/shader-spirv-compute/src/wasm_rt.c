#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

void* memcpy(void* dst, const void* src, size_t n) {
    uint8_t* d = (uint8_t*)dst;
    const uint8_t* s = (const uint8_t*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memmove(void* dst, const void* src, size_t n) {
    uint8_t* d = (uint8_t*)dst;
    const uint8_t* s = (const uint8_t*)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    uint8_t* d = (uint8_t*)dst;
    uint8_t v = (uint8_t)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

/* LLVM-20 compiled f32x4 SIMD128 helper for 4-lane shader smoothstep/mix */
void spirv_rt_mix4(const float* a, const float* b, const float* t, float* out) {
    v128_t va = wasm_v128_load(a);
    v128_t vb = wasm_v128_load(b);
    v128_t vt = wasm_v128_load(t);
    v128_t diff = wasm_f32x4_sub(vb, va);
    v128_t res = wasm_f32x4_add(va, wasm_f32x4_mul(diff, vt));
    wasm_v128_store(out, res);
}

void spirv_rt_clamp4(const float* x, float lo, float hi, float* out) {
    v128_t vx = wasm_v128_load(x);
    v128_t vlo = wasm_f32x4_splat(lo);
    v128_t vhi = wasm_f32x4_splat(hi);
    v128_t res = wasm_f32x4_min(wasm_f32x4_max(vx, vlo), vhi);
    wasm_v128_store(out, res);
}
