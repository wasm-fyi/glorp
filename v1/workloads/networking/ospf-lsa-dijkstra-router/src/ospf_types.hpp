#ifndef OSPF_TYPES_HPP
#define OSPF_TYPES_HPP

#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include "glorp_shim.h"

namespace ospf {

/* RFC 2328 OSPFv2 Protocol Constants */
static constexpr uint8_t  OSPF_VERSION         = 2u;
static constexpr uint8_t  OSPF_PKT_HELLO       = 1u;
static constexpr uint8_t  OSPF_PKT_DBD         = 2u;
static constexpr uint8_t  OSPF_PKT_LSR         = 3u;
static constexpr uint8_t  OSPF_PKT_LSU         = 4u;
static constexpr uint8_t  OSPF_PKT_LSACK       = 5u;

static constexpr uint8_t  LSA_TYPE_ROUTER      = 1u;
static constexpr uint8_t  LSA_TYPE_NETWORK     = 2u;
static constexpr uint8_t  LSA_TYPE_SUMMARY_NET = 3u;
static constexpr uint8_t  LSA_TYPE_SUMMARY_ASBR= 4u;
static constexpr uint8_t  LSA_TYPE_AS_EXTERNAL = 5u;

static constexpr uint8_t  RLINK_P2P            = 1u;
static constexpr uint8_t  RLINK_TRANSIT        = 2u;
static constexpr uint8_t  RLINK_STUB           = 3u;
static constexpr uint8_t  RLINK_VIRTUAL        = 4u;

static constexpr uint8_t  RFLAG_V              = 0x04u;
static constexpr uint8_t  RFLAG_E              = 0x02u; /* ASBR */
static constexpr uint8_t  RFLAG_B              = 0x01u; /* ABR */

static constexpr uint16_t LSA_MAX_AGE          = 3600u;
static constexpr uint16_t LSA_MAX_AGE_DIFF     = 900u;
static constexpr uint32_t LSA_INITIAL_SEQ      = 0x80000001u;
static constexpr uint32_t LSA_MAX_SEQ          = 0x7FFFFFFFu;
static constexpr uint32_t OSPF_LS_INFINITY     = 0x00FFFFFFu;

static constexpr uint32_t OSPF_HDR_LEN         = 24u;
static constexpr uint32_t LSA_HDR_LEN          = 20u;
static constexpr uint32_t MAX_ECMP_PATHS       = 8u;
static constexpr uint32_t MAX_ROUTER_LINKS     = 16u;
static constexpr uint32_t MAX_NET_ATTACHED     = 16u;

inline uint32_t ipv4(uint8_t a, uint8_t b, uint8_t c, uint8_t d) {
    return (uint32_t(a) << 24) | (uint32_t(b) << 16) | (uint32_t(c) << 8) | uint32_t(d);
}

inline uint8_t mask_to_plen(uint32_t mask) {
    uint8_t plen = 0;
    uint32_t m = mask;
    while (m & 0x80000000u) {
        plen++;
        m <<= 1;
    }
    return plen;
}

inline uint32_t plen_to_mask(uint8_t plen) {
    if (plen == 0u) return 0u;
    if (plen >= 32u) return 0xFFFFFFFFu;
    return ~0u << (32u - plen);
}

/* Lightweight freestanding dynamic array backed by glorp_malloc */
template <typename T>
struct Vec {
    T       *ptr = nullptr;
    uint32_t len = 0;
    uint32_t cap = 0;

    void clear() { len = 0; }

    void reserve(uint32_t n) {
        if (n <= cap) return;
        uint32_t nc = cap ? cap * 2u : 16u;
        while (nc < n) nc *= 2u;
        T *np = static_cast<T *>(glorp_malloc(size_t(nc) * sizeof(T)));
        if (ptr && len > 0u) {
            memcpy(np, ptr, size_t(len) * sizeof(T));
        }
        ptr = np;
        cap = nc;
    }

    void push_back(const T &v) {
        if (len >= cap) reserve(len + 1u);
        ptr[len++] = v;
    }

    T &operator[](uint32_t i) { return ptr[i]; }
    const T &operator[](uint32_t i) const { return ptr[i]; }
};

struct OspfHeader {
    uint8_t  version;
    uint8_t  type;
    uint16_t length;
    uint32_t router_id;
    uint32_t area_id;
    uint16_t checksum;
    uint16_t au_type;
};

struct LsaHeader {
    uint16_t ls_age;
    uint8_t  options;
    uint8_t  ls_type;
    uint32_t link_state_id;
    uint32_t adv_router;
    uint32_t ls_seq;
    uint16_t ls_checksum;
    uint16_t length;
};

struct RouterLink {
    uint32_t link_id;
    uint32_t link_data;
    uint8_t  type;
    uint8_t  num_tos;
    uint16_t metric;
};

struct RouterLsaBody {
    uint8_t    flags;
    uint16_t   num_links;
    RouterLink links[MAX_ROUTER_LINKS];
};

struct NetworkLsaBody {
    uint32_t network_mask;
    uint16_t num_attached;
    uint32_t attached_routers[MAX_NET_ATTACHED];
};

struct SummaryLsaBody {
    uint32_t network_mask;
    uint32_t metric; /* 24-bit */
};

struct ExternalLsaBody {
    uint32_t network_mask;
    uint8_t  e_bit; /* 0 = E1, 1 = E2 */
    uint32_t metric; /* 24-bit */
    uint32_t forwarding_addr;
    uint32_t external_tag;
};

struct ParsedLsa {
    uint32_t  area_id; /* 0 for AS-External */
    LsaHeader hdr;
    union {
        RouterLsaBody   router;
        NetworkLsaBody  network;
        SummaryLsaBody  summary;
        ExternalLsaBody external;
    } body;
};

struct NextHop {
    uint32_t out_if_ip;
    uint32_t gw_ip;

    bool operator==(const NextHop &o) const {
        return out_if_ip == o.out_if_ip && gw_ip == o.gw_ip;
    }
    bool operator<(const NextHop &o) const {
        if (out_if_ip != o.out_if_ip) return out_if_ip < o.out_if_ip;
        return gw_ip < o.gw_ip;
    }
};

struct NextHopSet {
    uint8_t count = 0;
    NextHop hops[MAX_ECMP_PATHS];

    void clear() { count = 0; }

    void add(const NextHop &nh) {
        for (uint8_t i = 0; i < count; i++) {
            if (hops[i] == nh) return;
        }
        if (count < MAX_ECMP_PATHS) {
            hops[count++] = nh;
            /* Keep sorted canonically for deterministic hashing & comparison */
            for (int i = int(count) - 1; i > 0 && hops[i] < hops[i - 1]; i--) {
                NextHop tmp = hops[i];
                hops[i] = hops[i - 1];
                hops[i - 1] = tmp;
            }
        }
    }

    void merge(const NextHopSet &other) {
        for (uint8_t i = 0; i < other.count; i++) {
            add(other.hops[i]);
        }
    }
};

enum class RoutePathType : uint8_t {
    INTRA_AREA = 1,
    INTER_AREA = 2,
    TYPE1_EXT  = 3,
    TYPE2_EXT  = 4
};

struct FibEntry {
    uint32_t      network;
    uint32_t      mask;
    uint8_t       plen;
    RoutePathType path_type;
    uint32_t      area_id;
    uint32_t      cost;
    uint32_t      type2_cost;
    NextHopSet    nexthops;
};

struct BorderRouterEntry {
    uint32_t   router_id;
    uint32_t   area_id;
    uint8_t    flags; /* RFLAG_B / RFLAG_E */
    uint32_t   cost;
    NextHopSet nexthops;
};

} /* namespace ospf */

#endif /* OSPF_TYPES_HPP */
