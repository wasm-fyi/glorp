#include "teb_types.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" __attribute__((used)) unsigned __int128 __multi3(unsigned __int128 a, unsigned __int128 b) {
    uint64_t a_lo = (uint64_t)a, a_hi = (uint64_t)(a >> 64);
    uint64_t b_lo = (uint64_t)b, b_hi = (uint64_t)(b >> 64);
    uint64_t a0 = (uint32_t)a_lo, a1 = a_lo >> 32;
    uint64_t b0 = (uint32_t)b_lo, b1 = b_lo >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (uint32_t)p01 + (uint32_t)p10;
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32)
                + a_lo * b_hi + a_hi * b_lo;
    return ((unsigned __int128)hi << 64) | lo;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = 0x4607ULL;
    teb::TebBand *band = (teb::TebBand *)glorp_malloc(sizeof(teb::TebBand));

    for (int sc = 0; sc < 2; sc++) {
        gc_teb_reset();
        teb::init_teb_scenario(*band, sc);
        teb::optimize_teb_lm(*band, 3, 6);

        double r_buf[512], w_buf[512], min_clr = 0.0;
        int32_t m = teb::evaluate_teb_residuals(*band, r_buf, w_buf, &min_clr);
        double final_cost = 0.0;
        for (int32_t i = 0; i < m; i++) final_cost += w_buf[i] * r_buf[i] * r_buf[i];

        double total_t = 0.0;
        for (int32_t k = 0; k < band->n_poses - 1; k++) total_t += band->dt[k];

        gc_teb_load_band(band->poses, band->dt, band->n_poses);
        uint64_t gc_sig = gc_teb_eval_chain(band->obs, band->n_obs, band->cfg.min_obs_dist);

        uint64_t rec[5] = {
            (uint64_t)band->n_poses,
            (uint64_t)(total_t * 10000.0),
            (uint64_t)(final_cost * 100.0),
            (uint64_t)((min_clr + 10.0) * 10000.0),
            gc_sig
        };
        h = XXH64(rec, sizeof(rec), h);
        h = XXH64(band->poses, (size_t)band->n_poses * sizeof(teb::PoseSE2), h);
    }
    return h;
}
