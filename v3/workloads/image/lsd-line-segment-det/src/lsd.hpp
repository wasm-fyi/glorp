#pragma once

#include <stddef.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

namespace lsd {

static constexpr float kPi = 3.14159265358979323846f;
static constexpr float kTwoPi = 6.28318530717958647692f;
static constexpr float kNotDef = -1024.0f;

static constexpr uint8_t kNotUsed = 0;
static constexpr uint8_t kUsed = 1;

static constexpr int kNumBins = 1024;

static inline float atan2f_fast(float y, float x) {
    return static_cast<float>(atan2(static_cast<double>(y), static_cast<double>(x)));
}

static inline double log10_d(double x) {
    return log(x) * 0.43429448190325182765;
}

template <typename T>
struct Buffer {
    T* data = nullptr;
    size_t len = 0;

    void alloc(size_t n) {
        len = n;
        data = static_cast<T*>(glorp_calloc(n, sizeof(T)));
    }
    inline T& operator[](size_t i) { return data[i]; }
    inline const T& operator[](size_t i) const { return data[i]; }
};

struct ImageF {
    int width = 0;
    int height = 0;
    Buffer<float> buf;

    void alloc(int w, int h) {
        width = w;
        height = h;
        buf.alloc(static_cast<size_t>(w) * static_cast<size_t>(h));
    }
    inline float at(int x, int y) const { return buf[static_cast<size_t>(y) * width + x]; }
    inline float& at(int x, int y) { return buf[static_cast<size_t>(y) * width + x]; }
    inline float& operator[](size_t i) { return buf[i]; }
    inline const float& operator[](size_t i) const { return buf[i]; }
};

struct PixelCoord {
    int16_t x;
    int16_t y;
};

struct BinIndex {
    Buffer<int32_t> head;
    Buffer<int32_t> next;
    Buffer<PixelCoord> coords;
    int32_t count = 0;
};

struct LsdRect {
    float x1, y1;
    float x2, y2;
    float width;
    float x, y;
    float theta;
    float dx, dy;
    float prec;
    float p;
};

struct LsdSegment {
    float x1, y1;
    float x2, y2;
    float width;
    float p;
    float log_nfa;
};

struct LsdParams {
    float sigma_blur = 0.6f;
    float quant = 2.0f;
    float ang_th = 22.5f;
    float log_eps = 0.0f;
    float density_th = 0.7f;
    int n_bins = kNumBins;
};

struct LsdResult {
    Buffer<LsdSegment> segments;
    int num_segments = 0;
    int total_regions_grown = 0;
    int rejected_density = 0;
    int rejected_nfa = 0;
    double grad_energy = 0.0;
};

static inline float angle_diff(float a, float b) {
    float d = a - b;
    while (d <= -kPi) d += kTwoPi;
    while (d > kPi) d -= kTwoPi;
    return d < 0.0f ? -d : d;
}

static inline float angle_diff_signed(float a, float b) {
    float d = a - b;
    while (d <= -kPi) d += kTwoPi;
    while (d > kPi) d -= kTwoPi;
    return d;
}

void gaussian_blur_relaxed(const ImageF& src, ImageF& dst, float sigma);

void compute_ll_angle_and_bins(
    const ImageF& img,
    float threshold,
    ImageF& angles,
    ImageF& modgrad,
    Buffer<uint8_t>& used,
    BinIndex& bins,
    double& out_grad_energy
);

void grow_region(
    const ImageF& angles,
    const ImageF& modgrad,
    Buffer<uint8_t>& used,
    int seed_x,
    int seed_y,
    float prec,
    PixelCoord* reg,
    int max_reg,
    int& out_reg_size,
    float& out_reg_angle
);

bool refine_region(
    const ImageF& angles,
    const ImageF& modgrad,
    Buffer<uint8_t>& used,
    PixelCoord* reg,
    int& reg_size,
    float& reg_angle,
    float prec,
    float density_th,
    LsdRect& rect
);

void fit_region_rect(
    const PixelCoord* reg,
    int reg_size,
    const ImageF& modgrad,
    float reg_angle,
    float prec,
    float p,
    LsdRect& rect
);

double rect_nfa(const LsdRect& rect, const ImageF& angles, double log_nt);
double rect_improve(LsdRect& rect, const ImageF& angles, double log_nt, double log_eps);

LsdResult detect_lines_lsd(const ImageF& input, const LsdParams& params);

} // namespace lsd
