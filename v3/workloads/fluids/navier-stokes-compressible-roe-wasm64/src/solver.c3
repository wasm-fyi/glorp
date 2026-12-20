module solver;
import types;
import limiter;
import roe_flux;

fn bool is_step_cell(int ix, int iy) @inline
{
    // Forward-facing step obstacle: x >= 18, y < 10
    return (ix >= 18 && iy < 10);
}

fn StateVec reflect_x(StateVec u) @inline
{
    return { u[0], -u[1], u[2], u[3] };
}

fn StateVec reflect_y(StateVec u) @inline
{
    return { u[0], u[1], -u[2], u[3] };
}

fn void init_supersonic_step(EulerGrid* g)
{
    // Free-stream Mach 2.5 compressible air (rho=1.4, p=1.0 -> c=1.0, u=2.5, v=0)
    StateVec freestream = types::prim_to_cons({ 1.4f, 2.5f, 0.0f, 1.0f });

    for (int iy = -types::NG; iy < types::NY + types::NG; iy++)
    {
        for (int ix = -types::NG; ix < types::NX + types::NG; ix++)
        {
            int c = types::idx(ix, iy);
            g.solid[c] = is_step_cell(ix, iy) ? (char)1 : (char)0;
            g.u[c] = freestream;
            g.u_stage[c] = freestream;
            g.rhs[c] = { 0.0f, 0.0f, 0.0f, 0.0f };
            g.flux_x[c] = { 0.0f, 0.0f, 0.0f, 0.0f };
            g.flux_y[c] = { 0.0f, 0.0f, 0.0f, 0.0f };
        }
    }
}

fn void apply_boundary_conditions(EulerGrid* g)
{
    StateVec inflow = types::prim_to_cons({ 1.4f, 2.5f, 0.0f, 1.0f });

    // Left supersonic inflow (ghost x = -2, -1) and right supersonic outflow (x = NX, NX+1)
    for (int iy = 0; iy < types::NY; iy++)
    {
        g.u[types::idx(-1, iy)] = inflow;
        g.u[types::idx(-2, iy)] = inflow;
        g.u[types::idx(types::NX, iy)]     = g.u[types::idx(types::NX - 1, iy)];
        g.u[types::idx(types::NX + 1, iy)] = g.u[types::idx(types::NX - 2, iy)];
    }

    // Bottom wall (y = 0) & Top wall (y = NY-1): inviscid slip reflecting walls
    for (int ix = -types::NG; ix < types::NX + types::NG; ix++)
    {
        g.u[types::idx(ix, -1)] = reflect_y(g.u[types::idx(ix, 0)]);
        g.u[types::idx(ix, -2)] = reflect_y(g.u[types::idx(ix, 1)]);
        g.u[types::idx(ix, types::NY)]     = reflect_y(g.u[types::idx(ix, types::NY - 1)]);
        g.u[types::idx(ix, types::NY + 1)] = reflect_y(g.u[types::idx(ix, types::NY - 2)]);
    }

    // Step vertical front face at ix = 18 (iy < 10) and top horizontal face at iy = 10 (ix >= 18)
    for (int iy = 0; iy < 10; iy++)
    {
        g.u[types::idx(18, iy)] = reflect_x(g.u[types::idx(17, iy)]);
        g.u[types::idx(19, iy)] = reflect_x(g.u[types::idx(16, iy)]);
    }
    for (int ix = 18; ix < types::NX; ix++)
    {
        g.u[types::idx(ix, 9)] = reflect_y(g.u[types::idx(ix, 10)]);
        g.u[types::idx(ix, 8)] = reflect_y(g.u[types::idx(ix, 11)]);
    }
    // Step corner cell reflection for diagonal stencils
    g.u[types::idx(18, 9)] = 0.5f * (reflect_x(g.u[types::idx(17, 9)]) + reflect_y(g.u[types::idx(18, 10)]));
}

fn float compute_rhs_and_cfl(EulerGrid* g)
{
    apply_boundary_conditions(g);

    float max_ws = 1.0f;
    for (int iy = 0; iy < types::NY; iy++)
    {
        for (int ix = 0; ix < types::NX; ix++)
        {
            int c = types::idx(ix, iy);
            if (g.solid[c]) continue;
            float ws = roe_flux::max_wavespeed(g.u[c]);
            if (ws > max_ws) max_ws = ws;
        }
    }

    // X-direction Roe fluxes at interfaces ix + 0.5 for ix = -1 .. NX-1
    for (int iy = 0; iy < types::NY; iy++)
    {
        for (int ix = -1; ix < types::NX; ix++)
        {
            StateVec ul, ur;
            limiter::reconstruct_interface(
                g.u[types::idx(ix - 1, iy)],
                g.u[types::idx(ix, iy)],
                g.u[types::idx(ix + 1, iy)],
                g.u[types::idx(ix + 2, iy)],
                &ul, &ur
            );
            g.flux_x[types::idx(ix, iy)] = roe_flux::compute_roe_flux_dir(ul, ur, true);
        }
    }

    // Y-direction Roe fluxes at interfaces iy + 0.5 for iy = -1 .. NY-1
    for (int iy = -1; iy < types::NY; iy++)
    {
        for (int ix = 0; ix < types::NX; ix++)
        {
            StateVec ul, ur;
            limiter::reconstruct_interface(
                g.u[types::idx(ix, iy - 1)],
                g.u[types::idx(ix, iy)],
                g.u[types::idx(ix, iy + 1)],
                g.u[types::idx(ix, iy + 2)],
                &ul, &ur
            );
            g.flux_y[types::idx(ix, iy)] = roe_flux::compute_roe_flux_dir(ul, ur, false);
        }
    }

    // Finite-volume divergence RHS = -(Fx_{i+1/2} - Fx_{i-1/2})/dx - (Fy_{j+1/2} - Fy_{j-1/2})/dy
    float inv_dx = (float)types::NX / 3.0f; // domain length 3.0 x 1.5 -> dx = dy = 3/64
    StateVec scale = { inv_dx, inv_dx, inv_dx, inv_dx };
    for (int iy = 0; iy < types::NY; iy++)
    {
        for (int ix = 0; ix < types::NX; ix++)
        {
            int c = types::idx(ix, iy);
            if (g.solid[c])
            {
                g.rhs[c] = { 0.0f, 0.0f, 0.0f, 0.0f };
                continue;
            }
            StateVec dfx = g.flux_x[c] - g.flux_x[types::idx(ix - 1, iy)];
            StateVec dfy = g.flux_y[c] - g.flux_y[types::idx(ix, iy - 1)];
            g.rhs[c] = -scale * (dfx + dfy);
        }
    }

    float dx = 3.0f / (float)types::NX;
    return 0.36f * dx / max_ws;
}

fn StateVec clamp_conserved(StateVec u) @inline
{
    StateVec w = types::cons_to_prim(u);
    return types::prim_to_cons(w);
}

fn void step_tvd_rk2(EulerGrid* g, int steps)
{
    StateVec half_v = { 0.5f, 0.5f, 0.5f, 0.5f };

    for (int s = 0; s < steps; s++)
    {
        // Stage 1: U^(1) = U^n + dt * L(U^n)
        float dt = compute_rhs_and_cfl(g);
        StateVec dt_v = { dt, dt, dt, dt };

        for (int iy = 0; iy < types::NY; iy++)
        {
            for (int ix = 0; ix < types::NX; ix++)
            {
                int c = types::idx(ix, iy);
                if (g.solid[c]) continue;
                g.u_stage[c] = g.u[c];
                g.u[c] = clamp_conserved(g.u[c] + dt_v * g.rhs[c]);
            }
        }

        // Stage 2: U^(n+1) = 0.5 * U^n + 0.5 * (U^(1) + dt * L(U^(1)))
        compute_rhs_and_cfl(g);
        for (int iy = 0; iy < types::NY; iy++)
        {
            for (int ix = 0; ix < types::NX; ix++)
            {
                int c = types::idx(ix, iy);
                if (g.solid[c]) continue;
                StateVec u_star = g.u[c] + dt_v * g.rhs[c];
                g.u[c] = clamp_conserved(half_v * (g.u_stage[c] + u_star));
            }
        }
    }
    apply_boundary_conditions(g);
}
