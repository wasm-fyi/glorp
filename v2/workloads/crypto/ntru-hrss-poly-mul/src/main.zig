const std = @import("std");
const p = @import("params.zig");
const pm = @import("poly_mul.zig");
const kem = @import("kem.zig");

fn mix64(x_in: u64) u64 {
    var x = x_in +% 0x9e3779b97f4a7c15;
    x = (x ^ (x >> 30)) *% 0xbf58476d1ce4e5b9;
    x = (x ^ (x >> 27)) *% 0x94d049bb133111eb;
    return x ^ (x >> 31);
}

fn foldPoly(acc_in: u64, poly: *const p.Poly) u64 {
    var acc = acc_in;
    for (poly.coeffs, 0..) |c, i| {
        acc = mix64(acc ^ ((@as(u64, c) << 16) | @as(u64, @truncate(i))));
    }
    return acc;
}

export fn benchmark() u64 {
    var checksum: u64 = 0x4e545255_48525353;

    // 1. Differential verification of Toom-Cook 4-way + Karatsuba against schoolbook over R_q.
    var a: p.Poly = undefined;
    var b: p.Poly = undefined;
    var tc4_out: p.Poly = undefined;
    var sb_out: p.Poly = undefined;

    var rng: u64 = 0x243f6a8885a308d3;
    for (0..6) |trial| {
        for (0..p.N) |i| {
            rng = mix64(rng +% i +% trial);
            a.coeffs[i] = @intCast(rng & p.Q_MASK);
            rng = mix64(rng ^ 0xa5a55a5a);
            b.coeffs[i] = @intCast(rng & p.Q_MASK);
        }
        pm.polyMulRq(&a, &b, &tc4_out);
        pm.polyMulSchoolbookRq(&a, &b, &sb_out);
        if (!std.mem.eql(u16, &tc4_out.coeffs, &sb_out.coeffs)) {
            return 0xdead0001 +% @as(u64, trial);
        }
        checksum = foldPoly(checksum, &tc4_out);
    }

    // 2. Full NTRU-HRSS701 KeyGen -> Encaps -> Decaps (valid & FO-rejected) across 4 seeds.
    var kp: kem.KeyPair = undefined;
    for (0..4) |k_idx| {
        var kg_seed: [32]u8 = undefined;
        var enc_seed: [32]u8 = undefined;
        for (0..32) |i| {
            rng = mix64(rng +% i +% k_idx);
            kg_seed[i] = @truncate(rng);
            enc_seed[i] = @truncate(rng >> 16);
        }

        if (!kem.keygen(&kg_seed, &kp)) {
            return 0xdead0010 +% @as(u64, k_idx);
        }
        checksum = foldPoly(checksum, &kp.h);

        var ct: p.Poly = undefined;
        var ss_enc: [32]u8 = undefined;
        var ss_dec: [32]u8 = undefined;
        kem.encaps(&kp.h, &enc_seed, &ct, &ss_enc);

        const ok_valid = kem.decaps(&kp, &ct, &ss_dec);
        if (!ok_valid or !std.mem.eql(u8, &ss_enc, &ss_dec)) {
            return 0xdead0020 +% @as(u64, k_idx);
        }
        checksum = foldPoly(checksum, &ct);
        for (ss_dec) |byte| checksum = mix64(checksum ^ byte);

        // Tamper ciphertext to trigger Fujisaki-Okamoto implicit rejection.
        ct.coeffs[17] = (ct.coeffs[17] +% 13) & p.Q_MASK;
        var ss_rej: [32]u8 = undefined;
        const ok_tampered = kem.decaps(&kp, &ct, &ss_rej);
        if (ok_tampered or std.mem.eql(u8, &ss_enc, &ss_rej)) {
            return 0xdead0030 +% @as(u64, k_idx);
        }
        for (ss_rej) |byte| checksum = mix64(checksum ^ byte);
    }

    return checksum;
}
