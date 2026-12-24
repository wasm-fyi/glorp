// Keyed SipHash-2-4 64-bit pseudorandom function digests over synthetic message blocks.

inline fn rotl64(x: u64, b: u6) u64 {
    return (x << b) | (x >> @as(u6, @intCast(64 - @as(u7, b))));
}

inline fn sipRound(v0: *u64, v1: *u64, v2: *u64, v3: *u64) void {
    v0.* +%= v1.*;
    v1.* = rotl64(v1.*, 13);
    v1.* ^= v0.*;
    v0.* = rotl64(v0.*, 32);
    v2.* +%= v3.*;
    v3.* = rotl64(v3.*, 16);
    v3.* ^= v2.*;
    v0.* +%= v3.*;
    v3.* = rotl64(v3.*, 21);
    v3.* ^= v0.*;
    v2.* +%= v1.*;
    v1.* = rotl64(v1.*, 17);
    v1.* ^= v2.*;
    v2.* = rotl64(v2.*, 32);
}

fn sipHash24(k0: u64, k1: u64, msg: []const u64) u64 {
    var v0: u64 = 0x736f6d6570736575 ^ k0;
    var v1: u64 = 0x646f72616e646f6d ^ k1;
    var v2: u64 = 0x6c7967656e657261 ^ k0;
    var v3: u64 = 0x7465646279746573 ^ k1;

    for (msg) |m| {
        v3 ^= m;
        sipRound(&v0, &v1, &v2, &v3);
        sipRound(&v0, &v1, &v2, &v3);
        v0 ^= m;
    }

    const b: u64 = @as(u64, msg.len * 8) << 56;
    v3 ^= b;
    sipRound(&v0, &v1, &v2, &v3);
    sipRound(&v0, &v1, &v2, &v3);
    v0 ^= b;

    v2 ^= 0xff;
    sipRound(&v0, &v1, &v2, &v3);
    sipRound(&v0, &v1, &v2, &v3);
    sipRound(&v0, &v1, &v2, &v3);
    sipRound(&v0, &v1, &v2, &v3);

    return v0 ^ v1 ^ v2 ^ v3;
}

export fn benchmark() u32 {
    const words: usize = 32;
    var block_a: [words]u64 = undefined;
    var block_b: [words]u64 = undefined;

    var seed: u64 = 0x0123_4567_89AB_CDEF;
    for (0..words) |i| {
        seed = seed *% 6364136223846793005 +% 1442695040888963407;
        block_a[i] = seed;
    }

    var k0: u64 = 0x0706050403020100;
    var k1: u64 = 0x0f0e0d0c0b0a0908;
    var acc: u64 = 0;

    for (0..16) |round| {
        @memcpy(&block_b, &block_a);
        block_b[round & 31] ^= acc;
        const h = sipHash24(k0, k1, &block_b);
        acc ^= h;
        k0 +%= h;
        k1 ^= rotl64(h, 19);
        block_a[(round * 3) & 31] = h;
    }

    return @truncate(acc ^ (acc >> 32));
}
