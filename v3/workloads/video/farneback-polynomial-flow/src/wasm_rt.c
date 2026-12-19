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

static void rt_sincosf(float x, float *s_out, float *c_out) {
    const float TWO_OVER_PI = 0.6366197723675814f;
    const float PI_HALF_1 = 1.5707963705062866f;
    const float PI_HALF_2 = -4.371139000186242e-8f;
    float k_f = __builtin_floorf(x * TWO_OVER_PI + 0.5f);
    int32_t q = (int32_t)k_f;
    float r = (x - k_f * PI_HALF_1) - k_f * PI_HALF_2;
    float r2 = r * r;
    float sv = r * (1.0f + r2 * (-0.16666667f + r2 * (0.0083333338f + r2 * (-0.00019841270f + r2 * 2.7557319e-6f))));
    float cv = 1.0f + r2 * (-0.5f + r2 * (0.041666668f + r2 * (-0.0013888889f + r2 * 2.4801587e-5f)));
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

static inline int clampi_c(int v, int lo, int hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

/*
 * Horizontal 1D polynomial moment projection (sums 0, x, x^2 for 0th, 1st, 2nd order).
 * Emits 6 channels per pixel: [b0, b1_x, b2_xx, ... ] -> actually [sum_g, sum_xg, sum_xxg]
 * Wait: stores 3 moments (m0, m1, m2) per row in tmp6[0..2] (leaving 3 slots unused or exact 3).
 */
void rt_poly_horiz_5x(
    const float *src, float *tmp6, int w, int h,
    const float *g, const float *xg, const float *xxg)
{
    const int n = 5;
    for (int y = 0; y < h; y++) {
        const float *row = src + y * w;
        for (int x = 0; x < w; x++) {
            float m0 = row[x] * g[n];
            float m1 = 0.0f;
            float m2 = 0.0f;
            for (int k = 1; k <= n; k++) {
                float p_pos = row[clampi_c(x + k, 0, w - 1)];
                float p_neg = row[clampi_c(x - k, 0, w - 1)];
                m0 += (p_pos + p_neg) * g[n + k];
                m1 += (p_pos - p_neg) * xg[n + k];
                m2 += (p_pos + p_neg) * xxg[n + k];
            }
            float *out = tmp6 + (y * w + x) * 6;
            out[0] = m0;
            out[1] = m1;
            out[2] = m2;
        }
    }
}

void rt_poly_vert_solve(
    const float *tmp6, float *poly5, int w, int h,
    const float *g, const float *xg, const float *xxg,
    float ig11, float ig03, float ig33, float ig55)
{
    const int n = 5;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            const float *c0 = tmp6 + (y * w + x) * 6;
            float b0 = c0[0] * g[n];
            float bx = c0[1] * g[n];
            float bxx = c0[2] * g[n];
            float by = 0.0f;
            float byy = 0.0f;
            float bxy = 0.0f;

            for (int k = 1; k <= n; k++) {
                const float *p_pos = tmp6 + (clampi_c(y + k, 0, h - 1) * w + x) * 6;
                const float *p_neg = tmp6 + (clampi_c(y - k, 0, h - 1) * w + x) * 6;
                float gk = g[n + k];
                float xgk = xg[n + k];
                float xxgk = xxg[n + k];

                b0  += (p_pos[0] + p_neg[0]) * gk;
                bx  += (p_pos[1] + p_neg[1]) * gk;
                bxx += (p_pos[2] + p_neg[2]) * gk;
                by  += (p_pos[0] - p_neg[0]) * xgk;
                byy += (p_pos[0] + p_neg[0]) * xxgk;
                bxy += (p_pos[1] - p_neg[1]) * xgk;
            }

            float *out = poly5 + (y * w + x) * 5;
            out[0] = bx * ig11;
            out[1] = by * ig11;
            out[2] = b0 * ig03 + bxx * ig33;
            out[3] = b0 * ig03 + byy * ig33;
            out[4] = bxy * ig55;
        }
    }
}

/*
 * Separable 5-channel box+triangular smoothing over M using Wasm 3.0 relaxed-simd FMA.
 */
void rt_smooth_tensor_relaxed(
    const float *src5, float *tmp5, float *dst5, int w, int h, int half_win)
{
    float inv = 1.0f / (float)(2 * half_win + 1);
    v128_t vinv = wasm_f32x4_splat(inv);

    /* Horizontal pass */
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            v128_t acc03 = wasm_f32x4_splat(0.0f);
            float acc4 = 0.0f;
            for (int k = -half_win; k <= half_win; k++) {
                int sx = clampi_c(x + k, 0, w - 1);
                const float *p = src5 + (y * w + sx) * 5;
                v128_t v03 = wasm_v128_load(p);
                acc03 = wasm_f32x4_add(acc03, v03);
                acc4 += p[4];
            }
            float *out = tmp5 + (y * w + x) * 5;
            wasm_v128_store(out, wasm_f32x4_mul(acc03, vinv));
            out[4] = acc4 * inv;
        }
    }

    /* Vertical pass */
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            v128_t acc03 = wasm_f32x4_splat(0.0f);
            float acc4 = 0.0f;
            for (int k = -half_win; k <= half_win; k++) {
                int sy = clampi_c(y + k, 0, h - 1);
                const float *p = tmp5 + (sy * w + x) * 5;
                v128_t v03 = wasm_v128_load(p);
                acc03 = wasm_f32x4_relaxed_madd(v03, vinv, acc03);
                acc4 += p[4] * inv;
            }
            float *out = dst5 + (y * w + x) * 5;
            wasm_v128_store(out, acc03);
            out[4] = acc4;
        }
    }
}
