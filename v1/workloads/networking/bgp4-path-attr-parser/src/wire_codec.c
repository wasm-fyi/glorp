#include "bgp_types.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static inline void put_be16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)(v & 0xFFu);
}

static inline void put_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)((v >> 16) & 0xFFu);
    p[2] = (uint8_t)((v >> 8) & 0xFFu);
    p[3] = (uint8_t)(v & 0xFFu);
}

static inline uint16_t get_be16(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
}

static inline uint32_t get_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8)  | (uint32_t)p[3];
}

static void write_bgp_header(uint8_t *buf, uint16_t total_len, uint8_t msg_type) {
    memset(buf, 0xFF, 16);
    put_be16(buf + 16, total_len);
    buf[18] = msg_type;
}

static void set_err(BgpNotifyMsg *err, uint8_t code, uint8_t subcode) {
    if (!err) return;
    err->err_code = code;
    err->err_subcode = subcode;
    err->data_len = 0;
}

static uint16_t encode_prefix(uint8_t *buf, uint16_t cap, BgpPrefix pfx) {
    uint8_t octets = (uint8_t)((pfx.len + 7u) >> 3);
    if ((uint16_t)(1u + octets) > cap) return 0u;
    uint32_t masked = bgp_mask_ipv4(pfx.addr, pfx.len);
    buf[0] = pfx.len;
    if (octets >= 1u) buf[1] = (uint8_t)(masked >> 24);
    if (octets >= 2u) buf[2] = (uint8_t)((masked >> 16) & 0xFFu);
    if (octets >= 3u) buf[3] = (uint8_t)((masked >> 8) & 0xFFu);
    if (octets >= 4u) buf[4] = (uint8_t)(masked & 0xFFu);
    return (uint16_t)(1u + octets);
}

static bool decode_prefix(const uint8_t *buf, uint16_t avail, uint16_t *consumed, BgpPrefix *out) {
    if (avail < 1u) return false;
    uint8_t plen = buf[0];
    if (plen > 32u) return false;
    uint8_t octets = (uint8_t)((plen + 7u) >> 3);
    if (avail < (uint16_t)(1u + octets)) return false;
    uint32_t addr = 0u;
    if (octets >= 1u) addr |= (uint32_t)buf[1] << 24;
    if (octets >= 2u) addr |= (uint32_t)buf[2] << 16;
    if (octets >= 3u) addr |= (uint32_t)buf[3] << 8;
    if (octets >= 4u) addr |= (uint32_t)buf[4];
    out->addr = bgp_mask_ipv4(addr, plen);
    out->len = plen;
    *consumed = (uint16_t)(1u + octets);
    return true;
}

uint16_t bgp_encode_keepalive(uint8_t *buf, uint16_t cap) {
    if (cap < BGP_HEADER_LEN) return 0u;
    write_bgp_header(buf, BGP_HEADER_LEN, BGP_MSG_KEEPALIVE);
    return BGP_HEADER_LEN;
}

uint16_t bgp_encode_notification(uint8_t *buf, uint16_t cap, const BgpNotifyMsg *msg) {
    uint16_t total = (uint16_t)(BGP_HEADER_LEN + 2u + msg->data_len);
    if (cap < total) return 0u;
    write_bgp_header(buf, total, BGP_MSG_NOTIFICATION);
    buf[19] = msg->err_code;
    buf[20] = msg->err_subcode;
    if (msg->data_len > 0u) {
        memcpy(buf + 21, msg->data, msg->data_len);
    }
    return total;
}

uint16_t bgp_encode_open(uint8_t *buf, uint16_t cap, const BgpOpenMsg *msg) {
    if (cap < 64u) return 0u;
    uint8_t opt_buf[64];
    uint16_t opt_len = 0u;

    /* Build Capability Optional Parameter (RFC 5492) */
    uint8_t caps[48];
    uint16_t clen = 0u;
    if (msg->cap_mp_ipv4) {
        caps[clen++] = BGP_CAP_MP_EXT;
        caps[clen++] = 4u;
        put_be16(caps + clen, 1u); clen += 2u; /* AFI=IPv4 */
        caps[clen++] = 0u;
        caps[clen++] = 1u;                     /* SAFI=Unicast */
    }
    if (msg->cap_mp_ipv6) {
        caps[clen++] = BGP_CAP_MP_EXT;
        caps[clen++] = 4u;
        put_be16(caps + clen, 2u); clen += 2u; /* AFI=IPv6 */
        caps[clen++] = 0u;
        caps[clen++] = 1u;
    }
    if (msg->cap_route_refresh) {
        caps[clen++] = BGP_CAP_ROUTE_REFRESH;
        caps[clen++] = 0u;
    }
    if (msg->cap_4byte_as) {
        caps[clen++] = BGP_CAP_FOUR_OCTET_AS;
        caps[clen++] = 4u;
        put_be32(caps + clen, msg->asn_4byte);
        clen += 4u;
    }
    if (msg->cap_graceful_restart) {
        caps[clen++] = BGP_CAP_GRACEFUL_RESTART;
        caps[clen++] = 2u;
        put_be16(caps + clen, 120u); /* 120s restart time */
        clen += 2u;
    }
    if (clen > 0u) {
        opt_buf[opt_len++] = BGP_OPT_CAPABILITY;
        opt_buf[opt_len++] = (uint8_t)clen;
        memcpy(opt_buf + opt_len, caps, clen);
        opt_len = (uint16_t)(opt_len + clen);
    }

    uint16_t total = (uint16_t)(BGP_HEADER_LEN + 10u + opt_len);
    if (total > cap) return 0u;
    write_bgp_header(buf, total, BGP_MSG_OPEN);
    buf[19] = msg->version;
    put_be16(buf + 20, msg->my_as_16);
    put_be16(buf + 22, msg->hold_time);
    put_be32(buf + 24, msg->bgp_id);
    buf[28] = (uint8_t)opt_len;
    if (opt_len > 0u) memcpy(buf + 29, opt_buf, opt_len);
    return total;
}

static uint16_t write_attr_hdr(uint8_t *p, uint8_t flags, uint8_t code, uint16_t vlen) {
    if (vlen > 255u) {
        p[0] = (uint8_t)(flags | BGP_ATTR_FLAG_EXTLEN);
        p[1] = code;
        put_be16(p + 2, vlen);
        return 4u;
    } else {
        p[0] = (uint8_t)(flags & ~BGP_ATTR_FLAG_EXTLEN);
        p[1] = code;
        p[2] = (uint8_t)vlen;
        return 3u;
    }
}

uint16_t bgp_encode_update(uint8_t *buf, uint16_t cap, const BgpUpdateMsg *msg, bool use_4byte_as) {
    if (cap < BGP_HEADER_LEN + 4u) return 0u;
    uint16_t pos = BGP_HEADER_LEN + 2u; /* leave room for withdrawn_len */

    /* 1. Withdrawn Routes */
    uint16_t w_start = pos;
    for (uint16_t i = 0; i < msg->withdrawn_count; i++) {
        uint16_t n = encode_prefix(buf + pos, (uint16_t)(cap - pos), msg->withdrawn[i]);
        if (n == 0u) return 0u;
        pos = (uint16_t)(pos + n);
    }
    uint16_t withdrawn_bytes = (uint16_t)(pos - w_start);
    put_be16(buf + BGP_HEADER_LEN, withdrawn_bytes);

    if (pos + 2u > cap) return 0u;
    uint16_t attr_len_pos = pos;
    pos += 2u;
    uint16_t attr_start = pos;

    /* 2. Path Attributes (only if NLRI present or explicitly requested) */
    if (msg->has_attrs || msg->nlri_count > 0u) {
        const BgpPathAttr *a = &msg->attr;

        /* ORIGIN (Well-known Mandatory) */
        if (pos + 4u > cap) return 0u;
        pos = (uint16_t)(pos + write_attr_hdr(buf + pos, BGP_ATTR_FLAG_TRANS, BGP_ATTR_ORIGIN, 1u));
        buf[pos++] = a->origin;

        /* AS_PATH (Well-known Mandatory) */
        uint16_t as_val_len = 0u;
        uint8_t as_size = use_4byte_as ? 4u : 2u;
        for (uint8_t s = 0; s < a->as_path.seg_count; s++) {
            as_val_len = (uint16_t)(as_val_len + 2u + (uint16_t)a->as_path.segs[s].count * as_size);
        }
        if (pos + 4u + as_val_len > cap) return 0u;
        pos = (uint16_t)(pos + write_attr_hdr(buf + pos, BGP_ATTR_FLAG_TRANS, BGP_ATTR_AS_PATH, as_val_len));
        for (uint8_t s = 0; s < a->as_path.seg_count; s++) {
            const BgpAsSegment *seg = &a->as_path.segs[s];
            buf[pos++] = seg->type;
            buf[pos++] = seg->count;
            for (uint8_t k = 0; k < seg->count; k++) {
                if (use_4byte_as) {
                    put_be32(buf + pos, seg->asns[k]);
                    pos += 4u;
                } else {
                    uint16_t as16 = (seg->asns[k] > 65535u) ? BGP_AS_TRANS : (uint16_t)seg->asns[k];
                    put_be16(buf + pos, as16);
                    pos += 2u;
                }
            }
        }

        /* NEXT_HOP (Well-known Mandatory) */
        if (pos + 7u > cap) return 0u;
        pos = (uint16_t)(pos + write_attr_hdr(buf + pos, BGP_ATTR_FLAG_TRANS, BGP_ATTR_NEXT_HOP, 4u));
        put_be32(buf + pos, a->next_hop);
        pos += 4u;

        /* MULTI_EXIT_DISC (Optional Non-Transitive) */
        if (a->has_med) {
            if (pos + 7u > cap) return 0u;
            pos = (uint16_t)(pos + write_attr_hdr(buf + pos, BGP_ATTR_FLAG_OPTIONAL, BGP_ATTR_MULTI_EXIT_DISC, 4u));
            put_be32(buf + pos, a->med);
            pos += 4u;
        }

        /* LOCAL_PREF (Well-known Discretionary) */
        if (a->has_local_pref) {
            if (pos + 7u > cap) return 0u;
            pos = (uint16_t)(pos + write_attr_hdr(buf + pos, BGP_ATTR_FLAG_TRANS, BGP_ATTR_LOCAL_PREF, 4u));
            put_be32(buf + pos, a->local_pref);
            pos += 4u;
        }

        /* ATOMIC_AGGREGATE */
        if (a->atomic_aggregate) {
            if (pos + 3u > cap) return 0u;
            pos = (uint16_t)(pos + write_attr_hdr(buf + pos, BGP_ATTR_FLAG_TRANS, BGP_ATTR_ATOMIC_AGGREGATE, 0u));
        }

        /* AGGREGATOR */
        if (a->has_aggregator) {
            uint16_t ag_len = use_4byte_as ? 8u : 6u;
            if (pos + 3u + ag_len > cap) return 0u;
            pos = (uint16_t)(pos + write_attr_hdr(buf + pos, BGP_ATTR_FLAG_OPTIONAL | BGP_ATTR_FLAG_TRANS,
                                                  BGP_ATTR_AGGREGATOR, ag_len));
            if (use_4byte_as) {
                put_be32(buf + pos, a->aggregator_as);
                pos += 4u;
            } else {
                put_be16(buf + pos, (a->aggregator_as > 65535u) ? BGP_AS_TRANS : (uint16_t)a->aggregator_as);
                pos += 2u;
            }
            put_be32(buf + pos, a->aggregator_ip);
            pos += 4u;
        }

        /* COMMUNITIES (RFC 1997) */
        if (a->comm_count > 0u) {
            uint16_t clen = (uint16_t)a->comm_count * 4u;
            if (pos + 4u + clen > cap) return 0u;
            pos = (uint16_t)(pos + write_attr_hdr(buf + pos, BGP_ATTR_FLAG_OPTIONAL | BGP_ATTR_FLAG_TRANS,
                                                  BGP_ATTR_COMMUNITIES, clen));
            for (uint8_t c = 0; c < a->comm_count; c++) {
                put_be32(buf + pos, a->communities[c]);
                pos += 4u;
            }
        }

        /* ORIGINATOR_ID (RFC 4456) */
        if (a->has_originator_id) {
            if (pos + 7u > cap) return 0u;
            pos = (uint16_t)(pos + write_attr_hdr(buf + pos, BGP_ATTR_FLAG_OPTIONAL, BGP_ATTR_ORIGINATOR_ID, 4u));
            put_be32(buf + pos, a->originator_id);
            pos += 4u;
        }

        /* CLUSTER_LIST (RFC 4456) */
        if (a->cluster_count > 0u) {
            uint16_t clen = (uint16_t)a->cluster_count * 4u;
            if (pos + 4u + clen > cap) return 0u;
            pos = (uint16_t)(pos + write_attr_hdr(buf + pos, BGP_ATTR_FLAG_OPTIONAL, BGP_ATTR_CLUSTER_LIST, clen));
            for (uint8_t c = 0; c < a->cluster_count; c++) {
                put_be32(buf + pos, a->clusters[c]);
                pos += 4u;
            }
        }
    }

    uint16_t attr_bytes = (uint16_t)(pos - attr_start);
    put_be16(buf + attr_len_pos, attr_bytes);

    /* 3. NLRI */
    for (uint16_t i = 0; i < msg->nlri_count; i++) {
        uint16_t n = encode_prefix(buf + pos, (uint16_t)(cap - pos), msg->nlri[i]);
        if (n == 0u) return 0u;
        pos = (uint16_t)(pos + n);
    }

    if (pos > BGP_MAX_MSG_LEN) return 0u;
    write_bgp_header(buf, pos, BGP_MSG_UPDATE);
    return pos;
}

bool bgp_decode_header(const uint8_t *buf, uint16_t len, uint8_t *out_type, uint16_t *out_msg_len, BgpNotifyMsg *err) {
    if (len < BGP_HEADER_LEN) {
        set_err(err, BGP_ERR_HEADER, 2u); /* Bad Message Length */
        return false;
    }
    for (uint32_t i = 0; i < 16u; i++) {
        if (buf[i] != 0xFFu) {
            set_err(err, BGP_ERR_HEADER, 1u); /* Connection Not Synchronized */
            return false;
        }
    }
    uint16_t mlen = get_be16(buf + 16);
    uint8_t mtype = buf[18];
    if (mlen < BGP_HEADER_LEN || mlen > BGP_MAX_MSG_LEN || mlen > len) {
        set_err(err, BGP_ERR_HEADER, 2u);
        return false;
    }
    if (mtype < BGP_MSG_OPEN || mtype > BGP_MSG_ROUTE_REFRESH) {
        set_err(err, BGP_ERR_HEADER, 3u); /* Bad Message Type */
        return false;
    }
    *out_type = mtype;
    *out_msg_len = mlen;
    return true;
}

bool bgp_decode_open(const uint8_t *buf, uint16_t msg_len, BgpOpenMsg *out, BgpNotifyMsg *err) {
    memset(out, 0, sizeof(*out));
    if (msg_len < BGP_HEADER_LEN + 10u) {
        set_err(err, BGP_ERR_HEADER, 2u);
        return false;
    }
    out->version = buf[19];
    if (out->version != BGP_VERSION_4) {
        set_err(err, BGP_ERR_OPEN, 1u); /* Unsupported Version Number */
        return false;
    }
    out->my_as_16 = get_be16(buf + 20);
    out->hold_time = get_be16(buf + 22);
    out->bgp_id = get_be32(buf + 24);
    uint8_t opt_len = buf[28];

    if (out->hold_time == 1u || out->hold_time == 2u) {
        set_err(err, BGP_ERR_OPEN, 6u); /* Unacceptable Hold Time */
        return false;
    }
    if (out->bgp_id == 0u || out->bgp_id == 0xFFFFFFFFu) {
        set_err(err, BGP_ERR_OPEN, 3u); /* Bad BGP Identifier */
        return false;
    }
    if ((uint16_t)(BGP_HEADER_LEN + 10u + opt_len) != msg_len) {
        set_err(err, BGP_ERR_OPEN, 4u); /* Unsupported Optional Parameter */
        return false;
    }

    out->asn_4byte = (uint32_t)out->my_as_16;
    uint16_t pos = BGP_HEADER_LEN + 10u;
    uint16_t end = msg_len;
    while (pos < end) {
        if (pos + 2u > end) {
            set_err(err, BGP_ERR_OPEN, 4u);
            return false;
        }
        uint8_t ptype = buf[pos++];
        uint8_t plen = buf[pos++];
        if ((uint16_t)(pos + plen) > end) {
            set_err(err, BGP_ERR_OPEN, 4u);
            return false;
        }
        if (ptype == BGP_OPT_CAPABILITY) {
            uint16_t cpos = pos;
            uint16_t cend = (uint16_t)(pos + plen);
            while (cpos < cend) {
                if (cpos + 2u > cend) {
                    set_err(err, BGP_ERR_OPEN, 7u);
                    return false;
                }
                uint8_t ccode = buf[cpos++];
                uint8_t clen = buf[cpos++];
                if ((uint16_t)(cpos + clen) > cend) {
                    set_err(err, BGP_ERR_OPEN, 7u);
                    return false;
                }
                if (ccode == BGP_CAP_MP_EXT && clen == 4u) {
                    uint16_t afi = get_be16(buf + cpos);
                    uint8_t safi = buf[cpos + 3u];
                    if (afi == 1u && safi == 1u) out->cap_mp_ipv4 = 1u;
                    if (afi == 2u && safi == 1u) out->cap_mp_ipv6 = 1u;
                } else if (ccode == BGP_CAP_ROUTE_REFRESH && clen == 0u) {
                    out->cap_route_refresh = 1u;
                } else if (ccode == BGP_CAP_FOUR_OCTET_AS && clen == 4u) {
                    out->cap_4byte_as = 1u;
                    out->asn_4byte = get_be32(buf + cpos);
                } else if (ccode == BGP_CAP_GRACEFUL_RESTART && clen >= 2u) {
                    out->cap_graceful_restart = 1u;
                } else if (ccode == BGP_CAP_ADD_PATH && clen >= 4u) {
                    out->cap_add_path = 1u;
                }
                cpos = (uint16_t)(cpos + clen);
            }
        }
        pos = (uint16_t)(pos + plen);
    }
    return true;
}

bool bgp_decode_update(const uint8_t *buf, uint16_t msg_len, bool use_4byte_as, BgpUpdateMsg *out, BgpNotifyMsg *err) {
    memset(out, 0, sizeof(*out));
    if (msg_len < BGP_HEADER_LEN + 4u) {
        set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_MALFORMED_ATTR_LIST);
        return false;
    }

    uint16_t pos = BGP_HEADER_LEN;
    uint16_t withdrawn_len = get_be16(buf + pos);
    pos += 2u;
    if ((uint16_t)(pos + withdrawn_len + 2u) > msg_len) {
        set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_MALFORMED_ATTR_LIST);
        return false;
    }

    /* 1. Decode Withdrawn Routes */
    uint16_t w_end = (uint16_t)(pos + withdrawn_len);
    while (pos < w_end) {
        uint16_t used = 0u;
        BgpPrefix pfx;
        if (!decode_prefix(buf + pos, (uint16_t)(w_end - pos), &used, &pfx)) {
            set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_INVALID_NETWORK);
            return false;
        }
        if (out->withdrawn_count < BGP_MAX_NLRI_PER_MSG) {
            out->withdrawn[out->withdrawn_count++] = pfx;
        }
        pos = (uint16_t)(pos + used);
    }

    /* 2. Decode Path Attributes */
    uint16_t attr_len = get_be16(buf + pos);
    pos += 2u;
    if ((uint16_t)(pos + attr_len) > msg_len) {
        set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_MALFORMED_ATTR_LIST);
        return false;
    }

    uint16_t attr_end = (uint16_t)(pos + attr_len);
    uint32_t seen_mask = 0u;
    bool got_origin = false, got_as_path = false, got_next_hop = false;
    BgpPathAttr *a = &out->attr;
    a->local_pref = 100u; /* RFC 4271 default */

    if (attr_len > 0u) out->has_attrs = 1u;

    while (pos < attr_end) {
        if (pos + 2u > attr_end) {
            set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_MALFORMED_ATTR_LIST);
            return false;
        }
        uint8_t flags = buf[pos++];
        uint8_t code  = buf[pos++];
        uint16_t vlen = 0u;
        if (flags & BGP_ATTR_FLAG_EXTLEN) {
            if (pos + 2u > attr_end) {
                set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_ATTR_LENGTH);
                return false;
            }
            vlen = get_be16(buf + pos);
            pos += 2u;
        } else {
            if (pos + 1u > attr_end) {
                set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_ATTR_LENGTH);
                return false;
            }
            vlen = buf[pos++];
        }
        if ((uint16_t)(pos + vlen) > attr_end) {
            set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_ATTR_LENGTH);
            return false;
        }

        /* Duplicate attribute check for codes < 32 */
        if (code < 32u) {
            if (seen_mask & (1u << code)) {
                set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_MALFORMED_ATTR_LIST);
                return false;
            }
            seen_mask |= (1u << code);
        }

        const uint8_t *val = buf + pos;
        switch (code) {
            case BGP_ATTR_ORIGIN:
                if (vlen != 1u || (flags & BGP_ATTR_FLAG_OPTIONAL) || !(flags & BGP_ATTR_FLAG_TRANS)) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_ATTR_FLAGS);
                    return false;
                }
                if (val[0] > BGP_ORIGIN_INCOMPLETE) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_INVALID_ORIGIN);
                    return false;
                }
                a->origin = val[0];
                got_origin = true;
                break;

            case BGP_ATTR_AS_PATH: {
                if ((flags & BGP_ATTR_FLAG_OPTIONAL) || !(flags & BGP_ATTR_FLAG_TRANS)) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_ATTR_FLAGS);
                    return false;
                }
                uint8_t as_sz = use_4byte_as ? 4u : 2u;
                uint16_t p = 0u;
                while (p < vlen) {
                    if (p + 2u > vlen) {
                        set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_MALFORMED_AS_PATH);
                        return false;
                    }
                    uint8_t stype = val[p++];
                    uint8_t scnt  = val[p++];
                    if (stype < BGP_AS_SET || stype > BGP_AS_CONFED_SET || scnt == 0u) {
                        set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_MALFORMED_AS_PATH);
                        return false;
                    }
                    if ((uint16_t)(p + (uint16_t)scnt * as_sz) > vlen) {
                        set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_MALFORMED_AS_PATH);
                        return false;
                    }
                    if (a->as_path.seg_count < BGP_MAX_AS_SEGMENTS) {
                        BgpAsSegment *seg = &a->as_path.segs[a->as_path.seg_count++];
                        seg->type = stype;
                        seg->count = (scnt <= BGP_MAX_AS_PER_SEG) ? scnt : BGP_MAX_AS_PER_SEG;
                        for (uint8_t k = 0; k < scnt; k++) {
                            uint32_t asn = use_4byte_as ? get_be32(val + p) : (uint32_t)get_be16(val + p);
                            p = (uint16_t)(p + as_sz);
                            if (k < BGP_MAX_AS_PER_SEG) seg->asns[k] = asn;
                        }
                    } else {
                        p = (uint16_t)(p + (uint16_t)scnt * as_sz);
                    }
                }
                got_as_path = true;
                break;
            }

            case BGP_ATTR_NEXT_HOP:
                if (vlen != 4u || (flags & BGP_ATTR_FLAG_OPTIONAL) || !(flags & BGP_ATTR_FLAG_TRANS)) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_INVALID_NEXT_HOP);
                    return false;
                }
                a->next_hop = get_be32(val);
                if (a->next_hop == 0u || a->next_hop == 0xFFFFFFFFu) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_INVALID_NEXT_HOP);
                    return false;
                }
                got_next_hop = true;
                break;

            case BGP_ATTR_MULTI_EXIT_DISC:
                if (vlen != 4u) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_ATTR_LENGTH);
                    return false;
                }
                a->has_med = 1u;
                a->med = get_be32(val);
                break;

            case BGP_ATTR_LOCAL_PREF:
                if (vlen != 4u) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_ATTR_LENGTH);
                    return false;
                }
                a->has_local_pref = 1u;
                a->local_pref = get_be32(val);
                break;

            case BGP_ATTR_ATOMIC_AGGREGATE:
                if (vlen != 0u) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_ATTR_LENGTH);
                    return false;
                }
                a->atomic_aggregate = 1u;
                break;

            case BGP_ATTR_AGGREGATOR: {
                uint16_t expected = use_4byte_as ? 8u : 6u;
                if (vlen != expected) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_ATTR_LENGTH);
                    return false;
                }
                a->has_aggregator = 1u;
                if (use_4byte_as) {
                    a->aggregator_as = get_be32(val);
                    a->aggregator_ip = get_be32(val + 4);
                } else {
                    a->aggregator_as = (uint32_t)get_be16(val);
                    a->aggregator_ip = get_be32(val + 2);
                }
                break;
            }

            case BGP_ATTR_COMMUNITIES:
                if ((vlen & 3u) != 0u) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_OPT_ATTR_ERROR);
                    return false;
                }
                for (uint16_t off = 0u; off < vlen; off += 4u) {
                    if (a->comm_count < BGP_MAX_COMMUNITIES) {
                        a->communities[a->comm_count++] = get_be32(val + off);
                    }
                }
                break;

            case BGP_ATTR_ORIGINATOR_ID:
                if (vlen != 4u) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_OPT_ATTR_ERROR);
                    return false;
                }
                a->has_originator_id = 1u;
                a->originator_id = get_be32(val);
                break;

            case BGP_ATTR_CLUSTER_LIST:
                if ((vlen & 3u) != 0u) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_OPT_ATTR_ERROR);
                    return false;
                }
                for (uint16_t off = 0u; off < vlen; off += 4u) {
                    if (a->cluster_count < BGP_MAX_CLUSTERS) {
                        a->clusters[a->cluster_count++] = get_be32(val + off);
                    }
                }
                break;

            default:
                if (!(flags & BGP_ATTR_FLAG_OPTIONAL)) {
                    set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_UNREC_WELL_KNOWN);
                    return false;
                }
                if (flags & BGP_ATTR_FLAG_TRANS) {
                    a->unknown_opt_trans_count++;
                    uint32_t h = (uint32_t)XXH64(val, vlen, ((uint64_t)code << 8) | (uint64_t)(flags | BGP_ATTR_FLAG_PARTIAL));
                    a->unknown_opt_trans_hash ^= h;
                }
                break;
        }
        pos = (uint16_t)(pos + vlen);
    }

    /* 3. Decode NLRI */
    while (pos < msg_len) {
        uint16_t used = 0u;
        BgpPrefix pfx;
        if (!decode_prefix(buf + pos, (uint16_t)(msg_len - pos), &used, &pfx)) {
            set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_INVALID_NETWORK);
            return false;
        }
        if (out->nlri_count < BGP_MAX_NLRI_PER_MSG) {
            out->nlri[out->nlri_count++] = pfx;
        }
        pos = (uint16_t)(pos + used);
    }

    /* RFC 4271: If NLRI is present, ORIGIN, AS_PATH, and NEXT_HOP are mandatory */
    if (out->nlri_count > 0u && (!got_origin || !got_as_path || !got_next_hop)) {
        set_err(err, BGP_ERR_UPDATE, BGP_SUBERR_MISSING_WELL_KNOWN);
        return false;
    }

    return true;
}
