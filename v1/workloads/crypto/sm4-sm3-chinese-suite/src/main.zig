const std = @import("std");
const sm4 = @import("sm4.zig");
const sm3 = @import("sm3.zig");
const vectors = @import("vectors.zig");

fn fnv1a64(h_in: u64, data: []const u8) u64 {
    var h = h_in;
    for (data) |b| {
        h ^= @as(u64, b);
        h *%= 0x100000001b3;
    }
    return h;
}

export fn benchmark() u64 {
    if (!vectors.verifyStandardVectors()) {
        return 0xDEAD_0001_0000_0001;
    }

    var checksum: u64 = 0xcbf29ce484222325;
    var enc_key: [16]u8 = undefined;
    var mac_key: [32]u8 = undefined;
    var iv: [16]u8 = undefined;

    var pt: [1024]u8 = undefined;
    var ct_cbc: [1024]u8 = undefined;
    var ct_ctr: [1024]u8 = undefined;
    var dec: [1024]u8 = undefined;
    var tag: [32]u8 = undefined;
    var leaf_hash: [32]u8 = undefined;

    for (0..48) |round| {
        for (0..16) |i| {
            enc_key[i] = @truncate(round * 43 + i * 19 + 7);
            iv[i] = @truncate(round * 29 + i * 13 + 3);
        }
        for (0..32) |i| {
            mac_key[i] = @truncate(round * 59 + i * 23 + 11);
        }

        const msg_blocks = 4 + (round % 60); // 64 .. 1008 bytes (multiple of 16)
        const msg_len = msg_blocks * 16;
        for (0..msg_len) |i| {
            pt[i] = @truncate((i * 71 + round * 37 + 5) ^ (i >> 3));
        }

        const cipher = sm4.Sm4.init(&enc_key);

        // 1. SM4-CBC Encrypt + HMAC-SM3 (Encrypt-then-MAC) + Decrypt verify
        cipher.cbcEncrypt(&iv, pt[0..msg_len], ct_cbc[0..msg_len]);
        sm3.hmac(&mac_key, ct_cbc[0..msg_len], &tag);
        cipher.cbcDecrypt(&iv, ct_cbc[0..msg_len], dec[0..msg_len]);
        if (!std.mem.eql(u8, dec[0..msg_len], pt[0..msg_len])) {
            return 0xDEAD_0001_0000_0002;
        }

        // 2. SM4-CTR Encrypt/Decrypt on unaligned odd-slice
        const ctr_len = msg_len - 5;
        cipher.ctrXor(&iv, pt[0..ctr_len], ct_ctr[0..ctr_len]);
        cipher.ctrXor(&iv, ct_ctr[0..ctr_len], dec[0..ctr_len]);
        if (!std.mem.eql(u8, dec[0..ctr_len], pt[0..ctr_len])) {
            return 0xDEAD_0001_0000_0003;
        }

        // 3. SM3 digest over ciphertext + tag
        var sm3_ctx = sm3.Sm3.init();
        sm3_ctx.update(ct_cbc[0..msg_len]);
        sm3_ctx.update(ct_ctr[0..ctr_len]);
        sm3_ctx.update(&tag);
        sm3_ctx.final(&leaf_hash);

        checksum = fnv1a64(checksum, &tag);
        checksum = fnv1a64(checksum, &leaf_hash);
    }

    return checksum;
}
