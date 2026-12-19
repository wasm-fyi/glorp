const fp = @import("fp.zig");
const tower = @import("tower.zig");
const Fp = fp.Fp;
const Fr = fp.Fr;
const Fp2 = tower.Fp2;

const G1_B: Fp = Fp.fromU64(3);

const TWIST_B_C0: [4]u64 = .{
    0x3267e6dc24a138e5,
    0xb5b4c5e559dbefa3,
    0x81be18991be06ac3,
    0x2b149d40ceb8aaae,
};
const TWIST_B_C1: [4]u64 = .{
    0xe4a2bd0685c315d2,
    0xa74fa084e52d1852,
    0xcd2cafadeed8fdf4,
    0x009713b03af0fed4,
};
const G2_X_C0: [4]u64 = .{
    0x46debd5cd992f6ed,
    0x674322d4f75edadd,
    0x426a00665e5c4479,
    0x1800deef121f1e76,
};
const G2_X_C1: [4]u64 = .{
    0x97e485b7aef312c2,
    0xf1aa493335a9e712,
    0x7260bfb731fb5d25,
    0x198e9393920d483a,
};
const G2_Y_C0: [4]u64 = .{
    0x4ce6cc0166fa7daa,
    0xe3d1e7690c43d37b,
    0x4aab71808dcb408f,
    0x12c85ea5db8c6deb,
};
const G2_Y_C1: [4]u64 = .{
    0x55acdadcd122975b,
    0xbc4b313370b38ef3,
    0xec9e99ad690c3395,
    0x090689d0585ff075,
};

// ============================================================================
// BN254 G1: y^2 = x^3 + 3 over Fp
// ============================================================================
pub const G1Affine = struct {
    x: Fp,
    y: Fp,
    infinity: bool,

    pub const IDENTITY: G1Affine = .{ .x = Fp.ZERO, .y = Fp.ZERO, .infinity = true };

    pub fn generator() G1Affine {
        return .{ .x = Fp.ONE, .y = Fp.fromU64(2), .infinity = false };
    }

    pub fn isOnCurve(self: G1Affine) bool {
        if (self.infinity) return true;
        const lhs = self.y.sqr();
        const rhs = self.x.sqr().mul(self.x).add(G1_B);
        return lhs.eql(rhs);
    }

    pub fn neg(self: G1Affine) G1Affine {
        if (self.infinity) return self;
        return .{ .x = self.x, .y = self.y.neg(), .infinity = false };
    }

    pub fn toJac(self: G1Affine) G1Jac {
        if (self.infinity) return G1Jac.IDENTITY;
        return .{ .x = self.x, .y = self.y, .z = Fp.ONE };
    }
};

pub const G1Jac = struct {
    x: Fp,
    y: Fp,
    z: Fp,

    pub const IDENTITY: G1Jac = .{ .x = Fp.ONE, .y = Fp.ONE, .z = Fp.ZERO };

    pub inline fn isIdentity(self: G1Jac) bool {
        return self.z.isZero();
    }

    pub fn neg(self: G1Jac) G1Jac {
        return .{ .x = self.x, .y = self.y.neg(), .z = self.z };
    }

    // Complete doubling for a = 0 curve y^2 = x^3 + 3
    pub fn double(self: G1Jac) G1Jac {
        if (self.isIdentity() or self.y.isZero()) return IDENTITY;
        const a = self.x.sqr();
        const b = self.y.sqr();
        const c = b.sqr();
        const xb = self.x.add(b).sqr();
        const d = xb.sub(a).sub(c).double();
        const e = a.mulBySmall(3);
        const f = e.sqr();
        const x3 = f.sub(d.double());
        const c8 = c.double().double().double();
        const y3 = e.mul(d.sub(x3)).sub(c8);
        const z3 = self.y.mul(self.z).double();
        return .{ .x = x3, .y = y3, .z = z3 };
    }

    // Mixed Jacobian + Affine addition
    pub fn addMixed(self: G1Jac, rhs: G1Affine) G1Jac {
        if (rhs.infinity) return self;
        if (self.isIdentity()) return rhs.toJac();

        const z1z1 = self.z.sqr();
        const uu2 = rhs.x.mul(z1z1);
        const s2 = rhs.y.mul(self.z).mul(z1z1);
        const h = uu2.sub(self.x);
        const r = s2.sub(self.y);

        if (h.isZero()) {
            if (r.isZero()) return self.double();
            return IDENTITY;
        }

        const hh = h.sqr();
        const hhh = h.mul(hh);
        const v = self.x.mul(hh);
        const x3 = r.sqr().sub(hhh).sub(v.double());
        const y3 = r.mul(v.sub(x3)).sub(self.y.mul(hhh));
        const z3 = self.z.mul(h);
        return .{ .x = x3, .y = y3, .z = z3 };
    }

    // General Jacobian + Jacobian addition
    pub fn add(self: G1Jac, rhs: G1Jac) G1Jac {
        if (self.isIdentity()) return rhs;
        if (rhs.isIdentity()) return self;

        const z1z1 = self.z.sqr();
        const z2z2 = rhs.z.sqr();
        const uu1 = self.x.mul(z2z2);
        const uu2 = rhs.x.mul(z1z1);
        const s1 = self.y.mul(rhs.z).mul(z2z2);
        const s2 = rhs.y.mul(self.z).mul(z1z1);
        const h = uu2.sub(uu1);
        const r = s2.sub(s1);

        if (h.isZero()) {
            if (r.isZero()) return self.double();
            return IDENTITY;
        }

        const hh = h.sqr();
        const hhh = h.mul(hh);
        const v = uu1.mul(hh);
        const x3 = r.sqr().sub(hhh).sub(v.double());
        const y3 = r.mul(v.sub(x3)).sub(s1.mul(hhh));
        const z3 = self.z.mul(rhs.z).mul(h);
        return .{ .x = x3, .y = y3, .z = z3 };
    }

    pub fn toAffine(self: G1Jac) G1Affine {
        if (self.isIdentity()) return G1Affine.IDENTITY;
        const zinv = self.z.inv();
        const zinv2 = zinv.sqr();
        const zinv3 = zinv2.mul(zinv);
        return .{
            .x = self.x.mul(zinv2),
            .y = self.y.mul(zinv3),
            .infinity = false,
        };
    }

    // 4-bit windowed scalar multiplication by canonical scalar limbs
    pub fn scalarMulRaw(base: G1Affine, scalar_limbs: [4]u64) G1Jac {
        if (base.infinity) return IDENTITY;
        var table: [16]G1Jac = undefined;
        table[0] = IDENTITY;
        table[1] = base.toJac();
        for (2..16) |k| {
            table[k] = table[k - 1].addMixed(base);
        }

        var acc = IDENTITY;
        var limb_idx: usize = 4;
        while (limb_idx > 0) {
            limb_idx -= 1;
            const limb = scalar_limbs[limb_idx];
            var shift: u6 = 60;
            while (true) {
                acc = acc.double().double().double().double();
                const nib: usize = @intCast((limb >> shift) & 0xf);
                if (nib != 0) acc = acc.add(table[nib]);
                if (shift == 0) break;
                shift -= 4;
            }
        }
        return acc;
    }

    pub fn scalarMul(base: G1Affine, s: Fr) G1Jac {
        return scalarMulRaw(base, s.toRaw());
    }
};

// Pippenger 4-bit bucketed Multi-Scalar Multiplication (MSM) over memory64 slices:
// Computes sum_{i=0..len-1} scalars[i] * points[i]
pub fn msmG1(points: []const G1Affine, scalars: []const Fr) G1Jac {
    const n = @min(points.len, scalars.len);
    if (n == 0) return G1Jac.IDENTITY;

    // 4-bit windows (64 windows across 256-bit scalars), 15 non-zero buckets per window
    var total = G1Jac.IDENTITY;
    var win: usize = 64;
    while (win > 0) {
        win -= 1;
        total = total.double().double().double().double();

        var buckets: [16]G1Jac = @splat(G1Jac.IDENTITY);
        const limb_idx = win >> 4;
        const shift: u6 = @intCast((win & 15) * 4);

        for (0..n) |i| {
            const raw = scalars[i].toRaw();
            const nib: usize = @intCast((raw[limb_idx] >> shift) & 0xf);
            if (nib != 0) {
                buckets[nib] = buckets[nib].addMixed(points[i]);
            }
        }

        // Running-sum bucket reduction: sum_{b=1..15} b * buckets[b]
        var running = G1Jac.IDENTITY;
        var win_sum = G1Jac.IDENTITY;
        var b: usize = 15;
        while (b >= 1) : (b -= 1) {
            if (!buckets[b].isIdentity()) {
                running = running.add(buckets[b]);
            }
            if (!running.isIdentity()) {
                win_sum = win_sum.add(running);
            }
        }
        total = total.add(win_sum);
    }
    return total;
}

// ============================================================================
// BN254 G2: y^2 = x^3 + 3/(9+u) over Fp2 (D-type sextic twist)
// ============================================================================
pub const G2Affine = struct {
    x: Fp2,
    y: Fp2,
    infinity: bool,

    pub const IDENTITY: G2Affine = .{ .x = Fp2.ZERO, .y = Fp2.ZERO, .infinity = true };

    pub fn twistB() Fp2 {
        return Fp2.fromRaw(TWIST_B_C0, TWIST_B_C1);
    }

    pub fn generator() G2Affine {
        return .{
            .x = Fp2.fromRaw(G2_X_C0, G2_X_C1),
            .y = Fp2.fromRaw(G2_Y_C0, G2_Y_C1),
            .infinity = false,
        };
    }

    pub fn isOnCurve(self: G2Affine) bool {
        if (self.infinity) return true;
        const lhs = self.y.sqr();
        const rhs = self.x.sqr().mul(self.x).add(twistB());
        return lhs.eql(rhs);
    }

    pub fn neg(self: G2Affine) G2Affine {
        if (self.infinity) return self;
        return .{ .x = self.x, .y = self.y.neg(), .infinity = false };
    }

    pub fn toJac(self: G2Affine) G2Jac {
        if (self.infinity) return G2Jac.IDENTITY;
        return .{ .x = self.x, .y = self.y, .z = Fp2.ONE };
    }

    // Frobenius endomorphism pi(Q) = (conj(x) * xi^((p-1)/3), conj(y) * xi^((p-1)/2))
    pub fn frobeniusP(self: G2Affine) G2Affine {
        if (self.infinity) return self;
        return .{
            .x = self.x.conj().mul(tower.getFrob1(1)),
            .y = self.y.conj().mul(tower.getFrob1(2)),
            .infinity = false,
        };
    }
};

pub const G2Jac = struct {
    x: Fp2,
    y: Fp2,
    z: Fp2,

    pub const IDENTITY: G2Jac = .{ .x = Fp2.ONE, .y = Fp2.ONE, .z = Fp2.ZERO };

    pub inline fn isIdentity(self: G2Jac) bool {
        return self.z.isZero();
    }

    pub fn double(self: G2Jac) G2Jac {
        if (self.isIdentity() or self.y.isZero()) return IDENTITY;
        const a = self.x.sqr();
        const b = self.y.sqr();
        const c = b.sqr();
        const xb = self.x.add(b).sqr();
        const d = xb.sub(a).sub(c).double();
        const e = a.double().add(a);
        const f = e.sqr();
        const x3 = f.sub(d.double());
        const c8 = c.double().double().double();
        const y3 = e.mul(d.sub(x3)).sub(c8);
        const z3 = self.y.mul(self.z).double();
        return .{ .x = x3, .y = y3, .z = z3 };
    }

    pub fn addMixed(self: G2Jac, rhs: G2Affine) G2Jac {
        if (rhs.infinity) return self;
        if (self.isIdentity()) return rhs.toJac();

        const z1z1 = self.z.sqr();
        const uu2 = rhs.x.mul(z1z1);
        const s2 = rhs.y.mul(self.z).mul(z1z1);
        const h = uu2.sub(self.x);
        const r = s2.sub(self.y);

        if (h.isZero()) {
            if (r.isZero()) return self.double();
            return IDENTITY;
        }

        const hh = h.sqr();
        const hhh = h.mul(hh);
        const v = self.x.mul(hh);
        const x3 = r.sqr().sub(hhh).sub(v.double());
        const y3 = r.mul(v.sub(x3)).sub(self.y.mul(hhh));
        const z3 = self.z.mul(h);
        return .{ .x = x3, .y = y3, .z = z3 };
    }

    pub fn add(self: G2Jac, rhs: G2Jac) G2Jac {
        if (self.isIdentity()) return rhs;
        if (rhs.isIdentity()) return self;

        const z1z1 = self.z.sqr();
        const z2z2 = rhs.z.sqr();
        const uu1 = self.x.mul(z2z2);
        const uu2 = rhs.x.mul(z1z1);
        const s1 = self.y.mul(rhs.z).mul(z2z2);
        const s2 = rhs.y.mul(self.z).mul(z1z1);
        const h = uu2.sub(uu1);
        const r = s2.sub(s1);

        if (h.isZero()) {
            if (r.isZero()) return self.double();
            return IDENTITY;
        }

        const hh = h.sqr();
        const hhh = h.mul(hh);
        const v = uu1.mul(hh);
        const x3 = r.sqr().sub(hhh).sub(v.double());
        const y3 = r.mul(v.sub(x3)).sub(s1.mul(hhh));
        const z3 = self.z.mul(rhs.z).mul(h);
        return .{ .x = x3, .y = y3, .z = z3 };
    }

    pub fn toAffine(self: G2Jac) G2Affine {
        if (self.isIdentity()) return G2Affine.IDENTITY;
        const zinv = self.z.inv();
        const zinv2 = zinv.sqr();
        const zinv3 = zinv2.mul(zinv);
        return .{
            .x = self.x.mul(zinv2),
            .y = self.y.mul(zinv3),
            .infinity = false,
        };
    }

    pub fn scalarMulRaw(base: G2Affine, scalar_limbs: [4]u64) G2Jac {
        if (base.infinity) return IDENTITY;
        var acc = IDENTITY;
        var limb_idx: usize = 4;
        while (limb_idx > 0) {
            limb_idx -= 1;
            const limb = scalar_limbs[limb_idx];
            var bit: u6 = 63;
            while (true) {
                acc = acc.double();
                if (((limb >> bit) & 1) != 0) {
                    acc = acc.addMixed(base);
                }
                if (bit == 0) break;
                bit -= 1;
            }
        }
        return acc;
    }

    pub fn scalarMul(base: G2Affine, s: Fr) G2Jac {
        return scalarMulRaw(base, s.toRaw());
    }
};
