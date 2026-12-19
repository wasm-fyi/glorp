const std = @import("std");
const pfx = @import("prefix.zig");
const rpki = @import("rpki_trie.zig");
const rib_mod = @import("rib.zig");

pub const SplitMix64 = struct {
    state: u64,

    pub fn init(seed: u64) SplitMix64 {
        return .{ .state = seed };
    }

    pub fn next(self: *SplitMix64) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }
};

pub const VrpRecord4 = struct {
    prefix: pfx.Prefix4,
    asn: u32,
    max_len: u8,
};

pub const VrpRecord6 = struct {
    prefix: pfx.Prefix6,
    asn: u32,
    max_len: u8,
};

const RIR_V4_SLASH8 = [_]u8{
    1, 8, 12, 18, 23, 24, 31, 37, 41, 45, 46, 52, 62, 64, 66, 72,
    77, 80, 84, 88, 91, 95, 103, 104, 108, 118, 128, 130, 138, 141, 149, 151,
    162, 167, 172, 176, 185, 192, 193, 194, 195, 198, 200, 202, 203, 208, 209, 212,
};

const RIR_V6_HI16 = [_]u16{
    0x2001, 0x2003, 0x2400, 0x2404, 0x2406, 0x2600, 0x2606, 0x2607,
    0x2620, 0x2800, 0x2804, 0x2a00, 0x2a01, 0x2a02, 0x2a06, 0x2c0f,
};

fn makeAttr(rng: *SplitMix64, peer_id: u8, origin_asn: u32) pfx.BgpPathAttr {
    const r = rng.next();
    const origins = [_]pfx.BgpOrigin{ .igp, .igp, .igp, .egp, .incomplete };
    return .{
        .peer_id = peer_id,
        .origin = origins[@intCast(r % origins.len)],
        .as_path_len = @intCast(2 + ((r >> 8) % 6)),
        .flags = @intCast((r >> 16) & 0xFF),
        .origin_asn = origin_asn,
        .local_pref = 100 + @as(u32, @intCast(((r >> 24) % 5) * 10)),
        .med = @intCast((r >> 32) % 400),
        .router_id = 0xC633_6401 +% @as(u32, peer_id) *% 17 +% @as(u32, @intCast((r >> 48) & 0xF)),
    };
}

pub fn runCarrierSimulation(
    alloc: std.mem.Allocator,
    vrp4: *rpki.VrpRadixTrie(pfx.Prefix4),
    vrp6: *rpki.VrpRadixTrie(pfx.Prefix6),
    rib4: *rib_mod.BgpRibTrie(pfx.Prefix4),
    rib6: *rib_mod.BgpRibTrie(pfx.Prefix6),
) !void {
    var rng = SplitMix64.init(0x6811_b9b0_a4d1_6400);

    const NUM_VRP4: usize = 14000;
    const NUM_VRP6: usize = 8000;
    const recs4 = try alloc.alloc(VrpRecord4, NUM_VRP4);
    const recs6 = try alloc.alloc(VrpRecord6, NUM_VRP6);

    // 1. Populate IPv4 RPKI VRP Radix Trie
    for (0..NUM_VRP4) |i| {
        const r = rng.next();
        const oct0 = RIR_V4_SLASH8[@intCast(r % RIR_V4_SLASH8.len)];
        const raw_ip: u32 = (@as(u32, oct0) << 24) | @as(u32, @intCast((r >> 8) & 0x00FF_FFFF));
        const plen: u8 = @intCast(12 + ((r >> 32) % 13)); // /12 .. /24
        const slack: u8 = @intCast((r >> 40) % 5);
        const max_len: u8 = @min(@as(u8, 24), plen + slack);
        // 4% AS0 unallocated/bogon ROAs per RFC 6483
        const asn: u32 = if ((r >> 48) % 25 == 0) 0 else @intCast(1000 + ((r >> 48) % 64000));
        const p = pfx.Prefix4.make(raw_ip, plen);
        recs4[i] = .{ .prefix = p, .asn = asn, .max_len = max_len };
        _ = vrp4.insertVrp(p, asn, max_len);
    }

    // 2. Populate IPv6 RPKI VRP Radix Trie
    for (0..NUM_VRP6) |i| {
        const r0 = rng.next();
        const r1 = rng.next();
        var raw: [16]u8 = @splat(0);
        const hi16 = RIR_V6_HI16[@intCast(r0 % RIR_V6_HI16.len)];
        std.mem.writeInt(u16, raw[0..2], hi16, .big);
        std.mem.writeInt(u48, raw[2..8], @intCast((r0 >> 8) & 0xFFFF_FFFF_FFFF), .big);
        std.mem.writeInt(u64, raw[8..16], r1, .big);

        const plen: u8 = @intCast(24 + ((r1 >> 16) % 25)); // /24 .. /48
        const slack: u8 = @intCast((r1 >> 24) % 9);
        const max_len: u8 = @min(@as(u8, 48), plen + slack);
        const asn: u32 = if ((r1 >> 32) % 25 == 0) 0 else @intCast(1000 + ((r1 >> 32) % 64000));
        const p = pfx.Prefix6.make(raw, plen);
        recs6[i] = .{ .prefix = p, .asn = asn, .max_len = max_len };
        _ = vrp6.insertVrp(p, asn, max_len);
    }

    // 3. Stream 32,000 IPv4 BGP Adj-RIB-In UPDATEs (valid, not_found, hijacks, maxLen leaks, withdrawals)
    const NUM_BGP4: usize = 32000;
    for (0..NUM_BGP4) |step| {
        const r = rng.next();
        const peer_id: u8 = @intCast(r & 3);
        const mode: u32 = @intCast((r >> 4) % 100);
        const rec = recs4[@intCast((r >> 16) % NUM_VRP4)];

        if (mode < 56) {
            // Valid announcement (exact or more-specific within maxLength)
            const extra: u8 = if (rec.max_len > rec.prefix.len)
                @intCast((r >> 32) % @as(u64, rec.max_len - rec.prefix.len + 1))
            else
                0;
            const sub_len = rec.prefix.len + extra;
            const sub_bits: u32 = @intCast((r >> 40) & 0xFFFF);
            const sub_addr = rec.prefix.addr | (sub_bits & ~pfx.Prefix4.maskFor(rec.prefix.len));
            const route_pfx = pfx.Prefix4.make(sub_addr, sub_len);
            const origin_asn = if (rec.asn == 0) 64512 else rec.asn;
            rib4.announce(route_pfx, makeAttr(&rng, peer_id, origin_asn), vrp4);
        } else if (mode < 78) {
            // Uncovered prefix (typically RPKI NotFound)
            const raw_ip: u32 = (@as(u32, @intCast(11 + ((r >> 12) % 200))) << 24) | @as(u32, @intCast((r >> 24) & 0x00FF_FF00));
            const plen: u8 = @intCast(18 + ((r >> 48) % 7));
            const asn: u32 = @intCast(200000 + ((r >> 32) % 50000));
            rib4.announce(pfx.Prefix4.make(raw_ip, plen), makeAttr(&rng, peer_id, asn), vrp4);
        } else if (mode < 88) {
            // Origin-ASN Hijack (covered by ROA, wrong ASN)
            const rogue_asn: u32 = 65000 +% @as(u32, @intCast((step % 500) + 1));
            rib4.announce(rec.prefix, makeAttr(&rng, peer_id, rogue_asn), vrp4);
        } else if (mode < 95) {
            // Sub-prefix maxLength violation leak
            const leak_len: u8 = @min(@as(u8, 24), rec.max_len + 2);
            const sub_bits: u32 = @intCast((r >> 36) & 0xFFFF);
            const sub_addr = rec.prefix.addr | (sub_bits & ~pfx.Prefix4.maskFor(rec.prefix.len));
            const origin_asn = if (rec.asn == 0) 64513 else rec.asn;
            rib4.announce(pfx.Prefix4.make(sub_addr, leak_len), makeAttr(&rng, peer_id, origin_asn), vrp4);
        } else {
            // Explicit BGP WITHDRAW
            rib4.withdraw(rec.prefix, peer_id);
        }
    }

    // 4. Stream 18,000 IPv6 BGP Adj-RIB-In UPDATEs
    const NUM_BGP6: usize = 18000;
    for (0..NUM_BGP6) |step| {
        const r = rng.next();
        const peer_id: u8 = @intCast(r & 3);
        const mode: u32 = @intCast((r >> 4) % 100);
        const rec = recs6[@intCast((r >> 16) % NUM_VRP6)];

        if (mode < 58) {
            const extra: u8 = if (rec.max_len > rec.prefix.len)
                @intCast((r >> 32) % @as(u64, rec.max_len - rec.prefix.len + 1))
            else
                0;
            const sub_len = rec.prefix.len + extra;
            var raw = rec.prefix.bytes;
            raw[5] ^= @intCast((r >> 40) & 0x0F);
            const route_pfx = pfx.Prefix6.make(raw, sub_len);
            const origin_asn = if (rec.asn == 0) 64514 else rec.asn;
            rib6.announce(route_pfx, makeAttr(&rng, peer_id, origin_asn), vrp6);
        } else if (mode < 80) {
            var raw: [16]u8 = @splat(0);
            std.mem.writeInt(u16, raw[0..2], 0x2a0d, .big);
            std.mem.writeInt(u48, raw[2..8], @intCast((r >> 12) & 0xFFFF_FFFF_FFFF), .big);
            const plen: u8 = @intCast(32 + ((r >> 48) % 17));
            const asn: u32 = @intCast(250000 + ((r >> 28) % 40000));
            rib6.announce(pfx.Prefix6.make(raw, plen), makeAttr(&rng, peer_id, asn), vrp6);
        } else if (mode < 90) {
            const rogue_asn: u32 = 65500 +% @as(u32, @intCast((step % 400) + 1));
            rib6.announce(rec.prefix, makeAttr(&rng, peer_id, rogue_asn), vrp6);
        } else if (mode < 96) {
            const leak_len: u8 = @min(@as(u8, 48), rec.max_len + 4);
            const origin_asn = if (rec.asn == 0) 64515 else rec.asn;
            rib6.announce(pfx.Prefix6.make(rec.prefix.bytes, leak_len), makeAttr(&rng, peer_id, origin_asn), vrp6);
        } else {
            rib6.withdraw(rec.prefix, peer_id);
        }
    }

    // 5. RPKI-to-Router (RTR RFC 8210) Serial Delta Sync + Incremental Subtree RIB Re-Validation
    for (0..900) |d| {
        const rec = recs4[(d * 13) % NUM_VRP4];
        if (d % 3 == 0) {
            _ = vrp4.withdrawVrp(rec.prefix, rec.asn, rec.max_len);
        } else {
            const new_asn: u32 = 65000 +% @as(u32, @intCast((d % 500) + 1));
            _ = vrp4.insertVrp(rec.prefix, new_asn, @min(@as(u8, 24), rec.max_len + 1));
        }
        rib4.revalidateSubtree(rec.prefix, vrp4);
    }

    for (0..600) |d| {
        const rec = recs6[(d * 11) % NUM_VRP6];
        if (d % 3 == 0) {
            _ = vrp6.withdrawVrp(rec.prefix, rec.asn, rec.max_len);
        } else {
            const new_asn: u32 = 65500 +% @as(u32, @intCast((d % 400) + 1));
            _ = vrp6.insertVrp(rec.prefix, new_asn, @min(@as(u8, 48), rec.max_len + 2));
        }
        rib6.revalidateSubtree(rec.prefix, vrp6);
    }
}
