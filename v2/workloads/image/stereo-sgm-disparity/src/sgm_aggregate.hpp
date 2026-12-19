#pragma once

#include "sgm_types.hpp"

namespace sgm {

// Hirschmuller 8-path Semi-Global Matching DP cost aggregation:
//   Forward pass:  (+1, 0), (0, +1), (+1, +1), (-1, +1)
//   Backward pass: (-1, 0), (0, -1), (-1, -1), (+1, -1)
// Inner disparity loop (d = 0..MAX_DISP-1) is vectorized with Wasm SIMD128 (u16x8).
void aggregate_sgm_8path(
    const uint8_t *left_img,
    const uint8_t *cost_vol,
    const SgmConfig &cfg,
    uint16_t *agg_vol);

} // namespace sgm
