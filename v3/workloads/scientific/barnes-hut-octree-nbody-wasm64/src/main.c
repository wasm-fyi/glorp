#include "sim.h"
#define XXH_HAS_INCLUDE(x) 0
#define XXH_VECTOR 0
#include "xxhash.h"

typedef struct {
    bool ok;
    uint64_t digest;
} AuditResult;

typedef AuditResult (*AuditStageFn)(const ParticleSystem *, const Octree *,
                                    const SimDiagnostics *, const SimDiagnostics *);

static int32_t quant_f32(float v, float scale) {
    float s = v * scale;
    if (s > 2.0e9f) s = 2.0e9f;
    if (s < -2.0e9f) s = -2.0e9f;
    return (int32_t)s;
}

static AuditResult audit_conservation(const ParticleSystem *ps, const Octree *tree,
                                      const SimDiagnostics *init_d, const SimDiagnostics *fin_d) {
    (void)ps;
    double e0 = init_d->total_energy;
    double e1 = fin_d->total_energy;
    double rel_e_drift = (e1 - e0) / (e0 < 0.0 ? -e0 : (e0 + 1e-9));
    if (rel_e_drift < 0.0) rel_e_drift = -rel_e_drift;

    double mom_norm = sim_sqrtd(fin_d->mom_x * fin_d->mom_x +
                                fin_d->mom_y * fin_d->mom_y +
                                fin_d->mom_z * fin_d->mom_z);

    bool ok = (tree->node_count >= 256)
           && (init_d->rms_rel_force_err < 0.015)
           && (fin_d->rms_rel_force_err < 0.015)
           && (rel_e_drift < 0.03)
           && (mom_norm < 0.25)
           && (fin_d->quad_evals > 100000ULL);

    int64_t metrics[8] = {
        (int64_t)(e0 * 10000.0),
        (int64_t)(e1 * 10000.0),
        (int64_t)(fin_d->kinetic_energy * 10000.0),
        (int64_t)(fin_d->potential_energy * 10000.0),
        (int64_t)(fin_d->ang_x * 10000.0),
        (int64_t)(fin_d->ang_y * 10000.0),
        (int64_t)(fin_d->ang_z * 10000.0),
        (int64_t)tree->node_count
    };
    uint64_t digest = XXH64(metrics, sizeof(metrics), 0xB47E5407ULL);
    return (AuditResult){ ok, digest };
}

static AuditResult audit_phase_space(const ParticleSystem *ps, const Octree *tree,
                                     const SimDiagnostics *init_d, const SimDiagnostics *fin_d) {
    (void)init_d;
    (void)fin_d;
    int32_t *qbuf = (int32_t *)glorp_malloc((size_t)ps->n * 6u * sizeof(int32_t));
    for (int32_t i = 0; i < ps->n; i++) {
        qbuf[i * 6 + 0] = quant_f32(ps->px[i], 1000.0f);
        qbuf[i * 6 + 1] = quant_f32(ps->py[i], 1000.0f);
        qbuf[i * 6 + 2] = quant_f32(ps->pz[i], 1000.0f);
        qbuf[i * 6 + 3] = quant_f32(ps->vx[i], 1000.0f);
        qbuf[i * 6 + 4] = quant_f32(ps->vy[i], 1000.0f);
        qbuf[i * 6 + 5] = quant_f32(ps->vz[i], 1000.0f);
    }
    uint64_t h1 = XXH64(qbuf, (size_t)ps->n * 6u * sizeof(int32_t), 0x517CC1B727220A95ULL);

    /* Also hash octree root monopole & quadrupole moments */
    int32_t qroot[10] = {
        quant_f32(tree->nodes[0].mass,  1000.0f),
        quant_f32(tree->nodes[0].com_x, 1000.0f),
        quant_f32(tree->nodes[0].com_y, 1000.0f),
        quant_f32(tree->nodes[0].com_z, 1000.0f),
        quant_f32(tree->nodes[0].qxx,   100.0f),
        quant_f32(tree->nodes[0].qyy,   100.0f),
        quant_f32(tree->nodes[0].qzz,   100.0f),
        quant_f32(tree->nodes[0].qxy,   100.0f),
        quant_f32(tree->nodes[0].qxz,   100.0f),
        quant_f32(tree->nodes[0].qyz,   100.0f),
    };
    uint64_t h2 = XXH64(qroot, sizeof(qroot), h1);
    return (AuditResult){ tree->nodes[0].mass > 20.0f, h2 };
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    ParticleSystem ps;
    Octree tree;
    sim_alloc_system(&ps, &tree);
    sim_init_colliding_galaxies(&ps);

    SimDiagnostics init_diag = {0};
    SimDiagnostics final_diag = {0};
    sim_run_leapfrog(&ps, &tree, SIM_STEPS, SIM_DT, &init_diag, &final_diag);

    /* Indirect function-pointer table (exercises Wasm 2.0 reference-types + multi-value) */
    static const AuditStageFn stages[2] = {
        audit_conservation,
        audit_phase_space
    };

    uint64_t acc = glorp_fnv1a64_init();
    acc = glorp_fnv1a64_u64(acc, final_diag.quad_evals);
    acc = glorp_fnv1a64_u64(acc, final_diag.leaf_evals);
    acc = glorp_fnv1a64_u64(acc, (uint64_t)tree.max_depth);

    for (int i = 0; i < 2; i++) {
        AuditResult r = stages[i](&ps, &tree, &init_diag, &final_diag);
        if (!r.ok) {
            return 0xDEAD0001ULL + (uint64_t)i;
        }
        acc = glorp_fnv1a64_u64(acc, r.digest);
    }

    return acc;
}
