module oxm_parser;

import of13_types;

extern (C) @nogc nothrow:

ushort readU16BE(const(ubyte)* p) {
    return cast(ushort)((cast(uint)p[0] << 8) | cast(uint)p[1]);
}

uint readU32BE(const(ubyte)* p) {
    return (cast(uint)p[0] << 24) |
           (cast(uint)p[1] << 16) |
           (cast(uint)p[2] << 8)  |
            cast(uint)p[3];
}

ulong readU48BE(const(ubyte)* p) {
    return (cast(ulong)p[0] << 40) |
           (cast(ulong)p[1] << 32) |
           (cast(ulong)p[2] << 24) |
           (cast(ulong)p[3] << 16) |
           (cast(ulong)p[4] << 8)  |
            cast(ulong)p[5];
}

ulong readU64BE(const(ubyte)* p) {
    return (cast(ulong)readU32BE(p) << 32) | cast(ulong)readU32BE(p + 4);
}

private size_t align8(size_t n) {
    return (n + 7u) & ~7u;
}

private bool parseOxmMatch(const(ubyte)* buf, size_t oxmBytes, MatchSpec* m) {
    size_t pos = 0;
    while (pos + 4 <= oxmBytes) {
        uint hdr = readU32BE(buf + pos);
        pos += 4;
        ushort oxmClass = cast(ushort)((hdr >> 16) & 0xFFFF);
        ubyte field = cast(ubyte)((hdr >> 9) & 0x7F);
        bool hasMask = ((hdr >> 8) & 0x01) != 0;
        ubyte len = cast(ubyte)(hdr & 0xFF);
        if (pos + len > oxmBytes) return false;

        if (oxmClass == OFPXMC_OPENFLOW_BASIC) {
            const(ubyte)* vp = buf + pos;
            size_t vlen = hasMask ? (len / 2) : len;
            const(ubyte)* mp = hasMask ? (vp + vlen) : null;

            switch (field) {
                case OFPXMT_OFB_IN_PORT:
                    if (vlen >= 4) {
                        m.mask_bits |= MATCH_IN_PORT;
                        m.in_port = readU32BE(vp);
                    }
                    break;
                case OFPXMT_OFB_METADATA:
                    if (vlen >= 8) {
                        m.mask_bits |= MATCH_METADATA;
                        m.metadata = readU64BE(vp);
                        m.metadata_mask = hasMask ? readU64BE(mp) : 0xFFFFFFFFFFFFFFFFUL;
                    }
                    break;
                case OFPXMT_OFB_TUNNEL_ID:
                    if (vlen >= 8) {
                        m.mask_bits |= MATCH_TUNNEL_ID;
                        m.tunnel_id = readU64BE(vp);
                        m.tunnel_id_mask = hasMask ? readU64BE(mp) : 0xFFFFFFFFFFFFFFFFUL;
                    }
                    break;
                case OFPXMT_OFB_ETH_DST:
                    if (vlen >= 6) {
                        m.mask_bits |= MATCH_ETH_DST;
                        m.eth_dst = readU48BE(vp);
                        m.eth_dst_mask = hasMask ? readU48BE(mp) : 0xFFFFFFFFFFFFUL;
                    }
                    break;
                case OFPXMT_OFB_ETH_SRC:
                    if (vlen >= 6) {
                        m.mask_bits |= MATCH_ETH_SRC;
                        m.eth_src = readU48BE(vp);
                        m.eth_src_mask = hasMask ? readU48BE(mp) : 0xFFFFFFFFFFFFUL;
                    }
                    break;
                case OFPXMT_OFB_ETH_TYPE:
                    if (vlen >= 2) {
                        m.mask_bits |= MATCH_ETH_TYPE;
                        m.eth_type = readU16BE(vp);
                    }
                    break;
                case OFPXMT_OFB_VLAN_VID:
                    if (vlen >= 2) {
                        m.mask_bits |= MATCH_VLAN_VID;
                        m.vlan_vid = readU16BE(vp);
                        m.vlan_vid_mask = hasMask ? readU16BE(mp) : 0x1FFF;
                    }
                    break;
                case OFPXMT_OFB_VLAN_PCP:
                    if (vlen >= 1) {
                        m.mask_bits |= MATCH_VLAN_PCP;
                        m.vlan_pcp = vp[0] & 0x07;
                    }
                    break;
                case OFPXMT_OFB_IP_DSCP:
                    if (vlen >= 1) {
                        m.mask_bits |= MATCH_IP_DSCP;
                        m.ip_dscp = vp[0] & 0x3F;
                    }
                    break;
                case OFPXMT_OFB_IP_PROTO:
                    if (vlen >= 1) {
                        m.mask_bits |= MATCH_IP_PROTO;
                        m.ip_proto = vp[0];
                    }
                    break;
                case OFPXMT_OFB_IPV4_SRC:
                    if (vlen >= 4) {
                        m.mask_bits |= MATCH_IPV4_SRC;
                        m.ipv4_src = readU32BE(vp);
                        m.ipv4_src_mask = hasMask ? readU32BE(mp) : 0xFFFFFFFFu;
                    }
                    break;
                case OFPXMT_OFB_IPV4_DST:
                    if (vlen >= 4) {
                        m.mask_bits |= MATCH_IPV4_DST;
                        m.ipv4_dst = readU32BE(vp);
                        m.ipv4_dst_mask = hasMask ? readU32BE(mp) : 0xFFFFFFFFu;
                    }
                    break;
                case OFPXMT_OFB_TCP_SRC:
                    if (vlen >= 2) { m.mask_bits |= MATCH_TCP_SRC; m.tcp_src = readU16BE(vp); }
                    break;
                case OFPXMT_OFB_TCP_DST:
                    if (vlen >= 2) { m.mask_bits |= MATCH_TCP_DST; m.tcp_dst = readU16BE(vp); }
                    break;
                case OFPXMT_OFB_UDP_SRC:
                    if (vlen >= 2) { m.mask_bits |= MATCH_UDP_SRC; m.udp_src = readU16BE(vp); }
                    break;
                case OFPXMT_OFB_UDP_DST:
                    if (vlen >= 2) { m.mask_bits |= MATCH_UDP_DST; m.udp_dst = readU16BE(vp); }
                    break;
                case OFPXMT_OFB_MPLS_LABEL:
                    if (vlen >= 4) { m.mask_bits |= MATCH_MPLS_LABEL; m.mpls_label = readU32BE(vp) & 0xFFFFFu; }
                    break;
                default:
                    break;
            }
        }
        pos += len;
    }
    return true;
}

private void parseActionList(const(ubyte)* buf, size_t totalBytes, ActionList* list) {
    size_t pos = 0;
    while (pos + 8 <= totalBytes && list.count < MAX_ACTIONS_LIST) {
        ushort atype = readU16BE(buf + pos);
        ushort alen = readU16BE(buf + pos + 2);
        if (alen < 8 || pos + alen > totalBytes) break;

        OfAction* act = &list.items[list.count];
        memset(act, 0, OfAction.sizeof);
        act.type = atype;

        switch (atype) {
            case OFPAT_OUTPUT:
                act.arg = readU32BE(buf + pos + 4);
                break;
            case OFPAT_PUSH_VLAN:
            case OFPAT_POP_MPLS:
            case OFPAT_PUSH_MPLS:
                act.arg = readU16BE(buf + pos + 4);
                break;
            case OFPAT_SET_QUEUE:
            case OFPAT_GROUP:
                act.arg = readU32BE(buf + pos + 4);
                break;
            case OFPAT_SET_NW_TTL:
                act.arg = buf[pos + 4];
                break;
            case OFPAT_SET_FIELD:
                if (alen >= 10) {
                    uint oxmHdr = readU32BE(buf + pos + 4);
                    ubyte fld = cast(ubyte)((oxmHdr >> 9) & 0x7F);
                    ubyte flen = cast(ubyte)(oxmHdr & 0xFF);
                    act.oxm_field = fld;
                    const(ubyte)* fvp = buf + pos + 8;
                    if (pos + 8 + flen <= pos + alen) {
                        if (fld == OFPXMT_OFB_ETH_DST && flen >= 6) act.arg64 = readU48BE(fvp);
                        else if (fld == OFPXMT_OFB_IPV4_SRC && flen >= 4) act.arg = readU32BE(fvp);
                        else if (fld == OFPXMT_OFB_VLAN_VID && flen >= 2) act.arg = readU16BE(fvp);
                        else if (fld == OFPXMT_OFB_IP_DSCP && flen >= 1) act.arg = fvp[0];
                    }
                }
                break;
            default:
                break;
        }
        list.count++;
        pos += alen;
    }
}

bool applyFlowModWire(OfSwitch* sw, const(ubyte)* msg, size_t msgLen) {
    // Minimum OpenFlow 1.3 flow_mod: ofp_header(8) + body(40) + ofp_match(8) = 56
    if (msgLen < 56) return false;
    ubyte ver = msg[0];
    ubyte mtype = msg[1];
    ushort totalLen = readU16BE(msg + 2);
    if (ver != OFP_VERSION || mtype != OFPT_FLOW_MOD || totalLen > msgLen) return false;

    ulong cookie = readU64BE(msg + 8);
    ubyte tableId = msg[24];
    ubyte command = msg[25];
    // Signed priority adjustment check (exercises sign-ext)
    short rawPrio = cast(short)readU16BE(msg + 30);
    ushort priority = cast(ushort)(rawPrio < 0 ? 0 : rawPrio);

    if (tableId >= NUM_TABLES) return false;

    // Match header starts at offset 48
    ushort matchType = readU16BE(msg + 48);
    ushort matchLen = readU16BE(msg + 50);
    if (matchType != OFPMT_OXM || matchLen < 4 || 48 + matchLen > totalLen) return false;

    FlowEntry fe;
    memset(&fe, 0, FlowEntry.sizeof);
    fe.active = true;
    fe.table_id = tableId;
    fe.priority = priority;
    fe.cookie = cookie;
    fe.goto_table = 0xFF;

    if (!parseOxmMatch(msg + 52, matchLen - 4, &fe.match)) return false;

    size_t instOff = 48 + align8(matchLen);
    while (instOff + 4 <= totalLen) {
        ushort itype = readU16BE(msg + instOff);
        ushort ilen = readU16BE(msg + instOff + 2);
        if (ilen < 4 || instOff + ilen > totalLen) return false;

        switch (itype) {
            case OFPIT_GOTO_TABLE:
                if (ilen >= 8) fe.goto_table = msg[instOff + 4];
                break;
            case OFPIT_WRITE_METADATA:
                if (ilen >= 24) {
                    fe.has_write_meta = true;
                    fe.write_meta_val = readU64BE(msg + instOff + 8);
                    fe.write_meta_mask = readU64BE(msg + instOff + 16);
                }
                break;
            case OFPIT_WRITE_ACTIONS:
                if (ilen > 8) parseActionList(msg + instOff + 8, ilen - 8, &fe.write_actions);
                break;
            case OFPIT_APPLY_ACTIONS:
                if (ilen > 8) parseActionList(msg + instOff + 8, ilen - 8, &fe.apply_actions);
                break;
            case OFPIT_CLEAR_ACTIONS:
                fe.clear_actions = true;
                break;
            case OFPIT_METER:
                if (ilen >= 8) fe.meter_id = readU32BE(msg + instOff + 4);
                break;
            default:
                break;
        }
        instOff += ilen;
    }

    FlowTable* tbl = &sw.tables[tableId];
    sw.flow_mods_applied++;

    if (command == OFPFC_DELETE) {
        uint w = 0;
        for (uint i = 0; i < tbl.count; i++) {
            bool same = (tbl.entries[i].cookie == cookie) &&
                        (tbl.entries[i].match.mask_bits == fe.match.mask_bits);
            if (!same) {
                if (w != i) memcpy(&tbl.entries[w], &tbl.entries[i], FlowEntry.sizeof);
                w++;
            }
        }
        tbl.count = w;
        return true;
    }

    if (command == OFPFC_MODIFY) {
        for (uint i = 0; i < tbl.count; i++) {
            if (tbl.entries[i].priority == priority &&
                memcmp_match(&tbl.entries[i].match, &fe.match)) {
                tbl.entries[i].apply_actions = fe.apply_actions;
                tbl.entries[i].write_actions = fe.write_actions;
                tbl.entries[i].goto_table = fe.goto_table;
                tbl.entries[i].meter_id = fe.meter_id;
                return true;
            }
        }
    }

    // OFPFC_ADD: insert in descending priority order using bulk-memory memmove
    if (tbl.count >= MAX_FLOWS_PER_TBL) return false;
    uint pos = 0;
    while (pos < tbl.count && tbl.entries[pos].priority >= priority) {
        pos++;
    }
    if (pos < tbl.count) {
        memmove(&tbl.entries[pos + 1], &tbl.entries[pos],
                (tbl.count - pos) * FlowEntry.sizeof);
    }
    memcpy(&tbl.entries[pos], &fe, FlowEntry.sizeof);
    tbl.count++;
    return true;
}

private bool memcmp_match(const(MatchSpec)* a, const(MatchSpec)* b) {
    return a.mask_bits == b.mask_bits &&
           a.in_port == b.in_port &&
           a.eth_type == b.eth_type &&
           a.ipv4_dst == b.ipv4_dst &&
           a.ipv4_dst_mask == b.ipv4_dst_mask &&
           a.vlan_vid == b.vlan_vid;
}
