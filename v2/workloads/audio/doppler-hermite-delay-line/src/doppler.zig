const std = @import("std");

pub const Vec4 = @Vector(4, f32);
pub const RING_SIZE: usize = 4096;
pub const RING_MASK: usize = RING_SIZE - 1;

/// 4-channel SIMD128 fractional delay line using 4-point cubic-Hermite / Catmull-Rom
/// polynomial interpolation (nested Horner evaluation) and 1-pole air-absorption LP.
pub const HermiteDopplerBank = struct {
    /// Interleaved 4-source sample ring buffer (each slot is a Vec4 of 4 moving voices).
    ring: [RING_SIZE]Vec4 align(16),
    write_idx: usize,
    lp_state: Vec4,

    pub fn init() HermiteDopplerBank {
        var self: HermiteDopplerBank = undefined;
        // Uses bulk-memory memory.fill via @memset
        @memset(&self.ring, @as(Vec4, @splat(0.0)));
        self.write_idx = 0;
        self.lp_state = @splat(0.0);
        return self;
    }

    pub fn prefillHistory(self: *HermiteDopplerBank, seed_vec: Vec4) void {
        var i: usize = 0;
        while (i < 16) : (i += 1) {
            self.ring[i] = seed_vec * @as(Vec4, @splat(@as(f32, @floatFromInt(i)) * 0.01));
        }
    }

    /// Writes `dry` (4 voices), reads fractional delayed outputs via 4-point Catmull-Rom
    /// Hermite polynomial, applies air absorption & spreading, and returns stereo [L, R].
    pub fn processSample(
        self: *HermiteDopplerBank,
        dry: Vec4,
        delay_samples: Vec4,
        distance_gain: Vec4,
        air_alpha: Vec4,
        pan_l: Vec4,
        pan_r: Vec4,
    ) [2]f32 {
        self.ring[self.write_idx] = dry;

        // Compute integer base index and fractional offset t in [0, 1) per lane
        const d_floor = @floor(delay_samples);
        const frac = delay_samples - d_floor;
        const d_int: @Vector(4, i32) = @intFromFloat(d_floor);

        // Gather the 4-point neighborhood y[-1], y[0], y[1], y[2] per voice
        var y_m1: Vec4 = undefined;
        var y_0: Vec4 = undefined;
        var y_1: Vec4 = undefined;
        var y_2: Vec4 = undefined;

        inline for (0..4) |lane| {
            const d: usize = @intCast(d_int[lane]);
            const idx0 = (self.write_idx + RING_SIZE - d) & RING_MASK;
            const idx_m1 = (idx0 + 1) & RING_MASK;
            const idx1 = (idx0 + RING_SIZE - 1) & RING_MASK;
            const idx2 = (idx0 + RING_SIZE - 2) & RING_MASK;

            y_m1[lane] = self.ring[idx_m1][lane];
            y_0[lane] = self.ring[idx0][lane];
            y_1[lane] = self.ring[idx1][lane];
            y_2[lane] = self.ring[idx2][lane];
        }

        self.write_idx = (self.write_idx + 1) & RING_MASK;

        // 4-point Catmull-Rom / cubic-Hermite polynomial weights in SIMD128:
        //   c0 = y_0
        //   c1 = 0.5 * (y_1 - y_m1)
        //   c2 = y_m1 - 2.5 * y_0 + 2.0 * y_1 - 0.5 * y_2
        //   c3 = 0.5 * (y_2 - y_m1) + 1.5 * (y_0 - y_1)
        const half: Vec4 = @splat(0.5);
        const c0 = y_0;
        const c1 = half * (y_1 - y_m1);
        const c2 = y_m1 - @as(Vec4, @splat(2.5)) * y_0 + @as(Vec4, @splat(2.0)) * y_1 - half * y_2;
        const c3 = half * (y_2 - y_m1) + @as(Vec4, @splat(1.5)) * (y_0 - y_1);

        // Nested Horner evaluation
        const interp = ((c3 * frac + c2) * frac + c1) * frac + c0;

        // Air-absorption 1-pole lowpass + geometric spreading attenuation
        self.lp_state += air_alpha * (interp - self.lp_state);
        const wet = self.lp_state * distance_gain;

        const out_l = @reduce(.Add, wet * pan_l);
        const out_r = @reduce(.Add, wet * pan_r);
        return .{ out_l, out_r };
    }
};
