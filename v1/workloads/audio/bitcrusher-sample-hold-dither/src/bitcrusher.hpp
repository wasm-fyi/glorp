#ifndef GLORP_BITCRUSHER_HPP
#define GLORP_BITCRUSHER_HPP

#include "dither.hpp"
#include <stddef.h>
#include <stdint.h>

struct BitcrusherConfig {
    float bit_depth;          // e.g. 2.0f .. 16.0f
    float downsample_factor;  // >= 1.0f (e.g. 1.0 .. 16.0)
    float drive;              // >= 1.0f pre-quantization soft clip drive
    float noise_shaping;      // 0.0f .. 0.85f 1st-order error feedback
    float wet_mix;            // 0.0f .. 1.0f
    DitherMode dither_mode;
};

struct BitcrusherChannel {
    XorshiftDither dither;
    float hold_sample;
    float hold_phase;
    float err_z1;
    BitcrusherConfig cfg;
    float levels_half;
    float inv_levels_half;

    void init(const BitcrusherConfig& config, uint64_t seed);
    float process_sample(float x);
    void process_block(const float* in_buf, float* out_buf, size_t n);
};

#endif
