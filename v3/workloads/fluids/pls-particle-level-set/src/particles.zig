const std = @import("std");
const types = @import("types.zig");
const velocity = @import("velocity.zig");
const PlsGrid = types.PlsGrid;
const Particle = types.Particle;
const Rng = types.Rng;

/// Attract a single marker particle along grad(phi) into the valid narrow band
/// s_p * phi(x_p) in [BAND_MIN, BAND_MAX] following Enright et al. (2002) Section 3.1.
fn attractParticle(phi: []const f32, p: *Particle, target_dist: f32) bool {
    const s: f32 = @floatFromInt(p.sign);
    var lambda: f32 = 1.0;

    for (0..8) |_| {
        const sn = velocity.samplePhiAndNormal(phi, p.x, p.y, p.z);
        const signed_phi = s * sn.val;
        if (signed_phi >= types.BAND_MIN and signed_phi <= types.BAND_MAX) {
            p.r = types.clampf(signed_phi, types.R_MIN, types.R_MAX);
            p.escaped = 0;
            return true;
        }
        // Step along s * normal toward target distance from interface
        const goal = s * target_dist;
        const step = lambda * (goal - sn.val);
        const nx = types.clampf(p.x + step * sn.normal.x, 0.005, 0.995);
        const ny = types.clampf(p.y + step * sn.normal.y, 0.005, 0.995);
        const nz = types.clampf(p.z + step * sn.normal.z, 0.005, 0.995);

        const new_val = velocity.sampleScalar(phi, nx, ny, nz);
        if (@abs(new_val - goal) < @abs(sn.val - goal)) {
            p.x = nx;
            p.y = ny;
            p.z = nz;
        } else {
            lambda *= 0.5;
        }
    }
    const final_sp = s * velocity.sampleScalar(phi, p.x, p.y, p.z);
    if (final_sp >= types.BAND_MIN and final_sp <= types.BAND_MAX * 1.25) {
        p.r = types.clampf(final_sp, types.R_MIN, types.R_MAX);
        p.escaped = 0;
        return true;
    }
    return false;
}

/// Seed positive (+1) and negative (-1) Lagrangian error-correction particles in every
/// narrow-band cell where |phi| < 2.6 * DX.
pub fn seedNarrowBand(grid: *PlsGrid, rng: *Rng, per_side: usize) void {
    grid.particle_count = 0;
    const band = types.BAND_MAX;

    for (1..types.NZ - 1) |iz| {
        for (1..types.NY - 1) |iy| {
            for (1..types.NX - 1) |ix| {
                const id = types.idx3(ix, iy, iz);
                if (@abs(grid.phi[id]) > band) continue;

                const bx = @as(f32, @floatFromInt(ix)) * types.DX;
                const by = @as(f32, @floatFromInt(iy)) * types.DX;
                const bz = @as(f32, @floatFromInt(iz)) * types.DX;

                inline for ([2]i8{ -1, 1 }) |sgn| {
                    for (0..per_side) |_| {
                        if (grid.particle_count >= types.MAX_PARTICLES) return;
                        var p = Particle{
                            .x = bx + rng.nextF32() * types.DX,
                            .y = by + rng.nextF32() * types.DX,
                            .z = bz + rng.nextF32() * types.DX,
                            .r = types.R_MIN,
                            .sign = sgn,
                            .escaped = 0,
                        };
                        const goal = types.BAND_MIN + rng.nextF32() * (types.BAND_MAX - types.BAND_MIN);
                        if (attractParticle(grid.phi, &p, goal)) {
                            grid.particles[grid.particle_count] = p;
                            grid.particle_count += 1;
                        }
                    }
                }
            }
        }
    }
}

/// 2nd-order midpoint Runge-Kutta (RK2) advection of all Lagrangian particles.
pub fn advectParticlesRK2(grid: *PlsGrid, dt: f32, t: f32, period: f32) void {
    const half_dt = 0.5 * dt;
    const t_mid = t + half_dt;
    for (grid.particles[0..grid.particle_count]) |*p| {
        const v0 = velocity.evalEnrightVelocity(p.x, p.y, p.z, t, period);
        const mx = types.clampf(p.x + half_dt * v0.x, 0.002, 0.998);
        const my = types.clampf(p.y + half_dt * v0.y, 0.002, 0.998);
        const mz = types.clampf(p.z + half_dt * v0.z, 0.002, 0.998);

        const vm = velocity.evalEnrightVelocity(mx, my, mz, t_mid, period);
        p.x = types.clampf(p.x + dt * vm.x, 0.002, 0.998);
        p.y = types.clampf(p.y + dt * vm.y, 0.002, 0.998);
        p.z = types.clampf(p.z + dt * vm.z, 0.002, 0.998);
    }
}

/// Enright-Fedkiw (2002) Particle Level Set Error Correction:
/// Escaped positive particles (phi(x_p) < -r_p) rebuild phi+ via max(phi_p, phi+),
/// escaped negative particles (phi(x_p) > +r_p) rebuild phi- via min(phi_p, phi-),
/// then merge phi = (|phi+| <= |phi-|) ? phi+ : phi-.
pub fn errorCorrection(grid: *PlsGrid) struct { escaped_pos: u32, escaped_neg: u32 } {
    @memcpy(grid.phi_pos, grid.phi);
    @memcpy(grid.phi_neg, grid.phi);

    var escaped_pos: u32 = 0;
    var escaped_neg: u32 = 0;

    for (grid.particles[0..grid.particle_count]) |*p| {
        const phi_p = velocity.sampleScalar(grid.phi, p.x, p.y, p.z);
        const s: f32 = @floatFromInt(p.sign);

        // Escaped criterion: crossed to the wrong side by more than particle radius
        if (s * phi_p < -p.r) {
            p.escaped = 1;
            if (p.sign > 0) escaped_pos += 1 else escaped_neg += 1;

            const gx = types.clampf(p.x * types.INV_DX - 0.5, 0.0, @as(f32, @floatFromInt(types.NX - 2)));
            const gy = types.clampf(p.y * types.INV_DX - 0.5, 0.0, @as(f32, @floatFromInt(types.NY - 2)));
            const gz = types.clampf(p.z * types.INV_DX - 0.5, 0.0, @as(f32, @floatFromInt(types.NZ - 2)));

            const ix0: usize = @intFromFloat(@floor(gx));
            const iy0: usize = @intFromFloat(@floor(gy));
            const iz0: usize = @intFromFloat(@floor(gz));

            // Update the 8 surrounding grid nodes using local spherical signed distance
            for (0..2) |dk| {
                const iz = iz0 + dk;
                const cz = (@as(f32, @floatFromInt(iz)) + 0.5) * types.DX;
                const dz = cz - p.z;
                for (0..2) |dj| {
                    const iy = iy0 + dj;
                    const cy = (@as(f32, @floatFromInt(iy)) + 0.5) * types.DX;
                    const dy = cy - p.y;
                    for (0..2) |di| {
                        const ix = ix0 + di;
                        const cx = (@as(f32, @floatFromInt(ix)) + 0.5) * types.DX;
                        const dx = cx - p.x;
                        const dist = @sqrt(dx * dx + dy * dy + dz * dz);
                        const local_phi = s * (p.r - dist);
                        const id = types.idx3(ix, iy, iz);
                        if (p.sign > 0) {
                            if (local_phi > grid.phi_pos[id]) grid.phi_pos[id] = local_phi;
                        } else {
                            if (local_phi < grid.phi_neg[id]) grid.phi_neg[id] = local_phi;
                        }
                    }
                }
            }
        } else {
            p.escaped = 0;
        }
    }

    // Merge phi_pos and phi_neg by minimum magnitude (preserves razor-thin sheets)
    for (0..types.NCELLS) |i| {
        const pp = grid.phi_pos[i];
        const pn = grid.phi_neg[i];
        grid.phi[i] = if (@abs(pp) <= @abs(pn)) pp else pn;
    }

    return .{ .escaped_pos = escaped_pos, .escaped_neg = escaped_neg };
}

/// Adjust particle radii based on updated level-set distance, prune stray markers,
/// and adaptively reseed under-populated interface cells.
pub fn adjustRadiiAndReseed(grid: *PlsGrid, rng: *Rng, target_per_side: u16) void {
    @memset(grid.cell_pos_cnt, 0);
    @memset(grid.cell_neg_cnt, 0);

    // Compact & adjust radii
    var write_idx: usize = 0;
    for (0..grid.particle_count) |i| {
        var p = grid.particles[i];
        const phi_val = velocity.sampleScalar(grid.phi, p.x, p.y, p.z);
        const s: f32 = @floatFromInt(p.sign);
        const sp = s * phi_val;

        // Drop particles that drifted far outside the narrow band
        if (sp > types.BAND_MAX * 1.4 or sp < -types.BAND_MAX * 0.8) {
            continue;
        }
        p.r = types.clampf(sp, types.R_MIN, types.R_MAX);

        const ix = @min(@as(usize, @intFromFloat(p.x * types.INV_DX)), types.NX - 1);
        const iy = @min(@as(usize, @intFromFloat(p.y * types.INV_DX)), types.NY - 1);
        const iz = @min(@as(usize, @intFromFloat(p.z * types.INV_DX)), types.NZ - 1);
        const cid = types.idx3(ix, iy, iz);
        if (p.sign > 0) {
            if (grid.cell_pos_cnt[cid] >= target_per_side + 2) continue;
            grid.cell_pos_cnt[cid] += 1;
        } else {
            if (grid.cell_neg_cnt[cid] >= target_per_side + 2) continue;
            grid.cell_neg_cnt[cid] += 1;
        }

        grid.particles[write_idx] = p;
        write_idx += 1;
    }
    grid.particle_count = write_idx;

    // Reseed interface cells that fell below target marker density
    for (1..types.NZ - 1) |iz| {
        for (1..types.NY - 1) |iy| {
            for (1..types.NX - 1) |ix| {
                const cid = types.idx3(ix, iy, iz);
                if (@abs(grid.phi[cid]) > 1.8 * types.DX) continue;

                const bx = @as(f32, @floatFromInt(ix)) * types.DX;
                const by = @as(f32, @floatFromInt(iy)) * types.DX;
                const bz = @as(f32, @floatFromInt(iz)) * types.DX;

                while (grid.cell_pos_cnt[cid] < target_per_side and grid.particle_count < types.MAX_PARTICLES) {
                    var p = Particle{
                        .x = bx + rng.nextF32() * types.DX,
                        .y = by + rng.nextF32() * types.DX,
                        .z = bz + rng.nextF32() * types.DX,
                        .r = types.R_MIN,
                        .sign = 1,
                        .escaped = 0,
                    };
                    const goal = types.BAND_MIN + rng.nextF32() * (types.BAND_MAX - types.BAND_MIN);
                    if (attractParticle(grid.phi, &p, goal)) {
                        grid.particles[grid.particle_count] = p;
                        grid.particle_count += 1;
                    }
                    grid.cell_pos_cnt[cid] += 1;
                }
                while (grid.cell_neg_cnt[cid] < target_per_side and grid.particle_count < types.MAX_PARTICLES) {
                    var p = Particle{
                        .x = bx + rng.nextF32() * types.DX,
                        .y = by + rng.nextF32() * types.DX,
                        .z = bz + rng.nextF32() * types.DX,
                        .r = types.R_MIN,
                        .sign = -1,
                        .escaped = 0,
                    };
                    const goal = types.BAND_MIN + rng.nextF32() * (types.BAND_MAX - types.BAND_MIN);
                    if (attractParticle(grid.phi, &p, goal)) {
                        grid.particles[grid.particle_count] = p;
                        grid.particle_count += 1;
                    }
                    grid.cell_neg_cnt[cid] += 1;
                }
            }
        }
    }
}
