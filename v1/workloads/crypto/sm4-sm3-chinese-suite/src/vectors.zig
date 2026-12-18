const std = @import("std");
const sm4 = @import("sm4.zig");
const sm3 = @import("sm3.zig");

pub fn verifyStandardVectors() bool {
    // GB/T 32907-2016 Appendix A.1 SM4 vector
    const key = [16]u8{
        0x01, 0x23, 0x45, 0x67, 0x89, 0xab, 0xcd, 0xef,
        0xfe, 0xdc, 0xba, 0x98, 0x76, 0x54, 0x32, 0x10,
    };
    const pt = [16]u8{
        0x01, 0x23, 0x45, 0x67, 0x89, 0xab, 0xcd, 0xef,
        0xfe, 0xdc, 0xba, 0x98, 0x76, 0x54, 0x32, 0x10,
    };
    const exp_ct = [16]u8{
        0x68, 0x1e, 0xdf, 0x34, 0xd2, 0x06, 0x96, 0x5e,
        0x86, 0xb3, 0xe9, 0x4f, 0x53, 0x6e, 0x42, 0x46,
    };

    const cipher = sm4.Sm4.init(&key);
    var ct: [16]u8 = undefined;
    var dec: [16]u8 = undefined;
    cipher.encryptBlock(&pt, &ct);
    if (!std.mem.eql(u8, &ct, &exp_ct)) return false;
    cipher.decryptBlock(&ct, &dec);
    if (!std.mem.eql(u8, &dec, &pt)) return false;

    // GB/T 32907 Appendix A.2: 1000-step chained encryption spot-check + 1000-step decrypt back
    var chain: [16]u8 = pt;
    for (0..1000) |_| {
        var next: [16]u8 = undefined;
        cipher.encryptBlock(&chain, &next);
        chain = next;
    }
    for (0..1000) |_| {
        var prev: [16]u8 = undefined;
        cipher.decryptBlock(&chain, &prev);
        chain = prev;
    }
    if (!std.mem.eql(u8, &chain, &pt)) return false;

    // GB/T 32905-2016 Appendix A.1 SM3("abc")
    const exp_sm3_abc = [32]u8{
        0x66, 0xc7, 0xf0, 0xf4, 0x62, 0xee, 0xed, 0xd9,
        0xd1, 0xf2, 0xd4, 0x6b, 0xdc, 0x10, 0xe4, 0xe2,
        0x41, 0x67, 0xc4, 0x87, 0x5c, 0xf2, 0xf7, 0xa2,
        0x29, 0x7d, 0xa0, 0x2b, 0x8f, 0x4b, 0xa8, 0xe0,
    };
    var digest: [32]u8 = undefined;
    sm3.hash("abc", &digest);
    if (!std.mem.eql(u8, &digest, &exp_sm3_abc)) return false;

    // GB/T 32905-2016 Appendix A.2 SM3("abcd" * 16)
    var msg64: [64]u8 = undefined;
    for (0..16) |i| {
        @memcpy(msg64[4 * i ..][0..4], "abcd");
    }
    const exp_sm3_64 = [32]u8{
        0xde, 0xbe, 0x9f, 0xf9, 0x22, 0x75, 0xb8, 0xa1,
        0x38, 0x60, 0x48, 0x89, 0xc1, 0x8e, 0x5a, 0x4d,
        0x6f, 0xdb, 0x70, 0xe5, 0x38, 0x7e, 0x57, 0x65,
        0x29, 0x3d, 0xcb, 0xa3, 0x9c, 0x0c, 0x57, 0x32,
    };
    // Exercise streaming incremental update
    var h = sm3.Sm3.init();
    h.update(msg64[0..19]);
    h.update(msg64[19..47]);
    h.update(msg64[47..64]);
    h.final(&digest);
    if (!std.mem.eql(u8, &digest, &exp_sm3_64)) return false;

    return true;
}
