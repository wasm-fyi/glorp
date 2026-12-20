const std = @import("std");

/// In-place 1D radix-2 Cooley-Tukey FFT on strided slices of length N (power of 2).
pub fn fft1dStrided(
    re: []f64,
    im: []f64,
    offset: usize,
    stride: usize,
    n: usize,
    inverse: bool,
    cos_tab: []const f64,
    sin_tab: []const f64,
) void {
    // Bit-reversal permutation
    var j: usize = 0;
    for (1..n) |i| {
        var bit = n >> 1;
        while ((j & bit) != 0) : (bit >>= 1) {
            j ^= bit;
        }
        j ^= bit;
        if (i < j) {
            const ia = offset + i * stride;
            const ib = offset + j * stride;
            const tr = re[ia];
            re[ia] = re[ib];
            re[ib] = tr;
            const ti = im[ia];
            im[ia] = im[ib];
            im[ib] = ti;
        }
    }

    const sign: f64 = if (inverse) 1.0 else -1.0;
    var len: usize = 2;
    while (len <= n) : (len <<= 1) {
        const half = len >> 1;
        const step = n / len;
        var i: usize = 0;
        while (i < n) : (i += len) {
            for (0..half) |k| {
                const tw_idx = k * step;
                const wr = cos_tab[tw_idx];
                const wi = sign * sin_tab[tw_idx];

                const idx1 = offset + (i + k) * stride;
                const idx2 = offset + (i + k + half) * stride;

                const ur = re[idx1];
                const ui = im[idx1];
                const vr = re[idx2] * wr - im[idx2] * wi;
                const vi = re[idx2] * wi + im[idx2] * wr;

                re[idx1] = ur + vr;
                im[idx1] = ui + vi;
                re[idx2] = ur - vr;
                im[idx2] = ui - vi;
            }
        }
    }

    if (inverse) {
        const inv_n = 1.0 / @as(f64, @floatFromInt(n));
        for (0..n) |i| {
            const idx = offset + i * stride;
            re[idx] *= inv_n;
            im[idx] *= inv_n;
        }
    }
}

/// 3D separable complex FFT/IFFT over an N x N x N cubic grid (N power of 2).
pub fn fft3d(
    alloc: std.mem.Allocator,
    re: []f64,
    im: []f64,
    n: usize,
    inverse: bool,
) !void {
    const half_n = n / 2;
    const cos_tab = try alloc.alloc(f64, half_n);
    const sin_tab = try alloc.alloc(f64, half_n);
    defer alloc.free(cos_tab);
    defer alloc.free(sin_tab);

    const two_pi_over_n = 2.0 * std.math.pi / @as(f64, @floatFromInt(n));
    for (0..half_n) |k| {
        const ang = two_pi_over_n * @as(f64, @floatFromInt(k));
        cos_tab[k] = @cos(ang);
        sin_tab[k] = @sin(ang);
    }

    const n2 = n * n;

    // Transform along Z (stride = 1)
    for (0..n) |x| {
        for (0..n) |y| {
            const off = (x * n + y) * n;
            fft1dStrided(re, im, off, 1, n, inverse, cos_tab, sin_tab);
        }
    }

    // Transform along Y (stride = n)
    for (0..n) |x| {
        for (0..n) |z| {
            const off = x * n2 + z;
            fft1dStrided(re, im, off, n, n, inverse, cos_tab, sin_tab);
        }
    }

    // Transform along X (stride = n*n)
    for (0..n) |y| {
        for (0..n) |z| {
            const off = y * n + z;
            fft1dStrided(re, im, off, n2, n, inverse, cos_tab, sin_tab);
        }
    }
}
