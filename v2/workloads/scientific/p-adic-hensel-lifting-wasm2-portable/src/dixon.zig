const std = @import("std");
const BigInt = @import("bigint.zig").BigInt;
const mod_linalg = @import("mod_linalg.zig");

pub const Rational = struct {
    num: BigInt,
    den: BigInt,
};

pub const DixonResult = struct {
    solution: []Rational,
    lcm_den: BigInt,
    digits_lifted: usize,
    prime_used: u64,
    inv_fold: f32,
};

/// Wang's rational reconstruction: given 0 <= x < M and bound = floor(sqrt(M/2)),
/// recovers unique (u, v) with v > 0, |u| <= bound, v <= bound, u/v === x (mod M).
fn rationalReconstruct(
    alloc: std.mem.Allocator,
    x: BigInt,
    modulus: BigInt,
    bound: BigInt,
) !Rational {
    if (x.isZero()) {
        return .{ .num = BigInt.zero(), .den = try BigInt.fromU64(alloc, 1) };
    }

    var r0 = try modulus.clone(alloc);
    var r1 = try x.clone(alloc);
    var t0 = BigInt.zero();
    var t1 = try BigInt.fromU64(alloc, 1);

    while (BigInt.cmpMag(r1, bound) != .lt) {
        if (r1.isZero()) return error.ReconstructionFailed;
        const dm = try BigInt.divMod(alloc, r0, r1);
        const qt1 = try BigInt.mul(alloc, dm.q, t1);
        const next_t = try BigInt.sub(alloc, t0, qt1);
        r0 = r1;
        r1 = dm.r;
        t0 = t1;
        t1 = next_t;
    }

    var u = r1;
    var v = t1;
    if (v.neg) {
        u = u.negate();
        v = v.negate();
    }
    if (v.isZero() or BigInt.cmpMag(v, bound) == .gt) {
        return error.ReconstructionBoundExceeded;
    }

    const g = try BigInt.gcd(alloc, u, v);
    if (g.limbs.len > 1 or (g.limbs.len == 1 and g.limbs[0] != 1)) {
        const du = try BigInt.divMod(alloc, u, g);
        const dv = try BigInt.divMod(alloc, v, g);
        u = du.q;
        v = dv.q;
    }
    return .{ .num = u, .den = v };
}

/// Solves A * x = b exactly over Q using Dixon's p-adic Hensel lifting.
pub fn solveDixonExact(
    alloc: std.mem.Allocator,
    a_int: []const i64,
    b_int: []const i64,
    n: usize,
    k_digits: usize,
) !DixonResult {
    // Candidate primes < 2^30
    const primes = [_]u64{ 1073741789, 1073741783, 1073741741, 1073741723 };

    var p_used: u64 = 0;
    var c_inv: []u32 = &.{};
    for (primes) |p| {
        if (mod_linalg.invertMatrixModP(alloc, a_int, n, p)) |inv| {
            p_used = p;
            c_inv = inv;
            break;
        } else |_| {}
    }
    if (p_used == 0) return error.AllPrimesSingular;

    // Relaxed-SIMD tail-recursive digest of modular inverse
    const acc_v = mod_linalg.relaxedMatrixFold(c_inv, 0, .{ 0, 0, 0, 0 });
    const inv_fold = acc_v[0] + acc_v[1] + acc_v[2] + acc_v[3];

    const p_i128: i128 = @intCast(p_used);
    const p_u32: u32 = @intCast(p_used);

    // Residual vector r (exact i128) and p-adic digit matrix digits[digit * n + col]
    const r = try alloc.alloc(i128, n);
    for (0..n) |i| {
        r[i] = @intCast(b_int[i]);
    }
    const r_mod = try alloc.alloc(u32, n);
    const d_vec = try alloc.alloc(u32, n);
    const digits = try alloc.alloc(u32, k_digits * n);

    for (0..k_digits) |step| {
        for (0..n) |i| {
            var rem = @rem(r[i], p_i128);
            if (rem < 0) rem += p_i128;
            r_mod[i] = @intCast(rem);
        }

        // d_vec = C * r_mod (mod p)
        for (0..n) |row| {
            const c_row = c_inv[row * n .. (row + 1) * n];
            const d_val = mod_linalg.modDotRow(c_row, r_mod, p_used);
            d_vec[row] = d_val;
            digits[step * n + row] = d_val;
        }

        // Exact residual update: r = (r - A * d_vec) / p
        for (0..n) |row| {
            var ad: i128 = 0;
            const a_row = a_int[row * n .. (row + 1) * n];
            for (0..n) |col| {
                ad += @as(i128, a_row[col]) * @as(i128, d_vec[col]);
            }
            const diff = r[row] - ad;
            if (@rem(diff, p_i128) != 0) {
                return error.HenselLiftResidualNotDivisible;
            }
            r[row] = @divExact(diff, p_i128);
        }
    }

    // Reconstruct M = p^k_digits and bound = floor(sqrt(M / 2))
    var modulus = try BigInt.fromU64(alloc, 1);
    for (0..k_digits) |_| {
        modulus = try BigInt.mulU32(alloc, modulus, p_u32);
    }
    const two = try BigInt.fromU64(alloc, 2);
    const half_m = try BigInt.divMod(alloc, modulus, two);
    const bound = try BigInt.sqrtFloor(alloc, half_m.q);

    // Accumulate p-adic integers X_j = sum_{step=0..k-1} digits[step][j] * p^step
    // via Horner evaluation from most-significant digit down to 0
    const sol = try alloc.alloc(Rational, n);
    var lcm_den = try BigInt.fromU64(alloc, 1);
    for (0..n) |j| {
        var x_val = BigInt.zero();
        var s = k_digits;
        while (s > 0) {
            s -= 1;
            x_val = try BigInt.mulU32(alloc, x_val, p_u32);
            const d_big = try BigInt.fromU64(alloc, digits[s * n + j]);
            x_val = try BigInt.add(alloc, x_val, d_big);
        }
        const rat = try rationalReconstruct(alloc, x_val, modulus, bound);
        sol[j] = rat;

        const g = try BigInt.gcd(alloc, lcm_den, rat.den);
        const lcm_div_g = try BigInt.divMod(alloc, lcm_den, g);
        lcm_den = try BigInt.mul(alloc, lcm_div_g.q, rat.den);
    }

    // Exact verification: clear denominators with L = lcm_den,
    // w_j = u_j * (L / v_j), verify A * w == L * b for every row!
    const w = try alloc.alloc(BigInt, n);
    for (0..n) |j| {
        const scale = try BigInt.divMod(alloc, lcm_den, sol[j].den);
        w[j] = try BigInt.mul(alloc, sol[j].num, scale.q);
    }
    for (0..n) |row| {
        var lhs = BigInt.zero();
        for (0..n) |col| {
            const a_big = try BigInt.fromI64(alloc, a_int[row * n + col]);
            const term = try BigInt.mul(alloc, a_big, w[col]);
            lhs = try BigInt.add(alloc, lhs, term);
        }
        const b_big = try BigInt.fromI64(alloc, b_int[row]);
        const rhs = try BigInt.mul(alloc, b_big, lcm_den);
        if (BigInt.cmp(lhs, rhs) != .eq) {
            return error.ExactVerificationFailed;
        }
    }

    return .{
        .solution = sol,
        .lcm_den = lcm_den,
        .digits_lifted = k_digits,
        .prime_used = p_used,
        .inv_fold = inv_fold,
    };
}
