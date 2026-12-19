const std = @import("std");
const math3 = @import("math3.zig");
const constitutive = @import("constitutive.zig");
const grid_mod = @import("grid.zig");

const Vec3 = math3.Vec3;
const Mat3 = math3.Mat3;
const MaterialKind = constitutive.MaterialKind;
const Grid = grid_mod.Grid;
const GridNode = grid_mod.GridNode;
const GRID_N = grid_mod.GRID_N;
const DX = grid_mod.DX;
const INV_DX = grid_mod.INV_DX;

pub const Particle = struct {
    x: Vec3,
    v: Vec3,
    c: Mat3, // APIC affine velocity field C_p
    f: Mat3, // Deformation gradient F_p
    jp: f32, // Plastic hardening determinant (snow/mud) or integrity (fracturing solid)
    mass: f32,
    vol0: f32,
    mat: MaterialKind,
};

pub const StepStats = struct {
    active_grid_nodes: u32,
    kinetic_energy: f64,
    mean_jp: f64,
};

/// Execute one complete quadratic B-spline MLS-MPM substep (P2G -> Grid Update -> G2P).
pub fn substep(particles: []Particle, grid: *Grid, dt: f32) StepStats {
    grid.clear();

    const stress_coeff = -dt * 4.0 * INV_DX * INV_DX;
    const apic_coeff = 4.0 * INV_DX * INV_DX;
    const min_pos: f32 = 2.5 * DX;
    const max_pos: f32 = (@as(f32, @floatFromInt(GRID_N)) - 3.5) * DX;

    // 1. P2G: Constitutive stress evaluation + fused MLS-MPM affine momentum scatter
    for (particles) |*p| {
        const res = constitutive.evaluateStress(p.mat, p.f, p.jp);
        p.f = res.f_new;
        p.jp = res.jp_new;

        // Affine momentum matrix: Q = -dt * 4 * inv_dx^2 * vol0 * tau + mass * C
        const s_scale = stress_coeff * p.vol0;
        const m_p = p.mass;
        var q: [9]f32 = undefined;
        inline for (0..9) |k| {
            q[k] = s_scale * res.kirchhoff.m[k] + m_p * p.c.m[k];
        }

        const gx = p.x.x * INV_DX;
        const gy = p.x.y * INV_DX;
        const gz = p.x.z * INV_DX;

        const base_x: isize = @intFromFloat(gx - 0.5);
        const base_y: isize = @intFromFloat(gy - 0.5);
        const base_z: isize = @intFromFloat(gz - 0.5);

        const fx = gx - @as(f32, @floatFromInt(base_x));
        const fy = gy - @as(f32, @floatFromInt(base_y));
        const fz = gz - @as(f32, @floatFromInt(base_z));

        const wx = grid_mod.quadBSplineWeights(fx);
        const wy = grid_mod.quadBSplineWeights(fy);
        const wz = grid_mod.quadBSplineWeights(fz);

        const bx: usize = @intCast(std.math.clamp(base_x, 0, @as(isize, GRID_N) - 3));
        const by: usize = @intCast(std.math.clamp(base_y, 0, @as(isize, GRID_N) - 3));
        const bz: usize = @intCast(std.math.clamp(base_z, 0, @as(isize, GRID_N) - 3));

        const mvx = m_p * p.v.x;
        const mvy = m_p * p.v.y;
        const mvz = m_p * p.v.z;

        inline for (0..3) |ox| {
            const dx_x = (@as(f32, @floatFromInt(ox)) - fx) * DX;
            const qx0 = mvx + q[0] * dx_x;
            const qy0 = mvy + q[3] * dx_x;
            const qz0 = mvz + q[6] * dx_x;
            const ix = bx + ox;

            inline for (0..3) |oy| {
                const dx_y = (@as(f32, @floatFromInt(oy)) - fy) * DX;
                const qx1 = qx0 + q[1] * dx_y;
                const qy1 = qy0 + q[4] * dx_y;
                const qz1 = qz0 + q[7] * dx_y;
                const wxy = wx[ox] * wy[oy];
                const row_base = ((ix * GRID_N) + (by + oy)) * GRID_N + bz;

                inline for (0..3) |oz| {
                    const dx_z = (@as(f32, @floatFromInt(oz)) - fz) * DX;
                    const w = wxy * wz[oz];
                    const contrib = GridNode{
                        w * (qx1 + q[2] * dx_z),
                        w * (qy1 + q[5] * dx_z),
                        w * (qz1 + q[8] * dx_z),
                        w * m_p,
                    };
                    grid.nodes[row_base + oz] += contrib;
                }
            }
        }
    }

    // 2. Grid velocity normalization, gravity, and boundary/collider impulses
    const active_nodes = grid.update(dt, -9.81);

    // 3. G2P: Gather velocity + APIC affine gradient C_p, advect x_p, update F_p
    var kin_energy: f64 = 0.0;
    var jp_sum: f64 = 0.0;

    for (particles) |*p| {
        const gx = p.x.x * INV_DX;
        const gy = p.x.y * INV_DX;
        const gz = p.x.z * INV_DX;

        const base_x: isize = @intFromFloat(gx - 0.5);
        const base_y: isize = @intFromFloat(gy - 0.5);
        const base_z: isize = @intFromFloat(gz - 0.5);

        const fx = gx - @as(f32, @floatFromInt(base_x));
        const fy = gy - @as(f32, @floatFromInt(base_y));
        const fz = gz - @as(f32, @floatFromInt(base_z));

        const wx = grid_mod.quadBSplineWeights(fx);
        const wy = grid_mod.quadBSplineWeights(fy);
        const wz = grid_mod.quadBSplineWeights(fz);

        const bx: usize = @intCast(std.math.clamp(base_x, 0, @as(isize, GRID_N) - 3));
        const by: usize = @intCast(std.math.clamp(base_y, 0, @as(isize, GRID_N) - 3));
        const bz: usize = @intCast(std.math.clamp(base_z, 0, @as(isize, GRID_N) - 3));

        var vx: f32 = 0.0;
        var vy: f32 = 0.0;
        var vz: f32 = 0.0;
        var c_mat: [9]f32 = @splat(0.0);

        inline for (0..3) |ox| {
            const dx_x = (@as(f32, @floatFromInt(ox)) - fx) * DX;
            const ix = bx + ox;
            inline for (0..3) |oy| {
                const dx_y = (@as(f32, @floatFromInt(oy)) - fy) * DX;
                const wxy = wx[ox] * wy[oy];
                const row_base = ((ix * GRID_N) + (by + oy)) * GRID_N + bz;
                inline for (0..3) |oz| {
                    const dx_z = (@as(f32, @floatFromInt(oz)) - fz) * DX;
                    const w = wxy * wz[oz];
                    const gv = grid.nodes[row_base + oz];
                    const wvx = w * gv[0];
                    const wvy = w * gv[1];
                    const wvz = w * gv[2];

                    vx += wvx;
                    vy += wvy;
                    vz += wvz;

                    c_mat[0] += wvx * dx_x;
                    c_mat[1] += wvx * dx_y;
                    c_mat[2] += wvx * dx_z;
                    c_mat[3] += wvy * dx_x;
                    c_mat[4] += wvy * dx_y;
                    c_mat[5] += wvy * dx_z;
                    c_mat[6] += wvz * dx_x;
                    c_mat[7] += wvz * dx_y;
                    c_mat[8] += wvz * dx_z;
                }
            }
        }

        p.v = Vec3.init(vx, vy, vz);
        inline for (0..9) |k| {
            p.c.m[k] = apic_coeff * c_mat[k];
        }

        // Advect position clamped safely inside domain
        p.x.x = std.math.clamp(p.x.x + dt * vx, min_pos, max_pos);
        p.x.y = std.math.clamp(p.x.y + dt * vy, min_pos, max_pos);
        p.x.z = std.math.clamp(p.x.z + dt * vz, min_pos, max_pos);

        // Update deformation gradient F <- (I + dt * C) * F
        var inc = Mat3{ .m = .{
            1.0 + dt * p.c.m[0], dt * p.c.m[1],       dt * p.c.m[2],
            dt * p.c.m[3],       1.0 + dt * p.c.m[4], dt * p.c.m[5],
            dt * p.c.m[6],       dt * p.c.m[7],       1.0 + dt * p.c.m[8],
        } };
        p.f = inc.mul(p.f);

        kin_energy += 0.5 * @as(f64, p.mass) * @as(f64, vx * vx + vy * vy + vz * vz);
        jp_sum += @as(f64, p.jp);
    }

    return .{
        .active_grid_nodes = active_nodes,
        .kinetic_energy = kin_energy,
        .mean_jp = jp_sum / @as(f64, @floatFromInt(particles.len)),
    };
}
