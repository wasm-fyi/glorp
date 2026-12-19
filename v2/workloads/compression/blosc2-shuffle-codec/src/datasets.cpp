#include "datasets.hpp"

extern "C" {
#include "glorp_shim.h"
}

namespace blosc2 {

// Pure deterministic polynomial sine approximation (avoids libm drift across platforms)
static inline double fast_sin(double x) {
    // Wrap into [-pi, pi]
    constexpr double PI = 3.14159265358979323846;
    constexpr double TWO_PI = 6.28318530717958647692;
    int64_t k = static_cast<int64_t>(x / TWO_PI);
    x -= static_cast<double>(k) * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    double x2 = x * x;
    return x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 / 5040.0)));
}

void gen_seismic_f32(float* out, size_t count, uint64_t seed) {
    uint64_t rng = seed ^ 0x517cc1b727220a95ULL;
    for (size_t i = 0; i < count; ++i) {
        double t = static_cast<double>(i) * 0.0175;
        double wave = 128.0 + 42.5 * fast_sin(t) + 11.25 * fast_sin(t * 3.7 + 0.5);
        int32_t noise = static_cast<int32_t>(glorp_splitmix64(&rng) & 0x1fu) - 16;
        out[i] = static_cast<float>(wave + static_cast<double>(noise) * 0.0078125);
    }
}

void gen_orbital_f64(double* out, size_t count, uint64_t seed) {
    uint64_t rng = seed ^ 0x9e3779b97f4a7c15ULL;
    double px = 6771000.0;
    double vx = 7668.5;
    for (size_t i = 0; i < count; ++i) {
        double dt = 0.05;
        double acc = -0.00012 * fast_sin(static_cast<double>(i) * 0.008);
        vx += acc * dt;
        px += vx * dt;
        double jitter = static_cast<double>(static_cast<int32_t>(glorp_splitmix64(&rng) & 0xffu) - 128) * 1e-6;
        out[i] = px + jitter;
    }
}

void gen_timestamps_i32(int32_t* out, size_t count, uint64_t seed) {
    uint64_t rng = seed ^ 0xbf58476d1ce4e5b9ULL;
    int32_t cur = 1700000000;
    for (size_t i = 0; i < count; ++i) {
        int32_t step = 1000 + static_cast<int32_t>(glorp_splitmix64(&rng) & 31u) - 16;
        cur += step;
        out[i] = cur;
    }
}

void gen_adc_waveform_i16(int16_t* out, size_t count, uint64_t seed) {
    uint64_t rng = seed ^ 0x94d049bb133111ebULL;
    for (size_t i = 0; i < count; ++i) {
        double s = 14000.0 * fast_sin(static_cast<double>(i) * 0.025)
                 + 3200.0 * fast_sin(static_cast<double>(i) * 0.11);
        int32_t n = static_cast<int32_t>(glorp_splitmix64(&rng) & 7u) - 4;
        out[i] = static_cast<int16_t>(static_cast<int32_t>(s) + n);
    }
}

void gen_lidar_extreme_f32(float* out, size_t count, uint64_t seed) {
    uint64_t rng = seed ^ 0x243f6a8885a308d3ULL;
    for (size_t i = 0; i < count; ++i) {
        uint64_t r = glorp_splitmix64(&rng);
        if ((r & 63u) == 0u) {
            // Extreme saturation spikes exceeding int32 range -> safely clamped by trunc_sat!
            out[i] = ((r & 64u) != 0u) ? 5.0e12f : -5.0e12f;
        } else {
            double v = 500.0 * fast_sin(static_cast<double>(i) * 0.03) + static_cast<double>(i % 256);
            out[i] = static_cast<float>(v);
        }
    }
}

} // namespace blosc2
