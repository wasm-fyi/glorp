#include "vina.h"
#include "xxhash.h"
#include <math.h>

static inline int32_t quant_f32(float v, float scale) {
    if (!isfinite(v)) return 0;
    float x = v * scale;
    if (x > 2000000000.0f) x = 2000000000.0f;
    if (x < -2000000000.0f) x = -2000000000.0f;
    return (int32_t)x;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x51A0D0C42026CAFEULL;

    DockingSystem *sys = parse_and_build_system(&rng);
    AffinityGridBox *box = build_affinity_grids_simd(sys);

    DockingPose top[8];
    int n_modes = run_vina_docking_mc(sys, box, top, 8, &rng);

    /* Ensure genuine favorable Vina binding affinity was found */
    if (n_modes < 4 || top[0].delta_g >= -1.0f || top[0].delta_g <= -25.0f) {
        __builtin_trap();
    }

    uint64_t h = XXH64(&sys->json_atoms_parsed, sizeof(uint32_t), 0xD0C42026ULL);
    for (int t = 0; t < XS_TYPE_COUNT; t++) {
        /* Hash strided grid samples using bulk-memory & XXH64 */
        for (int idx = 0; idx < GRID_CELLS; idx += 37) {
            int32_t qg = quant_f32(box->grids[t][idx], 10000.0f);
            h = XXH64(&qg, sizeof(qg), h);
        }
    }

    for (int m = 0; m < n_modes; m++) {
        int32_t mode_words[9] = {
            quant_f32(top[m].delta_g, 100000.0f),
            quant_f32(top[m].rmsd_from_best, 10000.0f),
            quant_f32(top[m].pos[0], 10000.0f),
            quant_f32(top[m].pos[1], 10000.0f),
            quant_f32(top[m].pos[2], 10000.0f),
            quant_f32(top[m].quat[0], 10000.0f),
            quant_f32(top[m].quat[1], 10000.0f),
            quant_f32(top[m].torsions[0], 10000.0f),
            quant_f32(top[m].torsions[1], 10000.0f),
        };
        h = XXH64(mode_words, sizeof(mode_words), h);
    }

    return h;
}
