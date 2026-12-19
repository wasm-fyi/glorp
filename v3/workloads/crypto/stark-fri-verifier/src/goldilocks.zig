//! Goldilocks prime field Fp (p = 2^64 - 2^32 + 1), quadratic extension
//! Fp2 = Fp[X] / (X^2 - 7), and radix-2 NTT / coset LDE routines.

const std = @import("std");

pub const P: u64 = 0xFFFF_FFFF_0000_0001;
pub const EPSILON: u64 = 0xFFFF_FFFF; // 2^32 - 1, where 2^64 == EPSILON (mod P)
pub const GENERATOR: u64 = 7; // Primitive root of Fp* and quadratic non-residue
pub const EXT_NON_RESIDUE: u64 = 7; // W = 7 for Fp2 = Fp[X]/(X^2 - W)

pub const Fp = struct {
    v: u64,

    pub const ZERO: Fp = .{ .v = 0 };
    pub const ONE: Fp = .{ .v = 1 };
    pub const TWO: Fp = .{ .v = 2 };

    pub inline fn fromU64(x: u64) Fp {
        return .{ .v = if (x >= P) x - P else x };
    }

    pub inline fn canonical(self: Fp) u64 {
        return if (self.v >= P) self.v - P else self.v;
    }

    pub inline fn eql(a: Fp, b: Fp) bool {
        return a.canonical() == b.canonical();
    }

    pub inline fn add(a: Fp, b: Fp) Fp {
        const s = @addWithOverflow(a.v, b.v);
        var r = s[0];
        if (s[1] != 0) {
            const s2 = @addWithOverflow(r, EPSILON);
            r = s2[0];
            if (s2[1] != 0) r +%= EPSILON;
        }
        if (r >= P) r -= P;
        return .{ .v = r };
    }

    pub inline fn sub(a: Fp, b: Fp) Fp {
        const d = @subWithOverflow(a.v, b.v);
        var r = d[0];
        if (d[1] != 0) {
            r -%= EPSILON;
        }
        if (r >= P) r -= P;
        return .{ .v = r };
    }

    pub inline fn neg(a: Fp) Fp {
        const c = a.canonical();
        return .{ .v = if (c == 0) 0 else P - c };
    }

    pub inline fn reduce128(x: u128) Fp {
        const x_lo: u64 = @truncate(x);
        const x_hi_full: u64 = @truncate(x >> 64);
        const x_mid: u64 = x_hi_full & EPSILON;
        const x_hi: u64 = x_hi_full >> 32;

        // x == x_lo - x_hi + x_mid * EPSILON (mod P)
        const d = @subWithOverflow(x_lo, x_hi);
        var r = d[0];
        if (d[1] != 0) {
            r -%= EPSILON;
        }

        const t: u64 = x_mid * EPSILON;
        const s = @addWithOverflow(r, t);
        r = s[0];
        if (s[1] != 0) {
            const s2 = @addWithOverflow(r, EPSILON);
            r = s2[0];
            if (s2[1] != 0) r +%= EPSILON;
        }
        if (r >= P) r -= P;
        return .{ .v = r };
    }

    pub inline fn mul(a: Fp, b: Fp) Fp {
        return reduce128(@as(u128, a.v) * @as(u128, b.v));
    }

    pub inline fn sqr(a: Fp) Fp {
        return a.mul(a);
    }

    pub inline fn mulBy7(a: Fp) Fp {
        return reduce128(@as(u128, a.v) * 7);
    }

    pub fn pow(base: Fp, exp_in: u64) Fp {
        var res = ONE;
        var b = base;
        var e = exp_in;
        while (e > 0) : (e >>= 1) {
            if ((e & 1) != 0) res = res.mul(b);
            b = b.sqr();
        }
        return res;
    }

    pub fn inv(a: Fp) Fp {
        const c = a.canonical();
        if (c == 0) return ZERO;
        // Fermat's little theorem: a^(P-2) mod P
        return pow(.{ .v = c }, P - 2);
    }

    pub fn twoAdicRootOfUnity(log2_n: u6) Fp {
        // P - 1 = 2^32 * (2^32 - 1)
        const shift: u6 = log2_n;
        const exp: u64 = (P - 1) >> shift;
        return pow(.{ .v = GENERATOR }, exp);
    }
};

pub const Fp2 = struct {
    c0: Fp,
    c1: Fp,

    pub const ZERO: Fp2 = .{ .c0 = Fp.ZERO, .c1 = Fp.ZERO };
    pub const ONE: Fp2 = .{ .c0 = Fp.ONE, .c1 = Fp.ZERO };

    pub inline fn fromFp(x: Fp) Fp2 {
        return .{ .c0 = x, .c1 = Fp.ZERO };
    }

    pub inline fn init(a: u64, b: u64) Fp2 {
        return .{ .c0 = Fp.fromU64(a), .c1 = Fp.fromU64(b) };
    }

    pub inline fn eql(a: Fp2, b: Fp2) bool {
        return a.c0.eql(b.c0) and a.c1.eql(b.c1);
    }

    pub inline fn add(a: Fp2, b: Fp2) Fp2 {
        return .{ .c0 = a.c0.add(b.c0), .c1 = a.c1.add(b.c1) };
    }

    pub inline fn sub(a: Fp2, b: Fp2) Fp2 {
        return .{ .c0 = a.c0.sub(b.c0), .c1 = a.c1.sub(b.c1) };
    }

    pub inline fn neg(a: Fp2) Fp2 {
        return .{ .c0 = a.c0.neg(), .c1 = a.c1.neg() };
    }

    pub inline fn mul(a: Fp2, b: Fp2) Fp2 {
        // (a0 + a1*X)(b0 + b1*X) mod (X^2 - 7)
        const a0b0 = a.c0.mul(b.c0);
        const a1b1 = a.c1.mul(b.c1);
        const a0b1 = a.c0.mul(b.c1);
        const a1b0 = a.c1.mul(b.c0);
        return .{
            .c0 = a0b0.add(a1b1.mulBy7()),
            .c1 = a0b1.add(a1b0),
        };
    }

    pub inline fn mulFp(a: Fp2, s: Fp) Fp2 {
        return .{ .c0 = a.c0.mul(s), .c1 = a.c1.mul(s) };
    }

    pub inline fn sqr(a: Fp2) Fp2 {
        const a0_sq = a.c0.sqr();
        const a1_sq = a.c1.sqr();
        const a0a1 = a.c0.mul(a.c1);
        return .{
            .c0 = a0_sq.add(a1_sq.mulBy7()),
            .c1 = a0a1.add(a0a1),
        };
    }

    pub fn inv(a: Fp2) Fp2 {
        // 1 / (a0 + a1*X) = (a0 - a1*X) / (a0^2 - 7 * a1^2)
        const norm = a.c0.sqr().sub(a.c1.sqr().mulBy7());
        const norm_inv = norm.inv();
        return .{
            .c0 = a.c0.mul(norm_inv),
            .c1 = a.c1.neg().mul(norm_inv),
        };
    }

    pub fn pow(base: Fp2, exp_in: u64) Fp2 {
        var res = ONE;
        var b = base;
        var e = exp_in;
        while (e > 0) : (e >>= 1) {
            if ((e & 1) != 0) res = res.mul(b);
            b = b.sqr();
        }
        return res;
    }

    /// Montgomery batch inversion over a slice of Fp2 elements.
    pub fn batchInv(items: []const Fp2, out: []Fp2, scratch: []Fp2) void {
        const n = items.len;
        if (n == 0) return;
        scratch[0] = items[0];
        var i: usize = 1;
        while (i < n) : (i += 1) {
            scratch[i] = scratch[i - 1].mul(items[i]);
        }
        var acc = scratch[n - 1].inv();
        i = n - 1;
        while (i > 0) : (i -= 1) {
            out[i] = acc.mul(scratch[i - 1]);
            acc = acc.mul(items[i]);
        }
        out[0] = acc;
    }
};

inline fn bitReverse(x: usize, log2_n: u6) usize {
    var v = x;
    var r: usize = 0;
    var i: u6 = 0;
    while (i < log2_n) : (i += 1) {
        r = (r << 1) | (v & 1);
        v >>= 1;
    }
    return r;
}

/// In-place radix-2 Cooley-Tukey NTT over Fp.
pub fn nttFp(data: []Fp, log2_n: u6, inverse: bool) void {
    const n: usize = @as(usize, 1) << log2_n;
    std.debug.assert(data.len == n);

    for (0..n) |i| {
        const j = bitReverse(i, log2_n);
        if (i < j) {
            const tmp = data[i];
            data[i] = data[j];
            data[j] = tmp;
        }
    }

    var omega = Fp.twoAdicRootOfUnity(log2_n);
    if (inverse) omega = omega.inv();

    var step_log: u6 = 1;
    while (step_log <= log2_n) : (step_log += 1) {
        const m: usize = @as(usize, 1) << step_log;
        const half: usize = m >> 1;
        const w_m = omega.pow(@as(u64, 1) << (log2_n - step_log));

        var start: usize = 0;
        while (start < n) : (start += m) {
            var w = Fp.ONE;
            for (0..half) |j| {
                const u = data[start + j];
                const t = w.mul(data[start + j + half]);
                data[start + j] = u.add(t);
                data[start + j + half] = u.sub(t);
                w = w.mul(w_m);
            }
        }
    }

    if (inverse) {
        const n_inv = Fp.fromU64(@as(u64, @intCast(n))).inv();
        for (data) |*x| {
            x.* = x.mul(n_inv);
        }
    }
}

/// In-place radix-2 Cooley-Tukey NTT over Fp2 (using Fp roots of unity).
pub fn nttFp2(data: []Fp2, log2_n: u6, inverse: bool) void {
    const n: usize = @as(usize, 1) << log2_n;
    std.debug.assert(data.len == n);

    for (0..n) |i| {
        const j = bitReverse(i, log2_n);
        if (i < j) {
            const tmp = data[i];
            data[i] = data[j];
            data[j] = tmp;
        }
    }

    var omega = Fp.twoAdicRootOfUnity(log2_n);
    if (inverse) omega = omega.inv();

    var step_log: u6 = 1;
    while (step_log <= log2_n) : (step_log += 1) {
        const m: usize = @as(usize, 1) << step_log;
        const half: usize = m >> 1;
        const w_m = omega.pow(@as(u64, 1) << (log2_n - step_log));

        var start: usize = 0;
        while (start < n) : (start += m) {
            var w = Fp.ONE;
            for (0..half) |j| {
                const u = data[start + j];
                const t = data[start + j + half].mulFp(w);
                data[start + j] = u.add(t);
                data[start + j + half] = u.sub(t);
                w = w.mul(w_m);
            }
        }
    }

    if (inverse) {
        const n_inv = Fp.fromU64(@as(u64, @intCast(n))).inv();
        for (data) |*x| {
            x.* = x.mulFp(n_inv);
        }
    }
}

/// Evaluate polynomial with Fp coefficients on the coset shift * H_D.
pub fn cosetEvalFp(coeffs: []const Fp, out: []Fp, log2_d: u6, shift: Fp) void {
    const d: usize = @as(usize, 1) << log2_d;
    std.debug.assert(out.len == d and coeffs.len <= d);

    var s_pow = Fp.ONE;
    for (0..coeffs.len) |i| {
        out[i] = coeffs[i].mul(s_pow);
        s_pow = s_pow.mul(shift);
    }
    for (coeffs.len..d) |i| {
        out[i] = Fp.ZERO;
    }
    nttFp(out, log2_d, false);
}

/// Evaluate polynomial with Fp2 coefficients on the coset shift * H_D.
pub fn cosetEvalFp2(coeffs: []const Fp2, out: []Fp2, log2_d: u6, shift: Fp) void {
    const d: usize = @as(usize, 1) << log2_d;
    std.debug.assert(out.len == d and coeffs.len <= d);

    var s_pow = Fp.ONE;
    for (0..coeffs.len) |i| {
        out[i] = coeffs[i].mulFp(s_pow);
        s_pow = s_pow.mul(shift);
    }
    for (coeffs.len..d) |i| {
        out[i] = Fp2.ZERO;
    }
    nttFp2(out, log2_d, false);
}

/// Interpolate polynomial coefficients from evaluations on the coset shift * H_D.
pub fn cosetInterpFp2(evals: []const Fp2, coeffs_out: []Fp2, log2_d: u6, shift: Fp) void {
    const d: usize = @as(usize, 1) << log2_d;
    std.debug.assert(evals.len == d and coeffs_out.len == d);

    @memcpy(coeffs_out, evals);
    nttFp2(coeffs_out, log2_d, true);

    const inv_shift = shift.inv();
    var s_pow = Fp.ONE;
    for (0..d) |i| {
        coeffs_out[i] = coeffs_out[i].mulFp(s_pow);
        s_pow = s_pow.mul(inv_shift);
    }
}

/// Horner evaluation of an Fp polynomial at an Fp2 point z.
pub fn evalPolyFpAtFp2(coeffs: []const Fp, z: Fp2) Fp2 {
    var acc = Fp2.ZERO;
    var i: usize = coeffs.len;
    while (i > 0) {
        i -= 1;
        acc = acc.mul(z).add(Fp2.fromFp(coeffs[i]));
    }
    return acc;
}

/// Horner evaluation of an Fp2 polynomial at an Fp2 point z.
pub fn evalPolyFp2(coeffs: []const Fp2, z: Fp2) Fp2 {
    var acc = Fp2.ZERO;
    var i: usize = coeffs.len;
    while (i > 0) {
        i -= 1;
        acc = acc.mul(z).add(coeffs[i]);
    }
    return acc;
}
