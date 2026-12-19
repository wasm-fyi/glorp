#include "vdb_types.h"
#include <wasm_simd128.h>

/* Fast voxel lookup across brick boundaries using cached 6-neighbor pointers
 * with fallback to WasmGC 5-4-3 tree lookup for diagonal/multi-brick jumps. */
static inline int32_t resolve_brick_offset(
    const VdbPool* pool,
    const VdbBrick* b,
    int32_t gx, int32_t gy, int32_t gz,
    uint32_t* out_vi
) {
    int32_t dbx = (gx >> 3) - b->bx;
    int32_t dby = (gy >> 3) - b->by;
    int32_t dbz = (gz >> 3) - b->bz;
    uint32_t lx = (uint32_t)(gx & 7);
    uint32_t ly = (uint32_t)(gy & 7);
    uint32_t lz = (uint32_t)(gz & 7);
    *out_vi = voxel_idx(lx, ly, lz);

    if ((dbx | dby | dbz) == 0) {
        return (int32_t)(b - pool->bricks);
    }
    if (dby == 0 && dbz == 0) {
        if (dbx == -1) return b->nbr[0];
        if (dbx ==  1) return b->nbr[1];
    } else if (dbx == 0 && dbz == 0) {
        if (dby == -1) return b->nbr[2];
        if (dby ==  1) return b->nbr[3];
    } else if (dbx == 0 && dby == 0) {
        if (dbz == -1) return b->nbr[4];
        if (dbz ==  1) return b->nbr[5];
    }
    return gc_vdb_lookup_brick(gx >> 3, gy >> 3, gz >> 3);
}

typedef enum FieldKind {
    FIELD_DENSITY = 0,
    FIELD_TEMP = 1,
    FIELD_U = 2,
    FIELD_V = 3,
    FIELD_W = 4,
    FIELD_PHI_HAT = 5
} FieldKind;

static inline float read_brick_field(const VdbBrick* b, uint32_t vi, FieldKind fk) {
    switch (fk) {
        case FIELD_DENSITY: return b->density[vi];
        case FIELD_TEMP:    return b->temp[vi];
        case FIELD_U:       return b->u[vi];
        case FIELD_V:       return b->v[vi];
        case FIELD_W:       return b->w[vi];
        case FIELD_PHI_HAT: return b->phi_hat[vi];
    }
    return 0.0f;
}

/* Trilinear sample of a field at continuous global voxel coordinates (fx, fy, fz),
 * returning also the local 8-corner min & max for MacCormack monotonicity clamping. */
static float sample_sparse_trilinear(
    const VdbPool* pool,
    const VdbBrick* hint,
    float fx, float fy, float fz,
    FieldKind fk,
    float* out_min,
    float* out_max
) {
    int32_t ix0 = (int32_t)floorf(fx);
    int32_t iy0 = (int32_t)floorf(fy);
    int32_t iz0 = (int32_t)floorf(fz);
    float tx = fx - (float)ix0;
    float ty = fy - (float)iy0;
    float tz = fz - (float)iz0;

    float c[8];
    float vmin = 1e30f;
    float vmax = -1e30f;
    for (int k = 0; k < 2; k++) {
        for (int j = 0; j < 2; j++) {
            for (int i = 0; i < 2; i++) {
                uint32_t vi = 0;
                int32_t bid = resolve_brick_offset(pool, hint, ix0 + i, iy0 + j, iz0 + k, &vi);
                float val = (bid >= 0) ? read_brick_field(&pool->bricks[bid], vi, fk) : 0.0f;
                c[(k << 2) | (j << 1) | i] = val;
                if (val < vmin) vmin = val;
                if (val > vmax) vmax = val;
            }
        }
    }
    if (out_min) *out_min = vmin;
    if (out_max) *out_max = vmax;

    /* Relaxed-SIMD x-interpolation across all 4 (j,k) pairs */
    v128_t c0 = wasm_f32x4_make(c[0], c[2], c[4], c[6]);
    v128_t c1 = wasm_f32x4_make(c[1], c[3], c[5], c[7]);
    v128_t vtx = wasm_f32x4_splat(tx);
    v128_t cx = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(c1, c0), vtx, c0);

    float x00 = wasm_f32x4_extract_lane(cx, 0);
    float x10 = wasm_f32x4_extract_lane(cx, 1);
    float x01 = wasm_f32x4_extract_lane(cx, 2);
    float x11 = wasm_f32x4_extract_lane(cx, 3);

    float y0 = x00 + (x10 - x00) * ty;
    float y1 = x01 + (x11 - x01) * ty;
    return y0 + (y1 - y0) * tz;
}

/* 2nd-order MacCormack (Selle et al. 2008) advection for a scalar field across sparse 8x8x8 bricks:
 *   1. Forward semi-Lagrangian predictor: phi_hat = SL(phi, +dt)
 *   2. Reverse semi-Lagrangian corrector: phi_hat2 = SL(phi_hat, -dt)
 *   3. Error-corrected update clamped to local 8-corner [min, max] stencil! */
static void advect_scalar_maccormack(VdbPool* pool, FieldKind fk, float dt, float dissipation) {
    const uint32_t nb = pool->brick_count;

    /* Pass 1: Forward predictor -> phi_hat */
    for (uint32_t bi = 0; bi < nb; bi++) {
        VdbBrick* b = &pool->bricks[bi];
        int32_t ox = b->bx << 3;
        int32_t oy = b->by << 3;
        int32_t oz = b->bz << 3;
        for (uint32_t lz = 0; lz < 8u; lz++) {
            for (uint32_t ly = 0; ly < 8u; ly++) {
                for (uint32_t lx = 0; lx < 8u; lx++) {
                    uint32_t vi = voxel_idx(lx, ly, lz);
                    float px = (float)(ox + (int32_t)lx) - dt * b->u[vi];
                    float py = (float)(oy + (int32_t)ly) - dt * b->v[vi];
                    float pz = (float)(oz + (int32_t)lz) - dt * b->w[vi];
                    b->phi_hat[vi] = sample_sparse_trilinear(pool, b, px, py, pz, fk, NULL, NULL);
                }
            }
        }
    }

    /* Pass 2: Backward corrector & clamped MacCormack update -> phi_hat2 */
    for (uint32_t bi = 0; bi < nb; bi++) {
        VdbBrick* b = &pool->bricks[bi];
        int32_t ox = b->bx << 3;
        int32_t oy = b->by << 3;
        int32_t oz = b->bz << 3;
        for (uint32_t lz = 0; lz < 8u; lz++) {
            for (uint32_t ly = 0; ly < 8u; ly++) {
                for (uint32_t lx = 0; lx < 8u; lx++) {
                    uint32_t vi = voxel_idx(lx, ly, lz);
                    float fx_back = (float)(ox + (int32_t)lx) - dt * b->u[vi];
                    float fy_back = (float)(oy + (int32_t)ly) - dt * b->v[vi];
                    float fz_back = (float)(oz + (int32_t)lz) - dt * b->w[vi];

                    float fx_fwd = (float)(ox + (int32_t)lx) + dt * b->u[vi];
                    float fy_fwd = (float)(oy + (int32_t)ly) + dt * b->v[vi];
                    float fz_fwd = (float)(oz + (int32_t)lz) + dt * b->w[vi];

                    float rev = sample_sparse_trilinear(pool, b, fx_fwd, fy_fwd, fz_fwd, FIELD_PHI_HAT, NULL, NULL);
                    float smin = 0.0f, smax = 0.0f;
                    float orig_sl = sample_sparse_trilinear(pool, b, fx_back, fy_back, fz_back, fk, &smin, &smax);
                    (void)orig_sl;

                    float orig_val = read_brick_field(b, vi, fk);
                    float corr = b->phi_hat[vi] + 0.5f * (orig_val - rev);
                    b->phi_hat2[vi] = vdb_clampf(corr, smin, smax) * dissipation;
                }
            }
        }
    }

    /* Commit to target field */
    for (uint32_t bi = 0; bi < nb; bi++) {
        VdbBrick* b = &pool->bricks[bi];
        float* dst = (fk == FIELD_DENSITY) ? b->density
                   : (fk == FIELD_TEMP)    ? b->temp
                   : (fk == FIELD_U)       ? b->u_next
                   : (fk == FIELD_V)       ? b->v_next : b->w_next;
        for (uint32_t i = 0; i < VDB_LEAF_SIZE; i += 4) {
            wasm_v128_store(dst + i, wasm_v128_load(b->phi_hat2 + i));
        }
    }
}

void vdb_advect_maccormack(VdbPool* pool, float dt) {
    /* Advect velocity components first into u_next/v_next/w_next using current velocity */
    advect_scalar_maccormack(pool, FIELD_U, dt, 0.992f);
    advect_scalar_maccormack(pool, FIELD_V, dt, 0.992f);
    advect_scalar_maccormack(pool, FIELD_W, dt, 0.992f);

    /* Advect smoke density and temperature */
    advect_scalar_maccormack(pool, FIELD_DENSITY, dt, 0.985f);
    advect_scalar_maccormack(pool, FIELD_TEMP, dt, 0.970f);

    /* Swap new velocities in */
    for (uint32_t bi = 0; bi < pool->brick_count; bi++) {
        VdbBrick* b = &pool->bricks[bi];
        for (uint32_t i = 0; i < VDB_LEAF_SIZE; i += 4) {
            wasm_v128_store(b->u + i, wasm_v128_load(b->u_next + i));
            wasm_v128_store(b->v + i, wasm_v128_load(b->v_next + i));
            wasm_v128_store(b->w + i, wasm_v128_load(b->w_next + i));
        }
    }
}

static inline float fetch_nbr_vel(
    const VdbPool* pool,
    const VdbBrick* b,
    int32_t lx, int32_t ly, int32_t lz,
    int comp
) {
    int32_t bid = (int32_t)(b - pool->bricks);
    if (lx < 0) { bid = b->nbr[0]; lx = 7; }
    else if (lx > 7) { bid = b->nbr[1]; lx = 0; }
    else if (ly < 0) { bid = b->nbr[2]; ly = 7; }
    else if (ly > 7) { bid = b->nbr[3]; ly = 0; }
    else if (lz < 0) { bid = b->nbr[4]; lz = 7; }
    else if (lz > 7) { bid = b->nbr[5]; lz = 0; }
    if (bid < 0) return 0.0f;
    const VdbBrick* nb = &pool->bricks[bid];
    uint32_t vi = voxel_idx((uint32_t)lx, (uint32_t)ly, (uint32_t)lz);
    return (comp == 0) ? nb->u[vi] : ((comp == 1) ? nb->v[vi] : nb->w[vi]);
}

static inline float fetch_nbr_omag(
    const VdbPool* pool,
    const VdbBrick* b,
    int32_t lx, int32_t ly, int32_t lz
) {
    int32_t bid = (int32_t)(b - pool->bricks);
    if (lx < 0) { bid = b->nbr[0]; lx = 7; }
    else if (lx > 7) { bid = b->nbr[1]; lx = 0; }
    else if (ly < 0) { bid = b->nbr[2]; ly = 7; }
    else if (ly > 7) { bid = b->nbr[3]; ly = 0; }
    else if (lz < 0) { bid = b->nbr[4]; lz = 7; }
    else if (lz > 7) { bid = b->nbr[5]; lz = 0; }
    if (bid < 0) return 0.0f;
    return pool->bricks[bid].omega_mag[voxel_idx((uint32_t)lx, (uint32_t)ly, (uint32_t)lz)];
}

/* Thermal buoyancy + Fedkiw-Stam-Jensen vorticity confinement over active 8x8x8 bricks */
void vdb_apply_buoyancy_and_vorticity(VdbPool* pool, float dt) {
    const uint32_t nb = pool->brick_count;
    const float alpha_smoke = 0.25f;
    const float beta_heat   = 2.60f;
    const float eps_conf    = 0.85f;

    /* Pass 1: Thermal buoyancy (SIMD) + compute curl(u) = omega */
    v128_t va = wasm_f32x4_splat(-alpha_smoke * dt);
    v128_t vb = wasm_f32x4_splat(beta_heat * dt);
    for (uint32_t bi = 0; bi < nb; bi++) {
        VdbBrick* b = &pool->bricks[bi];
        for (uint32_t i = 0; i < VDB_LEAF_SIZE; i += 4) {
            v128_t vv = wasm_v128_load(b->v + i);
            v128_t vr = wasm_v128_load(b->density + i);
            v128_t vt = wasm_v128_load(b->temp + i);
            vv = wasm_f32x4_relaxed_madd(va, vr, vv);
            vv = wasm_f32x4_relaxed_madd(vb, vt, vv);
            wasm_v128_store(b->v + i, vv);
        }

        for (uint32_t lz = 0; lz < 8u; lz++) {
            for (uint32_t ly = 0; ly < 8u; ly++) {
                for (uint32_t lx = 0; lx < 8u; lx++) {
                    int32_t x = (int32_t)lx, y = (int32_t)ly, z = (int32_t)lz;
                    float dw_dy = 0.5f * (fetch_nbr_vel(pool, b, x, y + 1, z, 2) - fetch_nbr_vel(pool, b, x, y - 1, z, 2));
                    float dv_dz = 0.5f * (fetch_nbr_vel(pool, b, x, y, z + 1, 1) - fetch_nbr_vel(pool, b, x, y, z - 1, 1));
                    float du_dz = 0.5f * (fetch_nbr_vel(pool, b, x, y, z + 1, 0) - fetch_nbr_vel(pool, b, x, y, z - 1, 0));
                    float dw_dx = 0.5f * (fetch_nbr_vel(pool, b, x + 1, y, z, 2) - fetch_nbr_vel(pool, b, x - 1, y, z, 2));
                    float dv_dx = 0.5f * (fetch_nbr_vel(pool, b, x + 1, y, z, 1) - fetch_nbr_vel(pool, b, x - 1, y, z, 1));
                    float du_dy = 0.5f * (fetch_nbr_vel(pool, b, x, y + 1, z, 0) - fetch_nbr_vel(pool, b, x, y - 1, z, 0));

                    float ox = dw_dy - dv_dz;
                    float oy = du_dz - dw_dx;
                    float oz = dv_dx - du_dy;
                    uint32_t vi = voxel_idx(lx, ly, lz);
                    b->omega_x[vi] = ox;
                    b->omega_y[vi] = oy;
                    b->omega_z[vi] = oz;
                    b->omega_mag[vi] = sqrtf(ox * ox + oy * oy + oz * oz);
                }
            }
        }
    }

    /* Pass 2: Vorticity confinement force f = eps * dt * (N x omega) */
    const float scale = eps_conf * dt;
    for (uint32_t bi = 0; bi < nb; bi++) {
        VdbBrick* b = &pool->bricks[bi];
        for (uint32_t lz = 0; lz < 8u; lz++) {
            for (uint32_t ly = 0; ly < 8u; ly++) {
                for (uint32_t lx = 0; lx < 8u; lx++) {
                    int32_t x = (int32_t)lx, y = (int32_t)ly, z = (int32_t)lz;
                    float nx = 0.5f * (fetch_nbr_omag(pool, b, x + 1, y, z) - fetch_nbr_omag(pool, b, x - 1, y, z));
                    float ny = 0.5f * (fetch_nbr_omag(pool, b, x, y + 1, z) - fetch_nbr_omag(pool, b, x, y - 1, z));
                    float nz = 0.5f * (fetch_nbr_omag(pool, b, x, y, z + 1) - fetch_nbr_omag(pool, b, x, y, z - 1));
                    float inv_len = 1.0f / (sqrtf(nx * nx + ny * ny + nz * nz) + 1e-5f);
                    nx *= inv_len;
                    ny *= inv_len;
                    nz *= inv_len;

                    uint32_t vi = voxel_idx(lx, ly, lz);
                    float ox = b->omega_x[vi];
                    float oy = b->omega_y[vi];
                    float oz = b->omega_z[vi];

                    b->u[vi] += scale * (ny * oz - nz * oy);
                    b->v[vi] += scale * (nz * ox - nx * oz);
                    b->w[vi] += scale * (nx * oy - ny * ox);
                }
            }
        }
    }
}
