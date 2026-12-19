#include "mic0_grid.h"
#include "xxhash.h"

static inline int32_t q_i32(float v) {
    if (v > 2e9f) return 2000000000;
    if (v < -2e9f) return -2000000000;
    return (int32_t)(v >= 0.0f ? (v + 0.5f) : (v - 0.5f));
}

static void inject_vortical_inflow(Mic0Domain *d, int32_t step) {
    float phase = 0.45f * (float)step;
    for (int32_t z = 0; z < MIC_NZ; z++) {
        float fz = (z + 0.5f) * MIC_DX;
        for (int32_t y = 0; y < MIC_NY; y++) {
            float fy = (y + 0.5f) * MIC_DX;
            for (int32_t x = 0; x < MIC_NX; x++) {
                float fx = (x + 0.5f) * MIC_DX;
                int32_t id = m_idx(x, y, z);
                if (step == 0) {
                    d->u[id] = 1.25f * sinf(3.14159265f * fy) + 0.35f * cosf(6.2831853f * fz);
                    d->v[id] = -0.55f * sinf(6.2831853f * fx) * cosf(3.14159265f * fy);
                    d->w[id] = 0.45f * sinf(6.2831853f * fx) * sinf(3.14159265f * fz);
                } else {
                    d->u[id] += 0.22f * cosf(phase + 4.0f * fy);
                    d->v[id] -= 0.18f * sinf(phase + 5.0f * fx);
                    d->w[id] += 0.14f * sinf(phase + 4.0f * fz);
                }
            }
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    Mic0Domain dom;
    mic0_build_domain(&dom);

    float dt_over_rho = 0.025f;
    mic0_assemble_matrix(&dom, dt_over_rho);
    mic0_factorize(&dom, 0.97f);

    for (int32_t step = 0; step < 6; step++) {
        inject_vortical_inflow(&dom, step);
        for (int32_t i = 0; i < MIC_TOTAL; i++) dom.press[i] = 0.0f;

        float div0 = 0.0f, div1 = 0.0f;
        mic0_compute_divergence(&dom, &div0);
        if (step == 0) dom.initial_div_l2 = div0;

        mic0_pcg_solve(&dom, 80, 1e-5f);
        mic0_project_velocities(&dom, dt_over_rho);
        mic0_compute_divergence(&dom, &div1);
        dom.final_div_l2 = div1;
    }

    XXH64_state_t *st = XXH64_createState();
    XXH64_reset(st, 0x4D494330504347ULL);

    int32_t *qbuf = (int32_t *)glorp_malloc((size_t)MIC_TOTAL * sizeof(int32_t));
    for (int32_t i = 0; i < MIC_TOTAL; i++) {
        qbuf[i] = q_i32(dom.press[i] * 4096.0f + dom.u[i] * 512.0f + dom.v[i] * 256.0f);
    }
    XXH64_update(st, qbuf, (size_t)MIC_TOTAL * sizeof(int32_t));

    uint32_t meta_stats[3] = {
        dom.total_pcg_iters,
        (uint32_t)q_i32(dom.initial_div_l2 * 100.0f),
        (uint32_t)q_i32(dom.final_div_l2 * 10000.0f)
    };
    XXH64_update(st, meta_stats, sizeof(meta_stats));
    return XXH64_digest(st);
}
