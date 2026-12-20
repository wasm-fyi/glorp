const std = @import("std");

pub const W: usize = 96;
pub const H: usize = 96;
pub const N_PX: usize = W * H;

pub const RgbImage = struct {
    r: []f32,
    g: []f32,
    b: []f32,

    pub fn alloc(allocator: std.mem.Allocator) !RgbImage {
        return .{
            .r = try allocator.alloc(f32, N_PX),
            .g = try allocator.alloc(f32, N_PX),
            .b = try allocator.alloc(f32, N_PX),
        };
    }
};

pub inline fn idx(x: isize, y: isize) usize {
    const cx: usize = @intCast(@max(@as(isize, 0), @min(@as(isize, @intCast(W - 1)), x)));
    const cy: usize = @intCast(@max(@as(isize, 0), @min(@as(isize, @intCast(H - 1)), y)));
    return cy * W + cx;
}

/// RGGB Bayer pattern color channel at (x, y): 0=R, 1=G, 2=B
pub inline fn bayerColor(x: usize, y: usize) u2 {
    const py: u1 = @truncate(y & 1);
    const px: u1 = @truncate(x & 1);
    if (py == 0 and px == 0) return 0; // R
    if (py == 1 and px == 1) return 2; // B
    return 1; // G
}

pub inline fn clamp01(v: f32) f32 {
    return @max(@as(f32, 0.0), @min(@as(f32, 1.0), v));
}

/// Synthesize a high-frequency RGB ground-truth scene with zone-plate rings,
/// fine diagonal stripes, sharp edges, and color patches.
pub fn synthesizeGroundTruth(allocator: std.mem.Allocator) !RgbImage {
    const gt = try RgbImage.alloc(allocator);
    for (0..H) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..W) |x| {
            const fx: f32 = @floatFromInt(x);
            const dx = (fx - 48.0) / 48.0;
            const dy = (fy - 48.0) / 48.0;
            const r2 = dx * dx + dy * dy;

            // Smooth zone-plate in upper-left + chromatic resolution bars
            var r: f32 = 0.45 + 0.30 * @sin(7.0 * r2 + 0.15 * fx);
            var g: f32 = 0.50 + 0.28 * @cos(7.0 * r2 - 0.1 * fy);
            var b: f32 = 0.48 + 0.32 * @sin(7.0 * r2 + 0.12 * (fx - fy));

            // Sharp slanted geometric step edge (anti-aliased slightly over 1px)
            const edge_d = fx * 0.72 + fy * 0.69 - 84.0;
            if (edge_d > 0.0) {
                r = 0.88 - 0.25 * dy;
                g = 0.32 + 0.30 * dx;
                b = 0.18 + 0.20 * @sin(fx * 0.25);
            }

            // Fine vertical & horizontal 2-pixel resolution bars (classic AHD vs bilinear test)
            if (x >= 8 and x < 34 and y >= 56 and y < 86) {
                const stripe: f32 = if (((x / 2) & 1) == 0) 0.90 else 0.12;
                r = stripe;
                g = stripe * 0.95;
                b = stripe * 0.88;
            }
            if (x >= 36 and x < 54 and y >= 56 and y < 86) {
                const stripe: f32 = if (((y / 2) & 1) == 0) 0.88 else 0.14;
                r = stripe * 0.92;
                g = stripe;
                b = stripe * 0.90;
            }

            // Color-checker squares
            if (x >= 56 and x < 86 and y >= 10 and y < 38) {
                const bx = (x - 56) / 10;
                const by = (y - 10) / 14;
                const patch = by * 3 + bx;
                switch (patch) {
                    0 => {
                        r = 0.82;
                        g = 0.22;
                        b = 0.19;
                    },
                    1 => {
                        r = 0.21;
                        g = 0.74;
                        b = 0.28;
                    },
                    2 => {
                        r = 0.16;
                        g = 0.34;
                        b = 0.85;
                    },
                    3 => {
                        r = 0.88;
                        g = 0.78;
                        b = 0.15;
                    },
                    4 => {
                        r = 0.72;
                        g = 0.25;
                        b = 0.76;
                    },
                    else => {
                        r = 0.20;
                        g = 0.78;
                        b = 0.82;
                    },
                }
            }

            const p = y * W + x;
            gt.r[p] = clamp01(r);
            gt.g[p] = clamp01(g);
            gt.b[p] = clamp01(b);
        }
    }
    return gt;
}

pub fn sampleBayerRaw(allocator: std.mem.Allocator, gt: RgbImage) ![]f32 {
    const raw = try allocator.alloc(f32, N_PX);
    for (0..H) |y| {
        for (0..W) |x| {
            const p = y * W + x;
            raw[p] = switch (bayerColor(x, y)) {
                0 => gt.r[p],
                1 => gt.g[p],
                2 => gt.b[p],
                3 => unreachable,
            };
        }
    }
    return raw;
}

pub fn bilinearDemosaic(allocator: std.mem.Allocator, raw: []const f32) !RgbImage {
    const out = try RgbImage.alloc(allocator);
    for (0..H) |y| {
        const iy: isize = @intCast(y);
        for (0..W) |x| {
            const ix: isize = @intCast(x);
            const p = y * W + x;
            const c = bayerColor(x, y);
            switch (c) {
                0 => {
                    out.r[p] = raw[p];
                    out.g[p] = 0.25 * (raw[idx(ix - 1, iy)] + raw[idx(ix + 1, iy)] + raw[idx(ix, iy - 1)] + raw[idx(ix, iy + 1)]);
                    out.b[p] = 0.25 * (raw[idx(ix - 1, iy - 1)] + raw[idx(ix + 1, iy - 1)] + raw[idx(ix - 1, iy + 1)] + raw[idx(ix + 1, iy + 1)]);
                },
                2 => {
                    out.r[p] = 0.25 * (raw[idx(ix - 1, iy - 1)] + raw[idx(ix + 1, iy - 1)] + raw[idx(ix - 1, iy + 1)] + raw[idx(ix + 1, iy + 1)]);
                    out.g[p] = 0.25 * (raw[idx(ix - 1, iy)] + raw[idx(ix + 1, iy)] + raw[idx(ix, iy - 1)] + raw[idx(ix, iy + 1)]);
                    out.b[p] = raw[p];
                },
                1 => {
                    out.g[p] = raw[p];
                    if ((y & 1) == 0) {
                        out.r[p] = 0.5 * (raw[idx(ix - 1, iy)] + raw[idx(ix + 1, iy)]);
                        out.b[p] = 0.5 * (raw[idx(ix, iy - 1)] + raw[idx(ix, iy + 1)]);
                    } else {
                        out.r[p] = 0.5 * (raw[idx(ix, iy - 1)] + raw[idx(ix, iy + 1)]);
                        out.b[p] = 0.5 * (raw[idx(ix - 1, iy)] + raw[idx(ix + 1, iy)]);
                    }
                },
                3 => unreachable,
            }
        }
    }
    return out;
}

/// Vectorized SIMD MSE & PSNR between two RGB planes.
pub fn computePsnr(a: RgbImage, b: RgbImage) f32 {
    var sum_sq_vec: @Vector(4, f32) = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= N_PX) : (i += 4) {
        const dr = @as(@Vector(4, f32), a.r[i..][0..4].*) - @as(@Vector(4, f32), b.r[i..][0..4].*);
        const dg = @as(@Vector(4, f32), a.g[i..][0..4].*) - @as(@Vector(4, f32), b.g[i..][0..4].*);
        const db = @as(@Vector(4, f32), a.b[i..][0..4].*) - @as(@Vector(4, f32), b.b[i..][0..4].*);
        sum_sq_vec += dr * dr + dg * dg + db * db;
    }
    const mse = @reduce(.Add, sum_sq_vec) / @as(f32, @floatFromInt(3 * N_PX));
    if (mse <= 1.0e-12) return 99.0;
    return 10.0 * @log10(1.0 / mse);
}
