#ifndef KARPLUS_STRONG_HPP
#define KARPLUS_STRONG_HPP

#include <stddef.h>
#include <stdint.h>

namespace glorp {

class KarplusStrongString {
public:
    static constexpr size_t MAX_DELAY = 2048;

    void reset() noexcept;

    // Excite the string at frequency `freq_hz` (at `sample_rate`),
    // `brightness` in [0.05, 0.5] (1-zero damper blend),
    // `decay` in [0.95, 0.9995] (loop attenuation),
    // `pick_pos` in (0.05, 0.5) (comb filter pluck position ratio),
    // `hardness` in (0.1, 1.0] (excitation pre-lowpass cutoff),
    // deterministic `seed`.
    void pluck(float freq_hz,
               float sample_rate,
               float brightness,
               float decay,
               float pick_pos,
               float hardness,
               uint64_t seed) noexcept;

    float process_sample() noexcept;

    float nominal_period() const noexcept { return total_delay_; }

private:
    float delay_line_[MAX_DELAY]{};
    size_t write_idx_ = 0;
    size_t int_delay_ = 256;
    float total_delay_ = 256.0f;

    // 1-zero loop damper state
    float damper_prev_ = 0.0f;
    float damper_blend_ = 0.5f;
    float loop_gain_ = 0.996f;

    // Thiran 1st-order all-pass fractional delay state
    float ap_coeff_ = 0.0f;
    float ap_x1_ = 0.0f;
    float ap_y1_ = 0.0f;

    // Slight DC blocker in loop to keep long sustains centered
    float dc_x1_ = 0.0f;
    float dc_y1_ = 0.0f;
};

} // namespace glorp

#endif // KARPLUS_STRONG_HPP
