#include "vdb_types.h"
#include "xxhash.h"

static inline int32_t quantize_f32(float v, float scale) {
    float s = vdb_clampf(v * scale, -1e9f, 1e9f);
    return (int32_t)s;
}

static uint32_t run_sparse_vdb_plume(void) {
    VdbPool pool;
    vdb_pool_init(&pool);

    const uint32_t num_steps = 8;
    const float dt = 0.22f;
    uint64_t topo_hash = 0x5644425F35343300ULL;

    for (uint32_t step = 0; step < num_steps; step++) {
        /* 1. Inject buoyant turbulent smoke plume at open-world virtual coords */
        vdb_pool_emit_smoke_plume(&pool, step);

        /* 2. Dilate sparse 8x8x8 VDB topology into active plume front (zero air waste) */
        vdb_pool_dilate_topology(&pool);

        /* 3. Thermal buoyancy & Fedkiw-Stam-Jensen vorticity confinement (relaxed SIMD) */
        vdb_apply_buoyancy_and_vorticity(&pool, dt);

        /* 4. Sparse 8x8x8 brick Poisson pressure projection (tail-call CG + relaxed SIMD) */
        vdb_project_pressure_pcg(&pool, 28, 1e-4f);

        /* 5. 2nd-order MacCormack clamped advection across sparse VDB bricks */
        vdb_advect_maccormack(&pool, dt);

        /* 6. Update bitmasks, prune empty bricks periodically, & verify WasmGC 5-4-3 tree */
        if ((step & 1u) == 1u) {
            vdb_pool_prune_empty_bricks(&pool);
        } else {
            for (uint32_t bi = 0; bi < pool.brick_count; bi++) {
                VdbBrick* b = &pool.bricks[bi];
                vdb_brick_update_bitmask(b);
                gc_vdb_insert_leaf(b->bx, b->by, b->bz, (int32_t)bi, b->active_mask);
            }
        }
        topo_hash = (topo_hash * 1099511628211ULL) ^ gc_vdb_visit_and_hash(0x705u + step * 31u);
    }

    /* Final sparse brick diagnostics & XXH64 checksum over active bricks + GC VDB topology */
    uint32_t total_active_voxels = 0;
    float total_smoke_mass = 0.0f;
    float total_heat = 0.0f;

    int32_t* qbuf = (int32_t*)glorp_malloc(sizeof(int32_t) * (pool.brick_count * 12u + 10u));
    uint32_t qi = 0;

    for (uint32_t bi = 0; bi < pool.brick_count; bi++) {
        const VdbBrick* b = &pool.bricks[bi];
        total_active_voxels += b->active_count;

        float b_rho = 0.0f, b_temp = 0.0f, b_u = 0.0f, b_v = 0.0f, b_w = 0.0f, b_p = 0.0f;
        for (uint32_t i = 0; i < VDB_LEAF_SIZE; i++) {
            b_rho  += b->density[i];
            b_temp += b->temp[i];
            b_u    += b->u[i] * (float)((i & 7u) + 1u);
            b_v    += b->v[i] * (float)(((i >> 3) & 7u) + 1u);
            b_w    += b->w[i] * (float)(((i >> 6) & 7u) + 1u);
            b_p    += b->p[i];
        }
        total_smoke_mass += b_rho;
        total_heat += b_temp;

        qbuf[qi++] = b->bx;
        qbuf[qi++] = b->by;
        qbuf[qi++] = b->bz;
        qbuf[qi++] = (int32_t)b->active_count;
        qbuf[qi++] = quantize_f32(b_rho, 256.0f);
        qbuf[qi++] = quantize_f32(b_temp, 256.0f);
        qbuf[qi++] = quantize_f32(b_u, 128.0f);
        qbuf[qi++] = quantize_f32(b_v, 128.0f);
        qbuf[qi++] = quantize_f32(b_w, 128.0f);
        qbuf[qi++] = quantize_f32(b_p, 128.0f);
        qbuf[qi++] = (int32_t)(b->active_mask[0] ^ b->active_mask[4]);
        qbuf[qi++] = (int32_t)(b->active_mask[3] ^ b->active_mask[7]);
    }

    qbuf[qi++] = (int32_t)pool.brick_count;
    qbuf[qi++] = (int32_t)total_active_voxels;
    qbuf[qi++] = (int32_t)pool.total_dilations;
    qbuf[qi++] = (int32_t)pool.total_pruned;
    qbuf[qi++] = (int32_t)pool.total_pcg_iters;
    qbuf[qi++] = quantize_f32(total_smoke_mass, 256.0f);
    qbuf[qi++] = quantize_f32(total_heat, 256.0f);
    qbuf[qi++] = (int32_t)(topo_hash & 0xFFFFFFFFu);
    qbuf[qi++] = (int32_t)(topo_hash >> 32);

    uint64_t digest = XXH64(qbuf, qi * sizeof(int32_t), 0x564442504C554D45ULL);
    digest ^= topo_hash;
    return (uint32_t)(digest ^ (digest >> 32));
}

uint32_t benchmark(void) {
    glorp_heap_reset();
    return run_sparse_vdb_plume();
}
