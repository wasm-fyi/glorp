module solver;

import grid;

fn float bilerp(float* f, float x, float y) @inline {
    // Periodic in X, clamped in Y
    while (x < 0.0f) x += (float)grid::NX;
    while (x >= (float)grid::NX) x -= (float)grid::NX;
    if (y < 0.0f) y = 0.0f;
    if (y > (float)(grid::NY - 1)) y = (float)(grid::NY - 1);

    int ix0 = (int)x;
    int iy0 = (int)y;
    float tx = x - (float)ix0;
    float ty = y - (float)iy0;

    uint x0 = grid::wrap_x(ix0);
    uint x1 = grid::wrap_x(ix0 + 1);
    uint y0 = grid::clamp_y(iy0);
    uint y1 = grid::clamp_y(iy0 + 1);

    float v00 = f[y0 * grid::NX + x0];
    float v10 = f[y0 * grid::NX + x1];
    float v01 = f[y1 * grid::NX + x0];
    float v11 = f[y1 * grid::NX + x1];

    float a = v00 + tx * (v10 - v00);
    float b = v01 + tx * (v11 - v01);
    return a + ty * (b - a);
}

// MacCormack (2nd-order predictor-corrector) semi-Lagrangian advection
fn void advect_maccormack(grid::RtGrid* g, float* src, float* dst, float* tmp, float dt, float clamp_min, float clamp_max) {
    float inv_dx = 1.0f / grid::DX;
    // Forward Euler backtrace -> tmp
    for (uint y = 0; y < grid::NY; y++) {
        for (uint x = 0; x < grid::NX; x++) {
            uint idx = y * grid::NX + x;
            float bx = (float)x - dt * inv_dx * g.u[idx];
            float by = (float)y - dt * inv_dx * g.v[idx];
            tmp[idx] = bilerp(src, bx, by);
        }
    }
    // Reverse trace + MacCormack error correction with monotonicity clamping
    for (uint y = 0; y < grid::NY; y++) {
        for (uint x = 0; x < grid::NX; x++) {
            uint idx = y * grid::NX + x;
            float fx = (float)x + dt * inv_dx * g.u[idx];
            float fy = (float)y + dt * inv_dx * g.v[idx];
            float rev = bilerp(tmp, fx, fy);
            float corr = tmp[idx] + 0.5f * (src[idx] - rev);
            if (corr < clamp_min) corr = clamp_min;
            if (corr > clamp_max) corr = clamp_max;
            dst[idx] = corr;
        }
    }
}

// Apply Boussinesq gravity buoyancy & viscous diffusion
fn void apply_buoyancy_and_viscosity(grid::RtGrid* g, float rho0, float nu, float dt) {
    float inv_dx2 = 1.0f / (grid::DX * grid::DX);
    float vis_c = nu * dt * inv_dx2;
    if (vis_c > 0.2f) vis_c = 0.2f;

    for (uint y = 1; y < grid::NY - 1; y++) {
        for (uint x = 0; x < grid::NX; x++) {
            uint idx = y * grid::NX + x;
            uint xl = y * grid::NX + grid::wrap_x((int)x - 1);
            uint xr = y * grid::NX + grid::wrap_x((int)x + 1);
            uint yb = (y - 1) * grid::NX + x;
            uint yt = (y + 1) * grid::NX + x;

            float lap_u = g.u[xl] + g.u[xr] + g.u[yb] + g.u[yt] - 4.0f * g.u[idx];
            float lap_v = g.v[xl] + g.v[xr] + g.v[yb] + g.v[yt] - 4.0f * g.v[idx];

            float buoy = -grid::GRAV * (g.rho[idx] - rho0) / g.rho[idx];
            g.u_tmp[idx] = g.u[idx] + vis_c * lap_u;
            g.v_tmp[idx] = g.v[idx] + vis_c * lap_v + dt * buoy;
        }
    }
    // No-slip horizontal walls at y=0 and y=NY-1
    for (uint x = 0; x < grid::NX; x++) {
        g.u_tmp[x] = 0.0f;
        g.v_tmp[x] = 0.0f;
        uint top = (grid::NY - 1) * grid::NX + x;
        g.u_tmp[top] = 0.0f;
        g.v_tmp[top] = 0.0f;
    }

    // Bulk array copy back
    g.u = g.u_tmp;
    g.v = g.v_tmp;
}

// Variable-density pressure Poisson solver: div((1/rho) grad p) = (1/dt) div(u*)
fn void project_variable_density(grid::RtGrid* g, float dt, uint iters) {
    float inv_2dx = 0.5f / grid::DX;
    float inv_dx2 = 1.0f / (grid::DX * grid::DX);
    float inv_dt = 1.0f / dt;

    for (uint y = 1; y < grid::NY - 1; y++) {
        for (uint x = 0; x < grid::NX; x++) {
            uint idx = y * grid::NX + x;
            uint xl = y * grid::NX + grid::wrap_x((int)x - 1);
            uint xr = y * grid::NX + grid::wrap_x((int)x + 1);
            uint yb = (y - 1) * grid::NX + x;
            uint yt = (y + 1) * grid::NX + x;

            g.div[idx] = ((g.u[xr] - g.u[xl]) + (g.v[yt] - g.v[yb])) * inv_2dx * inv_dt;
        }
    }

    // Red-Black SOR with variable 1/rho weights
    const float OMEGA = 1.55f;
    for (uint it = 0; it < iters; it++) {
        for (uint color = 0; color < 2; color++) {
            for (uint y = 1; y < grid::NY - 1; y++) {
                for (uint x = (y + color) & 1; x < grid::NX; x += 2) {
                    uint idx = y * grid::NX + x;
                    uint xl = y * grid::NX + grid::wrap_x((int)x - 1);
                    uint xr = y * grid::NX + grid::wrap_x((int)x + 1);
                    uint yb = (y - 1) * grid::NX + x;
                    uint yt = (y + 1) * grid::NX + x;

                    float ir_c = 1.0f / g.rho[idx];
                    float wl = 0.5f * (ir_c + 1.0f / g.rho[xl]);
                    float wr = 0.5f * (ir_c + 1.0f / g.rho[xr]);
                    float wb = 0.5f * (ir_c + 1.0f / g.rho[yb]);
                    float wt = 0.5f * (ir_c + 1.0f / g.rho[yt]);

                    float sum_w = wl + wr + wb + wt;
                    float rhs = wl * g.p[xl] + wr * g.p[xr] + wb * g.p[yb] + wt * g.p[yt]
                              - (g.div[idx] / inv_dx2);
                    float p_new = rhs / sum_w;
                    g.p[idx] = g.p[idx] + OMEGA * (p_new - g.p[idx]);
                }
            }
        }
        // Homogeneous Neumann pressure BC on top/bottom walls
        for (uint x = 0; x < grid::NX; x++) {
            g.p[x] = g.p[grid::NX + x];
            g.p[(grid::NY - 1) * grid::NX + x] = g.p[(grid::NY - 2) * grid::NX + x];
        }
    }

    // Subtract (dt / rho) * grad(p) and compute baroclinic torque diagnostic
    for (uint y = 1; y < grid::NY - 1; y++) {
        for (uint x = 0; x < grid::NX; x++) {
            uint idx = y * grid::NX + x;
            uint xl = y * grid::NX + grid::wrap_x((int)x - 1);
            uint xr = y * grid::NX + grid::wrap_x((int)x + 1);
            uint yb = (y - 1) * grid::NX + x;
            uint yt = (y + 1) * grid::NX + x;

            float dpdx = (g.p[xr] - g.p[xl]) * inv_2dx;
            float dpdy = (g.p[yt] - g.p[yb]) * inv_2dx;
            float drdx = (g.rho[xr] - g.rho[xl]) * inv_2dx;
            float drdy = (g.rho[yt] - g.rho[yb]) * inv_2dx;

            float inv_r = 1.0f / g.rho[idx];
            g.u[idx] -= dt * inv_r * dpdx;
            g.v[idx] -= dt * inv_r * dpdy;

            // Baroclinic vorticity generation: (grad(rho) x grad(p)) / rho^2
            g.vort[idx] = (drdx * dpdy - drdy * dpdx) * inv_r * inv_r;
        }
    }
}

fn grid::DiagStats step_and_measure(grid::RtGrid* g, float rho_light, float rho_heavy, float nu, float dt) {
    float rho0 = 0.5f * (rho_light + rho_heavy);

    advect_maccormack(g, &g.rho[0], &g.rho_tmp[0], &g.div[0], dt, rho_light, rho_heavy);
    g.rho = g.rho_tmp;

    advect_maccormack(g, &g.u[0], &g.u_tmp[0], &g.div[0], dt, -8.0f, 8.0f);
    advect_maccormack(g, &g.v[0], &g.v_tmp[0], &g.div[0], dt, -8.0f, 8.0f);
    g.u = g.u_tmp;
    g.v = g.v_tmp;

    apply_buoyancy_and_viscosity(g, rho0, nu, dt);
    project_variable_density(g, dt, 18);

    grid::DiagStats st = { 0.0f, 0.0f, 0.0f, 0.0f };
    float inv_drho = 1.0f / (rho_heavy - rho_light);
    for (uint y = 0; y < grid::NY; y++) {
        float row_f = 0.0f;
        for (uint x = 0; x < grid::NX; x++) {
            uint idx = y * grid::NX + x;
            float r = g.rho[idx];
            st.total_mass += r;
            st.kinetic_energy += 0.5f * r * (g.u[idx] * g.u[idx] + g.v[idx] * g.v[idx]);
            float av = g.vort[idx] < 0.0f ? -g.vort[idx] : g.vort[idx];
            if (av > st.max_baroclinic) st.max_baroclinic = av;
            float frac = (r - rho_light) * inv_drho;
            if (frac < 0.0f) frac = 0.0f;
            if (frac > 1.0f) frac = 1.0f;
            row_f += frac;
        }
        row_f /= (float)grid::NX;
        st.mixing_width += 4.0f * row_f * (1.0f - row_f) * grid::DX;
    }
    return st;
}
