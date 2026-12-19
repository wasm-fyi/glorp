#include "espcn.hpp"

namespace espcn {

static inline int clamp_i(int v, int lo, int hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline float cubic_catmull_rom(float t) {
    float at = fabsf(t);
    if (at <= 1.0f) {
        return (1.5f * at - 2.5f) * at * at + 1.0f;
    } else if (at < 2.0f) {
        return ((-0.5f * at + 2.5f) * at - 4.0f) * at + 2.0f;
    }
    return 0.0f;
}

void bicubic_upsample_3x(const float* lr, int lr_w, int lr_h, float* hr) {
    const int hr_w = lr_w * 3;
    const int hr_h = lr_h * 3;

    for (int hy = 0; hy < hr_h; ++hy) {
        float sy = (static_cast<float>(hy) + 0.5f) / 3.0f - 0.5f;
        int iy = static_cast<int>(floorf(sy));
        float fy = sy - static_cast<float>(iy);
        float wy[4];
        for (int j = 0; j < 4; ++j) wy[j] = cubic_catmull_rom(fy - static_cast<float>(j - 1));

        for (int hx = 0; hx < hr_w; ++hx) {
            float sx = (static_cast<float>(hx) + 0.5f) / 3.0f - 0.5f;
            int ix = static_cast<int>(floorf(sx));
            float fx = sx - static_cast<float>(ix);

            float sum = 0.0f;
            for (int j = 0; j < 4; ++j) {
                int yy = clamp_i(iy + j - 1, 0, lr_h - 1);
                float row_s = 0.0f;
                for (int i = 0; i < 4; ++i) {
                    int xx = clamp_i(ix + i - 1, 0, lr_w - 1);
                    row_s += lr[yy * lr_w + xx] * cubic_catmull_rom(fx - static_cast<float>(i - 1));
                }
                sum += row_s * wy[j];
            }
            if (sum < 0.0f) sum = 0.0f;
            if (sum > 1.0f) sum = 1.0f;
            hr[hy * hr_w + hx] = sum;
        }
    }
}

void run_conv1_f32_to_u8q(
    const float* lr_y, int w, int h,
    const EspcnModel& m,
    TensorU8& feat1_q,
    float& out_act_scale
) {
    TensorF32 tmp;
    tmp.alloc_hwc(h, w, kC1);

    float max_act = 1e-4f;
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            float patch[25];
            for (int ky = -2; ky <= 2; ++ky) {
                int yy = clamp_i(y + ky, 0, h - 1);
                for (int kx = -2; kx <= 2; ++kx) {
                    int xx = clamp_i(x + kx, 0, w - 1);
                    patch[(ky + 2) * 5 + (kx + 2)] = lr_y[yy * w + xx];
                }
            }
            float* out = tmp.pixel(y, x);
            for (int oc = 0; oc < kC1; ++oc) {
                v128_t acc = wasm_f32x4_splat(0.0f);
                const float* wt = m.w1[oc];
                for (int k = 0; k < 24; k += 4) {
                    acc = wasm_f32x4_relaxed_madd(wasm_v128_load(patch + k), wasm_v128_load(wt + k), acc);
                }
                float sum[4];
                wasm_v128_store(sum, acc);
                float val = sum[0] + sum[1] + sum[2] + sum[3] + patch[24] * wt[24] + m.b1[oc];
                if (val < 0.0f) val = 0.0f; // ReLU keeps activation >= 0 for i7x16 dot!
                if (val > max_act) max_act = val;
                out[oc] = val;
            }
        }
    }

    feat1_q.alloc_hwc(h, w, kC1);
    out_act_scale = max_act / 127.0f;
    const float inv_s = 127.0f / max_act;
    const size_t n = static_cast<size_t>(h) * w * kC1;
    for (size_t i = 0; i < n; ++i) {
        int q = static_cast<int>(tmp.data[i] * inv_s + 0.5f);
        if (q > 127) q = 127;
        if (q < 0) q = 0;
        feat1_q.data[i] = static_cast<uint8_t>(q);
    }

    glorp_free(tmp.data);
}

void run_conv2_relaxed_i8(
    const TensorU8& feat1_q,
    float act1_scale,
    const EspcnModel& m,
    TensorF32& feat2
) {
    const int h = feat1_q.h;
    const int w = feat1_q.w;
    feat2.alloc_hwc(h, w, kC2);

    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            /* Gather 3x3x32 u8 patch (values in [0, 127]) */
            uint8_t patch[9 * kC1];
            for (int ky = -1; ky <= 1; ++ky) {
                int yy = clamp_i(y + ky, 0, h - 1);
                for (int kx = -1; kx <= 1; ++kx) {
                    int xx = clamp_i(x + kx, 0, w - 1);
                    const uint8_t* src = feat1_q.pixel(yy, xx);
                    memcpy(patch + ((ky + 1) * 3 + (kx + 1)) * kC1, src, kC1);
                }
            }

            float* out = feat2.pixel(y, x);
            for (int oc = 0; oc < kC2; ++oc) {
                v128_t acc = wasm_i32x4_splat(0);
                const int8_t* wt = m.w2_i8[oc];
                for (int k = 0; k < 9 * kC1; k += 16) {
                    v128_t vw = wasm_v128_load(wt + k);
                    v128_t va = wasm_v128_load(patch + k);
                    /* va is in [0, 127] so i8x16_i7x16 signed dot is 100% deterministic */
                    acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(vw, va, acc);
                }
                int32_t lanes[4];
                wasm_v128_store(lanes, acc);
                int32_t dot = lanes[0] + lanes[1] + lanes[2] + lanes[3];
                float val = static_cast<float>(dot) * act1_scale * m.w2_scale[oc] + m.b2[oc];
                out[oc] = val > 0.0f ? val : 0.0f;
            }
        }
    }
}

void run_conv3_relaxed_f32(
    const TensorF32& feat2,
    const EspcnModel& m,
    TensorF32& feat3
) {
    const int h = feat2.h;
    const int w = feat2.w;
    feat3.alloc_hwc(h, w, kC3);

    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            float patch[9 * kC2];
            for (int ky = -1; ky <= 1; ++ky) {
                int yy = clamp_i(y + ky, 0, h - 1);
                for (int kx = -1; kx <= 1; ++kx) {
                    int xx = clamp_i(x + kx, 0, w - 1);
                    memcpy(patch + ((ky + 1) * 3 + (kx + 1)) * kC2,
                           feat2.pixel(yy, xx), kC2 * sizeof(float));
                }
            }

            float* out = feat3.pixel(y, x);
            for (int oc = 0; oc < kC3; ++oc) {
                v128_t acc = wasm_f32x4_splat(0.0f);
                const float* wt = m.w3[oc];
                for (int k = 0; k < 9 * kC2; k += 4) {
                    acc = wasm_f32x4_relaxed_madd(wasm_v128_load(patch + k), wasm_v128_load(wt + k), acc);
                }
                float lanes[4];
                wasm_v128_store(lanes, acc);
                out[oc] = lanes[0] + lanes[1] + lanes[2] + lanes[3] + m.b3[oc];
            }
        }
    }
}

} // namespace espcn
