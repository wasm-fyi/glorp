const std = @import("std");

pub const Vec4 = @Vector(4, f32);

pub const BiquadCoeffs = struct {
    b0: Vec4,
    b1: Vec4,
    b2: Vec4,
    a1: Vec4,
    a2: Vec4,
};

pub const BiquadStage = struct {
    coeffs: BiquadCoeffs,
    z1: Vec4 = @splat(0.0),
    z2: Vec4 = @splat(0.0),

    pub fn init(coeffs: BiquadCoeffs) BiquadStage {
        return .{
            .coeffs = coeffs,
            .z1 = @splat(0.0),
            .z2 = @splat(0.0),
        };
    }

    /// Direct Form II Transposed 4-channel SIMD biquad filter with denormal flush.
    pub inline fn process(self: *BiquadStage, x: Vec4) Vec4 {
        const c = self.coeffs;
        const y = c.b0 * x + self.z1;
        const nz1 = c.b1 * x - c.a1 * y + self.z2;
        const nz2 = c.b2 * x - c.a2 * y;

        const eps: Vec4 = @splat(1.0e-18);
        const zero: Vec4 = @splat(0.0);
        self.z1 = @select(f32, @abs(nz1) < eps, zero, nz1);
        self.z2 = @select(f32, @abs(nz2) < eps, zero, nz2);
        return @select(f32, @abs(y) < eps, zero, y);
    }
};

fn peakingCoeffs(sample_rate: f64, freq: f64, q: f64, gain_db: f64) [5]f32 {
    const a = std.math.pow(f64, 10.0, gain_db / 40.0);
    const w0 = 2.0 * std.math.pi * freq / sample_rate;
    const cos_w0 = @cos(w0);
    const alpha = @sin(w0) / (2.0 * q);

    const b0 = 1.0 + alpha * a;
    const b1 = -2.0 * cos_w0;
    const b2 = 1.0 - alpha * a;
    const a0 = 1.0 + alpha / a;
    const a1 = -2.0 * cos_w0;
    const a2 = 1.0 - alpha / a;

    return .{
        @floatCast(b0 / a0),
        @floatCast(b1 / a0),
        @floatCast(b2 / a0),
        @floatCast(a1 / a0),
        @floatCast(a2 / a0),
    };
}

fn lowShelfCoeffs(sample_rate: f64, freq: f64, slope: f64, gain_db: f64) [5]f32 {
    const a = std.math.pow(f64, 10.0, gain_db / 40.0);
    const w0 = 2.0 * std.math.pi * freq / sample_rate;
    const cos_w0 = @cos(w0);
    const sin_w0 = @sin(w0);
    const alpha = (sin_w0 / 2.0) * @sqrt((a + 1.0 / a) * (1.0 / slope - 1.0) + 2.0);
    const two_sqrt_a_alpha = 2.0 * @sqrt(a) * alpha;

    const b0 = a * ((a + 1.0) - (a - 1.0) * cos_w0 + two_sqrt_a_alpha);
    const b1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cos_w0);
    const b2 = a * ((a + 1.0) - (a - 1.0) * cos_w0 - two_sqrt_a_alpha);
    const a0 = (a + 1.0) + (a - 1.0) * cos_w0 + two_sqrt_a_alpha;
    const a1 = -2.0 * ((a - 1.0) + (a + 1.0) * cos_w0);
    const a2 = (a + 1.0) + (a - 1.0) * cos_w0 - two_sqrt_a_alpha;

    return .{
        @floatCast(b0 / a0),
        @floatCast(b1 / a0),
        @floatCast(b2 / a0),
        @floatCast(a1 / a0),
        @floatCast(a2 / a0),
    };
}

fn highShelfCoeffs(sample_rate: f64, freq: f64, slope: f64, gain_db: f64) [5]f32 {
    const a = std.math.pow(f64, 10.0, gain_db / 40.0);
    const w0 = 2.0 * std.math.pi * freq / sample_rate;
    const cos_w0 = @cos(w0);
    const sin_w0 = @sin(w0);
    const alpha = (sin_w0 / 2.0) * @sqrt((a + 1.0 / a) * (1.0 / slope - 1.0) + 2.0);
    const two_sqrt_a_alpha = 2.0 * @sqrt(a) * alpha;

    const b0 = a * ((a + 1.0) + (a - 1.0) * cos_w0 + two_sqrt_a_alpha);
    const b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cos_w0);
    const b2 = a * ((a + 1.0) + (a - 1.0) * cos_w0 - two_sqrt_a_alpha);
    const a0 = (a + 1.0) - (a - 1.0) * cos_w0 + two_sqrt_a_alpha;
    const a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cos_w0);
    const a2 = (a + 1.0) - (a - 1.0) * cos_w0 - two_sqrt_a_alpha;

    return .{
        @floatCast(b0 / a0),
        @floatCast(b1 / a0),
        @floatCast(b2 / a0),
        @floatCast(a1 / a0),
        @floatCast(a2 / a0),
    };
}

fn packPerChannel(c0: [5]f32, c1: [5]f32, c2: [5]f32, c3: [5]f32) BiquadCoeffs {
    return .{
        .b0 = .{ c0[0], c1[0], c2[0], c3[0] },
        .b1 = .{ c0[1], c1[1], c2[1], c3[1] },
        .b2 = .{ c0[2], c1[2], c2[2], c3[2] },
        .a1 = .{ c0[3], c1[3], c2[3], c3[3] },
        .a2 = .{ c0[4], c1[4], c2[4], c3[4] },
    };
}

/// 4-band cascaded 4-channel parametric EQ with per-channel voicing computed at comptime.
pub const ParametricEq4 = struct {
    stages: [4]BiquadStage,

    const BAND0 = packPerChannel(
        lowShelfCoeffs(48000.0, 120.0, 0.9, 3.5),
        lowShelfCoeffs(48000.0, 140.0, 0.9, 2.0),
        lowShelfCoeffs(48000.0, 100.0, 0.85, 4.0),
        lowShelfCoeffs(48000.0, 160.0, 0.95, 1.5),
    );
    const BAND1 = packPerChannel(
        peakingCoeffs(48000.0, 650.0, 1.4, -2.5),
        peakingCoeffs(48000.0, 820.0, 1.2, -1.8),
        peakingCoeffs(48000.0, 500.0, 1.6, -3.0),
        peakingCoeffs(48000.0, 950.0, 1.1, 2.2),
    );
    const BAND2 = packPerChannel(
        peakingCoeffs(48000.0, 2600.0, 1.8, 3.0),
        peakingCoeffs(48000.0, 3100.0, 1.5, 2.4),
        peakingCoeffs(48000.0, 2200.0, 2.0, -2.0),
        peakingCoeffs(48000.0, 3500.0, 1.4, 3.6),
    );
    const BAND3 = packPerChannel(
        highShelfCoeffs(48000.0, 7500.0, 0.9, 2.5),
        highShelfCoeffs(48000.0, 6800.0, 0.85, -1.5),
        highShelfCoeffs(48000.0, 8200.0, 0.9, 3.0),
        highShelfCoeffs(48000.0, 6200.0, 0.9, -2.2),
    );

    pub fn init() ParametricEq4 {
        return .{
            .stages = .{
                BiquadStage.init(BAND0),
                BiquadStage.init(BAND1),
                BiquadStage.init(BAND2),
                BiquadStage.init(BAND3),
            },
        };
    }

    pub fn processBlock(self: *ParametricEq4, input: []const Vec4, output: []Vec4) void {
        for (input, output) |x, *dst| {
            var v = x;
            inline for (0..4) |s| {
                v = self.stages[s].process(v);
            }
            dst.* = v;
        }
    }
};
