const std = @import("std");
const scene = @import("hdr_scene.zig");
const bloom = @import("bloom_flare.zig");

const Vec4 = scene.Vec4;
const W = scene.W;
const H = scene.H;

/// Stephen Hill ACES RRT+ODT fitted approximation (sRGB linear -> ACES -> ODT sRGB)
pub fn acesRrtOdtFit(c: Vec4) Vec4 {
    // ACESInputMat (sRGB/Rec709 D65 -> AP1)
    const r0 = 0.59719 * c[0] + 0.35458 * c[1] + 0.04823 * c[2];
    const g0 = 0.07600 * c[0] + 0.90834 * c[1] + 0.01566 * c[2];
    const b0 = 0.02840 * c[0] + 0.13383 * c[1] + 0.83777 * c[2];
    const v = Vec4{ r0, g0, b0, 0.0 };

    const a = v * (v + scene.splat4(0.0245786)) - scene.splat4(0.000090537);
    const b = v * (v * scene.splat4(0.983729) + scene.splat4(0.4329510)) + scene.splat4(0.238081);
    const t = a / b;

    // ACESOutputMat (AP1 -> sRGB/Rec709 D65)
    const r1 =  1.60475 * t[0] - 0.53108 * t[1] - 0.07367 * t[2];
    const g1 = -0.10208 * t[0] + 1.10813 * t[1] - 0.00605 * t[2];
    const b1 = -0.00327 * t[0] - 0.07276 * t[1] + 1.07602 * t[2];
    return Vec4{
        std.math.clamp(r1, 0.0, 1.0),
        std.math.clamp(g1, 0.0, 1.0),
        std.math.clamp(b1, 0.0, 1.0),
        1.0,
    };
}

inline fn linearToSrgb1(x: f32) f32 {
    const c = std.math.clamp(x, 0.0, 1.0);
    if (c <= 0.0031308) return 12.92 * c;
    return 1.055 * std.math.pow(f32, c, 1.0 / 2.4) - 0.055;
}

/// Jimenez Interleaved Gradient Noise + triangular PDF remapping for blue-noise-like dither
inline fn blueNoiseTriangular(x: usize, y: usize) f32 {
    const fx: f32 = @floatFromInt(x);
    const fy: f32 = @floatFromInt(y);
    const ign = @mod(52.9829189 * @mod(0.06711056 * fx + 0.00583715 * fy, 1.0), 1.0);
    const orig = ign * 2.0 - 1.0;
    const sign: f32 = if (orig >= 0.0) 1.0 else -1.0;
    return (1.0 - @sqrt(@max(1.0 - @abs(orig), 0.0))) * sign;
}

pub fn computeAutoExposure(hdr: *const [scene.PIXELS]Vec4) f32 {
    var log_sum: f32 = 0.0;
    for (hdr) |px| {
        const lum = @max(scene.luminance(px), 1e-4);
        log_sum += @log(lum);
    }
    const avg_lum = @exp(log_sum / @as(f32, @floatFromInt(scene.PIXELS)));
    return std.math.clamp(0.18 / @max(avg_lum, 0.02), 0.35, 2.2);
}

pub fn compositeAndTonemap(
    hdr: *const [scene.PIXELS]Vec4,
    chain: *const bloom.MipChain,
    exposure: f32,
    out_rgba: *[scene.PIXELS * 4]u8,
) void {
    const fw: f32 = @floatFromInt(W);
    const fh: f32 = @floatFromInt(H);

    for (0..H) |y| {
        const v = (@as(f32, @floatFromInt(y)) + 0.5) / fh;
        const dv = v - 0.5;
        for (0..W) |x| {
            const u = (@as(f32, @floatFromInt(x)) + 0.5) / fw;
            const du = u - 0.5;
            const r2 = du * du + dv * dv;

            // Radial chromatic aberration (dispersive R/G/B UV shift near corners)
            const shift = r2 * 0.022;
            const c_r = bloom.sampleBilinear(hdr, W, H, u + du * shift, v + dv * shift)[0];
            const c_g = hdr[y * W + x][1];
            const c_b = bloom.sampleBilinear(hdr, W, H, u - du * shift, v - dv * shift)[2];

            const blm = bloom.sampleBilinear(&chain.m0, 64, 48, u, v);
            const combined = (Vec4{ c_r, c_g, c_b, 1.0 } + blm * scene.splat4(0.16)) * scene.splat4(exposure);

            const tm = acesRrtOdtFit(combined);
            const sr = linearToSrgb1(tm[0]);
            const sg = linearToSrgb1(tm[1]);
            const sb = linearToSrgb1(tm[2]);

            const dither = blueNoiseTriangular(x, y) / 255.0;
            const p = (y * W + x) * 4;
            out_rgba[p + 0] = @intFromFloat(std.math.clamp((sr + dither) * 255.0 + 0.5, 0.0, 255.0));
            out_rgba[p + 1] = @intFromFloat(std.math.clamp((sg + dither) * 255.0 + 0.5, 0.0, 255.0));
            out_rgba[p + 2] = @intFromFloat(std.math.clamp((sb + dither) * 255.0 + 0.5, 0.0, 255.0));
            out_rgba[p + 3] = 255;
        }
    }
}
