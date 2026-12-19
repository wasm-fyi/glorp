#include "msrcr.h"
#include "glorp_shim.h"

#include <math.h>
#include <wasm_simd128.h>

static void build_gaussian_kernel(float sigma, float *kernel, int *out_radius) {
    int radius = (int)(sigma * 2.5f + 0.5f);
    if (radius < 2) radius = 2;
    if (radius > 48) radius = 48;
    *out_radius = radius;

    float sum = 0.0f;
    float inv_2s2 = 1.0f / (2.0f * sigma * sigma);
    for (int k = -radius; k <= radius; k++) {
        float w = expf(-(float)(k * k) * inv_2s2);
        kernel[k + radius] = w;
        sum += w;
    }
    float inv_sum = 1.0f / sum;
    for (int i = 0; i <= 2 * radius; i++) {
        kernel[i] *= inv_sum;
    }
}

static void gaussian_blur_separable(const float *src,
                                    float *tmp,
                                    float *dst,
                                    int w,
                                    int h,
                                    const float *kernel,
                                    int radius) {
    const int klen = 2 * radius + 1;

    // Horizontal pass with edge clamping
    for (int y = 0; y < h; y++) {
        const float *row = src + y * w;
        float *trow = tmp + y * w;

        // Left border
        for (int x = 0; x < radius && x < w; x++) {
            float acc = 0.0f;
            for (int k = -radius; k <= radius; k++) {
                int sx = x + k;
                if (sx < 0) sx = 0;
                if (sx >= w) sx = w - 1;
                acc += row[sx] * kernel[k + radius];
            }
            trow[x] = acc;
        }

        // Interior: SIMD relaxed FMA 4 pixels at a time
        int x = radius;
        int x_end = w - radius;
        for (; x + 4 <= x_end; x += 4) {
            v128_t acc = wasm_f32x4_splat(0.0f);
            for (int k = 0; k < klen; k++) {
                v128_t kw = wasm_f32x4_splat(kernel[k]);
                v128_t px = wasm_v128_load(row + x + k - radius);
                acc = wasm_f32x4_relaxed_madd(px, kw, acc);
            }
            wasm_v128_store(trow + x, acc);
        }
        for (; x < x_end; x++) {
            float acc = 0.0f;
            for (int k = 0; k < klen; k++) {
                acc += row[x + k - radius] * kernel[k];
            }
            trow[x] = acc;
        }

        // Right border
        for (int rx = (x_end > radius ? x_end : radius); rx < w; rx++) {
            float acc = 0.0f;
            for (int k = -radius; k <= radius; k++) {
                int sx = rx + k;
                if (sx < 0) sx = 0;
                if (sx >= w) sx = w - 1;
                acc += row[sx] * kernel[k + radius];
            }
            trow[rx] = acc;
        }
    }

    // Vertical pass: vectorize across 4 columns at a time using relaxed_madd
    for (int y = 0; y < h; y++) {
        float *drow = dst + y * w;
        int x = 0;
        for (; x + 4 <= w; x += 4) {
            v128_t acc = wasm_f32x4_splat(0.0f);
            for (int k = -radius; k <= radius; k++) {
                int sy = y + k;
                if (sy < 0) sy = 0;
                if (sy >= h) sy = h - 1;
                v128_t kw = wasm_f32x4_splat(kernel[k + radius]);
                v128_t px = wasm_v128_load(tmp + sy * w + x);
                acc = wasm_f32x4_relaxed_madd(px, kw, acc);
            }
            wasm_v128_store(drow + x, acc);
        }
        for (; x < w; x++) {
            float acc = 0.0f;
            for (int k = -radius; k <= radius; k++) {
                int sy = y + k;
                if (sy < 0) sy = 0;
                if (sy >= h) sy = h - 1;
                acc += tmp[sy * w + x] * kernel[k + radius];
            }
            drow[x] = acc;
        }
    }
}

static void simplest_color_balance_channel(const float *plane,
                                           uint8_t *dst_rgb,
                                           int channel_offset,
                                           size_t n,
                                           float low_clip,
                                           float high_clip,
                                           uint64_t *hash_acc) {
    v128_t vmin = wasm_f32x4_splat(1e30f);
    v128_t vmax = wasm_f32x4_splat(-1e30f);
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t v = wasm_v128_load(plane + i);
        vmin = wasm_f32x4_relaxed_min(vmin, v);
        vmax = wasm_f32x4_relaxed_max(vmax, v);
    }
    float pmin = wasm_f32x4_extract_lane(vmin, 0);
    float t1 = wasm_f32x4_extract_lane(vmin, 1);
    float t2 = wasm_f32x4_extract_lane(vmin, 2);
    float t3 = wasm_f32x4_extract_lane(vmin, 3);
    if (t1 < pmin) pmin = t1;
    if (t2 < pmin) pmin = t2;
    if (t3 < pmin) pmin = t3;

    float pmax = wasm_f32x4_extract_lane(vmax, 0);
    t1 = wasm_f32x4_extract_lane(vmax, 1);
    t2 = wasm_f32x4_extract_lane(vmax, 2);
    t3 = wasm_f32x4_extract_lane(vmax, 3);
    if (t1 > pmax) pmax = t1;
    if (t2 > pmax) pmax = t2;
    if (t3 > pmax) pmax = t3;

    for (; i < n; i++) {
        if (plane[i] < pmin) pmin = plane[i];
        if (plane[i] > pmax) pmax = plane[i];
    }

    float span = pmax - pmin;
    if (span < 1e-6f) span = 1e-6f;

    enum { HIST_BINS = 1024 };
    uint32_t hist[HIST_BINS];
    for (int b = 0; b < HIST_BINS; b++) hist[b] = 0;

    float inv_span = (float)(HIST_BINS - 1) / span;
    for (size_t k = 0; k < n; k++) {
        int bin = (int)((plane[k] - pmin) * inv_span);
        if (bin < 0) bin = 0;
        if (bin >= HIST_BINS) bin = HIST_BINS - 1;
        hist[bin]++;
    }

    uint32_t low_target = (uint32_t)(low_clip * (float)n);
    uint32_t high_target = (uint32_t)(high_clip * (float)n);
    uint32_t cum = 0;
    int low_bin = 0;
    int high_bin = HIST_BINS - 1;
    int found_low = 0;
    for (int b = 0; b < HIST_BINS; b++) {
        cum += hist[b];
        if (!found_low && cum >= low_target) {
            low_bin = b;
            found_low = 1;
        }
        if (cum >= high_target) {
            high_bin = b;
            break;
        }
    }
    if (high_bin <= low_bin) high_bin = low_bin + 1;

    float cmin = pmin + ((float)low_bin / (float)(HIST_BINS - 1)) * span;
    float cmax = pmin + ((float)high_bin / (float)(HIST_BINS - 1)) * span;
    float scale = 255.0f / (cmax - cmin);

    v128_t v_cmin = wasm_f32x4_splat(cmin);
    v128_t v_scale = wasm_f32x4_splat(scale);
    v128_t v_zero = wasm_f32x4_splat(0.0f);
    v128_t v_255 = wasm_f32x4_splat(255.0f);
    v128_t v_half = wasm_f32x4_splat(0.5f);

    size_t k = 0;
    for (; k + 4 <= n; k += 4) {
        v128_t val = wasm_v128_load(plane + k);
        v128_t norm = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(val, v_cmin), v_scale, v_half);
        norm = wasm_f32x4_relaxed_max(v_zero, wasm_f32x4_relaxed_min(v_255, norm));
        v128_t qi = wasm_i32x4_trunc_sat_f32x4(norm);
        dst_rgb[(k + 0) * 3 + channel_offset] = (uint8_t)wasm_i32x4_extract_lane(qi, 0);
        dst_rgb[(k + 1) * 3 + channel_offset] = (uint8_t)wasm_i32x4_extract_lane(qi, 1);
        dst_rgb[(k + 2) * 3 + channel_offset] = (uint8_t)wasm_i32x4_extract_lane(qi, 2);
        dst_rgb[(k + 3) * 3 + channel_offset] = (uint8_t)wasm_i32x4_extract_lane(qi, 3);
    }
    for (; k < n; k++) {
        float v = (plane[k] - cmin) * scale + 0.5f;
        if (v < 0.0f) v = 0.0f;
        if (v > 255.0f) v = 255.0f;
        dst_rgb[k * 3 + channel_offset] = (uint8_t)v;
    }

    *hash_acc = glorp_fnv1a64_u64(*hash_acc, (uint64_t)low_bin);
    *hash_acc = glorp_fnv1a64_u64(*hash_acc, (uint64_t)high_bin);
}

void msrcr_enhance(const ImagePlanesF32 *src,
                   uint8_t *dst_rgb,
                   const MsrcrParams *params,
                   uint64_t *out_stats_hash) {
    const int w = src->width;
    const int h = src->height;
    const size_t n = (size_t)w * (size_t)h;

    float *tmp = (float *)glorp_malloc(n * sizeof(float));
    float *blur = (float *)glorp_malloc(n * sizeof(float));
    float *msr_r = (float *)glorp_calloc(n, sizeof(float));
    float *msr_g = (float *)glorp_calloc(n, sizeof(float));
    float *msr_b = (float *)glorp_calloc(n, sizeof(float));
    float *log_sum = (float *)glorp_malloc(n * sizeof(float));

    const float *channels[3] = { src->r, src->g, src->b };
    float *msr_planes[3] = { msr_r, msr_g, msr_b };

    // Precompute log(R + G + B + 3.0) for Color Restoration Function
    for (size_t i = 0; i < n; i++) {
        float s = src->r[i] + src->g[i] + src->b[i] + 3.0f;
        log_sum[i] = logf(s);
    }

    // 3-Scale Retinex accumulation
    float kernel[128];
    for (int s = 0; s < 3; s++) {
        int radius = 0;
        build_gaussian_kernel(params->sigmas[s], kernel, &radius);
        float weight = params->weights[s];

        for (int c = 0; c < 3; c++) {
            const float *in_plane = channels[c];
            float *out_msr = msr_planes[c];
            gaussian_blur_separable(in_plane, tmp, blur, w, h, kernel, radius);

            for (size_t i = 0; i < n; i++) {
                float lx = logf(in_plane[i] + 1.0f);
                float lb = logf(blur[i] + 1.0f);
                out_msr[i] += weight * (lx - lb);
            }
        }
    }

    // Color Restoration Function + Canonical Gain/Offset via Relaxed SIMD FMA
    const v128_t v_beta = wasm_f32x4_splat(params->beta);
    const v128_t v_gain = wasm_f32x4_splat(params->gain);
    const v128_t v_offset = wasm_f32x4_splat(params->offset);

    for (int c = 0; c < 3; c++) {
        const float *in_plane = channels[c];
        float *out_msr = msr_planes[c];

        // Compute log(alpha * I_c) into tmp first, then apply relaxed FMA
        for (size_t i = 0; i < n; i++) {
            tmp[i] = logf(params->alpha * (in_plane[i] + 1.0f));
        }

        size_t i = 0;
        for (; i + 4 <= n; i += 4) {
            v128_t v_la = wasm_v128_load(tmp + i);
            v128_t v_ls = wasm_v128_load(log_sum + i);
            v128_t v_crf = wasm_f32x4_mul(v_beta, wasm_f32x4_sub(v_la, v_ls));
            v128_t v_m = wasm_v128_load(out_msr + i);
            v128_t v_res = wasm_f32x4_relaxed_madd(v_crf, v_m, v_offset);
            v_res = wasm_f32x4_mul(v_gain, v_res);
            wasm_v128_store(out_msr + i, v_res);
        }
        for (; i < n; i++) {
            float crf = params->beta * (tmp[i] - log_sum[i]);
            out_msr[i] = params->gain * (crf * out_msr[i] + params->offset);
        }
    }

    uint64_t h_acc = glorp_fnv1a64_init();
    for (int c = 0; c < 3; c++) {
        simplest_color_balance_channel(
            msr_planes[c],
            dst_rgb,
            c,
            n,
            params->low_clip,
            params->high_clip,
            &h_acc
        );
    }
    *out_stats_hash = h_acc;
}
