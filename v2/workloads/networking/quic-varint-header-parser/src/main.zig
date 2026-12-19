const std = @import("std");
const q = @import("quic_hdr.zig");

var pkt_buf: [512]u8 align(16) = undefined;
var cid_table: q.CidTable = .{};

inline fn fnv64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn writeLongPacket(
    dst: []u8,
    ptype: q.PacketType,
    dcid: []const u8,
    scid: []const u8,
    token: []const u8,
    pn_len: u8,
    trunc_pn: u32,
    payload_bytes: usize,
) usize {
    const first: u8 = 0xC0 | (@as(u8, @intFromEnum(ptype)) << 4) | (pn_len - 1);
    dst[0] = first;
    std.mem.writeInt(u32, dst[1..5], q.QUIC_V1, .big);
    var pos: usize = 5;
    dst[pos] = @intCast(dcid.len);
    pos += 1;
    @memcpy(dst[pos .. pos + dcid.len], dcid);
    pos += dcid.len;
    dst[pos] = @intCast(scid.len);
    pos += 1;
    @memcpy(dst[pos .. pos + scid.len], scid);
    pos += scid.len;

    if (ptype == .initial) {
        pos += q.encodeVarInt(dst[pos..], token.len);
        @memcpy(dst[pos .. pos + token.len], token);
        pos += token.len;
    }
    pos += q.encodeVarInt(dst[pos..], payload_bytes + pn_len);
    for (0..pn_len) |j| {
        const shift: u5 = @intCast((pn_len - 1 - j) * 8);
        dst[pos + j] = @truncate(trunc_pn >> shift);
    }
    pos += pn_len;
    for (0..payload_bytes) |j| {
        dst[pos + j] = @truncate(j ^ trunc_pn);
    }
    return pos + payload_bytes;
}

fn writeShortPacket(
    dst: []u8,
    dcid: []const u8,
    spin: u1,
    kp: u1,
    pn_len: u8,
    trunc_pn: u32,
    payload_bytes: usize,
) usize {
    dst[0] = 0x40 | (@as(u8, spin) << 5) | (@as(u8, kp) << 2) | (pn_len - 1);
    var pos: usize = 1;
    @memcpy(dst[pos .. pos + dcid.len], dcid);
    pos += dcid.len;
    for (0..pn_len) |j| {
        const shift: u5 = @intCast((pn_len - 1 - j) * 8);
        dst[pos + j] = @truncate(trunc_pn >> shift);
    }
    pos += pn_len;
    for (0..payload_bytes) |j| {
        dst[pos + j] = @truncate((j * 3) ^ trunc_pn);
    }
    return pos + payload_bytes;
}

export fn benchmark() u64 {
    cid_table = .{};
    var h: u64 = 14695981039346656037;

    // 1. Exercise RFC 9000 62-bit varint boundary codec across 1, 2, 4, 8 byte encodings
    const varint_probes = [_]u64{
        0, 1, 63, 64, 16383, 16384, 1073741823, 1073741824, 4611686018427387903,
    };
    for (varint_probes) |val| {
        var tmp: [8]u8 = undefined;
        const n = q.encodeVarInt(&tmp, val);
        const dec = q.decodeVarInt(tmp[0..n]) orelse return 0xDEAD0001;
        if (dec.value != val or dec.consumed != n) return 0xDEAD0002;
        h = fnv64(h, dec.value ^ @as(u64, n));
    }

    // 2. Register 8 connection CIDs (8-byte short CIDs)
    var cids: [8][8]u8 = undefined;
    for (0..8) |i| {
        for (0..8) |b| {
            cids[i][b] = @truncate((i + 1) * 29 + b * 17);
        }
        if (cid_table.insert(&cids[i]) == null) return 0xDEAD0003;
    }
    const scid = [_]u8{ 0xAA, 0xBB, 0xCC, 0xDD, 0x11, 0x22, 0x33, 0x44 };
    const retry_tok = [_]u8{ 0x51, 0x55, 0x49, 0x43, 0x54, 0x4F, 0x4B, 0x31 };

    // 3. Parse Initial, 0-RTT, Handshake, and 1-RTT packet streams with PN wraparound
    for (0..256) |step| {
        const cid_idx = step & 7;
        const dcid = &cids[cid_idx];

        if ((step & 15) == 0) {
            // Coalesced Initial + Handshake datagram
            const l1 = writeLongPacket(
                pkt_buf[0..],
                .initial,
                dcid,
                &scid,
                &retry_tok,
                2,
                @truncate(step),
                64,
            );
            const l2 = writeLongPacket(
                pkt_buf[l1..],
                .handshake,
                dcid,
                &scid,
                &.{},
                2,
                @truncate(step * 2 + 1),
                48,
            );
            const p1 = q.parseHeader(pkt_buf[0 .. l1 + l2], &cid_table, 8) orelse return 0xDEAD0010;
            const p2 = q.parseHeader(pkt_buf[p1.total_consumed .. l1 + l2], &cid_table, 8) orelse return 0xDEAD0011;
            h = fnv64(h, p1.full_pn);
            h = fnv64(h, p2.full_pn);
            h = fnv64(h, p1.payload_len + p2.payload_len);
        } else if ((step & 15) == 1) {
            const l = writeLongPacket(pkt_buf[0..], .zero_rtt, dcid, &scid, &.{}, 3, @truncate(65530 + step), 96);
            const p = q.parseHeader(pkt_buf[0..l], &cid_table, 8) orelse return 0xDEAD0012;
            h = fnv64(h, p.full_pn);
            h = fnv64(h, @intFromEnum(p.pkt_type));
        } else {
            // 1-RTT short header exercising 8-bit & 16-bit PN truncation wrap-around recovery
            const pn_len: u8 = if ((step & 3) == 0) 1 else 2;
            const raw_pn: u32 = @truncate(250 + step * 3);
            const trunc_pn: u32 = if (pn_len == 1) (raw_pn & 0xFF) else (raw_pn & 0xFFFF);
            const l = writeShortPacket(
                pkt_buf[0..],
                dcid,
                @truncate(step & 1),
                @truncate((step >> 5) & 1),
                pn_len,
                trunc_pn,
                80 + (step & 31),
            );
            const p = q.parseHeader(pkt_buf[0..l], &cid_table, 8) orelse return 0xDEAD0013;
            h = fnv64(h, p.full_pn);
            h = fnv64(h, (@as(u64, p.key_phase) << 1) | p.spin_bit);
        }
    }

    // 4. Verify Retry packet parsing
    pkt_buf[0] = 0xF0; // Long header, type=3 (Retry)
    std.mem.writeInt(u32, pkt_buf[1..5], q.QUIC_V1, .big);
    pkt_buf[5] = 8;
    @memcpy(pkt_buf[6..14], &cids[0]);
    pkt_buf[14] = 8;
    @memcpy(pkt_buf[15..23], &scid);
    @memcpy(pkt_buf[23..31], &retry_tok);
    for (0..16) |k| pkt_buf[31 + k] = @truncate(k * 13 + 7);
    const pr = q.parseHeader(pkt_buf[0..47], &cid_table, 8) orelse return 0xDEAD0014;
    if (pr.pkt_type != .retry or pr.token.len != 8) return 0xDEAD0015;
    h = fnv64(h, pr.token.len);

    // Fold CID table stats into checksum
    for (cid_table.entries[0..8]) |e| {
        h = fnv64(h, e.largest_pn[0]);
        h = fnv64(h, e.largest_pn[1]);
        h = fnv64(h, e.largest_pn[2]);
        h = fnv64(h, e.rx_packets);
    }
    return h;
}
