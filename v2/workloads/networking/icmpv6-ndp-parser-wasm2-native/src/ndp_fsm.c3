module ndp_fsm;
import ndp_types;

fn ushort read_u16_be(char* p) {
    return ((ushort)p[0] << 8) | (ushort)p[1];
}

fn uint read_u32_be(char* p) {
    return ((uint)p[0] << 24) | ((uint)p[1] << 16) | ((uint)p[2] << 8) | (uint)p[3];
}

fn bool eq16(char* a, char* b) {
    for (usz i = 0; i < 16; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

fn bool eq6(char* a, char* b) {
    for (usz i = 0; i < 6; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

fn bool is_unspecified(char* ip) {
    for (usz i = 0; i < 16; i++) {
        if (ip[i] != 0) return false;
    }
    return true;
}

fn bool is_multicast(char* ip) {
    return ip[0] == 0xff;
}

fn uint sum16_words(uint acc, char* data, usz len) {
    usz i = 0;
    while (i + 1 < len) {
        acc += (uint)read_u16_be(data + i);
        i += 2;
    }
    if (i < len) {
        acc += ((uint)data[i] << 8);
    }
    return acc;
}

// RFC 8200 / RFC 4443 IPv6 pseudo-header + ICMPv6 checksum
fn ushort compute_icmpv6_checksum(char* src_ip, char* dst_ip, char* icmp, usz icmp_len) {
    uint sum = 0;
    sum = sum16_words(sum, src_ip, 16);
    sum = sum16_words(sum, dst_ip, 16);
    sum += (uint)((icmp_len >> 16) & 0xffff);
    sum += (uint)(icmp_len & 0xffff);
    sum += 58; // Next Header = ICMPv6 (58)
    sum = sum16_words(sum, icmp, icmp_len);
    while ((sum >> 16) != 0) {
        sum = (sum & 0xffff) + (sum >> 16);
    }
    return (ushort)(~sum & 0xffff);
}

fn NdpError parse_ndp_options(char* icmp, usz opt_start, usz icmp_len, NdpParsed* out) {
    usz pos = opt_start;
    while (pos < icmp_len) {
        if (pos + 2 > icmp_len) return NdpError.BAD_OPTION_LEN;
        char otype = icmp[pos];
        char olen_units = icmp[pos + 1];
        if (olen_units == 0) return NdpError.BAD_OPTION_LEN; // RFC 4861: length 0 is invalid
        usz obytes = (usz)olen_units * 8;
        if (pos + obytes > icmp_len) return NdpError.BAD_OPTION_LEN;

        if (out.opt_count < ndp_types::MAX_NDP_OPTS) {
            ushort idx = out.opt_count++;
            out.opts[idx].type = otype;
            out.opts[idx].len_units = olen_units;
            out.opts[idx].offset = (ushort)pos;
            out.opts[idx].byte_len = (ushort)obytes;
        }

        if (otype == ndp_types::OPT_SLLA && obytes >= 8) {
            out.has_slla = true;
            for (usz i = 0; i < 6; i++) out.slla[i] = icmp[pos + 2 + i];
        } else if (otype == ndp_types::OPT_TLLA && obytes >= 8) {
            out.has_tlla = true;
            for (usz i = 0; i < 6; i++) out.tlla[i] = icmp[pos + 2 + i];
        } else if (otype == ndp_types::OPT_PREFIX_INFO && obytes == 32) {
            if (out.prefix_count < ndp_types::MAX_PREFIXES) {
                SlaacPrefix* p = &out.prefixes[out.prefix_count++];
                p.prefix_len = icmp[pos + 2];
                char flags = icmp[pos + 3];
                p.on_link = (flags & 0x80) != 0;
                p.autonomous = (flags & 0x40) != 0;
                p.valid_lifetime = read_u32_be(icmp + pos + 4);
                p.preferred_lifetime = read_u32_be(icmp + pos + 8);
                for (usz i = 0; i < 16; i++) p.prefix[i] = icmp[pos + 16 + i];
            }
        } else if (otype == ndp_types::OPT_MTU && obytes >= 8) {
            out.has_mtu = true;
            out.mtu = read_u32_be(icmp + pos + 4);
        } else if (otype == ndp_types::OPT_RDNSS && obytes >= 24) {
            out.has_rdnss = true;
            for (usz i = 0; i < 16; i++) out.rdnss_addr[i] = icmp[pos + 8 + i];
        }

        pos += obytes;
    }
    return NdpError.OK;
}

fn NdpError parse_ndp_packet(
    char* src_ip,
    char* dst_ip,
    char hop_limit,
    char* icmp,
    usz icmp_len,
    NdpParsed* out
) {
    *out = {};
    if (hop_limit != 255) return NdpError.BAD_HOP_LIMIT;
    if (icmp_len < 4) return NdpError.TOO_SHORT;
    if (icmp[1] != 0) return NdpError.BAD_CODE;

    // Verify checksum (valid ICMPv6 packet yields 0x0000 when summing including checksum field)
    if (compute_icmpv6_checksum(src_ip, dst_ip, icmp, icmp_len) != 0) {
        return NdpError.BAD_CHECKSUM;
    }

    char t = icmp[0];
    out.icmp_type = t;
    out.icmp_code = icmp[1];

    usz opt_start = 0;
    if (t == ndp_types::NDP_RS) {
        if (icmp_len < 8) return NdpError.TOO_SHORT;
        opt_start = 8;
    } else if (t == ndp_types::NDP_RA) {
        if (icmp_len < 16) return NdpError.TOO_SHORT;
        out.ra_cur_hop_limit = icmp[4];
        out.ra_flags = icmp[5];
        out.ra_router_lifetime = read_u16_be(icmp + 6);
        out.ra_reachable_time = read_u32_be(icmp + 8);
        out.ra_retrans_timer = read_u32_be(icmp + 12);
        opt_start = 16;
    } else if (t == ndp_types::NDP_NS) {
        if (icmp_len < 24) return NdpError.TOO_SHORT;
        for (usz i = 0; i < 16; i++) out.target_addr[i] = icmp[8 + i];
        if (is_multicast(&out.target_addr[0])) return NdpError.INVALID_TARGET;
        opt_start = 24;
    } else if (t == ndp_types::NDP_NA) {
        if (icmp_len < 24) return NdpError.TOO_SHORT;
        out.na_flags = icmp[4];
        for (usz i = 0; i < 16; i++) out.target_addr[i] = icmp[8 + i];
        if (is_multicast(&out.target_addr[0])) return NdpError.INVALID_TARGET;
        opt_start = 24;
    } else {
        return NdpError.UNKNOWN_TYPE;
    }

    return parse_ndp_options(icmp, opt_start, icmp_len, out);
}

fn void ndp_ctx_init(NdpContext* ctx) {
    *ctx = {};
    ctx.link_mtu = 1500;
}

fn bool ndp_register_dad(NdpContext* ctx, char* ip) {
    for (usz i = 0; i < ndp_types::MAX_DAD_ADDRS; i++) {
        if (ctx.dad_addrs[i].state == DadState.UNUSED) {
            ctx.dad_addrs[i].state = DadState.TENTATIVE;
            for (usz k = 0; k < 16; k++) ctx.dad_addrs[i].ip[k] = ip[k];
            ctx.dad_addrs[i].ticks_elapsed = 0;
            ctx.dad_addrs[i].conflict_count = 0;
            return true;
        }
    }
    return false;
}

fn NeighborEntry* upsert_neighbor(NdpContext* ctx, char* ip) {
    usz free_idx = ndp_types::MAX_NEIGHBORS;
    for (usz i = 0; i < ndp_types::MAX_NEIGHBORS; i++) {
        if (ctx.neighbors[i].state != NeighborState.FREE && eq16(&ctx.neighbors[i].ip[0], ip)) {
            return &ctx.neighbors[i];
        }
        if (ctx.neighbors[i].state == NeighborState.FREE && free_idx == ndp_types::MAX_NEIGHBORS) {
            free_idx = i;
        }
    }
    if (free_idx == ndp_types::MAX_NEIGHBORS) free_idx = 0;
    NeighborEntry* e = &ctx.neighbors[free_idx];
    *e = {};
    e.state = NeighborState.INCOMPLETE;
    for (usz k = 0; k < 16; k++) e.ip[k] = ip[k];
    return e;
}

fn NdpError ndp_process_packet(
    NdpContext* ctx,
    char* src_ip,
    char* dst_ip,
    char hop_limit,
    char* icmp,
    usz icmp_len,
    NdpParsed* parsed_out
) {
    NdpError err = parse_ndp_packet(src_ip, dst_ip, hop_limit, icmp, icmp_len, parsed_out);
    if (err != NdpError.OK) {
        ctx.packets_rejected++;
        return err;
    }
    ctx.packets_accepted++;

    char t = parsed_out.icmp_type;
    if (t == ndp_types::NDP_NS) {
        // RFC 4862 DAD check: NS for our TENTATIVE address indicates duplicate address
        for (usz i = 0; i < ndp_types::MAX_DAD_ADDRS; i++) {
            DadEntry* d = &ctx.dad_addrs[i];
            if (d.state == DadState.TENTATIVE && eq16(&d.ip[0], &parsed_out.target_addr[0])) {
                d.state = DadState.DUPLICATE;
                d.conflict_count++;
                ctx.dad_conflicts++;
            }
        }
        if (!is_unspecified(src_ip) && parsed_out.has_slla) {
            NeighborEntry* ne = upsert_neighbor(ctx, src_ip);
            if (!ne.has_ll || !eq6(&ne.ll_addr[0], &parsed_out.slla[0])) {
                for (usz k = 0; k < 6; k++) ne.ll_addr[k] = parsed_out.slla[k];
                ne.has_ll = true;
                ne.state = NeighborState.STALE;
                ne.last_tick = ctx.cur_tick;
            }
        }
    } else if (t == ndp_types::NDP_NA) {
        // RFC 4862 DAD check: NA from another node defending our tentative address
        for (usz i = 0; i < ndp_types::MAX_DAD_ADDRS; i++) {
            DadEntry* d = &ctx.dad_addrs[i];
            if (d.state == DadState.TENTATIVE && eq16(&d.ip[0], &parsed_out.target_addr[0])) {
                d.state = DadState.DUPLICATE;
                d.conflict_count++;
                ctx.dad_conflicts++;
            }
        }

        bool is_router = (parsed_out.na_flags & 0x80) != 0;
        bool solicited = (parsed_out.na_flags & 0x40) != 0;
        bool override_flag = (parsed_out.na_flags & 0x20) != 0;

        NeighborEntry* ne = upsert_neighbor(ctx, &parsed_out.target_addr[0]);
        ne.is_router = is_router;
        if (parsed_out.has_tlla) {
            bool same_ll = ne.has_ll && eq6(&ne.ll_addr[0], &parsed_out.tlla[0]);
            if (ne.state == NeighborState.INCOMPLETE || override_flag || same_ll) {
                for (usz k = 0; k < 6; k++) ne.ll_addr[k] = parsed_out.tlla[k];
                ne.has_ll = true;
                ne.state = solicited ? NeighborState.REACHABLE : NeighborState.STALE;
                ne.last_tick = ctx.cur_tick;
            } else if (!same_ll && ne.state == NeighborState.REACHABLE) {
                ne.state = NeighborState.STALE;
                ne.last_tick = ctx.cur_tick;
            }
        }
    } else if (t == ndp_types::NDP_RA) {
        if (parsed_out.has_mtu && parsed_out.mtu >= 1280) {
            ctx.link_mtu = parsed_out.mtu;
        }
        if (!is_unspecified(src_ip) && parsed_out.has_slla) {
            NeighborEntry* ne = upsert_neighbor(ctx, src_ip);
            ne.is_router = true;
            for (usz k = 0; k < 6; k++) ne.ll_addr[k] = parsed_out.slla[k];
            ne.has_ll = true;
            if (ne.state == NeighborState.INCOMPLETE) {
                ne.state = NeighborState.STALE;
            }
            ne.last_tick = ctx.cur_tick;
        }
        for (ushort p_i = 0; p_i < parsed_out.prefix_count; p_i++) {
            SlaacPrefix* sp = &parsed_out.prefixes[p_i];
            if (!sp.autonomous || sp.preferred_lifetime > sp.valid_lifetime) continue;
            bool updated = false;
            for (ushort k = 0; k < ctx.slaac_count; k++) {
                if (ctx.slaac_prefixes[k].prefix_len == sp.prefix_len &&
                    eq16(&ctx.slaac_prefixes[k].prefix[0], &sp.prefix[0])) {
                    ctx.slaac_prefixes[k] = *sp;
                    updated = true;
                    break;
                }
            }
            if (!updated && ctx.slaac_count < ndp_types::MAX_PREFIXES) {
                ctx.slaac_prefixes[ctx.slaac_count++] = *sp;
            }
        }
    }

    return NdpError.OK;
}

fn void ndp_advance_tick(NdpContext* ctx, uint dt) {
    ctx.cur_tick += dt;
    for (usz i = 0; i < ndp_types::MAX_DAD_ADDRS; i++) {
        DadEntry* d = &ctx.dad_addrs[i];
        if (d.state == DadState.TENTATIVE) {
            d.ticks_elapsed += (ushort)dt;
            if (d.ticks_elapsed >= 3) {
                d.state = DadState.PREFERRED;
            }
        }
    }
    for (usz i = 0; i < ndp_types::MAX_NEIGHBORS; i++) {
        NeighborEntry* ne = &ctx.neighbors[i];
        if (ne.state == NeighborState.REACHABLE && ctx.cur_tick - ne.last_tick >= 30) {
            ne.state = NeighborState.STALE;
        } else if (ne.state == NeighborState.STALE && ctx.cur_tick - ne.last_tick >= 120) {
            ne.state = NeighborState.DELAY;
        } else if (ne.state == NeighborState.DELAY && ctx.cur_tick - ne.last_tick >= 125) {
            ne.state = NeighborState.PROBE;
            ne.probes_sent++;
        }
    }
}
