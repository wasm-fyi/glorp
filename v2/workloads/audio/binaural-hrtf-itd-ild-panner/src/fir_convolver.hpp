#pragma once
#include "hrtf_database.hpp"

namespace glorp_binaural {

static constexpr int BLOCK_SIZE = 64;

// Single-ear 128-tap FIR convolver with dual-bank crossfading between previous
// and newly interpolated HRIR filters using Wasm SIMD128 f32x4 vector intrinsics.
class alignas(16) CrossfadeHrirConvolver {
public:
    CrossfadeHrirConvolver();
    void reset();

    // Update target 128-tap HRIR filter (stored time-reversed for contiguous SIMD dot product)
    void set_target_hrir(const float *hrir_128);

    // Convolve BLOCK_SIZE delayed input samples and accumulate into output bus (gain-scaled)
    // while crossfading smoothly from previous HRIR to target HRIR over the block.
    void process_accumulate(const float *in_block, float *out_bus, float gain);

private:
    alignas(16) float h_prev_rev_[HRIR_TAPS];
    alignas(16) float h_curr_rev_[HRIR_TAPS];
    alignas(16) float history_[HRIR_TAPS + BLOCK_SIZE];
    bool has_prev_;
};

}  // namespace glorp_binaural
