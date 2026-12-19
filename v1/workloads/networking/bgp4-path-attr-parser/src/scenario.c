#include "bgp_types.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static uint32_t make_ipv4(uint8_t a, uint8_t b, uint8_t c, uint8_t d) {
    return ((uint32_t)a << 24) | ((uint32_t)b << 16) | ((uint32_t)c << 8) | (uint32_t)d;
}

static void generate_prefix_pool(BgpPrefix *pool, uint32_t count, uint64_t *rng) {
    static const uint8_t lens[8] = { 16, 18, 20, 21, 22, 23, 24, 24 };
    for (uint32_t i = 0; i < count; i++) {
        uint64_t r = glorp_splitmix64(rng);
        /* Use realistic routable public IPv4 blocks (avoid bogons) */
        uint8_t a = (uint8_t)(11u + (r % 200u));
        if (a == 100u || a == 127u || a == 169u || a == 172u || a == 192u) a += 5u;
        uint8_t b = (uint8_t)((r >> 8) & 0xFFu);
        uint8_t c = (uint8_t)((r >> 16) & 0xFFu);
        uint8_t d = (uint8_t)((r >> 24) & 0xFFu);
        uint8_t plen = lens[(r >> 32) & 7u];
        /* Create overlapping supernets/subnets for LPM exercise */
        if ((i & 7u) == 0u && i > 0u) {
            pool[i].len = (uint8_t)(pool[i - 1u].len > 16u ? pool[i - 1u].len - 3u : 16u);
            pool[i].addr = bgp_mask_ipv4(pool[i - 1u].addr, pool[i].len);
        } else {
            pool[i].len = plen;
            pool[i].addr = bgp_mask_ipv4(make_ipv4(a, b, c, d), plen);
        }
    }
}

static void build_synthetic_attr(const BgpSpeaker *sp, const BgpPeer *peer, uint32_t group_id,
                                 uint64_t *rng, bool inject_loop, bool inject_blackhole, BgpPathAttr *attr) {
    memset(attr, 0, sizeof(*attr));
    uint64_t r = glorp_splitmix64(rng);

    attr->origin = (uint8_t)((r & 7u) == 0u ? BGP_ORIGIN_INCOMPLETE : BGP_ORIGIN_IGP);
    attr->next_hop = peer->peer_ip;

    /* Construct AS_PATH */
    if (peer->is_ebgp) {
        attr->as_path.seg_count = 1u;
        BgpAsSegment *seg = &attr->as_path.segs[0];
        seg->type = BGP_AS_SEQUENCE;
        uint8_t depth = (uint8_t)(1u + (r >> 4) % 5u);
        if (peer->role == PEER_ROLE_CUSTOMER) depth = (uint8_t)(1u + ((r >> 4) & 1u));
        seg->count = depth;
        seg->asns[0] = peer->peer_asn;
        for (uint8_t k = 1u; k < depth; k++) {
            /* Mix 2-byte and 4-byte ASNs (RFC 6793) */
            uint32_t asn = ((k + group_id) & 1u)
                               ? (uint32_t)(131072u + ((r >> (8u + k * 5u)) % 50000u))
                               : (uint32_t)(174u + ((r >> (8u + k * 5u)) % 60000u));
            if (asn == sp->local_asn) asn += 7u;
            seg->asns[k] = asn;
        }
        if (inject_loop && seg->count < BGP_MAX_AS_PER_SEG) {
            seg->asns[seg->count++] = sp->local_asn;
        }
        /* Occasionally append an AS_SET aggregate segment */
        if ((r & 0x1Fu) == 3u) {
            attr->as_path.seg_count = 2u;
            BgpAsSegment *aset = &attr->as_path.segs[1];
            aset->type = BGP_AS_SET;
            aset->count = 2u;
            aset->asns[0] = 65101u + (uint32_t)(r & 63u);
            aset->asns[1] = 65201u + (uint32_t)((r >> 6) & 63u);
            attr->atomic_aggregate = 1u;
            attr->has_aggregator = 1u;
            attr->aggregator_as = peer->peer_asn;
            attr->aggregator_ip = peer->router_id;
        }
    } else {
        /* iBGP route reflector client: shorter external path or empty internal path */
        attr->has_local_pref = 1u;
        attr->local_pref = 160u + (uint32_t)((r >> 8) % 60u);
        if ((r & 3u) != 0u) {
            attr->as_path.seg_count = 1u;
            attr->as_path.segs[0].type = BGP_AS_SEQUENCE;
            attr->as_path.segs[0].count = 2u;
            attr->as_path.segs[0].asns[0] = 64600u + (uint32_t)(group_id & 31u);
            attr->as_path.segs[0].asns[1] = 394000u + (uint32_t)((r >> 12) % 9000u);
        }
        if (inject_loop) {
            attr->cluster_count = 1u;
            attr->clusters[0] = sp->cluster_id;
        }
    }

    /* MED (present on ~70% of routes) */
    if (((r >> 16) % 10u) < 7u) {
        attr->has_med = 1u;
        attr->med = (uint32_t)(((r >> 20) % 20u) * 10u);
    }

    /* Communities */
    if (((r >> 28) & 15u) == 1u) bgp_add_community(attr, BGP_COMM_NO_EXPORT);
    if (((r >> 28) & 31u) == 2u) bgp_add_community(attr, BGP_COMM_NO_ADVERTISE);
    if (((r >> 28) & 15u) == 4u) bgp_add_community(attr, BGP_COMM_TE_PREPEND_2);
    if (inject_blackhole) bgp_add_community(attr, BGP_COMM_BLACKHOLE);
    bgp_add_community(attr, ((peer->peer_asn & 0xFFFFu) << 16) | (uint32_t)(1000u + (group_id & 255u)));
}

uint64_t bgp_run_full_scenario(void) {
    BgpSpeaker *sp = (BgpSpeaker *)glorp_malloc(sizeof(BgpSpeaker));
    bgp_speaker_init(sp, 64512u, make_ipv4(198, 51, 100, 1), make_ipv4(198, 51, 100, 1));

    /* Configure 12 realistic BGP-4 peers */
    struct PeerDef {
        uint32_t ip;
        uint32_t asn;
        uint32_t rid;
        uint8_t  role;
        uint32_t igp_cost;
        uint16_t hold_time;
    };
    static const struct PeerDef defs[12] = {
        /* 3 Tier-1 Transits (including two in same AS for deterministic MED testing!) */
        { 0xC633640Au, 3356u,   0x04020201u, PEER_ROLE_TRANSIT,   10u,  90u },
        { 0xC633640Bu, 3356u,   0x04020202u, PEER_ROLE_TRANSIT,   15u,  90u },
        { 0xC633640Cu, 174u,    0x26010101u, PEER_ROLE_TRANSIT,   12u, 180u },
        /* 3 IXP Peers (including 4-byte ASNs) */
        { 0xC6336414u, 13335u,  0x01010101u, PEER_ROLE_IXP_PEER,  20u,  90u },
        { 0xC6336415u, 199524u, 0x08080808u, PEER_ROLE_IXP_PEER,  20u,  90u },
        { 0xC6336416u, 20940u,  0x09090909u, PEER_ROLE_IXP_PEER,  25u, 120u },
        /* 3 Enterprise Customers */
        { 0xC633641Eu, 65100u,  0xCB007101u, PEER_ROLE_CUSTOMER,   5u,  60u },
        { 0xC633641Fu, 396982u, 0xCB007102u, PEER_ROLE_CUSTOMER,   8u,  60u },
        { 0xC6336420u, 65102u,  0xCB007103u, PEER_ROLE_CUSTOMER,   5u,  60u },
        /* 3 iBGP Route-Reflector Clients */
        { 0xC6336428u, 64512u,  0xC6336481u, PEER_ROLE_RR_CLIENT, 30u, 180u },
        { 0xC6336429u, 64512u,  0xC6336482u, PEER_ROLE_RR_CLIENT, 45u, 180u },
        { 0xC633642Au, 64512u,  0xC6336483u, PEER_ROLE_RR_CLIENT, 30u, 180u }
    };

    for (uint32_t i = 0; i < 12u; i++) {
        bgp_fsm_init_peer(sp, i, defs[i].ip, defs[i].asn, defs[i].rid, defs[i].role, defs[i].hold_time);
        bgp_igp_set(sp, defs[i].ip, defs[i].igp_cost, true);
    }
    bgp_igp_set(sp, sp->router_id, 0u, true);

    /* Phase 1: Establish all 12 sessions via RFC 4271 FSM + binary OPEN & KEEPALIVE wire frames */
    uint8_t wire[BGP_MAX_MSG_LEN];
    BgpNotifyMsg notify;
    for (uint32_t i = 0; i < 12u; i++) {
        bgp_fsm_event(sp, i, BGP_EVT_MANUAL_START, NULL, 0u, &notify);
        if (i == 2u) {
            /* Exercise Connect -> Active -> OpenSent recovery path */
            bgp_fsm_event(sp, i, BGP_EVT_TCP_CONN_FAIL, NULL, 0u, &notify);
        }
        bgp_fsm_event(sp, i, BGP_EVT_TCP_CR_ACKED, NULL, 0u, &notify);

        BgpOpenMsg om;
        memset(&om, 0, sizeof(om));
        om.version = BGP_VERSION_4;
        om.my_as_16 = (defs[i].asn > 65535u) ? BGP_AS_TRANS : (uint16_t)defs[i].asn;
        om.hold_time = defs[i].hold_time;
        om.bgp_id = defs[i].rid;
        om.asn_4byte = defs[i].asn;
        om.cap_mp_ipv4 = 1u;
        om.cap_mp_ipv6 = (i & 1u) ? 1u : 0u;
        om.cap_route_refresh = 1u;
        om.cap_4byte_as = 1u;
        om.cap_graceful_restart = 1u;

        uint16_t olen = bgp_encode_open(wire, sizeof(wire), &om);
        if (!bgp_fsm_event(sp, i, BGP_EVT_OPEN_MSG, wire, olen, &notify)) return 0xDEAD0001uLL;

        uint16_t klen = bgp_encode_keepalive(wire, sizeof(wire));
        if (!bgp_fsm_event(sp, i, BGP_EVT_KEEPALIVE_MSG, wire, klen, &notify)) return 0xDEAD0002uLL;
    }

    /* Exercise malformed packet NOTIFICATION handling on an Established peer */
    {
        uint8_t bad_marker[24];
        memset(bad_marker, 0xAA, sizeof(bad_marker));
        if (bgp_fsm_event(sp, 0u, BGP_EVT_UPDATE_MSG, bad_marker, sizeof(bad_marker), &notify)) {
            return 0xDEAD0003uLL;
        }
        if (notify.err_code != BGP_ERR_HEADER || notify.err_subcode != 1u) return 0xDEAD0004uLL;

        /* Valid header but missing mandatory NEXT_HOP with NLRI present */
        BgpUpdateMsg bad_upd;
        memset(&bad_upd, 0, sizeof(bad_upd));
        bad_upd.nlri_count = 1u;
        bad_upd.nlri[0].addr = make_ipv4(203, 0, 113, 0);
        bad_upd.nlri[0].len = 24u;
        bad_upd.has_attrs = 0u;
        uint16_t blen = bgp_encode_update(wire, sizeof(wire), &bad_upd, true);
        /* Corrupt total_path_attr_len to 0 while keeping 4-byte NLRI */
        wire[21] = 0u; wire[22] = 0u;
        wire[23] = 24u; wire[24] = 203u; wire[25] = 0u; wire[26] = 113u;
        wire[16] = 0u; wire[17] = 27u;
        if (bgp_fsm_event(sp, 0u, BGP_EVT_UPDATE_MSG, wire, 27u, &notify)) return 0xDEAD0005uLL;
        if (notify.err_code != BGP_ERR_UPDATE || notify.err_subcode != BGP_SUBERR_MISSING_WELL_KNOWN) {
            return 0xDEAD0006uLL;
        }
        (void)blen;
    }

    /* Phase 2: Generate 512 distinct prefixes and feed packed UPDATE wire streams from all 12 peers */
    uint64_t rng = 0x4247503452464334uLL;
    const uint32_t NUM_PREFIXES = 512u;
    BgpPrefix *prefixes = (BgpPrefix *)glorp_malloc(NUM_PREFIXES * sizeof(BgpPrefix));
    generate_prefix_pool(prefixes, NUM_PREFIXES, &rng);

    for (uint32_t pi = 0; pi < 12u; pi++) {
        const BgpPeer *peer = &sp->peers[pi];
        /* Each peer advertises ~160-320 prefixes in packed UPDATE batches of 8 prefixes */
        uint32_t stride = (peer->role == PEER_ROLE_TRANSIT) ? 1u :
                          (peer->role == PEER_ROLE_IXP_PEER) ? 2u : 4u;
        uint32_t offset = pi % stride;

        uint32_t idx = offset;
        uint32_t batch_id = 0u;
        while (idx < NUM_PREFIXES) {
            BgpUpdateMsg upd;
            memset(&upd, 0, sizeof(upd));
            upd.has_attrs = 1u;
            bool inject_loop = ((batch_id % 13u) == 5u);
            build_synthetic_attr(sp, peer, batch_id, &rng, inject_loop, false, &upd.attr);

            for (uint32_t k = 0; k < 8u && idx < NUM_PREFIXES; k++, idx += stride) {
                upd.nlri[upd.nlri_count++] = prefixes[idx];
            }
            /* Inject a bogon prefix occasionally to exercise import policy filter */
            if (batch_id == 3u && upd.nlri_count < BGP_MAX_NLRI_PER_MSG) {
                upd.nlri[upd.nlri_count].addr = make_ipv4(127, 0, 1, 0);
                upd.nlri[upd.nlri_count].len = 24u;
                upd.nlri_count++;
            }

            uint16_t ulen = bgp_encode_update(wire, sizeof(wire), &upd, peer->use_4byte_as != 0u);
            if (ulen == 0u) return 0xDEAD0007uLL;
            if (!bgp_fsm_event(sp, pi, BGP_EVT_UPDATE_MSG, wire, ulen, &notify)) {
                return 0xDEAD0008uLL;
            }
            batch_id++;
        }
    }

    /* Inject customer RFC 7999 /32 blackhole route */
    {
        BgpUpdateMsg bh;
        memset(&bh, 0, sizeof(bh));
        bh.has_attrs = 1u;
        build_synthetic_attr(sp, &sp->peers[6], 999u, &rng, false, true, &bh.attr);
        bh.nlri[0].addr = prefixes[10].addr | 0x0000002Au;
        bh.nlri[0].len = 32u;
        bh.nlri_count = 1u;
        uint16_t blen = bgp_encode_update(wire, sizeof(wire), &bh, true);
        if (!bgp_fsm_event(sp, 6u, BGP_EVT_UPDATE_MSG, wire, blen, &notify)) return 0xDEAD0009uLL;
    }

    /* Phase 3: Compute initial Loc-RIB, Adj-RIB-Out, emit & loopback-verify all wire UPDATEs */
    uint64_t wire_hash = 0x123456789ABCDEF0uLL;
    bgp_recompute_loc_rib(sp);
    bgp_recompute_adj_out(sp);
    uint32_t wave1_msgs = bgp_emit_and_verify_adj_out(sp, &wire_hash);
    if (sp->total_loopback_fail != 0u || wave1_msgs == 0u) return 0xDEAD000AuLL;

    /* Build LPM Radix Trie and run 256 IPv4 forwarding lookups */
    bgp_build_lpm_trie(sp);
    uint64_t lpm_hash = glorp_fnv1a64_init();
    for (uint32_t q = 0; q < 256u; q++) {
        uint32_t probe_ip = prefixes[(q * 7u) % NUM_PREFIXES].addr | ((q * 13u) & 0xFFu);
        int32_t li = bgp_lpm_lookup(sp, probe_ip);
        if (li >= 0) {
            const BgpLocRibEntry *le = &sp->loc_rib[li];
            lpm_hash = glorp_fnv1a64_u64(lpm_hash, ((uint64_t)le->prefix.addr << 16) |
                                                   ((uint64_t)le->best_peer << 8) | le->ecmp_count);
        } else {
            lpm_hash = glorp_fnv1a64_u64(lpm_hash, 0xFFFFuLL ^ q);
        }
    }

    /* Phase 4: Simulate network churn — HoldTimer expiry on Transit #0 + partial withdrawals + MED shift */
    bgp_fsm_event(sp, 0u, BGP_EVT_HOLD_TIMER_EXPIRES, NULL, 0u, &notify);

    /* Withdraw 40 routes from IXP Peer #3 and re-announce 24 routes with better MED from Transit #1 */
    {
        BgpUpdateMsg wmsg;
        memset(&wmsg, 0, sizeof(wmsg));
        for (uint32_t k = 0; k < 40u; k++) {
            wmsg.withdrawn[wmsg.withdrawn_count++] = prefixes[k * 6u + 1u];
        }
        uint16_t wlen = bgp_encode_update(wire, sizeof(wire), &wmsg, true);
        if (!bgp_fsm_event(sp, 3u, BGP_EVT_UPDATE_MSG, wire, wlen, &notify)) return 0xDEAD000BuLL;

        BgpUpdateMsg rmsg;
        memset(&rmsg, 0, sizeof(rmsg));
        rmsg.has_attrs = 1u;
        build_synthetic_attr(sp, &sp->peers[1], 777u, &rng, false, false, &rmsg.attr);
        rmsg.attr.has_med = 1u;
        rmsg.attr.med = 5u;
        for (uint32_t k = 0; k < 24u; k++) {
            rmsg.nlri[rmsg.nlri_count++] = prefixes[k * 5u];
        }
        uint16_t rlen = bgp_encode_update(wire, sizeof(wire), &rmsg, true);
        if (!bgp_fsm_event(sp, 1u, BGP_EVT_UPDATE_MSG, wire, rlen, &notify)) return 0xDEAD000CuLL;
    }

    /* Reconverge Loc-RIB + incremental Adj-RIB-Out withdraw/update wire emission */
    bgp_recompute_loc_rib(sp);
    bgp_recompute_adj_out(sp);
    uint32_t wave2_msgs = bgp_emit_and_verify_adj_out(sp, &wire_hash);
    if (sp->total_loopback_fail != 0u || wave2_msgs == 0u) return 0xDEAD000DuLL;

    /* Re-run LPM Radix Trie lookups post-reconvergence */
    bgp_build_lpm_trie(sp);
    for (uint32_t q = 0; q < 256u; q++) {
        uint32_t probe_ip = prefixes[(q * 11u + 3u) % NUM_PREFIXES].addr | ((q * 29u) & 0xFFu);
        int32_t li = bgp_lpm_lookup(sp, probe_ip);
        if (li >= 0) {
            const BgpLocRibEntry *le = &sp->loc_rib[li];
            lpm_hash = glorp_fnv1a64_u64(lpm_hash, ((uint64_t)le->best_attr_id << 8) | le->best_peer);
        }
    }

    /* Final deterministic XXH64 summary digest over all BGP speaker state */
    uint64_t summary[16];
    summary[0] = sp->loc_rib_count;
    summary[1] = sp->adj_in_count;
    summary[2] = sp->attr_pool.count;
    summary[3] = sp->total_wire_bytes_rx;
    summary[4] = sp->total_wire_bytes_tx;
    summary[5] = sp->total_loopback_ok;
    summary[6] = sp->total_notify_errors;
    summary[7] = ((uint64_t)wave1_msgs << 32) | wave2_msgs;
    summary[8] = wire_hash;
    summary[9] = lpm_hash;

    uint64_t peer_acc = glorp_fnv1a64_init();
    for (uint32_t pi = 0; pi < sp->peer_count; pi++) {
        const BgpPeer *p = &sp->peers[pi];
        peer_acc = glorp_fnv1a64_u64(peer_acc, p->fsm_trace_hash);
        peer_acc = glorp_fnv1a64_u64(peer_acc, ((uint64_t)p->routes_in << 32) | p->routes_out);
        peer_acc = glorp_fnv1a64_u64(peer_acc, ((uint64_t)p->loops_rejected << 32) | p->policy_rejected);
    }
    summary[10] = peer_acc;

    uint64_t rib_acc = glorp_fnv1a64_init();
    for (uint32_t li = 0; li < sp->loc_rib_cap; li++) {
        const BgpLocRibEntry *le = &sp->loc_rib[li];
        if (!le->active) continue;
        rib_acc = glorp_fnv1a64_u64(rib_acc, ((uint64_t)le->prefix.addr << 16) |
                                             ((uint64_t)le->prefix.len << 8) | le->best_peer);
        rib_acc = glorp_fnv1a64_u64(rib_acc, sp->attr_pool.slots[le->best_attr_id].hash);
    }
    summary[11] = rib_acc;
    summary[12] = sp->trie_count;
    summary[13] = sp->adj_out_count;
    summary[14] = sp->next_seq;
    summary[15] = 0x424750342D563100uLL;

    return XXH64(summary, sizeof(summary), 0xB6404271uLL);
}
