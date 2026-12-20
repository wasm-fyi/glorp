#include "diagnostics.hpp"
#include "glorp_shim.h"
#include "kiss_fft.h"
#include <math.h>
#include <string.h>

SpectralStats analyze_structure_factor(const double *phi, uint32_t n) {
    const uint32_t n2 = n * n;
    kiss_fft_cfg cfg = kiss_fft_alloc((int)n, 0, nullptr, nullptr);

    kiss_fft_cpx *buf = (kiss_fft_cpx *)glorp_malloc(n2 * sizeof(kiss_fft_cpx));
    kiss_fft_cpx *row_in = (kiss_fft_cpx *)glorp_malloc(n * sizeof(kiss_fft_cpx));
    kiss_fft_cpx *row_out = (kiss_fft_cpx *)glorp_malloc(n * sizeof(kiss_fft_cpx));
    double *radial_power = (double *)glorp_calloc(n, sizeof(double));
    uint32_t *radial_count = (uint32_t *)glorp_calloc(n, sizeof(uint32_t));

    if (!cfg || !buf || !row_in || !row_out || !radial_power || !radial_count) {
        return SpectralStats{0.0, 0.0, 0.0, 0};
    }

    double mean = 0.0;
    for (uint32_t i = 0; i < n2; i++) mean += phi[i];
    mean /= (double)n2;

    // 1D row FFTs
    for (uint32_t y = 0; y < n; y++) {
        for (uint32_t x = 0; x < n; x++) {
            row_in[x].r = (float)(phi[y * n + x] - mean);
            row_in[x].i = 0.0f;
        }
        kiss_fft(cfg, row_in, buf + y * n);
    }

    // 1D column FFTs
    for (uint32_t x = 0; x < n; x++) {
        for (uint32_t y = 0; y < n; y++) {
            row_in[y] = buf[y * n + x];
        }
        kiss_fft(cfg, row_in, row_out);
        for (uint32_t y = 0; y < n; y++) {
            buf[y * n + x] = row_out[y];
        }
    }

    // Radial wavenumber binning S(k)
    const int half = (int)(n / 2u);
    double total_power = 0.0;
    double weighted_k = 0.0;
    double peak_power = 0.0;

    for (uint32_t ky = 0; ky < n; ky++) {
        int sy = ((int)ky <= half) ? (int)ky : ((int)ky - (int)n);
        for (uint32_t kx = 0; kx < n; kx++) {
            int sx = ((int)kx <= half) ? (int)kx : ((int)kx - (int)n);
            if (sx == 0 && sy == 0) continue;

            const kiss_fft_cpx c = buf[ky * n + kx];
            const double p = (double)c.r * (double)c.r + (double)c.i * (double)c.i;
            const double kmag = sqrt((double)(sx * sx + sy * sy));
            uint32_t kbin = (uint32_t)(kmag + 0.5);
            if (kbin < n) {
                radial_power[kbin] += p;
                radial_count[kbin] += 1u;
            }
            total_power += p;
            weighted_k += kmag * p;
            if (p > peak_power) peak_power = p;
        }
    }

    uint64_t h = glorp_fnv1a64_init();
    for (uint32_t k = 1; k < n / 2u; k++) {
        double avg_p = (radial_count[k] > 0u) ? (radial_power[k] / (double)radial_count[k]) : 0.0;
        uint64_t bits = 0;
        memcpy(&bits, &avg_p, sizeof(bits));
        h = glorp_fnv1a64_u64(h, bits);
    }

    glorp_free(radial_count);
    glorp_free(radial_power);
    glorp_free(row_out);
    glorp_free(row_in);
    glorp_free(buf);
    glorp_free(cfg);

    const double k1 = (total_power > 1e-12) ? (weighted_k / total_power) : 1.0;
    const double dom_len = (2.0 * M_PI * (double)n) / (2.0 * M_PI * k1);
    return SpectralStats{k1, dom_len, peak_power, h};
}
