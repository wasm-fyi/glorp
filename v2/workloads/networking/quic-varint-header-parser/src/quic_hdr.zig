const std = @import("std");

pub const QUIC_V1: u32 = 0x00000001;
pub const MAX_CID_LEN: usize = 20;
pub const CID_TABLE_CAP: usize = 32;

pub const PacketType = enum(u8) {
    initial = 0,
    zero_rtt = 1,
    handshake = 2,
    retry = 3,
    one_rtt = 4,
};

pub const VarIntResult = struct {
    value: u64,
    consumed: usize,
};

pub const CidEntry = struct {
    active: bool = false,
    len: u8 = 0,
    bytes: [16]u8 = @splat(0),
    largest_pn: [3]u64 = [_]u64{ 0, 0, 0 }, // Initial, Handshake, AppData
    key_phase: u1 = 0,
    rx_packets: u32 = 0,
};

pub const CidTable = struct {
    entries: [CID_TABLE_CAP]CidEntry = @splat(.{}),

    pub fn insert(self: *CidTable, cid: []const u8) ?usize {
        if (cid.len == 0 or cid.len > 16) return null;
        for (&self.entries, 0..) |*e, idx| {
            if (!e.active) {
                e.active = true;
                e.len = @intCast(cid.len);
                @memset(&e.bytes, 0);
                @memcpy(e.bytes[0..cid.len], cid);
                e.largest_pn = .{ 0, 0, 0 };
                e.key_phase = 0;
                e.rx_packets = 0;
                return idx;
            }
        }
        return null;
    }

    /// SIMD128 16-byte padded CID comparison against active table entries.
    pub fn lookup(self: *const CidTable, cid: []const u8) ?usize {
        if (cid.len == 0 or cid.len > 16) return null;
        var needle_buf: [16]u8 align(16) = @splat(0);
        @memcpy(needle_buf[0..cid.len], cid);
        const v_needle: @Vector(16, u8) = needle_buf;

        for (&self.entries, 0..) |*e, idx| {
            if (e.active and e.len == cid.len) {
                const v_entry: @Vector(16, u8) = e.bytes;
                const eq_mask = v_needle == v_entry;
                if (@reduce(.And, eq_mask)) {
                    return idx;
                }
            }
        }
        return null;
    }
};

pub fn encodeVarInt(buf: []u8, value: u64) usize {
    if (value < (1 << 6)) {
        buf[0] = @intCast(value);
        return 1;
    } else if (value < (1 << 14)) {
        const v: u16 = @intCast(value | (1 << 14));
        std.mem.writeInt(u16, buf[0..2], v, .big);
        return 2;
    } else if (value < (1 << 30)) {
        const v: u32 = @intCast(value | (2 << 30));
        std.mem.writeInt(u32, buf[0..4], v, .big);
        return 4;
    } else {
        const v: u64 = value | (@as(u64, 3) << 62);
        std.mem.writeInt(u64, buf[0..8], v, .big);
        return 8;
    }
}

pub fn decodeVarInt(buf: []const u8) ?VarIntResult {
    if (buf.len == 0) return null;
    const first = buf[0];
    const tag: u2 = @intCast(first >> 6);
    const len: usize = @as(usize, 1) << tag;
    if (buf.len < len) return null;

    var v: u64 = first & 0x3F;
    var i: usize = 1;
    while (i < len) : (i += 1) {
        v = (v << 8) | buf[i];
    }
    return .{ .value = v, .consumed = len };
}

/// RFC 9000 Appendix A.3 Packet Number Decoding (supports 8, 16, 24, 32 bit PN widths).
pub fn decodePacketNumber(largest_pn: u64, truncated_pn: u32, pn_nbits: u6) u64 {
    const expected_pn: u64 = largest_pn + 1;
    const pn_win: u64 = @as(u64, 1) << pn_nbits;
    const pn_hwin: u64 = pn_win >> 1;
    const pn_mask: u64 = pn_win - 1;

    var candidate_pn: u64 = (expected_pn & ~pn_mask) | @as(u64, truncated_pn);
    const exp_signed: i64 = @bitCast(expected_pn);
    const cand_signed: i64 = @bitCast(candidate_pn);
    const hwin_signed: i64 = @intCast(pn_hwin);

    if (cand_signed <= exp_signed - hwin_signed and candidate_pn < (@as(u64, 1) << 62) - pn_win) {
        candidate_pn += pn_win;
    } else if (cand_signed > exp_signed + hwin_signed and candidate_pn >= pn_win) {
        candidate_pn -= pn_win;
    }
    return candidate_pn;
}

pub const ParsedHeader = struct {
    pkt_type: PacketType,
    version: u32,
    dcid: []const u8,
    scid: []const u8,
    token: []const u8,
    payload_len: u64,
    pn_len: u8,
    truncated_pn: u32,
    full_pn: u64,
    key_phase: u1,
    spin_bit: u1,
    total_consumed: usize,
};

pub fn parseHeader(buf: []const u8, cids: *CidTable, short_dcid_len: usize) ?ParsedHeader {
    if (buf.len < 2) return null;
    const first = buf[0];
    // Fixed bit must be 1 for QUIC v1 (except version negotiation, unused here)
    if ((first & 0x40) == 0) return null;

    const is_long = (first & 0x80) != 0;
    if (is_long) {
        if (buf.len < 7) return null;
        const ptype: PacketType = @enumFromInt(@as(u8, (first >> 4) & 0x03));
        const version = std.mem.readInt(u32, buf[1..5], .big);
        if (version != QUIC_V1) return null;

        var pos: usize = 5;
        const dcid_len: usize = buf[pos];
        pos += 1;
        if (dcid_len > MAX_CID_LEN or pos + dcid_len >= buf.len) return null;
        const dcid = buf[pos .. pos + dcid_len];
        pos += dcid_len;

        const scid_len: usize = buf[pos];
        pos += 1;
        if (scid_len > MAX_CID_LEN or pos + scid_len > buf.len) return null;
        const scid = buf[pos .. pos + scid_len];
        pos += scid_len;

        if (ptype == .retry) {
            if (buf.len < pos + 16) return null;
            const token = buf[pos .. buf.len - 16];
            return .{
                .pkt_type = .retry,
                .version = version,
                .dcid = dcid,
                .scid = scid,
                .token = token,
                .payload_len = 16,
                .pn_len = 0,
                .truncated_pn = 0,
                .full_pn = 0,
                .key_phase = 0,
                .spin_bit = 0,
                .total_consumed = buf.len,
            };
        }

        var token: []const u8 = &.{};
        if (ptype == .initial) {
            const tok_vi = decodeVarInt(buf[pos..]) orelse return null;
            pos += tok_vi.consumed;
            const tlen: usize = @intCast(tok_vi.value);
            if (pos + tlen > buf.len) return null;
            token = buf[pos .. pos + tlen];
            pos += tlen;
        }

        const plen_vi = decodeVarInt(buf[pos..]) orelse return null;
        pos += plen_vi.consumed;
        const payload_len = plen_vi.value;

        const pn_len: u8 = (first & 0x03) + 1;
        if (pos + pn_len > buf.len or payload_len < pn_len) return null;

        var trunc_pn: u32 = 0;
        for (0..pn_len) |j| {
            trunc_pn = (trunc_pn << 8) | buf[pos + j];
        }
        pos += pn_len;

        const space_idx: usize = switch (ptype) {
            .initial => 0,
            .handshake => 1,
            .zero_rtt => 2,
            else => 0,
        };

        var full_pn: u64 = trunc_pn;
        if (cids.lookup(dcid)) |slot| {
            const entry = &cids.entries[slot];
            full_pn = decodePacketNumber(entry.largest_pn[space_idx], trunc_pn, @intCast(@as(u16, pn_len) * 8));
            if (full_pn > entry.largest_pn[space_idx]) {
                entry.largest_pn[space_idx] = full_pn;
            }
            entry.rx_packets += 1;
        }

        const total = pos + @as(usize, @intCast(payload_len)) - pn_len;
        if (total > buf.len) return null;

        return .{
            .pkt_type = ptype,
            .version = version,
            .dcid = dcid,
            .scid = scid,
            .token = token,
            .payload_len = payload_len,
            .pn_len = pn_len,
            .truncated_pn = trunc_pn,
            .full_pn = full_pn,
            .key_phase = 0,
            .spin_bit = 0,
            .total_consumed = total,
        };
    } else {
        // 1-RTT Short Header
        if (buf.len < 1 + short_dcid_len + 1) return null;
        const spin: u1 = @intCast((first >> 5) & 1);
        const kp: u1 = @intCast((first >> 2) & 1);
        const pn_len: u8 = (first & 0x03) + 1;
        var pos: usize = 1;
        const dcid = buf[pos .. pos + short_dcid_len];
        pos += short_dcid_len;
        if (pos + pn_len > buf.len) return null;

        var trunc_pn: u32 = 0;
        for (0..pn_len) |j| {
            trunc_pn = (trunc_pn << 8) | buf[pos + j];
        }
        pos += pn_len;

        var full_pn: u64 = trunc_pn;
        if (cids.lookup(dcid)) |slot| {
            const entry = &cids.entries[slot];
            full_pn = decodePacketNumber(entry.largest_pn[2], trunc_pn, @intCast(@as(u16, pn_len) * 8));
            if (full_pn > entry.largest_pn[2]) {
                entry.largest_pn[2] = full_pn;
            }
            entry.key_phase = kp;
            entry.rx_packets += 1;
        }

        return .{
            .pkt_type = .one_rtt,
            .version = QUIC_V1,
            .dcid = dcid,
            .scid = &.{},
            .token = &.{},
            .payload_len = buf.len - pos + pn_len,
            .pn_len = pn_len,
            .truncated_pn = trunc_pn,
            .full_pn = full_pn,
            .key_phase = kp,
            .spin_bit = spin,
            .total_consumed = buf.len,
        };
    }
}
