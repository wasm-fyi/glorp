module mps_kernel;

import mps_types;

nothrow @nogc:

extern(C) {
    float simd_sqrtf(float x);
    float simd_fabsf(float x);
    int mps_bh_is_surface(float n_star, float threshold);
    int mps_bh_should_collide(float dist2, float coll2);
}

pragma(inline, true)
float mpsWeight(float r, float re) {
    if (r <= 1e-6f || r >= re) return 0.0f;
    return (re / r) - 1.0f;
}

void initSlammingDomain(MpsState* s) {
    s.count = 0;
    s.hull_y_offset = 0.0f;
    s.peak_hull_p = 0.0f;
    s.total_cg_iters = 0;
    s.total_collisions = 0;
    s.dt = 0.0022f;

    // 1. Water column (x: [0.04, 1.00], y: [0.04, 0.56])
    for (int iy = 1; iy <= 13; iy++) {
        for (int ix = 1; ix <= 24; ix++) {
            uint i = s.count++;
            s.ptype[i] = PT_FLUID;
            s.px[i] = ix * L0;
            s.py[i] = iy * L0;
            s.vx[i] = 0.0f;
            s.vy[i] = 0.0f;
            s.press[i] = 0.0f;
        }
    }
    s.fluid_end = s.count;

    // 2. Tank walls + dummy outer boundary (2 layers below floor and outside left/right)
    for (int iy = -1; iy <= 18; iy++) {
        for (int ix = -1; ix <= 26; ix++) {
            bool is_floor = (iy <= 0) && (ix >= -1 && ix <= 26);
            bool is_left  = (ix <= 0) && (iy >= 1 && iy <= 18);
            bool is_right = (ix >= 25) && (iy >= 1 && iy <= 18);
            if (!is_floor && !is_left && !is_right) continue;

            uint i = s.count++;
            bool inner_wall = (iy == 0 && ix >= 0 && ix <= 25) || (ix == 0 && iy >= 0) || (ix == 25 && iy >= 0);
            s.ptype[i] = inner_wall ? PT_WALL : PT_DUMMY;
            s.px[i] = ix * L0;
            s.py[i] = iy * L0;
            s.vx[i] = 0.0f;
            s.vy[i] = 0.0f;
            s.press[i] = 0.0f;
        }
    }

    // 3. Plunging ship-hull wedge centered at x = 0.52, tip initially at y = 0.60
    s.hull_start = s.count;
    for (int k = -7; k <= 7; k++) {
        int ak = k < 0 ? -k : k;
        float wx = 0.52f + k * (L0 * 0.92f);
        float wy = 0.60f + ak * (L0 * 0.42f);
        uint i = s.count++;
        s.ptype[i] = PT_HULL;
        s.px[i] = wx;
        s.py[i] = wy;
        s.vx[i] = 0.0f;
        s.vy[i] = -1.65f;
        s.press[i] = 0.0f;
        // Second backing layer for hull rigidity
        if (s.count < MAX_PARTICLES) {
            uint i2 = s.count++;
            s.ptype[i2] = PT_DUMMY;
            s.px[i2] = wx;
            s.py[i2] = wy + L0;
            s.vx[i2] = 0.0f;
            s.vy[i2] = -1.65f;
            s.press[i2] = 0.0f;
        }
    }
    s.hull_end = s.count;

    // 4. Compute theoretical n0 and lambda from regular stencil
    float n0_num = 0.0f;
    float n0_lap = 0.0f;
    float lam_num = 0.0f;
    for (int dy = -4; dy <= 4; dy++) {
        for (int dx = -4; dx <= 4; dx++) {
            if (dx == 0 && dy == 0) continue;
            float rx = dx * L0;
            float ry = dy * L0;
            float r2 = rx * rx + ry * ry;
            float r = simd_sqrtf(r2);
            if (r < RE_NUM) n0_num += mpsWeight(r, RE_NUM);
            if (r < RE_LAP) {
                float wl = mpsWeight(r, RE_LAP);
                n0_lap += wl;
                lam_num += r2 * wl;
            }
        }
    }
    s.n0 = n0_num;
    s.lambda_lap = lam_num / n0_lap;
}

void buildSpatialHashAndNeighbors(MpsState* s, bool use_star_pos) {
    for (uint c = 0; c < HASH_CELLS; c++) {
        s.cell_head[c] = -1;
    }

    float inv_cell = 1.0f / RE_LAP;
    for (uint i = 0; i < s.count; i++) {
        float x = use_star_pos ? s.px_star[i] : s.px[i];
        float y = use_star_pos ? s.py_star[i] : s.py[i];
        int cx = cast(int)((x + 0.20f) * inv_cell);
        int cy = cast(int)((y + 0.20f) * inv_cell);
        if (cx < 0) cx = 0;
        if (cx >= cast(int)HASH_NX) cx = cast(int)HASH_NX - 1;
        if (cy < 0) cy = 0;
        if (cy >= cast(int)HASH_NY) cy = cast(int)HASH_NY - 1;
        uint cell = cast(uint)(cy * cast(int)HASH_NX + cx);
        s.cell_next[i] = s.cell_head[cell];
        s.cell_head[cell] = cast(int)i;
    }

    float re_lap2 = RE_LAP * RE_LAP;
    for (uint i = 0; i < s.count; i++) {
        float xi = use_star_pos ? s.px_star[i] : s.px[i];
        float yi = use_star_pos ? s.py_star[i] : s.py[i];
        int cx = cast(int)((xi + 0.20f) * inv_cell);
        int cy = cast(int)((yi + 0.20f) * inv_cell);
        if (cx < 0) cx = 0;
        if (cx >= cast(int)HASH_NX) cx = cast(int)HASH_NX - 1;
        if (cy < 0) cy = 0;
        if (cy >= cast(int)HASH_NY) cy = cast(int)HASH_NY - 1;

        uint cnt = 0;
        uint base = i * MAX_NBRS_PER_P;
        float nsum = 0.0f;

        for (int oy = -1; oy <= 1; oy++) {
            int ny = cy + oy;
            if (ny < 0 || ny >= cast(int)HASH_NY) continue;
            for (int ox = -1; ox <= 1; ox++) {
                int nx = cx + ox;
                if (nx < 0 || nx >= cast(int)HASH_NX) continue;
                int j = s.cell_head[cast(uint)(ny * cast(int)HASH_NX + nx)];
                while (j >= 0) {
                    uint ju = cast(uint)j;
                    if (ju != i) {
                        float dx = (use_star_pos ? s.px_star[ju] : s.px[ju]) - xi;
                        float dy = (use_star_pos ? s.py_star[ju] : s.py[ju]) - yi;
                        float r2 = dx * dx + dy * dy;
                        if (r2 < re_lap2 && r2 > 1e-10f) {
                            float r = simd_sqrtf(r2);
                            float wl = mpsWeight(r, RE_LAP);
                            float wn = (r < RE_NUM) ? mpsWeight(r, RE_NUM) : 0.0f;
                            nsum += wn;
                            if (cnt < MAX_NBRS_PER_P) {
                                s.nbr_idx[base + cnt] = ju;
                                s.nbr_w_lap[base + cnt] = wl;
                                s.nbr_w_num[base + cnt] = wn;
                                s.nbr_r2[base + cnt] = r2;
                                cnt++;
                            }
                        }
                    }
                    j = s.cell_next[ju];
                }
            }
        }
        s.nbr_cnt[i] = cnt;
        s.n_star[i] = nsum;
        s.is_surface[i] = cast(ubyte)mps_bh_is_surface(nsum, BETA_SURF * s.n0);
    }
}

void explicitPredictorStep(MpsState* s) {
    float dt = s.dt;
    float visc_coef = (4.0f * NU_VISC) / (s.lambda_lap * s.n0);

    // Move ship hull downward at slamming speed
    for (uint i = s.hull_start; i < s.hull_end; i++) {
        s.px_star[i] = s.px[i] + dt * s.vx[i];
        s.py_star[i] = s.py[i] + dt * s.vy[i];
        s.vx_star[i] = s.vx[i];
        s.vy_star[i] = s.vy[i];
    }
    for (uint i = s.fluid_end; i < s.hull_start; i++) {
        s.px_star[i] = s.px[i];
        s.py_star[i] = s.py[i];
        s.vx_star[i] = 0.0f;
        s.vy_star[i] = 0.0f;
    }

    for (uint i = 0; i < s.fluid_end; i++) {
        float ax = 0.0f;
        float ay = GRAVITY;
        uint base = i * MAX_NBRS_PER_P;
        uint cnt = s.nbr_cnt[i];
        float vxi = s.vx[i];
        float vyi = s.vy[i];
        for (uint k = 0; k < cnt; k++) {
            uint j = s.nbr_idx[base + k];
            float wl = s.nbr_w_lap[base + k];
            ax += visc_coef * (s.vx[j] - vxi) * wl;
            ay += visc_coef * (s.vy[j] - vyi) * wl;
        }
        s.vx_star[i] = vxi + dt * ax;
        s.vy_star[i] = vyi + dt * ay;
        s.px_star[i] = s.px[i] + dt * s.vx_star[i];
        s.py_star[i] = s.py[i] + dt * s.vy_star[i];
    }

    // Particle collision stabilization for approaching particles
    float coll2 = R_COLL * R_COLL;
    for (uint i = 0; i < s.fluid_end; i++) {
        uint base = i * MAX_NBRS_PER_P;
        uint cnt = s.nbr_cnt[i];
        for (uint k = 0; k < cnt; k++) {
            uint j = s.nbr_idx[base + k];
            float dx = s.px_star[j] - s.px_star[i];
            float dy = s.py_star[j] - s.py_star[i];
            float r2 = dx * dx + dy * dy;
            if (mps_bh_should_collide(r2, coll2) != 0 && r2 > 1e-10f) {
                float r = simd_sqrtf(r2);
                float overlap = R_COLL - r;
                float nx = dx / r;
                float ny = dy / r;
                float dvx = s.vx_star[i] - s.vx_star[j];
                float dvy = s.vy_star[i] - s.vy_star[j];
                float vn = dvx * nx + dvy * ny;
                if (vn > 0.0f) {
                    float imp = 0.55f * vn;
                    s.vx_star[i] -= imp * nx;
                    s.vy_star[i] -= imp * ny;
                    s.px_star[i] -= 0.45f * overlap * nx;
                    s.py_star[i] -= 0.45f * overlap * ny;
                    s.total_collisions++;
                }
            }
        }
    }
}
