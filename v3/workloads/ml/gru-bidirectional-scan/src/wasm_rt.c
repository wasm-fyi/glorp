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

float rt_expf(float x) {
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

float rt_sigmoidf(float x) {
    if (x >= 0.0f) {
        float e = rt_expf(-x);
        return 1.0f / (1.0f + e);
    } else {
        float e = rt_expf(x);
        return e / (1.0f + e);
    }
}

float rt_tanhf(float x) {
    if (x > 20.0f) return 1.0f;
    if (x < -20.0f) return -1.0f;
    float e2 = rt_expf(2.0f * x);
    return (e2 - 1.0f) / (e2 + 1.0f);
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

void rt_matvec_bias(const float *mat, const float *vec, const float *bias,
                    float *out_vec, size_t rows, size_t cols) {
    for (size_t r = 0; r < rows; r++) {
        const float *row = &mat[r * cols];
        v128_t acc = wasm_f32x4_splat(0.0f);
        size_t c = 0;
        for (; c + 4 <= cols; c += 4) {
            v128_t vm = wasm_v128_load(&row[c]);
            v128_t vv = wasm_v128_load(&vec[c]);
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(vm, vv));
        }
        float s = (wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1)) +
                  (wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3));
        for (; c < cols; c++) s += row[c] * vec[c];
        out_vec[r] = s + bias[r];
    }
}

void rt_matvec_add(const float *mat, const float *vec,
                   float *inout_vec, size_t rows, size_t cols) {
    for (size_t r = 0; r < rows; r++) {
        const float *row = &mat[r * cols];
        v128_t acc = wasm_f32x4_splat(0.0f);
        size_t c = 0;
        for (; c + 4 <= cols; c += 4) {
            v128_t vm = wasm_v128_load(&row[c]);
            v128_t vv = wasm_v128_load(&vec[c]);
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(vm, vv));
        }
        float s = (wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1)) +
                  (wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3));
        for (; c < cols; c++) s += row[c] * vec[c];
        inout_vec[r] += s;
    }
}
