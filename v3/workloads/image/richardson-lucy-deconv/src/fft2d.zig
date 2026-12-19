const std = @import("std");

pub const N: usize = 128;
pub const N_PIXELS: usize = N * N;

pub fn fft1d(re: []f32, im: []f32, len: usize, inverse: bool) void {
    // Bit-reversal permutation
    var j: usize = 0;
    for (1..len) |i| {
        var bit = len >> 1;
        while ((j & bit) != 0) {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if (i < j) {
            const tr = re[i];
            re[i] = re[j];
            re[j] = tr;
            const ti = im[i];
            im[i] = im[j];
            im[j] = ti;
        }
    }

    const sign: f32 = if (inverse) 1.0 else -1.0;
    var step: usize = 2;
    while (step <= len) : (step <<= 1) {
        const half = step >> 1;
        const theta = sign * (2.0 * std.math.pi / @as(f32, @floatFromInt(step)));
        const wpr = @cos(theta);
        const wpi = @sin(theta);

        var k: usize = 0;
        while (k < len) : (k += step) {
            var wr: f32 = 1.0;
            var wi: f32 = 0.0;
            for (0..half) |m| {
                const idx0 = k + m;
                const idx1 = idx0 + half;
                const tr = @mulAdd(f32, wr, re[idx1], -wi * im[idx1]);
                const ti = @mulAdd(f32, wr, im[idx1], wi * re[idx1]);
                re[idx1] = re[idx0] - tr;
                im[idx1] = im[idx0] - ti;
                re[idx0] += tr;
                im[idx0] += ti;

                const next_wr = @mulAdd(f32, wr, wpr, -wi * wpi);
                wi = @mulAdd(f32, wr, wpi, wi * wpr);
                wr = next_wr;
            }
        }
    }

    if (inverse) {
        const inv_n: f32 = 1.0 / @as(f32, @floatFromInt(len));
        const v_inv: @Vector(4, f32) = @splat(inv_n);
        var idx: usize = 0;
        while (idx + 4 <= len) : (idx += 4) {
            const vr: @Vector(4, f32) = re[idx..][0..4].*;
            const vi: @Vector(4, f32) = im[idx..][0..4].*;
            re[idx..][0..4].* = vr * v_inv;
            im[idx..][0..4].* = vi * v_inv;
        }
    }
}

pub fn fft2d(re: []f32, im: []f32, col_re: []f32, col_im: []f32, inverse: bool) void {
    // Row transforms
    for (0..N) |y| {
        const off = y * N;
        fft1d(re[off .. off + N], im[off .. off + N], N, inverse);
    }

    // Column transforms
    for (0..N) |x| {
        for (0..N) |y| {
            const idx = y * N + x;
            col_re[y] = re[idx];
            col_im[y] = im[idx];
        }
        fft1d(col_re, col_im, N, inverse);
        for (0..N) |y| {
            const idx = y * N + x;
            re[idx] = col_re[y];
            im[idx] = col_im[y];
        }
    }
}

pub fn complexMulPlanes(
    a_re: []const f32,
    a_im: []const f32,
    b_re: []const f32,
    b_im: []const f32,
    out_re: []f32,
    out_im: []f32,
    conj_b: bool,
) void {
    var i: usize = 0;
    const b_sign: @Vector(4, f32) = if (conj_b) @splat(-1.0) else @splat(1.0);
    while (i + 4 <= N_PIXELS) : (i += 4) {
        const ar: @Vector(4, f32) = a_re[i..][0..4].*;
        const ai: @Vector(4, f32) = a_im[i..][0..4].*;
        const br: @Vector(4, f32) = b_re[i..][0..4].*;
        const bi: @Vector(4, f32) = b_im[i..][0..4].* * b_sign;
        out_re[i..][0..4].* = @mulAdd(@Vector(4, f32), ar, br, -(ai * bi));
        out_im[i..][0..4].* = @mulAdd(@Vector(4, f32), ar, bi, ai * br);
    }
}
