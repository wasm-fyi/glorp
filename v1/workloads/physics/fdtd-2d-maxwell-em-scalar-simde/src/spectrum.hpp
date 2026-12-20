#pragma once
#include <stdint.h>

namespace fdtd {

constexpr int N_FFT = 512;

struct SpectralMetrics {
    float powerSpec[N_FFT / 2 + 1];
    float totalPower;
    int peakBin;
    float s21PeakRatio;
};

void analyzeProbeSpectrum(
    const float* incidentTrace,
    const float* transmittedTrace,
    SpectralMetrics& outMetrics
);

} // namespace fdtd
