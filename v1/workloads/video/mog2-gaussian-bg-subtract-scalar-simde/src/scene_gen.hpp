#ifndef SCENE_GEN_HPP
#define SCENE_GEN_HPP

#include <stdint.h>

static constexpr int FRAME_W = 96;
static constexpr int FRAME_H = 72;
static constexpr int FRAME_PIXELS = FRAME_W * FRAME_H;
static constexpr int NUM_FRAMES = 18;

// Generates an RGB float frame (FRAME_W * FRAME_H * 4 floats: R, G, B, 0.0f)
// with dynamic swaying foliage background + moving foreground silhouettes + cast shadows.
void synthesize_foliage_frame(float *rgba_out, int frame_idx);

#endif
