#include "vdb_types.h"
#include <string.h>

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

void vdb_pool_init(VdbPool* pool) {
    pool->bricks = (VdbBrick*)glorp_malloc(sizeof(VdbBrick) * VDB_MAX_BRICKS);
    pool->coord_buf = (int32_t*)glorp_malloc(sizeof(int32_t) * VDB_MAX_BRICKS * 3u);
    pool->nbr_buf = (int32_t*)glorp_malloc(sizeof(int32_t) * VDB_MAX_BRICKS * 6u);
    pool->brick_count = 0;
    pool->total_dilations = 0;
    pool->total_pruned = 0;
    pool->total_pcg_iters = 0;
    gc_vdb_reset();
}

static void vdb_brick_zero(VdbBrick* b, int32_t bx, int32_t by, int32_t bz) {
    memset(b, 0, sizeof(VdbBrick));
    b->bx = bx;
    b->by = by;
    b->bz = bz;
    for (int d = 0; d < 6; d++) b->nbr[d] = -1;
}

int32_t vdb_pool_get_or_alloc(VdbPool* pool, int32_t bx, int32_t by, int32_t bz) {
    if (bx < 0 || by < 0 || bz < 0 || bx >= 512 || by >= 512 || bz >= 512) {
        return -1;
    }
    int32_t existing = gc_vdb_lookup_brick(bx, by, bz);
    if (existing >= 0) return existing;
    if (pool->brick_count >= VDB_MAX_BRICKS) return -1;

    int32_t id = (int32_t)(pool->brick_count++);
    vdb_brick_zero(&pool->bricks[id], bx, by, bz);
    gc_vdb_insert_leaf(bx, by, bz, id, pool->bricks[id].active_mask);
    return id;
}

void vdb_brick_update_bitmask(VdbBrick* b) {
    uint32_t cnt = 0;
    for (uint32_t w = 0; w < 8u; w++) {
        uint64_t mask = 0;
        uint32_t base = w << 6;
        for (uint32_t bit = 0; bit < 64u; bit++) {
            uint32_t i = base + bit;
            float energy = fabsf(b->density[i]) + fabsf(b->temp[i])
                         + 0.25f * (fabsf(b->u[i]) + fabsf(b->v[i]) + fabsf(b->w[i]));
            if (energy > 1e-3f) {
                mask |= (1ULL << bit);
                cnt++;
            }
        }
        b->active_mask[w] = mask;
    }
    b->active_count = cnt;
}

void vdb_pool_sync_neighbors(VdbPool* pool) {
    const uint32_t n = pool->brick_count;
    for (uint32_t i = 0; i < n; i++) {
        pool->coord_buf[i * 3u + 0u] = pool->bricks[i].bx;
        pool->coord_buf[i * 3u + 1u] = pool->bricks[i].by;
        pool->coord_buf[i * 3u + 2u] = pool->bricks[i].bz;
    }
    gc_vdb_resolve_neighbors(pool->coord_buf, n, pool->nbr_buf);
    for (uint32_t i = 0; i < n; i++) {
        for (uint32_t d = 0; d < 6u; d++) {
            pool->bricks[i].nbr[d] = pool->nbr_buf[i * 6u + d];
        }
    }
}

/* Injects a hot turbulent buoyant smoke plume at virtual open-world coordinates
 * around (PLUME_ORIGIN_BX*8, PLUME_ORIGIN_BY*8, PLUME_ORIGIN_BZ*8) using stb_perlin_noise3. */
void vdb_pool_emit_smoke_plume(VdbPool* pool, uint32_t step) {
    const float phase = (float)step * 0.37f;
    const float cx = (float)(PLUME_ORIGIN_BX * 8 + 8);
    const float cy = (float)(PLUME_ORIGIN_BY * 8 + 5);
    const float cz = (float)(PLUME_ORIGIN_BZ * 8 + 8);

    /* Ensure the 2x2x2 brick cluster around the emitter nozzle is allocated */
    for (int32_t dbz = 0; dbz <= 1; dbz++) {
        for (int32_t dby = 0; dby <= 1; dby++) {
            for (int32_t dbx = 0; dbx <= 1; dbx++) {
                int32_t bid = vdb_pool_get_or_alloc(
                    pool,
                    PLUME_ORIGIN_BX + dbx,
                    PLUME_ORIGIN_BY + dby,
                    PLUME_ORIGIN_BZ + dbz
                );
                if (bid < 0) continue;
                VdbBrick* b = &pool->bricks[bid];
                for (uint32_t lz = 0; lz < 8u; lz++) {
                    float wz = (float)(b->bz * 8 + (int32_t)lz) + 0.5f;
                    for (uint32_t ly = 0; ly < 8u; ly++) {
                        float wy = (float)(b->by * 8 + (int32_t)ly) + 0.5f;
                        for (uint32_t lx = 0; lx < 8u; lx++) {
                            float wx = (float)(b->bx * 8 + (int32_t)lx) + 0.5f;
                            float dx = wx - cx;
                            float dy = wy - cy;
                            float dz = wz - cz;
                            float r2 = dx * dx + dy * dy * 1.4f + dz * dz;
                            if (r2 < 24.0f) {
                                float falloff = 1.0f - r2 / 24.0f;
                                float turb = stb_perlin_noise3(
                                    wx * 0.18f + phase,
                                    wy * 0.18f,
                                    wz * 0.18f - phase * 0.5f,
                                    0, 0, 0
                                );
                                uint32_t vi = voxel_idx(lx, ly, lz);
                                float add_rho = falloff * (0.95f + 0.35f * turb);
                                if (add_rho > 0.0f) {
                                    b->density[vi] = vdb_minf(2.0f, b->density[vi] + add_rho);
                                    b->temp[vi]    = vdb_minf(2.5f, b->temp[vi] + falloff * (1.25f + 0.25f * turb));
                                    /* Upward jet + swirling crosswind */
                                    b->v[vi] += falloff * (3.2f + 0.6f * turb);
                                    b->u[vi] += falloff * (-0.35f * dz + 0.55f * turb);
                                    b->w[vi] += falloff * ( 0.35f * dx - 0.45f * turb);
                                }
                            }
                        }
                    }
                }
                vdb_brick_update_bitmask(b);
                gc_vdb_insert_leaf(b->bx, b->by, b->bz, bid, b->active_mask);
            }
        }
    }
    vdb_pool_sync_neighbors(pool);
}

/* OpenVDB-style sparse topology dilation: inspects the 6 boundary faces of each active
 * 8x8x8 brick and allocates missing neighbor bricks only where smoke or outward velocity
 * is approaching empty air. */
void vdb_pool_dilate_topology(VdbPool* pool) {
    static const int32_t dir_off[6][3] = {
        {-1, 0, 0}, {1, 0, 0},
        {0, -1, 0}, {0, 1, 0},
        {0, 0, -1}, {0, 0, 1}
    };
    const uint32_t snapshot = pool->brick_count;
    for (uint32_t bi = 0; bi < snapshot; bi++) {
        VdbBrick* b = &pool->bricks[bi];
        if (b->active_count == 0) continue;

        /* Check each of the 6 brick faces */
        for (int d = 0; d < 6; d++) {
            if (b->nbr[d] >= 0) continue; /* Neighbor brick already exists */
            if (pool->brick_count >= VDB_MAX_BRICKS) return;

            float face_signal = 0.0f;
            if (d == 0 || d == 1) {
                uint32_t lx = (d == 0) ? 0u : 7u;
                for (uint32_t lz = 0; lz < 8u; lz++) {
                    for (uint32_t ly = 0; ly < 8u; ly++) {
                        uint32_t vi = voxel_idx(lx, ly, lz);
                        float outward = (d == 0) ? -b->u[vi] : b->u[vi];
                        float sig = b->density[vi] + 0.5f * b->temp[vi] + (outward > 0.0f ? outward * 0.2f : 0.0f);
                        if (sig > face_signal) face_signal = sig;
                    }
                }
            } else if (d == 2 || d == 3) {
                uint32_t ly = (d == 2) ? 0u : 7u;
                for (uint32_t lz = 0; lz < 8u; lz++) {
                    for (uint32_t lx = 0; lx < 8u; lx++) {
                        uint32_t vi = voxel_idx(lx, ly, lz);
                        float outward = (d == 2) ? -b->v[vi] : b->v[vi];
                        float sig = b->density[vi] + 0.5f * b->temp[vi] + (outward > 0.0f ? outward * 0.25f : 0.0f);
                        if (sig > face_signal) face_signal = sig;
                    }
                }
            } else {
                uint32_t lz = (d == 4) ? 0u : 7u;
                for (uint32_t ly = 0; ly < 8u; ly++) {
                    for (uint32_t lx = 0; lx < 8u; lx++) {
                        uint32_t vi = voxel_idx(lx, ly, lz);
                        float outward = (d == 4) ? -b->w[vi] : b->w[vi];
                        float sig = b->density[vi] + 0.5f * b->temp[vi] + (outward > 0.0f ? outward * 0.2f : 0.0f);
                        if (sig > face_signal) face_signal = sig;
                    }
                }
            }

            if (face_signal > 0.08f) {
                int32_t nbx = b->bx + dir_off[d][0];
                int32_t nby = b->by + dir_off[d][1];
                int32_t nbz = b->bz + dir_off[d][2];
                if (vdb_pool_get_or_alloc(pool, nbx, nby, nbz) >= 0) {
                    pool->total_dilations++;
                }
            }
        }
    }
    vdb_pool_sync_neighbors(pool);
}

/* Prunes empty bricks whose active voxel count dropped to 0, compacting the memory64
 * brick pool and rebuilding the WasmGC 5-4-3 VDB bitmask tree cleanly. */
void vdb_pool_prune_empty_bricks(VdbPool* pool) {
    uint32_t write_idx = 0;
    for (uint32_t i = 0; i < pool->brick_count; i++) {
        vdb_brick_update_bitmask(&pool->bricks[i]);
        if (pool->bricks[i].active_count > 0) {
            if (write_idx != i) {
                pool->bricks[write_idx] = pool->bricks[i];
            }
            write_idx++;
        } else {
            pool->total_pruned++;
        }
    }
    pool->brick_count = write_idx;

    /* Rebuild WasmGC 5-4-3 bitmask tree with compacted brick indices */
    gc_vdb_reset();
    for (uint32_t i = 0; i < pool->brick_count; i++) {
        VdbBrick* b = &pool->bricks[i];
        gc_vdb_insert_leaf(b->bx, b->by, b->bz, (int32_t)i, b->active_mask);
    }
    vdb_pool_sync_neighbors(pool);
}
