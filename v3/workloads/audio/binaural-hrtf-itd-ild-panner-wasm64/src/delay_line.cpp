#include "delay_line.hpp"

#include <math.h>
#include <string.h>

namespace glorp_binaural {

namespace {

inline float clamp_delay(float d) {
    // Keep at least 2 samples of headroom for 4-tap Catmull-Rom taps (m1, y0, y1, y2)
    if (d < 1.0f) return 1.0f;
    if (d > 96.0f) return 96.0f;
    return d;
}

}  // namespace

FractionalDelayLine::FractionalDelayLine()
    : write_pos_(0), current_delay_(1.0f), initialized_(false) {
    memset(buf_, 0, sizeof(buf_));
}

void FractionalDelayLine::reset() {
    memset(buf_, 0, sizeof(buf_));
    write_pos_ = 0;
    current_delay_ = 1.0f;
    initialized_ = false;
}

void FractionalDelayLine::process_block(const float *in, float *out, int block_size,
                                        float target_delay_samples) {
    // Add 1.0 sample base offset so zero-ITD ear still sits safely inside cubic stencil
    const float target = clamp_delay(target_delay_samples + 1.0f);
    if (!initialized_) {
        current_delay_ = target;
        initialized_ = true;
    }

    const float inv_n = 1.0f / static_cast<float>(block_size);
    const float step = (target - current_delay_) * inv_n;
    float d = current_delay_;

    for (int i = 0; i < block_size; ++i) {
        buf_[write_pos_] = in[i];

        const int d_int = static_cast<int>(floorf(d));
        const float frac = d - static_cast<float>(d_int);

        const int idx0 = (write_pos_ - d_int) & BUF_MASK;
        const int idx_m1 = (idx0 + 1) & BUF_MASK;
        const int idx_p1 = (idx0 - 1) & BUF_MASK;
        const int idx_p2 = (idx0 - 2) & BUF_MASK;

        const float ym1 = buf_[idx_m1];
        const float y0 = buf_[idx0];
        const float y1 = buf_[idx_p1];
        const float y2 = buf_[idx_p2];

        // Catmull-Rom cubic Hermite interpolation
        const float c0 = y0;
        const float c1 = 0.5f * (y1 - ym1);
        const float c2 = ym1 - 2.5f * y0 + 2.0f * y1 - 0.5f * y2;
        const float c3 = 0.5f * (y2 - ym1) + 1.5f * (y0 - y1);
        out[i] = ((c3 * frac + c2) * frac + c1) * frac + c0;

        write_pos_ = (write_pos_ + 1) & BUF_MASK;
        d += step;
    }

    current_delay_ = target;
}

}  // namespace glorp_binaural
