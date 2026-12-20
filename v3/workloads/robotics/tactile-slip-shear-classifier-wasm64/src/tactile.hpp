#pragma once

#include <stdint.h>
#include "kiss_fftr.h"

namespace tactile {

static constexpr int GRID_DIM = 4;
static constexpr int NUM_TAXELS = GRID_DIM * GRID_DIM; // 16 taxels
static constexpr int FFT_N = 64;
static constexpr int FFT_BINS = (FFT_N / 2) + 1;       // 33 bins
static constexpr float SAMPLE_RATE_HZ = 1000.0f;       // 1 kHz tactile sampling
static constexpr int HOP_SAMPLES = 16;                 // 16 ms frame hop

enum class SlipClass : uint32_t {
    Stable = 0,
    IncipientSlip = 1,
    GrossSlip = 2
};

struct BiquadHpf {
    float b0, b1, b2, a1, a2;
    float z1, z2;

    void init(float fc_hz, float fs_hz);
    void reset();
    void seed_dc(float x);
    float process(float x);
};

struct TactileSample {
    float pressure[NUM_TAXELS];
    float shear_x;
    float shear_y;
};

struct ClassifierOutput {
    SlipClass label;
    float slip_score;
    float hf_energy_ratio;
    float spectral_centroid_hz;
    float shear_ratio;
    float normal_force;
    float cop_velocity;
};

class SlipShearClassifier {
public:
    void init(float mu_crit);
    void destroy();
    ClassifierOutput push_sample(const TactileSample& s);
    bool evaluate_frame(ClassifierOutput& out);

    // Exposed for unit verification of kiss_fftr + HPF pipeline
    int last_peak_bin() const { return last_peak_bin_; }

private:
    float mu_crit_;
    BiquadHpf hpf_[NUM_TAXELS];
    float ring_[NUM_TAXELS][FFT_N];
    float hann_[FFT_N];
    float fft_in_[FFT_N];
    kiss_fft_cpx fft_out_[FFT_BINS];
    kiss_fftr_cfg fft_cfg_;

    uint32_t ring_idx_;
    uint32_t sample_count_;
    float prev_cop_x_;
    float prev_cop_y_;
    bool has_prev_cop_;
    float last_fz_;
    float last_fx_;
    float last_fy_;
    float smoothed_score_;
    int last_peak_bin_;
    ClassifierOutput last_out_;
};

} // namespace tactile
