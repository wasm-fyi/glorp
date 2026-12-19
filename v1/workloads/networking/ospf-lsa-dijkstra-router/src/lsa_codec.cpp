#include "lsa_codec.hpp"

namespace ospf {

static inline void put_be16(uint8_t *p, uint16_t v) {
    p[0] = uint8_t(v >> 8);
    p[1] = uint8_t(v & 0xFFu);
}

static inline void put_be32(uint8_t *p, uint32_t v) {
    p[0] = uint8_t(v >> 24);
    p[1] = uint8_t((v >> 16) & 0xFFu);
    p[2] = uint8_t((v >> 8) & 0xFFu);
    p[3] = uint8_t(v & 0xFFu);
}

static inline uint16_t get_be16(const uint8_t *p) {
    return uint16_t((uint16_t(p[0]) << 8) | uint16_t(p[1]));
}

static inline uint32_t get_be32(const uint8_t *p) {
    return (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) |
           (uint32_t(p[2]) << 8)  | uint32_t(p[3]);
}

/*
 * RFC 2328 Appendix B / RFC 905 Fletcher-16 Checksum over LSA bytes[2..len-1],
 * with checksum bytes at offset 16..17 (relative to start of LSA, so index 14..15 in slice).
 */
uint16_t compute_lsa_fletcher16(uint8_t *lsa_bytes, uint16_t len) {
    if (len < LSA_HDR_LEN) return 0u;
    lsa_bytes[16] = 0u;
    lsa_bytes[17] = 0u;

    int32_t c0 = 0;
    int32_t c1 = 0;
    for (uint16_t i = 2u; i < len; i++) {
        c0 = (c0 + lsa_bytes[i]) % 255;
        c1 = (c1 + c0) % 255;
    }

    int32_t mul = int32_t(len - 17u); /* length - checksum_offset (1-based offset 15 in bytes[2..]) */
    int32_t x = ((mul * c0 - c1) % 255);
    if (x <= 0) x += 255;
    int32_t y = 510 - c0 - x;
    if (y > 255) y -= 255;

    lsa_bytes[16] = uint8_t(x);
    lsa_bytes[17] = uint8_t(y);
    return uint16_t((uint16_t(x) << 8) | uint16_t(y));
}

bool verify_lsa_fletcher16(const uint8_t *lsa_bytes, uint16_t len) {
    if (len < LSA_HDR_LEN) return false;
    int32_t c0 = 0;
    int32_t c1 = 0;
    for (uint16_t i = 2u; i < len; i++) {
        c0 = (c0 + lsa_bytes[i]) % 255;
        c1 = (c1 + c0) % 255;
    }
    return c0 == 0 && c1 == 0;
}

uint16_t compute_ospf_pkt_checksum(const uint8_t *pkt, uint16_t len) {
    uint32_t sum = 0u;
    for (uint16_t i = 0u; i + 1u < len; i += 2u) {
        /* Skip checksum field (12..13) and 8-byte authentication field (16..23) */
        if (i == 12u || (i >= 16u && i < 24u)) continue;
        sum += get_be16(pkt + i);
    }
    if (len & 1u) {
        sum += uint32_t(pkt[len - 1u]) << 8;
    }
    while (sum >> 16) {
        sum = (sum & 0xFFFFu) + (sum >> 16);
    }
    return uint16_t(~sum);
}

uint16_t encode_lsa(uint8_t *buf, uint16_t cap, const ParsedLsa &lsa) {
    uint16_t body_len = 0u;
    switch (lsa.hdr.ls_type) {
        case LSA_TYPE_ROUTER:
            body_len = uint16_t(4u + lsa.body.router.num_links * 12u);
            break;
        case LSA_TYPE_NETWORK:
            body_len = uint16_t(4u + lsa.body.network.num_attached * 4u);
            break;
        case LSA_TYPE_SUMMARY_NET:
        case LSA_TYPE_SUMMARY_ASBR:
            body_len = 8u;
            break;
        case LSA_TYPE_AS_EXTERNAL:
            body_len = 16u;
            break;
        default:
            return 0u;
    }

    uint16_t total = uint16_t(LSA_HDR_LEN + body_len);
    if (total > cap) return 0u;

    /* 20-byte LSA Header */
    put_be16(buf + 0, lsa.hdr.ls_age);
    buf[2] = lsa.hdr.options;
    buf[3] = lsa.hdr.ls_type;
    put_be32(buf + 4, lsa.hdr.link_state_id);
    put_be32(buf + 8, lsa.hdr.adv_router);
    put_be32(buf + 12, lsa.hdr.ls_seq);
    put_be16(buf + 16, 0u); /* filled by Fletcher-16 */
    put_be16(buf + 18, total);

    uint8_t *b = buf + LSA_HDR_LEN;
    switch (lsa.hdr.ls_type) {
        case LSA_TYPE_ROUTER:
            b[0] = lsa.body.router.flags;
            b[1] = 0u;
            put_be16(b + 2, lsa.body.router.num_links);
            for (uint16_t i = 0; i < lsa.body.router.num_links; i++) {
                uint8_t *lp = b + 4u + i * 12u;
                const RouterLink &rl = lsa.body.router.links[i];
                put_be32(lp + 0, rl.link_id);
                put_be32(lp + 4, rl.link_data);
                lp[8] = rl.type;
                lp[9] = rl.num_tos;
                put_be16(lp + 10, rl.metric);
            }
            break;

        case LSA_TYPE_NETWORK:
            put_be32(b + 0, lsa.body.network.network_mask);
            for (uint16_t i = 0; i < lsa.body.network.num_attached; i++) {
                put_be32(b + 4u + i * 4u, lsa.body.network.attached_routers[i]);
            }
            break;

        case LSA_TYPE_SUMMARY_NET:
        case LSA_TYPE_SUMMARY_ASBR:
            put_be32(b + 0, lsa.body.summary.network_mask);
            put_be32(b + 4, lsa.body.summary.metric & 0x00FFFFFFu);
            break;

        case LSA_TYPE_AS_EXTERNAL:
            put_be32(b + 0, lsa.body.external.network_mask);
            put_be32(b + 4, (uint32_t(lsa.body.external.e_bit ? 1u : 0u) << 31) |
                            (lsa.body.external.metric & 0x00FFFFFFu));
            put_be32(b + 8, lsa.body.external.forwarding_addr);
            put_be32(b + 12, lsa.body.external.external_tag);
            break;
    }

    compute_lsa_fletcher16(buf, total);
    return total;
}

bool decode_lsa(const uint8_t *buf, uint16_t avail, uint32_t area_id, ParsedLsa &out, uint16_t &consumed) {
    if (avail < LSA_HDR_LEN) return false;
    memset(&out, 0, sizeof(out));

    out.hdr.ls_age        = get_be16(buf + 0);
    out.hdr.options       = buf[2];
    out.hdr.ls_type       = buf[3];
    out.hdr.link_state_id = get_be32(buf + 4);
    out.hdr.adv_router    = get_be32(buf + 8);
    out.hdr.ls_seq        = get_be32(buf + 12);
    out.hdr.ls_checksum   = get_be16(buf + 16);
    out.hdr.length        = get_be16(buf + 18);
    out.area_id           = (out.hdr.ls_type == LSA_TYPE_AS_EXTERNAL) ? 0u : area_id;

    if (out.hdr.length < LSA_HDR_LEN || out.hdr.length > avail) return false;
    if (out.hdr.ls_age > LSA_MAX_AGE) out.hdr.ls_age = LSA_MAX_AGE;
    if (!verify_lsa_fletcher16(buf, out.hdr.length)) return false;

    const uint8_t *b = buf + LSA_HDR_LEN;
    uint16_t blen = uint16_t(out.hdr.length - LSA_HDR_LEN);

    switch (out.hdr.ls_type) {
        case LSA_TYPE_ROUTER: {
            if (blen < 4u) return false;
            out.body.router.flags = b[0];
            uint16_t nlinks = get_be16(b + 2);
            if (uint16_t(4u + nlinks * 12u) > blen || nlinks > MAX_ROUTER_LINKS) return false;
            out.body.router.num_links = nlinks;
            uint16_t off = 4u;
            for (uint16_t i = 0; i < nlinks; i++) {
                if (off + 12u > blen) return false;
                RouterLink &rl = out.body.router.links[i];
                rl.link_id   = get_be32(b + off + 0);
                rl.link_data = get_be32(b + off + 4);
                rl.type      = b[off + 8];
                rl.num_tos   = b[off + 9];
                rl.metric    = get_be16(b + off + 10);
                off = uint16_t(off + 12u + uint16_t(rl.num_tos) * 4u);
            }
            break;
        }

        case LSA_TYPE_NETWORK: {
            if (blen < 8u || ((blen - 4u) & 3u) != 0u) return false;
            out.body.network.network_mask = get_be32(b + 0);
            uint16_t natt = uint16_t((blen - 4u) >> 2);
            if (natt > MAX_NET_ATTACHED) return false;
            out.body.network.num_attached = natt;
            for (uint16_t i = 0; i < natt; i++) {
                out.body.network.attached_routers[i] = get_be32(b + 4u + i * 4u);
            }
            break;
        }

        case LSA_TYPE_SUMMARY_NET:
        case LSA_TYPE_SUMMARY_ASBR:
            if (blen < 8u) return false;
            out.body.summary.network_mask = get_be32(b + 0);
            out.body.summary.metric       = get_be32(b + 4) & 0x00FFFFFFu;
            break;

        case LSA_TYPE_AS_EXTERNAL: {
            if (blen < 16u) return false;
            out.body.external.network_mask    = get_be32(b + 0);
            uint32_t em                       = get_be32(b + 4);
            out.body.external.e_bit           = uint8_t((em >> 31) & 1u);
            out.body.external.metric          = em & 0x00FFFFFFu;
            out.body.external.forwarding_addr = get_be32(b + 8);
            out.body.external.external_tag    = get_be32(b + 12);
            break;
        }

        default:
            return false;
    }

    consumed = out.hdr.length;
    return true;
}

uint16_t encode_lsu_packet(uint8_t *buf, uint16_t cap, uint32_t src_router_id, uint32_t area_id,
                           const ParsedLsa *lsas, uint32_t count) {
    if (cap < OSPF_HDR_LEN + 4u) return 0u;
    memset(buf, 0, OSPF_HDR_LEN);
    uint16_t pos = uint16_t(OSPF_HDR_LEN + 4u);
    put_be32(buf + OSPF_HDR_LEN, count);

    for (uint32_t i = 0; i < count; i++) {
        uint16_t n = encode_lsa(buf + pos, uint16_t(cap - pos), lsas[i]);
        if (n == 0u) return 0u;
        pos = uint16_t(pos + n);
    }

    buf[0] = OSPF_VERSION;
    buf[1] = OSPF_PKT_LSU;
    put_be16(buf + 2, pos);
    put_be32(buf + 4, src_router_id);
    put_be32(buf + 8, area_id);
    put_be16(buf + 12, 0u);
    put_be16(buf + 14, 0u); /* AuType = 0 */
    uint16_t csum = compute_ospf_pkt_checksum(buf, pos);
    put_be16(buf + 12, csum);
    return pos;
}

bool decode_lsu_packet(const uint8_t *buf, uint16_t len, OspfHeader &hdr, Vec<ParsedLsa> &out_lsas) {
    out_lsas.clear();
    if (len < OSPF_HDR_LEN + 4u) return false;
    hdr.version   = buf[0];
    hdr.type      = buf[1];
    hdr.length    = get_be16(buf + 2);
    hdr.router_id = get_be32(buf + 4);
    hdr.area_id   = get_be32(buf + 8);
    hdr.checksum  = get_be16(buf + 12);
    hdr.au_type   = get_be16(buf + 14);

    if (hdr.version != OSPF_VERSION || hdr.type != OSPF_PKT_LSU) return false;
    if (hdr.length < OSPF_HDR_LEN + 4u || hdr.length > len) return false;
    if (compute_ospf_pkt_checksum(buf, hdr.length) != hdr.checksum) return false;

    uint32_t num_lsas = get_be32(buf + OSPF_HDR_LEN);
    uint16_t pos = uint16_t(OSPF_HDR_LEN + 4u);
    for (uint32_t i = 0; i < num_lsas; i++) {
        ParsedLsa lsa;
        uint16_t used = 0u;
        if (!decode_lsa(buf + pos, uint16_t(hdr.length - pos), hdr.area_id, lsa, used)) {
            return false;
        }
        out_lsas.push_back(lsa);
        pos = uint16_t(pos + used);
    }
    return pos == hdr.length;
}

} /* namespace ospf */
