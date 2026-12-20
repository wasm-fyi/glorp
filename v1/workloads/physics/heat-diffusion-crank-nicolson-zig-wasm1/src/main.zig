const std = @import("std");
const grid_mod = @import("grid.zig");
const solver = @import("solver.zig");

const ThermalGrid = grid_mod.ThermalGrid;
const NX = grid_mod.NX;
const NY = grid_mod.NY;
const NZ = grid_mod.NZ;
const N_CELLS = grid_mod.N_CELLS;

// Static 2 MB arena for FixedBufferAllocator (reset each benchmark() call -> zero leaks)
var g_arena_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

inline fn fnv1a64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

inline fn hashF32(h: u64, x: f32, scale: f32) u64 {
    if (!std.math.isFinite(x)) return fnv1a64(h, 0xDEADBEEF);
    const s = std.math.clamp(x * scale, -2.0e9, 2.0e9);
    const q: i32 = @intFromFloat(s);
    return fnv1a64(h, @as(u32, @bitCast(q)));
}

fn totalThermalEnergy(g: *const ThermalGrid) f64 {
    var e: f64 = 0.0;
    for (0..N_CELLS) |i| {
        e += @as(f64, g.cap[i]) * @as(f64, g.temp[i]);
    }
    return e;
}

fn totalThermalL2(g: *const ThermalGrid) f64 {
    var e2: f64 = 0.0;
    for (0..N_CELLS) |i| {
        const d = @as(f64, g.temp[i]) - @as(f64, g.t_amb);
        e2 += @as(f64, g.cap[i]) * d * d;
    }
    return e2;
}

/// Self-check 1: Adiabatic Crank-Nicolson diffusion at large timestep (Fo >> 1) must
/// conserve total thermal enthalpy and strictly decay L2 thermal variance (unconditional stability).
/// Self-check 2: Red-Black SOR and PCG must converge toward the same linear system solution.
fn selfCheck(g: *ThermalGrid) u64 {
    g.buildPackageGeometry(false, false);
    for (0..NZ) |z| {
        for (0..NY) |y| {
            for (0..NX) |x| {
                const id = ThermalGrid.idx(x, y, z);
                if (x >= 12 and x <= 19 and y >= 12 and y <= 19 and z >= 4 and z <= 8) {
                    g.temp[id] = 365.0;
                } else {
                    g.temp[id] = 298.15;
                }
            }
        }
    }

    const e_init = totalThermalEnergy(g);
    const l2_init = totalThermalL2(g);
    const dt: f32 = 0.25; // Fo >> 1 in copper/graphite!

    // Copy initial state via bulk-memory @memcpy
    @memcpy(g.temp_bak, g.temp);

    // Solve 1 Crank-Nicolson step via PCG
    solver.assembleCrankNicolsonRhs(g, dt, 0.0);
    _ = solver.solvePcg(g, dt, 64, 1e-6);
    const e_pcg = totalThermalEnergy(g);
    const l2_pcg = totalThermalL2(g);

    for (g.temp) |t| {
        if (!std.math.isFinite(t)) return 0xDEAD0001;
    }
    if (l2_pcg >= l2_init or l2_pcg <= 0.0) return 0xDEAD0002;
    if (@abs(e_pcg - e_init) / e_init > 1e-4) return 0xDEAD0003;

    // Save PCG solution into r, restore initial state, and solve same RHS via Red-Black SOR
    @memcpy(g.r, g.temp);
    @memcpy(g.temp, g.temp_bak);
    solver.assembleCrankNicolsonRhs(g, dt, 0.0);
    solver.solveRedBlackSor(g, dt, 1.45, 160);

    var diff_sq: f64 = 0.0;
    var ref_sq: f64 = 0.0;
    for (0..N_CELLS) |i| {
        const d = @as(f64, g.temp[i] - g.r[i]);
        const v = @as(f64, g.r[i] - g.t_amb);
        diff_sq += d * d;
        ref_sq += v * v;
    }
    if (diff_sq > 0.02 * ref_sq) return 0xDEAD0004;

    return 0;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    var grid = ThermalGrid.init(fba.allocator()) catch return 0xDEAD0099;

    const sc = selfCheck(&grid);
    if (sc != 0) return sc;

    // Full anisotropic thermal simulation: 48 Crank-Nicolson timesteps (dt = 0.25 s -> 12 s)
    grid.buildPackageGeometry(true, true);
    const dt: f32 = 0.25;
    var total_pcg_iters: usize = 0;

    for (0..48) |step| {
        // Modulated compute workload power cycle
        const phase: f32 = @floatFromInt(step);
        const power_scale: f32 = if (step < 32) (0.75 + 0.35 * @sin(phase * 0.25)) else 0.35;

        solver.assembleCrankNicolsonRhs(&grid, dt, power_scale);
        // Warm-start with 6 Red-Black SOR smoothing sweeps before PCG solve
        solver.solveRedBlackSor(&grid, dt, 1.25, 6);
        total_pcg_iters += solver.solvePcg(&grid, dt, 48, 2e-5);
    }

    var peak_die_t: f32 = 0.0;
    var min_t: f32 = 1e9;
    var h: u64 = 14695981039346656037;
    h = fnv1a64(h, @intCast(total_pcg_iters));

    for (0..NZ) |z| {
        for (0..NY) |y| {
            for (0..NX) |x| {
                const i = ThermalGrid.idx(x, y, z);
                const t = grid.temp[i];
                if (!std.math.isFinite(t)) return 0xDEAD0005;
                if (t > peak_die_t) peak_die_t = t;
                if (t < min_t) min_t = t;
                if ((x & 1) == 0 and (y & 1) == 0) {
                    h = hashF32(h, t, 100.0);
                }
            }
        }
    }

    if (min_t < 297.0 or peak_die_t > 600.0 or peak_die_t <= 300.0) {
        return 0xDEAD0006;
    }

    h = hashF32(h, peak_die_t, 1000.0);
    h = hashF32(h, min_t, 1000.0);
    return h;
}
