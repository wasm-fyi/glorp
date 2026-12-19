#pragma once

#include <stddef.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

namespace klt {

static constexpr int kWidth = 128;
static constexpr int kHeight = 128;
static constexpr int kNumFrames = 8;
static constexpr int kPyrLevels = 4;
static constexpr int kMaxTracks = 96;
static constexpr int kLkWinR = 3; // 7x7 LK window

struct ImageF {
    int w = 0;
    int h = 0;
    float* data = nullptr;

    void alloc(int width, int height) {
        w = width;
        h = height;
        data = static_cast<float*>(glorp_calloc(static_cast<size_t>(w) * h, sizeof(float)));
    }
    inline float at(int x, int y) const { return data[static_cast<size_t>(y) * w + x]; }
    inline float& at(int x, int y) { return data[static_cast<size_t>(y) * w + x]; }
};

struct PyrLevel {
    ImageF img;
    ImageF ix;
    ImageF iy;
};

struct Pyramid {
    PyrLevel lvl[kPyrLevels];
};

struct FeatureTrack {
    uint32_t id = 0;
    float x = 0.0f;
    float y = 0.0f;
    float score = 0.0f;
    float fb_err = 0.0f;
    int age = 0;
    bool active = false;
};

struct AffineModel {
    float a00 = 1.0f, a01 = 0.0f, tx = 0.0f;
    float a10 = 0.0f, a11 = 1.0f, ty = 0.0f;
    int inliers = 0;
    float mean_err = 0.0f;
};

void build_pyramid(const ImageF& src, Pyramid& pyr);
void free_pyramid(Pyramid& pyr);

int reseed_shi_tomasi(
    const PyrLevel& lvl0,
    FeatureTrack* pool,
    int max_tracks,
    uint32_t& next_id,
    float min_eigen_th,
    float min_dist
);

bool track_single_lk_fb(
    const Pyramid& prev,
    const Pyramid& curr,
    float x0,
    float y0,
    float& out_x1,
    float& out_y1,
    float& out_fb_err
);

AffineModel estimate_affine_ransac(
    const float* prev_x,
    const float* prev_y,
    const float* curr_x,
    const float* curr_y,
    bool* inlier_mask,
    int count,
    float inlier_thresh,
    uint64_t seed
);

} // namespace klt
