const std = @import("std");

pub const TPID_8021Q: u16 = 0x8100;
pub const TPID_8021AD: u16 = 0x88A8;

pub const ETHERTYPE_IPV4: u16 = 0x0800;
pub const ETHERTYPE_ARP: u16 = 0x0806;
pub const ETHERTYPE_IPV6: u16 = 0x86DD;
pub const ETHERTYPE_LLDP: u16 = 0x88CC;

pub const VlanTag = struct {
    tpid: u16,
    pcp: u3,
    dei: bool,
    vid: u12,
};

pub const MacKind = enum(u8) {
    unicast = 0,
    multicast = 1,
    broadcast = 2,
};

pub const ParsedFrame = struct {
    dst_mac: [6]u8,
    src_mac: [6]u8,
    dst_kind: MacKind,
    has_stag: bool,
    has_ctag: bool,
    stag: VlanTag,
    ctag: VlanTag,
    ethertype: u16,
    payload_offset: usize,
    payload_len: usize,
    fcs_valid: bool,
};

pub const ParseError = error{
    TooShort,
    InvalidSrcMac,
    InvalidVid,
    BadFcs,
};

fn readU16Be(buf: []const u8, off: usize) u16 {
    return (@as(u16, buf[off]) << 8) | @as(u16, buf[off + 1]);
}

fn readU32Le(buf: []const u8, off: usize) u32 {
    return @as(u32, buf[off]) |
        (@as(u32, buf[off + 1]) << 8) |
        (@as(u32, buf[off + 2]) << 16) |
        (@as(u32, buf[off + 3]) << 24);
}

fn writeU16Be(buf: []u8, off: usize, v: u16) void {
    buf[off] = @truncate(v >> 8);
    buf[off + 1] = @truncate(v & 0xff);
}

fn writeU32Le(buf: []u8, off: usize, v: u32) void {
    buf[off] = @truncate(v & 0xff);
    buf[off + 1] = @truncate((v >> 8) & 0xff);
    buf[off + 2] = @truncate((v >> 16) & 0xff);
    buf[off + 3] = @truncate((v >> 24) & 0xff);
}

pub fn classifyMac(mac: [6]u8) MacKind {
    if (mac[0] == 0xff and mac[1] == 0xff and mac[2] == 0xff and
        mac[3] == 0xff and mac[4] == 0xff and mac[5] == 0xff)
    {
        return .broadcast;
    }
    if ((mac[0] & 0x01) != 0) {
        return .multicast;
    }
    return .unicast;
}

pub fn decodeTag(tpid: u16, tci: u16) VlanTag {
    return .{
        .tpid = tpid,
        .pcp = @truncate((tci >> 13) & 0x7),
        .dei = ((tci >> 12) & 0x1) != 0,
        .vid = @truncate(tci & 0x0fff),
    };
}

pub fn encodeTag(tag: VlanTag) u16 {
    return (@as(u16, tag.pcp) << 13) |
        (@as(u16, @intFromBool(tag.dei)) << 12) |
        @as(u16, tag.vid);
}

pub fn parseFrame(wire: []const u8, verify_fcs: bool) ParseError!ParsedFrame {
    const min_len: usize = if (verify_fcs) 18 else 14;
    if (wire.len < min_len) return ParseError.TooShort;

    const frame_end = if (verify_fcs) wire.len - 4 else wire.len;
    if (verify_fcs) {
        const expected_fcs = readU32Le(wire, frame_end);
        const actual_fcs = std.hash.Crc32.hash(wire[0..frame_end]);
        if (actual_fcs != expected_fcs) return ParseError.BadFcs;
    }

    var dst: [6]u8 = undefined;
    var src: [6]u8 = undefined;
    @memcpy(&dst, wire[0..6]);
    @memcpy(&src, wire[6..12]);

    // Source MAC cannot be broadcast/multicast in IEEE 802.3
    if ((src[0] & 0x01) != 0) return ParseError.InvalidSrcMac;

    var off: usize = 12;
    var etype = readU16Be(wire, off);
    off += 2;

    var has_stag = false;
    var has_ctag = false;
    var stag = VlanTag{ .tpid = 0, .pcp = 0, .dei = false, .vid = 0 };
    var ctag = VlanTag{ .tpid = 0, .pcp = 0, .dei = false, .vid = 0 };

    if (etype == TPID_8021AD) {
        if (off + 4 > frame_end) return ParseError.TooShort;
        const tci = readU16Be(wire, off);
        stag = decodeTag(TPID_8021AD, tci);
        if (stag.vid == 0x0fff) return ParseError.InvalidVid;
        has_stag = true;
        off += 2;
        etype = readU16Be(wire, off);
        off += 2;
    }

    if (etype == TPID_8021Q) {
        if (off + 4 > frame_end) return ParseError.TooShort;
        const tci = readU16Be(wire, off);
        ctag = decodeTag(TPID_8021Q, tci);
        if (ctag.vid == 0x0fff) return ParseError.InvalidVid;
        has_ctag = true;
        off += 2;
        etype = readU16Be(wire, off);
        off += 2;
    }

    return .{
        .dst_mac = dst,
        .src_mac = src,
        .dst_kind = classifyMac(dst),
        .has_stag = has_stag,
        .has_ctag = has_ctag,
        .stag = stag,
        .ctag = ctag,
        .ethertype = etype,
        .payload_offset = off,
        .payload_len = frame_end - off,
        .fcs_valid = verify_fcs,
    };
}

pub fn buildFrame(
    out: []u8,
    dst: [6]u8,
    src: [6]u8,
    stag: ?VlanTag,
    ctag: ?VlanTag,
    ethertype: u16,
    payload: []const u8,
    append_fcs: bool,
) usize {
    var pos: usize = 0;
    @memcpy(out[0..6], &dst);
    @memcpy(out[6..12], &src);
    pos = 12;

    if (stag) |s| {
        writeU16Be(out, pos, TPID_8021AD);
        writeU16Be(out, pos + 2, encodeTag(s));
        pos += 4;
    }
    if (ctag) |c| {
        writeU16Be(out, pos, TPID_8021Q);
        writeU16Be(out, pos + 2, encodeTag(c));
        pos += 4;
    }

    writeU16Be(out, pos, ethertype);
    pos += 2;

    @memcpy(out[pos .. pos + payload.len], payload);
    pos += payload.len;

    if (append_fcs) {
        const fcs = std.hash.Crc32.hash(out[0..pos]);
        writeU32Le(out, pos, fcs);
        pos += 4;
    }
    return pos;
}
