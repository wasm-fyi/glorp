const std = @import("std");

pub const PrefixLen = enum(u8) {
    p32 = 32,
    p40 = 40,
    p48 = 48,
    p56 = 56,
    p64 = 64,
    p96 = 96,
};

pub const Nat64Prefix = struct {
    prefix_bytes: [12]u8,
    len: PrefixLen,
};

/// RFC 6052 Section 2.2 IPv4-embedded IPv6 address synthesis.
/// Inserts the 32-bit IPv4 address into the IPv6 address while skipping
/// the reserved `u` octet at byte index 8 when prefix length < 96.
pub fn synthesizeV6(pfx: Nat64Prefix, ipv4_be: u32) [16]u8 {
    var out: [16]u8 = @splat(0);
    const v4 = [4]u8{
        @intCast((ipv4_be >> 24) & 0xFF),
        @intCast((ipv4_be >> 16) & 0xFF),
        @intCast((ipv4_be >> 8) & 0xFF),
        @intCast(ipv4_be & 0xFF),
    };
    switch (pfx.len) {
        .p32 => {
            @memcpy(out[0..4], pfx.prefix_bytes[0..4]);
            @memcpy(out[4..8], &v4);
        },
        .p40 => {
            @memcpy(out[0..5], pfx.prefix_bytes[0..5]);
            out[5] = v4[0];
            out[6] = v4[1];
            out[7] = v4[2];
            out[8] = 0; // u-bit octet
            out[9] = v4[3];
        },
        .p48 => {
            @memcpy(out[0..6], pfx.prefix_bytes[0..6]);
            out[6] = v4[0];
            out[7] = v4[1];
            out[8] = 0;
            out[9] = v4[2];
            out[10] = v4[3];
        },
        .p56 => {
            @memcpy(out[0..7], pfx.prefix_bytes[0..7]);
            out[7] = v4[0];
            out[8] = 0;
            out[9] = v4[1];
            out[10] = v4[2];
            out[11] = v4[3];
        },
        .p64 => {
            @memcpy(out[0..8], pfx.prefix_bytes[0..8]);
            out[8] = 0;
            @memcpy(out[9..13], &v4);
        },
        .p96 => {
            @memcpy(out[0..12], pfx.prefix_bytes[0..12]);
            @memcpy(out[12..16], &v4);
        },
    }
    return out;
}

/// RFC 6052 IPv4 extraction from an IPv4-embedded IPv6 address.
/// Uses SIMD128 vector equality check for the prefix match.
pub fn extractV4(pfx: Nat64Prefix, v6: *const [16]u8) ?u32 {
    const Vec16 = @Vector(16, u8);
    var pfx_full: [16]u8 = @splat(0);
    @memcpy(pfx_full[0..12], &pfx.prefix_bytes);
    const va: Vec16 = v6.*;
    const vb: Vec16 = pfx_full;
    const eq_mask: u16 = @bitCast(va == vb);
    const pfx_bytes: u5 = @intCast(@intFromEnum(pfx.len) / 8);
    const need_mask: u16 = @intCast((@as(u32, 1) << pfx_bytes) - 1);
    if ((eq_mask & need_mask) != need_mask) return null;

    const b = switch (pfx.len) {
        .p32 => [4]u8{ v6[4], v6[5], v6[6], v6[7] },
        .p40 => [4]u8{ v6[5], v6[6], v6[7], v6[9] },
        .p48 => [4]u8{ v6[6], v6[7], v6[9], v6[10] },
        .p56 => [4]u8{ v6[7], v6[9], v6[10], v6[11] },
        .p64 => [4]u8{ v6[9], v6[10], v6[11], v6[12] },
        .p96 => [4]u8{ v6[12], v6[13], v6[14], v6[15] },
    };
    return (@as(u32, b[0]) << 24) | (@as(u32, b[1]) << 16) | (@as(u32, b[2]) << 8) | @as(u32, b[3]);
}

fn sumWords16(bytes: []const u8) u32 {
    var acc: u32 = 0;
    var i: usize = 0;
    while (i + 1 < bytes.len) : (i += 2) {
        acc += (@as(u32, bytes[i]) << 8) | @as(u32, bytes[i + 1]);
    }
    if (i < bytes.len) {
        acc += @as(u32, bytes[i]) << 8;
    }
    return acc;
}

fn fold16(sum_in: u32) u16 {
    var s = sum_in;
    while ((s >> 16) != 0) {
        s = (s & 0xFFFF) + (s >> 16);
    }
    return @intCast((~s) & 0xFFFF);
}

/// RFC 7915 IPv6 -> IPv4 header + incremental L4 checksum translation
pub fn translateV6ToV4(
    src_v6: *const [16]u8,
    dst_v6: *const [16]u8,
    xlate_src_v4: u32,
    xlate_dst_v4: u32,
    proto: u8,
    hop_limit: u8,
    payload_len: u16,
    l4_csum_in: u16,
    out_v4_hdr: *[20]u8,
) struct { ttl: u8, l4_csum: u16 } {
    const new_ttl = if (hop_limit > 1) hop_limit - 1 else 1;
    const total_len: u16 = 20 + payload_len;
    const v4_proto: u8 = if (proto == 58) 1 else proto; // ICMPv6 -> ICMPv4

    out_v4_hdr[0] = 0x45;
    out_v4_hdr[1] = 0;
    std.mem.writeInt(u16, out_v4_hdr[2..4], total_len, .big);
    std.mem.writeInt(u16, out_v4_hdr[4..6], @intCast((xlate_src_v4 ^ payload_len) & 0xFFFF), .big);
    std.mem.writeInt(u16, out_v4_hdr[6..8], 0x4000, .big); // DF
    out_v4_hdr[8] = new_ttl;
    out_v4_hdr[9] = v4_proto;
    out_v4_hdr[10] = 0;
    out_v4_hdr[11] = 0;
    std.mem.writeInt(u32, out_v4_hdr[12..16], xlate_src_v4, .big);
    std.mem.writeInt(u32, out_v4_hdr[16..20], xlate_dst_v4, .big);
    const ip_csum = fold16(sumWords16(out_v4_hdr));
    std.mem.writeInt(u16, out_v4_hdr[10..12], ip_csum, .big);

    // Incremental L4 checksum update: subtract IPv6 pseudo-header addrs, add IPv4 addrs
    var csum: u32 = (~@as(u32, l4_csum_in)) & 0xFFFF;
    const old_v6 = sumWords16(src_v6) + sumWords16(dst_v6);
    const old_v6_folded = (old_v6 & 0xFFFF) + (old_v6 >> 16);
    csum += (~old_v6_folded) & 0xFFFF;
    csum += (xlate_src_v4 >> 16) + (xlate_src_v4 & 0xFFFF);
    csum += (xlate_dst_v4 >> 16) + (xlate_dst_v4 & 0xFFFF);

    return .{
        .ttl = new_ttl,
        .l4_csum = fold16(csum),
    };
}
