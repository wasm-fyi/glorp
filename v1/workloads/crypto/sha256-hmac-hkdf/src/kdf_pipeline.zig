const std = @import("std");
const crypto = std.crypto;

const Sha256 = crypto.hash.sha2.Sha256;
const HmacSha256 = crypto.auth.hmac.sha2.HmacSha256;
const HkdfSha256 = crypto.kdf.hkdf.HkdfSha256;

fn mix64(h_in: u64, x: u64) u64 {
    var h = h_in ^ x;
    h *%= 0x100000001b3;
    h ^= h >> 33;
    h *%= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    return h;
}

pub fn foldBytes(h_in: u64, bytes: []const u8) u64 {
    var h = h_in;
    var i: usize = 0;
    while (i + 8 <= bytes.len) : (i += 8) {
        const w = std.mem.readInt(u64, bytes[i..][0..8], .little);
        h = mix64(h, w);
    }
    while (i < bytes.len) : (i += 1) {
        h = mix64(h, bytes[i]);
    }
    return h;
}

fn fillPattern(dst: []u8, seed: u64) void {
    var s = seed;
    for (dst) |*b| {
        s +%= 0x9e3779b97f4a7c15;
        var z = s;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        z ^= z >> 31;
        b.* = @truncate(z >> 24);
    }
}

pub fn runPipeline(alloc: std.mem.Allocator) !u64 {
    var digest: u64 = 0xcbf29ce484222325;

    // Phase 1: Chunked SHA-256 streaming over varying payload sizes (up to 16 KiB)
    const buf = try alloc.alloc(u8, 16384);
    const lengths = [_]usize{ 55, 64, 255, 1029, 4096, 16384 };
    const chunk_sizes = [_]usize{ 7, 19, 64, 131, 512, 1024 };

    for (lengths, 0..) |len, idx| {
        const payload = buf[0..len];
        fillPattern(payload, 0x243f6a8885a308d3 ^ (@as(u64, idx) *% 0x9e3779b97f4a7c15));

        var one_shot: [32]u8 = undefined;
        Sha256.hash(payload, &one_shot, .{});

        var stream = Sha256.init(.{});
        const step = chunk_sizes[idx];
        var pos: usize = 0;
        while (pos < payload.len) {
            const end = @min(pos + step, payload.len);
            stream.update(payload[pos..end]);
            pos = end;
        }
        var streamed: [32]u8 = undefined;
        stream.final(&streamed);

        if (!std.mem.eql(u8, &one_shot, &streamed)) return error.DigestMismatch;
        digest = foldBytes(digest, &streamed);
    }

    // Phase 2: HMAC-SHA256 authentication & HKDF-SHA256 multi-session key hierarchy
    var ikm: [48]u8 = undefined;
    var salt: [32]u8 = undefined;
    var info: [40]u8 = undefined;
    var okm: [96]u8 = undefined;
    var tag: [32]u8 = undefined;
    var tag_stream: [32]u8 = undefined;

    for (0..32) |sess| {
        fillPattern(&ikm, 0x13198a2e03707344 ^ (@as(u64, sess) *% 0xbf58476d1ce4e5b9));
        fillPattern(&salt, 0xa4093822299f31d0 ^ (@as(u64, sess) *% 0x94d049bb133111eb));
        fillPattern(&info, 0x082efa98ec4e6c89 + @as(u64, sess));

        const prk = HkdfSha256.extract(&salt, &ikm);
        HkdfSha256.expand(&okm, &info, prk);

        // Split OKM into 32B enc_key, 32B mac_key, 32B exporter_secret
        const mac_key = okm[32..64];
        const msg_len = 64 + (sess * 37);
        const msg = buf[0..msg_len];
        fillPattern(msg, 0x452821e638d01377 ^ @as(u64, sess));

        HmacSha256.create(&tag, msg, mac_key);

        var hmac_st = HmacSha256.init(mac_key);
        hmac_st.update(msg[0..31]);
        hmac_st.update(msg[31..]);
        hmac_st.final(&tag_stream);

        if (!crypto.timing_safe.eql([32]u8, tag, tag_stream)) {
            return error.HmacMismatch;
        }

        // Verify tamper detection
        var tampered = tag;
        tampered[sess & 31] ^= 0x01;
        if (crypto.timing_safe.eql([32]u8, tag, tampered)) {
            return error.TamperNotDetected;
        }

        digest = foldBytes(digest, &okm);
        digest = foldBytes(digest, &tag);
    }

    return digest;
}
