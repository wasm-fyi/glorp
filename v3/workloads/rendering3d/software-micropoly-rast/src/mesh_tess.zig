const std = @import("std");
const m = @import("math3d.zig");

const Vec3 = m.Vec3;
const Vec2 = m.Vec2;

pub const Vertex = struct {
    pos: Vec3,
    normal: Vec3,
    uv: Vec2,
};

pub const MicropolyCluster = struct {
    vert_offset: u32,
    vert_count: u32,
    tri_offset: u32,
    tri_count: u32,
    material_id: u32,
};

pub const TessMesh = struct {
    verts: []Vertex,
    indices: []u32,
    clusters: []MicropolyCluster,
};

fn evalSculptedSurface(patch_id: u32, u: f32, v: f32) struct { pos: Vec3, norm: Vec3 } {
    const px: f32 = @as(f32, @floatFromInt(patch_id % 4)) - 1.5;
    const pz: f32 = @as(f32, @floatFromInt(patch_id / 4)) - 1.5;

    const x = (px + u) * 1.45;
    const z = (pz + v) * 1.45;
    const r = @sqrt(x * x + z * z);

    const h = 0.55 * @cos(r * 2.2) * @exp(-r * 0.22) +
        0.22 * @sin(x * 3.1) * @cos(z * 2.9) +
        0.10 * @sin(x * 7.0 + z * 5.0);

    const eps: f32 = 0.01;
    const hx = blk: {
        const xx = x + eps;
        const rr = @sqrt(xx * xx + z * z);
        break :blk 0.55 * @cos(rr * 2.2) * @exp(-rr * 0.22) +
            0.22 * @sin(xx * 3.1) * @cos(z * 2.9) +
            0.10 * @sin(xx * 7.0 + z * 5.0);
    };
    const hz = blk: {
        const zz = z + eps;
        const rr = @sqrt(x * x + zz * zz);
        break :blk 0.55 * @cos(rr * 2.2) * @exp(-rr * 0.22) +
            0.22 * @sin(x * 3.1) * @cos(zz * 2.9) +
            0.10 * @sin(x * 7.0 + zz * 5.0);
    };

    const dx = (hx - h) / eps;
    const dz = (hz - h) / eps;
    return .{
        .pos = Vec3.init(x, h, z),
        .norm = Vec3.init(-dx, 1.0, -dz).normalize(),
    };
}

/// Subdivide 16 parametric patches into 14x14 micro-grids (13x13x2 = 338 micropolys/patch).
pub fn buildMicropolyMesh(alloc: std.mem.Allocator) !TessMesh {
    const n_patches: u32 = 16;
    const grid_n: u32 = 14;
    const cells: u32 = grid_n - 1;
    const verts_per_patch = grid_n * grid_n;
    const tris_per_patch = cells * cells * 2;

    const verts = try alloc.alloc(Vertex, n_patches * verts_per_patch);
    const indices = try alloc.alloc(u32, n_patches * tris_per_patch * 3);
    const clusters = try alloc.alloc(MicropolyCluster, n_patches);

    for (0..n_patches) |pid_u| {
        const pid: u32 = @intCast(pid_u);
        const v_off = pid * verts_per_patch;
        const t_off = pid * tris_per_patch * 3;

        for (0..grid_n) |iy| {
            const v_f: f32 = @as(f32, @floatFromInt(iy)) / @as(f32, @floatFromInt(cells));
            for (0..grid_n) |ix| {
                const u_f: f32 = @as(f32, @floatFromInt(ix)) / @as(f32, @floatFromInt(cells));
                const s = evalSculptedSurface(pid, u_f, v_f);
                verts[v_off + @as(u32, @intCast(iy)) * grid_n + @as(u32, @intCast(ix))] = .{
                    .pos = s.pos,
                    .normal = s.norm,
                    .uv = Vec2.init(u_f * 2.0, v_f * 2.0),
                };
            }
        }

        var ti: u32 = 0;
        for (0..cells) |iy| {
            for (0..cells) |ix| {
                const row0 = @as(u32, @intCast(iy)) * grid_n + @as(u32, @intCast(ix));
                const row1 = row0 + grid_n;
                // CCW winding for upward-facing surface
                indices[t_off + ti * 3 + 0] = row0;
                indices[t_off + ti * 3 + 1] = row1;
                indices[t_off + ti * 3 + 2] = row0 + 1;
                ti += 1;

                indices[t_off + ti * 3 + 0] = row0 + 1;
                indices[t_off + ti * 3 + 1] = row1;
                indices[t_off + ti * 3 + 2] = row1 + 1;
                ti += 1;
            }
        }

        clusters[pid] = .{
            .vert_offset = v_off,
            .vert_count = verts_per_patch,
            .tri_offset = t_off,
            .tri_count = tris_per_patch,
            .material_id = pid % 3,
        };
    }

    return .{
        .verts = verts,
        .indices = indices,
        .clusters = clusters,
    };
}
