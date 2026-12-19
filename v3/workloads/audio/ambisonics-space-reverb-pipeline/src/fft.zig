const std = @import("std");
const math = std.math;

pub const FFT_SIZE: usize = 256;
pub const HOP_SIZE: usize = 128;
pub const LOG2_N: usize = 8;

pub const Fft256 = struct {
    bitrev: [FFT_SIZE]u16,
    tw_re: [FFT_SIZE / 2]f32,
    tw_im: [FFT_SIZE / 2]f32,

    pub fn init() Fft256 {
        var f: Fft256 = undefined;
        for (0..FFT_SIZE) |i| {
            var x: usize = i;
            var r: usize = 0;
            for (0..LOG2_N) |_| {
                r = (r << 1) | (x & 1);
                x >>= 1;
            }
            f.bitrev[i] = @intCast(r);
        }
        const two_pi_over_n: f64 = -2.0 * math.pi / @as(f64, FFT_SIZE);
        for (0..FFT_SIZE / 2) |k| {
            const ang = two_pi_over_n * @as(f64, @floatFromInt(k));
            f.tw_re[k] = @floatCast(@cos(ang));
            f.tw_im[k] = @floatCast(@sin(ang));
        }
        return f;
    }

    /// In-place radix-2 Cooley-Tukey FFT on split real/imag arrays (SIMD-accelerated for stage >= 4).
    pub fn forward(self: *const Fft256, re: *[FFT_SIZE]f32, im: *[FFT_SIZE]f32) void {
        self.transform(re, im, false);
    }

    /// In-place inverse radix-2 FFT with 1/N scaling.
    pub fn inverse(self: *const Fft256, re: *[FFT_SIZE]f32, im: *[FFT_SIZE]f32) void {
        self.transform(re, im, true);
        const Vec4 = @Vector(4, f32);
        const inv_n: Vec4 = @splat(1.0 / @as(f32, FFT_SIZE));
        var i: usize = 0;
        while (i < FFT_SIZE) : (i += 4) {
            const vr: Vec4 = re[i..][0..4].*;
            const vi: Vec4 = im[i..][0..4].*;
            re[i..][0..4].* = vr * inv_n;
            im[i..][0..4].* = vi * inv_n;
        }
    }

    fn transform(self: *const Fft256, re: *[FFT_SIZE]f32, im: *[FFT_SIZE]f32, invert: bool) void {
        // Bit-reversal permutation
        for (0..FFT_SIZE) |i| {
            const j = self.bitrev[i];
            if (i < j) {
                std.mem.swap(f32, &re[i], &re[j]);
                std.mem.swap(f32, &im[i], &im[j]);
            }
        }

        const sign: f32 = if (invert) -1.0 else 1.0;

        // Stage 1 (half = 1, twiddle = (1, 0))
        {
            var i: usize = 0;
            while (i < FFT_SIZE) : (i += 2) {
                const ur = re[i];
                const ui = im[i];
                const vr = re[i + 1];
                const vi = im[i + 1];
                re[i] = ur + vr;
                im[i] = ui + vi;
                re[i + 1] = ur - vr;
                im[i + 1] = ui - vi;
            }
        }

        // Stage 2 (half = 2, twiddles = (1,0), (0, -sign))
        {
            var i: usize = 0;
            while (i < FFT_SIZE) : (i += 4) {
                // j = 0
                const u0r = re[i];
                const u0i = im[i];
                const v0r = re[i + 2];
                const v0i = im[i + 2];
                re[i] = u0r + v0r;
                im[i] = u0i + v0i;
                re[i + 2] = u0r - v0r;
                im[i + 2] = u0i - v0i;

                // j = 1: W = (0, -sign) => t = (v_i * sign, -v_r * sign)
                const u1r = re[i + 1];
                const u1i = im[i + 1];
                const v1r = re[i + 3];
                const v1i = im[i + 3];
                const tr = v1i * sign;
                const ti = -v1r * sign;
                re[i + 1] = u1r + tr;
                im[i + 1] = u1i + ti;
                re[i + 3] = u1r - tr;
                im[i + 3] = u1i - ti;
            }
        }

        // Stages 3..8 (half = 4, 8, 16, 32, 64, 128) vectorized 4-wide
        const Vec4 = @Vector(4, f32);
        const vsign: Vec4 = @splat(sign);
        var half: usize = 4;
        var stride: usize = FFT_SIZE / 8;
        while (half < FFT_SIZE) : ({
            half <<= 1;
            stride >>= 1;
        }) {
            const step = half << 1;
            var base: usize = 0;
            while (base < FFT_SIZE) : (base += step) {
                var j: usize = 0;
                while (j < half) : (j += 4) {
                    const tw_idx0 = j * stride;
                    const wr = Vec4{
                        self.tw_re[tw_idx0],
                        self.tw_re[tw_idx0 + stride],
                        self.tw_re[tw_idx0 + 2 * stride],
                        self.tw_re[tw_idx0 + 3 * stride],
                    };
                    const wi = Vec4{
                        self.tw_im[tw_idx0],
                        self.tw_im[tw_idx0 + stride],
                        self.tw_im[tw_idx0 + 2 * stride],
                        self.tw_im[tw_idx0 + 3 * stride],
                    } * vsign;

                    const ur: Vec4 = re[base + j ..][0..4].*;
                    const ui: Vec4 = im[base + j ..][0..4].*;
                    const vr: Vec4 = re[base + j + half ..][0..4].*;
                    const vi: Vec4 = im[base + j + half ..][0..4].*;

                    const tr = vr * wr - vi * wi;
                    const ti = vr * wi + vi * wr;

                    re[base + j ..][0..4].* = ur + tr;
                    im[base + j ..][0..4].* = ui + ti;
                    re[base + j + half ..][0..4].* = ur - tr;
                    im[base + j + half ..][0..4].* = ui - ti;
                }
            }
        }
    }
};
