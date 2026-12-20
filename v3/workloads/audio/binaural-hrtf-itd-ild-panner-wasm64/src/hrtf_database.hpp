#pragma once
#include <stddef.h>
#include <stdint.h>

namespace glorp_binaural {

static constexpr int SAMPLE_RATE = 44100;
static constexpr int HRIR_TAPS = 128;
static constexpr int HRTF_FFT_SIZE = 256;
static constexpr int HRTF_NUM_BINS = HRTF_FFT_SIZE / 2 + 1;
static constexpr int NUM_ELEV = 7;   // -30, -15, 0, +15, +30, +45, +60 deg
static constexpr int NUM_AZIM = 24;  // 0, 15, 30, ..., 345 deg
static constexpr float HEAD_RADIUS_M = 0.0875f;  // MIT KEMAR radius
static constexpr float SPEED_OF_SOUND = 343.0f;

struct alignas(16) HrirPair {
    float left[HRIR_TAPS];
    float right[HRIR_TAPS];
    float itd_left_samples;
    float itd_right_samples;
};

struct SphericalDir {
    float azimuth_rad;    // [-pi, pi], 0 = front (+y), +pi/2 = right (+x)
    float elevation_rad;  // [-pi/2, pi/2], + = up (+z)
    float lateral_rad;    // [-pi/2, pi/2], angle from median plane (+ = right)
};

class KemarHrtfDatabase {
public:
    KemarHrtfDatabase();
    ~KemarHrtfDatabase();

    bool build();

    // Spherical-head Woodworth-Schlosberg ITD in fractional samples for L and R ears
    static void compute_woodworth_itd(float lateral_rad, float elevation_rad,
                                      float &itd_left_samp, float &itd_right_samp);

    // Bilinear spherical interpolation of 128-tap L/R HRIRs using Wasm SIMD128
    void interpolate_hrir(float azimuth_rad, float elevation_rad,
                          float *out_left_128, float *out_right_128,
                          float &out_itd_left, float &out_itd_right) const;

    // Access grid entry for diagnostics/verification
    const HrirPair &grid_entry(int el_idx, int az_idx) const {
        return table_[el_idx * NUM_AZIM + az_idx];
    }

    uint64_t table_digest() const { return digest_; }

private:
    HrirPair *table_;
    uint64_t digest_;
};

}  // namespace glorp_binaural
