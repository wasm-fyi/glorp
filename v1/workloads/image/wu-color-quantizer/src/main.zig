const std = @import("std");
const wu = @import("wu.zig");

const IMG_W: usize = 128;
const IMG_H: usize = 96;
const IMG_PIXELS: usize = IMG_W * IMG_H;

var g_quant: wu.WuQuantizer = undefined;
var g_pixels: [IMG_PIXELS]wu.Rgb = undefined;
var g_indices: [IMG_PIXELS]u8 = undefined;

fn synthImage(seed: u64) void {
    var rng = seed;
    for (0..IMG_H) |y| {
        const fy = @as(f64, @floatFromInt(y)) / @as(f64, @floatFromInt(IMG_H));
        for (0..IMG_W) |x| {
            const fx = @as(f64, @floatFromInt(x)) / @as(f64, @floatFromInt(IMG_W));
            rng = rng *% 6364136223846793005 +% 1442695040888963407;
            const dither: i32 = @as(i32, @intCast((rng >> 58) & 15)) - 7;

            var r: i32 = @intFromFloat(127.0 + 115.0 * @sin(fx * 5.2 + fy * 1.9));
            var g: i32 = @intFromFloat(127.0 + 115.0 * @cos(fy * 4.4 - fx * 2.1));
            var b: i32 = @intFromFloat(127.0 + 110.0 * @sin((fx + fy) * 6.5));

            if (x > 24 and x < 72 and y > 18 and y < 60) {
                r = 220 - @as(i32, @intCast((x - 24) * 2));
                g = 60 + @as(i32, @intCast((y - 18) * 3));
                b = 180;
            }

            r = std.math.clamp(r + dither, 0, 255);
            g = std.math.clamp(g + dither, 0, 255);
            b = std.math.clamp(b + dither, 0, 255);

            g_pixels[y * IMG_W + x] = .{
                .r = @intCast(r),
                .g = @intCast(g),
                .b = @intCast(b),
            };
        }
    }
}

fn mix64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

export fn benchmark() u64 {
    synthImage(0x9e3779b97f4a7c15);

    const r16 = g_quant.quantize(&g_pixels, 16, &g_indices);
    const r64 = g_quant.quantize(&g_pixels, 64, &g_indices);
    const r256 = g_quant.quantize(&g_pixels, 256, &g_indices);

    // Monotonicity invariant: more palette colors must reduce total quantization error
    if (r64.total_sq_err > r16.total_sq_err or r256.total_sq_err > r64.total_sq_err) {
        return 0xBAD0_0001;
    }

    var acc: u64 = 14695981039346656037;
    acc = mix64(acc, r16.digest);
    acc = mix64(acc, r16.total_sq_err);
    acc = mix64(acc, r64.digest);
    acc = mix64(acc, r64.total_sq_err);
    acc = mix64(acc, r256.digest);
    acc = mix64(acc, r256.total_sq_err);
    acc = mix64(acc, @as(u64, r256.palette_len));
    return acc;
}
