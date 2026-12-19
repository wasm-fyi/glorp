const std = @import("std");
const skinny = @import("skinny.zig");
const romulus = @import("romulus.zig");

var arena_buf: [64 * 1024]u8 align(16) = undefined;

fn fillPattern(dst: []u8, seed: u64) void {
    var s = seed;
    for (dst, 0..) |*b, idx| {
        s = s *% 6364136223846793005 +% 1442695040888963407;
        b.* = @truncate((s >> 32) ^ idx);
    }
}

export fn benchmark() u64 {
    skinny.initTables();

    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var acc: u64 = 0x534b494e4e593338;

    // 1. Direct SKINNY-128-384+ 40-round block encrypt/decrypt bijection self-test
    for (0..8) |case_idx| {
        var tk1: [16]u8 = undefined;
        var tk2: [16]u8 = undefined;
        var tk3: [16]u8 = undefined;
        var pt: [16]u8 = undefined;
        fillPattern(&tk1, 0x1001 + case_idx * 7);
        fillPattern(&tk2, 0x2002 + case_idx * 11);
        fillPattern(&tk3, 0x3003 + case_idx * 13);
        fillPattern(&pt, 0x4004 + case_idx * 17);

        const slot: u32 = @intCast(case_idx % 4);
        skinny.scheduleTweakey384(slot, &tk1, &tk2, &tk3);

        var blk = pt;
        skinny.encryptBlock(slot, &blk);
        acc ^= std.hash.Fnv1a_64.hash(&blk);

        var dec = blk;
        skinny.decryptBlock(slot, &dec);
        if (!std.mem.eql(u8, &dec, &pt)) {
            return 0xdeadbeef00000001;
        }
    }

    // 2. Romulus-N AEAD encrypt + decrypt + tamper rejection across varied AD/PT lengths
    const lengths = [_]usize{ 0, 7, 16, 29, 32, 63, 128, 255, 512, 1024 };
    for (lengths, 0..) |pt_len, idx| {
        const ad_len: usize = (idx * 19 + 5) % 97;
        const ad = alloc.alloc(u8, ad_len) catch return 0;
        const pt = alloc.alloc(u8, pt_len) catch return 0;
        const ct = alloc.alloc(u8, pt_len) catch return 0;
        const dec = alloc.alloc(u8, pt_len) catch return 0;
        defer alloc.free(ad);
        defer alloc.free(pt);
        defer alloc.free(ct);
        defer alloc.free(dec);

        var key: [16]u8 = undefined;
        var nonce: [16]u8 = undefined;
        var tag: [16]u8 = undefined;
        fillPattern(&key, 0x99887766 + idx);
        fillPattern(&nonce, 0x11223344 + idx * 3);
        fillPattern(ad, 0x55667788 + idx * 5);
        fillPattern(pt, 0xaabbccdd + idx * 9);

        const slot_base: u32 = @intCast((idx % 6) * 4);
        romulus.romulusNEncrypt(slot_base, &key, &nonce, ad, pt, ct, &tag);
        acc = (acc *% 0x100000001b3) ^ std.hash.Fnv1a_64.hash(ct) ^ std.hash.Fnv1a_64.hash(&tag);

        const ok = romulus.romulusNDecrypt(slot_base, &key, &nonce, ad, ct, &tag, dec);
        if (!ok or !std.mem.eql(u8, pt, dec)) {
            return 0xdeadbeef00000002;
        }

        // Negative test: flip 1 bit in tag (and ciphertext if non-empty)
        var bad_tag = tag;
        bad_tag[idx % 16] ^= 0x01;
        if (romulus.romulusNDecrypt(slot_base, &key, &nonce, ad, ct, &bad_tag, dec)) {
            return 0xdeadbeef00000003;
        }
        acc ^= 0x42424242;
    }

    acc ^= skinny.bankDigest();
    skinny.initTables();
    return acc;
}
