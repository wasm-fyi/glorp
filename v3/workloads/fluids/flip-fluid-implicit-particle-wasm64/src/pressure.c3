module pressure;

import types;
import math_simd;
import mac_grid;

// Sparse 5-point symmetric positive-definite Laplacian operator A * x -> out
// Free-surface Dirichlet condition (p = 0 in AIR), Neumann condition (dp/dn = 0 on SOLID)
fn void apply_laplacian(types::FlipGrid* g, float* x, float* out) {
    for (uint i = 0; i < types::CELLS; i++) {
        out[i] = 0.0;
    }

    for (uint j = 1; j < types::NY - 1; j++) {
        uint row = j * types::NX;
        for (uint i = 1; i < types::NX - 1; i++) {
            uint idx = row + i;
            if (g.cell[idx] != types::CELL_FLUID) continue;

            float diag = 0.0;
            float sum_nb = 0.0;

            char c_l = g.cell[idx - 1];
            if (c_l != types::CELL_SOLID) {
                diag += 1.0;
                if (c_l == types::CELL_FLUID) sum_nb += x[idx - 1];
            }

            char c_r = g.cell[idx + 1];
            if (c_r != types::CELL_SOLID) {
                diag += 1.0;
                if (c_r == types::CELL_FLUID) sum_nb += x[idx + 1];
            }

            char c_b = g.cell[idx - types::NX];
            if (c_b != types::CELL_SOLID) {
                diag += 1.0;
                if (c_b == types::CELL_FLUID) sum_nb += x[idx - types::NX];
            }

            char c_t = g.cell[idx + types::NX];
            if (c_t != types::CELL_SOLID) {
                diag += 1.0;
                if (c_t == types::CELL_FLUID) sum_nb += x[idx + types::NX];
            }

            out[idx] = diag * x[idx] - sum_nb;
        }
    }
}

// Compute RMS divergence across all active fluid cells for physical verification
fn float measure_rms_divergence(types::FlipGrid* g) {
    float sum_sq = 0.0;
    uint count = 0;
    float inv_h = 1.0 / types::CELL_SIZE;

    for (uint j = 1; j < types::NY - 1; j++) {
        for (uint i = 1; i < types::NX - 1; i++) {
            if (g.cell[types::idx_cell(i, j)] != types::CELL_FLUID) continue;
            float d = ((g.u[types::idx_u(i + 1, j)] - g.u[types::idx_u(i, j)]) +
                       (g.v[types::idx_v(i, j + 1)] - g.v[types::idx_v(i, j)])) * inv_h;
            sum_sq += d * d;
            count++;
        }
    }
    if (count == 0) return 0.0;
    return math_simd::sqrt_f32(sum_sq / (float)count);
}

// Jacobi-Preconditioned Conjugate Gradient (PCG) incompressible pressure projection.
// Returns number of PCG iterations executed.
fn uint solve_pressure_pcg(types::FlipGrid* g, float dt, uint max_iters,
                           float* out_div_before, float* out_div_after) {
    *out_div_before = measure_rms_divergence(g);

    g.p = {};
    g.div = {};
    g.inv_diag = {};

    float scale_rhs = types::CELL_SIZE / dt;
    float drift_stiffness = 0.35;

    // 1. Assemble RHS (-div + density-drift compensation) and Jacobi diagonal preconditioner
    for (uint j = 1; j < types::NY - 1; j++) {
        uint row = j * types::NX;
        for (uint i = 1; i < types::NX - 1; i++) {
            uint idx = row + i;
            if (g.cell[idx] != types::CELL_FLUID) continue;

            float div_val = (g.u[types::idx_u(i + 1, j)] - g.u[types::idx_u(i, j)]) +
                            (g.v[types::idx_v(i, j + 1)] - g.v[types::idx_v(i, j)]);

            // Density drift correction pushes over-compressed liquid cells gently apart
            float excess = g.density[idx] - types::REST_DENSITY;
            float drift = excess > 0.0 ? (drift_stiffness * excess) : 0.0;
            g.div[idx] = -(div_val - drift) * scale_rhs;

            float diag = 0.0;
            if (g.cell[idx - 1] != types::CELL_SOLID) diag += 1.0;
            if (g.cell[idx + 1] != types::CELL_SOLID) diag += 1.0;
            if (g.cell[idx - types::NX] != types::CELL_SOLID) diag += 1.0;
            if (g.cell[idx + types::NX] != types::CELL_SOLID) diag += 1.0;

            g.inv_diag[idx] = diag > 0.0 ? (1.0 / diag) : 0.0;
        }
    }

    // 2. Initialize PCG: r = b (since p = 0), z = M^{-1} r, d = z
    g.r = g.div;
    math_simd::simd_mul(&g.z[0], &g.inv_diag[0], &g.r[0], types::CELLS);
    g.d = g.z;

    float rz_old = math_simd::simd_dot(&g.r[0], &g.z[0], types::CELLS);
    uint iters = 0;

    if (rz_old > 1.0e-10) {
        for (uint k = 0; k < max_iters; k++) {
            iters++;
            apply_laplacian(g, &g.d[0], &g.ap[0]);
            float d_ap = math_simd::simd_dot(&g.d[0], &g.ap[0], types::CELLS);
            if (d_ap <= 1.0e-12) break;

            float alpha = rz_old / d_ap;
            math_simd::simd_axpy(&g.p[0], &g.d[0], alpha, types::CELLS);
            math_simd::simd_axpy(&g.r[0], &g.ap[0], -alpha, types::CELLS);

            float r_norm_sq = math_simd::simd_dot(&g.r[0], &g.r[0], types::CELLS);
            if (r_norm_sq < 1.0e-6) break;

            math_simd::simd_mul(&g.z[0], &g.inv_diag[0], &g.r[0], types::CELLS);
            float rz_new = math_simd::simd_dot(&g.r[0], &g.z[0], types::CELLS);
            if (rz_new <= 1.0e-12) break;

            float beta = rz_new / rz_old;
            math_simd::simd_xpby(&g.d[0], &g.z[0], beta, types::CELLS);
            rz_old = rz_new;
        }
    }

    // 3. Subtract pressure gradient from staggered MAC U and V faces
    float grad_scale = dt / types::CELL_SIZE;

    for (uint j = 1; j < types::NY - 1; j++) {
        for (uint i = 1; i < types::NX; i++) {
            char c_l = g.cell[types::idx_cell(i - 1, j)];
            char c_r = g.cell[types::idx_cell(i, j)];
            if (c_l == types::CELL_SOLID || c_r == types::CELL_SOLID) {
                g.u[types::idx_u(i, j)] = 0.0;
                continue;
            }
            if (c_l == types::CELL_FLUID || c_r == types::CELL_FLUID) {
                float p_l = c_l == types::CELL_FLUID ? g.p[types::idx_cell(i - 1, j)] : 0.0;
                float p_r = c_r == types::CELL_FLUID ? g.p[types::idx_cell(i, j)] : 0.0;
                g.u[types::idx_u(i, j)] -= grad_scale * (p_r - p_l);
                g.u_valid[types::idx_u(i, j)] = 1;
            }
        }
    }

    for (uint j = 1; j < types::NY; j++) {
        for (uint i = 1; i < types::NX - 1; i++) {
            char c_b = g.cell[types::idx_cell(i, j - 1)];
            char c_t = g.cell[types::idx_cell(i, j)];
            if (c_b == types::CELL_SOLID || c_t == types::CELL_SOLID) {
                g.v[types::idx_v(i, j)] = 0.0;
                continue;
            }
            if (c_b == types::CELL_FLUID || c_t == types::CELL_FLUID) {
                float p_b = c_b == types::CELL_FLUID ? g.p[types::idx_cell(i, j - 1)] : 0.0;
                float p_t = c_t == types::CELL_FLUID ? g.p[types::idx_cell(i, j)] : 0.0;
                g.v[types::idx_v(i, j)] -= grad_scale * (p_t - p_b);
                g.v_valid[types::idx_v(i, j)] = 1;
            }
        }
    }

    mac_grid::enforce_solid_boundaries(g);
    *out_div_after = measure_rms_divergence(g);
    return iters;
}
