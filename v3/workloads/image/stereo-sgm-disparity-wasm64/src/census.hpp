#pragma once

#include "sgm_types.hpp"

namespace sgm {

// Compute 5x5 Census Transform (24-bit signature in uint32_t) for an IMG_W x IMG_H image.
void compute_census_5x5(const uint8_t *img, uint32_t *census_out);

// Compute horizontal Sobel-X gradient magnitude (clamped to uint8_t) for hybrid cost blending.
void compute_sobel_x(const uint8_t *img, uint8_t *grad_out);

// Build W x H x MAX_DISP matching cost volume using SIMD128 Hamming distance (i8x16.popcnt)
// over 5x5 Census signatures blended with gradient difference cost.
void build_census_cost_volume(
    const uint32_t *census_left,
    const uint32_t *census_right,
    const uint8_t *grad_left,
    const uint8_t *grad_right,
    uint8_t grad_weight,
    uint8_t *cost_vol);

} // namespace sgm
