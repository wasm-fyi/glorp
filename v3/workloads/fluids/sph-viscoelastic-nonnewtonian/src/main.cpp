#include "visco_types.hpp"
#include "xxhash.h"
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static inline void *zalloc_bytes(size_t n) {
    void *p = glorp_malloc(n);
    memset(p, 0, n);
    return p;
}

static inline int32_t q_i32(float v) {
    if (v > 2e9f) return 2000000000;
    if (v < -2e9f) return -2000000000;
    return (int32_t)(v >= 0.0f ? (v + 0.5f) : (v - 0.5f));
}

void visco_init_domain(ViscoSph &s) {
    s.count = 0;
    s.px = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.py = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.pz = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.vx = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.vy = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.vz = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.ax = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.ay = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.az = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.rho = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.press = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.lambda_thix = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.eta_eff = (float *)zalloc_bytes(VP_MAX * sizeof(float));
    s.tau = (SymStress *)zalloc_bytes(VP_MAX * sizeof(SymStress));
    s.grad_v = (float *)zalloc_bytes(VP_MAX * 9 * sizeof(float));
    s.cell_head = (int32_t *)zalloc_bytes(VP_HASH_TOTAL * sizeof(int32_t));
    s.cell_next = (int32_t *)zalloc_bytes(VP_MAX * sizeof(int32_t));
    s.tail_visits = 0;
    s.wi_substeps = 0;
    s.max_n1_climb = 0.0f;

    // 9x8x8 = 576 non-Newtonian mud/polymer particles
    for (int32_t iz = 0; iz < 8; iz++) {
        for (int32_t iy = 0; iy < 8; iy++) {
            for (int32_t ix = 0; ix < 9; ix++) {
                int32_t i = s.count++;
                s.px[i] = 0.14f + (float)ix * 0.088f;
                s.py[i] = 0.12f + (float)iy * 0.085f;
                s.pz[i] = 0.16f + (float)iz * 0.092f;
                s.rho[i] = 1120.0f;
                s.lambda_thix[i] = 0.85f;
                s.eta_eff[i] = 12.0f;
                // Initial lateral slump velocity
                s.vx[i] = 0.28f * (s.px[i] - 0.50f);
                s.vy[i] = -0.15f;
                s.vz[i] = 0.0f;
            }
        }
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    visco_exn_reset();

    ViscoSph sph;
    visco_init_domain(sph);

    for (int32_t step = 0; step < 24; step++) {
        visco_step(sph, 0.0038f, 6.5f);
    }

    XXH64_state_t *st = XXH64_createState();
    XXH64_reset(st, 0x4F4C44524F594442ULL);

    for (int32_t i = 0; i < sph.count; i++) {
        int32_t q[7] = {
            q_i32(sph.px[i] * 8192.0f),
            q_i32(sph.py[i] * 8192.0f),
            q_i32(sph.pz[i] * 8192.0f),
            q_i32(sph.lambda_thix[i] * 4096.0f),
            q_i32(sph.tau[i].xx * 256.0f),
            q_i32(sph.tau[i].yy * 256.0f),
            q_i32(sph.tau[i].xy * 256.0f)
        };
        XXH64_update(st, q, sizeof(q));
    }

    uint32_t stats[3] = {
        sph.tail_visits,
        sph.wi_substeps,
        (uint32_t)q_i32(sph.max_n1_climb * 100.0f)
    };
    XXH64_update(st, stats, sizeof(stats));
    return XXH64_digest(st) ^ visco_exn_digest();
}
