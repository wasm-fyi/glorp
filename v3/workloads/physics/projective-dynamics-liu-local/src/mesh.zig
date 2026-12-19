const std = @import("std");
const svd3 = @import("svd3.zig");

const Mat3 = svd3.Mat3;
pub const Vec4d = @Vector(4, f64);

pub const TetElement = struct {
    v: [4]u32,
    dm_inv: Mat3,
    /// Discrete gradient operator G (4 rows x 3 cols):
    /// Row 0 = -(row1 + row2 + row3), Rows 1..3 = rows of Dm^{-T} = columns of Dm^{-1}
    /// Such that F^T = G^T * X_e, and element stiffness contribution is w_e * G * G^T
    grad: [4][3]f64,
    rest_vol: f64,
    weight: f64,
};

pub const TetMesh = struct {
    nx: usize,
    ny: usize,
    nz: usize,
    num_verts: usize,
    num_tets: usize,
    /// 4-wide SIMD positions [x, y, z, 0] for cache-friendly local & global steps
    rest_pos: []Vec4d,
    pos: []Vec4d,
    vel: []Vec4d,
    mass: []f64,
    pinned: []bool,
    tets: []TetElement,

    pub fn createCantileverBeam(
        allocator: std.mem.Allocator,
        nx: usize,
        ny: usize,
        nz: usize,
        lx: f64,
        ly: f64,
        lz: f64,
        density: f64,
        stiffness_mu: f64,
    ) !TetMesh {
        const num_verts = nx * ny * nz;
        const num_cells = (nx - 1) * (ny - 1) * (nz - 1);
        const num_tets = num_cells * 5;

        const rest_pos = try allocator.alloc(Vec4d, num_verts);
        const pos = try allocator.alloc(Vec4d, num_verts);
        const vel = try allocator.alloc(Vec4d, num_verts);
        const mass = try allocator.alloc(f64, num_verts);
        const pinned = try allocator.alloc(bool, num_verts);
        const tets = try allocator.alloc(TetElement, num_tets);

        @memset(mass, 0.0);

        const dx = lx / @as(f64, @floatFromInt(nx - 1));
        const dy = ly / @as(f64, @floatFromInt(ny - 1));
        const dz = lz / @as(f64, @floatFromInt(nz - 1));

        for (0..nz) |iz| {
            for (0..ny) |iy| {
                for (0..nx) |ix| {
                    const idx = (iz * ny + iy) * nx + ix;
                    const px = @as(f64, @floatFromInt(ix)) * dx;
                    const py = (@as(f64, @floatFromInt(iy)) - 0.5 * @as(f64, @floatFromInt(ny - 1))) * dy;
                    const pz = (@as(f64, @floatFromInt(iz)) - 0.5 * @as(f64, @floatFromInt(nz - 1))) * dz;
                    const p = Vec4d{ px, py, pz, 0.0 };
                    rest_pos[idx] = p;
                    pos[idx] = p;
                    vel[idx] = Vec4d{ 0.0, 0.0, 0.0, 0.0 };
                    pinned[idx] = (ix == 0);
                }
            }
        }

        // Conforming 5-tetrahedra decomposition per hexahedral cell with alternating parity
        var t_idx: usize = 0;
        for (0..nz - 1) |iz| {
            for (0..ny - 1) |iy| {
                for (0..nx - 1) |ix| {
                    const v000: u32 = @intCast((iz * ny + iy) * nx + ix);
                    const v100: u32 = @intCast((iz * ny + iy) * nx + (ix + 1));
                    const v010: u32 = @intCast((iz * ny + (iy + 1)) * nx + ix);
                    const v110: u32 = @intCast((iz * ny + (iy + 1)) * nx + (ix + 1));
                    const v001: u32 = @intCast(((iz + 1) * ny + iy) * nx + ix);
                    const v101: u32 = @intCast(((iz + 1) * ny + iy) * nx + (ix + 1));
                    const v011: u32 = @intCast(((iz + 1) * ny + (iy + 1)) * nx + ix);
                    const v111: u32 = @intCast(((iz + 1) * ny + (iy + 1)) * nx + (ix + 1));

                    const parity = (ix + iy + iz) & 1;
                    const cell_tets: [5][4]u32 = if (parity == 0) .{
                        .{ v000, v100, v110, v101 },
                        .{ v000, v110, v010, v011 },
                        .{ v000, v001, v101, v011 },
                        .{ v111, v110, v101, v011 },
                        .{ v000, v110, v101, v011 },
                    } else .{
                        .{ v100, v110, v010, v111 },
                        .{ v000, v100, v010, v001 },
                        .{ v100, v101, v001, v111 },
                        .{ v010, v001, v011, v111 },
                        .{ v100, v010, v001, v111 },
                    };

                    for (cell_tets) |tet_v| {
                        var tv = tet_v;
                        var dm = buildEdgeMatrix(rest_pos, tv);
                        if (dm.det() < 0.0) {
                            const tmp = tv[2];
                            tv[2] = tv[3];
                            tv[3] = tmp;
                            dm = buildEdgeMatrix(rest_pos, tv);
                        }
                        const vol = dm.det() / 6.0;
                        const dm_inv = dm.invert();

                        // Discrete gradient G_e (4x3):
                        // For X_e = [p0, p1, p2, p3]^T, Ds = [p1-p0, p2-p0, p3-p0]
                        // F = Ds * Dm_inv => F_{a,b} = sum_{k=1..3} (p_k[a] - p_0[a]) * Dm_inv[k-1, b]
                        // Thus grad[k][b] = Dm_inv.get(k-1, b) for k=1..3, and grad[0][b] = -sum(grad[1..3][b])
                        var grad: [4][3]f64 = undefined;
                        inline for (0..3) |col| {
                            const g1 = dm_inv.get(0, col);
                            const g2 = dm_inv.get(1, col);
                            const g3 = dm_inv.get(2, col);
                            grad[0][col] = -(g1 + g2 + g3);
                            grad[1][col] = g1;
                            grad[2][col] = g2;
                            grad[3][col] = g3;
                        }

                        tets[t_idx] = .{
                            .v = tv,
                            .dm_inv = dm_inv,
                            .grad = grad,
                            .rest_vol = vol,
                            .weight = stiffness_mu * vol,
                        };
                        t_idx += 1;

                        const vm = 0.25 * density * vol;
                        inline for (0..4) |k| {
                            mass[tv[k]] += vm;
                        }
                    }
                }
            }
        }

        return .{
            .nx = nx,
            .ny = ny,
            .nz = nz,
            .num_verts = num_verts,
            .num_tets = num_tets,
            .rest_pos = rest_pos,
            .pos = pos,
            .vel = vel,
            .mass = mass,
            .pinned = pinned,
            .tets = tets,
        };
    }

    pub inline fn buildEdgeMatrix(positions: []const Vec4d, v: [4]u32) Mat3 {
        const p0 = positions[v[0]];
        const e1 = positions[v[1]] - p0;
        const e2 = positions[v[2]] - p0;
        const e3 = positions[v[3]] - p0;
        return .{ .c = .{
            .{ e1[0], e1[1], e1[2] },
            .{ e2[0], e2[1], e2[2] },
            .{ e3[0], e3[1], e3[2] },
        } };
    }
};
