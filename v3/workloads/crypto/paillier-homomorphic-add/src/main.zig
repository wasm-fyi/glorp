const std = @import("std");
const paillier = @import("paillier.zig");

var heap_buf: [256 * 1024]u8 = undefined;

fn deriveBlinding(seed: u64, idx: u32, out: *[128]u8) void {
    var in_buf: [12]u8 = undefined;
    std.mem.writeInt(u64, in_buf[0..8], seed, .little);
    std.mem.writeInt(u32, in_buf[8..12], idx, .little);
    var hasher = std.crypto.hash.Blake3.init(.{});
    hasher.update(&in_buf);
    var h0: [64]u8 = undefined;
    var h1: [64]u8 = undefined;
    hasher.final(&h0);
    var hasher2 = std.crypto.hash.Blake3.init(.{});
    hasher2.update(&h0);
    hasher2.final(&h1);
    @memcpy(out[0..64], &h0);
    @memcpy(out[64..128], &h1);
    // Clear top 2 bits so r < n reliably
    out[0] &= 0x3f;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    const key = paillier.generateKey(alloc) catch return 0;

    // 4 candidates across 12 encrypted ballots with deterministic weights
    const num_cands = 4;
    const num_ballots = 12;
    var tallies: [num_cands]paillier.ModN2.Fe = undefined;
    var expected: [num_cands]u64 = @splat(0);

    var r_zero: [128]u8 = undefined;
    for (0..num_cands) |c| {
        deriveBlinding(0x5061696c6c696572, @intCast(1000 + c), &r_zero);
        tallies[c] = paillier.encryptU64(&key, 0, &r_zero) catch return 0;
    }

    var rng = std.Random.SplitMix64.init(0x20261218feedbeef);
    var r_buf: [128]u8 = undefined;

    for (0..num_ballots) |b| {
        const weight: u64 = (rng.next() % 7) + 1;
        for (0..num_cands) |c| {
            const vote: u64 = (rng.next() % 5) + 1;
            deriveBlinding(0x9e3779b97f4a7c15, @intCast(b * num_cands + c), &r_buf);
            const enc_vote = paillier.encryptU64(&key, vote, &r_buf) catch return 0;
            const weighted = paillier.scaleCiphertext(&key, enc_vote, weight) catch return 0;
            tallies[c] = paillier.addCiphertexts(&key, tallies[c], weighted);
            expected[c] += vote * weight;
        }
    }

    // Re-randomize aggregate ciphertexts with fresh E(0) and decrypt
    var hasher = std.crypto.hash.Blake3.init(.{});
    for (0..num_cands) |c| {
        deriveBlinding(0xdeadc0deface1234, @intCast(c), &r_buf);
        const enc_zero = paillier.encryptU64(&key, 0, &r_buf) catch return 0;
        const rerand = paillier.addCiphertexts(&key, tallies[c], enc_zero);

        var ct_bytes: [256]u8 = undefined;
        var rerand_plain = rerand;
        key.mod_n2.fromMontgomery(&rerand_plain) catch return 0;
        rerand_plain.toBytes(&ct_bytes, .big) catch return 0;
        hasher.update(&ct_bytes);

        const dec = paillier.decryptU64(alloc, &key, rerand) catch return 0;
        if (dec != expected[c]) return 0;

        var dec_bytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &dec_bytes, dec, .little);
        hasher.update(&dec_bytes);
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
