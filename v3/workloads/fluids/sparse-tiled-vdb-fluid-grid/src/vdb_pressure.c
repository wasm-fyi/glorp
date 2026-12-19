#include "vdb_types.h"
#include <wasm_simd128.h>

static inline float hsum_f32x4(v128_t v) {
    float tmp[4];
    wasm_v128_store(tmp, v);
    return (tmp[0] + tmp[1]) + (tmp[2] + tmp[3]);
}

/* Fetch neighbor value of brick->d (or brick->p) across 8x8x8 brick boundaries.
 * Missing neighbor bricks represent open-world empty air with Dirichlet pressure = 0.0f. */
static inline float fetch_d(const VdbPool* pool, const VdbBrick* b, int32_t lx, int32_t ly, int32_t lz) {
    int32_t bid = (int32_t)(b - pool->bricks);
    if (lx < 0) { bid = b->nbr[0]; lx = 7; }
    else if (lx > 7) { bid = b->nbr[1]; lx = 0; }
    else if (ly < 0) { bid = b->nbr[2]; ly = 7; }
    else if (ly > 7) { bid = b->nbr[3]; ly = 0; }
    else if (lz < 0) { bid = b->nbr[4]; lz = 7; }
    else if (lz > 7) { bid = b->nbr[5]; lz = 0; }
    if (bid < 0) return 0.0f;
    return pool->bricks[bid].d[voxel_idx((uint32_t)lx, (uint32_t)ly, (uint32_t)lz)];
}

static inline float fetch_p(const VdbPool* pool, const VdbBrick* b, int32_t lx, int32_t ly, int32_t lz) {
    int32_t bid = (int32_t)(b - pool->bricks);
    if (lx < 0) { bid = b->nbr[0]; lx = 7; }
    else if (lx > 7) { bid = b->nbr[1]; lx = 0; }
    else if (ly < 0) { bid = b->nbr[2]; ly = 7; }
    else if (ly > 7) { bid = b->nbr[3]; ly = 0; }
    else if (lz < 0) { bid = b->nbr[4]; lz = 7; }
    else if (lz > 7) { bid = b->nbr[5]; lz = 0; }
    if (bid < 0) return 0.0f;
    return pool->bricks[bid].p[voxel_idx((uint32_t)lx, (uint32_t)ly, (uint32_t)lz)];
}

static inline float fetch_vel_comp(const VdbPool* pool, const VdbBrick* b, int32_t lx, int32_t ly, int32_t lz, int c) {
    int32_t bid = (int32_t)(b - pool->bricks);
    if (lx < 0) { bid = b->nbr[0]; lx = 7; }
    else if (lx > 7) { bid = b->nbr[1]; lx = 0; }
    else if (ly < 0) { bid = b->nbr[2]; ly = 7; }
    else if (ly > 7) { bid = b->nbr[3]; ly = 0; }
    else if (lz < 0) { bid = b->nbr[4]; lz = 7; }
    else if (lz > 7) { bid = b->nbr[5]; lz = 0; }
    if (bid < 0) return 0.0f;
    uint32_t vi = voxel_idx((uint32_t)lx, (uint32_t)ly, (uint32_t)lz);
    return (c == 0) ? pool->bricks[bid].u[vi] : ((c == 1) ? pool->bricks[bid].v[vi] : pool->bricks[bid].w[vi]);
}

/* Apply 7-point 3D sparse Laplacian A * d -> ad across ONLY active 8x8x8 VDB bricks,
 * returning dot(d, ad) computed via relaxed SIMD. */
static float sparse_laplacian_and_dot(VdbPool* pool) {
    const uint32_t nb = pool->brick_count;
    float dad = 0.0f;

    for (uint32_t bi = 0; bi < nb; bi++) {
        VdbBrick* b = &pool->bricks[bi];
        const float* d = b->d;
        float* ad = b->ad;

        /* Interior 6x6x6 voxels: zero branch / zero neighbor brick lookup */
        for (uint32_t lz = 1; lz < 7u; lz++) {
            for (uint32_t ly = 1; ly < 7u; ly++) {
                uint32_t row = (lz << 6) | (ly << 3);
                for (uint32_t lx = 1; lx < 7u; lx++) {
                    uint32_t vi = row | lx;
                    float sum_nbr = d[vi - 1] + d[vi + 1]
                                  + d[vi - 8] + d[vi + 8]
                                  + d[vi - 64] + d[vi + 64];
                    ad[vi] = 6.0f * d[vi] - sum_nbr;
                }
            }
        }

        /* Boundary shell of the 8x8x8 brick (uses cached 6-neighbor pointers) */
        for (uint32_t lz = 0; lz < 8u; lz++) {
            for (uint32_t ly = 0; ly < 8u; ly++) {
                for (uint32_t lx = 0; lx < 8u; lx++) {
                    if (lx > 0 && lx < 7 && ly > 0 && ly < 7 && lz > 0 && lz < 7) continue;
                    int32_t x = (int32_t)lx, y = (int32_t)ly, z = (int32_t)lz;
                    uint32_t vi = voxel_idx(lx, ly, lz);
                    float sum_nbr = fetch_d(pool, b, x - 1, y, z) + fetch_d(pool, b, x + 1, y, z)
                                  + fetch_d(pool, b, x, y - 1, z) + fetch_d(pool, b, x, y + 1, z)
                                  + fetch_d(pool, b, x, y, z - 1) + fetch_d(pool, b, x, y, z + 1);
                    ad[vi] = 6.0f * d[vi] - sum_nbr;
                }
            }
        }

        /* Relaxed-SIMD dot(d, ad) over the full 512-voxel brick */
        v128_t acc0 = wasm_f32x4_splat(0.0f);
        v128_t acc1 = wasm_f32x4_splat(0.0f);
        for (uint32_t i = 0; i < VDB_LEAF_SIZE; i += 8) {
            acc0 = wasm_f32x4_relaxed_madd(wasm_v128_load(d + i), wasm_v128_load(ad + i), acc0);
            acc1 = wasm_f32x4_relaxed_madd(wasm_v128_load(d + i + 4), wasm_v128_load(ad + i + 4), acc1);
        }
        dad += hsum_f32x4(wasm_f32x4_add(acc0, acc1));
    }
    return dad;
}

typedef struct SparseCgState {
    VdbPool* pool;
    float rr;
    float tol2;
    uint32_t max_iters;
} SparseCgState;

/* Tail-recursive Sparse Brick Conjugate Gradient step (`return_call`) */
static uint32_t sparse_cg_tail_step(SparseCgState* st, uint32_t iter) {
    if (iter >= st->max_iters || st->rr <= st->tol2) {
        return iter;
    }

    VdbPool* pool = st->pool;
    const uint32_t nb = pool->brick_count;

    float dad = sparse_laplacian_and_dot(pool);
    if (dad <= 1e-18f) {
        return iter;
    }

    float alpha = st->rr / dad;
    v128_t va = wasm_f32x4_splat(alpha);
    v128_t vna = wasm_f32x4_splat(-alpha);

    float rr_new = 0.0f;
    for (uint32_t bi = 0; bi < nb; bi++) {
        VdbBrick* b = &pool->bricks[bi];
        v128_t acc = wasm_f32x4_splat(0.0f);
        for (uint32_t i = 0; i < VDB_LEAF_SIZE; i += 4) {
            v128_t vp  = wasm_v128_load(b->p + i);
            v128_t vd  = wasm_v128_load(b->d + i);
            v128_t vr  = wasm_v128_load(b->r + i);
            v128_t vad = wasm_v128_load(b->ad + i);

            vp = wasm_f32x4_relaxed_madd(va, vd, vp);
            vr = wasm_f32x4_relaxed_madd(vna, vad, vr);
            wasm_v128_store(b->p + i, vp);
            wasm_v128_store(b->r + i, vr);
            acc = wasm_f32x4_relaxed_madd(vr, vr, acc);
        }
        rr_new += hsum_f32x4(acc);
    }

    if (rr_new <= st->tol2) {
        return iter + 1u;
    }

    float beta = rr_new / st->rr;
    v128_t vb = wasm_f32x4_splat(beta);
    for (uint32_t bi = 0; bi < nb; bi++) {
        VdbBrick* b = &pool->bricks[bi];
        for (uint32_t i = 0; i < VDB_LEAF_SIZE; i += 4) {
            v128_t vd = wasm_v128_load(b->d + i);
            v128_t vr = wasm_v128_load(b->r + i);
            wasm_v128_store(b->d + i, wasm_f32x4_relaxed_madd(vb, vd, vr));
        }
    }

    st->rr = rr_new;
    __attribute__((musttail)) return sparse_cg_tail_step(st, iter + 1u);
}

uint32_t vdb_project_pressure_pcg(VdbPool* pool, uint32_t max_iters, float tol) {
    const uint32_t nb = pool->brick_count;
    float rr0 = 0.0f;

    /* Compute velocity divergence rhs = -div(u) and initialize CG vectors p=0, r=d=rhs */
    for (uint32_t bi = 0; bi < nb; bi++) {
        VdbBrick* b = &pool->bricks[bi];
        for (uint32_t lz = 0; lz < 8u; lz++) {
            for (uint32_t ly = 0; ly < 8u; ly++) {
                for (uint32_t lx = 0; lx < 8u; lx++) {
                    int32_t x = (int32_t)lx, y = (int32_t)ly, z = (int32_t)lz;
                    float du = 0.5f * (fetch_vel_comp(pool, b, x + 1, y, z, 0) - fetch_vel_comp(pool, b, x - 1, y, z, 0));
                    float dv = 0.5f * (fetch_vel_comp(pool, b, x, y + 1, z, 1) - fetch_vel_comp(pool, b, x, y - 1, z, 1));
                    float dw = 0.5f * (fetch_vel_comp(pool, b, x, y, z + 1, 2) - fetch_vel_comp(pool, b, x, y, z - 1, 2));
                    float rhs = -(du + dv + dw);
                    uint32_t vi = voxel_idx(lx, ly, lz);
                    b->div[vi] = rhs;
                    b->p[vi] = 0.0f;
                    b->r[vi] = rhs;
                    b->d[vi] = rhs;
                    rr0 += rhs * rhs;
                }
            }
        }
    }

    SparseCgState st;
    st.pool = pool;
    st.rr = rr0;
    st.tol2 = tol * tol * vdb_maxf(1.0f, rr0);
    st.max_iters = max_iters;

    uint32_t iters = sparse_cg_tail_step(&st, 0);
    pool->total_pcg_iters += iters;

    /* Subtract pressure gradient from velocity across all active 8x8x8 bricks */
    for (uint32_t bi = 0; bi < nb; bi++) {
        VdbBrick* b = &pool->bricks[bi];
        for (uint32_t lz = 0; lz < 8u; lz++) {
            for (uint32_t ly = 0; ly < 8u; ly++) {
                for (uint32_t lx = 0; lx < 8u; lx++) {
                    int32_t x = (int32_t)lx, y = (int32_t)ly, z = (int32_t)lz;
                    float dpx = 0.5f * (fetch_p(pool, b, x + 1, y, z) - fetch_p(pool, b, x - 1, y, z));
                    float dpy = 0.5f * (fetch_p(pool, b, x, y + 1, z) - fetch_p(pool, b, x, y - 1, z));
                    float dpz = 0.5f * (fetch_p(pool, b, x, y, z + 1) - fetch_p(pool, b, x, y, z - 1));
                    uint32_t vi = voxel_idx(lx, ly, lz);
                    b->u[vi] -= dpx;
                    b->v[vi] -= dpy;
                    b->w[vi] -= dpz;
                }
            }
        }
    }
    return iters;
}
