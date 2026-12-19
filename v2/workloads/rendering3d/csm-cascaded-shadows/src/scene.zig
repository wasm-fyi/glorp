const std = @import("std");
const m = @import("math3d.zig");
const Vec3 = m.Vec3;

pub const Triangle = struct {
    v0: Vec3,
    v1: Vec3,
    v2: Vec3,
    normal: Vec3,
    albedo: Vec3,
};

pub const Scene = struct {
    tris: []Triangle,

    pub fn build(allocator: std.mem.Allocator) !Scene {
        var list: std.ArrayListUnmanaged(Triangle) = .empty;

        // Ground terrain slabs spanning z = +4 .. -145m
        const gx: usize = 12;
        const gz: usize = 16;
        const x0: f32 = -42.0;
        const x1: f32 = 42.0;
        const z0: f32 = 4.0;
        const z1: f32 = -140.0;
        for (0..gz) |iz| {
            const fz0 = z0 + (z1 - z0) * (@as(f32, @floatFromInt(iz)) / @as(f32, @floatFromInt(gz)));
            const fz1 = z0 + (z1 - z0) * (@as(f32, @floatFromInt(iz + 1)) / @as(f32, @floatFromInt(gz)));
            for (0..gx) |ix| {
                const fx0 = x0 + (x1 - x0) * (@as(f32, @floatFromInt(ix)) / @as(f32, @floatFromInt(gx)));
                const fx1 = x0 + (x1 - x0) * (@as(f32, @floatFromInt(ix + 1)) / @as(f32, @floatFromInt(gx)));
                const h00 = terrainH(fx0, fz0);
                const h10 = terrainH(fx1, fz0);
                const h01 = terrainH(fx0, fz1);
                const h11 = terrainH(fx1, fz1);
                const p00 = Vec3.new(fx0, h00, fz0);
                const p10 = Vec3.new(fx1, h10, fz0);
                const p01 = Vec3.new(fx0, h01, fz1);
                const p11 = Vec3.new(fx1, h11, fz1);
                const chk: f32 = if (((ix + iz) & 1) == 0) 0.52 else 0.44;
                const alb = Vec3.new(chk * 0.92, chk * 1.02, chk * 0.85);
                try pushTri(allocator, &list, p00, p10, p11, alb);
                try pushTri(allocator, &list, p00, p11, p01, alb);
            }
        }

        // Architectural monoliths & watchtowers across all 4 cascade distance ranges
        const TowerSpec = struct { cx: f32, cz: f32, hw: f32, hh: f32, hd: f32, alb: Vec3 };
        const towers = [_]TowerSpec{
            .{ .cx = -1.6, .cz = -3.8, .hw = 0.55, .hh = 2.2, .hd = 0.55, .alb = Vec3.new(0.82, 0.45, 0.36) },
            .{ .cx = 1.9, .cz = -5.2, .hw = 0.65, .hh = 2.8, .hd = 0.65, .alb = Vec3.new(0.75, 0.72, 0.68) },
            .{ .cx = -4.2, .cz = -11.5, .hw = 1.1, .hh = 4.2, .hd = 1.1, .alb = Vec3.new(0.68, 0.72, 0.78) },
            .{ .cx = 3.8, .cz = -14.0, .hw = 1.2, .hh = 4.8, .hd = 1.0, .alb = Vec3.new(0.84, 0.76, 0.52) },
            .{ .cx = -0.5, .cz = -22.0, .hw = 2.6, .hh = 0.5, .hd = 1.1, .alb = Vec3.new(0.64, 0.60, 0.56) }, // bridge
            .{ .cx = -7.5, .cz = -28.0, .hw = 1.8, .hh = 7.5, .hd = 1.8, .alb = Vec3.new(0.72, 0.68, 0.64) },
            .{ .cx = 6.5, .cz = -34.0, .hw = 2.0, .hh = 8.2, .hd = 1.6, .alb = Vec3.new(0.54, 0.66, 0.76) },
            .{ .cx = -2.2, .cz = -48.0, .hw = 2.4, .hh = 9.5, .hd = 2.4, .alb = Vec3.new(0.78, 0.64, 0.54) },
            .{ .cx = 11.0, .cz = -62.0, .hw = 3.0, .hh = 12.0, .hd = 3.0, .alb = Vec3.new(0.70, 0.72, 0.74) },
            .{ .cx = -12.0, .cz = -78.0, .hw = 3.5, .hh = 14.0, .hd = 3.2, .alb = Vec3.new(0.66, 0.64, 0.60) },
            .{ .cx = 2.5, .cz = -96.0, .hw = 4.0, .hh = 16.0, .hd = 3.6, .alb = Vec3.new(0.76, 0.70, 0.62) },
            .{ .cx = -6.0, .cz = -118.0, .hw = 4.5, .hh = 18.0, .hd = 4.0, .alb = Vec3.new(0.68, 0.72, 0.78) },
        };

        for (towers) |t| {
            const base_y = terrainH(t.cx, t.cz) - 0.3;
            const cy = if (t.hh < 1.0) base_y + 3.2 else base_y + t.hh;
            try addBox(allocator, &list, Vec3.new(t.cx, cy, t.cz), Vec3.new(t.hw, t.hh, t.hd), t.alb);
        }

        // Elevated spheres in near/mid cascades
        try addOctaSphere(allocator, &list, Vec3.new(0.2, 1.5, -4.4), 0.72, Vec3.new(0.32, 0.74, 0.86));
        try addOctaSphere(allocator, &list, Vec3.new(-2.4, 2.3, -10.2), 1.05, Vec3.new(0.90, 0.68, 0.28));
        try addOctaSphere(allocator, &list, Vec3.new(2.2, 3.1, -24.0), 1.45, Vec3.new(0.82, 0.38, 0.42));

        return .{ .tris = try list.toOwnedSlice(allocator) };
    }
};

pub fn terrainH(x: f32, z: f32) f32 {
    return 0.35 * @sin(x * 0.18) * @cos(z * 0.14) - 0.01 * z;
}

fn pushTri(
    allocator: std.mem.Allocator,
    list: *std.ArrayListUnmanaged(Triangle),
    v0: Vec3,
    v1: Vec3,
    v2: Vec3,
    alb: Vec3,
) !void {
    const e1 = Vec3.sub(v1, v0);
    const e2 = Vec3.sub(v2, v0);
    const n = Vec3.cross(e1, e2).norm();
    try list.append(allocator, .{ .v0 = v0, .v1 = v1, .v2 = v2, .normal = n, .albedo = alb });
}

fn addBox(
    allocator: std.mem.Allocator,
    list: *std.ArrayListUnmanaged(Triangle),
    c: Vec3,
    h: Vec3,
    alb: Vec3,
) !void {
    const v = [8]Vec3{
        Vec3.new(c.x - h.x, c.y - h.y, c.z - h.z),
        Vec3.new(c.x + h.x, c.y - h.y, c.z - h.z),
        Vec3.new(c.x + h.x, c.y + h.y, c.z - h.z),
        Vec3.new(c.x - h.x, c.y + h.y, c.z - h.z),
        Vec3.new(c.x - h.x, c.y - h.y, c.z + h.z),
        Vec3.new(c.x + h.x, c.y - h.y, c.z + h.z),
        Vec3.new(c.x + h.x, c.y + h.y, c.z + h.z),
        Vec3.new(c.x - h.x, c.y + h.y, c.z + h.z),
    };
    const faces = [12][3]usize{
        .{ 0, 2, 1 }, .{ 0, 3, 2 },
        .{ 4, 5, 6 }, .{ 4, 6, 7 },
        .{ 0, 1, 5 }, .{ 0, 5, 4 },
        .{ 3, 7, 6 }, .{ 3, 6, 2 },
        .{ 0, 4, 7 }, .{ 0, 7, 3 },
        .{ 1, 2, 6 }, .{ 1, 6, 5 },
    };
    for (faces) |f| {
        try pushTri(allocator, list, v[f[0]], v[f[1]], v[f[2]], alb);
    }
}

fn addOctaSphere(
    allocator: std.mem.Allocator,
    list: *std.ArrayListUnmanaged(Triangle),
    c: Vec3,
    r: f32,
    alb: Vec3,
) !void {
    const stacks: usize = 8;
    const slices: usize = 12;
    for (0..stacks) |i| {
        const p0 = (@as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(stacks))) * std.math.pi;
        const p1 = (@as(f32, @floatFromInt(i + 1)) / @as(f32, @floatFromInt(stacks))) * std.math.pi;
        for (0..slices) |j| {
            const t0 = (@as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(slices))) * 2.0 * std.math.pi;
            const t1 = (@as(f32, @floatFromInt(j + 1)) / @as(f32, @floatFromInt(slices))) * 2.0 * std.math.pi;
            const a = spherePt(c, r, p0, t0);
            const b = spherePt(c, r, p1, t0);
            const d = spherePt(c, r, p1, t1);
            const e = spherePt(c, r, p0, t1);
            if (i != 0) try pushTri(allocator, list, a, b, e, alb);
            if (i != stacks - 1) try pushTri(allocator, list, b, d, e, alb);
        }
    }
}

fn spherePt(c: Vec3, r: f32, phi: f32, theta: f32) Vec3 {
    const sp = @sin(phi);
    return Vec3.new(
        c.x + r * sp * @cos(theta),
        c.y + r * @cos(phi),
        c.z + r * sp * @sin(theta),
    );
}
