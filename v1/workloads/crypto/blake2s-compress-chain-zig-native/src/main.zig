// Blake2s G-function mixing rounds over chained message blocks.

inline fn rotr32(x: u32, r: u5) u32 {
    return (x >> r) | (x << @as(u5, @intCast(32 - @as(u6, r))));
}

inline fn mixG(v: *[16]u32, a: usize, b: usize, c: usize, d: usize, x: u32, y: u32) void {
    v[a] = v[a] +% v[b] +% x;
    v[d] = rotr32(v[d] ^ v[a], 16);
    v[c] = v[c] +% v[d];
    v[b] = rotr32(v[b] ^ v[c], 12);
    v[a] = v[a] +% v[b] +% y;
    v[d] = rotr32(v[d] ^ v[a], 8);
    v[c] = v[c] +% v[d];
    v[b] = rotr32(v[b] ^ v[c], 7);
}

const iv = [8]u32{
    0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
    0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
};

const sigma = [10][16]u8{
    .{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 },
    .{ 14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3 },
    .{ 11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4 },
    .{ 7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8 },
    .{ 9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13 },
    .{ 2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9 },
    .{ 12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11 },
    .{ 13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10 },
    .{ 6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5 },
    .{ 10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0 },
};

fn blake2sCompress(h: *[8]u32, m: *const [16]u32, t: u32, last: bool) void {
    var v: [16]u32 = undefined;
    @memcpy(v[0..8], h[0..8]);
    @memcpy(v[8..16], iv[0..8]);
    v[12] ^= t;
    if (last) v[14] = ~v[14];

    for (0..10) |r| {
        const s = sigma[r];
        mixG(&v, 0, 4, 8, 12, m[s[0]], m[s[1]]);
        mixG(&v, 1, 5, 9, 13, m[s[2]], m[s[3]]);
        mixG(&v, 2, 6, 10, 14, m[s[4]], m[s[5]]);
        mixG(&v, 3, 7, 11, 15, m[s[6]], m[s[7]]);
        mixG(&v, 0, 5, 10, 15, m[s[8]], m[s[9]]);
        mixG(&v, 1, 6, 11, 12, m[s[10]], m[s[11]]);
        mixG(&v, 2, 7, 8, 13, m[s[12]], m[s[13]]);
        mixG(&v, 3, 4, 9, 14, m[s[14]], m[s[15]]);
    }

    for (0..8) |i| {
        h[i] ^= v[i] ^ v[i + 8];
    }
}

export fn benchmark() u32 {
    var h = iv;
    h[0] ^= 0x01010020;

    var msg: [16]u32 = undefined;
    var rng: u32 = 0x1F2E_3D4C;
    for (0..24) |blk| {
        for (0..16) |w| {
            rng = rng *% 1664525 +% 1013904223;
            msg[w] = rng ^ h[w & 7];
        }
        blake2sCompress(&h, &msg, @as(u32, @intCast((blk + 1) * 64)), blk == 23);
    }

    var out: u32 = 0;
    for (0..8) |i| {
        out ^= rotr32(h[i], @as(u5, @intCast(i * 3 + 1)));
    }
    return out;
}
