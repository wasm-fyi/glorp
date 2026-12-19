// BN254 (alt_bn128) 254-bit Base Field Fp and Scalar Field Fr
// Exact 4x64-bit CIOS Montgomery arithmetic.

pub const FP_MOD: [4]u64 = .{
    0x3c208c16d87cfd47,
    0x97816a916871ca8d,
    0xb85045b68181585d,
    0x30644e72e131a029,
};
pub const FP_R: [4]u64 = .{
    0xd35d438dc58f0d9d,
    0x0a78eb28f5c70b3d,
    0x666ea36f7879462c,
    0x0e0a77c19a07df2f,
};
pub const FP_R2: [4]u64 = .{
    0xf32cfc5b538afa89,
    0xb5e71911d44501fb,
    0x47ab1eff0a417ff6,
    0x06d89f71cab8351f,
};
pub const FP_INV: u64 = 0x87d20782e4866389;

pub const FR_MOD: [4]u64 = .{
    0x43e1f593f0000001,
    0x2833e84879b97091,
    0xb85045b68181585d,
    0x30644e72e131a029,
};
pub const FR_R: [4]u64 = .{
    0xac96341c4ffffffb,
    0x36fc76959f60cd29,
    0x666ea36f7879462e,
    0x0e0a77c19a07df2f,
};
pub const FR_R2: [4]u64 = .{
    0x1bb8e645ae216da7,
    0x53fe3ab1e35c59e3,
    0x8c49833d53bb8085,
    0x0216d0b17f4e44a5,
};
pub const FR_INV: u64 = 0xc2e1f593efffffff;

pub fn MontField(comptime MOD: [4]u64, comptime R: [4]u64, comptime R2: [4]u64, comptime INV: u64) type {
    return struct {
        const Self = @This();
        limbs: [4]u64,

        pub const ZERO: Self = .{ .limbs = .{ 0, 0, 0, 0 } };
        pub const ONE: Self = .{ .limbs = R };

        inline fn mac(a: u64, b: u64, c: u64, carry: u64) struct { lo: u64, hi: u64 } {
            const tmp: u128 = @as(u128, a) + (@as(u128, b) * @as(u128, c)) + @as(u128, carry);
            return .{ .lo = @truncate(tmp), .hi = @truncate(tmp >> 64) };
        }

        inline fn adc(a: u64, b: u64, carry: u64) struct { lo: u64, hi: u64 } {
            const tmp: u128 = @as(u128, a) + @as(u128, b) + @as(u128, carry);
            return .{ .lo = @truncate(tmp), .hi = @truncate(tmp >> 64) };
        }

        inline fn sbb(a: u64, b: u64, borrow: u64) struct { lo: u64, hi: u64 } {
            const tmp: u128 = @as(u128, a) -% (@as(u128, b) + @as(u128, borrow));
            return .{ .lo = @truncate(tmp), .hi = @intFromBool((tmp >> 127) != 0) };
        }

        pub inline fn isZero(self: Self) bool {
            return (self.limbs[0] | self.limbs[1] | self.limbs[2] | self.limbs[3]) == 0;
        }

        pub inline fn eql(self: Self, other: Self) bool {
            return ((self.limbs[0] ^ other.limbs[0]) |
                (self.limbs[1] ^ other.limbs[1]) |
                (self.limbs[2] ^ other.limbs[2]) |
                (self.limbs[3] ^ other.limbs[3])) == 0;
        }

        pub fn isCanonical(raw: [4]u64) bool {
            var i: usize = 4;
            while (i > 0) {
                i -= 1;
                if (raw[i] < MOD[i]) return true;
                if (raw[i] > MOD[i]) return false;
            }
            return false;
        }

        inline fn subModIfGte(a: [4]u64) [4]u64 {
            const r0 = sbb(a[0], MOD[0], 0);
            const r1 = sbb(a[1], MOD[1], r0.hi);
            const r2 = sbb(a[2], MOD[2], r1.hi);
            const r3 = sbb(a[3], MOD[3], r2.hi);
            // If borrow == 0, a >= MOD -> use subtracted value; else keep a
            if (r3.hi == 0) {
                return .{ r0.lo, r1.lo, r2.lo, r3.lo };
            }
            return a;
        }

        pub fn fromRaw(raw: [4]u64) Self {
            return (Self{ .limbs = raw }).mul(Self{ .limbs = R2 });
        }

        pub fn fromU64(v: u64) Self {
            return fromRaw(.{ v, 0, 0, 0 });
        }

        pub fn toRaw(self: Self) [4]u64 {
            return self.mul(Self{ .limbs = .{ 1, 0, 0, 0 } }).limbs;
        }

        pub fn fromBytesBe(bytes: [32]u8) Self {
            var raw: [4]u64 = .{ 0, 0, 0, 0 };
            for (0..4) |limb| {
                var v: u64 = 0;
                const off = (3 - limb) * 8;
                for (0..8) |b| {
                    v = (v << 8) | @as(u64, bytes[off + b]);
                }
                raw[limb] = v;
            }
            // Reduce mod MOD by clearing top 2 bits and subtracting MOD if needed
            raw[3] &= 0x3fffffffffffffff;
            raw = subModIfGte(raw);
            raw = subModIfGte(raw);
            return fromRaw(raw);
        }

        pub fn add(self: Self, rhs: Self) Self {
            const r0 = adc(self.limbs[0], rhs.limbs[0], 0);
            const r1 = adc(self.limbs[1], rhs.limbs[1], r0.hi);
            const r2 = adc(self.limbs[2], rhs.limbs[2], r1.hi);
            const r3 = adc(self.limbs[3], rhs.limbs[3], r2.hi);
            return .{ .limbs = subModIfGte(.{ r0.lo, r1.lo, r2.lo, r3.lo }) };
        }

        pub fn double(self: Self) Self {
            return self.add(self);
        }

        pub fn sub(self: Self, rhs: Self) Self {
            const r0 = sbb(self.limbs[0], rhs.limbs[0], 0);
            const r1 = sbb(self.limbs[1], rhs.limbs[1], r0.hi);
            const r2 = sbb(self.limbs[2], rhs.limbs[2], r1.hi);
            const r3 = sbb(self.limbs[3], rhs.limbs[3], r2.hi);
            if (r3.hi != 0) {
                const a0 = adc(r0.lo, MOD[0], 0);
                const a1 = adc(r1.lo, MOD[1], a0.hi);
                const a2 = adc(r2.lo, MOD[2], a1.hi);
                const a3 = adc(r3.lo, MOD[3], a2.hi);
                return .{ .limbs = .{ a0.lo, a1.lo, a2.lo, a3.lo } };
            }
            return .{ .limbs = .{ r0.lo, r1.lo, r2.lo, r3.lo } };
        }

        pub fn neg(self: Self) Self {
            if (self.isZero()) return ZERO;
            const r0 = sbb(MOD[0], self.limbs[0], 0);
            const r1 = sbb(MOD[1], self.limbs[1], r0.hi);
            const r2 = sbb(MOD[2], self.limbs[2], r1.hi);
            const r3 = sbb(MOD[3], self.limbs[3], r2.hi);
            return .{ .limbs = .{ r0.lo, r1.lo, r2.lo, r3.lo } };
        }

        // CIOS Montgomery multiplication (valid because 2*MOD < 2^255 < 2^256)
        pub fn mul(self: Self, rhs: Self) Self {
            var t: [5]u64 = .{ 0, 0, 0, 0, 0 };
            inline for (0..4) |i| {
                const bi = rhs.limbs[i];
                var c: u64 = 0;
                inline for (0..4) |j| {
                    const m = mac(t[j], self.limbs[j], bi, c);
                    t[j] = m.lo;
                    c = m.hi;
                }
                const top = adc(t[4], c, 0);
                t[4] = top.lo;

                const k = t[0] *% INV;
                const m0 = mac(t[0], k, MOD[0], 0);
                c = m0.hi;
                inline for (1..4) |j| {
                    const mj = mac(t[j], k, MOD[j], c);
                    t[j - 1] = mj.lo;
                    c = mj.hi;
                }
                const last = adc(t[4], c, 0);
                t[3] = last.lo;
                t[4] = last.hi;
            }
            return .{ .limbs = subModIfGte(.{ t[0], t[1], t[2], t[3] }) };
        }

        pub inline fn sqr(self: Self) Self {
            return self.mul(self);
        }

        pub fn pow(self: Self, exp: [4]u64) Self {
            var res = ONE;
            var base = self;
            for (0..4) |limb| {
                var e = exp[limb];
                for (0..64) |_| {
                    if ((e & 1) != 0) res = res.mul(base);
                    base = base.sqr();
                    e >>= 1;
                }
            }
            return res;
        }

        pub fn inv(self: Self) Self {
            // Fermat's Little Theorem: a^(MOD - 2)
            var exp = MOD;
            exp[0] -= 2;
            return self.pow(exp);
        }

        pub fn mulBySmall(self: Self, comptime k: u64) Self {
            if (k == 2) return self.double();
            if (k == 3) return self.double().add(self);
            if (k == 9) {
                const d = self.double();
                const q = d.double();
                return q.double().add(self);
            }
            return self.mul(fromU64(k));
        }
    };
}

pub const Fp = MontField(FP_MOD, FP_R, FP_R2, FP_INV);
pub const Fr = MontField(FR_MOD, FR_R, FR_R2, FR_INV);
