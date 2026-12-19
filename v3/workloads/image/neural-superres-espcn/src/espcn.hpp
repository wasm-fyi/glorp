#pragma once

#include <stddef.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

namespace espcn {

static constexpr int kScale = 3;
static constexpr int kLrW = 64;
static constexpr int kLrH = 64;
static constexpr int kHrW = kLrW * kScale; // 192
static constexpr int kHrH = kLrH * kScale; // 192

static constexpr int kC1 = 32; // Layer 1 output channels (5x5 conv)
static constexpr int kC2 = 16; // Layer 2 output channels (3x3 conv)
static constexpr int kC3 = 9;  // Layer 3 output channels (3x3 conv, r^2 = 9)

struct TensorF32 {
    int c = 0;
    int h = 0;
    int w = 0;
    float* data = nullptr; // CHW or HWC; here HWC for fast SIMD channel dots!

    void alloc_hwc(int height, int width, int channels) {
        h = height;
        w = width;
        c = channels;
        data = static_cast<float*>(glorp_calloc(static_cast<size_t>(h) * w * c, sizeof(float)));
    }
    inline float* pixel(int y, int x) {
        return data + (static_cast<size_t>(y) * w + x) * c;
    }
    inline const float* pixel(int y, int x) const {
        return data + (static_cast<size_t>(y) * w + x) * c;
    }
};

struct TensorU8 {
    int h = 0;
    int w = 0;
    int c = 0;
    uint8_t* data = nullptr; // HWC, values in [0, 127] for i7x16 relaxed dot!

    void alloc_hwc(int height, int width, int channels) {
        h = height;
        w = width;
        c = channels;
        data = static_cast<uint8_t*>(glorp_calloc(static_cast<size_t>(h) * w * c, sizeof(uint8_t)));
    }
    inline uint8_t* pixel(int y, int x) {
        return data + (static_cast<size_t>(y) * w + x) * c;
    }
    inline const uint8_t* pixel(int y, int x) const {
        return data + (static_cast<size_t>(y) * w + x) * c;
    }
};

struct EspcnModel {
    // Layer 1: 5x5x1 -> 32 (f32 + int8 weights padded to 32 for 2x16 i8x16 lanes)
    float w1[kC1][25];
    float b1[kC1];

    // Layer 2: 3x3x32 -> 16 (int8 weights [kC2][9][32] for relaxed_dot + f32 scale)
    int8_t w2_i8[kC2][9 * kC1];
    float w2_scale[kC2];
    float b2[kC2];

    // Layer 3: 3x3x16 -> 9 (f32 weights [kC3][9][16] for f32x4_relaxed_madd)
    float w3[kC3][9 * kC2];
    float b3[kC3];
};

void init_espcn_weights(EspcnModel& model);

void bicubic_upsample_3x(const float* lr, int lr_w, int lr_h, float* hr);

void run_conv1_f32_to_u8q(
    const float* lr_y, int w, int h,
    const EspcnModel& m,
    TensorU8& feat1_q,
    float& out_act_scale
);

void run_conv2_relaxed_i8(
    const TensorU8& feat1_q,
    float act1_scale,
    const EspcnModel& m,
    TensorF32& feat2
);

void run_conv3_relaxed_f32(
    const TensorF32& feat2,
    const EspcnModel& m,
    TensorF32& feat3
);

void subpixel_shuffle_3x_add_skip(
    const TensorF32& feat3,
    const float* bicubic_hr,
    float* out_hr,
    int lr_w,
    int lr_h
);

double compute_psnr(const float* ref, const float* pred, int n);

} // namespace espcn

extern "C" {
void espcn_exn_reset(void);
int32_t espcn_exn_guard(int32_t w, int32_t h, int32_t scale, int32_t qsum);
int32_t espcn_exn_digest(void);
}
