#ifndef OBMC_BLENDER_HPP
#define OBMC_BLENDER_HPP

#include "motion_search.hpp"

struct ObmcMasks {
    float w_center[64];
    float w_north[64];
    float w_south[64];
    float w_west[64];
    float w_east[64];
};

class ObmcBlender {
public:
    ObmcBlender();

    // Renders unblended block MC into mc_out and raised-cosine OBMC into obmc_out.
    // Returns integer sum-of-squared-error improvement (mc_sse - obmc_sse).
    int64_t blend_frame(
        const uint8_t *ref_luma,
        const uint8_t *cur_luma,
        const MotionVector *mv_grid,
        uint8_t *mc_out,
        uint8_t *obmc_out
    ) const;

private:
    ObmcMasks masks_;
};

#endif
