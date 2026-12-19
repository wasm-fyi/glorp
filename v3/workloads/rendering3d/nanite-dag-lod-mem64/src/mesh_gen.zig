const std = @import("std");
const m = @import("math3d.zig");
const Vec3 = m.Vec3;

pub const MeshVertex = struct {
    pos: Vec3,
    normal: Vec3,
    color: Vec3,
};

pub const BaseMesh = struct {
    verts: []MeshVertex,
    indices: []u32, // 3 * tri_count
    tri_count: u32,
};

fn ridgeHeight(x: f32, z: f32) f32 {
    const r = @sqrt(x * x + z * z);
    // Sculpted mountain caldera with sharp ridges, terraces, and central citadel spire
    const spire = 1.65 * @exp(-r * r * 1.45);
    const crater = 0.72 * @exp(-(r - 1.35) * (r - 1.35) * 2.8);
    const wave1 = 0.24 * @sin(x * 2.6 + 0.4 * @cos(z * 2.2)) * @cos(z * 2.4);
    const wave2 = 0.11 * (1.0 - @abs(@sin(x * 5.2 - z * 4.4)));
    const terrace = 0.06 * @sin((spire + crater) * 14.0);
    const falloff = std.math.clamp(1.0 - (r * 0.36), 0.0, 1.0);
    return (spire + crater + wave1 + wave2 + terrace) * falloff;
}

// Generate a high-detail 64x64 grid sculpted caldera-citadel mesh (8,192 triangles)
pub fn generateSculptedMesh(alloc: std.mem.Allocator) !BaseMesh {
    const grid_n: u32 = 64; // 65x65 = 4,225 vertices, 64*64*2 = 8,192 triangles
    const stride: u32 = grid_n + 1;
    const vert_count: u32 = stride * stride;
    const tri_count: u32 = grid_n * grid_n * 2;

    const verts = try alloc.alloc(MeshVertex, vert_count);
    const indices = try alloc.alloc(u32, tri_count * 3);

    const half_extent: f32 = 2.6;
    const eps: f32 = 0.015;

    for (0..stride) |iz_u| {
        const iz: u32 = @intCast(iz_u);
        const vz = @as(f32, @floatFromInt(iz)) / @as(f32, @floatFromInt(grid_n));
        const z = (vz * 2.0 - 1.0) * half_extent;
        for (0..stride) |ix_u| {
            const ix: u32 = @intCast(ix_u);
            const ux = @as(f32, @floatFromInt(ix)) / @as(f32, @floatFromInt(grid_n));
            const x = (ux * 2.0 - 1.0) * half_extent;

            const h = ridgeHeight(x, z);
            const hx = (ridgeHeight(x + eps, z) - ridgeHeight(x - eps, z)) / (2.0 * eps);
            const hz = (ridgeHeight(x, z + eps) - ridgeHeight(x, z - eps)) / (2.0 * eps);
            const n = Vec3.init(-hx, 1.0, -hz).normalize();

            // Elevation + slope procedural rock/snow/copper-citadel albedo
            const slope = 1.0 - std.math.clamp(n.y, 0.0, 1.0);
            const r = @sqrt(x * x + z * z);
            const col = if (r < 0.65 and h > 0.75)
                Vec3.init(0.84, 0.62, 0.34) // gilded spire
            else if (h > 0.62)
                Vec3.init(0.82, 0.85, 0.90) // alpine ridge snow
            else if (slope > 0.28)
                Vec3.init(0.46, 0.42, 0.39) // steep basalt cliff
            else
                Vec3.init(0.32 + 0.25 * h, 0.48 + 0.14 * h, 0.30 + 0.08 * h);

            verts[iz * stride + ix] = .{
                .pos = Vec3.init(x, h, z),
                .normal = n,
                .color = col,
            };
        }
    }

    var cursor: usize = 0;
    for (0..grid_n) |iz_u| {
        const iz: u32 = @intCast(iz_u);
        for (0..grid_n) |ix_u| {
            const ix: u32 = @intCast(ix_u);
            const a = iz * stride + ix;
            const b = a + 1;
            const c = a + stride;
            const d = c + 1;
            // Alternate diagonal for isotropic triangle fan distribution
            if (((ix + iz) & 1) == 0) {
                indices[cursor + 0] = a;
                indices[cursor + 1] = c;
                indices[cursor + 2] = b;
                indices[cursor + 3] = b;
                indices[cursor + 4] = c;
                indices[cursor + 5] = d;
            } else {
                indices[cursor + 0] = a;
                indices[cursor + 1] = c;
                indices[cursor + 2] = d;
                indices[cursor + 3] = a;
                indices[cursor + 4] = d;
                indices[cursor + 5] = b;
            }
            cursor += 6;
        }
    }

    return .{
        .verts = verts,
        .indices = indices,
        .tri_count = tri_count,
    };
}
