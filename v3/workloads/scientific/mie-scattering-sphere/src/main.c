#include "mie.h"
#include "xxhash.h"
#include <math.h>

typedef struct {
    double x;
    double m_re;
    double m_im;
} MieCase;

static inline uint64_t mix64(uint64_t h, uint64_t x) {
    uint64_t z = h ^ x;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static inline uint64_t quantize_f64(double v, double scale) {
    if (!isfinite(v)) return 0;
    double s = v * scale;
    return (uint64_t)(int64_t)(s >= 0.0 ? (s + 0.5) : (s - 0.5));
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    static const MieCase cases[] = {
        {0.18, 1.333, 1.0e-7},  /* Rayleigh water droplet */
        {1.85, 1.500, 0.002},   /* Dielectric silica Mie resonance */
        {4.75, 1.333, 1.0e-6},  /* Cloud droplet forward-peaked */
        {10.4, 1.450, 0.015},   /* Weakly absorbing aerosol */
        {18.2, 1.750, 0.440},   /* Carbonaceous soot */
        {2.60, 0.310, 2.850},   /* Plasmonic metallic sphere */
        {32.0, 1.333, 0.0005},  /* Geometric-optics transition droplet */
    };
    const int n_cases = (int)(sizeof(cases) / sizeof(cases[0]));

    MieResult *res = (MieResult *)glorp_malloc(sizeof(MieResult));
    int32_t *q_p11 = (int32_t *)glorp_malloc(sizeof(int32_t) * MIE_NANG);

    uint64_t acc = 0xcbf29ce484222325ULL;

    for (int i = 0; i < n_cases; ++i) {
        int32_t rc = mie_try_eval(cases[i].x, cases[i].m_re, cases[i].m_im, res);
        if (rc != 0) __builtin_trap();

        /* Energy conservation & asymmetry bounds */
        if (res->qabs < -1e-9 || res->qext <= 0.0 || res->g_asym < -1.0001 || res->g_asym > 1.0001) {
            __builtin_trap();
        }

        acc = mix64(acc, (uint64_t)res->nstop);
        acc = mix64(acc, quantize_f64(res->qext, 100000.0));
        acc = mix64(acc, quantize_f64(res->qsca, 100000.0));
        acc = mix64(acc, quantize_f64(res->qabs, 100000.0));
        acc = mix64(acc, quantize_f64(res->qback, 100000.0));
        acc = mix64(acc, quantize_f64(res->qpr, 100000.0));
        acc = mix64(acc, quantize_f64(res->g_asym, 100000.0));
        acc = mix64(acc, quantize_f64(res->phase_integral, 1000.0));

        for (int j = 0; j < MIE_NANG; ++j) {
            double v = log(1.0 + res->p11[j]) * 10000.0;
            q_p11[j] = (int32_t)(v + 0.5);
        }
        uint64_t h_ang = (uint64_t)XXH64(q_p11, sizeof(int32_t) * MIE_NANG, acc);
        acc = mix64(acc, h_ang);
    }

    /* Exercise Wasm 3.0 try_table exception handling on an invalid optical probe (x <= 0) */
    int32_t exn_rc = mie_try_eval(-0.5, 1.33, 0.0, res);
    if (exn_rc != -101) __builtin_trap();
    acc = mix64(acc, (uint64_t)(int64_t)exn_rc);

    return acc;
}
