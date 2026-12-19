const std = @import("std");
const g = @import("grid.zig");

const NX = g.NX;
const NY = g.NY;
const DX = g.DX;
const INV_DX = g.INV_DX;
const T_AMB = g.T_AMB;
const T_IGN = g.T_IGN;
const T_MAX = g.T_MAX;
const FireGrid = g.FireGrid;
const SimParams = g.SimParams;

/// Apply thermal buoyancy, soot gravity weight, Fedkiw-Stam-Jensen vorticity
/// confinement, thin-flame heat release, T^4 radiative cooling, and soot kinetics.
pub fn applyCombustionAndForces(grid: *FireGrid, params: SimParams, step: usize) void {
    const dt = params.dt;

    // 1. Thermal buoyancy & soot settling on vertical velocity faces
    for (1..NY) |j| {
        for (0..NX) |i| {
            const k0 = FireGrid.cIdx(i, j - 1);
            const k1 = FireGrid.cIdx(i, j);
            const t_face = 0.5 * (grid.temp[k0] + grid.temp[k1]);
            const s_face = 0.5 * (grid.soot[k0] + grid.soot[k1]);
            const buoy = params.buoy_temp * ((t_face - T_AMB) / (T_MAX - T_AMB)) - params.buoy_soot * s_face;
            grid.v[FireGrid.vIdx(i, j)] += dt * buoy;
        }
    }

    // 2. Vorticity confinement: restore sub-grid turbulent rolling eddies
    for (0..NY) |j| {
        const jm = if (j > 0) j - 1 else 0;
        const jp = if (j + 1 < NY) j + 1 else NY - 1;
        for (0..NX) |i| {
            const im = if (i > 0) i - 1 else 0;
            const ip = if (i + 1 < NX) i + 1 else NX - 1;

            const dvdx = (0.5 * (grid.v[FireGrid.vIdx(ip, j)] + grid.v[FireGrid.vIdx(ip, j + 1)]) -
                0.5 * (grid.v[FireGrid.vIdx(im, j)] + grid.v[FireGrid.vIdx(im, j + 1)])) * (0.5 * INV_DX);
            const dudy = (0.5 * (grid.u[FireGrid.uIdx(i, jp)] + grid.u[FireGrid.uIdx(i + 1, jp)]) -
                0.5 * (grid.u[FireGrid.uIdx(i, jm)] + grid.u[FireGrid.uIdx(i + 1, jm)])) * (0.5 * INV_DX);
            grid.vort[FireGrid.cIdx(i, j)] = dvdx - dudy;
        }
    }

    for (1..NY - 1) |j| {
        for (1..NX - 1) |i| {
            const k = FireGrid.cIdx(i, j);
            const w = grid.vort[k];
            const gx = (@abs(grid.vort[FireGrid.cIdx(i + 1, j)]) - @abs(grid.vort[FireGrid.cIdx(i - 1, j)])) * (0.5 * INV_DX);
            const gy = (@abs(grid.vort[FireGrid.cIdx(i, j + 1)]) - @abs(grid.vort[FireGrid.cIdx(i, j - 1)])) * (0.5 * INV_DX);
            const mag = @sqrt(gx * gx + gy * gy + 1.0e-10);
            const nx = gx / mag;
            const ny = gy / mag;

            // Scale confinement stronger in hot combustion plume than in ambient air
            const hot_boost = 1.0 + 1.4 * ((grid.temp[k] - T_AMB) / (T_MAX - T_AMB));
            const scale = dt * params.vort_eps * DX * hot_boost;
            // f_conf = eps * h * (N x omega) = (ny * w, -nx * w)
            const fx = scale * ny * w;
            const fy = -scale * nx * w;

            grid.u[FireGrid.uIdx(i, j)] += 0.5 * fx;
            grid.u[FireGrid.uIdx(i + 1, j)] += 0.5 * fx;
            grid.v[FireGrid.vIdx(i, j)] += 0.5 * fy;
            grid.v[FireGrid.vIdx(i, j + 1)] += 0.5 * fy;
        }
    }

    // 3. Campfire burner fuel emitter + gentle flickering lateral air draft
    if (params.is_campfire) {
        const t_phase = @as(f32, @floatFromInt(step)) * 0.42;
        const draft = 0.22 * @sin(t_phase) + 0.11 * @cos(t_phase * 2.3);
        for (0..6) |j| {
            const y = (@as(f32, @floatFromInt(j)) + 0.5) * DX;
            for (0..NX) |i| {
                const x = (@as(f32, @floatFromInt(i)) + 0.5) * DX;
                const dx_b = x - 0.5;
                const dist = @sqrt(dx_b * dx_b + y * y);
                const radius = 0.13 + 0.015 * @sin(t_phase * 1.7 + x * 18.0);
                const k = FireGrid.cIdx(i, j);
                if (dist < radius) {
                    const emitter_phi = dist - radius;
                    if (emitter_phi < grid.phi[k]) {
                        grid.phi[k] = emitter_phi;
                    }
                    grid.fuel[k] = 1.0;
                    grid.temp[k] = @max(grid.temp[k], T_IGN);
                    grid.v[FireGrid.vIdx(i, j)] = @max(grid.v[FireGrid.vIdx(i, j)], 0.95 + 0.25 * @cos(t_phase + dx_b * 12.0));
                }
            }
        }
        // Subtle atmospheric crosswind flicker in mid/upper plume
        for (10..NY - 2) |j| {
            const y_fac = @as(f32, @floatFromInt(j)) * DX;
            for (2..NX - 2) |i| {
                grid.u[FireGrid.uIdx(i, j)] += dt * draft * y_fac;
            }
        }
    }

    // 4. Thin-flame exothermic heat release, Stefan-Boltzmann T^4 cooling, & soot kinetics
    const inv_span = 1.0 / (T_MAX - T_AMB);
    for (0..NY) |j| {
        for (0..NX) |i| {
            const k = FireGrid.cIdx(i, j);
            const phi = grid.phi[k];
            var T = grid.temp[k];
            var S = grid.soot[k];
            var F = grid.fuel[k];

            if (phi <= 0.0) {
                // Inside unburned fuel blue core: preheat toward ignition temperature
                F = @min(1.0, F + 0.35 * dt);
                T = T + (T_IGN - T) * @min(1.0, 4.0 * dt);
                S *= @max(0.0, 1.0 - 2.0 * dt);
            } else {
                // Reaction sheath just outside thin flame surface (0 < phi < 2.5*dx)
                if (phi < 2.5 * DX) {
                    const sheath = 1.0 - phi / (2.5 * DX);
                    const burn_frac = @min(F, 6.0 * dt * sheath);
                    F -= burn_frac;
                    // Exothermic combustion jumps temperature sharply to T_MAX
                    T = @min(T_MAX, T + (T_MAX - T) * @min(1.0, 14.0 * dt * sheath) + 900.0 * burn_frac);
                    // Nucleate incandescent carbon soot in rich flame zone
                    S = @min(1.0, S + params.soot_rate * dt * sheath * (0.4 + 0.6 * burn_frac));
                }

                // Stefan-Boltzmann radiative cooling: dT/dt = -c_T * ((T - T_amb)/(T_max - T_amb))^4
                const theta = std.math.clamp((T - T_AMB) * inv_span, 0.0, 1.0);
                const theta2 = theta * theta;
                const dT_cool = params.cool_rate * (theta2 * theta2) * (T_MAX - T_AMB) * dt;
                T = @max(T_AMB, T - dT_cool);

                // High-temperature soot oxidation & slow turbulent dissipation
                const ox = if (T > 1350.0) 0.55 * ((T - 1350.0) / (T_MAX - 1350.0)) else 0.0;
                S = std.math.clamp(S * @max(0.0, 1.0 - (ox + 0.12) * dt), 0.0, 1.0);
            }

            grid.temp[k] = T;
            grid.soot[k] = S;
            grid.fuel[k] = F;
        }
    }

    grid.enforceVelocityBoundaries(params.is_campfire);
}
