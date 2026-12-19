#include "netlink_wire.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

void nlb_init(NlBuilder *b, uint8_t *buf, size_t cap) {
    b->buf = buf;
    b->cap = cap;
    b->len = 0;
}

size_t nlb_begin_msg(NlBuilder *b, uint16_t type, uint16_t flags, uint32_t seq, uint32_t pid,
                     const void *hdr_data, size_t hdr_len) {
    size_t msg_off = NLMSG_ALIGN(b->len);
    size_t aligned_hdr = NLMSG_ALIGN(hdr_len);
    if (msg_off + sizeof(NlMsgHdr) + aligned_hdr > b->cap) return (size_t)-1;
    memset(b->buf + b->len, 0, msg_off - b->len);

    NlMsgHdr nh = { 0, type, flags, seq, pid };
    memcpy(b->buf + msg_off, &nh, sizeof(NlMsgHdr));
    if (hdr_data && hdr_len > 0) {
        memcpy(b->buf + msg_off + sizeof(NlMsgHdr), hdr_data, hdr_len);
        if (aligned_hdr > hdr_len) {
            memset(b->buf + msg_off + sizeof(NlMsgHdr) + hdr_len, 0, aligned_hdr - hdr_len);
        }
    }
    b->len = msg_off + sizeof(NlMsgHdr) + aligned_hdr;
    return msg_off;
}

void nlb_end_msg(NlBuilder *b, size_t msg_off) {
    uint32_t total = (uint32_t)(b->len - msg_off);
    memcpy(b->buf + msg_off, &total, sizeof(uint32_t));
}

bool nlb_put_attr(NlBuilder *b, uint16_t type, const void *data, size_t len) {
    size_t nla_len = sizeof(NlAttr) + len;
    size_t aligned = NLA_ALIGN(nla_len);
    if (b->len + aligned > b->cap) return false;
    NlAttr na = { (uint16_t)nla_len, type };
    memcpy(b->buf + b->len, &na, sizeof(NlAttr));
    if (data && len > 0) memcpy(b->buf + b->len + sizeof(NlAttr), data, len);
    if (aligned > nla_len) memset(b->buf + b->len + nla_len, 0, aligned - nla_len);
    b->len += aligned;
    return true;
}

bool nlb_put_attr_u32(NlBuilder *b, uint16_t type, uint32_t val) {
    return nlb_put_attr(b, type, &val, sizeof(val));
}

bool nlb_put_attr_str(NlBuilder *b, uint16_t type, const char *s) {
    return nlb_put_attr(b, type, s, strlen(s) + 1);
}

size_t nlb_nest_start(NlBuilder *b, uint16_t type) {
    size_t off = b->len;
    if (off + sizeof(NlAttr) > b->cap) return (size_t)-1;
    NlAttr na = { sizeof(NlAttr), (uint16_t)(type | NLA_F_NESTED) };
    memcpy(b->buf + off, &na, sizeof(NlAttr));
    b->len += sizeof(NlAttr);
    return off;
}

void nlb_nest_end(NlBuilder *b, size_t nest_off) {
    uint16_t total = (uint16_t)(b->len - nest_off);
    memcpy(b->buf + nest_off, &total, sizeof(uint16_t));
}

static bool parse_nlattr_tree(const uint8_t *buf, size_t len, uint16_t msg_type,
                              int depth, NlParseSummary *out) {
    if (depth > 8) return false;
    size_t pos = 0;
    while (pos + sizeof(NlAttr) <= len) {
        NlAttr na;
        memcpy(&na, buf + pos, sizeof(NlAttr));
        if (na.nla_len < sizeof(NlAttr) || pos + na.nla_len > len) return false;

        uint16_t base_type = na.nla_type & NLA_TYPE_MASK;
        const uint8_t *payload = buf + pos + sizeof(NlAttr);
        size_t plen = na.nla_len - sizeof(NlAttr);
        out->attrs_decoded++;

        if (na.nla_type & NLA_F_NESTED) {
            out->nested_attrs++;
            if (!parse_nlattr_tree(payload, plen, msg_type, depth + 1, out)) return false;
        } else {
            uint64_t ah = XXH64(payload, plen, ((uint64_t)msg_type << 16) | base_type);
            out->digest = glorp_fnv1a64_u64(out->digest, ah);
            if (msg_type == RTM_NEWLINK && base_type == IFLA_MTU && plen >= 4) {
                uint32_t mtu = 0;
                memcpy(&mtu, payload, 4);
                out->total_mtu += mtu;
            }
            if (msg_type == RTM_NEWROUTE && base_type == RTAX_MTU && depth > 0 && plen >= 4) {
                uint32_t rmtu = 0;
                memcpy(&rmtu, payload, 4);
                out->total_mtu += rmtu;
            }
        }

        size_t step = NLA_ALIGN(na.nla_len);
        if (pos + step > len) break;
        pos += step;
    }
    return true;
}

bool nl_parse_stream(const uint8_t *buf, size_t len, NlParseSummary *out) {
    size_t pos = 0;
    while (pos + sizeof(NlMsgHdr) <= len) {
        NlMsgHdr nh;
        memcpy(&nh, buf + pos, sizeof(NlMsgHdr));
        if (nh.nlmsg_len < sizeof(NlMsgHdr) || pos + nh.nlmsg_len > len) return false;

        out->msgs_decoded++;
        out->digest = glorp_fnv1a64_u64(out->digest,
            ((uint64_t)nh.nlmsg_type << 48) | ((uint64_t)nh.nlmsg_seq << 16) | nh.nlmsg_len);

        size_t hdr_payload = 0;
        if (nh.nlmsg_type == RTM_NEWLINK) hdr_payload = NLMSG_ALIGN(sizeof(IfInfoMsg));
        else if (nh.nlmsg_type == RTM_NEWADDR) hdr_payload = NLMSG_ALIGN(sizeof(IfAddrMsg));
        else if (nh.nlmsg_type == RTM_NEWROUTE) hdr_payload = NLMSG_ALIGN(sizeof(RtMsg));

        if (nh.nlmsg_type == RTM_NEWROUTE) out->total_routes++;

        if (hdr_payload > 0 && nh.nlmsg_len >= sizeof(NlMsgHdr) + hdr_payload) {
            const uint8_t *attrs = buf + pos + sizeof(NlMsgHdr) + hdr_payload;
            size_t alen = nh.nlmsg_len - sizeof(NlMsgHdr) - hdr_payload;
            if (!parse_nlattr_tree(attrs, alen, nh.nlmsg_type, 0, out)) return false;
        }

        size_t aligned = NLMSG_ALIGN(nh.nlmsg_len);
        if (pos + aligned > len) break;
        pos += aligned;
    }
    return pos == len;
}
