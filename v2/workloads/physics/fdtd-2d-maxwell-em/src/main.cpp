#include "glorp_shim.h"
#include "yee_grid.hpp"
#include "structures.hpp"
#include "spectrum.hpp"
#include <math.h>
#include <stdint.h>
#include <wasm_simd128.h>

using namespace fdtd;

static inline uint64_t fnv1a64(uint64_t h, uint64_t v) {
    h ^= v;
    h *= 1099511628211ULL;
    return h;
}

// Quantizes 4 floats simultaneously via Wasm2 saturating float-to-int SIMD128 (i32x4.trunc_sat_f32x4_s)
static inline uint64_t hashFloat4Sat(uint64_t h, const float* p, float scale) {
    v128_t v = wasm_v128_load(p);
    v128_t s = wasm_f32x4_mul(v, wasm_f32x4_splat(scale));
    v128_t q = wasm_i32x4_trunc_sat_f32x4(s);
    int32_t lanes[4];
    wasm_v128_store(lanes, q);
    for (int i = 0; i < 4; ++i) {
        h = fnv1a64(h, static_cast<uint32_t>(lanes[i]));
    }
    return h;
}

static bool selfCheckCpmlAbsorption(YeeGrid* g) {
    resetGridFields(g);
    double peakE = 0.0;
    for (int step = 0; step < 280; ++step) {
        const float jz = (step < 80) ? rickerPulse(step, 0.08f, 22.0f, g->dt) : 0.0f;
        stepFdtd(g, NX / 2, NY / 2, jz);
        const double e = computeDomainEnergy(g);
        if (!isfinite(e)) return false;
        if (e > peakE) peakE = e;
    }
    const double finalE = computeDomainEnergy(g);
    // Outgoing dipole radiation must exit through CPML with < 6% residual energy
    if (peakE <= 1e-4 || finalE > peakE * 0.06) return false;
    return true;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    YeeGrid* grid = createGrid();
    if (!selfCheckCpmlAbsorption(grid)) {
        return 0xDEAD0001ULL;
    }

    // -------------------------------------------------------------------------
    // Scene 1: 2D Photonic Crystal 90-degree Bend + KissFFT S21 Transmission
    // -------------------------------------------------------------------------
    buildPhotonicCrystalBend(grid);
    float* incidentTrace = static_cast<float*>(glorp_malloc(N_FFT * sizeof(float)));
    float* txTrace = static_cast<float*>(glorp_malloc(N_FFT * sizeof(float)));

    double phcPeakE = 0.0;
    for (int step = 0; step < N_FFT; ++step) {
        const float jz = rickerPulse(step, 0.065f, 36.0f, grid->dt);
        stepFdtd(grid, 36, 64, jz);
        // Probe 1: input waveguide port; Probe 2: bent output waveguide port
        incidentTrace[step] = grid->ez[64 * NX + 54];
        txTrace[step] = grid->ez[98 * NX + 88];
        if ((step & 15) == 0) {
            const double e = computeDomainEnergy(grid);
            if (!isfinite(e)) return 0xDEAD0002ULL;
            if (e > phcPeakE) phcPeakE = e;
        }
    }

    SpectralMetrics* spec = static_cast<SpectralMetrics*>(glorp_malloc(sizeof(SpectralMetrics)));
    analyzeProbeSpectrum(incidentTrace, txTrace, *spec);
    if (!isfinite(spec->totalPower) || spec->totalPower <= 1e-6f) {
        return 0xDEAD0003ULL;
    }

    uint64_t h = 14695981039346656037ULL;
    h = fnv1a64(h, static_cast<uint64_t>(spec->peakBin));
    for (int k = 0; k < 160; k += 4) {
        h = hashFloat4Sat(h, &spec->powerSpec[k], 1000.0f);
    }
    // Hash subsampled Ez photonic crystal field snapshot
    for (int y = PML_W; y < NY - PML_W; y += 4) {
        for (int x = PML_W; x + 4 <= NX - PML_W; x += 8) {
            h = hashFloat4Sat(h, &grid->ez[y * NX + x], 10000.0f);
        }
    }

    // -------------------------------------------------------------------------
    // Scene 2: PEC Microwave Horn Antenna + Dielectric Lens Radiation Pattern
    // -------------------------------------------------------------------------
    buildHornAntennaLens(grid);
    float arcFlux[N_ARC_DETECTORS] = {};
    const int hornFeedX = 28;
    const int hornFeedY = NY / 2;

    for (int step = 0; step < 360; ++step) {
        // Continuous 10 GHz-equivalent sinusoidal source with smooth turn-on
        const float ramp = (step < 30) ? (static_cast<float>(step) / 30.0f) : 1.0f;
        const float jz = ramp * sinf(0.38f * static_cast<float>(step));
        stepFdtd(grid, hornFeedX, hornFeedY, jz);
        if (step >= 180) {
            sampleArcPoynting(grid, 72, hornFeedY, 42.0f, arcFlux);
        }
    }

    const double hornE = computeDomainEnergy(grid);
    if (!isfinite(hornE) || hornE <= 1e-4) {
        return 0xDEAD0004ULL;
    }

    for (int k = 0; k < N_ARC_DETECTORS; k += 4) {
        h = hashFloat4Sat(h, &arcFlux[k], 1000.0f);
    }
    for (int y = PML_W; y < NY - PML_W; y += 4) {
        for (int x = PML_W; x + 4 <= NX - PML_W; x += 8) {
            h = hashFloat4Sat(h, &grid->ez[y * NX + x], 10000.0f);
        }
    }

    return h;
}
