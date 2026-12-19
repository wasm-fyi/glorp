const std = @import("std");

/// Arbitrary-precision signed integer backed by little-endian u32 limbs.
pub const BigInt = struct {
    neg: bool,
    limbs: []u32,

    pub fn zero() BigInt {
        return .{ .neg = false, .limbs = &.{} };
    }

    pub fn fromI64(alloc: std.mem.Allocator, val: i64) !BigInt {
        if (val == 0) return zero();
        const is_neg = val < 0;
        const mag: u64 = if (is_neg) @as(u64, @intCast(-(val + 1))) + 1 else @intCast(val);
        return fromU64Signed(alloc, mag, is_neg);
    }

    pub fn fromU64(alloc: std.mem.Allocator, val: u64) !BigInt {
        return fromU64Signed(alloc, val, false);
    }

    fn fromU64Signed(alloc: std.mem.Allocator, mag: u64, is_neg: bool) !BigInt {
        if (mag == 0) return zero();
        const hi: u32 = @truncate(mag >> 32);
        const lo: u32 = @truncate(mag);
        if (hi == 0) {
            const limbs = try alloc.alloc(u32, 1);
            limbs[0] = lo;
            return .{ .neg = is_neg, .limbs = limbs };
        }
        const limbs = try alloc.alloc(u32, 2);
        limbs[0] = lo;
        limbs[1] = hi;
        return .{ .neg = is_neg, .limbs = limbs };
    }

    pub fn clone(self: BigInt, alloc: std.mem.Allocator) !BigInt {
        if (self.isZero()) return zero();
        const limbs = try alloc.dupe(u32, self.limbs);
        return .{ .neg = self.neg, .limbs = limbs };
    }

    pub fn isZero(self: BigInt) bool {
        return self.limbs.len == 0;
    }

    pub fn negate(self: BigInt) BigInt {
        if (self.isZero()) return self;
        return .{ .neg = !self.neg, .limbs = self.limbs };
    }

    pub fn abs(self: BigInt) BigInt {
        return .{ .neg = false, .limbs = self.limbs };
    }

    fn trim(neg_in: bool, limbs_in: []u32) BigInt {
        var n = limbs_in.len;
        while (n > 0 and limbs_in[n - 1] == 0) {
            n -= 1;
        }
        if (n == 0) return zero();
        return .{ .neg = neg_in, .limbs = limbs_in[0..n] };
    }

    pub fn cmpMag(a: BigInt, b: BigInt) std.math.Order {
        if (a.limbs.len != b.limbs.len) {
            return std.math.order(a.limbs.len, b.limbs.len);
        }
        var i = a.limbs.len;
        while (i > 0) {
            i -= 1;
            if (a.limbs[i] != b.limbs[i]) {
                return std.math.order(a.limbs[i], b.limbs[i]);
            }
        }
        return .eq;
    }

    pub fn cmp(a: BigInt, b: BigInt) std.math.Order {
        if (a.isZero() and b.isZero()) return .eq;
        if (a.neg != b.neg) return if (a.neg) .lt else .gt;
        const m = cmpMag(a, b);
        if (!a.neg) return m;
        return switch (m) {
            .lt => .gt,
            .gt => .lt,
            .eq => .eq,
        };
    }

    fn addMag(alloc: std.mem.Allocator, a: []const u32, b: []const u32, neg_out: bool) !BigInt {
        const max_len = @max(a.len, b.len);
        const out = try alloc.alloc(u32, max_len + 1);
        var carry: u64 = 0;
        for (0..max_len) |i| {
            const av: u64 = if (i < a.len) a[i] else 0;
            const bv: u64 = if (i < b.len) b[i] else 0;
            const s = av + bv + carry;
            out[i] = @truncate(s);
            carry = s >> 32;
        }
        out[max_len] = @truncate(carry);
        return trim(neg_out, out);
    }

    /// Assumes |a| >= |b|
    fn subMag(alloc: std.mem.Allocator, a: []const u32, b: []const u32, neg_out: bool) !BigInt {
        const out = try alloc.alloc(u32, a.len);
        var borrow: i64 = 0;
        for (0..a.len) |i| {
            const av: i64 = a[i];
            const bv: i64 = if (i < b.len) b[i] else 0;
            var d = av - bv - borrow;
            if (d < 0) {
                d += (@as(i64, 1) << 32);
                borrow = 1;
            } else {
                borrow = 0;
            }
            out[i] = @intCast(d);
        }
        return trim(neg_out, out);
    }

    pub fn add(alloc: std.mem.Allocator, a: BigInt, b: BigInt) !BigInt {
        if (a.isZero()) return b.clone(alloc);
        if (b.isZero()) return a.clone(alloc);
        if (a.neg == b.neg) {
            return addMag(alloc, a.limbs, b.limbs, a.neg);
        }
        return switch (cmpMag(a, b)) {
            .eq => zero(),
            .gt => subMag(alloc, a.limbs, b.limbs, a.neg),
            .lt => subMag(alloc, b.limbs, a.limbs, b.neg),
        };
    }

    pub fn sub(alloc: std.mem.Allocator, a: BigInt, b: BigInt) !BigInt {
        return add(alloc, a, b.negate());
    }

    pub fn mul(alloc: std.mem.Allocator, a: BigInt, b: BigInt) !BigInt {
        if (a.isZero() or b.isZero()) return zero();
        const out = try alloc.alloc(u32, a.limbs.len + b.limbs.len);
        @memset(out, 0);
        for (0..a.limbs.len) |i| {
            var carry: u64 = 0;
            const av: u64 = a.limbs[i];
            for (0..b.limbs.len) |j| {
                const prod = av * @as(u64, b.limbs[j]) + @as(u64, out[i + j]) + carry;
                out[i + j] = @truncate(prod);
                carry = prod >> 32;
            }
            out[i + b.limbs.len] = @truncate(carry);
        }
        return trim(a.neg != b.neg, out);
    }

    pub fn mulU32(alloc: std.mem.Allocator, a: BigInt, k: u32) !BigInt {
        if (a.isZero() or k == 0) return zero();
        const out = try alloc.alloc(u32, a.limbs.len + 1);
        var carry: u64 = 0;
        for (0..a.limbs.len) |i| {
            const prod = @as(u64, a.limbs[i]) * @as(u64, k) + carry;
            out[i] = @truncate(prod);
            carry = prod >> 32;
        }
        out[a.limbs.len] = @truncate(carry);
        return trim(a.neg, out);
    }

    pub fn bitLength(self: BigInt) usize {
        if (self.isZero()) return 0;
        const top = self.limbs[self.limbs.len - 1];
        return (self.limbs.len - 1) * 32 + (32 - @clz(top));
    }

    fn getBit(self: BigInt, bit_idx: usize) u1 {
        const w = bit_idx >> 5;
        if (w >= self.limbs.len) return 0;
        const b: u5 = @truncate(bit_idx);
        return @truncate(self.limbs[w] >> b);
    }

    /// Truncating integer division & remainder: a = q * b + r, sign(r) == sign(a)
    pub fn divMod(alloc: std.mem.Allocator, a: BigInt, b: BigInt) !struct { q: BigInt, r: BigInt } {
        if (b.isZero()) return error.DivisionByZero;
        if (a.isZero()) return .{ .q = zero(), .r = zero() };

        const ord = cmpMag(a, b);
        if (ord == .lt) {
            return .{ .q = zero(), .r = try a.clone(alloc) };
        }
        if (ord == .eq) {
            const q = try fromU64Signed(alloc, 1, a.neg != b.neg);
            return .{ .q = q, .r = zero() };
        }

        const nbits = a.bitLength();
        const q_limbs = try alloc.alloc(u32, a.limbs.len);
        @memset(q_limbs, 0);

        const r_buf = try alloc.alloc(u32, b.limbs.len + 1);
        @memset(r_buf, 0);
        var r_len: usize = 0;

        const abs_b = b.abs();
        var bit = nbits;
        while (bit > 0) {
            bit -= 1;
            // r = (r << 1) | a.getBit(bit)
            var carry: u32 = a.getBit(bit);
            for (0..r_len) |i| {
                const next_carry = r_buf[i] >> 31;
                r_buf[i] = (r_buf[i] << 1) | carry;
                carry = next_carry;
            }
            if (carry != 0) {
                r_buf[r_len] = carry;
                r_len += 1;
            } else if (r_len == 0 and carry == 0) {
                // keep r_len = 0
            }

            const r_view = BigInt{ .neg = false, .limbs = r_buf[0..r_len] };
            if (cmpMag(r_view, abs_b) != .lt) {
                // r -= abs_b in place
                var borrow: i64 = 0;
                for (0..r_len) |i| {
                    const rv: i64 = r_buf[i];
                    const bv: i64 = if (i < abs_b.limbs.len) abs_b.limbs[i] else 0;
                    var d = rv - bv - borrow;
                    if (d < 0) {
                        d += (@as(i64, 1) << 32);
                        borrow = 1;
                    } else {
                        borrow = 0;
                    }
                    r_buf[i] = @intCast(d);
                }
                while (r_len > 0 and r_buf[r_len - 1] == 0) {
                    r_len -= 1;
                }
                const qw = bit >> 5;
                const qb: u5 = @truncate(bit);
                q_limbs[qw] |= (@as(u32, 1) << qb);
            }
        }

        const q = trim(a.neg != b.neg, q_limbs);
        const r_copy = try alloc.dupe(u32, r_buf[0..r_len]);
        const r = trim(a.neg, r_copy);
        return .{ .q = q, .r = r };
    }

    pub fn gcd(alloc: std.mem.Allocator, a_in: BigInt, b_in: BigInt) !BigInt {
        var a = try a_in.abs().clone(alloc);
        var b = try b_in.abs().clone(alloc);
        while (!b.isZero()) {
            const dm = try divMod(alloc, a, b);
            a = b;
            b = dm.r;
        }
        return a;
    }

    /// Integer floor(sqrt(n)) for non-negative n via Newton's method
    pub fn sqrtFloor(alloc: std.mem.Allocator, n: BigInt) !BigInt {
        if (n.isZero()) return zero();
        const bl = n.bitLength();
        const shift = (bl + 1) / 2;
        const nlimbs = (shift / 32) + 1;
        const x_limbs = try alloc.alloc(u32, nlimbs);
        @memset(x_limbs, 0);
        const w = shift / 32;
        const b: u5 = @truncate(shift % 32);
        x_limbs[w] = @as(u32, 1) << b;
        var x = trim(false, x_limbs);

        while (true) {
            const dm = try divMod(alloc, n, x);
            const sum = try add(alloc, x, dm.q);
            // divide sum by 2
            const half_limbs = try alloc.dupe(u32, sum.limbs);
            var carry: u32 = 0;
            var i = half_limbs.len;
            while (i > 0) {
                i -= 1;
                const next_c = half_limbs[i] & 1;
                half_limbs[i] = (half_limbs[i] >> 1) | (carry << 31);
                carry = next_c;
            }
            const next_x = trim(false, half_limbs);
            if (cmpMag(next_x, x) != .lt) {
                return x;
            }
            x = next_x;
        }
    }

    pub fn fnvHash(self: BigInt, h_in: u64) u64 {
        var h = h_in;
        h = (h ^ @as(u64, @intFromBool(self.neg))) *% 1099511628211;
        h = (h ^ @as(u64, self.limbs.len)) *% 1099511628211;
        for (self.limbs) |limb| {
            h = (h ^ @as(u64, limb)) *% 1099511628211;
        }
        return h;
    }
};
