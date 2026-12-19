#ifndef MOTION_SEARCH_HPP
#define MOTION_SEARCH_HPP

#include <stdint.h>

static constexpr int VID_W = 128;
static constexpr int VID_H = 96;
static constexpr int BLK_SIZE = 8;
static constexpr int GRID_W = VID_W / BLK_SIZE; // 16
static constexpr int GRID_H = VID_H / BLK_SIZE; // 12

struct MotionVector {
    int16_t dx_hp; // half-pel units (e.g. 2 = 1.0 pixel)
    int16_t dy_hp;
};

// Synthesizes textured reference and warped current frame with spatially varying local motion.
void synthesize_motion_pair(uint8_t *ref_luma, uint8_t *cur_luma, int pair_idx);

// Estimates 8x8 block motion vectors in half-pel units using SIMD SAD + half-pel refinement.
void estimate_block_motion(
    const uint8_t *ref_luma,
    const uint8_t *cur_luma,
    MotionVector *mv_grid
);

// Samples an 8x8 float block from ref_luma using half-pel motion vector (dx_hp, dy_hp).
void sample_halfpel_block_8x8(
    const uint8_t *ref_luma,
    int blk_x,
    int blk_y,
    MotionVector mv,
    float *out_8x8
);

#endif
