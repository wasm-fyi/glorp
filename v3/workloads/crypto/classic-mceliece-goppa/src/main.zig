//! glorp v3 workload: Classic McEliece-348864 Goppa-code decoder and Benes network.

const std = @import("std");
const gf12 = @import("gf12.zig");
const mceliece = @import("mceliece.zig");

/// 2 MiB static arena in memory64 linear memory, reset every benchmark() call.
var g_arena: [2 * 1024 * 1024]u8 align(16) = undefined;

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

fn foldBytes(h_in: u64, data: []const u8) u64 {
    var h = h_in;
    for (data) |b| {
        h = fnvMix(h, b);
    }
    return h;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena);
    const alloc = fba.allocator();

    // Quick GF(2^12) algebraic sanity check
    const a: gf12.Gf = 0x5A3;
    const b: gf12.Gf = 0xC19;
    if (gf12.gfMul(a, gf12.gfInv(a)) != 1) return 0xBAD0_0001;
    if (gf12.gfMul(gf12.gfMul(a, b), gf12.gfInv(b)) != a) return 0xBAD0_0002;

    var acc: u64 = 0xcbf29ce484222325;

    for (0..2) |kp_idx| {
        fba.reset();
        var kg_seed: [32]u8 = undefined;
        for (0..32) |i| {
            kg_seed[i] = @truncate((kp_idx * 97 + i * 31 + 0x4D) & 0xFF);
        }

        const kp = mceliece.keygen(kg_seed, alloc) catch return 0xBAD1_0000 | @as(u64, kp_idx);

        for (0..3) |msg_idx| {
            var m_seed: [32]u8 = undefined;
            for (0..32) |i| {
                m_seed[i] = @truncate((kp_idx * 173 + msg_idx * 53 + i * 19 + 0xA1) & 0xFF);
            }

            const enc = mceliece.encaps(&kp.pk, m_seed);
            const dec = mceliece.decaps(&kp.sk, &kp.pk, &enc.ct);
            if (!dec.ok or dec.weight != gf12.T) {
                return 0xBAD2_0000 | (@as(u64, kp_idx) << 8) | @as(u64, msg_idx);
            }
            if (!std.mem.eql(u8, &enc.ss, &dec.ss)) {
                return 0xBAD3_0000 | (@as(u64, kp_idx) << 8) | @as(u64, msg_idx);
            }

            acc = foldBytes(acc, &enc.ct);
            acc = foldBytes(acc, &dec.ss);
        }

        // Negative test: corrupt ciphertext syndrome -> must trigger implicit rejection
        var bad_ct = mceliece.encaps(&kp.pk, kg_seed).ct;
        bad_ct[0] ^= 0xFF;
        bad_ct[15] ^= 0xA5;
        bad_ct[47] ^= 0x3C;
        const bad_dec = mceliece.decaps(&kp.sk, &kp.pk, &bad_ct);
        if (bad_dec.ok) {
            return 0xBAD4_0000 | @as(u64, kp_idx);
        }
        acc = foldBytes(acc, &bad_dec.ss);
    }

    return acc;
}
