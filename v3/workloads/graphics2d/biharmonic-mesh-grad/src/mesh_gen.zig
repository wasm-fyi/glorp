const std = @import("std");

pub const Vec2 = struct {
    x: f64,
    y: f64,
};

pub const Tri = struct {
    v: [3]u32,
};

pub const GradDomain = struct {
    id: u32,
    verts: []Vec2,
    tris: []Tri,
    pin_mask: []u8,
    pin_values: [][4]f64, // R, G, B, Height
};

/// Generates 3 triangulated 2D vector gradient domains with interior & boundary color/height handles:
///   0: Star-warped concentric polar manifold (radial mesh)
///   1: Curved airfoil / ribbon domain (curvilinear grid)
///   2: Multi-lobe petal emblem (polar + harmonic boundary)
pub fn buildDomain(alloc: std.mem.Allocator, domain_id: u32) !GradDomain {
    if (domain_id == 0) {
        const rings: usize = 9;
        const sectors: usize = 24;
        const num_verts = 1 + rings * sectors;
        const num_tris = sectors + (rings - 1) * sectors * 2;

        const verts = try alloc.alloc(Vec2, num_verts);
        const tris = try alloc.alloc(Tri, num_tris);
        const pin_mask = try alloc.alloc(u8, num_verts);
        const pin_values = try alloc.alloc([4]f64, num_verts);
        @memset(pin_mask, 0);
        @memset(pin_values, .{ 0.0, 0.0, 0.0, 0.0 });

        verts[0] = .{ .x = 0.0, .y = 0.0 };
        pin_mask[0] = 1;
        pin_values[0] = .{ 0.98, 0.88, 0.22, 1.0 };

        for (0..rings) |r_idx| {
            const rf = @as(f64, @floatFromInt(r_idx + 1)) / @as(f64, @floatFromInt(rings));
            for (0..sectors) |s_idx| {
                const ang = (@as(f64, @floatFromInt(s_idx)) * 2.0 * std.math.pi) / @as(f64, @floatFromInt(sectors));
                const star = 1.0 + 0.22 * rf * @cos(5.0 * ang);
                const rad = 80.0 * rf * star;
                const vid = 1 + r_idx * sectors + s_idx;
                verts[vid] = .{ .x = rad * @cos(ang), .y = rad * @sin(ang) };

                if (r_idx == rings - 1) {
                    pin_mask[vid] = 1;
                    pin_values[vid] = .{
                        0.15 + 0.35 * (0.5 + 0.5 * @cos(ang)),
                        0.25 + 0.45 * (0.5 + 0.5 * @sin(2.0 * ang)),
                        0.75 + 0.20 * (0.5 + 0.5 * @cos(3.0 * ang)),
                        0.05,
                    };
                } else if (r_idx == 4 and (s_idx % 6 == 0)) {
                    pin_mask[vid] = 1;
                    pin_values[vid] = .{ 0.92, 0.22, 0.48, 0.65 };
                }
            }
        }

        var ti: usize = 0;
        for (0..sectors) |s| {
            const s_next = (s + 1) % sectors;
            tris[ti] = .{ .v = .{ 0, @intCast(1 + s), @intCast(1 + s_next) } };
            ti += 1;
        }
        for (0..rings - 1) |r| {
            for (0..sectors) |s| {
                const s_next = (s + 1) % sectors;
                const a: u32 = @intCast(1 + r * sectors + s);
                const b: u32 = @intCast(1 + r * sectors + s_next);
                const c: u32 = @intCast(1 + (r + 1) * sectors + s);
                const d: u32 = @intCast(1 + (r + 1) * sectors + s_next);
                tris[ti] = .{ .v = .{ a, c, d } };
                tris[ti + 1] = .{ .v = .{ a, d, b } };
                ti += 2;
            }
        }

        return .{ .id = domain_id, .verts = verts, .tris = tris, .pin_mask = pin_mask, .pin_values = pin_values };
    } else if (domain_id == 1) {
        // Curvilinear swept airfoil / ribbon grid (nx = 18, ny = 10)
        const nx: usize = 18;
        const ny: usize = 10;
        const num_verts = nx * ny;
        const num_tris = (nx - 1) * (ny - 1) * 2;

        const verts = try alloc.alloc(Vec2, num_verts);
        const tris = try alloc.alloc(Tri, num_tris);
        const pin_mask = try alloc.alloc(u8, num_verts);
        const pin_values = try alloc.alloc([4]f64, num_verts);
        @memset(pin_mask, 0);
        @memset(pin_values, .{ 0.0, 0.0, 0.0, 0.0 });

        for (0..ny) |iy| {
            const v = @as(f64, @floatFromInt(iy)) / @as(f64, @floatFromInt(ny - 1));
            for (0..nx) |ix| {
                const u = @as(f64, @floatFromInt(ix)) / @as(f64, @floatFromInt(nx - 1));
                const camber = 18.0 * @sin(u * std.math.pi);
                const thickness = 14.0 + 18.0 * @sin(u * std.math.pi * 0.85 + 0.25);
                const x = (u - 0.5) * 160.0 + 8.0 * (v - 0.5) * @cos(u * 2.4);
                const y = camber + (v - 0.5) * thickness;
                const vid = iy * nx + ix;
                verts[vid] = .{ .x = x, .y = y };

                if (iy == 0 or iy == ny - 1 or ix == 0 or ix == nx - 1) {
                    pin_mask[vid] = 1;
                    pin_values[vid] = .{
                        0.12 + 0.72 * u,
                        0.28 + 0.55 * v,
                        0.82 - 0.45 * u,
                        0.15 + 0.25 * @sin(u * std.math.pi),
                    };
                } else if (iy == 5 and (ix == 5 or ix == 12)) {
                    pin_mask[vid] = 1;
                    pin_values[vid] = if (ix == 5)
                        .{ 0.96, 0.74, 0.16, 0.95 }
                    else
                        .{ 0.18, 0.92, 0.68, 0.85 };
                }
            }
        }

        var ti: usize = 0;
        for (0..ny - 1) |iy| {
            for (0..nx - 1) |ix| {
                const a: u32 = @intCast(iy * nx + ix);
                const b: u32 = @intCast(iy * nx + ix + 1);
                const c: u32 = @intCast((iy + 1) * nx + ix);
                const d: u32 = @intCast((iy + 1) * nx + ix + 1);
                if (((ix + iy) & 1) == 0) {
                    tris[ti] = .{ .v = .{ a, b, d } };
                    tris[ti + 1] = .{ .v = .{ a, d, c } };
                } else {
                    tris[ti] = .{ .v = .{ a, b, c } };
                    tris[ti + 1] = .{ .v = .{ b, d, c } };
                }
                ti += 2;
            }
        }

        return .{ .id = domain_id, .verts = verts, .tris = tris, .pin_mask = pin_mask, .pin_values = pin_values };
    } else {
        // Multi-lobe petal emblem (8 rings x 24 sectors)
        const rings: usize = 8;
        const sectors: usize = 24;
        const num_verts = 1 + rings * sectors;
        const num_tris = sectors + (rings - 1) * sectors * 2;

        const verts = try alloc.alloc(Vec2, num_verts);
        const tris = try alloc.alloc(Tri, num_tris);
        const pin_mask = try alloc.alloc(u8, num_verts);
        const pin_values = try alloc.alloc([4]f64, num_verts);
        @memset(pin_mask, 0);
        @memset(pin_values, .{ 0.0, 0.0, 0.0, 0.0 });

        verts[0] = .{ .x = 0.0, .y = 0.0 };
        pin_mask[0] = 1;
        pin_values[0] = .{ 0.10, 0.15, 0.35, 0.25 };

        for (0..rings) |r_idx| {
            const rf = @as(f64, @floatFromInt(r_idx + 1)) / @as(f64, @floatFromInt(rings));
            for (0..sectors) |s_idx| {
                const ang = (@as(f64, @floatFromInt(s_idx)) * 2.0 * std.math.pi) / @as(f64, @floatFromInt(sectors));
                const petal = 1.0 + 0.28 * rf * @sin(4.0 * ang) + 0.12 * rf * @cos(8.0 * ang);
                const rad = 72.0 * rf * petal;
                const vid = 1 + r_idx * sectors + s_idx;
                verts[vid] = .{ .x = rad * @cos(ang), .y = rad * @sin(ang) };

                if (r_idx == rings - 1) {
                    pin_mask[vid] = 1;
                    pin_values[vid] = .{
                        0.55 + 0.40 * @cos(4.0 * ang),
                        0.32 + 0.35 * @sin(2.0 * ang),
                        0.72 - 0.30 * @cos(4.0 * ang),
                        0.40 + 0.35 * @sin(4.0 * ang),
                    };
                } else if (r_idx == 3 and (s_idx % 8 == 2)) {
                    pin_mask[vid] = 1;
                    pin_values[vid] = .{ 0.99, 0.95, 0.72, 1.0 };
                }
            }
        }

        var ti: usize = 0;
        for (0..sectors) |s| {
            const s_next = (s + 1) % sectors;
            tris[ti] = .{ .v = .{ 0, @intCast(1 + s), @intCast(1 + s_next) } };
            ti += 1;
        }
        for (0..rings - 1) |r| {
            for (0..sectors) |s| {
                const s_next = (s + 1) % sectors;
                const a: u32 = @intCast(1 + r * sectors + s);
                const b: u32 = @intCast(1 + r * sectors + s_next);
                const c: u32 = @intCast(1 + (r + 1) * sectors + s);
                const d: u32 = @intCast(1 + (r + 1) * sectors + s_next);
                tris[ti] = .{ .v = .{ a, c, d } };
                tris[ti + 1] = .{ .v = .{ a, d, b } };
                ti += 2;
            }
        }

        return .{ .id = domain_id, .verts = verts, .tris = tris, .pin_mask = pin_mask, .pin_values = pin_values };
    }
}
