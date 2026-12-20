#include "md.h"
#include "xxhash.h"

static inline uint32_t f32_bits(float v) {
    uint32_t u = 0;
    __builtin_memcpy(&u, &v, sizeof(u));
    return u;
}

static bool self_check(MDSystem *sys) {
    float *fx_ref = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    float *fy_ref = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    float *fz_ref = (float *)glorp_malloc(NUM_ATOMS * sizeof(float));
    float u_ref = 0.0f, w_ref = 0.0f;

    md_compute_forces_scalar(sys, fx_ref, fy_ref, fz_ref, &u_ref, &w_ref);

    if (fabsf(u_ref - sys->potential_e) > 0.001f * (1.0f + fabsf(u_ref))) return false;
    for (int i = 0; i < NUM_ATOMS; i++) {
        if (fabsf(fx_ref[i] - sys->fx[i]) > 1e-3f ||
            fabsf(fy_ref[i] - sys->fy[i]) > 1e-3f ||
            fabsf(fz_ref[i] - sys->fz[i]) > 1e-3f) {
            return false;
        }
    }
    return true;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    MDSystem sys;
    /* Solid FCC density rho* = 0.88, initial crystal temperature T* = 0.35 */
    md_init_fcc(&sys, 0.88f, 0.35f);

    if (!self_check(&sys)) {
        return 0xDEAD0001ULL;
    }

    const float dt = 0.0045f;

    /* Phase 1: NVE microcanonical crystal phase (check energy conservation) */
    float e0 = sys.kinetic_e + sys.potential_e;
    for (int step = 0; step < 35; step++) {
        md_step_verlet(&sys, dt);
    }
    float e1 = sys.kinetic_e + sys.potential_e;
    if (fabsf(e1 - e0) > 0.02f * fabsf(e0)) {
        return 0xDEAD0002ULL;
    }

    /* Phase 2: Berendsen heating ramp across crystal melting transition T* = 0.35 -> 1.95 */
    for (int step = 0; step < 110; step++) {
        float frac = (float)step / 109.0f;
        float target_t = 0.35f + frac * 1.60f;
        md_step_verlet(&sys, dt);
        md_apply_berendsen(&sys, target_t, 0.12f);
    }

    float temp = 0.0f, press = 0.0f, msd = 0.0f;
    uint32_t rdf_hist[RDF_BINS];
    md_compute_observables(&sys, &temp, &press, &msd, rdf_hist);

    /* Pack state + observables + RDF for XXH64 */
    size_t words_cap = 4 + RDF_BINS + NUM_ATOMS * 6;
    uint32_t *buf = (uint32_t *)glorp_malloc(words_cap * sizeof(uint32_t));
    if (!buf) return 0xDEAD0003ULL;

    size_t n = 0;
    buf[n++] = f32_bits(temp);
    buf[n++] = f32_bits(press);
    buf[n++] = f32_bits(msd);
    buf[n++] = sys.nlist_rebuilds;
    for (int b = 0; b < RDF_BINS; b++) {
        buf[n++] = rdf_hist[b];
    }
    for (int i = 0; i < NUM_ATOMS; i++) {
        buf[n++] = f32_bits(sys.x[i]);
        buf[n++] = f32_bits(sys.y[i]);
        buf[n++] = f32_bits(sys.z[i]);
        buf[n++] = f32_bits(sys.vx[i]);
        buf[n++] = f32_bits(sys.vy[i]);
        buf[n++] = f32_bits(sys.vz[i]);
    }

    return XXH64(buf, n * sizeof(uint32_t), 0x4C4A31325F564552ULL);
}
