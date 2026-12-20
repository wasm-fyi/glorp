#pragma once
#include <stdint.h>

namespace glorp_binaural {

// Fractional-sample ITD delay line using 4-tap Catmull-Rom cubic Hermite interpolation.
// Power-of-two ring buffer allows branchless masking while handling smooth per-sample ITD slewing.
class FractionalDelayLine {
public:
    static constexpr int BUF_SIZE = 128;
    static constexpr int BUF_MASK = BUF_SIZE - 1;

    FractionalDelayLine();
    void reset();

    // Process a block of mono input into a fractionally delayed output buffer,
    // smoothly interpolating delay from current_delay_ to target_delay_samples.
    void process_block(const float *in, float *out, int block_size,
                       float target_delay_samples);

    float current_delay() const { return current_delay_; }

private:
    float buf_[BUF_SIZE];
    int write_pos_;
    float current_delay_;
    bool initialized_;
};

}  // namespace glorp_binaural
