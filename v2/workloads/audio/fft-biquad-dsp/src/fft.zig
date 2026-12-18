const std = @import("std");
const Vec4 = @import("biquad.zig").Vec4;

pub const N: usize = 256;
pub const LOG2_N: usize = 8;
pub const HALF_N: usize = N / 2;

const BITREV: [N]u8 = blk: {
    @setEvalBranchQuota(10000);
    var tbl: [N]u8 = undefined;
    for (0..N) |i| {
        var x: u8 = @intCast(i);
        var r: u8 = 0;
        for (0..LOG2_N) |_| {
            r = (r << 1) | (x & 1);
            x >>= 1;
        }
        tbl[i] = r;
    }
    break :blk tbl;
};

const TWIDDLE_COS: [HALF_N]f32 = blk: {
    @setEvalBranchQuota(10000);
    var tbl: [HALF_N]f32 = undefined;
    for (0..HALF_N) |k| {
        const angle = -2.0 * std.math.pi * @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(N));
        tbl[k] = @floatCast(@cos(angle));
    }
    break :blk tbl;
};

const TWIDDLE_SIN: [HALF_N]f32 = blk: {
    @setEvalBranchQuota(10000);
    var tbl: [HALF_N]f32 = undefined;
    for (0..HALF_N) |k| {
        const angle = -2.0 * std.math.pi * @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(N));
        tbl[k] = @floatCast(@sin(angle));
    }
    break :blk tbl;
};

/// Analysis/synthesis sqrt-Hann window for 50% overlap-add perfect reconstruction.
pub const SQRT_HANN: [N]f32 = blk: {
    @setEvalBranchQuota(10000);
    var tbl: [N]f32 = undefined;
    for (0..N) |i| {
        const phase = 2.0 * std.math.pi * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(N));
        const h = 0.5 * (1.0 - @cos(phase));
        tbl[i] = @floatCast(@sqrt(h));
    }
    break :blk tbl;
};

/// In-place 4-channel SIMD128 256-point radix-2 Cooley-Tukey FFT / IFFT.
pub fn fft256(re: *[N]Vec4, im: *[N]Vec4, comptime inverse: bool) void {
    // Bit-reversal permutation
    for (0..N) |i| {
        const j: usize = BITREV[i];
        if (i < j) {
            const tr = re[i];
            re[i] = re[j];
            re[j] = tr;
            const ti = im[i];
            im[i] = im[j];
            im[j] = ti;
        }
    }

    var half_size: usize = 1;
    var step: usize = HALF_N;
    while (half_size < N) : ({
        half_size <<= 1;
        step >>= 1;
    }) {
        const block_size = half_size << 1;
        var base: usize = 0;
        while (base < N) : (base += block_size) {
            var tw_idx: usize = 0;
            for (0..half_size) |k| {
                const wr: Vec4 = @splat(TWIDDLE_COS[tw_idx]);
                const wi: Vec4 = @splat(if (inverse) -TWIDDLE_SIN[tw_idx] else TWIDDLE_SIN[tw_idx]);
                tw_idx += step;

                const idx0 = base + k;
                const idx1 = idx0 + half_size;

                const ur = re[idx0];
                const ui = im[idx0];
                const vr = re[idx1];
                const vi = im[idx1];

                const tr = vr * wr - vi * wi;
                const ti = vr * wi + vi * wr;

                re[idx0] = ur + tr;
                im[idx0] = ui + ti;
                re[idx1] = ur - tr;
                im[idx1] = ui - ti;
            }
        }
    }

    if (inverse) {
        const inv_n: Vec4 = @splat(1.0 / @as(f32, @floatFromInt(N)));
        const eps: Vec4 = @splat(1.0e-18);
        const zero: Vec4 = @splat(0.0);
        for (0..N) |i| {
            const r = re[i] * inv_n;
            const m = im[i] * inv_n;
            re[i] = @select(f32, @abs(r) < eps, zero, r);
            im[i] = @select(f32, @abs(m) < eps, zero, m);
        }
    }
}

/// Frequency-domain spectral tilt + soft noise-gate + magnitude checksum accumulator.
pub fn processSpectrum(re: *[N]Vec4, im: *[N]Vec4) Vec4 {
    var energy_acc: Vec4 = @splat(0.0);
    const eps: Vec4 = @splat(1.0e-12);
    const floor_thresh: Vec4 = @splat(0.18);
    const one: Vec4 = @splat(1.0);

    for (0..N) |k| {
        const bin_dist: usize = if (k <= HALF_N) k else N - k;
        const mag2 = re[k] * re[k] + im[k] * im[k];
        const mag = @sqrt(mag2 + eps);
        energy_acc += mag;

        // Gentle spectral tilt + soft-knee dynamic gate
        const norm_f = @as(f32, @floatFromInt(bin_dist)) * (1.0 / @as(f32, @floatFromInt(HALF_N)));
        const tilt: Vec4 = @splat(0.85 + 0.35 * norm_f - 0.15 * norm_f * norm_f);
        const ratio = mag / (mag + floor_thresh);
        const gain = tilt * (one * @as(Vec4, @splat(0.35)) + ratio * @as(Vec4, @splat(0.65)));

        re[k] *= gain;
        im[k] *= gain;
    }

    return energy_acc;
}
