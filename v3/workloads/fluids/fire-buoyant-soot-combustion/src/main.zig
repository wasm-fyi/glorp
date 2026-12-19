const std = @import("std");
const g = @import("grid.zig");
const ls = @import("levelset.zig");
const adv = @import("advect.zig");
const comb = @import("combustion.zig");
const pres = @import("pressure.zig");
const bb = @import("blackbody.zig");

const NX = g.NX;
const NY = g.NY;
const NCELLS = g.NCELLS;
const DX = g.DX;
const FireGrid = g.FireGrid;
const SimParams = g.SimParams;

// Dedicated Memory64 static arena (reset cleanly on every benchmark() call)
var arena_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

fn initCampfireScenario(grid: *FireGrid) void {
    grid.clear();
    for (0..NY) |j| {
        const y = (@as(f32, @floatFromInt(j)) + 0.5) * DX;
        for (0..NX) |i| {
            const x = (@as(f32, @floatFromInt(i)) + 0.5) * DX;
            const k = FireGrid.cIdx(i, j);

            // Asymmetric perturbed dome fuel core sitting on campfire ember bed
            const dx_c = x - 0.5;
            const lobe = 0.02 * @sin(dx_c * 32.0) + 0.012 * @cos(y * 28.0);
            const dist = @sqrt(dx_c * dx_c + (y - 0.06) * (y - 0.06));
            const phi = dist - (0.14 + lobe);
            grid.phi[k] = phi;

            if (phi <= 0.0) {
                grid.fuel[k] = 1.0;
                grid.temp[k] = g.T_IGN;
            } else if (phi < 0.06) {
                const w = 1.0 - phi / 0.06;
                grid.temp[k] = g.T_AMB + w * (g.T_MAX - g.T_AMB);
                grid.soot[k] = 0.25 * w;
            }
        }
    }
    ls.reinitializeLevelSet(grid, 4);
}

fn initExplosionScenario(grid: *FireGrid) void {
    grid.clear();
    for (0..NY) |j| {
        const y = (@as(f32, @floatFromInt(j)) + 0.5) * DX;
        for (0..NX) |i| {
            const x = (@as(f32, @floatFromInt(i)) + 0.5) * DX;
            const k = FireGrid.cIdx(i, j);

            // Multi-mode Rayleigh-Taylor perturbed spherical fuel fireball
            const dx_c = x - 0.5;
            const dy_c = y - 0.34;
            const r = @sqrt(dx_c * dx_c + dy_c * dy_c + 1.0e-10);
            const theta = std.math.atan2(dy_c, dx_c);
            const radius = 0.165 + 0.024 * @sin(5.0 * theta) + 0.015 * @cos(3.0 * theta + 0.6);
            const phi = r - radius;
            grid.phi[k] = phi;

            if (phi <= 0.0) {
                grid.fuel[k] = 1.0;
                grid.temp[k] = 1400.0;
            } else if (phi < 0.05) {
                const w = 1.0 - phi / 0.05;
                grid.temp[k] = g.T_AMB + w * (g.T_MAX - g.T_AMB);
                grid.soot[k] = 0.38 * w;
            }

            // Initial radial blast impulse across fireball boundary
            if (r < 0.24) {
                const blast = 1.8 * (1.0 - r / 0.24);
                grid.u[FireGrid.uIdx(i, j)] += blast * (dx_c / r);
                grid.v[FireGrid.vIdx(i, j)] += blast * (dy_c / r);
            }
        }
    }
    grid.enforceVelocityBoundaries(false);
    ls.reinitializeLevelSet(grid, 4);
}

fn stepCombustion(grid: *FireGrid, params: SimParams, step: usize) u32 {
    // 1. Advance thin-flame implicit surface phi and reinitialize signed distance
    ls.advanceLevelSet(grid, params);
    ls.reinitializeLevelSet(grid, 3);

    // 2. MacCormack (BFECC) advection of temperature, soot, and fuel
    adv.advectScalarMacCormack(grid, grid.temp, params.dt, g.T_AMB, g.T_MAX);
    adv.advectScalarMacCormack(grid, grid.soot, params.dt, 0.0, 1.0);
    adv.advectScalarMacCormack(grid, grid.fuel, params.dt, 0.0, 1.0);

    // 3. Ghost-Fluid Semi-Lagrangian velocity advection across flame jump
    adv.advectVelocityGFM(grid, params);

    // 4. Buoyancy, vorticity confinement, thin-flame heat release, T^4 cooling, soot kinetics
    comb.applyCombustionAndForces(grid, params, step);

    // 5. Variable-density Ghost-Fluid PCG Poisson pressure projection
    return pres.projectPressureGFM(grid, params, 32);
}

fn digestGridState(hasher: *std.hash.XxHash64, grid: *const FireGrid, rad: bb.RadianceMetrics, cg_iters: u32) void {
    // Quantize fields to fixed-point integers before XXH64 for deterministic cross-runtime hashing
    for (0..NCELLS) |k| {
        const q_phi: i32 = @intFromFloat(std.math.clamp(grid.phi[k] * 10000.0, -1.0e8, 1.0e8));
        const q_tmp: i32 = @intFromFloat(std.math.clamp(grid.temp[k] * 10.0, 0.0, 1.0e7));
        const q_sot: i32 = @intFromFloat(std.math.clamp(grid.soot[k] * 10000.0, 0.0, 1.0e7));
        const pack: [3]i32 = .{ q_phi, q_tmp, q_sot };
        hasher.update(std.mem.asBytes(&pack));
    }

    for (0..g.NU) |k| {
        const qu: i32 = @intFromFloat(std.math.clamp(grid.u[k] * 1000.0, -1.0e7, 1.0e7));
        hasher.update(std.mem.asBytes(&qu));
    }
    for (0..g.NV) |k| {
        const qv: i32 = @intFromFloat(std.math.clamp(grid.v[k] * 1000.0, -1.0e7, 1.0e7));
        hasher.update(std.mem.asBytes(&qv));
    }

    const q_rad: [6]i32 = .{
        @intFromFloat(std.math.clamp(rad.total_r * 1000.0, 0.0, 1.0e8)),
        @intFromFloat(std.math.clamp(rad.total_g * 1000.0, 0.0, 1.0e8)),
        @intFromFloat(std.math.clamp(rad.total_b * 1000.0, 0.0, 1.0e8)),
        @intFromFloat(std.math.clamp(rad.flame_area * 100000.0, 0.0, 1.0e8)),
        @intFromFloat(std.math.clamp(rad.peak_temp * 10.0, 0.0, 1.0e8)),
        @intCast(cg_iters),
    };
    hasher.update(std.mem.asBytes(&q_rad));
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    var grid = FireGrid.init(fba.allocator()) catch return 0;

    var hasher = std.hash.XxHash64.init(0x46495245_36345633); // "FIRE64V3"

    // Scenario 1: Flickering Buoyant Campfire Plume (20 timesteps)
    const campfire_params = SimParams{
        .rho_fuel = 1.20,
        .rho_prod = 0.24,
        .burn_speed = 0.28,
        .buoy_temp = 4.6,
        .buoy_soot = 0.45,
        .vort_eps = 2.8,
        .cool_rate = 1.9,
        .soot_rate = 2.4,
        .dt = 0.0085,
        .is_campfire = true,
    };
    initCampfireScenario(&grid);
    var total_iters: u32 = 0;
    for (0..20) |step| {
        total_iters += stepCombustion(&grid, campfire_params, step);
    }
    const rad_camp = bb.integrateVolumetricRadiance(&grid);
    digestGridState(&hasher, &grid, rad_camp, total_iters);

    // Scenario 2: Turbulent Expanding Fireball Explosion (16 timesteps)
    const explosion_params = SimParams{
        .rho_fuel = 1.32,
        .rho_prod = 0.20, // Strong 6.6x volumetric expansion jump across flame front
        .burn_speed = 0.55,
        .buoy_temp = 6.2,
        .buoy_soot = 0.35,
        .vort_eps = 4.2,
        .cool_rate = 1.4,
        .soot_rate = 3.2,
        .dt = 0.0065,
        .is_campfire = false,
    };
    initExplosionScenario(&grid);
    var exp_iters: u32 = 0;
    for (0..16) |step| {
        exp_iters += stepCombustion(&grid, explosion_params, step);
    }
    const rad_exp = bb.integrateVolumetricRadiance(&grid);
    digestGridState(&hasher, &grid, rad_exp, exp_iters);

    return hasher.final();
}
