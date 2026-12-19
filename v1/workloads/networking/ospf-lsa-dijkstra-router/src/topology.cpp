#include "topology.hpp"
#include "lsa_codec.hpp"
#include "lsdb.hpp"
#include "spf_engine.hpp"
#include "xxhash.h"

namespace ospf {

namespace {

ParsedLsa make_router_lsa(uint32_t area_id, uint32_t rid, uint8_t flags, uint32_t seq, uint16_t age) {
    ParsedLsa l;
    memset(&l, 0, sizeof(l));
    l.area_id = area_id;
    l.hdr.ls_age = age;
    l.hdr.options = 0x02u; /* E-bit */
    l.hdr.ls_type = LSA_TYPE_ROUTER;
    l.hdr.link_state_id = rid;
    l.hdr.adv_router = rid;
    l.hdr.ls_seq = seq;
    l.body.router.flags = flags;
    return l;
}

void add_rlink(ParsedLsa &l, uint8_t type, uint32_t link_id, uint32_t link_data, uint16_t metric) {
    if (l.body.router.num_links >= MAX_ROUTER_LINKS) return;
    RouterLink &rl = l.body.router.links[l.body.router.num_links++];
    rl.type = type;
    rl.link_id = link_id;
    rl.link_data = link_data;
    rl.num_tos = 0u;
    rl.metric = metric;
}

ParsedLsa make_network_lsa(uint32_t area_id, uint32_t dr_if_ip, uint32_t dr_rid,
                           uint32_t mask, const uint32_t *attached, uint16_t count, uint32_t seq) {
    ParsedLsa l;
    memset(&l, 0, sizeof(l));
    l.area_id = area_id;
    l.hdr.ls_age = 15u;
    l.hdr.options = 0x02u;
    l.hdr.ls_type = LSA_TYPE_NETWORK;
    l.hdr.link_state_id = dr_if_ip;
    l.hdr.adv_router = dr_rid;
    l.hdr.ls_seq = seq;
    l.body.network.network_mask = mask;
    l.body.network.num_attached = count;
    for (uint16_t i = 0; i < count; i++) l.body.network.attached_routers[i] = attached[i];
    return l;
}

ParsedLsa make_summary_lsa(uint32_t area_id, uint8_t ls_type, uint32_t ls_id, uint32_t abr_rid,
                           uint32_t mask, uint32_t metric, uint32_t seq) {
    ParsedLsa l;
    memset(&l, 0, sizeof(l));
    l.area_id = area_id;
    l.hdr.ls_age = 20u;
    l.hdr.options = 0x02u;
    l.hdr.ls_type = ls_type;
    l.hdr.link_state_id = ls_id;
    l.hdr.adv_router = abr_rid;
    l.hdr.ls_seq = seq;
    l.body.summary.network_mask = mask;
    l.body.summary.metric = metric;
    return l;
}

ParsedLsa make_external_lsa(uint32_t net, uint32_t mask, uint32_t asbr_rid, uint8_t e_bit,
                            uint32_t metric, uint32_t fa, uint32_t tag, uint32_t seq, uint16_t age) {
    ParsedLsa l;
    memset(&l, 0, sizeof(l));
    l.area_id = 0u;
    l.hdr.ls_age = age;
    l.hdr.options = 0x02u;
    l.hdr.ls_type = LSA_TYPE_AS_EXTERNAL;
    l.hdr.link_state_id = net;
    l.hdr.adv_router = asbr_rid;
    l.hdr.ls_seq = seq;
    l.body.external.network_mask = mask;
    l.body.external.e_bit = e_bit;
    l.body.external.metric = metric;
    l.body.external.forwarding_addr = fa;
    l.body.external.external_tag = tag;
    return l;
}

bool flood_lsu_batch(Lsdb &lsdb, uint32_t src_rid, uint32_t area_id,
                     const Vec<ParsedLsa> &lsas, uint64_t &wire_hash) {
    uint8_t pkt[4096];
    uint32_t idx = 0u;
    while (idx < lsas.len) {
        uint32_t chunk = (lsas.len - idx > 8u) ? 8u : (lsas.len - idx);
        uint16_t n = encode_lsu_packet(pkt, sizeof(pkt), src_rid, area_id, lsas.ptr + idx, chunk);
        if (n == 0u) return false;
        wire_hash = XXH64(pkt, n, wire_hash);
        if (!lsdb.ingest_lsu_wire(pkt, n)) return false;
        idx += chunk;
    }
    return true;
}

/*
 * Synthesize a 4-Area, 48-Router ISP OSPF Topology:
 *   Area 0 (0.0.0.0): 16 backbone routers (R1..R16) arranged as a 4x4 torus-like grid
 *                     with symmetric P2P links (cost 10) + 4 broadcast Ethernet LAN segments
 *                     creating rich ECMP paths.
 *   Area 1 (0.0.0.1): 10 routers (R101..R110) + ABRs R1 & R2 + ASBR R109
 *   Area 2 (0.0.0.2): 10 routers (R201..R210) + ABRs R5 & R6 + ASBR R208
 *   Area 3 (0.0.0.3): 10 routers (R301..R310) + ABRs R13 & R14 + ASBR R307
 */
void build_area0_lsas(Vec<ParsedLsa> &out, uint32_t seq, bool link_flap_wave) {
    auto rid = [](uint32_t k) { return ipv4(10, 0, 0, uint8_t(k)); };
    uint32_t mask24 = plen_to_mask(24u);
    uint32_t mask30 = plen_to_mask(30u);

    /* 4x4 grid: nodes 0..15 -> R1..R16 */
    for (uint32_t i = 0; i < 16u; i++) {
        uint32_t r = i / 4u;
        uint32_t c = i % 4u;
        uint32_t id = i + 1u;
        uint8_t flags = 0u;
        if (id == 1u || id == 2u || id == 5u || id == 6u || id == 13u || id == 14u) flags |= RFLAG_B;
        if (id == 16u) flags |= RFLAG_E; /* Backbone ASBR */

        ParsedLsa l = make_router_lsa(0u, rid(id), flags, seq, 10u + uint16_t(i));

        /* East-West P2P ring links (equal cost 10 -> symmetric ECMP diamonds!) */
        uint32_t east = r * 4u + ((c + 1u) % 4u) + 1u;
        uint32_t west = r * 4u + ((c + 3u) % 4u) + 1u;
        uint16_t ecost = (link_flap_wave && id == 1u && east == 2u) ? 80u : 10u;
        uint16_t wcost = (link_flap_wave && id == 2u && west == 1u) ? 80u : 10u;
        add_rlink(l, RLINK_P2P, rid(east), ipv4(10, 10, uint8_t(id), uint8_t(east)), ecost);
        add_rlink(l, RLINK_P2P, rid(west), ipv4(10, 10, uint8_t(west), uint8_t(id)), wcost);

        /* North-South P2P links (cost 10, or flap link R6<->R10 removed in wave 2) */
        if (r < 3u) {
            uint32_t south = (r + 1u) * 4u + c + 1u;
            if (!(link_flap_wave && id == 6u && south == 10u)) {
                add_rlink(l, RLINK_P2P, rid(south), ipv4(10, 11, uint8_t(id), uint8_t(south)), 10u);
            }
        }
        if (r > 0u) {
            uint32_t north = (r - 1u) * 4u + c + 1u;
            if (!(link_flap_wave && id == 10u && north == 6u)) {
                add_rlink(l, RLINK_P2P, rid(north), ipv4(10, 11, uint8_t(north), uint8_t(id)), 10u);
            }
        }

        /* Attach each row's 4 routers to a shared broadcast Transit LAN (10.20.<row>.0/24) */
        uint32_t dr_ip = ipv4(10, 20, uint8_t(r + 1u), 1u);
        add_rlink(l, RLINK_TRANSIT, dr_ip, ipv4(10, 20, uint8_t(r + 1u), uint8_t(c + 1u)), 5u);

        /* Loopback /32 stub & customer /24 stub */
        add_rlink(l, RLINK_STUB, rid(id), 0xFFFFFFFFu, 1u);
        add_rlink(l, RLINK_STUB, ipv4(172, 16, uint8_t(id), 0), mask24, 2u);
        /* P2P transit stub /30 */
        add_rlink(l, RLINK_STUB, ipv4(10, 10, uint8_t(id), uint8_t(east)) & mask30, mask30, ecost);

        out.push_back(l);
    }

    /* 4 Broadcast Transit Network-LSAs (one per row in Area 0) */
    for (uint32_t r = 0; r < 4u; r++) {
        uint32_t attached[4];
        for (uint32_t c = 0; c < 4u; c++) attached[c] = rid(r * 4u + c + 1u);
        uint32_t dr_ip = ipv4(10, 20, uint8_t(r + 1u), 1u);
        out.push_back(make_network_lsa(0u, dr_ip, attached[0], mask24, attached, 4u, seq));
    }
}

void build_nonbackbone_area_lsas(Vec<ParsedLsa> &out, uint32_t area_num,
                                 uint32_t abr1_id, uint32_t abr2_id, uint32_t seq, bool flap) {
    uint32_t area_id = ipv4(0, 0, 0, uint8_t(area_num));
    auto local_rid = [&](uint32_t k) { return ipv4(10, uint8_t(area_num), 0, uint8_t(k)); };
    auto bb_rid = [](uint32_t k) { return ipv4(10, 0, 0, uint8_t(k)); };
    uint32_t mask24 = plen_to_mask(24u);

    /* Two ABR Router-LSAs inside this non-backbone area */
    uint32_t abrs[2] = { bb_rid(abr1_id), bb_rid(abr2_id) };
    uint32_t lan_dr = ipv4(10, uint8_t(100u + area_num), 1u, 1u);

    for (uint32_t a = 0; a < 2u; a++) {
        ParsedLsa l = make_router_lsa(area_id, abrs[a], RFLAG_B, seq, 12u);
        add_rlink(l, RLINK_TRANSIT, lan_dr, ipv4(10, uint8_t(100u + area_num), 1u, uint8_t(a + 1u)), 5u);
        add_rlink(l, RLINK_P2P, local_rid(a == 0u ? 1u : 2u),
                  ipv4(10, uint8_t(100u + area_num), 10u, uint8_t(a + 1u)), 10u);
        out.push_back(l);
    }

    /* 10 Internal Area Routers (ring + cross-links + ASBR at #8) */
    for (uint32_t k = 1u; k <= 10u; k++) {
        uint8_t flags = (k == 8u) ? RFLAG_E : 0u;
        ParsedLsa l = make_router_lsa(area_id, local_rid(k), flags, seq, 15u + uint16_t(k));

        if (k == 1u) {
            add_rlink(l, RLINK_P2P, abrs[0], ipv4(10, uint8_t(100u + area_num), 10u, 11u), 10u);
            add_rlink(l, RLINK_TRANSIT, lan_dr, ipv4(10, uint8_t(100u + area_num), 1u, 3u), 5u);
        }
        if (k == 2u) {
            add_rlink(l, RLINK_P2P, abrs[1], ipv4(10, uint8_t(100u + area_num), 10u, 12u), 10u);
            add_rlink(l, RLINK_TRANSIT, lan_dr, ipv4(10, uint8_t(100u + area_num), 1u, 4u), 5u);
        }

        uint32_t nxt = (k % 10u) + 1u;
        uint32_t prv = (k == 1u) ? 10u : (k - 1u);
        uint16_t cost_f = (flap && area_num == 1u && k == 3u) ? 45u : 12u;
        uint16_t cost_b = (flap && area_num == 1u && k == 4u) ? 45u : 12u;
        add_rlink(l, RLINK_P2P, local_rid(nxt), ipv4(10, uint8_t(100u + area_num), uint8_t(k), 1u), cost_f);
        add_rlink(l, RLINK_P2P, local_rid(prv), ipv4(10, uint8_t(100u + area_num), uint8_t(prv), 2u), cost_b);

        /* Symmetric chord links creating ECMP across the area */
        if (k <= 5u) {
            add_rlink(l, RLINK_P2P, local_rid(k + 5u), ipv4(10, uint8_t(100u + area_num), 50u, uint8_t(k)), 15u);
        } else {
            add_rlink(l, RLINK_P2P, local_rid(k - 5u), ipv4(10, uint8_t(100u + area_num), 51u, uint8_t(k)), 15u);
        }

        /* Stub subnets */
        add_rlink(l, RLINK_STUB, ipv4(172, uint8_t(20u + area_num), uint8_t(k), 0u), mask24, 4u);
        add_rlink(l, RLINK_STUB, local_rid(k), 0xFFFFFFFFu, 1u);

        /* Deliberately add an asymmetric/broken one-way link on k==6 to exercise RFC 2328 backlink check */
        if (k == 6u) {
            add_rlink(l, RLINK_P2P, local_rid(9u), ipv4(10, uint8_t(100u + area_num), 99u, 6u), 1u);
        }

        out.push_back(l);
    }

    /* Area Transit Network-LSA linking ABR1, ABR2, R1, R2 */
    uint32_t att[4] = { abrs[0], abrs[1], local_rid(1u), local_rid(2u) };
    out.push_back(make_network_lsa(area_id, lan_dr, abrs[0], mask24, att, 4u, seq));
}

void build_summary_and_external_lsas(Vec<ParsedLsa> &sum_area0, Vec<ParsedLsa> &sum_area1,
                                     Vec<ParsedLsa> &ext_lsas, uint32_t seq, bool flap) {
    uint32_t mask24 = plen_to_mask(24u);
    uint32_t mask22 = plen_to_mask(22u);
    auto bb_rid = [](uint32_t k) { return ipv4(10, 0, 0, uint8_t(k)); };

    /* Dual ABRs inject Area 1/2/3 summaries into Area 0 (with equal cost for inter-area ECMP!) */
    uint32_t abr_pairs[3][2] = { { 1u, 2u }, { 5u, 6u }, { 13u, 14u } };
    for (uint32_t a = 1u; a <= 3u; a++) {
        for (uint32_t p = 0; p < 2u; p++) {
            uint32_t abr = bb_rid(abr_pairs[a - 1u][p]);
            for (uint32_t k = 1u; k <= 10u; k++) {
                uint32_t cost = 15u + (k <= 5u ? k * 3u : (11u - k) * 3u);
                if (flap && a == 2u && p == 0u) cost += 20u;
                sum_area0.push_back(make_summary_lsa(0u, LSA_TYPE_SUMMARY_NET,
                    ipv4(172, uint8_t(20u + a), uint8_t(k), 0u), abr, mask24, cost, seq));
            }
            /* Type 4 ASBR-Summary for Area's ASBR (10.<a>.0.8) */
            sum_area0.push_back(make_summary_lsa(0u, LSA_TYPE_SUMMARY_ASBR,
                ipv4(10, uint8_t(a), 0u, 8u), abr, 0u, 22u, seq));
        }
    }

    /* ABRs R1 & R2 inject Area 0 + Area 2/3 summaries into Area 1 */
    uint32_t area1 = ipv4(0, 0, 0, 1u);
    for (uint32_t p = 0; p < 2u; p++) {
        uint32_t abr = bb_rid(p + 1u);
        for (uint32_t id = 1u; id <= 16u; id++) {
            sum_area1.push_back(make_summary_lsa(area1, LSA_TYPE_SUMMARY_NET,
                ipv4(172, 16u, uint8_t(id), 0u), abr, mask24, 10u + (id % 5u) * 5u, seq));
        }
        /* Type 4 ASBR-Summary for Backbone ASBR R16 and Area 2 ASBR */
        sum_area1.push_back(make_summary_lsa(area1, LSA_TYPE_SUMMARY_ASBR, bb_rid(16u), abr, 0u, 30u, seq));
        sum_area1.push_back(make_summary_lsa(area1, LSA_TYPE_SUMMARY_ASBR, ipv4(10, 2, 0, 8), abr, 0u, 45u, seq));
    }

    /* 32 AS-External Type-5 LSAs (mix of E1 and E2, plus non-zero Forwarding Address!) */
    uint32_t asbrs[4] = { bb_rid(16u), ipv4(10, 1, 0, 8), ipv4(10, 2, 0, 8), ipv4(10, 3, 0, 8) };
    for (uint32_t e = 0; e < 32u; e++) {
        uint32_t asbr = asbrs[e & 3u];
        uint8_t e_bit = (e & 1u) ? 1u : 0u; /* alternate E1 and E2 */
        uint32_t metric = 20u + (e % 7u) * 10u;
        uint32_t fa = ((e % 5u) == 0u) ? ipv4(172, 16u, uint8_t(1u + (e % 12u)), 1u) : 0u;
        uint16_t age = (flap && e >= 28u) ? LSA_MAX_AGE : 25u; /* flush 4 externals in wave 2 */
        ext_lsas.push_back(make_external_lsa(ipv4(198, 18u + uint8_t(e / 4u), uint8_t((e & 3u) * 4u), 0u),
                                             mask22, asbr, e_bit, metric, fa, 65000u + e, seq, age));
    }
    /* Overlapping dual-ASBR external prefix for E1 vs E2 & ECMP tie-breaking */
    ext_lsas.push_back(make_external_lsa(ipv4(203, 0, 113, 0), mask24, asbrs[0], 0u, 40u, 0u, 9001u, seq, 10u));
    ext_lsas.push_back(make_external_lsa(ipv4(203, 0, 113, 0), mask24, asbrs[1], 1u, 10u, 0u, 9002u, seq, 10u));
}

} /* anonymous namespace */

uint64_t run_multi_area_ospf_benchmark() {
    Lsdb lsdb;
    lsdb.init(1024u);
    uint64_t wire_hash = 0x232805DF12345678uLL;

    /* Wave 1: Build and flood full 4-Area topology via real binary OSPF LSU packets */
    {
        Vec<ParsedLsa> a0, a1, a2, a3, sum0, sum1, ext;
        build_area0_lsas(a0, LSA_INITIAL_SEQ, false);
        build_nonbackbone_area_lsas(a1, 1u, 1u, 2u, LSA_INITIAL_SEQ, false);
        build_nonbackbone_area_lsas(a2, 2u, 5u, 6u, LSA_INITIAL_SEQ, false);
        build_nonbackbone_area_lsas(a3, 3u, 13u, 14u, LSA_INITIAL_SEQ, false);
        build_summary_and_external_lsas(sum0, sum1, ext, LSA_INITIAL_SEQ, false);

        if (!flood_lsu_batch(lsdb, ipv4(10, 0, 0, 1), 0u, a0, wire_hash)) return 0xDEAD1001uLL;
        if (!flood_lsu_batch(lsdb, ipv4(10, 1, 0, 1), ipv4(0, 0, 0, 1), a1, wire_hash)) return 0xDEAD1002uLL;
        if (!flood_lsu_batch(lsdb, ipv4(10, 2, 0, 1), ipv4(0, 0, 0, 2), a2, wire_hash)) return 0xDEAD1003uLL;
        if (!flood_lsu_batch(lsdb, ipv4(10, 3, 0, 1), ipv4(0, 0, 0, 3), a3, wire_hash)) return 0xDEAD1004uLL;
        if (!flood_lsu_batch(lsdb, ipv4(10, 0, 0, 1), 0u, sum0, wire_hash)) return 0xDEAD1005uLL;
        if (!flood_lsu_batch(lsdb, ipv4(10, 0, 0, 1), ipv4(0, 0, 0, 1), sum1, wire_hash)) return 0xDEAD1006uLL;
        if (!flood_lsu_batch(lsdb, ipv4(10, 0, 0, 16), 0u, ext, wire_hash)) return 0xDEAD1007uLL;

        /* Re-flood duplicates & corrupted checksum packet to exercise RFC 2328 validation */
        flood_lsu_batch(lsdb, ipv4(10, 0, 0, 2), 0u, a0, wire_hash);
        uint8_t bad_pkt[256];
        uint16_t bn = encode_lsu_packet(bad_pkt, sizeof(bad_pkt), ipv4(10, 0, 0, 1), 0u, a0.ptr, 1u);
        bad_pkt[bn - 3u] ^= 0x5Au; /* corrupt LSA payload -> fails packet & Fletcher-16 checksum */
        if (lsdb.ingest_lsu_wire(bad_pkt, bn)) return 0xDEAD1008uLL;
    }

    /* Compute SPF + FIB + ECMP + LPM lookups from 6 vantage routers across Areas 0..3 */
    struct Vantage {
        uint32_t rid;
        uint32_t areas[2];
        uint32_t num_areas;
    };
    const Vantage vantages[6] = {
        { ipv4(10, 0, 0, 1),  { 0u, ipv4(0, 0, 0, 1) }, 2u }, /* ABR R1 */
        { ipv4(10, 0, 0, 6),  { 0u, ipv4(0, 0, 0, 2) }, 2u }, /* ABR R6 */
        { ipv4(10, 0, 0, 11), { 0u, 0u },               1u }, /* Backbone Core R11 */
        { ipv4(10, 0, 0, 16), { 0u, 0u },               1u }, /* Backbone ASBR R16 */
        { ipv4(10, 1, 0, 5),  { ipv4(0, 0, 0, 1), 0u }, 1u }, /* Area 1 Internal R105 */
        { ipv4(10, 2, 0, 4),  { ipv4(0, 0, 0, 2), 0u }, 1u }  /* Area 2 Internal R204 */
    };

    uint64_t spf_acc = glorp_fnv1a64_init();
    uint64_t lpm_acc = glorp_fnv1a64_init();
    uint32_t total_ecmp = 0u;
    uint32_t total_backlink_rej = 0u;

    for (uint32_t wave = 0; wave < 2u; wave++) {
        if (wave == 1u) {
            /* Wave 2: Age LSDB by 600s, flood link-flap/cost-shift/MaxAge-flush LSU updates */
            lsdb.age_tick(600u);
            Vec<ParsedLsa> a0, a1, sum0, sum1, ext;
            build_area0_lsas(a0, LSA_INITIAL_SEQ + 1u, true);
            build_nonbackbone_area_lsas(a1, 1u, 1u, 2u, LSA_INITIAL_SEQ + 1u, true);
            build_summary_and_external_lsas(sum0, sum1, ext, LSA_INITIAL_SEQ + 1u, true);

            if (!flood_lsu_batch(lsdb, ipv4(10, 0, 0, 1), 0u, a0, wire_hash)) return 0xDEAD2001uLL;
            if (!flood_lsu_batch(lsdb, ipv4(10, 1, 0, 1), ipv4(0, 0, 0, 1), a1, wire_hash)) return 0xDEAD2002uLL;
            if (!flood_lsu_batch(lsdb, ipv4(10, 0, 0, 1), 0u, sum0, wire_hash)) return 0xDEAD2003uLL;
            if (!flood_lsu_batch(lsdb, ipv4(10, 0, 0, 1), ipv4(0, 0, 0, 1), sum1, wire_hash)) return 0xDEAD2004uLL;
            if (!flood_lsu_batch(lsdb, ipv4(10, 0, 0, 16), 0u, ext, wire_hash)) return 0xDEAD2005uLL;
        }

        spf_acc = glorp_fnv1a64_u64(spf_acc, lsdb.digest_hash());

        for (uint32_t v = 0; v < 6u; v++) {
            SpfResult res;
            run_ospf_spf(lsdb, vantages[v].rid, vantages[v].areas, vantages[v].num_areas, res);
            if (res.fib.len < 20u) return 0xDEAD3000uLL + v;
            total_ecmp += res.ecmp_routes_count;
            total_backlink_rej += res.backlink_rejections;
            spf_acc = glorp_fnv1a64_u64(spf_acc, res.hash_fib());

            /* Probe 128 diverse IPv4 destinations through the FIB LPM Radix Trie */
            for (uint32_t q = 0; q < 128u; q++) {
                uint32_t dst = 0u;
                switch (q & 3u) {
                    case 0u: dst = ipv4(172, 16u, uint8_t(1u + (q % 16u)), uint8_t(q * 3u)); break;
                    case 1u: dst = ipv4(172, uint8_t(21u + (q % 3u)), uint8_t(1u + (q % 10u)), 42u); break;
                    case 2u: dst = ipv4(198, uint8_t(18u + (q % 8u)), uint8_t((q * 5u) & 0xFFu), 1u); break;
                    default: dst = ipv4(203, 0, 113, uint8_t(q)); break;
                }
                int32_t fi = res.lpm_lookup(dst);
                if (fi >= 0) {
                    const FibEntry &fe = res.fib[uint32_t(fi)];
                    uint32_t gw0 = fe.nexthops.count > 0u ? fe.nexthops.hops[0].gw_ip : 0u;
                    lpm_acc = glorp_fnv1a64_u64(lpm_acc, (uint64_t(fe.cost) << 32) |
                                                         (uint64_t(uint8_t(fe.path_type)) << 24) |
                                                         (uint64_t(fe.nexthops.count) << 16) |
                                                         (gw0 & 0xFFFFu));
                } else {
                    lpm_acc = glorp_fnv1a64_u64(lpm_acc, 0xABCDEF00uLL ^ q);
                }
            }
        }
    }

    /* Sanity invariants: ECMP routes & backlink rejections must be actively exercised */
    if (total_ecmp == 0u || total_backlink_rej == 0u || lsdb.stat_lsu_rx_bad != 1u) {
        return 0xDEAD4001uLL;
    }

    uint64_t final_vec[10] = {
        wire_hash,
        spf_acc,
        lpm_acc,
        lsdb.digest_hash(),
        (uint64_t(lsdb.stat_lsu_rx_ok) << 32) | lsdb.stat_lsu_rx_bad,
        (uint64_t(lsdb.stat_lsa_new) << 32) | lsdb.stat_lsa_updated,
        (uint64_t(lsdb.stat_lsa_dup) << 32) | lsdb.stat_lsa_flushed,
        (uint64_t(total_ecmp) << 32) | total_backlink_rej,
        lsdb.count,
        0x4F53504676325631uLL
    };
    return XXH64(final_vec, sizeof(final_vec), 0x23281998uLL);
}

} /* namespace ospf */
