const std = @import("std");

const IV_INIT = [8]u32{
    0x7380166f, 0x4914b2b9, 0x172442d7, 0xda8a0600,
    0xa96f30bc, 0x163138aa, 0xe38dee4d, 0xb0fb0e4e,
};

inline fn p0(x: u32) u32 {
    return x ^ std.math.rotl(u32, x, 9) ^ std.math.rotl(u32, x, 17);
}

inline fn p1(x: u32) u32 {
    return x ^ std.math.rotl(u32, x, 15) ^ std.math.rotl(u32, x, 23);
}

inline fn ff(j: usize, x: u32, y: u32, z: u32) u32 {
    if (j < 16) return x ^ y ^ z;
    return (x & y) | (x & z) | (y & z);
}

inline fn gg(j: usize, x: u32, y: u32, z: u32) u32 {
    if (j < 16) return x ^ y ^ z;
    return (x & y) | ((~x) & z);
}

pub const Sm3 = struct {
    state: [8]u32,
    buf: [64]u8,
    buf_len: usize,
    total_len: u64,

    pub fn init() Sm3 {
        return .{
            .state = IV_INIT,
            .buf = undefined,
            .buf_len = 0,
            .total_len = 0,
        };
    }

    fn compress(state: *[8]u32, block: *const [64]u8) void {
        var w: [68]u32 = undefined;
        var w1: [64]u32 = undefined;

        for (0..16) |i| {
            w[i] = (@as(u32, block[4 * i]) << 24) |
                (@as(u32, block[4 * i + 1]) << 16) |
                (@as(u32, block[4 * i + 2]) << 8) |
                @as(u32, block[4 * i + 3]);
        }
        for (16..68) |j| {
            const x = w[j - 16] ^ w[j - 9] ^ std.math.rotl(u32, w[j - 3], 15);
            w[j] = p1(x) ^ std.math.rotl(u32, w[j - 13], 7) ^ w[j - 6];
        }
        for (0..64) |j| {
            w1[j] = w[j] ^ w[j + 4];
        }

        var a = state[0];
        var b = state[1];
        var c = state[2];
        var d = state[3];
        var e = state[4];
        var f = state[5];
        var g = state[6];
        var h = state[7];

        for (0..64) |j| {
            const t_base: u32 = if (j < 16) 0x79cc4519 else 0x7a879d8a;
            const tj = std.math.rotl(u32, t_base, @as(u5, @intCast(j & 31)));
            const ss1 = std.math.rotl(u32, std.math.rotl(u32, a, 12) +% e +% tj, 7);
            const ss2 = ss1 ^ std.math.rotl(u32, a, 12);
            const tt1 = ff(j, a, b, c) +% d +% ss2 +% w1[j];
            const tt2 = gg(j, e, f, g) +% h +% ss1 +% w[j];
            d = c;
            c = std.math.rotl(u32, b, 9);
            b = a;
            a = tt1;
            h = g;
            g = std.math.rotl(u32, f, 19);
            f = e;
            e = p0(tt2);
        }

        state[0] ^= a;
        state[1] ^= b;
        state[2] ^= c;
        state[3] ^= d;
        state[4] ^= e;
        state[5] ^= f;
        state[6] ^= g;
        state[7] ^= h;
    }

    pub fn update(self: *Sm3, data: []const u8) void {
        self.total_len += data.len;
        var pos: usize = 0;

        if (self.buf_len > 0) {
            const need = 64 - self.buf_len;
            if (data.len < need) {
                @memcpy(self.buf[self.buf_len .. self.buf_len + data.len], data);
                self.buf_len += data.len;
                return;
            }
            @memcpy(self.buf[self.buf_len..64], data[0..need]);
            compress(&self.state, &self.buf);
            self.buf_len = 0;
            pos = need;
        }

        while (pos + 64 <= data.len) {
            compress(&self.state, data[pos..][0..64]);
            pos += 64;
        }

        const rem = data.len - pos;
        if (rem > 0) {
            @memcpy(self.buf[0..rem], data[pos..]);
            self.buf_len = rem;
        }
    }

    pub fn final(self: *Sm3, out: *[32]u8) void {
        const bit_len: u64 = self.total_len * 8;
        self.buf[self.buf_len] = 0x80;
        self.buf_len += 1;

        if (self.buf_len > 56) {
            @memset(self.buf[self.buf_len..64], 0);
            compress(&self.state, &self.buf);
            self.buf_len = 0;
        }
        @memset(self.buf[self.buf_len..56], 0);
        for (0..8) |i| {
            const shift: u6 = @intCast(56 - i * 8);
            self.buf[56 + i] = @truncate(bit_len >> shift);
        }
        compress(&self.state, &self.buf);

        for (0..8) |i| {
            const v = self.state[i];
            out[4 * i] = @truncate(v >> 24);
            out[4 * i + 1] = @truncate(v >> 16);
            out[4 * i + 2] = @truncate(v >> 8);
            out[4 * i + 3] = @truncate(v);
        }
    }
};

pub fn hash(data: []const u8, out: *[32]u8) void {
    var ctx = Sm3.init();
    ctx.update(data);
    ctx.final(out);
}

pub fn hmac(key: []const u8, data: []const u8, out: *[32]u8) void {
    var k_block: [64]u8 = @splat(0);
    if (key.len > 64) {
        var kh: [32]u8 = undefined;
        hash(key, &kh);
        @memcpy(k_block[0..32], &kh);
    } else {
        @memcpy(k_block[0..key.len], key);
    }

    var ipad: [64]u8 = undefined;
    var opad: [64]u8 = undefined;
    for (0..64) |i| {
        ipad[i] = k_block[i] ^ 0x36;
        opad[i] = k_block[i] ^ 0x5c;
    }

    var inner: [32]u8 = undefined;
    var ctx = Sm3.init();
    ctx.update(&ipad);
    ctx.update(data);
    ctx.final(&inner);

    ctx = Sm3.init();
    ctx.update(&opad);
    ctx.update(&inner);
    ctx.final(out);
}
