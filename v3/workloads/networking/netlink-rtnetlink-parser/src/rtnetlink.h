#ifndef RTNETLINK_H
#define RTNETLINK_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <string.h>
#include "glorp_shim.h"

#define NLMSG_ALIGN(len) (((len) + 3u) & ~3u)
#define NLA_ALIGN(len)   (((len) + 3u) & ~3u)

#define NLA_F_NESTED        (1u << 15)
#define NLA_F_NET_BYTEORDER (1u << 14)
#define NLA_TYPE_MASK       (~(NLA_F_NESTED | NLA_F_NET_BYTEORDER))

#define RTM_NEWLINK  16u
#define RTM_DELLINK  17u
#define RTM_NEWADDR  20u
#define RTM_DELADDR  21u
#define RTM_NEWROUTE 24u
#define RTM_DELROUTE 25u

#define IFLA_ADDRESS   1u
#define IFLA_IFNAME    3u
#define IFLA_MTU       4u
#define IFLA_LINK      5u
#define IFLA_OPERSTATE 16u
#define IFLA_LINKINFO  18u
#define IFLA_MASTER    10u

#define IFLA_INFO_KIND 1u
#define IFLA_INFO_DATA 2u
#define IFLA_VLAN_ID   1u
#define IFLA_VRF_TABLE 1u

#define IFA_ADDRESS   1u
#define IFA_LOCAL     2u
#define IFA_LABEL     3u
#define IFA_CACHEINFO 6u

#define RTA_DST       1u
#define RTA_SRC       2u
#define RTA_OIF       4u
#define RTA_GATEWAY   5u
#define RTA_PRIORITY  6u
#define RTA_METRICS   8u
#define RTA_MULTIPATH 9u
#define RTA_TABLE     15u
#define RTA_PREF      20u

#define RTAX_MTU      2u
#define RTAX_RTT      4u
#define RTAX_INITCWND 11u

#define RTN_UNICAST   1u
#define RTN_BLACKHOLE 6u

#define MAX_LINKS   32
#define MAX_ADDRS   64
#define MAX_ROUTES  128
#define MAX_ECMP    4
#define MAX_DIFFS   256

typedef struct {
    uint32_t nlmsg_len;
    uint16_t nlmsg_type;
    uint16_t nlmsg_flags;
    uint32_t nlmsg_seq;
    uint32_t nlmsg_pid;
} nlmsghdr_t;

typedef struct {
    uint8_t  ifi_family;
    uint8_t  __ifi_pad;
    uint16_t ifi_type;
    int32_t  ifi_index;
    uint32_t ifi_flags;
    uint32_t ifi_change;
} ifinfomsg_t;

typedef struct {
    uint8_t  ifa_family;
    uint8_t  ifa_prefixlen;
    uint8_t  ifa_flags;
    uint8_t  ifa_scope;
    uint32_t ifa_index;
} ifaddrmsg_t;

typedef struct {
    uint8_t  rtm_family;
    uint8_t  rtm_dst_len;
    uint8_t  rtm_src_len;
    uint8_t  rtm_tos;
    uint8_t  rtm_table;
    uint8_t  rtm_protocol;
    uint8_t  rtm_scope;
    uint8_t  rtm_type;
    uint32_t rtm_flags;
} rtmsg_t;

typedef struct {
    uint16_t nla_len;
    uint16_t nla_type;
} nlattr_t;

typedef struct {
    uint16_t rtnh_len;
    uint8_t  rtnh_flags;
    uint8_t  rtnh_hops;
    int32_t  rtnh_ifindex;
} rtnexthop_t;

typedef struct {
    int32_t  ifindex;
    uint32_t flags;
    uint32_t mtu;
    uint32_t master_ifindex;
    uint16_t vlan_id;
    uint32_t vrf_table;
    uint8_t  operstate;
    uint8_t  mac[6];
    char     ifname[16];
    char     kind[12];
    bool     active;
} link_entry_t;

typedef struct {
    int32_t  ifindex;
    uint8_t  family;
    uint8_t  prefixlen;
    int8_t   scope;
    uint8_t  addr[16];
    uint32_t valid_lft;
    char     label[16];
    bool     active;
} addr_entry_t;

typedef struct {
    int32_t  oif;
    int16_t  weight;
    uint8_t  gw[16];
} ecmp_hop_t;

typedef struct {
    uint8_t    family;
    uint8_t    dst_len;
    uint8_t    type;
    int8_t     pref;
    uint32_t   table_id;
    uint32_t   priority;
    uint32_t   mtu_metric;
    int32_t    rtt_ms;
    uint16_t   initcwnd;
    uint8_t    dst[16];
    uint8_t    nh_count;
    ecmp_hop_t hops[MAX_ECMP];
    bool       active;
} route_entry_t;

typedef enum {
    DIFF_LINK_ADD = 1,
    DIFF_LINK_MOD = 2,
    DIFF_LINK_DEL = 3,
    DIFF_ADDR_ADD = 4,
    DIFF_ADDR_DEL = 5,
    DIFF_ROUTE_ADD = 6,
    DIFF_ROUTE_MOD = 7,
    DIFF_ROUTE_DEL = 8
} diff_kind_t;

typedef struct {
    diff_kind_t kind;
    uint32_t    seq;
    uint32_t    key_hash;
    int32_t     delta_val;
} diff_record_t;

typedef struct {
    link_entry_t  links[MAX_LINKS];
    addr_entry_t  addrs[MAX_ADDRS];
    route_entry_t routes[MAX_ROUTES];
    diff_record_t diffs[MAX_DIFFS];
    uint32_t      diff_count;
    uint32_t      msgs_parsed;
    uint32_t      attrs_visited;
    uint32_t      nested_depth_max;
    uint64_t      diff_digest;
} net_state_t;

uint64_t parse_rtnetlink_stream(net_state_t *st, const uint8_t *buf, size_t len);
size_t build_rtnetlink_batch(uint8_t *out, size_t cap, uint32_t batch_idx, uint32_t epoch);

#endif
