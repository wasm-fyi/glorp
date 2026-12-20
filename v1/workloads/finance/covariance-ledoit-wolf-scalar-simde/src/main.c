#include "lw_shrink.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    uint64_t h = glorp_fnv1a64_init();

    const size_t T_list[2] = { 180u, 110u };
    const size_t N_list[2] = { 64u, 80u };
    const uint64_t seeds[2] = { 0x243F6A8885A308D3ULL, 0x13198A2E03707344ULL };
    const double fvols[2] = { 0.012, 0.022 };
    const double ivols[2] = { 0.018, 0.025 };

    for (int s = 0; s < 2; s++) {
        glorp_heap_reset();
        LedoitWolfState st = lw_alloc(T_list[s], N_list[s]);
        lw_generate_panel(&st, seeds[s], fvols[s], ivols[s], 4 + s * 2);
        lw_estimate_shrinkage(&st);

        double *weights = (double *)glorp_malloc(st.N * sizeof(double));
        double pvar = 0.0;
        if (lw_solve_gmv_portfolio(&st, weights, &pvar) != 0) {
            return 0xDEAD0001ULL | (uint64_t)s;
        }
        h = lw_quantize_and_hash(&st, weights, pvar, h);
    }

    return h;
}
