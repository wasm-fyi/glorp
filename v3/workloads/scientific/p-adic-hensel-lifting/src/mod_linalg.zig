const std = @import("std");

/// Prime modulus p < 2^30 so 2*p fits in i32/u32 and products fit in u64 cleanly.
pub const PRIME: u64 = 1073741789;

pub inline fn modNorm(x: i64, p: u64) u32 {
    const ps: i64 = @intCast(p);
    var r = @rem(x, ps);
    if (r < 0) r += ps;
    return @intCast(r);
}

pub inline fn modAdd(a: u32, b: u32, p: u64) u32 {
    const s = @as(u64, a) + @as(u64, b);
    return @intCast(if (s >= p) s - p else s);
}

pub inline fn modSub(a: u32, b: u32, p: u64) u32 {
    return if (a >= b) a - b else @intCast(@as(u64, a) + p - @as(u64, b));
}

pub inline fn modMul(a: u32, b: u32, p: u64) u32 {
    return @intCast((@as(u64, a) * @as(u64, b)) % p);
}

pub fn modPow(base_in: u32, exp_in: u64, p: u64) u32 {
    var res: u64 = 1;
    var base: u64 = base_in % p;
    var exp = exp_in;
    while (exp > 0) {
        if ((exp & 1) != 0) {
            res = (res * base) % p;
        }
        base = (base * base) % p;
        exp >>= 1;
    }
    return @intCast(res);
}

pub fn modInv(a: u32, p: u64) u32 {
    return modPow(a, p - 2, p);
}

/// SIMD-accelerated modular dot product mod p using @Vector(4, u64) lanes.
pub fn modDotRow(row: []const u32, vec: []const u32, p: u64) u32 {
    const n = row.len;
    const Vec4 = @Vector(4, u64);
    var acc: Vec4 = .{ 0, 0, 0, 0 };
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const va: Vec4 = .{ row[i], row[i + 1], row[i + 2], row[i + 3] };
        const vb: Vec4 = .{ vec[i], vec[i + 1], vec[i + 2], vec[i + 3] };
        acc += va * vb;
        // Periodically reduce to avoid u64 overflow even for large n
        if ((i & 63) == 60) {
            const vp: Vec4 = @splat(p);
            acc = acc % vp;
        }
    }
    var sum: u64 = (acc[0] % p) + (acc[1] % p) + (acc[2] % p) + (acc[3] % p);
    while (i < n) : (i += 1) {
        sum += @as(u64, row[i]) * @as(u64, vec[i]);
    }
    return @intCast(sum % p);
}

/// Computes C = A^(-1) mod p via Gauss-Jordan elimination with partial pivoting.
/// Returns error.SingularMatrix if A is singular mod p.
pub fn invertMatrixModP(
    alloc: std.mem.Allocator,
    a_int: []const i64,
    n: usize,
    p: u64,
) ![]u32 {
    // Augmented [A | I] of size n x (2n)
    const width = 2 * n;
    const aug = try alloc.alloc(u32, n * width);
    for (0..n) |r| {
        for (0..n) |c| {
            aug[r * width + c] = modNorm(a_int[r * n + c], p);
        }
        for (0..n) |c| {
            aug[r * width + n + c] = if (r == c) 1 else 0;
        }
    }

    for (0..n) |col| {
        var piv_row: ?usize = null;
        for (col..n) |r| {
            if (aug[r * width + col] != 0) {
                piv_row = r;
                break;
            }
        }
        const pr = piv_row orelse return error.SingularMatrix;
        if (pr != col) {
            for (0..width) |k| {
                const tmp = aug[col * width + k];
                aug[col * width + k] = aug[pr * width + k];
                aug[pr * width + k] = tmp;
            }
        }

        const inv_piv = modInv(aug[col * width + col], p);
        for (col..width) |k| {
            aug[col * width + k] = modMul(aug[col * width + k], inv_piv, p);
        }

        for (0..n) |r| {
            if (r == col) continue;
            const factor = aug[r * width + col];
            if (factor == 0) continue;
            aug[r * width + col] = 0;
            // Vectorized row elimination in chunks of 4 where aligned
            var k: usize = col + 1;
            const Vec4 = @Vector(4, u64);
            const vf: Vec4 = @splat(factor);
            const vp: Vec4 = @splat(p);
            while (k + 4 <= width) : (k += 4) {
                const vr: Vec4 = .{ aug[r * width + k], aug[r * width + k + 1], aug[r * width + k + 2], aug[r * width + k + 3] };
                const vc: Vec4 = .{ aug[col * width + k], aug[col * width + k + 1], aug[col * width + k + 2], aug[col * width + k + 3] };
                const prod = (vc * vf) % vp;
                const diff = (vr + vp - prod) % vp;
                aug[r * width + k] = @intCast(diff[0]);
                aug[r * width + k + 1] = @intCast(diff[1]);
                aug[r * width + k + 2] = @intCast(diff[2]);
                aug[r * width + k + 3] = @intCast(diff[3]);
            }
            while (k < width) : (k += 1) {
                const sub = modMul(aug[col * width + k], factor, p);
                aug[r * width + k] = modSub(aug[r * width + k], sub, p);
            }
        }
    }

    const inv = try alloc.alloc(u32, n * n);
    for (0..n) |r| {
        @memcpy(inv[r * n .. (r + 1) * n], aug[r * width + n .. r * width + width]);
    }
    return inv;
}

/// Tail-recursive relaxed-simd checksum accumulator over modular inverse entries
pub fn relaxedMatrixFold(mat: []const u32, idx: usize, acc_in: @Vector(4, f32)) @Vector(4, f32) {
    if (idx + 4 > mat.len) {
        return acc_in;
    }
    const v: @Vector(4, f32) = .{
        @floatFromInt(mat[idx] & 0xFFFF),
        @floatFromInt(mat[idx + 1] & 0xFFFF),
        @floatFromInt(mat[idx + 2] & 0xFFFF),
        @floatFromInt(mat[idx + 3] & 0xFFFF),
    };
    const scale: @Vector(4, f32) = @splat(0.0009765625); // 2^-10, exact binary scale
    const next_acc = @mulAdd(@Vector(4, f32), v, scale, acc_in);
    return @call(.always_tail, relaxedMatrixFold, .{ mat, idx + 4, next_acc });
}
