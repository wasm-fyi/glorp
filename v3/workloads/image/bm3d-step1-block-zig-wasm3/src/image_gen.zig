const std = @import("std");

pub const WIDTH: usize = 64;
pub const HEIGHT: usize = 64;
pub const PIXELS: usize = WIDTH * HEIGHT;

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

/// Generates a deterministic 64x64 structured test image with gradients,
/// edges, circles, and repeated texture patches (ideal for BM3D non-local grouping),
/// plus deterministic zero-mean Gaussian-approximated additive noise.
pub fn synthesizeTestImages(
    clean: *[PIXELS]f32,
    noisy: *[PIXELS]f32,
    sigma: f32,
    seed: u64,
) void {
    var rng = seed;
    for (0..HEIGHT) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..WIDTH) |x| {
            const fx: f32 = @floatFromInt(x);

            // Smooth diagonal background gradient
            var val: f32 = 45.0 + 1.4 * fx + 1.1 * fy;

            // Repeating 16x16 textured tile region (top-left & bottom-right)
            if ((x < 28 and y < 28) or (x >= 32 and y >= 32)) {
                const tx: f32 = @floatFromInt(x & 7);
                const ty: f32 = @floatFromInt(y & 7);
                const wave = @sin(tx * 0.785398) * @cos(ty * 0.785398);
                val += 38.0 * wave;
            }

            // Sharp rectangular plateau (tests edge preservation)
            if (x >= 36 and x < 56 and y >= 8 and y < 28) {
                val = 195.0 - 0.8 * (fx - 36.0);
            }

            // Concentric ring / disk (bottom-left)
            const dx = fx - 18.0;
            const dy = fy - 46.0;
            const r2 = dx * dx + dy * dy;
            if (r2 < 144.0) {
                val = if (r2 < 49.0) 215.0 else 75.0;
            }

            const c = std.math.clamp(val, 0.0, 255.0);
            clean[y * WIDTH + x] = c;

            // Irwin-Hall sum of 12 uniforms -> standard normal N(0, 1)
            var u_sum: f32 = 0.0;
            inline for (0..12) |_| {
                const r = splitmix64(&rng) & 0xFFFFFF;
                u_sum += @as(f32, @floatFromInt(r)) * (1.0 / 16777216.0);
            }
            const gauss = u_sum - 6.0;
            noisy[y * WIDTH + x] = std.math.clamp(c + gauss * sigma, 0.0, 255.0);
        }
    }
}

pub fn computeMse(a: *const [PIXELS]f32, b: *const [PIXELS]f32) f32 {
    const Vec4 = @Vector(4, f32);
    var acc: Vec4 = @splat(0.0);
    var i: usize = 0;
    while (i < PIXELS) : (i += 4) {
        const va: Vec4 = a[i..][0..4].*;
        const vb: Vec4 = b[i..][0..4].*;
        const d = va - vb;
        acc += d * d;
    }
    const sum = acc[0] + acc[1] + acc[2] + acc[3];
    return sum / @as(f32, @floatFromInt(PIXELS));
}
