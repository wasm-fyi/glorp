#pragma once

#include <stddef.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

namespace jxl {

static constexpr int kWidth = 256;
static constexpr int kHeight = 256;
static constexpr int kBlocksX = kWidth / 8;   // 32
static constexpr int kBlocksY = kHeight / 8;  // 32
static constexpr int kColorTileDim = 64;
static constexpr int kColorTilesX = kWidth / kColorTileDim;   // 4
static constexpr int kColorTilesY = kHeight / kColorTileDim;  // 4

enum class AcStrategy : uint8_t {
    DCT8x8   = 0,
    DCT16x8  = 1,
    DCT8x16  = 2,
    DCT16x16 = 3,
    DCT32x32 = 4,
};

struct StrategyInfo {
    int bx;       // width in 8x8 blocks (1, 2, 4)
    int by;       // height in 8x8 blocks (1, 2, 4)
    int px_w;     // width in pixels (8, 16, 32)
    int px_h;     // height in pixels (8, 16, 32)
    int lf_w;     // LF coefficients width (1, 2, 4)
    int lf_h;     // LF coefficients height (1, 2, 4)
};

static inline StrategyInfo strategy_info(AcStrategy s) {
    switch (s) {
        case AcStrategy::DCT8x8:   return {1, 1,  8,  8, 1, 1};
        case AcStrategy::DCT16x8:  return {2, 1, 16,  8, 2, 1};
        case AcStrategy::DCT8x16:  return {1, 2,  8, 16, 1, 2};
        case AcStrategy::DCT16x16: return {2, 2, 16, 16, 2, 2};
        case AcStrategy::DCT32x32: return {4, 4, 32, 32, 4, 4};
    }
    return {1, 1, 8, 8, 1, 1};
}

template <typename T>
struct Plane {
    T* data = nullptr;
    int width = 0;
    int height = 0;

    void alloc(int w, int h) {
        width = w;
        height = h;
        data = static_cast<T*>(glorp_calloc(static_cast<size_t>(w) * static_cast<size_t>(h), sizeof(T)));
    }

    inline T* row(int y) { return data + static_cast<size_t>(y) * static_cast<size_t>(width); }
    inline const T* row(int y) const { return data + static_cast<size_t>(y) * static_cast<size_t>(width); }
    inline T& at(int x, int y) { return data[static_cast<size_t>(y) * static_cast<size_t>(width) + static_cast<size_t>(x)]; }
    inline const T& at(int x, int y) const { return data[static_cast<size_t>(y) * static_cast<size_t>(width) + static_cast<size_t>(x)]; }
};

struct Image3F {
    Plane<float> c[3];
    int width = 0;
    int height = 0;

    void alloc(int w, int h) {
        width = w;
        height = h;
        for (int i = 0; i < 3; ++i) c[i].alloc(w, h);
    }
};

struct AcStrategyGrid {
    AcStrategy* type = nullptr;   // per 8x8 block
    uint8_t* is_anchor = nullptr; // 1 if top-left of transform block, 0 if covered
    int bx = 0;
    int by = 0;

    void alloc(int blocks_x, int blocks_y) {
        bx = blocks_x;
        by = blocks_y;
        size_t n = static_cast<size_t>(bx) * static_cast<size_t>(by);
        type = static_cast<AcStrategy*>(glorp_calloc(n, sizeof(AcStrategy)));
        is_anchor = static_cast<uint8_t*>(glorp_calloc(n, sizeof(uint8_t)));
    }
};

struct CflMap {
    int8_t ytox[kColorTilesX * kColorTilesY];
    int8_t ytob[kColorTilesX * kColorTilesY];
    float ytox_f[kColorTilesX * kColorTilesY];
    float ytob_f[kColorTilesX * kColorTilesY];
};

struct EncodeStats {
    uint32_t count_8x8 = 0;
    uint32_t count_16x8 = 0;
    uint32_t count_8x16 = 0;
    uint32_t count_16x16 = 0;
    uint32_t count_32x32 = 0;
    uint32_t nonzero_ac = 0;
    uint32_t total_tokens = 0;
    uint32_t estimated_bits = 0;
    uint64_t lf_hash = 0;
    uint64_t ac_hash = 0;
    uint64_t cfl_hash = 0;
    uint64_t mse_sum_q = 0;
};

static inline float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline int clampi(int v, int lo, int hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline float fast_cbrtf(float x) {
    if (x == 0.0f) return 0.0f;
    float sign = x < 0.0f ? -1.0f : 1.0f;
    float ax = fabsf(x);
    // Bit-hack initial guess + 3 Halley/Newton steps (deterministic IEEE-754)
    uint32_t bits;
    memcpy(&bits, &ax, sizeof(bits));
    bits = bits / 3u + 0x2a517d47u;
    float y;
    memcpy(&y, &bits, sizeof(y));
    for (int i = 0; i < 4; ++i) {
        float y2 = y * y;
        y = (2.0f * y + ax / y2) * (1.0f / 3.0f);
    }
    return sign * y;
}

} // namespace jxl
