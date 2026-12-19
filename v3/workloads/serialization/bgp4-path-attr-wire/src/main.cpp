#include "bgp4.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

using namespace bgp4;

static UpdateMessage build_dualstack_update(uint32_t seq, uint64_t *rng) {
    UpdateMessage msg;
    memset(&msg, 0, sizeof(msg));

    uint64_t r1 = glorp_splitmix64(rng);
    uint64_t r2 = glorp_splitmix64(rng);

    // 1..2 IPv4 withdrawals
    msg.withdrawn_count = static_cast<uint16_t>(1u + (seq & 1u));
    for (uint16_t i = 0; i < msg.withdrawn_count; ++i) {
        msg.withdrawn[i].plen = 24u;
        msg.withdrawn[i].bytes[0] = 198u;
        msg.withdrawn[i].bytes[1] = 51u;
        msg.withdrawn[i].bytes[2] = static_cast<uint8_t>((seq + i) & 0xFFu);
    }

    // 2..3 IPv4 NLRI prefixes
    msg.nlri_count = static_cast<uint16_t>(2u + (seq % 2u));
    for (uint16_t i = 0; i < msg.nlri_count; ++i) {
        uint8_t plen = (i == 0) ? 22u : 24u;
        msg.nlri[i].plen = plen;
        msg.nlri[i].bytes[0] = 203u;
        msg.nlri[i].bytes[1] = 0u;
        msg.nlri[i].bytes[2] = static_cast<uint8_t>(((seq * 4u) + i) & ((plen == 22u) ? 0xFCu : 0xFFu));
    }

    msg.has_origin = true;
    msg.origin = static_cast<uint8_t>(seq % 3u);

    // 4-byte AS_SEQUENCE + optional AS_SET
    msg.has_as_path = true;
    msg.as_seg_count = (seq % 2u == 0u) ? 2u : 1u;
    msg.as_segs[0].type = AS_SEQUENCE;
    msg.as_segs[0].count = 3u;
    msg.as_segs[0].asns[0] = 4200000100u + (seq & 0xFFu);
    msg.as_segs[0].asns[1] = 64512u + (static_cast<uint32_t>(r1) & 0x3FFu);
    msg.as_segs[0].asns[2] = 15169u;
    if (msg.as_seg_count == 2u) {
        msg.as_segs[1].type = AS_SET;
        msg.as_segs[1].count = 2u;
        msg.as_segs[1].asns[0] = 4200009001u;
        msg.as_segs[1].asns[1] = 3356u;
    }

    msg.has_next_hop = true;
    msg.next_hop[0] = 172u;
    msg.next_hop[1] = 16u;
    msg.next_hop[2] = static_cast<uint8_t>(seq & 0xFFu);
    msg.next_hop[3] = 1u;

    msg.has_med = true;
    msg.med = 50u + (static_cast<uint32_t>(r2) & 0xFFu);
    msg.has_local_pref = true;
    msg.local_pref = 200u - (seq & 0x1Fu);
    msg.atomic_aggregate = (seq % 4u) == 0u;

    if ((seq % 3u) == 0u) {
        msg.has_aggregator = true;
        msg.agg_asn = 4200009001u;
        msg.agg_ip[0] = 10u; msg.agg_ip[1] = 0u; msg.agg_ip[2] = 0u; msg.agg_ip[3] = 1u;
    }

    msg.comm_count = 2u;
    msg.comms[0] = (65000u << 16) | (100u + (seq & 0xFFu));
    msg.comms[1] = 0xFFFFFF01u; // NO_EXPORT

    if ((seq % 2u) == 0u) {
        msg.has_originator_id = true;
        msg.originator_id[0] = 10u; msg.originator_id[1] = 255u;
        msg.originator_id[2] = 0u;  msg.originator_id[3] = static_cast<uint8_t>(1u + (seq & 0x1Fu));
        msg.cluster_count = 2u;
        msg.clusters[0] = 0x0A000001u;
        msg.clusters[1] = 0x0A000002u;
    }

    // IPv6 MP_REACH_NLRI (AFI=2, SAFI=1)
    msg.has_mp_reach = true;
    msg.mp_reach_afi = AFI_IPV6;
    msg.mp_reach_safi = SAFI_UNICAST;
    msg.mp_nh_len = (seq % 3u == 0u) ? 32u : 16u;
    msg.mp_nh[0] = 0x20u; msg.mp_nh[1] = 0x01u; msg.mp_nh[2] = 0x0du; msg.mp_nh[3] = 0xb8u;
    msg.mp_nh[15] = static_cast<uint8_t>(1u + (seq & 0x7Fu));
    if (msg.mp_nh_len == 32u) {
        msg.mp_nh[16] = 0xfeu; msg.mp_nh[17] = 0x80u;
        msg.mp_nh[31] = static_cast<uint8_t>(1u + (seq & 0x7Fu));
    }
    msg.mp_reach_count = 2u;
    msg.mp_reach_nlri[0].plen = 48u;
    msg.mp_reach_nlri[0].bytes[0] = 0x20u; msg.mp_reach_nlri[0].bytes[1] = 0x01u;
    msg.mp_reach_nlri[0].bytes[2] = 0x0du; msg.mp_reach_nlri[0].bytes[3] = 0xb8u;
    msg.mp_reach_nlri[0].bytes[4] = static_cast<uint8_t>(seq >> 4);
    msg.mp_reach_nlri[0].bytes[5] = static_cast<uint8_t>(seq & 0xFFu);

    msg.mp_reach_nlri[1].plen = 56u;
    msg.mp_reach_nlri[1].bytes[0] = 0x26u; msg.mp_reach_nlri[1].bytes[1] = 0x06u;
    msg.mp_reach_nlri[1].bytes[2] = 0x47u; msg.mp_reach_nlri[1].bytes[3] = 0x00u;
    msg.mp_reach_nlri[1].bytes[6] = static_cast<uint8_t>((seq * 3u) & 0xFFu);

    // IPv6 MP_UNREACH_NLRI
    if ((seq % 2u) == 1u) {
        msg.has_mp_unreach = true;
        msg.mp_unreach_afi = AFI_IPV6;
        msg.mp_unreach_safi = SAFI_UNICAST;
        msg.mp_unreach_count = 1u;
        msg.mp_unreach_nlri[0].plen = 64u;
        msg.mp_unreach_nlri[0].bytes[0] = 0xfdu;
        msg.mp_unreach_nlri[0].bytes[7] = static_cast<uint8_t>(seq & 0xFFu);
    }

    // RFC 8092 Large Communities
    msg.large_comm_count = 1u;
    msg.large_comms[0] = { 4200000100u, 100u, seq };
    return msg;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    init_attr_spec_table();

    uint64_t rng = 0x4247503452464334ULL;
    uint64_t acc = glorp_fnv1a64_init();

    uint8_t *wire1 = static_cast<uint8_t *>(glorp_malloc(4096u));
    uint8_t *wire2 = static_cast<uint8_t *>(glorp_malloc(4096u));

    for (uint32_t i = 0; i < 64u; ++i) {
        UpdateMessage orig = build_dualstack_update(i, &rng);
        size_t len1 = encode_update(orig, wire1, 4096u);
        if (len1 < 23u) return 0xDEAD0000ULL | i;

        UpdateMessage decoded;
        if (decode_and_validate_update(wire1, len1, decoded) != OK) {
            return 0xDEAD1000ULL | i;
        }
        if (!messages_equal(orig, decoded)) {
            return 0xDEAD2000ULL | i;
        }
        size_t len2 = encode_update(decoded, wire2, 4096u);
        if (len1 != len2 || memcmp(wire1, wire2, len1) != 0) {
            return 0xDEAD3000ULL | i;
        }
        apply_to_rib(decoded);
        acc = glorp_fnv1a64_u64(acc, XXH64(wire1, len1, 0x12345678ULL));
    }

    // Negative RFC 4271 Section 6.3 validation tests
    int neg = 0;
    UpdateMessage sample = build_dualstack_update(0u, &rng);
    size_t slen = encode_update(sample, wire1, 4096u);
    UpdateMessage tmp;

    // 1) Bad 16-byte marker
    wire1[5] = 0x00u;
    if (decode_and_validate_update(wire1, slen, tmp) == ERR_BAD_MARKER) neg++;
    wire1[5] = 0xFFu;

    // 2) Missing mandatory AS_PATH on IPv4 NLRI
    sample.has_as_path = false;
    size_t no_as_len = encode_update(sample, wire2, 4096u);
    if (decode_and_validate_update(wire2, no_as_len, tmp) == ERR_MISSING_MANDATORY) neg++;
    sample.has_as_path = true;

    // 3) Invalid Optional bit set on ORIGIN (well-known mandatory must have Optional=0)
    // ORIGIN starts right after 16 marker + 2 len + 1 type + 2 wd_len + wd_bytes + 2 pa_len
    uint16_t wd_len = static_cast<uint16_t>((wire1[19] << 8) | wire1[20]);
    size_t origin_off = 23u + wd_len;
    wire1[origin_off] |= FLAG_OPTIONAL;
    if (decode_and_validate_update(wire1, slen, tmp) == ERR_ATTR_FLAGS) neg++;
    wire1[origin_off] &= static_cast<uint8_t>(~FLAG_OPTIONAL);

    // 4) Duplicate ORIGIN attribute
    uint8_t dup_buf[512];
    memcpy(dup_buf, wire1, slen);
    // Append a second ORIGIN (flags=0x40, code=1, len=1, val=0) by shrinking NLRI or inserting at pa end
    UpdateMessage small_u;
    memset(&small_u, 0, sizeof(small_u));
    small_u.has_origin = true; small_u.origin = 0;
    small_u.has_as_path = true; small_u.as_seg_count = 1;
    small_u.as_segs[0].type = AS_SEQUENCE; small_u.as_segs[0].count = 1; small_u.as_segs[0].asns[0] = 65001u;
    small_u.has_next_hop = true; small_u.next_hop[0] = 10; small_u.next_hop[3] = 1;
    small_u.nlri_count = 1; small_u.nlri[0].plen = 24; small_u.nlri[0].bytes[0] = 10;
    size_t small_len = encode_update(small_u, dup_buf, sizeof(dup_buf));
    // Shift NLRI (4 bytes at end) right by 4 bytes and insert duplicate ORIGIN
    uint16_t pa_l = static_cast<uint16_t>((dup_buf[21] << 8) | dup_buf[22]);
    memmove(dup_buf + 23u + pa_l + 4u, dup_buf + 23u + pa_l, 4u);
    dup_buf[23u + pa_l + 0u] = FLAG_TRANS;
    dup_buf[23u + pa_l + 1u] = ATTR_ORIGIN;
    dup_buf[23u + pa_l + 2u] = 1u;
    dup_buf[23u + pa_l + 3u] = 0u;
    pa_l += 4u;
    dup_buf[21] = static_cast<uint8_t>(pa_l >> 8);
    dup_buf[22] = static_cast<uint8_t>(pa_l & 0xFFu);
    small_len += 4u;
    dup_buf[16] = static_cast<uint8_t>(small_len >> 8);
    dup_buf[17] = static_cast<uint8_t>(small_len & 0xFFu);
    if (decode_and_validate_update(dup_buf, small_len, tmp) == ERR_DUP_ATTR) neg++;

    if (neg != 4) {
        return 0xDEAD9000ULL | static_cast<uint64_t>(neg);
    }

    acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(bgp_mm_route_count()));
    acc = glorp_fnv1a64_u64(acc, bgp_mm_digest_rib());
    return glorp_fnv1a64_u64(acc, static_cast<uint64_t>(neg));
}
