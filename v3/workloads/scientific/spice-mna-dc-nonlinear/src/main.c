#include "spice.h"
#include "glorp_shim.h"
#include <string.h>

static uint64_t mix64(uint64_t h, uint64_t v) {
    h ^= v;
    h *= 1099511628211ULL;
    h ^= h >> 29;
    return h;
}

static uint64_t quantize_f64(double v, double scale) {
    double s = v * scale;
    if (s > 4e15) s = 4e15;
    if (s < -4e15) s = -4e15;
    int64_t q = (int64_t)s;
    return (uint64_t)q;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    mna_mem_reset();

    uint64_t h = 14695981039346656037ULL;
    uint32_t slot = 0;

    uint8_t digest_buf[1024];
    int dpos = 0;

    int n_ckts = get_netlist_count();
    for (int c = 0; c < n_ckts; c++) {
        Circuit ckt;
        int sweep_dev = 0;
        double sw_start = 0.0, sw_stop = 0.0;
        int sw_steps = 1;

        if (!load_netlist_json(get_netlist_json(c), &ckt, &sweep_dev,
                               &sw_start, &sw_stop, &sw_steps)) {
            return 0;
        }

        double x_seed[MAX_MNA_DIM];
        memset(x_seed, 0, sizeof(x_seed));

        for (int s = 0; s < sw_steps; s++) {
            double frac = (sw_steps > 1) ? ((double)s / (double)(sw_steps - 1)) : 0.0;
            double v_sweep = sw_start + frac * (sw_stop - sw_start);
            ckt.devs[sweep_dev].p0 = v_sweep;

            DcSolveResult res = solve_dc_operating_point(&ckt, x_seed);
            /* Warm-start next sweep point from converged operating point */
            for (int i = 0; i < ckt.dim; i++) {
                x_seed[i] = res.x[i];
            }

            mna_mem_archive_op(slot++, res.x, (uint32_t)ckt.dim);

            h = mix64(h, (uint64_t)res.converged);
            h = mix64(h, (uint64_t)res.region_mask);
            h = mix64(h, (uint64_t)(res.max_kcl_res < 1e-6 ? 1 : 0));

            for (int i = 0; i < ckt.num_nodes; i++) {
                uint64_t qv = quantize_f64(res.x[i], 1e6);
                h = mix64(h, qv);
                if (dpos + 8 <= (int)sizeof(digest_buf)) {
                    memcpy(digest_buf + dpos, &qv, 8);
                    dpos += 8;
                }
            }
            /* Fold branch currents (scaled in microamps) */
            for (int i = ckt.num_nodes; i < ckt.dim; i++) {
                uint64_t qi = quantize_f64(res.x[i], 1e7);
                h = mix64(h, qi);
            }
        }
    }

    while ((dpos & 15) != 0 && dpos < (int)sizeof(digest_buf)) {
        digest_buf[dpos++] = 0;
    }

    uint64_t bank_hash = mna_mem_digest(slot);
    uint64_t simd_hash = spice_relaxed_hash(digest_buf, dpos, h);
    return mix64(bank_hash, simd_hash);
}
