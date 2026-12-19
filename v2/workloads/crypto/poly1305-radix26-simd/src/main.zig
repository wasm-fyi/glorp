const std = @import("std");
const Poly1305Simd = @import("poly1305_simd.zig").Poly1305Simd;
const StdPoly1305 = std.crypto.onetimeauth.Poly1305;

fn mix64(x_in: u64) u64 {
    var x = x_in +% 0x9e3779b97f4a7c15;
    x = (x ^ (x >> 30)) *% 0xbf58476d1ce4e5b9;
    x = (x ^ (x >> 27)) *% 0x94d049bb133111eb;
    return x ^ (x >> 31);
}

fn foldTag(acc: u64, tag: [16]u8) u64 {
    const lo = std.mem.readInt(u64, tag[0..8], .little);
    const hi = std.mem.readInt(u64, tag[8..16], .little);
    return mix64(acc ^ lo) ^ mix64(hi +% 0x517cc1b727220a95);
}

fn checkRfc8439() bool {
    const key = [32]u8{
        0x85, 0xd6, 0xbe, 0x78, 0x57, 0x55, 0x6d, 0x33,
        0x7f, 0x44, 0x52, 0xfe, 0x42, 0xd5, 0x06, 0xa8,
        0x01, 0x03, 0x80, 0x8a, 0xfb, 0x0d, 0xb2, 0xfd,
        0x4a, 0xbf, 0xf6, 0xaf, 0x41, 0x49, 0xf5, 0x1b,
    };
    const msg = "Cryptographic Forum Research Group";
    const expected = [16]u8{
        0xa8, 0x06, 0x1d, 0xc1, 0x30, 0x51, 0x36, 0xc6,
        0xc2, 0x2b, 0x8b, 0xaf, 0x0c, 0x01, 0x27, 0xa9,
    };
    const got = Poly1305Simd.mac1(&key, msg);
    return std.mem.eql(u8, &got, &expected);
}

export fn benchmark() u64 {
    var checksum: u64 = 0x243f6a8885a308d3;
    if (!checkRfc8439()) return 0xdead0001;

    var buf: [4096]u8 = undefined;
    var state: u64 = 0x13198a2e03707344;
    for (&buf, 0..) |*b, idx| {
        state = mix64(state +% @as(u64, idx));
        b.* = @truncate(state);
    }

    var key: [32]u8 = undefined;
    for (&key, 0..) |*k, idx| {
        state = mix64(state ^ @as(u64, idx));
        k.* = @truncate(state >> 8);
    }

    // Differential verification across edge-case lengths against Zig std.crypto.onetimeauth.Poly1305.
    const lens = [_]usize{ 0, 1, 15, 16, 17, 31, 32, 33, 47, 48, 64, 127, 128, 255, 512, 1024, 4096 };
    for (lens, 0..) |len, round| {
        key[0] ^= @truncate(round * 17 + 3);
        key[16] +%= @truncate(round * 29 + 5);

        const simd_tag = Poly1305Simd.mac1(&key, buf[0..len]);
        var ref_tag: [16]u8 = undefined;
        StdPoly1305.create(&ref_tag, buf[0..len], &key);
        if (!std.mem.eql(u8, &simd_tag, &ref_tag)) {
            return 0xdead0002 +% @as(u64, len);
        }
        checksum = foldTag(checksum, simd_tag);
    }

    // Sustained 2-block parallel SIMD throughput workload.
    var iter: usize = 0;
    while (iter < 128) : (iter += 1) {
        key[iter & 31] +%= 1;
        const tag = Poly1305Simd.mac1(&key, &buf);
        checksum = foldTag(checksum, tag);
        buf[(iter * 31) & 4095] ^= tag[iter & 15];
    }

    return checksum;
}
