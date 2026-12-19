#include "darcy.h"
#include "glorp_shim.h"

static inline uint64_t hash_f64(uint64_t h, double v) {
    int64_t q = (v >= 0.0) ? (int64_t)(v * 1e6 + 0.5) : (int64_t)(v * 1e6 - 0.5);
    return glorp_fnv1a64_u64(h, (uint64_t)q);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();
    const int nx = 72;
    const int nz = 48;

    for (int sc = 0; sc < 3; sc++) {
        DarcyGrid *g = darcy_create(nx, nz, 1.0, 1.0, 12.0, 2.0);
        darcy_setup_scenario(g, sc);

        DarcySolveStats stats = darcy_solve_rb_sor(g, 1.88, 1e-7, 2400);
        if (stats.flux_rel_err > 5e-3 || stats.q_in <= 0.0) {
            return 0xDEAD0000ULL | (uint64_t)sc;
        }

        /* Verify discrete maximum principle on active porous cells */
        int n = nx * nz;
        for (int i = 0; i < n; i++) {
            if (g->perm[i] > 0.0) {
                if (g->head[i] < 1.999 || g->head[i] > 12.001) {
                    return 0xDEAD0100ULL | (uint64_t)sc;
                }
            }
        }

        StreamlineStats tr = darcy_trace_streamlines(g, 20, 0.25);
        if (tr.particles_exited < 16) {
            return 0xDEAD0200ULL | (uint64_t)sc;
        }

        h = glorp_fnv1a64_u64(h, (uint64_t)stats.iters);
        h = hash_f64(h, stats.q_in);
        h = hash_f64(h, stats.q_out);
        h = hash_f64(h, tr.mean_path_len);
        h = hash_f64(h, tr.min_travel_time);
        h = glorp_fnv1a64_u64(h, tr.trace_hash);

        for (int i = 0; i < n; i += 17) {
            h = hash_f64(h, g->head[i]);
        }
    }

    return h;
}
