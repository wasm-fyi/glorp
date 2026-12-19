//! glorp v3 workload: HQC-128 quasi-cyclic code-based post-quantum KEM over memory64.

const std = @import("std");
const ring = @import("gf2_ring.zig");
const rs = @import("gf8_rs.zig");
const rm = @import("rm_code.zig");
const hqc = @import("hqc.zig");

var g_arena: [256 * 1024]u8 align(16) = undefined;

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

fn foldBytes(h_in: u64, data: []const u8) u64 {
    var h = h_in;
    for (data) |b| h = fnvMix(h, b);
    return h;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena);
    const alloc = fba.allocator();

    // 1. Self-check concatenated RM(1,7)x3 + RS[46,16,31] decoder under heavy channel noise
    var msg_test: [16]u8 = undefined;
    for (0..16) |i| msg_test[i] = @truncate((i * 29 + 7) & 0xFF);
    var encoded: [ring.N1N2_BYTES]u8 = undefined;
    rm.rmRsEncode(&msg_test, &encoded);
    // Flip 85 bits in the first 3 RM blocks + corrupt 8 full bytes (within 15-byte RS budget)
    for (0..8) |b| {
        encoded[b * 48] ^= 0xFF;
        encoded[b * 48 + 16] ^= 0xFF;
        encoded[b * 48 + 32] ^= 0xFF;
    }
    var msg_out: [16]u8 = undefined;
    rm.rmRsDecode(&encoded, &msg_out) catch return 0xBAD0_0001;
    if (!std.mem.eql(u8, &msg_test, &msg_out)) return 0xBAD0_0002;

    // 2. Run HQC-128 KeyGen, Encaps, Decaps, and tampered-ciphertext rejection across 3 keypairs
    var acc: u64 = 0xcbf29ce484222325;
    for (0..3) |kp_idx| {
        fba.reset();
        var seed: [32]u8 = undefined;
        for (0..32) |i| seed[i] = @truncate((kp_idx * 71 + i * 19 + 0x3A) & 0xFF);

        const kp = hqc.keygen(seed, alloc) catch return 0xBAD1_0000 | @as(u64, kp_idx);

        for (0..4) |m_idx| {
            var m: [16]u8 = undefined;
            for (0..16) |i| m[i] = @truncate((kp_idx * 109 + m_idx * 43 + i * 13 + 0x91) & 0xFF);

            const enc = hqc.encaps(kp.pk, m, alloc) catch return 0xBAD2_0000;
            const dec = hqc.decaps(kp.sk, kp.pk, enc.ct);
            if (!dec.ok or !std.mem.eql(u8, &enc.ss, &dec.ss)) {
                return 0xBAD3_0000 | (@as(u64, kp_idx) << 8) | @as(u64, m_idx);
            }

            acc = foldBytes(acc, &enc.ct.v);
            acc = foldBytes(acc, &dec.ss);
        }

        // Negative check: massive noise corruption exceeds error-correction budget -> implicit rejection
        const bad_m: [16]u8 = @splat(0x5A);
        const bad_enc = hqc.encaps(kp.pk, bad_m, alloc) catch return 0xBAD4_0000;
        for (0..25) |b| {
            bad_enc.ct.v[b * 48] ^= 0xFF;
            bad_enc.ct.v[b * 48 + 16] ^= 0xFF;
            bad_enc.ct.v[b * 48 + 32] ^= 0xFF;
        }
        const bad_dec = hqc.decaps(kp.sk, kp.pk, bad_enc.ct);
        if (bad_dec.ok) return 0xBAD5_0000 | @as(u64, kp_idx);
        acc = foldBytes(acc, &bad_dec.ss);
    }

    // 3. Explicit RS decoder error-path check (RS exception on > 15 corrupted bytes)
    var bad_rs: [rs.RS_N]u8 = @splat(0);
    for (0..20) |i| bad_rs[i] = @intCast(i * 11 + 3);
    var dummy_msg: [16]u8 = undefined;
    var saw_rs_err = false;
    rs.rsDecode(&bad_rs, &dummy_msg) catch {
        saw_rs_err = true;
    };
    if (!saw_rs_err) return 0xBAD6_0001;
    acc = fnvMix(acc, 0xE770_0001);

    return acc;
}
