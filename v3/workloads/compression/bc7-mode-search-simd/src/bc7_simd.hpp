#pragma once

#include <stdint.h>

namespace bc7 {

struct SubsetFit {
    uint8_t min_rgba[4];
    uint8_t max_rgba[4];
    int32_t axis_q8[4]; // Principal axis direction in fixed-point Q8
};

// Exact integer 4x4 RGBA block SSD via f32x4.relaxed_madd
uint32_t block_ssd_relaxed(const uint8_t* orig64, const uint8_t* dec64);

// Subset-masked RGB/RGBA SSD via f32x4.relaxed_madd
uint32_t subset_ssd_relaxed(const uint8_t* orig64, const uint8_t* dec64,
                            const uint8_t* part16, uint8_t subset_id, bool use_alpha);

// Channel rotation for Modes 4 & 5 via i8x16.relaxed_swizzle
void rotate_block_relaxed(const uint8_t* src64, uint8_t* dst64, int32_t rot);

// Endpoint PCA axis fitting on a subset using relaxed_dot + relaxed_madd
SubsetFit fit_subset_pca_relaxed(const uint8_t* orig64, const uint8_t* part16,
                                 uint8_t subset_id, bool use_alpha);

// Quantize subset pixels against precomputed palette (4, 8, or 16 RGBA entries)
// using f32x4.relaxed_madd and i32x4.relaxed_laneselect. Returns subset SSD.
uint32_t quantize_subset_relaxed(const uint8_t* orig64, const uint8_t* part16,
                                 uint8_t subset_id, const uint8_t* pal_rgba,
                                 int32_t num_levels, bool use_alpha,
                                 uint8_t* out_idx16);

} // namespace bc7
