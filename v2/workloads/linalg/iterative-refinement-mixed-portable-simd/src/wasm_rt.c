#include <stddef.h>
#include <stdint.h>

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

double glorp_sqrt(double x) {
    return __builtin_sqrt(x);
}

/* Deterministic range-reduced minimax trig so zero host math imports are needed */
static double reduce_pi(double x, int *quad) {
    const double TWO_OVER_PI = 0.6366197723675813430755;
    const double PI_HALF = 1.5707963267948966192313;
    double k_real = x * TWO_OVER_PI;
    long long k = (long long)(k_real >= 0.0 ? k_real + 0.5 : k_real - 0.5);
    *quad = (int)(k & 3);
    return x - (double)k * PI_HALF;
}

static double sin_poly(double r) {
    double r2 = r * r;
    return r * (1.0 + r2 * (-0.16666666666666632435 + r2 * (0.00833333333333302325 + r2 * (-0.00019841269841201856 + r2 * 2.7557319210152756e-6))));
}

static double cos_poly(double r) {
    double r2 = r * r;
    return 1.0 + r2 * (-0.5 + r2 * (0.041666666666666644 + r2 * (-0.001388888888888688 + r2 * 2.4801587301508e-5)));
}

double glorp_sin(double x) {
    int q = 0;
    double r = reduce_pi(x, &q);
    switch (q) {
        case 0: return sin_poly(r);
        case 1: return cos_poly(r);
        case 2: return -sin_poly(r);
        default: return -cos_poly(r);
    }
}

double glorp_cos(double x) {
    int q = 0;
    double r = reduce_pi(x, &q);
    switch (q) {
        case 0: return cos_poly(r);
        case 1: return -sin_poly(r);
        case 2: return -cos_poly(r);
        default: return sin_poly(r);
    }
}
