#include "netlink_wire.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static uint32_t build_link_msg(NlBuilder *b, uint32_t seq, int32_t ifindex, const char *ifname,
                               uint32_t mtu, uint32_t vxlan_id, uint16_t vxlan_port) {
    IfInfoMsg ifi;
    memset(&ifi, 0, sizeof(ifi));
    ifi.ifi_family = 0; /* AF_UNSPEC */
    ifi.ifi_type = 1;   /* ARPHRD_ETHER */
    ifi.ifi_index = ifindex;
    ifi.ifi_flags = 0x11043u; /* UP | BROADCAST | RUNNING | MULTICAST | LOWER_UP */

    size_t m = nlb_begin_msg(b, RTM_NEWLINK, NLM_F_MULTI, seq, 1000u, &ifi, sizeof(ifi));
    nlb_put_attr_str(b, IFLA_IFNAME, ifname);
    nlb_put_attr_u32(b, IFLA_MTU, mtu);
    uint8_t mac[6] = { 0x02, 0x42, (uint8_t)ifindex, 0xA1, 0xB2, (uint8_t)(seq & 0xFF) };
    nlb_put_attr(b, IFLA_ADDRESS, mac, 6);
    uint8_t oper = 6; /* IF_OPER_UP */
    nlb_put_attr(b, IFLA_OPERSTATE, &oper, 1);

    size_t linfo = nlb_nest_start(b, IFLA_LINKINFO);
    nlb_put_attr_str(b, IFLA_INFO_KIND, "vxlan");
    size_t ldata = nlb_nest_start(b, IFLA_INFO_DATA);
    nlb_put_attr_u32(b, IFLA_VXLAN_ID, vxlan_id);
    uint16_t port_be = (uint16_t)((vxlan_port >> 8) | (vxlan_port << 8));
    nlb_put_attr(b, (uint16_t)(IFLA_VXLAN_PORT | NLA_F_NET_BYTEORDER), &port_be, 2);
    nlb_nest_end(b, ldata);
    nlb_nest_end(b, linfo);

    nlb_end_msg(b, m);
    return (uint32_t)(b->len - m);
}

static uint32_t build_addr_msg(NlBuilder *b, uint32_t seq, uint32_t ifindex,
                               uint32_t ip_be, uint8_t prefixlen, const char *label) {
    IfAddrMsg ifa;
    memset(&ifa, 0, sizeof(ifa));
    ifa.ifa_family = 2; /* AF_INET */
    ifa.ifa_prefixlen = prefixlen;
    ifa.ifa_scope = 0;  /* RT_SCOPE_UNIVERSE */
    ifa.ifa_index = ifindex;

    size_t m = nlb_begin_msg(b, RTM_NEWADDR, NLM_F_MULTI, seq, 1000u, &ifa, sizeof(ifa));
    nlb_put_attr(b, IFA_ADDRESS, &ip_be, 4);
    nlb_put_attr(b, IFA_LOCAL, &ip_be, 4);
    nlb_put_attr_str(b, IFA_LABEL, label);
    uint32_t cacheinfo[4] = { 0xFFFFFFFFu, 0xFFFFFFFFu, seq * 100u, seq * 100u };
    nlb_put_attr(b, IFA_CACHEINFO, cacheinfo, sizeof(cacheinfo));
    nlb_end_msg(b, m);
    return (uint32_t)(b->len - m);
}

static uint32_t build_route_msg(NlBuilder *b, uint32_t seq, uint32_t dst_be, uint8_t dst_len,
                                uint32_t gw_be, uint32_t oif, uint32_t prio, uint32_t rtax_mtu) {
    RtMsg rtm;
    memset(&rtm, 0, sizeof(rtm));
    rtm.rtm_family = 2;
    rtm.rtm_dst_len = dst_len;
    rtm.rtm_table = 254; /* RT_TABLE_MAIN */
    rtm.rtm_protocol = 4; /* RTPROT_STATIC */
    rtm.rtm_scope = 0;
    rtm.rtm_type = 1; /* RTN_UNICAST */

    size_t m = nlb_begin_msg(b, RTM_NEWROUTE, NLM_F_MULTI, seq, 1000u, &rtm, sizeof(rtm));
    nlb_put_attr(b, RTA_DST, &dst_be, 4);
    nlb_put_attr(b, RTA_GATEWAY, &gw_be, 4);
    nlb_put_attr_u32(b, RTA_OIF, oif);
    nlb_put_attr_u32(b, RTA_PRIORITY, prio);

    size_t metrics = nlb_nest_start(b, RTA_METRICS);
    nlb_put_attr_u32(b, RTAX_MTU, rtax_mtu);
    nlb_put_attr_u32(b, RTAX_ADVMSS, rtax_mtu - 40u);
    nlb_nest_end(b, metrics);

    nlb_end_msg(b, m);
    return (uint32_t)(b->len - m);
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    nl_ring_reset();

    uint8_t *tx_buf = (uint8_t *)glorp_malloc(32768);
    uint8_t *rx_buf = (uint8_t *)glorp_malloc(32768);
    if (!tx_buf || !rx_buf) return 0xDEAD0001ULL;

    NlParseSummary sum;
    memset(&sum, 0, sizeof(sum));
    sum.digest = glorp_fnv1a64_init();

    uint32_t seq = 1;
    int32_t kernel_validated_attrs = 0;

    for (uint32_t round = 0; round < 16; round++) {
        NlBuilder b;
        nlb_init(&b, tx_buf, 32768);

        char ifname[16];
        ifname[0] = 'v'; ifname[1] = 'x'; ifname[2] = 'l';
        ifname[3] = (char)('0' + (round / 10));
        ifname[4] = (char)('0' + (round % 10));
        ifname[5] = '\0';

        size_t o0 = b.len;
        uint32_t l0 = build_link_msg(&b, seq++, (int32_t)(10 + round), ifname,
                                     1500u + round * 64u, 5000u + round, (uint16_t)(4789u + round));

        size_t o1 = b.len;
        uint32_t ip = 0x0A000001u | (round << 16);
        uint32_t l1 = build_addr_msg(&b, seq++, 10u + round, ip, 24, ifname);

        size_t o2 = b.len;
        uint32_t dst = 0xAC100000u | (round << 16);
        uint32_t gw = 0x0A0000FEu | (round << 16);
        uint32_t l2 = build_route_msg(&b, seq++, dst, 16, gw, 10u + round, 100u + round * 10u, 1450u);

        size_t o3 = b.len;
        size_t done_off = nlb_begin_msg(&b, NLMSG_DONE, NLM_F_MULTI, seq++, 1000u, NULL, 0);
        uint32_t zero_err = 0;
        nlb_put_attr_u32(&b, 1, zero_err);
        nlb_end_msg(&b, done_off);
        uint32_t l3 = (uint32_t)(b.len - o3);

        uint32_t offsets[4] = { (uint32_t)o0, (uint32_t)o1, (uint32_t)o2, (uint32_t)o3 };
        uint32_t lens[4]    = { l0, l1, l2, l3 };
        uint32_t hdr_offs[4] = {
            (uint32_t)(sizeof(NlMsgHdr) + NLMSG_ALIGN(sizeof(IfInfoMsg))),
            (uint32_t)(sizeof(NlMsgHdr) + NLMSG_ALIGN(sizeof(IfAddrMsg))),
            (uint32_t)(sizeof(NlMsgHdr) + NLMSG_ALIGN(sizeof(RtMsg))),
            (uint32_t)sizeof(NlMsgHdr)
        };

        size_t rx_total = 0;
        for (int k = 0; k < 4; k++) {
            int32_t tx_ring_off = nl_ring_tx_push((uint32_t)(uintptr_t)(tx_buf + offsets[k]), lens[k]);
            if (tx_ring_off < 0) return 0xDEAD0002ULL;

            int32_t vcnt = nl_ring_validate_attrs(tx_ring_off, hdr_offs[k], lens[k]);
            if (vcnt < 0) return 0xDEAD0003ULL;
            kernel_validated_attrs += vcnt;

            int32_t rx_ring_off = nl_ring_kernel_echo_rx(tx_ring_off, lens[k]);
            if (rx_ring_off < 0) return 0xDEAD0004ULL;

            nl_ring_rx_pop(rx_ring_off, (uint32_t)(uintptr_t)(rx_buf + rx_total), lens[k]);
            rx_total += NLMSG_ALIGN(lens[k]);
        }

        if (!nl_parse_stream(rx_buf, rx_total, &sum)) return 0xDEAD0005ULL;
    }

    uint64_t final_h = sum.digest;
    final_h = glorp_fnv1a64_u64(final_h, ((uint64_t)sum.msgs_decoded << 32) | sum.attrs_decoded);
    final_h = glorp_fnv1a64_u64(final_h, ((uint64_t)sum.nested_attrs << 32) | (uint32_t)kernel_validated_attrs);
    final_h = glorp_fnv1a64_u64(final_h, ((uint64_t)sum.total_mtu << 32) | sum.total_routes);
    return final_h;
}
