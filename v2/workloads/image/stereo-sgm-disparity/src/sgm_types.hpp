#pragma once

#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"

namespace sgm {

constexpr int IMG_W = 128;
constexpr int IMG_H = 96;
constexpr int MAX_DISP = 32; // Must be a multiple of 8 for SIMD128 u16x8 vectorization
constexpr int16_t INVALID_DISP = -1;

struct SgmConfig {
    uint16_t p1 = 12;              // Small disparity step penalty (|d - d'| == 1)
    uint16_t p2 = 64;              // Disparity discontinuity penalty (|d - d'| > 1)
    int uniqueness_pct = 8;        // WTA uniqueness ratio margin (%)
    int lr_max_diff = 1;           // Left-Right Consistency tolerance (pixels)
    int speckle_min_region = 14;   // Minimum connected component size
    int speckle_max_diff = 16;     // Max Q4.4 diff within same speckle component (1.0 px)
    uint8_t grad_weight = 1;       // Blend weight for Sobel gradient cost
};

struct StereoPair {
    uint8_t *left = nullptr;       // IMG_W * IMG_H grayscale
    uint8_t *right = nullptr;      // IMG_W * IMG_H grayscale
    float *gt_disp = nullptr;      // IMG_W * IMG_H ground-truth disparity
    uint8_t *gt_occ = nullptr;     // IMG_W * IMG_H ground-truth occlusion mask (1 = occluded)
};

struct SgmMetrics {
    uint32_t valid_before_fill = 0;
    uint32_t speckles_removed = 0;
    uint32_t holes_filled = 0;
    uint32_t non_occ_eval_count = 0;
    uint32_t bad1_count = 0;       // |d_est - d_gt| > 1.0 px
    uint32_t bad2_count = 0;       // |d_est - d_gt| > 2.0 px
    uint32_t mae_q12 = 0;          // Mean absolute error in Q12 fixed point
};

template <typename T>
class ArenaBuffer {
public:
    ArenaBuffer() = default;
    explicit ArenaBuffer(size_t count) : count_(count) {
        data_ = static_cast<T *>(glorp_calloc(count, sizeof(T)));
    }
    ArenaBuffer(const ArenaBuffer &) = delete;
    ArenaBuffer &operator=(const ArenaBuffer &) = delete;
    ArenaBuffer(ArenaBuffer &&other) noexcept : data_(other.data_), count_(other.count_) {
        other.data_ = nullptr;
        other.count_ = 0;
    }
    ArenaBuffer &operator=(ArenaBuffer &&other) noexcept {
        if (this != &other) {
            if (data_) glorp_free(data_);
            data_ = other.data_;
            count_ = other.count_;
            other.data_ = nullptr;
            other.count_ = 0;
        }
        return *this;
    }
    ~ArenaBuffer() {
        if (data_) glorp_free(data_);
    }

    T *data() { return data_; }
    const T *data() const { return data_; }
    size_t size() const { return count_; }
    T &operator[](size_t i) { return data_[i]; }
    const T &operator[](size_t i) const { return data_[i]; }

private:
    T *data_ = nullptr;
    size_t count_ = 0;
};

} // namespace sgm
