module mac_grid;

import types;
import math_simd;

// Zero out per-step MAC accumulators and classify cells into SOLID / FLUID / AIR
fn void prepare_and_classify(types::FlipGrid* g, types::ParticleSystem* ps) {
    // Bulk-memory zero fills & solid mask copy
    g.u = {};
    g.u_weight = {};
    g.v = {};
    g.v_weight = {};
    g.u_valid = {};
    g.v_valid = {};
    g.density = {};
    g.cell = g.solid_mask;

    float inv_h = 1.0 / types::CELL_SIZE;
    for (uint p = 0; p < ps.count; p++) {
        int ci = math_simd::floor_i32(ps.px[p] * inv_h);
        int cj = math_simd::floor_i32(ps.py[p] * inv_h);
        if (ci < 1) ci = 1;
        if (ci >= (int)(types::NX - 1)) ci = (int)(types::NX - 2);
        if (cj < 1) cj = 1;
        if (cj >= (int)(types::NY - 1)) cj = (int)(types::NY - 2);

        uint idx = types::idx_cell((uint)ci, (uint)cj);
        if (g.cell[idx] != types::CELL_SOLID) {
            g.cell[idx] = types::CELL_FLUID;
            g.density[idx] += 1.0;
        }
    }
}

// Particle-to-Grid (P2G): bilinear staggered MAC transfer onto U and V faces
fn void particles_to_grid(types::FlipGrid* g, types::ParticleSystem* ps) {
    float inv_h = 1.0 / types::CELL_SIZE;

    for (uint p = 0; p < ps.count; p++) {
        float gx = ps.px[p] * inv_h;
        float gy = ps.py[p] * inv_h;
        float vx = ps.vx[p];
        float vy = ps.vy[p];

        // U faces live at (i, j + 0.5)
        float ux = math_simd::clamp_f32(gx, 0.0, (float)(types::NX - 1) - 0.001);
        float uy = math_simd::clamp_f32(gy - 0.5, 0.0, (float)(types::NY - 2) - 0.001);
        int ui = math_simd::floor_i32(ux);
        int uj = math_simd::floor_i32(uy);
        float fx = ux - (float)ui;
        float fy = uy - (float)uj;

        float w00 = (1.0 - fx) * (1.0 - fy);
        float w10 = fx * (1.0 - fy);
        float w01 = (1.0 - fx) * fy;
        float w11 = fx * fy;

        uint u00 = types::idx_u((uint)ui, (uint)uj);
        uint u10 = u00 + 1;
        uint u01 = u00 + types::U_NX;
        uint u11 = u01 + 1;

        g.u[u00] += vx * w00; g.u_weight[u00] += w00;
        g.u[u10] += vx * w10; g.u_weight[u10] += w10;
        g.u[u01] += vx * w01; g.u_weight[u01] += w01;
        g.u[u11] += vx * w11; g.u_weight[u11] += w11;

        // V faces live at (i + 0.5, j)
        float vx_c = math_simd::clamp_f32(gx - 0.5, 0.0, (float)(types::NX - 2) - 0.001);
        float vy_c = math_simd::clamp_f32(gy, 0.0, (float)(types::NY - 1) - 0.001);
        int vi = math_simd::floor_i32(vx_c);
        int vj = math_simd::floor_i32(vy_c);
        float vfx = vx_c - (float)vi;
        float vfy = vy_c - (float)vj;

        float vw00 = (1.0 - vfx) * (1.0 - vfy);
        float vw10 = vfx * (1.0 - vfy);
        float vw01 = (1.0 - vfx) * vfy;
        float vw11 = vfx * vfy;

        uint v00 = types::idx_v((uint)vi, (uint)vj);
        uint v10 = v00 + 1;
        uint v01 = v00 + types::NX;
        uint v11 = v01 + 1;

        g.v[v00] += vy * vw00; g.v_weight[v00] += vw00;
        g.v[v10] += vy * vw10; g.v_weight[v10] += vw10;
        g.v[v01] += vy * vw01; g.v_weight[v01] += vw01;
        g.v[v11] += vy * vw11; g.v_weight[v11] += vw11;
    }

    // Normalize U and V faces by accumulated spline weights
    for (uint i = 0; i < types::U_COUNT; i++) {
        float w = g.u_weight[i];
        if (w > 1.0e-6) {
            g.u[i] /= w;
            g.u_valid[i] = 1;
        } else {
            g.u[i] = 0.0;
            g.u_valid[i] = 0;
        }
    }
    for (uint i = 0; i < types::V_COUNT; i++) {
        float w = g.v_weight[i];
        if (w > 1.0e-6) {
            g.v[i] /= w;
            g.v_valid[i] = 1;
        } else {
            g.v[i] = 0.0;
            g.v_valid[i] = 0;
        }
    }
}

// Save pre-force / pre-projection velocities via bulk-memory copy for FLIP velocity deltas
fn void save_prev_velocities(types::FlipGrid* g) {
    g.u_prev = g.u;
    g.v_prev = g.v;
}

// Apply gravity via SIMD128 and optional wave-maker forcing on the left ocean boundary
fn void apply_forces(types::FlipGrid* g, float dt, float wave_force) {
    // Gravity across entire V grid via SIMD128 (unoccupied faces will be overwritten/extrapolated)
    math_simd::simd_add_scalar(&g.v[0], types::GRAVITY * dt, types::V_COUNT);

    // Zero non-valid V faces so air faces don't accumulate spurious gravity
    for (uint i = 0; i < types::V_COUNT; i++) {
        if (g.v_valid[i] == 0) {
            g.v[i] = 0.0;
        }
    }

    // Wave-maker paddle impulse along left submerged water column
    if (wave_force != 0.0) {
        for (uint j = 2; j < 18; j++) {
            uint u_idx = types::idx_u(2, j);
            if (g.u_valid[u_idx] != 0) {
                g.u[u_idx] += wave_force * dt;
            }
            uint u_idx2 = types::idx_u(3, j);
            if (g.u_valid[u_idx2] != 0) {
                g.u[u_idx2] += 0.6 * wave_force * dt;
            }
        }
    }
}

// Enforce zero normal velocity on all solid tank walls and submerged reef obstacles
fn void enforce_solid_boundaries(types::FlipGrid* g) {
    for (uint j = 0; j < types::NY; j++) {
        for (uint i = 0; i < types::U_NX; i++) {
            bool left_solid = (i == 0) || (g.cell[types::idx_cell(i - 1, j)] == types::CELL_SOLID);
            bool right_solid = (i == types::NX) || (g.cell[types::idx_cell(i, j)] == types::CELL_SOLID);
            if (left_solid || right_solid) {
                g.u[types::idx_u(i, j)] = 0.0;
            }
        }
    }

    for (uint j = 0; j < types::V_NY; j++) {
        for (uint i = 0; i < types::NX; i++) {
            bool bot_solid = (j == 0) || (g.cell[types::idx_cell(i, j - 1)] == types::CELL_SOLID);
            bool top_solid = (j == types::NY) || (g.cell[types::idx_cell(i, j)] == types::CELL_SOLID);
            if (bot_solid || top_solid) {
                g.v[types::idx_v(i, j)] = 0.0;
            }
        }
    }
}

// 3-layer wavefront velocity extrapolation from valid fluid faces into adjacent air faces
fn void extrapolate_velocities(types::FlipGrid* g, uint passes) {
    for (uint pass = 0; pass < passes; pass++) {
        g.u_valid_tmp = g.u_valid;
        for (uint j = 1; j < types::NY - 1; j++) {
            for (uint i = 1; i < types::U_NX - 1; i++) {
                uint idx = types::idx_u(i, j);
                if (g.u_valid[idx] != 0) continue;

                float sum = 0.0;
                uint cnt = 0;
                if (g.u_valid[idx - 1] != 0) { sum += g.u[idx - 1]; cnt++; }
                if (g.u_valid[idx + 1] != 0) { sum += g.u[idx + 1]; cnt++; }
                if (g.u_valid[idx - types::U_NX] != 0) { sum += g.u[idx - types::U_NX]; cnt++; }
                if (g.u_valid[idx + types::U_NX] != 0) { sum += g.u[idx + types::U_NX]; cnt++; }
                if (cnt > 0) {
                    g.u[idx] = sum / (float)cnt;
                    g.u_valid_tmp[idx] = 1;
                }
            }
        }
        g.u_valid = g.u_valid_tmp;

        g.v_valid_tmp = g.v_valid;
        for (uint j = 1; j < types::V_NY - 1; j++) {
            for (uint i = 1; i < types::NX - 1; i++) {
                uint idx = types::idx_v(i, j);
                if (g.v_valid[idx] != 0) continue;

                float sum = 0.0;
                uint cnt = 0;
                if (g.v_valid[idx - 1] != 0) { sum += g.v[idx - 1]; cnt++; }
                if (g.v_valid[idx + 1] != 0) { sum += g.v[idx + 1]; cnt++; }
                if (g.v_valid[idx - types::NX] != 0) { sum += g.v[idx - types::NX]; cnt++; }
                if (g.v_valid[idx + types::NX] != 0) { sum += g.v[idx + types::NX]; cnt++; }
                if (cnt > 0) {
                    g.v[idx] = sum / (float)cnt;
                    g.v_valid_tmp[idx] = 1;
                }
            }
        }
        g.v_valid = g.v_valid_tmp;
    }
}

// Compute Zhu-Bridson FLIP velocity deltas (u_delta = u - u_prev, v_delta = v - v_prev) in SIMD128
fn void compute_velocity_deltas(types::FlipGrid* g) {
    math_simd::simd_sub(&g.u_delta[0], &g.u[0], &g.u_prev[0], types::U_COUNT);
    math_simd::simd_sub(&g.v_delta[0], &g.v[0], &g.v_prev[0], types::V_COUNT);
}

// Bilinear interpolation of staggered MAC U velocity field at physical position (x, y)
fn float sample_u(float* u_field, float x, float y) @inline {
    float inv_h = 1.0f / types::CELL_SIZE;
    float ux = math_simd::clamp_f32(x * inv_h, 0.0f, (float)(types::NX - 1) - 0.001f);
    float uy = math_simd::clamp_f32(y * inv_h - 0.5f, 0.0f, (float)(types::NY - 2) - 0.001f);
    int i = math_simd::floor_i32(ux);
    int j = math_simd::floor_i32(uy);
    float fx = ux - (float)i;
    float fy = uy - (float)j;

    uint base = types::idx_u((uint)i, (uint)j);
    float u0 = u_field[base] * (1.0f - fx) + u_field[base + 1] * fx;
    float u1 = u_field[base + types::U_NX] * (1.0f - fx) + u_field[base + types::U_NX + 1] * fx;
    return u0 * (1.0f - fy) + u1 * fy;
}

// Bilinear interpolation of staggered MAC V velocity field at physical position (x, y)
fn float sample_v(float* v_field, float x, float y) @inline {
    float inv_h = 1.0f / types::CELL_SIZE;
    float vx = math_simd::clamp_f32(x * inv_h - 0.5f, 0.0f, (float)(types::NX - 2) - 0.001f);
    float vy = math_simd::clamp_f32(y * inv_h, 0.0f, (float)(types::NY - 1) - 0.001f);
    int i = math_simd::floor_i32(vx);
    int j = math_simd::floor_i32(vy);
    float fx = vx - (float)i;
    float fy = vy - (float)j;

    uint base = types::idx_v((uint)i, (uint)j);
    float v0 = v_field[base] * (1.0f - fx) + v_field[base + 1] * fx;
    float v1 = v_field[base + types::NX] * (1.0f - fx) + v_field[base + types::NX + 1] * fx;
    return v0 * (1.0f - fy) + v1 * fy;
}
