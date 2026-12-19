#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>
#include "xxhash.h"

void *memcpy(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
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
    uint8_t *d = (uint8_t *)dst;
    uint8_t v = (uint8_t)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

unsigned __int128 __multi3(unsigned __int128 a, unsigned __int128 b) {
    uint64_t a_lo = (uint64_t)a;
    uint64_t a_hi = (uint64_t)(a >> 64);
    uint64_t b_lo = (uint64_t)b;
    uint64_t b_hi = (uint64_t)(b >> 64);
    uint64_t al0 = a_lo & 0xFFFFFFFFULL, al1 = a_lo >> 32;
    uint64_t bl0 = b_lo & 0xFFFFFFFFULL, bl1 = b_lo >> 32;
    uint64_t p00 = al0 * bl0;
    uint64_t p01 = al0 * bl1;
    uint64_t p10 = al1 * bl0;
    uint64_t p11 = al1 * bl1;
    uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFULL) + (p10 & 0xFFFFFFFFULL);
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) + a_lo * b_hi + a_hi * b_lo;
    return ((unsigned __int128)hi << 64) | lo;
}

uint64_t rt_xxh64(const void *data, size_t len, uint64_t seed) {
    return (uint64_t)XXH64(data, len, (XXH64_hash_t)seed);
}

float rt_sqrtf(float x) {
    return __builtin_sqrtf(x);
}

long long rt_llroundf(float x) {
    return (long long)(x >= 0.0f ? __builtin_floorf(x + 0.5f) : __builtin_ceilf(x - 0.5f));
}

static inline float sin_poly(float x) {
    float x2 = x * x;
    return x * (1.0f + x2 * (-0.16666667f + x2 * (0.0083333338f + x2 * (-0.00019841270f + x2 * 2.7557319e-6f))));
}

static inline float cos_poly(float x) {
    float x2 = x * x;
    return 1.0f + x2 * (-0.5f + x2 * (0.041666668f + x2 * (-0.0013888889f + x2 * 2.4801587e-5f)));
}

float rt_sinf(float x) {
    const float TWO_OVER_PI = 0.6366197723675814f;
    const float PI_HALF = 1.5707963705062866f;
    float k_f = __builtin_floorf(x * TWO_OVER_PI + 0.5f);
    int32_t q = (int32_t)k_f;
    float r = x - k_f * PI_HALF;
    float sv = sin_poly(r);
    float cv = cos_poly(r);
    switch (q & 3) {
        case 0: return sv;
        case 1: return cv;
        case 2: return -sv;
        default: return -cv;
    }
}

float rt_dot_f32(const float *a, const float *b, size_t n) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(va, vb));
    }
    float sum = (wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1)) +
                (wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3));
    for (; i < n; i++) sum += a[i] * b[i];
    return sum;
}

void rt_axpy_f32(float *dst, const float *src, float alpha, size_t n) {
    v128_t va = wasm_f32x4_splat(alpha);
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vd = wasm_v128_load(&dst[i]);
        v128_t vs = wasm_v128_load(&src[i]);
        wasm_v128_store(&dst[i], wasm_f32x4_add(vd, wasm_f32x4_mul(va, vs)));
    }
    for (; i < n; i++) dst[i] += alpha * src[i];
}
