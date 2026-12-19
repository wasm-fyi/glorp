#ifndef RING_MOD_HPP
#define RING_MOD_HPP

#include <stdint.h>

constexpr int SAMPLE_RATE = 48000;
constexpr int BLOCK_SIZE = 512;
constexpr int OS_FACTOR = 4;
constexpr int OS_BLOCK_SIZE = BLOCK_SIZE * OS_FACTOR;
constexpr int LUT_SIZE = 2048;
constexpr int HB_TAPS = 16; // Evenly padded 15-tap half-band FIR for SIMD

struct RingModStats {
    uint64_t checksum;
    uint32_t clip_faults;
    float rms_out;
    float high_band_energy;
};

class RingModulator {
public:
    void init();
    RingModStats process_suite();

private:
    float sine_lut_[LUT_SIZE + 1];
    float hb_coeffs_[HB_TAPS];

    // Polyphase upsampler & downsampler delay lines
    float up1_hist_[HB_TAPS * 2];
    float up2_hist_[HB_TAPS * 2];
    float dn1_hist_[HB_TAPS * 2];
    float dn2_hist_[HB_TAPS * 2];

    float lookup_sine(float phase01) const;
    void upsample_2x(const float *in, int n_in, float *hist, float *out);
    void downsample_2x(const float *in, int n_out, float *hist, float *out);
    void generate_carrier_bessel(int n_os, float fc_hz, float fm_hz, float beta, float &pc, float &pm, float *out_car);
};

#endif
