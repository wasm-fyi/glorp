#include "spectrum.hpp"
#include "glorp_shim.h"
#include "kiss_fftr.h"
#include <math.h>

namespace fdtd {

void analyzeProbeSpectrum(
    const float* incidentTrace,
    const float* transmittedTrace,
    SpectralMetrics& outMetrics
) {
    kiss_fftr_cfg cfg = kiss_fftr_alloc(N_FFT, 0, nullptr, nullptr);
    float* winIn = static_cast<float*>(glorp_malloc(N_FFT * sizeof(float)));
    float* winTx = static_cast<float*>(glorp_malloc(N_FFT * sizeof(float)));
    kiss_fft_cpx* specIn = static_cast<kiss_fft_cpx*>(glorp_malloc((N_FFT / 2 + 1) * sizeof(kiss_fft_cpx)));
    kiss_fft_cpx* specTx = static_cast<kiss_fft_cpx*>(glorp_malloc((N_FFT / 2 + 1) * sizeof(kiss_fft_cpx)));

    // Apply Hann window to minimize spectral leakage
    for (int i = 0; i < N_FFT; ++i) {
        const float w = 0.5f * (1.0f - cosf((2.0f * static_cast<float>(M_PI) * static_cast<float>(i)) / static_cast<float>(N_FFT - 1)));
        winIn[i] = incidentTrace[i] * w;
        winTx[i] = transmittedTrace[i] * w;
    }

    kiss_fftr(cfg, winIn, specIn);
    kiss_fftr(cfg, winTx, specTx);

    float totalP = 0.0f;
    float maxTxP = -1.0f;
    int peakB = 0;
    float inPAtPeak = 1e-12f;

    for (int k = 0; k <= N_FFT / 2; ++k) {
        const float txP = specTx[k].r * specTx[k].r + specTx[k].i * specTx[k].i;
        const float inP = specIn[k].r * specIn[k].r + specIn[k].i * specIn[k].i;
        outMetrics.powerSpec[k] = txP;
        totalP += txP;
        if (k >= 8 && k <= 160 && txP > maxTxP) {
            maxTxP = txP;
            peakB = k;
            inPAtPeak = (inP > 1e-12f) ? inP : 1e-12f;
        }
    }

    outMetrics.totalPower = totalP;
    outMetrics.peakBin = peakB;
    outMetrics.s21PeakRatio = sqrtf(maxTxP / inPAtPeak);

    glorp_free(specTx);
    glorp_free(specIn);
    glorp_free(winTx);
    glorp_free(winIn);
    glorp_free(cfg);
}

} // namespace fdtd
