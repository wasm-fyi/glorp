#pragma once

#include "sgm_types.hpp"

namespace sgm {

// Full SGM disparity extraction and post-processing pipeline:
//   1. Left WTA with uniqueness ratio + quadratic sub-pixel parabola refinement (Q4.4)
//   2. Right WTA + Left-Right Consistency (LRC) occlusion rejection
//   3. Connected-component speckle filter
//   4. 3x3 median filter (9-element sorting network)
//   5. Scanline background-preserving occlusion hole filling
//   6. Ground-truth accuracy evaluation (MAE, bad-1px, bad-2px)
void extract_and_refine_disparity(
    const uint16_t *agg_vol,
    const StereoPair &scene,
    const SgmConfig &cfg,
    int16_t *disp_q4_out,
    SgmMetrics &metrics_out);

} // namespace sgm
