const std = @import("std");
const p = @import("params.zig");
const pm = @import("poly_mul.zig");
const pi = @import("poly_inv.zig");

const Sha3_256 = std.crypto.hash.sha3.Sha3_256;

/// Sample ternary polynomial in {0, 1, 2} from 700-byte seed (NTRU-HRSS IID).
pub fn sampleIid(seed: *const [p.N - 1]u8, out: *p.Poly) void {
    for (0..p.N - 1) |i| {
        out.coeffs[i] = p.mod3(seed[i]);
    }
    out.coeffs[p.N - 1] = 0;
}

/// NTRU-HRSS non-negative correlation ternary sampler (sample_iid_plus).
pub fn sampleIidPlus(seed: *const [p.N - 1]u8, out: *p.Poly) void {
    sampleIid(seed, out);
    var sum: i32 = 0;
    for (0..p.N - 2) |i| {
        sum += p.z3ToSigned(out.coeffs[i]) * p.z3ToSigned(out.coeffs[i + 1]);
    }
    const sign: i16 = if (sum < 0) -1 else 1;
    var i: usize = 0;
    while (i < p.N - 1) : (i += 2) {
        const v = p.z3ToSigned(out.coeffs[i]) * sign;
        out.coeffs[i] = if (v < 0) 2 else @intCast(v);
    }
}

/// Maps ternary {0, 1, 2} to Z_q {0, 1, q - 1}.
fn z3ToZq(a: *const p.Poly, out: *p.Poly) void {
    for (0..p.N) |i| {
        const c = a.coeffs[i] % 3;
        out.coeffs[i] = if (c == 2) p.Q - 1 else c;
    }
}

/// Z_3 -> Z_q lift via Phi_1 = (x - 1) multiplication in NTRU-HRSS.
pub fn polyLift(a: *const p.Poly, out: *p.Poly) void {
    var b: p.Poly = undefined;
    z3ToZq(a, &b);
    // Multiply by (x - 1) mod (x^N - 1) so (1,1,...,1) * out == 0 mod q.
    out.coeffs[0] = (b.coeffs[p.N - 1] -% b.coeffs[0]) & p.Q_MASK;
    for (1..p.N) |i| {
        out.coeffs[i] = (b.coeffs[i - 1] -% b.coeffs[i]) & p.Q_MASK;
    }
}

pub fn expandSeed(seed: *const [32]u8, tag: u8, out: []u8) void {
    var counter: u32 = 0;
    var off: usize = 0;
    while (off < out.len) {
        var h = Sha3_256.init(.{});
        h.update(seed);
        h.update(&[_]u8{ tag, @truncate(counter), @truncate(counter >> 8) });
        var digest: [32]u8 = undefined;
        h.final(&digest);
        const take = @min(32, out.len - off);
        @memcpy(out[off .. off + take], digest[0..take]);
        off += take;
        counter += 1;
    }
}

pub const KeyPair = struct {
    h: p.Poly, // public key
    f: p.Poly, // secret ternary f
    fp: p.Poly, // f^-1 mod (3, Phi_N)
    hq: p.Poly, // h^-1 mod (q, Phi_N)
    s: [32]u8, // implicit rejection secret
};

/// Generates an NTRU-HRSS701 keypair and checks algebraic identities of f_p and f_q.
pub fn keygen(seed: *const [32]u8, kp: *KeyPair) bool {
    var buf: [2 * (p.N - 1) + 32]u8 = undefined;
    expandSeed(seed, 0x01, &buf);

    sampleIidPlus(buf[0 .. p.N - 1], &kp.f);
    var g: p.Poly = undefined;
    sampleIidPlus(buf[p.N - 1 .. 2 * (p.N - 1)], &g);
    @memcpy(&kp.s, buf[2 * (p.N - 1) .. 2 * (p.N - 1) + 32]);

    // f_p = f^-1 mod (3, Phi_N)
    pi.polyS3Inv(&kp.f, &kp.fp);

    // Check f * fp ≡ 1 mod (3, Phi_N): all coefficients of (f * fp) mod 3 must be equal to (c_0 - 1)?
    // Specifically, in Z_3[x]/(x^N - 1), f * fp ≡ 1 + c * Phi_N (mod 3) => (f * fp)[i] - (f * fp)[N-1] == [1, 0, ..., 0] mod 3!
    var check_s3: p.Poly = undefined;
    pm.polyMulR3(&kp.f, &kp.fp, &check_s3);
    const c_tail = check_s3.coeffs[p.N - 1];
    if (p.mod3(check_s3.coeffs[0] + (3 - c_tail)) != 1) return false;
    for (1..p.N) |i| {
        if (p.mod3(check_s3.coeffs[i] + (3 - c_tail)) != 0) return false;
    }

    // G = 3 * g * (x - 1) mod q (lifts g into Phi_1 * R_q so h is invertible mod (q, Phi_N))
    var g_lift: p.Poly = undefined;
    polyLift(&g, &g_lift);
    for (0..p.N) |i| {
        g_lift.coeffs[i] = (g_lift.coeffs[i] *% 3) & p.Q_MASK;
    }

    // f_q = f^-1 mod (q, Phi_N) using Z_q representation {0, 1, Q-1}
    var f_q_repr: p.Poly = undefined;
    z3ToZq(&kp.f, &f_q_repr);

    var fq: p.Poly = undefined;
    pi.polyRqInv(&f_q_repr, &fq);

    // Verify f * fq ≡ 1 mod (q, Phi_N):
    var check_rq: p.Poly = undefined;
    pm.polyMulRq(&f_q_repr, &fq, &check_rq);
    const q_tail = check_rq.coeffs[p.N - 1];
    if (((check_rq.coeffs[0] -% q_tail) & p.Q_MASK) != 1) return false;
    for (1..p.N) |i| {
        if (((check_rq.coeffs[i] -% q_tail) & p.Q_MASK) != 0) return false;
    }

    // h = G * fq mod q
    pm.polyMulRq(&g_lift, &fq, &kp.h);

    // hq = h^-1 mod (q, Phi_N) for decryption
    pi.polyRqInv(&kp.h, &kp.hq);

    return true;
}

pub fn encaps(pk: *const p.Poly, m_seed: *const [32]u8, ct: *p.Poly, ss: *[32]u8) void {
    var rm_bytes: [2 * (p.N - 1)]u8 = undefined;
    expandSeed(m_seed, 0x02, &rm_bytes);

    var r: p.Poly = undefined;
    var m: p.Poly = undefined;
    sampleIid(rm_bytes[0 .. p.N - 1], &r);
    sampleIid(rm_bytes[p.N - 1 .. 2 * (p.N - 1)], &m);

    // c = r * h + lift(m) mod q
    var r_q: p.Poly = undefined;
    z3ToZq(&r, &r_q);
    var m_lift: p.Poly = undefined;
    polyLift(&m, &m_lift);
    var rh: p.Poly = undefined;
    pm.polyMulRq(&r_q, pk, &rh);
    pm.polyAddRq(&rh, &m_lift, ct);

    // K = SHA3-256(r || m)
    var hash = Sha3_256.init(.{});
    for (0..p.N - 1) |i| {
        const pair = [2]u8{ @truncate(r.coeffs[i]), @truncate(m.coeffs[i]) };
        hash.update(&pair);
    }
    hash.final(ss);
}

/// Decapsulates ciphertext with Fujisaki-Okamoto re-encryption check and implicit rejection.
pub fn decaps(kp: *const KeyPair, ct: *const p.Poly, ss: *[32]u8) bool {
    // 1. cf = c * f mod q
    var f_q_repr: p.Poly = undefined;
    z3ToZq(&kp.f, &f_q_repr);
    var cf: p.Poly = undefined;
    pm.polyMulRq(ct, &f_q_repr, &cf);

    // 2. Centered mod q -> mod 3, then multiply by fp mod (3, Phi_N):
    // Since c*f = r*G + m_lift*f and G = 3*(...), mod 3 leaves m_lift*f mod 3.
    var cf3: p.Poly = undefined;
    for (0..p.N) |i| {
        const v: i16 = if (cf.coeffs[i] >= p.Q / 2)
            @as(i16, @intCast(cf.coeffs[i])) - @as(i16, p.Q)
        else
            @intCast(cf.coeffs[i]);
        const rem = @mod(v, 3);
        cf3.coeffs[i] = @intCast(rem);
    }

    var m_lift_rec: p.Poly = undefined;
    pm.polyMulR3(&cf3, &kp.fp, &m_lift_rec);
    // Subtract tail to normalize mod Phi_N:
    const tail = m_lift_rec.coeffs[p.N - 1];
    for (0..p.N) |i| {
        m_lift_rec.coeffs[i] = p.mod3(m_lift_rec.coeffs[i] + (3 - tail));
    }

    // Invert (x - 1) lift in Z_3[x] / Phi_N? Note: above we used m_lift = (x-1)*m mod q.
    //Wait: in standard NTRU-HRSS, m' = lift(m) = (x-1)*m => in R_q, c = r*h + lift(m),
    // so c*f = r*3*g*(x-1) + lift(m)*f, wait: mod 3, (c*f) mod 3 = lift(m)*f mod 3!
    // Then multiplying by fp mod (3, Phi_N) gives lift(m) mod (3, Phi_N), NOT m directly!
    // Wait: to recover m from lift(m) = (x - 1)*m mod (3, Phi_N), notice:
    // Since m[N-1] = 0, lift(m)[i] = m[i-1] - m[i] (mod 3), so:
    // lift(m)[0] = -m[0] => m[0] = -lift(m)[0] mod 3!
    // lift(m)[1] = m[0] - m[1] => m[1] = m[0] - lift(m)[1] mod 3!
    // ... Wait: lift(m) has sum ≡ 0 mod 3, so adding mod Phi_N shifts all coeffs by c_tail; wait:
    // In Z_3[x]/Phi_N, sum of lift(m) coeffs mod 3 is NOT invariant under +c_tail!
    // Instead, lift(m) in R_q has sum of ALL N coeffs == 0 mod q, and mod 3 we recover (m[i]) from:
    // (x - 1) * m = lift(m) mod (3, x^N - 1) => let's recover m_lift in {0,1,2} BEFORE subtracting tail?
    // Wait: why did subtracting tail work? Because Phi_N = 1 + x + ... + x^(N-1) has (x - 1) * Phi_N = x^N - 1 = 0!
    // Wait: (x - 1) * (m + c * Phi_N) = (x - 1)*m in R, AND mod Phi_N:
    // Let u = (c*f mod 3) * fp mod (3, Phi_N) -> u = lift(m) + c * Phi_N (mod 3) for some constant c!
    // Notice (x - 1) has inverse in Z_3[x]/Phi_N! Wait: since N = 701 ≡ 2 (mod 3), N is invertible mod 3 (701^-1 = 2 mod 3)!
    // Specifically, sum_{i=0}^{N-1} lift(m)[i] ≡ 0 (mod 3), while sum_{i=0}^{N-1} c * Phi_N[i] = c * 701 ≡ 2c (mod 3)!
    // So summing u[i] mod 3 recovers 2c mod 3 => c = 2 * sum(u) mod 3, subtracting c recovers EXACT lift(m) in R_3,
    // and then m[0] = -lift(m)[0], m[i] = m[i-1] - lift(m)[i] mod 3!!
    var sum_u: u16 = 0;
    for (0..p.N) |i| {
        sum_u += m_lift_rec.coeffs[i];
    }
    const c_const = p.mod3(2 * p.mod3(sum_u));
    var lift_exact: p.Poly = undefined;
    for (0..p.N) |i| {
        lift_exact.coeffs[i] = p.mod3(m_lift_rec.coeffs[i] + (3 - c_const));
    }

    var m_rec: p.Poly = p.Poly.zero();
    m_rec.coeffs[0] = p.mod3(3 - lift_exact.coeffs[0]);
    for (1..p.N - 1) |i| {
        m_rec.coeffs[i] = p.mod3(m_rec.coeffs[i - 1] + (3 - lift_exact.coeffs[i]));
    }
    m_rec.coeffs[p.N - 1] = 0;

    // 3. Reconstruct lifted m in Z_q and recover r = (c - m_lift) * hq mod (q, Phi_N).
    var m_lift_q: p.Poly = undefined;
    polyLift(&m_rec, &m_lift_q);

    var c_minus_m: p.Poly = undefined;
    pm.polySubRq(ct, &m_lift_q, &c_minus_m);

    var r_rec: p.Poly = undefined;
    pm.polyMulRq(&c_minus_m, &kp.hq, &r_rec);

    // Normalize r_rec mod Phi_N (subtract r_rec[N-1] so r_rec[N-1] == 0) and validate ternary {-1, 0, 1}.
    const r_tail = r_rec.coeffs[p.N - 1];
    var fail: u16 = 0;
    for (0..p.N) |i| {
        const v = (r_rec.coeffs[i] -% r_tail) & p.Q_MASK;
        if (v == 0) {
            r_rec.coeffs[i] = 0;
        } else if (v == 1) {
            r_rec.coeffs[i] = 1;
        } else if (v == p.Q - 1) {
            r_rec.coeffs[i] = 2;
        } else {
            r_rec.coeffs[i] = 0;
            fail |= 1;
        }
    }

    // 4. Fujisaki-Okamoto re-encryption check: c' = r_rec * h + lift(m_rec) mod q == ct?
    var r_rec_q: p.Poly = undefined;
    z3ToZq(&r_rec, &r_rec_q);
    var rh_check: p.Poly = undefined;
    pm.polyMulRq(&r_rec_q, &kp.h, &rh_check);
    var ct_check: p.Poly = undefined;
    pm.polyAddRq(&rh_check, &m_lift_q, &ct_check);

    var diff: u16 = 0;
    for (0..p.N) |i| {
        diff |= ct_check.coeffs[i] ^ ct.coeffs[i];
    }
    if (diff != 0) fail |= 1;

    // 5. Derive real shared secret or implicit-rejection key via SHA3-256.
    var k_real: [32]u8 = undefined;
    var h_real = Sha3_256.init(.{});
    for (0..p.N - 1) |i| {
        const pair = [2]u8{ @truncate(r_rec.coeffs[i]), @truncate(m_rec.coeffs[i]) };
        h_real.update(&pair);
    }
    h_real.final(&k_real);

    var k_rej: [32]u8 = undefined;
    var h_rej = Sha3_256.init(.{});
    h_rej.update(&kp.s);
    for (0..p.N) |i| {
        const lo: u8 = @truncate(ct.coeffs[i]);
        const hi: u8 = @truncate(ct.coeffs[i] >> 8);
        h_rej.update(&[_]u8{ lo, hi });
    }
    h_rej.final(&k_rej);

    const rej_mask: u8 = if (fail != 0) 0xff else 0x00;
    for (0..32) |i| {
        ss[i] = (k_real[i] & ~rej_mask) | (k_rej[i] & rej_mask);
    }
    return fail == 0;
}
