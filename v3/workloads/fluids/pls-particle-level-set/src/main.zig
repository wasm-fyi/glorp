const std = @import("std");
const types = @import("types.zig");
const velocity = @import("velocity.zig");
const weno5 = @import("weno5.zig");
const particles = @import("particles.zig");

// Static Memory64 arena reset on every benchmark() invocation (zero leaks, 100% idempotent)
var arena_buf: [8 * 1024 * 1024]u8 align(16) = undefined;

fn initSceneLevelSet(grid: *types.PlsGrid) void {
    // Classic Enright sphere centered at (0.35, 0.35, 0.35) r=0.15
    // PLUS a thin splashing liquid sheet + satellite droplet to stress sub-grid tracking
    for (0..types.NZ) |iz| {
        const z = (@as(f32, @floatFromInt(iz)) + 0.5) * types.DX;
        for (0..types.NY) |iy| {
            const y = (@as(f32, @floatFromInt(iy)) + 0.5) * types.DX;
            for (0..types.NX) |ix| {
                const x = (@as(f32, @floatFromInt(ix)) + 0.5) * types.DX;
                const id = types.idx3(ix, iy, iz);

                // Main Enright test sphere
                const dx0 = x - 0.35;
                const dy0 = y - 0.35;
                const dz0 = z - 0.35;
                const phi_sphere = @sqrt(dx0 * dx0 + dy0 * dy0 + dz0 * dz0) - 0.15;

                // Secondary satellite droplet
                const dx1 = x - 0.68;
                const dy1 = y - 0.56;
                const dz1 = z - 0.48;
                const phi_drop = @sqrt(dx1 * dx1 + dy1 * dy1 + dz1 * dz1) - 0.085;

                // Thin curved splashing sheet (half-thickness ~ 1.2 * DX)
                const sheet_y = 0.68 + 0.05 * @sin(2.0 * std.math.pi * x) * @cos(2.0 * std.math.pi * z);
                const sheet_dist_y = @abs(y - sheet_y) - 0.036;
                const rx = x - 0.52;
                const rz = z - 0.52;
                const sheet_rad = @sqrt(rx * rx + rz * rz) - 0.24;
                const phi_sheet = @max(sheet_dist_y, sheet_rad);

                grid.phi[id] = @min(phi_sphere, @min(phi_drop, phi_sheet));
            }
        }
    }
}

inline fn quantizeF32(v: f32, scale: f32) i32 {
    const s = types.clampf(v * scale, -1e9, 1e9);
    return @intFromFloat(@round(s));
}

fn runPlsSimulation() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    var grid = types.PlsGrid.init(fba.allocator()) catch return 0;

    initSceneLevelSet(&grid);

    var rng = types.Rng{ .state = 0x504C535F454E5249 };
    particles.seedNarrowBand(&grid, &rng, 2);

    const num_steps: usize = 8;
    const dt: f32 = 0.022;
    const period: f32 = 1.5;

    var total_escaped_pos: u32 = 0;
    var total_escaped_neg: u32 = 0;
    var t: f32 = 0.0;

    for (0..num_steps) |step| {
        // 1. Evaluate divergence-free 3D Enright deformation vortex velocity field
        velocity.fillVelocityField(&grid, t, period);

        // 2. 5th-order WENO + TVD RK3 level-set advection
        weno5.advectLevelSetWeno5Rk3(&grid, dt);

        // 3. RK2 Lagrangian advection of positive & negative error seeds
        particles.advectParticlesRK2(&grid, dt, t, period);

        // 4. First Enright-Fedkiw particle level-set error correction
        const e1 = particles.errorCorrection(&grid);
        total_escaped_pos += e1.escaped_pos;
        total_escaped_neg += e1.escaped_neg;

        // 5. Godunov PDE reinitialization to restore |grad(phi)| = 1
        weno5.reinitializeGodunov(&grid, 3);

        // 6. Second error correction after reinitialization (prevents thin-sheet shrinkage)
        const e2 = particles.errorCorrection(&grid);
        total_escaped_pos += e2.escaped_pos;
        total_escaped_neg += e2.escaped_neg;

        // 7. Radius adjustment & adaptive reseeding every 2 steps
        if ((step & 1) == 1) {
            particles.adjustRadiiAndReseed(&grid, &rng, 2);
        }

        t += dt;
    }

    // Compute volume conservation & interface cell statistics + hash via std.hash.XxHash64
    var hasher = std.hash.XxHash64.init(0x504C533634563300);
    var liquid_cells: u32 = 0;
    var interface_cells: u32 = 0;
    var phi_buf: [64]i32 = undefined;
    var bi: usize = 0;

    for (0..types.NCELLS) |i| {
        const p = grid.phi[i];
        if (p < 0.0) liquid_cells += 1;
        if (@abs(p) < types.DX) interface_cells += 1;

        phi_buf[bi] = quantizeF32(p, 2048.0);
        bi += 1;
        if (bi == phi_buf.len) {
            hasher.update(std.mem.sliceAsBytes(&phi_buf));
            bi = 0;
        }
    }
    if (bi > 0) {
        hasher.update(std.mem.sliceAsBytes(phi_buf[0..bi]));
    }

    // Hash Lagrangian particle ensemble
    var p_stride: usize = 0;
    while (p_stride < grid.particle_count) : (p_stride += 4) {
        const p = grid.particles[p_stride];
        const pdata = [5]i32{
            quantizeF32(p.x, 4096.0),
            quantizeF32(p.y, 4096.0),
            quantizeF32(p.z, 4096.0),
            quantizeF32(p.r, 8192.0),
            @as(i32, p.sign) | (@as(i32, p.escaped) << 8),
        };
        hasher.update(std.mem.sliceAsBytes(&pdata));
    }

    const summary = [5]u32{
        liquid_cells,
        interface_cells,
        @truncate(grid.particle_count),
        total_escaped_pos,
        total_escaped_neg,
    };
    hasher.update(std.mem.sliceAsBytes(&summary));

    return hasher.final();
}

export fn benchmark() u64 {
    return runPlsSimulation();
}
