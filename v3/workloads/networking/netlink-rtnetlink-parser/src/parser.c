#include "rtnetlink.h"
#include "xxhash.h"

typedef struct {
    bool has_ifname;
    char ifname[16];
    bool has_mtu;
    uint32_t mtu;
    bool has_mac;
    uint8_t mac[6];
    bool has_oper;
    uint8_t operstate;
    bool has_master;
    uint32_t master;
    bool has_kind;
    char kind[12];
    bool has_vlan;
    uint16_t vlan_id;
    bool has_vrf;
    uint32_t vrf_table;
} parsed_link_attrs_t;

typedef struct {
    bool has_addr;
    uint8_t addr[16];
    bool has_label;
    char label[16];
    bool has_lft;
    uint32_t valid_lft;
} parsed_addr_attrs_t;

typedef struct {
    bool has_dst;
    uint8_t dst[16];
    bool has_gw;
    uint8_t gw[16];
    bool has_oif;
    int32_t oif;
    bool has_prio;
    uint32_t priority;
    bool has_table;
    uint32_t table_id;
    int8_t pref;
    uint32_t mtu_metric;
    int32_t rtt_ms;
    uint16_t initcwnd;
    uint8_t mp_count;
    ecmp_hop_t mp_hops[MAX_ECMP];
} parsed_route_attrs_t;

typedef enum {
    CTX_LINK = 0,
    CTX_LINK_INFO = 1,
    CTX_LINK_DATA_VLAN = 2,
    CTX_LINK_DATA_VRF = 3,
    CTX_ADDR = 4,
    CTX_ROUTE = 5,
    CTX_ROUTE_METRICS = 6,
    CTX_ROUTE_MP_NH = 7
} attr_ctx_t;

static void record_diff(net_state_t *st, diff_kind_t kind, uint32_t seq, uint32_t key_h, int32_t delta) {
    if (st->diff_count < MAX_DIFFS) {
        st->diffs[st->diff_count].kind = kind;
        st->diffs[st->diff_count].seq = seq;
        st->diffs[st->diff_count].key_hash = key_h;
        st->diffs[st->diff_count].delta_val = delta;
        st->diff_count++;
    }
    diff_record_t rec = { kind, seq, key_h, delta };
    st->diff_digest = XXH64(&rec, sizeof(rec), st->diff_digest);
}

static uint32_t read_u32_le(const uint8_t *p) {
    uint32_t v;
    memcpy(&v, p, 4);
    return v;
}

static uint16_t read_u16_le(const uint8_t *p) {
    uint16_t v;
    memcpy(&v, p, 2);
    return v;
}

static int16_t read_i16_le(const uint8_t *p) {
    int16_t v;
    memcpy(&v, p, 2);
    return v;
}

static void copy_cstr(char *dst, size_t cap, const uint8_t *src, size_t slen) {
    memset(dst, 0, cap);
    size_t n = slen < (cap - 1) ? slen : (cap - 1);
    if (n > 0) {
        memcpy(dst, src, n);
    }
    for (size_t i = 0; i < n; i++) {
        if (dst[i] == '\0') break;
    }
}

static void parse_multipath(net_state_t *st, const uint8_t *p, size_t rem, parsed_route_attrs_t *ra, uint32_t depth);

static void walk_nlattr_tail(
    net_state_t *st,
    const uint8_t *cur,
    size_t rem,
    attr_ctx_t ctx,
    void *out,
    uint32_t depth
) {
    if (rem < sizeof(nlattr_t) || depth > 8u) {
        return;
    }
    if (depth > st->nested_depth_max) {
        st->nested_depth_max = depth;
    }
    nlattr_t attr;
    memcpy(&attr, cur, sizeof(attr));
    if (attr.nla_len < sizeof(nlattr_t) || attr.nla_len > rem) {
        return;
    }
    st->attrs_visited++;

    const uint8_t *val = cur + sizeof(nlattr_t);
    size_t vlen = attr.nla_len - sizeof(nlattr_t);
    uint16_t atype = attr.nla_type & NLA_TYPE_MASK;
    bool nested = (attr.nla_type & NLA_F_NESTED) != 0;

    if (ctx == CTX_LINK) {
        parsed_link_attrs_t *la = (parsed_link_attrs_t *)out;
        if (atype == IFLA_IFNAME && vlen > 0) {
            copy_cstr(la->ifname, sizeof(la->ifname), val, vlen);
            la->has_ifname = true;
        } else if (atype == IFLA_MTU && vlen >= 4) {
            la->mtu = read_u32_le(val);
            la->has_mtu = true;
        } else if (atype == IFLA_ADDRESS && vlen >= 6) {
            memcpy(la->mac, val, 6);
            la->has_mac = true;
        } else if (atype == IFLA_OPERSTATE && vlen >= 1) {
            la->operstate = val[0];
            la->has_oper = true;
        } else if (atype == IFLA_MASTER && vlen >= 4) {
            la->master = read_u32_le(val);
            la->has_master = true;
        } else if (atype == IFLA_LINKINFO && nested) {
            walk_nlattr_tail(st, val, vlen, CTX_LINK_INFO, out, depth + 1u);
        }
    } else if (ctx == CTX_LINK_INFO) {
        parsed_link_attrs_t *la = (parsed_link_attrs_t *)out;
        if (atype == IFLA_INFO_KIND && vlen > 0) {
            copy_cstr(la->kind, sizeof(la->kind), val, vlen);
            la->has_kind = true;
        } else if (atype == IFLA_INFO_DATA && nested) {
            attr_ctx_t sub = (strcmp(la->kind, "vrf") == 0) ? CTX_LINK_DATA_VRF : CTX_LINK_DATA_VLAN;
            walk_nlattr_tail(st, val, vlen, sub, out, depth + 1u);
        }
    } else if (ctx == CTX_LINK_DATA_VLAN) {
        parsed_link_attrs_t *la = (parsed_link_attrs_t *)out;
        if (atype == IFLA_VLAN_ID && vlen >= 2) {
            la->vlan_id = read_u16_le(val);
            la->has_vlan = true;
        }
    } else if (ctx == CTX_LINK_DATA_VRF) {
        parsed_link_attrs_t *la = (parsed_link_attrs_t *)out;
        if (atype == IFLA_VRF_TABLE && vlen >= 4) {
            la->vrf_table = read_u32_le(val);
            la->has_vrf = true;
        }
    } else if (ctx == CTX_ADDR) {
        parsed_addr_attrs_t *aa = (parsed_addr_attrs_t *)out;
        if ((atype == IFA_ADDRESS || atype == IFA_LOCAL) && vlen >= 4) {
            size_t clen = vlen > 16 ? 16 : vlen;
            memcpy(aa->addr, val, clen);
            aa->has_addr = true;
        } else if (atype == IFA_LABEL && vlen > 0) {
            copy_cstr(aa->label, sizeof(aa->label), val, vlen);
            aa->has_label = true;
        } else if (atype == IFA_CACHEINFO && vlen >= 8) {
            aa->valid_lft = read_u32_le(val + 4);
            aa->has_lft = true;
        }
    } else if (ctx == CTX_ROUTE) {
        parsed_route_attrs_t *ra = (parsed_route_attrs_t *)out;
        if (atype == RTA_DST && vlen >= 4) {
            size_t clen = vlen > 16 ? 16 : vlen;
            memcpy(ra->dst, val, clen);
            ra->has_dst = true;
        } else if (atype == RTA_GATEWAY && vlen >= 4) {
            size_t clen = vlen > 16 ? 16 : vlen;
            memcpy(ra->gw, val, clen);
            ra->has_gw = true;
        } else if (atype == RTA_OIF && vlen >= 4) {
            ra->oif = (int32_t)read_u32_le(val);
            ra->has_oif = true;
        } else if (atype == RTA_PRIORITY && vlen >= 4) {
            ra->priority = read_u32_le(val);
            ra->has_prio = true;
        } else if (atype == RTA_TABLE && vlen >= 4) {
            ra->table_id = read_u32_le(val);
            ra->has_table = true;
        } else if (atype == RTA_PREF && vlen >= 1) {
            // Exercise sign-ext (i8 -> i32)
            ra->pref = (int8_t)val[0];
        } else if (atype == RTA_METRICS && nested) {
            walk_nlattr_tail(st, val, vlen, CTX_ROUTE_METRICS, out, depth + 1u);
        } else if (atype == RTA_MULTIPATH) {
            parse_multipath(st, val, vlen, ra, depth + 1u);
        }
    } else if (ctx == CTX_ROUTE_METRICS) {
        parsed_route_attrs_t *ra = (parsed_route_attrs_t *)out;
        if (atype == RTAX_MTU && vlen >= 4) {
            ra->mtu_metric = read_u32_le(val);
        } else if (atype == RTAX_RTT && vlen >= 2) {
            // Signed 16-bit RTT delta -> sign-ext
            ra->rtt_ms = (int32_t)read_i16_le(val);
        } else if (atype == RTAX_INITCWND && vlen >= 2) {
            ra->initcwnd = read_u16_le(val);
        }
    } else if (ctx == CTX_ROUTE_MP_NH) {
        ecmp_hop_t *hop = (ecmp_hop_t *)out;
        if (atype == RTA_GATEWAY && vlen >= 4) {
            size_t clen = vlen > 16 ? 16 : vlen;
            memcpy(hop->gw, val, clen);
        }
    }

    size_t step = NLA_ALIGN((size_t)attr.nla_len);
    if (step >= rem) {
        return;
    }
    __attribute__((musttail))
    return walk_nlattr_tail(st, cur + step, rem - step, ctx, out, depth);
}

static void parse_multipath(net_state_t *st, const uint8_t *p, size_t rem, parsed_route_attrs_t *ra, uint32_t depth) {
    size_t off = 0;
    while (off + sizeof(rtnexthop_t) <= rem && ra->mp_count < MAX_ECMP) {
        rtnexthop_t nh;
        memcpy(&nh, p + off, sizeof(nh));
        if (nh.rtnh_len < sizeof(rtnexthop_t) || off + nh.rtnh_len > rem) break;
        ecmp_hop_t *dst_hop = &ra->mp_hops[ra->mp_count];
        memset(dst_hop, 0, sizeof(*dst_hop));
        dst_hop->oif = nh.rtnh_ifindex;
        // rtnh_hops is hops-1 weight encoded with sign-extended bias
        dst_hop->weight = (int16_t)((int8_t)nh.rtnh_hops) + 1;
        if (nh.rtnh_len > sizeof(rtnexthop_t)) {
            walk_nlattr_tail(st, p + off + sizeof(rtnexthop_t),
                             nh.rtnh_len - sizeof(rtnexthop_t),
                             CTX_ROUTE_MP_NH, dst_hop, depth + 1u);
        }
        ra->mp_count++;
        off += NLA_ALIGN((size_t)nh.rtnh_len);
    }
}

static void apply_link_msg(net_state_t *st, const nlmsghdr_t *hdr, const uint8_t *payload, size_t plen) {
    if (plen < sizeof(ifinfomsg_t)) return;
    ifinfomsg_t ifi;
    memcpy(&ifi, payload, sizeof(ifi));
    parsed_link_attrs_t la;
    memset(&la, 0, sizeof(la));
    if (plen > sizeof(ifinfomsg_t)) {
        walk_nlattr_tail(st, payload + sizeof(ifinfomsg_t), plen - sizeof(ifinfomsg_t), CTX_LINK, &la, 1u);
    }
    int slot = -1;
    int free_slot = -1;
    for (int i = 0; i < MAX_LINKS; i++) {
        if (st->links[i].active && st->links[i].ifindex == ifi.ifi_index) {
            slot = i;
            break;
        }
        if (!st->links[i].active && free_slot < 0) free_slot = i;
    }

    uint32_t kh = XXH32(&ifi.ifi_index, sizeof(ifi.ifi_index), 0x1001u);
    if (hdr->nlmsg_type == RTM_DELLINK) {
        if (slot >= 0) {
            st->links[slot].active = false;
            record_diff(st, DIFF_LINK_DEL, hdr->nlmsg_seq, kh, -(int32_t)st->links[slot].mtu);
        }
        return;
    }
    if (slot < 0 && free_slot >= 0) {
        slot = free_slot;
        memset(&st->links[slot], 0, sizeof(link_entry_t));
        st->links[slot].ifindex = ifi.ifi_index;
        st->links[slot].active = true;
        st->links[slot].flags = ifi.ifi_flags;
        if (la.has_ifname) memcpy(st->links[slot].ifname, la.ifname, 16);
        if (la.has_mtu) st->links[slot].mtu = la.mtu;
        if (la.has_mac) memcpy(st->links[slot].mac, la.mac, 6);
        if (la.has_oper) st->links[slot].operstate = la.operstate;
        if (la.has_master) st->links[slot].master_ifindex = la.master;
        if (la.has_kind) memcpy(st->links[slot].kind, la.kind, 12);
        if (la.has_vlan) st->links[slot].vlan_id = la.vlan_id;
        if (la.has_vrf) st->links[slot].vrf_table = la.vrf_table;
        record_diff(st, DIFF_LINK_ADD, hdr->nlmsg_seq, kh, (int32_t)st->links[slot].mtu);
    } else if (slot >= 0) {
        int32_t old_mtu = (int32_t)st->links[slot].mtu;
        st->links[slot].flags = ifi.ifi_flags;
        if (la.has_mtu) st->links[slot].mtu = la.mtu;
        if (la.has_oper) st->links[slot].operstate = la.operstate;
        if (la.has_master) st->links[slot].master_ifindex = la.master;
        record_diff(st, DIFF_LINK_MOD, hdr->nlmsg_seq, kh, (int32_t)st->links[slot].mtu - old_mtu);
    }
}

static void apply_addr_msg(net_state_t *st, const nlmsghdr_t *hdr, const uint8_t *payload, size_t plen) {
    if (plen < sizeof(ifaddrmsg_t)) return;
    ifaddrmsg_t ifa;
    memcpy(&ifa, payload, sizeof(ifa));
    parsed_addr_attrs_t aa;
    memset(&aa, 0, sizeof(aa));
    if (plen > sizeof(ifaddrmsg_t)) {
        walk_nlattr_tail(st, payload + sizeof(ifaddrmsg_t), plen - sizeof(ifaddrmsg_t), CTX_ADDR, &aa, 1u);
    }
    int slot = -1;
    int free_slot = -1;
    for (int i = 0; i < MAX_ADDRS; i++) {
        if (st->addrs[i].active &&
            st->addrs[i].ifindex == (int32_t)ifa.ifa_index &&
            st->addrs[i].family == ifa.ifa_family &&
            st->addrs[i].prefixlen == ifa.ifa_prefixlen &&
            memcmp(st->addrs[i].addr, aa.addr, 16) == 0) {
            slot = i;
            break;
        }
        if (!st->addrs[i].active && free_slot < 0) free_slot = i;
    }
    uint32_t kh = XXH32(aa.addr, 16, ifa.ifa_index ^ ((uint32_t)ifa.ifa_prefixlen << 16));
    if (hdr->nlmsg_type == RTM_DELADDR) {
        if (slot >= 0) {
            st->addrs[slot].active = false;
            record_diff(st, DIFF_ADDR_DEL, hdr->nlmsg_seq, kh, -(int32_t)ifa.ifa_prefixlen);
        }
        return;
    }
    if (slot < 0 && free_slot >= 0) {
        slot = free_slot;
        memset(&st->addrs[slot], 0, sizeof(addr_entry_t));
        st->addrs[slot].active = true;
        st->addrs[slot].ifindex = (int32_t)ifa.ifa_index;
        st->addrs[slot].family = ifa.ifa_family;
        st->addrs[slot].prefixlen = ifa.ifa_prefixlen;
        st->addrs[slot].scope = (int8_t)ifa.ifa_scope;
        memcpy(st->addrs[slot].addr, aa.addr, 16);
        if (aa.has_label) memcpy(st->addrs[slot].label, aa.label, 16);
        if (aa.has_lft) st->addrs[slot].valid_lft = aa.valid_lft;
        record_diff(st, DIFF_ADDR_ADD, hdr->nlmsg_seq, kh, (int32_t)st->addrs[slot].scope);
    }
}

static void apply_route_msg(net_state_t *st, const nlmsghdr_t *hdr, const uint8_t *payload, size_t plen) {
    if (plen < sizeof(rtmsg_t)) return;
    rtmsg_t rtm;
    memcpy(&rtm, payload, sizeof(rtm));
    parsed_route_attrs_t ra;
    memset(&ra, 0, sizeof(ra));
    ra.table_id = rtm.rtm_table;
    ra.priority = 0;
    if (plen > sizeof(rtmsg_t)) {
        walk_nlattr_tail(st, payload + sizeof(rtmsg_t), plen - sizeof(rtmsg_t), CTX_ROUTE, &ra, 1u);
    }
    if (ra.mp_count == 0 && (ra.has_oif || ra.has_gw)) {
        ra.mp_count = 1;
        ra.mp_hops[0].oif = ra.oif;
        ra.mp_hops[0].weight = 1;
        memcpy(ra.mp_hops[0].gw, ra.gw, 16);
    }

    int slot = -1;
    int free_slot = -1;
    for (int i = 0; i < MAX_ROUTES; i++) {
        if (st->routes[i].active &&
            st->routes[i].table_id == ra.table_id &&
            st->routes[i].family == rtm.rtm_family &&
            st->routes[i].dst_len == rtm.rtm_dst_len &&
            st->routes[i].priority == ra.priority &&
            memcmp(st->routes[i].dst, ra.dst, 16) == 0) {
            slot = i;
            break;
        }
        if (!st->routes[i].active && free_slot < 0) free_slot = i;
    }

    uint32_t kh = XXH32(ra.dst, 16, ra.table_id ^ ((uint32_t)rtm.rtm_dst_len << 24));
    if (hdr->nlmsg_type == RTM_DELROUTE) {
        if (slot >= 0) {
            int32_t old_nh = (int32_t)st->routes[slot].nh_count;
            st->routes[slot].active = false;
            record_diff(st, DIFF_ROUTE_DEL, hdr->nlmsg_seq, kh, -old_nh);
        }
        return;
    }

    if (slot < 0 && free_slot >= 0) {
        slot = free_slot;
        memset(&st->routes[slot], 0, sizeof(route_entry_t));
        st->routes[slot].active = true;
        st->routes[slot].family = rtm.rtm_family;
        st->routes[slot].dst_len = rtm.rtm_dst_len;
        st->routes[slot].type = rtm.rtm_type;
        st->routes[slot].pref = ra.pref;
        st->routes[slot].table_id = ra.table_id;
        st->routes[slot].priority = ra.priority;
        st->routes[slot].mtu_metric = ra.mtu_metric;
        st->routes[slot].rtt_ms = ra.rtt_ms;
        st->routes[slot].initcwnd = ra.initcwnd;
        memcpy(st->routes[slot].dst, ra.dst, 16);
        st->routes[slot].nh_count = ra.mp_count;
        if (ra.mp_count > 0) {
            memcpy(st->routes[slot].hops, ra.mp_hops, sizeof(ecmp_hop_t) * ra.mp_count);
        }
        record_diff(st, DIFF_ROUTE_ADD, hdr->nlmsg_seq, kh, (int32_t)ra.mp_count + (int32_t)ra.pref);
    } else if (slot >= 0) {
        int32_t old_rtt = st->routes[slot].rtt_ms;
        st->routes[slot].pref = ra.pref;
        st->routes[slot].mtu_metric = ra.mtu_metric;
        st->routes[slot].rtt_ms = ra.rtt_ms;
        st->routes[slot].initcwnd = ra.initcwnd;
        st->routes[slot].nh_count = ra.mp_count;
        if (ra.mp_count > 0) {
            memcpy(st->routes[slot].hops, ra.mp_hops, sizeof(ecmp_hop_t) * ra.mp_count);
        }
        record_diff(st, DIFF_ROUTE_MOD, hdr->nlmsg_seq, kh, ra.rtt_ms - old_rtt);
    }
}

typedef void (*nl_msg_handler_t)(net_state_t *st, const uint8_t *cur, size_t rem);

__attribute__((noinline))
static void dispatch_nlmsg_tail(net_state_t *st, const uint8_t *cur, size_t rem);

__attribute__((noinline))
static void handle_link_msg(net_state_t *st, const uint8_t *cur, size_t rem) {
    nlmsghdr_t hdr;
    memcpy(&hdr, cur, sizeof(hdr));
    apply_link_msg(st, &hdr, cur + sizeof(nlmsghdr_t), hdr.nlmsg_len - sizeof(nlmsghdr_t));
    size_t step = NLMSG_ALIGN((size_t)hdr.nlmsg_len);
    if (step >= rem) return;
    __attribute__((musttail))
    return dispatch_nlmsg_tail(st, cur + step, rem - step);
}

__attribute__((noinline))
static void handle_addr_msg(net_state_t *st, const uint8_t *cur, size_t rem) {
    nlmsghdr_t hdr;
    memcpy(&hdr, cur, sizeof(hdr));
    apply_addr_msg(st, &hdr, cur + sizeof(nlmsghdr_t), hdr.nlmsg_len - sizeof(nlmsghdr_t));
    size_t step = NLMSG_ALIGN((size_t)hdr.nlmsg_len);
    if (step >= rem) return;
    __attribute__((musttail))
    return dispatch_nlmsg_tail(st, cur + step, rem - step);
}

__attribute__((noinline))
static void handle_route_msg(net_state_t *st, const uint8_t *cur, size_t rem) {
    nlmsghdr_t hdr;
    memcpy(&hdr, cur, sizeof(hdr));
    apply_route_msg(st, &hdr, cur + sizeof(nlmsghdr_t), hdr.nlmsg_len - sizeof(nlmsghdr_t));
    size_t step = NLMSG_ALIGN((size_t)hdr.nlmsg_len);
    if (step >= rem) return;
    __attribute__((musttail))
    return dispatch_nlmsg_tail(st, cur + step, rem - step);
}

__attribute__((noinline))
static void handle_skip_msg(net_state_t *st, const uint8_t *cur, size_t rem) {
    nlmsghdr_t hdr;
    memcpy(&hdr, cur, sizeof(hdr));
    size_t step = NLMSG_ALIGN((size_t)hdr.nlmsg_len);
    if (step >= rem) return;
    __attribute__((musttail))
    return dispatch_nlmsg_tail(st, cur + step, rem - step);
}

static const nl_msg_handler_t RTNL_HANDLERS[4] = {
    handle_skip_msg,
    handle_link_msg,
    handle_addr_msg,
    handle_route_msg
};

__attribute__((noinline))
static void dispatch_nlmsg_tail(net_state_t *st, const uint8_t *cur, size_t rem) {
    if (rem < sizeof(nlmsghdr_t)) {
        return;
    }
    nlmsghdr_t hdr;
    memcpy(&hdr, cur, sizeof(hdr));
    if (hdr.nlmsg_len < sizeof(nlmsghdr_t) || hdr.nlmsg_len > rem) {
        return;
    }
    st->msgs_parsed++;

    uint32_t hidx = 0;
    if (hdr.nlmsg_type == RTM_NEWLINK || hdr.nlmsg_type == RTM_DELLINK) hidx = 1;
    else if (hdr.nlmsg_type == RTM_NEWADDR || hdr.nlmsg_type == RTM_DELADDR) hidx = 2;
    else if (hdr.nlmsg_type == RTM_NEWROUTE || hdr.nlmsg_type == RTM_DELROUTE) hidx = 3;

    __attribute__((musttail))
    return RTNL_HANDLERS[hidx](st, cur, rem);
}

uint64_t parse_rtnetlink_stream(net_state_t *st, const uint8_t *buf, size_t len) {
    dispatch_nlmsg_tail(st, buf, len);
    return st->diff_digest;
}
