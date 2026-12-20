#include "dwt.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

#define CDF_ALPHA (-1.586134342059924f)
#define CDF_BETA  (-0.052980118572961f)
#define CDF_GAMMA ( 0.882911075530934f)
#define CDF_DELTA ( 0.443506852043971f)
#define CDF_K     ( 1.230174104914001f)
#define CDF_INV_K ( 0.812893066115961f)

static void dwt97_fwd_1d(const float *in, float *low, float *high, int n) {
    int half = n >> 1;
    float s[DWT_W];
    float d[DWT_W];
    for (int i = 0; i < half; i++) {
        s[i] = in[2 * i];
        d[i] = in[2 * i + 1];
    }
    // Step 1 (Predict alpha)
    for (int i = 0; i < half; i++) {
        float sr = (i + 1 < half) ? s[i + 1] : s[half - 1];
        d[i] += CDF_ALPHA * (s[i] + sr);
    }
    // Step 2 (Update beta)
    for (int i = 0; i < half; i++) {
        float dl = (i > 0) ? d[i - 1] : d[0];
        s[i] += CDF_BETA * (dl + d[i]);
    }
    // Step 3 (Predict gamma)
    for (int i = 0; i < half; i++) {
        float sr = (i + 1 < half) ? s[i + 1] : s[half - 1];
        d[i] += CDF_GAMMA * (s[i] + sr);
    }
    // Step 4 (Update delta) + scaling
    for (int i = 0; i < half; i++) {
        float dl = (i > 0) ? d[i - 1] : d[0];
        low[i] = (s[i] + CDF_DELTA * (dl + d[i])) * CDF_INV_K;
        high[i] = d[i] * CDF_K;
    }
}

static void dwt97_inv_1d(const float *low, const float *high, float *out, int n) {
    int half = n >> 1;
    float s[DWT_W];
    float d[DWT_W];
    for (int i = 0; i < half; i++) {
        s[i] = low[i] * CDF_K;
        d[i] = high[i] * CDF_INV_K;
    }
    // Undo Step 4 (-delta)
    for (int i = 0; i < half; i++) {
        float dl = (i > 0) ? d[i - 1] : d[0];
        s[i] -= CDF_DELTA * (dl + d[i]);
    }
    // Undo Step 3 (-gamma)
    for (int i = 0; i < half; i++) {
        float sr = (i + 1 < half) ? s[i + 1] : s[half - 1];
        d[i] -= CDF_GAMMA * (s[i] + sr);
    }
    // Undo Step 2 (-beta)
    for (int i = 0; i < half; i++) {
        float dl = (i > 0) ? d[i - 1] : d[0];
        s[i] -= CDF_BETA * (dl + d[i]);
    }
    // Undo Step 1 (-alpha)
    for (int i = 0; i < half; i++) {
        float sr = (i + 1 < half) ? s[i + 1] : s[half - 1];
        d[i] -= CDF_ALPHA * (s[i] + sr);
        out[2 * i] = s[i];
        out[2 * i + 1] = d[i];
    }
}

static void lifting_step_simd(float *a, const float *b, int half, int w, float coeff, int forward_shift) {
    const v128_t c_v = wasm_f32x4_splat(coeff);
    for (int i = 0; i < half; i++) {
        int b0_idx = i;
        int b1_idx = forward_shift
            ? ((i + 1 < half) ? (i + 1) : (half - 1))
            : ((i > 0) ? (i - 1) : 0);
        float *dst = a + i * w;
        const float *b0 = b + b0_idx * w;
        const float *b1 = b + b1_idx * w;
        for (int x = 0; x < w; x += 4) {
            v128_t va = wasm_v128_load(dst + x);
            v128_t sum = wasm_f32x4_add(wasm_v128_load(b0 + x), wasm_v128_load(b1 + x));
            wasm_v128_store(dst + x, wasm_f32x4_add(va, wasm_f32x4_mul(c_v, sum)));
        }
    }
}

static void dwt97_fwd_cols_simd(float *plane, int stride, int w, int h) {
    int half = h >> 1;
    float *s = (float *)glorp_malloc((size_t)half * (size_t)w * sizeof(float));
    float *d = (float *)glorp_malloc((size_t)half * (size_t)w * sizeof(float));

    for (int i = 0; i < half; i++) {
        for (int x = 0; x < w; x += 4) {
            wasm_v128_store(s + i * w + x, wasm_v128_load(plane + (2 * i) * stride + x));
            wasm_v128_store(d + i * w + x, wasm_v128_load(plane + (2 * i + 1) * stride + x));
        }
    }

    lifting_step_simd(d, s, half, w, CDF_ALPHA, 1);
    lifting_step_simd(s, d, half, w, CDF_BETA,  0);
    lifting_step_simd(d, s, half, w, CDF_GAMMA, 1);
    lifting_step_simd(s, d, half, w, CDF_DELTA, 0);

    const v128_t vk = wasm_f32x4_splat(CDF_K);
    const v128_t vik = wasm_f32x4_splat(CDF_INV_K);
    for (int i = 0; i < half; i++) {
        for (int x = 0; x < w; x += 4) {
            wasm_v128_store(plane + i * stride + x,
                wasm_f32x4_mul(wasm_v128_load(s + i * w + x), vik));
            wasm_v128_store(plane + (half + i) * stride + x,
                wasm_f32x4_mul(wasm_v128_load(d + i * w + x), vk));
        }
    }
}

static void dwt97_inv_cols_simd(float *plane, int stride, int w, int h) {
    int half = h >> 1;
    float *s = (float *)glorp_malloc((size_t)half * (size_t)w * sizeof(float));
    float *d = (float *)glorp_malloc((size_t)half * (size_t)w * sizeof(float));

    const v128_t vk = wasm_f32x4_splat(CDF_K);
    const v128_t vik = wasm_f32x4_splat(CDF_INV_K);
    for (int i = 0; i < half; i++) {
        for (int x = 0; x < w; x += 4) {
            wasm_v128_store(s + i * w + x,
                wasm_f32x4_mul(wasm_v128_load(plane + i * stride + x), vk));
            wasm_v128_store(d + i * w + x,
                wasm_f32x4_mul(wasm_v128_load(plane + (half + i) * stride + x), vik));
        }
    }

    lifting_step_simd(s, d, half, w, -CDF_DELTA, 0);
    lifting_step_simd(d, s, half, w, -CDF_GAMMA, 1);
    lifting_step_simd(s, d, half, w, -CDF_BETA,  0);
    lifting_step_simd(d, s, half, w, -CDF_ALPHA, 1);

    for (int i = 0; i < half; i++) {
        for (int x = 0; x < w; x += 4) {
            wasm_v128_store(plane + (2 * i) * stride + x, wasm_v128_load(s + i * w + x));
            wasm_v128_store(plane + (2 * i + 1) * stride + x, wasm_v128_load(d + i * w + x));
        }
    }
}

void dwt97_forward_2d(float *plane, int stride, int width, int height, int levels) {
    float row_buf[DWT_W];
    for (int lvl = 0; lvl < levels; lvl++) {
        int w = width >> lvl;
        int h = height >> lvl;
        int half_w = w >> 1;
        for (int y = 0; y < h; y++) {
            float *row = plane + y * stride;
            for (int x = 0; x < w; x++) row_buf[x] = row[x];
            dwt97_fwd_1d(row_buf, row, row + half_w, w);
        }
        dwt97_fwd_cols_simd(plane, stride, w, h);
    }
}

void dwt97_quantize_subbands(float *plane, int stride, int width, int height, int levels, int32_t *q_out) {
    const int ll_w = width >> levels;
    const int ll_h = height >> levels;

    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x += 4) {
            v128_t vals = wasm_v128_load(plane + y * stride + x);
            float step = 0.5f;
            if (x >= ll_w || y >= ll_h) {
                int rx = x | y;
                int band_scale = 1;
                int t = width >> 1;
                while (t > ll_w && rx < t) {
                    band_scale <<= 1;
                    t >>= 1;
                }
                step = 1.25f / (float)band_scale;
                if (step < 0.25f) step = 0.25f;
            }
            v128_t inv_step = wasm_f32x4_splat(1.0f / step);
            v128_t step_v = wasm_f32x4_splat(step);
            v128_t qv = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(vals, inv_step));
            wasm_v128_store(q_out + y * stride + x, qv);
            // Dequantize in-place for lossy reconstruction test
            v128_t dq = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(qv), step_v);
            wasm_v128_store(plane + y * stride + x, dq);
        }
    }
}

void dwt97_inverse_2d(float *plane, int stride, int width, int height, int levels) {
    float row_buf[DWT_W];
    for (int lvl = levels - 1; lvl >= 0; lvl--) {
        int w = width >> lvl;
        int h = height >> lvl;
        int half_w = w >> 1;
        dwt97_inv_cols_simd(plane, stride, w, h);
        for (int y = 0; y < h; y++) {
            float *row = plane + y * stride;
            for (int x = 0; x < w; x++) row_buf[x] = row[x];
            dwt97_inv_1d(row_buf, row_buf + half_w, row, w);
        }
    }
}
