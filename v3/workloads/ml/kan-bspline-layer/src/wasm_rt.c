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

float rt_sqrtf(float x) {
    return __builtin_sqrtf(x);
}

static float rt_expf_local(float x) {
    if (x < -80.0f) return 0.0f;
    if (x > 80.0f) x = 80.0f;
    const float LOG2E = 1.4426950408889634f;
    const float LN2 = 0.6931471805599453f;
    float k_f = __builtin_floorf(x * LOG2E + 0.5f);
    int32_t k = (int32_t)k_f;
    float r = x - k_f * LN2;
    float p = 1.0f + r * (1.0f + r * (0.5f + r * (0.16666667f + r * (0.041666668f + r * 0.008333334f))));
    uint32_t scale_bits = (uint32_t)(k + 127) << 23;
    float scale;
    memcpy(&scale, &scale_bits, sizeof(float));
    return p * scale;
}

float rt_siluf(float x) {
    float sig = (x >= 0.0f)
        ? (1.0f / (1.0f + rt_expf_local(-x)))
        : (rt_expf_local(x) / (1.0f + rt_expf_local(x)));
    return x * sig;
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
    const float PI_HALF_1 = 1.5707963705062866f;
    const float PI_HALF_2 = -4.371139000186242e-8f;
    float k_f = __builtin_floorf(x * TWO_OVER_PI + 0.5f);
    int32_t q = (int32_t)k_f;
    float r = (x - k_f * PI_HALF_1) - k_f * PI_HALF_2;
    float sv = sin_poly(r);
    float cv = cos_poly(r);
    switch (q & 3) {
        case 0: return sv;
        case 1: return cv;
        case 2: return -sv;
        default: return -cv;
    }
}

float rt_cosf(float x) {
    const float TWO_OVER_PI = 0.6366197723675814f;
    const float PI_HALF_1 = 1.5707963705062866f;
    const float PI_HALF_2 = -4.371139000186242e-8f;
    float k_f = __builtin_floorf(x * TWO_OVER_PI + 0.5f);
    int32_t q = (int32_t)k_f;
    float r = (x - k_f * PI_HALF_1) - k_f * PI_HALF_2;
    float sv = sin_poly(r);
    float cv = cos_poly(r);
    switch (q & 3) {
        case 0: return cv;
        case 1: return -sv;
        case 2: return -cv;
        default: return sv;
    }
}

float rt_dot_f32(const float *a, const float *b, size_t n) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(&a[i]), wasm_v128_load(&b[i])));
    }
    float s = (wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1)) +
              (wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3));
    for (; i < n; i++) s += a[i] * b[i];
    return s;
}
