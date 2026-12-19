const std = @import("std");

pub const W: usize = 128;
pub const H: usize = 96;
pub const PIXELS: usize = W * H;

pub const Vec4 = @Vector(4, f32);

pub inline fn splat4(v: f32) Vec4 {
    return @splat(v);
}

pub inline fn luminance(c: Vec4) f32 {
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}

pub fn synthesizeHdrScene(fb: *[PIXELS]Vec4) void {
    const fw: f32 = @floatFromInt(W);
    const fh: f32 = @floatFromInt(H);

    for (0..H) |y| {
        const v: f32 = (@as(f32, @floatFromInt(y)) + 0.5) / fh;
        for (0..W) |x| {
            const u: f32 = (@as(f32, @floatFromInt(x)) + 0.5) / fw;

            // Twilight sky gradient + ground reflection plane at v > 0.62
            var col: Vec4 = undefined;
            if (v < 0.62) {
                const sky_t = 1.0 - (v / 0.62);
                col = Vec4{
                    0.04 + 0.35 * (1.0 - sky_t) * (1.0 - sky_t),
                    0.05 + 0.22 * (1.0 - sky_t),
                    0.14 + 0.25 * sky_t,
                    1.0,
                };
            } else {
                // Dark reflective wet asphalt with specular ripples
                const ripple = 0.5 + 0.5 * std.math.sin(u * 42.0 + v * 110.0);
                const g = 0.02 + 0.03 * ripple;
                col = Vec4{ g * 0.9, g * 1.0, g * 1.3, 1.0 };
            }

            // Blazing HDR sunset sun at (0.28, 0.36) -> peak radiance 42.0
            const sdx = (u - 0.28) * (fw / fh);
            const sdy = v - 0.36;
            const sd2 = sdx * sdx + sdy * sdy;
            const sun_core = @exp(-sd2 * 520.0) * 42.0;
            const sun_halo = @exp(-sd2 * 28.0) * 2.8;
            col += Vec4{ sun_core * 1.15 + sun_halo * 1.1, sun_core * 0.95 + sun_halo * 0.65, sun_core * 0.65 + sun_halo * 0.3, 0.0 };

            // Specular water/road reflection column under sun
            if (v >= 0.62) {
                const rdx = (u - 0.28) * (fw / fh);
                const w_rip = 0.6 + 0.4 * std.math.cos(v * 180.0 + u * 24.0);
                const streak = @exp(-rdx * rdx * 95.0) * (1.0 - (v - 0.62) * 1.8) * 9.5 * w_rip;
                if (streak > 0.0) {
                    col += Vec4{ streak * 1.1, streak * 0.78, streak * 0.42, 0.0 };
                }
            }

            // Neon cyan emissive bar around (0.72, 0.46)
            if (@abs(u - 0.72) < 0.085 and @abs(v - 0.46) < 0.014) {
                col += Vec4{ 1.2, 14.5, 18.0, 0.0 };
            }
            // Neon magenta emissive ring around (0.72, 0.34)
            const rmx = (u - 0.72) * (fw / fh);
            const rmy = v - 0.34;
            const rr = @sqrt(rmx * rmx + rmy * rmy);
            const ring = @exp(-@abs(rr - 0.065) * 90.0) * 11.0;
            col += Vec4{ ring * 1.35, ring * 0.15, ring * 0.95, 0.0 };

            // Streetlamp point glow at (0.52, 0.44)
            const ldx = (u - 0.52) * (fw / fh);
            const ldy = v - 0.44;
            const lamp = @exp(-(ldx * ldx + ldy * ldy) * 750.0) * 24.0;
            col += Vec4{ lamp * 1.2, lamp * 0.9, lamp * 0.45, 0.0 };

            fb[y * W + x] = col;
        }
    }
}
