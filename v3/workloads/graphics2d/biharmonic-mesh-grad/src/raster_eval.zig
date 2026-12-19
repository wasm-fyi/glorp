const std = @import("std");
const mg = @import("mesh_gen.zig");

pub const RasterStats = struct {
    covered_pixels: u32,
    mean_luminance: f64,
    smoothness_tv: f64,
    pixel_hash: u64,
};

inline fn edgeFn(a: mg.Vec2, b: mg.Vec2, px: f64, py: f64) f64 {
    return (b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x);
}

/// Evaluates the C1 biharmonic vector gradient onto a 48x48 supersampled tile via barycentric interpolation
pub fn rasterizeDomain(
    alloc: std.mem.Allocator,
    dom: mg.GradDomain,
    rgba: []const @Vector(4, f32),
) !RasterStats {
    const W: usize = 48;
    const H: usize = 48;
    const fb = try alloc.alloc(@Vector(4, f32), W * H);
    const cov = try alloc.alloc(u8, W * H);
    @memset(fb, @splat(0.0));
    @memset(cov, 0);

    var min_x: f64 = 1e9;
    var max_x: f64 = -1e9;
    var min_y: f64 = 1e9;
    var max_y: f64 = -1e9;
    for (dom.verts) |v| {
        if (v.x < min_x) min_x = v.x;
        if (v.x > max_x) max_x = v.x;
        if (v.y < min_y) min_y = v.y;
        if (v.y > max_y) max_y = v.y;
    }
    const span_x = @max(max_x - min_x, 1.0);
    const span_y = @max(max_y - min_y, 1.0);

    for (dom.tris) |tr| {
        const p0 = dom.verts[tr.v[0]];
        const p1 = dom.verts[tr.v[1]];
        const p2 = dom.verts[tr.v[2]];
        const area2 = edgeFn(p0, p1, p2.x, p2.y);
        if (@abs(area2) < 1e-10) continue;
        const inv_area2 = 1.0 / area2;

        const c0 = rgba[tr.v[0]];
        const c1 = rgba[tr.v[1]];
        const c2 = rgba[tr.v[2]];

        const tmin_x = @min(p0.x, @min(p1.x, p2.x));
        const tmax_x = @max(p0.x, @max(p1.x, p2.x));
        const tmin_y = @min(p0.y, @min(p1.y, p2.y));
        const tmax_y = @max(p0.y, @max(p1.y, p2.y));

        const ix0: usize = @intFromFloat(std.math.clamp(@floor(((tmin_x - min_x) / span_x) * @as(f64, W)), 0.0, @as(f64, W - 1)));
        const ix1: usize = @intFromFloat(std.math.clamp(@ceil(((tmax_x - min_x) / span_x) * @as(f64, W)), 0.0, @as(f64, W - 1)));
        const iy0: usize = @intFromFloat(std.math.clamp(@floor(((tmin_y - min_y) / span_y) * @as(f64, H)), 0.0, @as(f64, H - 1)));
        const iy1: usize = @intFromFloat(std.math.clamp(@ceil(((tmax_y - min_y) / span_y) * @as(f64, H)), 0.0, @as(f64, H - 1)));

        for (iy0..iy1 + 1) |py_i| {
            const py = min_y + ((@as(f64, @floatFromInt(py_i)) + 0.5) / @as(f64, H)) * span_y;
            for (ix0..ix1 + 1) |px_i| {
                const px = min_x + ((@as(f64, @floatFromInt(px_i)) + 0.5) / @as(f64, W)) * span_x;
                const w0 = edgeFn(p1, p2, px, py) * inv_area2;
                const w1 = edgeFn(p2, p0, px, py) * inv_area2;
                const w2 = 1.0 - w0 - w1;
                if (w0 >= -1e-4 and w1 >= -1e-4 and w2 >= -1e-4) {
                    const idx = py_i * W + px_i;
                    const vw0: @Vector(4, f32) = @splat(@floatCast(w0));
                    const vw1: @Vector(4, f32) = @splat(@floatCast(w1));
                    const vw2: @Vector(4, f32) = @splat(@floatCast(w2));
                    fb[idx] = c0 * vw0 + c1 * vw1 + c2 * vw2;
                    cov[idx] = 1;
                }
            }
        }
    }

    var covered: u32 = 0;
    var lum_sum: f64 = 0.0;
    var tv_sum: f64 = 0.0;
    var ph: u64 = 0xcbf29ce484222325;

    for (0..H) |y| {
        for (0..W) |x| {
            const idx = y * W + x;
            if (cov[idx] != 0) {
                covered += 1;
                const p = fb[idx];
                const lum = 0.2126 * @as(f64, p[0]) + 0.7152 * @as(f64, p[1]) + 0.0722 * @as(f64, p[2]);
                lum_sum += lum;

                const qr: u64 = @intFromFloat(std.math.clamp(p[0] * 255.0, 0.0, 255.0));
                const qg: u64 = @intFromFloat(std.math.clamp(p[1] * 255.0, 0.0, 255.0));
                const qb: u64 = @intFromFloat(std.math.clamp(p[2] * 255.0, 0.0, 255.0));
                const qh: u64 = @intFromFloat(std.math.clamp(p[3] * 255.0, 0.0, 255.0));
                const packed_px = (qr << 24) | (qg << 16) | (qb << 8) | qh;
                ph = (ph ^ packed_px) *% 0x100000001b3;

                if (x + 1 < W and cov[idx + 1] != 0) {
                    const d = fb[idx + 1] - p;
                    tv_sum += @sqrt(@as(f64, d[0] * d[0] + d[1] * d[1] + d[2] * d[2]));
                }
                if (y + 1 < H and cov[idx + W] != 0) {
                    const d = fb[idx + W] - p;
                    tv_sum += @sqrt(@as(f64, d[0] * d[0] + d[1] * d[1] + d[2] * d[2]));
                }
            }
        }
    }

    return .{
        .covered_pixels = covered,
        .mean_luminance = if (covered > 0) lum_sum / @as(f64, @floatFromInt(covered)) else 0.0,
        .smoothness_tv = tv_sum,
        .pixel_hash = ph,
    };
}
