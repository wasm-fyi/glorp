#pragma once

#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <math.h>

namespace img {

enum class Kernel {
    Bilinear,
    CatmullRom,       // B = 0.0, C = 0.5
    MitchellNetravali // B = 1/3, C = 1/3
};

struct Tap4 {
    int32_t idx[4];
    int32_t w[4]; // Q14 fixed-point weights summing to 16384
};

static inline int32_t clamp_i32(int32_t v, int32_t lo, int32_t hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline float cubic_bc(float x, float B, float C) {
    float ax = fabsf(x);
    if (ax < 1.0f) {
        return ((12.0f - 9.0f * B - 6.0f * C) * (ax * ax * ax) +
                (-18.0f + 12.0f * B + 6.0f * C) * (ax * ax) +
                (6.0f - 2.0f * B)) * (1.0f / 6.0f);
    }
    if (ax < 2.0f) {
        return ((-B - 6.0f * C) * (ax * ax * ax) +
                (6.0f * B + 30.0f * C) * (ax * ax) +
                (-12.0f * B - 48.0f * C) * ax +
                (8.0f * B + 24.0f * C)) * (1.0f / 6.0f);
    }
    return 0.0f;
}

static inline float eval_kernel(float x, Kernel k) {
    switch (k) {
        case Kernel::Bilinear: {
            float ax = fabsf(x);
            return ax < 1.0f ? (1.0f - ax) : 0.0f;
        }
        case Kernel::CatmullRom:
            return cubic_bc(x, 0.0f, 0.5f);
        case Kernel::MitchellNetravali:
            return cubic_bc(x, 1.0f / 3.0f, 1.0f / 3.0f);
    }
    return 0.0f;
}

static inline void build_axis_lut(
    int32_t src_len,
    int32_t dst_len,
    Kernel kernel,
    Tap4* out_lut
) {
    const float scale = static_cast<float>(dst_len) / static_cast<float>(src_len);
    const float filter_scale = (scale < 1.0f) ? scale : 1.0f;
    const float inv_scale = 1.0f / static_cast<float>(dst_len) * static_cast<float>(src_len);
    const int32_t Q14 = 16384;

    for (int32_t d = 0; d < dst_len; ++d) {
        // Pixel-center mapping: (d + 0.5) * (src_len / dst_len) - 0.5
        float center = (static_cast<float>(d) + 0.5f) * inv_scale - 0.5f;
        int32_t base = static_cast<int32_t>(floorf(center)) - 1;

        float raw[4];
        float sum = 0.0f;
        for (int t = 0; t < 4; ++t) {
            int32_t s = base + t;
            float dist = (static_cast<float>(s) - center) * filter_scale;
            float w = eval_kernel(dist, kernel);
            raw[t] = w;
            sum += w;
            out_lut[d].idx[t] = clamp_i32(s, 0, src_len - 1);
        }

        if (fabsf(sum) < 1e-6f) {
            out_lut[d].w[0] = 0;
            out_lut[d].w[1] = Q14;
            out_lut[d].w[2] = 0;
            out_lut[d].w[3] = 0;
            continue;
        }

        int32_t qsum = 0;
        for (int t = 0; t < 4; ++t) {
            float norm = (raw[t] / sum) * static_cast<float>(Q14);
            int32_t qi = static_cast<int32_t>(norm >= 0.0f ? (norm + 0.5f) : (norm - 0.5f));
            out_lut[d].w[t] = qi;
            qsum += qi;
        }
        // Adjust center tap so weights sum identically to Q14
        out_lut[d].w[1] += (Q14 - qsum);
    }
}

// Premultiply RGBA8 into Q8 premultiplied RGBA (int32_t[4] per pixel)
static inline void premultiply_rgba(const uint8_t* src, int32_t* premul, int32_t count) {
    for (int32_t i = 0; i < count; ++i) {
        int32_t r = src[i * 4 + 0];
        int32_t g = src[i * 4 + 1];
        int32_t b = src[i * 4 + 2];
        int32_t a = src[i * 4 + 3];
        // Scale by alpha (0..255) -> (0..65025), shift by 0 (keep high precision)
        premul[i * 4 + 0] = r * a;
        premul[i * 4 + 1] = g * a;
        premul[i * 4 + 2] = b * a;
        premul[i * 4 + 3] = a * 255;
    }
}

static inline void resample_separable(
    const uint8_t* src_rgba,
    int32_t src_w,
    int32_t src_h,
    uint8_t* dst_rgba,
    int32_t dst_w,
    int32_t dst_h,
    Kernel kernel
) {
    Tap4* lut_x = static_cast<Tap4*>(malloc(static_cast<size_t>(dst_w) * sizeof(Tap4)));
    Tap4* lut_y = static_cast<Tap4*>(malloc(static_cast<size_t>(dst_h) * sizeof(Tap4)));
    int32_t* premul = static_cast<int32_t*>(malloc(static_cast<size_t>(src_w * src_h * 4) * sizeof(int32_t)));
    int32_t* tmp = static_cast<int32_t*>(malloc(static_cast<size_t>(dst_w * src_h * 4) * sizeof(int32_t)));

    build_axis_lut(src_w, dst_w, kernel, lut_x);
    build_axis_lut(src_h, dst_h, kernel, lut_y);
    premultiply_rgba(src_rgba, premul, src_w * src_h);

    // Pass 1: Horizontal 4-tap convolution (src_w x src_h -> dst_w x src_h)
    for (int32_t y = 0; y < src_h; ++y) {
        const int32_t* srow = premul + (y * src_w) * 4;
        int32_t* trow = tmp + (y * dst_w) * 4;
        for (int32_t x = 0; x < dst_w; ++x) {
            const Tap4& tap = lut_x[x];
            int64_t acc[4] = {0, 0, 0, 0};
            for (int t = 0; t < 4; ++t) {
                const int32_t* p = srow + tap.idx[t] * 4;
                int64_t w = tap.w[t];
                acc[0] += w * p[0];
                acc[1] += w * p[1];
                acc[2] += w * p[2];
                acc[3] += w * p[3];
            }
            for (int c = 0; c < 4; ++c) {
                int64_t v = (acc[c] + (acc[c] >= 0 ? 8192 : -8192)) >> 14;
                trow[x * 4 + c] = static_cast<int32_t>(clamp_i32(static_cast<int32_t>(v), 0, 255 * 255));
            }
        }
    }

    // Pass 2: Vertical 4-tap convolution + un-premultiply alpha (dst_w x src_h -> dst_w x dst_h)
    for (int32_t y = 0; y < dst_h; ++y) {
        const Tap4& tap = lut_y[y];
        const int32_t* r0 = tmp + (tap.idx[0] * dst_w) * 4;
        const int32_t* r1 = tmp + (tap.idx[1] * dst_w) * 4;
        const int32_t* r2 = tmp + (tap.idx[2] * dst_w) * 4;
        const int32_t* r3 = tmp + (tap.idx[3] * dst_w) * 4;
        uint8_t* drow = dst_rgba + (y * dst_w) * 4;

        for (int32_t x = 0; x < dst_w; ++x) {
            const int32_t off = x * 4;
            int64_t acc[4];
            for (int c = 0; c < 4; ++c) {
                acc[c] = static_cast<int64_t>(tap.w[0]) * r0[off + c]
                       + static_cast<int64_t>(tap.w[1]) * r1[off + c]
                       + static_cast<int64_t>(tap.w[2]) * r2[off + c]
                       + static_cast<int64_t>(tap.w[3]) * r3[off + c];
            }
            int32_t alpha_scaled = static_cast<int32_t>((acc[3] + 8192) >> 14);
            alpha_scaled = clamp_i32(alpha_scaled, 0, 255 * 255);
            int32_t a8 = clamp_i32((alpha_scaled + 127) / 255, 0, 255);

            if (a8 == 0 || alpha_scaled == 0) {
                drow[off + 0] = 0;
                drow[off + 1] = 0;
                drow[off + 2] = 0;
                drow[off + 3] = 0;
            } else {
                for (int c = 0; c < 3; ++c) {
                    int32_t pm = static_cast<int32_t>((acc[c] + 8192) >> 14);
                    pm = clamp_i32(pm, 0, alpha_scaled);
                    int32_t ch = (pm * 255 + (alpha_scaled >> 1)) / alpha_scaled;
                    drow[off + c] = static_cast<uint8_t>(clamp_i32(ch, 0, 255));
                }
                drow[off + 3] = static_cast<uint8_t>(a8);
            }
        }
    }

    free(tmp);
    free(premul);
    free(lut_y);
    free(lut_x);
}

} // namespace img
