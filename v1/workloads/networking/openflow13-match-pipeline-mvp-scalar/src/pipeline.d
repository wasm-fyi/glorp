module pipeline;

import of13_types;

extern (C) @nogc nothrow:

private bool matchFlow(const(MatchSpec)* m, const(PacketCtx)* p) {
    uint bits = m.mask_bits;
    if ((bits & MATCH_IN_PORT) != 0 && p.in_port != m.in_port) return false;
    if ((bits & MATCH_ETH_TYPE) != 0 && p.eth_type != m.eth_type) return false;
    if ((bits & MATCH_VLAN_VID) != 0 && ((p.vlan_vid & m.vlan_vid_mask) != (m.vlan_vid & m.vlan_vid_mask))) return false;
    if ((bits & MATCH_VLAN_PCP) != 0 && p.vlan_pcp != m.vlan_pcp) return false;
    if ((bits & MATCH_METADATA) != 0 && ((p.metadata & m.metadata_mask) != (m.metadata & m.metadata_mask))) return false;
    if ((bits & MATCH_TUNNEL_ID) != 0 && ((p.tunnel_id & m.tunnel_id_mask) != (m.tunnel_id & m.tunnel_id_mask))) return false;
    if ((bits & MATCH_ETH_DST) != 0 && ((p.eth_dst & m.eth_dst_mask) != (m.eth_dst & m.eth_dst_mask))) return false;
    if ((bits & MATCH_ETH_SRC) != 0 && ((p.eth_src & m.eth_src_mask) != (m.eth_src & m.eth_src_mask))) return false;
    if ((bits & MATCH_IP_DSCP) != 0 && p.ip_dscp != m.ip_dscp) return false;
    if ((bits & MATCH_IP_PROTO) != 0 && p.ip_proto != m.ip_proto) return false;
    if ((bits & MATCH_IPV4_SRC) != 0 && ((p.ipv4_src & m.ipv4_src_mask) != (m.ipv4_src & m.ipv4_src_mask))) return false;
    if ((bits & MATCH_IPV4_DST) != 0 && ((p.ipv4_dst & m.ipv4_dst_mask) != (m.ipv4_dst & m.ipv4_dst_mask))) return false;
    if ((bits & MATCH_TCP_SRC) != 0 && p.tcp_src != m.tcp_src) return false;
    if ((bits & MATCH_TCP_DST) != 0 && p.tcp_dst != m.tcp_dst) return false;
    if ((bits & MATCH_UDP_SRC) != 0 && p.udp_src != m.udp_src) return false;
    if ((bits & MATCH_UDP_DST) != 0 && p.udp_dst != m.udp_dst) return false;
    if ((bits & MATCH_MPLS_LABEL) != 0 && (!p.has_mpls || p.mpls_label != m.mpls_label)) return false;
    return true;
}

private void execImmediateAction(const(OfAction)* act, PacketCtx* p) {
    switch (act.type) {
        case OFPAT_PUSH_VLAN:
            p.vlan_vid |= OFPVID_PRESENT;
            break;
        case OFPAT_POP_VLAN:
            p.vlan_vid = 0;
            p.vlan_pcp = 0;
            break;
        case OFPAT_PUSH_MPLS:
            p.has_mpls = true;
            if (p.mpls_label == 0) p.mpls_label = 1001;
            break;
        case OFPAT_POP_MPLS:
            p.has_mpls = false;
            p.mpls_label = 0;
            p.eth_type = cast(ushort)act.arg;
            break;
        case OFPAT_SET_NW_TTL:
            p.nw_ttl = cast(byte)(act.arg & 0xFF);
            break;
        case OFPAT_DEC_NW_TTL:
            // Signed TTL decrement with sign-extended drop check
            if (p.nw_ttl <= 1) {
                p.dropped = true;
            } else {
                p.nw_ttl = cast(byte)(p.nw_ttl - 1);
            }
            break;
        case OFPAT_SET_QUEUE:
            p.queue_id = act.arg;
            break;
        case OFPAT_SET_FIELD:
            if (act.oxm_field == OFPXMT_OFB_ETH_DST) p.eth_dst = act.arg64;
            else if (act.oxm_field == OFPXMT_OFB_IPV4_SRC) p.ipv4_src = act.arg;
            else if (act.oxm_field == OFPXMT_OFB_VLAN_VID) p.vlan_vid = cast(ushort)(act.arg | OFPVID_PRESENT);
            else if (act.oxm_field == OFPXMT_OFB_IP_DSCP) p.ip_dscp = cast(ubyte)(act.arg & 0x3F);
            break;
        case OFPAT_OUTPUT:
            p.egress_port = act.arg;
            break;
        default:
            break;
    }
}

private void mergeActionSet(const(ActionList)* list, ActionSet* aset) {
    for (uint i = 0; i < list.count; i++) {
        const(OfAction)* act = &list.items[i];
        switch (act.type) {
            case OFPAT_POP_VLAN:  aset.has_pop_vlan = true; break;
            case OFPAT_PUSH_VLAN: aset.has_push_vlan = true; aset.push_vlan_etype = cast(ushort)act.arg; break;
            case OFPAT_POP_MPLS:  aset.has_pop_mpls = true; aset.pop_mpls_etype = cast(ushort)act.arg; break;
            case OFPAT_PUSH_MPLS: aset.has_push_mpls = true; aset.push_mpls_etype = cast(ushort)act.arg; break;
            case OFPAT_DEC_NW_TTL: aset.has_dec_ttl = true; break;
            case OFPAT_SET_NW_TTL: aset.has_set_ttl = true; aset.set_ttl_val = cast(ubyte)act.arg; break;
            case OFPAT_SET_QUEUE:  aset.has_queue = true; aset.queue_id = act.arg; break;
            case OFPAT_GROUP:      aset.has_group = true; aset.group_id = act.arg; aset.has_output = false; break;
            case OFPAT_OUTPUT:     if (!aset.has_group) { aset.has_output = true; aset.output_port = act.arg; } break;
            case OFPAT_SET_FIELD:
                if (act.oxm_field == OFPXMT_OFB_IP_DSCP) { aset.has_set_dscp = true; aset.set_dscp_val = cast(ubyte)act.arg; }
                else if (act.oxm_field == OFPXMT_OFB_VLAN_VID) { aset.has_set_vlan = true; aset.set_vlan_vid = cast(ushort)act.arg; }
                else if (act.oxm_field == OFPXMT_OFB_ETH_DST) { aset.has_set_eth_dst = true; aset.set_eth_dst = act.arg64; }
                else if (act.oxm_field == OFPXMT_OFB_IPV4_SRC) { aset.has_set_ipv4_src = true; aset.set_ipv4_src = act.arg; }
                break;
            default:
                break;
        }
    }
}

private void executeGroup(OfSwitch* sw, uint gid, PacketCtx* p) {
    for (uint g = 0; g < MAX_GROUPS; g++) {
        GroupEntry* ge = &sw.groups[g];
        if (!ge.active || ge.group_id != gid || ge.bucket_count == 0) continue;
        ge.pkt_count++;

        uint bidx = 0;
        if (ge.type == OFPGT_SELECT) {
            uint[4] tuple5 = [p.ipv4_src, p.ipv4_dst,
                              (cast(uint)p.tcp_src << 16) | p.tcp_dst,
                              (cast(uint)p.ip_proto << 24) | p.in_port];
            ulong h = XXH64(tuple5.ptr, tuple5.sizeof, gid);
            uint totalW = 0;
            for (uint b = 0; b < ge.bucket_count; b++) totalW += ge.buckets[b].weight;
            uint pick = totalW > 0 ? cast(uint)(h % totalW) : 0;
            uint accW = 0;
            for (uint b = 0; b < ge.bucket_count; b++) {
                accW += ge.buckets[b].weight;
                if (pick < accW) { bidx = b; break; }
            }
        } else if (ge.type == OFPGT_FF) {
            bidx = ge.bucket_count;
            for (uint b = 0; b < ge.bucket_count; b++) {
                if (ge.buckets[b].port_up) { bidx = b; break; }
            }
            if (bidx >= ge.bucket_count) { p.dropped = true; return; }
        }

        if (ge.type == OFPGT_ALL) {
            for (uint b = 0; b < ge.bucket_count; b++) {
                for (uint a = 0; a < ge.buckets[b].actions.count; a++) {
                    execImmediateAction(&ge.buckets[b].actions.items[a], p);
                }
            }
        } else {
            for (uint a = 0; a < ge.buckets[bidx].actions.count; a++) {
                execImmediateAction(&ge.buckets[bidx].actions.items[a], p);
            }
        }
        return;
    }
    p.dropped = true;
}

private void executeActionSet(OfSwitch* sw, const(ActionSet)* aset, PacketCtx* p) {
    // OpenFlow 1.3 Section 5.10 canonical Action-Set execution order
    if (aset.has_pop_vlan) { p.vlan_vid = 0; p.vlan_pcp = 0; }
    if (aset.has_pop_mpls) { p.has_mpls = false; p.eth_type = aset.pop_mpls_etype; }
    if (aset.has_push_mpls) { p.has_mpls = true; if (p.mpls_label == 0) p.mpls_label = 2002; }
    if (aset.has_push_vlan) { p.vlan_vid |= OFPVID_PRESENT; }
    if (aset.has_set_ttl) { p.nw_ttl = cast(byte)aset.set_ttl_val; }
    if (aset.has_dec_ttl) {
        if (p.nw_ttl <= 1) { p.dropped = true; return; }
        p.nw_ttl = cast(byte)(p.nw_ttl - 1);
    }
    if (aset.has_set_dscp) p.ip_dscp = aset.set_dscp_val;
    if (aset.has_set_vlan) p.vlan_vid = cast(ushort)(aset.set_vlan_vid | OFPVID_PRESENT);
    if (aset.has_set_eth_dst) p.eth_dst = aset.set_eth_dst;
    if (aset.has_set_ipv4_src) p.ipv4_src = aset.set_ipv4_src;
    if (aset.has_queue) p.queue_id = aset.queue_id;

    if (aset.has_group) {
        executeGroup(sw, aset.group_id, p);
    } else if (aset.has_output) {
        p.egress_port = aset.output_port;
    } else {
        p.dropped = true;
    }
}

private bool applyMeter(OfSwitch* sw, uint meterId, PacketCtx* p) {
    for (uint i = 0; i < MAX_METERS; i++) {
        MeterEntry* m = &sw.meters[i];
        if (!m.active || m.meter_id != meterId) continue;
        m.tokens += cast(int)(m.rate_kbps / 8u);
        if (m.tokens > cast(int)m.burst_bytes) m.tokens = cast(int)m.burst_bytes;
        if (m.tokens >= cast(int)p.pkt_bytes) {
            m.tokens -= cast(int)p.pkt_bytes;
            return true;
        }
        if ((meterId & 1u) != 0u) {
            // Drop band
            m.dropped_pkts++;
            p.dropped = true;
            return false;
        } else {
            // DSCP remark band
            m.remarked_pkts++;
            p.ip_dscp = 8; // CS1 scavenger remark
            return true;
        }
    }
    return true;
}

void processPacket(OfSwitch* sw, PacketCtx* p) {
    sw.total_pkts++;
    ActionSet aset;
    memset(&aset, 0, ActionSet.sizeof);

    ubyte tblId = 0;
    uint hops = 0;
    while (tblId < NUM_TABLES && hops < NUM_TABLES && !p.dropped) {
        hops++;
        FlowTable* tbl = &sw.tables[tblId];
        FlowEntry* matched = null;
        for (uint i = 0; i < tbl.count; i++) {
            if (tbl.entries[i].active && matchFlow(&tbl.entries[i].match, p)) {
                matched = &tbl.entries[i];
                break;
            }
        }
        if (matched is null) {
            tbl.table_misses++;
            break;
        }
        tbl.lookup_hits++;
        matched.packet_count++;
        matched.byte_count += p.pkt_bytes;

        if (matched.meter_id != 0) {
            if (!applyMeter(sw, matched.meter_id, p)) break;
        }
        if (matched.clear_actions) {
            memset(&aset, 0, ActionSet.sizeof);
        }
        for (uint a = 0; a < matched.apply_actions.count && !p.dropped; a++) {
            execImmediateAction(&matched.apply_actions.items[a], p);
        }
        if (p.dropped) break;

        if (matched.has_write_meta) {
            p.metadata = (p.metadata & ~matched.write_meta_mask) |
                         (matched.write_meta_val & matched.write_meta_mask);
        }
        if (matched.write_actions.count > 0) {
            mergeActionSet(&matched.write_actions, &aset);
        }

        if (matched.goto_table != 0xFF && matched.goto_table > tblId) {
            tblId = matched.goto_table;
        } else {
            break;
        }
    }

    if (!p.dropped) {
        executeActionSet(sw, &aset, p);
    }

    if (p.dropped) {
        sw.dropped_pkts++;
    } else if (p.egress_port == OFPP_CONTROLLER) {
        sw.controller_pkts++;
    } else {
        sw.forwarded_pkts++;
    }

    sw.pipeline_digest = XXH64(p, PacketCtx.sizeof, sw.pipeline_digest);
}
