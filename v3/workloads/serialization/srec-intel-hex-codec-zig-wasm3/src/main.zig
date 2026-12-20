const std = @import("std");
const hu = @import("hex_util.zig");
const ihex = @import("ihex.zig");
const srec = @import("srec.zig");

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

var g_buf_a: [4096]u8 = undefined;
var g_buf_b: [4096]u8 = undefined;
var g_buf_c: [4096]u8 = undefined;
var g_ihex_text: [16384]u8 = undefined;
var g_srec_text: [16384]u8 = undefined;

fn verifyStandardVectors() bool {
    var img = hu.FirmwareImage.init(&g_buf_a);

    // Classic Intel HEX snippet with Extended Linear Address 0x0800xxxx
    const sample_ihex =
        ":020000040800F2\n" ++
        ":10010000214601360121470136007EFE09D2190140\n" ++
        ":0400000508000100EE\n" ++
        ":00000001FF\n";
    if (!ihex.decode(sample_ihex, &img)) return false;
    if (img.seg_count != 1 or img.segments[0].addr != 0x0800_0100 or img.segments[0].len != 16) return false;
    if (!img.has_entry or img.entry_addr != 0x0800_0100) return false;

    // Bad Intel HEX checksum must be rejected
    const bad_ihex =
        ":10010000214601360121470136007EFE09D2190141\n" ++
        ":00000001FF\n";
    if (ihex.decode(bad_ihex, &img)) return false;

    // Classic Motorola S-Record snippet (S0 + S1 + S5 + S9)
    const sample_srec =
        "S00600004844521B\n" ++
        "S1137AF00A0A0D0000000000000000000000000061\n" ++
        "S5030001FB\n" ++
        "S9037AF092\n";
    if (!srec.decode(sample_srec, &img)) return false;
    if (img.seg_count != 1 or img.segments[0].addr != 0x7AF0 or img.segments[0].len != 16) return false;
    if (!img.has_entry or img.entry_addr != 0x7AF0) return false;

    // Bad S5 record count must be rejected
    const bad_srec_cnt =
        "S00600004844521B\n" ++
        "S1137AF00A0A0D0000000000000000000000000061\n" ++
        "S5030002FA\n" ++
        "S9030000FC\n";
    if (srec.decode(bad_srec_cnt, &img)) return false;

    return true;
}

export fn benchmark() u64 {
    if (!verifyStandardVectors()) return 0;

    var img_a = hu.FirmwareImage.init(&g_buf_a);
    var img_b = hu.FirmwareImage.init(&g_buf_b);
    var img_c = hu.FirmwareImage.init(&g_buf_c);

    var checksum: u64 = 14695981039346656037;
    var rng: u64 = 0x5352_4543_4948_4558;
    var scratch: [512]u8 = undefined;

    for (0..48) |round| {
        img_a.reset();

        // Exercise 16-bit, 24-bit, and 32-bit address ranges & 64KiB page boundary crossing
        const base_mode = round % 3;
        const base0: u32 = switch (base_mode) {
            0 => 0x0000_FFE0, // crosses 0x0001_0000
            1 => 0x0012_FFE0, // 24-bit S2 range crossing 0x0013_0000
            else => 0x0800_FFE0, // 32-bit S3 range crossing 0x0801_0000
        };
        const base1: u32 = switch (base_mode) {
            0 => 0x0000_4000,
            1 => 0x0024_1080,
            else => 0x2000_1000,
        };

        const len0: usize = 192 + (round * 11) % 256;
        for (0..len0) |i| {
            scratch[i] = @truncate((splitmix64(&rng) >> 16) ^ i);
        }
        if (!img_a.appendBytes(base0, scratch[0..len0])) return 0;

        const len1: usize = 96 + (round * 17) % 192;
        for (0..len1) |i| {
            scratch[i] = @truncate((splitmix64(&rng) >> 24) +% i);
        }
        if (!img_a.appendBytes(base1, scratch[0..len1])) return 0;

        img_a.entry_addr = base0 + 4;
        img_a.has_entry = true;

        const width: usize = if ((round & 1) == 0) 16 else 32;
        const hex_txt = ihex.encode(&img_a, &g_ihex_text, width) orelse return 0;
        if (!ihex.decode(hex_txt, &img_b)) return 0;
        if (!img_a.eql(&img_b)) return 0;

        const srec_txt = srec.encode(&img_b, "GLORP_FW", &g_srec_text, width) orelse return 0;
        if (!srec.decode(srec_txt, &img_c)) return 0;
        if (!img_b.eql(&img_c)) return 0;

        checksum = std.hash.Fnv1a_64.hash(hex_txt) ^ (checksum *% 1099511628211);
        checksum = std.hash.Fnv1a_64.hash(srec_txt) ^ (checksum *% 1099511628211);
        checksum +%= @as(u64, img_c.data_used) << @intCast(round & 15);
    }

    return checksum;
}
