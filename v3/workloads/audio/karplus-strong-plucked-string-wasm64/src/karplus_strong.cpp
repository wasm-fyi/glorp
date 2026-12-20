#include "karplus_strong.hpp"
#include "glorp_shim.h"

#include <math.h>

namespace glorp {

namespace {

inline float clampf(float x, float lo, float hi) noexcept {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

inline float uniform_bipolar(uint64_t* rng) noexcept {
    uint64_t r = glorp_splitmix64(rng);
    // Map top 24 bits to [-1.0, 1.0)
    int32_t s = static_cast<int32_t>(r >> 40) - 8388608;
    return static_cast<float>(s) * (1.0f / 8388608.0f);
}

} // namespace

void KarplusStrongString::reset() noexcept {
    for (size_t i = 0; i < MAX_DELAY; ++i) {
        delay_line_[i] = 0.0f;
    }
    write_idx_ = 0;
    int_delay_ = 256;
    total_delay_ = 256.0f;
    damper_prev_ = 0.0f;
    damper_blend_ = 0.5f;
    loop_gain_ = 0.996f;
    ap_coeff_ = 0.0f;
    ap_x1_ = 0.0f;
    ap_y1_ = 0.0f;
    dc_x1_ = 0.0f;
    dc_y1_ = 0.0f;
}

void KarplusStrongString::pluck(float freq_hz,
                                float sample_rate,
                                float brightness,
                                float decay,
                                float pick_pos,
                                float hardness,
                                uint64_t seed) noexcept {
    reset();

    damper_blend_ = clampf(brightness, 0.02f, 0.5f);
    loop_gain_ = clampf(decay, 0.90f, 0.9998f);

    // Phase delay of the 1-zero damper H(z) = (1 - S) + S * z^-1 at DC is S samples.
    // Exact waveguide loop delay must compensate by subtracting damper phase delay.
    const float raw_period = clampf(sample_rate / clampf(freq_hz, 25.0f, 4000.0f), 8.0f, static_cast<float>(MAX_DELAY - 8));
    total_delay_ = raw_period;

    float compensated = raw_period - damper_blend_;
    if (compensated < 4.0f) compensated = 4.0f;

    // Split into integer delay N and fractional delay delta in [0.1, 1.1)
    // so Thiran all-pass coeff c = (1 - delta) / (1 + delta) remains well-conditioned.
    int32_t n = static_cast<int32_t>(floorf(compensated));
    float frac = compensated - static_cast<float>(n);
    if (frac < 0.1f && n > 2) {
        n -= 1;
        frac += 1.0f;
    }
    int_delay_ = static_cast<size_t>(n);
    ap_coeff_ = (1.0f - frac) / (1.0f + frac);

    // Generate filtered & pick-position-comb-filtered noise burst into the delay line
    const size_t excite_len = int_delay_;
    size_t pick_delay = static_cast<size_t>(clampf(pick_pos, 0.05f, 0.5f) * static_cast<float>(excite_len));
    if (pick_delay < 1) pick_delay = 1;

    float lp_state = 0.0f;
    const float lp_alpha = clampf(hardness, 0.05f, 1.0f);

    // Temporary excitation ring inside delay_line_ before applying pick comb
    uint64_t rng = seed;
    for (size_t i = 0; i < excite_len; ++i) {
        float w = uniform_bipolar(&rng);
        lp_state += lp_alpha * (w - lp_state);
        delay_line_[i] = lp_state * 0.75f;
    }

    // Apply pluck-position comb filter backwards in-place: y[n] = x[n] - x[n - pick_delay]
    for (size_t i = excite_len; i > 0; --i) {
        const size_t idx = i - 1;
        if (idx >= pick_delay) {
            delay_line_[idx] -= 0.85f * delay_line_[idx - pick_delay];
        }
    }

    // Normalize excitation peak to avoid clipping
    float max_abs = 1e-6f;
    for (size_t i = 0; i < excite_len; ++i) {
        float a = fabsf(delay_line_[i]);
        if (a > max_abs) max_abs = a;
    }
    const float norm = 0.8f / max_abs;
    for (size_t i = 0; i < excite_len; ++i) {
        delay_line_[i] *= norm;
    }

    write_idx_ = excite_len % MAX_DELAY;
}

float KarplusStrongString::process_sample() noexcept {
    const size_t read_idx = (write_idx_ + MAX_DELAY - int_delay_) % MAX_DELAY;
    const float delayed = delay_line_[read_idx];

    // 1-zero weighted lowpass damper
    const float damped = loop_gain_ * ((1.0f - damper_blend_) * delayed + damper_blend_ * damper_prev_);
    damper_prev_ = delayed;

    // 1st-order Thiran all-pass fractional delay filter
    const float ap_out = ap_coeff_ * damped + ap_x1_ - ap_coeff_ * ap_y1_;
    ap_x1_ = damped;
    ap_y1_ = ap_out;

    // Gentle DC blocker (pole at 0.995)
    const float dc_out = ap_out - dc_x1_ + 0.995f * dc_y1_;
    dc_x1_ = ap_out;
    dc_y1_ = dc_out;

    delay_line_[write_idx_] = dc_out;
    write_idx_ = (write_idx_ + 1) % MAX_DELAY;

    return dc_out;
}

} // namespace glorp
