#include "bitcrusher.hpp"
#include <math.h>

static inline float clampf(float x, float lo, float hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

static inline float fast_tanhf(float x) {
    if (x > 4.0f) return 1.0f;
    if (x < -4.0f) return -1.0f;
    float x2 = x * x;
    return x * (27.0f + x2) / (27.0f + 9.0f * x2);
}

static inline float round_nearest(float x) {
    return (x >= 0.0f) ? floorf(x + 0.5f) : -floorf(-x + 0.5f);
}

void BitcrusherChannel::init(const BitcrusherConfig& config, uint64_t seed) {
    cfg = config;
    cfg.bit_depth = clampf(cfg.bit_depth, 1.5f, 24.0f);
    cfg.downsample_factor = cfg.downsample_factor < 1.0f ? 1.0f : cfg.downsample_factor;
    cfg.noise_shaping = clampf(cfg.noise_shaping, 0.0f, 0.9f);
    cfg.wet_mix = clampf(cfg.wet_mix, 0.0f, 1.0f);

    dither.reset(seed);
    hold_sample = 0.0f;
    hold_phase = 0.0f;
    err_z1 = 0.0f;

    float steps = powf(2.0f, cfg.bit_depth);
    levels_half = 0.5f * (steps - 1.0f);
    if (levels_half < 1.0f) levels_half = 1.0f;
    inv_levels_half = 1.0f / levels_half;
}

float BitcrusherChannel::process_sample(float x) {
    // 1. Sample-and-hold zero-order rate reducer with fractional accumulator
    hold_phase += 1.0f;
    if (hold_phase >= cfg.downsample_factor) {
        hold_phase -= cfg.downsample_factor;

        float driven = (cfg.drive > 1.0f) ? fast_tanhf(x * cfg.drive) : clampf(x, -1.0f, 1.0f);

        // 2. First-order error-feedback noise shaping + TPDF dither in LSB units
        float shaped = driven - cfg.noise_shaping * err_z1;
        float scaled = shaped * levels_half;
        float d = dither.sample(cfg.dither_mode);
        float q_idx = round_nearest(scaled + d);
        q_idx = clampf(q_idx, -levels_half, levels_half);

        float quantized = q_idx * inv_levels_half;
        err_z1 = quantized - shaped;
        hold_sample = quantized;
    }

    return (1.0f - cfg.wet_mix) * x + cfg.wet_mix * hold_sample;
}

void BitcrusherChannel::process_block(const float* in_buf, float* out_buf, size_t n) {
    for (size_t i = 0; i < n; i++) {
        out_buf[i] = process_sample(in_buf[i]);
    }
}
