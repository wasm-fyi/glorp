module corpus;

import of13_types;
import oxm_parser;

extern (C) @nogc nothrow:

struct WireWriter {
    ubyte* buf;
    size_t cap;
    size_t pos;
}

private void putU8(WireWriter* w, ubyte v) { if (w.pos < w.cap) w.buf[w.pos++] = v; }
private void putU16BE(WireWriter* w, ushort v) { putU8(w, cast(ubyte)(v >> 8)); putU8(w, cast(ubyte)v); }
private void putU32BE(WireWriter* w, uint v) {
    putU8(w, cast(ubyte)(v >> 24)); putU8(w, cast(ubyte)(v >> 16));
    putU8(w, cast(ubyte)(v >> 8));  putU8(w, cast(ubyte)v);
}
private void putU48BE(WireWriter* w, ulong v) {
    putU8(w, cast(ubyte)(v >> 40)); putU8(w, cast(ubyte)(v >> 32));
    putU8(w, cast(ubyte)(v >> 24)); putU8(w, cast(ubyte)(v >> 16));
    putU8(w, cast(ubyte)(v >> 8));  putU8(w, cast(ubyte)v);
}
private void putU64BE(WireWriter* w, ulong v) {
    putU32BE(w, cast(uint)(v >> 32));
    putU32BE(w, cast(uint)v);
}

private void putOxmU8(WireWriter* w, ubyte field, ubyte val) {
    uint hdr = (cast(uint)OFPXMC_OPENFLOW_BASIC << 16) | (cast(uint)field << 9) | 1u;
    putU32BE(w, hdr);
    putU8(w, val);
}
private void putOxmU16(WireWriter* w, ubyte field, ushort val) {
    uint hdr = (cast(uint)OFPXMC_OPENFLOW_BASIC << 16) | (cast(uint)field << 9) | 2u;
    putU32BE(w, hdr);
    putU16BE(w, val);
}
private void putOxmU16Mask(WireWriter* w, ubyte field, ushort val, ushort mask) {
    uint hdr = (cast(uint)OFPXMC_OPENFLOW_BASIC << 16) | (cast(uint)field << 9) | (1u << 8) | 4u;
    putU32BE(w, hdr);
    putU16BE(w, val);
    putU16BE(w, mask);
}
private void putOxmU32(WireWriter* w, ubyte field, uint val) {
    uint hdr = (cast(uint)OFPXMC_OPENFLOW_BASIC << 16) | (cast(uint)field << 9) | 4u;
    putU32BE(w, hdr);
    putU32BE(w, val);
}
private void putOxmU32Mask(WireWriter* w, ubyte field, uint val, uint mask) {
    uint hdr = (cast(uint)OFPXMC_OPENFLOW_BASIC << 16) | (cast(uint)field << 9) | (1u << 8) | 8u;
    putU32BE(w, hdr);
    putU32BE(w, val);
    putU32BE(w, mask);
}
private void putOxmU64Mask(WireWriter* w, ubyte field, ulong val, ulong mask) {
    uint hdr = (cast(uint)OFPXMC_OPENFLOW_BASIC << 16) | (cast(uint)field << 9) | (1u << 8) | 16u;
    putU32BE(w, hdr);
    putU64BE(w, val);
    putU64BE(w, mask);
}

private size_t beginFlowMod(WireWriter* w, ulong cookie, ubyte tbl, ubyte cmd, ushort prio) {
    size_t start = w.pos;
    putU8(w, OFP_VERSION);
    putU8(w, OFPT_FLOW_MOD);
    putU16BE(w, 0); // patched at end
    putU32BE(w, 1);
    putU64BE(w, cookie);
    putU64BE(w, 0xFFFFFFFFFFFFFFFFUL);
    putU8(w, tbl);
    putU8(w, cmd);
    putU16BE(w, 0);
    putU16BE(w, 0);
    putU16BE(w, prio);
    putU32BE(w, 0xFFFFFFFFu);
    putU32BE(w, OFPP_ANY);
    putU32BE(w, 0xFFFFFFFFu);
    putU16BE(w, 0);
    putU16BE(w, 0);
    return start;
}

private size_t beginMatch(WireWriter* w) {
    size_t off = w.pos;
    putU16BE(w, OFPMT_OXM);
    putU16BE(w, 0);
    return off;
}

private void endMatch(WireWriter* w, size_t off) {
    ushort mlen = cast(ushort)(w.pos - off);
    w.buf[off + 2] = cast(ubyte)(mlen >> 8);
    w.buf[off + 3] = cast(ubyte)mlen;
    size_t pad = ((mlen + 7u) & ~7u) - mlen;
    for (size_t i = 0; i < pad; i++) putU8(w, 0);
}

private void putInstGoto(WireWriter* w, ubyte nextTbl) {
    putU16BE(w, OFPIT_GOTO_TABLE);
    putU16BE(w, 8);
    putU8(w, nextTbl);
    putU8(w, 0); putU16BE(w, 0);
}

private void putInstWriteMeta(WireWriter* w, ulong meta, ulong mask) {
    putU16BE(w, OFPIT_WRITE_METADATA);
    putU16BE(w, 24);
    putU32BE(w, 0);
    putU64BE(w, meta);
    putU64BE(w, mask);
}

private void putInstMeter(WireWriter* w, uint mid) {
    putU16BE(w, OFPIT_METER);
    putU16BE(w, 8);
    putU32BE(w, mid);
}

private void putInstClear(WireWriter* w) {
    putU16BE(w, OFPIT_CLEAR_ACTIONS);
    putU16BE(w, 8);
    putU32BE(w, 0);
}

private size_t beginInstActions(WireWriter* w, ushort itype) {
    size_t off = w.pos;
    putU16BE(w, itype);
    putU16BE(w, 0);
    putU32BE(w, 0);
    return off;
}

private void endInstActions(WireWriter* w, size_t off) {
    ushort len = cast(ushort)(w.pos - off);
    w.buf[off + 2] = cast(ubyte)(len >> 8);
    w.buf[off + 3] = cast(ubyte)len;
}

private void putActOutput(WireWriter* w, uint port) {
    putU16BE(w, OFPAT_OUTPUT); putU16BE(w, 16); putU32BE(w, port); putU16BE(w, 0); putU16BE(w, 0); putU32BE(w, 0);
}
private void putActGroup(WireWriter* w, uint gid) {
    putU16BE(w, OFPAT_GROUP); putU16BE(w, 8); putU32BE(w, gid);
}
private void putActQueue(WireWriter* w, uint qid) {
    putU16BE(w, OFPAT_SET_QUEUE); putU16BE(w, 8); putU32BE(w, qid);
}
private void putActDecTtl(WireWriter* w) {
    putU16BE(w, OFPAT_DEC_NW_TTL); putU16BE(w, 8); putU32BE(w, 0);
}
private void putActPopVlan(WireWriter* w) {
    putU16BE(w, OFPAT_POP_VLAN); putU16BE(w, 8); putU32BE(w, 0);
}
private void putActPushVlan(WireWriter* w, ushort etype) {
    putU16BE(w, OFPAT_PUSH_VLAN); putU16BE(w, 8); putU16BE(w, etype); putU16BE(w, 0);
}
private void putActPushMpls(WireWriter* w, ushort etype) {
    putU16BE(w, OFPAT_PUSH_MPLS); putU16BE(w, 8); putU16BE(w, etype); putU16BE(w, 0);
}
private void putActSetDscp(WireWriter* w, ubyte dscp) {
    putU16BE(w, OFPAT_SET_FIELD); putU16BE(w, 16);
    putOxmU8(w, OFPXMT_OFB_IP_DSCP, dscp);
    putU8(w, 0); putU16BE(w, 0);
    putU32BE(w, 0); // pad to 16
}
private void putActSetEthDst(WireWriter* w, ulong mac) {
    putU16BE(w, OFPAT_SET_FIELD); putU16BE(w, 16);
    uint hdr = (cast(uint)OFPXMC_OPENFLOW_BASIC << 16) | (cast(uint)OFPXMT_OFB_ETH_DST << 9) | 6u;
    putU32BE(w, hdr);
    putU48BE(w, mac);
    putU16BE(w, 0);
}

private void finishAndInstall(OfSwitch* sw, WireWriter* w, size_t start) {
    ushort tot = cast(ushort)(w.pos - start);
    w.buf[start + 2] = cast(ubyte)(tot >> 8);
    w.buf[start + 3] = cast(ubyte)tot;
    applyFlowModWire(sw, w.buf + start, tot);
}

void installSwitchPipeline(OfSwitch* sw, ubyte* scratchWire, size_t wireCap, uint epoch) {
    // Configure 4 ECMP/All/FF Groups
    for (uint g = 0; g < 4; g++) {
        GroupEntry* ge = &sw.groups[g];
        ge.active = true;
        ge.group_id = 100u + g;
        ge.type = (g == 2) ? OFPGT_ALL : ((g == 3) ? OFPGT_FF : OFPGT_SELECT);
        ge.bucket_count = 3;
        for (uint b = 0; b < 3; b++) {
            ge.buckets[b].weight = cast(ushort)(10 + b * 5);
            ge.buckets[b].port_up = !(g == 3 && b == 0);
            ge.buckets[b].actions.count = 2;
            ge.buckets[b].actions.items[0].type = OFPAT_SET_FIELD;
            ge.buckets[b].actions.items[0].oxm_field = OFPXMT_OFB_ETH_DST;
            ge.buckets[b].actions.items[0].arg64 = 0x001122334400UL + (g * 16 + b);
            ge.buckets[b].actions.items[1].type = OFPAT_OUTPUT;
            ge.buckets[b].actions.items[1].arg = 20u + b + g * 4u;
        }
    }

    // Configure 4 QoS Meters
    for (uint m = 0; m < 4; m++) {
        sw.meters[m].active = true;
        sw.meters[m].meter_id = m + 1u;
        sw.meters[m].rate_kbps = 2000u + m * 1500u;
        sw.meters[m].burst_bytes = 8192u;
        sw.meters[m].tokens = 4096;
    }

    WireWriter w = { scratchWire, wireCap, 0 };

    // Table 0: Ingress Port & Tunnel/VLAN Classifier -> Table 1 or Table 2
    for (uint port = 1; port <= 8; port++) {
        size_t s = beginFlowMod(&w, 0x1000 + port, 0, OFPFC_ADD, cast(ushort)(500 + port));
        size_t m = beginMatch(&w);
        putOxmU32(&w, OFPXMT_OFB_IN_PORT, port);
        endMatch(&w, m);
        putInstWriteMeta(&w, (cast(ulong)port << 32) | 0x01UL, 0xFFFFFFFFFFFFFFFFUL);
        putInstGoto(&w, (port <= 4) ? 1 : 2);
        finishAndInstall(sw, &w, s);
    }
    // Table 0 miss -> controller
    {
        size_t s = beginFlowMod(&w, 0x10FF, 0, OFPFC_ADD, 0);
        size_t m = beginMatch(&w);
        endMatch(&w, m);
        size_t ia = beginInstActions(&w, OFPIT_WRITE_ACTIONS);
        putActOutput(&w, OFPP_CONTROLLER);
        endInstActions(&w, ia);
        finishAndInstall(sw, &w, s);
    }

    // Table 1: VLAN Ingress Validation & PCP -> Table 3
    for (uint vid = 10; vid <= 17; vid++) {
        size_t s = beginFlowMod(&w, 0x2000 + vid, 1, OFPFC_ADD, cast(ushort)(400 + vid));
        size_t m = beginMatch(&w);
        putOxmU16Mask(&w, OFPXMT_OFB_VLAN_VID, cast(ushort)(OFPVID_PRESENT | vid), 0x1FFF);
        endMatch(&w, m);
        size_t ia = beginInstActions(&w, OFPIT_APPLY_ACTIONS);
        if ((vid & 1u) != 0u) putActPopVlan(&w);
        endInstActions(&w, ia);
        putInstWriteMeta(&w, cast(ulong)(vid << 8), 0xFF00UL);
        putInstGoto(&w, 3);
        finishAndInstall(sw, &w, s);
    }
    {
        size_t s = beginFlowMod(&w, 0x20FF, 1, OFPFC_ADD, 10);
        size_t m = beginMatch(&w); endMatch(&w, m);
        size_t ia = beginInstActions(&w, OFPIT_APPLY_ACTIONS);
        putActPushVlan(&w, 0x8100);
        endInstActions(&w, ia);
        putInstGoto(&w, 3);
        finishAndInstall(sw, &w, s);
    }

    // Table 2: VXLAN / Tunnel Decap & Tenant Metadata -> Table 3
    for (uint vni = 0; vni < 8; vni++) {
        size_t s = beginFlowMod(&w, 0x3000 + vni, 2, OFPFC_ADD, cast(ushort)(600 + vni));
        size_t m = beginMatch(&w);
        putOxmU64Mask(&w, OFPXMT_OFB_TUNNEL_ID, 5000UL + vni, 0xFFFFFFUL);
        endMatch(&w, m);
        putInstWriteMeta(&w, 0x80000000UL | (cast(ulong)vni << 8), 0x8000FF00UL);
        putInstGoto(&w, 3);
        finishAndInstall(sw, &w, s);
    }
    {
        size_t s = beginFlowMod(&w, 0x30FF, 2, OFPFC_ADD, 5);
        size_t m = beginMatch(&w); endMatch(&w, m);
        putInstGoto(&w, 3);
        finishAndInstall(sw, &w, s);
    }

    // Table 3: L3 Routing / LPM IPv4 Prefixes + MPLS push + Dec TTL -> Table 4
    for (uint r = 0; r < 24; r++) {
        uint net = (10u << 24) | ((20u + r) << 16);
        uint mask = (r < 12) ? 0xFFFF0000u : 0xFFFFFF00u;
        ushort prio = cast(ushort)((r < 12) ? (300 + r) : (700 + r));
        size_t s = beginFlowMod(&w, 0x4000 + r, 3, OFPFC_ADD, prio);
        size_t m = beginMatch(&w);
        putOxmU16(&w, OFPXMT_OFB_ETH_TYPE, 0x0800);
        putOxmU32Mask(&w, OFPXMT_OFB_IPV4_DST, net, mask);
        endMatch(&w, m);
        size_t ia = beginInstActions(&w, OFPIT_APPLY_ACTIONS);
        putActDecTtl(&w);
        if ((r % 5) == 0) putActPushMpls(&w, 0x8847);
        endInstActions(&w, ia);
        size_t wa = beginInstActions(&w, OFPIT_WRITE_ACTIONS);
        putActGroup(&w, 100u + (r % 4u));
        endInstActions(&w, wa);
        putInstGoto(&w, 4);
        finishAndInstall(sw, &w, s);
    }
    {
        size_t s = beginFlowMod(&w, 0x40FF, 3, OFPFC_ADD, 1);
        size_t m = beginMatch(&w); endMatch(&w, m);
        size_t wa = beginInstActions(&w, OFPIT_WRITE_ACTIONS);
        putActOutput(&w, OFPP_FLOOD);
        endInstActions(&w, wa);
        putInstGoto(&w, 4);
        finishAndInstall(sw, &w, s);
    }

    // Table 4: L4 Security ACL (deny Telnet 23 / SMB 445 via Clear-Actions; permit HTTP/HTTPS/QUIC) -> Table 5
    ushort[4] blockedTcp = [23, 445, 135, 3389];
    for (uint i = 0; i < 4; i++) {
        size_t s = beginFlowMod(&w, 0x5000 + i, 4, OFPFC_ADD, cast(ushort)(900 - i));
        size_t m = beginMatch(&w);
        putOxmU16(&w, OFPXMT_OFB_ETH_TYPE, 0x0800);
        putOxmU8(&w, OFPXMT_OFB_IP_PROTO, 6);
        putOxmU16(&w, OFPXMT_OFB_TCP_DST, blockedTcp[i]);
        endMatch(&w, m);
        putInstClear(&w);
        finishAndInstall(sw, &w, s);
    }
    {
        size_t s = beginFlowMod(&w, 0x50FF, 4, OFPFC_ADD, 10);
        size_t m = beginMatch(&w); endMatch(&w, m);
        putInstGoto(&w, 5);
        finishAndInstall(sw, &w, s);
    }

    // Table 5: QoS Meter & DSCP Marking -> Table 6
    for (uint p = 0; p < 4; p++) {
        size_t s = beginFlowMod(&w, 0x6000 + p, 5, OFPFC_ADD, cast(ushort)(500 + p));
        size_t m = beginMatch(&w);
        putOxmU16(&w, OFPXMT_OFB_ETH_TYPE, 0x0800);
        putOxmU8(&w, OFPXMT_OFB_IP_PROTO, (p % 2 == 0) ? 6 : 17);
        endMatch(&w, m);
        putInstMeter(&w, (p % 4u) + 1u);
        size_t wa = beginInstActions(&w, OFPIT_WRITE_ACTIONS);
        putActSetDscp(&w, cast(ubyte)(p == 0 ? 46 : 26));
        putActQueue(&w, p);
        endInstActions(&w, wa);
        putInstGoto(&w, 6);
        finishAndInstall(sw, &w, s);
    }
    {
        size_t s = beginFlowMod(&w, 0x60FF, 5, OFPFC_ADD, 1);
        size_t m = beginMatch(&w); endMatch(&w, m);
        putInstGoto(&w, 6);
        finishAndInstall(sw, &w, s);
    }

    // Table 6: Tenant / Metadata Policy Override -> Table 7
    {
        size_t s = beginFlowMod(&w, 0x7001, 6, OFPFC_ADD, 200);
        size_t m = beginMatch(&w);
        putOxmU64Mask(&w, OFPXMT_OFB_METADATA, 0x80000000UL, 0x80000000UL);
        endMatch(&w, m);
        size_t wa = beginInstActions(&w, OFPIT_WRITE_ACTIONS);
        putActGroup(&w, 100u + (epoch % 4u));
        endInstActions(&w, wa);
        putInstGoto(&w, 7);
        finishAndInstall(sw, &w, s);
    }
    {
        size_t s = beginFlowMod(&w, 0x70FF, 6, OFPFC_ADD, 1);
        size_t m = beginMatch(&w); endMatch(&w, m);
        putInstGoto(&w, 7);
        finishAndInstall(sw, &w, s);
    }

    // Table 7: Egress MAC Rewrite
    {
        size_t s = beginFlowMod(&w, 0x8001, 7, OFPFC_ADD, 100);
        size_t m = beginMatch(&w);
        putOxmU16(&w, OFPXMT_OFB_ETH_TYPE, 0x0800);
        endMatch(&w, m);
        size_t wa = beginInstActions(&w, OFPIT_WRITE_ACTIONS);
        putActSetEthDst(&w, 0xAABBCCDDEE00UL + epoch);
        endInstActions(&w, wa);
        finishAndInstall(sw, &w, s);
    }
}
