const fp = @import("fp.zig");
const Fp = fp.Fp;

// ============================================================================
// BN254 Frobenius constants in Fp / Fp2 (pre-verified against exact Python)
// ============================================================================
const FROB1_C0: [5][4]u64 = .{
    .{ 0xd60b35dadcc9e470, 0x5c521e08292f2176, 0xe8b99fdd76e68b60, 0x1284b71c2865a7df },
    .{ 0x99e39557176f553d, 0xb78cc310c2c3330c, 0x4c0bec3cf559b143, 0x2fb347984f7911f7 },
    .{ 0xdc54014671a0135a, 0xdbaae0eda9c95998, 0xdc5ec698b6e2f9b9, 0x063cf305489af5dc },
    .{ 0x848a1f55921ea762, 0xd33365f7be94ec72, 0x80f3c0b75a181e84, 0x05b54f5e64eea801 },
    .{ 0x2ea2c810eab7692f, 0x425c459b55aa1bd3, 0xe93a3661a4353ff4, 0x0183c1e74f798649 },
};
const FROB1_C1: [5][4]u64 = .{
    .{ 0xca5cf05f80f362ac, 0x747992778eeec7e5, 0xa6327cfe12150b8e, 0x246996f3b4fae7e6 },
    .{ 0x1665d51c640fcba2, 0x32ae2a1d0b7c9dce, 0x4ba4cc8bd75a0794, 0x16c9e55061ebae20 },
    .{ 0x82d37f632623b0e3, 0x21807dc98fa25bd2, 0x0704b5a7ec796f2b, 0x07c03cbcac41049a },
    .{ 0xc13b4711cd2b8126, 0x3685d2ea1bdec763, 0x9f3a80b03b0b1c92, 0x2c145edbe7fd8aee },
    .{ 0x24c6b8ee6e0c2c4b, 0xb080cb99678e2ac0, 0xa27fb246c7729f7d, 0x12acf2ca76fd0675 },
};
const FROB2_RAW: [5][4]u64 = .{
    .{ 0xe4bd44e5607cfd49, 0xc28f069fbb966e3d, 0x5e6dd9e7e0acccb0, 0x30644e72e131a029 },
    .{ 0xe4bd44e5607cfd48, 0xc28f069fbb966e3d, 0x5e6dd9e7e0acccb0, 0x30644e72e131a029 },
    .{ 0x3c208c16d87cfd46, 0x97816a916871ca8d, 0xb85045b68181585d, 0x30644e72e131a029 },
    .{ 0x5763473177fffffe, 0xd4f263f1acdb5c4f, 0x59e26bcea0d48bac, 0x0000000000000000 },
    .{ 0x5763473177ffffff, 0xd4f263f1acdb5c4f, 0x59e26bcea0d48bac, 0x0000000000000000 },
};
const FROB3_C0: [5][4]u64 = .{
    .{ 0xe86f7d391ed4a67f, 0x894cb38dbe55d24a, 0xefe9608cd0acaa90, 0x19dc81cfcc82e4bb },
    .{ 0x7b746ee87bdcfb6d, 0x805ffd3d5d6942d3, 0xbaff1c77959f25ac, 0x0856e078b755ef0a },
    .{ 0x5fcc8ad066dce9ed, 0xbbd689a3bea870f4, 0xdbf17f1dca9e5ea3, 0x2a275b6d9896aa4c },
    .{ 0x0e1a92bc3ccbf066, 0xe633094575b06bcb, 0x19bee0f7b5b2444e, 0x0bc58c6611c08dab },
    .{ 0xebde847076261b43, 0x2ed68098967c84a5, 0x711699fa3b4d3f69, 0x13c49044952c0905 },
};
const FROB3_C1: [5][4]u64 = .{
    .{ 0x7694aa2bf4c0c101, 0x7f03a5e397d439ec, 0x06cbeee33576139d, 0x00abf8b60be77d73 },
    .{ 0x380cab2baaa586de, 0x0fdf31bf98ff2631, 0xa9f30e6dec26094f, 0x04f1de41b3d1766f },
    .{ 0xb94d0cb3b2594c64, 0x7600ecc7d8cf6eba, 0xb14b900e9507e932, 0x28a411b634f09b8f },
    .{ 0x5fe3ed9d730c239f, 0xa44a9e08737f96e5, 0xfeb0f6ef0cd21d04, 0x23d5e999e1910a12 },
    .{ 0x1f25041384282499, 0x3e2ddaea20028021, 0x9fb1b2282a48633d, 0x16db366a59b1dd0b },
};

// ============================================================================
// Fp2 = Fp[u] / (u^2 + 1)
// ============================================================================
pub const Fp2 = struct {
    c0: Fp,
    c1: Fp,

    pub const ZERO: Fp2 = .{ .c0 = Fp.ZERO, .c1 = Fp.ZERO };
    pub const ONE: Fp2 = .{ .c0 = Fp.ONE, .c1 = Fp.ZERO };

    pub fn fromRaw(r0: [4]u64, r1: [4]u64) Fp2 {
        return .{ .c0 = Fp.fromRaw(r0), .c1 = Fp.fromRaw(r1) };
    }

    pub inline fn isZero(self: Fp2) bool {
        return self.c0.isZero() and self.c1.isZero();
    }

    pub inline fn eql(self: Fp2, rhs: Fp2) bool {
        return self.c0.eql(rhs.c0) and self.c1.eql(rhs.c1);
    }

    pub inline fn add(self: Fp2, rhs: Fp2) Fp2 {
        return .{ .c0 = self.c0.add(rhs.c0), .c1 = self.c1.add(rhs.c1) };
    }

    pub inline fn sub(self: Fp2, rhs: Fp2) Fp2 {
        return .{ .c0 = self.c0.sub(rhs.c0), .c1 = self.c1.sub(rhs.c1) };
    }

    pub inline fn double(self: Fp2) Fp2 {
        return .{ .c0 = self.c0.double(), .c1 = self.c1.double() };
    }

    pub inline fn neg(self: Fp2) Fp2 {
        return .{ .c0 = self.c0.neg(), .c1 = self.c1.neg() };
    }

    pub inline fn conj(self: Fp2) Fp2 {
        return .{ .c0 = self.c0, .c1 = self.c1.neg() };
    }

    pub inline fn mulByFp(self: Fp2, s: Fp) Fp2 {
        return .{ .c0 = self.c0.mul(s), .c1 = self.c1.mul(s) };
    }

    // Karatsuba multiplication in Fp2
    pub fn mul(self: Fp2, rhs: Fp2) Fp2 {
        const aa = self.c0.mul(rhs.c0);
        const bb = self.c1.mul(rhs.c1);
        const s0 = self.c0.add(self.c1);
        const s1 = rhs.c0.add(rhs.c1);
        return .{
            .c0 = aa.sub(bb),
            .c1 = s0.mul(s1).sub(aa).sub(bb),
        };
    }

    // Complex squaring trick: (a+bu)^2 = (a+b)(a-b) + 2ab*u
    pub fn sqr(self: Fp2) Fp2 {
        const ab = self.c0.mul(self.c1);
        return .{
            .c0 = self.c0.add(self.c1).mul(self.c0.sub(self.c1)),
            .c1 = ab.double(),
        };
    }

    // Multiply by quadratic/cubic non-residue xi = 9 + u
    pub fn mulByXi(self: Fp2) Fp2 {
        const c0_9 = self.c0.mulBySmall(9);
        const c1_9 = self.c1.mulBySmall(9);
        return .{
            .c0 = c0_9.sub(self.c1),
            .c1 = self.c0.add(c1_9),
        };
    }

    pub fn inv(self: Fp2) Fp2 {
        const norm = self.c0.sqr().add(self.c1.sqr());
        const inv_norm = norm.inv();
        return .{
            .c0 = self.c0.mul(inv_norm),
            .c1 = self.c1.neg().mul(inv_norm),
        };
    }
};

pub fn getFrob1(comptime idx: usize) Fp2 {
    return Fp2.fromRaw(FROB1_C0[idx], FROB1_C1[idx]);
}

pub fn getFrob2(comptime idx: usize) Fp {
    return Fp.fromRaw(FROB2_RAW[idx]);
}

pub fn getFrob3(comptime idx: usize) Fp2 {
    return Fp2.fromRaw(FROB3_C0[idx], FROB3_C1[idx]);
}

// ============================================================================
// Fp6 = Fp2[v] / (v^3 - xi)
// ============================================================================
pub const Fp6 = struct {
    c0: Fp2,
    c1: Fp2,
    c2: Fp2,

    pub const ZERO: Fp6 = .{ .c0 = Fp2.ZERO, .c1 = Fp2.ZERO, .c2 = Fp2.ZERO };
    pub const ONE: Fp6 = .{ .c0 = Fp2.ONE, .c1 = Fp2.ZERO, .c2 = Fp2.ZERO };

    pub inline fn eql(self: Fp6, rhs: Fp6) bool {
        return self.c0.eql(rhs.c0) and self.c1.eql(rhs.c1) and self.c2.eql(rhs.c2);
    }

    pub inline fn add(self: Fp6, rhs: Fp6) Fp6 {
        return .{
            .c0 = self.c0.add(rhs.c0),
            .c1 = self.c1.add(rhs.c1),
            .c2 = self.c2.add(rhs.c2),
        };
    }

    pub inline fn sub(self: Fp6, rhs: Fp6) Fp6 {
        return .{
            .c0 = self.c0.sub(rhs.c0),
            .c1 = self.c1.sub(rhs.c1),
            .c2 = self.c2.sub(rhs.c2),
        };
    }

    pub inline fn neg(self: Fp6) Fp6 {
        return .{ .c0 = self.c0.neg(), .c1 = self.c1.neg(), .c2 = self.c2.neg() };
    }

    pub inline fn mulByV(self: Fp6) Fp6 {
        return .{
            .c0 = self.c2.mulByXi(),
            .c1 = self.c0,
            .c2 = self.c1,
        };
    }

    // Sparse multiplication by (b0 + b1*v)
    pub fn mulBy01(self: Fp6, b0: Fp2, b1: Fp2) Fp6 {
        const a_a = self.c0.mul(b0);
        const b_b = self.c1.mul(b1);
        const t1 = self.c2.mul(b1).mulByXi().add(a_a);
        const t2 = self.c0.add(self.c1).mul(b0.add(b1)).sub(a_a).sub(b_b);
        const t3 = self.c2.mul(b0).add(b_b);
        return .{ .c0 = t1, .c1 = t2, .c2 = t3 };
    }

    // Sparse multiplication by (b0, 0, 0)
    pub fn mulBy0(self: Fp6, b0: Fp2) Fp6 {
        return .{
            .c0 = self.c0.mul(b0),
            .c1 = self.c1.mul(b0),
            .c2 = self.c2.mul(b0),
        };
    }

    // Karatsuba multiplication in Fp6
    pub fn mul(self: Fp6, rhs: Fp6) Fp6 {
        const t0 = self.c0.mul(rhs.c0);
        const t1 = self.c1.mul(rhs.c1);
        const t2 = self.c2.mul(rhs.c2);

        const c0 = self.c1.add(self.c2).mul(rhs.c1.add(rhs.c2)).sub(t1).sub(t2).mulByXi().add(t0);
        const c1 = self.c0.add(self.c1).mul(rhs.c0.add(rhs.c1)).sub(t0).sub(t1).add(t2.mulByXi());
        const c2 = self.c0.add(self.c2).mul(rhs.c0.add(rhs.c2)).sub(t0).sub(t2).add(t1);
        return .{ .c0 = c0, .c1 = c1, .c2 = c2 };
    }

    // Chung-Hasan squaring in Fp6
    pub fn sqr(self: Fp6) Fp6 {
        const s0 = self.c0.sqr();
        const ab = self.c0.mul(self.c1);
        const s1 = ab.double();
        const s2 = self.c0.sub(self.c1).add(self.c2).sqr();
        const bc = self.c1.mul(self.c2);
        const s3 = bc.double();
        const s4 = self.c2.sqr();

        return .{
            .c0 = s3.mulByXi().add(s0),
            .c1 = s4.mulByXi().add(s1),
            .c2 = s1.add(s2).add(s3).sub(s0).sub(s4),
        };
    }

    pub fn inv(self: Fp6) Fp6 {
        const c0 = self.c0.sqr().sub(self.c1.mul(self.c2).mulByXi());
        const c1 = self.c2.sqr().mulByXi().sub(self.c0.mul(self.c1));
        const c2 = self.c1.sqr().sub(self.c0.mul(self.c2));
        const t = self.c0.mul(c0).add(self.c2.mul(c1).add(self.c1.mul(c2)).mulByXi()).inv();
        return .{
            .c0 = c0.mul(t),
            .c1 = c1.mul(t),
            .c2 = c2.mul(t),
        };
    }
};

// ============================================================================
// Fp12 = Fp6[w] / (w^2 - v)
// ============================================================================
pub const Fp12 = struct {
    c0: Fp6,
    c1: Fp6,

    pub const ONE: Fp12 = .{ .c0 = Fp6.ONE, .c1 = Fp6.ZERO };

    pub inline fn eql(self: Fp12, rhs: Fp12) bool {
        return self.c0.eql(rhs.c0) and self.c1.eql(rhs.c1);
    }

    pub inline fn conj(self: Fp12) Fp12 {
        return .{ .c0 = self.c0, .c1 = self.c1.neg() };
    }

    pub fn mul(self: Fp12, rhs: Fp12) Fp12 {
        const aa = self.c0.mul(rhs.c0);
        const bb = self.c1.mul(rhs.c1);
        const o = self.c0.add(self.c1).mul(rhs.c0.add(rhs.c1)).sub(aa).sub(bb);
        return .{
            .c0 = aa.add(bb.mulByV()),
            .c1 = o,
        };
    }

    pub fn sqr(self: Fp12) Fp12 {
        const ab = self.c0.mul(self.c1);
        const c0 = self.c0.add(self.c1).mul(self.c0.add(self.c1.mulByV())).sub(ab).sub(ab.mulByV());
        const c1 = ab.add(ab);
        return .{ .c0 = c0, .c1 = c1 };
    }

    // Sparse D-type twist line multiplication:
    // rhs has c0 = (d0, 0, 0), c1 = (d3, d4, 0)
    pub fn mulBy034(self: Fp12, d0: Fp2, d3: Fp2, d4: Fp2) Fp12 {
        const a = self.c0.mulBy0(d0);
        const b = self.c1.mulBy01(d3, d4);
        const e = self.c0.add(self.c1).mulBy01(d0.add(d3), d4);
        return .{
            .c0 = a.add(b.mulByV()),
            .c1 = e.sub(a).sub(b),
        };
    }

    pub fn inv(self: Fp12) Fp12 {
        const t = self.c0.sqr().sub(self.c1.sqr().mulByV()).inv();
        return .{
            .c0 = self.c0.mul(t),
            .c1 = self.c1.neg().mul(t),
        };
    }

    pub fn frobeniusP(self: Fp12) Fp12 {
        return .{
            .c0 = .{
                .c0 = self.c0.c0.conj(),
                .c1 = self.c0.c1.conj().mul(getFrob1(1)),
                .c2 = self.c0.c2.conj().mul(getFrob1(3)),
            },
            .c1 = .{
                .c0 = self.c1.c0.conj().mul(getFrob1(0)),
                .c1 = self.c1.c1.conj().mul(getFrob1(2)),
                .c2 = self.c1.c2.conj().mul(getFrob1(4)),
            },
        };
    }

    pub fn frobeniusP2(self: Fp12) Fp12 {
        return .{
            .c0 = .{
                .c0 = self.c0.c0,
                .c1 = self.c0.c1.mulByFp(getFrob2(1)),
                .c2 = self.c0.c2.mulByFp(getFrob2(3)),
            },
            .c1 = .{
                .c0 = self.c1.c0.mulByFp(getFrob2(0)),
                .c1 = self.c1.c1.mulByFp(getFrob2(2)),
                .c2 = self.c1.c2.mulByFp(getFrob2(4)),
            },
        };
    }

    pub fn frobeniusP3(self: Fp12) Fp12 {
        return .{
            .c0 = .{
                .c0 = self.c0.c0.conj(),
                .c1 = self.c0.c1.conj().mul(getFrob3(1)),
                .c2 = self.c0.c2.conj().mul(getFrob3(3)),
            },
            .c1 = .{
                .c0 = self.c1.c0.conj().mul(getFrob3(0)),
                .c1 = self.c1.c1.conj().mul(getFrob3(2)),
                .c2 = self.c1.c2.conj().mul(getFrob3(4)),
            },
        };
    }

    pub fn powU64(self: Fp12, exp: u64) Fp12 {
        var res = ONE;
        var base = self;
        var e = exp;
        while (e > 0) : (e >>= 1) {
            if ((e & 1) != 0) res = res.mul(base);
            base = base.sqr();
        }
        return res;
    }
};
