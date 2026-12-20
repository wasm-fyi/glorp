#include "wave_grid.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>
#include <string.h>

static inline uint64_t f64_bits(double v) {
    uint64_t b = 0;
    memcpy(&b, &v, sizeof(b));
    return b;
}

static inline uint64_t fnv1a64_u64(uint64_t h, uint64_t v) {
    for (int s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xffULL;
        h *= 1099511628211ULL;
    }
    return h;
}

static bool verify_symmetry_and_damping(WaveHeightfield& wf) {
    wf.reset(1.0, 0.05);
    const double mid = 0.5 * double(WaveHeightfield::N - 1);
    wf.inject_droplet(mid, mid, 7.5, 1.0);

    const double e0 = wf.total_energy();
    for (int t = 0; t < 35; ++t) {
        wf.step(0.35, 1.0);
    }
    const double e1 = wf.total_energy();

    if (!isfinite(e1) || e1 <= 0.0 || e1 >= e0) {
        return false;
    }

    // Verify 4-fold mirror symmetry around domain center
    for (int d = 2; d <= 18; d += 4) {
        const int x0 = (WaveHeightfield::N / 2) - d;
        const int x1 = (WaveHeightfield::N - 1) - x0;
        const double h0 = wf.height(x0, 48);
        const double h1 = wf.height(x1, 48);
        if (fabs(h0 - h1) > 1e-11) {
            return false;
        }
    }
    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    WaveHeightfield wf;
    if (!verify_symmetry_and_damping(wf)) {
        return 0xDEAD0001ULL;
    }

    uint64_t checksum = 14695981039346656037ULL;

    // Scene 1: Double-slit diffraction + refractive shoal + submerged rock pillar
    wf.reset(1.0, 0.14);
    wf.add_double_slit_barrier(34, 34, 62, 3);
    wf.add_refractive_lens(64.0, 48.0, 15.0, 0.58);
    wf.add_solid_disk(76.0, 30.0, 5.0);

    for (int step = 0; step < 120; ++step) {
        if (step < 75) {
            const double wave = 0.65 * sin(double(step) * 0.34);
            wf.inject_line_emitter(14, 16, WaveHeightfield::N - 17, wave);
        }
        wf.step(0.35, 1.0);
        if ((step & 15) == 15) {
            const double e = wf.total_energy();
            const double c = wf.caustic_flux_sum();
            if (!isfinite(e) || !isfinite(c)) {
                return 0xDEAD0002ULL;
            }
            checksum = fnv1a64_u64(checksum, f64_bits(e));
            checksum = fnv1a64_u64(checksum, f64_bits(c));
        }
    }

    // Scene 2: Multi-droplet pond interference around asymmetric obstacles
    wf.reset(1.0, 0.12);
    wf.add_solid_disk(42.0, 44.0, 7.0);
    wf.add_solid_disk(60.0, 62.0, 5.5);
    wf.add_refractive_lens(48.0, 28.0, 12.0, 0.65);

    for (int step = 0; step < 110; ++step) {
        if (step == 0) wf.inject_droplet(24.0, 32.0, 6.0, 1.15);
        if (step == 20) wf.inject_droplet(68.0, 36.0, 5.0, 0.95);
        if (step == 45) wf.inject_droplet(36.0, 72.0, 6.5, -0.85);
        wf.step(0.35, 1.0);
        if ((step & 15) == 15) {
            const double e = wf.total_energy();
            if (!isfinite(e)) {
                return 0xDEAD0003ULL;
            }
            checksum = fnv1a64_u64(checksum, f64_bits(e));
        }
    }

    for (int y = 4; y < WaveHeightfield::N - 4; y += 6) {
        for (int x = 4; x < WaveHeightfield::N - 4; x += 6) {
            checksum = fnv1a64_u64(checksum, f64_bits(wf.height(x, y)));
        }
    }

    return checksum;
}
