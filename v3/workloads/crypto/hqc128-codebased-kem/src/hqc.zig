//! HQC-128 Quasi-Cyclic Code-Based KEM (NIST Round-4):
//!   n = 17669, w = 66, wr = 75, we = 75, concatenated RM(1,7)x3 + RS[46, 16, 31]

const std = @import("std");
const ring = @import("gf2_ring.zig");
const rm = @import("rm_code.zig");

const Shake256 = std.crypto.hash.sha3.Shake256;
const Sha3_256 = std.crypto.hash.sha3.Sha3_256;
const Sha3_512 = std.crypto.hash.sha3.Sha3_512;

pub const W_KEY: usize = 66;
pub const W_R: usize = 75;
pub const W_E: usize = 75;

pub const PublicKey = struct {
    h: ring.Poly,
    s: ring.Poly,
};

pub const SecretKey = struct {
    x_idx: [W_KEY]u16,
    y_idx: [W_KEY]u16,
    sigma: [16]u8,
};

pub const Ciphertext = struct {
    u: ring.Poly,
    v: [ring.N1N2_BYTES]u8,
    d: [64]u8,
};

fn sampleSparseIndices(domain: []const u8, seed: []const u8, out: []u16) void {
    var h = Shake256.init(.{});
    h.update(domain);
    h.update(seed);
    var stream: [512]u8 = undefined;
    h.squeeze(&stream);

    var count: usize = 0;
    var off: usize = 0;
    while (count < out.len) {
        if (off + 4 > stream.len) {
            var h2 = Shake256.init(.{});
            h2.update("REEXPAND");
            h2.update(&stream);
            h2.squeeze(&stream);
            off = 0;
        }
        const raw = @as(u32, stream[off]) |
            (@as(u32, stream[off + 1]) << 8) |
            (@as(u32, stream[off + 2]) << 16);
        off += 3;
        const cand: u16 = @intCast(raw % @as(u32, @intCast(ring.N)));
        var dup = false;
        for (0..count) |k| {
            if (out[k] == cand) {
                dup = true;
                break;
            }
        }
        if (!dup) {
            out[count] = cand;
            count += 1;
        }
    }
}

fn sampleDensePoly(seed: []const u8, out: *ring.Poly) void {
    var h = Shake256.init(.{});
    h.update("HQC128-H-DENSE");
    h.update(seed);
    var bytes: [ring.VEC_BYTES]u8 = undefined;
    h.squeeze(&bytes);
    out.* = ring.Poly.zero();
    for (0..ring.VEC_WORDS) |wi| {
        var word: u64 = 0;
        for (0..8) |b| {
            const bi = wi * 8 + b;
            if (bi < ring.VEC_BYTES) {
                word |= @as(u64, bytes[bi]) << @intCast(b * 8);
            }
        }
        out.w[wi] = word;
    }
    out.w[ring.VEC_WORDS - 1] &= ring.TOP_MASK;
}

pub fn keygen(seed: [32]u8, alloc: std.mem.Allocator) !struct { pk: *PublicKey, sk: *SecretKey } {
    const pk = try alloc.create(PublicKey);
    const sk = try alloc.create(SecretKey);

    sampleDensePoly(&seed, &pk.h);
    sampleSparseIndices("HQC128-SK-X", &seed, &sk.x_idx);
    sampleSparseIndices("HQC128-SK-Y", &seed, &sk.y_idx);

    var sigma_hash: [32]u8 = undefined;
    var sh = Sha3_256.init(.{});
    sh.update("HQC128-SIGMA");
    sh.update(&seed);
    sh.final(&sigma_hash);
    @memcpy(&sk.sigma, sigma_hash[0..16]);

    const x_poly = ring.Poly.fromSparse(&sk.x_idx);
    ring.mulSparseDense(&pk.s, &sk.y_idx, &pk.h);
    pk.s.xorAssign(&x_poly);

    return .{ .pk = pk, .sk = sk };
}

fn hashG(m: *const [16]u8, pk: *const PublicKey, theta_out: *[64]u8) void {
    var h_bytes: [ring.VEC_BYTES]u8 = undefined;
    var s_bytes: [ring.VEC_BYTES]u8 = undefined;
    pk.h.toBytes(&h_bytes);
    pk.s.toBytes(&s_bytes);
    var sh = Sha3_512.init(.{});
    sh.update("HQC128-G");
    sh.update(m);
    sh.update(&h_bytes);
    sh.update(&s_bytes);
    sh.final(theta_out);
}

fn hashH(m: *const [16]u8, d_out: *[64]u8) void {
    var sh = Sha3_512.init(.{});
    sh.update("HQC128-H");
    sh.update(m);
    sh.final(d_out);
}

fn hashK(m: *const [16]u8, ct: *const Ciphertext, ss_out: *[32]u8) void {
    var u_bytes: [ring.VEC_BYTES]u8 = undefined;
    ct.u.toBytes(&u_bytes);
    var sh = Sha3_256.init(.{});
    sh.update("HQC128-K");
    sh.update(m);
    sh.update(&u_bytes);
    sh.update(&ct.v);
    sh.update(&ct.d);
    sh.final(ss_out);
}

fn pkeEncrypt(
    pk: *const PublicKey,
    m: *const [16]u8,
    theta: *const [64]u8,
    u_out: *ring.Poly,
    v_out: *[ring.N1N2_BYTES]u8,
) void {
    var r1_idx: [W_R]u16 = undefined;
    var r2_idx: [W_R]u16 = undefined;
    var e_idx: [W_E]u16 = undefined;
    sampleSparseIndices("HQC128-R1", theta, &r1_idx);
    sampleSparseIndices("HQC128-R2", theta, &r2_idx);
    sampleSparseIndices("HQC128-ERR", theta, &e_idx);

    const r1_poly = ring.Poly.fromSparse(&r1_idx);
    ring.mulSparseDense(u_out, &r2_idx, &pk.h);
    u_out.xorAssign(&r1_poly);

    var r2s: ring.Poly = undefined;
    ring.mulSparseDense(&r2s, &r2_idx, &pk.s);
    const e_poly = ring.Poly.fromSparse(&e_idx);
    r2s.xorAssign(&e_poly);

    var encoded: [ring.N1N2_BYTES]u8 = undefined;
    rm.rmRsEncode(m, &encoded);

    var r2s_bytes: [ring.VEC_BYTES]u8 = undefined;
    r2s.toBytes(&r2s_bytes);
    for (0..ring.N1N2_BYTES) |i| {
        v_out[i] = encoded[i] ^ r2s_bytes[i];
    }
}

pub fn encaps(pk: *const PublicKey, m: [16]u8, alloc: std.mem.Allocator) !struct { ct: *Ciphertext, ss: [32]u8 } {
    const ct = try alloc.create(Ciphertext);
    var theta: [64]u8 = undefined;
    hashG(&m, pk, &theta);
    pkeEncrypt(pk, &m, &theta, &ct.u, &ct.v);
    hashH(&m, &ct.d);
    var ss: [32]u8 = undefined;
    hashK(&m, ct, &ss);
    return .{ .ct = ct, .ss = ss };
}

pub fn decaps(sk: *const SecretKey, pk: *const PublicKey, ct: *const Ciphertext) struct { ok: bool, ss: [32]u8 } {
    var uy: ring.Poly = undefined;
    ring.mulSparseDense(&uy, &sk.y_idx, &ct.u);

    var uy_bytes: [ring.VEC_BYTES]u8 = undefined;
    uy.toBytes(&uy_bytes);

    var v_prime: [ring.N1N2_BYTES]u8 = undefined;
    for (0..ring.N1N2_BYTES) |i| {
        v_prime[i] = ct.v[i] ^ uy_bytes[i];
    }

    var m_rec: [16]u8 = undefined;
    var decode_ok = true;
    rm.rmRsDecode(&v_prime, &m_rec) catch {
        decode_ok = false;
    };

    var valid = false;
    if (decode_ok) {
        var theta_rec: [64]u8 = undefined;
        hashG(&m_rec, pk, &theta_rec);
        var u_chk: ring.Poly = undefined;
        var v_chk: [ring.N1N2_BYTES]u8 = undefined;
        pkeEncrypt(pk, &m_rec, &theta_rec, &u_chk, &v_chk);

        var d_chk: [64]u8 = undefined;
        hashH(&m_rec, &d_chk);

        valid = ct.u.eql(&u_chk) and
            std.mem.eql(u8, &ct.v, &v_chk) and
            std.mem.eql(u8, &ct.d, &d_chk);
    }

    var ss: [32]u8 = undefined;
    if (valid) {
        hashK(&m_rec, ct, &ss);
    } else {
        hashK(&sk.sigma, ct, &ss);
    }
    return .{ .ok = valid, .ss = ss };
}
