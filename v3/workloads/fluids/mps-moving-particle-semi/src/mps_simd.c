#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

#define XXH_INLINE_ALL
#define XXH_NO_STDLIB
#define XXH_NO_XXH3
#include "xxhash.h"

void *memcpy(void *dst, const void *src, size_t n) {
    __builtin_memcpy(dst, src, n);
    return dst;
}

void *memmove(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

void *memset(void *dst, int c, size_t n) {
    __builtin_memset(dst, c, n);
    return dst;
}

float simd_sqrtf(float x) {
    return __builtin_sqrtf(x > 0.0f ? x : 0.0f);
}

float simd_fabsf(float x) {
    return __builtin_fabsf(x);
}

float simd_dot_relaxed(const float *a, const float *b, uint32_t count) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    uint32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f32x4_relaxed_madd(va, vb, acc);
    }
    float sum = wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1) +
                wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3);
    for (; i < count; i++) sum += a[i] * b[i];
    return sum;
}

void simd_axpy_relaxed(float *y, const float *x, float alpha, uint32_t count) {
    v128_t va = wasm_f32x4_splat(alpha);
    uint32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t vy = wasm_v128_load(y + i);
        v128_t vx = wasm_v128_load(x + i);
        wasm_v128_store(y + i, wasm_f32x4_relaxed_madd(va, vx, vy));
    }
    for (; i < count; i++) y[i] += alpha * x[i];
}

void simd_xpay_relaxed(float *p, const float *z, float beta, uint32_t count) {
    v128_t vb = wasm_f32x4_splat(beta);
    uint32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t vp = wasm_v128_load(p + i);
        v128_t vz = wasm_v128_load(z + i);
        wasm_v128_store(p + i, wasm_f32x4_relaxed_madd(vb, vp, vz));
    }
    for (; i < count; i++) p[i] = z[i] + beta * p[i];
}

uint64_t mps_hash_state(const float *px, const float *py, const float *vx, const float *vy,
                        const float *press, uint32_t count, float peak_p,
                        uint32_t cg_iters, uint32_t collisions) {
    XXH64_state_t st;
    XXH64_reset(&st, 0x4D50533634ULL);
    for (uint32_t i = 0; i < count; i++) {
        int32_t q[5];
        q[0] = (int32_t)(px[i] * 10000.0f);
        q[1] = (int32_t)(py[i] * 10000.0f);
        q[2] = (int32_t)(vx[i] * 1000.0f);
        q[3] = (int32_t)(vy[i] * 1000.0f);
        q[4] = (int32_t)(press[i] * 0.1f);
        XXH64_update(&st, q, sizeof(q));
    }
    uint32_t tail[3] = { (uint32_t)(peak_p * 0.1f), cg_iters, collisions };
    XXH64_update(&st, tail, sizeof(tail));
    return XXH64_digest(&st);
}
