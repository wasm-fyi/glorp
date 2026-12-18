const std = @import("std");
const slicing = @import("slicing_crc.zig");

const StdCrc32c = std.hash.crc.@"CRC-32/ISCSI";
const StdCrc64Ecma = std.hash.crc.@"CRC-64/XZ";

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn fillDeterministic(buf: []u8, rng: *u64) void {
    var w: u64 = 0;
    for (buf, 0..) |*b, i| {
        if ((i & 7) == 0) w = splitmix64(rng);
        b.* = @truncate(w);
        w >>= 8;
    }
}

fn verifyStandardVectors() bool {
    const check_str = "123456789";
    const c32 = slicing.crc32cUpdate(0, check_str);
    const c64 = slicing.crc64EcmaUpdate(0, check_str);
    if (c32 != 0xE3069283) return false;
    if (c64 != 0x995DC9BBDF1939FA) return false;
    if (StdCrc32c.hash(check_str) != c32) return false;
    if (StdCrc64Ecma.hash(check_str) != c64) return false;
    return true;
}

export fn benchmark() u64 {
    if (!verifyStandardVectors()) {
        return 0xDEAD_C2C3_0000_0001;
    }

    var buf: [4104]u8 align(8) = undefined;
    var rng: u64 = 0x32C0_64EC_4A18_2026;
    fillDeterministic(&buf, &rng);

    const frame_lengths = [_]usize{
        0, 1, 3, 7, 8, 9, 15, 16, 17, 31, 64, 127, 256, 513, 1024, 2047, 4096,
    };

    var digest: u64 = 14695981039346656037;
    var checks: u64 = 0;

    // Exercise all 8 byte-alignment offsets and frame sizes
    for (0..8) |align_off| {
        for (frame_lengths) |len| {
            const slice = buf[align_off .. align_off + len];
            const c32 = slicing.crc32cUpdate(0, slice);
            const c64 = slicing.crc64EcmaUpdate(0, slice);

            // Cross-check incremental split against single-shot slicing
            if (len >= 5) {
                const split = (len * 3) / 7;
                const inc32 = slicing.crc32cUpdate(
                    slicing.crc32cUpdate(0, slice[0..split]),
                    slice[split..],
                );
                const inc64 = slicing.crc64EcmaUpdate(
                    slicing.crc64EcmaUpdate(0, slice[0..split]),
                    slice[split..],
                );
                if (inc32 != c32 or inc64 != c64) {
                    return 0xDEAD_C2C3_0000_0002;
                }
                checks += 1;
            }

            // Cross-check against Zig stdlib reference on edge alignments
            if (align_off == 0 or align_off == 3) {
                if (StdCrc32c.hash(slice) != c32 or StdCrc64Ecma.hash(slice) != c64) {
                    return 0xDEAD_C2C3_0000_0003;
                }
                checks += 1;
            }

            // Single-bit error detection check
            if (len > 0) {
                const pos = len / 2;
                buf[align_off + pos] ^= 0x01;
                const bad32 = slicing.crc32cUpdate(0, slice);
                const bad64 = slicing.crc64EcmaUpdate(0, slice);
                buf[align_off + pos] ^= 0x01;
                if (bad32 == c32 or bad64 == c64) {
                    return 0xDEAD_C2C3_0000_0004;
                }
                checks += 1;
            }

            digest ^= @as(u64, c32);
            digest *%= 1099511628211;
            digest ^= c64;
            digest *%= 1099511628211;
        }
    }

    return digest ^ (checks << 32);
}
