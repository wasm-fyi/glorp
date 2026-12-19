#ifndef NETLINK_WIRE_H
#define NETLINK_WIRE_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#define NLMSG_ALIGNTO 4u
#define NLMSG_ALIGN(len) (((len) + NLMSG_ALIGNTO - 1u) & ~(NLMSG_ALIGNTO - 1u))
#define NLA_ALIGN(len)   (((len) + 3u) & ~3u)

#define NLMSG_NOOP    1u
#define NLMSG_ERROR   2u
#define NLMSG_DONE    3u
#define RTM_NEWLINK   16u
#define RTM_NEWADDR   20u
#define RTM_NEWROUTE  24u

#define NLM_F_REQUEST 0x0001u
#define NLM_F_MULTI   0x0002u
#define NLM_F_ACK     0x0004u

#define NLA_F_NESTED        0x8000u
#define NLA_F_NET_BYTEORDER 0x4000u
#define NLA_TYPE_MASK       0x3FFFu

/* IFLA_* */
enum {
    IFLA_UNSPEC    = 0,
    IFLA_ADDRESS   = 1,
    IFLA_IFNAME    = 3,
    IFLA_MTU       = 4,
    IFLA_OPERSTATE = 16,
    IFLA_LINKINFO  = 18,
};

enum {
    IFLA_INFO_KIND = 1,
    IFLA_INFO_DATA = 2,
};

enum {
    IFLA_VXLAN_ID   = 1,
    IFLA_VXLAN_PORT = 15,
};

/* IFA_* */
enum {
    IFA_ADDRESS   = 1,
    IFA_LOCAL     = 2,
    IFA_LABEL     = 3,
    IFA_CACHEINFO = 6,
};

/* RTA_* */
enum {
    RTA_DST       = 1,
    RTA_OIF       = 4,
    RTA_GATEWAY   = 5,
    RTA_PRIORITY  = 6,
    RTA_METRICS   = 8,
    RTA_MULTIPATH = 9,
};

enum {
    RTAX_MTU    = 2,
    RTAX_ADVMSS = 8,
};

typedef struct {
    uint32_t nlmsg_len;
    uint16_t nlmsg_type;
    uint16_t nlmsg_flags;
    uint32_t nlmsg_seq;
    uint32_t nlmsg_pid;
} NlMsgHdr; /* 16 bytes */

typedef struct {
    uint8_t  ifi_family;
    uint8_t  ifi_pad;
    uint16_t ifi_type;
    int32_t  ifi_index;
    uint32_t ifi_flags;
    uint32_t ifi_change;
} IfInfoMsg; /* 16 bytes */

typedef struct {
    uint8_t  ifa_family;
    uint8_t  ifa_prefixlen;
    uint8_t  ifa_flags;
    uint8_t  ifa_scope;
    uint32_t ifa_index;
} IfAddrMsg; /* 8 bytes */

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
} RtMsg; /* 12 bytes */

typedef struct {
    uint16_t nla_len;
    uint16_t nla_type;
} NlAttr; /* 4 bytes */

typedef struct {
    uint8_t *buf;
    size_t   cap;
    size_t   len;
} NlBuilder;

typedef struct {
    uint32_t msgs_decoded;
    uint32_t attrs_decoded;
    uint32_t nested_attrs;
    uint32_t total_mtu;
    uint32_t total_routes;
    uint64_t digest;
} NlParseSummary;

/* Multi-memory WAT ring imports */
extern void    nl_ring_reset(void);
extern int32_t nl_ring_tx_push(uint32_t user_ptr, uint32_t len);
extern int32_t nl_ring_kernel_echo_rx(int32_t tx_off, uint32_t len);
extern void    nl_ring_rx_pop(int32_t ring_off, uint32_t user_ptr, uint32_t len);
extern int32_t nl_ring_validate_attrs(int32_t ring_off, uint32_t hdr_payload_off, uint32_t msg_len);

/* Netlink TLV builder & parser */
void   nlb_init(NlBuilder *b, uint8_t *buf, size_t cap);
size_t nlb_begin_msg(NlBuilder *b, uint16_t type, uint16_t flags, uint32_t seq, uint32_t pid,
                     const void *hdr_data, size_t hdr_len);
void   nlb_end_msg(NlBuilder *b, size_t msg_off);
bool   nlb_put_attr(NlBuilder *b, uint16_t type, const void *data, size_t len);
bool   nlb_put_attr_u32(NlBuilder *b, uint16_t type, uint32_t val);
bool   nlb_put_attr_str(NlBuilder *b, uint16_t type, const char *s);
size_t nlb_nest_start(NlBuilder *b, uint16_t type);
void   nlb_nest_end(NlBuilder *b, size_t nest_off);

bool   nl_parse_stream(const uint8_t *buf, size_t len, NlParseSummary *out);

#endif
