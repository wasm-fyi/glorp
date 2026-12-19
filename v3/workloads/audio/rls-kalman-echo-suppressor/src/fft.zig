const std = @import("std");

pub const FFT_N: usize = 512;
pub const HALF_N: usize = FFT_N / 2;

pub const Fft512 = struct {
    cos_tw: [HALF_N]f32,
    sin_tw: [HALF_N]f32,

    pub fn init() Fft512 {
        var self: Fft512 = undefined;
        const two_pi: f64 = 2.0 * std.math.pi;
        for (0..HALF_N) |k| {
            const ang: f64 = -two_pi * @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(FFT_N));
            self.cos_tw[k] = @floatCast(std.math.cos(ang));
            self.sin_tw[k] = @floatCast(std.math.sin(ang));
        }
        return self;
    }

    pub fn forward(self: *const Fft512, re: *[FFT_N]f32, im: *[FFT_N]f32) void {
        self.transform(re, im, false);
    }

    pub fn inverse(self: *const Fft512, re: *[FFT_N]f32, im: *[FFT_N]f32) void {
        self.transform(re, im, true);
        const inv_n: f32 = 1.0 / @as(f32, @floatFromInt(FFT_N));
        for (0..FFT_N) |i| {
            re[i] *= inv_n;
            im[i] *= inv_n;
        }
    }

    fn transform(self: *const Fft512, re: *[FFT_N]f32, im: *[FFT_N]f32, is_inv: bool) void {
        var j: usize = 0;
        for (0..FFT_N) |i| {
            if (i < j) {
                const tr = re[i];
                const ti = im[i];
                re[i] = re[j];
                im[i] = im[j];
                re[j] = tr;
                im[j] = ti;
            }
            var bit: usize = HALF_N;
            while (bit > 0 and (j & bit) != 0) {
                j ^= bit;
                bit >>= 1;
            }
            j |= bit;
        }

        const sign: f32 = if (is_inv) -1.0 else 1.0;
        var step: usize = 2;
        var tw_step: usize = HALF_N;
        while (step <= FFT_N) : ({
            step <<= 1;
            tw_step >>= 1;
        }) {
            const half_step = step >> 1;
            var group: usize = 0;
            while (group < FFT_N) : (group += step) {
                var tw_idx: usize = 0;
                for (0..half_step) |k| {
                    const wr = self.cos_tw[tw_idx];
                    const wi = sign * self.sin_tw[tw_idx];
                    const i_even = group + k;
                    const i_odd = i_even + half_step;

                    const or_val = re[i_odd];
                    const oi_val = im[i_odd];
                    const tr = wr * or_val - wi * oi_val;
                    const ti = wr * oi_val + wi * or_val;

                    const er = re[i_even];
                    const ei = im[i_even];

                    re[i_even] = er + tr;
                    im[i_even] = ei + ti;
                    re[i_odd] = er - tr;
                    im[i_odd] = ei - ti;

                    tw_idx += tw_step;
                }
            }
        }
    }
};
