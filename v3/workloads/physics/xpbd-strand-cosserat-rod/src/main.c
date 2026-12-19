#include "cosserat.h"
#include "xxhash.h"

static uint64_t quantize_f64(double x, double scale) {
    double s = x * scale;
    if (s > 1e14) s = 1e14;
    if (s < -1e14) s = -1e14;
    int64_t v = (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
    return (uint64_t)v;
}

static uint64_t hash_rod(uint64_t h, const CosseratRod *r) {
    for (int i = 0; i < r->n_nodes; i++) {
        uint64_t xyz[3] = {
            quantize_f64(r->pos[i].x, 10000.0),
            quantize_f64(r->pos[i].y, 10000.0),
            quantize_f64(r->pos[i].z, 10000.0)
        };
        h = XXH64(xyz, sizeof(xyz), h);
    }
    for (int i = 0; i < r->n_elems; i++) {
        uint64_t qq[4] = {
            quantize_f64(r->q[i].w, 10000.0),
            quantize_f64(r->q[i].x, 10000.0),
            quantize_f64(r->q[i].y, 10000.0),
            quantize_f64(r->q[i].z, 10000.0)
        };
        h = XXH64(qq, sizeof(qq), h);
    }
    return h;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = 0x99bd40d5e21c0001ULL;
    double dt = 1.0 / 90.0;

    /* 1. 6 bouncy curly hair strands colliding with head sphere */
    for (int s = 0; s < 6; s++) {
        CosseratRod *hair = create_curly_hair_strand(s, 18);
        for (int step = 0; step < 36; step++) {
            rod_try_substep(hair, dt, 6);
        }
        if (isnan(hair->pos[17].y) || isnan(hair->total_bend_energy)) __builtin_trap();
        h = hash_rod(h, hair);
    }

    /* 2. Surgical suture pulled at distal clamp */
    CosseratRod *suture = create_surgical_suture(24);
    for (int step = 0; step < 40; step++) {
        /* Kinematic pull of suture needle endpoint to exercise bend-twist + overstretch guard */
        suture->pos[23].x += 0.008;
        suture->pos[23].y += 0.003 * sin((double)step * 0.25);
        rod_try_substep(suture, dt, 8);
    }
    if (isnan(suture->pos[12].y) || isnan(suture->total_stretch_energy)) __builtin_trap();
    h = hash_rod(h, suture);

    /* 3. Coiled flexible hose with oscillating nozzle excitation */
    CosseratRod *hose = create_flexible_hose(22);
    for (int step = 0; step < 40; step++) {
        double phase = (double)step * 0.22;
        hose->pos[1].y = 0.55 + 0.09 * sin(phase);
        hose->pos[1].z = 0.06 * cos(phase * 1.5);
        rod_try_substep(hose, dt, 8);
    }
    if (isnan(hose->pos[21].y) || isnan(hose->total_bend_energy)) __builtin_trap();
    h = hash_rod(h, hose);

    uint64_t tail[3] = {
        (uint64_t)suture->overstretch_recoveries,
        quantize_f64(hose->total_bend_energy, 1000.0),
        quantize_f64(suture->total_stretch_energy, 1000.0)
    };
    return XXH64(tail, sizeof(tail), h);
}
