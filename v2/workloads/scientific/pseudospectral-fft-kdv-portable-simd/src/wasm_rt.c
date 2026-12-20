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

double rt_sqrt(double x) {
    return __builtin_sqrt(x);
}

double rt_fabs(double x) {
    return __builtin_fabs(x);
}

/* Deterministic range-reduced double-precision sin/cos */
static double sin_poly(double x) {
    double x2 = x * x;
    return x * (1.0 + x2 * (-0.16666666666666666 + x2 * (0.008333333333333333 +
        x2 * (-0.0001984126984126984 + x2 * (2.755731922398589e-6 - x2 * 2.505210838544172e-8)))));
}

static double cos_poly(double x) {
    double x2 = x * x;
    return 1.0 + x2 * (-0.5 + x2 * (0.041666666666666664 +
        x2 * (-0.001388888888888889 + x2 * (2.48015873015873e-5 - x2 * 2.755731922398589e-7))));
}

void rt_sincos(double x, double *s_out, double *c_out) {
    const double TWO_OVER_PI = 0.6366197723675814;
    const double PI_HALF_1 = 1.5707963267948966;
    const double PI_HALF_2 = 6.123233995736766e-17;

    double k_d = __builtin_floor(x * TWO_OVER_PI + 0.5);
    int64_t q = (int64_t)k_d;
    double r = (x - k_d * PI_HALF_1) - k_d * PI_HALF_2;
    double sv = sin_poly(r);
    double cv = cos_poly(r);
    switch (q & 3) {
        case 0: *s_out = sv;  *c_out = cv;  break;
        case 1: *s_out = cv;  *c_out = -sv; break;
        case 2: *s_out = -sv; *c_out = -cv; break;
        default:*s_out = -cv; *c_out = sv;  break;
    }
}

double rt_exp(double x) {
    if (x < -700.0) return 0.0;
    if (x > 700.0) x = 700.0;
    const double LOG2E = 1.4426950408889634;
    const double LN2_HI = 0.6931471803691238;
    const double LN2_LO = 1.9082149292705877e-10;
    double k_d = __builtin_floor(x * LOG2E + 0.5);
    int64_t k = (int64_t)k_d;
    double r = (x - k_d * LN2_HI) - k_d * LN2_LO;
    double p = 1.0 + r * (1.0 + r * (0.5 + r * (0.16666666666666666 +
        r * (0.041666666666666664 + r * (0.008333333333333333 +
        r * (0.001388888888888889 + r * 0.0001984126984126984))))));
    uint64_t scale_bits = (uint64_t)(k + 1023) << 52;
    double scale;
    memcpy(&scale, &scale_bits, sizeof(double));
    return p * scale;
}

double rt_sech2(double x) {
    double ax = __builtin_fabs(x);
    if (ax > 25.0) return 0.0;
    double e2 = rt_exp(-2.0 * ax);
    double inv_cosh = (2.0 * rt_exp(-ax)) / (1.0 + e2);
    return inv_cosh * inv_cosh;
}
