// Speck-64/128 ARX cipher keystream generation in counter (CTR) mode over a synthetic payload.

inline fn rotr32(x: u32, r: u5) u32 {
    return (x >> r) | (x << @as(u5, @intCast(32 - @as(u6, r))));
}

inline fn rotl32(x: u32, r: u5) u32 {
    return (x << r) | (x >> @as(u5, @intCast(32 - @as(u6, r))));
}

fn speck64Expand(key: [4]u32, rk: *[27]u32) void {
    var b = key[0];
    var a = [3]u32{ key[1], key[2], key[3] };
    rk[0] = b;
    for (0..26) |i| {
        const idx = i % 3;
        a[idx] = (rotr32(a[idx], 8) +% b) ^ @as(u32, @intCast(i));
        b = rotl32(b, 3) ^ a[idx];
        rk[i + 1] = b;
    }
}

fn speck64Encrypt(pt0: u32, pt1: u32, rk: *const [27]u32) [2]u32 {
    var x = pt1;
    var y = pt0;
    for (0..27) |i| {
        x = (rotr32(x, 8) +% y) ^ rk[i];
        y = rotl32(y, 3) ^ x;
    }
    return .{ y, x };
}

export fn benchmark() u32 {
    const n_blocks: usize = 160;
    var payload: [n_blocks * 2]u32 = undefined;
    var cipher: [n_blocks * 2]u32 = undefined;

    var rng: u32 = 0x9988_7766;
    for (0..n_blocks * 2) |i| {
        rng = rng *% 1664525 +% 1013904223;
        payload[i] = rng;
    }

    var rk: [27]u32 = undefined;
    speck64Expand(.{ 0x03020100, 0x0B0A0908, 0x13121110, 0x1B1A1918 }, &rk);

    @memcpy(&cipher, &payload);

    const nonce: u32 = 0xCAFE_F00D;
    for (0..n_blocks) |ctr| {
        const ks = speck64Encrypt(@as(u32, @intCast(ctr)), nonce, &rk);
        cipher[ctr * 2] ^= ks[0];
        cipher[ctr * 2 + 1] ^= ks[1];
    }

    var digest: u32 = 0x811C_9DC5;
    for (0..n_blocks * 2) |i| {
        digest ^= cipher[i];
        digest *%= 0x0100_0193;
    }
    return digest;
}
