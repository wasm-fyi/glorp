#include "radiosity.hpp"
#include "xxhash.h"

static inline int64_t q_f64(double v, double scale) {
    double s = v * scale;
    return (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    hc_v3_reset();

    RadiositySystem sys;
    build_spacecraft_scene(&sys);
    init_hemicube_weights(&sys);
    compute_all_view_factors(&sys);
    solve_progressive_radiosity(&sys, 400);
    solve_stefan_boltzmann_equilibrium(&sys, 18);

    int max_vals = 2 + sys.num_patches * 3;
    int64_t* digest_buf = (int64_t*)glorp_malloc(sizeof(int64_t) * (size_t)max_vals);
    int idx = 0;

    digest_buf[idx++] = (int64_t)sys.num_patches;
    digest_buf[idx++] = (int64_t)hc_clamped_rows();

    for (int i = 0; i < sys.num_patches; i++) {
        digest_buf[idx++] = q_f64((double)sys.patches[i].rad_total, 1e3);
        digest_buf[idx++] = q_f64((double)sys.patches[i].temp_k, 1e3);
        double row_sum = 0.0;
        for (int j = 0; j < sys.num_patches; j++) {
            row_sum += (double)sys.form_factors[i * sys.num_patches + j];
        }
        digest_buf[idx++] = q_f64(row_sum, 1e4);
    }

    return (uint64_t)XXH64(digest_buf, (size_t)idx * sizeof(int64_t), 0x48454D4943554245ULL);
}
