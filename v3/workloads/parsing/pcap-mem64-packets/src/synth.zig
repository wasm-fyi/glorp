const std = @import("std");
const dis = @import("dissector.zig");

fn writeU16BE(b: []u8, off: usize, v: u16) void {
    b[off] = @intCast(v >> 8);
    b[off + 1] = @intCast(v & 0xFF);
}

fn writeU32LE(b: []u8, off: usize, v: u32) void {
    b[off] = @intCast(v & 0xFF);
    b[off + 1] = @intCast((v >> 8) & 0xFF);
    b[off + 2] = @intCast((v >> 16) & 0xFF);
    b[off + 3] = @intCast((v >> 24) & 0xFF);
}

fn writeU16LE(b: []u8, off: usize, v: u16) void {
    b[off] = @intCast(v & 0xFF);
    b[off + 1] = @intCast(v >> 8);
}

fn buildSampleFrame(kind: usize, seq: u32, dst: []u8) usize {
    var pos: usize = 0;
    // Dst MAC + Src MAC
    for (0..6) |i| dst[i] = @intCast(0xAA + i);
    for (0..6) |i| dst[6 + i] = @intCast(0x10 + i + (seq & 0x0F));
    pos = 12;

    if (kind == 0) {
        // 802.1Q VLAN (VID=100) + IPv4 + TCP (with MSS=1460, WScale=7 options)
        writeU16BE(dst, pos, 0x8100);
        writeU16BE(dst, pos + 2, 100);
        pos += 4;
        writeU16BE(dst, pos, 0x0800);
        pos += 2;

        const l3 = pos;
        @memset(dst[l3 .. l3 + 20], 0);
        dst[l3] = 0x45; // v4, IHL=5
        const total_len: u16 = 20 + 28 + 16; // IP + TCP(28) + payload(16)
        writeU16BE(dst, l3 + 2, total_len);
        dst[l3 + 8] = 64; // TTL
        dst[l3 + 9] = 6; // TCP
        dst[l3 + 12] = 10;
        dst[l3 + 13] = 0;
        dst[l3 + 14] = 1;
        dst[l3 + 15] = @intCast((seq & 0x7F) + 1);
        dst[l3 + 16] = 192;
        dst[l3 + 17] = 168;
        dst[l3 + 18] = 10;
        dst[l3 + 19] = 42;
        const csum = dis.ipv4Checksum(dst[l3 .. l3 + 20]);
        writeU16BE(dst, l3 + 10, csum);
        pos += 20;

        // TCP (28 bytes = 20 base + 8 options)
        writeU16BE(dst, pos, @intCast(40000 + (seq & 0xFF)));
        writeU16BE(dst, pos + 2, 443);
        writeU16BE(dst, pos + 4, 0x1234);
        dst[pos + 12] = 0x70; // data offset = 7 * 4 = 28
        dst[pos + 13] = 0x12; // SYN|ACK
        writeU16BE(dst, pos + 14, 65535);
        // Options: MSS(2,4,1460), NOP(1), WScale(3,3,7)
        dst[pos + 20] = 2;
        dst[pos + 21] = 4;
        writeU16BE(dst, pos + 22, 1460);
        dst[pos + 24] = 1;
        dst[pos + 25] = 3;
        dst[pos + 26] = 3;
        dst[pos + 27] = 7;
        pos += 28;
        for (0..16) |k| dst[pos + k] = @intCast((seq + k) & 0xFF);
        pos += 16;
    } else if (kind == 1) {
        // QinQ (0x88A8 VID=400 -> 0x8100 VID=200) + IPv6 + RoutingExt(43) + UDP
        writeU16BE(dst, pos, 0x88A8);
        writeU16BE(dst, pos + 2, 400);
        writeU16BE(dst, pos + 4, 0x8100);
        writeU16BE(dst, pos + 6, 200);
        writeU16BE(dst, pos + 8, 0x86DD);
        pos += 10;

        @memset(dst[pos .. pos + 40], 0);
        dst[pos] = 0x60;
        writeU16BE(dst, pos + 4, 8 + 8 + 20);
        dst[pos + 6] = 43; // Routing ext header
        dst[pos + 7] = 64; // hop limit
        dst[pos + 8] = 0x20;
        dst[pos + 9] = 0x01;
        dst[pos + 23] = @intCast((seq & 0x3F) + 1);
        dst[pos + 24] = 0x20;
        dst[pos + 25] = 0x01;
        dst[pos + 39] = 0x99;
        pos += 40;

        // Routing ext header (8 bytes) -> next = UDP (17)
        @memset(dst[pos .. pos + 8], 0);
        dst[pos] = 17;
        dst[pos + 1] = 0; // (0+1)*8 = 8 bytes
        pos += 8;

        // UDP (8 bytes) + 20 bytes payload
        writeU16BE(dst, pos, 5353);
        writeU16BE(dst, pos + 2, 53);
        writeU16BE(dst, pos + 4, 28);
        writeU16BE(dst, pos + 6, 0);
        pos += 8;
        for (0..20) |k| dst[pos + k] = @intCast((seq * 3 + k) & 0xFF);
        pos += 20;
    } else if (kind == 2) {
        // Plain IPv4 + UDP
        writeU16BE(dst, pos, 0x0800);
        pos += 2;
        const l3 = pos;
        @memset(dst[l3 .. l3 + 20], 0);
        dst[l3] = 0x45;
        writeU16BE(dst, l3 + 2, 20 + 8 + 24);
        dst[l3 + 8] = 128;
        dst[l3 + 9] = 17; // UDP
        dst[l3 + 12] = 172;
        dst[l3 + 13] = 16;
        dst[l3 + 15] = 5;
        dst[l3 + 16] = 8;
        dst[l3 + 17] = 8;
        dst[l3 + 18] = 8;
        dst[l3 + 19] = 8;
        writeU16BE(dst, l3 + 10, dis.ipv4Checksum(dst[l3 .. l3 + 20]));
        pos += 20;
        writeU16BE(dst, pos, 12345);
        writeU16BE(dst, pos + 2, 8443);
        writeU16BE(dst, pos + 4, 32);
        writeU16BE(dst, pos + 6, 0);
        pos += 8;
        for (0..24) |k| dst[pos + k] = @intCast((seq ^ k) & 0xFF);
        pos += 24;
    } else {
        // ARP
        writeU16BE(dst, pos, 0x0806);
        pos += 2;
        @memset(dst[pos .. pos + 28], 0);
        writeU16BE(dst, pos, 1);
        writeU16BE(dst, pos + 2, 0x0800);
        dst[pos + 4] = 6;
        dst[pos + 5] = 4;
        writeU16BE(dst, pos + 6, 1);
        pos += 28;
    }

    return pos;
}

pub fn synthesizePcap(buf: []u8, count: u32) usize {
    // PCAP global header (24 bytes, LE nanosecond magic)
    writeU32LE(buf, 0, 0xA1B23C4D);
    writeU16LE(buf, 4, 2);
    writeU16LE(buf, 6, 4);
    writeU32LE(buf, 8, 0);
    writeU32LE(buf, 12, 0);
    writeU32LE(buf, 16, 65535);
    writeU32LE(buf, 20, 1); // Ethernet
    var pos: usize = 24;

    var pkt_buf: [256]u8 = undefined;
    var i: u32 = 0;
    while (i < count and pos + 256 <= buf.len) : (i += 1) {
        const flen = buildSampleFrame(i % 4, i, &pkt_buf);
        writeU32LE(buf, pos, 1734500000 + i);
        writeU32LE(buf, pos + 4, (i * 1000) & 0x3FFFFFFF);
        writeU32LE(buf, pos + 8, @intCast(flen));
        writeU32LE(buf, pos + 12, @intCast(flen));
        pos += 16;
        @memcpy(buf[pos .. pos + flen], pkt_buf[0..flen]);
        pos += flen;
    }
    return pos;
}

pub fn synthesizePcapng(buf: []u8, count: u32) usize {
    var pos: usize = 0;
    // SHB (28 bytes)
    writeU32LE(buf, pos, 0x0A0D0D0A);
    writeU32LE(buf, pos + 4, 28);
    writeU32LE(buf, pos + 8, 0x1A2B3C4D);
    writeU16LE(buf, pos + 12, 1);
    writeU16LE(buf, pos + 14, 0);
    writeU32LE(buf, pos + 16, 0xFFFFFFFF);
    writeU32LE(buf, pos + 20, 0xFFFFFFFF);
    writeU32LE(buf, pos + 24, 28);
    pos += 28;

    // IDB (20 bytes)
    writeU32LE(buf, pos, 0x00000001);
    writeU32LE(buf, pos + 4, 20);
    writeU16LE(buf, pos + 8, 1); // Ethernet
    writeU16LE(buf, pos + 10, 0);
    writeU32LE(buf, pos + 12, 65535);
    writeU32LE(buf, pos + 16, 20);
    pos += 20;

    var pkt_buf: [256]u8 = undefined;
    var i: u32 = 0;
    while (i < count and pos + 300 <= buf.len) : (i += 1) {
        const flen = buildSampleFrame((i + 1) % 4, i + 1000, &pkt_buf);
        const padded = (flen + 3) & ~@as(usize, 3);
        const total_len: u32 = @intCast(32 + padded);
        writeU32LE(buf, pos, 0x00000006); // EPB
        writeU32LE(buf, pos + 4, total_len);
        writeU32LE(buf, pos + 8, 0); // interface_id
        writeU32LE(buf, pos + 12, 0x0040_0000);
        writeU32LE(buf, pos + 16, i * 2500);
        writeU32LE(buf, pos + 20, @intCast(flen));
        writeU32LE(buf, pos + 24, @intCast(flen));
        @memcpy(buf[pos + 28 .. pos + 28 + flen], pkt_buf[0..flen]);
        if (padded > flen) {
            @memset(buf[pos + 28 + flen .. pos + 28 + padded], 0);
        }
        writeU32LE(buf, pos + 28 + padded, total_len);
        pos += total_len;
    }
    return pos;
}
