const std = @import("std");
const basis = @import("basis.zig");
const mac = @import("mac_grid.zig");
const F32x4 = basis.F32x4;

fn sampleU(grid: *const mac.MacGrid, x: f32, y: f32, z: f32) f32 {
    const gx = mac.clampf(x * mac.INV_DX, 0.0, @as(f32, @floatFromInt(mac.NX)) - 1e-4);
    const gy = mac.clampf(y * mac.INV_DX - 0.5, 0.0, @as(f32, @floatFromInt(mac.NY - 1)) - 1e-4);
    const gz = mac.clampf(z * mac.INV_DX - 0.5, 0.0, @as(f32, @floatFromInt(mac.NZ - 1)) - 1e-4);

    const ix0: usize = @intFromFloat(@floor(gx));
    const iy0: usize = @intFromFloat(@floor(gy));
    const iz0: usize = @intFromFloat(@floor(gz));
    const ix1 = @min(ix0 + 1, mac.NX);
    const iy1 = @min(iy0 + 1, mac.NY - 1);
    const iz1 = @min(iz0 + 1, mac.NZ - 1);

    const tx = gx - @as(f32, @floatFromInt(ix0));
    const ty = gy - @as(f32, @floatFromInt(iy0));
    const tz = gz - @as(f32, @floatFromInt(iz0));

    const c0 = F32x4{
        grid.u[mac.uIdx(ix0, iy0, iz0)],
        grid.u[mac.uIdx(ix0, iy1, iz0)],
        grid.u[mac.uIdx(ix0, iy0, iz1)],
        grid.u[mac.uIdx(ix0, iy1, iz1)],
    };
    const c1 = F32x4{
        grid.u[mac.uIdx(ix1, iy0, iz0)],
        grid.u[mac.uIdx(ix1, iy1, iz0)],
        grid.u[mac.uIdx(ix1, iy0, iz1)],
        grid.u[mac.uIdx(ix1, iy1, iz1)],
    };
    const cx = @mulAdd(F32x4, c1 - c0, @as(F32x4, @splat(tx)), c0);
    const cy0 = @mulAdd(f32, cx[1] - cx[0], ty, cx[0]);
    const cy1 = @mulAdd(f32, cx[3] - cx[2], ty, cx[2]);
    return @mulAdd(f32, cy1 - cy0, tz, cy0);
}

fn sampleV(grid: *const mac.MacGrid, x: f32, y: f32, z: f32) f32 {
    const gx = mac.clampf(x * mac.INV_DX - 0.5, 0.0, @as(f32, @floatFromInt(mac.NX - 1)) - 1e-4);
    const gy = mac.clampf(y * mac.INV_DX, 0.0, @as(f32, @floatFromInt(mac.NY)) - 1e-4);
    const gz = mac.clampf(z * mac.INV_DX - 0.5, 0.0, @as(f32, @floatFromInt(mac.NZ - 1)) - 1e-4);

    const ix0: usize = @intFromFloat(@floor(gx));
    const iy0: usize = @intFromFloat(@floor(gy));
    const iz0: usize = @intFromFloat(@floor(gz));
    const ix1 = @min(ix0 + 1, mac.NX - 1);
    const iy1 = @min(iy0 + 1, mac.NY);
    const iz1 = @min(iz0 + 1, mac.NZ - 1);

    const tx = gx - @as(f32, @floatFromInt(ix0));
    const ty = gy - @as(f32, @floatFromInt(iy0));
    const tz = gz - @as(f32, @floatFromInt(iz0));

    const c0 = F32x4{
        grid.v[mac.vIdx(ix0, iy0, iz0)],
        grid.v[mac.vIdx(ix0, iy1, iz0)],
        grid.v[mac.vIdx(ix0, iy0, iz1)],
        grid.v[mac.vIdx(ix0, iy1, iz1)],
    };
    const c1 = F32x4{
        grid.v[mac.vIdx(ix1, iy0, iz0)],
        grid.v[mac.vIdx(ix1, iy1, iz0)],
        grid.v[mac.vIdx(ix1, iy0, iz1)],
        grid.v[mac.vIdx(ix1, iy1, iz1)],
    };
    const cx = @mulAdd(F32x4, c1 - c0, @as(F32x4, @splat(tx)), c0);
    const cy0 = @mulAdd(f32, cx[1] - cx[0], ty, cx[0]);
    const cy1 = @mulAdd(f32, cx[3] - cx[2], ty, cx[2]);
    return @mulAdd(f32, cy1 - cy0, tz, cy0);
}

fn sampleW(grid: *const mac.MacGrid, x: f32, y: f32, z: f32) f32 {
    const gx = mac.clampf(x * mac.INV_DX - 0.5, 0.0, @as(f32, @floatFromInt(mac.NX - 1)) - 1e-4);
    const gy = mac.clampf(y * mac.INV_DX - 0.5, 0.0, @as(f32, @floatFromInt(mac.NY - 1)) - 1e-4);
    const gz = mac.clampf(z * mac.INV_DX, 0.0, @as(f32, @floatFromInt(mac.NZ)) - 1e-4);

    const ix0: usize = @intFromFloat(@floor(gx));
    const iy0: usize = @intFromFloat(@floor(gy));
    const iz0: usize = @intFromFloat(@floor(gz));
    const ix1 = @min(ix0 + 1, mac.NX - 1);
    const iy1 = @min(iy0 + 1, mac.NY - 1);
    const iz1 = @min(iz0 + 1, mac.NZ);

    const tx = gx - @as(f32, @floatFromInt(ix0));
    const ty = gy - @as(f32, @floatFromInt(iy0));
    const tz = gz - @as(f32, @floatFromInt(iz0));

    const c0 = F32x4{
        grid.w[mac.wIdx(ix0, iy0, iz0)],
        grid.w[mac.wIdx(ix0, iy1, iz0)],
        grid.w[mac.wIdx(ix0, iy0, iz1)],
        grid.w[mac.wIdx(ix0, iy1, iz1)],
    };
    const c1 = F32x4{
        grid.w[mac.wIdx(ix1, iy0, iz0)],
        grid.w[mac.wIdx(ix1, iy1, iz0)],
        grid.w[mac.wIdx(ix1, iy0, iz1)],
        grid.w[mac.wIdx(ix1, iy1, iz1)],
    };
    const cx = @mulAdd(F32x4, c1 - c0, @as(F32x4, @splat(tx)), c0);
    const cy0 = @mulAdd(f32, cx[1] - cx[0], ty, cx[0]);
    const cy1 = @mulAdd(f32, cx[3] - cx[2], ty, cx[2]);
    return @mulAdd(f32, cy1 - cy0, tz, cy0);
}

/// RK2 midpoint particle advection through the divergence-free MAC velocity field,
/// clamping inside solid walls and pushing particles out of the submerged baffle.
pub fn advectParticlesRK2(grid: *mac.MacGrid, dt: f32) void {
    const lo = 1.05 * mac.DX;
    const hi = 1.0 - 1.05 * mac.DX;
    const half_dt = 0.5 * dt;

    for (grid.particles[0..grid.particle_count]) |*pt| {
        const vx0 = pt.cu[0][0];
        const vy0 = pt.cv[0][0];
        const vz0 = pt.cw[0][0];

        const mx = mac.clampf(pt.x + half_dt * vx0, lo, hi);
        const my = mac.clampf(pt.y + half_dt * vy0, lo, hi);
        const mz = mac.clampf(pt.z + half_dt * vz0, lo, hi);

        const um = sampleU(grid, mx, my, mz);
        const vm = sampleV(grid, mx, my, mz);
        const wm = sampleW(grid, mx, my, mz);

        var nx = mac.clampf(pt.x + dt * um, lo, hi);
        var ny = mac.clampf(pt.y + dt * vm, lo, hi);
        const nz = mac.clampf(pt.z + dt * wm, lo, hi);

        // Push outside central submerged baffle if penetrated
        const bx_lo = 11.0 * mac.DX;
        const bx_hi = 13.0 * mac.DX;
        const by_hi = 8.0 * mac.DX;
        const bz_lo = 6.0 * mac.DX;
        const bz_hi = 18.0 * mac.DX;
        if (nx > bx_lo and nx < bx_hi and ny < by_hi and nz > bz_lo and nz < bz_hi) {
            const dist_l = nx - bx_lo;
            const dist_r = bx_hi - nx;
            const dist_t = by_hi - ny;
            if (dist_t <= dist_l and dist_t <= dist_r) {
                ny = by_hi + 0.05 * mac.DX;
            } else if (dist_l < dist_r) {
                nx = bx_lo - 0.05 * mac.DX;
            } else {
                nx = bx_hi + 0.05 * mac.DX;
            }
        }

        pt.x = nx;
        pt.y = ny;
        pt.z = nz;
    }
}

/// Seed a 3D dam-break column + twin colliding swirling vortex droplets with
/// non-trivial initial linear (APIC) and quadratic (PolyPIC) velocity modes.
pub fn initParticles(grid: *mac.MacGrid) void {
    var rng_state: u64 = 0x504F4C5950494333;
    const nextF = struct {
        fn call(s: *u64) f32 {
            s.* +%= 0x9e3779b97f4a7c15;
            var z = s.*;
            z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
            z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
            const bits: u32 = @truncate((z ^ (z >> 31)) >> 40);
            return @as(f32, @floatFromInt(bits)) * (1.0 / 16777216.0);
        }
    }.call;

    const zero_modes = [7]F32x4{
        @splat(0.0), @splat(0.0), @splat(0.0), @splat(0.0),
        @splat(0.0), @splat(0.0), @splat(0.0),
    };

    grid.particle_count = 0;

    // 1. Dam-break liquid block on left side of baffle (x in [2..9], y in [2..15], z in [3..20])
    for (3..20) |iz| {
        for (2..15) |iy| {
            for (2..9) |ix| {
                // 2 particles per cell (stratified jitter)
                for (0..2) |sub| {
                    if (grid.particle_count >= mac.MAX_PARTICLES) return;
                    const jx = (if (sub == 0) @as(f32, 0.25) else 0.75) + (nextF(&rng_state) - 0.5) * 0.2;
                    const jy = nextF(&rng_state) * 0.8 + 0.1;
                    const jz = nextF(&rng_state) * 0.8 + 0.1;
                    const x = (@as(f32, @floatFromInt(ix)) + jx) * mac.DX;
                    const y = (@as(f32, @floatFromInt(iy)) + jy) * mac.DX;
                    const z = (@as(f32, @floatFromInt(iz)) + jz) * mac.DX;

                    var pt = mac.PolyParticle{
                        .x = x,
                        .y = y,
                        .z = z,
                        .cu = zero_modes,
                        .cv = zero_modes,
                        .cw = zero_modes,
                    };
                    // Initial forward surge + rotational shear modes
                    pt.cu[0][0] = 0.65;
                    pt.cu[0][3] = 0.12; // du/dy linear shear mode
                    pt.cv[0][1] = -0.10; // dv/dx vorticity mode
                    pt.cw[0][0] = 0.25 * (x - 0.3);
                    pt.cw[0][2] = 0.04; // d2w/dx2 quadratic PolyPIC mode

                    grid.particles[grid.particle_count] = pt;
                    grid.particle_count += 1;
                }
            }
        }
    }

    // 2. Swirling opposing vortex sphere on right side colliding over the baffle
    for (5..19) |iz| {
        for (10..21) |iy| {
            for (14..22) |ix| {
                const cx = (@as(f32, @floatFromInt(ix)) + 0.5) * mac.DX;
                const cy = (@as(f32, @floatFromInt(iy)) + 0.5) * mac.DX;
                const cz = (@as(f32, @floatFromInt(iz)) + 0.5) * mac.DX;
                const dx = cx - 0.74;
                const dy = cy - 0.64;
                const dz = cz - 0.50;
                if (dx * dx + dy * dy + dz * dz > 0.16 * 0.16) continue;

                for (0..3) |_| {
                    if (grid.particle_count >= mac.MAX_PARTICLES) return;
                    const x = (@as(f32, @floatFromInt(ix)) + 0.1 + 0.8 * nextF(&rng_state)) * mac.DX;
                    const y = (@as(f32, @floatFromInt(iy)) + 0.1 + 0.8 * nextF(&rng_state)) * mac.DX;
                    const z = (@as(f32, @floatFromInt(iz)) + 0.1 + 0.8 * nextF(&rng_state)) * mac.DX;

                    var pt = mac.PolyParticle{
                        .x = x,
                        .y = y,
                        .z = z,
                        .cu = zero_modes,
                        .cv = zero_modes,
                        .cw = zero_modes,
                    };
                    // Counter-rotating jet moving left (-x) with strong swirl modes
                    const rx = x - 0.74;
                    const rz = z - 0.50;
                    pt.cu[0][0] = -1.15 - 1.4 * rz;
                    pt.cu[2][1] = -0.18; // du/dz vortex mode
                    pt.cv[0][0] = -0.35;
                    pt.cw[0][0] = 1.4 * rx;
                    pt.cw[0][1] = 0.18; // dw/dx vortex mode
                    pt.cu[1][0] = 0.05; // bilinear xy shear mode

                    grid.particles[grid.particle_count] = pt;
                    grid.particle_count += 1;
                }
            }
        }
    }
}
