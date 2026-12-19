#include "bgp4.hpp"
#include "xxhash.h"
#include <string.h>

namespace bgp4 {

static inline void put_u16(uint8_t *p, uint16_t v) {
    p[0] = static_cast<uint8_t>(v >> 8);
    p[1] = static_cast<uint8_t>(v & 0xFFu);
}

static inline void put_u32(uint8_t *p, uint32_t v) {
    p[0] = static_cast<uint8_t>(v >> 24);
    p[1] = static_cast<uint8_t>((v >> 16) & 0xFFu);
    p[2] = static_cast<uint8_t>((v >> 8) & 0xFFu);
    p[3] = static_cast<uint8_t>(v & 0xFFu);
}

static inline uint16_t get_u16(const uint8_t *p) {
    return static_cast<uint16_t>((static_cast<uint16_t>(p[0]) << 8) | p[1]);
}

static inline uint32_t get_u32(const uint8_t *p) {
    return (static_cast<uint32_t>(p[0]) << 24) |
           (static_cast<uint32_t>(p[1]) << 16) |
           (static_cast<uint32_t>(p[2]) << 8) |
           static_cast<uint32_t>(p[3]);
}

void init_attr_spec_table() {
    bgp_mm_reset();
    // Well-known mandatory / discretionary (Optional=0, Transitive=1 -> 0x40)
    bgp_mm_set_attr_spec(ATTR_ORIGIN,           1, FLAG_TRANS, 1, 1);
    bgp_mm_set_attr_spec(ATTR_AS_PATH,          1, FLAG_TRANS, 0, 4096);
    bgp_mm_set_attr_spec(ATTR_NEXT_HOP,         1, FLAG_TRANS, 4, 4);
    bgp_mm_set_attr_spec(ATTR_ATOMIC_AGGREGATE, 1, FLAG_TRANS, 0, 0);
    bgp_mm_set_attr_spec(ATTR_LOCAL_PREF,       1, FLAG_TRANS, 4, 4);
    // Optional non-transitive (Optional=1, Transitive=0 -> 0x80)
    bgp_mm_set_attr_spec(ATTR_MED,              1, FLAG_OPTIONAL, 4, 4);
    bgp_mm_set_attr_spec(ATTR_ORIGINATOR_ID,    1, FLAG_OPTIONAL, 4, 4);
    bgp_mm_set_attr_spec(ATTR_CLUSTER_LIST,     1, FLAG_OPTIONAL, 4, 512);
    bgp_mm_set_attr_spec(ATTR_MP_REACH_NLRI,    1, FLAG_OPTIONAL, 5, 4096);
    bgp_mm_set_attr_spec(ATTR_MP_UNREACH_NLRI,  1, FLAG_OPTIONAL, 3, 4096);
    // Optional transitive (Optional=1, Transitive=1 -> 0xC0)
    bgp_mm_set_attr_spec(ATTR_AGGREGATOR,       1, FLAG_OPTIONAL | FLAG_TRANS, 8, 8);
    bgp_mm_set_attr_spec(ATTR_COMMUNITIES,      1, FLAG_OPTIONAL | FLAG_TRANS, 4, 1024);
    bgp_mm_set_attr_spec(ATTR_LARGE_COMM,       1, FLAG_OPTIONAL | FLAG_TRANS, 12, 1024);
}

static size_t write_prefix_v4(uint8_t *dst, const PrefixV4 &pfx) {
    uint8_t nbytes = static_cast<uint8_t>((pfx.plen + 7u) >> 3);
    dst[0] = pfx.plen;
    for (uint8_t i = 0; i < nbytes; ++i) {
        dst[1 + i] = pfx.bytes[i];
    }
    if (nbytes > 0 && (pfx.plen & 7u) != 0u) {
        uint8_t mask = static_cast<uint8_t>(0xFFu << (8u - (pfx.plen & 7u)));
        dst[nbytes] &= mask;
    }
    return 1u + nbytes;
}

static size_t write_prefix_v6(uint8_t *dst, const PrefixV6 &pfx) {
    uint8_t nbytes = static_cast<uint8_t>((pfx.plen + 7u) >> 3);
    dst[0] = pfx.plen;
    for (uint8_t i = 0; i < nbytes; ++i) {
        dst[1 + i] = pfx.bytes[i];
    }
    if (nbytes > 0 && (pfx.plen & 7u) != 0u) {
        uint8_t mask = static_cast<uint8_t>(0xFFu << (8u - (pfx.plen & 7u)));
        dst[nbytes] &= mask;
    }
    return 1u + nbytes;
}

static size_t write_attr_hdr(uint8_t *dst, uint8_t flags, uint8_t code, uint16_t len) {
    if (len > 255u) {
        dst[0] = flags | FLAG_EXTLEN;
        dst[1] = code;
        put_u16(dst + 2, len);
        return 4u;
    }
    dst[0] = flags & static_cast<uint8_t>(~FLAG_EXTLEN);
    dst[1] = code;
    dst[2] = static_cast<uint8_t>(len);
    return 3u;
}

size_t encode_update(const UpdateMessage &msg, uint8_t *out, size_t cap) {
    if (cap < 23u) return 0u;
    memset(out, 0xFF, 16u);
    out[18] = 2u; // UPDATE

    size_t pos = 19u;
    // Withdrawn Routes
    size_t wd_len_pos = pos;
    pos += 2u;
    size_t wd_start = pos;
    for (uint16_t i = 0; i < msg.withdrawn_count; ++i) {
        if (pos + 5u > cap) return 0u;
        pos += write_prefix_v4(out + pos, msg.withdrawn[i]);
    }
    put_u16(out + wd_len_pos, static_cast<uint16_t>(pos - wd_start));

    // Total Path Attribute Length
    size_t pa_len_pos = pos;
    pos += 2u;
    size_t pa_start = pos;

    if (msg.has_origin) {
        if (pos + 4u > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_TRANS, ATTR_ORIGIN, 1u);
        out[pos++] = msg.origin;
    }
    if (msg.has_as_path) {
        uint8_t tmp[512];
        size_t tpos = 0;
        for (uint8_t s = 0; s < msg.as_seg_count; ++s) {
            const AsSegment &seg = msg.as_segs[s];
            tmp[tpos++] = seg.type;
            tmp[tpos++] = seg.count;
            for (uint8_t k = 0; k < seg.count; ++k) {
                put_u32(tmp + tpos, seg.asns[k]);
                tpos += 4u;
            }
        }
        if (pos + 4u + tpos > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_TRANS, ATTR_AS_PATH, static_cast<uint16_t>(tpos));
        memcpy(out + pos, tmp, tpos);
        pos += tpos;
    }
    if (msg.has_next_hop) {
        if (pos + 7u > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_TRANS, ATTR_NEXT_HOP, 4u);
        memcpy(out + pos, msg.next_hop, 4u);
        pos += 4u;
    }
    if (msg.has_med) {
        if (pos + 7u > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_OPTIONAL, ATTR_MED, 4u);
        put_u32(out + pos, msg.med);
        pos += 4u;
    }
    if (msg.has_local_pref) {
        if (pos + 7u > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_TRANS, ATTR_LOCAL_PREF, 4u);
        put_u32(out + pos, msg.local_pref);
        pos += 4u;
    }
    if (msg.atomic_aggregate) {
        if (pos + 3u > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_TRANS, ATTR_ATOMIC_AGGREGATE, 0u);
    }
    if (msg.has_aggregator) {
        if (pos + 11u > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_OPTIONAL | FLAG_TRANS, ATTR_AGGREGATOR, 8u);
        put_u32(out + pos, msg.agg_asn);
        memcpy(out + pos + 4u, msg.agg_ip, 4u);
        pos += 8u;
    }
    if (msg.comm_count > 0u) {
        uint16_t clen = static_cast<uint16_t>(msg.comm_count * 4u);
        if (pos + 4u + clen > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_OPTIONAL | FLAG_TRANS, ATTR_COMMUNITIES, clen);
        for (uint8_t i = 0; i < msg.comm_count; ++i) {
            put_u32(out + pos, msg.comms[i]);
            pos += 4u;
        }
    }
    if (msg.has_originator_id) {
        if (pos + 7u > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_OPTIONAL, ATTR_ORIGINATOR_ID, 4u);
        memcpy(out + pos, msg.originator_id, 4u);
        pos += 4u;
    }
    if (msg.cluster_count > 0u) {
        uint16_t clen = static_cast<uint16_t>(msg.cluster_count * 4u);
        if (pos + 4u + clen > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_OPTIONAL, ATTR_CLUSTER_LIST, clen);
        for (uint8_t i = 0; i < msg.cluster_count; ++i) {
            put_u32(out + pos, msg.clusters[i]);
            pos += 4u;
        }
    }
    if (msg.has_mp_reach) {
        uint8_t tmp[512];
        size_t tpos = 0u;
        put_u16(tmp + tpos, msg.mp_reach_afi);
        tpos += 2u;
        tmp[tpos++] = msg.mp_reach_safi;
        tmp[tpos++] = msg.mp_nh_len;
        memcpy(tmp + tpos, msg.mp_nh, msg.mp_nh_len);
        tpos += msg.mp_nh_len;
        tmp[tpos++] = 0u; // Reserved SNPA count = 0
        for (uint16_t i = 0; i < msg.mp_reach_count; ++i) {
            tpos += write_prefix_v6(tmp + tpos, msg.mp_reach_nlri[i]);
        }
        if (pos + 4u + tpos > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_OPTIONAL, ATTR_MP_REACH_NLRI, static_cast<uint16_t>(tpos));
        memcpy(out + pos, tmp, tpos);
        pos += tpos;
    }
    if (msg.has_mp_unreach) {
        uint8_t tmp[512];
        size_t tpos = 0u;
        put_u16(tmp + tpos, msg.mp_unreach_afi);
        tpos += 2u;
        tmp[tpos++] = msg.mp_unreach_safi;
        for (uint16_t i = 0; i < msg.mp_unreach_count; ++i) {
            tpos += write_prefix_v6(tmp + tpos, msg.mp_unreach_nlri[i]);
        }
        if (pos + 4u + tpos > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_OPTIONAL, ATTR_MP_UNREACH_NLRI, static_cast<uint16_t>(tpos));
        memcpy(out + pos, tmp, tpos);
        pos += tpos;
    }
    if (msg.large_comm_count > 0u) {
        uint16_t clen = static_cast<uint16_t>(msg.large_comm_count * 12u);
        if (pos + 4u + clen > cap) return 0u;
        pos += write_attr_hdr(out + pos, FLAG_OPTIONAL | FLAG_TRANS, ATTR_LARGE_COMM, clen);
        for (uint8_t i = 0; i < msg.large_comm_count; ++i) {
            put_u32(out + pos, msg.large_comms[i].global_admin);
            put_u32(out + pos + 4u, msg.large_comms[i].local_data1);
            put_u32(out + pos + 8u, msg.large_comms[i].local_data2);
            pos += 12u;
        }
    }

    put_u16(out + pa_len_pos, static_cast<uint16_t>(pos - pa_start));

    // IPv4 NLRI
    for (uint16_t i = 0; i < msg.nlri_count; ++i) {
        if (pos + 5u > cap) return 0u;
        pos += write_prefix_v4(out + pos, msg.nlri[i]);
    }
    put_u16(out + 16u, static_cast<uint16_t>(pos));
    return pos;
}

static Status decode_v4_prefixes(
    const uint8_t *buf, size_t len, PrefixV4 *arr, uint16_t max_n, uint16_t &count)
{
    size_t pos = 0u;
    count = 0u;
    while (pos < len) {
        uint8_t plen = buf[pos++];
        if (plen > 32u) return ERR_BAD_PREFIX;
        uint8_t nbytes = static_cast<uint8_t>((plen + 7u) >> 3);
        if (pos + nbytes > len || count >= max_n) return ERR_BAD_PREFIX;
        PrefixV4 &p = arr[count++];
        memset(&p, 0, sizeof(p));
        p.plen = plen;
        memcpy(p.bytes, buf + pos, nbytes);
        if (nbytes > 0 && (plen & 7u) != 0u) {
            uint8_t mask = static_cast<uint8_t>(0xFFu << (8u - (plen & 7u)));
            p.bytes[nbytes - 1u] &= mask;
        }
        pos += nbytes;
    }
    return OK;
}

static Status decode_v6_prefixes(
    const uint8_t *buf, size_t len, PrefixV6 *arr, uint16_t max_n, uint16_t &count)
{
    size_t pos = 0u;
    count = 0u;
    while (pos < len) {
        uint8_t plen = buf[pos++];
        if (plen > 128u) return ERR_BAD_PREFIX;
        uint8_t nbytes = static_cast<uint8_t>((plen + 7u) >> 3);
        if (pos + nbytes > len || count >= max_n) return ERR_BAD_PREFIX;
        PrefixV6 &p = arr[count++];
        memset(&p, 0, sizeof(p));
        p.plen = plen;
        memcpy(p.bytes, buf + pos, nbytes);
        if (nbytes > 0 && (plen & 7u) != 0u) {
            uint8_t mask = static_cast<uint8_t>(0xFFu << (8u - (plen & 7u)));
            p.bytes[nbytes - 1u] &= mask;
        }
        pos += nbytes;
    }
    return OK;
}

static Status parse_attr_step(
    const uint8_t *pa, size_t pos, size_t pa_len, uint64_t seen_mask[4], UpdateMessage &out)
{
    if (pos == pa_len) return OK;
    if (pos + 3u > pa_len) return ERR_TRUNCATED;

    uint8_t flags = pa[pos];
    uint8_t code  = pa[pos + 1u];
    size_t hdr_len = (flags & FLAG_EXTLEN) ? 4u : 3u;
    if (pos + hdr_len > pa_len) return ERR_TRUNCATED;

    uint16_t alen = (flags & FLAG_EXTLEN)
                        ? get_u16(pa + pos + 2u)
                        : static_cast<uint16_t>(pa[pos + 2u]);
    if (pos + hdr_len + alen > pa_len) return ERR_TRUNCATED;

    if (bgp_mm_check_attr(code, flags, alen) != 0) {
        return ERR_ATTR_FLAGS;
    }

    uint64_t bit = 1ULL << (code & 63u);
    uint8_t word = code >> 6;
    if ((seen_mask[word] & bit) != 0ULL) {
        return ERR_DUP_ATTR;
    }
    seen_mask[word] |= bit;

    const uint8_t *v = pa + pos + hdr_len;
    switch (code) {
        case ATTR_ORIGIN:
            if (v[0] > 2u) return ERR_ATTR_FLAGS;
            out.has_origin = true;
            out.origin = v[0];
            break;
        case ATTR_AS_PATH: {
            out.has_as_path = true;
            size_t ap = 0u;
            while (ap < alen) {
                if (ap + 2u > alen || out.as_seg_count >= 6u) return ERR_BAD_AS_PATH;
                uint8_t stype = v[ap++];
                uint8_t scnt  = v[ap++];
                if (stype < 1u || stype > 4u || scnt == 0u || scnt > 16u) return ERR_BAD_AS_PATH;
                if (ap + scnt * 4u > alen) return ERR_BAD_AS_PATH;
                AsSegment &seg = out.as_segs[out.as_seg_count++];
                seg.type = stype;
                seg.count = scnt;
                for (uint8_t k = 0; k < scnt; ++k) {
                    seg.asns[k] = get_u32(v + ap + k * 4u);
                }
                ap += scnt * 4u;
            }
            break;
        }
        case ATTR_NEXT_HOP:
            out.has_next_hop = true;
            memcpy(out.next_hop, v, 4u);
            break;
        case ATTR_MED:
            out.has_med = true;
            out.med = get_u32(v);
            break;
        case ATTR_LOCAL_PREF:
            out.has_local_pref = true;
            out.local_pref = get_u32(v);
            break;
        case ATTR_ATOMIC_AGGREGATE:
            out.atomic_aggregate = true;
            break;
        case ATTR_AGGREGATOR:
            out.has_aggregator = true;
            out.agg_asn = get_u32(v);
            memcpy(out.agg_ip, v + 4u, 4u);
            break;
        case ATTR_COMMUNITIES:
            if ((alen & 3u) != 0u || alen / 4u > 16u) return ERR_BAD_LENGTH;
            out.comm_count = static_cast<uint8_t>(alen / 4u);
            for (uint8_t i = 0; i < out.comm_count; ++i) {
                out.comms[i] = get_u32(v + i * 4u);
            }
            break;
        case ATTR_ORIGINATOR_ID:
            out.has_originator_id = true;
            memcpy(out.originator_id, v, 4u);
            break;
        case ATTR_CLUSTER_LIST:
            if ((alen & 3u) != 0u || alen / 4u > 8u) return ERR_BAD_LENGTH;
            out.cluster_count = static_cast<uint8_t>(alen / 4u);
            for (uint8_t i = 0; i < out.cluster_count; ++i) {
                out.clusters[i] = get_u32(v + i * 4u);
            }
            break;
        case ATTR_MP_REACH_NLRI: {
            if (alen < 5u) return ERR_BAD_MP;
            uint16_t afi = get_u16(v);
            uint8_t safi = v[2];
            uint8_t nh_len = v[3];
            if (afi != AFI_IPV6 || safi != SAFI_UNICAST || (nh_len != 16u && nh_len != 32u)) {
                return ERR_BAD_MP;
            }
            if (4u + nh_len + 1u > alen) return ERR_BAD_MP;
            if (v[4u + nh_len] != 0u) return ERR_BAD_MP; // SNPA must be 0
            out.has_mp_reach = true;
            out.mp_reach_afi = afi;
            out.mp_reach_safi = safi;
            out.mp_nh_len = nh_len;
            memcpy(out.mp_nh, v + 4u, nh_len);
            Status st = decode_v6_prefixes(
                v + 5u + nh_len, alen - (5u + nh_len),
                out.mp_reach_nlri, 16u, out.mp_reach_count);
            if (st != OK) return st;
            break;
        }
        case ATTR_MP_UNREACH_NLRI: {
            if (alen < 3u) return ERR_BAD_MP;
            uint16_t afi = get_u16(v);
            uint8_t safi = v[2];
            if (afi != AFI_IPV6 || safi != SAFI_UNICAST) return ERR_BAD_MP;
            out.has_mp_unreach = true;
            out.mp_unreach_afi = afi;
            out.mp_unreach_safi = safi;
            Status st = decode_v6_prefixes(
                v + 3u, alen - 3u, out.mp_unreach_nlri, 16u, out.mp_unreach_count);
            if (st != OK) return st;
            break;
        }
        case ATTR_LARGE_COMM:
            if ((alen % 12u) != 0u || alen / 12u > 8u) return ERR_BAD_LENGTH;
            out.large_comm_count = static_cast<uint8_t>(alen / 12u);
            for (uint8_t i = 0; i < out.large_comm_count; ++i) {
                const uint8_t *lc = v + i * 12u;
                out.large_comms[i].global_admin = get_u32(lc);
                out.large_comms[i].local_data1  = get_u32(lc + 4u);
                out.large_comms[i].local_data2  = get_u32(lc + 8u);
            }
            break;
        default:
            break;
    }

    __attribute__((musttail))
    return parse_attr_step(pa, pos + hdr_len + alen, pa_len, seen_mask, out);
}

Status decode_and_validate_update(const uint8_t *wire, size_t len, UpdateMessage &out) {
    memset(&out, 0, sizeof(out));
    if (len < 23u) return ERR_TRUNCATED;
    for (size_t i = 0; i < 16u; ++i) {
        if (wire[i] != 0xFFu) return ERR_BAD_MARKER;
    }
    uint16_t msg_len = get_u16(wire + 16u);
    if (msg_len < 23u || msg_len > 4096u || msg_len != len) return ERR_BAD_LENGTH;
    if (wire[18] != 2u) return ERR_BAD_TYPE;

    size_t pos = 19u;
    uint16_t wd_len = get_u16(wire + pos);
    pos += 2u;
    if (pos + wd_len + 2u > msg_len) return ERR_TRUNCATED;
    if (wd_len > 0u) {
        Status st = decode_v4_prefixes(wire + pos, wd_len, out.withdrawn, 16u, out.withdrawn_count);
        if (st != OK) return st;
        pos += wd_len;
    }

    uint16_t pa_len = get_u16(wire + pos);
    pos += 2u;
    if (pos + pa_len > msg_len) return ERR_TRUNCATED;
    if (pa_len > 0u) {
        uint64_t seen_mask[4] = {0, 0, 0, 0};
        Status st = parse_attr_step(wire + pos, 0u, pa_len, seen_mask, out);
        if (st != OK) return st;
        pos += pa_len;
    }

    if (pos < msg_len) {
        Status st = decode_v4_prefixes(wire + pos, msg_len - pos, out.nlri, 16u, out.nlri_count);
        if (st != OK) return st;
    }

    // RFC 4271 Section 6.3: mandatory well-known attributes when NLRI present
    if (out.nlri_count > 0u) {
        if (!out.has_origin || !out.has_as_path || !out.has_next_hop) {
            return ERR_MISSING_MANDATORY;
        }
    }
    if (out.has_mp_reach && out.mp_reach_count > 0u) {
        if (!out.has_origin || !out.has_as_path) {
            return ERR_MISSING_MANDATORY;
        }
    }
    return OK;
}

bool messages_equal(const UpdateMessage &a, const UpdateMessage &b) {
    return memcmp(&a, &b, sizeof(UpdateMessage)) == 0;
}

void apply_to_rib(const UpdateMessage &msg) {
    uint64_t as_hash = XXH64(msg.as_segs, sizeof(AsSegment) * msg.as_seg_count, 0x42475034ULL);
    int32_t lpref = msg.has_local_pref ? static_cast<int32_t>(msg.local_pref) : 100;
    int32_t med   = msg.has_med ? static_cast<int32_t>(msg.med) : 0;

    for (uint16_t i = 0; i < msg.withdrawn_count; ++i) {
        bgp_mm_upsert_route(1, msg.withdrawn[i].plen, msg.withdrawn[i].bytes, nullptr, 0, 0ULL, 0, 0, 0);
    }
    for (uint16_t i = 0; i < msg.nlri_count; ++i) {
        bgp_mm_upsert_route(1, msg.nlri[i].plen, msg.nlri[i].bytes, msg.next_hop, 4, as_hash, lpref, med, 1);
    }
    if (msg.has_mp_reach) {
        for (uint16_t i = 0; i < msg.mp_reach_count; ++i) {
            bgp_mm_upsert_route(2, msg.mp_reach_nlri[i].plen, msg.mp_reach_nlri[i].bytes,
                                msg.mp_nh, msg.mp_nh_len, as_hash, lpref, med, 1);
        }
    }
    if (msg.has_mp_unreach) {
        for (uint16_t i = 0; i < msg.mp_unreach_count; ++i) {
            bgp_mm_upsert_route(2, msg.mp_unreach_nlri[i].plen, msg.mp_unreach_nlri[i].bytes,
                                nullptr, 0, 0ULL, 0, 0, 0);
        }
    }
}

} // namespace bgp4
