const std = @import("std");

pub const N: usize = 64;
pub const LOG2_N: usize = 6;
pub const GRID_SIZE: usize = N * N;

pub const Vec4f = @Vector(4, f32);
pub const Vec4i = @Vector(4, i32);

pub const ComplexField = struct {
    re: []f32,
    im: []f32,

    pub fn init(alloc: std.mem.Allocator) !ComplexField {
        return .{
            .re = try alloc.alloc(f32, GRID_SIZE),
            .im = try alloc.alloc(f32, GRID_SIZE),
        };
    }

    pub fn clear(self: *ComplexField) void {
        @memset(self.re, 0.0);
        @memset(self.im, 0.0);
    }

    pub fn copyFrom(self: *ComplexField, other: *const ComplexField) void {
        @memcpy(self.re, other.re);
        @memcpy(self.im, other.im);
    }

    pub fn totalEnergy(self: *const ComplexField) f32 {
        var acc: Vec4f = @splat(0.0);
        var i: usize = 0;
        while (i + 4 <= GRID_SIZE) : (i += 4) {
            const vr: Vec4f = self.re[i..][0..4].*;
            const vi: Vec4f = self.im[i..][0..4].*;
            acc += vr * vr + vi * vi;
        }
        return @reduce(.Add, acc);
    }
};

fn bitReverse(x: usize, bits: usize) usize {
    var v = x;
    var r: usize = 0;
    for (0..bits) |_| {
        r = (r << 1) | (v & 1);
        v >>= 1;
    }
    return r;
}

/// 4-column-batched SIMD 1D radix-2 Cooley-Tukey FFT along the vertical (row) axis.
/// Processes 4 adjacent columns (c..c+3) simultaneously in 128-bit SIMD lanes.
fn fftColumnsSimd(re: []f32, im: []f32, inverse: bool) void {
    // 1. Bit-reversal permutation across rows in 4-column SIMD chunks
    var r: usize = 0;
    while (r < N) : (r += 1) {
        const rev = bitReverse(r, LOG2_N);
        if (r < rev) {
            const rowA = r * N;
            const rowB = rev * N;
            var c: usize = 0;
            while (c < N) : (c += 4) {
                const ar: Vec4f = re[rowA + c ..][0..4].*;
                const ai: Vec4f = im[rowA + c ..][0..4].*;
                const br: Vec4f = re[rowB + c ..][0..4].*;
                const bi: Vec4f = im[rowB + c ..][0..4].*;
                re[rowA + c ..][0..4].* = br;
                im[rowA + c ..][0..4].* = bi;
                re[rowB + c ..][0..4].* = ar;
                im[rowB + c ..][0..4].* = ai;
            }
        }
    }

    // 2. Cooley-Tukey butterfly stages
    const sign: f32 = if (inverse) 1.0 else -1.0;
    var len: usize = 2;
    while (len <= N) : (len <<= 1) {
        const half = len >> 1;
        const step_ang: f32 = sign * (2.0 * std.math.pi / @as(f32, @floatFromInt(len)));
        const w_step_r = @cos(step_ang);
        const w_step_i = @sin(step_ang);

        var start: usize = 0;
        while (start < N) : (start += len) {
            var wr_s: f32 = 1.0;
            var wi_s: f32 = 0.0;
            var k: usize = 0;
            while (k < half) : (k += 1) {
                const wr: Vec4f = @splat(wr_s);
                const wi: Vec4f = @splat(wi_s);
                const row0 = (start + k) * N;
                const row1 = (start + k + half) * N;

                var c: usize = 0;
                while (c < N) : (c += 4) {
                    const ur: Vec4f = re[row0 + c ..][0..4].*;
                    const ui: Vec4f = im[row0 + c ..][0..4].*;
                    const vr: Vec4f = re[row1 + c ..][0..4].*;
                    const vi: Vec4f = im[row1 + c ..][0..4].*;

                    const tr = vr * wr - vi * wi;
                    const ti = vr * wi + vi * wr;

                    re[row0 + c ..][0..4].* = ur + tr;
                    im[row0 + c ..][0..4].* = ui + ti;
                    re[row1 + c ..][0..4].* = ur - tr;
                    im[row1 + c ..][0..4].* = ui - ti;
                }

                const next_wr = wr_s * w_step_r - wi_s * w_step_i;
                const next_wi = wr_s * w_step_i + wi_s * w_step_r;
                wr_s = next_wr;
                wi_s = next_wi;
            }
        }
    }
}

fn transposeSquare(buf: []f32) void {
    var r: usize = 0;
    while (r < N) : (r += 1) {
        var c: usize = r + 1;
        while (c < N) : (c += 1) {
            const a = r * N + c;
            const b = c * N + r;
            const tmp = buf[a];
            buf[a] = buf[b];
            buf[b] = tmp;
        }
    }
}

pub fn fft2d(field: *ComplexField, inverse: bool) void {
    // Transform columns in 4-wide SIMD batches
    fftColumnsSimd(field.re, field.im, inverse);
    // Transpose, transform rows in 4-wide SIMD batches, transpose back
    transposeSquare(field.re);
    transposeSquare(field.im);
    fftColumnsSimd(field.re, field.im, inverse);
    transposeSquare(field.re);
    transposeSquare(field.im);

    if (inverse) {
        const inv_n2: Vec4f = @splat(1.0 / @as(f32, @floatFromInt(GRID_SIZE)));
        var i: usize = 0;
        while (i + 4 <= GRID_SIZE) : (i += 4) {
            const vr: Vec4f = field.re[i..][0..4].*;
            const vi: Vec4f = field.im[i..][0..4].*;
            field.re[i..][0..4].* = vr * inv_n2;
            field.im[i..][0..4].* = vi * inv_n2;
        }
    }
}

/// Computes deterministic spatial hash using saturating float-to-int SIMD vectors.
pub fn quantizeHashField(field: *const ComplexField, seed: u64) u64 {
    var h: u64 = seed;
    const scale: Vec4f = @splat(8192.0);
    const v_min: Vec4f = @splat(-1.0e7);
    const v_max: Vec4f = @splat(1.0e7);
    var i: usize = 0;
    while (i + 4 <= GRID_SIZE) : (i += 4) {
        const vr: Vec4f = std.math.clamp(field.re[i..][0..4].* * scale, v_min, v_max);
        const vi: Vec4f = std.math.clamp(field.im[i..][0..4].* * scale, v_min, v_max);
        const qr: Vec4i = @intFromFloat(vr);
        const qi: Vec4i = @intFromFloat(vi);
        const ar: [4]i32 = qr;
        const ai: [4]i32 = qi;
        inline for (0..4) |lane| {
            const ur: u64 = @as(u32, @bitCast(ar[lane]));
            const ui: u64 = @as(u32, @bitCast(ai[lane]));
            h ^= (ur << 32) | ui;
            h *%= 1099511628211;
        }
    }
    return h;
}
