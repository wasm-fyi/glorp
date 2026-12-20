const std = @import("std");

pub const HALTON_DIMS: usize = 32;

pub const PRIMES = [HALTON_DIMS]u32{
    2,   3,   5,   7,   11,  13,  17,  19,
    23,  29,  31,  37,  41,  43,  47,  53,
    59,  61,  67,  71,  73,  79,  83,  89,
    97,  101, 103, 107, 109, 113, 127, 131,
};

/// Radical inverse in prime base `p` with deterministic Faure-style affine digit permutation
/// `(a * d + c) mod p` to break high-base linear correlations.
pub inline fn scrambledRadicalInverse(index: u32, dim: usize) f64 {
    const base = PRIMES[dim];
    const mult = ((@as(u32, @intCast(dim)) *% 2654435761) % (base - 1)) + 1;
    const shift = (@as(u32, @intCast(dim)) *% 1013904223) % base;

    var n = index;
    const inv_base: f64 = 1.0 / @as(f64, @floatFromInt(base));
    var factor: f64 = inv_base;
    var res: f64 = 0.0;

    while (n > 0) {
        const q = n / base;
        const digit = n - q * base;
        const perm_digit = (digit * mult + shift) % base;
        res += @as(f64, @floatFromInt(perm_digit)) * factor;
        n = q;
        factor *= inv_base;
    }
    return res;
}

pub fn evalHaltonPoint(index: u32, out: *[HALTON_DIMS]f64) void {
    for (0..HALTON_DIMS) |d| {
        out[d] = scrambledRadicalInverse(index, d);
    }
}
