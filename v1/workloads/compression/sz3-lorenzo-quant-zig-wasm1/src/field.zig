const std = @import("std");

pub const WIDTH: usize = 128;
pub const HEIGHT: usize = 128;
pub const TOTAL: usize = WIDTH * HEIGHT;

/// Synthesize a smooth 2D Lamb-Oseen multi-vortex streamfunction field
/// (characteristic of CFD velocity/vorticity fields where 2nd-order Lorenzo excels).
pub fn fillVortexField(out: *[TOTAL]f32) void {
    const fw: f32 = @floatFromInt(WIDTH);
    const fh: f32 = @floatFromInt(HEIGHT);

    for (0..HEIGHT) |y| {
        const fy: f32 = (@as(f32, @floatFromInt(y)) / fh) * 2.0 - 1.0;
        for (0..WIDTH) |x| {
            const fx: f32 = (@as(f32, @floatFromInt(x)) / fw) * 2.0 - 1.0;

            const r1 = (fx - 0.32) * (fx - 0.32) + (fy + 0.24) * (fy + 0.24);
            const r2 = (fx + 0.41) * (fx + 0.41) + (fy - 0.35) * (fy - 0.35);
            const r3 = (fx - 0.05) * (fx - 0.05) + (fy - 0.05) * (fy - 0.05);

            const v1 = 4.25 * std.math.exp(-r1 * 5.5);
            const v2 = -3.60 * std.math.exp(-r2 * 7.2);
            const v3 = 1.85 * std.math.sin(fx * 3.14159265 * 2.0) * std.math.cos(fy * 3.14159265 * 1.5);
            const bg = 0.75 * (fx * fx - 0.5 * fy * fy) + 0.4 * std.math.exp(-r3 * 3.0);

            out[y * WIDTH + x] = v1 + v2 + v3 + bg;
        }
    }
}

/// Synthesize a 2D compressible shockwave field with sharp discontinuities
/// and deterministic high-amplitude outlier spikes to stress the outlier table.
pub fn fillShockOutlierField(out: *[TOTAL]f32) void {
    var rng: u32 = 0x9E37_79B9;
    const fw: f32 = @floatFromInt(WIDTH);
    const fh: f32 = @floatFromInt(HEIGHT);

    for (0..HEIGHT) |y| {
        const fy: f32 = @as(f32, @floatFromInt(y)) / fh;
        for (0..WIDTH) |x| {
            const fx: f32 = @as(f32, @floatFromInt(x)) / fw;
            const shock_front = 0.45 + 0.14 * std.math.sin(fy * 6.2831853);

            var val: f32 = if (fx < shock_front)
                12.5 + 2.2 * std.math.cos(fx * 8.0 + fy * 4.0)
            else
                -8.75 + 1.4 * std.math.sin(fx * 6.0 - fy * 5.0);

            // Smooth oblique shear ridge
            const ridge = @abs((fx - 0.5) * 0.8 + (fy - 0.5) * 0.6);
            val += 3.5 / (1.0 + 40.0 * ridge * ridge);

            // Deterministic sparse high-magnitude sensor spikes (unpredictable outliers)
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            if ((rng & 0x3FF) == 17) {
                const sign: f32 = if ((rng & 0x400) != 0) 1.0 else -1.0;
                val += sign * (120.0 + @as(f32, @floatFromInt((rng >> 12) & 0xFF)));
            }

            out[y * WIDTH + x] = val;
        }
    }
}

/// Synthesize a multi-harmonic acoustic pressure grid with radial attenuation.
pub fn fillWaveTurbulenceField(out: *[TOTAL]f32) void {
    const fw: f32 = @floatFromInt(WIDTH);
    const fh: f32 = @floatFromInt(HEIGHT);

    for (0..HEIGHT) |y| {
        const fy: f32 = (@as(f32, @floatFromInt(y)) / fh) * 2.0 - 1.0;
        for (0..WIDTH) |x| {
            const fx: f32 = (@as(f32, @floatFromInt(x)) / fw) * 2.0 - 1.0;
            const r = @sqrt(fx * fx + fy * fy + 0.04);
            const wave = std.math.sin(r * 18.0) / (1.0 + 3.0 * r);
            const cross = 0.35 * std.math.cos(fx * 11.0 - fy * 7.0) +
                0.22 * std.math.sin(fx * 17.0 + fy * 13.0);
            out[y * WIDTH + x] = wave * 5.0 + cross;
        }
    }
}
