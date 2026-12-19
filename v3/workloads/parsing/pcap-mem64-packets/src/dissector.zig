const std = @import("std");

pub extern "pkt_slab" fn idx_reset() void;
pub extern "pkt_slab" fn idx_write_entry(
    slot: u64,
    off64: u64,
    cap_len: u32,
    proto_packed: u32,
    flow_hash: u64,
    ts_ns: u64,
) void;
pub extern "pkt_slab" fn idx_read_offset(slot: u64) u64;
pub extern "pkt_slab" fn idx_digest(count: u64) u64;

pub const L3Proto = enum(u8) {
    unknown = 0,
    ipv4 = 1,
    ipv6 = 2,
    arp = 3,
};

pub const L4Proto = enum(u8) {
    none = 0,
    tcp = 6,
    udp = 17,
    icmp = 1,
    icmpv6 = 58,
};

pub const PacketSlice = struct {
    stream_offset: u64,
    ts_ns: u64,
    cap_len: u32,
    orig_len: u32,
    l2_offset: u16,
    vlan_count: u8,
    outer_vid: u16,
    inner_vid: u16,
    ethertype: u16,
    l3_proto: L3Proto,
    l3_offset: u16,
    ipv4_csum_ok: bool,
    ttl_or_hl: u8,
    l4_proto: L4Proto,
    l4_offset: u16,
    src_port: u16,
    dst_port: u16,
    tcp_flags: u8,
    tcp_mss: u16,
    tcp_wscale: u8,
    payload_offset: u16,
    payload_len: u16,
    flow_hash: u64,
};

pub const DissectSummary = struct {
    packets_parsed: u64,
    ipv4_count: u64,
    ipv6_count: u64,
    vlan_packets: u64,
    tcp_count: u64,
    udp_count: u64,
    bad_ipv4_csums: u64,
    total_payload_bytes: u64,
    digest: u64,
};

fn readU16BE(b: []const u8, off: usize) u16 {
    return (@as(u16, b[off]) << 8) | @as(u16, b[off + 1]);
}

fn readU32Order(b: []const u8, off: usize, big_endian: bool) u32 {
    if (big_endian) {
        return (@as(u32, b[off]) << 24) |
            (@as(u32, b[off + 1]) << 16) |
            (@as(u32, b[off + 2]) << 8) |
            @as(u32, b[off + 3]);
    } else {
        return @as(u32, b[off]) |
            (@as(u32, b[off + 1]) << 8) |
            (@as(u32, b[off + 2]) << 16) |
            (@as(u32, b[off + 3]) << 24);
    }
}

pub fn ipv4Checksum(hdr: []const u8) u16 {
    var sum: u32 = 0;
    var i: usize = 0;
    while (i + 1 < hdr.len) : (i += 2) {
        sum += (@as(u32, hdr[i]) << 8) | @as(u32, hdr[i + 1]);
    }
    if (i < hdr.len) {
        sum += @as(u32, hdr[i]) << 8;
    }
    while ((sum >> 16) != 0) {
        sum = (sum & 0xFFFF) + (sum >> 16);
    }
    return @truncate(~sum);
}

pub fn dissectFrame(frame: []const u8, stream_offset: u64, ts_ns: u64, orig_len: u32) PacketSlice {
    var sl = PacketSlice{
        .stream_offset = stream_offset,
        .ts_ns = ts_ns,
        .cap_len = @intCast(frame.len),
        .orig_len = orig_len,
        .l2_offset = 0,
        .vlan_count = 0,
        .outer_vid = 0,
        .inner_vid = 0,
        .ethertype = 0,
        .l3_proto = .unknown,
        .l3_offset = 0,
        .ipv4_csum_ok = true,
        .ttl_or_hl = 0,
        .l4_proto = .none,
        .l4_offset = 0,
        .src_port = 0,
        .dst_port = 0,
        .tcp_flags = 0,
        .tcp_mss = 0,
        .tcp_wscale = 0,
        .payload_offset = 0,
        .payload_len = 0,
        .flow_hash = 0,
    };

    if (frame.len < 14) return sl;

    var pos: usize = 12;
    var etype = readU16BE(frame, pos);
    pos += 2;

    // 802.1Q / 802.1ad VLAN tag stack (up to 2 tags)
    while ((etype == 0x8100 or etype == 0x88A8) and pos + 4 <= frame.len and sl.vlan_count < 2) {
        const tci = readU16BE(frame, pos);
        const vid = tci & 0x0FFF;
        if (sl.vlan_count == 0) sl.outer_vid = vid else sl.inner_vid = vid;
        sl.vlan_count += 1;
        etype = readU16BE(frame, pos + 2);
        pos += 4;
    }

    sl.ethertype = etype;
    sl.l3_offset = @intCast(pos);

    var fh = std.hash.XxHash64.init(0xF10E_571C);
    var l4_raw_proto: u8 = 0;

    if (etype == 0x0800 and pos + 20 <= frame.len) {
        sl.l3_proto = .ipv4;
        const ihl: usize = @as(usize, frame[pos] & 0x0F) * 4;
        if (ihl >= 20 and pos + ihl <= frame.len) {
            sl.ipv4_csum_ok = (ipv4Checksum(frame[pos .. pos + ihl]) == 0);
            sl.ttl_or_hl = frame[pos + 8];
            l4_raw_proto = frame[pos + 9];
            fh.update(frame[pos + 12 .. pos + 20]); // src IP + dst IP
            pos += ihl;
        }
    } else if (etype == 0x86DD and pos + 40 <= frame.len) {
        sl.l3_proto = .ipv6;
        var next_hdr = frame[pos + 6];
        sl.ttl_or_hl = frame[pos + 7];
        fh.update(frame[pos + 8 .. pos + 40]); // src IPv6 + dst IPv6
        pos += 40;
        // Walk IPv6 extension headers (Hop-by-Hop=0, Routing=43, Fragment=44, DestOpts=60)
        var ext_steps: u8 = 0;
        while (ext_steps < 4 and (next_hdr == 0 or next_hdr == 43 or next_hdr == 44 or next_hdr == 60)) : (ext_steps += 1) {
            if (pos + 8 > frame.len) break;
            const nh = frame[pos];
            const hdr_len: usize = if (next_hdr == 44) 8 else (@as(usize, frame[pos + 1]) + 1) * 8;
            if (pos + hdr_len > frame.len) break;
            next_hdr = nh;
            pos += hdr_len;
        }
        l4_raw_proto = next_hdr;
    } else if (etype == 0x0806) {
        sl.l3_proto = .arp;
        sl.payload_offset = @intCast(pos);
        sl.payload_len = @intCast(frame.len - pos);
        sl.flow_hash = fh.final();
        return sl;
    }

    sl.l4_offset = @intCast(pos);

    if (l4_raw_proto == 6 and pos + 20 <= frame.len) {
        sl.l4_proto = .tcp;
        sl.src_port = readU16BE(frame, pos);
        sl.dst_port = readU16BE(frame, pos + 2);
        const data_off: usize = @as(usize, frame[pos + 12] >> 4) * 4;
        sl.tcp_flags = frame[pos + 13];
        fh.update(frame[pos .. pos + 4]); // src/dst ports

        // Parse TCP options (MSS=2, WScale=3)
        if (data_off > 20 and pos + data_off <= frame.len) {
            var opt: usize = pos + 20;
            const opt_end = pos + data_off;
            while (opt < opt_end) {
                const kind = frame[opt];
                if (kind == 0) break;
                if (kind == 1) {
                    opt += 1;
                    continue;
                }
                if (opt + 1 >= opt_end) break;
                const olen = frame[opt + 1];
                if (olen < 2 or opt + olen > opt_end) break;
                if (kind == 2 and olen == 4) {
                    sl.tcp_mss = readU16BE(frame, opt + 2);
                } else if (kind == 3 and olen == 3) {
                    sl.tcp_wscale = frame[opt + 2];
                }
                opt += olen;
            }
        }
        const tcp_hdr_len = if (data_off >= 20 and pos + data_off <= frame.len) data_off else 20;
        sl.payload_offset = @intCast(pos + tcp_hdr_len);
        sl.payload_len = @intCast(frame.len - (pos + tcp_hdr_len));
    } else if (l4_raw_proto == 17 and pos + 8 <= frame.len) {
        sl.l4_proto = .udp;
        sl.src_port = readU16BE(frame, pos);
        sl.dst_port = readU16BE(frame, pos + 2);
        fh.update(frame[pos .. pos + 4]);
        sl.payload_offset = @intCast(pos + 8);
        sl.payload_len = @intCast(frame.len - (pos + 8));
    } else if (l4_raw_proto == 1) {
        sl.l4_proto = .icmp;
        sl.payload_offset = @intCast(pos);
        sl.payload_len = @intCast(frame.len - pos);
    } else if (l4_raw_proto == 58) {
        sl.l4_proto = .icmpv6;
        sl.payload_offset = @intCast(pos);
        sl.payload_len = @intCast(frame.len - pos);
    }

    sl.flow_hash = fh.final() ^ @as(u64, l4_raw_proto);
    return sl;
}

fn recordSlice(sl: *const PacketSlice, slot: *u64, sum: *DissectSummary, hasher: *std.hash.XxHash64) void {
    const packed_proto: u32 = (@as(u32, sl.vlan_count) << 16) |
        (@as(u32, @intFromEnum(sl.l3_proto)) << 8) |
        @as(u32, @intFromEnum(sl.l4_proto));
    if (slot.* < 16384) {
        idx_write_entry(slot.*, sl.stream_offset, sl.cap_len, packed_proto, sl.flow_hash, sl.ts_ns);
    }
    slot.* += 1;
    sum.packets_parsed += 1;
    if (sl.vlan_count > 0) sum.vlan_packets += 1;
    switch (sl.l3_proto) {
        .ipv4 => {
            sum.ipv4_count += 1;
            if (!sl.ipv4_csum_ok) sum.bad_ipv4_csums += 1;
        },
        .ipv6 => sum.ipv6_count += 1,
        else => {},
    }
    switch (sl.l4_proto) {
        .tcp => sum.tcp_count += 1,
        .udp => sum.udp_count += 1,
        else => {},
    }
    sum.total_payload_bytes += sl.payload_len;

    hasher.update(std.mem.asBytes(&sl.stream_offset));
    hasher.update(std.mem.asBytes(&sl.ethertype));
    hasher.update(std.mem.asBytes(&sl.outer_vid));
    hasher.update(std.mem.asBytes(&sl.inner_vid));
    hasher.update(std.mem.asBytes(&sl.src_port));
    hasher.update(std.mem.asBytes(&sl.dst_port));
    hasher.update(std.mem.asBytes(&sl.tcp_mss));
    hasher.update(std.mem.asBytes(&sl.flow_hash));
}

pub fn parsePcapStream(
    data: []const u8,
    virtual_base: u64,
    slot: *u64,
    sum: *DissectSummary,
    hasher: *std.hash.XxHash64,
) void {
    if (data.len < 24) return;
    const magic = readU32Order(data, 0, false);
    var big_endian = false;
    var ns_res = false;
    if (magic == 0xA1B2C3D4) {
        big_endian = false;
    } else if (magic == 0xD4C3B2A1) {
        big_endian = true;
    } else if (magic == 0xA1B23C4D) {
        big_endian = false;
        ns_res = true;
    } else {
        return;
    }

    var pos: usize = 24;
    while (pos + 16 <= data.len) {
        const ts_sec: u64 = readU32Order(data, pos, big_endian);
        const ts_sub: u64 = readU32Order(data, pos + 4, big_endian);
        const incl_len: usize = readU32Order(data, pos + 8, big_endian);
        const orig_len: u32 = readU32Order(data, pos + 12, big_endian);
        pos += 16;
        if (pos + incl_len > data.len) break;
        const ts_ns = ts_sec * 1_000_000_000 + if (ns_res) ts_sub else ts_sub * 1000;
        const sl = dissectFrame(data[pos .. pos + incl_len], virtual_base + @as(u64, pos), ts_ns, orig_len);
        recordSlice(&sl, slot, sum, hasher);
        pos += incl_len;
    }
}

pub fn parsePcapngStream(
    data: []const u8,
    virtual_base: u64,
    slot: *u64,
    sum: *DissectSummary,
    hasher: *std.hash.XxHash64,
) void {
    var pos: usize = 0;
    var big_endian = false;
    while (pos + 12 <= data.len) {
        const block_type = readU32Order(data, pos, big_endian);
        if (block_type == 0x0A0D0D0A and pos + 28 <= data.len) {
            const bom = readU32Order(data, pos + 8, false);
            big_endian = (bom == 0x4D3C2B1A);
        }
        const total_len: usize = readU32Order(data, pos + 4, big_endian);
        if (total_len < 12 or pos + total_len > data.len) break;

        if (block_type == 0x00000006 and total_len >= 32) {
            // Enhanced Packet Block
            const ts_hi: u64 = readU32Order(data, pos + 12, big_endian);
            const ts_lo: u64 = readU32Order(data, pos + 16, big_endian);
            const cap_len: usize = readU32Order(data, pos + 20, big_endian);
            const orig_len: u32 = readU32Order(data, pos + 24, big_endian);
            const pkt_off = pos + 28;
            if (pkt_off + cap_len + 4 <= pos + total_len) {
                const ts_ns = (ts_hi << 32) | ts_lo;
                const sl = dissectFrame(
                    data[pkt_off .. pkt_off + cap_len],
                    virtual_base + @as(u64, pkt_off),
                    ts_ns,
                    orig_len,
                );
                recordSlice(&sl, slot, sum, hasher);
            }
        }
        pos += total_len;
    }
}
