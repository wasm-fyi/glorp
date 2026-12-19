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

float rt_fabsf(float x) {
    return __builtin_fabsf(x);
}

/* Deterministic range-reduced Cody-Waite / Cephes-style sinf/cosf (identical across V8/Wasmtime) */
static float sin_poly(float x) {
    float x2 = x * x;
    return x * (1.0f + x2 * (-0.16666667f + x2 * (0.0083333338f + x2 * (-0.00019841270f + x2 * 2.7557319e-6f))));
}

static float cos_poly(float x) {
    float x2 = x * x;
    return 1.0f + x2 * (-0.5f + x2 * (0.041666668f + x2 * (-0.0013888889f + x2 * 2.4801587e-5f)));
}

void rt_sincosf(float x, float *s_out, float *c_out) {
    const float TWO_OVER_PI = 0.6366197723675814f;
    const float PI_HALF_1 = 1.5707963705062866f;
    const float PI_HALF_2 = -4.371139000186242e-8f;

    float k_f = __builtin_floorf(x * TWO_OVER_PI + 0.5f);
    int32_t q = (int32_t)k_f;
    float r = (x - k_f * PI_HALF_1) - k_f * PI_HALF_2;
    float sv = sin_poly(r);
    float cv = cos_poly(r);
    switch (q & 3) {
        case 0: *s_out = sv;  *c_out = cv;  break;
        case 1: *s_out = cv;  *c_out = -sv; break;
        case 2: *s_out = -sv; *c_out = -cv; break;
        default:*s_out = -cv; *c_out = sv;  break;
    }
}

float rt_sinf(float x) {
    float s, c;
    rt_sincosf(x, &s, &c);
    return s;
}

float rt_cosf(float x) {
    float s, c;
    rt_sincosf(x, &s, &c);
    return c;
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
    /* Multiply by 2^k via IEEE-754 bit construction */
    uint32_t scale_bits = (uint32_t)(k + 127) << 23;
    float scale;
    memcpy(&scale, &scale_bits, sizeof(float));
    return p * scale;
}

/*
 * Wasm 3.0 relaxed-simd 4-lane Blackman-Harris lobe splatting:
 * Adds (w[0..3] * amp_re, w[0..3] * amp_im) into dst_re[0..3], dst_im[0..3]
 * using f32x4.relaxed_madd.
 */
void rt_bh_splat_4x(float *dst_re, float *dst_im, const float *w4, float amp_re, float amp_im) {
    v128_t vw = wasm_v128_load(w4);
    v128_t vre = wasm_v128_load(dst_re);
    v128_t vim = wasm_v128_load(dst_im);
    v128_t var = wasm_f32x4_splat(amp_re);
    v128_t vai = wasm_f32x4_splat(amp_im);
    vre = wasm_f32x4_relaxed_madd(vw, var, vre);
    vim = wasm_f32x4_relaxed_madd(vw, vai, vim);
    wasm_v128_store(dst_re, vre);
    wasm_v128_store(dst_im, vim);
}

/*
 * Wasm 3.0 relaxed-simd overlap-add accumulation:
 * ola[i] += time[i] * synth_win[i]
 */
void rt_ola_accum(float *ola, const float *time_buf, const float *synth_win, size_t n) {
    for (size_t i = 0; i + 4 <= n; i += 4) {
        v128_t vo = wasm_v128_load(&ola[i]);
        v128_t vt = wasm_v128_load(&time_buf[i]);
        v128_t vw = wasm_v128_load(&synth_win[i]);
        vo = wasm_f32x4_relaxed_madd(vt, vw, vo);
        wasm_v128_store(&ola[i], vo);
    }
}
