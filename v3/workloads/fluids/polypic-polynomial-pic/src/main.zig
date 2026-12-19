const std = @import("std");
const basis = @import("basis.zig");
const mac = @import("mac_grid.zig");
const transfer = @import("transfer.zig");
const pressure = @import("pressure.zig");
const advect = @import("advect.zig");

// Static Memory64 arena reset on every benchmark() call (zero leaks, 100% idempotent)
var arena_buf: [6 * 1024 * 1024]u8 align(16) = undefined;

inline fn quantizeF32(v: f32, scale: f32) i32 {
    const s = mac.clampf(v * scale, -1e9, 1e9);
    return @intFromFloat(@round(s));
}

fn runPolyPicSimulation() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    var grid = mac.MacGrid.init(fba.allocator()) catch return 0;

    advect.initParticles(&grid);

    const num_steps: usize = 6;
    const dt: f32 = 0.012;
    var total_pcg_iters: u32 = 0;

    for (0..num_steps) |_| {
        // 1. 27-mode PolyPIC P2G scatter onto 3D staggered MAC grid
        transfer.polypicP2G(&grid);

        // 2. Gravity + solid wall & baffle boundary conditions
        pressure.applyForcesAndBoundary(&grid, dt);

        // 3. Relaxed-SIMD Preconditioned Conjugate Gradient MAC pressure projection
        total_pcg_iters += pressure.projectPressurePCG(&grid, 40);

        // 4. 27-mode PolyPIC G2P orthonormal polynomial projection back to particles
        transfer.polypicG2P(&grid);

        // 5. RK2 midpoint particle advection through divergence-free MAC field
        advect.advectParticlesRK2(&grid, dt);
    }

    // Compute energy diagnostics (translational KE + higher-order polynomial mode energy)
    // and hash full simulation state with Zig std.hash.XxHash64.
    var hasher = std.hash.XxHash64.init(0x504F4C5950494336);

    var trans_ke: f32 = 0.0;
    var high_mode_energy: f32 = 0.0;
    var pbuf: [60]i32 = undefined;
    var bi: usize = 0;

    for (grid.particles[0..grid.particle_count]) |*pt| {
        const vx0 = pt.cu[0][0];
        const vy0 = pt.cv[0][0];
        const vz0 = pt.cw[0][0];
        trans_ke += 0.5 * (vx0 * vx0 + vy0 * vy0 + vz0 * vz0);

        // Energy stored in higher-order polynomial modes (APIC linear + PolyPIC quadratic/cubic)
        const e_u = basis.dotModes27(&pt.cu, &pt.cu) - vx0 * vx0;
        const e_v = basis.dotModes27(&pt.cv, &pt.cv) - vy0 * vy0;
        const e_w = basis.dotModes27(&pt.cw, &pt.cw) - vz0 * vz0;
        high_mode_energy += 0.5 * (e_u + e_v + e_w);

        pbuf[bi + 0] = quantizeF32(pt.x, 2048.0);
        pbuf[bi + 1] = quantizeF32(pt.y, 2048.0);
        pbuf[bi + 2] = quantizeF32(pt.z, 2048.0);
        pbuf[bi + 3] = quantizeF32(vx0, 512.0);
        pbuf[bi + 4] = quantizeF32(vy0, 512.0);
        pbuf[bi + 5] = quantizeF32(vz0, 512.0);
        // Also hash sample linear & quadratic polynomial modes
        pbuf[bi + 6] = quantizeF32(pt.cu[0][1] + pt.cv[0][3] + pt.cw[2][1], 512.0);
        pbuf[bi + 7] = quantizeF32(pt.cu[0][2] + pt.cv[1][2] + pt.cw[4][2], 512.0);
        pbuf[bi + 8] = quantizeF32(pt.cu[1][0] + pt.cv[3][0] + pt.cw[5][0], 512.0);
        pbuf[bi + 9] = quantizeF32(pt.cu[6][2] + pt.cv[6][2] + pt.cw[6][2], 512.0);
        bi += 10;
        if (bi == pbuf.len) {
            hasher.update(std.mem.sliceAsBytes(&pbuf));
            bi = 0;
        }
    }
    if (bi > 0) {
        hasher.update(std.mem.sliceAsBytes(pbuf[0..bi]));
    }

    // Hash final MAC pressure field & liquid cell occupancy
    var liquid_cells: u32 = 0;
    var gbuf: [64]i32 = undefined;
    var gi: usize = 0;
    for (0..mac.NCELLS) |i| {
        if (grid.cell_type[i] == mac.CELL_LIQUID) liquid_cells += 1;
        gbuf[gi] = quantizeF32(grid.p[i], 1024.0) ^ (@as(i32, grid.cell_type[i]) << 28);
        gi += 1;
        if (gi == gbuf.len) {
            hasher.update(std.mem.sliceAsBytes(&gbuf));
            gi = 0;
        }
    }
    if (gi > 0) {
        hasher.update(std.mem.sliceAsBytes(gbuf[0..gi]));
    }

    const summary = [5]i32{
        @intCast(grid.particle_count),
        @intCast(liquid_cells),
        @intCast(total_pcg_iters),
        quantizeF32(trans_ke, 256.0),
        quantizeF32(high_mode_energy, 256.0),
    };
    hasher.update(std.mem.sliceAsBytes(&summary));

    return hasher.final();
}

export fn benchmark() u64 {
    return runPolyPicSimulation();
}
