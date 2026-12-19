#include "lsd.hpp"

namespace lsd {

static inline int clamp_i(int v, int lo, int hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

void gaussian_blur_relaxed(const ImageF& src, ImageF& dst, float sigma) {
    const int w = src.width;
    const int h = src.height;
    dst.alloc(w, h);

    /* 5-tap symmetric Gaussian weights */
    float k[5];
    float sum = 0.0f;
    const float inv2s2 = 1.0f / (2.0f * sigma * sigma);
    for (int i = -2; i <= 2; ++i) {
        k[i + 2] = expf(-static_cast<float>(i * i) * inv2s2);
        sum += k[i + 2];
    }
    for (int i = 0; i < 5; ++i) k[i] /= sum;

    ImageF tmp;
    tmp.alloc(w, h);

    /* Horizontal pass */
    for (int y = 0; y < h; ++y) {
        const float* sr = &src.buf[static_cast<size_t>(y) * w];
        float* tr = &tmp.buf[static_cast<size_t>(y) * w];
        for (int x = 0; x < w; ++x) {
            float v = k[0] * sr[clamp_i(x - 2, 0, w - 1)] +
                      k[1] * sr[clamp_i(x - 1, 0, w - 1)] +
                      k[2] * sr[x] +
                      k[3] * sr[clamp_i(x + 1, 0, w - 1)] +
                      k[4] * sr[clamp_i(x + 2, 0, w - 1)];
            tr[x] = v;
        }
    }

    const v128_t vk0 = wasm_f32x4_splat(k[0]);
    const v128_t vk1 = wasm_f32x4_splat(k[1]);
    const v128_t vk2 = wasm_f32x4_splat(k[2]);

    /* Vertical pass using relaxed-SIMD FMA across 4 columns */
    for (int y = 0; y < h; ++y) {
        const float* r_2 = &tmp.buf[static_cast<size_t>(clamp_i(y - 2, 0, h - 1)) * w];
        const float* r_1 = &tmp.buf[static_cast<size_t>(clamp_i(y - 1, 0, h - 1)) * w];
        const float* r0  = &tmp.buf[static_cast<size_t>(y) * w];
        const float* r1  = &tmp.buf[static_cast<size_t>(clamp_i(y + 1, 0, h - 1)) * w];
        const float* r2  = &tmp.buf[static_cast<size_t>(clamp_i(y + 2, 0, h - 1)) * w];
        float* dr = &dst.buf[static_cast<size_t>(y) * w];

        int x = 0;
        for (; x + 4 <= w; x += 4) {
            v128_t a = wasm_f32x4_mul(vk2, wasm_v128_load(r0 + x));
            v128_t p1 = wasm_f32x4_add(wasm_v128_load(r_1 + x), wasm_v128_load(r1 + x));
            v128_t p0 = wasm_f32x4_add(wasm_v128_load(r_2 + x), wasm_v128_load(r2 + x));
            a = wasm_f32x4_relaxed_madd(vk1, p1, a);
            a = wasm_f32x4_relaxed_madd(vk0, p0, a);
            wasm_v128_store(dr + x, a);
        }
        for (; x < w; ++x) {
            dr[x] = k[2] * r0[x] + k[1] * (r_1[x] + r1[x]) + k[0] * (r_2[x] + r2[x]);
        }
    }

    glorp_free(tmp.buf.data);
}

void compute_ll_angle_and_bins(
    const ImageF& img,
    float threshold,
    ImageF& angles,
    ImageF& modgrad,
    Buffer<uint8_t>& used,
    BinIndex& bins,
    double& out_grad_energy
) {
    const int w = img.width;
    const int h = img.height;
    const size_t n = static_cast<size_t>(w) * h;

    angles.alloc(w, h);
    modgrad.alloc(w, h);
    used.alloc(n);

    for (size_t i = 0; i < n; ++i) {
        angles[i] = kNotDef;
        used[i] = kUsed;
    }

    float max_grad = 0.0f;
    double energy = 0.0;
    const v128_t vhalf = wasm_f32x4_splat(0.5f);
    v128_t vmax = wasm_f32x4_splat(0.0f);

    /* 2x2 gradient operator with relaxed-SIMD magnitude computation */
    for (int y = 0; y < h - 1; ++y) {
        const float* r0 = &img.buf[static_cast<size_t>(y) * w];
        const float* r1 = &img.buf[static_cast<size_t>(y + 1) * w];
        float* ang_r = &angles.buf[static_cast<size_t>(y) * w];
        float* mod_r = &modgrad.buf[static_cast<size_t>(y) * w];
        uint8_t* used_r = &used[static_cast<size_t>(y) * w];

        int x = 0;
        for (; x + 4 <= w - 1; x += 4) {
            v128_t a = wasm_v128_load(r0 + x);
            v128_t b = wasm_v128_load(r0 + x + 1);
            v128_t c = wasm_v128_load(r1 + x);
            v128_t d = wasm_v128_load(r1 + x + 1);

            v128_t bd = wasm_f32x4_add(b, d);
            v128_t ac = wasm_f32x4_add(a, c);
            v128_t cd = wasm_f32x4_add(c, d);
            v128_t ab = wasm_f32x4_add(a, b);

            v128_t gx = wasm_f32x4_mul(wasm_f32x4_sub(bd, ac), vhalf);
            v128_t gy = wasm_f32x4_mul(wasm_f32x4_sub(cd, ab), vhalf);
            v128_t n2 = wasm_f32x4_relaxed_madd(gx, gx, wasm_f32x4_mul(gy, gy));
            v128_t norm = wasm_f32x4_sqrt(n2);

            vmax = wasm_f32x4_relaxed_max(vmax, norm);
            wasm_v128_store(mod_r + x, norm);

            float gx_a[4], gy_a[4], nm_a[4];
            wasm_v128_store(gx_a, gx);
            wasm_v128_store(gy_a, gy);
            wasm_v128_store(nm_a, norm);

            for (int k = 0; k < 4; ++k) {
                float nm = nm_a[k];
                energy += static_cast<double>(nm);
                if (nm > threshold) {
                    ang_r[x + k] = atan2f_fast(gx_a[k], -gy_a[k]);
                    used_r[x + k] = kNotUsed;
                }
            }
        }
        for (; x < w - 1; ++x) {
            float a = r0[x], b = r0[x + 1], c = r1[x], d = r1[x + 1];
            float gx = 0.5f * ((b + d) - (a + c));
            float gy = 0.5f * ((c + d) - (a + b));
            float nm = sqrtf(gx * gx + gy * gy);
            mod_r[x] = nm;
            energy += static_cast<double>(nm);
            if (nm > max_grad) max_grad = nm;
            if (nm > threshold) {
                ang_r[x] = atan2f_fast(gx, -gy);
                used_r[x] = kNotUsed;
            }
        }
    }

    float max_arr[4];
    wasm_v128_store(max_arr, vmax);
    for (int k = 0; k < 4; ++k) {
        if (max_arr[k] > max_grad) max_grad = max_arr[k];
    }
    out_grad_energy = energy;

    /* Pseudo-ordered pixel binning into kNumBins buckets (descending magnitude) */
    bins.head.alloc(kNumBins);
    for (int b = 0; b < kNumBins; ++b) bins.head[b] = -1;
    bins.next.alloc(n);
    bins.coords.alloc(n);
    bins.count = 0;

    const float scale = (max_grad > 1e-6f) ? static_cast<float>(kNumBins - 1) / max_grad : 0.0f;
    for (int y = 0; y < h - 1; ++y) {
        for (int x = 0; x < w - 1; ++x) {
            size_t idx = static_cast<size_t>(y) * w + x;
            if (used[idx] == kNotUsed) {
                int bin = static_cast<int>(modgrad[idx] * scale);
                if (bin < 0) bin = 0;
                if (bin >= kNumBins) bin = kNumBins - 1;
                int32_t id = bins.count++;
                bins.coords[id] = { static_cast<int16_t>(x), static_cast<int16_t>(y) };
                bins.next[id] = bins.head[bin];
                bins.head[bin] = id;
            }
        }
    }
}

} // namespace lsd
