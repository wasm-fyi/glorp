const std = @import("std");
const types = @import("types.zig");
const grid = @import("grid.zig");

const DX = types.DX;

fn addBoundaryParticle(sim: *types.SimState, x: f32, y: f32, z: f32) void {
    if (sim.n_bound >= types.MAX_BOUND) return;
    const idx = sim.n_bound;
    sim.bx[idx] = x;
    sim.by[idx] = y;
    sim.bz[idx] = z;
    sim.b_psi[idx] = DX * DX * DX;
    sim.n_bound += 1;
}

fn addFluidParticle(sim: *types.SimState, x: f32, y: f32, z: f32, vx: f32, vy: f32, vz: f32) void {
    if (sim.n_fluid >= types.MAX_FLUID) return;
    const idx = sim.n_fluid;
    sim.px[idx] = x;
    sim.py[idx] = y;
    sim.pz[idx] = z;
    sim.vx[idx] = vx;
    sim.vy[idx] = vy;
    sim.vz[idx] = vz;
    sim.p[idx] = 0.0;
    sim.rho[idx] = types.RHO0;
    sim.n_fluid += 1;
}

/// Initializes a 3D double-column dam break with a submerged central baffle obstacle
/// and Akinci boundary shell particles.
pub fn initDoubleSplashScene(sim: *types.SimState) void {
    sim.n_fluid = 0;
    sim.n_bound = 0;

    // 1. Tank floor, side walls, and central submerged baffle obstacle
    const nx_b: usize = 29; // [0 .. 1.12]
    const ny_b: usize = 21; // [0 .. 0.80]
    const nz_b: usize = 17; // [0 .. 0.64]

    // Floor (y = 0)
    var iz: usize = 0;
    while (iz < nz_b) : (iz += 1) {
        const z = @as(f32, @floatFromInt(iz)) * DX;
        var ix: usize = 0;
        while (ix < nx_b) : (ix += 1) {
            const x = @as(f32, @floatFromInt(ix)) * DX;
            addBoundaryParticle(sim, x, 0.0, z);
        }
    }

    // Left and right X-walls (x = 0 and x = 1.12)
    var iy: usize = 1;
    while (iy < ny_b) : (iy += 1) {
        const y = @as(f32, @floatFromInt(iy)) * DX;
        iz = 0;
        while (iz < nz_b) : (iz += 1) {
            const z = @as(f32, @floatFromInt(iz)) * DX;
            addBoundaryParticle(sim, 0.0, y, z);
            addBoundaryParticle(sim, types.DOM_MAX_X, y, z);
        }
    }

    // Front and back Z-walls (z = 0 and z = 0.64)
    iy = 1;
    while (iy < ny_b) : (iy += 1) {
        const y = @as(f32, @floatFromInt(iy)) * DX;
        var ix: usize = 1;
        while (ix + 1 < nx_b) : (ix += 1) {
            const x = @as(f32, @floatFromInt(ix)) * DX;
            addBoundaryParticle(sim, x, y, 0.0);
            addBoundaryParticle(sim, x, y, types.DOM_MAX_Z);
        }
    }

    // Central rectangular obstacle pillar in the splash path
    var by_i: usize = 1;
    while (by_i <= 6) : (by_i += 1) {
        const y = @as(f32, @floatFromInt(by_i)) * DX;
        var bx_i: usize = 13;
        while (bx_i <= 15) : (bx_i += 1) {
            const x = @as(f32, @floatFromInt(bx_i)) * DX;
            var bz_i: usize = 6;
            while (bz_i <= 10) : (bz_i += 1) {
                const z = @as(f32, @floatFromInt(bz_i)) * DX;
                // Surface shell of the pillar
                if (bx_i == 13 or bx_i == 15 or bz_i == 6 or bz_i == 10 or by_i == 6) {
                    addBoundaryParticle(sim, x, y, z);
                }
            }
        }
    }

    // 2. Fluid Column A (left dam break block: 9 x 12 x 12 = 1296 particles)
    var fy: usize = 0;
    while (fy < 12) : (fy += 1) {
        const y = 0.06 + @as(f32, @floatFromInt(fy)) * DX;
        var fz: usize = 0;
        while (fz < 12) : (fz += 1) {
            const z = 0.08 + @as(f32, @floatFromInt(fz)) * DX;
            var fx: usize = 0;
            while (fx < 9) : (fx += 1) {
                const x = 0.06 + @as(f32, @floatFromInt(fx)) * DX;
                addFluidParticle(sim, x, y, z, 0.45, 0.0, 0.0);
            }
        }
    }

    // 3. Fluid Column B (right opposing wave column: 6 x 10 x 10 = 600 particles)
    fy = 0;
    while (fy < 10) : (fy += 1) {
        const y = 0.06 + @as(f32, @floatFromInt(fy)) * DX;
        var fz: usize = 0;
        while (fz < 10) : (fz += 1) {
            const z = 0.12 + @as(f32, @floatFromInt(fz)) * DX;
            var fx: usize = 0;
            while (fx < 6) : (fx += 1) {
                const x = 0.82 + @as(f32, @floatFromInt(fx)) * DX;
                addFluidParticle(sim, x, y, z, -0.55, 0.0, 0.05 * @sin(@as(f32, @floatFromInt(fz))));
            }
        }
    }

    // Precompute Akinci boundary particle volumes psi_b
    grid.buildBoundaryGridAndPsi(sim);
}

pub fn digestState(sim: *const types.SimState, total_iters: usize, max_err: f32, total_time: f32) u64 {
    var hasher = std.hash.Wyhash.init(0xA0761D6478BD642F);

    var ke_sum: f64 = 0.0;
    var pe_sum: f64 = 0.0;
    var com_x: f64 = 0.0;
    var com_y: f64 = 0.0;
    var com_z: f64 = 0.0;
    var rho_mean: f64 = 0.0;
    var max_y: f32 = 0.0;

    var i: usize = 0;
    while (i < sim.n_fluid) : (i += 1) {
        const px: f64 = sim.px[i];
        const py: f64 = sim.py[i];
        const pz: f64 = sim.pz[i];
        const vx: f64 = sim.vx[i];
        const vy: f64 = sim.vy[i];
        const vz: f64 = sim.vz[i];

        ke_sum += 0.5 * @as(f64, types.PARTICLE_MASS) * (vx * vx + vy * vy + vz * vz);
        pe_sum += @as(f64, types.PARTICLE_MASS) * 9.81 * py;
        com_x += px;
        com_y += py;
        com_z += pz;
        rho_mean += @as(f64, sim.rho[i]);
        if (sim.py[i] > max_y) max_y = sim.py[i];

        if ((i & 7) == 0) {
            types.hashF32(&hasher, sim.px[i]);
            types.hashF32(&hasher, sim.py[i]);
            types.hashF32(&hasher, sim.pz[i]);
            types.hashF32(&hasher, sim.vx[i]);
            types.hashF32(&hasher, sim.vy[i]);
            types.hashF32(&hasher, sim.p[i]);
        }
    }

    const nf_f: f64 = @floatFromInt(sim.n_fluid);
    com_x /= nf_f;
    com_y /= nf_f;
    com_z /= nf_f;
    rho_mean /= nf_f;

    const iters_u64: u64 = @intCast(total_iters);
    const edges_u64: u64 = @intCast(sim.fnbr_total + sim.bnbr_total);
    hasher.update(std.mem.asBytes(&iters_u64));
    hasher.update(std.mem.asBytes(&edges_u64));
    types.hashF64(&hasher, ke_sum);
    types.hashF64(&hasher, pe_sum);
    types.hashF64(&hasher, com_x);
    types.hashF64(&hasher, com_y);
    types.hashF64(&hasher, com_z);
    types.hashF64(&hasher, rho_mean);
    types.hashF32(&hasher, max_y);
    types.hashF32(&hasher, max_err);
    types.hashF32(&hasher, total_time);

    return hasher.final();
}
