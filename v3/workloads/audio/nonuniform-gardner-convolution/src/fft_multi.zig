const std = @import("std");
const math = std.math;

pub const MAX_FFT_SIZE: usize = 2048;

/// Multi-size radix-2 Cooley-Tukey FFT/IFFT engine supporting N in {128, 256, 512, 1024, 2048}
/// with a shared master twiddle table and 4-wide SIMD butterflies.
pub const MultiFft = struct {
    tw_re: [MAX_FFT_SIZE / 2]f32,
    tw_im: [MAX_FFT_SIZE / 2]f32,

    pub fn init() MultiFft {
        var f: MultiFft = undefined;
        const step: f64 = -2.0 * math.pi / @as(f64, MAX_FFT_SIZE);
        for (0..MAX_FFT_SIZE / 2) |k| {
            const ang = step * @as(f64, @floatFromInt(k));
            f.tw_re[k] = @floatCast(@cos(ang));
            f.tw_im[k] = @floatCast(@sin(ang));
        }
        return f;
    }

    pub fn forward(self: *const MultiFft, re: []f32, im: []f32, comptime n: usize) void {
        self.transform(re[0..n], im[0..n], n, false);
    }

    pub fn inverse(self: *const MultiFft, re: []f32, im: []f32, comptime n: usize) void {
        self.transform(re[0..n], im[0..n], n, true);
        const Vec4 = @Vector(4, f32);
        const inv_n: Vec4 = @splat(1.0 / @as(f32, n));
        var i: usize = 0;
        while (i < n) : (i += 4) {
            const vr: Vec4 = re[i..][0..4].*;
            const vi: Vec4 = im[i..][0..4].*;
            re[i..][0..4].* = vr * inv_n;
            im[i..][0..4].* = vi * inv_n;
        }
    }

    fn transform(self: *const MultiFft, re: []f32, im: []f32, comptime n: usize, invert: bool) void {
        const log2_n: u5 = comptime @intCast(math.log2_int(usize, n));

        // In-place bit-reversal permutation
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const j: usize = @bitReverse(@as(u32, @intCast(i))) >> @intCast(32 - @as(u6, log2_n));
            if (i < j) {
                std.mem.swap(f32, &re[i], &re[j]);
                std.mem.swap(f32, &im[i], &im[j]);
            }
        }

        const sign: f32 = if (invert) -1.0 else 1.0;

        // Stage 1: half = 1
        {
            var k: usize = 0;
            while (k < n) : (k += 2) {
                const ur = re[k];
                const ui = im[k];
                const vr = re[k + 1];
                const vi = im[k + 1];
                re[k] = ur + vr;
                im[k] = ui + vi;
                re[k + 1] = ur - vr;
                im[k + 1] = ui - vi;
            }
        }

        // Stage 2: half = 2
        {
            var k: usize = 0;
            while (k < n) : (k += 4) {
                const u0r = re[k];
                const u0i = im[k];
                const v0r = re[k + 2];
                const v0i = im[k + 2];
                re[k] = u0r + v0r;
                im[k] = u0i + v0i;
                re[k + 2] = u0r - v0r;
                im[k + 2] = u0i - v0i;

                const u1r = re[k + 1];
                const u1i = im[k + 1];
                const v1r = re[k + 3];
                const v1i = im[k + 3];
                const tr = v1i * sign;
                const ti = -v1r * sign;
                re[k + 1] = u1r + tr;
                im[k + 1] = u1i + ti;
                re[k + 3] = u1r - tr;
                im[k + 3] = u1i - ti;
            }
        }

        // Stages >= 3 (half = 4 .. n/2): 4-wide SIMD butterflies
        const Vec4 = @Vector(4, f32);
        const vsign: Vec4 = @splat(sign);
        var half: usize = 4;
        var tw_stride: usize = MAX_FFT_SIZE / 8;
        while (half < n) : ({
            half <<= 1;
            tw_stride >>= 1;
        }) {
            const step = half << 1;
            var base: usize = 0;
            while (base < n) : (base += step) {
                var j: usize = 0;
                while (j < half) : (j += 4) {
                    const idx0 = j * tw_stride;
                    const wr = Vec4{
                        self.tw_re[idx0],
                        self.tw_re[idx0 + tw_stride],
                        self.tw_re[idx0 + 2 * tw_stride],
                        self.tw_re[idx0 + 3 * tw_stride],
                    };
                    const wi = Vec4{
                        self.tw_im[idx0],
                        self.tw_im[idx0 + tw_stride],
                        self.tw_im[idx0 + 2 * tw_stride],
                        self.tw_im[idx0 + 3 * tw_stride],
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
