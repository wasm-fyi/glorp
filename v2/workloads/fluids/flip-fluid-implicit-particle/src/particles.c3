module particles;

import types;
import math_simd;
import mac_grid;

// Grid-to-Particle (G2P): Zhu-Bridson 95% FLIP / 5% PIC velocity blender
fn void grid_to_particles_flip_pic(types::FlipGrid* g, types::ParticleSystem* ps) {
    float alpha = types::FLIP_RATIO;
    float beta = 1.0 - alpha;

    for (uint p = 0; p < ps.count; p++) {
        float x = ps.px[p];
        float y = ps.py[p];

        float u_pic = mac_grid::sample_u(&g.u[0], x, y);
        float v_pic = mac_grid::sample_v(&g.v[0], x, y);
        float du = mac_grid::sample_u(&g.u_delta[0], x, y);
        float dv = mac_grid::sample_v(&g.v_delta[0], x, y);

        float u_flip = ps.vx[p] + du;
        float v_flip = ps.vy[p] + dv;

        ps.vx[p] = alpha * u_flip + beta * u_pic;
        ps.vy[p] = alpha * v_flip + beta * v_pic;
    }
}

// Push particle cleanly out of tank walls and any solid submerged reef cells
fn void resolve_solid_collision(types::FlipGrid* g, float* px, float* py, float* vx, float* vy) {
    float h = types::CELL_SIZE;
    float min_x = h * 1.05f;
    float max_x = (float)(types::NX - 1) * h - h * 0.05f;
    float min_y = h * 1.05f;
    float max_y = (float)(types::NY - 1) * h - h * 0.05f;

    float x = *px;
    float y = *py;
    float ux = *vx;
    float uy = *vy;

    if (x < min_x) { x = min_x; if (ux < 0.0) ux = -0.15 * ux; }
    if (x > max_x) { x = max_x; if (ux > 0.0) ux = -0.15 * ux; }
    if (y < min_y) { y = min_y; if (uy < 0.0) uy = -0.10 * uy; }
    if (y > max_y) { y = max_y; if (uy > 0.0) uy = -0.10 * uy; }

    int ci = math_simd::floor_i32(x / h);
    int cj = math_simd::floor_i32(y / h);
    if (ci >= 1 && ci < (int)(types::NX - 1) && cj >= 1 && cj < (int)(types::NY - 1)) {
        if (g.solid_mask[types::idx_cell((uint)ci, (uint)cj)] == types::CELL_SOLID) {
            // Find nearest open neighbor cell (prefer upward ejection for seabed reefs)
            float cell_top = (float)(cj + 1) * h + h * 0.05f;
            float cell_left = (float)ci * h - h * 0.05f;
            if (cj + 1 < (int)(types::NY - 1) &&
                g.solid_mask[types::idx_cell((uint)ci, (uint)(cj + 1))] != types::CELL_SOLID) {
                y = cell_top;
                if (uy < 0.0) uy = -0.12 * uy;
                ux *= 0.96;
            } else if (ci > 1 &&
                       g.solid_mask[types::idx_cell((uint)(ci - 1), (uint)cj)] != types::CELL_SOLID) {
                x = cell_left;
                if (ux > 0.0) ux = -0.15 * ux;
            } else {
                y = cell_top;
                if (uy < 0.0) uy = 0.0;
            }
        }
    }

    *px = x;
    *py = y;
    *vx = ux;
    *vy = uy;
}

// 2nd-order Runge-Kutta (midpoint) particle advection with solid boundary collision
fn void advect_particles_rk2(types::FlipGrid* g, types::ParticleSystem* ps, float dt) {
    float half_dt = 0.5 * dt;

    for (uint p = 0; p < ps.count; p++) {
        float x0 = ps.px[p];
        float y0 = ps.py[p];

        // Midpoint estimate using grid velocity field
        float u0 = mac_grid::sample_u(&g.u[0], x0, y0);
        float v0 = mac_grid::sample_v(&g.v[0], x0, y0);
        float xm = x0 + half_dt * u0;
        float ym = y0 + half_dt * v0;

        // Full step using midpoint velocity blended slightly with particle ballistic velocity
        // so airborne splash droplets follow crisp parabolic trajectories
        float um = mac_grid::sample_u(&g.u[0], xm, ym);
        float vm = mac_grid::sample_v(&g.v[0], xm, ym);

        float x1 = x0 + dt * (0.85 * um + 0.15 * ps.vx[p]);
        float y1 = y0 + dt * (0.85 * vm + 0.15 * ps.vy[p]);

        float vx = ps.vx[p];
        float vy = ps.vy[p];
        resolve_solid_collision(g, &x1, &y1, &vx, &vy);

        ps.px[p] = x1;
        ps.py[p] = y1;
        ps.vx[p] = vx;
        ps.vy[p] = vy;
    }
}

// O(N) spatial-hash particle separation pass to maintain uniform liquid density in splashes
fn void separate_particles(types::FlipGrid* g, types::ParticleSystem* ps, uint iters) {
    float h = types::CELL_SIZE;
    float inv_h = 1.0 / h;
    float min_dist = h * 0.44;
    float min_dist_sq = min_dist * min_dist;

    for (uint iter = 0; iter < iters; iter++) {
        // 1. Rebuild spatial hash cell linked lists
        for (uint c = 0; c < types::CELLS; c++) {
            g.cell_head[c] = -1;
        }
        for (uint p = 0; p < ps.count; p++) {
            int ci = math_simd::floor_i32(ps.px[p] * inv_h);
            int cj = math_simd::floor_i32(ps.py[p] * inv_h);
            if (ci < 1) ci = 1;
            if (ci >= (int)(types::NX - 1)) ci = (int)(types::NX - 2);
            if (cj < 1) cj = 1;
            if (cj >= (int)(types::NY - 1)) cj = (int)(types::NY - 2);
            uint cidx = types::idx_cell((uint)ci, (uint)cj);
            g.next_p[p] = g.cell_head[cidx];
            g.cell_head[cidx] = (int)p;
        }

        // 2. Push overlapping pairs apart across 3x3 cell neighborhood
        for (uint p = 0; p < ps.count; p++) {
            float x = ps.px[p];
            float y = ps.py[p];
            int ci = math_simd::floor_i32(x * inv_h);
            int cj = math_simd::floor_i32(y * inv_h);
            if (ci < 1) ci = 1;
            if (ci >= (int)(types::NX - 1)) ci = (int)(types::NX - 2);
            if (cj < 1) cj = 1;
            if (cj >= (int)(types::NY - 1)) cj = (int)(types::NY - 2);

            for (int dj = -1; dj <= 1; dj++) {
                int nj = cj + dj;
                if (nj < 1 || nj >= (int)(types::NY - 1)) continue;
                for (int di = -1; di <= 1; di++) {
                    int ni = ci + di;
                    if (ni < 1 || ni >= (int)(types::NX - 1)) continue;

                    int q = g.cell_head[types::idx_cell((uint)ni, (uint)nj)];
                    while (q >= 0) {
                        uint qu = (uint)q;
                        if (qu > p) {
                            float dx = ps.px[qu] - x;
                            float dy = ps.py[qu] - y;
                            float d2 = dx * dx + dy * dy;
                            if (d2 < min_dist_sq && d2 > 1.0e-8) {
                                float d = math_simd::sqrt_f32(d2);
                                float push = 0.38f * (min_dist - d) / d;
                                float sx = dx * push;
                                float sy = dy * push;
                                x -= sx;
                                y -= sy;
                                ps.px[qu] += sx;
                                ps.py[qu] += sy;
                            }
                        }
                        q = g.next_p[qu];
                    }
                }
            }
            ps.px[p] = x;
            ps.py[p] = y;
        }

        // Keep separated particles strictly inside fluid domain
        for (uint p = 0; p < ps.count; p++) {
            float x = ps.px[p];
            float y = ps.py[p];
            float vx = ps.vx[p];
            float vy = ps.vy[p];
            resolve_solid_collision(g, &x, &y, &vx, &vy);
            ps.px[p] = x;
            ps.py[p] = y;
            ps.vx[p] = vx;
            ps.vy[p] = vy;
        }
    }
}
