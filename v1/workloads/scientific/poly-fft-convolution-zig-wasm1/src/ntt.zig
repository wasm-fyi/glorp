const std = @import("std");

pub const U64x2 = @Vector(2, u64);

pub const PrimeSpec = struct {
    mod: u64,
    root: u64,
    barrett_mu: u64, // floor(2^60 / mod)

    pub fn init(comptime mod: u64, comptime root: u64) PrimeSpec {
        return .{
            .mod = mod,
            .root = root,
            .barrett_mu = (@as(u64, 1) << 60) / mod,
        };
    }

    /// Exact Barrett modular multiplication for a, b < mod (< 2^30).
    /// Product x = a * b < 2^60; (x >> 29) < 2^31 and mu < 2^32, so (x >> 29) * mu < 2^63 fits in u64.
    pub inline fn mulMod(self: PrimeSpec, a: u64, b: u64) u64 {
        const x = a * b;
        const q = ((x >> 29) * self.barrett_mu) >> 31;
        var r = x - q * self.mod;
        const m2 = self.mod << 1;
        if (r >= m2) r -= m2;
        if (r >= self.mod) r -= self.mod;
        return r;
    }

    /// Vectorized 2-lane SIMD128 Barrett modular multiplication: (a * b) mod p.
    pub inline fn mulModVec2(self: PrimeSpec, a: U64x2, b: U64x2) U64x2 {
        const v_mod: U64x2 = @splat(self.mod);
        const v_mod2: U64x2 = @splat(self.mod << 1);
        const v_mu: U64x2 = @splat(self.barrett_mu);
        const v_29: U64x2 = @splat(29);
        const v_31: U64x2 = @splat(31);

        const x = a * b;
        const q = ((x >> v_29) * v_mu) >> v_31;
        var r = x - q * v_mod;
        r = @select(u64, r >= v_mod2, r - v_mod2, r);
        r = @select(u64, r >= v_mod, r - v_mod, r);
        return r;
    }

    pub inline fn addModVec2(self: PrimeSpec, a: U64x2, b: U64x2) U64x2 {
        const v_mod: U64x2 = @splat(self.mod);
        const s = a + b;
        return @select(u64, s >= v_mod, s - v_mod, s);
    }

    pub inline fn subModVec2(self: PrimeSpec, a: U64x2, b: U64x2) U64x2 {
        const v_mod: U64x2 = @splat(self.mod);
        return @select(u64, a >= b, a - b, a + v_mod - b);
    }

    pub fn powMod(self: PrimeSpec, base_in: u64, exp_in: u64) u64 {
        var res: u64 = 1;
        var base = base_in % self.mod;
        var exp = exp_in;
        while (exp > 0) {
            if ((exp & 1) != 0) res = self.mulMod(res, base);
            base = self.mulMod(base, base);
            exp >>= 1;
        }
        return res;
    }

    pub fn invMod(self: PrimeSpec, a: u64) u64 {
        return self.powMod(a, self.mod - 2);
    }
};

// Three classic 30-bit NTT-friendly primes: P1 * P2 * P3 ~= 4.71e26 (> 2^88)
pub const P1 = PrimeSpec.init(998244353, 3); // 119 * 2^23 + 1
pub const P2 = PrimeSpec.init(1004535809, 3); // 479 * 2^21 + 1
pub const P3 = PrimeSpec.init(469762049, 3); // 7 * 2^26 + 1

pub const PRIMES = [3]PrimeSpec{ P1, P2, P3 };

/// In-place iterative Cooley-Tukey NTT (forward or inverse) using SIMD128 U64x2 vector butterflies.
/// `buf.len` must be a power of 2 >= 4.
pub fn ntt(prime: PrimeSpec, buf: []u64, invert: bool, scratch_roots: []u64) void {
    const n = buf.len;
    std.debug.assert(n >= 4 and (n & (n - 1)) == 0);
    const mod = prime.mod;

    // Bit-reversal permutation
    var j: usize = 0;
    for (1..n) |i| {
        var bit = n >> 1;
        while ((j & bit) != 0) {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if (i < j) {
            const tmp = buf[i];
            buf[i] = buf[j];
            buf[j] = tmp;
        }
    }

    // Iterative butterfly stages
    var half: usize = 1;
    while (half < n) : (half <<= 1) {
        const len = half << 1;
        const step_exp = (mod - 1) / len;
        const wlen = if (invert)
            prime.invMod(prime.powMod(prime.root, step_exp))
        else
            prime.powMod(prime.root, step_exp);

        if (half == 1) {
            // Length-2 stage: w = 1 always
            var i: usize = 0;
            while (i < n) : (i += 2) {
                const u = buf[i];
                const v = buf[i + 1];
                var s = u + v;
                if (s >= mod) s -= mod;
                const d = if (u >= v) u - v else u + mod - v;
                buf[i] = s;
                buf[i + 1] = d;
            }
        } else {
            // Precompute twiddle roots for this stage so SIMD128 pairs run branch-free
            scratch_roots[0] = 1;
            for (1..half) |k| {
                scratch_roots[k] = prime.mulMod(scratch_roots[k - 1], wlen);
            }

            var i: usize = 0;
            while (i < n) : (i += len) {
                var k: usize = 0;
                while (k + 2 <= half) : (k += 2) {
                    const u_vec = U64x2{ buf[i + k], buf[i + k + 1] };
                    const rhs_vec = U64x2{ buf[i + k + half], buf[i + k + half + 1] };
                    const w_vec = U64x2{ scratch_roots[k], scratch_roots[k + 1] };

                    const v_vec = prime.mulModVec2(rhs_vec, w_vec);
                    const sum_vec = prime.addModVec2(u_vec, v_vec);
                    const diff_vec = prime.subModVec2(u_vec, v_vec);

                    buf[i + k] = sum_vec[0];
                    buf[i + k + 1] = sum_vec[1];
                    buf[i + k + half] = diff_vec[0];
                    buf[i + k + half + 1] = diff_vec[1];
                }
            }
        }
    }

    if (invert) {
        const inv_n: U64x2 = @splat(prime.invMod(n));
        var i: usize = 0;
        while (i + 2 <= n) : (i += 2) {
            const x = U64x2{ buf[i], buf[i + 1] };
            const y = prime.mulModVec2(x, inv_n);
            buf[i] = y[0];
            buf[i + 1] = y[1];
        }
    }
}

/// Vectorized pointwise modular multiply: dst[i] = (a[i] * b[i]) mod prime.
pub fn pointwiseMul(prime: PrimeSpec, dst: []u64, a: []const u64, b: []const u64) void {
    const n = dst.len;
    var i: usize = 0;
    while (i + 2 <= n) : (i += 2) {
        const va = U64x2{ a[i], a[i + 1] };
        const vb = U64x2{ b[i], b[i + 1] };
        const vc = prime.mulModVec2(va, vb);
        dst[i] = vc[0];
        dst[i + 1] = vc[1];
    }
    while (i < n) : (i += 1) {
        dst[i] = prime.mulMod(a[i], b[i]);
    }
}

/// Vectorized pointwise squaring: dst[i] = (a[i] * a[i]) mod prime.
pub fn pointwiseSqr(prime: PrimeSpec, dst: []u64, a: []const u64) void {
    const n = dst.len;
    var i: usize = 0;
    while (i + 2 <= n) : (i += 2) {
        const va = U64x2{ a[i], a[i + 1] };
        const vc = prime.mulModVec2(va, va);
        dst[i] = vc[0];
        dst[i + 1] = vc[1];
    }
    while (i < n) : (i += 1) {
        dst[i] = prime.mulMod(a[i], a[i]);
    }
}
