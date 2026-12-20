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

double rt_sqrt(double x) {
    return __builtin_sqrt(x);
}

double rt_fabs(double x) {
    return __builtin_fabs(x);
}

long long rt_llround(double x) {
    return (long long)(x >= 0.0 ? __builtin_floor(x + 0.5) : __builtin_ceil(x - 0.5));
}

static inline double sin_poly(double x) {
    double x2 = x * x;
    return x * (1.0 + x2 * (-0.16666666666666666 + x2 * (0.008333333333333333 + x2 * (-0.0001984126984126984 + x2 * 2.755731922398589e-6))));
}

static inline double cos_poly(double x) {
    double x2 = x * x;
    return 1.0 + x2 * (-0.5 + x2 * (0.041666666666666664 + x2 * (-0.001388888888888889 + x2 * 2.48015873015873e-5)));
}

double rt_sin(double x) {
    const double TWO_OVER_PI = 0.63661977236758138;
    const double PI_HALF = 1.5707963267948966;
    double k_f = __builtin_floor(x * TWO_OVER_PI + 0.5);
    int32_t q = (int32_t)k_f;
    double r = x - k_f * PI_HALF;
    double sv = sin_poly(r);
    double cv = cos_poly(r);
    switch (q & 3) {
        case 0: return sv;
        case 1: return cv;
        case 2: return -sv;
        default: return -cv;
    }
}

double rt_cos(double x) {
    const double TWO_OVER_PI = 0.63661977236758138;
    const double PI_HALF = 1.5707963267948966;
    double k_f = __builtin_floor(x * TWO_OVER_PI + 0.5);
    int32_t q = (int32_t)k_f;
    double r = x - k_f * PI_HALF;
    double sv = sin_poly(r);
    double cv = cos_poly(r);
    switch (q & 3) {
        case 0: return cv;
        case 1: return -sv;
        case 2: return -cv;
        default: return sv;
    }
}

double rt_dot_f64(const double *a, const double *b, size_t n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    size_t i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; i++) sum += a[i] * b[i];
    return sum;
}

void rt_jacobi_rotate_cols(double *v, size_t dim, size_t p, size_t q, double c, double s) {
    for (size_t r = 0; r < dim; r++) {
        double vp = v[r * dim + p];
        double vq = v[r * dim + q];
        v[r * dim + p] = c * vp - s * vq;
        v[r * dim + q] = s * vp + c * vq;
    }
}
