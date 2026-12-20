const std = @import("std");

pub const LinearSystem = struct {
    n: usize,
    k_digits: usize,
    a: []i64,
    b: []i64,
};

fn lcmU64(a: u64, b: u64) u64 {
    return (a / std.math.gcd(a, b)) * b;
}

/// 1. Scaled integer Hilbert-like system: A[i,j] = L / (i + j + 1)
/// Extremely ill-conditioned in floating point, exact via p-adic Dixon lifting.
pub fn buildScaledHilbert(alloc: std.mem.Allocator, n: usize, k_digits: usize) !LinearSystem {
    var lcm_val: u64 = 1;
    for (1..2 * n) |d| {
        lcm_val = lcmU64(lcm_val, @intCast(d));
    }
    const a = try alloc.alloc(i64, n * n);
    const b = try alloc.alloc(i64, n);
    for (0..n) |i| {
        for (0..n) |j| {
            const denom: u64 = @intCast(i + j + 1);
            a[i * n + j] = @intCast(lcm_val / denom);
        }
        b[i] = @as(i64, @intCast((i + 1) * 17)) - @as(i64, @intCast(n * 5));
    }
    return .{ .n = n, .k_digits = k_digits, .a = a, .b = b };
}

/// 2. Integer Vandermonde polynomial interpolation system: A[i,j] = x_i^j
pub fn buildVandermonde(alloc: std.mem.Allocator, n: usize, k_digits: usize) !LinearSystem {
    const a = try alloc.alloc(i64, n * n);
    const b = try alloc.alloc(i64, n);
    for (0..n) |i| {
        const x: i64 = @as(i64, @intCast(i)) - @as(i64, @intCast(n / 2));
        var pow: i64 = 1;
        for (0..n) |j| {
            a[i * n + j] = pow;
            pow *= x;
        }
        b[i] = @as(i64, @intCast((i * i * 31) % 997)) - 450;
    }
    return .{ .n = n, .k_digits = k_digits, .a = a, .b = b };
}

/// 3. Grounded Kirchhoff resistor-network Laplacian system (diagonally dominant SPD)
pub fn buildResistorNetwork(alloc: std.mem.Allocator, n: usize, k_digits: usize) !LinearSystem {
    const a = try alloc.alloc(i64, n * n);
    const b = try alloc.alloc(i64, n);
    @memset(a, 0);
    var state: u64 = 0x9E3779B97F4A7C15 ^ @as(u64, n);
    for (0..n) |i| {
        var diag: i64 = 1 + @as(i64, @intCast((i % 3) + 1)); // ground conductance
        const neighbors = [_]usize{
            (i + 1) % n,
            (i + 3) % n,
            (i + 7) % n,
        };
        for (neighbors) |nb| {
            if (nb == i) continue;
            state = state *% 6364136223846793005 +% 1442695040888963407;
            const cond: i64 = @intCast(((state >> 32) % 19) + 1);
            a[i * n + nb] -= cond;
            a[nb * n + i] -= cond;
            diag += cond;
            a[nb * n + nb] += cond;
        }
        a[i * n + i] += diag;
        b[i] = @as(i64, @intCast((i * 13 + 7) % 101)) - 50;
    }
    return .{ .n = n, .k_digits = k_digits, .a = a, .b = b };
}

/// 4. Dense Diophantine Padé-Hankel system with pseudo-random integer entries
pub fn buildPadeHankel(alloc: std.mem.Allocator, n: usize, k_digits: usize, seed: u64) !LinearSystem {
    const a = try alloc.alloc(i64, n * n);
    const b = try alloc.alloc(i64, n);
    var s = seed;
    for (0..n) |i| {
        for (0..n) |j| {
            s = s *% 6364136223846793005 +% 1442695040888963407;
            const v: i64 = @as(i64, @intCast((s >> 40) % 2001)) - 1000;
            a[i * n + j] = v + if (i == j) @as(i64, 513) else 0;
        }
        s = s *% 6364136223846793005 +% 1442695040888963407;
        b[i] = @as(i64, @intCast((s >> 36) % 4099)) - 2048;
    }
    return .{ .n = n, .k_digits = k_digits, .a = a, .b = b };
}
