#include "multiphase_types.h"
#include "xxhash.h"
#include <string.h>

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

void mp_init_domain(MultiphaseSph *s) {
    s->count = 0;
    s->px = (float *)zalloc_bytes(MP_MAX_P * sizeof(float));
    s->py = (float *)zalloc_bytes(MP_MAX_P * sizeof(float));
    s->pz = (float *)zalloc_bytes(MP_MAX_P * sizeof(float));
    s->vx = (float *)zalloc_bytes(MP_MAX_P * sizeof(float));
    s->vy = (float *)zalloc_bytes(MP_MAX_P * sizeof(float));
    s->vz = (float *)zalloc_bytes(MP_MAX_P * sizeof(float));
    s->ax = (float *)zalloc_bytes(MP_MAX_P * sizeof(float));
    s->ay = (float *)zalloc_bytes(MP_MAX_P * sizeof(float));
    s->az = (float *)zalloc_bytes(MP_MAX_P * sizeof(float));
    s->rho = (float *)zalloc_bytes(MP_MAX_P * sizeof(float));
    s->rho_rest = (float *)zalloc_bytes(MP_MAX_P * sizeof(float));
    s->press = (float *)zalloc_bytes(MP_MAX_P * sizeof(float));
    s->alpha = (float *)zalloc_bytes(MP_MAX_P * 3 * sizeof(float));
    s->dalpha = (float *)zalloc_bytes(MP_MAX_P * 3 * sizeof(float));
    s->ud_x = (float *)zalloc_bytes(MP_MAX_P * 3 * sizeof(float));
    s->ud_y = (float *)zalloc_bytes(MP_MAX_P * 3 * sizeof(float));
    s->ud_z = (float *)zalloc_bytes(MP_MAX_P * 3 * sizeof(float));
    s->cell_head = (int32_t *)zalloc_bytes(MP_HASH_TOTAL * sizeof(int32_t));
    s->cell_next = (int32_t *)zalloc_bytes(MP_MAX_P * sizeof(int32_t));
    s->simplex_clamps = 0;
    s->immiscible_pairs = 0;

    /* 9x9x8 = 648 particles in stratified oil-water-creamer tank */
    for (int32_t iz = 0; iz < 8; iz++) {
        for (int32_t iy = 0; iy < 9; iy++) {
            for (int32_t ix = 0; ix < 9; ix++) {
                int32_t i = s->count++;
                float x = 0.14f + (float)ix * 0.09f;
                float y = 0.12f + (float)iy * 0.085f;
                float z = 0.14f + (float)iz * 0.09f;

                s->px[i] = x;
                s->py[i] = y;
                s->pz[i] = z;

                /* Swirling milk-in-coffee vortex stirring */
                s->vx[i] = -0.75f * (z - 0.5f);
                s->vy[i] = (y > 0.55f) ? -0.35f : 0.25f * sinf(6.2831853f * x);
                s->vz[i] = 0.75f * (x - 0.5f);

                float a0 = 1.0f, a1 = 0.0f, a2 = 0.0f;
                if (iy < 3 && ((ix + iz) & 1) == 0) {
                    /* Immiscible buoyant oil pocket rising from bottom */
                    a0 = 0.15f; a1 = 0.85f; a2 = 0.0f;
                } else if (iy >= 6 && (x - 0.5f) * (x - 0.5f) + (z - 0.5f) * (z - 0.5f) < 0.12f) {
                    /* Miscible dense creamer plume sinking from top */
                    a0 = 0.25f; a1 = 0.0f; a2 = 0.75f;
                }
                s->alpha[i * 3 + 0] = a0;
                s->alpha[i * 3 + 1] = a1;
                s->alpha[i * 3 + 2] = a2;
            }
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    MultiphaseSph sph;
    mp_init_domain(&sph);

    for (int32_t step = 0; step < 26; step++) {
        mp_step(&sph, 0.0045f);
    }

    sph.mixing_entropy = mp_compute_mixing_entropy(&sph);

    XXH64_state_t *st = XXH64_createState();
    XXH64_reset(st, 0x4D554C5449535048ULL);

    for (int32_t i = 0; i < sph.count; i++) {
        int32_t q[6] = {
            q_i32(sph.px[i] * 8192.0f),
            q_i32(sph.py[i] * 8192.0f),
            q_i32(sph.pz[i] * 8192.0f),
            q_i32(sph.alpha[i * 3 + 0] * 4096.0f),
            q_i32(sph.alpha[i * 3 + 1] * 4096.0f),
            q_i32(sph.alpha[i * 3 + 2] * 4096.0f)
        };
        XXH64_update(st, q, sizeof(q));
    }

    uint32_t stats[3] = {
        sph.simplex_clamps,
        sph.immiscible_pairs,
        (uint32_t)q_i32(sph.mixing_entropy * 100000.0f)
    };
    XXH64_update(st, stats, sizeof(stats));
    return XXH64_digest(st);
}
