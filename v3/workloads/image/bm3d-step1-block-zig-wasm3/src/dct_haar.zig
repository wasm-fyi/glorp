const std = @import("std");

pub const PATCH_W: usize = 8;
pub const PATCH_SIZE: usize = 64;
pub const MAX_GROUP: usize = 16;

pub const Vec4 = @Vector(4, f32);
pub const Vec8 = @Vector(8, f32);

/// Orthonormal 8x8 DCT-II basis matrix (rows = frequency k, cols = spatial n)
pub const DCT8: [8][8]f32 = initDctMatrix();

/// Transpose of DCT8 for separable inverse DCT
pub const IDCT8: [8][8]f32 = initIdctMatrix();

/// 2D Kaiser window (beta = 2.0) for smooth patch aggregation without block seams
pub const KAISER8: [64]f32 = initKaiser8();

fn initDctMatrix() [8][8]f32 {
    @setEvalBranchQuota(10000);
    var m: [8][8]f32 = undefined;
    const pi = std.math.pi;
    for (0..8) |k| {
        const alpha: f32 = if (k == 0) @sqrt(1.0 / 8.0) else @sqrt(2.0 / 8.0);
        for (0..8) |n| {
            const angle = pi * (2.0 * @as(f32, @floatFromInt(n)) + 1.0) * @as(f32, @floatFromInt(k)) / 16.0;
            m[k][n] = alpha * @cos(angle);
        }
    }
    return m;
}

fn initIdctMatrix() [8][8]f32 {
    @setEvalBranchQuota(10000);
    const d = initDctMatrix();
    var m: [8][8]f32 = undefined;
    for (0..8) |r| {
        for (0..8) |c| {
            m[r][c] = d[c][r];
        }
    }
    return m;
}

fn besselI0(x: f32) f32 {
    var sum: f32 = 1.0;
    var term: f32 = 1.0;
    const y = (x * x) * 0.25;
    for (1..12) |k| {
        const fk: f32 = @floatFromInt(k);
        term *= y / (fk * fk);
        sum += term;
    }
    return sum;
}

fn initKaiser8() [64]f32 {
    @setEvalBranchQuota(10000);
    const beta: f32 = 2.0;
    const inv_i0 = 1.0 / besselI0(beta);
    var k1d: [8]f32 = undefined;
    for (0..8) |i| {
        const t = (2.0 * @as(f32, @floatFromInt(i)) / 7.0) - 1.0;
        const arg = beta * @sqrt(@max(0.0, 1.0 - t * t));
        k1d[i] = besselI0(arg) * inv_i0;
    }
    var k2d: [64]f32 = undefined;
    for (0..8) |y| {
        for (0..8) |x| {
            k2d[y * 8 + x] = k1d[y] * k1d[x];
        }
    }
    return k2d;
}

/// Forward 2D orthonormal 8x8 DCT using SIMD128 vectors: out = DCT8 * in * DCT8^T
pub fn dct2dForward(src: *const [64]f32, dst: *[64]f32) void {
    var tmp: [64]f32 = undefined;

    // Row transform: tmp[r, k] = sum_n src[r, n] * DCT8[k, n]
    for (0..8) |r| {
        const row: Vec8 = src[r * 8 ..][0..8].*;
        for (0..8) |k| {
            const basis: Vec8 = DCT8[k];
            const prod = row * basis;
            tmp[r * 8 + k] = @reduce(.Add, prod);
        }
    }

    // Column transform: dst[ky, kx] = sum_r DCT8[ky, r] * tmp[r, kx]
    for (0..8) |ky| {
        var acc_lo: Vec4 = @splat(0.0);
        var acc_hi: Vec4 = @splat(0.0);
        for (0..8) |r| {
            const w: Vec4 = @splat(DCT8[ky][r]);
            const vlo: Vec4 = tmp[r * 8 ..][0..4].*;
            const vhi: Vec4 = tmp[r * 8 + 4 ..][0..4].*;
            acc_lo += w * vlo;
            acc_hi += w * vhi;
        }
        dst[ky * 8 ..][0..4].* = acc_lo;
        dst[ky * 8 + 4 ..][0..4].* = acc_hi;
    }
}

/// Inverse 2D orthonormal 8x8 DCT using SIMD128 vectors: out = DCT8^T * in * DCT8
pub fn dct2dInverse(src: *const [64]f32, dst: *[64]f32) void {
    var tmp: [64]f32 = undefined;

    // Row transform with IDCT8 (transposed basis)
    for (0..8) |r| {
        const row: Vec8 = src[r * 8 ..][0..8].*;
        for (0..8) |c| {
            const basis: Vec8 = IDCT8[c];
            const prod = row * basis;
            tmp[r * 8 + c] = @reduce(.Add, prod);
        }
    }

    // Column transform with IDCT8
    for (0..8) |y| {
        var acc_lo: Vec4 = @splat(0.0);
        var acc_hi: Vec4 = @splat(0.0);
        for (0..8) |ky| {
            const w: Vec4 = @splat(IDCT8[y][ky]);
            const vlo: Vec4 = tmp[ky * 8 ..][0..4].*;
            const vhi: Vec4 = tmp[ky * 8 + 4 ..][0..4].*;
            acc_lo += w * vlo;
            acc_hi += w * vhi;
        }
        dst[y * 8 ..][0..4].* = acc_lo;
        dst[y * 8 + 4 ..][0..4].* = acc_hi;
    }
}

/// Orthonormal 1D Haar forward transform along group dimension `n` (power of 2 <= 16)
/// operating across all 64 spatial DCT frequencies in Vec4 SIMD chunks.
pub fn haar1dForwardGroup(stack: *[MAX_GROUP][64]f32, n: usize) void {
    const inv_sqrt2: Vec4 = @splat(0.7071067811865475);
    var scratch: [MAX_GROUP]Vec4 = undefined;

    var base: usize = 0;
    while (base < 64) : (base += 4) {
        var len = n;
        for (0..n) |i| {
            scratch[i] = stack[i][base..][0..4].*;
        }
        var temp: [MAX_GROUP]Vec4 = undefined;
        while (len > 1) {
            const half = len >> 1;
            for (0..half) |i| {
                const a = scratch[2 * i];
                const b = scratch[2 * i + 1];
                temp[i] = (a + b) * inv_sqrt2;
                temp[half + i] = (a - b) * inv_sqrt2;
            }
            for (0..len) |i| {
                scratch[i] = temp[i];
            }
            len = half;
        }
        for (0..n) |i| {
            stack[i][base..][0..4].* = scratch[i];
        }
    }
}

/// Orthonormal 1D Haar inverse transform along group dimension `n` (power of 2 <= 16).
pub fn haar1dInverseGroup(stack: *[MAX_GROUP][64]f32, n: usize) void {
    const inv_sqrt2: Vec4 = @splat(0.7071067811865475);
    var scratch: [MAX_GROUP]Vec4 = undefined;
    var temp: [MAX_GROUP]Vec4 = undefined;

    var base: usize = 0;
    while (base < 64) : (base += 4) {
        for (0..n) |i| {
            scratch[i] = stack[i][base..][0..4].*;
        }
        var len: usize = 2;
        while (len <= n) : (len <<= 1) {
            const half = len >> 1;
            for (0..half) |i| {
                const a = scratch[i];
                const b = scratch[half + i];
                temp[2 * i] = (a + b) * inv_sqrt2;
                temp[2 * i + 1] = (a - b) * inv_sqrt2;
            }
            for (0..len) |i| {
                scratch[i] = temp[i];
            }
        }
        for (0..n) |i| {
            stack[i][base..][0..4].* = scratch[i];
        }
    }
}
