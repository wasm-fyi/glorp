const std = @import("std");
const tables = @import("tables.zig");
const rf = @import("ref_filter.zig");
const intra = @import("intra_pred.zig");

var g_refs: rf.RefSet = undefined;
var g_target: [tables.MAX_BLK * tables.MAX_BLK]u8 align(16) = undefined;
var g_best_pred: [tables.MAX_BLK * tables.MAX_BLK]u8 align(16) = undefined;
var g_scratch_pred: [tables.MAX_BLK * tables.MAX_BLK]u8 align(16) = undefined;

inline fn fnv1a64(h: u64, v: u64) u64 {
    var x = h ^ v;
    x *%= 1099511628211;
    return x;
}

// Synthesize directional texture block + consistent top/left decoded boundary references
fn synthesizeDirectionalPU(
    refs: *rf.RefSet,
    target: []u8,
    n: usize,
    dir_x: f32,
    dir_y: f32,
    freq: f32,
    seed: u32,
) void {
    const evalPixel = struct {
        fn sample(px: i32, py: i32, dx: f32, dy: f32, fq: f32, sd: u32) u8 {
            const fx: f32 = @floatFromInt(px);
            const fy: f32 = @floatFromInt(py);
            const proj = fx * dx + fy * dy;
            const wave = std.math.sin(proj * fq + @as(f32, @floatFromInt(sd)) * 0.31);
            const base: f32 = 128.0 + 78.0 * wave + 1.5 * fx - 1.1 * fy;
            const iv: i32 = @intFromFloat(@round(base));
            return tables.clipU8(iv);
        }
    }.sample;

    refs.top[0] = evalPixel(-1, -1, dir_x, dir_y, freq, seed);
    refs.left[0] = refs.top[0];

    for (1..2 * n + 1) |k| {
        const ki: i32 = @intCast(k - 1);
        refs.top[k] = evalPixel(ki, -1, dir_x, dir_y, freq, seed);
        refs.left[k] = evalPixel(-1, ki, dir_x, dir_y, freq, seed);
    }

    for (0..n) |y| {
        const yi: i32 = @intCast(y);
        for (0..n) |x| {
            const xi: i32 = @intCast(x);
            target[y * n + x] = evalPixel(xi, yi, dir_x, dir_y, freq, seed);
        }
    }
}

export fn benchmark() u64 {
    const block_sizes = [_]usize{ 4, 8, 16, 32 };
    const angles_deg = [_]f32{ 12.0, 35.0, 62.0, 90.0, 125.0, 158.0 };

    var hash: u64 = 14695981039346656037;

    for (block_sizes, 0..) |n, s_idx| {
        const area = n * n;
        for (angles_deg, 0..) |deg, a_idx| {
            const rad = deg * (std.math.pi / 180.0);
            const dx = std.math.cos(rad);
            const dy = std.math.sin(rad);
            const freq: f32 = 0.28 + 0.05 * @as(f32, @floatFromInt((s_idx + a_idx) & 3));

            synthesizeDirectionalPU(&g_refs, g_target[0..area], n, dx, dy, freq, @intCast(s_idx * 17 + a_idx));
            const res = intra.selectBestIntraMode(&g_refs, g_target[0..area], g_best_pred[0..area], g_scratch_pred[0..area], n);

            hash = fnv1a64(hash, res.best_mode);
            hash = fnv1a64(hash, res.best_sad);

            var i: usize = 0;
            while (i + 4 <= area) : (i += 4) {
                const w: u32 = @as(u32, g_best_pred[i]) |
                    (@as(u32, g_best_pred[i + 1]) << 8) |
                    (@as(u32, g_best_pred[i + 2]) << 16) |
                    (@as(u32, g_best_pred[i + 3]) << 24);
                hash = fnv1a64(hash, w);
            }
        }
    }

    return hash;
}
