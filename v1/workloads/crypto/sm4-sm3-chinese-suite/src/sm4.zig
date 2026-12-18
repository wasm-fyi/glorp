const std = @import("std");

fn gfMul(a_in: u8, b_in: u8) u8 {
    var a: u8 = a_in;
    var b: u8 = b_in;
    var r: u8 = 0;
    for (0..8) |_| {
        if ((b & 1) != 0) r ^= a;
        const hi = (a & 0x80) != 0;
        a <<= 1;
        if (hi) a ^= 0xF5; // x^8 + x^7 + x^6 + x^5 + x^4 + x^2 + 1
        b >>= 1;
    }
    return r;
}

fn gfInv(a: u8) u8 {
    var r: u8 = 1;
    var cur: u8 = a;
    for (0..7) |_| {
        cur = gfMul(cur, cur);
        r = gfMul(r, cur);
    }
    return r;
}

fn affine(x: u8) u8 {
    return x ^
        std.math.rotl(u8, x, 1) ^
        std.math.rotl(u8, x, 3) ^
        std.math.rotl(u8, x, 6) ^
        std.math.rotl(u8, x, 7) ^
        0xD3;
}

pub const SBOX: [256]u8 = blk: {
    @setEvalBranchQuota(50000);
    var table: [256]u8 = undefined;
    for (0..256) |i| {
        table[i] = affine(gfInv(affine(@intCast(i))));
    }
    break :blk table;
};

const FK = [4]u32{ 0xa3b1bac6, 0x56aa3350, 0x677d9197, 0xb27022dc };

const CK: [32]u32 = blk: {
    var ck: [32]u32 = undefined;
    for (0..32) |i| {
        var w: u32 = 0;
        for (0..4) |j| {
            const byte_val: u32 = @intCast(((4 * i + j) * 7) & 0xff);
            w = (w << 8) | byte_val;
        }
        ck[i] = w;
    }
    break :blk ck;
};

inline fn tau(a: u32) u32 {
    return (@as(u32, SBOX[(a >> 24) & 0xff]) << 24) |
        (@as(u32, SBOX[(a >> 16) & 0xff]) << 16) |
        (@as(u32, SBOX[(a >> 8) & 0xff]) << 8) |
        @as(u32, SBOX[a & 0xff]);
}

inline fn linearL(b: u32) u32 {
    return b ^
        std.math.rotl(u32, b, 2) ^
        std.math.rotl(u32, b, 10) ^
        std.math.rotl(u32, b, 18) ^
        std.math.rotl(u32, b, 24);
}

inline fn linearLPrime(b: u32) u32 {
    return b ^ std.math.rotl(u32, b, 13) ^ std.math.rotl(u32, b, 23);
}

inline fn readBe32(src: []const u8) u32 {
    return (@as(u32, src[0]) << 24) |
        (@as(u32, src[1]) << 16) |
        (@as(u32, src[2]) << 8) |
        @as(u32, src[3]);
}

inline fn writeBe32(dst: []u8, v: u32) void {
    dst[0] = @truncate(v >> 24);
    dst[1] = @truncate(v >> 16);
    dst[2] = @truncate(v >> 8);
    dst[3] = @truncate(v);
}

pub const Sm4 = struct {
    rk: [32]u32,

    pub fn init(key: *const [16]u8) Sm4 {
        var k: [36]u32 = undefined;
        for (0..4) |i| {
            k[i] = readBe32(key[4 * i ..][0..4]) ^ FK[i];
        }
        var rk: [32]u32 = undefined;
        for (0..32) |i| {
            const x = k[i + 1] ^ k[i + 2] ^ k[i + 3] ^ CK[i];
            const next = k[i] ^ linearLPrime(tau(x));
            k[i + 4] = next;
            rk[i] = next;
        }
        return .{ .rk = rk };
    }

    pub fn encryptBlock(self: *const Sm4, src: *const [16]u8, dst: *[16]u8) void {
        var x0 = readBe32(src[0..4]);
        var x1 = readBe32(src[4..8]);
        var x2 = readBe32(src[8..12]);
        var x3 = readBe32(src[12..16]);
        for (0..32) |i| {
            const tmp = x1 ^ x2 ^ x3 ^ self.rk[i];
            const next = x0 ^ linearL(tau(tmp));
            x0 = x1;
            x1 = x2;
            x2 = x3;
            x3 = next;
        }
        writeBe32(dst[0..4], x3);
        writeBe32(dst[4..8], x2);
        writeBe32(dst[8..12], x1);
        writeBe32(dst[12..16], x0);
    }

    pub fn decryptBlock(self: *const Sm4, src: *const [16]u8, dst: *[16]u8) void {
        var x0 = readBe32(src[0..4]);
        var x1 = readBe32(src[4..8]);
        var x2 = readBe32(src[8..12]);
        var x3 = readBe32(src[12..16]);
        var i: usize = 32;
        while (i > 0) {
            i -= 1;
            const tmp = x1 ^ x2 ^ x3 ^ self.rk[i];
            const next = x0 ^ linearL(tau(tmp));
            x0 = x1;
            x1 = x2;
            x2 = x3;
            x3 = next;
        }
        writeBe32(dst[0..4], x3);
        writeBe32(dst[4..8], x2);
        writeBe32(dst[8..12], x1);
        writeBe32(dst[12..16], x0);
    }

    pub fn cbcEncrypt(self: *const Sm4, iv: *const [16]u8, pt: []const u8, ct: []u8) void {
        var chain = iv.*;
        var blk: [16]u8 = undefined;
        var off: usize = 0;
        while (off < pt.len) : (off += 16) {
            for (0..16) |j| blk[j] = pt[off + j] ^ chain[j];
            self.encryptBlock(&blk, ct[off..][0..16]);
            chain = ct[off..][0..16].*;
        }
    }

    pub fn cbcDecrypt(self: *const Sm4, iv: *const [16]u8, ct: []const u8, pt: []u8) void {
        var chain = iv.*;
        var dec: [16]u8 = undefined;
        var off: usize = 0;
        while (off < ct.len) : (off += 16) {
            const c_blk = ct[off..][0..16];
            self.decryptBlock(c_blk, &dec);
            for (0..16) |j| pt[off + j] = dec[j] ^ chain[j];
            chain = c_blk.*;
        }
    }

    pub fn ctrXor(self: *const Sm4, nonce_ctr: *const [16]u8, src: []const u8, dst: []u8) void {
        var ctr = nonce_ctr.*;
        var stream: [16]u8 = undefined;
        var off: usize = 0;
        while (off < src.len) {
            self.encryptBlock(&ctr, &stream);
            const take = @min(16, src.len - off);
            for (0..take) |j| dst[off + j] = src[off + j] ^ stream[j];
            off += take;
            var k: usize = 16;
            while (k > 0) {
                k -= 1;
                ctr[k] +%= 1;
                if (ctr[k] != 0) break;
            }
        }
    }
};
