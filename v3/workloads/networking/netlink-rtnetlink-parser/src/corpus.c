#include "rtnetlink.h"

typedef struct {
    uint8_t *buf;
    size_t   cap;
    size_t   pos;
} nl_writer_t;

static size_t begin_nlmsg(nl_writer_t *w, uint16_t type, uint16_t flags, uint32_t seq) {
    size_t off = w->pos;
    nlmsghdr_t hdr = { 0, type, flags, seq, 0 };
    if (off + sizeof(hdr) <= w->cap) {
        memcpy(w->buf + off, &hdr, sizeof(hdr));
        w->pos += sizeof(hdr);
    }
    return off;
}

static void end_nlmsg(nl_writer_t *w, size_t start_off) {
    uint32_t len = (uint32_t)(w->pos - start_off);
    memcpy(w->buf + start_off, &len, 4);
    size_t aligned = start_off + NLMSG_ALIGN(len);
    if (aligned <= w->cap) {
        if (aligned > w->pos) memset(w->buf + w->pos, 0, aligned - w->pos);
        w->pos = aligned;
    }
}

static void put_nlattr(nl_writer_t *w, uint16_t type, const void *data, size_t dlen) {
    nlattr_t a = { (uint16_t)(sizeof(nlattr_t) + dlen), type };
    size_t aligned = NLA_ALIGN((size_t)a.nla_len);
    if (w->pos + aligned > w->cap) return;
    memcpy(w->buf + w->pos, &a, sizeof(a));
    if (dlen > 0) memcpy(w->buf + w->pos + sizeof(a), data, dlen);
    if (aligned > a.nla_len) memset(w->buf + w->pos + a.nla_len, 0, aligned - a.nla_len);
    w->pos += aligned;
}

static size_t begin_nested(nl_writer_t *w, uint16_t type) {
    size_t off = w->pos;
    nlattr_t a = { 0, (uint16_t)(type | NLA_F_NESTED) };
    if (off + sizeof(a) <= w->cap) {
        memcpy(w->buf + off, &a, sizeof(a));
        w->pos += sizeof(a);
    }
    return off;
}

static void end_nested(nl_writer_t *w, size_t off) {
    uint16_t len = (uint16_t)(w->pos - off);
    memcpy(w->buf + off, &len, 2);
}

static void emit_link(nl_writer_t *w, uint16_t type, uint32_t seq, int32_t idx,
                      const char *name, uint32_t mtu, uint8_t oper, const char *kind,
                      uint16_t vlan_id, uint32_t vrf_tbl) {
    size_t m = begin_nlmsg(w, type, 0x0601u, seq);
    ifinfomsg_t ifi = { 0, 0, 1u, idx, (oper == 6u) ? 0x10043u : 0x10002u, 0xffffffffu };
    memcpy(w->buf + w->pos, &ifi, sizeof(ifi));
    w->pos += sizeof(ifi);

    put_nlattr(w, IFLA_IFNAME, name, strlen(name) + 1);
    put_nlattr(w, IFLA_MTU, &mtu, 4);
    uint8_t mac[6] = { 0x02, 0x55, 0xaa, (uint8_t)idx, (uint8_t)(seq & 0xff), 0x01 };
    put_nlattr(w, IFLA_ADDRESS, mac, 6);
    put_nlattr(w, IFLA_OPERSTATE, &oper, 1);

    if (kind != NULL) {
        size_t li = begin_nested(w, IFLA_LINKINFO);
        put_nlattr(w, IFLA_INFO_KIND, kind, strlen(kind) + 1);
        size_t ld = begin_nested(w, IFLA_INFO_DATA);
        if (strcmp(kind, "vlan") == 0) {
            put_nlattr(w, IFLA_VLAN_ID, &vlan_id, 2);
        } else if (strcmp(kind, "vrf") == 0) {
            put_nlattr(w, IFLA_VRF_TABLE, &vrf_tbl, 4);
        }
        end_nested(w, ld);
        end_nested(w, li);
    }
    end_nlmsg(w, m);
}

static void emit_addr(nl_writer_t *w, uint16_t type, uint32_t seq, uint32_t idx,
                      uint8_t a, uint8_t b, uint8_t c, uint8_t d, uint8_t plen,
                      int8_t scope, const char *label) {
    size_t m = begin_nlmsg(w, type, 0x0601u, seq);
    ifaddrmsg_t ifa = { 2u, plen, 0x80u, (uint8_t)scope, idx };
    memcpy(w->buf + w->pos, &ifa, sizeof(ifa));
    w->pos += sizeof(ifa);
    uint8_t ip[4] = { a, b, c, d };
    put_nlattr(w, IFA_ADDRESS, ip, 4);
    put_nlattr(w, IFA_LOCAL, ip, 4);
    put_nlattr(w, IFA_LABEL, label, strlen(label) + 1);
    uint32_t cinfo[4] = { 3600u, 7200u, seq * 10u, seq * 10u };
    put_nlattr(w, IFA_CACHEINFO, cinfo, sizeof(cinfo));
    end_nlmsg(w, m);
}

static void emit_ecmp_route(nl_writer_t *w, uint16_t type, uint32_t seq,
                            uint8_t d0, uint8_t d1, uint8_t d2, uint8_t d3,
                            uint8_t dlen, uint32_t table_id, uint32_t prio,
                            int8_t pref, int16_t rtt_ms, uint16_t cwnd,
                            int nh_count, int32_t base_oif) {
    size_t m = begin_nlmsg(w, type, 0x0601u, seq);
    rtmsg_t rtm = { 2u, dlen, 0u, 0u, (uint8_t)table_id, 186u, 0u, RTN_UNICAST, 0u };
    memcpy(w->buf + w->pos, &rtm, sizeof(rtm));
    w->pos += sizeof(rtm);

    uint8_t dst[4] = { d0, d1, d2, d3 };
    put_nlattr(w, RTA_DST, dst, 4);
    put_nlattr(w, RTA_TABLE, &table_id, 4);
    put_nlattr(w, RTA_PRIORITY, &prio, 4);
    put_nlattr(w, RTA_PREF, &pref, 1);

    size_t met = begin_nested(w, RTA_METRICS);
    uint32_t mtu_m = 1500u;
    put_nlattr(w, RTAX_MTU, &mtu_m, 4);
    put_nlattr(w, RTAX_RTT, &rtt_ms, 2);
    put_nlattr(w, RTAX_INITCWND, &cwnd, 2);
    end_nested(w, met);

    if (nh_count > 1) {
        size_t mp = begin_nested(w, RTA_MULTIPATH);
        for (int h = 0; h < nh_count; h++) {
            size_t nh_off = w->pos;
            rtnexthop_t nh = { 0, 0, (uint8_t)(h * 2 + 1), base_oif + h };
            memcpy(w->buf + w->pos, &nh, sizeof(nh));
            w->pos += sizeof(nh);
            uint8_t gw[4] = { 172, 16, (uint8_t)(10 + h), 1 };
            put_nlattr(w, RTA_GATEWAY, gw, 4);
            uint16_t nh_len = (uint16_t)(w->pos - nh_off);
            memcpy(w->buf + nh_off, &nh_len, 2);
        }
        end_nested(w, mp);
    } else {
        uint8_t gw[4] = { 172, 16, 1, 1 };
        put_nlattr(w, RTA_GATEWAY, gw, 4);
        put_nlattr(w, RTA_OIF, &base_oif, 4);
    }
    end_nlmsg(w, m);
}

size_t build_rtnetlink_batch(uint8_t *out, size_t cap, uint32_t batch_idx, uint32_t epoch) {
    nl_writer_t w = { out, cap, 0 };
    uint32_t seq = batch_idx * 100u + epoch * 1000u + 1u;

    if (batch_idx == 0) {
        emit_link(&w, RTM_NEWLINK, seq++, 2, "eth0", 1500u, 6u, NULL, 0, 0);
        emit_link(&w, RTM_NEWLINK, seq++, 3, "eth1", 9000u, 6u, NULL, 0, 0);
        emit_link(&w, RTM_NEWLINK, seq++, 4, "eth0.100", 1500u, 6u, "vlan", 100u, 0);
        emit_link(&w, RTM_NEWLINK, seq++, 5, "vrf-prod", 65536u, 6u, "vrf", 0, 1000u);
        emit_addr(&w, RTM_NEWADDR, seq++, 2, 10, 10, 0, 2, 24, 0, "eth0");
        emit_addr(&w, RTM_NEWADDR, seq++, 3, 172, 16, 1, 2, 24, 0, "eth1");
        emit_addr(&w, RTM_NEWADDR, seq++, 4, 192, 168, 100, 1, 24, -1, "eth0.100");
        for (int r = 0; r < 16; r++) {
            emit_ecmp_route(&w, RTM_NEWROUTE, seq++, 10, (uint8_t)(20 + r), 0, 0, 16,
                            (r % 2 == 0) ? 254u : 1000u, 100u, (int8_t)((r % 3) - 1),
                            (int16_t)(12 + r * 3), (uint16_t)(10 + r),
                            (r % 4) + 1, 2);
        }
    } else if (batch_idx == 1) {
        // ECMP RTT shifts, link MTU bump, and prefix churn
        emit_link(&w, RTM_NEWLINK, seq++, 2, "eth0", 9000u, 6u, NULL, 0, 0);
        for (int r = 0; r < 10; r++) {
            emit_ecmp_route(&w, RTM_NEWROUTE, seq++, 10, (uint8_t)(20 + r), 0, 0, 16,
                            (r % 2 == 0) ? 254u : 1000u, 100u, (int8_t)(-2),
                            (int16_t)(6 + r + (int)epoch), (uint16_t)(24),
                            ((r + (int)epoch) % 3) + 2, 2);
        }
    } else if (batch_idx == 2) {
        // Withdrawals & link down
        emit_link(&w, RTM_NEWLINK, seq++, 4, "eth0.100", 1500u, 2u, "vlan", 100u, 0);
        emit_addr(&w, RTM_DELADDR, seq++, 4, 192, 168, 100, 1, 24, -1, "eth0.100");
        for (int r = 0; r < 6; r++) {
            emit_ecmp_route(&w, RTM_DELROUTE, seq++, 10, (uint8_t)(20 + r * 2), 0, 0, 16,
                            (r * 2 % 2 == 0) ? 254u : 1000u, 100u, 0, 0, 0, 1, 2);
        }
        emit_link(&w, RTM_DELLINK, seq++, 4, "eth0.100", 1500u, 2u, NULL, 0, 0);
    } else {
        // Re-converge new prefixes
        for (int r = 0; r < 12; r++) {
            emit_ecmp_route(&w, RTM_NEWROUTE, seq++, 10, (uint8_t)(80 + r), (uint8_t)epoch, 0, 24,
                            1000u, 50u + (uint32_t)r, (int8_t)1, (int16_t)(4 + r), 32u,
                            (r % 2) + 2, 2);
        }
    }
    return w.pos;
}
