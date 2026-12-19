const fp = @import("fp.zig");
const tower = @import("tower.zig");
const curve = @import("curve.zig");

const Fp2 = tower.Fp2;
const Fp12 = tower.Fp12;
const G1Affine = curve.G1Affine;
const G2Affine = curve.G2Affine;
const G2Jac = curve.G2Jac;

// BN254 parameter u = 4965661367192848881
pub const BN_U: u64 = 4965661367192848881;

// 2-NAF representation of 6*u + 2 (LSB-first, length 66)
const ATE_LOOP_NAF: [66]i8 = .{
    0,  0,  0,  1,  0,  1,  0,  -1, 0,  0,  -1, 0,  0,  0,  1,  0,
    0,  -1, 0,  -1, 0,  0,  0,  1,  0,  -1, 0,  0,  0,  0,  -1, 0,
    0,  1,  0,  -1, 0,  0,  1,  0,  0,  0,  0,  0,  -1, 0,  0,  -1,
    0,  1,  0,  -1, 0,  0,  0,  -1, 0,  -1, 0,  0,  0,  1,  0,  -1,
    0,  1,
};

pub const PairingPair = struct {
    p: G1Affine,
    q: G2Affine,
};

const LineEval = struct {
    d0: Fp2,
    d3: Fp2,
    d4: Fp2,
};

// Inversion-free Jacobian doubling + D-type twist tangent line evaluation at P = (xP, yP)
fn doubleLine(t: *G2Jac, p: G1Affine) LineEval {
    const x1 = t.x;
    const y1 = t.y;
    const z1 = t.z;

    const z1_sq = z1.sqr();
    const a = x1.sqr();
    const b = y1.sqr();
    const c = b.sqr();
    const d = x1.add(b).sqr().sub(a).sub(c).double();
    const e = a.double().add(a); // 3 * x1^2
    const g = e.sqr();

    const x3 = g.sub(d.double());
    const c8 = c.double().double().double();
    const y3 = e.mul(d.sub(x3)).sub(c8);
    const z3 = y1.mul(z1).double(); // 2 * y1 * z1

    t.* = .{ .x = x3, .y = y3, .z = z3 };

    // Line multiplied by 2 * y1 * z1^3:
    //   d0 = (z3 * z1^2) * yP
    //   d3 = -(e * z1^2) * xP
    //   d4 = e * x1 - 2 * b
    return .{
        .d0 = z3.mul(z1_sq).mulByFp(p.y),
        .d3 = e.mul(z1_sq).mulByFp(p.x).neg(),
        .d4 = e.mul(x1).sub(b.double()),
    };
}

// Inversion-free Jacobian mixed addition + D-type twist chord line evaluation at P = (xP, yP)
fn addLine(t: *G2Jac, q: G2Affine, p: G1Affine) LineEval {
    const z1_sq = t.z.sqr();
    const uu2 = q.x.mul(z1_sq);
    const s2 = q.y.mul(t.z).mul(z1_sq);
    const h = uu2.sub(t.x);
    const r = s2.sub(t.y);

    const hh = h.sqr();
    const hhh = h.mul(hh);
    const v = t.x.mul(hh);

    const x3 = r.sqr().sub(hhh).sub(v.double());
    const y3 = r.mul(v.sub(x3)).sub(t.y.mul(hhh));
    const z3 = t.z.mul(h);

    t.* = .{ .x = x3, .y = y3, .z = z3 };

    // Line multiplied by z3 = z1 * h:
    //   d0 = z3 * yP
    //   d3 = -r * xP
    //   d4 = r * q.x - z3 * q.y
    return .{
        .d0 = z3.mulByFp(p.y),
        .d3 = r.mulByFp(p.x).neg(),
        .d4 = r.mul(q.x).sub(z3.mul(q.y)),
    };
}

// Shared Multi-Miller Loop over N pairing inputs (shares Fp12 squaring across all pairs)
pub fn multiMillerLoop(comptime N: usize, pairs: [N]PairingPair) Fp12 {
    var accs: [N]G2Jac = undefined;
    var neg_qs: [N]G2Affine = undefined;
    var active: [N]bool = undefined;

    for (0..N) |i| {
        active[i] = !pairs[i].p.infinity and !pairs[i].q.infinity;
        if (active[i]) {
            accs[i] = pairs[i].q.toJac();
            neg_qs[i] = pairs[i].q.neg();
        }
    }

    var f = Fp12.ONE;
    var idx: usize = ATE_LOOP_NAF.len - 1;
    while (idx > 0) {
        idx -= 1;
        f = f.sqr();
        const naf = ATE_LOOP_NAF[idx];

        for (0..N) |i| {
            if (!active[i]) continue;
            const l_dbl = doubleLine(&accs[i], pairs[i].p);
            f = f.mulBy034(l_dbl.d0, l_dbl.d3, l_dbl.d4);

            if (naf == 1) {
                const l_add = addLine(&accs[i], pairs[i].q, pairs[i].p);
                f = f.mulBy034(l_add.d0, l_add.d3, l_add.d4);
            } else if (naf == -1) {
                const l_sub = addLine(&accs[i], neg_qs[i], pairs[i].p);
                f = f.mulBy034(l_sub.d0, l_sub.d3, l_sub.d4);
            }
        }
    }

    // BN254 Frobenius correction steps: Q1 = pi(Q), Q2 = -pi^2(Q)
    for (0..N) |i| {
        if (!active[i]) continue;
        const q1 = pairs[i].q.frobeniusP();
        const q2_neg = q1.frobeniusP().neg();

        const l1 = addLine(&accs[i], q1, pairs[i].p);
        f = f.mulBy034(l1.d0, l1.d3, l1.d4);
        const l2 = addLine(&accs[i], q2_neg, pairs[i].p);
        f = f.mulBy034(l2.d0, l2.d3, l2.d4);
    }

    return f;
}

// BN254 Final Exponentiation:
//   Easy part: f^((p^6 - 1)*(p^2 + 1))
//   Hard part: Fuentes-Castaneda et al. addition chain in cyclotomic subgroup G_{Phi_6}(Fp^2)
pub fn finalExponentiation(f: Fp12) Fp12 {
    // Easy part: f1 = conj(f) * f^-1 = f^(p^6 - 1)
    const f1 = f.conj().mul(f.inv());
    // f2 = f1^(p^2 + 1)
    const f2 = f1.frobeniusP2().mul(f1);

    // Hard part
    const ft1 = f2.powU64(BN_U);
    const ft2 = ft1.powU64(BN_U);
    const ft3 = ft2.powU64(BN_U);

    const fp1 = f2.frobeniusP();
    const fp2 = f2.frobeniusP2();
    const fp3 = f2.frobeniusP3();

    const y0 = fp1.mul(fp2.mul(fp3));
    const y1 = f2.conj();
    const y2 = ft2.frobeniusP2();
    const y3 = ft1.frobeniusP().conj();
    const y4 = ft1.mul(ft2.frobeniusP()).conj();
    const y5 = ft2.conj();
    const y6 = ft3.mul(ft3.frobeniusP()).conj();

    var t0 = y6.sqr().mul(y4.mul(y5));
    var t1 = t0.mul(y3.mul(y5));
    t0 = t0.mul(y2);
    t1 = t1.sqr().mul(t0).sqr();
    t0 = t1.mul(y1);
    t1 = t1.mul(y0);
    t0 = t0.sqr().mul(t1);
    return t0;
}

pub fn pairing(p: G1Affine, q: G2Affine) Fp12 {
    if (p.infinity or q.infinity) return Fp12.ONE;
    return finalExponentiation(multiMillerLoop(1, .{.{ .p = p, .q = q }}));
}

// 3-pairing product check:
// Computes finalExp(multiMillerLoop(p1, q1, p2, q2, p3, q3)) and checks product * precomputed_gt == 1
pub fn pairingProduct3Check(
    p1: G1Affine,
    q1: G2Affine,
    p2: G1Affine,
    q2: G2Affine,
    p3: G1Affine,
    q3: G2Affine,
    alpha_beta_gt: Fp12,
) struct { ok: bool, gt: Fp12 } {
    const ml = multiMillerLoop(3, .{
        .{ .p = p1, .q = q1 },
        .{ .p = p2, .q = q2 },
        .{ .p = p3, .q = q3 },
    });
    const fe = finalExponentiation(ml);
    const prod = fe.mul(alpha_beta_gt);
    return .{ .ok = prod.eql(Fp12.ONE), .gt = prod };
}
