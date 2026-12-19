#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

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

double rt_sqrt(double x) {
    return __builtin_sqrt(x);
}

double rt_fabs(double x) {
    return __builtin_fabs(x);
}

double rt_hypot(double a, double b) {
    double aa = __builtin_fabs(a);
    double bb = __builtin_fabs(b);
    if (aa < bb) { double t = aa; aa = bb; bb = t; }
    if (aa == 0.0) return 0.0;
    double r = bb / aa;
    return aa * __builtin_sqrt(1.0 + r * r);
}

/* Wasm 3.0 relaxed-simd 2-lane f64 dot product */
double rt_relaxed_dot_f64(const double *a, const double *b, int32_t n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        acc = wasm_f64x2_relaxed_madd(va, vb, acc);
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < n) sum += a[i] * b[i];
    return sum;
}

/* Wasm 3.0 relaxed-simd y[i] += alpha * x[i] */
void rt_relaxed_axpy_f64(double *y, const double *x, double alpha, int32_t n) {
    v128_t va = wasm_f64x2_splat(alpha);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vx = wasm_v128_load(&x[i]);
        v128_t vy = wasm_v128_load(&y[i]);
        v128_t res = wasm_f64x2_relaxed_madd(va, vx, vy);
        wasm_v128_store(&y[i], res);
    }
    if (i < n) y[i] += alpha * x[i];
}
