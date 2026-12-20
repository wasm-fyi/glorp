#pragma once

#include "sgm_types.hpp"

namespace sgm {

// Synthesizes a rectified stereo image pair using stb_perlin multi-octave fBm
// surface textures projected onto a multi-layer 3D depth scene with true
// geometric occlusions and realistic inter-camera radiometric gain/bias.
void synthesize_stereo_scene(int scene_id, StereoPair &out);

} // namespace sgm
