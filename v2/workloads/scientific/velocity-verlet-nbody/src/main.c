#include "nbody.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

static uint64_t quantize_f64(double v, double scale) {
    double sv = v * scale;
    int64_t q = (int64_t)(sv >= 0.0 ? sv + 0.5 : sv - 0.5);
    return (uint64_t)q;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    NBodySoA sys;
    nbody_alloc(&sys);
    nbody_init_solar_system(&sys);
    nbody_compute_accel_simd(&sys);

    NBodyInvariants e0 = nbody_invariants(&sys);

    for (int step = 0; step < NBODY_STEPS; ++step) {
        nbody_step_verlet_simd(&sys, NBODY_DT);
    }

    NBodyInvariants e1 = nbody_invariants(&sys);

    uint64_t buf[16 + NBODY_COUNT * 3];
    int k = 0;
    buf[k++] = quantize_f64(e0.total_energy, 1e9);
    buf[k++] = quantize_f64(e1.total_energy, 1e9);
    buf[k++] = quantize_f64(fabs(e1.total_energy - e0.total_energy), 1e11);
    buf[k++] = quantize_f64(e1.kinetic, 1e9);
    buf[k++] = quantize_f64(e1.potential, 1e9);
    buf[k++] = quantize_f64(e1.lx - e0.lx, 1e12);
    buf[k++] = quantize_f64(e1.ly - e0.ly, 1e12);
    buf[k++] = quantize_f64(e1.lz - e0.lz, 1e12);
    buf[k++] = quantize_f64(e1.lz, 1e9);

    for (int i = 0; i < NBODY_COUNT; ++i) {
        buf[k++] = quantize_f64(sys.px[i], 1e8);
        buf[k++] = quantize_f64(sys.py[i], 1e8);
        buf[k++] = quantize_f64(sys.pz[i], 1e8);
    }

    return XXH64(buf, (size_t)k * sizeof(uint64_t), 0x7E41E7B0D72026ULL);
}
